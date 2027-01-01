#include "air_effect.hpp"

#include <algorithm>
#include <godot_cpp/classes/rd_sampler_state.hpp>
#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/classes/rd_shader_spirv.hpp>
#include <godot_cpp/classes/rd_uniform.hpp>
#include <godot_cpp/classes/render_scene_buffers_rd.hpp>
#include <godot_cpp/classes/render_scene_data.hpp>
#include <godot_cpp/classes/rendering_device.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/resource_loader.hpp>
#include <godot_cpp/classes/uniform_set_cache_rd.hpp>

using namespace godot;

namespace {

const char *shader_path = "res://addons/ignition/shaders/air_effect.glsl";
const char *grid_path = "res://addons/ignition/shaders/volume_grid.glsl";
// Match GRID_PITCH and VOLUME_STEPS in volume_grid.gdshaderinc.
constexpr uint32_t grid_pitch = 4, grid_steps = 24;
constexpr double volume_reach_km = 4.8;
const char *before_path = "res://addons/ignition/shaders/air_before.glsl";
const char *context = "ignition";

// A picture of the size of the screen that lives as long as the buffers of the scene.
RID own_picture(RenderSceneBuffersRD *buffers, const char *name, RenderingDevice::DataFormat format, uint32_t view) {
	if (!buffers->has_texture(context, name)) {
		const uint32_t usage = RenderingDevice::TEXTURE_USAGE_STORAGE_BIT | RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT;
		buffers->create_texture(context, name, format, usage, RenderingDevice::TEXTURE_SAMPLES_1, buffers->get_internal_size(), buffers->get_view_count(), 1, true, false);
	}
	return buffers->get_texture_slice(context, name, view, 0, 1, 1);
}

Ref<RDUniform> uniform(RenderingDevice::UniformType type, int binding, std::initializer_list<RID> ids) {
	Ref<RDUniform> u;
	u.instantiate();
	u->set_uniform_type(type);
	u->set_binding(binding);
	for (const RID &id : ids) {
		u->add_id(id);
	}
	return u;
}

} // namespace

IgnAirBefore::IgnAirBefore() {
	set_effect_callback_type(EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT);
	set_access_resolved_color(true);
	set_access_resolved_depth(true);
}

IgnAirBefore::~IgnAirBefore() {
	RenderingServer *server = RenderingServer::get_singleton();
	RenderingDevice *device = server ? server->get_rendering_device() : nullptr;
	for (const RID &rid : { sampler, shader }) {
		if (device && rid.is_valid()) {
			device->free_rid(rid);
		}
	}
}

void IgnAirBefore::_render_callback(int32_t type, RenderData *data) {
	RenderingDevice *device = RenderingServer::get_singleton()->get_rendering_device();
	if (type != EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT || !data || !device) {
		return;
	}
	if (shader_file.is_null()) { // Not earlier: during the first import of the project it does not exist yet.
		shader_file = ResourceLoader::get_singleton()->load(before_path);
		ERR_FAIL_COND(shader_file.is_null());
	}
	const Ref<RenderSceneBuffers> any_buffers = data->get_render_scene_buffers();
	RenderSceneBuffersRD *buffers = Object::cast_to<RenderSceneBuffersRD>(any_buffers.ptr());
	if (!buffers || buffers->get_internal_size().x == 0 || buffers->get_internal_size().y == 0) {
		return;
	}
	if (!pipeline.is_valid()) {
		const Ref<RDShaderSPIRV> code = shader_file->get_spirv();
		ERR_FAIL_COND(code.is_null());
		shader = device->shader_create_from_spirv(code);
		pipeline = device->compute_pipeline_create(shader);
		Ref<RDSamplerState> state;
		state.instantiate();
		sampler = device->sampler_create(state);
	}
	const Vector2i size = buffers->get_internal_size();
	for (uint32_t view = 0; view < buffers->get_view_count(); ++view) {
		TypedArray<Ref<RDUniform>> set;
		set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 0, { sampler, buffers->get_color_layer(view) }));
		set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, { sampler, buffers->get_depth_layer(view) }));
		set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_IMAGE, 2, { own_picture(buffers, "before", RenderingDevice::DATA_FORMAT_R16G16B16A16_SFLOAT, view) }));
		set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_IMAGE, 3, { own_picture(buffers, "before_depth", RenderingDevice::DATA_FORMAT_R32_SFLOAT, view) }));
		const RID uniform_set = UniformSetCacheRD::get_cache(shader, 0, set);
		const int64_t list = device->compute_list_begin();
		device->compute_list_bind_compute_pipeline(list, pipeline);
		device->compute_list_bind_uniform_set(list, uniform_set, 0);
		device->compute_list_dispatch(list, (size.x + 7) / 8, (size.y + 7) / 8, 1);
		device->compute_list_end();
	}
}

