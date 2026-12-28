#pragma once

#include <cstdint>
#include <vector>

#include "ign/math.hpp"

namespace ign {

// One immutable plan per entrance. Metres along the inward axis, up, and across.
struct Cave {
	struct Passage {
		Vec3 start, way; // In plan view; a zero length passage is a chamber.
		double inverse_length_squared;
		double radius;
		Vec3 middle;
		double bound;
	};
	std::vector<Passage> passages;
	double run, drop, roughness;
	uint32_t seed;

	double floor(double x) const;
	// Negative inside. Only the narrow band around the void is needed for carving.
	double distance(const Vec3 &point) const;
	bool intersects(const Vec3 &center, double radius) const;
};

Cave plan_cave(double size, double depth, double roughness, uint32_t seed);

} // namespace ign
