#include "ign/terrain_mesh.hpp"

#include <algorithm>
#include <unordered_map>

namespace ign {

namespace {

constexpr int N = TerrainMesh::cells;
// Cells from -1 to N, therefore samples from -1 to N + 1. Rounded up to blocks of 4.
constexpr int S = 37;
constexpr int C = N + 2; // Cells.
constexpr int index_of(int x, int y, int z) { return (x * S + y) * S + z; }

} // namespace

TerrainMesh build_terrain_mesh(const Terrain &terrain, const Vec3 &center, double size, const std::atomic<bool> *cancelled) {
	TerrainMesh out;
	out.center = center;
	const double cell = size / N;
	const Terrain::Region region = terrain.collect(center, 0.9 * size, 0.5 * cell);
	// Sample i lies at (i - 1) * cell from the corner. Calculated from the centre of the planet, so
	// neighbours get exactly the same positions.
	const Vec3 corner = center - Vec3(0.5, 0.5, 0.5) * size;
	const auto place = [&](double x, double y, double z) { return corner + Vec3(x - 1.0, y - 1.0, z - 1.0) * cell; };

	std::vector<float> grid(static_cast<size_t>(S) * S * S, 0.0f);
	std::vector<uint8_t> known(grid.size(), 0);
	const auto sample = [&](int x, int y, int z) {
		const int i = index_of(x, y, z);
		if (!known[i]) {
			known[i] = 1;
			++out.samples;
			// Exactly zero would be neither inside nor outside.
			const float f = static_cast<float>(terrain.value(region, place(x, y, z)));
			grid[i] = f == 0.0f ? 1e-6f : f;
		}
		return grid[i];
	};
	// From coarse to fine: blocks far from the ground are filled, only the others are examined.
	double least_steep = region.neighbourhoods.empty() && region.corridors.empty() ? 1.3 : 12.0;
	if (terrain.shape.enabled()) {
		least_steep = std::max(least_steep, 2.5);
	}
	for (const Terrain::Region::Placed &placed : region.placed) {
		if (placed.stamp.kind == TerrainStamp::Kind::Canyon || placed.stamp.kind == TerrainStamp::Kind::TerracedCrater) {
			least_steep = std::max(least_steep, 3.0); // Their walls begin suddenly.
		}
	}
	const auto near_cave = [&](const Vec3 &at, double reach) {
		for (const auto &p : region.placed) {
			if (p.cave && p.cave->intersects(p.local(at, terrain.radius), reach + 0.6)) {
				return true;
			}
		}
		return false;
	};
	const bool caves = near_cave(center, 1.0 * size);
	const bool rock_material = caves || std::any_of(region.placed.begin(), region.placed.end(), [](const auto &p) { return bool(p.rock); });
	const auto examine = [&](const auto &self, int x, int y, int z, int step) -> void {
		if (step == 1) {
			return;
		}
		float nearest = 1e30f, f[8];
		bool rock = false, air = false;
		for (int k = 0; k < 8; ++k) {
			f[k] = sample(x + (k & 1) * step, y + ((k >> 1) & 1) * step, z + (k >> 2) * step);
			nearest = std::min(nearest, std::abs(f[k]));
			(f[k] < 0.0f ? rock : air) = true;
		}
		// How much the value changes per metre here, with a reserve for what lies in between.
		double steepest = 0.0;
		if (rock != air) {
			double slope = 0.0;
			for (int axis = 1; axis < 8; axis <<= 1) {
				double most = 0.0;
				for (int k = 0; k < 8; ++k) {
					most = std::max(most, static_cast<double>(std::abs(f[k] - f[k | axis])));
				}
				slope += most * most;
			}
			steepest = std::max(1.4 * std::sqrt(slope) / (step * cell), least_steep);
		}
		if (rock != air && nearest > steepest * 0.5 * 1.7320508 * step * cell &&
				(!caves || !near_cave(place(x + step / 2, y + step / 2, z + step / 2), 0.867 * step * cell))) {
			for (int i = x; i <= x + step; ++i) {
				for (int j = y; j <= y + step; ++j) {
					for (int k = z; k <= z + step; ++k) {
						float &g = grid[index_of(i, j, k)];
						if (!known[index_of(i, j, k)] && g == 0.0f) {
							g = rock ? -1e9f : 1e9f;
						}
					}
				}
			}
			return;
		}
		const int half = step / 2;
		for (int k = 0; k < 8; ++k) {
			const int a = x + (k & 1) * half, b = y + ((k >> 1) & 1) * half, c = z + (k >> 2) * half;
			if (half > 1) {
				self(self, a, b, c, half);
			} else {
				for (int m = 0; m < 8; ++m) {
					sample(a + (m & 1), b + ((m >> 1) & 1), c + (m >> 2));
				}
			}
		}
	};
	for (int x = 0; x + 4 < S; x += 4) {
		if (cancelled && *cancelled) {
			return out;
		}
		for (int y = 0; y + 4 < S; y += 4) {
			for (int z = 0; z + 4 < S; z += 4) {
				examine(examine, x, y, z, 4);
			}
		}
	}

	// One point in each cell that the surface passes through. Cell i lies between samples i, i + 1.
	std::vector<int32_t> point(static_cast<size_t>(C) * C * C, -1);
	const auto cell_index = [](int x, int y, int z) { return (x * C + y) * C + z; };
	std::vector<Vec3> positions, normals;
	for (int x = 0; x < C; ++x) {
		if (cancelled && *cancelled) {
			return TerrainMesh();
		}
		for (int y = 0; y < C; ++y) {
			for (int z = 0; z < C; ++z) {
				float f[8];
				int inside = 0;
				for (int k = 0; k < 8; ++k) {
					f[k] = grid[index_of(x + (k & 1), y + ((k >> 1) & 1), z + (k >> 2))];
					inside += f[k] < 0.0f;
				}
				if (inside == 0 || inside == 8) {
					continue;
				}
				Vec3 sum;
				int crossings = 0;
				for (int a = 0; a < 8; ++a) {
					for (int axis = 1; axis < 8; axis <<= 1) {
						const int b = a | axis;
						if (b == a || (f[a] < 0.0f) == (f[b] < 0.0f)) {
							continue;
						}
						const double t = f[a] / (static_cast<double>(f[a]) - f[b]);
						const Vec3 from(a & 1, (a >> 1) & 1, a >> 2);
						const Vec3 way(axis == 1, axis == 2, axis == 4);
						sum += from + way * t;
						++crossings;
					}
				}
				const Vec3 in_cell = sum / crossings;
				Vec3 p = place(x + in_cell.x, y + in_cell.y, z + in_cell.z);
				// Slope and exact height from four values around the point.
				const double e = 0.4 * cell;
				const double a = terrain.value(region, p + Vec3(e, -e, -e)), b = terrain.value(region, p + Vec3(-e, -e, e));
				const double c = terrain.value(region, p + Vec3(-e, e, -e)), d = terrain.value(region, p + Vec3(e, e, e));
				const Vec3 slope = Vec3(a - b - c + d, -a - b + c + d, -a + b - c + d) / (4.0 * e);
				const double steep = std::max(slope.length_squared(), 0.25);
				Vec3 change = slope * (-0.25 * (a + b + c + d) / steep);
				const double longest = 0.35 * cell, length = change.length();
				p += length > longest ? change * (longest / length) : change;
				point[cell_index(x, y, z)] = static_cast<int32_t>(positions.size());
				positions.push_back(p - center);
				const Vec3 normal = slope.normalized();
				normals.push_back(normal.length_squared() > 0.5 ? normal : p.normalized());
			}
		}
	}

	// Two triangles across each edge of the grid that the surface crosses.
	const auto triangle = [&](int32_t a, int32_t b, int32_t c) {
		out.indices.push_back(a);
		out.indices.push_back(b);
		out.indices.push_back(c);
	};
	const auto quad = [&](int32_t a, int32_t b, int32_t c, int32_t d, bool turned) {
		if (a < 0 || b < 0 || c < 0 || d < 0) {
			return;
		}
		if (turned) {
			std::swap(b, d);
		}
		if ((positions[a] - positions[c]).length_squared() < (positions[b] - positions[d]).length_squared()) {
			triangle(a, b, c);
			triangle(a, c, d);
		} else {
			triangle(b, c, d);
			triangle(b, d, a);
		}
	};
	for (int x = 1; x < C; ++x) {
		for (int y = 1; y < C; ++y) {
			for (int z = 1; z < C; ++z) {
				const bool rock = grid[index_of(x, y, z)] < 0.0f;
				if (rock != (grid[index_of(x + 1, y, z)] < 0.0f)) {
					quad(point[cell_index(x, y - 1, z - 1)], point[cell_index(x, y, z - 1)], point[cell_index(x, y, z)], point[cell_index(x, y - 1, z)], !rock);
				}
				if (rock != (grid[index_of(x, y + 1, z)] < 0.0f)) {
					quad(point[cell_index(x - 1, y, z - 1)], point[cell_index(x - 1, y, z)], point[cell_index(x, y, z)], point[cell_index(x, y, z - 1)], !rock);
				}
				if (rock != (grid[index_of(x, y, z + 1)] < 0.0f)) {
					quad(point[cell_index(x - 1, y - 1, z)], point[cell_index(x, y - 1, z)], point[cell_index(x, y, z)], point[cell_index(x - 1, y, z)], !rock);
				}
			}
		}
	}
	out.surface_points = positions.size();
	out.surface_indices = out.indices.size();

	// Skirt: below every edge that belongs to one triangle only.
	std::unordered_map<uint64_t, int> open;
	const auto key = [](int32_t a, int32_t b) { return (static_cast<uint64_t>(static_cast<uint32_t>(a)) << 32) | static_cast<uint32_t>(b); };
	for (size_t i = 0; i < out.surface_indices; i += 3) {
		for (int k = 0; k < 3; ++k) {
			const int32_t a = out.indices[i + k], b = out.indices[i + (k + 1) % 3];
			const auto other = open.find(key(b, a));
			if (other != open.end()) {
				open.erase(other);
			} else {
				open[key(a, b)] = 1;
			}
		}
	}
	std::vector<uint64_t> border;
	for (const auto &entry : open) {
		border.push_back(entry.first);
	}
	std::sort(border.begin(), border.end()); // The same result every time.
	std::unordered_map<int32_t, int32_t> below;
	const auto lowered = [&](int32_t i) {
		const auto found = below.find(i);
		if (found != below.end()) {
			return found->second;
		}
		const int32_t made = static_cast<int32_t>(positions.size());
		positions.push_back(positions[i] - normals[i] * (1.2 * cell));
		normals.push_back(normals[i]);
		below[i] = made;
		return made;
	};
	for (const uint64_t edge : border) {
		const int32_t a = static_cast<int32_t>(edge >> 32), b = static_cast<int32_t>(edge & 0xffffffffu);
		const int32_t c = lowered(a), d = lowered(b);
		triangle(b, a, c);
		triangle(b, c, d);
	}

	out.positions.reserve(positions.size() * 3);
	out.normals.reserve(positions.size() * 3);
	out.heights.reserve(positions.size());
	const bool burnt = !region.landmarks.empty() || !region.districts.empty() || !region.neighbourhoods.empty() || !region.corridors.empty() || std::any_of(region.placed.begin(), region.placed.end(), [](const Terrain::Region::Placed &p) {
		using Kind = TerrainStamp::Kind;
		const Kind k = p.stamp.kind;
		return p.stamp.soot > 0.0 || k == Kind::Volcano || k == Kind::ShieldVolcano || k == Kind::Village || k == Kind::Track || k == Kind::Works;
	});
	for (size_t i = 0; i < positions.size(); ++i) {
		const Vec3 &p = positions[i], &n = normals[i];
		out.positions.insert(out.positions.end(), { static_cast<float>(p.x), static_cast<float>(p.y), static_cast<float>(p.z) });
		out.normals.insert(out.normals.end(), { static_cast<float>(n.x), static_cast<float>(n.y), static_cast<float>(n.z) });
		const double height = (center + p).length() - terrain.radius;
		out.heights.push_back(static_cast<float>(height));
		if (rock_material) {
			const auto cave = terrain.underground(region, center + p);
			out.underground.push_back(static_cast<float>(cave.rock));
			out.underground.push_back(static_cast<float>(cave.darkness));
		}
		if (burnt) {
			out.soot.push_back(static_cast<float>(terrain.soot(region, (center + p).normalized())));
			out.lava.push_back(static_cast<float>(terrain.lava(region, (center + p).normalized())));
			const Terrain::Used used = terrain.used(region, (center + p).normalized());
			out.path.push_back(static_cast<float>(used.path));
			out.field.push_back(static_cast<float>(used.field));
			out.tone.push_back(static_cast<float>(used.tone));
			out.garden.push_back(static_cast<float>(used.garden));
			if (used.outdoor) {
				if (out.cultivation.empty()) {
					out.cultivation.resize(4 * positions.size());
				}
				out.cultivation[4*i] = static_cast<float>(used.field);
				out.cultivation[4*i+1] = static_cast<float>(used.row_phase);
				out.cultivation[4*i+2] = static_cast<float>(used.tone * used.field);
				out.cultivation[4*i+3] = 1;
			}
		}
		if (i < out.surface_points) {
			out.lowest = i == 0 ? height : std::min(out.lowest, height);
			out.highest = i == 0 ? height : std::max(out.highest, height);
		}
	}
	return out;
}

} // namespace ign
