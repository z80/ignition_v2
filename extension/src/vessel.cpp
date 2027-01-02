#include "vessel.hpp"

#include <algorithm>
#include <map>
#include <tuple>

#include "ign/state.hpp"
#include "ign/wing.hpp"
#include "world_view.hpp"

using namespace godot;

namespace {

Vector3 to_godot(const ign::Vec3 &v) { return Vector3(v.x, v.y, v.z); }
ign::Vec3 to_core(const Vector3 &v) { return { v.x, v.y, v.z }; }
Quaternion to_godot(const ign::Quat &q) { return Quaternion(q.x, q.y, q.z, q.w); }
Array to_array(const ign::Vec3 &v) { return Array::make(v.x, v.y, v.z); }
ign::Vec3 from_array(const Array &a) { return a.size() == 3 ? ign::Vec3(a[0], a[1], a[2]) : ign::Vec3(); }

ign::AirState engine_air(IgnWorldView *world, const ign::Flight &flight) {
	ign::AirState air = world->air_at(flight);
	air.underwater = world->height_over_sea(flight) < 0.0;
	return air;
}

ign::VesselPart to_part(const Dictionary &d) {
	ign::VesselPart p;
	const auto number = [&](const char *name, double usual) { return static_cast<double>(d.get(name, usual)); };
	const auto vector = [&](const char *name) { return to_core(d.get(name, Vector3())); };
	p.name = String(d.get("name", "")).utf8().get_data();
	p.parent = d.get("parent", -1);
	p.stage = d.get("stage", -1);
	p.center = vector("center");
	p.dry_mass = number("dry_mass", 0.0);
	p.heat_capacity = number("heat_capacity", p.heat_capacity);
	p.temperature = std::max(1.0, number("temperature", p.temperature));
	p.initial_temperature = p.temperature;
	p.failure_temperature = std::max(1.0, number("failure_temperature", p.failure_temperature));
	p.emissivity = std::clamp(number("emissivity", p.emissivity), 0.0, 1.0);
	p.skin_area = number("skin_area", 0.0);
	p.ablative = d.get("ablative", false);
	p.radius = number("radius", 0.5);
	p.height = number("height", 1.0);
	p.fuel = number("fuel", 0.0);
	p.capacity = number("capacity", 0.0);
	p.splits = d.get("splits", false);
	p.eject = to_core(d.get("eject", Vector3(0, -1, 0)));
	p.eject_speed = number("eject_speed", 0.9);
	p.solid = d.get("solid", false);
	p.propeller = d.get("propeller", false);
	p.turbojet = d.get("turbojet", false);
	const int kind = d.get("intake", 0);
	p.intake = kind >= 0 && kind <= ign::VesselPart::Recessed ? static_cast<ign::VesselPart::Intake>(kind) : ign::VesselPart::None;
	p.integral_intakes = d.get("integral_intakes", false);
	p.afterburner = d.get("afterburner", false);
	p.mouth_radius = number("mouth_radius", 0.0);
	p.lip_radius = number("lip_radius", 0.0);
	p.thrust = p.afterburner ? 0.0 : number("thrust", 0.0);
	p.exhaust_space = number("exhaust_space", 0.0);
	p.exhaust_ground = number("exhaust_ground", 0.0);
	p.gimbal = number("gimbal", 0.0);
	p.nozzle = vector("nozzle");
	p.running = !p.afterburner && d.get("running", false);
	p.wheel_torque = number("wheel_torque", 0.0);
	const Quaternion turn = d.get("turn", Quaternion());
	p.turn = ign::Quat(turn.w, turn.x, turn.y, turn.z).normalized();
	const Array jets = d.get("jets", Array());
	for (int i = 0; i < jets.size(); ++i) {
		const Dictionary j = jets[i];
		p.jets.push_back({ to_core(j.get("at", Vector3())), to_core(j.get("push", Vector3())) });
	}
	p.jet_exhaust = number("jet_exhaust", 700.0);
	p.gas = number("gas", 0.0);
	p.gas_capacity = number("gas_capacity", 0.0);
	p.port = d.get("port", false);
	p.port_at = vector("port_at");
	p.port_axis = to_core(d.get("port_axis", Vector3(0, 1, 0)));
	p.seats = d.get("seats", 0);
	const Array fins = d.get("fins", Array());
	for (int i = 0; i < fins.size(); ++i) {
		const Dictionary f = fins[i];
		p.fins.push_back({ to_core(f.get("at", Vector3())), to_core(f.get("normal", Vector3(1, 0, 0))), static_cast<double>(f.get("area", 0.5)), static_cast<double>(f.get("steer", 0.0)) });
		ign::Fin &fin = p.fins.back();
		const int role = f.get("role", 0);
		if (role >= ign::Fin::Aileron && role <= ign::Fin::Elevon) {
			fin.role = static_cast<ign::Fin::Role>(role);
			fin.hinge = to_core(f.get("hinge", Vector3()));
			fin.axis = to_core(f.get("axis", Vector3())).normalized();
			fin.trim = f.get("trim", 0.0);
			fin.deflection = fin.trim;
		}
	}
	p.chute = number("chute", 0.0);
	p.chute_at = vector("chute_at");
	p.chute_armed = d.get("chute_armed", false);
	p.chute_open = number("chute_open", 0.0);
	p.brake_chute.area = std::max(0.0, number("brake_chute_area", 0.0));
	p.brake_chute.at = vector("brake_chute_at");
	if (d.has("airbrake_panels")) {
		const Array panels = d["airbrake_panels"];
		p.airbrake.area = std::max(0.0, number("airbrake_area", 0.0));
		p.airbrake.travel = std::clamp(number("airbrake_travel", 0.0), 0.0, ign::pi / 2);
		for (int i = 0; i < panels.size(); ++i) {
			const Dictionary panel = panels[i];
			p.airbrake.panels.push_back({ to_core(panel["hinge"]), to_core(panel["arm"]), to_core(panel["lift"]) });
		}
	}
	return p;
}

Dictionary from_part(const ign::VesselPart &p) {
	Dictionary d;
	d["name"] = String::utf8(p.name.c_str());
	d["parent"] = p.parent;
	d["stage"] = p.stage;
	d["fuel"] = p.fuel;
	d["temperature"] = p.temperature;
	if (p.ablative) {
		d["scorch"] = p.scorch;
	}
	d["capacity"] = p.capacity;
	d["running"] = p.running;
	d["propeller"] = p.propeller;
	d["turbojet"] = p.turbojet;
	d["intake"] = int(p.intake);
	if (p.intake != ign::VesselPart::None) {
		d["intake_capacity"] = p.intake_capacity();
	}
	if (p.integral_intakes) {
		d["integral_intakes"] = true;
	}
	d["afterburner"] = p.afterburner;
	d["chute_armed"] = p.chute_armed;
	d["chute_open"] = p.chute_open;
	if (!p.airbrake.panels.empty()) {
		d["airbrake_extension"] = p.airbrake.extension;
	}
	if (p.brake_chute.area > 0.0) {
		d["brake_chute_state"] = int(p.brake_chute.state);
		d["brake_chute_progress"] = p.brake_chute.progress;
	}
	d["gas"] = p.gas;
	d["member"] = p.member;
	d["kept_stage"] = p.kept_stage;
	d["kept_running"] = p.kept_running;
	d["splits"] = p.splits;
	d["eject"] = to_array(p.eject);
	d["eject_speed"] = p.eject_speed;
	return d;
}

// Calculated in the background, and only once for all vessels with the same shape: old stages come in
// large numbers.
// Identical geometry can be partitioned into different parts. Include each run's
// owner and end in the key, not the names (renaming doesn't change geometry).
using WindKey = std::tuple<size_t, bool, int, int, std::vector<std::pair<int, int>>>;
std::map<WindKey, std::shared_future<ign::WindTable>> known;

std::shared_future<ign::WindTable> wind_table_of(std::vector<ign::Vec3> corners, bool paired,
		int parts, const std::vector<std::pair<int, int>> &runs, int thermal_only) {
	size_t key = corners.size();
	for (const ign::Vec3 &c : corners) {
		for (const double x : { c.x, c.y, c.z }) {
			key = key * 1099511628211ULL ^ std::hash<float>()(static_cast<float>(std::round(x * 1000.0)));
		}
	}
	const WindKey lookup{ key, paired, parts, thermal_only, runs };
	const auto found = known.find(lookup);
	if (found != known.end()) {
		return found->second;
	}
	if (known.size() > 60) {
		for (auto entry = known.begin(); entry != known.end();) {
			entry = entry->second.wait_for(std::chrono::seconds(0)) == std::future_status::ready ? known.erase(entry) : std::next(entry);
		}
	}
	const std::shared_future<ign::WindTable> out = std::async(std::launch::async, [corners = std::move(corners), paired, parts, runs, thermal_only] {
		ign::WindOwners owners;
		owners.parts = parts;
		owners.thermal_only = thermal_only;
		owners.triangle.reserve(corners.size() / 3);
		for (const auto &[part, end] : runs) {
			owners.triangle.resize(end / 3, part);
		}
		return paired ? ign::WindTable::paired(corners, 220, 40, owners) : ign::WindTable(corners, 220, 40, owners);
	}).share();
	known[lookup] = out;
	return out;
}

} // namespace

void IgnVessel::forget_wind_tables() { known.clear(); }

void IgnVessel::set_parts(const Array &parts) {
	last = ign::Vessel::Forces();
	new_wind = {};
	vessel.wind = {};
	vessel.parts.clear();
	for (int i = 0; i < parts.size(); ++i) {
		vessel.parts.push_back(to_part(parts[i]));
	}
	vessel.forget_held_attitude();
}

Dictionary IgnVessel::build_wing(const Array &sections, double dihedral, bool port, const Vector3 &cut) {
	std::vector<ign::WingSection> shape;
	for (int i = 0; i < sections.size(); ++i) {
		const Dictionary s = sections[i];
		ign::WingSection section;
		section.span = s.get("span", 0.0);
		section.forward = s.get("forward", 0.0);
		section.chord = s.get("chord", 1.0);
		section.thickness = s.get("thickness", 0.1);
		section.incidence = s.get("incidence", 0.0);
		section.camber = s.get("camber", 0.0);
		section.biconvex = s.get("biconvex", false);
		shape.push_back(section);
	}
	const ign::WingMesh wing = ign::build_wing(shape, dihedral, port);
	Dictionary result;
	if (wing.points.empty()) {
		return result;
	}
	const auto skin = [](const ign::WingMesh &mesh) {
		Dictionary data;
		PackedVector3Array points;
		PackedInt32Array indices;
		for (const ign::Vec3 &point : mesh.points) {
			points.push_back(to_godot(point));
		}
		for (const auto &triangle : mesh.triangles) {
			// Godot sees clockwise triangles from outside.
			indices.push_back(triangle[0]);
			indices.push_back(triangle[2]);
			indices.push_back(triangle[1]);
		}
		data["points"] = points;
		data["indices"] = indices;
		return data;
	};
	result = skin(wing);
	if (cut.z > 0) {
		const auto split = ign::cut_wing(wing, cut.x, cut.y, cut.z, port);
		if (split.area > 0) {
			result["fixed"] = skin(split.fixed);
			result["moving"] = skin(split.moving);
			result["hinge"] = to_godot(split.hinge);
			result["axis"] = to_godot(split.axis);
			result["control_center"] = to_godot(split.center);
			result["control_area"] = split.area;
		}
	}
	Array panels;
	for (const ign::WingPanel &panel : wing.panels) {
		Dictionary fin;
		fin["at"] = to_godot(panel.center);
		fin["normal"] = to_godot(panel.normal);
		fin["area"] = panel.area;
		panels.push_back(fin);
	}
	result["panels"] = panels;
	result["area"] = wing.area;
	return result;
}

Dictionary IgnVessel::get_open_nacelles() const {
	Dictionary open;
	const auto mark = [&](int index) {
		if (index >= 0) {
			open[StringName(vessel.parts[index].name.c_str())] = true;
		}
	};
	for (int i = 0; i < static_cast<int>(vessel.parts.size()); ++i) {
		const auto &part = vessel.parts[i];
		if (part.intake != ign::VesselPart::None && vessel.open_intake(i)) {
			mark(i);
			mark(vessel.intake_owner(i));
		}
		if (part.turbojet) {
			mark(vessel.exhaust_extension(i));
		}
	}
	return open;
}

