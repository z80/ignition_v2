#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

#include "ign/math.hpp"

namespace ign {

// Dimensions in metres; slope in degrees. Independent of location and seed.
struct CaveSettings {
	double complexity = 0.5;
	double passage_width = 5.0;
	double passage_height = 4.0;
	int chamber_count = 3;
	double chamber_size = 12.0;
	double branch_probability = 0.22;
	double loop_probability = 0.5;
	double winding = 0.5;
	double maximum_slope = 12.0;
	double minimum_roof_thickness = 3.0;

	bool operator==(const CaveSettings &b) const;
};

// One immutable plan per entrance. Metres along the inward axis, up, and across.
struct Cave {
	struct Passage {
		Vec3 start, way; // In plan view; a zero length passage is a chamber.
		double inverse_length_squared;
		double radius, height;
		Vec3 middle;
		double bound;
	};
	static constexpr double min_size = 40.0, max_size = 2000.0;
	std::vector<Passage> passages;
	// Slabs along the inward axis. Indices stay in generation order for smooth unions.
	static constexpr double slab_width = 16.0;
	std::vector<std::vector<std::size_t>> slabs;
	std::size_t slab(double x) const;
	double run, drop, roughness;
	uint32_t seed;

	double floor(double x) const;
	// Negative inside. Only the narrow band around the void is needed for carving.
	double distance(const Vec3 &point) const;
	bool intersects(const Vec3 &center, double radius) const;
};

Cave plan_cave(double size, double depth, double roughness, uint32_t seed, const CaveSettings &settings = {});

} // namespace ign
