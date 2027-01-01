#pragma once

#include <godot_cpp/classes/material.hpp>
#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/classes/resource.hpp>
#include <godot_cpp/variant/typed_array.hpp>

#include "ign/surface.hpp"
#include "property_macros.hpp"

// A rule for things on the ground of a planet: which, where, how many. See core/surface.hpp.
class IgnSurfaceRule : public godot::Resource {
	GDCLASS(IgnSurfaceRule, godot::Resource)

	IGN_PROPERTY(bool, enabled, true)
	// Permanent name: moved things are saved under it.
	IGN_PROPERTY(godot::StringName, id, "")
	// Increase it when a change of the rule gives the things other places. Saved changes of the old
	// version are forgotten then.
	IGN_PROPERTY(int, version, 1)

	IGN_PROPERTY(godot::Ref<godot::Material>, material, godot::Ref<godot::Material>())
	IGN_PROPERTY(godot::Ref<godot::Mesh>, far_mesh, godot::Ref<godot::Mesh>())
	IGN_PROPERTY(godot::Ref<godot::Material>, far_material, godot::Ref<godot::Material>())
	IGN_PROPERTY(double, far_from, 200.0)
	IGN_PROPERTY(bool, casts_shadow, true)

	IGN_PROPERTY(double, reach, 150.0)
	IGN_PROPERTY(double, cell, 32.0)
	IGN_PROPERTY(double, density, 2.0)
	IGN_PROPERTY(double, smallest, 0.8)
	IGN_PROPERTY(double, largest, 1.2)
	IGN_PROPERTY(double, rarer, 0.0)

	IGN_PROPERTY(double, lowest_ground, -100000.0)
	IGN_PROPERTY(double, highest_ground, 100000.0)
	IGN_PROPERTY(double, height_fade, 10.0)
	IGN_PROPERTY(double, flattest, 0.0)
	IGN_PROPERTY(double, steepest, 40.0)
	IGN_PROPERTY(double, coverage, 1.0)
	IGN_PROPERTY(double, patch_size, 500.0)
	IGN_PROPERTY(int, patch_seed, 1)

	IGN_PROPERTY(double, upright, 1.0)
	IGN_PROPERTY(bool, any_side_up, false)
	IGN_PROPERTY(bool, needs_soil, false)
	IGN_PROPERTY(bool, formation_debris, false)
	IGN_PROPERTY(bool, is_small, false)
	IGN_PROPERTY(double, farthest_from_equator, 90.0)
	IGN_PROPERTY(double, sunk, 0.0)
	IGN_PROPERTY(int, seed, 1)

	// 0: things pass through it. 1: its shape. 2: only a trunk.
	IGN_PROPERTY(int, solid, 0)
	IGN_PROPERTY(double, trunk_radius, 0.2)
	IGN_PROPERTY(double, trunk_height, 4.0)
	IGN_PROPERTY(bool, movable, false)
	IGN_PROPERTY(double, mass, 900.0) // kg at scale 1.

public:
	void set_meshes(const godot::TypedArray<godot::Mesh> &value);
	godot::TypedArray<godot::Mesh> get_meshes() const { return meshes; }

	ign::SurfaceRule to_core() const;

protected:
	static void _bind_methods();

private:
	godot::TypedArray<godot::Mesh> meshes;
};
