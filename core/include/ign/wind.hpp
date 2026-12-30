// Air forces from the visible shape: what the wind sees from one side it presses on, and what lies
// on the far side it pulls at. Parts behind other parts are hidden by themselves.
#pragma once

#include <memory>
#include <vector>

#include "ign/math.hpp"

namespace ign {

struct WindForce {
	Vec3 force; // Per dynamic pressure: m^2.
	Vec3 torque; // Around the origin of the shape: m^3.
};

// One direction. `corners` holds three points per triangle; `flow` is where the air moves to.
WindForce look_with_the_wind(const std::vector<Vec3> &corners, const Vec3 &flow, int cells = 48);

// Optional attribution, in current vessel part order. A part can contribute no triangles.
struct WindOwners {
	int parts = 0;
	std::vector<int> triangle; // One part index per consecutive triple of corners.
	int thermal_only = 0; // Trailing triangles with analytical drag: exposure and shielding only.
};

// The same for all directions, calculated once per shape.
class WindTable {
public:
	WindTable() = default;
	explicit WindTable(const std::vector<Vec3> &corners, int directions = 220, int cells = 40, const WindOwners &owners = {});
	// Samples the same shape from both sides of the YZ plane. Cancels sampling bias
	// on long, mirrored wings without assuming that the vessel itself is symmetric.
	static WindTable paired(const std::vector<Vec3> &corners, int directions = 220, int cells = 40, const WindOwners &owners = {});

	WindForce at(const Vec3 &flow) const; // `flow` must have the length 1.
	// Projected frontmost area in m² per part, not a pressure or a surface area.
	// Empty if no valid ownership; a zero flow returns zero for every part.
	std::vector<double> exposed_areas(const Vec3 &flow) const;
	void forget_exposure() { areas.reset(); }
	bool empty() const { return flows.empty(); }

private:
	// One row per direction. Shared by the many vessel copies used for predictions.
	std::shared_ptr<const std::vector<double>> areas;
	WindTable(const std::vector<Vec3> &corners, int directions, int cells, const WindOwners &owners, bool mirror);
	std::vector<Vec3> flows;
	std::vector<WindForce> forces;
	double sharp = 0.0;
};

// Drag grows near the speed of sound. Factor for the values above.
double mach_factor(double mach);

} // namespace ign
