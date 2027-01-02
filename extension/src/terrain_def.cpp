#include "terrain_def.hpp"
#include "settlement_cache.hpp"
#include <godot_cpp/classes/os.hpp>
#include <godot_cpp/classes/time.hpp>

#include <algorithm>
#include <atomic>
#include <thread>

using namespace godot;

namespace {

constexpr double degree = ign::pi / 180.0;
// In the order of tools/ground_textures.py.
const char *materials = "Grass,Meadow,Sand,Ripples,Gravel,Dust,Rock,Layered Rock,Scree,Snow";
const char *stamp_kinds = "Hill,Mesa,Crater,Flat,Canyon,Cave,Arch,Volcano,Village,Track,Works,Shield Volcano,Basin,Terraced Crater,Infilled Basin,Outcrop";

ign::TerrainMask region_mask(double latitude, double longitude, double inner, double outer, double outside, double warp) {
	ign::TerrainMask mask;
	const double lat = latitude * degree, lon = longitude * degree;
	mask.axis = ign::Vec3(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon));
	inner = std::clamp(inner, 0.0, 179.9);
	mask.inner_cos = std::cos(inner * degree);
	mask.outer_cos = std::cos(std::clamp(outer, inner + 0.1, 180.0) * degree);
	mask.outside = std::clamp(outside, 0.0, 1.0);
	mask.irregularity = std::clamp(warp, 0.0, 0.5);
	return mask;
}

} // namespace

ign::TerrainLayer IgnTerrainLayer::to_core() const {
	ign::TerrainLayer out;
	out.shape = static_cast<ign::TerrainLayer::Shape>(shape);
	out.height = height;
	out.wavelength = wavelength;
	out.finest = finest;
	out.roughness = roughness;
	out.warp = warp;
	out.seed = static_cast<uint32_t>(seed);
	out.coverage = coverage;
	out.patch_size = patch_size;
	out.lowest = lowest_ground;
	out.highest = highest_ground;
	out.fade = MAX(fade, 0.1);
	out.mask = region_mask(region_latitude, region_longitude, region_inner, region_outer, outside_weight, boundary_warp);
	return out;
}

void IgnTerrainLayer::_bind_methods() {
	IGN_BIND(IgnTerrainLayer, Variant::BOOL, enabled, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnTerrainLayer, Variant::INT, shape, PROPERTY_HINT_ENUM, "Smooth,Ridges,Dunes,Level");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, height, PROPERTY_HINT_RANGE, "-20000,20000,0.1,or_greater,or_less,suffix:m");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, wavelength, PROPERTY_HINT_RANGE, "1,10000000,1,exp,suffix:m");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, finest, PROPERTY_HINT_RANGE, "0.1,100000,0.1,exp,suffix:m");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, roughness, PROPERTY_HINT_RANGE, "0.2,0.8,0.01");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, warp, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnTerrainLayer, Variant::INT, seed, PROPERTY_HINT_RANGE, "0,10000,1,or_greater");
	ADD_GROUP("Where", "");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, coverage, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, patch_size, PROPERTY_HINT_RANGE, "10,10000000,1,exp,suffix:m");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, lowest_ground, PROPERTY_HINT_RANGE, "-100000,100000,1,suffix:m");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, highest_ground, PROPERTY_HINT_RANGE, "-100000,100000,1,suffix:m");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, fade, PROPERTY_HINT_RANGE, "0.1,10000,0.1,exp,suffix:m");
	ADD_GROUP("Region", "");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, region_latitude, PROPERTY_HINT_RANGE, "-90,90,0.1,degrees");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, region_longitude, PROPERTY_HINT_RANGE, "-180,180,0.1,degrees");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, region_inner, PROPERTY_HINT_RANGE, "0,179.9,0.1,degrees");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, region_outer, PROPERTY_HINT_RANGE, "0.1,180,0.1,degrees");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, outside_weight, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnTerrainLayer, Variant::FLOAT, boundary_warp, PROPERTY_HINT_RANGE, "0,0.5,0.001");
}

ign::CaveSettings IgnCaveSettings::to_core() const {
	ign::CaveSettings out;
	out.complexity = std::clamp(complexity, 0.0, 1.0);
	out.passage_width = std::clamp(passage_width, 3.0, 20.0);
	out.passage_height = std::clamp(passage_height, 3.0, 20.0);
	out.chamber_count = std::clamp(chamber_count, 0, 30);
	out.chamber_size = std::clamp(chamber_size, 5.0, 50.0);
	out.branch_probability = std::clamp(branch_probability, 0.0, 1.0);
	out.loop_probability = std::clamp(loop_probability, 0.0, 1.0);
	out.winding = std::clamp(winding, 0.0, 1.0);
	out.maximum_slope = std::clamp(maximum_slope, 0.0, 30.0);
	out.minimum_roof_thickness = std::clamp(minimum_roof_thickness, 1.0, 30.0);
	return out;
}

void IgnCaveSettings::_bind_methods() {
	IGN_BIND(IgnCaveSettings, Variant::FLOAT, complexity, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnCaveSettings, Variant::FLOAT, passage_width, PROPERTY_HINT_RANGE, "3,20,0.1,suffix:m");
	IGN_BIND(IgnCaveSettings, Variant::FLOAT, passage_height, PROPERTY_HINT_RANGE, "3,20,0.1,suffix:m");
	IGN_BIND(IgnCaveSettings, Variant::INT, chamber_count, PROPERTY_HINT_RANGE, "0,30,1");
	IGN_BIND(IgnCaveSettings, Variant::FLOAT, chamber_size, PROPERTY_HINT_RANGE, "5,50,0.1,suffix:m");
	IGN_BIND(IgnCaveSettings, Variant::FLOAT, branch_probability, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnCaveSettings, Variant::FLOAT, loop_probability, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnCaveSettings, Variant::FLOAT, winding, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnCaveSettings, Variant::FLOAT, maximum_slope, PROPERTY_HINT_RANGE, "0,30,0.1,degrees");
	IGN_BIND(IgnCaveSettings, Variant::FLOAT, minimum_roof_thickness, PROPERTY_HINT_RANGE, "1,30,0.1,suffix:m");
}

namespace {

void replace_settings(Resource *owner, Ref<IgnCaveSettings> &settings, const Ref<IgnCaveSettings> &value) {
	if (settings == value) {
		return;
	}
	const Callable changed(owner, "emit_changed");
	if (settings.is_valid() && settings->is_connected("changed", changed)) {
		settings->disconnect("changed", changed);
	}
	settings = value;
	if (settings.is_valid()) {
		settings->connect("changed", changed);
	}
	owner->emit_changed();
}

} // namespace

void IgnTerrainStamp::set_cave_settings(const Ref<IgnCaveSettings> &value) {
	replace_settings(this, cave_settings, value);
}

void IgnTerrainScatter::set_cave_settings(const Ref<IgnCaveSettings> &value) {
	replace_settings(this, cave_settings, value);
}

ign::TerrainStamp IgnTerrainStamp::to_core() const {
	ign::TerrainStamp out;
	out.kind = static_cast<ign::TerrainStamp::Kind>(kind);
	// Longitude 0 is +X, east is counted positively, as in IgnWorldView.
	const double lat = latitude * degree, lon = longitude * degree;
	out.direction = ign::Vec3(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon));
	out.size = MAX(size, 0.1);
	out.height = height;
	out.raise = raise;
	out.keeps_free = keeps_free;
	out.protected_site = protected_site;
	out.breadth = breadth;
	out.fracture = fracture;
	out.weathering = weathering;
	out.burial = burial;
	out.debris_density = debris_density;
	out.search_radius = search_radius;
	out.variant = works;
	out.turn = turn * degree;
	out.roughness = roughness;
	out.seed = static_cast<uint32_t>(seed);
	if (out.kind == ign::TerrainStamp::Kind::Village) {
		using Weights = ign::SettlementWeights;
		const bool valid = settlement_category >= 0 && settlement_category < Weights::Count;
		if (!valid) {
			WARN_PRINT("Invalid hand-placed settlement category. Using Standard Village.");
		}
		out.settlement = ign::fixed_settlement(out.seed, valid ? static_cast<Weights::Category>(settlement_category) : Weights::StandardVillage);
	}
	if (out.kind == ign::TerrainStamp::Kind::Cave && cave_settings.is_valid()) {
		out.cave_settings = std::make_shared<const ign::CaveSettings>(cave_settings->to_core());
	}
	return out;
}