IgnAirEffect::IgnAirEffect() {
	set_effect_callback_type(EFFECT_CALLBACK_TYPE_POST_TRANSPARENT);
	set_access_resolved_color(true);
	set_access_resolved_depth(true);
}

IgnAirEffect::~IgnAirEffect() {
	RenderingServer *server = RenderingServer::get_singleton();
	RenderingDevice *device = server ? server->get_rendering_device() : nullptr;
	if (!device) {
		return;
	}
	for (const RID &rid : buffers) {
		device->free_rid(rid);
	}
	release_grids(device);
	for (const RID &rid : { smooth_sampler, exact_sampler, shader, grid_shader, jet_shader, empty_grid }) { // The pipeline goes with the shader.
		if (rid.is_valid()) {
			device->free_rid(rid);
		}
	}
}

bool IgnAirEffect::set_jet(int64_t id, const Transform3D &box, double strength, bool reheat) {
	const std::lock_guard<std::mutex> lock(mutex);
	if (jet_failed || planets.empty() || !get_enabled()) {
		return false;
	}
	if (!jet_pipeline.is_valid()) {
		if (jet_file.is_null()) {
			jet_file = ResourceLoader::get_singleton()->load("res://parts/models/jet_plume.glsl");
			jet_failed = jet_file.is_null();
		}
		return false; // Keep drawing the spatial version until ready.
	}
	for (Jet &jet : jets) {
		if (jet.id == id) {
			jet = { id, box, strength, reheat };
			return true;
		}
	}
	jets.push_back({ id, box, strength, reheat });
	return true;
}

void IgnAirEffect::remove_jet(int64_t id) {
	const std::lock_guard<std::mutex> lock(mutex);
	jets.erase(std::remove_if(jets.begin(), jets.end(), [id](const Jet &jet) { return jet.id == id; }), jets.end());
}

