// Shape and look of the ground of a planet, edited in the inspector.
#pragma once

#include <godot_cpp/classes/resource.hpp>
#include <godot_cpp/variant/packed_vector4_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/typed_array.hpp>

#include "ign/terrain.hpp"
#include "property_macros.hpp"
#include "surface_def.hpp"

// Noise over the whole planet: continents, hills, mountain chains, dunes.
class IgnTerrainLayer : public godot::Resource {
	GDCLASS(IgnTerrainLayer, godot::Resource)

	IGN_PROPERTY(bool, enabled, true)
	IGN_PROPERTY(int, shape, 0)
	IGN_PROPERTY(double, height, 100.0)
	IGN_PROPERTY(double, wavelength, 10000.0)
	IGN_PROPERTY(double, finest, 2.0)
	IGN_PROPERTY(double, roughness, 0.5)
	IGN_PROPERTY(double, warp, 0.0)
	IGN_PROPERTY(int, seed, 1)
	IGN_PROPERTY(double, coverage, 1.0)
	IGN_PROPERTY(double, patch_size, 50000.0)
	IGN_PROPERTY(double, lowest_ground, -100000.0)
	IGN_PROPERTY(double, highest_ground, 100000.0)
	IGN_PROPERTY(double, fade, 200.0)
	IGN_PROPERTY(double, region_latitude, 90.0)
	IGN_PROPERTY(double, region_longitude, 0.0)
	IGN_PROPERTY(double, region_inner, 30.0)
	IGN_PROPERTY(double, region_outer, 45.0)
	IGN_PROPERTY(double, outside_weight, 1.0)
	IGN_PROPERTY(double, boundary_warp, 0.0)

public:
	ign::TerrainLayer to_core() const;

protected:
	static void _bind_methods();
};

// A reusable shape recipe, independent of the entrance or scatter seed.
class IgnCaveSettings : public godot::Resource {
	GDCLASS(IgnCaveSettings, godot::Resource)

	IGN_PROPERTY(double, complexity, 0.5)
	IGN_PROPERTY(double, passage_width, 5.0)
	IGN_PROPERTY(double, passage_height, 4.0)
	IGN_PROPERTY(int, chamber_count, 3)
	IGN_PROPERTY(double, chamber_size, 12.0)
	IGN_PROPERTY(double, branch_probability, 0.22)
	IGN_PROPERTY(double, loop_probability, 0.5)
	IGN_PROPERTY(double, winding, 0.5)
	IGN_PROPERTY(double, maximum_slope, 12.0)
	IGN_PROPERTY(double, minimum_roof_thickness, 3.0)

public:
	ign::CaveSettings to_core() const;

protected:
	static void _bind_methods();
};

// One object at one place: hill, crater, flat ground for a launch site, cave and so on.
class IgnTerrainStamp : public godot::Resource {
	GDCLASS(IgnTerrainStamp, godot::Resource)

	IGN_PROPERTY(bool, enabled, true)
	IGN_PROPERTY(int, kind, 0)
	IGN_PROPERTY(double, latitude, 0.0)
	IGN_PROPERTY(double, longitude, 0.0)
	IGN_PROPERTY(double, size, 100.0)
	IGN_PROPERTY(double, height, 20.0)
	IGN_PROPERTY(double, raise, 0.0)
	IGN_PROPERTY(bool, keeps_free, false)
	IGN_PROPERTY(bool, protected_site, false)
	IGN_PROPERTY(int, dust_finish, 0)
	IGN_PROPERTY(double, breadth, 0.74)
	IGN_PROPERTY(double, fracture, 0.65)
	IGN_PROPERTY(double, weathering, 0.3)
	IGN_PROPERTY(double, burial, 0.32)
	IGN_PROPERTY(double, debris_density, 0.6)
	IGN_PROPERTY(double, search_radius, 0.0)
	IGN_PROPERTY(int, works, 0)
	IGN_PROPERTY(int, settlement_category, ign::SettlementWeights::StandardVillage)
	IGN_PROPERTY(double, turn, 0.0)
	IGN_PROPERTY(double, roughness, 0.2)
	IGN_PROPERTY(int, seed, 1)

private:
	godot::Ref<IgnCaveSettings> cave_settings;

public:
	void set_cave_settings(const godot::Ref<IgnCaveSettings> &value);
	godot::Ref<IgnCaveSettings> get_cave_settings() const { return cave_settings; }
	ign::TerrainStamp to_core() const;

protected:
	static void _bind_methods();
};