void IgnTerrainStamp::_bind_methods() {
	IGN_BIND(IgnTerrainStamp, Variant::BOOL, enabled, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnTerrainStamp, Variant::INT, kind, PROPERTY_HINT_ENUM, stamp_kinds);
	IGN_BIND(IgnTerrainStamp, Variant::FLOAT, latitude, PROPERTY_HINT_RANGE, "-90,90,0.00001,degrees");
	IGN_BIND(IgnTerrainStamp, Variant::FLOAT, longitude, PROPERTY_HINT_RANGE, "-180,180,0.00001,degrees");
	IGN_BIND(IgnTerrainStamp, Variant::FLOAT, size, PROPERTY_HINT_RANGE, "1,1000000,0.1,exp,suffix:m");
	IGN_BIND(IgnTerrainStamp, Variant::FLOAT, height, PROPERTY_HINT_RANGE, "-5000,5000,0.1,or_greater,or_less,suffix:m");
	IGN_BIND(IgnTerrainStamp, Variant::FLOAT, raise, PROPERTY_HINT_RANGE, "-1000,1000,0.1,or_greater,or_less,suffix:m");
	IGN_BIND(IgnTerrainStamp, Variant::BOOL, keeps_free, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnTerrainStamp, Variant::BOOL, protected_site, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnTerrainStamp, Variant::INT, dust_finish, PROPERTY_HINT_ENUM, "None,Pale Deposit,Fresh Impact");
	IGN_BIND(IgnTerrainStamp, Variant::INT, works, PROPERTY_HINT_ENUM, "Factory,Solar Tower,Nuclear Plant,Wind Turbines");
	IGN_BIND(IgnTerrainStamp, Variant::INT, settlement_category, PROPERTY_HINT_ENUM, "Hamlet,Small Village,Standard Village,Large Village,Small Town");
	IGN_BIND(IgnTerrainStamp, Variant::FLOAT, turn, PROPERTY_HINT_RANGE, "-180,180,0.1,degrees");
	IGN_BIND(IgnTerrainStamp, Variant::FLOAT, roughness, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnTerrainStamp, Variant::INT, seed, PROPERTY_HINT_RANGE, "0,10000,1,or_greater");
	ADD_GROUP("Outcrop", "");
	IGN_BIND(IgnTerrainStamp, Variant::FLOAT, breadth, PROPERTY_HINT_RANGE, "0.2,1,0.01");
	IGN_BIND(IgnTerrainStamp, Variant::FLOAT, fracture, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnTerrainStamp, Variant::FLOAT, weathering, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnTerrainStamp, Variant::FLOAT, burial, PROPERTY_HINT_RANGE, "0.2,0.8,0.01");
	IGN_BIND(IgnTerrainStamp, Variant::FLOAT, debris_density, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnTerrainStamp, Variant::FLOAT, search_radius, PROPERTY_HINT_RANGE, "0,1000,1,suffix:m");
	ADD_GROUP("Cave Generation", "");
	IGN_BIND(IgnTerrainStamp, Variant::OBJECT, cave_settings, PROPERTY_HINT_RESOURCE_TYPE, "IgnCaveSettings");
}

ign::SettlementWeights IgnTerrainScatter::settlement_weights() const {
	return { { hamlet_weight, small_village_weight, standard_village_weight, large_village_weight, small_town_weight } };
}

Dictionary IgnTerrainScatter::get_settlement_probabilities() const {
	Dictionary out;
	if (const auto p = settlement_weights().probabilities()) {
		for (int i = 0; i < Weights::Count; ++i) {
			out[Weights::names[i]] = (*p)[i];
		}
	}
	return out;
}

ign::TerrainScatter IgnTerrainScatter::to_core() const {
	ign::TerrainScatter out;
	out.kind = static_cast<ign::TerrainStamp::Kind>(kind);
	out.smallest = MAX(smallest, 1.0);
	out.largest = MAX(largest, out.smallest);
	out.share = share;
	out.height = height;
	out.lowest = lowest_ground;
	out.highest = highest_ground;
	out.farthest = farthest_from_equator;
	out.industry = industry;
	out.village_density_multiplier = village_density_multiplier;
	out.village_attempt_limit = village_attempt_limit;
	out.settlement_weights = settlement_weights();
	out.mask = region_mask(region_latitude, region_longitude, region_inner, region_outer, outside_weight, boundary_warp);
	out.roughness = roughness;
	out.seed = static_cast<uint32_t>(seed);
	if (out.kind == ign::TerrainStamp::Kind::Cave && cave_settings.is_valid()) {
		out.cave_settings = std::make_shared<const ign::CaveSettings>(cave_settings->to_core());
	}
	return out;
}

void IgnTerrainScatter::_bind_methods() {
	IGN_BIND(IgnTerrainScatter, Variant::BOOL, enabled, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnTerrainScatter, Variant::INT, kind, PROPERTY_HINT_ENUM, "Hill:0,Mesa:1,Crater:2,Canyon:4,Cave:5,Volcano:7,Village:8,Shield Volcano:11");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, smallest, PROPERTY_HINT_RANGE, "1,100000,0.1,exp,suffix:m");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, largest, PROPERTY_HINT_RANGE, "1,1000000,0.1,exp,suffix:m");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, share, PROPERTY_HINT_RANGE, "0,0.3,0.00001");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, height, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, roughness, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnTerrainScatter, Variant::INT, seed, PROPERTY_HINT_RANGE, "0,10000,1,or_greater");
	ADD_GROUP("Cave Generation", "");
	IGN_BIND(IgnTerrainScatter, Variant::OBJECT, cave_settings, PROPERTY_HINT_RESOURCE_TYPE, "IgnCaveSettings");
	ADD_GROUP("Where, for listed landmarks", "");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, lowest_ground, PROPERTY_HINT_RANGE, "-100000,100000,1,suffix:m");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, highest_ground, PROPERTY_HINT_RANGE, "-100000,100000,1,suffix:m");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, farthest_from_equator, PROPERTY_HINT_RANGE, "0,90,0.1,degrees");
	ADD_GROUP("Villages", "");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, industry, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, village_density_multiplier, PROPERTY_HINT_RANGE, "0,10,0.01,or_greater");
	IGN_BIND(IgnTerrainScatter, Variant::INT, village_attempt_limit, PROPERTY_HINT_RANGE, "0,10000,1,or_greater");
	ADD_GROUP("Settlement Weights", "");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, hamlet_weight, PROPERTY_HINT_RANGE, "0,100,0.01,or_greater");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, small_village_weight, PROPERTY_HINT_RANGE, "0,100,0.01,or_greater");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, standard_village_weight, PROPERTY_HINT_RANGE, "0,100,0.01,or_greater");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, large_village_weight, PROPERTY_HINT_RANGE, "0,100,0.01,or_greater");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, small_town_weight, PROPERTY_HINT_RANGE, "0,100,0.01,or_greater");
	ClassDB::bind_method(D_METHOD("get_settlement_probabilities"), &IgnTerrainScatter::get_settlement_probabilities);
	ADD_GROUP("Region", "");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, region_latitude, PROPERTY_HINT_RANGE, "-90,90,0.1,degrees");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, region_longitude, PROPERTY_HINT_RANGE, "-180,180,0.1,degrees");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, region_inner, PROPERTY_HINT_RANGE, "0,179.9,0.1,degrees");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, region_outer, PROPERTY_HINT_RANGE, "0.1,180,0.1,degrees");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, outside_weight, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnTerrainScatter, Variant::FLOAT, boundary_warp, PROPERTY_HINT_RANGE, "0,0.5,0.001");
}

ign::TerrainPath IgnTerrainPath::to_core() const {
	ign::TerrainPath out;
	out.profile = static_cast<ign::TerrainPath::Profile>(profile);
	out.roughness = roughness;
	out.seed = static_cast<uint32_t>(seed);
	for (int i = 0; i < points.size(); ++i) {
		const Vector4 p = points[i];
		const double lat = std::clamp(double(p.x), -90.0, 90.0) * degree, lon = p.y * degree;
		const ign::Vec3 direction(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon));
		out.points.push_back({ direction, std::max(1.0, double(p.z)), std::max(0.0, double(p.w)) });
	}
	return out;
}

void IgnTerrainPath::_bind_methods() {
	IGN_BIND(IgnTerrainPath, Variant::BOOL, enabled, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnTerrainPath, Variant::INT, profile, PROPERTY_HINT_ENUM, "Rift,Flood,Deposit");
	IGN_BIND(IgnTerrainPath, Variant::FLOAT, roughness, PROPERTY_HINT_RANGE, "0,1,0.01");
	IGN_BIND(IgnTerrainPath, Variant::INT, seed, PROPERTY_HINT_RANGE, "0,10000,1,or_greater");
	ADD_GROUP("Latitude, longitude, half width (m), depth or height (m)", "");
	IGN_BIND(IgnTerrainPath, Variant::PACKED_VECTOR4_ARRAY, points, PROPERTY_HINT_NONE, "");
}

void IgnTerrainDef::set_list(Array &list, const Array &value) {
	// By name: function pointers would not survive a hot reload.
	const Callable changed(this, "_part_changed");
	for (int i = 0; i < list.size(); ++i) {
		const Ref<Resource> part = list[i];
		if (part.is_valid() && part->is_connected("changed", changed)) {
			part->disconnect("changed", changed);
		}
	}
	list = value;
	for (int i = 0; i < list.size(); ++i) {
		const Ref<Resource> part = list[i];
		if (part.is_valid() && !part->is_connected("changed", changed)) {
			part->connect("changed", changed);
		}
	}
	part_changed();
}

ign::Terrain IgnTerrainDef::natural_layers(double radius) const {
	ign::Terrain out;
	out.radius = radius;
	out.snow_height = snow_height;
	if (shape_axes_m.is_finite() && shape_axes_m.x > 0 && shape_axes_m.y > 0 && shape_axes_m.z > 0) {
		const double shortest = std::min({ shape_axes_m.x, shape_axes_m.y, shape_axes_m.z });
		out.shape.axes = { shape_axes_m.x, shape_axes_m.y, shape_axes_m.z };
		out.shape.longitude = shape_longitude * degree;
		out.shape.distortion = std::clamp(shape_distortion_m, 0.0, 0.25 * shortest);
		out.shape.seed = static_cast<uint32_t>(shape_seed);
		for (int i = 0; i < shape_faces.size(); ++i) {
			// Latitude, east longitude, perpendicular distance from centre, rounding width.
			const Vector4 face = shape_faces[i];
			if (!face.is_finite() || face.z <= 0.0) {
				continue;
			}
			const double lat = face.x * degree, lon = face.y * degree;
			const ign::Vec3 normal(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon));
			out.shape.faces.push_back({ normal, std::max(0.5 * shortest, double(face.z)), std::clamp(double(face.w), 0.0, 0.4 * shortest) });
		}
	}
	for (int i = 0; i < layers.size(); ++i) {
		const Ref<IgnTerrainLayer> layer = layers[i];
		if (layer.is_valid() && layer->get_enabled()) {
			out.layers.push_back(layer->to_core());
		}
	}
	return out;
}