void IgnVessel::set_shape(const PackedVector3Array &faces, bool paired, const Dictionary &part_ends, const Dictionary &thermal_faces) {
	// Resolve scene names on the main thread. Tree order can differ from core order
	// after docking, loading or staging. Missing parts (e.g. stowed gear) get zero.
	std::vector<std::pair<int, int>> runs;
	std::map<std::string, int> index;
	ERR_FAIL_COND(!thermal_faces.is_empty() && part_ends.is_empty());
	if (!part_ends.is_empty()) {
		for (int i = 0; i < static_cast<int>(vessel.parts.size()); ++i) {
			index[vessel.parts[i].name] = i;
		}
		const Array names = part_ends.keys();
		int previous = 0;
		for (int i = 0; i < names.size(); ++i) {
			const String name = names[i];
			const auto part = index.find(name.utf8().get_data());
			const int end = part_ends[names[i]];
			ERR_FAIL_COND(part == index.end() || end < previous || end > faces.size() || end % 3 != 0);
			if (end > previous) {
				runs.emplace_back(part->second, end);
			}
			previous = end;
		}
		ERR_FAIL_COND(previous != faces.size());
	}
	std::vector<ign::Vec3> corners;
	corners.reserve(faces.size());
	for (int64_t i = 0; i < faces.size(); ++i) {
		corners.push_back(to_core(faces[i]));
	}
	low = high = corners.empty() ? ign::Vec3() : corners[0];
	for (const ign::Vec3 &c : corners) {
		low = { std::min(low.x, c.x), std::min(low.y, c.y), std::min(low.z, c.z) };
		high = { std::max(high.x, c.x), std::max(high.y, c.y), std::max(high.z, c.z) };
	}
	// Add these after computing the physical bounds. Do not expose the jet's
	// internal exit lip when its extension is the actual terminal nozzle.
	const Array extra_names = thermal_faces.keys();
	for (int i = 0; i < extra_names.size(); ++i) {
		const String name = extra_names[i];
		const auto part = index.find(name.utf8().get_data());
		ERR_FAIL_COND(part == index.end());
		if (vessel.parts[part->second].turbojet && vessel.exhaust_extension(part->second) >= 0) {
			continue;
		}
		const PackedVector3Array extra = thermal_faces[extra_names[i]];
		ERR_FAIL_COND(extra.size() % 3 != 0);
		for (int64_t k = 0; k < extra.size(); ++k) {
			corners.push_back(to_core(extra[k]));
		}
		runs.emplace_back(part->second, static_cast<int>(corners.size()));
	}
	const int thermal_only = static_cast<int>((corners.size() - faces.size()) / 3);
	vessel.wind.forget_exposure();
	new_wind = wind_table_of(std::move(corners), paired, part_ends.is_empty() ? 0 : static_cast<int>(vessel.parts.size()), runs, thermal_only);
}

void IgnVessel::take_shape() {
	if (new_wind.valid() && (vessel.wind.empty() || new_wind.wait_for(std::chrono::seconds(0)) == std::future_status::ready)) {
		vessel.wind = new_wind.get();
		new_wind = {};
	}
}

Dictionary IgnVessel::get_exposed_areas(const Vector3 &flow) {
	Dictionary result;
	if (!is_shape_ready()) {
		return result;
	}
	const auto areas = vessel.wind.exposed_areas(to_core(flow));
	if (areas.size() == vessel.parts.size()) {
		for (size_t i = 0; i < areas.size(); ++i) {
			result[StringName(vessel.parts[i].name.c_str())] = areas[i];
		}
	}
	return result;
}

void IgnVessel::aim(IgnWorldView *world, const Vector3 &direction, const Vector3 &pointer) {
	ERR_FAIL_NULL(world);
	controls.pointer = to_core(pointer);
	controls.direction = world->to_fixed() * to_core(direction);
}

void IgnVessel::push(IgnWorldView *world, const Vector3 &acceleration) {
	ERR_FAIL_NULL(world);
	controls.push = vessel.q.conjugate() * (world->to_fixed() * to_core(acceleration));
}

double IgnVessel::get_push_limit(IgnWorldView *world, const Vector3 &direction) const {
	ERR_FAIL_NULL_V(world, 0.0);
	return vessel.push_limit(vessel.q.conjugate() * (world->to_fixed() * to_core(direction)));
}

namespace {

int find_part(const ign::Vessel &vessel, const StringName &name) {
	const std::string wanted = String(name).utf8().get_data();
	for (size_t k = 0; k < vessel.parts.size(); ++k) {
		if (vessel.parts[k].name == wanted) {
			return static_cast<int>(k);
		}
	}
	return -1;
}

Transform3D to_transform(const ign::Vessel::Member &m) { return Transform3D(Basis(to_godot(m.turn)), to_godot(m.at)); }

} // namespace

Transform3D IgnVessel::join(const Ref<IgnVessel> &other, const StringName &port, const StringName &other_port, int id, int other_id) {
	ERR_FAIL_COND_V(other.is_null() || other.ptr() == this, Transform3D());
	const int own = find_part(vessel, port), theirs = find_part(other->vessel, other_port);
	ERR_FAIL_COND_V(own < 0 || theirs < 0, Transform3D());
	burning = false;
	new_wind = {};
	return to_transform(vessel.join(other->vessel, own, theirs, id, other_id));
}

PackedInt32Array IgnVessel::get_members() const {
	PackedInt32Array out;
	for (const ign::Vessel::Member &m : vessel.members) {
		out.push_back(m.id);
	}
	return out;
}

int IgnVessel::get_member_of(const StringName &part) const {
	const int k = find_part(vessel, part);
	return k < 0 ? 0 : vessel.parts[k].member;
}

Dictionary IgnVessel::undock(const StringName &port) {
	Dictionary out;
	const int k = find_part(vessel, port);
	ERR_FAIL_COND_V(k < 0, out);
	ign::Vessel::Member moved;
	ign::Vessel left = vessel.undock(k, moved);
	if (left.parts.empty()) {
		return out;
	}
	Ref<IgnVessel> lower;
	lower.instantiate();
	new_wind = {};
	lower->vessel = std::move(left);
	burning = false;
	out["vessel"] = lower;
	out["moved"] = to_transform(moved);
	return out;
}

Transform3D IgnVessel::control(int id) {
	burning = false;
	const auto moved = vessel.control(id);
	if (moved.id != 0) {
		new_wind = {};
	}
	return to_transform(moved);
}

Array IgnVessel::name_ships(int own_id, int next_id) {
	Array out;
	vessel.name_members(own_id, next_id);
	for (const ign::Vessel::Member &m : vessel.members) {
		for (const ign::VesselPart &p : vessel.parts) {
			if (m.id != vessel.active && p.member == m.id && p.seats > 0) {
				Dictionary d;
				d["id"] = m.id;
				d["seat"] = StringName(String::utf8(p.name.c_str()));
				out.push_back(d);
				break;
			}
		}
	}
	return out;
}

Transform3D IgnVessel::get_moved() const { return to_transform(vessel.moved); }

Array IgnVessel::get_tanks() const {
	Array out;
	for (const ign::Vessel::Tanks &t : vessel.tanks()) {
		Dictionary d;
		d["key"] = StringName(String::utf8(vessel.parts[t.root].name.c_str()));
		d["member"] = t.member;
		d["fuel"] = t.fuel;
		d["capacity"] = t.capacity;
		out.push_back(d);
	}
	return out;
}

double IgnVessel::pump(const StringName &key, double amount) {
	const int k = find_part(vessel, key);
	return k < 0 ? 0.0 : vessel.pump(k, amount);
}

Ref<IgnVessel> IgnVessel::copy() const {
	Ref<IgnVessel> out;
	out.instantiate();
	out->vessel = vessel;
	return out;
}

void IgnVessel::rename(const StringName &part, const StringName &name) {
	const int k = find_part(vessel, part);
	ERR_FAIL_COND(k < 0);
	vessel.parts[k].name = String(name).utf8().get_data();
}

bool IgnVessel::is_port_free(const StringName &part) const {
	const int k = find_part(vessel, part);
	return k >= 0 && vessel.port_is_free(k);
}

Array IgnVessel::get_free_ports(IgnWorldView *world) const {
	Array out;
	ERR_FAIL_NULL_V(world, out);
	const Transform3D here = get_transform(world);
	for (size_t k = 0; k < vessel.parts.size(); ++k) {
		if (vessel.port_is_free(static_cast<int>(k))) {
			const ign::VesselPart &p = vessel.parts[k];
			Dictionary d;
			d["name"] = StringName(String::utf8(p.name.c_str()));
			d["own_at"] = to_godot(p.port_at);
			d["own_axis"] = to_godot(p.port_axis.normalized());
			d["at"] = here.xform(to_godot(p.port_at));
			d["axis"] = here.basis.xform(to_godot(p.port_axis.normalized()));
			out.push_back(d);
		}
	}
	return out;
}

PackedStringArray IgnVessel::get_docked_ports() const {
	PackedStringArray out;
	for (const ign::VesselPart &p : vessel.parts) {
		if (p.port && p.parent >= 0 && vessel.parts[p.parent].port) {
			out.push_back(String::utf8(p.name.c_str()));
		}
	}
	return out;
}

Dictionary IgnVessel::get_relative(IgnWorldView *world, const Ref<IgnVessel> &other) const {
	Dictionary d;
	ERR_FAIL_COND_V(!world || other.is_null(), d);
	const ign::System &system = world->system_core();
	ign::Flight f = other->vessel.flight;
	// Both at the same moment. It is never more than one picture.
	f.motion = ign::kepler_advance(f.motion, vessel.flight.time - f.time, system.body(f.reference).mu);
	f.time = vessel.flight.time;
	const ign::Flight seen = ign::seen_from(system, f, vessel.flight.reference);
	const ign::Vec3 r = seen.motion.r - vessel.flight.motion.r, v = seen.motion.v - vessel.flight.motion.v;
	const ign::Quat to_world = world->to_fixed().conjugate();
	d["place"] = to_godot(to_world * r);
	d["velocity"] = to_godot(to_world * v);
	d["distance"] = r.length();
	d["speed"] = v.length();
	d["same_body"] = f.reference == vessel.flight.reference;
	return d;
}

void IgnVessel::twist(IgnWorldView *world, const Vector3 &impulse) {
	ERR_FAIL_NULL(world);
	vessel.momentum += world->to_fixed() * to_core(impulse);
}

PackedFloat64Array IgnVessel::plan_meeting(IgnWorldView *world, const Ref<IgnVessel> &other, double behind, double arrives) const {
	PackedFloat64Array out;
	ERR_FAIL_COND_V(!world || other.is_null(), out);
	const ign::System &system = world->system_core();
	const ign::Flight &f = vessel.flight;
	const double lowest = system.body(f.reference).radius + world->top_of_air(f.reference) + 1000.0, r = f.motion.r.length();
	const double period = 2.0 * ign::pi * std::sqrt(r * r * r / system.body(f.reference).mu);
	const ign::Meeting m = arrives > 0.0 ? ign::correct_meeting(system, f, other->vessel.flight, f.time + 50.0, arrives, behind, lowest) :
											 ign::plan_meeting(system, f, other->vessel.flight, f.time + 60.0, 3.0 * period, behind, lowest);
	if (m.found) {
		for (const ign::Burn &b : m.burns) {
			for (const double x : { b.time, b.change.x, b.change.y, b.change.z }) {
				out.push_back(x);
			}
		}
	}
	return out;
}

Dictionary IgnVessel::get_closest(IgnWorldView *world, const Ref<IgnVessel> &other, double horizon) const {
	Dictionary d;
	ERR_FAIL_COND_V(!world || other.is_null(), d);
	std::vector<ign::Burn> ahead;
	if (burning) {
		ahead.push_back({ vessel.flight.time, ign::to_burn(vessel.flight, burn_total - (vessel.pushed - pushed_before)) });
	}
	for (size_t k = burning ? 1 : 0; k < planned.size(); ++k) {
		if (planned[k].time > vessel.flight.time) {
			ahead.push_back(planned[k]);
		}
	}
	const ign::Closest c = ign::find_closest(world->system_core(), vessel.flight, ahead, other->vessel.flight, horizon);
	d["found"] = c.found;
	d["time"] = c.time;
	d["distance"] = c.distance;
	d["speed"] = c.speed;
	d["place"] = to_array(c.place);
	d["other"] = to_array(c.other);
	return d;
}