// Water writes depth during transparency. Its colour and a foreground jet
// cannot be separated by subtracting the pre-transparent picture. Instead
// draw each nearby jet once, after all planets, clipped to the final depth.
void IgnAirEffect::draw_jets(RenderingDevice *device, RID target, RID depth, const Vector2i &size,
		const Transform3D &camera, const Projection &projection) {
	if (jet_file.is_null() || jet_failed) {
		return;
	}
	if (!jet_pipeline.is_valid()) {
		const Ref<RDShaderSPIRV> code = jet_file->get_spirv();
		if (code.is_valid() && code->get_stage_compile_error(RenderingDevice::SHADER_STAGE_COMPUTE).is_empty()) {
			jet_shader = device->shader_create_from_spirv(code);
			if (jet_shader.is_valid()) {
				jet_pipeline = device->compute_pipeline_create(jet_shader);
			}
		}
		jet_failed = !jet_pipeline.is_valid();
		ERR_FAIL_COND_MSG(jet_failed, "Cannot create jet pipeline. Using spatial exhaust.");
	}
	if (jets.empty()) {
		return;
	}
	const double upright = projection.columns[1][1] < 0.0 ? -1.0 : 1.0;
	const double near_plane = projection.columns[3][2] / (1.0 + projection.columns[2][2]);
	const double moment = std::fmod(Time::get_singleton()->get_ticks_msec() * 0.001, 3600.0);
	const Transform3D view = camera.affine_inverse();
	RID set;
	for (const Jet &jet : jets) {
		const Transform3D box = view * jet.box;
		// Project a conservative rectangle. If the eye cuts the box, the
		// projected corners no longer bound it; let the slab test decide.
		Vector2 lo(size), hi;
		int behind = 0;
		for (int i = 0; i < 8; ++i) {
			const Vector3 corner = box.xform(Vector3((i & 1) - 0.5, ((i >> 1) & 1) - 0.5, (i >> 2) - 0.5));
			if (corner.z >= -near_plane) {
				++behind;
				continue;
			}
			const Vector3 ndc = projection.xform(corner);
			const Vector2 pixel((1.0 + ndc.x) * size.x * 0.5, (1.0 - upright * ndc.y) * size.y * 0.5);
			lo = lo.min(pixel);
			hi = hi.max(pixel);
		}
		if (behind == 8) {
			continue;
		}
		const Vector2i start = behind ? Vector2i() : Vector2i(lo.max(Vector2()).floor());
		const Vector2i end = behind ? size : Vector2i(hi.min(Vector2(size)).ceil());
		if (end.x <= start.x || end.y <= start.y) {
			continue;
		}
		const Transform3D local = box.affine_inverse();
		PackedFloat32Array params;
		for (int row = 0; row < 3; ++row) {
			for (int col = 0; col < 3; ++col) {
				params.push_back(local.basis[row][col]);
			}
			params.push_back(local.origin[row]);
		}
		const auto four = [&](double a, double b, double c, double d) {
			for (double value : { a, b, c, d }) {
				params.push_back(static_cast<float>(value));
			}
		};
		four(projection.columns[0][0], projection.columns[1][1] * upright, projection.columns[2][0], projection.columns[2][1] * upright);
		four(start.x, start.y, end.x, end.y);
		four(projection.columns[2][2], projection.columns[3][2], near_plane, 0);
		four(3.2 * box.basis.get_column(1).length() / box.basis.get_column(0).length(), jet.strength, jet.reheat, moment);
		const PackedByteArray bytes = params.to_byte_array();
		if (!set.is_valid()) {
			TypedArray<Ref<RDUniform>> inputs;
			inputs.push_back(uniform(RenderingDevice::UNIFORM_TYPE_IMAGE, 0, { target }));
			inputs.push_back(uniform(RenderingDevice::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, { exact_sampler, depth }));
			set = UniformSetCacheRD::get_cache(jet_shader, 0, inputs);
		}
		// Separate lists order overlapping engines' read/modify/write operations.
		const int64_t list = device->compute_list_begin();
		device->compute_list_bind_compute_pipeline(list, jet_pipeline);
		device->compute_list_bind_uniform_set(list, set, 0);
		device->compute_list_set_push_constant(list, bytes, bytes.size());
		device->compute_list_dispatch(list, (end.x - start.x + 7) / 8, (end.y - start.y + 7) / 8, 1);
		device->compute_list_end();
	}
}

void IgnAirEffect::reset_cloud_history() {
	const std::lock_guard<std::mutex> lock(mutex);
	++generation;
}

// Diagnostic counters for the last volume dispatch. No GPU readback.
Dictionary IgnAirEffect::get_cloud_grid_stats() {
	const std::lock_guard<std::mutex> lock(mutex);
	Dictionary stats;
	stats["phase"] = last_phase; // -1: full refresh or no active decks.
	stats["rays_per_deck"] = int64_t(rays_per_deck);
	stats["active_decks"] = int64_t(active_decks);
	stats["rebuilds"] = int64_t(rebuilds);
	int64_t bytes = 0;
	for (const Grid &grid : grids) {
		bytes += grid.capacity;
	}
	stats["allocated_bytes"] = bytes;
	return stats;
}

void IgnAirEffect::release_grids(RenderingDevice *device) {
	for (const Grid &grid : grids) {
		if (grid.buffer.is_valid()) {
			device->free_rid(grid.buffer);
		}
	}
	grids.clear();
}

