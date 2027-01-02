// Planned pushes, the path after them, and ready-made plans: to a moon, back home, make an orbit round.
#pragma once

#include <functional>
#include <vector>

#include "ign/propagator.hpp"

namespace ign {

// A push of the engines, thought of as sudden.
struct Burn {
	double time = 0.0; // s
	// Change of speed, m/s: x forward along the path, y sideways (to the left of a path that runs
	// eastwards, seen from above: along the orbit normal), z outwards, away from the body.
	Vec3 change;
	// How long the engines need for it, s. Half of it lies before `time`. All the while the nose points
	// where it should at `time`. 0: sudden.
	double lasts = 0.0;
};

// Seconds that the engines need for a change of speed, m/s. Without it burns are sudden.
using Pace = std::function<double(double)>;

// The same change in the fixed axes, for a flight at the moment of the burn.
Vec3 burn_direction(const Flight &flight, const Vec3 &change);
// The other way round.
Vec3 to_burn(const Flight &flight, const Vec3 &fixed);

// The flight after a burn, at its end; flies to its beginning first.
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
	std::vector<Burn> before; // Weak engines push several times at the same place of the orbit, and `burn` comes last.
};

// Makes the orbit round at its next highest or lowest point.
Plan plan_round(const System &system, const Flight &flight, bool at_highest);
// Cheap way from an orbit to a moon of the same body. `lowest`: wanted closest distance from the
// centre of the moon. Looks through the next `horizon` seconds.
Plan plan_to_moon(const System &system, const Flight &flight, int moon, double lowest, double horizon, const Pace &pace = {});
// After the first of these pushes: the same plan, with the last one made exact again.
Plan plan_again(const System &system, const Flight &flight, const std::vector<Burn> &burns, int target, double lowest, const Pace &pace, double arrives = 0.0);
// From an orbit around a moon back to its planet, so that the path comes down to `lowest`.
Plan plan_home(const System &system, const Flight &flight, double lowest, const Pace &pace = {});

// --- To another planet

// A flight from one planet to another, seen from far away: only the star pulls between them.
struct Transfer {
	bool found = false;
	double departs = 0.0, arrives = 0.0; // s
	double leave = 0.0, stay = 0.0; // Changes of speed at both ends, m/s.
	Vec3 out, in; // Speed relative to the planets, far away from them.
};
// `low_from`, `low_to`: radius of a round orbit at each end. `low_to` 0: straight into the air.
// `normal`: of the orbit from which it leaves; without it, the plane is as it should be.
Transfer transfer_at(const System &system, int from, int to, double departs, double arrives, double low_from, double low_to, const Vec3 &normal = {});
// From an already escaping ship in the common stellar frame, not the launch planet.
Transfer intercept_at(const System &system, const Flight &flight, int target, double departs, double arrives, double low_to);
Plan plan_intercept(const System &system, const Flight &flight, int target, double lowest, double departs, double arrives, const Pace &pace);
double usual_transfer(const System &system, int from, int to); // Duration of the cheapest way, s.
// How often good moments come back, s.
double transfer_rhythm(const System &system, int from, int to);
// The best one that departs between `first` and `last`. Waiting costs a little.
Transfer best_transfer(const System &system, int from, int to, double first, double last, double low_from, double low_to, const Vec3 &normal = {});
// From an orbit around a planet to another planet: leaves near `transfer.departs`.
Plan plan_transfer(const System &system, const Flight &flight, int target, double lowest, const Transfer &transfer, const Pace &pace = {});

// Small push at `time` after which the path comes to `lowest` near `target`: the present reference, or
// a body that the path will reach. `arrives`: when it should be at another planet.
Plan plan_correction(const System &system, const Flight &flight, int target, double lowest, double time, double arrives = 0.0);

// Two burns to another vessel around the same body: one to leave, one to have the same speed when it
// arrives. Looks for the cheapest way that begins within `horizon` seconds, but does not wait long for
// little. Arrives `behind` metres behind the other one. Never comes below the radius `lowest`.
struct Meeting {
	bool found = false;
	std::vector<Burn> burns;
	double arrives = 0.0; // s
	double speed_change = 0.0; // m/s
};
Meeting plan_meeting(const System &system, const Flight &flight, const Flight &other, double first, double horizon, double behind, double lowest);
// The same with a fixed time of arrival: corrects a flight that is already on its way.
Meeting correct_meeting(const System &system, const Flight &flight, const Flight &other, double time, double arrives, double behind, double lowest = 0.0);

// Where two vessels come closest within `horizon` seconds, if the first one makes these burns.
struct Closest {
	bool found = false;
	double time = 0.0, distance = 0.0, speed = 0.0; // s, m, m/s
	Vec3 place, other; // Relative to the reference of the first one.
};
Closest find_closest(const System &system, const Flight &flight, const std::vector<Burn> &burns, const Flight &other, double horizon);

// Speeds for a flight from one place to another in a given time (Lambert's problem). The path turns
// in the same sense as `normal`. False if there is no solution.
// `turns`: whole revolutions in between; then there are two ways, a higher and a lower one.
bool lambert(const Vec3 &from, const Vec3 &to, double duration, double mu, const Vec3 &normal, Vec3 &v_from, Vec3 &v_to, int turns = 0, bool higher = false);

} // namespace ign
