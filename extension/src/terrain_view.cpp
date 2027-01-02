#include "terrain_view.hpp"

#include <algorithm>
#include <cstring>
#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/time.hpp>

using namespace godot;

namespace {

// Longest time per frame for handing meshes to the graphics card, microseconds.
constexpr uint64_t upload_time = 2500;
// Noise in the shader repeats after this length, so its positions stay small and exact.
constexpr double pattern_period = 4096.0;

std::shared_ptr<ign::Workers> shared_workers() {
	static std::weak_ptr<ign::Workers> existing;
	std::shared_ptr<ign::Workers> workers = existing.lock();
	if (!workers) {
		workers = std::make_shared<ign::Workers>();
		existing = workers;
	}
	return workers;
}

bool same(const ign::TerrainLayer &a, const ign::TerrainLayer &b) {
	return a.shape == b.shape && a.height == b.height && a.wavelength == b.wavelength && a.finest == b.finest && a.roughness == b.roughness &&
			a.warp == b.warp && a.seed == b.seed && a.coverage == b.coverage && a.patch_size == b.patch_size && a.lowest == b.lowest &&
			a.highest == b.highest && a.fade == b.fade;
}
bool same(const std::shared_ptr<const ign::CaveSettings> &a, const std::shared_ptr<const ign::CaveSettings> &b) {
	return a == b || (a && b && *a == *b);
}
bool same(const ign::TerrainScatter &a, const ign::TerrainScatter &b) {
	return a.kind == b.kind && a.smallest == b.smallest && a.largest == b.largest && a.share == b.share && a.height == b.height &&
			a.roughness == b.roughness && a.seed == b.seed && a.lowest == b.lowest && a.highest == b.highest && a.farthest == b.farthest && a.industry == b.industry &&
			same(a.cave_settings, b.cave_settings);
}
bool same(const ign::TerrainStamp &a, const ign::TerrainStamp &b) {
	return a.kind == b.kind && (a.direction - b.direction).length_squared() == 0.0 && a.size == b.size && a.height == b.height &&
			a.raise == b.raise && a.turn == b.turn && a.roughness == b.roughness && a.seed == b.seed && a.variant == b.variant && a.keeps_free == b.keeps_free && a.soot == b.soot &&
			same(a.cave_settings, b.cave_settings);
}
template <typename T>
bool same(const std::vector<T> &a, const std::vector<T> &b) {
	return a.size() == b.size() && std::equal(a.begin(), a.end(), b.begin(), [](const T &x, const T &y) { return same(x, y); });
}

} // namespace

Ref<ArrayMesh> TerrainView::coarse_mesh(const ign::Terrain &terrain) {
	// One watertight grid, sharing the poles and date line. Collect large craters once,
	// then sample the same radial field (including hand-placed basins and paths) as the voxels.
	constexpr int around = 160, across = 80, last = (across - 1) * around + 1;
	const double radius = terrain.radius;
	auto region = terrain.collect({}, radius, radius / 64.0);
	region.detail = radius / around;
	std::vector<const ign::Terrain::Region::Placed *> blocks;
	for (const auto &site : region.placed) {
		if (site.rock) {
			blocks.push_back(&site);
		}
	}
	PackedVector3Array vertices, normals;
	PackedInt32Array indices;
	vertices.resize(last + 1);
	normals.resize(last + 1);
	indices.resize(6 * (last - 1));
	Vector3 *points = vertices.ptrw(), *smooth = normals.ptrw();
	int32_t *next = indices.ptrw();
	const auto index = [=](int row, int col) {
		return row == 0 ? 0 : row == across ? last : 1 + (row - 1) * around + col % around;
	};
	for (int row = 0; row <= across; ++row) {
		const double lat = ign::pi * (double(row) / across - 0.5);
		for (int col = 0; col < (row == 0 || row == across ? 1 : around); ++col) {
			const double lon = ign::tau * col / around;
			const ign::Vec3 d(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon));
			// The one-sample radial shortcut only works for a height field, not a solid block.
			const bool block = std::any_of(blocks.begin(), blocks.end(), [&](const auto *site) {
				return (site->stamp.direction - d).length() * radius <= site->reach;
			});
			const double height = block ? terrain.ground(d) : -terrain.value(region, d * radius);
			const ign::Vec3 p = d * (1.0 + height / radius);
			points[index(row, col)] = Vector3(p.x, p.y, p.z);
		}
	}
	const auto triangle = [&](int a, int b, int c) {
		const Vector3 n = (points[c] - points[a]).cross(points[b] - points[a]);
		for (int i : { a, b, c }) {
			*next++ = i;
			smooth[i] += n;
		}
	};
	for (int row = 0; row < across; ++row) {
		for (int col = 0; col < around; ++col) {
			const int a = index(row, col), b = index(row + 1, col);
			const int c = index(row, col + 1), d = index(row + 1, col + 1);
			if (row > 0) {
				triangle(a, b, c);
			}
			if (row + 1 < across) {
				triangle(c, b, d);
			}
		}
	}
	for (int i = 0; i <= last; ++i) {
		smooth[i].normalize();
	}
	Array arrays;
	arrays.resize(Mesh::ARRAY_MAX);
	arrays[Mesh::ARRAY_VERTEX] = vertices;
	arrays[Mesh::ARRAY_NORMAL] = normals;
	arrays[Mesh::ARRAY_INDEX] = indices;
	Ref<ArrayMesh> mesh;
	mesh.instantiate();
	mesh->add_surface_from_arrays(Mesh::PRIMITIVE_TRIANGLES, arrays);
	return mesh;
}