Dictionary IgnTerrainDef::survey_settlement(double radius_km, double latitude, double longitude, double patch_radius_m, double water_level_m) const {
	Dictionary out;
	if (!std::isfinite(latitude) || std::abs(latitude) > 90.0 || !std::isfinite(longitude)) {
		return out;
	}
	const double lat = latitude * degree, lon = longitude * degree;
	const ign::Vec3 up(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon));
	const auto plane = natural_layers(radius_km * 1000.0).survey_settlement(up, patch_radius_m, water_level_m);
	if (!plane) {
		return out;
	}
	static constexpr const char *treatments[] = { "preserve", "smooth", "local_pads", "terraces", "exceptional", "reject" };
	const auto down = plane->downhill();
	out["centre_m"] = plane->centre;
	out["elevation_m"] = plane->elevation;
	out["east_grade"] = plane->east_grade;
	out["north_grade"] = plane->north_grade;
	out["grade"] = plane->grade();
	out["downhill_en"] = Vector2(down.x, down.y);
	out["rms_m"] = plane->rms;
	out["above_m"] = plane->above;
	out["below_m"] = plane->below;
	out["dry_clearance_m"] = plane->dry_clearance;
	out["slope_treatment"] = treatments[plane->treatment()];
	return out;
}

ign::Terrain IgnTerrainDef::to_core(double radius, std::vector<ign::Terrain::SettlementAttempt> *trace, std::vector<ign::TerrainStamp> *cluster_candidates) const {
	if (!trace && !cluster_candidates && inspection && inspection->radius == radius && !inspection->shape.enabled() && shape_axes_m == Vector3()) {
		return *inspection;
	}
	ign::Terrain out = natural_layers(radius);
	for (int i = 0; i < rock_reserves.size(); ++i) {
		const Vector3 zone = rock_reserves[i]; // Latitude, east longitude, clearance in metres.
		if (zone.is_finite() && zone.z > 0.0) {
			const double lat = zone.x * degree, lon = zone.y * degree;
			out.rock_reserves.push_back({ { std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon) }, zone.z });
		}
	}
	for (int i = 0; i < scatters.size(); ++i) {
		const Ref<IgnTerrainScatter> scatter = scatters[i];
		if (scatter.is_valid() && scatter->get_enabled() && scatter->get_share() > 0.0) {
			out.scatters.push_back(scatter->to_core());
		}
	}
	for (int i = 0; i < stamps.size(); ++i) {
		const Ref<IgnTerrainStamp> stamp = stamps[i];
		if (stamp.is_valid() && stamp->get_enabled()) {
			out.stamps.push_back(stamp->to_core());
		}
	}
	for (int i = 0; i < paths.size(); ++i) {
		const Ref<IgnTerrainPath> path = paths[i];
		if (path.is_valid() && path->get_enabled()) {
			out.paths.push_back(path->to_core());
		}
	}
	out.finish(trace, cluster_candidates);
	return out;
}

PackedVector4Array IgnTerrainDef::dust_marks(double radius) const {
	// Match dust_marks in regolith.gdshaderinc. Store unit direction and signed chord radius.
	PackedVector4Array marks;
	marks.resize(8);
	int count = 0;
	for (int i = 0; i < stamps.size(); ++i) {
		const Ref<IgnTerrainStamp> stamp = stamps[i];
		if (stamp.is_null() || !stamp->get_enabled() || !stamp->get_dust_finish()) {
			continue;
		}
		if (count == marks.size()) {
			WARN_PRINT("Only the first eight dust finishes per body are drawn.");
			break;
		}
		const auto site = stamp->to_core();
		const auto &d = site.direction;
		const double sign = stamp->get_dust_finish() == 2 ? -1.0 : 1.0;
		marks.set(count++, Vector4(d.x, d.y, d.z, sign * site.size / radius));
	}
	return marks;
}

Array IgnTerrainDef::trace_settlements(double radius_km) const {
	std::vector<ign::Terrain::SettlementAttempt> trace;
	to_core(radius_km * 1000.0, &trace);
	static constexpr const char *outcomes[] = { "mask", "ground", "slope", "occupied", "placed" };
	Array rows;
	for (const auto &attempt : trace) {
		Dictionary row;
		row["category"] = ign::SettlementWeights::names[attempt.category];
		row["latitude"] = attempt.latitude;
		row["outcome"] = outcomes[attempt.outcome];
		row["industry"] = attempt.industry;
		row["facilities"] = attempt.facilities;
		rows.push_back(row);
	}
	return rows;
}

Array IgnTerrainDef::get_placed(double radius_km) const {
	Array out;
	for (const ign::TerrainStamp &s : to_core(radius_km * 1000.0).listed()) {
		Dictionary placed;
		placed["kind"] = static_cast<int>(s.kind);
		placed["latitude"] = std::asin(std::clamp(s.direction.y, -1.0, 1.0)) / degree;
		placed["longitude"] = std::atan2(-s.direction.z, s.direction.x) / degree;
		placed["size"] = s.size;
		placed["height"] = s.height;
		out.push_back(placed);
	}
	return out;
}

Array IgnTerrainDef::get_villages(double radius_km) const {
	if (inspection && inspection->radius == radius_km * 1000.0 && !inspection->shape.enabled() && shape_axes_m == Vector3()) {
		return inspection_sites;
	}
	Array out;
	for (const ign::Terrain::Region::Placed &p : to_core(radius_km * 1000.0).villages()) {
		const ign::TerrainStamp &s = p.stamp;
		Dictionary village;
		village["latitude"] = std::asin(std::clamp(s.direction.y, -1.0, 1.0)) / degree;
		village["longitude"] = std::atan2(-s.direction.z, s.direction.x) / degree;
		village["heading"] = -s.turn / degree; // Then the main street is the x axis of a place.
		village["height"] = p.base;
		village["size"] = s.size;
		village["seed"] = static_cast<int64_t>(s.seed);
		village["houses"] = static_cast<int>(p.village->houses.size());
		if (s.settlement) {
			const auto &request = *s.settlement;
			village["requested_category"] = ign::SettlementWeights::names[request.category];
			village["requested_homes"] = request.homes;
			village["requested_clusters"] = request.clusters;
			village["requested_span_m"] = request.span_m;
			village["settlement_fixed"] = request.fixed;
			if (!request.fixed) {
				village["industry_selected"] = request.industry_selected;
			}
		}
		out.push_back(village);
	}
	return out;
}

Array IgnTerrainDef::get_works(double radius_km) const {
	Array out;
	for (const ign::Terrain::Region::Placed &p : to_core(radius_km * 1000.0).works()) {
		const ign::TerrainStamp &s = p.stamp;
		Dictionary works;
		works["latitude"] = std::asin(std::clamp(s.direction.y, -1.0, 1.0)) / degree;
		works["longitude"] = std::atan2(-s.direction.z, s.direction.x) / degree;
		works["heading"] = -s.turn / degree;
		works["height"] = p.base;
		works["size"] = s.size;
		works["seed"] = static_cast<int64_t>(s.seed);
		works["kind"] = s.variant;
		Array slabs, masts;
		for (const ign::Works::Area &slab : p.works->slabs) {
			slabs.push_back(Rect2(static_cast<real_t>(slab.at.x - slab.half_x), static_cast<real_t>(-slab.at.y - slab.half_y), static_cast<real_t>(2.0 * slab.half_x), static_cast<real_t>(2.0 * slab.half_y)));
		}
		for (const ign::Village::Point &mast : p.works->masts) {
			masts.push_back(Vector2(static_cast<real_t>(mast.x), static_cast<real_t>(-mast.y)));
		}
		works["slabs"] = slabs;
		works["masts"] = masts;
		out.push_back(works);
	}
	return out;
}

static Dictionary village_dictionary(const ign::Village &plan) {
	// The street is x, up is y, therefore left of the street is -z.
	const auto place = [](const ign::Village::Point &p) { return Vector2(static_cast<real_t>(p.x), static_cast<real_t>(-p.y)); };
	Dictionary out;
	Array houses, things, ways;
	for (const ign::Village::House &h : plan.houses) {
		Dictionary house;
		house["at"] = place(h.at);
		house["turn"] = h.turn;
		house["kind"] = h.kind;
		house["half"] = Vector2(static_cast<real_t>(h.half_x), static_cast<real_t>(h.half_y));
		house["seed"] = static_cast<int64_t>(h.seed);
		houses.push_back(house);
	}
	for (const ign::Village::Thing &t : plan.things) {
		Dictionary thing;
		thing["at"] = place(t.at);
		thing["turn"] = t.turn;
		thing["kind"] = t.kind;
		thing["seed"] = static_cast<int64_t>(t.seed);
		things.push_back(thing);
	}
	for (const ign::Village::Way &w : plan.ways) {
		PackedVector2Array way;
		for (const ign::Village::Point &p : w.points) {
			way.push_back(place(p));
		}
		ways.push_back(way);
	}
	out["houses"] = houses;
	out["things"] = things;
	out["ways"] = ways;
	out["square"] = plan.square;
	out["built"] = plan.built;
	return out;
}

