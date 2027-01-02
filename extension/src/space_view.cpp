#include "space_view.hpp"
#include "terrain_view.hpp"

#include <chrono>
#include <cstring>
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/image_texture.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/resource_loader.hpp>

using namespace godot;

namespace {

const char *orbit_shader_path = "res://addons/ignition/shaders/orbit_line.gdshader";
const char *body_shader_path = "res://addons/ignition/shaders/map_body.gdshader";

Vector3 to_godot(const ign::Vec3 &v) { return Vector3(v.x, v.y, v.z); }

constexpr int relief_width = 1024, relief_height = 512;

// Rows from north to south, columns from longitude -180 to 180.
std::vector<float> measure_ground(const ign::Terrain &terrain) {
	std::vector<float> out(relief_width * relief_height);
	const double detail = ign::pi * terrain.radius / relief_height;
	for (int y = 0; y < relief_height; ++y) {
		const double lat = (0.5 - (y + 0.5) / relief_height) * ign::pi;
		for (int x = 0; x < relief_width; ++x) {
			const double lon = ((x + 0.5) / relief_width - 0.5) * 2.0 * ign::pi;
			const ign::Vec3 direction(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon));
			out[y * relief_width + x] = static_cast<float>(terrain.layers_height(direction, detail));
		}
	}
	return out;
}

// Godot would leave out what lies beyond the far limit of the camera.
void always_draw(MeshInstance3D *instance) {
	RenderingServer::get_singleton()->instance_set_ignore_culling(instance->get_instance(), true);
}

} // namespace