TerrainView::TerrainView(std::shared_ptr<const ign::Terrain> terrain_, const RID &scenario_, const RID &material_) :
		terrain(std::move(terrain_)), workers(shared_workers()), scenario(scenario_), material(material_) {
	make_tree();
}

TerrainView::~TerrainView() {
	tree.reset(); // Removes all cubes.
}

void TerrainView::make_tree() {
	tree = std::make_unique<ign::TerrainTree>(terrain, workers);
	tree->removed = [this](ign::TerrainNode &node) { remove(node.id); };
	is_complete = false;
}

bool TerrainView::find_changes(const ign::Terrain &before, const ign::Terrain &after, std::vector<ign::TerrainTree::Area> &areas) {
	// Changing a host, reserve or seed can move a searched outcrop beyond the edited stamp.
	if (!before.same_rocks(after)) {
		return false;
	}
	const auto &a = before.shape, &b = after.shape;
	if ((a.axes - b.axes).length_squared() != 0.0 || a.longitude != b.longitude || a.distortion != b.distortion ||
			a.seed != b.seed || a.faces.size() != b.faces.size()) {
		return false;
	}
	for (size_t i = 0; i < a.faces.size(); ++i) {
		if ((a.faces[i].normal - b.faces[i].normal).length_squared() != 0.0 || a.faces[i].distance != b.faces[i].distance || a.faces[i].blend != b.faces[i].blend) {
			return false;
		}
	}
	if (before.radius != after.radius || !same(before.layers, after.layers) || !same(before.scatters, after.scatters)) {
		return false;
	}
	// Only the objects that differ. Their order matters only among themselves.
	const auto collect = [&](const std::vector<ign::TerrainStamp> &from, const std::vector<ign::TerrainStamp> &other) {
		for (size_t i = 0; i < from.size(); ++i) {
			if (i >= other.size() || !same(from[i], other[i])) {
				areas.push_back({ from[i].direction * after.radius, 2.0 * from[i].size + std::abs(from[i].height) });
			}
		}
	};
	collect(before.stamps, after.stamps);
	collect(after.stamps, before.stamps);
	collect(before.dug, after.dug);
	collect(after.dug, before.dug);
	return true;
}

void TerrainView::change(std::shared_ptr<const ign::Terrain> value) {
	const std::shared_ptr<const ign::Terrain> before = terrain;
	terrain = std::move(value);
	std::vector<ign::TerrainTree::Area> areas;
	if (find_changes(*before, *terrain, areas)) {
		if (areas.empty()) {
			return;
		}
	} else if (before->shape.enabled() || terrain->shape.enabled()) {
		// The previous root cube need not contain the edited axes.
		tree.reset();
		make_tree();
		shows_something = false;
		return;
	} else {
		areas.push_back({ ign::Vec3(), 1e30 });
	}
	tree->change(terrain, areas);
	is_complete = false;
}

void TerrainView::remove(uint64_t id) {
	const auto found = cubes.find(id);
	if (found != cubes.end()) {
		RenderingServer *server = RenderingServer::get_singleton();
		server->free_rid(found->second.instance);
		server->free_rid(found->second.mesh);
		cubes.erase(found);
	}
}

