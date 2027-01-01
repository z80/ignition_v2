#pragma once

#include <godot_cpp/classes/array_mesh.hpp>
#include <godot_cpp/classes/shader_material.hpp>
#include <memory>
#include <unordered_map>

#include "ign/terrain_tree.hpp"

// Draws the terrain of one planet. Calculates in the background; the picture never waits.
class TerrainView {
public:
	// Body-fixed and in units of the reference radius. Shared by map and distant flight views.
	static godot::Ref<godot::ArrayMesh> coarse_mesh(const ign::Terrain &terrain);
	TerrainView(std::shared_ptr<const ign::Terrain> terrain, const godot::RID &scenario, const godot::RID &material);
	~TerrainView();

	// Shows another terrain; only what differs is built again.
	void change(std::shared_ptr<const ign::Terrain> terrain);
	// What differs between two terrains. False: everything.
	static bool find_changes(const ign::Terrain &before, const ign::Terrain &after, std::vector<ign::TerrainTree::Area> &areas);
	const ign::Terrain &get_terrain() const { return *terrain; }
	const std::shared_ptr<const ign::Terrain> &share_terrain() const { return terrain; }
	const std::shared_ptr<ign::Workers> &share_workers() const { return workers; }

	struct Eye {
		godot::Vector3 position; // In the world.
		double pixels_per_radian = 900.0;
		double far = 1e5; // Limit of the camera.
		const ign::Vec3 *arrival = nullptr;
	};
	// `origin`: origin of the world relative to the planet, in the axes that turn with the planet.
	// `to_world`: from these axes to the axes of the world.
	void update(const ign::Vec3 &origin, const ign::Quat &to_world, const Eye &eye, double pixels_per_cell, double sea);
	void hide();
	bool complete() const { return is_complete; }
	bool has_picture() const { return shows_something; }
	bool drawn_near(const ign::Vec3 &point) const;
	int get_cube_count() const { return static_cast<int>(cubes.size()); }

private:
	struct Cube {
		ign::Vec3 center;
		double size = 0.0;
		bool stale = false;
		godot::RID mesh, instance;
		bool visible = false, moved = false, far = false;
		uint64_t round = 0;
	};
	void make_tree();
	void take_over(ign::TerrainNode *node);
	void remove(uint64_t id);

	std::shared_ptr<const ign::Terrain> terrain;
	std::shared_ptr<ign::Workers> workers;
	std::unique_ptr<ign::TerrainTree> tree;
	std::unordered_map<uint64_t, Cube> cubes;
	godot::RID scenario, material;
	ign::Vec3 last_origin;
	ign::Vec3 last_eye;
	double cell_angle = 0.0;
	ign::Quat last_to_world;
	uint64_t round = 0;
	bool is_complete = false, shows_something = false;
};
