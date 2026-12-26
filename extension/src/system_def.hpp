#pragma once

#include <godot_cpp/classes/resource.hpp>
#include <godot_cpp/variant/typed_array.hpp>

#include "body_def.hpp"

// A star with its planets and moons.
class IgnSystemDef : public godot::Resource {
	GDCLASS(IgnSystemDef, godot::Resource)

	IGN_PROPERTY(godot::String, display_name, "")

public:
	void set_bodies(const godot::TypedArray<IgnBodyDef> &value);
	godot::TypedArray<IgnBodyDef> get_bodies() const { return bodies; }

	// Builds the system for the simulation. Bodies may be listed in any order.
	// Problems are added to `problems`; the bodies concerned are left out.
	ign::System build(godot::PackedStringArray *problems = nullptr) const;
	godot::PackedStringArray check() const;

protected:
	static void _bind_methods();

private:
	void body_changed() { emit_changed(); }

	godot::TypedArray<IgnBodyDef> bodies;
};