Dictionary IgnTerrainDef::get_village_plan(double size, int64_t seed) {
	return village_dictionary(ign::plan_village(size, static_cast<uint32_t>(seed)));
}

static Array road_profiles(const std::vector<ign::SettlementRoad> &roads) {
	Array rows;
	for (const auto &road : roads) {
		Dictionary row;
		row["from_cluster"] = road.from;
		row["to_cluster"] = road.to;
		row["length_m"] = road.length;
		row["half_width_m"] = road.half_width;
		row["peak_grade"] = road.peak_grade;
		row["bends"] = road.bends;
		row["mountain"] = road.peak_grade > 0.15 + 1e-9;
		// Double precision keeps the centreline usable across the longitude seam.
		PackedFloat64Array points;
		for (const auto &sample : road.samples) {
			points.push_back(std::asin(std::clamp(sample.direction.y, -1.0, 1.0)) / degree);
			points.push_back(std::atan2(-sample.direction.z, sample.direction.x) / degree);
			points.push_back(sample.elevation);
		}
		row["lat_lon_height"] = points;
		rows.push_back(row);
	}
	return rows;
}

static Dictionary cluster_dictionary(const ign::ResidentialCluster &data) {
	const auto *cluster = &data;
	const double latitude = std::asin(std::clamp(data.centre.y, -1.0, 1.0)) / degree;
	const double longitude = std::atan2(-data.centre.z, data.centre.x) / degree;
	const int homes = static_cast<int>(data.plan.houses.size()) - (data.central ? 1 : 0);
	const bool fit_foundations = !data.plots.empty();
	Dictionary out = village_dictionary(cluster->plan);
	out["foundations_fitted"] = fit_foundations;
	Array houses = out["houses"];
	for (size_t i = 0; i < cluster->plots.size(); ++i) {
		const auto &plot = cluster->plots[i];
		Dictionary house = houses[static_cast<int>(i)];
		house["base_m"] = plot.base;
		house["street_m"] = plot.street;
		house["foundation_m"] = cluster->plan.houses[i].foundation_depth();
		house["setback_change_m"] = plot.shift;
		house["pad"] = plot.pad;
		house["ramp"] = plot.ramp;
		house["cut_m"] = plot.cut;
		house["fill_m"] = plot.fill;
		house["peak_path_grade"] = plot.peak_grade;
	}
	out["latitude"] = latitude;
	out["longitude"] = longitude;
	out["central"] = data.central;
	out["homes"] = homes;
	out["turn_degrees"] = cluster->turn / degree;
	out["elevation_m"] = cluster->plane.elevation;
	out["east_grade"] = cluster->plane.east_grade;
	out["north_grade"] = cluster->plane.north_grade;
	out["dry_clearance_m"] = cluster->plane.dry_clearance;
	out["smoothing"] = cluster->smoothing;
	out["blend_width_m"] = cluster->blend_width;
	out["street_count"] = static_cast<int>(cluster->plan.ways.size() - cluster->plan.houses.size());
	out["street_profiles"] = road_profiles(cluster->streets);
	PackedFloat64Array widths;
	for (const auto &way : cluster->plan.ways) {
		widths.push_back(way.half_width);
	}
	out["way_half_widths"] = widths;
	Array walls, fields;
	for (const auto &wall : data.walls) {
		Dictionary face;
		face["a"] = Vector2(wall.a.x, -wall.a.y);
		face["b"] = Vector2(wall.b.x, -wall.b.y);
		face["half_width"] = wall.half_width;
		face["uphill_z"] = wall.north > wall.south ? -1.0 : 1.0;
		walls.push_back(face);
	}
	for (const auto &field : data.plan.fields) {
		Dictionary bed;
		bed["at"] = Vector2(field.at.x, -field.at.y);
		bed["half"] = Vector2(field.half_x, field.half_y);
		bed["turn"] = field.turn;
		bed["tone"] = field.tone;
		fields.push_back(bed);
	}
	out["walls"] = walls;
	out["fields"] = fields;
	return out;
}

Dictionary IgnTerrainDef::plan_cluster(double radius_km, double latitude, double longitude, double residential_radius_m,
		int homes, bool central, int64_t seed, const Variant &turn_degrees, bool fit_foundations, int preview_cells) const {
	if (!std::isfinite(latitude) || std::abs(latitude) > 90.0 || !std::isfinite(longitude) || preview_cells < 0 || preview_cells > 1024) {
		return {};
	}
	std::optional<double> turn;
	if (turn_degrees.get_type() != Variant::NIL) {
		if (turn_degrees.get_type() != Variant::FLOAT && turn_degrees.get_type() != Variant::INT) {
			return {};
		}
		turn = static_cast<double>(turn_degrees) * degree;
	}
	const double lat = latitude * degree, lon = longitude * degree;
	const ign::Vec3 up(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon));
	auto terrain = natural_layers(radius_km * 1000.0);
	auto cluster = terrain.plan_cluster(up, residential_radius_m, homes, central, static_cast<uint32_t>(seed), turn);
	if (!cluster || (fit_foundations && !terrain.fit_plots(*cluster))) {
		return {};
	}
	Dictionary out = cluster_dictionary(*cluster);
	// Opt-in inspection only. Row-major X/Z grid, in metres relative to the fitted centre.
	if (preview_cells > 0) {
		terrain.finish();
		ign::SettlementLayout preview;
		ign::SettlementSearch settings;
		settings.mountain_roads = true;
		std::shared_ptr<const ign::Terrain> surface;
		if (central && fit_foundations) {
			if (!terrain.connect_cluster(preview, *cluster, {}, settings)) {
				return {};
			}
			cluster = preview.clusters.front();
			if (!terrain.prepare_terraces(*cluster)) {
				return {};
			}
			preview.clusters.front() = *cluster;
			surface = terrain.with_settlements({ preview });
			out = cluster_dictionary(*cluster);
			out["surface_valid"] = surface->check_surface(preview, settings);
		}
		const double reach = residential_radius_m + cluster->blend_width;
		const double step = 2.0 * reach / preview_cells;
		PackedVector2Array samples;
		samples.resize((preview_cells + 1) * (preview_cells + 1));
		auto *dest = samples.ptrw();
		for (int z = 0; z <= preview_cells; ++z) {
			for (int x = 0; x <= preview_cells; ++x) {
				const ign::Village::Point p{ x * step - reach, reach - z * step };
				const double level = surface ? surface->ground(cluster->direction(p, terrain.radius)) : terrain.cluster_height(*cluster, p);
				const double height = level - cluster->plane.elevation;
				*dest++ = Vector2(static_cast<real_t>(height), static_cast<real_t>(cluster->plan.distance_to_way(p)));
			}
		}
		out["preview_grid"] = samples;
		out["preview_step_m"] = step;
	}
	return out;
}

static Dictionary street_dictionary(const ign::StreetPlan &plan, ign::Vec3 origin, double radius) {
	ign::ResidentialCluster frame;
	frame.centre = origin;
	const auto local = [&](ign::Vec3 up) {
		const auto p = frame.local(up, radius);
		return Vector2(p.x, -p.y);
	};
	Dictionary out;
	out["complete"] = plan.complete;
	out["through_lanes"] = plan.through_lanes;
	out["foundation_failures"] = plan.layout.attempts.foundation;
	out["street_failures"] = plan.layout.attempts.street_failures;
	out["link_failures"] = plan.layout.attempts.link_failures;
	out["connected"] = plan.connected;
	out["valid_surface"] = plan.surface_valid;
	out["homes"] = plan.layout.homes;
	out["peak_grade"] = plan.peak_grade;
	Array roads, houses, gates, failed;
	const auto add_road = [&](const ign::SettlementRoad &road) {
		Dictionary line;
		PackedVector2Array points;
		PackedFloat64Array levels;
		for (const auto &p : road.samples) {
			points.push_back(local(p.direction));
			levels.push_back(p.elevation);
		}
		line["points"] = points;
		line["levels"] = levels;
		line["width"] = 2 * road.half_width;
		line["grade"] = road.peak_grade;
		roads.push_back(line);
	};
	for (const auto &link : plan.layout.links) {
		add_road(link);
		if (std::find(plan.gates.begin(), plan.gates.end(), link.to) != plan.gates.end()) {
			gates.push_back(local(link.samples.back().direction));
		}
	}
	for (int i : plan.failed) {
		failed.push_back(i);
	}
	for (size_t i = 0; i < plan.layout.clusters.size(); ++i) {
		const auto &row = plan.layout.clusters[i];
		for (const auto &road : row.streets) {
			add_road(road);
		}
		const auto position = [&](ign::Village::Point p) { return local(row.direction(p, radius)); };
		for (size_t j = 0; j < row.plan.houses.size(); ++j) {
			const auto &h = row.plan.houses[j];
			Dictionary home;
			home["cell"] = plan.frontages[i];
			home["kind"] = h.kind;
			home["seed"] = int64_t(h.seed);
			home["at"] = position(h.at);
			home["half"] = Vector2(h.half_x, h.half_y);
			home["angle"] = (position({ h.at.x + 1, h.at.y }) - position(h.at)).angle();
			home["door"] = position(h.entrance());
			home["foot"] = position(row.plan.ways[j + 1].points.back());
			home["base_m"] = row.plots[j].base;
			home["path_grade"] = row.plots[j].peak_grade;
			houses.push_back(home);
		}
	}
	out["roads"] = roads;
	out["houses"] = houses;
	out["gates"] = gates;
	out["failed"] = failed;
	return out;
}

