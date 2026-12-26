// Atmosphere of a planet: what it does to sunlight.
//
// Follows S. Hillaire, "A Scalable and Production Ready Sky and Atmosphere Rendering Technique",
// 2020. The tables are calculated here, once per atmosphere; the graphics card then only follows
// the line of sight of each pixel through them.
#pragma once

#include <vector>

#include "ign/math.hpp"

namespace ign {

struct Air {
	double radius = 6.371e6; // Ground, m.
	double thickness = 1.0e5; // Height where the air ends, m.
	// Gas: scatters blue most. Per metre, at sea level, for red, green and blue.
	Vec3 gas = Vec3(5.802e-6, 13.558e-6, 33.1e-6);
	double gas_height = 8000.0; // Height over which the density falls to 37 %, m.
	// Haze and dust: scatter all colours, mostly forwards.
	Vec3 haze = Vec3(3.996e-6, 3.996e-6, 3.996e-6);
	Vec3 haze_absorption = Vec3(4.4e-6, 4.4e-6, 4.4e-6);
	double haze_height = 1200.0;
	double haze_forward = 0.8; // 0: same in all directions, below 1: strongly forwards.
	// A layer that only absorbs, like ozone. Keeps the evening sky blue above the sunset.
	Vec3 layer = Vec3(0.650e-6, 1.881e-6, 0.085e-6);
	double layer_height = 25000.0;
	double layer_width = 15000.0;
	// Small planets have pale sunsets, because the light crosses less air. Values above 1
	// strengthen the colours while the sun is low. 1 is physically correct.
	double sunset = 1.0;

	struct Medium {
		Vec3 gas, haze, extinction; // Scattering of both, and total loss, per metre.
	};
	Medium at(double height) const;

	// Part of the light that arrives over a path that starts at `height` and ends where the air
	// ends. `up` is the cosine between the path and the vertical. The ground is not considered.
	Vec3 transmittance(double height, double up, int steps = 64) const;
	// Cosine of the direction to the horizon.
	double horizon(double height) const;
};

// Tables with values for red, green and blue. Rows run from the ground to the end of the air.
struct AirTable {
	int width = 0, height = 0;
	std::vector<Vec3> data;

	Vec3 sample(double x, double y) const; // 0 to 1, linear.
};

struct AirTables {
	// Sunlight that arrives, without the shadow of the planet. See sunlight_x() for the columns.
	AirTable sunlight;
	// Light that was scattered more than once, for sunlight of strength 1.
	AirTable scattered;
	// Light from the whole sky on flat ground at sea level, for sunlight of strength 1.
	// One row; the columns are the cosine of the sun's height from -1 to 1.
	AirTable skylight;
};

AirTables calculate(const Air &air);

// Column of the table `sunlight` for a direction. Most columns lie close to the horizon.
double sunlight_x(const Air &air, double height, double up);
Vec3 sunlight(const Air &air, const AirTables &tables, double height, double up);

struct SkyLight {
	Vec3 light; // Light added along the way, for sunlight of strength 1.
	Vec3 transmittance; // Part of the light from behind that arrives.
};
// Reference for tests and for things that need the colour of the sky outside the graphics card.
// `eye` is relative to the centre of the planet; `length` limits the way, m.
SkyLight look(const Air &air, const AirTables &tables, const Vec3 &eye, const Vec3 &direction, const Vec3 &to_sun, double length = 1e30, int steps = 32);

} // namespace ign
