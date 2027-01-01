#include "world_view.hpp"

#include <algorithm>
#include <cstring>
#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/resource_loader.hpp>
#include <godot_cpp/classes/sphere_mesh.hpp>
#include <godot_cpp/classes/sub_viewport.hpp>
#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/classes/viewport.hpp>
#include <godot_cpp/classes/world3d.hpp>

using namespace godot;

namespace {

const char *surface_shader_path = "res://addons/ignition/shaders/planet_surface.gdshader";
const char *ground_shader_path = "res://addons/ignition/shaders/terrain_surface.gdshader";
const char *ground_colors_path = "res://addons/ignition/textures/ground_color.jpg";
const char *ground_surfaces_path = "res://addons/ignition/textures/ground_surface.jpg";
const char *sea_shader_path = "res://addons/ignition/shaders/sea_surface.gdshader";
constexpr double degree = ign::pi / 180.0;

Vector3 to_godot(const ign::Vec3 &v) { return Vector3(v.x, v.y, v.z); }
ign::Vec3 to_core(const Vector3 &v) { return { v.x, v.y, v.z }; }
Basis to_basis(const ign::Quat &q) { return Basis(Quaternion(q.x, q.y, q.z, q.w)); }

// One sample for the directional light on nearby Godot materials. Keep this
// filtered sample in step with noise.gdshaderinc and cloud_field.gdshaderinc.
// Reading the shader back would stall the renderer every frame.
Vector3 cloud_gradient(uint32_t x, uint32_t y, uint32_t z) {
	x = x * 1664525u + 1013904223u;
	y = y * 1664525u + 1013904223u;
	z = z * 1664525u + 1013904223u;
	x += y * z;
	y += z * x;
	z += x * y;
	x ^= x >> 16;
	y ^= y >> 16;
	z ^= z >> 16;
	x += y * z;
	y += z * x;
	z += x * y;
	return Vector3(x >> 8, y >> 8, z >> 8) / 8388608.0f - Vector3(1, 1, 1);
}

float cloud_noise(const Vector3 &p) {
	const Vector3i cell(p.floor());
	const Vector3 f = p - p.floor();
	const auto fade = [](float x) { return x * x * x * (x * (x * 6 - 15) + 10); };
	const Vector3 w(fade(f.x), fade(f.y), fade(f.z));
	float result = 0.5f;
	for (int i = 0; i < 8; ++i) {
		const int x = i & 1, y = (i >> 1) & 1, z = i >> 2;
		const Vector3 gradient = cloud_gradient(cell.x + x, cell.y + y, cell.z + z);
		const float weight = (x ? w.x : 1 - w.x) * (y ? w.y : 1 - w.y) * (z ? w.z : 1 - w.z);
		result += 0.8f * weight * gradient.dot(f - Vector3(x, y, z));
	}
	return std::clamp(result, 0.0f, 1.0f);
}

Vector3 cloud_bend(const Vector3 &p) {
	const Vector3 region = p * 0.075f;
	return Vector3(cloud_noise(region), cloud_noise(Vector3(region.y, region.z, region.x) + Vector3(8, 8, 8)),
			cloud_noise(Vector3(region.z, region.x, region.y) - Vector3(2, 2, 2)));
}

// Same filtered footprint for surface shadows and the overhead weather sample.
float local_cloud_field(const CloudLayer &cloud, const Vector3 &hit) {
	Vector3 p = cloud.to_cloud.xform(hit) / cloud.size_km + cloud_gradient(cloud.seed, 3, 7) * 41.0f;
	const Vector3 region = p * 0.075f;
	const Vector3 bend = cloud_bend(p);
	float field = 0.78f * (cloud_noise(region * 0.43f + bend) - 0.5f);
	p += bend * 4.0f;
	p.y *= 1.55f;
	float weight = 0.69f;
	for (float width = 0.06f; width < 1.2f; width *= 2.07f) {
		field += weight * (1.0f - Math::smoothstep(0.3f, 1.2f, width)) * (cloud_noise(p) - 0.5f);
		p = Vector3(p.y, p.z, p.x) * 2.07f + Vector3(2.7f, 13.4f, -3.1f);
		weight *= 0.64f;
	}
	return field + float(cloud.bias);
}

float local_cloud_light(const AirForDrawing &air, const CloudLayer &cloud, double height, double sun_up) {
	const double nominal = cloud.height_km * 1000.0;
	if (nominal <= 0.0 || height >= nominal + cloud.amplitude_km * 1000.0 || sun_up <= 0.0) {
		return 1.0f;
	}
	const double r = air.air.radius + height, b = r * sun_up;
	double layer = nominal;
	Vector3 hit;
	// Same bounds as layer_light in planet_light.gdshaderinc. Fade in the
	// second correction at low sun or near the deck, never snap between hits.
	const double bound = cloud.amplitude_km * std::sqrt(std::max(0.0, 1.0 - sun_up * sun_up)) / (cloud.size_km * sun_up);
	const double clearance = nominal - height - 1000.0 * cloud.amplitude_km;
	const double refine = std::max(Math::smoothstep(0.024, 0.040, bound), 1.0 - Math::smoothstep(100.0, 200.0, clearance));
	for (int i = 0; i < 3; ++i) {
		const double c = std::max(0.0, layer - height) * (r + air.air.radius + layer);
		const double distance = c / (std::sqrt(b * b + c) + b);
		hit = to_godot((air.up * r + air.to_sun * distance).normalized() * ((air.air.radius + nominal) * 0.001));
		if (i == 2 || (i == 1 && refine <= 0.0) || cloud.amplitude_km <= 0.0) {
			break;
		}
		const double corrected = nominal + 1000.0 * cloud.offset_at(hit);
		layer = i == 0 ? corrected : layer + refine * (corrected - layer);
	}
	const float strength = Math::smoothstep(0.0f, 0.12f, float(sun_up)) * Math::smoothstep(0.0f, 100.0f, float(layer - height));
	return 1.0f - 0.65f * strength * Math::smoothstep(-0.045f, 0.19f, local_cloud_field(cloud, hit));
}

Basis moisture_frame(double time, double radius) {
	return Basis(Vector3(0, 1, 0), -std::fmod(time * 4.0 / radius, 2.0 * ign::pi));
}

// Drifts are rotations in body coordinates. Only bounded phases reach the GPU,
// so pausing, switching frames or jumping the clock never resets the pattern.
void set_cloud_layers(AirForDrawing &air, const IgnAirDef &def, const Basis &to_body, double time, int quality) {
	const double ceiling = def.get_thickness_km();
	const double size = std::max(0.1, def.get_cloud_size_km());
	const int seed = std::clamp(def.get_cloud_seed(), 0, 65535);
	double previous = 0.0;
	const auto add = [&](int index, double altitude, double half, double scale, double speed, Vector3 pole, double bias) {
		if (altitude <= previous || altitude >= ceiling) {
			return;
		}
		CloudLayer &layer = air.layers[index];
		const double angle = time * speed / (air.air.radius + altitude * 1000.0);
		const double rotation = -std::fmod(angle, 2.0 * ign::pi);
		layer.to_cloud = Basis(pole.normalized(), rotation) * to_body;
		if (air.near_volumes && index < 2) {
			layer.drift = ign::Quat::from_axis_angle(to_core(pole), rotation);
		}
		layer.height_km = altitude;
		layer.half_km = std::clamp(half, 0.0, ceiling - altitude);
		layer.size_km = size * scale;
		layer.seed = seed + 101 * index;
		layer.bias = bias;
		layer.cirrus = index == 2;
		const double amplitudes[] = { def.get_cloud_relief_km(), def.get_cloud_bank_relief_km(), def.get_cloud_cirrus_relief_km() };
		constexpr double wavelengths[] = { 10.0, 25.0, 40.0 };
		layer.wavelength_km = wavelengths[index];
		// Bound custom decks by sea level, the atmosphere and the preceding deck.
		const double bottom = air.layer_count > 0 ? previous + air.layers[air.layer_count - 1].amplitude_km : 0.0;
		layer.amplitude_km = std::max(0.0, std::min({ amplitudes[index], altitude - bottom, ceiling - altitude - layer.half_km }));
		previous = altitude;
		air.layer_count = index + 1;
	};
	add(0, def.get_cloud_height_km(), def.get_cloud_thickness_km() * 0.5, 1.0, def.get_cloud_speed(), Vector3(0, 1, 0), 0.0);
	if (quality < 2 || air.layer_count == 0) {
		return;
	}
	// Keep the low deck fixed between qualities. Higher banks slowly gather and
	// disperse; cirrus is thinner and travels across the other wind directions.
	const double phase = time * 0.001 + seed;
	air.layers[1].height_km = 0.0;
	add(1, def.get_cloud_bank_km(), 0.36, 2.6, def.get_cloud_bank_speed(), Vector3(0.36, 1, -0.29),
			-0.145 + 0.095 * std::sin(phase) + 0.045 * std::sin(0.37 * phase));
	add(2, def.get_cloud_cirrus_km(), 0.12, 1.65, def.get_cloud_cirrus_speed(), Vector3(-0.55, 1, 0.35),
			-0.025 + 0.06 * std::sin(phase * 0.63));
}

Ref<ImageTexture> to_texture(const ign::AirTable &table) {
	PackedFloat32Array values;
	values.resize(table.width * table.height * 4);
	float *w = values.ptrw();
	for (const ign::Vec3 &v : table.data) {
		*w++ = v.x;
		*w++ = v.y;
		*w++ = v.z;
		*w++ = 1.0f;
	}
	const Ref<Image> image = Image::create_from_data(table.width, table.height, false, Image::FORMAT_RGBAF, values.to_byte_array());
	image->convert(Image::FORMAT_RGBAH);
	return ImageTexture::create_from_image(image);
}

Vector4 per_km(const ign::Vec3 &v, double last) { return Vector4(v.x * 1000.0, v.y * 1000.0, v.z * 1000.0, last); }

} // namespace

// Match cloud_offset in cloud_field.gdshaderinc. The smaller wave is the
// dominant coverage octave, not an independent pattern sliding across it.
float CloudLayer::offset_at(const Vector3 &nominal_point_km) const {
	if (amplitude_km <= 0.0) {
		return 0.0f;
	}
	const Vector3 point = to_cloud.xform(nominal_point_km);
	const float broad = cloud_noise(point / wavelength_km + cloud_gradient(seed, 5, 11) * 29.0f) - 0.5f;
	Vector3 p = point / size_km + cloud_gradient(seed, 3, 7) * 41.0f;
	if (cirrus) {
		p *= 0.53f;
	} else {
		p += cloud_bend(p) * 4.0f;
		p.y *= 1.55f;
	}
	const float shape = 1.6f * broad + 0.65f * (cloud_noise(p) - 0.5f);
	return float(amplitude_km) * (2.0f * Math::smoothstep(-0.68f, 0.68f, shape) - 1.0f);
}