static Dictionary allocation_dictionary(const ign::SettlementAllocation &plan) {
	Dictionary out;
	out["fits_housing"] = plan.fits;
	out["homes"] = plan.homes;
	out["missing_homes"] = plan.missing_homes;
	out["span_m"] = plan.span;
	out["farm_m2"] = plan.farm_m2;
	out["factory_m2"] = plan.factory_m2;
	out["power_m2"] = plan.power_m2;
	out["missing_farm_m2"] = plan.missing_farm_m2;
	out["missing_factory_m2"] = plan.missing_factory_m2;
	out["missing_power_m2"] = plan.missing_power_m2;
	out["coldest_farm"] = int(plan.coldest_farm);
	Array districts, cells;
	for (const auto &d : plan.districts) {
		Dictionary row;
		row["centre"] = d.centre;
		row["homes"] = d.homes;
		row["frontage_m"] = d.frontage;
		districts.push_back(row);
	}
	static constexpr const char *uses[] = { "vacant", "plaza", "corridor", "housing", "farm", "factory", "power" };
	for (const auto &p : plan.cells) {
		Dictionary cell;
		cell["use"] = uses[p.use];
		cell["district"] = p.district;
		cell["homes"] = p.homes;
		cell["access"] = p.access;
		cells.push_back(cell);
	}
	out["districts"] = districts;
	out["cells"] = cells;
	return out;
}

static Dictionary capacity_dictionary(const ign::SettlementCapacity &map) {
	Dictionary out;
	out["side"] = map.width;
	out["pitch_m"] = map.pitch;
	out["anchor"] = map.anchor;
	out["samples"] = map.samples;
	out["refined"] = map.refined;
	out["components"] = map.components;
	out["frontage_m"] = map.frontage;
	out["plots"] = map.plots;
	out["farm_m2"] = map.farm_m2;
	out["pad_m2"] = map.pad_m2;
	Array patches, links;
	for (const auto &p : map.patches) {
		Dictionary row;
		row["height_m"] = p.height;
		row["gradient"] = Vector2(p.east_grade, p.north_grade);
		row["roughness_m"] = p.roughness;
		row["climate"] = int(p.climate);
		row["refined"] = p.refined;
		row["mask"] = p.mask;
		row["component"] = p.component;
		row["plots"] = p.plots;
		row["frontage_m"] = p.frontage;
		row["farm_m2"] = p.farm_m2;
		row["pad_m2"] = p.pad_m2;
		row["pad_level_m"] = p.pad_level;
		row["cost"] = p.route_cost;
		row["parent"] = p.parent;
		patches.push_back(row);
	}
	for (const auto &edge : map.links) {
		Dictionary link;
		link["from"] = edge.a;
		link["to"] = edge.b;
		link["length_m"] = edge.length;
		link["grade"] = edge.grade;
		link["cost"] = edge.cost;
		links.push_back(link);
	}
	out["patches"] = patches;
	out["links"] = links;
	return out;
}

static Dictionary demand_dictionary(const ign::SettlementDemand &d) {
	using Demand = ign::SettlementDemand;
	static constexpr const char *roles[] = { "residential", "agricultural", "industrial", "energy", "mixed" };
	static constexpr const char *climates[] = { "warm", "temperate", "cold", "snowy" };
	static constexpr const char *crops[] = { "none", "outdoor", "glasshouse", "insulated" };
	static constexpr const char *products[] = { "none", "food_processing", "general", "machinery", "heavy_machinery",
			"metallurgy", "electronics", "robotics" };
	Dictionary out;
	out["primary"] = roles[d.primary];
	Array secondary;
	if (d.primary == Demand::Mixed) {
		if (d.productive_m2) {
			secondary.push_back("agricultural");
		}
		if (d.factory_m2) {
			secondary.push_back("industrial");
		}
		if (d.energy_m2) {
			secondary.push_back("energy");
		}
	}
	out["secondary"] = secondary;
	out["climate"] = climates[int(d.climate)];
	out["cultivation"] = crops[d.cultivation];
	out["production"] = products[d.production];
	out["productive_m2"] = d.productive_m2;
	if (d.productive_m2) {
		out["parcel_climate"] = climates[int(d.parcel_climate)];
		out["parcel_latitude"] = std::asin(std::clamp(d.parcel_centre.y, -1.0, 1.0)) / degree;
		out["parcel_longitude"] = std::atan2(-d.parcel_centre.z, d.parcel_centre.x) / degree;
		out["parcel_width_m"] = d.parcel_width;
		out["parcel_length_m"] = d.parcel_length;
	}
	out["factory_m2"] = d.factory_m2;
	out["energy_m2"] = d.energy_m2;
	out["electricity_kw"] = d.electricity_kw;
	out["heat_kw"] = d.heat_kw;
	out["lighting_required"] = d.lighting_required();
	out["nuclear_required"] = d.nuclear_required();
	out["solar"] = d.solar;
	out["wind"] = d.wind;
	out["nuclear"] = d.nuclear;
	return out;
}

// Group small fitted rows into logical neighbourhoods. Keep the street graph
// in the plaza frame so shared vertices are bit-identical across district edges.
static void adaptive_catalogue(Dictionary &entry, const ign::SettlementLayout &layout, double radius) {
	using namespace ign;
	ResidentialCluster plaza;
	plaza.centre = layout.origin;
	const auto point = [&](int id) -> Village::Point {
		return { 32.0 * (id % layout.width - layout.width / 2), 32.0 * (id / layout.width - layout.width / 2) };
	};
	const auto project = [&](Vec3 up) {
		const auto p = plaza.local(up, radius);
		// A door and its lane make different spherical round trips. Round
		// before conversion to float so their shared point has one graph key.
		return Vector2(std::round(p.x * 1000) * 0.001, -std::round(p.y * 1000) * 0.001);
	};
	Array walking, parts;
	PackedInt32Array owners, uses;
	PackedVector2Array footprint;
	std::vector<std::vector<int>> rows(layout.centres.size());
	int index = 0;
	double extent = 0;
	for (const auto &cell : layout.cells) {
		const auto p = point(cell.index);
		footprint.push_back(Vector2(p.x, -p.y));
		uses.push_back(cell.use);
		extent = std::max(extent, std::hypot(p.x, p.y) + 24);
		if (cell.use == SettlementAllocation::Housing) {
			rows[cell.district].push_back(index++);
		}
	}
	const auto walk = [&](const SettlementRoad &road, int district) {
		PackedVector2Array points;
		for (size_t i = 0; i < road.samples.size(); ++i) {
			// Never simplify a frontage: intermediate samples include door junctions.
			if (district >= 0 || i % 4 == 0 || i + 1 == road.samples.size()) {
				points.push_back(project(road.samples[i].direction));
			}
		}
		walking.push_back(points);
		owners.push_back(district);
	};
	for (const auto &r : layout.links) {
		walk(r, -1);
	}
	for (const auto &r : layout.service) {
		walk(r, -1);
	}
	Array pads;
	static const char *const types[] = { "workshop", "high_bay", "dispatch", "process", "gantry",
		"exchange", "array", "glass", "polar", "nuclear", "wind_heat", "solar_heat" };
	static_assert(sizeof(types) / sizeof(*types) == SettlementLayout::Pad::Count);
	for (const auto &p : layout.pads) {
		const auto c = point(p.cell), a = point(p.lane);
		Dictionary pad;
		pad["at"] = Vector2(c.x, -c.y);
		pad["turn"] = std::atan2(a.x - c.x, c.y - a.y);
		pad["height"] = p.height;
		pad["half"] = Vector2(p.half_width, p.half_depth);
		pad["kind"] = StringName(types[p.kind]);
		pad["gate"] = p.gate;
		pad["cell"] = p.cell;
		pad["lane"] = p.lane;
		pads.push_back(pad);
	}
	entry["platforms"] = pads;
	for (size_t k = 0; k < rows.size(); ++k) {
		ResidentialCluster part;
		part.centre = plaza.direction(point(layout.centres[k]), radius);
		part.plan.built = 16;
		part.plan.square = 0;
		part.plane.elevation = k == 0 ? layout.plaza_height : layout.clusters[rows[k].front()].plane.elevation;
		std::vector<Village::Way> doors;
		for (int number : rows[k]) {
			const auto &row = layout.clusters[number];
			const auto local = [&](Village::Point p) { return part.local(row.direction(p, radius), radius); };
			for (const auto &r : row.streets) {
				walk(r, int(k));
			}
			Village::Way lane = row.plan.ways.front();
			for (auto &p : lane.points) {
				p = local(p);
			}
			part.plan.ways.push_back(lane);
			for (size_t j = 0; j < row.plan.houses.size(); ++j) {
				auto h = row.plan.houses[j];
				const auto right = local({ h.at.x + 1, h.at.y });
				h.at = local(h.at);
				h.turn = std::atan2(right.y - h.at.y, right.x - h.at.x);
				part.plan.built = std::max(part.plan.built, std::hypot(h.at.x, h.at.y) + 12);
				part.plan.houses.push_back(h);
				part.plots.push_back(row.plots[j]);
				auto door = row.plan.ways[j + 1];
				PackedVector2Array path;
				for (auto &p : door.points) {
					path.push_back(project(row.direction(p, radius)));
					p = local(p);
				}
				path.set(0, path[0].move_toward(path[1], 1.6));
				walking.push_back(path);
				owners.push_back(-1);
				doors.push_back(door);
			}
		}
		part.plan.ways.insert(part.plan.ways.end(), doors.begin(), doors.end());
		Dictionary district = cluster_dictionary(part);
		district["central"] = k == 0;
		parts.push_back(district);
	}
	entry["clusters"] = parts;
	entry["footprint"] = footprint;
	entry["uses"] = uses;
	entry["walking"] = walking;
	entry["owners"] = owners;
	entry["extent_m"] = extent;
	entry["height"] = layout.plaza_height;
	entry["heading"] = 0.0;
	entry["size"] = extent;
	entry["houses"] = layout.homes;
}

