#include "air_effect.hpp"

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
	for (const RID &rid : { smooth_sampler, exact_sampler, shader }) { // The pipeline goes with the shader.
		if (rid.is_valid()) {
			device->free_rid(rid);
		}
	}
}

void IgnAirEffect::set_planets(std::vector<AirForDrawing> value) {
	const std::lock_guard<std::mutex> lock(mutex);
	planets = std::move(value);
	if (shader_file.is_null() && !planets.empty()) {
		shader_file = ResourceLoader::get_singleton()->load(shader_path);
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
	return pipeline.is_valid();
}

void IgnAirEffect::_render_callback(int32_t type, RenderData *data) {
	if (type != EFFECT_CALLBACK_TYPE_POST_TRANSPARENT || !data) {
		return;
	}
	const std::lock_guard<std::mutex> lock(mutex);
	if (planets.empty() || !prepare()) {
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
	const Vector2i size = scene_buffers->get_internal_size();
	if (size.x == 0 || size.y == 0) {
		return;
	}
	const Transform3D camera = scene->get_cam_transform();
	const Basis to_view = camera.basis.orthonormalized().transposed();

	size_t used = 0;
	for (uint32_t view = 0; view < scene_buffers->get_view_count(); ++view) {
		const Projection projection = scene->get_view_projection(view);
		if (projection.columns[3][3] > 0.5) {
			continue; // Orthographic view of the editor.
		}
		// Depth = B / distance - A, as in no_far_limit.gdshaderinc.
		const double depth_a = projection.columns[2][2], depth_b = projection.columns[3][2];
		for (const AirForDrawing &p : planets) {
			const RID sunlight = server->texture_get_rd_texture(p.sunlight->get_rid());
			const RID scattered = server->texture_get_rd_texture(p.scattered->get_rid());
			if (!sunlight.is_valid() || !scattered.is_valid()) {
				continue;
			}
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
			four(sun_view.x, sun_view.y, sun_view.z, 0.0);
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
			const RID uniform_set = UniformSetCacheRD::get_cache(shader, 0, set);

			const int64_t list = device->compute_list_begin();
			device->compute_list_bind_compute_pipeline(list, pipeline);
			device->compute_list_bind_uniform_set(list, uniform_set, 0);
			device->compute_list_dispatch(list, (size.x + 7) / 8, (size.y + 7) / 8, 1);
			device->compute_list_end();
		}
	}
}

void IgnAirEffect::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_steps", "steps"), &IgnAirEffect::set_steps);
	ClassDB::bind_method(D_METHOD("get_steps"), &IgnAirEffect::get_steps);
	ADD_PROPERTY(PropertyInfo(Variant::INT, "steps", PROPERTY_HINT_RANGE, "4,128"), "set_steps", "get_steps");
	ClassDB::bind_method(D_METHOD("set_glare", "glare"), &IgnAirEffect::set_glare);
	ClassDB::bind_method(D_METHOD("get_glare"), &IgnAirEffect::get_glare);
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "glare", PROPERTY_HINT_RANGE, "0,500,0.1"), "set_glare", "get_glare");
}
