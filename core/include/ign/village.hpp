// Plan of a village: streets, houses, small things and fields. The same number always gives the same plan. The ground
// (paths, fields, free places) and the drawing of the houses both use it.
#pragma once

#include <cstdint>
#include <vector>

namespace ign {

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

} // namespace ign
