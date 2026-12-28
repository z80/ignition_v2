// Air forces from the visible shape: what the wind sees from one side it presses on, and what lies
// on the far side it pulls at. Parts behind other parts are hidden by themselves.
#pragma once

#include <vector>

#include "ign/math.hpp"

namespace ign {

struct WindForce {
	Vec3 force; // Per dynamic pressure: m^2.
	Vec3 torque; // Around the origin of the shape: m^3.
};

// One direction. `corners` holds three points per triangle; `flow` is where the air moves to.
WindForce look_with_the_wind(const std::vector<Vec3> &corners, const Vec3 &flow, int cells = 48);

// The same for all directions, calculated once per shape.
class WindTable {
public:
	WindTable() = default;
	explicit WindTable(const std::vector<Vec3> &corners, int directions = 220, int cells = 40);
	// Samples the same shape from both sides of the YZ plane. Cancels sampling bias
	// on long, mirrored wings without assuming that the vessel itself is symmetric.
	static WindTable paired(const std::vector<Vec3> &corners, int directions = 220, int cells = 40);

	WindForce at(const Vec3 &flow) const; // `flow` must have the length 1.
	bool empty() const { return flows.empty(); }

private:
	std::vector<Vec3> flows;
	std::vector<WindForce> forces;
	double sharp = 0.0;
};

// Drag grows near the speed of sound. Factor for the values above.
double mach_factor(double mach);

} // namespace ign