Dictionary IgnVessel::get_launch_window(IgnWorldView *world, const Ref<IgnVessel> &other) const {
	Dictionary d;
	ERR_FAIL_COND_V(!world || other.is_null(), d);
	const ign::System &system = world->system_core();
	const ign::Flight &f = vessel.flight, &o = other->vessel.flight;
	if (f.reference != o.reference) {
		return d;
	}
	const ign::Vec3 normal = o.motion.r.cross(o.motion.v).normalized();
	const ign::Vec3 place = system.orientation(f.reference, f.time).conjugate() * f.motion.r.normalized();
	const auto off = [&](double wait) { return std::asin(std::clamp((system.orientation(f.reference, f.time + wait) * place).dot(normal), -1.0, 1.0)); };
	// The first moment that is as good as it gets within the next hours.
	double wait = 0.0, best = std::abs(off(0.0));
	for (double t = 0.0; t < 18000.0; t += 20.0) {
		const double now = std::abs(off(t));
		if (now < best - 0.004) {
			best = now;
			wait = t;
		}
	}
	const ign::Vec3 up = f.motion.r.normalized();
	d["wait"] = wait;
	d["off"] = best * 180.0 / ign::pi;
	d["direction"] = to_godot(world->to_fixed().conjugate() * normal.cross(up).normalized());
	return d;
}

bool IgnVessel::fly(IgnWorldView *world, double delta, bool stop_on_failure) {
	ERR_FAIL_NULL_V(world, false);
	take_shape();
	const auto air = [&](const ign::Flight &f) { return engine_air(world, f); };
	const ign::System &system = world->system_core();
	vessel.flight = ign::seen_from(system, vessel.flight, system.choose_reference(vessel.flight.motion.r, vessel.flight.reference, vessel.flight.time, vessel.flight.reference));
	double left = delta;
	while (left > 1e-9) {
		const double step = std::min(left, 0.25);
		vessel.advance(system, air, controls, step, stop_on_failure);
		if (stop_on_failure && vessel.overheated()) {
			return true; // The scene must rebuild wind and collision shapes before continuing.
		}
		left -= step;
		if (world->height_over_ground(vessel.flight) < 0.0) {
			return false;
		}
	}
	const ign::MassProperties m = vessel.mass();
	last = vessel.forces(air(vessel.flight), controls, m, 0.02);
	return true;
}

bool IgnVessel::coast(IgnWorldView *world, double delta) {
	ERR_FAIL_NULL_V(world, false);
	int hit = -1;
	const double start = vessel.flight.time;
	vessel.flight = ign::fly(world->system_core(), vessel.flight, vessel.flight.time + delta, {}, {}, &hit);
	vessel.update_temperatures({}, vessel.flight.time - start);
	vessel.momentum = ign::Vec3();
	last = ign::Vessel::Forces();
	for (auto &p : vessel.parts) {
		p.burns = p.reheat = false;
	}
	return hit < 0;
}

namespace {

// A body cannot be reached sooner than this, however it pulls: s.
double soonest_arrival(const ign::System &system, const ign::Flight &flight, int body, double top) {
	const ign::Motion m = ign::seen_from(system, flight, body).motion;
	const double radius = system.body(body).radius, height = m.r.length() - radius - top;
	return height / (m.v.length() + std::sqrt(2.0 * system.body(body).mu / radius));
}

} // namespace

int IgnVessel::drift(IgnWorldView *world, double until, bool burns_up, bool stop_on_failure) {
	ERR_FAIL_NULL_V(world, FLIES);
	take_shape();
	const ign::System &system = world->system_core();
	const auto air = [&](const ign::Flight &f) { return engine_air(world, f); };
	ign::Controls nobody = controls;
	nobody.throttle = 0.0;
	nobody.turn = ign::Vec3();
	nobody.jets = false;
	while (until - vessel.flight.time > 1e-9) {
		const double left = until - vessel.flight.time;
		vessel.flight = ign::seen_from(system, vessel.flight, system.choose_reference(vessel.flight.motion.r, vessel.flight.reference, vessel.flight.time, vessel.flight.reference));
		const int here = vessel.flight.reference;
		const double radius = system.body(here).radius, top = world->top_of_air(here);
		if (vessel.flight.motion.r.length() - radius > top) {
			hot = 0.0;
			double safe = HUGE_VAL;
			for (int i = 0; i < system.size(); ++i) {
				const ign::Elements orbit = ign::Elements::from_motion(vessel.flight.motion, system.body(here).mu);
				if (i == here && orbit.is_closed() && orbit.periapsis() - radius > top + 200.0) {
					safe = std::min(safe, 0.5 * orbit.period(system.body(here).mu)); // Stays above it.
				} else {
					safe = std::min(safe, soonest_arrival(system, vessel.flight, i, world->top_of_air(i)));
				}
			}
			const double step = std::min(left, std::max(safe, 0.5));
			if (step > 0.5) {
				int hit = -1;
				const double start = vessel.flight.time;
				vessel.flight = ign::fly(system, vessel.flight, vessel.flight.time + step, {}, {}, &hit);
				vessel.update_temperatures({}, vessel.flight.time - start);
				vessel.momentum = ign::Vec3();
				if (hit >= 0) {
					return HITS;
				}
				continue;
			}
		}
		const double step = std::min(left, 0.25);
		vessel.advance(system, air, nobody, step, stop_on_failure);
		if (stop_on_failure && vessel.overheated()) {
			return FLIES;
		}
		const ign::AirState now = world->air_at(vessel.flight);
		// The same measure as for the glow around a returning capsule: 1 is a return from an orbit.
		const double speed = (vessel.flight.motion.v - now.velocity).length() * 0.001;
		const double heat = (std::sqrt(now.density) * speed * speed * speed * speed * 100.0 - 2.6) / 4.5;
		hot = heat > 0.7 ? hot + step : std::max(hot - step, 0.0);
		if (burns_up && hot > 4.0) {
			return BURNT;
		}
		if (get_clearance(world) < 0.0) {
			return HITS;
		}
	}
	last = vessel.forces(air(vessel.flight), nobody, vessel.mass(), 0.02);
	return FLIES;
}

double IgnVessel::reach_down(const ign::Vec3 &up) const {
	const ign::Vec3 down = vessel.q.conjugate() * up * -1.0, center = vessel.mass().center;
	double out = 0.0;
	for (int k = 0; k < 8; ++k) {
		const ign::Vec3 corner(k & 1 ? high.x : low.x, k & 2 ? high.y : low.y, k & 4 ? high.z : low.z);
		out = std::max(out, (corner - center).dot(down));
	}
	return out;
}

double IgnVessel::get_clearance(IgnWorldView *world) const {
	ERR_FAIL_NULL_V(world, 0.0);
	return world->height_over_ground(vessel.flight) - reach_down(vessel.flight.motion.r.normalized());
}

double IgnVessel::get_sea_clearance(IgnWorldView *world) const {
	ERR_FAIL_NULL_V(world, HUGE_VAL);
	return world->is_over_sea(vessel.flight) ? world->height_over_sea(vessel.flight) - reach_down(vessel.flight.motion.r.normalized()) : HUGE_VAL;
}

void IgnVessel::begin_rest(IgnWorldView *world) {
	ERR_FAIL_NULL(world);
	const ign::Quat body = world->system_core().orientation(vessel.flight.reference, vessel.flight.time).conjugate();
	rest_place = body * vessel.flight.motion.r;
	rest_turn = (body * vessel.q).normalized();
	for (auto &part : vessel.parts) {
		part.brake_chute.begin_repack();
	}
	hot = 0.0;
	vessel.momentum = ign::Vec3();
}

void IgnVessel::settle(IgnWorldView *world) {
	ERR_FAIL_NULL(world);
	const ign::Vec3 up = vessel.flight.motion.r.normalized();
	const ign::Vec3 nose = vessel.q * ign::Vec3(0, 1, 0);
	const double steep = nose.dot(up);
	if (steep < 0.9) {
		// Falls over and lies on its side.
		const ign::Vec3 level = nose - up * steep;
		const ign::Vec3 lies = level.length() > 0.05 ? level.normalized() : up.any_perpendicular();
		const ign::Vec3 axis = nose.cross(lies);
		if (axis.length() > 1e-6) {
			vessel.q = (ign::Quat::from_axis_angle(axis.normalized(), std::acos(std::clamp(nose.dot(lies), -1.0, 1.0))) * vessel.q).normalized();
		}
	}
	vessel.flight.motion.r += up * -get_clearance(world);
	vessel.flight.motion.v = world->system_core().spin(vessel.flight.reference).cross(vessel.flight.motion.r);
	begin_rest(world);
}

void IgnVessel::keep(IgnWorldView *world) {
	ERR_FAIL_NULL(world);
	const ign::System &system = world->system_core();
	const double elapsed = world->get_time_seconds() - vessel.flight.time;
	vessel.flight.time = world->get_time_seconds();
	const ign::Quat body = system.orientation(vessel.flight.reference, vessel.flight.time);
	vessel.flight.motion.r = body * rest_place;
	vessel.flight.motion.v = system.spin(vessel.flight.reference).cross(vessel.flight.motion.r);
	vessel.q = (body * rest_turn).normalized();
	if (elapsed > 0.0) {
		vessel.update_temperatures(world->air_at(vessel.flight), elapsed);
	}
	const auto center = vessel.mass().center;
	last = ign::Vessel::Forces();
	for (auto &p : vessel.parts) {
		p.burns = p.reheat = false;
		for (auto &fin : p.fins) {
			if (fin.role != ign::Fin::Automatic) {
				fin.step(fin.command(center, controls.turn), elapsed);
			}
		}
		p.brake_chute.step(elapsed);
		p.airbrake.step(controls.airbrakes, elapsed);
	}
}

double IgnVessel::get_yield(IgnWorldView *world, const Vector3 &at, const Vector3 &direction) const {
	ERR_FAIL_NULL_V(world, 0.0);
	const ign::MassProperties m = vessel.mass();
	const ign::Quat to_vessel = vessel.q.conjugate() * world->to_fixed();
	const ign::Vec3 r = to_vessel * (to_core(at) - world->from_flight(vessel.flight)), d = to_vessel * to_core(direction);
	// Turning that follows from a unit impulse: the inverse of the symmetric tensor, by Cramer's rule.
	const ign::Vec3 l = r.cross(d), a = m.inertia.row[0], b = m.inertia.row[1], c = m.inertia.row[2];
	const double whole = a.dot(b.cross(c));
	if (std::abs(whole) < 1e-12) {
		return 1.0 / m.mass;
	}
	const ign::Vec3 turn = (b.cross(c) * l.x + c.cross(a) * l.y + a.cross(b) * l.z) * (1.0 / whole);
	return 1.0 / m.mass + turn.cross(r).dot(d);
}

Vector3 IgnVessel::get_velocity_at(IgnWorldView *world, const Vector3 &at) const {
	ERR_FAIL_NULL_V(world, Vector3());
	return get_ground_velocity(world) + get_ground_spin(world).cross(at - to_godot(world->from_flight(vessel.flight)));
}

void IgnVessel::hit(IgnWorldView *world, const Vector3 &at, const Vector3 &impulse) {
	ERR_FAIL_NULL(world);
	const ign::Quat fixed = world->to_fixed();
	const ign::Vec3 push = fixed * to_core(impulse);
	vessel.flight.motion.v += push * (1.0 / vessel.mass().mass);
	vessel.momentum += (fixed * (to_core(at) - world->from_flight(vessel.flight))).cross(push);
}

void IgnVessel::kick(IgnWorldView *world, const Vector3 &impulse, const Vector3 &lever) {
	ERR_FAIL_NULL(world);
	const ign::Quat fixed = world->to_fixed();
	const ign::Vec3 push = fixed * to_core(impulse);
	vessel.flight.motion.v += push * (1.0 / vessel.mass().mass);
	vessel.momentum += (fixed * to_core(lever)).cross(push);
}

void IgnVessel::shift(IgnWorldView *world, const Vector3 &offset) {
	ERR_FAIL_NULL(world);
	vessel.flight.motion.r += world->to_fixed() * to_core(offset);
}