// --- Definition and appearance

void IgnWorldView::set_system(const Ref<IgnSystemDef> &value) {
	const Callable changed(this, "_definition_changed");
	if (definition.is_valid() && definition->is_connected("changed", changed)) {
		definition->disconnect("changed", changed);
	}
	definition = value;
	if (definition.is_valid() && !definition->is_connected("changed", changed)) {
		definition->connect("changed", changed);
	}
	definition_changed();
}

void IgnWorldView::definition_changed() {
	if (is_node_ready()) {
		rebuild();
	}
	notify_property_list_changed();
	update_configuration_warnings();
}

void IgnWorldView::set_showers(bool value) {
	if (showers != value) {
		showers = value;
		refresh();
	}
}

void IgnWorldView::set_cloud_shadows(bool value) {
	if (cloud_shadows != value) {
		cloud_shadows = value;
		refresh();
	}
}

void IgnWorldView::set_clouds(bool value) {
	set_cloud_quality(value ? std::max(cloud_quality, 1) : 0);
}

void IgnWorldView::set_cloud_quality(int value) {
	value = std::clamp(value, 0, 3);
	if (cloud_quality != value) {
		cloud_quality = value;
		refresh();
	}
}

void IgnWorldView::set_air_effect(const Ref<IgnAirEffect> &value) {
	air_effect = value;
	if (air_effect.is_valid()) {
		air_effect->reset_cloud_history();
	}
	refresh();
	update_configuration_warnings();
}

void IgnWorldView::set_sky(const Ref<ShaderMaterial> &value) {
	sky = value;
	refresh();
}

void IgnWorldView::set_environment(const Ref<Environment> &value) {
	environment = value;
	refresh();
}

void IgnWorldView::set_exposure(double value) {
	exposure = value;
	refresh();
}

IgnWorldView::~IgnWorldView() = default;

void IgnWorldView::_ready() {
	set_process(true);
	set_physics_process(true);
	rebuild();
}

int IgnWorldView::index_of(const StringName &id) const {
	return star_system.is_null() ? -1 : star_system->core().find(String(id).utf8().get_data());
}

void IgnWorldView::rebuild() {
	if (air_effect.is_valid()) {
		air_effect->reset_cloud_history();
	}
	if (!sun) {
		// After a hot reload the drawing nodes of the previous build are still there.
		const TypedArray<Node> visible_children = get_children(false);
		const TypedArray<Node> all_children = get_children(true);
		for (int i = 0; i < all_children.size(); ++i) {
			if (!visible_children.has(all_children[i])) {
				Object::cast_to<Node>(all_children[i])->queue_free();
			}
		}
		sun = memnew(DirectionalLight3D);
		sun->set_shadow(true);
		sun->set_param(Light3D::PARAM_SHADOW_MAX_DISTANCE, 200.0);
		sun->set_shadow_mode(DirectionalLight3D::SHADOW_PARALLEL_4_SPLITS);
		sun->set_param(Light3D::PARAM_SHADOW_BLUR, 0.8);
		sun->set_param(Light3D::PARAM_SHADOW_BIAS, 0.03);
		sun->set_param(Light3D::PARAM_SHADOW_NORMAL_BIAS, 0.6);
		add_child(sun, false, INTERNAL_MODE_BACK);
	}
	std::vector<Drawn> before = std::move(bodies);
	bodies.clear();
	const bool first = star_system.is_null();
	const StringName old_reference = first ? body : get_reference();
	star_system.unref();
	if (definition.is_valid()) {
		star_system = IgnStarSystem::create(definition);
	}
	if (star_system.is_valid() && star_system->core().size() > 0) {
		const ign::System &core = star_system->core();
		const Ref<Shader> shader = ResourceLoader::get_singleton()->load(surface_shader_path);
		Ref<SphereMesh> mesh;
		mesh.instantiate();
		mesh->set_radius(1.0);
		mesh->set_height(2.0);
		SurfaceView::HullCache hulls;
		const TypedArray<IgnBodyDef> defs = definition->get_bodies();
		for (int i = 0; i < core.size(); ++i) {
			const ign::Body &b = core.body(i);
			Ref<IgnBodyDef> def;
			for (int k = 0; k < defs.size(); ++k) {
				const Ref<IgnBodyDef> candidate = defs[k];
				if (candidate.is_valid() && String(candidate->get_id()) == String::utf8(b.id.c_str())) {
					def = candidate;
				}
			}
			Drawn d;
			d.material.instantiate();
			d.material->set_shader(shader);
			d.material->set_shader_parameter("radius", b.radius);
			d.material->set_shader_parameter("shines", b.parent < 0);
			d.material->set_shader_parameter("color", def->get_color());
			d.material->set_shader_parameter("sea_color", def->get_sea_color());
			d.material->set_shader_parameter("sea_share", def->get_sea_share());
			d.material->set_shader_parameter("seed", i * 13.7);
			if (def->get_air().is_valid()) {
				d.has_air = true;
				d.atmosphere = def->get_air();
				d.air_density = def->get_air()->get_density();
				d.air.air = def->get_air()->to_core(b.radius);
				// The tables take a moment; keep them if this air did not change.
				const auto same = std::find_if(before.begin(), before.end(), [&](const Drawn &old) {
					return old.has_air && std::memcmp(&old.air.air, &d.air.air, sizeof(ign::Air)) == 0;
				});
				if (same != before.end()) {
					d.air = same->air;
					d.tables = same->tables;
				} else {
					d.tables = ign::calculate(d.air.air);
					d.air.sunlight = to_texture(d.tables.sunlight);
					d.air.scattered = to_texture(d.tables.scattered);
					d.air.skylight = to_texture(d.tables.skylight);
				}
				d.material->set_shader_parameter("air_thickness", d.air.air.thickness * 0.001);
				d.material->set_shader_parameter("sunlight", d.air.sunlight);
				d.material->set_shader_parameter("skylight", d.air.skylight);
			}
			const auto add_sphere = [&](const Ref<ShaderMaterial> &material) {
				MeshInstance3D *node = memnew(MeshInstance3D);
				node->set_mesh(mesh);
				node->set_material_override(material);
				node->set_cast_shadows_setting(GeometryInstance3D::SHADOW_CASTING_SETTING_OFF);
				RenderingServer::get_singleton()->instance_set_ignore_culling(node->get_instance(), true);
				add_child(node, false, INTERNAL_MODE_BACK);
				return node;
			};
			d.node = add_sphere(d.material);
			const Ref<IgnTerrainDef> terrain = def->get_terrain();
			if (terrain.is_valid()) {
				const auto prepare = [&](const char *path) {
					Ref<ShaderMaterial> material;
					material.instantiate();
					material->set_shader(ResourceLoader::get_singleton()->load(path));
					material->set_shader_parameter("radius", b.radius);
					material->set_shader_parameter("seed", i * 13.7);
					if (d.has_air) {
						material->set_shader_parameter("air_thickness", d.air.air.thickness * 0.001);
						material->set_shader_parameter("sunlight", d.air.sunlight);
						material->set_shader_parameter("skylight", d.air.skylight);
					}
					return material;
				};
				auto shape = b.surface ? b.surface : std::make_shared<const ign::Terrain>(terrain->to_core(b.radius));
				const auto dust_marks = terrain->dust_marks(b.radius);
				if (shape->shape.enabled()) {
					d.node->set_mesh(TerrainView::coarse_mesh(*shape));
					d.material->set_shader(ResourceLoader::get_singleton()->load("res://addons/ignition/shaders/map_body.gdshader"));
					d.material->set_shader_parameter("shaped", true);
					d.material->set_shader_parameter("in_sky", true);
					d.material->set_shader_parameter("smallest_radius", 0.9);
					d.material->set_shader_parameter("ground_color", terrain->get_ground_color());
					d.material->set_shader_parameter("rock_color", terrain->get_rock_color());
					d.material->set_shader_parameter("dust_marks", dust_marks);
				}
				for (const Drawn &old : before) {
					if (old.id == b.id && !old.dug.empty()) {
						d.dug = old.dug;
						shape = shape->with_dug(d.dug);
					}
				}
				// Keep what is already built.
				for (Drawn &old : before) {
					if (old.terrain && old.id == b.id && old.terrain->get_terrain().radius == b.radius) {
						d.terrain = std::move(old.terrain);
						d.ground_material = old.ground_material;
						d.wet = old.wet;
						d.terrain->change(shape);
						if (!d.has_air) {
							d.ground_material->set_shader_parameter("air_thickness", 0.0);
						}
					}
				}
				if (!d.terrain) {
					d.ground_material = prepare(ground_shader_path);
					d.terrain = std::make_unique<TerrainView>(shape, get_world_3d()->get_scenario(), d.ground_material->get_rid());
				} else if (d.has_air) {
					d.ground_material->set_shader_parameter("air_thickness", d.air.air.thickness * 0.001);
					d.ground_material->set_shader_parameter("sunlight", d.air.sunlight);
					d.ground_material->set_shader_parameter("skylight", d.air.skylight);
				}
				d.ground_material->set_shader_parameter("shaped", shape->shape.enabled());
				d.ground_material->set_shader_parameter("dust_marks", dust_marks);
				d.ground_material->set_shader_parameter("ground_color", terrain->get_ground_color());
				d.ground_material->set_shader_parameter("dry_color", terrain->get_dry_color());
				d.ground_material->set_shader_parameter("rock_color", terrain->get_rock_color());
				d.ground_material->set_shader_parameter("shore_color", terrain->get_shore_color());
				d.ground_material->set_shader_parameter("snow_color", terrain->get_snow_color());
				d.ground_material->set_shader_parameter("pictures",
						Vector4(terrain->get_ground_material(), terrain->get_dry_material(), terrain->get_rock_material(), terrain->get_shore_material()));
				d.ground_material->set_shader_parameter("more_pictures", Vector2(terrain->get_snow_material(), terrain->get_scree_material()));
				d.ground_material->set_shader_parameter("ground_colors", ResourceLoader::get_singleton()->load(ground_colors_path));
				d.ground_material->set_shader_parameter("ground_surfaces", ResourceLoader::get_singleton()->load(ground_surfaces_path));
				d.ground_material->set_shader_parameter("rock_height", terrain->get_rock_height());
				d.ground_material->set_shader_parameter("snow_height", terrain->get_snow_height());
				d.ground_material->set_shader_parameter("ice_latitude", Vector2(terrain->get_north_ice_latitude(), terrain->get_south_ice_latitude()));
				d.ground_material->set_shader_parameter("sea", terrain->get_sea());
				for (Drawn &old : before) {
					if (old.surface && old.id == b.id) {
						d.surface = std::move(old.surface);
					}
				}
				if (!terrain->get_things().is_empty() || d.surface) {
					if (!d.surface) {
						d.surface = std::make_unique<SurfaceView>(get_world_3d()->get_scenario(), d.terrain->share_workers());
					}
					d.surface->set_rules(terrain->get_things(), shape, things_reach, hulls);
					const ShaderMaterial &from = **d.ground_material;
					for (const char *name : { "radius", "seed", "ground_color", "dry_color", "rock_color", "shore_color", "snow_color", "pictures", "more_pictures",
								 "ground_colors", "ground_surfaces", "rock_height", "snow_height" }) {
						d.surface->set_material_value(name, from.get_shader_parameter(name));
					}
					d.surface->set_material_value("sea", terrain->get_sea());
				}
				if (!terrain->get_sea()) {
					d.ground_material->set_shader_parameter("draws_water", false);
				} else {
					d.ground_material->set_shader_parameter("sea_color", def->get_sea_color());
					d.sea_material = prepare(sea_shader_path);
					d.sea_material->set_shader_parameter("sea_color", def->get_sea_color());
					d.sea = add_sphere(d.sea_material);
				}
			}
			d.id = b.id;
			bodies.push_back(std::move(d));
		}
	}
	for (const Drawn &old : before) {
		old.node->queue_free();
		if (old.sea) {
			old.sea->queue_free();
		}
	}
	if (first || Engine::get_singleton()->is_editor_hint() || index_of(old_reference) < 0) {
		place_again();
	} else {
		reference = index_of(old_reference);
		refresh();
	}
}

