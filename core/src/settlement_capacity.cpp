// Bounded, read-only site survey. No terrain stamps, allocation or random draws.
#include "ign/terrain.hpp"

#include <algorithm>
#include <functional>
#include <queue>

namespace ign {
namespace {
using Map = SettlementCapacity;
constexpr int pitch = Map::pitch;
constexpr int subdivisions = 4;
constexpr int spacing = pitch / subdivisions;
constexpr double half_diagonal = 0.707107 * pitch;

// Classify the same sampled ground independently for each alternative use.
void classify(Map::Patch &p, const PlotLimits &limits) {
	if (!p.refined || (p.mask & ~Map::Road)) {
		return;
	}
	const double grade = std::hypot(p.east_grade, p.north_grade);
	if (grade > 0.35) {
		p.mask |= Map::Steep;
	}
	if (p.roughness > 1.5) {
		p.mask |= Map::Rough;
	}
	if (p.mask) {
		return;
	}
	// One contour-facing row: 10 m facade, 3 m each side. In depth allow
	// a street, approach, 10 m house and 5 m rear yard. Leave extra room
	// between houses on terraced or irregular ground.
	if (grade <= 0.25 && p.roughness <= 0.9 && grade * 5 + p.roughness <= std::min(limits.max_cut, limits.max_fill)) {
		p.frontage = pitch;
		p.plots = pitch / (grade > 0.15 || p.roughness > 0.45 ? 24 : 16);
	}
	// A productive cell in cold climates needs a levelable covered bay.
	if (p.climate >= FarmClimate::Cold ? p.pad_m2 > 0 : grade <= 0.30 && p.roughness <= 1.0) {
		p.farm_m2 = pitch * pitch;
	}
}
} // namespace

SettlementCapacity Terrain::survey_capacity(const TerrainStamp &site, const SettlementSearch &settings,
		const std::vector<SettlementLayout> &reserved, const SettlementLayout *exclude, bool expand) const {
	SurveyScratch scratch;
	return survey_at(site, settings, reserved, exclude, expand, scratch);
}

SettlementCapacity Terrain::survey_at(const TerrainStamp &site, const SettlementSearch &settings,
		const std::vector<SettlementLayout> &reserved, const SettlementLayout *exclude, bool expand, SurveyScratch &scratch) const {
	Map out;
	out.width = Map::side + (expand ? 8 : 0);
	const int side = out.width, stride = side * subdivisions + 1;
	const double reach = half_diagonal * side;
	out.origin = site.direction.normalized();
	if (site.kind != TerrainStamp::Kind::Village || !(out.origin.length_squared() > 0) || !(radius > 0)) {
		return out;
	}
	const bool fixed = site.settlement && site.settlement->fixed;
	const auto &limits = settings.plots;
	const double dry = limits.water_level + limits.dry_margin;
	out.patches.resize(side * side);
	ResidentialCluster frame;
	frame.centre = out.origin;
	// Both widths are centred on exactly the same 8 m lattice. Keep only
	// the preceding narrow survey and invalidate on any change of anchor.
	const int inner = Map::side * subdivisions + 1;
	const int ring = (stride - inner) / 2;
	const bool reuse = expand && int(scratch.samples.size()) == inner * inner &&
			(scratch.origin - out.origin).length_squared() == 0;
	std::vector<SurveySample> samples(stride * stride);
	const auto sample = [&](int x, int y) -> const SurveySample & {
		auto &s = samples[y * stride + x];
		if (!s.ready && reuse && x >= ring && x < ring + inner && y >= ring && y < ring + inner) {
			s = scratch.samples[(y-ring)*inner + x-ring];
			if (s.ready) {
				++out.samples;
				if (settings.profile) {
					++settings.profile->reused_samples;
				}
			}
		}
		if (!s.ready) {
			s.up = frame.direction({ double((x - stride / 2) * spacing), double((y - stride / 2) * spacing) }, radius);
			s.height = layers_height(s.up, 0.0);
			s.ready = true;
			++out.samples;
		}
		return s;
	};
	// Cull distant reservations once. Use conservative cell bounds so no
	// junction can cut across a protected corner or a neighbour's shoulder.
	struct Zone { Vec3 up; double extent; int mask; };
	std::vector<Zone> zones;
	const auto zone = [&](Vec3 up, double extent, int mask) {
		if ((up - out.origin).length() * radius <= reach + extent + half_diagonal) {
			zones.push_back({ up, extent + half_diagonal, mask });
		}
	};
	for (const auto &p : prepared) {
		const auto &s = p.stamp;
		if (s.kind == TerrainStamp::Kind::Village && s.seed == site.seed && (s.direction - out.origin).length() * radius < 0.001) {
			continue;
		}
		if (s.kind == TerrainStamp::Kind::Track && !s.protected_site) {
			const auto axis = p.east;
			const int pieces = std::max(1, int(std::ceil(s.size / spacing)));
			if ((s.direction - out.origin).length() * radius <= reach + p.reach + half_diagonal) {
				for (int i = -pieces; i <= pieces; ++i) {
					zone((s.direction * radius + axis * (s.size * i / pieces)).normalized(), 0.5 * (s.height + spacing), Map::Road);
				}
			}
		} else {
			zone(s.direction, p.reach + (s.keeps_free && !fixed ? 2500.0 : 0.0), Map::Protected);
		}
	}
	for (const auto &r : rock_reserves) {
		zone(r.direction, r.radius, Map::Protected);
	}
	const auto corridor = [&](const SettlementRoad &road) {
		if (road.samples.empty() || (road.samples.front().direction - out.origin).length() * radius > reach + road.length + road.half_width + half_diagonal) {
			return;
		}
		for (const auto &p : road.samples) {
			zone(p.direction, road.half_width + 2.5, Map::Road | Map::Reserved);
		}
	};
	for (const auto &other : reserved) {
		if (&other == exclude) {
			continue;
		}
		for (const auto &c : other.clusters) {
			zone(c.centre, c.plan.built + c.blend_width + settings.gap, Map::Reserved);
		}
		for (const auto &road : other.links) {
			corridor(road);
		}
		for (const auto &f : other.facilities) {
			zone(f.site.direction, f.site.size + settings.gap, Map::Reserved);
			corridor(f.access);
		}
	}
	const auto inspect = [&](Map::Patch &p, const SurveySample &s) {
		if (!std::isfinite(s.height) || s.height < dry) {
			p.mask |= Map::Water;
		}
		p.climate = std::max(p.climate, farm_climate(s.up.y, s.height, snow_height));
	};
	for (int i = 0; i < side * side; ++i) {
		auto &p = out.patches[i];
		const int x = i % side * subdivisions, y = i / side * subdivisions;
		const auto &mid = sample(x + 2, y + 2);
		p.height = mid.height;
		inspect(p, mid);
		for (int v : { 0, 4 }) {
			for (int u : { 0, 4 }) {
				inspect(p, sample(x + u, y + v));
			}
		}
		// A consistently steep edge-to-edge rise rules out this cell, not
		// the rest of the survey. Keep ambiguous saddles for refinement.
		const double sw = sample(x, y).height, se = sample(x + 4, y).height;
		const double nw = sample(x, y + 4).height, ne = sample(x + 4, y + 4).height;
		p.east_grade = (se + ne - sw - nw) / (2 * pitch);
		p.north_grade = (nw + ne - sw - se) / (2 * pitch);
		const auto steep = [](double a, double b) {
			return a * b > 0 && std::min(std::abs(a), std::abs(b)) > 0.40 * pitch;
		};
		if (steep(se - sw, ne - nw) || steep(nw - sw, ne - se)) {
			p.mask |= Map::Steep;
		}
		if (near_path(mid.up * radius, half_diagonal)) {
			p.mask |= Map::Protected;
		}
		for (const auto &z : zones) {
			if ((mid.up - z.up).length() * radius <= z.extent) {
				p.mask |= z.mask;
			}
		}
	}
	// Least-squares plane on a symmetric 5 by 5 stencil. Adjacent cells
	// share their samples. Do not refine blocked or wet ground.
	for (int i = 0; i < side * side; ++i) {
		auto &p = out.patches[i];
		if (p.mask & ~Map::Road) {
			continue;
		}
		const int x = i % side * subdivisions + 2, y = i / side * subdivisions + 2;
		p.east_grade = p.north_grade = 0.0;
		p.refined = true;
		++out.refined;
		double lowest_sample = p.height, highest_sample = p.height, mean = 0;
		for (int v = -2; v <= 2; ++v) {
			for (int u = -2; u <= 2; ++u) {
				const auto &s = sample(x + u, y + v);
				inspect(p, s);
				mean += s.height / 25;
				p.east_grade += u * s.height / (50 * spacing);
				p.north_grade += v * s.height / (50 * spacing);
				lowest_sample = std::min(lowest_sample, s.height);
				highest_sample = std::max(highest_sample, s.height);
			}
		}
		for (int v = -2; v <= 2; ++v) {
			for (int u = -2; u <= 2; ++u) {
				const double error = sample(x + u, y + v).height - mean - spacing * (u * p.east_grade + v * p.north_grade);
				p.roughness += error * error / 25;
			}
		}
		p.roughness = std::sqrt(p.roughness);
		// Each pad gets its own feasible elevation interval. Never assume a
		// whole industrial district can be levelled to the same datum.
		if (!p.mask && highest_sample - limits.max_cut <= lowest_sample + limits.max_fill && p.roughness <= 0.6) {
			p.pad_low = highest_sample - limits.max_cut;
			p.pad_high = lowest_sample + limits.max_fill;
			p.pad_level = std::clamp(mean, p.pad_low, p.pad_high);
			p.pad_m2 = pitch * pitch;
		}
		classify(p, limits);
	}
	// Test the natural centreline using the existing grade/earthwork solver.
	// Cell-centre junctions are pinned, so adjacent profiles meet exactly.
	std::vector<std::vector<int>> adjacency(out.patches.size());
	const auto open = [&](int i) { return (out.patches[i].mask & ~Map::Road) == 0; };
	for (int a = 0; a < side * side; ++a) {
		if (!open(a)) {
			continue;
		}
		for (int step : { 1, side - 1, side, side + 1 }) {
			const int b = a + step;
			if (b >= side * side || !open(b)) {
				continue;
			}
			const int dx = b % side - a % side, dy = b / side - a / side;
			if (std::abs(dx) > 1 || dy > 1 || (dx && dy && (!open(a + dx) || !open(a + side)))) {
				continue; // No diagonal shortcuts across the corner of an obstacle.
			}
			SettlementRoad road;
			for (int k = 0; k <= subdivisions; ++k) {
				const auto &s = sample(a % side * subdivisions + 2 + dx * k, a / side * subdivisions + 2 + dy * k);
				road.samples.push_back({ s.up, s.height });
			}
			if (!road.fit_profile(radius, settings.mountain_roads ? 0.20 : 0.15, settings.road_earthwork, dry)) {
				continue;
			}
			const auto &p = out.patches[a], &q = out.patches[b];
			const double cost = road.length * (1.0 + 4 * road.peak_grade + 0.25 * (p.roughness + q.roughness));
			const int index = int(out.links.size());
			out.links.push_back({ a, b, road.length, road.peak_grade, cost });
			adjacency[a].push_back(index);
			adjacency[b].push_back(index);
		}
	}
	// Keep disconnected shelves available to the allocator; never add them
	// to the picked centre's totals. A blocked anchor stays blocked.
	const int centre = side * side / 2;
	if (open(centre)) {
		out.anchor = centre;
	}
	using Visit = std::pair<double, int>;
	std::priority_queue<Visit, std::vector<Visit>, std::greater<Visit>> queue;
	std::vector<double> best(out.patches.size(), 1e30);
	for (int start = 0; start < side * side; ++start) {
		const int root = (centre + start) % (side * side);
		if (!open(root) || out.patches[root].component >= 0) {
			continue;
		}
		queue.push({ 0, root });
		best[root] = 0;
		while (!queue.empty()) {
			const auto [cost, i] = queue.top();
			queue.pop();
			auto &p = out.patches[i];
			if (p.component >= 0) {
				continue;
			}
			p.component = out.components;
			if (root == out.anchor) {
				p.route_cost = cost;
				out.plots += p.plots;
				out.frontage += p.frontage;
				out.farm_m2 += p.farm_m2;
				out.pad_m2 += p.pad_m2;
			}
			for (int k : adjacency[i]) {
				const auto &edge = out.links[k];
				const int j = edge.a == i ? edge.b : edge.a;
				if (cost + edge.cost < best[j]) {
					best[j] = cost + edge.cost;
					if (root == out.anchor) {
						out.patches[j].parent = i;
					}
					queue.push({ best[j], j });
				}
			}
		}
		++out.components;
	}
	if (!expand) {
		scratch.origin = out.origin;
		scratch.samples = std::move(samples);
	}
	return out;
}
} // namespace ign
