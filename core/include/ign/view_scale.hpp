// Drawing distance for the space layer: linear nearby, logarithmic far away.
// Position and size are multiplied by the same factor, so everything keeps its size on screen.
#pragma once

#include <algorithm>
#include <cmath>

namespace ign {

struct ViewScale {
	double linear_until = 5e9; // m
	double length = 5e8; // m

	double drawn(double distance) const {
		return distance <= linear_until ? distance : linear_until + length * std::log1p((distance - linear_until) / length);
	}
	double real(double drawn_distance) const {
		return drawn_distance <= linear_until ? drawn_distance : linear_until + length * std::expm1((drawn_distance - linear_until) / length);
	}
	// Use the distance of the *planet* for a planet and all its moons. One factor per planetary
	// system keeps everything inside it in the right order.
	double factor(double distance) const { return distance > 0.0 ? drawn(distance) / distance : 1.0; }
};

} // namespace ign
