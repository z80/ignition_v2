// Shape of the ground of a planet: a sphere, noise layers over all of it, and placed objects.
//
// Everything is one function of space: below 0 is rock, above 0 is air. Therefore caves and
// overhangs are possible, and every object costs time only where it is.
#pragma once

#include <array>
#include <cstdint>
#include <memory>
#include <optional>
#include <vector>

#include "ign/cave.hpp"
#include "ign/math.hpp"
#include "ign/village.hpp"

namespace ign {

// A circular region on the globe. The dot product avoids angles and seams per sample.
struct TerrainMask {
	Vec3 axis = Vec3(0, 1, 0);
	double inner_cos = 1.0, outer_cos = -1.0;
	double outside = 1.0; // 1 disables the mask, 0 fades to nothing.
	double irregularity = 0.0;
	double weight(const Vec3 &direction) const;
};

// Noise over the whole planet.
struct TerrainLayer {
	enum class Shape {
		Smooth, // Hills and valleys, from -height to +height.
		Ridges, // Mountain chains, from 0 to +height.
		Dunes, // Round tops and sharp valleys, from 0 to +height.
		Level, // The same height everywhere: lowers the bottom of the sea, or raises a plateau.
	};
	Shape shape = Shape::Smooth;
	double height = 100.0; // m
	double wavelength = 10000.0; // Size of the largest forms, m.
	double finest = 2.0; // Size of the smallest forms, m.
	double roughness = 0.5; // Height of each finer form relative to the one before.
	double warp = 0.0; // Bends the forms, 0 to 1.
	uint32_t seed = 1;
	// Part of the planet that has this layer, in patches of `patch_size`.
	double coverage = 1.0;
	double patch_size = 50000.0;
	// Only where the ground of the layers before lies between these heights; fades over `fade`.
	double lowest = -1e6;
	double highest = 1e6;
	double fade = 200.0;
	TerrainMask mask;
};

struct RockFormation;

struct TerrainStamp {
	enum class Kind { Hill, Mesa, Crater, Flat, Canyon, Cave, Arch, Volcano, Village, Track, Works, ShieldVolcano, Basin, TerracedCrater, InfilledBasin, Outcrop };
	Kind kind = Kind::Hill;
	Vec3 direction = Vec3(0, 1, 0); // Place, seen from the centre of the planet.
	double size = 100.0; // Radius, m.
	double height = 20.0; // Height or depth, m.
	double raise = 0.0; // Moves it above (or below) the ground of the layers, m.
	double turn = 0.0; // Around the vertical, radians.
	double roughness = 0.2;
	uint32_t seed = 1;
	int variant = 0; // Works: which kind, see Works::Kind.
	bool keeps_free = false; // Nothing grows or lies on its inner part.
	std::shared_ptr<const CaveSettings> cave_settings;
	double soot = 0.0; // How black the ground is in the middle, 0 to 1.
	bool protected_site = false; // Keep generated impacts and other local scatter outside the footprint.
	// Outcrop: size is the long half-axis and height the entire block, including the buried part.
	double breadth = 0.74, fracture = 0.65, weathering = 0.3, burial = 0.32, debris_density = 0.6;
	double search_radius = 0.0; // Metres. Zero keeps the exact authored position.
	std::optional<SettlementRequest> settlement; // Requested layout, not the existing plan's dimensions.
	int settlement_rule = -1; // Source scatter for placement limits and enabled fallback classes.
};

// Many stamps, placed at random by a rule. They are never stored.
struct TerrainScatter {
	TerrainStamp::Kind kind = TerrainStamp::Kind::Crater; // Hill, Mesa, Crater, Canyon, Cave, Volcano, ShieldVolcano or Village.
	double smallest = 20.0; // Radius, m. Larger ones are rarer, but cover the same area.
	double largest = 10000.0;
	double share = 0.05; // Part of the ground that each class of size covers.
	double height = 0.2; // Relative to the radius.
	double roughness = 0.2;
	uint32_t seed = 1;
	// Only for listed landmarks: heights of the ground on which they may stand. There are few of them, so their
	// places are chosen once for the whole planet: at such a height, not one on the other, and not at a launch site.
	double lowest = -1e6;
	double highest = 1e6;
	double farthest = 90.0; // From the equator, degrees.
	double industry = 0.0; // Villages: how often there are works beside one, 0 to 1.
	TerrainMask mask;
	std::shared_ptr<const CaveSettings> cave_settings;
	double village_density_multiplier = 1.0;
	int village_attempt_limit = 4500; // Per size class, before terrain and spacing checks.
	SettlementWeights settlement_weights;
	int listed_attempts(double radius, double size) const;
	bool is_listed() const {
		using Kind = TerrainStamp::Kind;
		return kind == Kind::Cave || kind == Kind::Canyon || kind == Kind::Volcano || kind == Kind::ShieldVolcano || kind == Kind::Village;
	}
};

// One continuous trough. Adjacent paths may share points or cross.
struct TerrainPath {
	enum class Profile { Rift, Flood, Deposit };
	struct Point {
		Vec3 direction;
		double half_width, depth; // m
	};
	std::vector<Point> points;
	Profile profile = Profile::Rift;
	double roughness = 0.65;
	uint32_t seed = 1;
};

// A first-pass survey, not proof that an individual foundation or road fits.
// Horizontal offsets are metres east and north. Heights are radial elevations in metres.
struct SettlementPlane {
	enum Treatment { Preserve, Smooth, LocalPads, Terraces, Exceptional, Reject };
	using Limits = std::array<double, 5>;
	static constexpr Limits default_limits = { 0.05, 0.10, 0.15, 0.25, 0.35 };
	static constexpr int sample_count = 49; // Centre, then 8, 16 and 24 points.
	using Heights = std::array<double, sample_count>;
	static const std::array<Village::Point, sample_count> &unit_offsets();
	static std::optional<SettlementPlane> fit(const Heights &heights, double patch_radius, double water_level);
	double centre = 0.0, elevation = 0.0; // Actual centre and fitted intercept.
	double east_grade = 0.0, north_grade = 0.0;
	double rms = 0.0, above = 0.0, below = 0.0; // Departures from the plane, all nonnegative.
	double dry_clearance = 0.0; // Lowest sampled height minus water level.
	double height(double east, double north) const { return elevation + east_grade * east + north_grade * north; }
	double grade() const { return std::hypot(east_grade, north_grade); }
	Village::Point downhill() const; // Unit vector, or zero on level ground.
	Treatment treatment(const Limits &limits = default_limits) const;
};

// Tuning for local residential earthworks. Heights and distances in metres.
struct PlotLimits {
	double support_margin = 0.15, max_burial = 0.10;
	double max_cut = 2.5, max_fill = 2.5, max_path_grade = 0.15;
	double water_level = 0.0, dry_margin = 0.25;
};

struct ResidentialPlot {
	double base = 0.0; // Origin of the upright model, not the top of its front step.
	double street = 0.0, shift = 0.0;
	double cut = 0.0, fill = 0.0, peak_grade = 0.0;
	bool pad = false, ramp = false;
};

// Road centreline in planet-fixed unit directions and radial elevations (metres).
// Local profiles correspond to the street ways in order, excluding S2c door paths.
struct SettlementRoad {
	// Fit a freshly sampled centreline, pinning its two junctions.
	bool fit_profile(double radius, double limit, double earthwork, double dry);
	struct Sample {
		Vec3 direction;
		double elevation;
	};
	std::vector<Sample> samples;
	double length = 0.0, peak_grade = 0.0, half_width = 1.5;
	int from = -1, to = -1; // For inter-cluster links: cluster indices.
	int bends = 0;
};

// A local proposal. Fitted plots belong to the same index as their house and door path.
struct ResidentialCluster {
	struct Wall {
		Village::Point a, b;
		// One shared bank along a contour lane. Levels are ordered by local Y, not by height.
		static constexpr double half_width = 0.60, clearance = 3.0, apron = 1.5, max_step = 2.5;
		double half_gap, south, north;
	};
	std::vector<Wall> walls;
	Vec3 centre; // Unit direction on the planet.
	SettlementPlane plane;
	double turn = 0.0; // Radians from east towards north along the main street.
	double smoothing = 0.0, blend_width = 0.0; // Strength [0,1], then outer transition in metres.
	bool central = false;
	bool frontage = false; // S8b.9b local grading patch, never persisted in the legacy catalogue.
	Village plan; // plan.built is the residential radius in metres.
	std::vector<ResidentialPlot> plots;
	std::vector<SettlementRoad> streets;
	double reference_height(const Village::Point &local) const;
	double smoothing_at(const Village::Point &local) const;
	double plot_height(const Village::Point &local, double smoothed_height) const;
	Vec3 direction(Village::Point p, double radius) const;
	Village::Point local(Vec3 up, double radius) const;
};

// Offline instrumentation only. One accumulator per proposal, never shared
// between workers, serialized or included in the generation key.
struct SettlementProfile {
	int64_t survey_us = 0, roads_us = 0, surface_us = 0, retry_us = 0;
	int surveys = 0, trials = 0, checks = 0, reused_samples = 0;
};

struct SettlementSearch {
	SettlementProfile *profile = nullptr;
	bool skip_rejected_checks = false; // Offline bake only; no change to accepted layouts.
	bool linear = false;
	int industry_attempts = 14;
	int centre_retries = 4, satellite_attempts = 12, orientations = 3;
	bool allow_downgrade = true;
	double gap = 6.0, max_rms = 2.5;
	int route_attempts = 13;
	bool mountain_roads = false; // Explicit opt-in to exceptional grades above 15%.
	double road_earthwork = 0.8; // Maximum vertical adjustment in metres, not a grade allowance.
	PlotLimits plots;
};

// Persistent planning bands, independent of weather, dress and resident roster.
enum class FarmClimate { Warm, Temperate, Cold, Snowy };
FarmClimate farm_climate(double axis_y, double elevation, double snow_height);

// Requested productive capacity, not evidence that land or grid supply was secured.
struct SettlementDemand {
	enum Role { Residential, Agricultural, Industrial, Energy, Mixed };
	enum Crop { None, Outdoor, Glasshouse, Insulated };
	enum Product { NoFactory, Food, General, Machinery, Heavy, Metallurgy, Electronics, Robotics };
	Role primary = Residential;
	Crop cultivation = None;
	Product production = NoFactory;
	FarmClimate climate = FarmClimate::Warm, parcel_climate = FarmClimate::Warm;
	bool solar = false, wind = false, nuclear = false;
	Vec3 parcel_centre; // Provisional agricultural footprint, not a land reservation.
	double parcel_width = 0, parcel_length = 0;
	int productive_m2 = 0, factory_m2 = 0, energy_m2 = 0;
	int electricity_kw = 0, heat_kw = 0; // Trial peak planning loads, not an economy simulation.
	bool nuclear_required() const { return productive_m2 > 0 && parcel_climate == FarmClimate::Snowy; }
	bool lighting_required() const { return cultivation == Glasshouse || cultivation == Insulated; }
};

// S8b.8: a read-only, north-up survey on the natural planet. Row zero is south.
// Land uses are alternatives, not allocations. Costs are weighted metres.
struct SettlementCapacity {
	static constexpr int side = 33, pitch = 32; // 1,056 m square, centred on a sample.
	int width = side; // A bounded retry may add four rings at the same pitch.
	enum Mask { Water = 1, Protected = 2, Reserved = 4, Road = 8, Rough = 16, Steep = 32 };
	struct Patch {
		double height = 0, east_grade = 0, north_grade = 0, roughness = 0;
		double pad_level = 0, route_cost = -1;
		double pad_low = 0, pad_high = 0;
		int mask = 0, plots = 0, frontage = 0, farm_m2 = 0, pad_m2 = 0;
		int component = -1, parent = -1;
		FarmClimate climate = FarmClimate::Warm;
		bool refined = false;
	};
	struct Link {
		int a, b;
		double length, grade, cost;
	};
	Vec3 origin;
	std::vector<Patch> patches;
	std::vector<Link> links;
	int samples = 0, refined = 0, components = 0, anchor = -1;
	int plots = 0, frontage = 0, farm_m2 = 0, pad_m2 = 0; // Reachable only.
};

// S8b.9a planning cells refer to the source survey by index. No terrain edits.
struct SettlementAllocation {
	enum Use { Vacant, Plaza, Corridor, Housing, Farm, Factory, Power };
	struct Cell {
		Use use = Vacant;
		int district = -1, homes = 0;
		int access = -1; // Next cell towards the plaza, along a surveyed edge.
	};
	struct District {
		int centre, homes = 0, frontage = 0;
	};
	std::vector<Cell> cells;
	std::vector<District> districts;
	int homes = 0, missing_homes = 0;
	double span = 0; // Residential extent, including the plaza and residential roads only.
	bool fits = false; // Complete housing within category bounds, not a construction guarantee.
	int farm_m2 = 0, factory_m2 = 0, power_m2 = 0;
	int missing_farm_m2 = 0, missing_factory_m2 = 0, missing_power_m2 = 0;
	FarmClimate coldest_farm = FarmClimate::Warm;
};

SettlementAllocation allocate_neighbourhoods(const SettlementCapacity &map,
		const SettlementRequest &request, const SettlementDemand &demand);

void retry_services(const SettlementCapacity &map, const SettlementRequest &request,
		const SettlementDemand &demand, SettlementAllocation &plan, bool relocate);

struct SettlementLayout {
	// Only terrain-first comparisons have cells. Frontages and links remain
	// the exact fitted geometry; district IDs are logical, not patch indices.
	struct Cell {
		int index, use, district;
	};
	Vec3 origin;
	int width = 0;
	double plaza_height = 0;
	std::vector<Cell> cells;
	std::vector<int> centres;
	SettlementDemand demand;
	struct Facility {
		TerrainStamp site;
		SettlementRoad access;
		double elevation;
	};
	std::vector<Facility> facilities;
	// Terrain-first compounds: one road tree per gate. IDs refer to survey
	// cells, not array positions. Support is in local right/front metres.
	struct Pad {
		enum Kind { Workshop, HighBay, Dispatch, Tanks, Gantry, Utility, Array, Glass, Polar, Nuclear, WindHeat, SolarHeat, Count };
		int cell, lane, gate, kind;
		double height, half_width, half_depth;
	};
	std::vector<Pad> pads;
	std::vector<SettlementRoad> service;
	int unused_pads = 0;
	// Detached sites use exact local frames. A trail is a paint mask, not
	// an extra residential street or a reason to reject the settlement.
	struct Landmark {
		enum Kind { Hall, Glasshouse, PolarHall, Mill, Original };
		int kind = Hall, variant = 0, units = 0;
		uint32_t seed = 0;
		Vec3 centre;
		double turn = 0, level = 0, half_x = 0, half_y = 0, blend = 0, edit = 0;
		std::vector<Vec3> trail;
	};
	std::vector<Landmark> landmarks;
	int buffered = 0;
	bool clear_site(int index, int use, const SettlementAllocation &plan) const;
	// One level of 3 bays, 4 rows and 2 benches per row, in both kits.
	static constexpr double bed_area = 3 * 4 * 2 * 1.29 * 8.5;
	static constexpr int farm_trials = 16;
	double planted_m2 = 0, initial_m2 = 0;
	int farm_passes = 0;
	SettlementWeights::Category category = SettlementWeights::Count; // Count means no complete fit.
	int homes = 0, moved_satellites = 0;
	double centre_shift = 0.0, span = 0.0;
	std::vector<ResidentialCluster> clusters;
	std::vector<SettlementRoad> links;
	struct Diagnostics {
		int patches = 0, clearance = 0, wet = 0, slope = 0, rough = 0, footprint = 0, foundation = 0;
		int street_failures = 0, link_failures = 0, route_trials = 0;
		int surface_failures = 0;
		int industry_requested = 0, industry_space = 0, industry_ground = 0, industry_route = 0;
	} attempts;
};

// Optional radial foundation. Axes are metres along X, north and Z before the eastward turn.
// Facets are plane cuts, in body coordinates. Radius is still the datum for heights and gravity.
struct BodyShape {
	struct Face {
		Vec3 normal;
		double distance, blend; // Metres from the centre, rounding width in metres.
	};
	Vec3 axes;
	double longitude = 0.0, distortion = 0.0; // Radians, metres.
	uint32_t seed = 1;
	std::vector<Face> faces;
	bool enabled() const { return axes.x > 0.0 && axes.y > 0.0 && axes.z > 0.0; }
	double radial(const Vec3 &unit) const;
};

// Temporary street geometry, separate from the playable catalogue. Each
// grading patch has one source cell; district identity stays in the allocation.
struct StreetPlan {
	SettlementLayout layout;
	std::vector<int> frontages, gates, failed;
	int through_lanes = 0;
	double peak_grade = 0.0;
	bool connected = false, surface_valid = false, complete = false;
};

// S8b.9c inspection result. Only an accepted result can be handed to integration.
struct SettlementResolution {
	struct Decision {
		const char *stage;
		int requested, fitted, districts, width, unmet_m2;
		bool valid;
		std::vector<int> affected;
	};
	static constexpr int max_trials = 40;
	SettlementCapacity map;
	SettlementAllocation plan;
	StreetPlan streets;
	SettlementRequest request{};
	std::vector<Decision> decisions;
	int surveys = 0;
	double shift = 0;
	bool accepted = false;
};

class Terrain {
public:
	struct SettlementSurface;
	double radius = 200000.0;
	double snow_height = 100000.0;
	BodyShape shape;
	std::vector<TerrainLayer> layers;
	std::vector<TerrainScatter> scatters;
	std::vector<TerrainPath> paths;
	std::vector<TerrainStamp> stamps; // In this order.
	struct Reserve {
		Vec3 direction;
		double radius;
	};
	std::vector<Reserve> rock_reserves; // Clear space around routes, not a change of relief.
	std::vector<TerrainStamp> dug; // After them: craters that came into being during the game.