// --- Place and time

void IgnWorldView::set_time_days(double value) {
	clock.set(value * 86400.0);
	refresh();
}

void IgnWorldView::set_time_warp(double value) {
	time_warp = value;
}

void IgnWorldView::_process(double delta) {
	if (time_warp != 0.0) {
		clock.advance(delta * time_warp);
		refresh();
	}
	update_terrain();
	update_solid();
}

void IgnWorldView::keep_solid_near(Node3D *node, double reach) {
	ERR_FAIL_NULL(node);
	const uint64_t id = node->get_instance_id();
	heavy.erase(std::remove_if(heavy.begin(), heavy.end(), [&](const auto &entry) { return entry.first == id; }), heavy.end());
	if (reach > 0.0) {
		heavy.push_back({ id, reach });
	}
}

std::vector<ign::Vec3> IgnWorldView::heavy_places() {
	std::vector<ign::Vec3> out;
	for (const auto &entry : heavy) {
		const Node3D *node = Object::cast_to<Node3D>(ObjectDB::get_instance(entry.first));
		if (node && node->is_inside_tree()) {
			out.push_back(to_planet(node->get_global_position()));
		}
	}
	if (!out.empty()) {
		bodies[reference].surface->add_loose_places(out); // Stones push stones.
	}
	return out;
}

void IgnWorldView::_physics_process(double delta) {
	if (!bodies.empty() && bodies[reference].surface) {
		bodies[reference].surface->physics(delta);
	}
}

bool IgnWorldView::push(const RID &body, const Vector3 &at, const Vector3 &velocity, double strongest) {
	if (bodies.empty() || !bodies[reference].surface) {
		return false;
	}
	SurfaceView &surface = *bodies[reference].surface;
	double mass = 0.0;
	Vector3 now;
	if (!surface.is_movable(body, &mass, &now) || velocity.length() < 0.05) {
		return false;
	}
	const Vector3 way = velocity.normalized();
	const double faster = velocity.length() - now.dot(way);
	if (faster <= 0.0) {
		return true;
	}
	// Too heavy to overcome the friction: stays part of the ground.
	const ign::Body &here = star_system->core().body(reference);
	const double gravity = here.mu / (here.radius * here.radius);
	if (now.length_squared() == 0.0 && strongest / mass < 0.7 * gravity * get_physics_process_delta_time()) {
		return false;
	}
	// Until it is as fast as whoever pushes it, but not beyond his strength.
	return surface.push(body, at, way * std::min(faster * mass, strongest));
}

void IgnWorldView::apply_dug(Drawn &d) {
	if (!d.terrain) {
		return;
	}
	const std::shared_ptr<const ign::Terrain> before = d.terrain->share_terrain(), after = before->with_dug(d.dug);
	std::vector<ign::TerrainTree::Area> areas;
	TerrainView::find_changes(*before, *after, areas);
	d.terrain->change(after);
	if (d.surface) {
		d.surface->set_terrain(after, areas);
	}
}

bool IgnWorldView::dig(const StringName &body_id, double latitude_deg, double longitude_deg, double size, double depth, double soot) {
	const int index = index_of(body_id);
	if (index < 0 || !bodies[index].terrain || size <= 0.0) {
		return false;
	}
	Drawn &d = bodies[index];
	const double lat = latitude_deg * degree, lon = longitude_deg * degree, radius = star_system->core().body(index).radius;
	const ign::Vec3 direction(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon));
	if (d.sea && d.terrain->get_terrain().ground(direction) < 0.0) {
		return false;
	}
	ign::TerrainStamp fresh;
	fresh.kind = ign::TerrainStamp::Kind::Crater;
	fresh.direction = direction;
	fresh.size = size;
	fresh.height = depth;
	fresh.roughness = 0.35;
	fresh.soot = std::clamp(soot, 0.0, 1.0);
	fresh.keeps_free = true;
	fresh.seed = static_cast<uint32_t>(d.dug.size()) * 7919u + 13u;
	ign::TerrainStamp *near = nullptr;
	double nearest = 1e30;
	for (ign::TerrainStamp &old : d.dug) {
		const double away = (old.direction - direction).length() * radius;
		if (away < 0.75 * std::max(old.size, size) && away < nearest) {
			nearest = away;
			near = &old;
		}
	}
	if (!near) {
		d.dug.push_back(fresh);
	} else {
		// The volumes add up. A crater cannot become deeper than a hole in sand can be.
		const auto volume = [](const ign::TerrainStamp &s) { return s.size * s.size * s.height; };
		const double before = volume(*near), more = volume(fresh), all = before + more;
		const ign::TerrainStamp old = *near;
		near->soot = std::max(old.soot, fresh.soot);
		if (all > 0.0) {
			const double steep = (old.height / old.size * before + depth / size * more) / all;
			near->size = std::max(std::cbrt(all / std::max(steep, 0.05)), 1.0);
			near->height = near->size * steep;
			near->direction = (old.direction * before + direction * more).normalized();
		} else {
			near->size = std::max(old.size, size);
		}
		if (std::abs(near->size - old.size) < 0.004 * old.size && near->soot - old.soot < 0.05) {
			return false; // Nobody would see it.
		}
	}
	apply_dug(d);
	return true;
}

Array IgnWorldView::get_craters(const StringName &body_id) const {
	Array out;
	const int index = index_of(body_id);
	if (index >= 0) {
		for (const ign::TerrainStamp &s : bodies[index].dug) {
			const ign::Vec3 p = s.direction;
			out.push_back(Array::make(std::asin(std::clamp(p.y, -1.0, 1.0)) / degree, std::atan2(-p.z, p.x) / degree, s.size, s.height, s.soot));
		}
	}
	return out;
}

Dictionary IgnWorldView::get_changes() const {
	Dictionary out;
	for (const Drawn &d : bodies) {
		Dictionary changes;
		if (d.surface) {
			changes = d.surface->get_changes();
		}
		if (!d.dug.empty()) {
			Array craters;
			for (const ign::TerrainStamp &s : d.dug) {
				craters.push_back(Array::make(s.direction.x, s.direction.y, s.direction.z, s.size, s.height, s.soot, static_cast<int64_t>(s.seed)));
			}
			changes["craters"] = craters;
		}
		if (!changes.is_empty()) {
			out[String::utf8(d.id.c_str())] = changes;
		}
	}
	return out;
}

void IgnWorldView::set_changes(const Dictionary &value) {
	for (Drawn &d : bodies) {
		Dictionary changes = Dictionary(value.get(String::utf8(d.id.c_str()), Dictionary())).duplicate();
		const Array craters = changes.get("craters", Array());
		changes.erase("craters");
		std::vector<ign::TerrainStamp> dug;
		for (int i = 0; i < craters.size(); ++i) {
			const Array c = craters[i];
			if (c.size() < 7) {
				continue;
			}
			ign::TerrainStamp s;
			s.kind = ign::TerrainStamp::Kind::Crater;
			s.direction = ign::Vec3(c[0], c[1], c[2]).normalized();
			s.size = c[3];
			s.height = c[4];
			s.soot = c[5];
			s.seed = static_cast<uint32_t>(static_cast<int64_t>(c[6]));
			s.roughness = 0.35;
			s.keeps_free = true;
			dug.push_back(s);
		}
		if (!dug.empty() || !d.dug.empty()) {
			d.dug = std::move(dug);
			apply_dug(d);
		}
		if (d.surface) {
			d.surface->set_changes(changes);
		}
	}
}

Array IgnWorldView::get_things_near(const Vector3 &point, double reach) const {
	return bodies.empty() || !bodies[reference].surface ? Array() : bodies[reference].surface->get_near(to_planet(point), reach);
}

int IgnWorldView::get_thing_count() const {
	return bodies.empty() || !bodies[reference].surface ? 0 : static_cast<int>(bodies[reference].surface->get_count());
}

int IgnWorldView::get_loose_count() const {
	return bodies.empty() || !bodies[reference].surface ? 0 : bodies[reference].surface->get_loose_count();
}

