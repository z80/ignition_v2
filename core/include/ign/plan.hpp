// Planned pushes, the path after them, and ready-made plans: to a moon, back home, make an orbit round.
#pragma once

#include <vector>

#include "ign/propagator.hpp"

namespace ign {

// A push of the engines, thought of as sudden.
struct Burn {
	double time = 0.0; // s
	// Change of speed, m/s: x forward along the path, y sideways (to the left of a path that runs
	// eastwards, seen from above: along the orbit normal), z outwards, away from the body.
	Vec3 change;
};

// The same change in the fixed axes, for a flight at the moment of the burn.
Vec3 burn_direction(const Flight &flight, const Vec3 &change);
// The other way round.
Vec3 to_burn(const Flight &flight, const Vec3 &fixed);

// The flight after a burn; flies to its time first.
Flight apply(const System &system, const Flight &flight, const Burn &burn);

struct PathPoint {
	double time;
	Vec3 r; // Relative to the reference of its leg.
};

// Part of a path that belongs to one body.
struct Leg {
	int reference = 0;
	std::vector<PathPoint> points;
	int hit = -1; // Body on whose ground it ends.
	std::vector<Flight> lowest, highest; // Where it comes closest and farthest.
	std::vector<int> burns; // Numbers of the burns in this leg.
};

struct Prediction {
	std::vector<Leg> legs;
	std::vector<Flight> at_burns; // Just before each burn.
};

// Calculated with the same steps as the real flight, so it is what will happen. After the last burn
// it ends when the path closes, at the ground, or after `most_legs` changes of the reference.
Prediction predict(const System &system, const Flight &start, const std::vector<Burn> &burns, int most_legs = 4);

struct Plan {
	bool found = false;
	Burn burn;
};

// Makes the orbit round at its next highest or lowest point.
Plan plan_round(const System &system, const Flight &flight, bool at_highest);
// Cheap way from an orbit to a moon of the same body. `lowest`: wanted closest distance from the
// centre of the moon. Looks through the next `horizon` seconds.
Plan plan_to_moon(const System &system, const Flight &flight, int moon, double lowest, double horizon);
// From an orbit around a moon back to its planet, so that the path comes down to `lowest`.
Plan plan_home(const System &system, const Flight &flight, double lowest);
// Small push at `time` after which the path comes to `lowest` near `target`: the present reference, or
// a body that the path will reach.
Plan plan_correction(const System &system, const Flight &flight, int target, double lowest, double time);

// Speeds for a flight from one place to another in a given time (Lambert's problem). The path turns
// in the same sense as `normal`. False if there is no solution.
bool lambert(const Vec3 &from, const Vec3 &to, double duration, double mu, const Vec3 &normal, Vec3 &v_from, Vec3 &v_to);

} // namespace ign