	// Call once after filling in the lists. From then on, all functions may be used by many
	// threads at the same time.
	struct SettlementAttempt {
		enum Outcome { Mask, Ground, Slope, Occupied, Placed };
		SettlementWeights::Category category;
		double latitude;
		Outcome outcome = Mask;
		bool industry = false;
		int facilities = 0;
	};
	// Optional trace for the offline settlement profiler. Not retained by the terrain.
	void finish(std::vector<SettlementAttempt> *trace = nullptr, std::vector<TerrainStamp> *cluster_candidates = nullptr);

	// The same terrain with other craters. Much quicker than finish().
	std::shared_ptr<const Terrain> with_dug(std::vector<TerrainStamp> craters) const;
	// A separate immutable terrain for a batch of connected, fitted proposals.
	std::shared_ptr<const Terrain> with_settlements(const std::vector<SettlementLayout> &layouts) const;
	FarmClimate parcel_climate(Vec3 centre, double turn, double width, double length) const;
	std::vector<SettlementDemand> plan_demands(const std::vector<TerrainStamp> &sites) const;
	bool prepare_terraces(ResidentialCluster &cluster) const;
	bool check_surface(const SettlementLayout &layout, const SettlementSearch &settings, const char **failure = nullptr) const;
	// S8b.12: run only on complete, reloaded catalogues. Check against the
	// natural exclusions and the installed surface, not the proposal alone.
	struct Audit {
		int protected_hits = 0, climate = 0, buffers = 0, service = 0, factory = 0, power = 0;
		bool approaches = false, area = false, isolated_ok = false;
		const char *failure = "";
	};
	Audit audit_layout(const Terrain &installed, const TerrainStamp &site, const SettlementLayout &layout) const;
	// How black the ground is here, 0 to 1.
	struct Region;
	double soot(const Region &region, const Vec3 &direction) const;
	// What people have made of the ground: trodden paths, and fields; each 0 to 1. The tone of a field is 0 for ripe
	// grain, 0.5 for green, 1 for ploughed earth.
	struct Used {
		double path = 0.0, field = 0.0, tone = 0.0;
		double row_phase = 0.0; // Continuous, in cycles across the local field.
		bool outdoor = false;
		double garden = 0.0; // Green ground between the houses, also on a beach.
	};
	Used used(const Region &region, const Vec3 &direction) const;
	// How much of the ground is dark lava, 0 to 1: around the top of a volcano, and in long tongues down its sides.
	double lava(const Region &region, const Vec3 &direction) const;