void IgnSpaceView::set_system(const Ref<IgnSystemDef> &value) {
	// By name: function pointers would not survive a hot reload.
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

void IgnSpaceView::definition_changed() {
	if (is_node_ready()) {
		rebuild();
	}
	notify_property_list_changed();
	update_configuration_warnings();
}

void IgnSpaceView::set_focus(const StringName &value) {
	focus = value;
	refresh();
}

void IgnSpaceView::set_time_days(double value) {
	clock.set(value * 86400.0);
	refresh();
}

void IgnSpaceView::set_time_warp(double value) {
	time_warp = value;
	set_process(time_warp != 0.0 || !relief.empty());
}

void IgnSpaceView::set_km_per_unit(double value) {
	km_per_unit = MAX(value, 1e-6);
	refresh();
}

void IgnSpaceView::set_orbit_width(double value) {
	orbit_width = MAX(value, 0.0);
	if (orbit_material.is_valid()) {
		orbit_material->set_shader_parameter("width", orbit_width);
	}
}

void IgnSpaceView::set_orbit_points(int value) {
	orbit_points = CLAMP(value, 16, 8192);
	refresh();
}

void IgnSpaceView::set_smallest_body(double value) {
	smallest_body = MAX(value, 0.0);
	for (const Ref<ShaderMaterial> &material : body_materials) {
		material->set_shader_parameter("smallest_radius", smallest_body);
	}
}

void IgnSpaceView::create_materials() {
	if (orbit_material.is_valid()) {
		return;
	}
	ResourceLoader *loader = ResourceLoader::get_singleton();
	orbit_material.instantiate();
	orbit_material->set_shader(loader->load(orbit_shader_path));
	orbit_material->set_shader_parameter("width", orbit_width);
	body_shader = loader->load(body_shader_path);
	sphere_mesh.instantiate();
	sphere_mesh->set_radius(1.0);
	sphere_mesh->set_height(2.0);
	sphere_mesh->set_radial_segments(288); // The horizon stays round from close by.
	sphere_mesh->set_rings(144);
	orbit_mesh.instantiate();
}

void IgnSpaceView::_notification(int what) {
	if (what == NOTIFICATION_TRANSFORM_CHANGED) {
		refresh();
	}
}

void IgnSpaceView::_ready() {
	set_notify_transform(true);
	rebuild();
	set_process(time_warp != 0.0 || !relief.empty());
}

void IgnSpaceView::_process(double delta) {
	take_relief();
	if (time_warp == 0.0) {
		set_process(!relief.empty());
		return;
	}
	clock.advance(delta * time_warp);
	refresh();
}

void IgnSpaceView::take_relief() {
	for (size_t i = 0; i < relief.size();) {
		if (relief[i].heights.wait_for(std::chrono::seconds(0)) != std::future_status::ready) {
			++i;
			continue;
		}
		const std::vector<float> heights = relief[i].heights.get();
		PackedByteArray bytes;
		bytes.resize(heights.size() * sizeof(float));
		std::memcpy(bytes.ptrw(), heights.data(), bytes.size());
		const Ref<Image> image = Image::create_from_data(relief_width, relief_height, false, Image::FORMAT_RF, bytes);
		image->convert(Image::FORMAT_RH);
		image->generate_mipmaps();
		body_materials[relief[i].body]->set_shader_parameter("heights", ImageTexture::create_from_image(image));
		body_materials[relief[i].body]->set_shader_parameter("has_heights", true);
		relief.erase(relief.begin() + i);
	}
}

int IgnSpaceView::focus_index() const {
	const int index = star_system->core().find(String(focus).utf8().get_data());
	return index < 0 ? 0 : index;
}

void IgnSpaceView::rebuild() {
	create_materials();
	for (MeshInstance3D *sphere : spheres) {
		sphere->queue_free();
	}
	spheres.clear();
	body_materials.clear();
	colors.clear();
	relief.clear();
	star_system.unref();
	if (!orbits) {
		// After a hot reload the drawing nodes of the previous build are still there.
		const TypedArray<Node> visible_children = get_children(false);
		const TypedArray<Node> all_children = get_children(true);
		for (int i = 0; i < all_children.size(); ++i) {
			if (!visible_children.has(all_children[i])) {
				Object::cast_to<Node>(all_children[i])->queue_free();
			}
		}
		orbits = memnew(MeshInstance3D);
		orbits->set_mesh(orbit_mesh);
		orbits->set_material_override(orbit_material);
		orbits->set_cast_shadows_setting(GeometryInstance3D::SHADOW_CASTING_SETTING_OFF);
		always_draw(orbits);
		add_child(orbits, false, INTERNAL_MODE_BACK); // Internal: not saved, not shown in the tree.
	}
	orbit_mesh->clear_surfaces();
	if (definition.is_null()) {
		return;
	}
	star_system.instantiate();
	star_system = IgnStarSystem::create(definition);
	const ign::System &core = star_system->core();
	const TypedArray<IgnBodyDef> defs = definition->get_bodies();
	for (int i = 0; i < core.size(); ++i) {
		Color color(1, 1, 1);
		Ref<ShaderMaterial> material;
		material.instantiate();
		material->set_shader(body_shader);
		for (int k = 0; k < defs.size(); ++k) {
			const Ref<IgnBodyDef> def = defs[k];
			if (!def.is_valid() || String(def->get_id()) != String::utf8(core.body(i).id.c_str())) {
				continue;
			}
			color = def->get_color();
			material->set_shader_parameter("has_air", def->get_air().is_valid());
			const Ref<IgnTerrainDef> ground = def->get_terrain();
			if (ground.is_null()) {
				continue;
			}
			material->set_shader_parameter("radius", core.body(i).radius);
			material->set_shader_parameter("seed", i * 13.7); // The same patches as in IgnWorldView.
			material->set_shader_parameter("sea", ground->get_sea());
			material->set_shader_parameter("sea_color", def->get_sea_color());
			material->set_shader_parameter("ground_color", ground->get_ground_color());
			material->set_shader_parameter("dry_color", ground->get_dry_color());
			material->set_shader_parameter("rock_color", ground->get_rock_color());
			material->set_shader_parameter("shore_color", ground->get_shore_color());
			material->set_shader_parameter("snow_color", ground->get_snow_color());
			material->set_shader_parameter("rock_height", ground->get_rock_height());
			material->set_shader_parameter("snow_height", ground->get_snow_height());
			material->set_shader_parameter("ice_latitude", Vector2(ground->get_north_ice_latitude(), ground->get_south_ice_latitude()));
			if (core.body(i).surface) {
				material->set_shader_parameter("shaped", true);
				material->set_shader_parameter("dust_marks", ground->dust_marks(core.body(i).radius));
			} else {
				relief.push_back({ i, std::async(std::launch::async, measure_ground, ground->to_core(core.body(i).radius)) });
			}
		}
		material->set_shader_parameter("color", color);
		material->set_shader_parameter("shines", core.body(i).parent < 0);
		material->set_shader_parameter("smallest_radius", smallest_body);
		body_materials.push_back(material);
		MeshInstance3D *sphere = memnew(MeshInstance3D);
		if (core.body(i).surface) {
			sphere->set_mesh(TerrainView::coarse_mesh(*core.body(i).surface));
		} else {
			sphere->set_mesh(sphere_mesh);
		}
		sphere->set_material_override(material);
		sphere->set_cast_shadows_setting(GeometryInstance3D::SHADOW_CASTING_SETTING_OFF);
		always_draw(sphere);
		add_child(sphere, false, INTERNAL_MODE_BACK);
		spheres.push_back(sphere);
		colors.push_back(color);
	}
	set_process(time_warp != 0.0 || !relief.empty());
	refresh();
}

std::vector<IgnSpaceView::LinePoint> IgnSpaceView::orbit_line(int index) const {
	std::vector<LinePoint> line;
	const ign::System &core = star_system->core();
	const int parent = core.body(index).parent;
	if (parent < 0) {
		return line;
	}
	const double unit = 1.0 / (km_per_unit * 1000.0);
	const int origin = focus_index();
	// The line belongs to the common centre of a planet and its moons. Shifted by the small
	// difference, it runs exactly through the planet itself.
	const ign::Elements orbit = core.orbit(index, clock.time());
	const ign::Vec3 shift = core.relative(index, origin, clock.time()).r - orbit.position_at(orbit.true_anomaly);
	// The focus is at the origin, and the camera is usually close to it.
	const std::vector<ign::OrbitPoint> points = ign::orbit_points(orbit, orbit_points, -shift);
	line.reserve(points.size());
	for (const ign::OrbitPoint &p : points) {
		line.push_back({ to_godot((p.r + shift) * unit), static_cast<float>(p.part) });
	}
	return line;
}

void IgnSpaceView::set_vessel(const Ref<IgnVessel> &value) {
	vessel = value;
	refresh();
}

void IgnSpaceView::show_moment(const StringName &body, double days, const Ref<IgnVessel> &value) {
	focus = body;
	clock.set(days * 86400.0);
	vessel = value;
	refresh();
}

void IgnSpaceView::set_others(const Array &value) {
	others.clear();
	for (int i = 0; i < value.size(); ++i) {
		const Ref<IgnVessel> other = value[i];
		if (other.is_valid()) {
			others.push_back(other);
		}
	}
}

Vector3 IgnSpaceView::get_place_of(const Ref<IgnVessel> &value) const {
	if (value.is_null() || star_system.is_null()) {
		return Vector3();
	}
	const ign::Flight &flight = value->core().flight;
	return to_godot((flight.motion.r + star_system->core().relative(flight.reference, focus_index(), clock.time()).r) / (km_per_unit * 1000.0));
}

std::vector<IgnSpaceView::LinePoint> IgnSpaceView::vessel_line(const ign::Flight &flight) const {
	std::vector<LinePoint> line;
	const ign::System &core = star_system->core();
	const double unit = 1.0 / (km_per_unit * 1000.0);
	const ign::Elements orbit = ign::Elements::from_motion(flight.motion, core.body(flight.reference).mu);
	const ign::Vec3 shift = core.relative(flight.reference, focus_index(), clock.time()).r;
	if (orbit.is_closed() && orbit.eccentricity < 0.995) {
		for (const ign::OrbitPoint &p : ign::orbit_points(orbit, orbit_points, -shift)) {
			line.push_back({ to_godot((p.r + shift) * unit), static_cast<float>(p.part) });
		}
		return line;
	}
	// Leaves for good: from here to far away.
	const double last = std::acos(std::max(-1.0 / std::max(orbit.eccentricity, 1.0), -1.0)) - 0.02;
	for (int i = 0; i <= 256; ++i) {
		const double t = i / 256.0;
		line.push_back({ to_godot((orbit.position_at(orbit.true_anomaly + (last - orbit.true_anomaly) * t) + shift) * unit), static_cast<float>(t) });
	}
	return line;
}

// The focus stands still. Paths around it are drawn as they are. Paths around one of its moons are
// drawn where the moon will be when the vessel is closest. Paths around its parent are drawn as seen
// from the moving focus: that shows directly how the vessel comes in.
bool IgnSpaceView::leg_place(const ign::Leg &leg, const ign::Vec3 &r, double time, ign::Vec3 &out) const {
	const ign::System &core = star_system->core();
	const int origin = focus_index();
	if (leg.reference == origin) {
		out = r;
		return true;
	}
	for (int i = leg.reference; i >= 0; i = core.body(i).parent) {
		if (core.body(i).parent == origin) {
			const double when = leg.lowest.empty() ? leg.points.front().time : leg.lowest.front().time;
			out = r + core.relative(leg.reference, origin, when).r;
			return true;
		}
	}
	out = r + core.relative(leg.reference, origin, time).r;
	return out.length() < 8.0 * core.sphere_of_influence(origin);
}

Array IgnSpaceView::get_path_marks() const {
	Array out;
	if (vessel.is_null() || star_system.is_null()) {
		return out;
	}
	const ign::System &core = star_system->core();
	const double unit = 1.0 / (km_per_unit * 1000.0);
	const auto add = [&](const char *kind, const ign::Leg &leg, const ign::Vec3 &r, double time) {
		Dictionary d;
		ign::Vec3 place;
		if (!leg_place(leg, r, time, place)) {
			return d;
		}
		d["kind"] = kind;
		d["place"] = to_godot(place * unit);
		d["time"] = time;
		d["height"] = r.length() - core.body(leg.reference).radius;
		d["body"] = String::utf8(core.body(leg.reference).id.c_str());
		out.push_back(d);
		return d;
	};
	const ign::Prediction &path = vessel->get_prediction();
	for (const ign::Leg &leg : path.legs) {
		for (const ign::Flight &f : leg.lowest) {
			add("lowest", leg, f.motion.r, f.time);
		}
		for (const ign::Flight &f : leg.highest) {
			add("highest", leg, f.motion.r, f.time);
		}
		if (leg.hit >= 0) {
			add("hit", leg, leg.points.back().r, leg.points.back().time);
		}
		if (leg.reference != focus_index() && core.body(leg.reference).parent == focus_index()) {
			add("body", leg, ign::Vec3(), leg.lowest.empty() ? leg.points.front().time : leg.lowest.front().time);
		}
		for (const int index : leg.burns) {
			const ign::Flight &f = path.at_burns[index];
			Dictionary d = add("burn", leg, f.motion.r, f.time);
			d["index"] = index;
			d["forward"] = to_godot(ign::burn_direction(f, { 1, 0, 0 }));
			d["sideways"] = to_godot(ign::burn_direction(f, { 0, 1, 0 }));
			d["outward"] = to_godot(ign::burn_direction(f, { 0, 0, 1 }));
		}
	}
	return out;
}

PackedVector3Array IgnSpaceView::get_path_places() const {
	PackedVector3Array out;
	if (vessel.is_valid() && star_system.is_valid()) {
		for (const ign::Leg &leg : vessel->get_prediction().legs) {
			for (const ign::PathPoint &p : leg.points) {
				ign::Vec3 place;
				out.push_back(leg_place(leg, p.r, p.time, place) ? to_godot(place / (km_per_unit * 1000.0)) : Vector3(1e9f, 1e9f, 1e9f));
			}
		}
	}
	return out;
}

PackedFloat64Array IgnSpaceView::get_path_times() const {
	PackedFloat64Array out;
	if (vessel.is_valid() && star_system.is_valid()) {
		for (const ign::Leg &leg : vessel->get_prediction().legs) {
			for (const ign::PathPoint &p : leg.points) {
				out.push_back(p.time);
			}
		}
	}
	return out;
}

// In the coordinates of this node: the vessel, the highest and the lowest point of its path, and the
// ascending point where it would hit the ground is left to the eye.
Dictionary IgnSpaceView::get_vessel_points() const {
	Dictionary out;
	if (vessel.is_null() || star_system.is_null()) {
		return out;
	}
	const ign::System &core = star_system->core();
	const ign::Flight &flight = vessel->core().flight;
	const double unit = 1.0 / (km_per_unit * 1000.0);
	const ign::Vec3 shift = core.relative(flight.reference, focus_index(), clock.time()).r;
	const ign::Elements orbit = ign::Elements::from_motion(flight.motion, core.body(flight.reference).mu);
	out["vessel"] = to_godot((flight.motion.r + shift) * unit);
	out["periapsis"] = to_godot((orbit.position_at(0.0) + shift) * unit);
	if (orbit.is_closed()) {
		out["apoapsis"] = to_godot((orbit.position_at(ign::pi) + shift) * unit);
	}
	return out;
}

void IgnSpaceView::refresh() {
	if (star_system.is_null() || spheres.empty()) {
		return;
	}
	const ign::System &core = star_system->core();
	const int origin = focus_index();
	const double unit = 1.0 / (km_per_unit * 1000.0);
	Vector3 light = to_godot(core.relative(0, origin, clock.time()).r * unit);
	if (is_inside_tree()) {
		light = get_global_transform().xform(light); // The shader works in world coordinates.
	}

	PackedVector3Array vertices;
	PackedColorArray vertex_colors;
	PackedVector2Array sides; // x: side of the ribbon, y: part of the orbit, starting at the body
	PackedFloat32Array directions;
	PackedInt32Array indices;
	const auto add_line = [&](const std::vector<LinePoint> &line, const Color &color) {
		const int count = static_cast<int>(line.size());
		for (int k = 0; k + 1 < count; ++k) {
			// Every piece has its own four corners and its exact direction. With a direction
			// averaged between two pieces, long pieces close to the camera get thin or thick.
			const Vector3 direction = line[k + 1].position - line[k].position;
			const int first = vertices.size();
			for (const int end : { k, k + 1 }) {
				for (const float side : { -1.0f, 1.0f }) {
					vertices.push_back(line[end].position);
					vertex_colors.push_back(color);
					sides.push_back(Vector2(side, line[end].part));
					directions.push_back(direction.x);
					directions.push_back(direction.y);
					directions.push_back(direction.z);
				}
			}
			for (const int offset : { 0, 1, 2, 2, 1, 3 }) {
				indices.push_back(first + offset);
			}
		}
	};
	for (int i = 0; i < core.size(); ++i) {
		const double radius = core.body(i).radius * unit;
		const ign::Quat q = core.orientation(i, clock.time());
		const Basis basis = Basis(Quaternion(q.x, q.y, q.z, q.w)).scaled(Vector3(radius, radius, radius));
		spheres[i]->set_transform(Transform3D(basis, to_godot(core.relative(i, origin, clock.time()).r * unit)));
		body_materials[i]->set_shader_parameter("light_position", light);

		add_line(orbit_line(i), colors[i]);
	}
	for (const Ref<IgnVessel> &other : others) {
		add_line(vessel_line(other->core().flight), Color(0.40f, 0.47f, 0.55f));
	}
	if (vessel.is_valid()) {
		const ign::Prediction &path = vessel->get_prediction();
		// Before ignition the two predictions coincide. Draw that arc only once.
		const double ignition = vessel->first_ignition();
		for (const ign::Leg &leg : vessel->get_coast().legs) {
			std::vector<LinePoint> coast;
			const Color muted(0.40f, 0.56f, 0.68f);
			for (const ign::PathPoint &p : leg.points) {
				ign::Vec3 place;
				if (p.time < clock.time() - 1.0 || !leg_place(leg, p.r, p.time, place)) {
					add_line(coast, muted);
					coast.clear();
					continue;
				}
				if (p.time < ignition) {
					coast.clear(); // Retain just the sample before the fork.
				}
				coast.push_back({ to_godot(place * unit), 0.25f });
			}
			add_line(coast, muted);
		}
		const bool simple = path.legs.size() < 2 && path.at_burns.empty();
		if (simple) {
			add_line(vessel_line(vessel->core().flight), vessel_color);
		} else {
			// A new colour after every burn and for every body.
			const Color path_colors[5] = { vessel_color, Color(0.35f, 0.75f, 1.0f), Color(0.85f, 0.5f, 1.0f), Color(0.45f, 0.95f, 0.6f), Color(1.0f, 0.85f, 0.35f) };
			int number = 0;
			for (const ign::Leg &leg : path.legs) {
				std::vector<LinePoint> line;
				size_t burn = 0;
				const auto finish = [&] {
					for (size_t k = 0; k < line.size(); ++k) {
						line[k].part = 0.6f * k / line.size();
					}
					add_line(line, path_colors[std::min(number, 4)]);
					++number;
				};
				for (const ign::PathPoint &p : leg.points) {
					ign::Vec3 place;
					if (p.time < clock.time() - 1.0 || !leg_place(leg, p.r, p.time, place)) {
						continue; // Already flown.
					}
					const LinePoint point = { to_godot(place * unit), 0.0f };
					line.push_back(point);
					if (burn < leg.burns.size() && p.time >= path.at_burns[leg.burns[burn]].time - 1e-3) {
						finish();
						line = { point };
						++burn;
					}
				}
				finish();
			}
		}
	}
	orbit_mesh->clear_surfaces();
	if (indices.is_empty()) {
		return;
	}
	Array arrays;
	arrays.resize(Mesh::ARRAY_MAX);
	arrays[Mesh::ARRAY_VERTEX] = vertices;
	arrays[Mesh::ARRAY_COLOR] = vertex_colors;
	arrays[Mesh::ARRAY_TEX_UV] = sides;
	arrays[Mesh::ARRAY_CUSTOM0] = directions;
	arrays[Mesh::ARRAY_INDEX] = indices;
	orbit_mesh->add_surface_from_arrays(Mesh::PRIMITIVE_TRIANGLES, arrays, TypedArray<Array>(), Dictionary(),
			static_cast<uint64_t>(Mesh::ARRAY_CUSTOM_RGB_FLOAT) << Mesh::ARRAY_FORMAT_CUSTOM0_SHIFT);
}

Vector3 IgnSpaceView::get_body_position(const StringName &id) const {
	ERR_FAIL_COND_V(star_system.is_null(), Vector3());
	const int index = star_system->core().find(String(id).utf8().get_data());
	ERR_FAIL_COND_V_MSG(index < 0, Vector3(), vformat("Unknown body '%s'.", String(id)));
	return to_godot(star_system->core().relative(index, focus_index(), clock.time()).r / (km_per_unit * 1000.0));
}

Vector3 IgnSpaceView::get_place_position(const StringName &id, double latitude, double longitude) const {
	ERR_FAIL_COND_V(star_system.is_null(), Vector3());
	const ign::System &core = star_system->core();
	const int index = core.find(String(id).utf8().get_data());
	ERR_FAIL_COND_V_MSG(index < 0, Vector3(), vformat("Unknown body '%s'.", String(id)));
	const double degree = ign::pi / 180.0, lat = latitude * degree, lon = longitude * degree;
	const ign::Vec3 direction(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon));
	const double height = core.body(index).surface ? core.body(index).surface->ground(direction) : 0.0;
	const ign::Vec3 on = direction * (core.body(index).radius + height);
	return to_godot((core.relative(index, focus_index(), clock.time()).r + core.orientation(index, clock.time()) * on) / (km_per_unit * 1000.0));
}

