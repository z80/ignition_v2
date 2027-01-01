#include "terrain_solid.hpp"

#include "terrain_view.hpp"

#include <godot_cpp/classes/physics_server3d.hpp>
#include <godot_cpp/classes/time.hpp>

using namespace godot;

namespace {

constexpr uint64_t longest_time = 2000; // Per frame, microseconds.

ign::Vec3 center_of(const std::tuple<int64_t, int64_t, int64_t> &key) {
	return ign::Vec3(std::get<0>(key) + 0.5, std::get<1>(key) + 0.5, std::get<2>(key) + 0.5) * TerrainSolid::cube_size;
}

Transform3D transform_of(const ign::Vec3 &center, const ign::Vec3 &origin, const ign::Quat &to_world) {
	const ign::Mat3 m = to_world.matrix();
	const ign::Vec3 p = to_world * (center - origin);
	return Transform3D(Basis(Vector3(m.row[0].x, m.row[1].x, m.row[2].x), Vector3(m.row[0].y, m.row[1].y, m.row[2].y), Vector3(m.row[0].z, m.row[1].z, m.row[2].z)),
			Vector3(p.x, p.y, p.z));
}

} // namespace

struct TerrainSolid::Job {
	std::atomic<bool> cancelled{ false }, done{ false };
	ign::TerrainMesh mesh;
};

TerrainSolid::TerrainSolid(std::shared_ptr<ign::Workers> workers_) :
		workers(std::move(workers_)) {}

TerrainSolid::~TerrainSolid() { clear(); }

void TerrainSolid::remove(Cube &cube) {
	if (cube.job) {
		cube.job->cancelled = true;
		cube.job.reset();
	}
	PhysicsServer3D *server = PhysicsServer3D::get_singleton();
	if (cube.body.is_valid()) {
		server->free_rid(cube.body);
		server->free_rid(cube.shape);
		cube.body = RID();
	}
}

void TerrainSolid::clear() {
	for (auto &entry : cubes) {
		remove(entry.second);
	}
	cubes.clear();
}

template <typename F>
void TerrainSolid::for_each_cube(const Point &point, double factor, const F &call) {
	const double reach = point.reach * factor;
	const auto low = [&](double v) { return static_cast<int64_t>(std::floor((v - reach) / cube_size)); };
	const auto high = [&](double v) { return static_cast<int64_t>(std::floor((v + reach) / cube_size)); };
	for (int64_t x = low(point.place.x); x <= high(point.place.x); ++x) {
		for (int64_t y = low(point.place.y); y <= high(point.place.y); ++y) {
			for (int64_t z = low(point.place.z); z <= high(point.place.z); ++z) {
				call(Key(x, y, z));
			}
		}
	}
}

bool TerrainSolid::is_ready(const Point &point, bool allow_stale) const {
	bool ready = true;
	for_each_cube(point, 1.0, [&](const Key &key) {
		const auto found = cubes.find(key);
		ready = ready && found != cubes.end() && (found->second.done || (allow_stale && found->second.stale));
	});
	return ready;
}