Dictionary IgnVessel::get_danger(IgnWorldView *world) const {
	Dictionary d;
	ERR_FAIL_NULL_V(world, d);
	const ign::System &system = world->system_core();
	for (const ign::Leg &leg : path.legs) {
		const ign::Body &body = system.body(leg.reference);
		const double top = body.radius + world->top_of_air(leg.reference);
		const bool has_air = world->has_air(leg.reference);
		double time = HUGE_VAL;
		if (has_air && !leg.points.empty() && leg.points.front().r.length() < top) {
			time = leg.points.front().time;
		}
		for (size_t k = 1; has_air && k < leg.points.size() && !std::isfinite(time); ++k) {
			const double before = leg.points[k - 1].r.length(), after = leg.points[k].r.length();
			if (before >= top && after < top) {
				time = leg.points[k - 1].time + (leg.points[k].time - leg.points[k - 1].time) * (before - top) / (before - after);
			}
		}
		for (const ign::Flight &f : leg.lowest) {
			if (has_air && f.motion.r.length() < top) {
				// The points may lie too far apart to show it.
				ign::Elements entry = ign::Elements::from_motion(f.motion, body.mu);
				entry.true_anomaly = -std::acos(std::clamp((entry.semi_latus_rectum / top - 1.0) / std::max(entry.eccentricity, 1e-9), -1.0, 1.0));
				time = std::min(time, std::max(f.time + entry.time_since_periapsis(body.mu), leg.points.front().time));
			}
		}
		if (std::isfinite(time) || leg.hit >= 0) {
			d["kind"] = std::isfinite(time) ? "air" : "ground";
			d["body"] = String::utf8(body.id.c_str());
			d["time"] = std::isfinite(time) ? time : leg.points.back().time;
			return d;
		}
	}
	return d;
}

namespace {

Vector2 to_place(const ign::Vec3 &on) {
	const double degree = ign::pi / 180.0;
	return Vector2(std::asin(std::clamp(on.y, -1.0, 1.0)) / degree, std::atan2(-on.z, on.x) / degree);
}

} // namespace

Vector2 IgnVessel::get_flat_place(IgnWorldView *world, double wide) const {
	ERR_FAIL_NULL_V(world, Vector2());
	const ign::Quat body = world->system_core().orientation(vessel.flight.reference, vessel.flight.time).conjugate();
	const double far = vessel.flight.motion.r.length();
	const ign::Vec3 up = body * vessel.flight.motion.r.normalized();
	const ign::Vec3 side = up.any_perpendicular(), other = up.cross(side);
	const auto around = [&](double angle, double distance) { return side * (std::cos(angle) * distance) + other * (std::sin(angle) * distance); };
	const auto height = [&](const ign::Vec3 &offset) { return world->ground_height(vessel.flight.reference, (up * far + offset).normalized()); };
	double best = HUGE_VAL;
	ign::Vec3 found;
	for (int ring = 0; ring < 6; ++ring) {
		const int count = std::max(ring * 6, 1);
		for (int k = 0; k < count; ++k) {
			const ign::Vec3 at = around(2.0 * ign::pi * k / count, ring * 11.0);
			double least = height(at), most = least;
			for (int corner = 0; corner < 6; ++corner) {
				const double h = height(at + around(2.0 * ign::pi * corner / 6.0, wide + 0.6));
				least = std::min(least, h);
				most = std::max(most, h);
			}
			const double uneven = most - least + ring * 0.035;
			if (uneven < best) {
				best = uneven;
				found = at;
			}
		}
	}
	return to_place((up * far + found).normalized());
}

Vector3 IgnVessel::get_way_over_ground(IgnWorldView *world, double latitude, double longitude) const {
	ERR_FAIL_NULL_V(world, Vector3());
	const double degree = ign::pi / 180.0, lat = latitude * degree, lon = longitude * degree;
	const ign::Vec3 on(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon));
	const ign::Vec3 up = vessel.flight.motion.r.normalized();
	const ign::Vec3 way = world->system_core().orientation(vessel.flight.reference, vessel.flight.time) * on * vessel.flight.motion.r.length() - vessel.flight.motion.r;
	return to_godot(world->to_fixed().conjugate() * (way - up * way.dot(up)));
}

Transform3D IgnVessel::get_transform(IgnWorldView *world) const {
	ERR_FAIL_NULL_V(world, Transform3D());
	const ign::Quat turn = world->to_fixed().conjugate() * vessel.q;
	const ign::Vec3 place = world->from_flight(vessel.flight) - turn * vessel.mass().center;
	return Transform3D(Basis(to_godot(turn)), to_godot(place));
}

Vector3 IgnVessel::get_center_of_mass() const { return to_godot(vessel.mass().center); }
double IgnVessel::get_mass() const { return vessel.mass().mass; }

Vector3 IgnVessel::get_inertia() const {
	const ign::Mat3 i = vessel.mass().inertia;
	return Vector3(i.row[0].x, i.row[1].y, i.row[2].z);
}

Vector3 IgnVessel::get_ground_velocity(IgnWorldView *world) const {
	ERR_FAIL_NULL_V(world, Vector3());
	const ign::Vec3 v = vessel.flight.motion.v - world->system_core().spin(vessel.flight.reference).cross(vessel.flight.motion.r);
	return to_godot(world->to_fixed().conjugate() * v);
}

Vector3 IgnVessel::get_ground_spin(IgnWorldView *world) const {
	ERR_FAIL_NULL_V(world, Vector3());
	return to_godot(world->to_fixed().conjugate() * (vessel.spin() - world->system_core().spin(vessel.flight.reference)));
}

void IgnVessel::from_body(IgnWorldView *world, const Transform3D &transform, const Vector3 &velocity, const Vector3 &spin) {
	ERR_FAIL_NULL(world);
	const ign::Quat fixed = world->to_fixed();
	const Quaternion q = transform.basis.get_rotation_quaternion();
	const ign::Quat turn(q.w, q.x, q.y, q.z);
	const ign::Vec3 center = to_core(transform.origin) + turn * vessel.mass().center;
	vessel.flight = world->flight_at(center);
	const ign::Vec3 planet = world->system_core().spin(vessel.flight.reference);
	vessel.flight.motion.v = fixed * to_core(velocity) + planet.cross(vessel.flight.motion.r);
	vessel.q = (fixed * turn).normalized();
	vessel.set_spin(fixed * to_core(spin) + planet);
}

PackedVector3Array IgnVessel::get_push(IgnWorldView *world, double delta) {
	PackedVector3Array out;
	ERR_FAIL_NULL_V(world, out);
	take_shape();
	ign::AirState air = world->air_at(vessel.flight);
	const double sea_height = world->height_over_sea(vessel.flight);
	air.underwater = sea_height < 0.0;
	// Rockets carry oxygen, but every 10 m of water weigh as much as all the air.
	air.pressure += std::max(-sea_height, 0.0) / 10.1;
	const ign::MassProperties m = vessel.mass();
	// Whoever only floats does not hold an attitude against the sea.
	ign::Controls wanted = controls;
	if (sea_height < 0.5 && controls.throttle == 0.0) {
		wanted.hold = ign::Controls::Hold::Off;
	}
	last = vessel.forces(air, wanted, m, delta, delta);
	vessel.pushed += vessel.q * last.push * (delta / m.mass);
	vessel.consume(air, controls, delta);
	const ign::Quat to_world = world->to_fixed().conjugate();
	const ign::System &system = world->system_core();
	const ign::Vec3 r = vessel.flight.motion.r, planet = system.spin(vessel.flight.reference);
	// The ground turns, so a body at rest on it feels a little less than the full gravity.
	const ign::Vec3 v = vessel.flight.motion.v - planet.cross(r);
	ign::Vec3 a = system.gravity(system.snapshot(vessel.flight.time), vessel.flight.reference, r) + ign::turning_frame_acceleration(planet, r, v);
	ign::Vec3 torque = to_world * (vessel.q * last.torque);
	const double depth = 0.8 - sea_height;
	if (depth > 0.0) {
		// Floats: empty tanks and capsules are light.
		const double under = std::min(depth / 1.6, 1.0);
		a += r.normalized() * (9.81 * 2.0 * under) - v * (1.6 * under);
		torque -= to_world * (vessel.spin() - planet) * (m.inertia.row[0].x * 1.5 * under);
		// A capsule is heavy at the bottom: it turns its nose up, like Apollo did with balloons. Whatever is long lies down.
		if (controls.throttle == 0.0) {
			const ign::Vec3 nose = vessel.q * ign::Vec3(0, 1, 0), above = r.normalized(), side = vessel.q * ign::Vec3(1, 0, 0);
			const double steep = nose.dot(above);
			ign::Vec3 way;
			if (high.y - low.y < 1.6 * std::max(high.x - low.x, high.z - low.z)) {
				way = steep > -0.98 ? nose.cross(above) : side;
			} else {
				way = std::abs(steep) < 0.98 ? above.cross(nose) * steep : side * 0.2;
			}
			torque += to_world * way * (m.inertia.row[0].x * 1.8 * under);
		}
	}
	out.push_back(to_godot(to_world * (vessel.q * last.force + a * m.mass)));
	out.push_back(to_godot(torque));
	return out;
}

Array IgnVessel::fracture(const PackedStringArray &lost, const StringName &preferred) {
	std::vector<int> indices;
	for (int i = 0; i < lost.size(); ++i) {
		const int index = find_part(vessel, StringName(lost[i]));
		ERR_FAIL_COND_V(index < 0, Array());
		indices.push_back(index);
	}
	Array out;
	for (auto &piece : vessel.survivors(indices, find_part(vessel, preferred))) {
		Ref<IgnVessel> next;
		if (out.is_empty()) {
			next = Ref<IgnVessel>(this);
			new_wind = {};
			last = {};
			burning = false;
			hot = 0.0;
		} else {
			next.instantiate();
			next->controls.hold = ign::Controls::Hold::Off;
		}
		next->vessel = std::move(piece);
		out.push_back(next);
	}
	return out;
}

Array IgnVessel::activate_stage() {
	Array out;
	for (ign::Vessel &fallen : vessel.activate_stage()) {
		Ref<IgnVessel> lower;
		lower.instantiate();
		new_wind = {};
		lower->vessel = std::move(fallen);
		lower->controls.hold = ign::Controls::Hold::Off;
		out.push_back(lower);
	}
	return out;
}

PackedStringArray IgnVessel::get_part_names() const {
	PackedStringArray out;
	for (const ign::VesselPart &p : vessel.parts) {
		out.push_back(String::utf8(p.name.c_str()));
	}
	return out;
}

// A single assigned role can follow several local hinges on a bent or curved edge.
// Keep the scalar form for the original one-panel wings.
static void write_deflections(Dictionary &out, const StringName &key, const ign::VesselPart &part) {
	PackedFloat64Array angles;
	for (const auto &fin : part.fins) {
		if (fin.role != ign::Fin::Automatic) {
			angles.push_back(fin.deflection);
		}
	}
	if (angles.size() == 1) {
		out[key] = angles[0];
	} else if (!angles.is_empty()) {
		out[key] = angles;
	}
}

Dictionary IgnVessel::get_part_state(const StringName &name) const {
	const std::string wanted = String(name).utf8().get_data();
	size_t jet = 0;
	for (int i = 0; i < static_cast<int>(vessel.parts.size()); ++i) {
		const ign::VesselPart &p = vessel.parts[i];
		if (p.name == wanted) {
			Dictionary d = from_part(p);
			if (p.brake_chute.area > 0.0) {
				d["brake_chute_open"] = p.brake_chute.inflation();
			}
			d["mass"] = p.dry_mass + p.fuel + p.gas;
			d["heating_rate"] = p.heating_rate;
			d["aero_flux"] = p.aero_flux;
			d["heat_capacity"] = p.thermal_capacity();
			d["failure_temperature"] = p.failure_temperature;
			d["emissivity"] = p.emissivity;
			d["overheated"] = p.temperature >= p.failure_temperature;
			d["heat_load"] = (p.temperature - p.initial_temperature) / std::max(1e-6, p.failure_temperature - p.initial_temperature);
			write_deflections(d, "deflection", p);
			const bool installed = vessel.has_reheat(i);
			d["has_reheat"] = installed;
			d["reheat"] = installed && p.reheat && controls.afterburner && controls.throttle >= ign::VesselPart::reheat_throttle;
			d["burns"] = p.running && p.burns && (!p.turbojet || controls.throttle > 0.0);
			if (!p.jets.empty()) {
				PackedFloat32Array open;
				for (size_t k = 0; k < p.jets.size(); ++k) {
					open.push_back(jet + k < vessel.jets_open.size() ? static_cast<float>(vessel.jets_open[jet + k]) : 0.0f);
				}
				d["jets"] = open;
			}
			return d;
		}
		jet += p.jets.size();
	}
	return Dictionary();
}

