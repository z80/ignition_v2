// Plan of a village: streets, houses, small things and fields. The same number always gives the same plan. The ground
// (paths, fields, free places) and the drawing of the houses both use it.
#pragma once

#include <array>
#include <cstdint>
#include <optional>
#include <vector>

namespace ign {

// Relative frequencies for procedural settlements, independent of their placement budget.
struct SettlementWeights {
	enum Category { Hamlet, SmallVillage, StandardVillage, LargeVillage, SmallTown, Count };
	struct Range {
		int min_homes, max_homes, min_clusters, max_clusters, min_span, max_span;
	};
	static constexpr Range ranges[Count] = {
		{ 5, 10, 1, 1, 80, 140 }, { 11, 24, 1, 1, 140, 220 }, { 25, 44, 1, 2, 220, 350 },
		{ 45, 74, 2, 4, 350, 600 }, { 75, 150, 4, 7, 600, 1000 },
	};
	using Values = std::array<double, Count>;
	static constexpr Values defaults = { 8.0, 7.0, 6.0, 5.0, 4.0 };
	static constexpr std::array<const char *, Count> names = { "hamlet", "small_village", "standard_village", "large_village", "small_town" };
	Values weights = defaults;
	// No distribution if all categories are disabled or any weight is invalid.
	std::optional<Values> probabilities() const;
};

// Intent before fitting to terrain. Count residences only, and include the centre in clusters.
struct SettlementRequest {
	SettlementWeights::Category category;
	int homes, clusters, span_m;
	bool fixed = false; // Authored centre and category: neither may change during terrain fitting.
	bool industry_selected = false; // Procedural development draw, not a guarantee that works fit.
};

SettlementRequest request_settlement(uint32_t site_seed, const SettlementWeights::Values &probabilities);
SettlementRequest fixed_settlement(uint32_t site_seed, SettlementWeights::Category category);

// All places in m from the middle: x along the main street, y to its left.
struct Village {
	struct Point {
		double x = 0.0, y = 0.0;
	};
	struct Way {
		std::vector<Point> points;
		double half_width = 1.5;
	};
	struct House {
		enum Kind { Cottage, Long, Tall, Corner, Barn, Shop, Mill };
		Point at;
		double turn = 0.0; // Radians from x to y. The door looks to -y of the house.
		int kind = Cottage;
		double half_x = 4.0, half_y = 3.0; // Footprint.
		uint32_t seed = 0;
		void set_kind(int type);
		Point entrance() const; // In plan coordinates, including offset and recessed doors.
		// The outer stone tread projects 1.37 m; leave room for mesh interpolation.
		static constexpr double landing_depth = 2.0;
		double landing_half_width() const { return kind == Barn ? 2.3 : 1.5; }
		double foundation_depth() const { return kind == Mill ? 1.2 : 1.3; }
	};
	struct Thing {
		enum Kind { Lamp, Bench, Well, Sign, Tree, Fence, Bale, Cart, Bush };
		Point at;
		double turn = 0.0;
		int kind = Lamp;
		uint32_t seed = 0;
	};
	struct Field {
		Point at;
		double turn = 0.0, half_x = 40.0, half_y = 25.0;
		double tone = 0.0; // 0: ripe grain, 0.5: green, 1: ploughed earth.
	};

	double size = 200.0; // Fields end here.
	double built = 120.0; // Houses end here.
	double square = 8.5; // Radius of the place in the middle.
	std::vector<Way> ways; // The first one is the main street.
	std::vector<House> houses;
	std::vector<Thing> things;
	std::vector<Field> fields;

	double distance_to_way(const Point &p) const; // To the edge of the nearest one, or of the square; below 0 on it.
	double distance_to_house(const Point &p) const; // To the nearest wall; below 0 inside.
	// How far inside a field, m; below 0 outside. `tone`: of that field.
	double inside_field(const Point &p, double &tone) const;
};

Village plan_village(double size, uint32_t seed);

// One local neighbourhood in street coordinates. Streets precede the individual door paths.
// The returned plan includes any shop in addition to the exact requested home count.
std::optional<Village> plan_neighbourhood(int homes, double residential_radius, bool central, uint32_t seed);

// Industry beside a village. As above: x points to the entrance, where the road arrives.
struct Works {
	enum Kind { Factory, Solar, Nuclear, Wind };
	struct Area {
		Village::Point at;
		double half_x, half_y;
	};
	int kind = Factory;
	double size = 120.0;
	std::vector<Area> slabs; // Concrete: nothing grows there.
	std::vector<Village::Point> masts; // Of wind turbines.
	bool is_levelled() const { return kind != Wind; }
	bool is_free(const Village::Point &p, bool is_small) const; // Nothing grows here.
	static double size_of(int kind); // Radius, m.
};

Works plan_works(int kind, double size, uint32_t seed);

} // namespace ign
