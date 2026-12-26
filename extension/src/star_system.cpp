#include "star_system.hpp"

using namespace godot;

Ref<IgnStarSystem> IgnStarSystem::create(const Ref<IgnSystemDef> &def) {
	Ref<IgnStarSystem> out;
	ERR_FAIL_COND_V_MSG(def.is_null(), out, "A system definition is needed.");
	out.instantiate();
	PackedStringArray problems;
	out->system = def->build(&problems);
	for (const String &problem : problems) {
		WARN_PRINT(problem);
	}
	return out;
}

int IgnStarSystem::index(const StringName &id) const { return system.find(String(id).utf8().get_data()); }

bool IgnStarSystem::find(const StringName &body, const StringName &origin, int &a, int &b) const {
	a = index(body);
	b = index(origin);
	ERR_FAIL_COND_V_MSG(a < 0, false, vformat("Unknown body '%s'.", String(body)));
	ERR_FAIL_COND_V_MSG(b < 0, false, vformat("Unknown body '%s'.", String(origin)));
	return true;
}

PackedStringArray IgnStarSystem::get_body_ids() const {
	PackedStringArray out;
	for (int i = 0; i < system.size(); ++i) {
		out.push_back(String::utf8(system.body(i).id.c_str()));
	}
	return out;
}

Vector3 IgnStarSystem::get_position_km(const StringName &body, const StringName &origin, double time) const {
	int a, b;
	if (!find(body, origin, a, b)) {
		return Vector3();
	}
	const ign::Vec3 r = system.relative(a, b, time).r * 0.001;
	return Vector3(r.x, r.y, r.z);
}

double IgnStarSystem::get_distance(const StringName &body, const StringName &origin, double time) const {
	int a, b;
	return find(body, origin, a, b) ? system.relative(a, b, time).r.length() : 0.0;
}

double IgnStarSystem::get_speed(const StringName &body, const StringName &origin, double time) const {
	int a, b;
	return find(body, origin, a, b) ? system.relative(a, b, time).v.length() : 0.0;
}

double IgnStarSystem::get_orbital_period(const StringName &body) const {
	const int i = index(body);
	ERR_FAIL_COND_V_MSG(i < 0, 0.0, vformat("Unknown body '%s'.", String(body)));
	return system.body(i).parent < 0 ? 0.0 : system.body(i).orbit.period(system.orbit_mu(i));
}

double IgnStarSystem::get_sphere_of_influence(const StringName &body) const {
	const int i = index(body);
	ERR_FAIL_COND_V_MSG(i < 0, 0.0, vformat("Unknown body '%s'.", String(body)));
	return system.sphere_of_influence(i);
}

Quaternion IgnStarSystem::get_orientation(const StringName &body, double time) const {
	const int i = index(body);
	ERR_FAIL_COND_V_MSG(i < 0, Quaternion(), vformat("Unknown body '%s'.", String(body)));
	const ign::Quat q = system.orientation(i, time);
	return Quaternion(q.x, q.y, q.z, q.w);
}

void IgnStarSystem::_bind_methods() {
	ClassDB::bind_static_method("IgnStarSystem", D_METHOD("create", "definition"), &IgnStarSystem::create);
	ClassDB::bind_method(D_METHOD("get_body_ids"), &IgnStarSystem::get_body_ids);
	ClassDB::bind_method(D_METHOD("has_body", "id"), &IgnStarSystem::has_body);
	ClassDB::bind_method(D_METHOD("get_position_km", "body", "origin", "time"), &IgnStarSystem::get_position_km);
	ClassDB::bind_method(D_METHOD("get_distance", "body", "origin", "time"), &IgnStarSystem::get_distance);
	ClassDB::bind_method(D_METHOD("get_speed", "body", "origin", "time"), &IgnStarSystem::get_speed);
	ClassDB::bind_method(D_METHOD("get_orbital_period", "body"), &IgnStarSystem::get_orbital_period);
	ClassDB::bind_method(D_METHOD("get_sphere_of_influence", "body"), &IgnStarSystem::get_sphere_of_influence);
	ClassDB::bind_method(D_METHOD("get_orientation", "body", "time"), &IgnStarSystem::get_orientation);
}