void IgnWorldView::update_solid() {
	std::vector<TerrainSolid::Point> points;
	for (size_t i = heavy.size(); i-- > 0;) {
		const Node3D *node = Object::cast_to<Node3D>(ObjectDB::get_instance(heavy[i].first));
		if (!node) {
			heavy.erase(heavy.begin() + static_cast<std::ptrdiff_t>(i));
		} else if (node->is_inside_tree() && !bodies.empty()) {
			points.push_back({ to_planet(node->get_global_position()), heavy[i].second });
		}
	}
	if (!points.empty() && bodies[reference].surface) {
		std::vector<ign::Vec3> stones;
		bodies[reference].surface->add_loose_places(stones);
		for (const ign::Vec3 &place : stones) {
			points.push_back({ place, 3.0 });
		}
	}
	if (points.empty() || bodies.empty() || !bodies[reference].terrain) {
		solid.reset();
		return;
	}
	const TerrainView &view = *bodies[reference].terrain;
	if (!solid) {
		solid = std::make_unique<TerrainSolid>(view.share_workers());
	}
	const ign::Quat body_axes = star_system->core().orientation(reference, clock.time());
	const ign::Vec3 origin = turning ? position : body_axes.conjugate() * position;
	const ign::Quat to_world = turning ? axes.conjugate() : axes.conjugate() * body_axes;
	solid->update(view.share_terrain(), points, origin, to_world, get_world_3d()->get_space(), get_instance_id());
}

bool IgnWorldView::is_solid_near(Node3D *node) const {
	ERR_FAIL_NULL_V(node, false);
	for (const auto &entry : heavy) {
		if (entry.first == node->get_instance_id()) {
			return solid && !bodies.empty() && solid->is_ready({ to_planet(node->get_global_position()), std::min(entry.second, 4.0) });
		}
	}
	return false;
}

Vector3 IgnWorldView::get_vertical(const Vector3 &point) const {
	return bodies.empty() ? Vector3(0, 1, 0) : to_godot(axes.conjugate() * (position + axes * to_core(point)).normalized());
}

double IgnWorldView::get_height_of(const Vector3 &point) const {
	return bodies.empty() ? point.y : (position + axes * to_core(point)).length() - star_system->core().body(reference).radius;
}

bool IgnWorldView::has_sea() const { return !bodies.empty() && bodies[reference].sea != nullptr; }

void IgnWorldView::move_origin(const Vector3 &offset) {
	if (bodies.empty()) {
		return;
	}
	position += axes * to_core(offset);
	if (bodies[reference].surface) {
		bodies[reference].surface->shift(offset);
	}
	emit_signal("origin_moved", offset); // First the things, then the ground that follows them.
	refresh();
	// At once, so that nothing is seen or touched at the old place.
	update_terrain();
	update_solid();
}

Camera3D *IgnWorldView::find_camera() const {
	Object *editor = Engine::get_singleton()->is_editor_hint() ? Engine::get_singleton()->get_singleton("EditorInterface") : nullptr;
	if (editor) {
		const Viewport *viewport = Object::cast_to<Viewport>(editor->call("get_editor_viewport_3d", 0));
		return viewport ? viewport->get_camera_3d() : nullptr;
	}
	return get_viewport() ? get_viewport()->get_camera_3d() : nullptr;
}

void IgnWorldView::update_terrain(const ign::Vec3 *arrival) {
	const Camera3D *camera = bodies.empty() ? nullptr : find_camera();
	const uint64_t camera_id = camera ? camera->get_instance_id() : 0;
	if (camera_id != last_camera) {
		last_camera = camera_id;
		if (air_effect.is_valid()) {
			air_effect->reset_cloud_history();
		}
	}
	if (!camera) {
		return;
	}
	terrain_outdated = false;
	const Vector2 size = camera->get_viewport()->get_visible_rect().size;
	TerrainView::Eye eye;
	eye.position = camera->get_global_position();
	eye.far = camera->get_far();
	eye.pixels_per_radian = 0.5 * size.y / Math::tan(0.5 * Math::deg_to_rad(MAX(static_cast<double>(camera->get_fov()), 1.0)));
	const ign::System &core = star_system->core();
	const double time = clock.time();
	const ign::Quat from_fixed = to_fixed().conjugate();
	const ign::Vec3 here = fixed_position();
	for (int i = 0; i < core.size(); ++i) {
		Drawn &d = bodies[i];
		if (!d.terrain) {
			continue;
		}
		const bool exact = i == reference && turning; // Then nothing changes while standing still.
		const ign::Vec3 origin = exact ? position : core.orientation(i, time).conjugate() * (here - core.relative(i, reference, time).r);
		const ign::Quat to_world = exact ? axes.conjugate() : from_fixed * core.orientation(i, time);
		const double pixels = core.body(i).radius / std::max(origin.length(), 1.0) * eye.pixels_per_radian;
		if (pixels > 3.0) {
			eye.arrival = i == reference ? arrival : nullptr;
			// From far away a planet needs only a few cubes, so they can be finer: otherwise the
			// flat triangles are seen in the air above them.
			const double above = std::max(origin.length() - core.body(i).radius, 0.0) / core.body(i).radius;
			d.terrain->update(origin, to_world, eye, pixels_per_cell / (1.0 + std::min(above, 1.5)), d.sea && above < 0.012 ? -30.0 : -1e30);
		}
		if (d.surface) {
			if (i == reference) {
				SurfaceView::Frame frame;
				frame.origin = origin;
				frame.to_world = to_world;
				frame.eye = origin + to_world.conjugate() * to_core(eye.position);
				const double eye_height = frame.eye.length() - core.body(i).radius;
				frame.eye_height = eye_height > d.terrain->get_terrain().highest() + 5000.0 ? eye_height : std::max(eye_height - ground_height(i, frame.eye.normalized()), 0.0);
				frame.gravity = core.body(i).mu / (core.body(i).radius * core.body(i).radius);
				frame.space = get_world_3d()->get_space();
				frame.owner = get_instance_id();
				d.surface->set_material_value("to_body", to_basis(to_world.conjugate()));
				const auto rest = [](double v) { return v - std::floor(v / 4096.0) * 4096.0; };
				d.surface->set_material_value("origin_pattern", Vector3(rest(origin.x), rest(origin.y), rest(origin.z)));
				d.surface->set_material_value("origin_up", to_godot(to_world * origin.normalized()));
				d.surface->set_material_value("origin_height", origin.length() - core.body(i).radius);
				d.surface->update(frame, heavy_places());
			} else {
				d.surface->hide();
			}
		}
		const bool shown = pixels > 3.0 && d.terrain->has_picture();
		if (!shown) {
			d.terrain->hide();
		}
		d.node->set_visible(!shown);
		if (d.sea) {
			// Depth of water is a small difference of large numbers. From high above, the graphics
			// card cannot calculate it any more, but the ground knows its height exactly.
			const ign::Vec3 looking = origin + to_world.conjugate() * to_core(eye.position);
			const bool high = looking.length() - core.body(i).radius > std::max(0.012 * core.body(i).radius, 15000.0);
			d.ground_material->set_shader_parameter("draws_water", high);
			d.sea->set_visible(shown && !high);
			const auto rest = [](double v) { return v - std::floor(v / 4096.0) * 4096.0; };
			d.sea_material->set_shader_parameter("origin_pattern", Vector3(rest(origin.x), rest(origin.y), rest(origin.z)));
			d.sea_material->set_shader_parameter("moment", std::fmod(Time::get_singleton()->get_ticks_msec() * 0.001, 4096.0));
		}
	}
}

double IgnWorldView::ground_height(int index, const ign::Vec3 &direction) const {
	const Drawn &d = bodies[index];
	const double ground = d.terrain ? d.terrain->get_terrain().ground(direction) : 0.0;
	return d.sea ? std::max(ground, 0.0) : ground;
}

ign::Vec3 IgnWorldView::to_planet(const Vector3 &point) const {
	const ign::Vec3 p = position + axes * to_core(point);
	return turning ? p : star_system->core().orientation(reference, clock.time()).conjugate() * p;
}

bool IgnWorldView::has_weather() const {
	return !bodies.empty() && bodies[reference].has_air && (bodies[reference].id == "home" || bodies[reference].id == "earth");
}

// Both local precipitation and recent rain sample the same rotating column.
// Evaluating another time here never rewinds the world or refreshes its geometry.
IgnWorldView::Weather IgnWorldView::weather_at(const ign::Vec3 &at, double time) const {
	const double radius = bodies[reference].air.air.radius;
	const double height = (at.length() - radius) * 0.001;
	const Vector3 up = to_godot(at.normalized());
	AirForDrawing weather;
	weather.air.radius = radius;
	set_cloud_layers(weather, **bodies[reference].atmosphere, Basis(), time, 2);
	const CloudLayer &low = weather.layers[0], &bank = weather.layers[1];
	const auto source = [&](const CloudLayer &layer) -> float {
		if (layer.height_km <= 0.0 || height >= layer.height_km + layer.amplitude_km) {
			return 0.0f;
		}
		const Vector3 hit = up * (radius * 0.001 + layer.height_km);
		const float field = local_cloud_field(layer, hit);
		const double half = std::max(0.05, layer.half_km);
		const double gap = layer.height_km - height;
		const float below = gap >= half + layer.amplitude_km ? 1.0f : float((gap + layer.offset_at(hit)) / half);
		return Math::smoothstep(0.045f, 0.28f, field) * Math::smoothstep(0.0f, 1.0f, below);
	};
	const float drizzle = source(low), shower = source(bank);
	// A broad, slower eastward moisture pattern, continuous at the date line.
	const Vector3 region = moisture_frame(time, radius).xform(up) * (radius * 0.001 / (4.0 * low.size_km));
	const float moisture = cloud_noise(region + cloud_gradient(low.seed, 9, 2) * 31.0f);
	const float wet = Math::smoothstep(0.41f, 0.69f, moisture);
	const float amount = wet * (0.30f * drizzle + 0.70f * shower);
	// Latitude and altitude proxy in degrees C, deliberately separate from vessel heating.
	const float temperature = 26.0f - 48.0f * up.y * up.y - 6.5f * float(height);
	const float liquid = amount * Math::smoothstep(-1.0f, 2.0f, temperature);
	// Drizzle alone never reaches this threshold. Snow alone is not electrified.
	const float storm = Math::smoothstep(0.32f, 0.62f, liquid) * Math::smoothstep(0.38f, 0.82f, shower);
	return { temperature, moisture, amount, liquid, storm };
}

