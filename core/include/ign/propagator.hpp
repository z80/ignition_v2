// Flight of a vessel: an exact Kepler orbit plus RK4 for everything else (Encke's method).
#pragma once

#include <functional>

#include "ign/system.hpp"

namespace ign {

struct Flight {
	int reference = 0; // Index of the body to which the motion refers.
	double time = 0.0; // s
	Motion motion; // Relative to the centre of the reference, fixed axes.
};

// Additional acceleration, for example from engines or air. Receives the current flight state.
using Push = std::function<Vec3(const Flight &)>;

struct PropagatorOptions {
	// Step length as a part of the shortest time scale: sqrt(r^3 / mu) or distance / speed.
	// 0.3 is about 20 steps per orbit.
	double step = 0.3;
	double shortest_step = 1e-3; // s
	bool change_reference = true;
};

// One step of given length. Used directly while the player steers.
Flight fly_step(const System &system, const Flight &start, double dt, const Push &push = {});

// Flies until `end_time`, which must not lie before `start.time`. Chooses steps and reference.
// Stops at the moment of contact with the ground of a body, to a microsecond, and returns the
// flight relative to that body. Then `hit` is its index, otherwise -1.
Flight fly(const System &system, const Flight &start, double end_time, const Push &push = {},
		const PropagatorOptions &options = {}, int *hit = nullptr);

// The same flight seen from another body. Nothing changes physically.
Flight seen_from(const System &system, const Flight &flight, int reference);

} // namespace ign