Array IgnVessel::get_stages(double mach, double height) const {
	Array out;
	// The optional preview is a level run in the home atmosphere, not a delta-v estimate.
	ign::AirState air;
	air.height = std::max(0.0, height);
	air.pressure = std::exp(-air.height / 2800.0);
	air.density = 1.225 * air.pressure;
	const auto stages = mach < 0.0 ? vessel.stages(controls.afterburner) : vessel.stage_estimates(false, controls.afterburner, air, mach);
	for (const ign::Vessel::StageInfo &info : stages) {
		Dictionary d;
		d["stage"] = info.stage;
		d["speed_change"] = info.speed_change;
		d["duration"] = info.duration;
		d["thrust_space"] = info.thrust_space;
		d["thrust_ground"] = info.thrust_ground;
		d["ground_mass"] = info.ground_mass;
		d["ground_fuel"] = info.ground_fuel;
		d["ground_flow"] = info.ground_flow;
		d["jet_count"] = info.jets;
		d["intake_capacity"] = info.intake_capacity;
		d["integral_intakes"] = info.integral;
		d["intake_recovery"] = info.recovery / std::max(1, info.jets);
		d["air_supply"] = info.supply / std::max(1, info.jets);
		d["adjustable"] = info.adjustable / std::max(1, info.jets);
		d["mass"] = info.mass;
		out.push_back(d);
	}
	return out;
}

Dictionary IgnVessel::get_instruments(IgnWorldView *world) const {
	Dictionary d;
	ERR_FAIL_NULL_V(world, d);
	const ign::System &system = world->system_core();
	const ign::Flight &f = vessel.flight;
	const ign::Body &body = system.body(f.reference);
	const ign::Quat to_world = world->to_fixed().conjugate();
	const ign::MassProperties m = vessel.mass();
	const ign::Vec3 up = f.motion.r.normalized();
	const ign::Vec3 axis = system.orientation(f.reference, f.time) * ign::Vec3(0, 1, 0);
	ign::Vec3 east = axis.cross(up);
	east = east.length() > 1e-6 ? east.normalized() : up.any_perpendicular();
	const ign::Vec3 north = up.cross(east);
	const ign::Vec3 surface = f.motion.v - system.spin(f.reference).cross(f.motion.r);
	const ign::Elements orbit = ign::Elements::from_motion(f.motion, body.mu);
	const ign::Vec3 normal = f.motion.r.cross(f.motion.v).normalized();
	d["time"] = f.time;
	d["body"] = String::utf8(body.id.c_str());
	d["height"] = f.motion.r.length() - body.radius;
	d["ground_height"] = world->height_over_ground(f);
	d["surface_speed"] = surface.length();
	d["vertical_speed"] = surface.dot(up);
	d["orbit_speed"] = f.motion.v.length();
	d["apoapsis"] = orbit.is_closed() ? orbit.apoapsis() - body.radius : HUGE_VAL;
	d["periapsis"] = orbit.periapsis() - body.radius;
	d["time_to_apoapsis"] = orbit.time_to_apoapsis(body.mu);
	d["time_to_periapsis"] = orbit.time_to_periapsis(body.mu);
	d["period"] = orbit.period(body.mu);
	d["inclination"] = std::acos(std::clamp(normal.dot(axis), -1.0, 1.0)) * 180.0 / ign::pi;
	d["up"] = to_godot(to_world * up);
	d["north"] = to_godot(to_world * north);
	d["east"] = to_godot(to_world * east);
	d["surface_direction"] = surface.length() > 0.5 ? to_godot(to_world * surface.normalized()) : Vector3();
	d["orbit_direction"] = to_godot(to_world * f.motion.v.normalized());
	d["orbit_normal"] = to_godot(to_world * normal);
	d["nose"] = to_godot(to_world * (vessel.q * ign::Vec3(0, 1, 0)));
	d["turn"] = to_godot(to_world * vessel.q);
	d["mass"] = m.mass;
	d["thrust"] = last.thrust;
	d["rocket_thrust"] = last.rocket_thrust;
	d["jet_thrust"] = last.jet_thrust;
	const ign::AirState air = engine_air(world, f);
	const auto relative = vessel.q.conjugate() * (f.motion.v - air.velocity);
	d["air_velocity"] = to_godot(relative);
	if (controls.throttle > 0.0) {
		d["air_supply"] = vessel.flight_air_supply(air, relative.y);
	}
	const double forward = relative.y;
	double strongest = 0.0, total_fuel = 0.0, total_capacity = 0.0;
	bool installed = false, reheat = false;
	for (int i = 0; i < static_cast<int>(vessel.parts.size()); ++i) {
		const ign::VesselPart &p = vessel.parts[i];
		total_fuel += p.fuel;
		total_capacity += p.capacity;
		const bool fitted = vessel.has_reheat(i);
		installed = installed || fitted;
		reheat = reheat || (fitted && p.reheat);
		if (p.running) {
			strongest += p.is_air_breathing() ? vessel.engine_output(i, air, forward, 1.0, controls.afterburner).thrust : p.thrust;
		}
	}
	d["has_reheat"] = installed;
	d["reheat"] = reheat && controls.afterburner && controls.throttle >= ign::VesselPart::reheat_throttle;
	const double gravity = body.mu / f.motion.r.length_squared();
	const double r = f.motion.r.length(), highest = orbit.is_closed() ? orbit.apoapsis() : r;
	d["gravity"] = gravity;
	d["circular_speed"] = std::sqrt(body.mu / r);
	d["circular_speed_at_apoapsis"] = std::sqrt(body.mu / highest);
	d["speed_at_apoapsis"] = std::sqrt(orbit.semi_latus_rectum * body.mu) / highest;
	d["thrust_to_weight"] = strongest / (m.mass * gravity);
	d["load"] = last.force.length() / (m.mass * ign::standard_gravity);
	d["air_pressure"] = last.pressure;
	d["mach"] = last.mach;
	d["air_density"] = air.density;
	d["total_fuel"] = total_fuel;
	d["total_capacity"] = total_capacity;
	d["fuel"] = vessel.fuel_of_engines();
	d["fuel_capacity"] = vessel.capacity_of_engines();
	d["stage"] = vessel.current_stage();
	return d;
}

ign::Vessel::Landing IgnVessel::find_landing(IgnWorldView *world, const ign::Flight &start, double brake_to) const {
	const double radius = world->system_core().body(start.reference).radius;
	ign::Vessel ship = vessel;
	ship.flight = start;
	if (new_wind.valid()) {
		ship.wind = ign::WindTable(); // Still that of the shape before.
	}
	const auto air = [&](const ign::Flight &f) { return world->air_at(f); };
	const auto ground = [&](const ign::Flight &f) {
		const double height = f.motion.r.length() - radius;
		return height > 8000.0 ? height : world->height_over_ground(f);
	};
	return ship.landing(world->system_core(), air, ground, radius + world->top_of_air(start.reference), brake_to == -1.0 ? 0.0 : radius + brake_to);
}

namespace {

Dictionary describe_landing(IgnWorldView *world, const ign::Vessel::Landing &landing, double now) {
	Dictionary d;
	d["lands"] = landing.lands;
	if (!landing.lands) {
		return d;
	}
	const ign::System &system = world->system_core();
	const ign::Flight &f = landing.flight;
	const ign::Vec3 up = f.motion.r.normalized();
	const ign::Vec3 on = system.orientation(f.reference, f.time).conjugate() * up;
	const double degree = ign::pi / 180.0;
	d["body"] = String::utf8(system.body(f.reference).id.c_str());
	d["wait"] = f.time - now;
	d["latitude"] = std::asin(std::clamp(on.y, -1.0, 1.0)) / degree;
	d["longitude"] = std::atan2(-on.z, on.x) / degree;
	const ign::Vec3 to_sun = system.relative(0, f.reference, f.time).r - f.motion.r;
	d["sun"] = std::asin(std::clamp(to_sun.normalized().dot(up), -1.0, 1.0)) / degree;
	d["brakes"] = landing.brakes;
	return d;
}

} // namespace

double IgnVessel::get_air_center() {
	take_shape();
	return vessel.air_center();
}

// Hangar wind tunnel. Never burn fuel, actuate reaction wheels, or leave
// a simulated stick position on the actual vessel. Wait for its real wind table.
Dictionary IgnVessel::test_aircraft(const Vector3 &turn, double fuel) {
	Dictionary result;
	if (vessel.parts.empty() || (new_wind.valid() && new_wind.wait_for(std::chrono::seconds(0)) != std::future_status::ready)) {
		return result;
	}
	take_shape();
	ign::Vessel plane = vessel;
	plane.q = {};
	plane.momentum = {};
	for (auto &part : plane.parts) {
		part.fuel *= std::clamp(fuel, 0.0, 1.0);
		part.running = false;
		part.wheel_torque = part.chute_open = 0.0;
		part.brake_chute = {};
		part.airbrake.extension = 0.0;
		for (auto &fin : part.fins) {
			if (fin.role == ign::Fin::Automatic) {
				fin.steer = 0.0;
			}
		}
	}
	const auto mass = plane.mass();
	const auto sample = [&](double alpha, double beta, ign::Vec3 stick = {}) {
		alpha *= ign::pi / 180;
		beta *= ign::pi / 180;
		plane.flight.motion.v = ign::Vec3(std::sin(beta), std::cos(beta) * std::cos(alpha), -std::cos(beta) * std::sin(alpha)) * 40;
		ign::Controls input;
		input.hold = ign::Controls::Hold::Off;
		input.turn = stick;
		plane.set_surface_pose(mass.center, stick);
		return plane.forces({ 1.225, 1.0 }, input, mass, 0);
	};
	const auto lo = sample(3, 0), hi = sample(7, 0);
	const auto left = sample(5, -3), right = sample(5, 3);
	const auto base = sample(5, 0);
	const double lift = hi.force.z - lo.force.z;
	result["center"] = to_godot(mass.center);
	if (lift > 1e-3) {
		result["neutral"] = mass.center.y + (hi.torque.x - lo.torque.x) / lift;
	}
	result["sideslip"] = to_godot((right.torque - left.torque) * 0.5);
	result["pitch"] = base.torque.x;
	const double down = sample(5, 0, { -1, 0, 0 }).torque.x;
	const double up = sample(5, 0, { 1, 0, 0 }).torque.x;
	result["can_balance"] = down <= 0 && up >= 0 && up - down > 1e-3;
	const auto command = sample(5, 0, to_core(turn));
	result["response"] = to_godot(command.torque - base.torque);
	Dictionary angles;
	for (const auto &part : plane.parts) {
		write_deflections(angles, StringName(part.name.c_str()), part);
	}
	result["angles"] = angles;
	return result;
}

bool IgnVessel::is_shape_ready() {
	take_shape();
	return !new_wind.valid();
}

Dictionary IgnVessel::get_landing(IgnWorldView *world, double brake_to) const {
	ERR_FAIL_NULL_V(world, Dictionary());
	return describe_landing(world, find_landing(world, vessel.flight, brake_to), vessel.flight.time);
}

Dictionary IgnVessel::get_way_to(IgnWorldView *world, double latitude, double longitude, double brake_to) const {
	ERR_FAIL_NULL_V(world, Dictionary());
	const ign::System &system = world->system_core();
	const int body = vessel.flight.reference;
	const double degree = ign::pi / 180.0, lat = latitude * degree, lon = longitude * degree;
	const ign::Vec3 wanted(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon));
	const ign::Vec3 normal = vessel.flight.motion.r.cross(vessel.flight.motion.v).normalized();
	const double period = ign::Elements::from_motion(vessel.flight.motion, system.body(body).mu).period(system.body(body).mu);
	if (!std::isfinite(period)) {
		return get_landing(world, -1.0);
	}
	// Every second of waiting moves the landing by this angle along the path, over the turning ground.
	const double rate = 2.0 * ign::pi / period - system.spin(body).dot(normal);
	double wait = 0.0;
	ign::Vessel::Landing landing;
	for (int i = 0; i < 5; ++i) {
		const ign::Flight start = wait > 0.0 ? ign::fly(system, vessel.flight, vessel.flight.time + wait) : vessel.flight;
		landing = find_landing(world, start, brake_to);
		if (!landing.lands || start.reference != body) {
			break;
		}
		const ign::Vec3 there = landing.flight.motion.r.normalized();
		const ign::Vec3 goal = system.orientation(body, landing.flight.time) * wanted;
		double angle = std::atan2(normal.dot(there.cross(goal)), there.dot(goal) - normal.dot(there) * normal.dot(goal));
		if (i == 0 && angle < -0.02) {
			angle += 2.0 * ign::pi; // Just missed: next time.
		}
		const double more = angle / rate;
		if (std::abs(more) < 0.5) {
			break;
		}
		wait = std::max(wait + more, 0.0);
	}
	Dictionary d = describe_landing(world, landing, vessel.flight.time);
	d["brake_in"] = wait;
	return d;
}