Vector3 IgnWorldView::get_cloud_heights(const Vector3 &point) const {
	Vector3 result;
	if (bodies.empty() || !bodies[reference].has_air) {
		return result;
	}
	const Drawn &d = bodies[reference];
	AirForDrawing column;
	column.air.radius = d.air.air.radius;
	set_cloud_layers(column, **d.atmosphere, Basis(), clock.time(), 2);
	const Vector3 up = to_godot(to_planet(point).normalized());
	for (int i = 0; i < column.layer_count; ++i) {
		const CloudLayer &layer = column.layers[i];
		const Vector3 hit = up * (column.air.radius * 0.001 + layer.height_km);
		result[i] = 1000.0 * (layer.height_km + layer.offset_at(hit));
	}
	return result;
}

Dictionary IgnWorldView::get_weather(const Vector3 &point) const {
	Dictionary result;
	if (!has_weather()) {
		return result;
	}
	const ign::Vec3 at = to_planet(point);
	const Weather sample = weather_at(at, clock.time());
	result["temperature_c"] = sample.temperature;
	result["moisture"] = sample.moisture;
	result["precipitation"] = sample.amount;
	result["rain"] = sample.rain;
	result["snow"] = sample.amount - sample.rain;
	result["storm"] = sample.storm;
	// Wrap before converting to float, otherwise drops jump by half a metre on real Earth.
	result["cell_position"] = Vector3(std::fmod(at.x, 32.0), std::fmod(at.y, 32.0), std::fmod(at.z, 32.0));
	return result;
}

// Each window has a seeded onset and a sparse lattice of possible strikes
// in planet axes. Project only lattice points in a thin shell onto the planet.
// A moving observer selects the nearest qualifying discharge, not its location.
Dictionary IgnWorldView::get_lightning(const Vector3 &point, int64_t slot) const {
	Dictionary result;
	if (!has_weather()) {
		return result;
	}
	const Drawn &body_view = bodies[reference];
	const double radius = body_view.air.air.radius;
	const double bank = body_view.atmosphere->get_cloud_bank_km() * 1000.0;
	const ign::Vec3 observer = to_planet(point);
	if (bank <= 0.0 || observer.length() - radius > 10000.0) {
		return result;
	}
	const uint32_t seed = uint32_t(body_view.atmosphere->get_cloud_seed());
	const uint32_t window = uint32_t(slot);
	// Stay within the middle half of each window, at least three seconds
	// between flashes even when two consecutive windows have a strike.
	const double onset = (double(slot) + 0.5 + 0.25 * cloud_gradient(window, seed, 79).x) * LIGHTNING_WINDOW;
	AirForDrawing column;
	column.air.radius = radius;
	set_cloud_layers(column, **body_view.atmosphere, Basis(), onset, 2);
	const CloudLayer &source = column.layers[1];
	constexpr double cell = 3200.0;
	const Vector3i centre(to_godot(observer / cell).floor());
	double nearest = 14000.0;
	for (int x = centre.x - 5; x <= centre.x + 5; ++x) {
		for (int y = centre.y - 5; y <= centre.y + 5; ++y) {
			for (int z = centre.z - 5; z <= centre.z + 5; ++z) {
				const Vector3 jitter = cloud_gradient(x + window * 31u, y + seed, z - window * 17u);
				const ign::Vec3 candidate = (ign::Vec3(x + 0.5, y + 0.5, z + 0.5) + to_core(jitter) * 0.48) * cell;
				if (std::abs(candidate.length() - radius) > 0.5 * cell) {
					continue;
				}
				const ign::Vec3 up = candidate.normalized();
				const ign::Vec3 on_sphere = up * radius;
				if ((on_sphere - observer).length() > nearest + bank + 1000.0 * source.amplitude_km) {
					continue;
				}
				const float threshold = 0.5f + 0.5f * cloud_gradient(x + seed, y - window, z + 7u).y;
				if (weather_at(on_sphere, onset).storm <= threshold) {
					continue;
				}
				const double ground = ground_height(reference, up);
				const ign::Vec3 strike = up * (radius + ground);
				const double distance = (strike - observer).length();
				const double top = bank + 1000.0 * source.offset_at(to_godot(up * ((radius + bank) * 0.001)));
				if (distance >= nearest || top - ground < 400.0) {
					continue;
				}
				const Weather local = weather_at(strike, onset);
				if (local.storm <= threshold) {
					continue;
				}
				nearest = distance;
				result["time"] = onset;
				result["ground"] = to_godot(strike);
				result["height"] = top - ground;
				result["strength"] = local.storm;
				result["seed"] = int64_t(uint32_t(x) * 73856093u ^ uint32_t(y) * 19349663u ^ uint32_t(z) * 83492791u ^ window);
			}
		}
	}
	return result;
}

// Sample at a surface point, not at aircraft altitude. x: film, y: current rain.
// A short weighted history makes drying independent of frame rate, loading and time warp.
Vector2 IgnWorldView::get_surface_weather(const Vector3 &point) const {
	if (!has_weather()) {
		return Vector2();
	}
	const ign::Vec3 at = to_planet(point);
	const double time = clock.time();
	const Weather now = weather_at(at, time);
	if (now.temperature <= -1.0f) {
		return Vector2();
	}
	float stored = 0.0f;
	for (int i = 1; i <= 8; ++i) {
		stored += (9 - i) * weather_at(at, time - 15.0 * i).rain;
	}
	const float film = 1.0f - std::exp(-3.2f * now.rain - 4.5f * stored / 36.0f);
	return Vector2(film, now.rain);
}

bool IgnWorldView::has_overhangs_near(const Vector3 &point, double reach) const {
	return !bodies.empty() && bodies[reference].terrain &&
			bodies[reference].terrain->get_terrain().has_overhangs(to_planet(point), reach);
}

// Runtime uniforms belong to the current world's material instances only.
void IgnWorldView::set_surface_weather(const Vector4 &response, const Ref<Texture2D> &cover, const Transform3D &to_cover) {
	for (int i = 0; i < int(bodies.size()); ++i) {
		Drawn &d = bodies[i];
		const bool enabled = i == reference && has_weather() && response.x > 0.0;
		if (!enabled && !d.wet) {
			continue;
		}
		d.wet = enabled;
		for (const Ref<ShaderMaterial> &material : { d.ground_material, d.sea_material }) {
			if (material.is_valid()) {
				material->set_shader_parameter("rain_surface", enabled ? response : Vector4());
				material->set_shader_parameter("roof_map", enabled ? cover : Ref<Texture2D>());
				material->set_shader_parameter("has_roof_map", enabled && cover.is_valid());
				material->set_shader_parameter("to_roof", to_cover);
			}
		}
	}
}

Vector3 IgnWorldView::get_ground(const Vector3 &point) const {
	if (bodies.empty()) {
		return point;
	}
	const ign::Vec3 direction = to_planet(point).normalized();
	ign::Vec3 on = direction * (star_system->core().body(reference).radius + ground_height(reference, direction));
	if (!turning) {
		on = star_system->core().orientation(reference, clock.time()) * on;
	}
	return to_godot(axes.conjugate() * (on - position));
}

double IgnWorldView::get_cave_darkness(const Vector3 &point) const {
	if (bodies.empty() || !bodies[reference].terrain) {
		return 0.0;
	}
	const auto &terrain = bodies[reference].terrain->get_terrain();
	const ign::Vec3 at = to_planet(point);
	if (!terrain.has_overhangs(at, 1.0)) {
		return 0.0;
	}
	return terrain.underground(terrain.collect(at, 0.0, 0.0), at).darkness;
}

double IgnWorldView::look_for_ground(const Vector3 &from, const Vector3 &direction) const {
	if (bodies.empty()) {
		return -1.0;
	}
	const ign::Vec3 start = to_planet(from), way = (to_planet(from + direction) - start).normalized();
	ign::Terrain bare;
	bare.radius = star_system->core().body(reference).radius;
	return (bodies[reference].terrain ? bodies[reference].terrain->get_terrain() : bare).ray(start, way, 10.0 * bare.radius);
}

Vector2 IgnWorldView::get_place(const Vector3 &point) const {
	if (bodies.empty()) {
		return Vector2();
	}
	const ign::Vec3 p = to_planet(point).normalized();
	return Vector2(std::asin(std::clamp(p.y, -1.0, 1.0)) / degree, std::atan2(-p.z, p.x) / degree);
}

Vector3 IgnWorldView::get_point(double latitude_deg, double longitude_deg) const {
	if (bodies.empty()) {
		return Vector3();
	}
	const double lat = latitude_deg * degree, lon = longitude_deg * degree;
	const ign::Vec3 direction(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon));
	ign::Vec3 on = direction * (star_system->core().body(reference).radius + ground_height(reference, direction));
	if (!turning) {
		on = star_system->core().orientation(reference, clock.time()) * on;
	}
	return to_godot(axes.conjugate() * (on - position));
}

Ref<IgnBodyDef> IgnWorldView::get_body_def() const {
	if (definition.is_valid()) {
		const TypedArray<IgnBodyDef> defs = definition->get_bodies();
		for (int i = 0; i < defs.size(); ++i) {
			const Ref<IgnBodyDef> def = defs[i];
			if (def.is_valid() && def->get_id() == get_reference()) {
				return def;
			}
		}
	}
	return Ref<IgnBodyDef>();
}

// Called once per loading frame while simulation is paused. Schedule contact
// jobs before scenery and never advance the clock or loose-body physics here.
int IgnWorldView::prepare_arrival(const Vector3 &point, bool collision) {
	if (bodies.empty() || !find_camera()) {
		return 0;
	}
	update_solid();
	const Drawn &body = bodies[reference];
	if (!body.terrain) {
		update_terrain();
		return 3;
	}
	const auto at = to_planet(point);
	const auto up = at.normalized();
	const double radius = star_system->core().body(reference).radius;
	const auto ground = up * (radius + body.terrain->get_terrain().ground(up));
	const bool high = (at - ground).length() > 5000.0;
	update_terrain(high ? nullptr : &ground);
	const bool visible = high ? (body.node->is_visible() || body.terrain->has_picture()) :
			(body.terrain->drawn_near(ground) || body.terrain->complete());
	const bool contact = !collision || (solid && solid->is_ready({ at, 4.0 }, false));
	return (visible ? 1 : 0) | (contact ? 2 : 0);
}

