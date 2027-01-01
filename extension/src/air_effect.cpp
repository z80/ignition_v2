#include "air_effect.hpp"

#include <algorithm>
#include <godot_cpp/classes/rd_sampler_state.hpp>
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
constexpr uint32_t grid_pitch = 8, grid_steps = 24;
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
	for (const RID &rid : { smooth_sampler, exact_sampler, shader, grid_shader, grid_buffer, empty_grid }) { // The pipeline goes with the shader.
		if (rid.is_valid()) {
			device->free_rid(rid);
		}
	}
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
bool IgnAirEffect::prepare_grid(RenderingDevice *device, uint64_t bytes) {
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
	if (bytes > grid_capacity) {
		ERR_FAIL_COND_V(bytes > UINT32_MAX, false);
		const RID larger = device->storage_buffer_create(static_cast<uint32_t>(bytes));
		if (!larger.is_valid()) {
			WARN_PRINT_ONCE("Cannot allocate the volumetric cloud grid. Using layered clouds.");
			return false;
		}
		if (grid_buffer.is_valid()) {
			device->free_rid(grid_buffer);
		}
		grid_buffer = larger;
		grid_capacity = bytes;
	}
	return true;
}

void IgnAirEffect::_render_callback(int32_t type, RenderData *data) {
	if (type != EFFECT_CALLBACK_TYPE_POST_TRANSPARENT || !data) {
		return;
	}
	const std::lock_guard<std::mutex> lock(mutex);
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
	// Keep capacity through an ascent, but return it when leaving High.
	if (grid_buffer.is_valid() && std::none_of(planets.begin(), planets.end(), [](const AirForDrawing &p) { return p.near_volumes; })) {
		device->free_rid(grid_buffer);
		grid_buffer = RID();
		grid_capacity = 0;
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
	for (uint32_t view = 0; view < scene_buffers->get_view_count(); ++view) {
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
			constexpr double reach = 4.8;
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
				if (p.near_volumes && i < p.layer_count && i < 2 && layer.half_km > 0.0 && std::abs(delta[i]) < reach + layer.half_km) {
					volume[i] = true;
					++decks;
				}
			}
			const uint64_t bytes_needed = uint64_t(columns) * rows * decks * grid_steps * sizeof(uint32_t);
			if (decks && !prepare_grid(device, bytes_needed)) {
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
				four(layer.bias, volume[i] ? layer.half_km : 0.0, delta[i], volume[i] ? reach : 0.0);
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
			const PackedByteArray bytes = values.to_byte_array();
			if (used == buffers.size()) {
				buffers.push_back(device->uniform_buffer_create(bytes.size()));
			}
			const RID buffer = buffers[used++];
			device->buffer_update(buffer, 0, bytes.size(), bytes);

			TypedArray<Ref<RDUniform>> set;
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_IMAGE, 0, { scene_buffers->get_color_layer(view) }));
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 1, { exact_sampler, scene_buffers->get_depth_layer(view) }));
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 2, { smooth_sampler, sunlight }));
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 3, { smooth_sampler, scattered }));
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_UNIFORM_BUFFER, 4, { buffer }));
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_IMAGE, 5, { own_picture(scene_buffers, before_name, RenderingDevice::DATA_FORMAT_R16G16B16A16_SFLOAT, view) }));
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, 6, { exact_sampler, own_picture(scene_buffers, before_depth_name, RenderingDevice::DATA_FORMAT_R32_SFLOAT, view) }));
			set.push_back(uniform(RenderingDevice::UNIFORM_TYPE_STORAGE_BUFFER, 7, { decks ? grid_buffer : empty_grid }));
			const RID uniform_set = UniformSetCacheRD::get_cache(shader, 0, set);

			RID generation_set;
			if (decks) {
				TypedArray<Ref<RDUniform>> inputs;
				inputs.push_back(uniform(RenderingDevice::UNIFORM_TYPE_UNIFORM_BUFFER, 4, { buffer }));
				inputs.push_back(uniform(RenderingDevice::UNIFORM_TYPE_STORAGE_BUFFER, 7, { grid_buffer }));
				generation_set = UniformSetCacheRD::get_cache(grid_shader, 0, inputs);
			}
			const int64_t list = device->compute_list_begin();
			if (decks) {
				device->compute_list_bind_compute_pipeline(list, grid_pipeline);
				device->compute_list_bind_uniform_set(list, generation_set, 0);
				device->compute_list_dispatch(list, (columns + 7) / 8, (rows + 7) / 8, decks);
				// All nodes (including misses) must be ready before any tile reads them.
				device->compute_list_add_barrier(list);
			}
			device->compute_list_bind_compute_pipeline(list, pipeline);
			device->compute_list_bind_uniform_set(list, uniform_set, 0);
			// Match air_effect.glsl. The separate before pass still uses 8x8 groups.
			device->compute_list_dispatch(list, (size.x + 15) / 16, (size.y + 15) / 16, 1);
			device->compute_list_end();
		}
	}
}

void IgnAirEffect::_bind_methods() {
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