namespace {

PackedFloat64Array to_numbers(const ign::Plan &plan) {
	PackedFloat64Array out;
	if (plan.found) {
		std::vector<ign::Burn> burns = plan.before;
		burns.push_back(plan.burn);
		for (const ign::Burn &burn : burns) {
			for (const double x : { burn.time, burn.change.x, burn.change.y, burn.change.z }) {
				out.push_back(x);
			}
		}
	}
	return out;
}

} // namespace

void IgnVessel::predict(IgnWorldView *world, const PackedFloat64Array &burns) {
	ERR_FAIL_NULL(world);
	if (!burning) {
		pushed_before = vessel.pushed;
	}
	planned.clear();
	for (int64_t i = 0; i + 3 < burns.size(); i += 4) {
		planned.push_back({ burns[i], { burns[i + 1], burns[i + 2], burns[i + 3] } });
	}
	// How long each of them takes: after the first one the ship is lighter, or has the next stage.
	double speed = 0.0, before = 0.0;
	for (ign::Burn &burn : planned) {
		speed += burn.change.length();
		const double until = vessel.burn_time(speed);
		burn.lasts = until - before;
		before = until;
	}
	path = ign::predict(world->system_core(), vessel.flight, planned, 3);
	// Same epoch and motion, but never disturb the live guidance or its burn handles.
	unpowered = planned.empty() ? ign::Prediction{} : ign::predict(world->system_core(), vessel.flight, {}, 3);
}

static Array describe_legs(IgnWorldView *world, const ign::Prediction &path) {
	Array out;
	ERR_FAIL_NULL_V(world, out);
	for (const ign::Leg &leg : path.legs) {
		const ign::Body &body = world->system_core().body(leg.reference);
		Dictionary d;
		d["body"] = String::utf8(body.id.c_str());
		d["begins"] = leg.points.front().time;
		d["ends"] = leg.points.back().time;
		// Burns change the path: what comes last counts.
		d["lowest"] = leg.lowest.empty() ? -1.0 : leg.lowest.back().motion.r.length() - body.radius;
		d["lowest_time"] = leg.lowest.empty() ? -1.0 : leg.lowest.back().time;
		d["highest"] = leg.highest.empty() ? -1.0 : leg.highest.back().motion.r.length() - body.radius;
		d["highest_time"] = leg.highest.empty() ? -1.0 : leg.highest.back().time;
		d["hits"] = leg.hit >= 0;
		PackedInt32Array indices;
		for (int index : leg.burns) {
			indices.push_back(index);
		}
		d["burns"] = indices;
		out.push_back(d);
	}
	return out;
}

Array IgnVessel::get_legs(IgnWorldView *world) const {
	return describe_legs(world, path);
}

Array IgnVessel::get_coast_legs(IgnWorldView *world) const {
	return describe_legs(world, unpowered);
}

PackedFloat64Array IgnVessel::plan_round(IgnWorldView *world, bool at_highest) const {
	ERR_FAIL_NULL_V(world, PackedFloat64Array());
	return to_numbers(ign::plan_round(world->system_core(), vessel.flight, at_highest));
}

PackedFloat64Array IgnVessel::plan_to_moon(IgnWorldView *world, const StringName &body, double height, double hours) const {
	ERR_FAIL_NULL_V(world, PackedFloat64Array());
	const ign::System &system = world->system_core();
	const int target = system.find(String(body).utf8().get_data());
	ERR_FAIL_COND_V(target < 0, PackedFloat64Array());
	return to_numbers(ign::plan_to_moon(system, vessel.flight, target, system.body(target).radius + height, hours * 3600.0,
			[&](double speed) { return vessel.burn_time(speed); }));
}

PackedFloat64Array IgnVessel::plan_again(IgnWorldView *world, const PackedFloat64Array &burns, const StringName &body, double height, double arrives) const {
	ERR_FAIL_NULL_V(world, PackedFloat64Array());
	const ign::System &system = world->system_core();
	const int target = system.find(String(body).utf8().get_data());
	ERR_FAIL_COND_V(target < 0, PackedFloat64Array());
	std::vector<ign::Burn> old;
	for (int64_t i = 0; i + 3 < burns.size(); i += 4) {
		old.push_back({ burns[i], { burns[i + 1], burns[i + 2], burns[i + 3] } });
	}
	return to_numbers(ign::plan_again(system, vessel.flight, old, target, system.body(target).radius + height,
			[&](double speed) { return vessel.burn_time(speed); }, arrives));
}

namespace {

constexpr double usual_height = 45000.0; // Of an orbit from which a ship leaves, if there is none yet, m.

struct Ends {
	int from = -1, to = -1;
	double low_from = 0.0, low_to = 0.0;
	ign::Vec3 normal;
};

Ends ends_of(const ign::System &system, const ign::Flight &flight, const StringName &from, const StringName &to, double height) {
	Ends out;
	out.from = system.find(String(from).utf8().get_data());
	out.to = system.find(String(to).utf8().get_data());
	if (out.from < 0 || out.to < 0) {
		return out;
	}
	out.low_from = system.body(out.from).radius + usual_height;
	out.low_to = height > 0.0 ? system.body(out.to).radius + height : 0.0;
	if (flight.reference != out.from || flight.motion.r.length() == 0.0) {
		return out; // Hangar or on-foot preview, not a live parking orbit.
	}
	const ign::Elements orbit = ign::Elements::from_motion(flight.motion, system.body(flight.reference).mu);
	if (orbit.is_closed() && orbit.periapsis() > system.body(out.from).radius) {
		out.low_from = orbit.semi_major_axis();
		out.normal = flight.motion.r.cross(flight.motion.v);
	}
	return out;
}

} // namespace

Dictionary IgnVessel::get_transfer(IgnWorldView *world, const StringName &from, const StringName &to, double height, double departs, double arrives) const {
	Dictionary d;
	ERR_FAIL_NULL_V(world, d);
	const ign::System &system = world->system_core();
	const Ends e = ends_of(system, vessel.flight, from, to, height);
	ERR_FAIL_COND_V(e.from < 0 || e.to < 0, d);
	const bool en_route = system.body(e.from).parent < 0;
	if (en_route && vessel.flight.reference != e.from) {
		return d;
	}
	const ign::Transfer t = en_route ? ign::intercept_at(system, vessel.flight, e.to, departs, arrives, e.low_to)
			: ign::transfer_at(system, e.from, e.to, departs, arrives, e.low_from, e.low_to, e.normal);
	d["found"] = t.found;
	if (!t.found) {
		return d;
	}
	d["departs"] = t.departs;
	d["arrives"] = t.arrives;
	d["leave"] = t.leave;
	d["stay"] = t.stay;
	// For a picture from above: the same moments for all three. In 1e9 m.
	const int star = en_route ? e.from : system.body(e.from).parent;
	const ign::Motion begin = en_route ? ign::kepler_advance(vessel.flight.motion, departs - vessel.flight.time, system.body(star).mu)
			: system.relative(e.from, star, departs);
	const ign::Motion ship{ begin.r, begin.v + t.out };
	const auto flat = [](const ign::Vec3 &r) { return Vector2(real_t(r.x * 1e-9), real_t(r.z * 1e-9)); };
	constexpr int parts = 96;
	PackedVector2Array path, first, second, first_orbit, second_orbit;
	for (int i = 0; i <= parts; ++i) {
		const double time = departs + (arrives - departs) * i / parts;
		path.push_back(flat(ign::kepler_advance(ship, time - departs, system.body(star).mu).r));
		first.push_back(flat(en_route ? ign::kepler_advance(begin, time - departs, system.body(star).mu).r : system.relative(e.from, star, time).r));
		second.push_back(flat(system.relative(e.to, star, time).r));
		first_orbit.push_back(en_route ? first[i] : flat(system.relative(e.from, star, departs + system.body(e.from).orbit.period(system.body(star).mu) * i / parts).r));
		second_orbit.push_back(flat(system.relative(e.to, star, departs + system.body(e.to).orbit.period(system.body(star).mu) * i / parts).r));
	}
	d["path"] = path;
	d["from"] = first;
	d["to"] = second;
	d["from_orbit"] = first_orbit;
	d["to_orbit"] = second_orbit;
	return d;
}

Dictionary IgnVessel::find_transfer(IgnWorldView *world, const StringName &from, const StringName &to, double height, double first, double last) const {
	Dictionary d;
	ERR_FAIL_NULL_V(world, d);
	const ign::System &system = world->system_core();
	const Ends e = ends_of(system, vessel.flight, from, to, height);
	ERR_FAIL_COND_V(e.from < 0 || e.to < 0, d);
	if (e.from == e.to || system.body(e.from).parent < 0 || system.body(e.from).parent != system.body(e.to).parent) {
		return d; // The two-planet search needs a common star.
	}
	const double until = last > first ? last : first + 1.05 * ign::transfer_rhythm(system, e.from, e.to);
	const ign::Transfer t = ign::best_transfer(system, e.from, e.to, first, until, e.low_from, e.low_to, e.normal);
	if (!t.found) {
		d["found"] = false;
		return d;
	}
	return get_transfer(world, from, to, height, t.departs, t.arrives);
}

Dictionary IgnVessel::get_transfer_chart(IgnWorldView *world, const StringName &from, const StringName &to, double height, double first, double last, int wide, int high) const {
	Dictionary d;
	ERR_FAIL_NULL_V(world, d);
	const ign::System &system = world->system_core();
	const Ends e = ends_of(system, vessel.flight, from, to, height);
	ERR_FAIL_COND_V(e.from < 0 || e.to < 0 || wide < 2 || high < 2, d);
	const bool en_route = system.body(e.from).parent < 0;
	if (en_route && vessel.flight.reference != e.from) {
		return d;
	}
	const double until = last > first ? last : first + (en_route ? 80.0 * 86400.0 : 1.05 * ign::transfer_rhythm(system, e.from, e.to));
	const double usual = en_route ? 60.0 * 86400.0 : ign::usual_transfer(system, e.from, e.to);
	const double shortest = en_route ? 0.1 * 86400.0 : 0.45 * usual;
	const double longest = 1.8 * usual;
	PackedFloat32Array cost; // Row by row, the shortest flights first. Negative: impossible.
	cost.resize(int64_t(wide) * high);
	for (int k = 0; k < high; ++k) {
		for (int i = 0; i < wide; ++i) {
			const double departs = first + (until - first) * i / (wide - 1), lasts = shortest + (longest - shortest) * k / (high - 1);
			const ign::Transfer t = en_route ? ign::intercept_at(system, vessel.flight, e.to, departs, departs + lasts, e.low_to)
					: ign::transfer_at(system, e.from, e.to, departs, departs + lasts, e.low_from, e.low_to, e.normal);
			cost[int64_t(k) * wide + i] = t.found ? float(t.leave + t.stay) : -1.0f;
		}
	}
	d["cost"] = cost;
	d["first"] = first;
	d["last"] = until;
	d["shortest"] = shortest;
	d["longest"] = longest;
	return d;
}

PackedFloat64Array IgnVessel::plan_transfer(IgnWorldView *world, const StringName &body, double height, double departs, double arrives) const {
	ERR_FAIL_NULL_V(world, PackedFloat64Array());
	const ign::System &system = world->system_core();
	const int target = system.find(String(body).utf8().get_data()), here = vessel.flight.reference;
	ERR_FAIL_COND_V(target < 0, PackedFloat64Array());
	if (system.body(here).parent < 0) {
		return to_numbers(ign::plan_intercept(system, vessel.flight, target, system.body(target).radius + height, departs, arrives,
				[&](double speed) { return vessel.burn_time(speed); }));
	}
	const double low = ign::Elements::from_motion(vessel.flight.motion, system.body(here).mu).semi_major_axis();
	const ign::Transfer t = ign::transfer_at(system, here, target, departs, arrives, low, 0.0, vessel.flight.motion.r.cross(vessel.flight.motion.v));
	return to_numbers(ign::plan_transfer(system, vessel.flight, target, system.body(target).radius + height, t,
			[&](double speed) { return vessel.burn_time(speed); }));
}

PackedFloat64Array IgnVessel::plan_home(IgnWorldView *world, double height) const {
	ERR_FAIL_NULL_V(world, PackedFloat64Array());
	const ign::System &system = world->system_core();
	const int home = system.body(vessel.flight.reference).parent;
	return home < 0 ? PackedFloat64Array() : to_numbers(ign::plan_home(system, vessel.flight, system.body(home).radius + height,
			[&](double speed) { return vessel.burn_time(speed); }));
}

