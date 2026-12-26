#pragma once

#include <godot_cpp/classes/ref_counted.hpp>

#include "system_def.hpp"

// Where all bodies are at any time. For scripts; the C++ side uses core().
//
// Positions are given in kilometres and as Vector3, which is exact enough to draw them, but not to
// calculate with them. Distances and speeds are full precision.
class IgnStarSystem : public godot::RefCounted {
	GDCLASS(IgnStarSystem, godot::RefCounted)

public:
	static godot::Ref<IgnStarSystem> create(const godot::Ref<IgnSystemDef> &def);

	const ign::System &core() const { return system; }

	godot::PackedStringArray get_body_ids() const;
	bool has_body(const godot::StringName &id) const { return index(id) >= 0; }
	godot::Vector3 get_position_km(const godot::StringName &body, const godot::StringName &origin, double time) const;
	double get_distance(const godot::StringName &body, const godot::StringName &origin, double time) const; // m
	double get_speed(const godot::StringName &body, const godot::StringName &origin, double time) const; // m/s
	double get_orbital_period(const godot::StringName &body) const; // s
	double get_sphere_of_influence(const godot::StringName &body) const; // m
	godot::Quaternion get_orientation(const godot::StringName &body, double time) const;

protected:
	static void _bind_methods();

private:
	int index(const godot::StringName &id) const;
	bool find(const godot::StringName &body, const godot::StringName &origin, int &a, int &b) const;

	ign::System system;
};