// Pack current view -> original sampling view transforms for each deck and
// parity. The same layer-space point moves with the rotating planet and wind.
int IgnAirEffect::update_history(Grid &grid, const AirForDrawing &planet, const Pose (&current)[2], int mask,
		const Vector2i &size, RID target, PackedFloat32Array &values) {
	bool reset = !mask || grid.frame + 1 != frame || grid.generation != generation || grid.planet != planet.planet_index ||
			grid.target != target || grid.size != size || grid.mask != mask || planet.time < grid.time || planet.time - grid.time > 1.0;
	if (!reset) {
		// A teleport beyond the entire local ray range has no useful continuity.
		// Ordinary motion never changes the update cadence.
		const int previous = (grid.next + 3) % 4;
		for (int i = 0; i < 2; ++i) {
			if ((mask & (1 << i)) && (current[i].eye_km - grid.poses[i][previous].eye_km).length_squared() > volume_reach_km * volume_reach_km) {
				reset = true;
			}
		}
	}
	const int phase = reset ? -1 : grid.next;
	if (mask) {
		grid.frame = frame;
		grid.generation = generation;
		grid.target = target;
		grid.size = size;
		grid.planet = planet.planet_index;
		grid.mask = mask;
		grid.time = planet.time;
		grid.next = (phase + 1) % 4;
		if (reset) {
			++rebuilds;
		}
	}
	// Keep one uniform layout on all paths. The inactive entries are never read.
	constexpr int pose_floats = 6 * 4; // Six std140 vec4s per PhasePose.
	constexpr int history_floats = 4 + 2 * 4 * pose_floats;
	const int start = values.size();
	values.resize(start + history_floats);
	float *out = values.ptrw() + start;
	std::fill_n(out, history_floats, 0.0f);
	out[0] = static_cast<float>(phase);
	for (int i = 0; i < 2; ++i) {
		if (!(mask & (1 << i))) {
			continue;
		}
		const Pose &now = current[i];
		for (int j = 0; j < 4; ++j) {
			Pose &old = grid.poses[i][j];
			if (reset || j == phase) {
				old = now;
				continue;
			}
			const ign::Vec3 diff = now.eye_km - old.eye_km;
			const Basis inverse = old.to_pattern.transposed();
			const Vector3 shift = inverse.xform(Vector3(diff.x, diff.y, diff.z));
			const Basis rotation = inverse * now.to_pattern;
			float *p = out + 4 + (4 * i + j) * pose_floats;
			for (int row = 0; row < 3; ++row) {
				for (int col = 0; col < 3; ++col) {
					p[4 * row + col] = rotation[row][col];
				}
				p[4 * row + 3] = shift[row];
			}
			for (int k = 0; k < 4; ++k) {
				p[12 + k] = old.up_height[k];
				p[16 + k] = old.projection[k];
			}
			p[20] = static_cast<float>(old.delta);
			const bool unchanged = now.to_pattern == old.to_pattern && now.projection == old.projection && diff.length_squared() == 0.0;
			p[21] = unchanged ? 1.0f : 0.0f;
		}
	}
	return phase;
}

void IgnAirEffect::set_precipitation(double liquid, double frozen) {
	const std::lock_guard<std::mutex> lock(mutex);
	rain = godot::CLAMP(liquid, 0.0, 1.0);
	snow = godot::CLAMP(frozen, 0.0, 1.0 - rain);
}

void IgnAirEffect::set_storm(double strength, const Vector3 &source, const Vector3 &impact, double flash) {
	const std::lock_guard<std::mutex> lock(mutex);
	storm = godot::CLAMP(strength, 0.0, 1.0);
	flash_source = source;
	flash_impact = impact;
	pulse = godot::CLAMP(flash, 0.0, 1.0);
}

void IgnAirEffect::set_planets(std::vector<AirForDrawing> value) {
	const std::lock_guard<std::mutex> lock(mutex);
	planets = std::move(value);
	if (shader_file.is_null() && !planets.empty()) {
		shader_file = ResourceLoader::get_singleton()->load(shader_path);
	}
	if (grid_file.is_null() && !grid_failed) {
		for (const AirForDrawing &p : planets) {
			if (p.near_volumes && p.layer_count > 0) {
				grid_file = ResourceLoader::get_singleton()->load(grid_path);
				grid_failed = grid_file.is_null();
				break;
			}
		}
	}
}