	// What matters in one part of space.
	struct Region {
		struct Placed {
			TerrainStamp stamp;
			double base; // Height of the layers below it.
			double reach;
			Vec3 east, north; // Turned.
			std::shared_ptr<const Cave> cave;
			std::shared_ptr<const RockFormation> rock;
			double rock_distance(const Vec3 &point, double radius) const;
			double rock_blend() const;
			Vec3 local(const Vec3 &point, double radius) const {
				const Vec3 offset = point - stamp.direction * (radius + base);
				return { offset.dot(east), offset.dot(stamp.direction), offset.dot(north) };
			}
			std::shared_ptr<const Village> village; // Only of a village.
			std::shared_ptr<const Works> works; // Only of works.
		};
		std::vector<Placed> placed;
		std::vector<size_t> segments;
		std::vector<size_t> neighbourhoods, corridors, districts, landmarks;
		double detail = 0.0; // Forms smaller than twice this are left out.
	};
	struct Underground {
		double rock = 0.0, darkness = 0.0;
	};
	Underground underground(const Region &region, const Vec3 &point) const;
	Region collect(const Vec3 &center, double reach, double detail) const;

	// About the distance to the ground, m. Below 0 in the rock.
	double value(const Region &region, const Vec3 &p) const;
	// The same with everything, for single questions.
	double value(const Vec3 &p) const { return value(collect(p, 0.0, 0.0), p); }

