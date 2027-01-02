// Grow a service spine from each accepted gate. A cell can carry a lane or
// a level building, never both. The terrain between them stays ungraded.
#include "ign/terrain.hpp"
#include "ign/noise.hpp"

#include <algorithm>
#include <array>
#include <queue>

namespace ign {
namespace {
using Pad = SettlementLayout::Pad;
using Plan = SettlementAllocation;
using Point = Village::Point;
constexpr double pitch = SettlementCapacity::pitch;
constexpr double apron = 13.8; // District kit service socket, measured from the pad centre.

Pad platform(int i, int lane, int gate, int use, const SettlementDemand &d, uint32_t seed, double level) {
	const auto pick = hash3(i, gate, 271, seed);
	int kind;
	if (use == Plan::Farm) {
		kind = d.cultivation == SettlementDemand::Insulated ? Pad::Polar : Pad::Glass;
	} else if (use == Plan::Power) {
		kind = d.solar && pick % 7 ? Pad::Array : (pick % 3 ? Pad::Utility : Pad::Tanks);
	} else {
		constexpr int types[] = { Pad::Workshop, Pad::Dispatch, Pad::HighBay, Pad::Gantry,
			Pad::HighBay, Pad::Workshop, Pad::Tanks, Pad::Dispatch };
		kind = types[pick % 8];
	}
	// Include the loading dock, steps, pipes and legs. Never extend the level
	// bench to the cell edge: the remaining shoulder returns to local terrain.
	constexpr double widths[] = { 11, 12, 13, 12, 13, 12, 12.5, 13, 14 };
	constexpr double depths[] = { 13, 13, 13, 11.5, 11.5, 13, 12, 13, 13 };
	return { i, lane, gate, kind, level, widths[kind], depths[kind] };
}
} // namespace

bool SettlementLayout::clear_site(int index, int use, const SettlementAllocation &plan) const {
	if (use == Plan::Farm && !demand.lighting_required()) {
		return true;
	}
	const bool heavy = (use == Plan::Factory && demand.factory_m2 >= 175000) || (use == Plan::Power && demand.nuclear);
	const int band = heavy ? 3 : 1;
	for (int y = -band; y <= band; ++y) {
		for (int x = -band; x <= band; ++x) {
			const int other = index + y * width + x;
			if (other >= 0 && other < int(plan.cells.size()) && index % width + x >= 0 && index % width + x < width &&
					(!heavy || x*x + y*y < 16) && plan.cells[other].use == Plan::Housing) {
				return false;
			}
		}
	}
	return true;
}

void Terrain::fit_compounds(SettlementLayout &layout, const SettlementCapacity &map,
		const SettlementAllocation &plan, uint32_t seed, const SettlementSearch &settings) const {
	layout.pads.clear();
	layout.service.clear();
	layout.unused_pads = 0;
	layout.buffered = 0;
	const int w = map.width, n = w * w;
	if (w != layout.width || int(plan.cells.size()) != n || int(map.patches.size()) != n) {
		return;
	}
	ResidentialCluster frame;
	frame.centre = map.origin;
	const auto centre = [w](int i) -> Point { return { (i % w - w/2) * pitch, (i / w - w/2) * pitch }; };
	const auto eligible = [&](int i) {
		const auto use = plan.cells[i].use;
		return use == Plan::Factory || use == Plan::Power || (use == Plan::Farm && layout.demand.lighting_required());
	};
	const double dry = settings.plots.water_level + settings.plots.dry_margin;
	const double limit = std::min(0.15, settings.plots.max_path_grade);
	std::vector<std::vector<int>> neighbours(n);
	for (const auto &e : map.links) {
		if (eligible(e.a) && plan.cells[e.a].use == plan.cells[e.b].use &&
				std::abs(e.a % w - e.b % w) + std::abs(e.a / w - e.b / w) == 1) {
			neighbours[e.a].push_back(e.b);
			neighbours[e.b].push_back(e.a);
		}
	}
	// Pin both ends, including the existing road's actual gate sample. Start
	// the last metre of a driveway at pad height, not on a tilted shoulder.
	const auto connect = [&](int from, int to, const SettlementRoad::Sample &start, double depth, double level) {
		SettlementRoad road;
		road.from = from;
		road.to = to;
		road.half_width = depth ? 2.0 : 2.5;
		const auto a = centre(from), b = centre(to);
		const double t = depth / pitch;
		const Vec3 end = frame.direction({ b.x + t * (a.x - b.x), b.y + t * (a.y - b.y) }, radius);
		const double run = (start.direction - end).length() * radius;
		const int steps = std::max(2, int(std::ceil(run / 4)));
		road.samples.push_back(start);
		for (int j = 1; j < steps; ++j) {
			const double f = double(j) / steps;
			const auto up = (start.direction * (1 - f) + end * f).normalized();
			const double h = layers_height(up, 0);
			if (h < dry) {
				return SettlementRoad{};
			}
			road.samples.push_back({ up, h });
		}
		road.samples.push_back({ end, level });
		if (!road.fit_profile(radius, limit, settings.road_earthwork, dry)) {
			return SettlementRoad{};
		}
		return road;
	};
	// Multi-source growth. Prioritize branches that can serve several pads
	// and prefer a straight continuation over a turn of equal cost.
	struct Branch {
		int score, from, to;
		bool operator<(const Branch &b) const {
			return score != b.score ? score < b.score : (to != b.to ? to > b.to : from > b.from);
		}
	};
	std::priority_queue<Branch> queue;
	std::vector<int> gate(n, -1), parent(n, -1), frontage(n, 0);
	std::vector<SettlementRoad::Sample> junction(n);
	const auto branch = [&](int i, int next) {
		int free = 0;
		for (int k : neighbours[next]) {
			free += gate[k] < 0 && !frontage[k];
		}
		const int straight = next - i == i - parent[i];
		return Branch{ 10 * free + straight, i, next };
	};
	const auto add = [&](int i, int origin, SettlementRoad road) {
		gate[i] = origin;
		parent[i] = road.from;
		junction[i] = road.samples.back();
		layout.service.push_back(std::move(road));
		for (int k : neighbours[i]) {
			++frontage[k];
		}
		for (int k : neighbours[i]) {
			if (gate[k] < 0) {
				queue.push(branch(i, k));
			}
		}
	};
	for (const auto &r : layout.links) {
		if (!eligible(r.to) || r.samples.empty()) {
			continue;
		}
		auto road = connect(r.from, r.to, r.samples.back(), 0, map.patches[r.to].height);
		if (!road.samples.empty()) {
			add(r.to, r.to, std::move(road));
		}
	}
	while (!queue.empty()) {
		const auto b = queue.top();
		queue.pop();
		if (gate[b.to] >= 0) {
			continue;
		}
		const auto current = branch(b.from, b.to);
		if (current.score < 10) {
			continue; // No new land unlocked: retain this cell as a building.
		}
		if (current.score != b.score) {
			queue.push(current);
			continue;
		}
		auto road = connect(b.from, b.to, junction[b.from], 0, map.patches[b.to].height);
		if (!road.samples.empty()) {
			add(b.to, gate[b.from], std::move(road));
		}
	}
	for (int i = 0; i < n; ++i) {
		if (!eligible(i) || gate[i] >= 0) {
			continue;
		}
		// Retain lane access through the verge, but no pad earthworks there.
		if (!layout.clear_site(i, plan.cells[i].use, plan)) {
			++layout.buffered;
			continue;
		}
		const auto &p = map.patches[i];
		SettlementRoad best;
		double cost = 1e30;
		for (int lane : neighbours[i]) {
			if (gate[lane] < 0 || !p.pad_m2 || p.mask) {
				continue;
			}
			const double delta = (pitch - apron) * limit * 0.995;
			const double lo = std::max({ p.pad_low, dry, junction[lane].elevation - delta });
			const double hi = std::min(p.pad_high, junction[lane].elevation + delta);
			if (hi < lo) {
				continue;
			}
			const double target = std::clamp(p.pad_level, lo, hi);
			for (double level : { target, std::clamp(junction[lane].elevation, lo, hi) }) {
				auto road = connect(lane, i, junction[lane], apron, level);
				const double score = std::abs(level - p.pad_level) + road.peak_grade * 5;
				if (!road.samples.empty() && score < cost) {
					best = std::move(road);
					cost = score;
				}
			}
		}
		if (best.samples.empty()) {
			++layout.unused_pads;
			continue;
		}
		layout.pads.push_back(platform(i, best.from, gate[best.from], plan.cells[i].use,
				layout.demand, seed, best.samples.back().elevation));
		layout.service.push_back(std::move(best));
	}
}
} // namespace ign
