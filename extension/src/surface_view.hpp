#pragma once

#include <godot_cpp/variant/dictionary.hpp>
#include <map>
#include <memory>
#include <set>
#include <tuple>
#include <vector>

#include "ign/terrain_tree.hpp"
#include "ign/workers.hpp"
#include "surface_def.hpp"

// Rocks and plants of one planet. Cells near the eye are filled in the background and drawn in
// groups. Near things that move, stones and trunks are solid; a stone that is pushed becomes a real
// body, and a part of its group again when it has come to rest.
//
// Only what was changed is remembered. An untouched place needs no memory at all.
class SurfaceView {
public:
	SurfaceView(const godot::RID &scenario, std::shared_ptr<ign::Workers> workers);
	~SurfaceView();

	// One world rebuild only. Different rules and bodies can use the same source
	// mesh. Sharing unscaled points keeps per-object scaling and physics independent.
	using HullCache = std::map<uint64_t, godot::PackedVector3Array>;
	void set_rules(const godot::TypedArray<IgnSurfaceRule> &rules, std::shared_ptr<const ign::Terrain> terrain, double far, HullCache &hulls);
	// The ground has changed in these areas. What grows there is chosen anew, what lies there sinks along.
	void set_terrain(std::shared_ptr<const ign::Terrain> terrain, const std::vector<ign::TerrainTree::Area> &areas);
	// For all materials of this planet that have such a value.
	void set_material_value(const godot::StringName &name, const godot::Variant &value);

	struct Frame {
		ign::Vec3 origin; // As in TerrainView.
		ign::Quat to_world;
		ign::Vec3 eye; // Relative to the planet.
		double eye_height = 0.0; // Above the ground.
		double gravity = 9.81;
		godot::RID space;
		uint64_t owner = 0;
	};
	// `heavy`: places near which things are solid.
	void update(const Frame &frame, const std::vector<ign::Vec3> &heavy);
	void physics(double delta);
	void hide(); // Another planet is closer.
	bool complete() const { return missing == 0; }
	size_t get_count() const; // Things in all cells.
	int get_loose_count() const { return static_cast<int>(loose.size()); }
	// Places where stones are rolling and need solid ground.
	void add_loose_places(std::vector<ign::Vec3> &out) const;

	// Something touches the body of a thing. False if it is no thing or does not move.
	bool push(const godot::RID &body, const godot::Vector3 &at, const godot::Vector3 &impulse);
	bool is_movable(const godot::RID &body, double *mass, godot::Vector3 *velocity) const;
	// The origin of the world has moved.
	void shift(const godot::Vector3 &offset);

	// Things around a place: name of the rule, place in the world, scale, body if it is solid now.
	godot::Array get_near(const ign::Vec3 &place, double reach) const;

	godot::Dictionary get_changes() const;
	void set_changes(const godot::Dictionary &changes);

private:
	using CellKey = std::pair<int, ign::SurfaceCell>; // Rule and cell.
	using Id = std::tuple<int, ign::SurfaceCell, uint32_t>;

	struct Rule {
		ign::SurfaceRule core;
		godot::String name;
		godot::TypedArray<godot::Mesh> meshes;
		godot::Ref<godot::Material> material, far_material;
		godot::Ref<godot::Mesh> far_mesh;
		std::vector<godot::PackedVector3Array> hulls;
		double reach, far_from, trunk_radius, trunk_height, mass;
		bool shadow, movable;
		int solid;
		ign::Vec3 last_eye;
		double last_height = 0.0;
		bool selected = false;
	};
	struct Job {
		std::atomic<bool> cancelled{ false }, done{ false };
		std::vector<ign::SurfaceObject> objects;
	};
	struct Group {
		godot::RID data, instance;
		// Kept as long as they are drawn: new rules may already have others.
		godot::Ref<godot::Mesh> mesh;
		godot::Ref<godot::Material> material;
	};
	struct Cell {
		std::shared_ptr<Job> job;
		std::vector<ign::SurfaceObject> objects; // As generated.
		std::vector<Group> groups;
		ign::Vec3 center;
		double distance = 0.0;
		uint64_t generation = 0; // 0: not filled yet.
		bool far = false, wanted = false, outdated = false;
	};
	struct Solid {
		godot::RID body, shape;
	};
	struct Loose {
		ign::SurfaceObject object;
		Solid solid;
		Group group;
		double mass = 1.0, still = 0.0, age = 0.0;
		// The ground below it as a plane, exact near `known_at`.
		ign::Vec3 known_at, ground, normal;
		double distance = -1.0; // From `known_at` to the ground; below 0 in the rock.
		double rise = 0.0; // It is drawn this much lower: nobody sees it jump out of its hole.
	};

	void select(int rule_index, const Frame &frame);
	void draw(const CellKey &key, Cell &cell);
	Group make_group(const Rule &rule, bool far, int variant, const std::vector<const ign::SurfaceObject *> &objects, const ign::Vec3 &center) const;
	void free_groups(Cell &cell);
	void clear();
	// What is really in a cell now.
	void for_each_thing(const CellKey &key, const Cell &cell, const std::function<void(const Id &, const ign::SurfaceObject &)> &call) const;
	void remember(const Id &id, const ign::SurfaceObject &object);
	void redraw_at(const Id &id, const ign::Vec3 &place);
	Solid make_solid(const Id &id, const ign::SurfaceObject &object, bool moves);
	void free_solid(Solid &solid);
	void update_solids(const std::vector<ign::Vec3> &heavy);
	void settle(const Id &id);
	void find_ground(Loose &stone, bool always) const;
	// How far its lowest point is below the ground, m.
	double get_depth(int rule, const Loose &stone) const;
	godot::Transform3D to_world(const ign::Vec3 &place, const ign::Quat &turn) const;

	godot::RID scenario;
	std::shared_ptr<ign::Workers> workers;
	std::shared_ptr<const ign::Terrain> terrain;
	std::vector<Rule> rules;
	std::map<godot::StringName, godot::Variant> material_values;
	std::map<CellKey, Cell> cells;
	std::map<Id, ign::SurfaceObject> changes; // Things that lie elsewhere now.
	std::map<CellKey, std::set<Id>> visitors; // The same, by the cell in which they lie.
	std::map<Id, Solid> solids;
	std::map<int64_t, Id> by_body;
	std::map<Id, Loose> loose;
	godot::Dictionary waiting_changes; // Of rules that do not exist here.
	Frame frame;
	std::vector<ign::Vec3> last_heavy;
	uint64_t generation = 0;
	size_t missing = 0;
	bool solids_outdated = true, first_frame = true;
};