bool IgnWorldView::is_terrain_ready() const {
	if (terrain_outdated) {
		return false;
	}
	for (const Drawn &d : bodies) {
		if (d.terrain && !d.node->is_visible() && !d.terrain->complete()) {
			return false;
		}
	}
	return bodies.empty() || !bodies[reference].terrain || (bodies[reference].terrain->complete() && (!bodies[reference].surface || bodies[reference].surface->complete()));
}

int IgnWorldView::get_cube_count() const {
	int count = 0;
	for (const Drawn &d : bodies) {
		count += d.terrain ? d.terrain->get_cube_count() : 0;
	}
	return count;
}

void IgnWorldView::set_body(const StringName &value) {
	body = value;
	place_again();
}

void IgnWorldView::set_latitude(double value) {
	latitude = CLAMP(value, -90.0, 90.0);
	place_again();
}

void IgnWorldView::set_longitude(double value) {
	longitude = value;
	place_again();
}

void IgnWorldView::set_altitude(double value) {
	altitude = MAX(value, 0.0);
	place_again();
}

void IgnWorldView::place_again() {
	if (star_system.is_valid() && index_of(body) >= 0) {
		place(body, latitude, longitude, altitude);
	} else {
		refresh();
	}
}

void IgnWorldView::place(const StringName &body_id, double latitude_deg, double longitude_deg, double altitude_m) {
	const int index = index_of(body_id);
	ERR_FAIL_COND_MSG(index < 0, vformat("Unknown body '%s'.", String(body_id)));
	if (air_effect.is_valid()) {
		air_effect->reset_cloud_history();
	}
	last_followed = 0;
	reference = index;
	turning = true;
	// Longitude 0 is +X of the body, east is counted positively.
	axes = ign::Quat::from_axis_angle({ 0, 1, 0 }, longitude_deg * degree) * ign::Quat::from_axis_angle({ 0, 0, 1 }, (latitude_deg - 90.0) * degree) *
			ign::Quat::from_axis_angle({ 0, 1, 0 }, 0.5 * ign::pi);
	const ign::Vec3 up = axes * ign::Vec3(0, 1, 0);
	position = up * (star_system->core().body(index).radius + ground_height(index, up) + altitude_m);
	refresh();
}

ign::Quat IgnWorldView::to_fixed() const {
	return turning ? star_system->core().orientation(reference, clock.time()) * axes : axes;
}

ign::Vec3 IgnWorldView::fixed_position() const {
	return turning ? star_system->core().orientation(reference, clock.time()) * position : position;
}

void IgnWorldView::set_turning_with_ground(bool value) {
	if (value == turning || star_system.is_null()) {
		return;
	}
	const ign::Quat body_axes = star_system->core().orientation(reference, clock.time());
	const ign::Quat change = value ? body_axes.conjugate() : body_axes;
	position = change * position;
	axes = (change * axes).normalized();
	turning = value;
}

void IgnWorldView::use_reference(int index) {
	if (index == reference) {
		return;
	}
	const bool was_turning = turning;
	set_turning_with_ground(false);
	position += star_system->core().relative(reference, index, clock.time()).r;
	reference = index;
	set_turning_with_ground(was_turning);
}

void IgnWorldView::move(const Vector3 &offset, double lowest) {
	if (bodies.empty()) {
		return;
	}
	const ign::System &core = star_system->core();
	position += axes * to_core(offset);
	use_reference(core.choose_reference(fixed_position(), reference, clock.time(), reference));
	// The terrain is only asked when it is close.
	const double above = position.length() - core.body(reference).radius;
	const bool close = !bodies[reference].terrain || above < bodies[reference].terrain->get_terrain().highest() + lowest;
	const ign::Vec3 below = turning ? position.normalized() : core.orientation(reference, clock.time()).conjugate() * position.normalized();
	const double floor = core.body(reference).radius + lowest + (close ? ground_height(reference, below) : -1e30);
	if (position.length() < floor) {
		position = position.normalized() * floor;
	}
	// Close to a body it makes sense to stand still with its ground.
	const double height = position.length() - core.body(reference).radius, radius = core.body(reference).radius;
	if (height < 0.3 * radius) {
		set_turning_with_ground(true);
	} else if (height > 0.4 * radius) {
		set_turning_with_ground(false);
	}
	refresh();
}

// --- Vessels

ign::Vec3 IgnWorldView::from_flight(const ign::Flight &flight) const {
	const ign::Vec3 r = ign::seen_from(star_system->core(), flight, reference).motion.r;
	return to_fixed().conjugate() * (r - fixed_position());
}

ign::Flight IgnWorldView::flight_at(const ign::Vec3 &place) const {
	return { reference, clock.time(), { fixed_position() + to_fixed() * place, ign::Vec3() } };
}

ign::AirState IgnWorldView::air_at(const ign::Flight &flight) const {
	ign::AirState out;
	const ign::System &core = star_system->core();
	const Drawn &d = bodies[flight.reference];
	const double height = flight.motion.r.length() - core.body(flight.reference).radius;
	if (d.has_air && height < d.air.air.thickness) {
		out.density = d.air_density * std::exp(-std::max(height, 0.0) / d.air.air.gas_height);
		out.pressure = out.density / 1.225;
		out.velocity = core.spin(flight.reference).cross(flight.motion.r);
		out.height = height < 8000.0 ? height_over_ground(flight) : height;
	}
	return out;
}

double IgnWorldView::height_over_ground(const ign::Flight &flight) const {
	const ign::System &core = star_system->core();
	const double height = flight.motion.r.length() - core.body(flight.reference).radius;
	return height - ground_height(flight.reference, core.orientation(flight.reference, flight.time).conjugate() * flight.motion.r.normalized());
}

double IgnWorldView::height_over_sea(const ign::Flight &flight) const {
	return bodies[flight.reference].sea ? flight.motion.r.length() - star_system->core().body(flight.reference).radius : 1e30;
}

bool IgnWorldView::is_over_sea(const ign::Flight &flight) const {
	const Drawn &d = bodies[flight.reference];
	if (!d.sea || !d.terrain) {
		return false;
	}
	const ign::Quat to_body = star_system->core().orientation(flight.reference, flight.time).conjugate();
	return d.terrain->get_terrain().ground(to_body * flight.motion.r.normalized()) < 0.0;
}

void IgnWorldView::set_things_reach(double value) {
	value = CLAMP(value, 0.1, 4.0);
	if (value != things_reach) {
		things_reach = value;
		definition_changed();
	}
}

double IgnWorldView::top_of_air(int index) const {
	const Drawn &d = bodies[index];
	const double mountains = d.terrain ? d.terrain->get_terrain().highest() : 0.0;
	return std::max(d.has_air ? d.air.air.thickness : 0.0, mountains) + 10.0;
}

void IgnWorldView::follow(const Ref<IgnVessel> &vessel) {
	ERR_FAIL_COND(vessel.is_null() || bodies.empty());
	const ign::System &core = star_system->core();
	if (last_followed != vessel->get_instance_id()) {
		last_followed = vessel->get_instance_id();
		if (air_effect.is_valid()) {
			air_effect->reset_cloud_history();
		}
	}
	const ign::Flight &flight = vessel->core().flight;
	// First the time, with the axes that belong to it.
	clock.set(flight.time);
	use_reference(flight.reference);
	const double radius = core.body(reference).radius, height = flight.motion.r.length() - radius;
	if (height < 0.3 * radius) {
		set_turning_with_ground(true);
	} else if (height > 0.4 * radius) {
		set_turning_with_ground(false);
	}
	position = turning ? core.orientation(reference, clock.time()).conjugate() * flight.motion.r : flight.motion.r;
	refresh();
}

Transform3D IgnWorldView::get_place_transform(double latitude_deg, double longitude_deg, double height, double heading) const {
	if (bodies.empty()) {
		return Transform3D();
	}
	const double lat = latitude_deg * degree, lon = longitude_deg * degree;
	const ign::Vec3 up(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon));
	const ign::Vec3 on = up * (star_system->core().body(reference).radius + ground_height(reference, up) + height);
	const ign::Quat stands = ign::Quat::from_axis_angle({ 0, 1, 0 }, longitude_deg * degree) * ign::Quat::from_axis_angle({ 0, 0, 1 }, (latitude_deg - 90.0) * degree) *
			ign::Quat::from_axis_angle({ 0, 1, 0 }, 0.5 * ign::pi - heading * degree);
	const ign::Quat body_axes = turning ? ign::Quat() : star_system->core().orientation(reference, clock.time());
	return Transform3D(to_basis(axes.conjugate() * body_axes * stands), to_godot(axes.conjugate() * (body_axes * on - position)));
}

Transform3D IgnWorldView::get_planet_transform() const {
	if (bodies.empty()) {
		return Transform3D();
	}
	const ign::Quat body_axes = turning ? ign::Quat() : star_system->core().orientation(reference, clock.time());
	return Transform3D(to_basis(axes.conjugate() * body_axes), to_godot(axes.conjugate() * (position * -1.0)));
}

// --- Drawing