// A trial overlays one isolated residential control on the shipped comparison
// world. No scatter, default catalogue, industry, or resident setting changes.
static bool town_trial(const ign::Terrain &terrain, const std::vector<ign::TerrainStamp> &sites,
		settlement_cache::Plans &plans, const PackedByteArray &base, const Dictionary &options, Dictionary &info) {
	using namespace ign;
	const int64_t seed = options.get("trial_seed", int64_t(-1));
	const int homes = options.get("trial_homes", 0);
	const int span = options.get("trial_span", 0);
	const bool generate = options.get("trial_build", false);
	if (seed < 0 || homes < 75 || homes > 350 || span < 600 || span > 1450 ||
			(generate && !OS::get_singleton()->has_feature("editor"))) {
		return false;
	}
	size_t i = 0;
	while (i < sites.size() && sites[i].seed != seed) {
		++i;
	}
	if (i == sites.size() || sites[i].settlement->fixed || !plans[i].width ||
			plans[i].demand.primary != SettlementDemand::Residential || !plans[i].landmarks.empty() ||
			!plans[i].pads.empty() || plans[i].category != SettlementWeights::SmallTown) {
		return false;
	}
	const auto key = settlement_cache::trial_key(base, uint32_t(seed), homes, span);
	const String path = String("res://bodies/town_") + String::num_int64(seed) + "_" + String::num_int64(homes) + "_" +
			String::num_int64(span) + ".ignsettlements";
	info["key"] = key.hex_encode();
	info["path"] = path;
	settlement_cache::Plans overlay;
	if (generate) {
		auto site = sites[i];
		site.direction = plans[i].origin;
		// The full expanded survey fits within 930 m. Decline crowded sites,
		// including detached landmarks not represented by old cluster bounds.
		for (size_t j = 0; j < plans.size(); ++j) {
			if (i == j || plans[j].clusters.empty()) {
				continue;
			}
			const auto &other = plans[j];
			const auto centre = other.width ? other.origin : other.clusters.front().centre;
			if ((centre - site.direction).length() * terrain.radius < 3000) {
				return false;
			}
			for (const auto &p : other.landmarks) {
				if ((p.centre - site.direction).length() * terrain.radius < 1000 + std::hypot(p.half_x, p.half_y) + p.blend) {
					return false;
				}
				for (const auto &at : p.trail) {
					if ((at - site.direction).length() * terrain.radius < 1000) {
						return false;
					}
				}
			}
		}
		const auto map = terrain.survey_capacity(site, {}, plans, &plans[i], true);
		info["survey_plots"] = map.plots;
		auto trial = terrain.trial_town(map, site.seed, homes, int(plans[i].centres.size()), span);
		info["fitted"] = trial.layout.homes;
		info["failed_cells"] = int(trial.failed.size());
		info["surface_valid"] = trial.surface_valid;
		if (!trial.complete) {
			return false;
		}
		trial.layout.demand = plans[i].demand;
		trial.layout.centre_shift = plans[i].centre_shift;
		overlay.push_back(std::move(trial.layout));
		if (!settlement_cache::write(path, key, overlay)) {
			return false;
		}
	}
	if (!settlement_cache::read(path, key, 1, overlay) || overlay.front().homes != homes ||
			(overlay.front().origin - plans[i].origin).length() > 1e-10 || overlay.front().centres.size() != plans[i].centres.size()) {
		return false;
	}
	plans[i] = std::move(overlay.front());
	info["status"] = generate ? "trial_baked" : "trial_loaded";
	return true;
}

