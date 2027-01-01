#include "surface_def.hpp"

using namespace godot;

void IgnSurfaceRule::set_meshes(const TypedArray<Mesh> &value) {
	meshes = value;
	emit_changed();
}

ign::SurfaceRule IgnSurfaceRule::to_core() const {
	constexpr double degree = ign::pi / 180.0;
	ign::SurfaceRule out;
	out.cell = CLAMP(cell, 2.0, 1024.0);
	out.density = density * 0.01;
	out.variants = MAX(static_cast<int>(meshes.size()), 1);
	out.smallest = MAX(smallest, 0.001);
	out.largest = MAX(largest, out.smallest);
	out.rarer = rarer;
	out.lowest = lowest_ground;
	out.highest = highest_ground;
	out.height_fade = MAX(height_fade, 0.01);
	out.flattest = flattest * degree;
	out.steepest = steepest * degree;
	out.coverage = coverage;
	out.patch_size = MAX(patch_size, 1.0);
	out.patch_seed = static_cast<uint32_t>(patch_seed);
	out.upright = upright;
	out.any_side_up = any_side_up;
	out.needs_soil = needs_soil;
	out.formation_debris = formation_debris;
	out.is_small = is_small;
	out.farthest = farthest_from_equator;
	out.sunk = sunk;
	out.seed = static_cast<uint32_t>(seed);
	return out;
}

void IgnSurfaceRule::_bind_methods() {
	IGN_BIND(IgnSurfaceRule, Variant::BOOL, enabled, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnSurfaceRule, Variant::STRING_NAME, id, PROPERTY_HINT_PLACEHOLDER_TEXT, "permanent name, never changes");
	IGN_BIND(IgnSurfaceRule, Variant::INT, version, PROPERTY_HINT_RANGE, "1,1000");
	ClassDB::bind_method(D_METHOD("set_meshes", "meshes"), &IgnSurfaceRule::set_meshes);
	ClassDB::bind_method(D_METHOD("get_meshes"), &IgnSurfaceRule::get_meshes);
	ADD_PROPERTY(PropertyInfo(Variant::ARRAY, "meshes", PROPERTY_HINT_ARRAY_TYPE, vformat("%d/%d:Mesh", Variant::OBJECT, PROPERTY_HINT_RESOURCE_TYPE)), "set_meshes", "get_meshes");
	IGN_BIND(IgnSurfaceRule, Variant::OBJECT, material, PROPERTY_HINT_RESOURCE_TYPE, "ShaderMaterial,BaseMaterial3D");
	IGN_BIND(IgnSurfaceRule, Variant::OBJECT, far_mesh, PROPERTY_HINT_RESOURCE_TYPE, "Mesh");
	IGN_BIND(IgnSurfaceRule, Variant::OBJECT, far_material, PROPERTY_HINT_RESOURCE_TYPE, "ShaderMaterial,BaseMaterial3D");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, far_from, PROPERTY_HINT_RANGE, "1,10000,1,exp,suffix:m");
	IGN_BIND(IgnSurfaceRule, Variant::BOOL, casts_shadow, PROPERTY_HINT_NONE, "");
	ADD_GROUP("How many", "");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, reach, PROPERTY_HINT_RANGE, "1,10000,1,exp,suffix:m");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, cell, PROPERTY_HINT_RANGE, "2,1024,1,exp,suffix:m");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, density, PROPERTY_HINT_RANGE, "0,2000,0.001,exp,suffix:per 100 m\u00b2");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, smallest, PROPERTY_HINT_RANGE, "0.01,50,0.01,exp");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, largest, PROPERTY_HINT_RANGE, "0.01,50,0.01,exp");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, rarer, PROPERTY_HINT_RANGE, "0,3,0.05");
	ADD_GROUP("Where", "");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, lowest_ground, PROPERTY_HINT_RANGE, "-100000,100000,0.1,suffix:m");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, highest_ground, PROPERTY_HINT_RANGE, "-100000,100000,0.1,suffix:m");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, height_fade, PROPERTY_HINT_RANGE, "0.01,1000,0.01,exp,suffix:m");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, flattest, PROPERTY_HINT_RANGE, "0,90,0.1,degrees");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, steepest, PROPERTY_HINT_RANGE, "0,90,0.1,degrees");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, coverage, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, patch_size, PROPERTY_HINT_RANGE, "1,100000,1,exp,suffix:m");
	IGN_BIND(IgnSurfaceRule, Variant::INT, patch_seed, PROPERTY_HINT_RANGE, "0,10000,1");
	ADD_GROUP("How they stand", "");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, upright, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnSurfaceRule, Variant::BOOL, any_side_up, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnSurfaceRule, Variant::BOOL, needs_soil, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnSurfaceRule, Variant::BOOL, formation_debris, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnSurfaceRule, Variant::BOOL, is_small, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, farthest_from_equator, PROPERTY_HINT_RANGE, "0,90,0.1,degrees");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, sunk, PROPERTY_HINT_RANGE, "0,2,0.01");
	IGN_BIND(IgnSurfaceRule, Variant::INT, seed, PROPERTY_HINT_RANGE, "0,10000,1");
	ADD_GROUP("Touching", "");
	IGN_BIND(IgnSurfaceRule, Variant::INT, solid, PROPERTY_HINT_ENUM, "No,Its shape,Trunk");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, trunk_radius, PROPERTY_HINT_RANGE, "0.01,10,0.01,suffix:m");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, trunk_height, PROPERTY_HINT_RANGE, "0.1,100,0.1,suffix:m");
	IGN_BIND(IgnSurfaceRule, Variant::BOOL, movable, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnSurfaceRule, Variant::FLOAT, mass, PROPERTY_HINT_RANGE, "0.01,100000,0.01,exp,suffix:kg");
}
