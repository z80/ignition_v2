#include "ign/cave.hpp"

#include <algorithm>

#include "ign/noise.hpp"

namespace ign {

namespace {

double rounded_min(double a, double b, double width) {
	const double h = std::max(width - std::abs(a - b), 0.0);
	return std::min(a, b) - 0.25 * h * h / width;
}

} // namespace

// A ramp from the lip, then a level gallery. All branches share the same
// floor, including where the loop rejoins the main passage.
double Cave::floor(double x) const {
	return -0.25 - drop * std::clamp(x / (0.65 * run), 0.0, 1.0);
}

bool CaveSettings::operator==(const CaveSettings &b) const {
	return complexity == b.complexity && passage_width == b.passage_width && passage_height == b.passage_height &&
			chamber_count == b.chamber_count && chamber_size == b.chamber_size && branch_probability == b.branch_probability &&
			loop_probability == b.loop_probability && winding == b.winding && maximum_slope == b.maximum_slope &&
			minimum_roof_thickness == b.minimum_roof_thickness;
}

size_t Cave::slab(double x) const {
	return static_cast<size_t>(std::clamp(x / slab_width, 0.0, static_cast<double>(slabs.size() - 1)));
}

Cave plan_cave(double size, double depth, double roughness, uint32_t seed, const CaveSettings &settings) {
	Cave cave;
	const double run = 0.86 * std::clamp(size, Cave::min_size, Cave::max_size);
	const double complexity = std::clamp(settings.complexity, 0.0, 1.0);
	const double winding = std::clamp(settings.winding, 0.0, 1.0);
	const double slope = std::tan(std::clamp(settings.maximum_slope, 0.0, 30.0) * pi / 180.0);
	const double width = std::clamp(settings.passage_width, 3.0, 20.0);
	const double height = std::clamp(settings.passage_height, 3.0, 20.0);
	cave.run = run;
	cave.drop = std::clamp(depth, 0.0, 0.65 * run * slope);
	cave.roughness = std::clamp(roughness, 0.0, 1.0);
	cave.seed = seed;
	cave.slabs.resize(1 + static_cast<size_t>(run / Cave::slab_width));
	const auto add = [&](Vec3 a, Vec3 b, double radius, double roof) {
		const Vec3 way = b - a;
		Vec3 middle = (a + b) * 0.5;
		middle.y = cave.floor(middle.x) + 0.5 * roof;
		// The floor can change across the width of a capsule too.
		const double half = 0.5 * way.length() + radius;
		const double bound = std::hypot(half, 0.5 * roof + half * slope) + 2.0;
		const size_t index = cave.passages.size();
		cave.passages.push_back({ a, way, way.length_squared() > 0.0 ? 1.0 / way.length_squared() : 0.0, radius, roof, middle, bound });
		// Include the entire distance band and smooth union, also across slab borders.
		const double pad = radius + 11.0;
		for (size_t i = cave.slab(std::min(a.x, b.x) - pad); i <= cave.slab(std::max(a.x, b.x) + pad); ++i) {
			cave.slabs[i].push_back(index);
		}
	};
	const auto connect = [&](Vec3 a, Vec3 b) { add(a, b, width * 0.5, height); };
	// Generate the spine independently: changing branches or rooms never moves the entrance.
	Random rng(seed);
	const int count = std::max(6, static_cast<int>(std::round(run / 10.0)));
	const double phase = tau * rng.next();
	const double side = rng.next() < 0.5 ? -1.0 : 1.0;
	const double bends = std::max(1.0, run / 150.0) * (0.6 + 1.4 * winding);
	std::vector<Vec3> spine;
	Vec3 previous(-3.0, 0, 0);
	for (int i = 0; i <= count; ++i) {
		const double t = static_cast<double>(i) / count;
		const double bend = std::min(10.0, 0.09 * run) * winding * 2.0 * std::sin(phase + t * tau * bends) * std::min(1.0, t * 4.0);
		const Vec3 here(run * t, 0, bend);
		connect(previous, here);
		spine.push_back(here);
		previous = here;
	}
	// Complexity controls how many opportunities there are to branch or reconnect.
	// Keep cross passages short even on kilometre-long caves.
	const int fork = count / 2;
	const double span = std::clamp(0.24 * run, width * 1.6, 55.0);
	const int galleries = static_cast<int>(std::round(complexity * std::max(2.0, run / 65.0)));
	const int start = count / 3;
	for (int i = 0; i < galleries; ++i) {
		const int from = start + (count - start) * i / galleries;
		const int to = start + (count - start) * (i + 1) / galleries;
		if (rng.next() >= settings.loop_probability) {
			continue;
		}
		Vec3 last = spine[from];
		for (int j = from; j <= to; ++j) {
			const Vec3 here = spine[j] + Vec3(0, 0, side * span * (0.9 + 0.2 * rng.next()));
			connect(last, here);
			last = here;
		}
		connect(last, spine[to]);
	}
	std::vector<Vec3> rooms = { spine.back(), spine[fork] };
	const int attempts = static_cast<int>(std::round(complexity * (count - start)));
	for (int i = 0; i < attempts; ++i) {
		const int at = start + (count - start) * i / attempts;
		Random branch(hash3(at, 19, 1, seed));
		if (branch.next() >= settings.branch_probability) {
			continue;
		}
		const Vec3 tip = spine[at] + Vec3(span * 0.3, 0, -side * span * (0.75 + 0.5 * branch.next()));
		const Vec3 elbow = (tip + spine[at]) * 0.5 + Vec3(0.2 * span, 0, 0);
		connect(spine[at], elbow);
		connect(elbow, tip);
		rooms.push_back(tip);
	}
	// When spurs run out, distribute remaining chambers over the covered spine.
	const int chambers = std::clamp(settings.chamber_count, 0, 30);
	const double diameter = std::clamp(settings.chamber_size, 5.0, 50.0);
	for (int i = 0; i < chambers; ++i) {
		Vec3 at;
		if (i < static_cast<int>(rooms.size())) {
			at = rooms[i];
		} else {
			const double t = (i - rooms.size() + 0.5) / (chambers - rooms.size());
			const double position = count * (0.4 + 0.6 * t);
			const int k = static_cast<int>(position);
			at = spine[k] + (spine[k + 1] - spine[k]) * (position - k);
		}
		add(at, at, diameter * 0.5, std::max(height, diameter * 0.6));
	}
	return cave;
}

bool Cave::intersects(const Vec3 &center, double radius) const {
	for (size_t i = slab(center.x - radius); i <= slab(center.x + radius); ++i) {
		for (size_t index : slabs[i]) {
			const Passage &s = passages[index];
			const double reach = radius + s.bound;
			if ((center - s.middle).length_squared() <= reach * reach) {
				return true;
			}
		}
	}
	return false;
}

double Cave::distance(const Vec3 &point) const {
	const double above = point.y - floor(point.x);
	const Vec3 p(point.x, 0, point.z);
	double nearest = 10.0;
	for (size_t index : slabs[slab(point.x)]) {
		const Passage &s = passages[index];
		const Vec3 delta = p - s.start;
		const double t = std::clamp(delta.dot(s.way) * s.inverse_length_squared, 0.0, 1.0);
		const double side = (delta - s.way * t).length() - s.radius;
		const double top = above - s.height;
		// Vertical sides, arched crown. Width and headroom are independent.
		const double arch = std::min(s.radius, s.height * 0.65);
		const double wall = std::min(std::max(side, top) + arch, 0.0) - arch +
				std::hypot(std::max(0.0, side + arch), std::max(0.0, top + arch));
		nearest = rounded_min(nearest, wall, 0.65);
	}
	if (roughness > 0.0 && std::abs(nearest) < 3.0) {
		const double broken = noise(point * 0.43, seed) + 0.35 * noise(point * 1.23, seed + 1u);
		nearest += roughness * std::clamp(broken, -0.85, 0.85) * std::clamp(above, 0.0, 1.0) * std::min(1.0, 3.0 - std::abs(nearest));
	}
	return -rounded_min(-nearest, above, 0.25);
}

} // namespace ign