PackedFloat64Array IgnVessel::plan_correction(IgnWorldView *world, const StringName &body, double height, double time, double arrives) const {
	ERR_FAIL_NULL_V(world, PackedFloat64Array());
	const ign::System &system = world->system_core();
	const int target = system.find(String(body).utf8().get_data());
	ERR_FAIL_COND_V(target < 0, PackedFloat64Array());
	return to_numbers(ign::plan_correction(system, vessel.flight, target, system.body(target).radius + height, time, arrives));
}

Vector3 IgnVessel::get_burn(IgnWorldView *world) const {
	ERR_FAIL_NULL_V(world, Vector3());
	if (path.at_burns.empty() || planned.empty()) {
		return Vector3();
	}
	return to_godot(world->to_fixed().conjugate() * ign::burn_direction(path.at_burns[0], planned[0].change));
}

void IgnVessel::begin_burn() {
	if (path.at_burns.empty() || planned.empty()) {
		return;
	}
	burning = true;
	burn_total = ign::burn_direction(path.at_burns[0], planned[0].change);
	pushed_before = vessel.pushed;
}

Vector3 IgnVessel::get_burn_left(IgnWorldView *world) const {
	ERR_FAIL_NULL_V(world, Vector3());
	if (!burning) {
		return get_burn(world);
	}
	const ign::Vec3 left = burn_total - (vessel.pushed - pushed_before);
	// Beyond the end nothing is left.
	return left.dot(burn_total) > 0.0 ? to_godot(world->to_fixed().conjugate() * left) : Vector3();
}

PackedFloat64Array IgnVessel::get_burn_left_as_plan() const {
	ign::Plan plan;
	plan.found = burning;
	plan.burn = { vessel.flight.time, ign::to_burn(vessel.flight, burn_total - (vessel.pushed - pushed_before)) };
	return to_numbers(plan);
}

double IgnVessel::get_braking_throttle(IgnWorldView *world, double stop_height) const {
	ERR_FAIL_NULL_V(world, 1.0);
	return vessel.braking_throttle(world->system_core(), [&](const ign::Flight &f) { return world->height_over_ground(f); }, stop_height);
}

Dictionary IgnVessel::get_place(IgnWorldView *world) const {
	Dictionary d;
	ERR_FAIL_NULL_V(world, d);
	const ign::System &system = world->system_core();
	const ign::Flight &f = vessel.flight;
	const ign::Vec3 p = system.orientation(f.reference, f.time).conjugate() * f.motion.r.normalized();
	d["body"] = String::utf8(system.body(f.reference).id.c_str());
	d["latitude"] = Math::rad_to_deg(std::asin(std::clamp(p.y, -1.0, 1.0)));
	d["longitude"] = Math::rad_to_deg(std::atan2(-p.z, p.x));
	d["height"] = world->height_over_ground(f);
	return d;
}

Dictionary IgnVessel::get_last_burn(IgnWorldView *world, double reserve, double horizon) const {
	Dictionary d;
	ERR_FAIL_NULL_V(world, d);
	const ign::Vessel::LastBurn burn = vessel.last_burn(world->system_core(), [&](const ign::Flight &f) { return world->air_at(f); },
			[&](const ign::Flight &f) { return world->height_over_ground(f); }, reserve, horizon);
	d["falls"] = burn.falls;
	d["possible"] = burn.possible;
	d["has_fuel"] = burn.has_fuel;
	d["is_strong"] = burn.is_strong;
	d["wait"] = burn.wait;
	d["lasts"] = burn.lasts;
	d["impact"] = burn.impact;
	d["speed"] = burn.speed;
	d["height"] = burn.height;
	return d;
}

Dictionary IgnVessel::get_way_to_daylight(IgnWorldView *world, double brake_to) const {
	ERR_FAIL_NULL_V(world, Dictionary());
	const ign::System &system = world->system_core();
	const double mu = system.body(vessel.flight.reference).mu;
	const double period = ign::Elements::from_motion(vessel.flight.motion, mu).period(mu);
	if (!std::isfinite(period)) {
		return get_landing(world, brake_to);
	}
	Dictionary best;
	double brightest = -1.0;
	constexpr int phases = 24;
	for (int i = 0; i < phases; ++i) {
		const double wait = 40.0 + period * i / phases;
		Dictionary d = describe_landing(world, find_landing(world, ign::fly(system, vessel.flight, vessel.flight.time + wait), brake_to), vessel.flight.time);
		if (!d.get("lands", false)) {
			continue;
		}
		d["brake_in"] = wait;
		const double sun = d["sun"];
		// Long shadows show the hills; a high sun hides them.
		const double nice = 90.0 - std::abs(sun - 35.0);
		if (sun > 18.0 && sun < 55.0) {
			return d;
		}
		if (nice > brightest) {
			brightest = nice;
			best = d;
		}
	}
	return best;
}

Dictionary IgnVessel::write() const {
	Dictionary d;
	Array parts;
	for (const ign::VesselPart &p : vessel.parts) {
		Dictionary saved = from_part(p);
		// Keep panel order within each named wing. JSON arrays also cover a
		// cranked wing whose individual hinges may be at different angles.
		if (!p.fins.empty()) {
			Array angles;
			for (const auto &fin : p.fins) {
				if (fin.role != ign::Fin::Automatic) {
					angles.push_back(fin.deflection);
				}
			}
			if (!angles.is_empty()) {
				saved["hinge_angles"] = angles;
			}
		}
		parts.push_back(saved);
	}
	d["parts"] = parts;
	d["reference"] = vessel.flight.reference;
	d["time"] = vessel.flight.time;
	d["place"] = to_array(vessel.flight.motion.r);
	d["velocity"] = to_array(vessel.flight.motion.v);
	d["turn"] = Array::make(vessel.q.w, vessel.q.x, vessel.q.y, vessel.q.z);
	d["momentum"] = to_array(vessel.momentum);
	d["throttle"] = controls.throttle;
	d["afterburner"] = controls.afterburner;
	d["uses_gas"] = controls.jets;
	Array members;
	for (const ign::Vessel::Member &m : vessel.members) {
		Dictionary one;
		one["id"] = m.id;
		one["turn"] = Array::make(m.turn.w, m.turn.x, m.turn.y, m.turn.z);
		one["at"] = to_array(m.at);
		members.push_back(one);
	}
	d["members"] = members;
	d["active"] = vessel.active;
	return d;
}

// The parts must already be there with their fixed values; those that are not in the data have
// fallen off.
void IgnVessel::read(const Dictionary &d) {
	std::vector<ign::VesselPart> kept;
	const Array parts = d.get("parts", Array());
	for (int i = 0; i < parts.size(); ++i) {
		const Dictionary saved = parts[i];
		const std::string name = String(saved.get("name", "")).utf8().get_data();
		for (const ign::VesselPart &p : vessel.parts) {
			if (p.name == name) {
				ign::VesselPart part = p;
				part.parent = saved.get("parent", -1);
				part.stage = saved.get("stage", -1);
				part.fuel = saved.get("fuel", 0.0);
				part.temperature = std::max(1.0, static_cast<double>(saved.get("temperature", p.temperature)));
				part.heating_rate = part.aero_flux = 0.0;
				part.scorch = p.ablative ? std::clamp(static_cast<double>(saved.get("scorch", 0.0)), 0.0, 1.0) : 0.0;
				part.running = !part.afterburner && saved.get("running", false);
				part.burns = part.reheat = false;
				if (!part.fins.empty()) {
					const Array angles = saved.get("hinge_angles", Array());
					int hinge = 0;
					for (auto &fin : part.fins) {
						if (fin.role == ign::Fin::Automatic) {
							continue;
						}
						const double angle = hinge < angles.size() ? double(angles[hinge]) : fin.trim;
						fin.deflection = std::isfinite(angle) ? std::clamp(angle, -fin.steer, fin.steer) : fin.trim;
						++hinge;
					}
				}
				part.chute_armed = saved.get("chute_armed", false);
				part.chute_open = saved.get("chute_open", 0.0);
				if (!part.airbrake.panels.empty()) {
					part.airbrake.extension = std::clamp(double(saved.get("airbrake_extension", 0.0)), 0.0, 1.0);
				}
				if (part.brake_chute.area > 0.0) {
					using Brake = ign::BrakeChute;
					const int state = saved.get("brake_chute_state", 0);
					part.brake_chute.state = state >= Brake::Ready && state <= Brake::Repacking ? Brake::State(state) : Brake::Ready;
					part.brake_chute.progress = std::clamp(double(saved.get("brake_chute_progress", 0.0)), 0.0, 1.0);
				}
				part.gas = saved.get("gas", p.gas);
				part.member = saved.get("member", 0);
				part.kept_stage = saved.get("kept_stage", -1);
				part.kept_running = saved.get("kept_running", false);
				part.splits = saved.get("splits", p.splits);
				if (saved.has("eject")) {
					part.eject = from_array(saved["eject"]);
					part.eject_speed = saved.get("eject_speed", p.eject_speed);
				}
				kept.push_back(part);
			}
		}
	}
	new_wind = {};
	vessel.wind.forget_exposure();
	vessel.parts = kept;
	last = ign::Vessel::Forces();
	vessel.flight.reference = d.get("reference", 0);
	vessel.flight.time = d.get("time", 0.0);
	vessel.flight.motion.r = from_array(d.get("place", Array()));
	vessel.flight.motion.v = from_array(d.get("velocity", Array()));
	const Array q = d.get("turn", Array());
	if (q.size() == 4) {
		vessel.q = ign::Quat(q[0], q[1], q[2], q[3]).normalized();
	}
	vessel.momentum = from_array(d.get("momentum", Array()));
	controls.throttle = d.get("throttle", 0.0);
	controls.afterburner = d.get("afterburner", false);
	// Restore actuator positions, never the input that moved them.
	controls.turn = {};
	controls.jet_stick = false;
	controls.airbrakes = false;
	controls.jets = d.get("uses_gas", false);
	vessel.members.clear();
	const Array members = d.get("members", Array());
	for (int i = 0; i < members.size(); ++i) {
		const Dictionary one = members[i];
		const Array turn = one.get("turn", Array());
		ign::Vessel::Member m;
		m.id = one.get("id", 0);
		if (turn.size() == 4) {
			m.turn = ign::Quat(turn[0], turn[1], turn[2], turn[3]).normalized();
		}
		m.at = from_array(one.get("at", Array()));
		vessel.members.push_back(m);
	}
	vessel.active = d.get("active", 0);
	vessel.forget_held_attitude();
}