bool IgnAirEffect::prepare() {
	if (pipeline.is_valid() || failed) {
		return pipeline.is_valid();
	}
	RenderingDevice *device = RenderingServer::get_singleton()->get_rendering_device();
	if (!device || shader_file.is_null()) {
		return false;
	}
	const Ref<RDShaderSPIRV> code = shader_file->get_spirv();
	if (code.is_null()) {
		failed = true;
		ERR_FAIL_V_MSG(false, "The shader for the air could not be compiled: " + shader_file->get_base_error());
	}
	shader = device->shader_create_from_spirv(code);
	failed = !shader.is_valid();
	ERR_FAIL_COND_V(failed, false);
	pipeline = device->compute_pipeline_create(shader);
	Ref<RDSamplerState> state;
	state.instantiate();
	exact_sampler = device->sampler_create(state);
	state->set_min_filter(RenderingDevice::SAMPLER_FILTER_LINEAR);
	state->set_mag_filter(RenderingDevice::SAMPLER_FILTER_LINEAR);
	state->set_repeat_u(RenderingDevice::SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE);
	state->set_repeat_v(RenderingDevice::SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE);
	smooth_sampler = device->sampler_create(state);
	// A descriptor is required even on paths that never read any volume data.
	empty_grid = device->storage_buffer_create(sizeof(uint32_t));
	return pipeline.is_valid();
}

// Allocate only when a deck is in range. Grow on demand, not on every
// render-scale change. A failed volume pass must not take away the atmosphere.
bool IgnAirEffect::prepare_grid(RenderingDevice *device, Grid &grid, uint64_t bytes) {
	if (grid_failed || grid_file.is_null()) {
		return false;
	}
	if (!grid_pipeline.is_valid()) {
		const Ref<RDShaderSPIRV> code = grid_file->get_spirv();
		grid_failed = code.is_null() || !code->get_stage_compile_error(RenderingDevice::SHADER_STAGE_COMPUTE).is_empty();
		ERR_FAIL_COND_V_MSG(grid_failed, false, "Cannot compile the cloud grid. Using layered clouds.");
		grid_shader = device->shader_create_from_spirv(code);
		if (grid_shader.is_valid()) {
			grid_pipeline = device->compute_pipeline_create(grid_shader);
		}
		grid_failed = !grid_pipeline.is_valid();
		ERR_FAIL_COND_V_MSG(grid_failed, false, "Cannot create the cloud grid pipeline. Using layered clouds.");
	}
	if (bytes > grid.capacity) {
		ERR_FAIL_COND_V(bytes > UINT32_MAX, false);
		const RID larger = device->storage_buffer_create(static_cast<uint32_t>(bytes));
		if (!larger.is_valid()) {
			WARN_PRINT_ONCE("Cannot allocate the volumetric cloud grid. Using layered clouds.");
			return false;
		}
		if (grid.buffer.is_valid()) {
			device->free_rid(grid.buffer);
		}
		grid.buffer = larger;
		grid.mask = 0;
		grid.capacity = bytes;
	}
	return true;
}