void TerrainView::take_over(ign::TerrainNode *node) {
	const ign::TerrainMesh &mesh = node->job->mesh;
	remove(node->id);
	if (!mesh.empty()) {
		const int count = static_cast<int>(mesh.heights.size());
		PackedVector3Array positions, normals;
		PackedVector2Array uv, uv2;
		PackedInt32Array indices;
		positions.resize(count);
		normals.resize(count);
		uv.resize(count);
		uv2.resize(count);
		indices.resize(static_cast<int64_t>(mesh.indices.size()));
		static_assert(sizeof(Vector3) == 3 * sizeof(float), "single precision build of Godot");
		std::memcpy(positions.ptrw(), mesh.positions.data(), mesh.positions.size() * sizeof(float));
		std::memcpy(normals.ptrw(), mesh.normals.data(), mesh.normals.size() * sizeof(float));
		const auto rest = [](double v) { return v - std::floor(v / pattern_period) * pattern_period; };
		const Vector3 offset(rest(mesh.center.x), rest(mesh.center.y), rest(mesh.center.z));
		Vector2 *a = uv.ptrw(), *b = uv2.ptrw();
		for (int i = 0; i < count; ++i) {
			a[i] = Vector2(mesh.heights[i], offset.x);
			b[i] = Vector2(offset.y, offset.z);
		}
		// Godot expects the other direction of rotation.
		int32_t *k = indices.ptrw();
		for (size_t i = 0; i < mesh.indices.size(); i += 3) {
			k[i] = mesh.indices[i];
			k[i + 1] = mesh.indices[i + 2];
			k[i + 2] = mesh.indices[i + 1];
		}
		Array arrays;
		arrays.resize(Mesh::ARRAY_MAX);
		arrays[Mesh::ARRAY_VERTEX] = positions;
		arrays[Mesh::ARRAY_NORMAL] = normals;
		arrays[Mesh::ARRAY_TEX_UV] = uv;
		arrays[Mesh::ARRAY_TEX_UV2] = uv2;
		arrays[Mesh::ARRAY_INDEX] = indices;
		if (!mesh.soot.empty()) {
			// Without colours a mesh is white, so black means burnt.
			PackedColorArray colors;
			colors.resize(count);
			Color *c = colors.ptrw();
			for (int i = 0; i < count; ++i) {
				// Blue: a path, or in a field its tone. Alpha: a garden up to 0.2, above that a field.
				const bool outdoor = !mesh.cultivation.empty() && mesh.cultivation[4*i+3] > 0;
				const float field = outdoor ? 0.0f : mesh.field[i] * (1.0f - mesh.path[i]);
				c[i] = Color(1.0f - mesh.soot[i], 1.0f - mesh.lava[i], 1.0f - (field > 0.05f ? mesh.tone[i] : mesh.path[i]), 1.0f - MAX(field, 0.2f * mesh.garden[i]));
			}
			arrays[Mesh::ARRAY_COLOR] = colors;
		}
		RenderingServer *server = RenderingServer::get_singleton();
		Cube cube;
		cube.mesh = server->mesh_create();
		uint64_t format = 0;
		if (!mesh.underground.empty()) {
			PackedFloat32Array cave;
			cave.resize(2 * count);
			std::memcpy(cave.ptrw(), mesh.underground.data(), mesh.underground.size() * sizeof(float));
			arrays[Mesh::ARRAY_CUSTOM0] = cave;
			format = static_cast<uint64_t>(Mesh::ARRAY_CUSTOM_RG_FLOAT) << Mesh::ARRAY_FORMAT_CUSTOM0_SHIFT;
		}
		if (!mesh.cultivation.empty()) {
			PackedFloat32Array crops;
			crops.resize(4 * count);
			std::memcpy(crops.ptrw(), mesh.cultivation.data(), mesh.cultivation.size() * sizeof(float));
			arrays[Mesh::ARRAY_CUSTOM1] = crops;
			format |= static_cast<uint64_t>(Mesh::ARRAY_CUSTOM_RGBA_FLOAT) << Mesh::ARRAY_FORMAT_CUSTOM1_SHIFT;
		}
		server->mesh_add_surface_from_arrays(cube.mesh, RenderingServer::PRIMITIVE_TRIANGLES, arrays, Array(), Dictionary(), format);
		server->mesh_surface_set_material(cube.mesh, 0, material);
		cube.instance = server->instance_create2(cube.mesh, scenario);
		server->instance_set_visible(cube.instance, false);
		// Only the shadows of what is near are seen. But the wall of a canyon or a volcano throws a long one.
		server->instance_geometry_set_cast_shadows_setting(cube.instance, node->size <= 1024.0 ? RenderingServer::SHADOW_CASTING_SETTING_ON : RenderingServer::SHADOW_CASTING_SETTING_OFF);
		cubes[node->id] = cube;
	}
	tree->set_ready(node);
}