Array IgnTerrainDef::plan_settlements(double radius_km, int max_sites, const Dictionary &options) {
	Array out;
	cache_info = Dictionary();
	cache_info["status"] = "invalid";
	if (!(radius_km > 0.0) || !std::isfinite(radius_km) || max_sites <= 0) {
		return out;
	}
	ign::SettlementSearch settings;
	settings.linear = options.get("linear", false);
	settings.industry_attempts = options.get("industry_attempts", settings.industry_attempts);
	const bool preview = options.get("inspection", false);
	const bool summary = options.get("summary", false);
	settings.centre_retries = options.get("centre_retries", settings.centre_retries);
	settings.satellite_attempts = options.get("satellite_attempts", settings.satellite_attempts);
	settings.orientations = options.get("orientations", settings.orientations);
	settings.allow_downgrade = options.get("allow_downgrade", settings.allow_downgrade);
	settings.gap = options.get("gap_m", settings.gap);
	settings.max_rms = options.get("max_rms_m", settings.max_rms);
	settings.route_attempts = options.get("route_attempts", settings.route_attempts);
	settings.mountain_roads = options.get("mountain_roads", settings.mountain_roads);
	settings.road_earthwork = options.get("road_earthwork_m", settings.road_earthwork);
	settings.plots.water_level = options.get("water_level_m", settings.plots.water_level);
	std::vector<ign::TerrainStamp> sites;
	std::vector<ign::Terrain::SettlementAttempt> trace;
	const auto terrain = to_core(radius_km * 1000.0, summary ? &trace : nullptr, &sites);
	std::vector<ign::SettlementLayout> reserved;
	const bool full = sites.size() <= size_t(max_sites);
	sites.resize(std::min(sites.size(), static_cast<size_t>(max_sites)));
	// Partial batches change industrial reservations and must not populate the world cache.
	const String mode = options.get("cache", "auto");
	const bool editor = OS::get_singleton()->has_feature("editor");
	const bool bake = mode == "bake";
	if (mode != "auto" && mode != "off" && mode != "refresh" && mode != "require" && !bake) {
		return out;
	}
	if (bake && (!editor || !full || sites.empty())) {
		return out;
	}
	const bool caching = full && !sites.empty() && mode != "off";
	if (!caching && mode == "require") {
		cache_info["status"] = "miss";
		return out;
	}
	const bool comparison = options.get("terrain_first", false);
	const bool trial_mode = options.has("trial_seed");
	if (trial_mode && (!comparison || mode != "require")) {
		return out;
	}
	if (comparison && (!caching || (!bake && mode != "require"))) {
		return out;
	}
	// Acceptance runs never write to a shipping path or use a fallback cache.
	const bool acceptance = options.get("acceptance", false);
	if (acceptance && (!editor || !caching || trial_mode || (!bake && mode != "require"))) {
		return out;
	}
	const auto key = caching ? settlement_cache::key(terrain, settings, sites, comparison) : PackedByteArray();
	const auto isolated = [](const PackedByteArray &id) {
		return String("res://.godot/settlement_acceptance/") + id.hex_encode() + ".ignsettlements";
	};
	const String bundle = acceptance ? isolated(key) : String(comparison ? settlement_cache::comparison : settlement_cache::bundled);
	const String folder = editor ? "res://.godot/settlements/" : "user://settlements/";
	const String path = bake ? bundle : folder + key.hex_encode() + String(".ignsettlements");
	cache_info["status"] = "bypass";
	if (caching) {
		cache_info["key"] = key.hex_encode();
		cache_info["path"] = path;
		if (!bake && mode != "refresh") {
			const auto read_start = Time::get_singleton()->get_ticks_usec();
			if (settlement_cache::read(bundle, key, sites.size(), reserved)) {
				cache_info["status"] = "bundled";
				cache_info["path"] = bundle;
			} else if (!acceptance && !bool(options.get("bundle_only", false)) && settlement_cache::read(path, key, sites.size(), reserved)) {
				cache_info["status"] = "local";
			}
			cache_info["read_decode_us"] = Time::get_singleton()->get_ticks_usec() - read_start;
		}
		if (reserved.empty() && mode == "require") {
			cache_info["status"] = "miss";
			return out;
		}
	}
	if (reserved.empty() && comparison) {
		const String control = acceptance ? isolated(settlement_cache::key(terrain, settings, sites)) : String(settlement_cache::bundled);
		if (!settlement_cache::build_comparison(terrain, settings, sites, reserved, cache_info, control)) {
			cache_info["status"] = "comparison_failed";
			return out;
		}
		const auto writing = Time::get_singleton()->get_ticks_usec();
		if (!settlement_cache::write(path, key, reserved)) {
			cache_info["status"] = "comparison_failed";
			return out;
		}
		cache_info["write_verify_us"] = Time::get_singleton()->get_ticks_usec() - writing;
		cache_info["status"] = "baked";
	}
	if (reserved.empty()) {
		const auto demands = terrain.plan_demands(sites);
		for (size_t i = 0; i < sites.size(); ++i) {
			reserved.push_back(terrain.plan_settlement(sites[i], settings, reserved, &demands[i]));
		}
		for (size_t i = 0; i < sites.size(); ++i) {
			terrain.plan_industry(sites[i], reserved[i], settings, reserved);
			if (bake && sites[i].settlement->fixed && reserved[i].clusters.empty()) {
				cache_info["status"] = "fixed_site_failed";
				return out;
			}
		}
		if (caching) {
			const bool saved = settlement_cache::write(path, key, reserved);
			cache_info["status"] = saved ? (bake ? "baked" : "generated") : "write_failed";
		}
	}
	if (trial_mode && !town_trial(terrain, sites, reserved, key, options, cache_info)) {
		cache_info["status"] = "trial_unavailable";
		return out;
	}
	// Check the final combined surface, not an isolated proposal. Keep Godot
	// resources and dictionaries on the main thread throughout the audit.
	std::vector<ign::Terrain::Audit> audits;
	std::shared_ptr<const ign::Terrain> assembled;
	if (acceptance && mode == "require" && bool(options.get("audit", false))) {
		assembled = terrain.with_settlements(reserved);
		audits.resize(sites.size());
		std::atomic<size_t> next{0};
		std::vector<std::thread> workers;
		for (unsigned k = 0; k < std::clamp(std::thread::hardware_concurrency()/2, 1u, 6u); ++k) {
			workers.emplace_back([&]() {
				for (;;) {
					const auto i = next++;
					if (i >= sites.size()) {
						break;
					}
					if (!reserved[i].clusters.empty()) {
						audits[i] = terrain.audit_layout(*assembled, sites[i], reserved[i]);
					}
				}
			});
		}
		for (auto &worker : workers) {
			worker.join();
		}
	}
	// A read-only survey of one requested anchor, never part of normal startup.
	const int64_t survey_seed = options.get("capacity_seed", int64_t(-1));
	Array catalogue;
	for (size_t i = 0; i < sites.size(); ++i) {
		const auto &site = sites[i];
		const auto &request = *site.settlement;
		auto &layout = reserved[i];
		Dictionary entry;
		if (summary && i == 0) {
			entry["scatter_attempts"] = static_cast<int>(trace.size());
		}
		entry["seed"] = static_cast<int64_t>(site.seed);
		entry["settlement_fixed"] = request.fixed;
		entry["requested_category"] = ign::SettlementWeights::names[request.category];
		entry["requested_clusters"] = request.clusters;
		entry["requested_homes"] = request.homes;
		entry["requested_span_m"] = request.span_m;
		entry["requested_latitude"] = std::asin(site.direction.y) / degree;
		entry["requested_longitude"] = std::atan2(-site.direction.z, site.direction.x) / degree;
		entry["industry_selected"] = request.industry_selected;
		if (!audits.empty()) {
			const auto &a = audits[i];
			Dictionary report;
			report["protected"] = a.protected_hits;
			report["climate"] = a.climate;
			report["buffers"] = a.buffers;
			report["service"] = a.service;
			report["approach"] = int(!a.approaches);
			if (!a.approaches) {
				report["failed_check"] = a.failure;
				report["isolated_ok"] = a.isolated_ok;
			}
			report["crop_area"] = int(!a.area);
			report["factories"] = a.factory;
			report["power"] = a.power;
			entry["audit"] = report;
		}
		entry["demand"] = demand_dictionary(layout.demand);
		if (survey_seed == static_cast<int64_t>(site.seed)) {
			Dictionary report;
			if (bool(options.get("fallback", false))) {
				const auto resolved = terrain.resolve_settlement(site, layout.demand, settings, reserved, &layout);
				report = capacity_dictionary(resolved.map);
				report["allocation"] = allocation_dictionary(resolved.plan);
				report["street_plan"] = street_dictionary(resolved.streets, resolved.map.origin, terrain.radius);
				report["accepted"] = resolved.accepted;
				report["category"] = resolved.accepted ? ign::SettlementWeights::names[resolved.request.category] : "rejected";
				report["shift_m"] = resolved.shift;
				report["surveys"] = resolved.surveys;
				report["latitude"] = std::asin(std::clamp(resolved.map.origin.y, -1.0, 1.0)) / degree;
				report["longitude"] = std::atan2(-resolved.map.origin.z, resolved.map.origin.x) / degree;
				Array log;
				for (const auto &decision : resolved.decisions) {
					Dictionary step;
					step["stage"] = decision.stage;
					step["requested"] = decision.requested;
					step["fitted"] = decision.fitted;
					step["districts"] = decision.districts;
					step["width"] = decision.width;
					step["unmet_m2"] = decision.unmet_m2;
					step["accepted"] = decision.valid;
					Array cells;
					for (int index : decision.affected) {
						cells.push_back(index);
					}
					step["cells"] = cells;
					log.push_back(step);
				}
				report["decisions"] = log;
			} else {
				const auto map = terrain.survey_capacity(site, settings, reserved, &layout);
				report = capacity_dictionary(map);
				const auto plan = ign::allocate_neighbourhoods(map, request, layout.demand);
				report["allocation"] = allocation_dictionary(plan);
				if (bool(options.get("grow_streets", false))) {
					report["street_plan"] = street_dictionary(terrain.grow_streets(map, plan, site.seed, settings), map.origin, terrain.radius);
				}
			}
			entry["capacity"] = report;
		}
		if (int64_t(options.get("town_metrics", int64_t(-1))) == int64_t(site.seed)) {
			double length = 0, grade = 0, cut = 0, fill = 0;
			int sections = 0;
			const auto roads = [&](const auto &list) {
				for (const auto &r : list) {
					length += r.length;
					grade = std::max(grade, r.peak_grade);
					++sections;
				}
			};
			roads(layout.links);
			for (const auto &row : layout.clusters) {
				roads(row.streets);
				for (const auto &plot : row.plots) {
					cut = std::max(cut, plot.cut);
					fill = std::max(fill, plot.fill);
				}
			}
			entry["road_m"] = length;
			entry["road_sections"] = sections;
			entry["road_grade"] = grade;
			entry["cut_m"] = cut;
			entry["fill_m"] = fill;
			entry["frontages"] = int(layout.clusters.size());
		}
		entry["placed"] = !layout.clusters.empty();
		entry["category"] = layout.clusters.empty() ? "" : ign::SettlementWeights::names[layout.category];
		entry["homes"] = layout.homes;
		entry["span_m"] = layout.span;
		entry["centre_shift_m"] = layout.centre_shift;
		entry["moved_satellites"] = layout.moved_satellites;
		Dictionary stats;
		stats["patches"] = layout.attempts.patches;
		stats["clearance"] = layout.attempts.clearance;
		stats["wet"] = layout.attempts.wet;
		stats["slope"] = layout.attempts.slope;
		stats["rough"] = layout.attempts.rough;
		stats["footprint"] = layout.attempts.footprint;
		stats["foundation"] = layout.attempts.foundation;
		stats["street_failures"] = layout.attempts.street_failures;
		stats["link_failures"] = layout.attempts.link_failures;
		stats["route_trials"] = layout.attempts.route_trials;
		stats["surface_failures"] = layout.attempts.surface_failures;
		stats["industry_requested"] = layout.attempts.industry_requested;
		stats["industry_space"] = layout.attempts.industry_space;
		stats["industry_ground"] = layout.attempts.industry_ground;
		stats["industry_route"] = layout.attempts.industry_route;
		entry["attempts"] = stats;
		entry["cluster_count"] = int(layout.width ? layout.centres.size() : layout.clusters.size());
		if (comparison) {
			entry["terrain_first"] = layout.width > 0;
			entry["pad_count"] = int(layout.pads.size());
			entry["service_count"] = int(layout.service.size());
			entry["unused_pads"] = layout.unused_pads;
			entry["initial_crop_m2"] = layout.initial_m2;
			entry["planted_m2"] = layout.planted_m2;
			entry["crop_shortfall_m2"] = std::max(0.0, layout.demand.productive_m2 - layout.planted_m2);
			entry["farm_passes"] = layout.farm_passes;
			entry["regional_grid"] = true;
			entry["buffered"] = layout.buffered;
			Array landmarks;
			for (const auto &p : layout.landmarks) {
				Dictionary item;
				item["kind"] = p.kind;
				item["variant"] = p.variant;
				item["seed"] = int64_t(p.seed);
				item["units"] = p.units;
				item["latitude"] = std::asin(p.centre.y) / degree;
				item["longitude"] = std::atan2(-p.centre.z,p.centre.x) / degree;
				item["heading"] = -p.turn / degree;
				item["height"] = p.level;
				item["half"] = Vector2(p.half_x,p.half_y);
				item["blend"] = p.blend;
				item["edit"] = p.edit;
				item["trail"] = int(p.trail.size());
				landmarks.push_back(item);
			}
			entry["landmarks"] = landmarks;
			double grade = 0;
			for (const auto &road : layout.service) {
				grade = std::max(grade, road.peak_grade);
			}
			entry["service_grade"] = grade;
		}
		if (bool(options.get("metrics", false))) {
			// Land reservations, not roof area. S8 reserved round neighbourhoods.
			double area = layout.cells.size() * 1024.0;
			if (!layout.width) {
				for (const auto &part : layout.clusters) {
					area += 3.141592653589793 * part.plan.built * part.plan.built;
				}
				for (const auto &works : layout.facilities) {
					area += 3.141592653589793 * works.site.size * works.site.size;
				}
			}
			entry["occupied_m2"] = area;
			entry["routes"] = int(layout.links.size() + layout.service.size() + layout.facilities.size());
		}
		entry["facilities"] = static_cast<int>(layout.facilities.size());
		int bends = 0;
		for (const auto &link : layout.links) {
			bends += link.bends > 0;
		}
		entry["rerouted_links"] = bends;
		if (!summary) {
			entry["links"] = road_profiles(layout.links);
			Array industry;
			for (const auto &facility : layout.facilities) {
				Dictionary works;
				works["kind"] = facility.site.variant;
				works["latitude"] = std::asin(facility.site.direction.y) / degree;
				works["longitude"] = std::atan2(-facility.site.direction.z, facility.site.direction.x) / degree;
				works["size"] = facility.site.size;
				works["elevation_m"] = facility.elevation;
				works["access"] = road_profiles({ facility.access })[0];
				industry.push_back(works);
			}
			entry["industry"] = industry;
		}
		Array clusters;
		if (!layout.width && (preview || !summary)) {
			for (const auto &cluster : layout.clusters) {
				Dictionary plan = cluster_dictionary(cluster);
				if (summary) {
					plan.erase("street_profiles");
				}
				clusters.push_back(plan);
			}
		}
		if (!summary) {
			entry["clusters"] = clusters;
		}
		if (!layout.clusters.empty()) {
			const auto &centre = layout.clusters.front();
			const auto up = layout.width ? layout.origin : centre.centre;
			entry["latitude"] = std::asin(up.y) / degree;
			entry["longitude"] = std::atan2(-up.z, up.x) / degree;
			if (layout.width && (preview || !summary)) {
				Dictionary live = entry.duplicate();
				adaptive_catalogue(live, layout, terrain.radius);
				if (!summary) {
					entry = live;
				}
				if (preview) {
					catalogue.push_back(live);
				}
			} else if (preview) {
				Dictionary live = entry.duplicate();
				live["clusters"] = clusters;
				if (summary) {
					// The compact inspection catalogue still needs the inter-cluster foot routes.
					live["links"] = road_profiles(layout.links);
				}
				live["heading"] = -centre.turn / degree;
				live["size"] = site.size;
				live["height"] = centre.plane.elevation;
				live["houses"] = layout.homes + 1;
				catalogue.push_back(live);
			}
		}
		out.push_back(entry);
	}
	if (preview) {
		inspection = assembled ? assembled : terrain.with_settlements(reserved);
		inspection_sites = catalogue;
	}
	return out;
}

