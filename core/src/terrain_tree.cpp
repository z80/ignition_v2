#include "ign/terrain_tree.hpp"

#include <algorithm>

namespace ign {

TerrainNode::~TerrainNode() {
	if (job) {
		job->cancelled = true;
	}
}

TerrainTree::TerrainTree(std::shared_ptr<const Terrain> terrain_, std::shared_ptr<Workers> workers_) :
		terrain(std::move(terrain_)), workers(std::move(workers_)) {
	// Edge lengths are powers of two, so all positions are exact.
	double size = 1.0;
	while (size < 2.05 * (terrain->radius + terrain->highest())) {
		size *= 2.0;
	}
	root = make(Vec3(), size, 0, terrain->highest());
	root->nothing = false;
}

TerrainTree::~TerrainTree() {
	remove_children(*root);
	if (removed) {
		removed(*root);
	}
}

std::unique_ptr<TerrainNode> TerrainTree::make(const Vec3 &center, double size, int level, double highest) {
	auto node = std::make_unique<TerrainNode>();
	node->center = center;
	node->size = size;
	node->level = level;
	node->id = next_id++;
	node->highest = highest;
	node->nothing = has_nothing(center, size);
	return node;
}

bool TerrainTree::has_nothing(const Vec3 &center, double size) const {
	const double half_diagonal = 0.8660254 * size, r = center.length();
	// First the quick question, then the exact one.
	if (r - half_diagonal > terrain->radius + terrain->highest() || r + half_diagonal < terrain->radius + terrain->lowest()) {
		return true;
	}
	if (size < 0.5 * terrain->radius && !terrain->has_overhangs(center, half_diagonal)) {
		const double detail = 0.5 * size / TerrainMesh::cells;
		if (!terrain->has_cliffs(center, half_diagonal)) {
			const double margin = terrain->shape.enabled() ? 3.0 : 2.0;
			return std::abs(terrain->value(terrain->collect(center, 0.0, detail), center)) > margin * half_diagonal;
		}
		// Near a cliff the ground may be much closer than the value says: look at 27 smaller cubes.
		const Terrain::Region region = terrain->collect(center, half_diagonal, detail);
		for (int k = 0; k < 27; ++k) {
			const Vec3 part = center + Vec3(k % 3 - 1, k / 3 % 3 - 1, k / 9 - 1) * (size / 3.0);
			if (std::abs(terrain->value(region, part)) < 8.0 * half_diagonal / 3.0) {
				return false;
			}
		}
		return true;
	}
	return false;
}

void TerrainTree::change(std::shared_ptr<const Terrain> terrain_, const std::vector<Area> &areas) {
	terrain = std::move(terrain_);
	mark(*root, areas);
}

void TerrainTree::mark(TerrainNode &node, const std::vector<Area> &areas) {
	const double half_diagonal = 0.8660254 * node.size, r = node.center.length();
	bool touched = r < half_diagonal * 1.02;
	if (!touched) {
		// Seen from the centre of the planet, so that the height does not matter. The ball around the cube
		// covers this angle, and on the sphere a circle of this radius.
		const double sine = half_diagonal * 1.02 / r, chord = terrain->radius * std::sqrt(2.0 - 2.0 * std::sqrt(1.0 - sine * sine));
		const Vec3 on_sphere = node.center * (terrain->radius / r);
		touched = std::any_of(areas.begin(), areas.end(), [&](const Area &area) { return (on_sphere - area.center).length() < area.reach + chord; });
	}
	if (!touched) {
		return;
	}
	node.highest = terrain->highest();
	if (node.job) {
		node.job->cancelled = true;
		node.job.reset();
		working.erase(std::remove(working.begin(), working.end(), &node), working.end());
	}
	if (node.level > 0 && node.nothing) {
		node.nothing = has_nothing(node.center, node.size);
		node.was_nothing = !node.nothing;
		node.ready = false;
	}
	node.stale = node.ready;
	for (auto &child : node.children) {
		if (child) {
			mark(*child, areas);
		}
	}
}

void TerrainTree::remove_children(TerrainNode &node) {
	for (auto &child : node.children) {
		if (child) {
			remove_children(*child);
			if (removed) {
				removed(*child);
			}
			working.erase(std::remove(working.begin(), working.end(), child.get()), working.end());
			child.reset();
		}
	}
}

bool TerrainTree::below_horizon(const TerrainNode &node) const {
	const double lowest = terrain->radius + std::max(terrain->lowest(), std::min(view.sea, 0.0));
	const double d = view.eye.length();
	if (d <= lowest) {
		return false;
	}
	const double r = node.center.length(), half = 0.8660254 * node.size;
	if (r <= half) {
		return false;
	}
	const double top = std::min(r + half, terrain->radius + node.highest);
	const double reach = std::acos(lowest / d) + (top > lowest ? std::acos(lowest / top) : 0.0) + std::asin(half / r);
	const double angle = std::acos(std::clamp(node.center.dot(view.eye) / (r * d), -1.0, 1.0));
	return angle > reach;
}

bool TerrainTree::wants_split(TerrainNode &node) const {
	const double half = 0.5 * node.size;
	const Vec3 beside = view.eye - node.center;
	const Vec3 outside(std::max(std::abs(beside.x) - half, 0.0), std::max(std::abs(beside.y) - half, 0.0), std::max(std::abs(beside.z) - half, 0.0));
	node.distance = outside.length();
	const double cell = node.size / TerrainMesh::cells;
	if (cell <= view.smallest_cell * 1.001) {
		return false;
	}
	double pixels = cell / std::max(node.distance, 1.0) * view.pixels_per_radian;
	if (node.children[0]) {
		pixels *= 1.2; // Do not change back and forth at the limit.
	}
	if (node.highest < view.sea) {
		pixels *= 0.25; // Only seen through water.
	}
	return pixels > view.pixels_per_cell && !below_horizon(node);
}

void TerrainTree::want(TerrainNode &node) {
	if ((!node.ready || node.stale) && node.wanted != round) {
		node.wanted = round;
		missing.push_back(&node);
	}
}

// Draws what is there, if it covers the node completely.
bool TerrainTree::show_children(TerrainNode &node) {
	if (!node.children[0]) {
		return false;
	}
	const size_t mark = drawn.size();
	for (auto &child : node.children) {
		if (child->nothing || child->was_nothing) {
			continue;
		}
		if (child->ready) {
			drawn.push_back(child.get());
		} else if (!show_children(*child)) {
			drawn.resize(mark);
			return false;
		}
	}
	return true;
}

// Adds what is to be drawn for this node. False if there is nothing yet that covers it.
bool TerrainTree::select(TerrainNode &node) {
	if (node.nothing) {
		return true;
	}
	if (node.was_nothing) {
		want(node);
		return true; // Nothing is missing in the old picture.
	}
	if (wants_split(node) && (node.children[0] || --splits_left > 0)) {
		if (!node.children[0]) {
			const double quarter = 0.25 * node.size;
			for (int k = 0; k < 8; ++k) {
				const Vec3 way((k & 1) ? quarter : -quarter, (k & 2) ? quarter : -quarter, (k & 4) ? quarter : -quarter);
				node.children[k] = make(node.center + way, 0.5 * node.size, node.level + 1, node.highest);
			}
		}
		const size_t mark = drawn.size();
		bool covered = true;
		for (auto &child : node.children) {
			covered = select(*child) && covered;
		}
		if (covered) {
			return true;
		}
		drawn.resize(mark);
		want(node);
		if (node.ready) {
			drawn.push_back(&node);
		}
		return node.ready;
	}
	want(node);
	if (node.ready) {
		drawn.push_back(&node);
		remove_children(node);
		return true;
	}
	return show_children(node);
}

double TerrainTree::priority(const TerrainNode *node) const {
	// At arrival, cover the destination and the siblings needed to replace
	// each coarse ancestor. Do not queue a globe's worth of detail before them.
	if (view.arriving) {
		const auto delta = node->center - view.arrival;
		if (std::max({ std::abs(delta.x), std::abs(delta.y), std::abs(delta.z) }) <= 1.5 * node->size + 8.0) {
			return -1e12 + node->level * 1e9 + node->distance;
		}
	}
	return node->distance - 2.0 * node->size;
}

const std::vector<TerrainNode *> &TerrainTree::update(const View &view_) {
	view = view_;
	++round;
	drawn.clear();
	missing.clear();
	splits_left = 60;
	select(*root);

	// Work that is no longer needed is stopped.
	for (size_t i = working.size(); i-- > 0;) {
		if (working[i]->wanted != round && !working[i]->job->done) {
			working[i]->job->cancelled = true;
			working[i]->job.reset();
			working.erase(working.begin() + static_cast<std::ptrdiff_t>(i));
		}
	}
	// Large cubes first: they fill holes. Then what is near.
	std::sort(missing.begin(), missing.end(), [this](const TerrainNode *a, const TerrainNode *b) {
		return priority(a) < priority(b);
	});
	const size_t most = static_cast<size_t>(workers->count()) * 3;
	size_t busy = 0;
	for (const TerrainNode *node : working) {
		busy += !node->job->done;
	}
	for (TerrainNode *node : missing) {
		if (busy >= most) {
			break;
		}
		if (node->job) {
			continue;
		}
		node->job = std::make_shared<TerrainNode::Job>();
		working.push_back(node);
		++busy;
		workers->add([job = node->job, shape = terrain, center = node->center, size = node->size] {
			if (!job->cancelled) {
				job->mesh = build_terrain_mesh(*shape, center, size, &job->cancelled);
			}
			job->done = true;
		});
	}
	return drawn;
}

std::vector<TerrainNode *> TerrainTree::finished() {
	std::vector<TerrainNode *> out;
	for (TerrainNode *node : working) {
		if (node->job->done) {
			out.push_back(node);
		}
	}
	std::sort(out.begin(), out.end(), [this](const TerrainNode *a, const TerrainNode *b) {
		return priority(a) < priority(b);
	});
	return out;
}

void TerrainTree::set_ready(TerrainNode *node) {
	if (node->job->mesh.empty() && node->level > 0) {
		node->nothing = true;
		remove_children(*node);
	}
	if (!node->job->mesh.empty()) {
		// Finer meshes can rise a little above this one.
		node->highest = std::min(node->highest, node->job->mesh.highest + 0.03 * node->size);
	}
	node->ready = true;
	node->stale = false;
	node->was_nothing = false;
	node->job.reset();
	working.erase(std::remove(working.begin(), working.end(), node), working.end());
}

} // namespace ign