void IgnVessel::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_parts", "parts"), &IgnVessel::set_parts);
	ClassDB::bind_method(D_METHOD("set_shape", "faces", "paired", "part_ends", "thermal_faces"), &IgnVessel::set_shape, DEFVAL(false), DEFVAL(Dictionary()), DEFVAL(Dictionary()));
	ClassDB::bind_method(D_METHOD("get_exposed_areas", "flow"), &IgnVessel::get_exposed_areas);
	ClassDB::bind_static_method("IgnVessel", D_METHOD("build_wing", "sections", "dihedral", "port", "cut"), &IgnVessel::build_wing, DEFVAL(false), DEFVAL(Vector3()));
	ClassDB::bind_method(D_METHOD("is_shape_ready"), &IgnVessel::is_shape_ready);
	ClassDB::bind_method(D_METHOD("set_throttle", "value"), &IgnVessel::set_throttle);
	ClassDB::bind_method(D_METHOD("get_throttle"), &IgnVessel::get_throttle);
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "throttle", PROPERTY_HINT_RANGE, "0,1"), "set_throttle", "get_throttle");
	ClassDB::bind_method(D_METHOD("set_afterburner", "value"), &IgnVessel::set_afterburner);
	ClassDB::bind_method(D_METHOD("get_afterburner"), &IgnVessel::get_afterburner);
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "afterburner"), "set_afterburner", "get_afterburner");
	ClassDB::bind_method(D_METHOD("set_airbrakes", "held"), &IgnVessel::set_airbrakes);
	ClassDB::bind_method(D_METHOD("get_airbrakes"), &IgnVessel::get_airbrakes);
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "airbrakes"), "set_airbrakes", "get_airbrakes");
	ClassDB::bind_method(D_METHOD("set_turn", "value"), &IgnVessel::set_turn);
	ClassDB::bind_method(D_METHOD("set_jet_turn", "value"), &IgnVessel::set_jet_turn);
	ClassDB::bind_method(D_METHOD("get_turn"), &IgnVessel::get_turn);
	ADD_PROPERTY(PropertyInfo(Variant::VECTOR3, "turn"), "set_turn", "get_turn");
	ClassDB::bind_method(D_METHOD("set_hold", "value"), &IgnVessel::set_hold);
	ClassDB::bind_method(D_METHOD("get_hold"), &IgnVessel::get_hold);
	ADD_PROPERTY(PropertyInfo(Variant::INT, "hold", PROPERTY_HINT_ENUM, "Off,Attitude,Direction"), "set_hold", "get_hold");
	ClassDB::bind_method(D_METHOD("aim", "world", "direction", "pointer"), &IgnVessel::aim, DEFVAL(Vector3(0, 1, 0)));
	ClassDB::bind_method(D_METHOD("fly", "world", "delta", "stop_on_failure"), &IgnVessel::fly, DEFVAL(false));
	ClassDB::bind_method(D_METHOD("coast", "world", "delta"), &IgnVessel::coast);
	ClassDB::bind_method(D_METHOD("get_transform", "world"), &IgnVessel::get_transform);
	ClassDB::bind_method(D_METHOD("get_center_of_mass"), &IgnVessel::get_center_of_mass);
	ClassDB::bind_method(D_METHOD("get_mass"), &IgnVessel::get_mass);
	ClassDB::bind_method(D_METHOD("get_inertia"), &IgnVessel::get_inertia);
	ClassDB::bind_method(D_METHOD("get_ground_velocity", "world"), &IgnVessel::get_ground_velocity);
	ClassDB::bind_method(D_METHOD("get_ground_spin", "world"), &IgnVessel::get_ground_spin);
	ClassDB::bind_method(D_METHOD("from_body", "world", "transform", "velocity", "spin"), &IgnVessel::from_body);
	ClassDB::bind_method(D_METHOD("set_surface_pose"), &IgnVessel::set_surface_pose);
	ClassDB::bind_method(D_METHOD("get_push", "world", "delta"), &IgnVessel::get_push);
	ClassDB::bind_method(D_METHOD("get_stage"), &IgnVessel::get_stage);
	ClassDB::bind_method(D_METHOD("activate_stage"), &IgnVessel::activate_stage);
	ClassDB::bind_method(D_METHOD("set_brake_chutes", "deploy"), &IgnVessel::set_brake_chutes);
	ClassDB::bind_method(D_METHOD("overheated"), &IgnVessel::overheated);
	ClassDB::bind_method(D_METHOD("fracture", "lost", "preferred"), &IgnVessel::fracture);
	ClassDB::bind_method(D_METHOD("get_part_names"), &IgnVessel::get_part_names);
	ClassDB::bind_method(D_METHOD("get_open_nacelles"), &IgnVessel::get_open_nacelles);
	ClassDB::bind_method(D_METHOD("get_part_state", "name"), &IgnVessel::get_part_state);
	ClassDB::bind_method(D_METHOD("get_stages", "mach", "height"), &IgnVessel::get_stages, DEFVAL(-1.0), DEFVAL(0.0));
	ClassDB::bind_method(D_METHOD("has_thrust"), &IgnVessel::has_thrust);
	ClassDB::bind_method(D_METHOD("get_instruments", "world"), &IgnVessel::get_instruments);
	ClassDB::bind_method(D_METHOD("get_landing", "world", "brake_to"), &IgnVessel::get_landing, DEFVAL(-1.0));
	ClassDB::bind_method(D_METHOD("get_way_to", "world", "latitude", "longitude", "brake_to"), &IgnVessel::get_way_to);
	ClassDB::bind_method(D_METHOD("predict", "world", "burns"), &IgnVessel::predict);
	ClassDB::bind_method(D_METHOD("has_path"), &IgnVessel::has_path);
	ClassDB::bind_method(D_METHOD("get_legs", "world"), &IgnVessel::get_legs);
	ClassDB::bind_method(D_METHOD("get_coast_legs", "world"), &IgnVessel::get_coast_legs);
	ClassDB::bind_method(D_METHOD("plan_round", "world", "at_highest"), &IgnVessel::plan_round);
	ClassDB::bind_method(D_METHOD("plan_to_moon", "world", "body", "height", "hours"), &IgnVessel::plan_to_moon);
	ClassDB::bind_method(D_METHOD("plan_again", "world", "burns", "body", "height", "arrives"), &IgnVessel::plan_again, DEFVAL(0.0));
	ClassDB::bind_method(D_METHOD("find_transfer", "world", "from", "to", "height", "first", "last"), &IgnVessel::find_transfer, DEFVAL(0.0));
	ClassDB::bind_method(D_METHOD("get_transfer", "world", "from", "to", "height", "departs", "arrives"), &IgnVessel::get_transfer);
	ClassDB::bind_method(D_METHOD("get_transfer_chart", "world", "from", "to", "height", "first", "last", "wide", "high"), &IgnVessel::get_transfer_chart);
	ClassDB::bind_method(D_METHOD("plan_transfer", "world", "body", "height", "departs", "arrives"), &IgnVessel::plan_transfer);
	ClassDB::bind_method(D_METHOD("plan_home", "world", "height"), &IgnVessel::plan_home);
	ClassDB::bind_method(D_METHOD("plan_correction", "world", "body", "height", "time", "arrives"), &IgnVessel::plan_correction, DEFVAL(0.0));
	ClassDB::bind_method(D_METHOD("get_burn", "world"), &IgnVessel::get_burn);
	ClassDB::bind_method(D_METHOD("begin_burn"), &IgnVessel::begin_burn);
	ClassDB::bind_method(D_METHOD("end_burn"), &IgnVessel::end_burn);
	ClassDB::bind_method(D_METHOD("is_burning"), &IgnVessel::is_burning);
	ClassDB::bind_method(D_METHOD("get_burn_left", "world"), &IgnVessel::get_burn_left);
	ClassDB::bind_method(D_METHOD("get_burn_left_as_plan"), &IgnVessel::get_burn_left_as_plan);
	ClassDB::bind_method(D_METHOD("get_burn_time", "speed_change"), &IgnVessel::get_burn_time);
	ClassDB::bind_method(D_METHOD("get_braking_throttle", "world", "stop_height"), &IgnVessel::get_braking_throttle);
	ClassDB::bind_method(D_METHOD("get_place", "world"), &IgnVessel::get_place);
	ClassDB::bind_method(D_METHOD("get_last_burn", "world", "reserve", "horizon"), &IgnVessel::get_last_burn);
	ClassDB::bind_method(D_METHOD("get_way_to_daylight", "world", "brake_to"), &IgnVessel::get_way_to_daylight);
	ClassDB::bind_method(D_METHOD("test_aircraft", "turn", "fuel"), &IgnVessel::test_aircraft);
	ClassDB::bind_method(D_METHOD("get_air_center"), &IgnVessel::get_air_center);
	ClassDB::bind_method(D_METHOD("next_stage_is_due"), &IgnVessel::next_stage_is_due);
	ClassDB::bind_method(D_METHOD("has_engines"), &IgnVessel::has_engines);
	ClassDB::bind_method(D_METHOD("has_sleeping_engines"), &IgnVessel::has_sleeping_engines);
	ClassDB::bind_method(D_METHOD("get_time"), &IgnVessel::get_time);
	ClassDB::bind_method(D_METHOD("write"), &IgnVessel::write);
	ClassDB::bind_method(D_METHOD("read", "data"), &IgnVessel::read);
	ClassDB::bind_method(D_METHOD("drift", "world", "until", "burns_up", "stop_on_failure"), &IgnVessel::drift, DEFVAL(false));
	ClassDB::bind_method(D_METHOD("get_clearance", "world"), &IgnVessel::get_clearance);
	ClassDB::bind_method(D_METHOD("get_sea_clearance", "world"), &IgnVessel::get_sea_clearance);
	ClassDB::bind_method(D_METHOD("begin_rest", "world"), &IgnVessel::begin_rest);
	ClassDB::bind_method(D_METHOD("settle", "world"), &IgnVessel::settle);
	ClassDB::bind_method(D_METHOD("keep", "world"), &IgnVessel::keep);
	ClassDB::bind_method(D_METHOD("get_danger", "world"), &IgnVessel::get_danger);
	ClassDB::bind_method(D_METHOD("get_yield", "world", "at", "direction"), &IgnVessel::get_yield);
	ClassDB::bind_method(D_METHOD("get_velocity_at", "world", "at"), &IgnVessel::get_velocity_at);
	ClassDB::bind_method(D_METHOD("hit", "world", "at", "impulse"), &IgnVessel::hit);
	ClassDB::bind_method(D_METHOD("shift", "world", "offset"), &IgnVessel::shift);
	ClassDB::bind_method(D_METHOD("kick", "world", "impulse", "lever"), &IgnVessel::kick);
	ClassDB::bind_method(D_METHOD("get_flat_place", "world", "wide"), &IgnVessel::get_flat_place);
	ClassDB::bind_method(D_METHOD("get_way_over_ground", "world", "latitude", "longitude"), &IgnVessel::get_way_over_ground);
	ClassDB::bind_method(D_METHOD("set_uses_gas", "value"), &IgnVessel::set_uses_gas);
	ClassDB::bind_method(D_METHOD("get_uses_gas"), &IgnVessel::get_uses_gas);
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "uses_gas"), "set_uses_gas", "get_uses_gas");
	ClassDB::bind_method(D_METHOD("push", "world", "acceleration"), &IgnVessel::push);
	ClassDB::bind_method(D_METHOD("get_push_limit", "world", "direction"), &IgnVessel::get_push_limit);
	ClassDB::bind_method(D_METHOD("has_jets"), &IgnVessel::has_jets);
	ClassDB::bind_method(D_METHOD("get_gas"), &IgnVessel::get_gas);
	ClassDB::bind_method(D_METHOD("get_gas_capacity"), &IgnVessel::get_gas_capacity);
	ClassDB::bind_method(D_METHOD("get_gas_speed"), &IgnVessel::get_gas_speed);
	ClassDB::bind_method(D_METHOD("join", "other", "port", "other_port", "id", "other_id"), &IgnVessel::join);
	ClassDB::bind_method(D_METHOD("get_members"), &IgnVessel::get_members);
	ClassDB::bind_method(D_METHOD("get_active"), &IgnVessel::get_active);
	ClassDB::bind_method(D_METHOD("renumber", "from", "to"), &IgnVessel::renumber);
	ClassDB::bind_method(D_METHOD("get_member_of", "part"), &IgnVessel::get_member_of);
	ClassDB::bind_method(D_METHOD("undock", "port"), &IgnVessel::undock);
	ClassDB::bind_method(D_METHOD("control", "id"), &IgnVessel::control);
	ClassDB::bind_method(D_METHOD("rename", "part", "name"), &IgnVessel::rename);
	ClassDB::bind_method(D_METHOD("name_ships", "own_id", "next_id"), &IgnVessel::name_ships);
	ClassDB::bind_method(D_METHOD("get_moved"), &IgnVessel::get_moved);
	ClassDB::bind_method(D_METHOD("get_tanks"), &IgnVessel::get_tanks);
	ClassDB::bind_method(D_METHOD("pump", "key", "amount"), &IgnVessel::pump);
	ClassDB::bind_method(D_METHOD("copy"), &IgnVessel::copy);
	ClassDB::bind_method(D_METHOD("is_port_free", "part"), &IgnVessel::is_port_free);
	ClassDB::bind_method(D_METHOD("is_alone"), &IgnVessel::is_alone);
	ClassDB::bind_method(D_METHOD("get_free_ports", "world"), &IgnVessel::get_free_ports);
	ClassDB::bind_method(D_METHOD("get_docked_ports"), &IgnVessel::get_docked_ports);
	ClassDB::bind_method(D_METHOD("get_relative", "world", "other"), &IgnVessel::get_relative);
	ClassDB::bind_method(D_METHOD("twist", "world", "impulse"), &IgnVessel::twist);
	ClassDB::bind_method(D_METHOD("plan_meeting", "world", "other", "behind", "arrives"), &IgnVessel::plan_meeting);
	ClassDB::bind_method(D_METHOD("get_closest", "world", "other", "horizon"), &IgnVessel::get_closest);
	ClassDB::bind_method(D_METHOD("get_launch_window", "world", "other"), &IgnVessel::get_launch_window);
	BIND_ENUM_CONSTANT(FLIES);
	BIND_ENUM_CONSTANT(HITS);
	BIND_ENUM_CONSTANT(BURNT);
	BIND_ENUM_CONSTANT(HOLD_OFF);
	BIND_ENUM_CONSTANT(HOLD_ATTITUDE);
	BIND_ENUM_CONSTANT(HOLD_DIRECTION);
}