PackedVector3Array IgnSpaceView::get_orbit_line(const StringName &id) const {
	PackedVector3Array out;
	ERR_FAIL_COND_V(star_system.is_null(), out);
	const int index = star_system->core().find(String(id).utf8().get_data());
	ERR_FAIL_COND_V_MSG(index < 0, out, vformat("Unknown body '%s'.", String(id)));
	for (const LinePoint &p : orbit_line(index)) {
		out.push_back(p.position);
	}
	return out;
}

PackedStringArray IgnSpaceView::_get_configuration_warnings() const {
	PackedStringArray out;
	if (definition.is_null()) {
		out.push_back("Choose a system (IgnSystemDef) to show.");
	} else {
		out = definition->check();
	}
	return out;
}

void IgnSpaceView::_validate_property(PropertyInfo &property) const {
	if (property.name == StringName("focus") && definition.is_valid()) {
		String ids;
		const TypedArray<IgnBodyDef> defs = definition->get_bodies();
		for (int i = 0; i < defs.size(); ++i) {
			const Ref<IgnBodyDef> def = defs[i];
			if (def.is_valid()) {
				ids += (ids.is_empty() ? "" : ",") + String(def->get_id());
			}
		}
		property.hint = PROPERTY_HINT_ENUM_SUGGESTION;
		property.hint_string = ids;
	}
}

