// Things that lie or grow on a planet: rocks, grass, trees. They seem to be everywhere, but are
// only calculated in cells around whoever looks at them, and always in the same way.
#pragma once

#include <array>
#include <cstdint>
#include <vector>

#include "ign/terrain.hpp"

namespace ign {

// Which things, where and how many.
struct SurfaceRule {
	double cell = 32.0; // Edge length of the cells, m.
	double density = 0.02; // Per square metre, where they are allowed everywhere.
	int variants = 1; // Number of different shapes.
	double smallest = 0.8, largest = 1.2; // Scale.
	double rarer = 0.0; // 0: all sizes are equally common. 1 or more: large ones are rare.

	double lowest = -1e6, highest = 1e6; // Height of the ground, m.
	double height_fade = 10.0;
	double flattest = 0.0, steepest = 0.7; // Slope, radians.
	// Only on this part of the planet, in patches. Rules with the same patch_seed and patch_size
	// share their patches, like trees and bushes of one forest.
	double coverage = 1.0;
	double patch_size = 500.0;
	uint32_t patch_seed = 1;

	double upright = 1.0; // 1: vertical, 0: at a right angle to the ground.
	bool any_side_up = false; // Rocks. Otherwise only turned around the vertical.
	double farthest = 90.0; // From the equator, degrees. Becomes rare over the last eight.
	bool is_small = false; // May be between the houses of a village.
	bool needs_soil = false; // Plants do not grow on lava.
	bool formation_debris = false; // Confine to the aprons of nearby rock formations.
	double sunk = 0.0; // Depth below the ground, relative to the scale.
	uint32_t seed = 1;
};

struct SurfaceObject {
	uint32_t number = 0; // Within the cell. Together with rule and cell a permanent identity.
	int variant = 0;
	float scale = 1.0f;
	float tint = 0.0f; // 0 to 1, for small differences.
	Vec3 place; // Relative to the planet, in the axes that turn with it.
	Quat turn; // From the axes of the thing (Y up) to those of the planet.
};

using SurfaceCell = std::array<int32_t, 3>;

// Things of one cell. The cells are cubes; on a sphere only those that touch it contain anything.
std::vector<SurfaceObject> fill_cell(const Terrain &terrain, const SurfaceRule &rule, const SurfaceCell &cell);

Vec3 center_of(const SurfaceRule &rule, const SurfaceCell &cell);
// The cell to which a place on the ground belongs.
SurfaceCell cell_at(const Terrain &terrain, const SurfaceRule &rule, const Vec3 &place);

// Cells whose ground is closer to a place than `reach`, nearest first. The height of the place
// above the ground counts too.
struct NearCell {
	SurfaceCell cell;
	double distance; // To the nearest point of the cell, about.
};
std::vector<NearCell> cells_near(const Terrain &terrain, const SurfaceRule &rule, const Vec3 &place, double height_above_ground, double reach);

// Part of a patch pattern at a place: 0 outside, 1 inside.
double patch_at(const SurfaceRule &rule, const Vec3 &on_sphere);

} // namespace ign