void IgnWorldView::refresh() {
	terrain_outdated = true;
	if (bodies.empty()) {
		if (air_effect.is_valid()) {
			air_effect->set_planets({});
		}
		return;
	}
	const ign::System &core = star_system->core();
	const double time = clock.time();
	const ign::Quat from_fixed = to_fixed().conjugate();
	const ign::Vec3 here = fixed_position();
	const ign::Vec3 sun_here = from_fixed * (core.relative(0, reference, time).r - here);

	// Strength 1 at the distance of the start body. Weaker outside, but not as much as in
	// reality, where the outer planets would be almost dark.
	const int start = index_of(body);
	double usual = start > 0 ? core.relative(start, 0, time).r.length() : 1.5e11;
	const auto strength_at = [&](double distance) { return std::min(usual / std::max(distance, 1.0), 4.0); };

	std::vector<std::pair<double, AirForDrawing>> airs;
	for (int i = 0; i < core.size(); ++i) {
		Drawn &d = bodies[i];
		const ign::Vec3 center = from_fixed * (core.relative(i, reference, time).r - here);
		const double distance = center.length(), radius = core.body(i).radius;
		// For the reference body the height is calculated from its own coordinates: exact.
		const double height = (i == reference ? position.length() : distance) - radius;
		const ign::Vec3 up = distance > 0.0 ? center * (-1.0 / distance) : ign::Vec3(0, 1, 0);
		const ign::Vec3 to_sun_far = sun_here - center;
		const ign::Vec3 to_sun = i == 0 ? ign::Vec3(0, 1, 0) : to_sun_far.normalized();
		const double strength = strength_at(to_sun_far.length());
		const bool shaped = d.terrain && d.terrain->get_terrain().shape.enabled();
		const Basis rotation = shaped ? to_basis(from_fixed * core.orientation(i, time)) : Basis();
		const Transform3D sphere(rotation.scaled(Vector3(1, 1, 1) * radius * (shaped ? 1.0 : 1.01)), to_godot(center));
		d.node->set_transform(sphere);
		if (d.sea) {
			d.sea->set_transform(sphere);
		}
		d.air.to_body = (from_fixed * core.orientation(i, time)).conjugate();
		const Basis to_body = to_basis(d.air.to_body);
		d.air.time = time;
		d.air.planet_index = i;
		d.air.layer_count = 0;
		d.air.near_volumes = cloud_quality == 3;
		if (d.has_air) {
			d.air.up = up;
			d.air.height = height;
			d.air.to_sun = to_sun;
			d.air.strength = Color(strength, strength, strength);
			if (radius > 5e-4 * height) { // Otherwise smaller than a pixel.
				d.air.showers = showers && i == reference && (d.id == "home" || d.id == "earth");
				if (d.air.showers) {
					// Keep both sources, even when the player hides the corresponding sheets.
					set_cloud_layers(d.air, **d.atmosphere, to_body, time, 2);
					d.air.showers = d.air.layer_count > 0;
					d.air.to_moisture = moisture_frame(time, radius) * to_body;
					if (cloud_quality < 2) {
						d.air.layer_count = std::min(d.air.layer_count, cloud_quality);
					}
				} else if (cloud_quality > 0) {
					set_cloud_layers(d.air, **d.atmosphere, to_body, time, cloud_quality);
				}
				airs.push_back({ height, d.air });
			}
		}
		const bool shaded = cloud_shadows && d.air.layer_count > 0;
		const bool bank_shadow = shaded && d.air.layer_count > 1 && d.air.layers[1].height_km > 0.0;
		const CloudLayer &low = d.air.layers[0], &bank = d.air.layers[1];
		const Vector3 shadow_layer = shaded ? Vector3(low.height_km, low.size_km, low.seed) : Vector3();
		const Vector4 shadow_bank = bank_shadow ? Vector4(bank.height_km, bank.size_km, bank.seed, bank.bias) : Vector4();
		for (const Ref<ShaderMaterial> &material : { d.material, d.ground_material, d.sea_material }) {
			if (material.is_valid()) {
				material->set_shader_parameter("origin_up", to_godot(up));
				material->set_shader_parameter("origin_height", height);
				material->set_shader_parameter("to_body", to_body);
				material->set_shader_parameter("to_sun", to_godot(to_sun));
				if (shaded) {
					material->set_shader_parameter("to_cloud", low.to_cloud);
					material->set_shader_parameter("shadow_relief", Vector4(low.amplitude_km, low.wavelength_km, bank.amplitude_km, bank.wavelength_km));
				}
				if (bank_shadow) {
					material->set_shader_parameter("to_bank", bank.to_cloud);
				}
				material->set_shader_parameter("shadow_layer", shadow_layer);
				material->set_shader_parameter("shadow_bank", shadow_bank);
				material->set_shader_parameter("strength", Vector3(1, 1, 1) * strength);
			}
		}
	}
	std::sort(airs.begin(), airs.end(), [](const auto &a, const auto &b) { return a.first > b.first; });
	if (air_effect.is_valid()) {
		std::vector<AirForDrawing> planets;
		for (auto &entry : airs) {
			planets.push_back(std::move(entry.second));
		}
		air_effect->set_planets(std::move(planets));
	}

	// Light for everything that uses Godot's own materials.
	const Drawn &near = bodies[reference];
	const ign::Vec3 up = from_fixed * here.normalized();
	const ign::Vec3 to_sun = sun_here.normalized();
	const double height = position.length() - core.body(reference).radius;
	const double sun_up = up.dot(to_sun);
	ign::Vec3 direct(1, 1, 1), from_sky;
	if (near.has_air) {
		direct = height < near.air.air.thickness || sun_up < 0.0 ? ign::sunlight(near.air.air, near.tables, height, sun_up) : direct;
		from_sky = near.tables.skylight.sample(sun_up * 0.5 + 0.5, 0.5);
	} else if (reference != 0) {
		const double r = position.length(), dip = -std::sqrt(std::max(1.0 - std::pow(core.body(reference).radius / r, 2.0), 0.0));
		direct = sun_up > dip ? direct : ign::Vec3();
	}
	const double strength = strength_at(sun_here.length());
	sunlight_here = Color(direct.x, direct.y, direct.z) * strength;
	skylight_here = Color(from_sky.x, from_sky.y, from_sky.z) * strength;
	const float brightest = MAX(MAX(sunlight_here.r, sunlight_here.g), sunlight_here.b);
	sun->set_visible(reference != 0 && brightest > 1e-4f);
	if (sun->is_visible()) {
		// Keep clear-air exposure and night detection independent of the graphics setting.
		// Planet shaders use their own direct light, not this light's energy.
		float transmission = 1.0f;
		if (cloud_shadows && near.air.layer_count > 0) {
			transmission = local_cloud_light(near.air, near.air.layers[0], height, sun_up);
			if (near.air.layer_count > 1) {
				transmission *= local_cloud_light(near.air, near.air.layers[1], height, sun_up);
			}
		}
		sun->set_param(Light3D::PARAM_ENERGY, brightest * transmission);
		sun->set_color((sunlight_here / brightest).linear_to_srgb());
		const Vector3 direction = to_godot(-to_sun);
		sun->set_basis(Basis::looking_at(direction, Math::abs(direction.y) > 0.99f ? Vector3(1, 0, 0) : Vector3(0, 1, 0)));
	}

	adapt_eye(height, sun_up);

	if (sky.is_valid()) {
		// Directly to the renderer, so that nothing of it is saved with the scene.
		const RID material = sky->get_rid();
		const auto set_sky = [&](const char *name, const Variant &value) {
			RenderingServer::get_singleton()->material_set_param(material, name, value);
		};
		set_sky("to_fixed", to_basis(from_fixed.conjugate()));
		const bool in_air = near.has_air && height < 3.0 * near.air.air.thickness;
		set_sky("has_air", in_air);
		if (in_air) {
			const ign::Air &a = near.air.air;
			set_sky("sunlight", near.air.sunlight->get_rid());
			set_sky("scattered", near.air.scattered->get_rid());
			set_sky("up", to_godot(up));
			set_sky("to_sun", to_godot(to_sun));
			set_sky("strength", Vector3(1, 1, 1) * strength * ign::pi);
			set_sky("height", height * 0.001);
			set_sky("air_lengths", Vector4(a.radius, a.thickness, a.gas_height, a.haze_height) * 0.001);
			set_sky("air_gas_forward", per_km(a.gas, a.haze_forward));
			set_sky("air_haze_layer_height", per_km(a.haze, a.layer_height * 0.001));
			set_sky("air_absorption_layer_width", per_km(a.haze_absorption, a.layer_width * 0.001));
			set_sky("air_layer", to_godot(a.layer * 1000.0));
			const Color lit = sunlight_here * MAX(sun_up, 0.0) + skylight_here;
			set_sky("ground_light", Vector3(lit.r, lit.g, lit.b) * 0.15f);
		}
	}
}

void IgnWorldView::adapt_eye(double height, double sun_up) {
	// Brightness of sunlit things around. From far away we see whole planets, and one side of
	// them is always bright.
	const double far = std::clamp(height / (0.3 * star_system->core().body(reference).radius), 0.0, 1.0);
	// A low sun lights little ground, but dazzles.
	const double facing = std::max(sun_up, 0.15) * (1.0 - far) + far;
	const auto brightness = [](const Color &c) { return 0.3 * c.r + 0.6 * c.g + 0.1 * c.b; };
	const Camera3D *camera = is_inside_tree() && far < 0.1 ? find_camera() : nullptr;
	const double shelter = camera ? get_cave_darkness(camera->get_global_position()) : 0.0;
	const double light = (brightness(sunlight_here) * facing + brightness(skylight_here) + (sun_up < 0.0 ? far : 0.0)) * (1.0 - shelter);
	exposure_here = exposure * std::clamp(std::pow(std::max({ light, lamplight, 1e-6 }), -0.3), 0.8, 9.0);
	if (environment.is_valid()) {
		RenderingServer::get_singleton()->environment_set_tonemap(environment->get_rid(),
				static_cast<RenderingServer::EnvironmentToneMapper>(environment->get_tonemapper()), exposure_here, environment->get_tonemap_white());
	}
}

// --- Questions

StringName IgnWorldView::get_reference() const {
	return bodies.empty() ? StringName() : StringName(String::utf8(star_system->core().body(reference).id.c_str()));
}

double IgnWorldView::get_height() const {
	return bodies.empty() ? 0.0 : position.length() - star_system->core().body(reference).radius;
}

double IgnWorldView::get_height_above_ground() const {
	if (bodies.empty()) {
		return 0.0;
	}
	return get_height() - ground_height(reference, to_planet(Vector3()).normalized());
}

Vector3 IgnWorldView::get_up() const { return to_godot(axes.conjugate() * position.normalized()); }

double IgnWorldView::get_current_latitude() const {
	if (bodies.empty()) {
		return 0.0;
	}
	const ign::Vec3 p = star_system->core().orientation(reference, clock.time()).conjugate() * fixed_position();
	return std::asin(std::clamp(p.normalized().y, -1.0, 1.0)) / degree;
}

double IgnWorldView::get_current_longitude() const {
	if (bodies.empty()) {
		return 0.0;
	}
	const ign::Vec3 p = star_system->core().orientation(reference, clock.time()).conjugate() * fixed_position();
	return std::atan2(-p.z, p.x) / degree;
}

Vector3 IgnWorldView::get_direction(const StringName &id) const {
	const int index = index_of(id);
	ERR_FAIL_COND_V_MSG(index < 0, Vector3(), vformat("Unknown body '%s'.", String(id)));
	return to_godot((to_fixed().conjugate() * (star_system->core().relative(index, reference, clock.time()).r - fixed_position())).normalized());
}

double IgnWorldView::get_distance(const StringName &id) const {
	const int index = index_of(id);
	ERR_FAIL_COND_V_MSG(index < 0, 0.0, vformat("Unknown body '%s'.", String(id)));
	return (star_system->core().relative(index, reference, clock.time()).r - fixed_position()).length();
}