// A rule that places many objects by itself.
class IgnTerrainScatter : public godot::Resource {
	GDCLASS(IgnTerrainScatter, godot::Resource)

	IGN_PROPERTY(bool, enabled, true)
	IGN_PROPERTY(int, kind, 2)
	IGN_PROPERTY(double, smallest, 20.0)
	IGN_PROPERTY(double, largest, 5000.0)
	IGN_PROPERTY(double, share, 0.05)
	IGN_PROPERTY(double, height, 0.2)
	IGN_PROPERTY(double, roughness, 0.2)
	IGN_PROPERTY(int, seed, 1)
	// Only for listed landmarks.
	IGN_PROPERTY(double, lowest_ground, -100000.0)
	IGN_PROPERTY(double, highest_ground, 100000.0)
	IGN_PROPERTY(double, farthest_from_equator, 90.0)
	IGN_PROPERTY(double, industry, 0.0)
	IGN_PROPERTY(double, village_density_multiplier, 1.0)
	IGN_PROPERTY(int, village_attempt_limit, 4500)
	using Weights = ign::SettlementWeights;
	IGN_PROPERTY(double, hamlet_weight, Weights::defaults[Weights::Hamlet])
	IGN_PROPERTY(double, small_village_weight, Weights::defaults[Weights::SmallVillage])
	IGN_PROPERTY(double, standard_village_weight, Weights::defaults[Weights::StandardVillage])
	IGN_PROPERTY(double, large_village_weight, Weights::defaults[Weights::LargeVillage])
	IGN_PROPERTY(double, small_town_weight, Weights::defaults[Weights::SmallTown])
	IGN_PROPERTY(double, region_latitude, 90.0)
	IGN_PROPERTY(double, region_longitude, 0.0)
	IGN_PROPERTY(double, region_inner, 30.0)
	IGN_PROPERTY(double, region_outer, 45.0)
	IGN_PROPERTY(double, outside_weight, 1.0)
	IGN_PROPERTY(double, boundary_warp, 0.0)

private:
	godot::Ref<IgnCaveSettings> cave_settings;

public:
	void set_cave_settings(const godot::Ref<IgnCaveSettings> &value);
	godot::Ref<IgnCaveSettings> get_cave_settings() const { return cave_settings; }
	ign::SettlementWeights settlement_weights() const;
	godot::Dictionary get_settlement_probabilities() const;
	ign::TerrainScatter to_core() const;

protected:
	static void _bind_methods();
};

class IgnTerrainPath : public godot::Resource {
	GDCLASS(IgnTerrainPath, godot::Resource)
	IGN_PROPERTY(bool, enabled, true)
	IGN_PROPERTY(int, profile, 0)
	IGN_PROPERTY(godot::PackedVector4Array, points, godot::PackedVector4Array())
	IGN_PROPERTY(double, roughness, 0.65)
	IGN_PROPERTY(int, seed, 1)

public:
	ign::TerrainPath to_core() const;

protected:
	static void _bind_methods();
};

class IgnTerrainDef : public godot::Resource {
	GDCLASS(IgnTerrainDef, godot::Resource)