void IgnTerrainDef::_bind_methods() {
	const auto list = [](const char *name, const char *type) {
		return PropertyInfo(Variant::ARRAY, name, PROPERTY_HINT_ARRAY_TYPE, vformat("%d/%d:%s", Variant::OBJECT, PROPERTY_HINT_RESOURCE_TYPE, type));
	};
	ClassDB::bind_method(D_METHOD("set_layers", "layers"), &IgnTerrainDef::set_layers);
	ClassDB::bind_method(D_METHOD("get_layers"), &IgnTerrainDef::get_layers);
	ADD_PROPERTY(list("layers", "IgnTerrainLayer"), "set_layers", "get_layers");
	ClassDB::bind_method(D_METHOD("set_scatters", "scatters"), &IgnTerrainDef::set_scatters);
	ClassDB::bind_method(D_METHOD("get_scatters"), &IgnTerrainDef::get_scatters);
	ADD_PROPERTY(list("scatters", "IgnTerrainScatter"), "set_scatters", "get_scatters");
	ClassDB::bind_method(D_METHOD("set_stamps", "stamps"), &IgnTerrainDef::set_stamps);
	ClassDB::bind_method(D_METHOD("get_stamps"), &IgnTerrainDef::get_stamps);
	ADD_PROPERTY(list("stamps", "IgnTerrainStamp"), "set_stamps", "get_stamps");
	ClassDB::bind_method(D_METHOD("set_paths", "paths"), &IgnTerrainDef::set_paths);
	ClassDB::bind_method(D_METHOD("get_paths"), &IgnTerrainDef::get_paths);
	ADD_PROPERTY(list("paths", "IgnTerrainPath"), "set_paths", "get_paths");
	ClassDB::bind_method(D_METHOD("get_placed", "radius_km"), &IgnTerrainDef::get_placed);
	ClassDB::bind_method(D_METHOD("get_villages", "radius_km"), &IgnTerrainDef::get_villages);
	ClassDB::bind_method(D_METHOD("trace_settlements", "radius_km"), &IgnTerrainDef::trace_settlements);
	ClassDB::bind_method(D_METHOD("settlement_cache_info"), &IgnTerrainDef::settlement_cache_info);
	ClassDB::bind_method(D_METHOD("plan_settlements", "radius_km", "max_sites", "options"),
			&IgnTerrainDef::plan_settlements, DEFVAL(8), DEFVAL(Dictionary()));
	ClassDB::bind_method(D_METHOD("survey_settlement", "radius_km", "latitude", "longitude", "patch_radius_m", "water_level_m"),
			&IgnTerrainDef::survey_settlement, DEFVAL(0.0));
	ClassDB::bind_method(D_METHOD("get_works", "radius_km"), &IgnTerrainDef::get_works);
	ClassDB::bind_static_method("IgnTerrainDef", D_METHOD("get_village_plan", "size", "seed"), &IgnTerrainDef::get_village_plan);
	ClassDB::bind_method(D_METHOD("plan_cluster", "radius_km", "latitude", "longitude", "residential_radius_m", "homes", "central", "seed", "turn_degrees", "fit_foundations", "preview_cells"),
			&IgnTerrainDef::plan_cluster, DEFVAL(Variant()), DEFVAL(true), DEFVAL(0));
	ClassDB::bind_method(D_METHOD("set_things", "things"), &IgnTerrainDef::set_things);
	ClassDB::bind_method(D_METHOD("get_things"), &IgnTerrainDef::get_things);
	ADD_PROPERTY(list("things", "IgnSurfaceRule"), "set_things", "get_things");
	IGN_BIND(IgnTerrainDef, Variant::BOOL, sea, PROPERTY_HINT_NONE, "");
	ADD_GROUP("Base shape", "shape_");
	IGN_BIND(IgnTerrainDef, Variant::VECTOR3, shape_axes_m, PROPERTY_HINT_NONE, "suffix:m");
	IGN_BIND(IgnTerrainDef, Variant::FLOAT, shape_longitude, PROPERTY_HINT_RANGE, "-180,180,0.01,degrees");
	IGN_BIND(IgnTerrainDef, Variant::FLOAT, shape_distortion_m, PROPERTY_HINT_RANGE, "0,1000,0.1,or_greater,suffix:m");
	IGN_BIND(IgnTerrainDef, Variant::INT, shape_seed, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnTerrainDef, Variant::PACKED_VECTOR4_ARRAY, shape_faces, PROPERTY_HINT_NONE, "");
	IGN_BIND(IgnTerrainDef, Variant::PACKED_VECTOR3_ARRAY, rock_reserves, PROPERTY_HINT_NONE, "");
	ADD_GROUP("Look", "");
	IGN_BIND(IgnTerrainDef, Variant::COLOR, ground_color, PROPERTY_HINT_COLOR_NO_ALPHA, "");
	IGN_BIND(IgnTerrainDef, Variant::COLOR, dry_color, PROPERTY_HINT_COLOR_NO_ALPHA, "");
	IGN_BIND(IgnTerrainDef, Variant::COLOR, rock_color, PROPERTY_HINT_COLOR_NO_ALPHA, "");
	IGN_BIND(IgnTerrainDef, Variant::COLOR, shore_color, PROPERTY_HINT_COLOR_NO_ALPHA, "");
	IGN_BIND(IgnTerrainDef, Variant::COLOR, snow_color, PROPERTY_HINT_COLOR_NO_ALPHA, "");
	IGN_BIND(IgnTerrainDef, Variant::INT, ground_material, PROPERTY_HINT_ENUM, materials);
	IGN_BIND(IgnTerrainDef, Variant::INT, dry_material, PROPERTY_HINT_ENUM, materials);
	IGN_BIND(IgnTerrainDef, Variant::INT, rock_material, PROPERTY_HINT_ENUM, materials);
	IGN_BIND(IgnTerrainDef, Variant::INT, shore_material, PROPERTY_HINT_ENUM, materials);
	IGN_BIND(IgnTerrainDef, Variant::INT, snow_material, PROPERTY_HINT_ENUM, materials);
	IGN_BIND(IgnTerrainDef, Variant::INT, scree_material, PROPERTY_HINT_ENUM, materials);
	IGN_BIND(IgnTerrainDef, Variant::FLOAT, rock_height, PROPERTY_HINT_RANGE, "0,100000,1,suffix:m");
	IGN_BIND(IgnTerrainDef, Variant::FLOAT, snow_height, PROPERTY_HINT_RANGE, "0,100000,1,suffix:m");
	IGN_BIND(IgnTerrainDef, Variant::FLOAT, north_ice_latitude, PROPERTY_HINT_RANGE, "0,90,0.1,degrees");
	IGN_BIND(IgnTerrainDef, Variant::FLOAT, south_ice_latitude, PROPERTY_HINT_RANGE, "0,90,0.1,degrees");
	ClassDB::bind_method(D_METHOD("_part_changed"), &IgnTerrainDef::part_changed);
}
