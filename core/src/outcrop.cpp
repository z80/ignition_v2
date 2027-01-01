#include "ign/terrain.hpp"

#include <algorithm>
#include <cmath>

#include "ign/noise.hpp"

namespace ign {

// Immutable in a finished Terrain. Both moons use the same cut planes for a given seed.
struct RockFormation {
	struct Plane {
		Vec3 normal;
		double offset;
	};
	std::array<Plane, 14> faces;
	std::array<Plane, 3> joints;
	Vec3 half, downhill;
	double centre, scale, blend, rounding, grade;
};

namespace {

double smooth(double lo, double hi, double x) {
	const double t = std::clamp((x - lo) / (hi - lo), 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}

RockFormation::Plane plane(Vec3 axis, double offset, Vec3 half) {
	// Turn a cut in the unit ball into a metric plane, even for long, thin slabs.
	const Vec3 n(axis.x / half.x, axis.y / half.y, axis.z / half.z);
	return { n.normalized(), offset * axis.length() / n.length() };
}

} // namespace

double Terrain::Region::Placed::rock_blend() const { return rock->blend; }

double Terrain::Region::Placed::rock_distance(const Vec3 &point, double radius) const {
	const auto &block = *rock;
	Vec3 q = local(point, radius);
	q.y -= block.centre;
	const Vec3 a = block.half;
	const double box = std::max({ std::abs(q.x) - a.x, std::abs(q.y) - a.y, std::abs(q.z) - a.z });
	if (box > 0.4 * block.scale) {
		return box - 0.1 * block.scale;
	}
	const Vec3 unit(q.x / a.x, q.y / a.y, q.z / a.z);
	double d = (unit.length() - 1.0) * block.scale;
	for (const auto &face : block.faces) {
		const double edge = q.dot(face.normal) - face.offset;
		const double same = std::max(0.0, block.rounding - std::abs(edge - d));
		d = std::max(d, edge) + 0.25 * same * same / block.rounding;
	}
	// Short, tapering breaks. Cap their depth so even a fresh joint leaves a solid core.
	const double worn = stamp.weathering;
	const double scale = block.scale;
	const double warp = noise(unit * 3.1, stamp.seed + 8u);
	const double chips = noise(unit * 7.4, stamp.seed + 9u);
	d += scale * stamp.roughness * (1.0 - 0.75 * worn) *
			(0.105 * warp + 0.047 * chips + 0.018 * noise(unit * 16.0, stamp.seed + 10u));
	const double taper = smooth(-0.35, 0.65, unit.y + 0.7 * warp);
	double opening = 0.0;
	for (const auto &joint : block.joints) {
		const double gap = std::abs(q.dot(joint.normal) - joint.offset + (0.085 * warp + 0.024 * chips) * scale);
		opening = std::max(opening, (0.036 + 0.088 * taper) * scale - 1.25 * gap);
	}
	d += opening * stamp.fracture * (1.0 - 0.8 * worn);
	// Join continuously to the cheap distance bound outside the narrow band.
	return std::max(box - 0.1 * scale, std::min(d, 0.3 * scale));
}

Terrain::Region::Placed Terrain::prepare_rock(const TerrainStamp &source) const {
	Region::Placed out{};
	auto &s = out.stamp;
	s = source;
	s.direction = s.direction.normalized();
	if (s.size <= 0.0 || s.height <= 0.0 || s.direction.length_squared() < 0.5) {
		return out;
	}
	s.fracture = std::clamp(s.fracture, 0.0, 1.0);
	s.weathering = std::clamp(s.weathering, 0.0, 1.0);
	s.roughness = std::clamp(s.roughness, 0.0, 1.0);
	s.debris_density = std::clamp(s.debris_density, 0.0, 1.0);
	const Vec3 anchor = s.direction;
	const Vec3 axis = anchor.any_perpendicular(), other = anchor.cross(axis);
	const double span = std::min(s.size, s.height);
	const double reach = 2.0 * s.size + s.height;
	const double clearance = std::max(reach, 3.0 * s.size + 3.0);
	Random placement(s.seed + 281u);
	double best = -1e30;
	Vec3 gradient;
	double hollow = 0.0;
	// Evaluate on the finished host below this stamp (including trenches and infill),
	// before adding the block. A fixed site goes through the same clearance checks.
	for (int i = 0; i < (s.search_radius > 0.0 ? 20 : 1); ++i) {
		const double bearing = placement.next() * tau;
		const double offset = i == 0 ? 0.0 : std::sqrt(placement.next()) * s.search_radius;
		const Vec3 up = (anchor * radius + (axis * std::cos(bearing) + other * std::sin(bearing)) * offset).normalized();
		const auto overlaps = [&](const Vec3 &direction, double width) {
			return (direction - up).length() * radius < width + clearance;
		};
		if (std::any_of(rock_reserves.begin(), rock_reserves.end(), [&](const Reserve &r) { return overlaps(r.direction, r.radius); }) ||
				std::any_of(stamps.begin(), stamps.end(), [&](const TerrainStamp &t) { return t.keeps_free && overlaps(t.direction, t.size); }) ||
				std::any_of(prepared.begin(), prepared.end(), [&](const Region::Placed &p) { return p.rock && overlaps(p.stamp.direction, p.stamp.size); })) {
			continue;
		}
		const Vec3 east = std::abs(up.y) < 0.99999 ? Vec3(0, 1, 0).cross(up).normalized() : Vec3(1, 0, 0);
		const Vec3 north = up.cross(east);
		const double base = ground(up);
		const double step = 0.75 * s.size;
		const auto delta = [&](Vec3 v) { return ground(up * (radius + base) + v * step) - base; };
		const double e = delta(east), w = delta(-east), n = delta(north), south = delta(-north);
		const Vec3 slope = (east * (e - w) + north * (n - south)) / (2.0 * step);
		const double basin = (e + w + n + south) / (4.0 * step);
		const double wanted = 0.55 - 0.45 * s.weathering;
		const double score = -std::abs(slope.length() - wanted) + basin * (s.weathering - 0.5) - 0.04 * std::abs(basin);
		if (score > best) {
			best = score;
			s.direction = up;
			out.east = east * std::cos(s.turn) + north * std::sin(s.turn);
			out.north = up.cross(out.east);
			out.base = base;
			gradient = slope;
			hollow = basin;
		}
	}
	if (best == -1e30) {
		return out; // All candidate footprints are reserved. No rock or debris.
	}
	auto block = std::make_shared<RockFormation>();
	block->half = Vec3(s.size, 0.5 * s.height, s.size * std::clamp(s.breadth, 0.2, 1.0));
	block->scale = std::min(block->half.y, block->half.z);
	block->grade = gradient.length();
	block->downhill = -gradient.normalized();
	// Sediment fills hollows. Bare slopes reveal more rock. Never lift its foot clear.
	const double cover = std::clamp(s.burial + 0.25 * hollow - 0.09 * block->grade - s.raise / s.height, 0.2, 0.8);
	block->centre = (0.5 - cover) * s.height;
	block->blend = std::min(0.29 * block->scale, (0.065 + 0.43 * s.weathering * cover) * span);
	block->rounding = (0.035 + 0.28 * s.weathering) * block->scale;
	Random random(s.seed);
	for (size_t i = 0; i < block->faces.size(); ++i) {
		const double angle = i * 2.39996323 + 0.62 * random.next();
		const double tilt = i < 7 ? random.next() - 0.62 : 0.42 + 1.45 * random.next();
		block->faces[i] = plane({ std::cos(angle), tilt, std::sin(angle) }, 0.68 + 0.24 * random.next() + 0.12 * s.weathering, block->half);
	}
	for (auto &joint : block->joints) {
		const double angle = tau * random.next();
		const double tilt = random.next() - 0.5;
		joint = plane({ std::cos(angle), tilt, std::sin(angle) }, 1.05 * random.next() - 0.52, block->half);
	}
	out.rock = block;
	out.reach = reach * std::max(1.0, radius / std::max(radius + out.base - s.height, 1.0));
	return out;
}

bool Terrain::same_rocks(const Terrain &other) const {
	// with_dug shares immutable formations. A new survey can move even an unchanged stamp.
	const auto rock = [](const auto &p) { return bool(p.rock); };
	auto left = prepared.begin();
	auto right = other.prepared.begin();
	for (;;) {
		left = std::find_if(left, prepared.end(), rock);
		right = std::find_if(right, other.prepared.end(), rock);
		if (left == prepared.end() || right == other.prepared.end()) {
			return left == prepared.end() && right == other.prepared.end();
		}
		if (left->rock != right->rock) {
			return false;
		}
		++left;
		++right;
	}
}

bool Terrain::near_debris(const Vec3 &on_sphere, double reach) const {
	for (const auto &p : prepared) {
		if (p.rock && p.stamp.debris_density > 0.0 && (on_sphere - p.stamp.direction * radius).length() <= reach + 3.0 * p.stamp.size) {
			return true;
		}
	}
	return false;
}

double Terrain::debris_at(const Vec3 &direction) const {
	double density = 0.0;
	for (const auto &p : prepared) {
		if (!p.rock || p.stamp.debris_density <= 0.0) {
			continue;
		}
		const Vec3 offset = (direction - p.stamp.direction) * (radius / p.stamp.size);
		const double distance = offset.length();
		if (distance >= 3.0) {
			continue;
		}
		const double downhill = offset.normalized().dot(p.rock->downhill);
		const double bias = smooth(0.0, 0.42, p.rock->grade);
		const double fan = 0.65 + bias * (0.5 * downhill - 0.15);
		const double patch = std::clamp(0.72 + noise(offset * 2.5, p.stamp.seed + 22u), 0.0, 1.0);
		const double skirt = smooth(0.52, 0.96, distance) * smooth(3.0, 1.0, distance);
		density = std::max(density, p.stamp.debris_density * skirt * fan * patch);
	}
	return density;
}

} // namespace ign
