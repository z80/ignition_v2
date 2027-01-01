#include "ign/surface.hpp"

#include <algorithm>

#include "ign/noise.hpp"

namespace ign {

namespace {

double smooth(double from, double to, double x) {
	const double t = std::clamp((x - from) / (to - from), 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}

Quat between(const Vec3 &from, const Vec3 &to) {
	const Vec3 axis = from.cross(to);
	const double w = 1.0 + from.dot(to);
	if (w < 1e-9) {
		return Quat::from_axis_angle(from.any_perpendicular(), pi);
	}
	return Quat(w, axis.x, axis.y, axis.z).normalized();
}

} // namespace

Vec3 center_of(const SurfaceRule &rule, const SurfaceCell &cell) {
	return Vec3(cell[0] + 0.5, cell[1] + 0.5, cell[2] + 0.5) * rule.cell;
}

SurfaceCell cell_at(const Terrain &terrain, const SurfaceRule &rule, const Vec3 &place) {
	const Vec3 p = place.normalized() * terrain.radius * (1.0 / rule.cell);
	return { static_cast<int32_t>(std::floor(p.x)), static_cast<int32_t>(std::floor(p.y)), static_cast<int32_t>(std::floor(p.z)) };
}

double patch_at(const SurfaceRule &rule, const Vec3 &on_sphere) {
	if (rule.coverage >= 1.0) {
		return 1.0;
	}
	const double n = noise(on_sphere * (1.0 / rule.patch_size), rule.patch_seed * 7919u) + 0.4 * noise(on_sphere * (2.7 / rule.patch_size), rule.patch_seed * 7919u + 1u);
	const double limit = 0.62 - 1.24 * rule.coverage;
	return smooth(limit - 0.08, limit + 0.08, n);
}

std::vector<SurfaceObject> fill_cell(const Terrain &terrain, const SurfaceRule &rule, const SurfaceCell &cell) {
	std::vector<SurfaceObject> out;
	const Vec3 center = center_of(rule, cell);
	if (std::abs(center.length() - terrain.radius) > 1.4 * rule.cell) {
		return out;
	}
	// Points are spread evenly in space. Those in a shell as thick as a cell are evenly spread on
	// the sphere, whatever the direction of the cubes.
	const double expected = rule.density * rule.cell * rule.cell;
	const uint32_t count = static_cast<uint32_t>(std::ceil(expected));
	const double detail = rule.cell > 64.0 ? 1.0 : 0.25;
	const Vec3 on_sphere = center.normalized() * terrain.radius;
	if (rule.formation_debris && !terrain.near_debris(on_sphere, 1.5 * rule.cell)) {
		return out;
	}
	const Terrain::Region region = terrain.collect(on_sphere, 0.9 * rule.cell, detail);
	const bool overhangs = terrain.has_overhangs(on_sphere * ((terrain.radius + terrain.ground(on_sphere)) / terrain.radius), rule.cell);
	for (uint32_t i = 0; i < count; ++i) {
		Random random(hash3(cell[0], cell[1], cell[2], rule.seed * 2654435761u + i * 40503u));
		const Vec3 p = Vec3(cell[0] + random.next(), cell[1] + random.next(), cell[2] + random.next()) * rule.cell;
		if (std::abs(p.length() - terrain.radius) > 0.5 * rule.cell || random.next() * count > expected) {
			continue;
		}
		const Vec3 up = p.normalized();
		const double chance = random.next();
		double patch = patch_at(rule, up * terrain.radius);
		if (rule.formation_debris) {
			patch *= terrain.debris_at(up);
		}
		if (rule.farthest < 90.0) {
			patch *= smooth(rule.farthest, rule.farthest - 8.0, std::asin(std::min(std::abs(up.y), 1.0)) * 180.0 / pi);
		}
		if (chance >= patch || terrain.is_kept_free(up, rule.is_small)) {
			continue;
		}
		if (rule.needs_soil && terrain.lava(region, up) > 0.35) {
			continue;
		}
		double height;
		if (overhangs) {
			height = terrain.ground(up);
		} else {
			// Without overhangs the value changes by one metre per metre along the vertical.
			const double guess = terrain.layers_height(up, detail);
			height = guess - terrain.value(region, up * (terrain.radius + guess));
		}
		const double allowed = smooth(rule.lowest - rule.height_fade, rule.lowest + rule.height_fade, height) *
				smooth(rule.highest + rule.height_fade, rule.highest - rule.height_fade, height);
		if (chance >= patch * allowed) {
			continue;
		}
		const Vec3 place = up * (terrain.radius + height);
		// Test the actual surface, not the entire column above a cave.
		if (overhangs && terrain.underground(region, place).rock > 0.3) {
			continue;
		}
		const double e = 0.3;
		const double a = terrain.value(region, place + Vec3(e, -e, -e)), b = terrain.value(region, place + Vec3(-e, -e, e));
		const double c = terrain.value(region, place + Vec3(-e, e, -e)), d = terrain.value(region, place + Vec3(e, e, e));
		const Vec3 normal = Vec3(a - b - c + d, -a - b + c + d, -a + b - c + d).normalized();
		const double slope = std::acos(std::clamp(normal.dot(up), -1.0, 1.0));
		if (slope > rule.steepest || slope < rule.flattest) {
			continue;
		}
		SurfaceObject object;
		object.number = i;
		object.variant = std::min(static_cast<int>(random.next() * rule.variants), rule.variants - 1);
		const double size = std::pow(random.next(), 1.0 + 2.0 * rule.rarer);
		object.scale = static_cast<float>(rule.smallest * std::pow(rule.largest / rule.smallest, size));
		object.tint = static_cast<float>(random.next());
		const Vec3 stands = (normal * (1.0 - rule.upright) + up * rule.upright).normalized();
		object.turn = between(Vec3(0, 1, 0), stands) * Quat::from_axis_angle(Vec3(0, 1, 0), random.next() * tau);
		if (rule.any_side_up) {
			const Vec3 axis(random.next() - 0.5, random.next() - 0.5, random.next() - 0.5);
			object.turn = (object.turn * Quat::from_axis_angle(axis, random.next() * tau)).normalized();
		}
		object.place = place - stands * (rule.sunk * object.scale);
		out.push_back(object);
	}
	return out;
}

std::vector<NearCell> cells_near(const Terrain &terrain, const SurfaceRule &rule, const Vec3 &place, double height_above_ground, double reach) {
	std::vector<NearCell> out;
	if (height_above_ground >= reach) {
		return out;
	}
	const double wide = std::sqrt(reach * reach - height_above_ground * height_above_ground);
	const Vec3 on_sphere = place.normalized() * terrain.radius;
	const SurfaceCell middle = cell_at(terrain, rule, place);
	const int32_t n = static_cast<int32_t>(std::ceil(wide / rule.cell)) + 1;
	for (int32_t x = middle[0] - n; x <= middle[0] + n; ++x) {
		for (int32_t y = middle[1] - n; y <= middle[1] + n; ++y) {
			for (int32_t z = middle[2] - n; z <= middle[2] + n; ++z) {
				const SurfaceCell cell = { x, y, z };
				const Vec3 center = center_of(rule, cell);
				if (std::abs(center.length() - terrain.radius) > 1.366 * rule.cell) {
					continue;
				}
				const double beside = std::max((center.normalized() * terrain.radius - on_sphere).length() - 0.8 * rule.cell, 0.0);
				if (beside < wide) {
					out.push_back({ cell, std::sqrt(beside * beside + height_above_ground * height_above_ground) });
				}
			}
		}
	}
	std::sort(out.begin(), out.end(), [](const NearCell &a, const NearCell &b) { return a.distance < b.distance; });
	return out;
}

} // namespace ign