double IgnWorldView::get_sun_elevation() const {
	if (bodies.empty() || reference == 0) {
		return 90.0;
	}
	const ign::Vec3 here = fixed_position();
	const ign::Vec3 to_sun = (star_system->core().relative(0, reference, clock.time()).r - here).normalized();
	return std::asin(std::clamp(to_sun.dot(here.normalized()), -1.0, 1.0)) / degree;
}

Color IgnWorldView::get_sunlight() const { return sunlight_here; }
Color IgnWorldView::get_skylight() const { return skylight_here; }

PackedStringArray IgnWorldView::_get_configuration_warnings() const {
	PackedStringArray out;
	if (definition.is_null()) {
		out.push_back("Choose a system (IgnSystemDef) to show.");
	} else {
		out = definition->check();
	}
	if (air_effect.is_null()) {
		out.push_back("Without an air effect there is no sky. Use the IgnAirEffect of the compositor in the WorldEnvironment.");
	}
	return out;
}

void IgnWorldView::_validate_property(PropertyInfo &property) const {
	if (property.name == StringName("body") && definition.is_valid()) {
		PackedStringArray ids;
		const TypedArray<IgnBodyDef> defs = definition->get_bodies();
		for (int i = 0; i < defs.size(); ++i) {
			const Ref<IgnBodyDef> def = defs[i];
			if (def.is_valid()) {
				ids.push_back(def->get_id());
			}
		}
		property.hint = PROPERTY_HINT_ENUM_SUGGESTION;
		property.hint_string = String(",").join(ids);
	}
}

void IgnWorldView::_bind_methods() {
	IGN_BIND(IgnWorldView, Variant::OBJECT, system, PROPERTY_HINT_RESOURCE_TYPE, "IgnSystemDef");
	ADD_GROUP("Place", "");
	IGN_BIND(IgnWorldView, Variant::STRING_NAME, body, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnWorldView, Variant::FLOAT, latitude, PROPERTY_HINT_RANGE, "-90,90,0.0001,degrees");
	IGN_BIND(IgnWorldView, Variant::FLOAT, longitude, PROPERTY_HINT_RANGE, "-180,180,0.0001,degrees");
	IGN_BIND(IgnWorldView, Variant::FLOAT, altitude, PROPERTY_HINT_RANGE, "0,1000000000,0.1,exp,suffix:m");
	ADD_GROUP("Time", "time_");
	IGN_BIND(IgnWorldView, Variant::FLOAT, time_days, PROPERTY_HINT_RANGE, "-100000,100000,0.0001,suffix:days");
	IGN_BIND(IgnWorldView, Variant::FLOAT, time_warp, PROPERTY_HINT_RANGE, "0,10000000,1,exp,or_greater,suffix:x");
	ADD_GROUP("Drawing", "");
	ClassDB::bind_method(D_METHOD("get_clouds"), &IgnWorldView::get_clouds);
	ClassDB::bind_method(D_METHOD("set_clouds", "value"), &IgnWorldView::set_clouds);
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "clouds", PROPERTY_HINT_NONE, "", PROPERTY_USAGE_NONE), "set_clouds", "get_clouds");
	IGN_BIND(IgnWorldView, Variant::INT, cloud_quality, PROPERTY_HINT_ENUM, "Off,Simple,Medium,High");
	IGN_BIND(IgnWorldView, Variant::BOOL, cloud_shadows, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnWorldView, Variant::OBJECT, air_effect, PROPERTY_HINT_RESOURCE_TYPE, "IgnAirEffect");
	IGN_BIND(IgnWorldView, Variant::OBJECT, sky, PROPERTY_HINT_RESOURCE_TYPE, "ShaderMaterial");
	IGN_BIND(IgnWorldView, Variant::OBJECT, environment, PROPERTY_HINT_RESOURCE_TYPE, "Environment");
	IGN_BIND(IgnWorldView, Variant::FLOAT, pixels_per_cell, PROPERTY_HINT_RANGE, "2,40,0.1");
	IGN_BIND(IgnWorldView, Variant::FLOAT, things_reach, PROPERTY_HINT_RANGE, "0.2,2,0.05");
	IGN_BIND(IgnWorldView, Variant::FLOAT, lamplight, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnWorldView, Variant::FLOAT, exposure, PROPERTY_HINT_RANGE, "0.1,16,0.01,exp");

	ClassDB::bind_method(D_METHOD("place", "body", "latitude", "longitude", "altitude"), &IgnWorldView::place);
	ClassDB::bind_method(D_METHOD("move", "offset", "lowest"), &IgnWorldView::move, DEFVAL(0.0));
	ClassDB::bind_method(D_METHOD("move_origin", "offset"), &IgnWorldView::move_origin);
	ClassDB::bind_method(D_METHOD("keep_solid_near", "node", "reach"), &IgnWorldView::keep_solid_near);
	ClassDB::bind_method(D_METHOD("is_solid_near", "node"), &IgnWorldView::is_solid_near);
	ClassDB::bind_method(D_METHOD("follow", "vessel"), &IgnWorldView::follow);
	ClassDB::bind_method(D_METHOD("set_showers", "enabled"), &IgnWorldView::set_showers);
	ClassDB::bind_method(D_METHOD("get_surface_weather", "point"), &IgnWorldView::get_surface_weather);
	ClassDB::bind_method(D_METHOD("set_surface_weather", "response", "cover", "to_cover"), &IgnWorldView::set_surface_weather);
	ClassDB::bind_method(D_METHOD("has_overhangs_near", "point", "reach"), &IgnWorldView::has_overhangs_near);
	BIND_CONSTANT(LIGHTNING_WINDOW);
	ClassDB::bind_method(D_METHOD("get_lightning", "point", "slot"), &IgnWorldView::get_lightning);
	ClassDB::bind_method(D_METHOD("get_cloud_heights", "point"), &IgnWorldView::get_cloud_heights);
	ClassDB::bind_method(D_METHOD("get_weather", "point"), &IgnWorldView::get_weather);
	ClassDB::bind_method(D_METHOD("get_time_seconds"), &IgnWorldView::get_time_seconds);
	ClassDB::bind_method(D_METHOD("get_place_transform", "latitude", "longitude", "height", "heading"), &IgnWorldView::get_place_transform);
	ClassDB::bind_method(D_METHOD("get_planet_transform"), &IgnWorldView::get_planet_transform);
	ClassDB::bind_method(D_METHOD("push", "body", "at", "velocity", "strongest"), &IgnWorldView::push);
	ClassDB::bind_method(D_METHOD("dig", "body", "latitude", "longitude", "size", "depth", "soot"), &IgnWorldView::dig);
	ClassDB::bind_method(D_METHOD("get_craters", "body"), &IgnWorldView::get_craters);
	ClassDB::bind_method(D_METHOD("get_changes"), &IgnWorldView::get_changes);
	ClassDB::bind_method(D_METHOD("set_changes", "changes"), &IgnWorldView::set_changes);
	ClassDB::bind_method(D_METHOD("get_things_near", "point", "reach"), &IgnWorldView::get_things_near);
	ClassDB::bind_method(D_METHOD("get_thing_count"), &IgnWorldView::get_thing_count);
	ClassDB::bind_method(D_METHOD("get_loose_count"), &IgnWorldView::get_loose_count);
	ClassDB::bind_method(D_METHOD("get_vertical", "point"), &IgnWorldView::get_vertical);
	ClassDB::bind_method(D_METHOD("get_height_of", "point"), &IgnWorldView::get_height_of);
	ClassDB::bind_method(D_METHOD("has_sea"), &IgnWorldView::has_sea);
	ADD_SIGNAL(MethodInfo("origin_moved", PropertyInfo(Variant::VECTOR3, "offset")));
	ClassDB::bind_method(D_METHOD("set_turning_with_ground", "value"), &IgnWorldView::set_turning_with_ground);
	ClassDB::bind_method(D_METHOD("is_turning_with_ground"), &IgnWorldView::is_turning_with_ground);
	ClassDB::bind_method(D_METHOD("get_reference"), &IgnWorldView::get_reference);
	ClassDB::bind_method(D_METHOD("get_height"), &IgnWorldView::get_height);
	ClassDB::bind_method(D_METHOD("get_height_above_ground"), &IgnWorldView::get_height_above_ground);
	ClassDB::bind_method(D_METHOD("get_cave_darkness", "point"), &IgnWorldView::get_cave_darkness);
	ClassDB::bind_method(D_METHOD("get_ground", "point"), &IgnWorldView::get_ground);
	ClassDB::bind_method(D_METHOD("look_for_ground", "from", "direction"), &IgnWorldView::look_for_ground);
	ClassDB::bind_method(D_METHOD("get_place", "point"), &IgnWorldView::get_place);
	ClassDB::bind_method(D_METHOD("get_point", "latitude", "longitude"), &IgnWorldView::get_point);
	ClassDB::bind_method(D_METHOD("get_body_def"), &IgnWorldView::get_body_def);
	ClassDB::bind_method(D_METHOD("is_terrain_ready"), &IgnWorldView::is_terrain_ready);
	ClassDB::bind_method(D_METHOD("prepare_arrival", "point", "collision"), &IgnWorldView::prepare_arrival);
	ClassDB::bind_method(D_METHOD("get_cube_count"), &IgnWorldView::get_cube_count);
	ClassDB::bind_method(D_METHOD("get_up"), &IgnWorldView::get_up);
	ClassDB::bind_method(D_METHOD("get_current_latitude"), &IgnWorldView::get_current_latitude);
	ClassDB::bind_method(D_METHOD("get_current_longitude"), &IgnWorldView::get_current_longitude);
	ClassDB::bind_method(D_METHOD("get_direction", "body"), &IgnWorldView::get_direction);
	ClassDB::bind_method(D_METHOD("get_distance", "body"), &IgnWorldView::get_distance);
	ClassDB::bind_method(D_METHOD("get_sun_elevation"), &IgnWorldView::get_sun_elevation);
	ClassDB::bind_method(D_METHOD("get_sunlight"), &IgnWorldView::get_sunlight);
	ClassDB::bind_method(D_METHOD("get_skylight"), &IgnWorldView::get_skylight);
	ClassDB::bind_method(D_METHOD("get_current_exposure"), &IgnWorldView::get_current_exposure);
	ClassDB::bind_method(D_METHOD("_definition_changed"), &IgnWorldView::definition_changed);
}