	// All three semi-axes must be set to enable a non-spherical foundation.
	IGN_PROPERTY(godot::Vector3, shape_axes_m, godot::Vector3())
	IGN_PROPERTY(double, shape_longitude, 0.0)
	IGN_PROPERTY(double, shape_distortion_m, 0.0)
	IGN_PROPERTY(int, shape_seed, 1)
	IGN_PROPERTY(godot::PackedVector4Array, shape_faces, godot::PackedVector4Array())
	IGN_PROPERTY(godot::PackedVector3Array, rock_reserves, godot::PackedVector3Array())
	IGN_PROPERTY(bool, sea, false)
	// Colours, and the materials that they give a colour to.
	IGN_PROPERTY(godot::Color, ground_color, godot::Color(0.45f, 0.45f, 0.43f))
	IGN_PROPERTY(godot::Color, dry_color, godot::Color(0.52f, 0.51f, 0.48f))
	IGN_PROPERTY(godot::Color, rock_color, godot::Color(0.36f, 0.35f, 0.34f))
	IGN_PROPERTY(godot::Color, shore_color, godot::Color(0.63f, 0.55f, 0.42f))
	IGN_PROPERTY(godot::Color, snow_color, godot::Color(0.9f, 0.92f, 0.95f))
	IGN_PROPERTY(int, ground_material, 0)
	IGN_PROPERTY(int, dry_material, 1)
	IGN_PROPERTY(int, rock_material, 6)
	IGN_PROPERTY(int, shore_material, 2)
	IGN_PROPERTY(int, snow_material, 9)
	IGN_PROPERTY(int, scree_material, 8)
	IGN_PROPERTY(double, rock_height, 100000.0)
	IGN_PROPERTY(double, snow_height, 100000.0)
	IGN_PROPERTY(double, north_ice_latitude, 90.0)
	IGN_PROPERTY(double, south_ice_latitude, 90.0)

public:
	void set_layers(const godot::TypedArray<IgnTerrainLayer> &value) { set_list(layers, value); }
	godot::TypedArray<IgnTerrainLayer> get_layers() const { return layers; }
	void set_scatters(const godot::TypedArray<IgnTerrainScatter> &value) { set_list(scatters, value); }
	godot::TypedArray<IgnTerrainScatter> get_scatters() const { return scatters; }
	void set_stamps(const godot::TypedArray<IgnTerrainStamp> &value) { set_list(stamps, value); }
	godot::TypedArray<IgnTerrainStamp> get_stamps() const { return stamps; }
	void set_paths(const godot::TypedArray<IgnTerrainPath> &value) { set_list(paths, value); }
	godot::TypedArray<IgnTerrainPath> get_paths() const { return paths; }

	void set_things(const godot::TypedArray<IgnSurfaceRule> &value) { set_list(things, value); }
	godot::TypedArray<IgnSurfaceRule> get_things() const { return things; }
	godot::PackedVector4Array dust_marks(double radius) const;

	ign::Terrain to_core(double radius, std::vector<ign::Terrain::SettlementAttempt> *trace = nullptr, std::vector<ign::TerrainStamp> *cluster_candidates = nullptr) const;
	godot::Array plan_settlements(double radius_km, int max_sites, const godot::Dictionary &options);
	godot::Dictionary settlement_cache_info() const { return cache_info.duplicate(); }
	godot::Array trace_settlements(double radius_km) const;
	godot::Dictionary survey_settlement(double radius_km, double latitude, double longitude, double patch_radius_m, double water_level_m) const;
	godot::Dictionary plan_cluster(double radius_km, double latitude, double longitude, double residential_radius_m,
			int homes, bool central, int64_t seed, const godot::Variant &turn_degrees, bool fit_foundations, int preview_cells) const;
	// Canyons and volcanoes that the rules put onto a planet of this radius: kind, latitude, longitude, size, height.
	godot::Array get_placed(double radius_km) const;
	// All villages: latitude, longitude, heading of the main street, size, seed, number of houses.
	// Settlement requests: requested_category, requested_homes, requested_clusters, requested_span_m, settlement_fixed.
	// Procedural sites also report industry_selected before facility suitability checks.
	godot::Array get_villages(double radius_km) const;
	// Of one village: houses, things and ways. Places are x and z in m; the main street is the x axis.
	static godot::Dictionary get_village_plan(double size, int64_t seed);
	// All factories and power plants: like get_villages(), with their kind, slabs and masts.
	godot::Array get_works(double radius_km) const;

protected:
	static void _bind_methods();

private:
	// Only for explicit offline inspection, never saved with the terrain resource.
	std::shared_ptr<const ign::Terrain> inspection;
	godot::Array inspection_sites;
	godot::Dictionary cache_info;
	ign::Terrain natural_layers(double radius) const;
	void set_list(godot::Array &list, const godot::Array &value);
	void part_changed() {
		inspection.reset();
		inspection_sites = godot::Array();
		emit_changed();
	}

	godot::TypedArray<IgnTerrainLayer> layers;
	godot::TypedArray<IgnTerrainScatter> scatters;
	godot::TypedArray<IgnTerrainStamp> stamps;
	godot::TypedArray<IgnTerrainPath> paths;
	godot::TypedArray<IgnSurfaceRule> things;
};