void IgnAirEffect::_render_callback(int32_t type, RenderData *data) {
	if (type != EFFECT_CALLBACK_TYPE_POST_TRANSPARENT || !data) {
		return;
	}
	const std::lock_guard<std::mutex> lock(mutex);
	++frame;
	last_phase = -1;
	rays_per_deck = active_decks = 0;
	if (planets.empty() || !prepare() || !empty_grid.is_valid()) {
		return;
	}
	const Ref<RenderSceneBuffers> any_buffers = data->get_render_scene_buffers();
	RenderSceneBuffersRD *scene_buffers = Object::cast_to<RenderSceneBuffersRD>(any_buffers.ptr());
	RenderSceneData *scene = data->get_render_scene_data();
	if (!scene_buffers || !scene) {
		return;
	}
	RenderingServer *server = RenderingServer::get_singleton();
	RenderingDevice *device = server->get_rendering_device();
	const uint32_t views = scene_buffers->get_view_count();
	const bool high = std::any_of(planets.begin(), planets.end(), [](const AirForDrawing &p) { return p.near_volumes; });
	if (!views) {
		return;
	}
	const bool release = !high && std::any_of(grids.begin(), grids.end(), [](const Grid &grid) { return grid.buffer.is_valid(); });
	if (grids.size() != views || release) {
		release_grids(device);
		grids.resize(views);
	}
	const Vector2i size = scene_buffers->get_internal_size();
	if (size.x == 0 || size.y == 0) {
		return;
	}
	const uint32_t columns = (size.x + grid_pitch - 1) / grid_pitch + 1;
	const uint32_t rows = (size.y + grid_pitch - 1) / grid_pitch + 1;
	const Transform3D camera = scene->get_cam_transform();
	const Basis to_view = camera.basis.orthonormalized().transposed();

	const bool has_before = scene_buffers->has_texture(context, "before");
	const char *before_name = has_before ? "before" : "nothing", *before_depth_name = has_before ? "before_depth" : "nothing_depth";
	size_t used = 0;
	for (uint32_t view = 0; view < views; ++view) {
		Grid &grid = grids[view];
		const Projection projection = scene->get_view_projection(view);
		if (projection.columns[3][3] > 0.5) {
			continue; // Orthographic view of the editor.
		}
		// Depth = B / distance - A, as in no_far_limit.gdshaderinc.
		const double depth_a = projection.columns[2][2], depth_b = projection.columns[3][2];
		std::vector<const AirForDrawing *> drawn;
		for (const AirForDrawing &p : planets) {
			if (server->texture_get_rd_texture(p.sunlight->get_rid()).is_valid() && server->texture_get_rd_texture(p.scattered->get_rid()).is_valid()) {
				drawn.push_back(&p);
			}
		}
		for (size_t number = 0; number < drawn.size(); ++number) {
			const AirForDrawing &p = *drawn[number];
			const int turn = (number == 0 ? 1 : 0) + (number + 1 == drawn.size() ? 2 : 0) + (has_before ? 4 : 0);
			const RID sunlight = server->texture_get_rd_texture(p.sunlight->get_rid());
			const RID scattered = server->texture_get_rd_texture(p.scattered->get_rid());
			// Place of the camera, without loss of digits.
			const ign::Vec3 eye(camera.origin.x, camera.origin.y, camera.origin.z);
			const double r0 = p.air.radius + p.height;
			const double change = p.height * (2.0 * p.air.radius + p.height) + 2.0 * r0 * p.up.dot(eye) + eye.length_squared();
			const double height = change / (std::sqrt(std::max(p.air.radius * p.air.radius + change, 0.0)) + p.air.radius);
			const ign::Vec3 up = (p.up * r0 + eye).normalized();
			const Vector3 up_view = to_view.xform(Vector3(up.x, up.y, up.z));
			const Vector3 sun_view = to_view.xform(Vector3(p.to_sun.x, p.to_sun.y, p.to_sun.z));

			PackedFloat32Array values;
			const auto four = [&](double a, double b, double c, double d) {
				for (const double x : { a, b, c, d }) {
					values.push_back(static_cast<float>(x));
				}
			};
			const auto color = [&](const ign::Vec3 &v, double last) { four(v.x * 1000.0, v.y * 1000.0, v.z * 1000.0, last); };
			four(up_view.x, up_view.y, up_view.z, height * 0.001);
			four(sun_view.x, sun_view.y, sun_view.z, turn);
			// Godot's lights leave out the factor pi, therefore it appears here.
			four(p.strength.r * ign::pi, p.strength.g * ign::pi, p.strength.b * ign::pi, steps);
			// Rows are counted from the top here, whichever way the projection points.
			const double upright = projection.columns[1][1] < 0.0 ? -1.0 : 1.0;
			four(projection.columns[0][0], projection.columns[1][1] * upright, projection.columns[2][0], projection.columns[2][1] * upright);
			four(depth_a, depth_b, size.x, size.y);
			four(p.air.radius * 0.001, p.air.thickness * 0.001, p.air.gas_height * 0.001, p.air.haze_height * 0.001);
			color(p.air.gas, p.air.haze_forward);
			color(p.air.haze, p.air.layer_height * 0.001);
			color(p.air.haze_absorption, p.air.layer_width * 0.001);
			color(p.air.layer, glare);
			// Back-to-front composition needs all shells at once. Only the nearest
			// active mist band uses the local grid, even with custom planet settings.
			// Last 2 km of altitude fade out smoothly; no curtain grid in orbit.
			const bool nearest = number + 1 == drawn.size();
			const bool showers = nearest && p.showers && height < 10000.0;
			// One local relief sample per layer and camera. Determine the active
			// decks first, so the producer and consumer always agree on packing.
			double local[3] = {}, delta[3] = {};
			bool volume[3] = {};
			uint32_t decks = 0;
			for (int i = 0; i < 3; ++i) {
				const CloudLayer &layer = p.layers[i];
				if (layer.height_km <= 0.0 || (i >= p.layer_count && !(showers && i < 2))) {
					continue;
				}
				const Vector3 nominal = Vector3(up.x, up.y, up.z) * (p.air.radius * 0.001 + layer.height_km);
				local[i] = layer.offset_at(nominal);
				delta[i] = height * 0.001 - layer.height_km - local[i];
				if (p.near_volumes && i < p.layer_count && i < 2 && layer.half_km > 0.0 && std::abs(delta[i]) < volume_reach_km + layer.half_km) {
					volume[i] = true;
					++decks;
				}
			}
			const uint64_t bytes_needed = uint64_t(columns) * rows * decks * grid_steps * sizeof(uint32_t);
			if (decks && !prepare_grid(device, grid, bytes_needed)) {
				decks = 0;
				volume[0] = volume[1] = false;
			}
			double half = 0.0, offset = 0.0;
			int mist = 0;
			for (int i = 0; i < 3; ++i) {
				const CloudLayer &layer = p.layers[i];
				const bool active = i < p.layer_count && layer.height_km > 0.0;
				const bool source = active || (showers && i < 2 && layer.height_km > 0.0);
				const Basis pattern = source ? layer.to_cloud * to_view.transposed() : Basis();
				four(pattern[0].x, pattern[0].y, pattern[0].z, source ? layer.height_km : 0.0);
				four(pattern[1].x, pattern[1].y, pattern[1].z, layer.size_km);
				four(pattern[2].x, pattern[2].y, pattern[2].z, layer.seed);
				// High replaces the local sheet and mist together, never thin cirrus.
				four(layer.bias, volume[i] ? layer.half_km : 0.0, delta[i], volume[i] ? volume_reach_km : 0.0);
				four(layer.amplitude_km, layer.wavelength_km, local[i], 0.0);
				if (active && !volume[i] && std::abs(delta[i]) < layer.half_km && (half == 0.0 || std::abs(delta[i]) < std::abs(offset))) {
					half = layer.half_km;
					offset = delta[i];
					mist = i;
				}
			}
			four(half, offset, mist, p.layer_count);
			// Composite the local shower once, on the nearest atmosphere only.
			four(nearest ? rain : 0.0, nearest ? snow : 0.0, showers ? 1.0 : 0.0, nearest ? storm : 0.0);
			const Vector3 flash = to_view.xform(flash_source - camera.origin) * 0.001;
			four(flash.x, flash.y, flash.z, nearest ? pulse : 0.0);
			const Vector3 impact = to_view.xform(flash_impact - camera.origin) * 0.001;
			four(impact.x, impact.y, impact.z, 0.0);
			const Basis moisture = showers ? p.to_moisture * to_view.transposed() : Basis();
			for (int row = 0; row < 3; ++row) {
				four(moisture[row].x, moisture[row].y, moisture[row].z, row < 2 ? p.layers[row].half_km : 0.0);
			}
			Pose pose[2];
			int mask = 0;
			for (int i = 0; i < 2; ++i) {
				if (!volume[i]) {
					continue;
				}
				mask |= 1 << i;
				const CloudLayer &layer = p.layers[i];
				pose[i].to_pattern = layer.to_cloud * to_view.transposed();
				// Subtract local relief as well, so a change of the local flat
				// approximation follows the deck rather than dragging the old fog.
				pose[i].eye_km = layer.drift * (p.to_body * up) * ((p.air.radius + height) * 0.001 - local[i]);
				pose[i].up_height = Vector4(up_view.x, up_view.y, up_view.z, height * 0.001);
				pose[i].projection = Vector4(projection.columns[0][0], projection.columns[1][1] * upright, projection.columns[2][0], projection.columns[2][1] * upright);
				pose[i].delta = delta[i];
			}
			const RID target = scene_buffers->get_color_layer(view);
			const int phase = update_history(grid, p, pose, mask, size, target, values);
			const PackedByteArray bytes = values.to_byte_array();
			if (used == buffers.size()) {
				buffers.push_back(device->uniform_buffer_create(bytes.size()));
			}
			const RID buffer = buffers[used++];
			device->buffer_update(buffer, 0, bytes.size(), bytes);

			TypedArray<Ref<RDUniform>> set;
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_IMAGE, 0, { target }));
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, { exact_sampler, scene_buffers->get_depth_layer(view) }));
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 2, { smooth_sampler, sunlight }));
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 3, { smooth_sampler, scattered }));
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_UNIFORM_BUFFER, 4, { buffer }));
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_IMAGE, 5, { own_picture(scene_buffers, before_name, RenderingDevice::DATA_FORMAT_R16G16B16A16_SFLOAT, view) }));
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 6, { exact_sampler, own_picture(scene_buffers, before_depth_name, RenderingDevice::DATA_FORMAT_R32_SFLOAT, view) }));
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_STORAGE_BUFFER, 7, { decks ? grid.buffer : empty_grid }));
			const RID uniform_set = UniformSetCacheRD::get_cache(shader, 0, set);

			RID generation_set;
			if (decks) {
				TypedArray<Ref<RDUniform>> inputs;
				inputs.push_back(uniform(RenderingDevice::UNIFORM_TYPE_UNIFORM_BUFFER, 4, { buffer }));
				inputs.push_back(uniform(RenderingDevice::UNIFORM_TYPE_STORAGE_BUFFER, 7, { grid.buffer }));
				generation_set = UniformSetCacheRD::get_cache(grid_shader, 0, inputs);
			}
			const int64_t list = device->compute_list_begin();
			if (decks) {
				device->compute_list_bind_compute_pipeline(list, grid_pipeline);
				device->compute_list_bind_uniform_set(list, generation_set, 0);
				// Odd grid extents have one more node in the even parity.
				const uint32_t nx = phase < 0 ? columns : (columns + 1 - (phase & 1)) / 2;
				const uint32_t ny = phase < 0 ? rows : (rows + 1 - (phase >> 1)) / 2;
				last_phase = phase;
				rays_per_deck = nx * ny;
				active_decks = decks;
				device->compute_list_dispatch(list, (nx + 7) / 8, (ny + 7) / 8, decks);
				// Publish the fresh phase before the compositor gathers all four.
				device->compute_list_add_barrier(list);
			}
			device->compute_list_bind_compute_pipeline(list, pipeline);
			device->compute_list_bind_uniform_set(list, uniform_set, 0);
			// Match air_effect.glsl. The separate before pass still uses 8x8 groups.
			device->compute_list_dispatch(list, (size.x + 15) / 16, (size.y + 15) / 16, 1);
			device->compute_list_end();
		}
		draw_jets(device, scene_buffers->get_color_layer(view), scene_buffers->get_depth_layer(view), size,
				camera.translated_local(scene->get_view_eye_offset(view)), projection);
	}
}

