// Which cubes of terrain are needed for a view: small ones near the eye, large ones far away.
#pragma once

#include <array>
#include <atomic>
#include <functional>
#include <memory>
#include <vector>

#include "ign/terrain_mesh.hpp"
#include "ign/workers.hpp"

namespace ign {

struct TerrainNode {
	Vec3 center; // Relative to the centre of the planet, in the axes that turn with it.
	double size = 0.0;
	int level = 0;
	bool nothing = false; // No ground passes through it.
	bool ready = false; // Can be drawn.
	bool stale = false; // Shows an older terrain.
	bool was_nothing = false; // Empty in the older terrain, and not yet built in the new one.
	std::array<std::unique_ptr<TerrainNode>, 8> children;
	uint64_t id = 0;

	struct Job {
		std::atomic<bool> cancelled{ false };
		std::atomic<bool> done{ false };
		TerrainMesh mesh;
	};
	std::shared_ptr<Job> job;
	double distance = 0.0;
	double highest = 0.0; // Above the radius of the planet; better known after the first mesh.
	uint64_t wanted = 0;

	~TerrainNode();
};

class TerrainTree {
public:
	struct View {
		Vec3 eye; // Relative to the centre of the planet, in the axes that turn with it.
		double pixels_per_radian = 900.0;
		double pixels_per_cell = 6.0; // Smaller is finer.
		double smallest_cell = 0.5; // m
		// Everything below this height is hidden: the bottom of the sea, or -infinity.
		double sea = -1e30;
		bool arriving = false;
		Vec3 arrival;
	};

	TerrainTree(std::shared_ptr<const Terrain> terrain, std::shared_ptr<Workers> workers);
	~TerrainTree();

	// The cubes to draw now. Together they cover the planet without holes, as soon as the first
	// one is ready. Starts the work for everything that is missing.
	const std::vector<TerrainNode *> &update(const View &view);
	// Cubes whose mesh was finished since the last call, most important first. Take over the mesh
	// (node->job->mesh), then call set_ready(). The others are offered again. After set_ready() the
	// rest of the list is no longer valid, because it may delete cubes.
	std::vector<TerrainNode *> finished();
	void set_ready(TerrainNode *node);
	// Uses another terrain of the same planet. Cubes that touch one of these spheres, given on the
	// ground of the bare sphere, are built again; until then the old ones stay visible.
	struct Area {
		Vec3 center;
		double reach;
	};
	void change(std::shared_ptr<const Terrain> terrain, const std::vector<Area> &areas);
	// Is called before a cube is removed.
	std::function<void(TerrainNode &)> removed;

	// True if everything that the last view needs is ready.
	bool complete() const { return missing.empty() && splits_left > 0; }
	size_t missing_count() const { return missing.size(); }
	const Terrain &get_terrain() const { return *terrain; }

private:
	bool has_nothing(const Vec3 &center, double size) const;
	void mark(TerrainNode &node, const std::vector<Area> &areas);
	std::unique_ptr<TerrainNode> make(const Vec3 &center, double size, int level, double highest);
	bool select(TerrainNode &node);
	bool wants_split(TerrainNode &node) const;
	bool below_horizon(const TerrainNode &node) const;
	void want(TerrainNode &node);
	double priority(const TerrainNode *node) const;
	void remove_children(TerrainNode &node);
	bool show_children(TerrainNode &node);

	std::shared_ptr<const Terrain> terrain;
	std::shared_ptr<Workers> workers;
	std::unique_ptr<TerrainNode> root;
	std::vector<TerrainNode *> drawn, missing, working;
	View view;
	uint64_t round = 0, next_id = 1;
	int splits_left = 0; // Spreads the work for a completely new view over some frames.
};

} // namespace ign