void IgnSpaceView::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_vessel", "vessel"), &IgnSpaceView::set_vessel);
	ClassDB::bind_method(D_METHOD("show_moment", "body", "days", "vessel"), &IgnSpaceView::show_moment);
	ClassDB::bind_method(D_METHOD("get_vessel_points"), &IgnSpaceView::get_vessel_points);
	ClassDB::bind_method(D_METHOD("set_others", "vessels"), &IgnSpaceView::set_others);
	ClassDB::bind_method(D_METHOD("get_place_of", "vessel"), &IgnSpaceView::get_place_of);
	ClassDB::bind_method(D_METHOD("get_path_marks"), &IgnSpaceView::get_path_marks);
	ClassDB::bind_method(D_METHOD("get_path_places"), &IgnSpaceView::get_path_places);
	ClassDB::bind_method(D_METHOD("get_path_times"), &IgnSpaceView::get_path_times);
	IGN_BIND(IgnSpaceView, Variant::OBJECT, system, PROPERTY_HINT_RESOURCE_TYPE, "IgnSystemDef");
	IGN_BIND(IgnSpaceView, Variant::STRING_NAME, focus, PROPERTY_HINT_NONE, "");
	ADD_GROUP("Time", "time_");
	IGN_BIND(IgnSpaceView, Variant::FLOAT, time_days, PROPERTY_HINT_RANGE, "-100000,100000,0.0001,suffix:days");
	IGN_BIND(IgnSpaceView, Variant::FLOAT, time_warp, PROPERTY_HINT_RANGE, "0,10000000,1,exp,or_greater,suffix:x");
	ADD_GROUP("Display", "");
	IGN_BIND(IgnSpaceView, Variant::FLOAT, km_per_unit, PROPERTY_HINT_RANGE, "0.001,100000000,0.001,exp,suffix:km");
	IGN_BIND(IgnSpaceView, Variant::FLOAT, orbit_width, PROPERTY_HINT_RANGE, "0,10,0.1,suffix:px");
	IGN_BIND(IgnSpaceView, Variant::INT, orbit_points, PROPERTY_HINT_RANGE, "16,8192");
	IGN_BIND(IgnSpaceView, Variant::FLOAT, smallest_body, PROPERTY_HINT_RANGE, "0,20,0.1,suffix:px");

	ClassDB::bind_method(D_METHOD("get_body_position", "id"), &IgnSpaceView::get_body_position);
	ClassDB::bind_method(D_METHOD("get_place_position", "id", "latitude", "longitude"), &IgnSpaceView::get_place_position);
	ClassDB::bind_method(D_METHOD("get_orbit_line", "id"), &IgnSpaceView::get_orbit_line);
	ClassDB::bind_method(D_METHOD("get_star_system"), &IgnSpaceView::get_star_system);
	ClassDB::bind_method(D_METHOD("_definition_changed"), &IgnSpaceView::definition_changed);
}