void IgnAirEffect::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_jet", "id", "box", "strength", "reheat"), &IgnAirEffect::set_jet);
	ClassDB::bind_method(D_METHOD("remove_jet", "id"), &IgnAirEffect::remove_jet);
	ClassDB::bind_method(D_METHOD("reset_cloud_history"), &IgnAirEffect::reset_cloud_history);
	ClassDB::bind_method(D_METHOD("get_cloud_grid_stats"), &IgnAirEffect::get_cloud_grid_stats);
	ClassDB::bind_method(D_METHOD("set_storm", "strength", "source", "impact", "pulse"), &IgnAirEffect::set_storm);
	ClassDB::bind_method(D_METHOD("set_precipitation", "liquid", "frozen"), &IgnAirEffect::set_precipitation);
	ClassDB::bind_method(D_METHOD("set_rain", "intensity"), &IgnAirEffect::set_rain);
	ClassDB::bind_method(D_METHOD("set_steps", "steps"), &IgnAirEffect::set_steps);
	ClassDB::bind_method(D_METHOD("get_steps"), &IgnAirEffect::get_steps);
	ADD_PROPERTY(PropertyInfo(Variant::INT, "steps", PROPERTY_HINT_RANGE, "4,128"), "set_steps", "get_steps");
	ClassDB::bind_method(D_METHOD("set_glare", "glare"), &IgnAirEffect::set_glare);
	ClassDB::bind_method(D_METHOD("get_glare"), &IgnAirEffect::get_glare);
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "glare", PROPERTY_HINT_RANGE, "0,5000,1"), "set_glare", "get_glare");
}