	// Highest ground in a direction, relative to the radius.
	double ground(const Vec3 &direction) const;
	// First ground along a line of sight; below 0 if there is none.
	double ray(const Vec3 &from, const Vec3 &direction, double longest) const;

	// The ground is always between these heights.
	double lowest() const { return low; }
	double highest() const { return high; }
	// True if something with overhangs lies in this sphere.
	bool has_overhangs(const Vec3 &center, double reach) const;
	// True if a wall steeper than usual may lie above or below this sphere.
	bool has_cliffs(const Vec3 &center, double reach) const;

	// Nothing grows or lies here. `is_small`: grass and pebbles, which may be between the houses of a village.
	bool is_kept_free(const Vec3 &direction, bool is_small = false) const;
	double debris_at(const Vec3 &direction) const;
	bool near_debris(const Vec3 &on_sphere, double reach) const;
	bool same_rocks(const Terrain &other) const;
	// Landmarks that a rule has placed.
	std::vector<TerrainStamp> listed() const;
	// All villages, also those placed by hand.
	std::vector<Region::Placed> villages() const;
	// All factories and power plants.
	std::vector<Region::Placed> works() const;

	// Base shape and noise layers, without paths or stamps.
	double layers_height(const Vec3 &direction, double detail) const;
	// Uses the natural layers only, even after finish(). No dependence on stamp order or LOD.
	std::optional<SettlementPlane> survey_settlement(const Vec3 &direction, double patch_radius, double water_level = 0.0) const;
	std::optional<ResidentialCluster> plan_cluster(const Vec3 &direction, double residential_radius, int homes,
			bool central, uint32_t seed, std::optional<double> turn = std::nullopt) const;
	// All-or-nothing: a failed fit leaves the original layout unchanged for the next attempt.
	bool fit_plots(ResidentialCluster &cluster, const PlotLimits &limits = {}) const;
	double cluster_height(const ResidentialCluster &cluster, const Village::Point &point) const;
	// Fit every local street and attach the candidate to an already connected network.
	// On failure only the diagnostic counters change.
	bool connect_cluster(SettlementLayout &layout, ResidentialCluster candidate, const TerrainStamp &site,
			const SettlementSearch &settings, const std::vector<SettlementLayout> &reserved = {}) const;
	// Optional inspection or future planner input. Exclude the inspected layout
	// when replaying neighbours from the bundled catalogue.
	SettlementCapacity survey_capacity(const TerrainStamp &site, const SettlementSearch &settings = {},
			const std::vector<SettlementLayout> &reserved = {}, const SettlementLayout *exclude = nullptr, bool expand = false) const;
	SettlementResolution resolve_settlement(const TerrainStamp &site, const SettlementDemand &demand,
			const SettlementSearch &settings = {}, const std::vector<SettlementLayout> &reserved = {},
			const SettlementLayout *exclude = nullptr) const;
	void plan_landmarks(std::vector<SettlementLayout> &layouts, const std::vector<TerrainStamp> &sites,
			const SettlementSearch &settings = {}) const;
	double cultivated_area(const SettlementLayout &layout) const;
	bool add_farm_roads(SettlementLayout &layout, const SettlementCapacity &map, const SettlementAllocation &before,
			const SettlementAllocation &after, const SettlementSearch &settings, int &failed) const;
	void balance_farm(SettlementLayout &layout, const SettlementCapacity &map, SettlementAllocation plan,
			uint32_t seed, const SettlementSearch &settings = {}) const;
	void fit_compounds(SettlementLayout &layout, const SettlementCapacity &map,
			const SettlementAllocation &plan, uint32_t seed, const SettlementSearch &settings = {}) const;
	// S8b.11 experiment only: no category fallback, anchor move or count trim.
	StreetPlan trial_town(const SettlementCapacity &map, uint32_t seed, int homes, int districts,
			int span, const SettlementSearch &settings = {}) const;
	StreetPlan grow_streets(const SettlementCapacity &map, const SettlementAllocation &plan,
			uint32_t seed, const SettlementSearch &settings = {}, const std::vector<int> &repairs = {}) const;
	bool fit_streets(ResidentialCluster &cluster, const SettlementSearch &settings, SettlementLayout::Diagnostics &stats) const;
	// Plan against this finished terrain and all earlier reservations in the batch.
	SettlementLayout plan_settlement(const TerrainStamp &site, const SettlementSearch &settings = {},
			const std::vector<SettlementLayout> &reserved = {}, const SettlementDemand *demand = nullptr) const;
	void plan_industry(const TerrainStamp &site, SettlementLayout &layout, const SettlementSearch &settings,
			const std::vector<SettlementLayout> &reserved) const;

private:
	struct SurveySample {
		Vec3 up;
		double height = 0;
		bool ready = false;
	};
	struct SurveyScratch {
		Vec3 origin;
		std::vector<SurveySample> samples;
	};
	SettlementCapacity survey_at(const TerrainStamp &site, const SettlementSearch &settings,
			const std::vector<SettlementLayout> &reserved, const SettlementLayout *exclude, bool expand, SurveyScratch &scratch) const;
	double trace_ray(const Vec3 &from, const Vec3 &direction, double longest, const Region *column) const;
	std::shared_ptr<const SettlementSurface> settlements;
	struct LocalIndex;
	std::shared_ptr<const LocalIndex> local_index;
	const std::vector<size_t> *local_stamps(Vec3 position, double reach) const;
	void collect_settlements(Region &region, Vec3 position, double reach) const;
	double settlement_height(const Region &region, Vec3 direction, double ground) const;
	void settlement_use(const Region &region, Vec3 direction, Used &use) const;
	bool settlement_overlap(Vec3 direction, double reach, bool small = false) const;
	struct Segment {
		TerrainPath::Point a, b;
		Vec3 middle, tangent;
		double reach, roughness;
		uint32_t seed;
		TerrainPath::Profile profile;
		bool near(const Vec3 &surface, double extra) const;
		double distance(const Vec3 &surface, double radius, double &along) const;
	};
	std::vector<Segment> segments;
	bool near_path(const Vec3 &surface, double extra) const;
	double path_cut(const Region &region, const Vec3 &surface) const;
	Region::Placed prepare(const TerrainStamp &stamp) const;
	Region::Placed prepare_rock(const TerrainStamp &stamp) const;
	bool fit_cave(TerrainStamp &stamp, Region::Placed &placed) const;
	void add_dug();
	void list(const TerrainScatter &rule, uint32_t number, std::vector<SettlementAttempt> *trace, std::vector<TerrainStamp> *cluster_candidates);
	int add_works(const TerrainStamp &village, double lowest);
	bool is_level(const Vec3 &direction, double size, double steepest, double lowest) const;

	std::vector<Region::Placed> prepared; // Those of the rules, then `stamps`, then `dug`.
	size_t listed_count = 0;
	size_t fixed_count() const { return listed_count + stamps.size(); }
	double low = 0.0, high = 0.0;
	double low_before = 0.0, high_before = 0.0; // Without the craters of the game.
};

} // namespace ign
