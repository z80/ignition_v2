#include "ign/terrain.hpp"

#include <algorithm>
#include <iterator>
#include <map>
#include <mutex>

#include "ign/noise.hpp"

namespace ign {

namespace {

using Kind = TerrainStamp::Kind;
constexpr double max_crater_lip = 0.16; // Fraction of the excavation depth for a terraced crater.

double smooth(double from, double to, double x) {
	const double t = std::clamp((x - from) / (to - from), 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}
double mix(double a, double b, double t) { return a + (b - a) * t; }
// Minimum with a rounded edge of the width k; exact minimum farther away.
double smooth_min(double a, double b, double k) {
	const double h = std::max(k - std::abs(a - b), 0.0) / k;
	return std::min(a, b) - h * h * k * 0.25;
}

// Broken rock, about -1 to 1.
double broken(const Vec3 &p, uint32_t seed) {
	return 0.55 * noise(p, seed) + 0.3 * noise(p * 2.3, seed + 1u) + 0.2 * noise(p * 5.1, seed + 2u);
}

bool is_three_dimensional(Kind kind) { return kind == Kind::Cave || kind == Kind::Arch || kind == Kind::Outcrop; }

double reach_of(const TerrainStamp &s) {
	switch (s.kind) {
		case Kind::Crater:
			return 2.0 * s.size;
		case Kind::TerracedCrater:
			return 1.35 * s.size;
		case Kind::Cave:
			return 1.2 * std::clamp(s.size, Cave::min_size, Cave::max_size) + 32.0;
		case Kind::Arch:
			return 1.3 * s.size + std::abs(s.height);
		case Kind::Outcrop:
			return 2.0 * s.size + std::abs(s.height);
		default:
			return s.size;
	}
}

// Height of a crater relative to its depth, over the distance from the centre in radii.
// Bowl, raised rim, and a cover of thrown out material that ends at 2.
double crater(double u) {
	constexpr double rim = 0.22;
	if (u >= 2.0) {
		return 0.0;
	}
	const double outside = rim * std::pow(1.0 - (std::max(u, 1.0) - 1.0), 3.0);
	const double bowl = u < 1.0 ? (1.0 + rim) * (u * u * (1.5 - 0.5 * u * u * u) - 1.0) : 0.0;
	return bowl + outside;
}

// A plan takes about a millisecond, and the same ones are needed again and again.
std::shared_ptr<const Village> remember_village(double size, uint32_t seed) {
	static std::mutex mutex;
	static std::map<std::pair<double, uint32_t>, std::shared_ptr<const Village>> known;
	const std::lock_guard<std::mutex> lock(mutex);
	std::shared_ptr<const Village> &out = known[{ size, seed }];
	if (!out) {
		out = std::make_shared<Village>(plan_village(size, seed));
	}
	return out;
}

// So much of the hills is left under a village, between them and level ground.
constexpr double hills_in_village = 0.2;

// A track winds from one end to the other. In parts of half its length; `along` from -1 to 1.
double track(const TerrainStamp &s, double along) {
	const double k = 1.0 - along * along;
	return 0.35 * s.roughness * k * (noise(Vec3(along * 1.6, 0.37, 0.0), s.seed) + 0.4 * noise(Vec3(along * 4.3, 0.71, 0.0), s.seed + 1u));
}

// Height of a volcano relative to its rim, over the distance from the centre in radii.
constexpr double crater_of_volcano = 0.13;
double volcano(double u) {
	const auto cone = [](double x) {
		const double k = std::max(1.0 - x, 0.0);
		return 0.6 * k * k + 0.4 * k * k * k * std::sqrt(k);
	};
	const double side = cone(std::max(u, crater_of_volcano)) / cone(crater_of_volcano);
	return side - 0.34 * smooth(1.0, 0.45, u / crater_of_volcano); // The floor of the crater is flat.
}

// A shallow summit, long flanks and a scalloped cliff above the outer apron.
// Distances and drops in the overlapping calderas are fractions of stamp size and height.
double shield_volcano(const TerrainStamp &s, const Vec3 &at, double u) {
	const double rough = s.roughness;
	const double bend = rough * (0.26 * noise(at * 2.6, s.seed) + 0.06 * noise(at * 11.0, s.seed + 1u));
	const double d = u + bend * smooth(0.1, 0.8, u);
	const double slope = smooth(0.08, 1.1, d);
	// In places landslides have breached the escarpment and spread over the apron.
	const double cliff = smooth(0.91, 0.86, d + 0.055 * rough * broken(at * 20.0, s.seed + 2u));
	const double slide = smooth(-0.05, 0.28, noise(at * 4.0, s.seed + 9u)) * std::min(2.2 * rough, 1.0);
	const double edge_profile = mix(cliff, smooth(1.0, 0.64, d), slide);
	const double flank = (1.0 - 0.85 * slope) * mix(0.24, 1.0, edge_profile);
	double drop = 0.0;
	if (u < 0.21) {
		struct Pit { double x, y, radius, depth; };
		constexpr Pit pits[] = {
			{ -0.038, 0.028, 0.106, 0.125 }, { 0.057, -0.016, 0.080, 0.19 }, { -0.011, -0.080, 0.058, 0.092 },
			{ 0.083, 0.062, 0.053, 0.075 }, { -0.110, -0.036, 0.047, 0.063 }, { 0.012, 0.016, 0.046, 0.225 }
		};
		const double edge = 0.008 * rough * noise(at * 47.0, s.seed + 3u);
		for (const Pit &pit : pits) {
			const double r = std::hypot(at.x - pit.x, at.z - pit.y) + edge;
			drop = std::max(drop, pit.depth * smooth(pit.radius, pit.radius * 0.69, r));
		}
	}
	return (flank - drop) * smooth(1.0, 0.89, u);
}

// Angle around a stamp as a point on a circle, so that noise has no seam.
Vec3 around(const Vec3 &beside, const Vec3 &up, double u, double often, double along) {
	const Vec3 east = std::abs(up.y) < 0.99999 ? Vec3(0, 1, 0).cross(up).normalized() : Vec3(1, 0, 0);
	const Vec3 north = up.cross(east);
	const double x = beside.dot(east), y = beside.dot(north), far = std::max(std::hypot(x, y), 1e-9);
	return Vec3(x / far * often, y / far * often, u * along);
}

// Depth of a canyon over the distance from its middle in half widths: layers of hard and soft rock of different
// thickness, a flat bottom, and the bed of a river that is gone. `uneven`, -1 to 1: changes from place to place.
double canyon_wall(double x, double uneven) {
	double t = std::clamp((1.0 - x) / 0.64, 0.0, 1.0);
	t = std::clamp(t + 0.16 * uneven * 4.0 * t * (1.0 - t), 0.0, 1.0);
	// Where each layer begins, how deep it lies, and how much of it is a cliff.
	constexpr double from[] = { 0.0, 0.34, 0.53, 0.84, 1.0 }, depth[] = { 0.0, 0.40, 0.55, 0.90, 1.0 }, cliff[] = { 0.62, 0.40, 0.66, 0.95 };
	int k = 0;
	while (k < 3 && t > from[k + 1]) {
		++k;
	}
	const double part = (t - from[k]) / (from[k + 1] - from[k]);
	const double terrace = mix(depth[k], depth[k + 1], smooth(1.0 - cliff[k], 1.0, part));
	// In some places the layers have crumbled into one slope.
	const double kept = std::clamp(0.62 + 0.55 * uneven, 0.15, 0.95);
	return mix(smooth(0.0, 1.0, t), terrace, kept) * 0.96 + 0.04 * smooth(0.34, 0.06, x);
}

double layer_height(const TerrainLayer &layer, const Vec3 &on_ground, double before, double detail) {
	double weight = smooth(layer.lowest - layer.fade, layer.lowest, before) * smooth(layer.highest + layer.fade, layer.highest, before);
	if (weight <= 0.0) {
		return 0.0;
	}
	if (layer.coverage < 1.0) {
		// The noise lies between -0.35 and 0.35 for about 80 % of the places.
		const double patch = noise(on_ground * (1.0 / layer.patch_size), layer.seed ^ 0x5bd1e995u) +
				0.35 * noise(on_ground * (3.1 / layer.patch_size), layer.seed ^ 0x1b873593u);
		const double limit = mix(0.62, -0.62, layer.coverage);
		weight *= smooth(limit - 0.09, limit + 0.09, patch);
		if (weight <= 0.0) {
			return 0.0;
		}
	}
	if (layer.shape == TerrainLayer::Shape::Level) {
		return weight * layer.height;
	}
	Vec3 q = on_ground * (1.0 / layer.wavelength);
	if (layer.warp > 0.0) {
		q += Vec3(noise(q * 0.7, layer.seed + 101u), noise(q * 0.7, layer.seed + 202u), noise(q * 0.7, layer.seed + 303u)) * layer.warp;
	}
	double sum = 0.0, all = 0.0, strength = 1.0, wavelength = layer.wavelength, carry = 1.0;
	uint32_t seed = layer.seed;
	const double smallest = std::max(layer.finest, 0.01);
	const bool ridges = layer.shape == TerrainLayer::Shape::Ridges;
	Vec3 where[4];
	uint32_t seeds[4];
	float values[4];
	for (int octave = 0; octave == 0 || (wavelength >= smallest && strength > 1e-5); ++octave) {
		// The last forms fade in, so nearer views add detail without a step.
		const double visible = detail > 0.0 ? std::clamp(wavelength / (2.0 * detail) - 1.0, 0.0, 1.0) : 1.0;
		if (visible > 0.0 && octave % 4 == 0) {
			for (int k = 0; k < 4; ++k) {
				where[k] = q;
				seeds[k] = seed;
				q = q * 2.0;
				seed = seed * 1664525u + 1013904223u;
			}
			noise4(where, seeds, values);
		}
		const double n = visible > 0.0 ? std::clamp(1.25 * values[octave % 4], -1.0, 1.0) : 0.0;
		all += strength;
		if (ridges) {
			// Fine ridges grow on high ground; valleys stay smooth.
			double r = 1.0 - std::abs(n);
			r = r * r * carry;
			sum += strength * mix(0.35 * carry, r, visible);
			carry = mix(0.56 * carry, std::clamp(r * 1.6, 0.0, 1.0), visible);
		} else if (layer.shape == TerrainLayer::Shape::Dunes) {
			sum += strength * mix(0.3, std::abs(n), visible);
		} else {
			sum += strength * visible * n;
		}
		strength *= layer.roughness;
		wavelength *= 0.5;
	}
	return weight * layer.height * sum / all;
}

} // namespace

double TerrainMask::weight(const Vec3 &direction) const {
	if (outside >= 1.0) {
		return 1.0;
	}
	double d = direction.dot(axis);
	if (irregularity > 0.0 && d > outer_cos - irregularity && d < inner_cos + irregularity) {
		// The same coastline for all layers and rules, at every level of detail.
		const double shift = noise(direction * 4.0, 781u) + 0.35 * noise(direction * 13.0, 782u);
		d += irregularity * std::clamp(shift, -1.0, 1.0);
	}
	return mix(outside, 1.0, smooth(outer_cos, inner_cos, d));
}

double BodyShape::radial(const Vec3 &unit) const {
	const double c = std::cos(longitude), s = std::sin(longitude);
	const Vec3 local(c * unit.x - s * unit.z, unit.y, s * unit.x + c * unit.z);
	const Vec3 scaled(local.x / axes.x, local.y / axes.y, local.z / axes.z);
	double r = 1.0 / scaled.length();
	if (distortion > 0.0) {
		// Low frequencies only. Never filter the silhouette away at coarse mesh levels.
		const double n = 0.74 * noise(local * 1.13, seed) + 0.26 * noise(local * 2.4, seed + 1u);
		r += distortion * std::clamp(1.6 * n, -1.0, 1.0);
	}
	for (const Face &face : faces) {
		const double facing = unit.dot(face.normal);
		if (facing > 0.0 && facing * (r + face.blend) > face.distance) {
			const double limit = face.distance / facing;
			r = face.blend > 0.0 ? smooth_min(r, limit, face.blend) : std::min(r, limit);
		}
	}
	return r;
}

double Terrain::layers_height(const Vec3 &direction, double detail) const {
	const Vec3 on_ground = direction * radius;
	double h = shape.enabled() && direction.length_squared() > 0.0 ? shape.radial(direction) - radius : 0.0;
	for (const TerrainLayer &layer : layers) {
		const double weight = layer.mask.weight(direction);
		if (weight > 0.0) {
			h += weight * layer_height(layer, on_ground, h, detail);
		}
	}
	return h;
}

const std::array<Village::Point, SettlementPlane::sample_count> &SettlementPlane::unit_offsets() {
	static const auto offsets = [] {
		std::array<Village::Point, sample_count> points{};
		int next = 1;
		for (int ring = 1; ring <= 3; ++ring) {
			const double distance = ring / 3.0;
			for (int i = 0; i < 4 * ring; ++i) {
				const double angle = tau * i / (8 * ring);
				const double x = distance * std::cos(angle), y = distance * std::sin(angle);
				points[next++] = { x, y };
				points[next++] = { -x, -y };
			}
		}
		return points;
	}();
	return offsets;
}

std::optional<SettlementPlane> SettlementPlane::fit(const Heights &heights, double patch_radius, double water_level) {
	if (!(patch_radius > 0.0) || !std::isfinite(patch_radius) || !std::isfinite(water_level)) {
		return std::nullopt;
	}
	const auto &offsets = unit_offsets();
	SettlementPlane result;
	result.centre = heights[0];
	double lowest = result.centre;
	// Symmetric rings give zero mean x and y and zero cross moment. Fit radial
	// elevation, not Cartesian height, so a level sphere has no spurious curvature.
	double sum = 0.0, xx = 0.0, yy = 0.0, xh = 0.0, yh = 0.0;
	for (int i = 0; i < sample_count; ++i) {
		if (!std::isfinite(heights[i])) {
			return std::nullopt;
		}
		const auto &p = offsets[i];
		const double delta = heights[i] - result.centre;
		sum += delta;
		xx += p.x * p.x;
		yy += p.y * p.y;
		xh += p.x * delta;
		yh += p.y * delta;
		lowest = std::min(lowest, heights[i]);
	}
	result.elevation = result.centre + sum / sample_count;
	result.east_grade = xh / xx / patch_radius;
	result.north_grade = yh / yy / patch_radius;
	result.dry_clearance = lowest - water_level;
	double squared = 0.0;
	for (int i = 0; i < sample_count; ++i) {
		const auto &p = offsets[i];
		const double error = heights[i] - result.height(p.x * patch_radius, p.y * patch_radius);
		result.above = std::max(result.above, error);
		result.below = std::max(result.below, -error);
		squared += error * error;
	}
	result.rms = std::sqrt(squared / sample_count);
	if (!std::isfinite(result.rms) || !std::isfinite(result.dry_clearance) || !std::isfinite(result.grade())) {
		return std::nullopt;
	}
	return result;
}

Village::Point SettlementPlane::downhill() const {
	const double slope = grade();
	return slope > 1e-12 ? Village::Point{ -east_grade / slope, -north_grade / slope } : Village::Point{};
}

SettlementPlane::Treatment SettlementPlane::treatment(const Limits &limits) const {
	const double slope = grade();
	for (size_t i = 0; i < limits.size(); ++i) {
		if (!std::isfinite(limits[i]) || limits[i] < 0.0 || (i && limits[i] < limits[i - 1])) {
			return Reject;
		}
	}
	for (size_t i = 0; i < limits.size(); ++i) {
		if (slope <= limits[i] + 1e-12) { // Include exact boundary slopes after the fit.
			return static_cast<Treatment>(i);
		}
	}
	return Reject;
}

std::optional<SettlementPlane> Terrain::survey_settlement(const Vec3 &direction, double patch_radius, double water_level) const {
	const Vec3 up = direction.normalized();
	if (!(up.length_squared() > 0.0) || !(radius > 0.0) || !std::isfinite(radius) ||
			!(patch_radius > 0.0) || !std::isfinite(patch_radius) || !std::isfinite(water_level)) {
		return std::nullopt;
	}
	const Vec3 horizontal = Vec3(0, 1, 0).cross(up);
	const Vec3 east = horizontal.length_squared() > 1e-24 ? horizontal.normalized() : Vec3(1, 0, 0);
	const Vec3 north = up.cross(east);
	const auto &offsets = SettlementPlane::unit_offsets();
	SettlementPlane::Heights heights;
	for (size_t i = 0; i < offsets.size(); ++i) {
		const Vec3 offset = east * offsets[i].x + north * offsets[i].y;
		heights[i] = layers_height((up * radius + offset * patch_radius).normalized(), 0.0);
	}
	return SettlementPlane::fit(heights, patch_radius, water_level);
}

double ResidentialCluster::reference_height(const Village::Point &local) const {
	const double c = std::cos(turn), s = std::sin(turn);
	return plane.height(c * local.x - s * local.y, s * local.x + c * local.y);
}

double ResidentialCluster::smoothing_at(const Village::Point &local) const {
	const double distance = std::hypot(local.x, local.y);
	return smoothing * smooth(plan.built + blend_width, plan.built, distance);
}

namespace {
// Reserve the whole rear yard and its return to natural ground, including
// for houses at the edge of the residential disk. Distances are in metres.
constexpr double rear_yard = 5.0, side_yard = 3.0;
double yard_reach(const SettlementPlane &plane) {
	const double relief = 10.0 * plane.grade() + 0.5 * plane.rms;
	// A level plain has no bank to return to. Keep its minimum clearance.
	return std::clamp(6.0 + 15.0 * relief, 6.0, rear_yard + 35.0);
}
} // namespace

std::optional<ResidentialCluster> Terrain::plan_cluster(const Vec3 &direction, double residential_radius, int homes,
		bool central, uint32_t seed, std::optional<double> turn) const {
	if (turn && !std::isfinite(*turn)) {
		return std::nullopt;
	}
	const auto plane = survey_settlement(direction, residential_radius);
	if (!plane) {
		return std::nullopt;
	}
	auto plan = plan_neighbourhood(homes, residential_radius, central, seed);
	if (!plan) {
		return std::nullopt;
	}
	ResidentialCluster cluster;
	cluster.centre = direction.normalized();
	cluster.central = central;
	cluster.plane = *plane;
	// Prefer the contour. On flat terrain there is no preferred direction.
	const double contour = plane->grade() > 1e-12 ? std::atan2(-plane->east_grade, plane->north_grade) : 0.0;
	cluster.turn = turn.value_or(contour);
	cluster.blend_width = yard_reach(*plane);
	// Provisional patch smoothing only. Keep terraces local on steep ground.
	static constexpr double strengths[] = { 0.10, 0.35, 0.45, 0.25, 0.15, 0.0 };
	cluster.smoothing = strengths[plane->treatment()];
	cluster.plan = std::move(*plan);
	return cluster;
}

namespace {

using PlotPoint = Village::Point;
using PlotHouse = Village::House;
constexpr double landing = PlotHouse::landing_depth;

PlotPoint plot_offset(const PlotHouse &house, double across, double forward) {
	const double c = std::cos(house.turn), s = std::sin(house.turn);
	return { house.at.x + c * across + s * forward, house.at.y + s * across - c * forward };
}

double pad_distance(const PlotHouse &h, double x, double z) {
	// Stone projects 8 cm past the walls. The corner house has two wings and a recessed door.
	if (h.kind == PlotHouse::Mill) {
		return std::hypot(x, z) - 3.5;
	}
	if (h.kind == PlotHouse::Corner) {
		return std::min(std::max(std::abs(x) - 5.28, std::abs(z + 1.2) - 3.48),
				std::max(std::abs(x + 2.6) - 2.68, std::abs(z - 1.2) - 3.28));
	}
	return std::max(std::abs(x) - h.half_x - 0.08, std::abs(z) - h.half_y - 0.08);
}

double approach(const PlotHouse &h, const ResidentialPlot &plot, const PlotPoint &street, PlotPoint point, double ground) {
	if (plot.ramp) {
		const auto door = h.entrance();
		const double dx = street.x - door.x, dy = street.y - door.y;
		const double length = std::hypot(dx, dy);
		const double along = ((point.x - door.x) * dx + (point.y - door.y) * dy) / length;
		const double across = std::abs((point.x - door.x) * dy - (point.y - door.y) * dx) / length;
		const double width = mix(h.landing_half_width(), 0.60, smooth(landing, landing + 1.0, along));
		// Taper the sides at the junction, but carry the centre grade all the way
		// to the street. Opposing paths must never edit one another's endpoints.
		if (along >= length) {
			return ground;
		}
		const double end_weight = across > 1e-9 ? smooth(length, length - across, along) : 1.0;
		const double weight = smooth(-1.2, -0.55, along) * end_weight * smooth(width + 0.9, width, across);
		const double t = std::clamp((along - landing) / (length - landing), 0.0, 1.0);
		ground = mix(ground, mix(plot.base, plot.street, t), weight);
	}
	return ground;
}

} // namespace

double ResidentialCluster::plot_height(const Village::Point &point, double ground) const {
	if (plots.empty()) {
		return ground;
	}
	const size_t first = plan.ways.size() - plan.houses.size();
	// The houses on each contour lane share a single surface. Interpolate
	// elevations, never add cuts/fills: visiting the lots in reverse gives
	// the same result. Close to a foundation its own level wins exactly.
	double total = 0.0, weighted = 0.0, coverage = 0.0;
	double lane_distance = 1e30;
	const double transition = std::max(1.0, blend_width - rear_yard);
	for (size_t i = 0; i < plots.size(); ++i) {
		const auto &h = plan.houses[i];
		const auto &plot = plots[i];
		const auto &street = plan.ways[first + i].points.back();
		lane_distance = std::min(lane_distance, std::abs(point.y - street.y));
		const double dx = point.x - h.at.x, dy = point.y - h.at.y;
		if (std::abs(dx) > h.half_x + blend_width || std::abs(dy) > h.half_y + blend_width) {
			continue;
		}
		const double c = std::cos(h.turn), s = std::sin(h.turn);
		const double x = c * dx + s * dy, z = s * dx - c * dy;
		const double distance = pad_distance(h, x, z);
		if (distance <= 0.45) {
			return plot.base;
		}
		// An outer yard has room to run out across the hillside. Between
		// back-to-back rows the opposing contours instead meet in the gap.
		const double side = std::max(0.0, std::abs(x) - h.half_x - side_yard);
		const double rear = std::max(0.0, -z - h.half_y - rear_yard);
		const double front = std::max(0.0, z - h.half_y);
		const double setback = std::abs(h.at.y - street.y) - h.half_y;
		const double mask = smooth(transition, 0.0, std::sqrt(side * side + rear * rear)) *
				smooth(setback, 0.0, front);
		if (mask <= 0.0) {
			continue;
		}
		const double run = distance - 0.45;
		const double weight = mask / (run * run);
		// Allow a small crossfall instead of making a dead-flat platform.
		const double level = plot.base + std::clamp(ground - plot.base, -0.045 * run, 0.045 * run);
		coverage = std::max(coverage, mask);
		total += weight;
		weighted += weight * level;
	}
	if (total > 0.0) {
		// Keep the lane axes, cross street and the well's drainage crown intact.
		const double street = smooth(0.0, 4.0, lane_distance) * smooth(1.0, 8.0, std::abs(point.x));
		const double plaza = central ? smooth(5.0, 9.0, std::hypot(point.x, point.y)) : 1.0;
		ground = mix(ground, weighted / total, coverage * street * plaza);
	}
	// Confine the abrupt part of the grade to the solid masonry. Preserve a
	// shoulder at each house and feather the ends back into the planted slope.
	for (const auto &wall : walls) {
		const double edge = std::min(point.x - wall.a.x, wall.b.x - point.x);
		const double y = point.y - wall.a.y;
		if (edge <= 0.0 || std::abs(y) >= wall.half_gap) {
			continue;
		}
		const double delta = wall.north - wall.south;
		const double step = std::copysign(std::min(wall.max_step, std::abs(delta) * 0.64), delta);
		const double along = std::clamp((std::abs(y) - wall.half_width) / (wall.half_gap - wall.half_width - wall.apron), 0.0, 1.0);
		const double shoulder = 0.5 + std::copysign(0.5 * along, y);
		const double bank = wall.south + (delta - step) * shoulder + step * smooth(-0.38, 0.38, y);
		ground = mix(ground, bank, smooth(0.0, 1.5, edge) * smooth(0.5, 1.2, wall.half_gap - std::abs(y)));
	}
	// Pin the walking routes after grading, not once per overlapping yard.
	for (size_t i = 0; i < plots.size(); ++i) {
		const auto &h = plan.houses[i];
		if (std::abs(point.x - h.at.x) < 5.0 && std::abs(point.y - h.at.y) < 15.0) {
			ground = approach(h, plots[i], plan.ways[first + i].points.back(), point, ground);
		}
	}
	return ground;
}

Vec3 ResidentialCluster::direction(Village::Point point, double radius) const {
	const Vec3 up = centre;
	const Vec3 horizontal = Vec3(0, 1, 0).cross(up);
	const Vec3 east = horizontal.length_squared() > 1e-24 ? horizontal.normalized() : Vec3(1, 0, 0);
	const Vec3 north = up.cross(east);
	const double c = std::cos(turn), s = std::sin(turn);
	const Vec3 offset = east * (point.x * c - point.y * s) + north * (point.x * s + point.y * c);
	return (up * radius + offset).normalized();
}

Village::Point ResidentialCluster::local(Vec3 up, double radius) const {
	const Vec3 horizontal = Vec3(0, 1, 0).cross(centre);
	const Vec3 east = horizontal.length_squared() > 1e-24 ? horizontal.normalized() : Vec3(1, 0, 0);
	const Vec3 x = east * std::cos(turn) + centre.cross(east) * std::sin(turn);
	const double scale = radius / up.dot(centre);
	return { up.dot(x) * scale, up.dot(centre.cross(x)) * scale };
}

double Terrain::cluster_height(const ResidentialCluster &cluster, const Village::Point &point) const {
	const double natural = layers_height(cluster.direction(point, radius), 0.0);
	double level = mix(natural, cluster.reference_height(point), cluster.smoothing_at(point));
	if (cluster.central && cluster.plan.square > 0 && !cluster.plan.houses.empty()) {
		const double r = std::hypot(point.x, point.y);
		const double square = cluster.plan.square;
		// A slight crown sheds water away from the well. Blend out before the first doors.
		level = mix(level, cluster.plane.elevation - 0.012 * r, smooth(square + 5.0, square, r));
	}
	return cluster.plot_height(point, level);
}

bool Terrain::fit_plots(ResidentialCluster &cluster, const PlotLimits &limits) const {
	if (cluster.plan.houses.empty() || cluster.plan.ways.size() < cluster.plan.houses.size() || !cluster.plots.empty()) {
		return false;
	}
	for (double value : { limits.support_margin, limits.max_burial, limits.max_cut, limits.max_fill, limits.max_path_grade, limits.dry_margin }) {
		if (!std::isfinite(value) || value < 0.0) {
			return false;
		}
	}
	if (!std::isfinite(limits.water_level)) {
		return false;
	}
	ResidentialCluster candidate = cluster;
	auto &plan = candidate.plan;
	const size_t first = plan.ways.size() - plan.houses.size();
	const double dry = limits.water_level + limits.dry_margin;
	// Check against the same local surface used for the proposal. On the final pass this
	// includes every neighbour, not just the plots that came earlier in the layout.
	const auto validate = [&](size_t i, bool final) {
		const auto &h = plan.houses[i];
		auto &plot = candidate.plots[i];
		const auto door = h.entrance();
		const auto street = plan.ways[first + i].points.back();
		const double length = std::hypot(street.x - door.x, street.y - door.y);
		const double depth = h.foundation_depth() - limits.support_margin;
		if (length <= landing || depth <= 0.0 || plot.base < dry) {
			return false;
		}
		plot.cut = plot.fill = plot.peak_grade = 0.0;
		const auto sample = [&](PlotPoint p, double &height) {
			const double before = cluster_height(cluster, p);
			height = final ? cluster_height(candidate, p) : approach(h, plot, street, p, before);
			plot.cut = std::max(plot.cut, before - height);
			plot.fill = std::max(plot.fill, height - before);
			return before >= dry && height >= dry && plot.cut <= limits.max_cut && plot.fill <= limits.max_fill;
		};
		const auto supported = [&](double x, double z) {
			double level;
			return sample(plot_offset(h, x, z), level) && level >= plot.base - std::min(depth, 0.30) &&
					level <= plot.base + std::min(0.15, limits.max_burial);
		};
		// Test both wings at their true corners as well as the interior and edge midpoints.
		const auto box = [&](double x, double z, double w, double d) {
			for (int a = -3; a <= 3; ++a) {
				for (int b = -3; b <= 3; ++b) {
					if (!supported(x + a * w / 3, z + b * d / 3)) {
						return false;
					}
				}
			}
			return true;
		};
		if (h.kind == PlotHouse::Corner) {
			if (!box(0, -1.2, 5.28, 3.48) || !box(-2.6, 1.2, 2.68, 3.28)) {
				return false;
			}
		} else if (h.kind == PlotHouse::Mill) {
			if (!supported(0, 0)) {
				return false;
			}
			for (int k = 0; k < 12; ++k) {
				const double angle = tau * k / 12;
				if (!supported(3.5 * std::cos(angle), 3.5 * std::sin(angle))) {
					return false;
				}
			}
		} else if (!box(0, 0, h.half_x + 0.08, h.half_y + 0.08)) {
			return false;
		}
		// Step bearing and local grade, not merely the average grade at the endpoints.
		const int steps = static_cast<int>(std::ceil(length / 0.2));
		double previous = 0.0;
		for (int k = 0; k <= steps; ++k) {
			const double t = double(k) / steps;
			const PlotPoint p{ mix(door.x, street.x, t), mix(door.y, street.y, t) };
			double level;
			if (!sample(p, level)) {
				return false;
			}
			if (k > 0) {
				plot.peak_grade = std::max(plot.peak_grade, std::abs(level - previous) * steps / length);
			}
			previous = level;
		}
		// Check the whole landing in the facade frame, even for an ungraded lot.
		for (double forward : { 0.0, 0.95, 1.37, landing }) {
			for (int k = -2; k <= 2; ++k) {
				const double side = h.landing_half_width() * k / 2;
				const auto p = plot_offset(h, side, forward);
				double step;
				if (!sample({ door.x + p.x - h.at.x, door.y + p.y - h.at.y }, step) || std::abs(step - plot.base) > 0.002) {
					return false;
				}
			}
		}
		return plot.peak_grade <= limits.max_path_grade + 1e-9 && std::abs(previous - plot.street) < 1e-6;
	};
	for (size_t i = 0; i < plan.houses.size(); ++i) {
		auto &path = plan.ways[first + i].points;
		if (path.size() != 2) {
			return false;
		}
		const auto original = plan.houses[i];
		auto &h = plan.houses[i];
		const auto street = path.back();
		const double street_height = cluster_height(cluster, street);
		candidate.plots.emplace_back();
		auto &plot = candidate.plots.back();
		bool fitted = false;
		// Try a better setback before accepting a deep cut or fill.
		double best_cost = 1e30;
		ResidentialPlot best_plot;
		PlotHouse best_house;
		for (int mode = 0; mode < 3 && !fitted; ++mode) {
			for (double shift : { 0.0, -0.75, 0.75, -1.5, 1.5 }) {
				h.at = plot_offset(original, 0, -shift);
				if (std::hypot(std::abs(h.at.x) + h.half_x, std::abs(h.at.y) + h.half_y) > plan.built) {
					continue;
				}
				const bool blocked = std::any_of(plan.houses.begin(), plan.houses.end(), [&](const PlotHouse &other) {
					return &h != &other && std::abs(h.at.x - other.at.x) < h.half_x + other.half_x + 3.0 &&
							std::abs(h.at.y - other.at.y) < h.half_y + other.half_y + 3.0;
				});
				if (blocked) {
					continue;
				}
				path.front() = h.entrance();
				const double length = std::hypot(street.x - path.front().x, street.y - path.front().y);
				if (length < 4.5) {
					continue;
				}
				plot.shift = shift;
				plot.street = street_height;
				plot.pad = mode == 2;
				plot.ramp = mode != 0;
				plot.base = cluster_height(cluster, path.front());
				if (plot.ramp) {
					const double rise = limits.max_path_grade * (length - landing);
					plot.base = std::clamp(plot.base, street_height - rise, street_height + rise);
				}
				if (validate(i, mode == 2)) {
					const double cost = std::max(plot.cut, plot.fill) + 0.08 * std::abs(shift);
					if (cost < best_cost) {
						best_cost = cost;
						best_plot = plot;
						best_house = h;
						fitted = true;
					}
					if (mode != 2 || best_cost < 1.5) {
						break;
					}
				}
			}
		}
		if (!fitted) {
			return false;
		}
		h = best_house;
		plot = best_plot;
		path.front() = h.entrance();
	}
	for (size_t i = 0; i < plan.houses.size(); ++i) {
		if (!validate(i, true)) {
			return false;
		}
	}
	cluster = std::move(candidate);
	return true;
}

SettlementLayout Terrain::plan_settlement(const TerrainStamp &site, const SettlementSearch &settings,
		const std::vector<SettlementLayout> &reserved, const SettlementDemand *demand) const {
	using Weights = SettlementWeights;
	SettlementLayout result;
	if (site.kind != Kind::Village || !site.settlement || site.settlement->category >= Weights::Count ||
			!(radius > 0.0) || !(site.direction.length_squared() > 0.0) || !(settings.gap >= 0.0) || !(settings.max_rms >= 0.0)) {
		return result;
	}
	const auto &request = *site.settlement;
	const auto &bounds = Weights::ranges[request.category];
	if (request.clusters < bounds.min_clusters || request.clusters > bounds.max_clusters ||
			request.homes < bounds.min_homes || request.homes > bounds.max_homes) {
		return result;
	}
	result.demand = demand ? *demand : plan_demands({ site }).front();
	const TerrainScatter *rule = site.settlement_rule >= 0 && size_t(site.settlement_rule) < scatters.size() ? &scatters[site.settlement_rule] : nullptr;
	const int centres = request.fixed ? 1 : 1 + std::clamp(settings.centre_retries, 0, 16);
	const int satellites = std::clamp(settings.satellite_attempts, 1, 48);
	const int orientations = std::clamp(settings.orientations, 1, 6);
	const Vec3 origin = site.direction.normalized();
	const Vec3 axis = origin.any_perpendicular(), other = origin.cross(axis);
	const double phase = tau * Random(hash3(3, 0, 1, site.seed)).next();
	const auto offset = [&](Vec3 from, double angle, double distance) {
		return (from * radius + (axis * std::cos(angle) + other * std::sin(angle)) * distance).normalized();
	};
	const auto distance = [&](const Vec3 &a, const Vec3 &b) { return (a - b).length() * radius; };
	const auto clear = [&](const Vec3 &at, double reach) {
		if (near_path(at * radius, reach)) {
			return false;
		}
		for (const auto &p : prepared) {
			const auto &s = p.stamp;
			if (s.kind == Kind::Village && s.seed == site.seed && distance(s.direction, origin) < 0.001) {
				continue; // The old single footprint of this settlement only.
			}
			if (s.kind == Kind::Track && !s.protected_site) {
				continue; // Colour-only access tracks are not solid obstructions.
			}
			const double buffer = s.keeps_free && !request.fixed ? 2500.0 : 0.0;
			if (distance(at, s.direction) < reach + p.reach + buffer) {
				return false;
			}
		}
		const auto overlaps = [&](const ResidentialCluster &c) {
			return distance(c.centre, at) < reach + c.plan.built + c.blend_width;
		};
		const auto crosses = [&](const SettlementLayout &other_layout) {
			for (const auto &road : other_layout.links) {
				if (distance(at, road.samples.front().direction) > reach + road.length + road.half_width + 1.0) {
					continue;
				}
				for (const auto &point : road.samples) {
					if (distance(at, point.direction) < reach + road.half_width + 0.5) {
						return true;
					}
				}
			}
			return false;
		};
		for (const auto &layout : reserved) {
			if (std::any_of(layout.clusters.begin(), layout.clusters.end(), overlaps) || crosses(layout)) {
				return false;
			}
		}
		return std::none_of(result.clusters.begin(), result.clusters.end(), overlaps) && !crosses(result);
	};
	auto &stats = result.attempts;
	const auto fit = [&](Vec3 at, double size, int homes, int index) {
		++stats.patches;
		const auto plane = survey_settlement(at, size, settings.plots.water_level);
		if (!plane || plane->dry_clearance < settings.plots.dry_margin) {
			++stats.wet;
			return false;
		}
		if (plane->treatment() == SettlementPlane::Reject) {
			++stats.slope;
			return false;
		}
		if (plane->rms > settings.max_rms) {
			++stats.rough;
			return false;
		}
		// If a broad shoulder would touch protected land, shorten only the
		// outer transition. Never consume the yard or the inter-site gap.
		double width = yard_reach(*plane);
		while (!clear(at, size + width + settings.gap)) {
			if (width <= rear_yard + 5.0 || plane->grade() > 0.15) {
				++stats.clearance;
				return false;
			}
			width = std::max(rear_yard + 5.0, width - 2.0);
		}
		const uint32_t seed = index == 0 ? site.seed : hash3(3, index, 11, site.seed);
		auto candidate = plan_cluster(at, size, homes, index == 0, seed);
		if (!candidate) {
			++stats.footprint;
			return false;
		}
		candidate->blend_width = width;
		const double contour = candidate->turn;
		bool fitted = false;
		for (int k = 0; k < orientations; ++k) {
			const double turns[] = { contour, site.turn, contour + pi, contour + pi / 6, contour - pi / 6, contour + pi / 2 };
			auto trial = *candidate;
			trial.turn = turns[k];
			if (fit_plots(trial, settings.plots)) {
				if (!prepare_terraces(trial)) {
					++stats.surface_failures;
					continue;
				}
				fitted = true;
				if (connect_cluster(result, std::move(trial), site, settings, reserved)) {
					return true;
				}
			}
		}
		stats.foundation += !fitted;
		return false;
	};
	// Fit the centre once per candidate; retry individual satellites before moving it.
	const auto layout = [&](int homes, int count, int span) {
		const double nominal = std::clamp(16.0 * std::sqrt(std::ceil(double(homes) / count)), 40.0, 124.0);
		for (int c = 0; c < centres; ++c) {
			result.clusters.clear();
			result.links.clear();
			const Vec3 middle = c == 0 ? origin : offset(origin, phase + c * 2.39996323, (0.20 + 0.35 * c / centres) * site.size);
			if (c && rule) {
				const double h = layers_height(middle, 0.0);
				if (h < rule->lowest || h > rule->highest || std::abs(middle.y) > std::sin(rule->farthest * pi / 180.0) ||
						(rule->mask.outside < 1.0 && Random(site.seed).next() >= rule->mask.weight(middle))) {
					continue;
				}
			}
			int moved = 0;
			for (int i = 0; i < count; ++i) {
				const int share = homes / count + (i < homes % count ? 1 : 0);
				const int tries = i == 0 ? 4 : satellites;
				for (int k = 0; k < tries; ++k) {
					const double scales[] = { 1.0, 0.90, 1.12, 0.75 };
					// A small centre needs two pairs of lots on each side of the square.
					// Keep the outer row at 30 m plus room for a long house and its setback.
					const double size = std::max(38.8, nominal * scales[k % 4]);
					Vec3 at = middle;
					if (i > 0) {
						const auto &centre = result.clusters.front();
						const double spacing = std::max(2.4 * nominal, centre.plan.built + size + 2 * centre.blend_width) + settings.gap;
						const double ring = std::max(spacing, (span - 2.0 * nominal) / (count == 2 ? 1.0 : 2.0));
						const double angle = phase + tau * (i - 1) / (count - 1) + k * 2.39996323;
						if (settings.linear && k < 4) {
							const double stride = std::max(spacing, (span - 2.0 * nominal) / (count - 1));
							at = offset(middle, phase + (i % 2 ? 0.0 : pi) + 0.12 * k, stride * ((i + 1) / 2));
						} else {
							at = offset(middle, angle, ring * (1.0 + 0.08 * (k % 4)));
						}
					}
					if (fit(at, size, share, i)) {
						moved += i > 0 && k > 0;
						break;
					}
				}
				if (int(result.clusters.size()) != i + 1) {
					break;
				}
			}
			if (int(result.clusters.size()) == count) {
				if (!with_settlements({ result })->check_surface(result, settings)) {
					++stats.surface_failures;
					continue;
				}
				result.homes = homes;
				result.moved_satellites = moved;
				result.centre_shift = distance(origin, middle);
				for (const auto &a : result.clusters) {
					for (const auto &b : result.clusters) {
						result.span = std::max(result.span, distance(a.centre, b.centre) + a.plan.built + b.plan.built);
					}
				}
				return true;
			}
		}
		result.clusters.clear();
		result.links.clear();
		return false;
	};
	for (int category = request.category; category >= 0; --category) {
		const bool original = category == request.category;
		if (!original && (request.fixed || !settings.allow_downgrade)) {
			break;
		}
		if (!original && rule && rule->settlement_weights.weights[category] <= 0.0) {
			continue;
		}
		const auto &range = Weights::ranges[category];
		const int homes = original ? request.homes : range.max_homes;
		const int count = original ? request.clusters : range.max_clusters;
		const int span = original ? request.span_m : range.max_span;
		if (layout(homes, count, span) || (homes > range.min_homes && layout(range.min_homes, count, span)) ||
				(count > range.min_clusters && layout(range.min_homes, range.min_clusters, range.min_span))) {
			result.category = static_cast<Weights::Category>(category);
			break;
		}
	}
	return result;
}

Terrain::Region::Placed Terrain::prepare(const TerrainStamp &stamp) const {
	if (stamp.kind == Kind::Outcrop) {
		return prepare_rock(stamp);
	}
	Region::Placed out;
	out.stamp = stamp;
	out.stamp.direction = stamp.direction.normalized();
	out.reach = reach_of(stamp);
	const Vec3 up = out.stamp.direction;
	const Vec3 east = std::abs(up.y) < 0.99999 ? Vec3(0, 1, 0).cross(up).normalized() : Vec3(1, 0, 0);
	const Vec3 north = up.cross(east);
	out.east = east * std::cos(stamp.turn) + north * std::sin(stamp.turn);
	out.north = up.cross(out.east);
	out.base = layers_height(up, 0.0) + stamp.raise;
	if (stamp.kind == Kind::Cave) {
		out.base = ground(up) + stamp.raise;
		const CaveSettings settings = stamp.cave_settings ? *stamp.cave_settings : CaveSettings{};
		out.cave = std::make_shared<Cave>(plan_cave(stamp.size, stamp.height, stamp.roughness, stamp.seed, settings));
	}
	if (stamp.kind == Kind::Village) {
		out.village = remember_village(stamp.size, stamp.seed);
	}
	if (stamp.kind == Kind::Works) {
		out.works = std::make_shared<Works>(plan_works(stamp.variant, stamp.size, stamp.seed));
	}
	return out;
}

// Sample the uncarved host, including the cell-based craters on Mars. The
// candidate hasn't joined prepared yet, so these queries cannot see itself.
bool Terrain::fit_cave(TerrainStamp &stamp, Region::Placed &placed) const {
	const Vec3 up = stamp.direction;
	const Vec3 east = up.any_perpendicular(), north = up.cross(east);
	const auto height = [&](Vec3 offset) { return ground((up * radius + offset).normalized()); };
	const double dx = height(east * 10) - height(east * -10);
	const double dz = height(north * 10) - height(north * -10);
	const double slope = std::hypot(dx, dz) / 20.0;
	if (slope < 0.065 || slope > 0.55) {
		return false;
	}
	const Vec3 inward = (east * dx + north * dz).normalized();
	const Vec3 zero = std::abs(up.y) < 0.99999 ? Vec3(0, 1, 0).cross(up).normalized() : Vec3(1, 0, 0);
	stamp.turn = std::atan2(inward.dot(up.cross(zero)), inward.dot(zero));
	placed = prepare(stamp);
	const Cave &cave = *placed.cave;
	const Vec3 origin = up * (radius + placed.base);
	const double cover = stamp.cave_settings ? std::clamp(stamp.cave_settings->minimum_roof_thickness, 1.0, 30.0) : 3.0;
	// Keep cell-based scatters local even when the whole network spans kilometres.
	const double reach = std::min(placed.reach, 160.0);
	Vec3 center = origin;
	Region host = collect(center, reach, 0.0);
	for (const Cave::Passage &s : cave.passages) {
		const int steps = 1 + static_cast<int>(s.way.length() / 6.0);
		for (int i = 0; i <= steps; ++i) {
			const Vec3 at = s.start + s.way * (static_cast<double>(i) / steps);
			if (at.x < 0.42 * cave.run && at.x < 27.0) {
				continue; // Open approach to the first bend.
			}
			const Vec3 roof = origin + placed.east * at.x + placed.north * at.z + up * (cave.floor(at.x) + s.height + cover);
			if ((roof - center).length() + s.radius > reach) {
				center = roof;
				host = collect(center, reach, 0.0);
			}
			for (double side : { -0.8, 0.0, 0.8 }) {
				if (value(host, roof + placed.north * (side * s.radius)) > 0.0) {
					return false;
				}
			}
		}
	}
	return true;
}

int TerrainScatter::listed_attempts(double radius, double size) const {
	const bool village = kind == TerrainStamp::Kind::Village;
	const int limit = village ? std::max(0, village_attempt_limit) : 1500;
	const double density = village ? std::max(0.0, village_density_multiplier) : 1.0;
	// Scale before rounding. Bound the result before converting to an integer.
	const double requested = share * 4.0 * radius * radius / (size * size * 0.56) * density;
	return static_cast<int>(std::min<double>(limit, std::max(0.0, requested + 0.5)));
}

void Terrain::list(const TerrainScatter &s, uint32_t number, std::vector<SettlementAttempt> *trace, std::vector<TerrainStamp> *cluster_candidates) {
	const auto probabilities = s.kind == Kind::Village ? s.settlement_weights.probabilities() : std::nullopt;
	if (s.kind == Kind::Village && !probabilities) {
		return; // Reject only this rule. Keep the seed indices of subsequent rules unchanged.
	}
	constexpr double away = 2500.0; // m between it and a launch site.
	int of_size = 0;
	std::vector<std::pair<TerrainStamp, size_t>> villages_with_works;
	for (double size = s.largest; size > s.smallest * 0.999; size *= 0.5, ++of_size) {
		Random random(hash3(static_cast<int32_t>(number), of_size, 431, s.seed));
		const int count = s.listed_attempts(radius, size);
		for (int i = 0; i < count; ++i) {
			// Evenly over the sphere.
			const double y = 2.0 * random.next() - 1.0, angle = tau * random.next(), wide = std::sqrt(std::max(1.0 - y * y, 0.0));
			TerrainStamp stamp;
			stamp.kind = s.kind;
			stamp.direction = Vec3(wide * std::cos(angle), y, wide * std::sin(angle));
			stamp.size = size * mix(0.6, 1.0, random.next());
			if (stamp.kind == Kind::Cave) {
				stamp.size = std::clamp(std::max(s.smallest, stamp.size), Cave::min_size, Cave::max_size);
				stamp.cave_settings = s.cave_settings;
			}
			stamp.height = stamp.size * s.height * mix(0.75, 1.15, random.next());
			stamp.turn = random.next() * tau;
			stamp.roughness = s.roughness;
			stamp.seed = hash3(i, of_size, static_cast<int32_t>(number), s.seed);
			SettlementAttempt *attempt = nullptr;
			if (trace && probabilities) {
				// Include even masked and underwater candidates. This uses only the site's private stream.
				stamp.settlement = request_settlement(stamp.seed, *probabilities);
				trace->push_back({ stamp.settlement->category, std::asin(y) * 180.0 / pi });
				attempt = &trace->back();
			}
			if (s.mask.outside < 1.0 && Random(stamp.seed).next() >= s.mask.weight(stamp.direction)) {
				continue;
			}
			if (attempt) {
				attempt->outcome = SettlementAttempt::Ground;
			}
			const double ground = layers_height(stamp.direction, 0.0);
			if (ground < s.lowest || ground > s.highest || std::abs(stamp.direction.y) > std::sin(s.farthest * pi / 180.0)) {
				continue;
			}
			if (stamp.kind == Kind::Village) {
				stamp.settlement_rule = static_cast<int>(number);
				if (attempt) {
					attempt->outcome = SettlementAttempt::Slope;
				} else {
					stamp.settlement = request_settlement(stamp.seed, *probabilities);
				}
				stamp.height = 0.0;
				if (cluster_candidates) {
					// Defer clearance and slope to local patches. Untried candidates reserve no land.
					stamp.settlement->industry_selected = random.next() < s.industry;
					cluster_candidates->push_back(stamp);
					continue;
				}
				if (!is_level(stamp.direction, stamp.size, 0.11, 0.5 * s.lowest)) {
					continue;
				}
			}
			const auto distance = [&](const TerrainStamp &other) { return (other.direction.normalized() - stamp.direction).length() * radius; };
			const bool is_taken = near_path(stamp.direction * radius, reach_of(stamp)) ||
					std::any_of(prepared.begin(), prepared.end(), [&](const Region::Placed &p) { return distance(p.stamp) < 0.9 * (p.stamp.size + stamp.size); }) ||
					std::any_of(stamps.begin(), stamps.end(), [&](const TerrainStamp &o) { return distance(o) < o.size + stamp.size + (o.keeps_free ? away : 0.0); });
			if (attempt) {
				attempt->outcome = is_taken ? SettlementAttempt::Occupied : SettlementAttempt::Placed;
			}
			if (!is_taken) {
				if (stamp.kind == Kind::Cave) {
					Region::Placed cave;
					if (fit_cave(stamp, cave) && cave.base >= s.lowest && cave.base <= s.highest) {
						prepared.push_back(std::move(cave));
					}
					continue;
				}
				// One common chance for every category. Keep the original placement stream order.
				if (stamp.settlement && s.industry > 0.0 && random.next() < s.industry) {
					stamp.settlement->industry_selected = true;
					villages_with_works.emplace_back(stamp, attempt ? trace->size() - 1 : 0);
				}
				prepared.push_back(prepare(stamp));
			}
		}
	}
	// After all villages have found their places.
	for (const auto &[village, index] : villages_with_works) {
		const int built = add_works(village, s.lowest);
		if (trace) {
			(*trace)[index].industry = true;
			(*trace)[index].facilities = built;
		}
	}
}

// Nearly level and dry around this place?
bool Terrain::is_level(const Vec3 &direction, double size, double steepest, double lowest) const {
	const double ground = layers_height(direction, 0.0);
	const Vec3 side = direction.any_perpendicular(), other = direction.cross(side);
	for (int k = 0; k < 12; ++k) {
		const double way = tau * k / 12.0, far = (k % 2 ? 1.0 : 0.55) * size;
		const double there = layers_height((direction * radius + (side * std::cos(way) + other * std::sin(way)) * far).normalized(), 0.0);
		if (std::abs(there - ground) >= steepest * far || there <= lowest) {
			return false;
		}
	}
	return true;
}

// Factories and power plants beside a village, each with a road to the end of its main street.
int Terrain::add_works(const TerrainStamp &village, double lowest) {
	int built = 0;
	Random random(hash3(5, 91, 17, village.seed));
	const Region::Placed home = prepare(village);
	const double sine = std::abs(village.direction.y);
	std::vector<int> wanted;
	if (random.next() < 0.75) {
		wanted.push_back(Works::Factory);
	}
	const double power = random.next();
	if (power < 0.42 && sine < 0.70) {
		wanted.push_back(Works::Solar); // Where the sun is high.
	} else if (power < 0.70) {
		wanted.push_back(Works::Nuclear);
	}
	if (random.next() < 0.75) {
		wanted.push_back(Works::Wind);
	}
	for (const int kind : wanted) {
		TerrainStamp stamp;
		stamp.kind = Kind::Works;
		stamp.variant = kind;
		stamp.size = Works::size_of(kind);
		stamp.height = 0.0;
		stamp.roughness = 0.0;
		stamp.seed = hash3(kind, 3, 8, village.seed);
		for (int attempt = 0; attempt < 14; ++attempt) {
			const double way = tau * random.next(), far = village.size + stamp.size + mix(25.0, 260.0, random.next());
			const Vec3 beside = home.east * std::cos(way) + home.north * std::sin(way);
			stamp.direction = (village.direction * radius + beside * far).normalized();
			const auto distance = [&](const TerrainStamp &o) { return (o.direction.normalized() - stamp.direction).length() * radius; };
			const auto is_near = [&](const TerrainStamp &o) { return o.kind != Kind::Track && distance(o) < o.size + stamp.size + (o.keeps_free ? 2500.0 : 10.0); };
			if (layers_height(stamp.direction, 0.0) < lowest || !is_level(stamp.direction, stamp.size, kind == Works::Wind ? 0.35 : 0.085, 0.4 * lowest) ||
					std::any_of(prepared.begin(), prepared.end(), [&](const Region::Placed &p) { return is_near(p.stamp); }) || std::any_of(stamps.begin(), stamps.end(), is_near)) {
				continue;
			}
			// The entrance looks to the nearer end of the street.
			const Vec3 middle = stamp.direction * radius;
			const double sign = beside.dot(home.east) > 0.0 ? 1.0 : -1.0;
			const Vec3 street = village.direction * radius + home.east * (sign * 0.97 * village.size);
			const Vec3 east = Vec3(0, 1, 0).cross(stamp.direction).normalized(), north = stamp.direction.cross(east);
			stamp.turn = std::atan2((street - middle).dot(north), (street - middle).dot(east));
			prepared.push_back(prepare(stamp));
			++built;
			if (kind != Works::Wind) {
				const Vec3 gate = middle + (street - middle).normalized() * (0.94 * stamp.size);
				TerrainStamp road;
				road.kind = Kind::Track;
				road.direction = ((street + gate) * 0.5).normalized();
				road.size = 0.5 * (street - gate).length() + 2.0;
				road.height = 5.0; // Its width.
				road.roughness = 0.35;
				road.seed = stamp.seed;
				const Vec3 e = Vec3(0, 1, 0).cross(road.direction).normalized(), n = road.direction.cross(e);
				road.turn = std::atan2((gate - street).dot(n), (gate - street).dot(e));
				prepared.push_back(prepare(road));
			}
			break;
		}
	}
	return built;
}

std::vector<Terrain::Region::Placed> Terrain::villages() const {
	std::vector<Region::Placed> out;
	std::copy_if(prepared.begin(), prepared.end(), std::back_inserter(out), [](const Region::Placed &p) { return p.village != nullptr; });
	return out;
}

std::vector<Terrain::Region::Placed> Terrain::works() const {
	std::vector<Region::Placed> out;
	std::copy_if(prepared.begin(), prepared.end(), std::back_inserter(out), [](const Region::Placed &p) { return p.works != nullptr; });
	return out;
}

std::vector<TerrainStamp> Terrain::listed() const {
	std::vector<TerrainStamp> out;
	for (size_t i = 0; i < listed_count; ++i) {
		out.push_back(prepared[i].stamp);
	}
	for (const auto &p : prepared) {
		if (p.rock) {
			out.push_back(p.stamp);
		}
	}
	return out;
}

// Allow the widest local wall retreat plus the sideways drift of the axis.
static constexpr double path_margin = 1.75;

bool Terrain::Segment::near(const Vec3 &surface, double extra) const {
	return (surface - middle).length_squared() <= (reach + extra) * (reach + extra);
}

// Project onto the great-circle arc, clamped to a round end. No longitude seam.
double Terrain::Segment::distance(const Vec3 &surface, double radius, double &along) const {
	const double projection = surface.dot(middle);
	if (projection <= 0.0) {
		along = surface.dot(tangent) > 0.0 ? 1.0 : 0.0;
	} else {
		along = std::clamp(0.5 + surface.dot(tangent) / projection, 0.0, 1.0);
	}
	const Vec3 axis = (a.direction * (1.0 - along) + b.direction * along).normalized();
	return (surface - axis * radius).length();
}

bool Terrain::near_path(const Vec3 &surface, double extra) const {
	for (const Segment &s : segments) {
		if (s.near(surface, extra)) {
			double along;
			if (s.distance(surface, radius, along) <= extra + path_margin * std::max(s.a.half_width, s.b.half_width)) {
				return true;
			}
		}
	}
	return false;
}

double Terrain::path_cut(const Region &region, const Vec3 &surface) const {
	double cut = 0.0, deposit = 0.0;
	for (size_t index : region.segments) {
		const Segment &s = segments[index];
		if (!s.near(surface, 0.0)) {
			continue;
		}
		double t;
		const double d = s.distance(surface, radius, t);
		const double width = mix(s.a.half_width, s.b.half_width, t);
		if (d >= width * path_margin) {
			continue;
		}
		if (s.profile != TerrainPath::Profile::Rift) {
			const double edge = std::clamp(broken(surface / 1800.0, s.seed), -1.0, 1.0);
			const double across = d / (width * (1.0 + 0.37 * s.roughness * edge));
			const double relief = mix(s.a.depth, s.b.depth, t);
			if (s.profile == TerrainPath::Profile::Deposit) {
				// A flat-topped remnant or fan, with a steeper outer lip.
				const double bar = 0.78 * smooth(1.0, 0.63, across) + 0.22 * smooth(0.82, 0.0, across);
				deposit = std::max(deposit, relief * bar);
			} else {
				// Broad spillway, inset bench and a shallow low-water groove.
				const double bed = 0.68 * smooth(1.0, 0.64, across) + 0.21 * smooth(0.70, 0.43, across) + 0.11 * smooth(0.37, 0.05, across);
				cut = std::max(cut, relief * bed);
			}
			continue;
		}
		// Body-fixed noise runs through bends without restarting at each control point.
		// Keep the wall fractures smaller than a moon rather than kilometres apart.
		const Vec3 pattern = surface * std::max(1.0, 30000.0 / radius);
		const double drift = broken(pattern / 5400.0, s.seed + 7u);
		const double cracks = broken(pattern / 1900.0, s.seed);
		const double warp = std::tanh(2.8 * drift + 1.4 * cracks);
		const double collapse = smooth(0.06, 0.36, cracks);
		const double x = d / (width * (1.0 + s.roughness * (0.36 * warp + 0.36 * collapse)));
		if (x < 1.0) {
			const double uneven = std::clamp(2.2 * broken(pattern / 1500.0, s.seed + 4u), -1.0, 1.0);
			const double depth = std::min(0.72 * width, mix(s.a.depth, s.b.depth, t));
			cut = std::max(cut, depth * canyon_wall(x, s.roughness * uneven));
		}
	}
	return cut - deposit;
}

void Terrain::finish(std::vector<SettlementAttempt> *trace, std::vector<TerrainStamp> *cluster_candidates) {
	settlements.reset();
	local_index.reset();
	if (cluster_candidates) {
		cluster_candidates->clear();
		for (const auto &s : stamps) {
			if (s.kind == Kind::Village && s.settlement) {
				cluster_candidates->push_back(s);
			}
		}
	}
	if (trace) {
		trace->clear();
	}
	low = 0.0;
	high = 0.0;
	if (shape.enabled()) {
		const Vec3 &a = shape.axes;
		low = std::min({ a.x, a.y, a.z }) - shape.distortion - radius;
		high = std::max({ a.x, a.y, a.z }) + shape.distortion - radius;
		for (const auto &face : shape.faces) {
			low = std::min(low, face.distance - radius) - 0.25 * face.blend;
		}
	}
	for (const TerrainLayer &layer : layers) {
		high += std::abs(layer.height);
		if (layer.shape == TerrainLayer::Shape::Smooth || layer.height < 0.0) {
			low -= std::abs(layer.height);
		}
	}
	double up = 0.0, down = 0.0;
	for (const TerrainScatter &s : scatters) {
		if (!s.is_listed()) {
			up += s.largest * std::abs(s.height);
			down += s.kind == Kind::Crater ? s.largest * std::abs(s.height) : 0.0;
		}
	}
	segments.clear();
	double deepest = 0.0, tallest = 0.0;
	for (const TerrainPath &path : paths) {
		for (size_t i = 1; i < path.points.size(); ++i) {
			auto a = path.points[i - 1], b = path.points[i];
			a.direction = a.direction.normalized();
			b.direction = b.direction.normalized();
			const Vec3 chord = b.direction - a.direction;
			const Vec3 mid = (a.direction + b.direction) * 0.5;
			if (chord.length_squared() < 1e-18 || mid.length_squared() < 1e-12) {
				continue; // Duplicate or antipodal points do not define a unique arc.
			}
			const Vec3 middle = mid.normalized() * radius;
			const double reach = (middle - a.direction * radius).length() + path_margin * std::max(a.half_width, b.half_width);
			const Vec3 tangent = chord * (radius * mid.length() / chord.length_squared());
			segments.push_back({ a, b, middle, tangent, reach, std::clamp(path.roughness, 0.0, 1.0), path.seed, path.profile });
			double &bound = path.profile == TerrainPath::Profile::Deposit ? tallest : deepest;
			bound = std::max(bound, std::max(a.depth, b.depth));
		}
	}
	low -= deepest;
	high += tallest;
	prepared.clear();
	for (size_t i = 0; i < scatters.size(); ++i) {
		if (scatters[i].is_listed()) {
			list(scatters[i], static_cast<uint32_t>(i), trace, cluster_candidates);
		}
	}
	listed_count = prepared.size();
	for (const TerrainStamp &s : stamps) {
		prepared.push_back(prepare(s));
	}
	for (const Region::Placed &placed : prepared) {
		const TerrainStamp &s = placed.stamp;
		const double base = placed.base;
		if (s.kind == Kind::Outcrop) {
			if (placed.rock) {
				up = std::max(up, base + reach_of(s) - high);
			}
			continue;
		}
		if (s.kind == Kind::TerracedCrater && s.height >= 0.0) {
			// The bed is relative to the centre, not excavated below the lowest point on the body.
			up = std::max(up, std::max(base - high, 0.0) + max_crater_lip * s.height);
			down = std::max(down, low - base + 1.05 * s.height);
			continue;
		}
		const double more = is_three_dimensional(s.kind) ? reach_of(s) : std::abs(s.height) * (1.0 + s.roughness);
		up = std::max(up, std::max(base - high, 0.0) + more);
		down = std::max(down, std::max(low - base, 0.0) + more);
	}
	high += up;
	low -= down;
	low_before = low;
	high_before = high;
	add_dug();
}

void Terrain::add_dug() {
	prepared.resize(fixed_count());
	low = low_before;
	high = high_before;
	for (const TerrainStamp &s : dug) {
		if (settlements && settlement_overlap(s.direction.normalized(), reach_of(s))) {
			continue;
		}
		Region::Placed placed;
		placed.stamp = s;
		placed.stamp.direction = s.direction.normalized();
		placed.reach = reach_of(s);
		placed.base = 0.0;
		prepared.push_back(placed);
		high = std::max(high, high_before + std::abs(s.height));
		low = std::min(low, low_before - 1.3 * std::abs(s.height));
	}
}

std::shared_ptr<const Terrain> Terrain::with_dug(std::vector<TerrainStamp> craters) const {
	auto out = std::make_shared<Terrain>(*this);
	out->dug = std::move(craters);
	out->add_dug();
	return out;
}

double Terrain::soot(const Region &region, const Vec3 &direction) const {
	double clean = 1.0;
	for (const Region::Placed &placed : region.placed) {
		const TerrainStamp &s = placed.stamp;
		if (s.soot <= 0.0) {
			continue;
		}
		double u = (direction - s.direction).length() * radius / s.size;
		if (u >= 2.0) {
			continue;
		}
		// Black in the middle, with ragged rays to the outside.
		u *= 1.0 + 0.35 * noise(direction * (radius * 2.2 / s.size), s.seed + 7u);
		clean *= 1.0 - s.soot * smooth(1.85, 0.6, u);
	}
	return 1.0 - clean;
}

Terrain::Used Terrain::used(const Region &region, const Vec3 &direction) const {
	Used out;
	const Vec3 on_ground = direction * radius;
	// From far away a path is narrower than one cell of the mesh: a pale trace is left of it.
	const double soft = std::max(0.45, 1.6 * region.detail);
	const auto trace = [&](double beside, double half_width) {
		const double ragged = 0.35 * noise(on_ground * 0.7, 5u);
		return smooth(soft, -std::min(soft, 0.8 * half_width), beside + ragged) * std::min(1.5 * half_width / soft, 1.0);
	};
	for (const Region::Placed &placed : region.placed) {
		const TerrainStamp &s = placed.stamp;
		if (s.kind != Kind::Village && s.kind != Kind::Track && s.kind != Kind::Works) {
			continue;
		}
		const Vec3 beside = on_ground - s.direction * radius;
		const double x = beside.dot(placed.east), y = beside.dot(placed.north);
		if (s.kind == Kind::Works) {
			const Works &works = *placed.works;
			const double r = std::hypot(x, y);
			if (works.kind == Works::Wind) {
				for (const Village::Point &mast : works.masts) {
					out.path = std::max(out.path, trace(std::hypot(x - mast.x, y - mast.y) - 5.0, 1.5));
				}
				continue;
			}
			out.garden = std::max(out.garden, smooth(0.92, 0.66, r / s.size + 0.42 * noise(on_ground * (3.1 / s.size), 7u) + 0.14 * noise(on_ground * (11.0 / s.size), 8u)));
			if (works.kind == Works::Solar) {
				out.path = std::max(out.path, 0.72 * smooth(0.90, 0.82, r / s.size + 0.035 * noise(on_ground * 0.03, 9u)));
			}
			for (const Works::Area &slab : works.slabs) {
				const double beside_slab = std::max(std::abs(x - slab.at.x) - slab.half_x, std::abs(y - slab.at.y) - slab.half_y);
				out.path = std::max(out.path, trace(beside_slab - 0.6, 1.2));
			}
			continue;
		}
		if (s.kind == Kind::Track) {
			const double along = x / s.size;
			if (std::abs(along) < 1.0) {
				out.path = std::max(out.path, trace(std::abs(y - track(s, along) * s.size) - 0.5 * s.height, 0.5 * s.height));
			}
		} else if (std::hypot(x, y) < 1.2 * s.size) {
			const double here = trace(placed.village->distance_to_way({ x, y }), 1.2);
			const double worn = 0.5 * smooth(1.4, 0.0, placed.village->distance_to_house({ x, y }));
			out.path = std::max(out.path, std::max(here, worn) * smooth(1.0, 0.985, std::hypot(x, y) / s.size));
			out.garden = std::max(out.garden, smooth(0.98, 0.80, std::hypot(x, y) / s.size + 0.12 * noise(on_ground * (4.0 / s.size), 7u)));
			double tone = 0.0;
			const double inside = placed.village->inside_field({ x, y }, tone);
			if (inside > -soft) {
				out.field = smooth(-soft, soft, inside + 0.5 * noise(on_ground * 0.4, 6u));
				out.tone = tone;
			}
		}
	}
	if (settlements) {
		settlement_use(region, direction, out);
	}
	return out;
}

double Terrain::lava(const Region &region, const Vec3 &direction) const {
	double bare = 1.0;
	const Vec3 on_ground = direction * radius;
	for (const Region::Placed &placed : region.placed) {
		const TerrainStamp &s = placed.stamp;
		if (s.kind != Kind::Volcano && s.kind != Kind::ShieldVolcano) {
			continue;
		}
		Vec3 beside = on_ground - s.direction * radius;
		const double u = beside.length() / s.size;
		if (u >= 1.0) {
			continue;
		}
		// The tongues wind down the slope, and flowed to some sides only.
		const Vec3 at = on_ground * (3.2 / s.size);
		beside += Vec3(noise(at, s.seed + 14u), noise(at, s.seed + 15u), noise(at, s.seed + 16u)) * (0.55 * s.size * u);
		const double side = noise(around(beside, s.direction, 0.0, 0.8, 0.0), s.seed + 17u);
		const double tongue = noise(around(beside, s.direction, u, 2.9, 1.2), s.seed + 11u) + 0.5 * noise(around(beside, s.direction, u, 7.5, 2.4), s.seed + 12u);
		const double ends = std::clamp(0.24 + 0.8 * tongue + 0.7 * side, crater_of_volcano, 0.92);
		const double ragged = 0.09 * noise(on_ground * (14.0 / s.size), s.seed + 13u) + 0.04 * noise(on_ground * (41.0 / s.size), s.seed + 18u);
		// Thin and weathered towards the end.
		double flow = smooth(ends + 0.04, ends - 0.16, u + ragged) * mix(1.0, 0.6, u / ends);
		if (s.kind == Kind::ShieldVolcano) {
			// Dust covers the old flows unevenly. Leave the deepest part of the summit dark.
			const double exposure = broken(on_ground * (18.0 / s.size), s.seed + 19u);
			flow = std::max(0.72 * smooth(0.12, 0.02, u), flow * (0.49 + 0.33 * exposure));
		}
		bare *= 1.0 - flow;
	}
	return 1.0 - bare;
}

Terrain::Region Terrain::collect(const Vec3 &center, double reach, double detail) const {
	Region region;
	region.detail = detail;
	const double distance = center.length();
	const Vec3 on_ground = center.normalized() * radius;
	// A cliff chunk can almost touch the centre. Never search scatter cells beyond
	// the maximum chord, even when the projection scale tends to infinity.
	const double wide = distance > reach ? std::min(2.0 * radius, reach * std::max(radius / (distance - reach), 1.0)) : 2.0 * radius;
	if (settlements) {
		collect_settlements(region, on_ground, wide);
	}
	for (size_t i = 0; i < segments.size(); ++i) {
		if (segments[i].near(on_ground, wide)) {
			region.segments.push_back(i);
		}
	}
	for (size_t rule = 0; rule < scatters.size(); ++rule) {
		const TerrainScatter &s = scatters[rule];
		if (s.is_listed()) {
			continue; // They are in the list below.
		}
		for (double size = s.largest; size > s.smallest * 0.999; size *= 0.5) {
			if (size < 4.0 * detail) {
				break;
			}
			// One object at most in each cell of a grid in space, if it is close to the ground.
			// This way, the objects are spread evenly over the sphere.
			const double cell = 4.0 * size;
			const double influence = (s.kind == Kind::Crater ? 2.0 : 1.0) * size;
			const double search = wide + influence + cell;
			const auto lowest_cell = [&](double x) { return static_cast<int32_t>(std::floor((x - search) / cell)); };
			const auto highest_cell = [&](double x) { return static_cast<int32_t>(std::floor((x + search) / cell)); };
			const uint32_t seed = hash3(static_cast<int32_t>(rule), static_cast<int32_t>(std::lround(std::log2(s.largest / size))), 77, s.seed);
			// Cells per area of the ground, and the area that one object covers.
			const double chance = std::min(s.share * cell * cell / (pi * size * size * 0.56), 1.0);
			for (int32_t x = lowest_cell(on_ground.x); x <= highest_cell(on_ground.x); ++x) {
				for (int32_t y = lowest_cell(on_ground.y); y <= highest_cell(on_ground.y); ++y) {
					for (int32_t z = lowest_cell(on_ground.z); z <= highest_cell(on_ground.z); ++z) {
						const Vec3 middle = Vec3(x + 0.5, y + 0.5, z + 0.5) * cell;
						if (std::abs(middle.length() - radius) > 1.4 * cell) {
							continue;
						}
						Random random(hash3(x, y, z, seed));
						const Vec3 p = Vec3(x + random.next(), y + random.next(), z + random.next()) * cell;
						if (std::abs(p.length() - radius) > 0.5 * cell) {
							continue;
						}
						const double roll = random.next();
						if (roll > chance) {
							continue;
						}
						TerrainStamp stamp;
						stamp.kind = s.kind;
						stamp.direction = p.normalized();
						stamp.size = size * mix(0.5, 1.0, random.next());
						if ((stamp.direction * radius - on_ground).length() > wide + influence) {
							continue;
						}
						if (s.mask.outside < 1.0 && roll >= chance * s.mask.weight(stamp.direction)) {
							continue;
						}
						// Reject whole objects, including the outer ejecta. Never clip them at a chunk edge.
						if (near_path(stamp.direction * radius, reach_of(stamp)) || (settlements && settlement_overlap(stamp.direction, reach_of(stamp)))) {
							continue;
						}
						if (std::any_of(stamps.begin(), stamps.end(), [&](const TerrainStamp &site) {
							return site.protected_site && (site.direction.normalized() - stamp.direction).length() * radius < reach_of(site) + reach_of(stamp);
						})) {
							continue;
						}
						// Old ones are worn down.
						const double fresh = random.next();
						stamp.height = stamp.size * s.height * mix(0.25, 1.0, fresh * fresh);
						stamp.turn = random.next() * tau;
						stamp.roughness = s.roughness;
						stamp.seed = hash3(z, x, y, seed);
						Region::Placed placed;
						placed.stamp = stamp;
						placed.base = 0.0;
						placed.reach = reach_of(stamp);
						region.placed.push_back(placed);
					}
				}
			}
		}
	}
	// Fixed stamps are indexed. The trailing mutable crater list is always
	// visited, including after with_dug() replaces the original list.
	const auto *local = reach < radius ? local_stamps(on_ground, wide) : nullptr;
	const size_t count = local ? local->size() + prepared.size() - fixed_count() : prepared.size();
	for (size_t k = 0; k < count; ++k) {
		const size_t i = !local ? k : k < local->size() ? (*local)[k] : fixed_count() + (k - local->size());
		const auto &p = prepared[i];
		if (settlements && p.village) {
			continue; // The new plans replace the old circular village stamps.
		}
		if (p.stamp.soot > 0.0 && p.stamp.size < 1.5 * detail) {
			continue; // A small crater of the game, seen from far away.
		}
		if (p.reach > 0.0 && (reach >= radius || (p.stamp.direction * radius - on_ground).length() <= wide + p.reach)) {
			region.placed.push_back(p);
		}
	}
	return region;
}

double Terrain::value(const Region &region, const Vec3 &p) const {
	const double r = p.length();
	const Vec3 direction = r > 0.0 ? p / r : Vec3(0, 1, 0);
	const Vec3 on_ground = direction * radius;
	const double cut = path_cut(region, on_ground);
	// Sediment softens the small ridges on the floor, leaving the regional gradient.
	const double floor_detail = 500.0 * smooth(0.0, 700.0, cut);
	double f = r - radius - layers_height(direction, std::max(region.detail, floor_detail)) + cut;
	for (const Region::Placed &placed : region.placed) {
		const TerrainStamp &s = placed.stamp;
		const Vec3 beside = on_ground - s.direction * radius;
		const double d2 = beside.length_squared();
		if (d2 >= placed.reach * placed.reach) {
			continue;
		}
		double u = std::sqrt(d2) / s.size;
		switch (s.kind) {
			case Kind::Hill: {
				const double k = 1.0 - u * u;
				const double rough = s.roughness > 0.0 ? 1.0 + s.roughness * noise(on_ground * (2.5 / s.size), s.seed) : 1.0;
				f -= s.height * k * k * rough;
			} break;
			case Kind::Mesa: {
				if (s.roughness > 0.0) {
					u += s.roughness * 0.6 * noise(on_ground * (2.0 / s.size), s.seed) * std::min(4.0 * (1.0 - u), 1.0);
				}
				f -= s.height * smooth(0.95, 0.7, u);
			} break;
			case Kind::Crater: {
				if (s.roughness > 0.0) {
					u *= 1.0 + s.roughness * 0.5 * noise(on_ground * (1.3 / s.size), s.seed) * std::max(1.0 - 0.5 * u, 0.0);
				}
				f -= s.height * crater(u);
			} break;
			case Kind::TerracedCrater: {
				// Cut into the local flank, not a raised platform at the centre's elevation.
				// Broad slumps distort the bowl; finer fractures only roughen the low lip.
				const Vec3 at = beside / s.size;
				const double slump = s.roughness * noise(at * 1.65, s.seed + 4u);
				const double x = u + 0.12 * slump * smooth(0.20, 0.65, u);
				// Preserve short shelves on opposite sides of displaced rock masses, never whole rings.
				const double block = s.roughness * noise(at * 3.1, s.seed + 5u);
				const double shelf = smooth(0.08, 0.34, block) * smooth(0.36, 0.51, x) * smooth(0.72, 0.51, x)
						- smooth(-0.08, -0.34, block) * smooth(0.52, 0.73, x) * smooth(0.88, 0.73, x);
				const double rise = smooth(0.24, 1.04, x + 0.06 * shelf);
				const double crest = smooth(0.69, 0.99, x) * smooth(1.35, 0.99, u);
				const double fault = s.roughness * broken(at * 3.5, s.seed);
				const double lip = std::clamp(0.075 + 0.12 * fault - 0.10 * slump, 0.0, max_crater_lip);
				const double datum = r - radius - placed.base;
				const double floor = datum + s.height * (1.0 + 0.011 * s.roughness * broken(at * 19.0, s.seed + 1u));
				// Excavate through high ground on the uphill side instead of reproducing
				// the original ridge inside the bowl. Never fill the low side to match it.
				const double high_ground = std::max(0.0, datum - f);
				const double flank = f + 0.78 * high_ground * smooth(1.35, 0.65, u);
				const double wall = mix(floor, flank, rise) - s.height * lip * crest;
				// Rotate the collapsed sector with the stamp. A continuous talus ramp bypasses the steps.
				const double north = beside.dot(placed.north), east = beside.dot(placed.east);
				const double breach = smooth(0.87, 0.985, north / std::max(1e-6, std::hypot(east, north)));
				const double t = std::clamp((u - 0.12) / 0.98, 0.0, 1.0);
				const double ramp_end = mix(datum + 0.42 * s.height, f, smooth(0.72, 1.10, u));
				const double ramp = mix(floor, ramp_end, mix(t, smooth(0.0, 1.0, t), 0.2));
				f = mix(f, mix(wall, ramp, breach), smooth(1.35, 1.0, u));
			} break;
			case Kind::InfilledBasin: {
				// Dust covers the old relief up to a common level. Only fragments of the
				// lip emerge from the fill; no continuous raised ring on a sloping host.
				const double drift = s.roughness * broken(beside * (2.5 / s.size), s.seed);
				const double x = u + 0.16 * drift * smooth(1.0, 0.65, u);
				const double bed = r - radius - placed.base + s.height;
				const double lip = smooth(0.65, 0.86, x) * smooth(1.0, 0.86, x);
				f = mix(bed, f, smooth(0.40, 1.0, x)) - s.height * lip * std::max(0.0, 0.04 + 0.32 * drift);
			} break;
			case Kind::Basin: {
				// Sediments bury the old relief. Preserve channels and bars through the rim and across the floor.
				const double rough = broken(on_ground * (5.0 / s.size), s.seed);
				const double x = u + 0.15 * s.roughness * rough * smooth(1.0, 0.84, u);
				const double rim = smooth(0.68, 0.81, x) * smooth(1.0, 0.81, x);
				const double floor = r - radius - placed.base + cut + s.height * (1.0 - 0.12 * s.roughness * rough);
				f = mix(f, floor, 0.96 * smooth(0.80, 0.47, x));
				f -= s.height * 0.24 * rim;
			} break;
			case Kind::Flat: {
				f = mix(f, r - radius - placed.base, smooth(1.0, 0.7, u));
			} break;
			case Kind::Village: {
				f = mix(f, r - radius - placed.base, (1.0 - hills_in_village) * smooth(1.0, 0.62, u));
			} break;
			case Kind::Works: {
				if (placed.works->is_levelled()) {
					f = mix(f, r - radius - placed.base, smooth(1.0, 0.80, u));
				}
			} break;
			case Kind::Track:
				break; // Only a colour.
			case Kind::Canyon: {
				const double along = beside.dot(placed.east) / s.size, across = beside.dot(placed.north) / s.size;
				// The main valley winds from one end to the other.
				const auto middle = [&](double x) {
					const double k = std::max(1.0 - x * x, 0.0);
					return s.roughness * k * (0.62 * noise(Vec3(x * 2.1, 0.37, 0.0), s.seed) + 0.20 * noise(Vec3(x * 5.3, 0.71, 0.0), s.seed + 1u));
				};
				const double ends = std::max(1.0 - along * along, 0.0);
				const double ragged = 1.0 + 0.30 * s.roughness * noise(on_ground * (9.0 / s.size), s.seed + 2u);
				const double width = 0.17 * std::sqrt(ends) * ragged + 1e-6;
				const double uneven = std::clamp(1.5 * noise(on_ground * (3.7 / s.size), s.seed + 4u) + 0.6 * noise(on_ground * (17.0 / s.size), s.seed + 5u), -1.0, 1.0) * std::min(2.0 * s.roughness, 1.0);
				// A narrow valley cannot be deep: its walls would be thinner than the mesh can show.
				const auto deepest = [&](double half_width) { return std::min(1.35 * 0.64 * half_width * s.size / std::max(std::abs(s.height), 1e-6), 1.0); };
				double deep = canyon_wall(std::abs(across - middle(along)) / width, uneven) * std::sqrt(ends) * deepest(0.17);
				// Side arms, one to each side in turn, that get narrower and flatter towards their ends.
				if (s.roughness > 0.05) {
					for (int k = 0; k < 5; ++k) {
						Random random(hash3(k, 5, 9, s.seed));
						const double from = -0.62 + 0.29 * k + 0.12 * random.next(), side = (k + s.seed) % 2 ? 1.0 : -1.0;
						const double length = mix(0.26, 0.46, random.next()), turn = mix(0.75, 1.25, random.next());
						const double x = along - from, y = (across - middle(from)) * side;
						const double way = x * std::cos(turn) + y * std::sin(turn);
						if (way < -0.12 || way > length) {
							continue;
						}
						const double left = 1.0 - std::max(way, 0.0) / length;
						const double beside_arm = y * std::cos(turn) - x * std::sin(turn) + 0.10 * noise(Vec3(way * 7.0, k * 3.1, 0.2), s.seed + 3u) * std::max(way, 0.0) / length;
						const double arm = canyon_wall(std::abs(beside_arm) / (0.10 * std::sqrt(left) * ragged + 1e-6), uneven);
						const double arm_deep = arm * deepest(0.10) * std::pow(left, 0.7) * smooth(-0.12, 0.0, way) * std::sqrt(std::max(1.0 - from * from, 0.0));
						// Where two valleys meet, the ridge between them is worn down.
						const double worn = std::min(0.6 * std::min(deep, arm_deep), 0.16);
						deep = worn > 0.0 ? -smooth_min(-deep, -arm_deep, worn) : std::max(deep, arm_deep);
					}
				}
				f += s.height * deep * smooth(1.0, 0.86, u);
			} break;
			case Kind::ShieldVolcano: {
				const Vec3 at(beside.dot(placed.east) / s.size, 0.0, beside.dot(placed.north) / s.size);
				// Successive flows bury most of the old relief, especially at the summit.
				const double cover = smooth(1.0, 0.84, u) * mix(0.95, 0.55, smooth(0.15, 0.83, u));
				f = mix(f, r - radius - placed.base, cover) - s.height * shield_volcano(s, at, u);
			} break;
			case Kind::Volcano: {
				const double wide = std::max(1.0 - u, 0.0);
				u *= 1.0 + 0.45 * s.roughness * noise(on_ground * (1.7 / s.size), s.seed) * std::min(4.0 * wide, 1.0) * std::min(3.0 * u, 1.0);
				// Rain has cut gullies into its sides.
				const double on_side = smooth(crater_of_volcano, 0.24, u) * smooth(1.0, 0.55, u);
				double gullies = 0.0;
				if (on_side > 0.0 && s.roughness > 0.0) {
					gullies = std::abs(noise(around(beside, s.direction, u, 5.5, 1.1), s.seed + 4u)) + 0.45 * std::abs(noise(around(beside, s.direction, u, 13.0, 2.3), s.seed + 5u));
				}
				// The rim is not equally high everywhere.
				const double rim = 1.0 + 0.10 * s.roughness * noise(around(beside, s.direction, 0.0, 1.6, 0.0), s.seed + 6u) * smooth(0.0, crater_of_volcano, u) * smooth(0.4, crater_of_volcano, u);
				f -= s.height * (volcano(u) * rim - 0.16 * s.roughness * (0.5 - gullies) * on_side * wide);
			} break;
			case Kind::Cave: {
				const Vec3 local = placed.local(p, radius);
				if (placed.cave->intersects(local, 6.0)) {
					const double d = placed.cave->distance(local);
					f = mix(f, -smooth_min(-f, d, 0.6), smooth(5.0, 2.0, d));
				}
			} break;
			case Kind::Outcrop: {
				f = smooth_min(f, placed.rock_distance(p, radius), placed.rock_blend());
			} break;
			case Kind::Arch: {
				const Vec3 local = p - s.direction * (radius + placed.base);
				const double foot = std::clamp(1.0 - local.dot(s.direction) / std::max(s.height, 1.0), 0.0, 1.2);
				const double thick = (0.12 + 0.12 * foot * foot) * s.size;
				const double x = local.dot(placed.east) / 0.75, y = local.dot(s.direction) * 0.75 * s.size / std::max(s.height, 1.0) / 0.75;
				const double ring = std::hypot(x, y) - 0.75 * s.size;
				double arch = std::hypot(ring, local.dot(placed.north)) - thick;
				arch += 2.0 * s.roughness * thick * broken(local * (5.0 / s.size), s.seed);
				f = smooth_min(f, arch, 0.5 * thick);
			} break;
		}
	}
	if (!region.neighbourhoods.empty() || !region.corridors.empty() || !region.districts.empty() || !region.landmarks.empty()) {
		f = r - radius - settlement_height(region, direction, r - radius - f);
	}
	return f;
}

Terrain::Underground Terrain::underground(const Region &region, const Vec3 &point) const {
	Underground out;
	for (const Region::Placed &p : region.placed) {
		if (p.rock) {
			const double rock = smooth(p.rock_blend(), 0.05 * p.rock_blend(), p.rock_distance(point, radius));
			out.rock = std::max(out.rock, rock);
		}
		if (!p.cave) {
			continue;
		}
		const Vec3 local = p.local(point, radius);
		if (!p.cave->intersects(local, 2.0)) {
			continue;
		}
		const double rock = smooth(1.6, 0.35, p.cave->distance(local));
		out.rock = std::max(out.rock, rock);
		// Approximate the loss of daylight with distance from the mouth.
		out.darkness = std::max(out.darkness, rock * smooth(12.0, std::min(42.0, 0.84 * p.cave->run), local.x));
	}
	return out;
}

bool Terrain::has_overhangs(const Vec3 &center, double reach) const {
	for (const Region::Placed &p : prepared) {
		if (p.reach > 0.0 && is_three_dimensional(p.stamp.kind) && (p.stamp.direction * (radius + p.base) - center).length() < reach + p.reach &&
				(!p.cave || p.cave->intersects(p.local(center, radius), reach + 1.0))) {
			return true;
		}
	}
	return false;
}

bool Terrain::has_cliffs(const Vec3 &center, double reach) const {
	const double r = center.length();
	if (r <= reach) {
		return true;
	}
	const Vec3 on_ground = center * (radius / r);
	const double wide = reach * std::max(radius / (r - reach), 1.0);
	for (const Segment &s : segments) {
		if (s.near(on_ground, wide)) {
			return true;
		}
	}
	for (const Region::Placed &p : prepared) {
		const bool steep = p.stamp.kind == Kind::Canyon || p.stamp.kind == Kind::Mesa ||
				p.stamp.kind == Kind::ShieldVolcano || p.stamp.kind == Kind::TerracedCrater;
		if (steep && (p.stamp.direction * radius - on_ground).length() < wide + p.reach) {
			return true;
		}
	}
	return false;
}

bool Terrain::is_kept_free(const Vec3 &direction, bool is_small) const {
	if (settlements && settlement_overlap(direction, 0.0, is_small)) {
		return true;
	}
	const auto *local = local_stamps(direction * radius, 0);
	const size_t count = local ? local->size() + prepared.size() - fixed_count() : prepared.size();
	for (size_t k = 0; k < count; ++k) {
		const size_t i = !local ? k : k < local->size() ? (*local)[k] : fixed_count() + (k - local->size());
		const auto &p = prepared[i];
		if (settlements && p.village) {
			continue;
		}
		if (p.stamp.kind == Kind::Village || p.stamp.kind == Kind::Track || p.stamp.kind == Kind::Works) {
			const Vec3 beside = (direction - p.stamp.direction) * radius;
			if (beside.length_squared() > 1.2 * 1.2 * p.stamp.size * p.stamp.size) {
				continue;
			}
			const double x = beside.dot(p.east), y = beside.dot(p.north);
			if (p.stamp.kind == Kind::Works) {
				if (p.works->is_free({ x, y }, is_small)) {
					return true;
				}
				continue;
			}
			if (p.stamp.kind == Kind::Track) {
				const double along = x / p.stamp.size;
				if (std::abs(along) < 1.0 && std::abs(y - track(p.stamp, along) * p.stamp.size) < 0.5 * p.stamp.height + (is_small ? 0.1 : 45.0)) {
					return true;
				}
				continue;
			}
			double tone = 0.0;
			if (p.village->distance_to_way({ x, y }) < 0.1 || p.village->distance_to_house({ x, y }) < 0.3 || p.village->inside_field({ x, y }, tone) > (is_small ? 0.0 : -3.0) ||
					(!is_small && std::hypot(x, y) < p.village->built + 6.0)) {
				return true;
			}
			continue;
		}
		const bool is_dug = &p - prepared.data() >= static_cast<std::ptrdiff_t>(fixed_count());
		if (p.stamp.keeps_free && (p.stamp.direction - direction).length() * radius < (is_dug ? 1.1 : 0.7) * p.stamp.size) {
			return true;
		}
	}
	return false;
}

double Terrain::ground(const Vec3 &direction) const {
	const Vec3 d = direction.normalized();
	const Region region = collect(d * radius, 0.0, 0.0);
	const double h = layers_height(d, 0.0);
	bool simple = true;
	for (const Region::Placed &p : region.placed) {
		simple = simple && !is_three_dimensional(p.stamp.kind);
	}
	if (simple) {
		// Along the vertical the value changes by exactly one metre per metre.
		return h - value(region, d * (radius + h));
	}
	// All points on this radial ray share the same projected neighbourhood. Reuse it
	// for the many ground samples needed by small stones near an overhang.
	const double way = trace_ray(d * (radius + highest() + 1.0), -d, highest() - lowest() + 2.0, &region);
	return way < 0.0 ? h : highest() + 1.0 - way;
}

double Terrain::ray(const Vec3 &from, const Vec3 &direction, double longest) const {
	return trace_ray(from, direction, longest, nullptr);
}

double Terrain::trace_ray(const Vec3 &from, const Vec3 &direction, double longest, const Region *column) const {
	const auto field = [&](Vec3 p) { return column ? value(*column, p) : value(p); };
	// Enter the shell in which the ground can be.
	const double top = radius + highest() + 1.0;
	const double b = from.dot(direction), c = from.length_squared() - top * top;
	double t = 0.0;
	if (c > 0.0) {
		const double d = b * b - c;
		if (b >= 0.0 || d < 0.0) {
			return -1.0;
		}
		t = -b - std::sqrt(d);
	}
	double before = t;
	for (int i = 0; i < 4000 && t <= longest; ++i) {
		const Vec3 p = from + direction * t;
		if (p.length() > top + 1.0) {
			return -1.0;
		}
		const double f = field(p);
		if (f <= 0.0) {
			double low_t = before, high_t = t;
			for (int k = 0; k < 40 && high_t - low_t > 1e-4; ++k) {
				const double middle = 0.5 * (low_t + high_t);
				(field(from + direction * middle) <= 0.0 ? high_t : low_t) = middle;
			}
			return high_t;
		}
		before = t;
		t += std::max(0.35 * f, 0.02 + 1e-5 * t);
	}
	return -1.0;
}

} // namespace ign