void TerrainSolid::update(const std::shared_ptr<const ign::Terrain> &terrain_, const std::vector<Point> &points, const ign::Vec3 &origin,
		const ign::Quat &to_world, const RID &space, uint64_t owner) {
	if (terrain != terrain_) {
		std::vector<ign::TerrainTree::Area> areas;
		if (!terrain || !TerrainView::find_changes(*terrain, *terrain_, areas)) {
			clear();
		}
		// Whoever stands there must not fall through: only what is new replaces what is old.
		for (auto &entry : cubes) {
			const ign::Vec3 center = center_of(entry.first);
			const ign::Vec3 on_sphere = center * (terrain_->radius / std::max(center.length(), 1.0));
			for (const ign::TerrainTree::Area &area : areas) {
				if ((on_sphere - area.center).length() < area.reach + 0.8660254 * cube_size * 1.1) {
					Cube &cube = entry.second;
					if (cube.job) {
						cube.job->cancelled = true;
						cube.job.reset();
					}
					cube.stale = cube.stale || cube.done;
					cube.done = false;
					break;
				}
			}
		}
		terrain = terrain_;
	}
	++round;
	for (const Point &point : points) {
		for_each_cube(point, 1.0, [&](const Key &key) {
			Cube &cube = cubes[key];
			if (cube.done || cube.job) {
				return;
			}
			const ign::Vec3 center = center_of(key);
			const double half_diagonal = 0.8660254 * cube_size;
			if (!terrain->has_overhangs(center, half_diagonal) &&
					std::abs(terrain->value(terrain->collect(center, 0.0, 0.25), center)) > 2.5 * half_diagonal) {
				remove(cube); // Only rock or only air.
				cube.done = true;
				cube.stale = false;
				return;
			}
			cube.job = std::make_shared<Job>();
			workers->add([job = cube.job, shape = terrain, center] {
				if (!job->cancelled) {
					job->mesh = ign::build_terrain_mesh(*shape, center, cube_size, &job->cancelled);
				}
				job->done = true;
			});
		});
		// What is left behind stays for a while.
		for_each_cube(point, 1.6, [&](const Key &key) {
			const auto found = cubes.find(key);
			if (found != cubes.end()) {
				found->second.round = round;
			}
		});
	}

	PhysicsServer3D *server = PhysicsServer3D::get_singleton();
	const uint64_t start = Time::get_singleton()->get_ticks_usec();
	const bool moved = (origin - last_origin).length_squared() > 0.0 || to_world.w != last_to_world.w || to_world.x != last_to_world.x ||
			to_world.y != last_to_world.y || to_world.z != last_to_world.z;
	last_origin = origin;
	last_to_world = to_world;
	for (auto entry = cubes.begin(); entry != cubes.end();) {
		Cube &cube = entry->second;
		if (cube.round != round) {
			remove(cube);
			entry = cubes.erase(entry);
			continue;
		}
		const ign::Vec3 center = center_of(entry->first);
		if (cube.job && cube.job->done && Time::get_singleton()->get_ticks_usec() - start < longest_time) {
			const std::shared_ptr<Job> job = cube.job;
			const ign::TerrainMesh &mesh = job->mesh;
			cube.job.reset();
			remove(cube); // The ground before the change.
			if (mesh.surface_indices > 0) {
				PackedVector3Array faces;
				faces.resize(static_cast<int64_t>(mesh.surface_indices)); // Without the skirt.
				Vector3 *f = faces.ptrw();
				for (size_t i = 0; i < mesh.surface_indices; ++i) {
					// Godot expects the other direction of rotation.
					const int32_t k = mesh.indices[i % 3 == 0 ? i : (i % 3 == 1 ? i + 1 : i - 1)];
					f[i] = Vector3(mesh.positions[3 * k], mesh.positions[3 * k + 1], mesh.positions[3 * k + 2]);
				}
				Dictionary data;
				data["faces"] = faces;
				data["backface_collision"] = false;
				cube.shape = server->concave_polygon_shape_create();
				server->shape_set_data(cube.shape, data);
				cube.body = server->body_create();
				server->body_set_mode(cube.body, PhysicsServer3D::BODY_MODE_STATIC);
				server->body_attach_object_instance_id(cube.body, owner);
				server->body_add_shape(cube.body, cube.shape);
				server->body_set_state(cube.body, PhysicsServer3D::BODY_STATE_TRANSFORM, transform_of(center, origin, to_world));
				server->body_set_space(cube.body, space);
			}
			cube.done = true;
			cube.stale = false;
		} else if (moved && cube.body.is_valid()) {
			server->body_set_state(cube.body, PhysicsServer3D::BODY_STATE_TRANSFORM, transform_of(center, origin, to_world));
		}
		++entry;
	}
}
