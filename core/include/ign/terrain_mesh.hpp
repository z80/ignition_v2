// Surface of a cube of terrain as triangles, by dual marching cubes: one point in each small cube
// that the ground passes through.
#pragma once

#include <atomic>
#include <vector>

#include "ign/terrain.hpp"

namespace ign {

struct TerrainMesh {
	static constexpr int cells = 32; // Along each edge of the cube.

	Vec3 center; // Positions are relative to it.
	std::vector<float> positions; // Three per point.
	std::vector<float> normals;
	std::vector<float> heights; // Above the radius of the planet, one per point.
	std::vector<float> soot; // 0 to 1, one per point; empty where nothing has burnt and no volcano is.
	std::vector<float> lava; // The same for dark lava.
	std::vector<float> path, field, tone, garden; // The same for what people have made of the ground, see Terrain::Used.
	std::vector<float> cultivation; // Outdoor coverage, row phase, crop tone, parcel flag. Only on farm tiles.
	std::vector<float> underground; // Rock and darkness per vertex, only near caves.
	std::vector<int32_t> indices; // Counter-clockwise, seen from outside.
	size_t surface_points = 0; // The points behind these belong to the skirt.
	size_t surface_indices = 0;
	double lowest = 0.0, highest = 0.0; // Of the surface, above the radius of the planet.
	int samples = 0; // For measurements.

	bool empty() const { return indices.empty(); }
};

// The cube with this centre and edge length. It must be a cube of a TerrainTree: then equal
// neighbours fit together exactly. Different sizes overlap by half a cell, and a skirt that hangs
// down from the border hides the small differences. Stops early if `cancelled` becomes true.
TerrainMesh build_terrain_mesh(const Terrain &terrain, const Vec3 &center, double size, const std::atomic<bool> *cancelled = nullptr);

} // namespace ign
