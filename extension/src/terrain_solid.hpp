#pragma once

#include <godot_cpp/variant/rid.hpp>
#include <map>
#include <memory>
#include <tuple>
#include <vector>

#include "ign/terrain_mesh.hpp"
#include "ign/workers.hpp"

// Makes the ground of one planet solid, but only near things that can touch it. Independent of what
// is drawn: a vessel far from the camera also stands on the finest ground.
class TerrainSolid {
public:
	static constexpr double cube_size = 16.0; // m; the finest cubes that are drawn.

	explicit TerrainSolid(std::shared_ptr<ign::Workers> workers);
	~TerrainSolid();

	struct Point {
		ign::Vec3 place; // Relative to the planet, in the axes that turn with it.
		double reach;
	};
	// `origin` and `to_world` as in TerrainView. `owner` is what collisions report.
	void update(const std::shared_ptr<const ign::Terrain> &terrain, const std::vector<Point> &points, const ign::Vec3 &origin,
			const ign::Quat &to_world, const godot::RID &space, uint64_t owner);
	bool is_ready(const Point &point, bool allow_stale = true) const;
	void clear();
	int get_cube_count() const { return static_cast<int>(cubes.size()); }

private:
	using Key = std::tuple<int64_t, int64_t, int64_t>;
	struct Job;
	struct Cube {
		std::shared_ptr<Job> job;
		godot::RID body, shape;
		bool done = false;
		bool stale = false; // The ground has changed: the old one stays solid until the new one is there.
		uint64_t round = 0;
	};
	template <typename F>
	static void for_each_cube(const Point &point, double factor, const F &call);
	void remove(Cube &cube);

	std::shared_ptr<ign::Workers> workers;
	std::shared_ptr<const ign::Terrain> terrain;
	std::map<Key, Cube> cubes;
	ign::Vec3 last_origin;
	ign::Quat last_to_world;
	uint64_t round = 0;
};