void TerrainView::hide() {
	for (auto &entry : cubes) {
		if (entry.second.visible) {
			entry.second.visible = false;
			RenderingServer::get_singleton()->instance_set_visible(entry.second.instance, false);
		}
	}
}

// Test the actual visible cover, not just completed jobs: a finished child can
// still be hidden behind a coarse ancestor while its siblings are uploading.
bool TerrainView::drawn_near(const ign::Vec3 &point) const {
	bool found = false;
	for (const auto &entry : cubes) {
		const Cube &cube = entry.second;
		if (!cube.visible) {
			continue;
		}
		const auto offset = cube.center - point;
		if (std::max({ std::abs(offset.x), std::abs(offset.y), std::abs(offset.z) }) > cube.size * 0.5 + 8.0) {
			continue;
		}
		const double cell = cube.size / ign::TerrainMesh::cells;
		if (cube.stale || cell > std::max(1.0, (last_eye - point).length() * cell_angle * 2.0)) {
			return false;
		}
		found = true;
	}
	return found;
}

void TerrainView::update(const ign::Vec3 &origin, const ign::Quat &to_world, const Eye &eye, double pixels_per_cell, double sea) {
	const uint64_t start = Time::get_singleton()->get_ticks_usec();
	// Asks again after each one: an empty cube takes its smaller ones with it, which may be finished too.
	for (std::vector<ign::TerrainNode *> done = tree->finished(); !done.empty(); done = tree->finished()) {
		take_over(done.front());
		if (Time::get_singleton()->get_ticks_usec() - start > upload_time) {
			break;
		}
	}

	ign::TerrainTree::View view;
	view.eye = origin + to_world.conjugate() * ign::Vec3(eye.position.x, eye.position.y, eye.position.z);
	view.pixels_per_radian = eye.pixels_per_radian;
	view.pixels_per_cell = pixels_per_cell;
	view.sea = sea;
	if (eye.arrival) {
		view.arriving = true;
		view.arrival = *eye.arrival;
	}
	last_eye = view.eye;
	cell_angle = pixels_per_cell / std::max(1.0, eye.pixels_per_radian);
	const std::vector<ign::TerrainNode *> &drawn = tree->update(view);
	is_complete = tree->complete();
	shows_something = !drawn.empty();

	RenderingServer *server = RenderingServer::get_singleton();
	const ign::Mat3 m = to_world.matrix();
	const Basis basis(Vector3(m.row[0].x, m.row[1].x, m.row[2].x), Vector3(m.row[0].y, m.row[1].y, m.row[2].y), Vector3(m.row[0].z, m.row[1].z, m.row[2].z));
	const bool moved = (origin - last_origin).length_squared() > 0.0 || to_world.w != last_to_world.w || to_world.x != last_to_world.x ||
			to_world.y != last_to_world.y || to_world.z != last_to_world.z;
	last_origin = origin;
	last_to_world = to_world;
	++round;
	for (const ign::TerrainNode *node : drawn) {
		const auto found = cubes.find(node->id);
		if (found == cubes.end()) {
			continue;
		}
		Cube &cube = found->second;
		cube.center = node->center;
		cube.size = node->size;
		cube.stale = node->stale;
		cube.round = round;
		const ign::Vec3 center = node->center - origin;
		if (moved || !cube.moved || !cube.visible) {
			const ign::Vec3 place = to_world * center;
			server->instance_set_transform(cube.instance, Transform3D(basis, Vector3(place.x, place.y, place.z)));
			cube.moved = true;
		}
		// Behind the far limit of the camera, Godot would leave it out.
		const bool far = (node->center - view.eye).length() + node->size > 0.9 * eye.far;
		if (far != cube.far) {
			cube.far = far;
			server->instance_set_ignore_culling(cube.instance, far);
		}
		if (!cube.visible) {
			cube.visible = true;
			server->instance_set_visible(cube.instance, true);
		}
	}
	for (auto &entry : cubes) {
		if (entry.second.visible && entry.second.round != round) {
			entry.second.visible = false;
			server->instance_set_visible(entry.second.instance, false);
		}
	}
}
