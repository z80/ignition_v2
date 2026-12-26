// Smooth random values in space. The same position always gives the same value, on every computer.
#pragma once

#include <cstdint>

#include "ign/math.hpp"

namespace ign {

// Random bits of a cell.
constexpr uint32_t hash3(int32_t x, int32_t y, int32_t z, uint32_t seed) {
	uint32_t h = seed + 0x9e3779b9u;
	h = (h ^ static_cast<uint32_t>(x)) * 0x85ebca6bu;
	h = (h ^ (h >> 15) ^ static_cast<uint32_t>(y)) * 0xc2b2ae35u;
	h = (h ^ (h >> 14) ^ static_cast<uint32_t>(z)) * 0x27d4eb2fu;
	h ^= h >> 15;
	h *= 0x2c1b3c6du;
	return h ^ (h >> 13);
}

// A series of random numbers from 0 to 1.
class Random {
public:
	explicit constexpr Random(uint32_t seed) : state(seed) {}
	constexpr double next() {
		state = state * 747796405u + 2891336453u;
		uint32_t v = ((state >> ((state >> 28) + 4u)) ^ state) * 277803737u;
		v = (v >> 22) ^ v;
		return v / 4294967296.0;
	}

private:
	uint32_t state;
};

// Gradient noise after Perlin, about -1 to 1. One hill or valley per unit of length.
// Positions up to two billion units stay exact.
double noise(const Vec3 &p, uint32_t seed);
// Four at once: exactly the same values, but about three times faster.
void noise4(const Vec3 *p, const uint32_t *seed, float *out);

} // namespace ign
