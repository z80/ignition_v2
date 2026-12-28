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

Cave plan_cave(double size, double depth, double roughness, uint32_t seed) {
	Cave cave;
	Random rng(seed);
	const double run = 0.86 * std::clamp(size, 40.0, 250.0);
	cave.run = run;
	cave.drop = std::clamp(depth, 0.0, 0.13 * run); // No steeper than 1 in 5.
	cave.roughness = std::clamp(roughness, 0.0, 1.0);
	cave.seed = seed;
	const auto connect = [&](Vec3 a, Vec3 b, double r) {
		const Vec3 way = b - a;
		Vec3 middle = (a + b) * 0.5;
		middle.y = cave.floor(middle.x) + 1.2;
		const double bound = 0.52 * way.length() + r + 2.0; // Includes wall relief and rounding.
		cave.passages.push_back({ a, way, way.length_squared() > 0.0 ? 1.0 / way.length_squared() : 0.0, r, middle, bound });
	};
	const auto chamber = [&](Vec3 at) {
		connect(at, at, std::clamp(run * (0.055 + 0.025 * rng.next()), 5.0, 12.0));
	};
	const int count = std::clamp(static_cast<int>(std::round(run / 10.0)), 6, 22);
	const double phase = tau * rng.next();
	const double side = rng.next() < 0.5 ? -1.0 : 1.0;
	std::vector<Vec3> spine;
	Vec3 previous(-3.0, 0.0, 0.0);
	for (int i = 0; i <= count; ++i) {
		const double t = static_cast<double>(i) / count;
		const double bend = std::min(10.0, 0.09 * run) * std::sin(phase + t * tau * 1.3) * std::min(1.0, t * 4.0);
		const Vec3 here(run * t, 0.0, bend);
		connect(previous, here, 2.35 + 0.85 * rng.next());
		spine.push_back(here);
		previous = here;
	}
	const int fork = count / 2;
	chamber(spine[fork]);
	chamber(spine.back());
	// A side gallery returning to the spine, and one or more blind spurs.
	Vec3 last = spine[fork];
	const int end = count - 1;
	for (int i = fork; i <= end; ++i) {
		const Vec3 here = spine[i] + Vec3(0, 0, side * run * (0.21 + 0.05 * rng.next()));
		connect(last, here, 2.05 + 0.5 * rng.next());
		last = here;
	}
	connect(last, spine[end], 2.2);
	for (int i = fork; i < count; ++i) {
		if (i != fork && rng.next() > 0.22) {
			continue;
		}
		const Vec3 tip = spine[i] + Vec3(0.08 * run, 0, -side * run * (0.19 + 0.09 * rng.next()));
		const Vec3 elbow = (tip + spine[i]) * 0.5 + Vec3(0.045 * run, 0, 0);
		connect(spine[i], elbow, 2.3);
		connect(elbow, tip, 2.1);
		if (i == fork) {
			chamber(tip);
		}
	}
	return cave;
}

bool Cave::intersects(const Vec3 &center, double radius) const {
	for (const Passage &s : passages) {
		const double reach = radius + s.bound;
		if ((center - s.middle).length_squared() <= reach * reach) {
			return true;
		}
	}
	return false;
}

double Cave::distance(const Vec3 &point) const {
	const double above = point.y - floor(point.x);
	const Vec3 p(point.x, above - 1.2, point.z);
	double nearest = 10.0;
	for (const Passage &s : passages) {
		const Vec3 delta = p - s.start;
		const double t = std::clamp(delta.dot(s.way) * s.inverse_length_squared, 0.0, 1.0);
		const double d2 = (delta - s.way * t).length_squared();
		const double limit = nearest + s.radius + 0.65;
		if (limit > 0.0 && d2 < limit * limit) {
			nearest = rounded_min(nearest, std::sqrt(d2) - s.radius, 0.65);
		}
	}
	if (roughness > 0.0 && std::abs(nearest) < 3.0) {
		const double broken = noise(point * 0.43, seed) + 0.35 * noise(point * 1.23, seed + 1u);
		nearest += roughness * broken * std::clamp(above, 0.0, 1.0) * std::min(1.0, 3.0 - std::abs(nearest));
	}
	return -rounded_min(-nearest, above, 0.25);
}

} // namespace ign
