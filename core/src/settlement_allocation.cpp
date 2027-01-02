// S8b.9a: reserve land on a survey, without grading the terrain or placing lots.
#include "ign/terrain.hpp"

#include <algorithm>
#include <functional>
#include <queue>

namespace ign {
namespace {
using Plan = SettlementAllocation;
using Map = SettlementCapacity;
constexpr int pitch = Map::pitch;
constexpr double unreachable = 1e30;

struct Edge { int to; double cost; };
using Graph = std::vector<std::vector<Edge>>;
using Visit = std::pair<double, int>;

bool road(Plan::Use u) { return u == Plan::Plaza || u == Plan::Corridor; }

struct Paths {
	std::vector<double> cost;
	std::vector<int> next;
	Paths(const Graph &graph, const Plan &plan) : cost(graph.size(), unreachable), next(graph.size(), -1) {
		const int count = int(graph.size());
		std::priority_queue<Visit, std::vector<Visit>, std::greater<Visit>> queue;
		for (int i = 0; i < count; ++i) {
			if (road(plan.cells[i].use)) {
				queue.push({ 0, i });
				cost[i] = 0;
			}
		}
		while (!queue.empty()) {
			const auto [d, i] = queue.top();
			queue.pop();
			if (d > cost[i]) {
				continue;
			}
			for (auto [j, step] : graph[i]) {
				if (plan.cells[j].use == Plan::Vacant && d + step < cost[j]) {
					cost[j] = d + step;
					next[j] = i;
					queue.push({ cost[j], j });
				}
			}
		}
	}
	void connect(Plan &plan, int i) const {
		while (i >= 0 && next[i] >= 0) {
			plan.cells[i] = { Plan::Corridor, -1, 0, next[i] };
			i = next[i];
		}
	}
};

struct Planner {
	const int side, count;
	double distance(int a, int b) const {
		return pitch * std::hypot(a % side - b % side, a / side - b / side);
	}
	const Map &map;
	const SettlementRequest &request;
	const SettlementDemand &demand;
	SettlementWeights::Range bounds;
	Graph graph;
	std::vector<double> support;

	Planner(const Map &m, const SettlementRequest &r, const SettlementDemand &d) :
			side(m.width), count(side * side), map(m), request(r), demand(d), bounds(SettlementWeights::ranges[r.category]), graph(count), support(count) {
		// Full-edge frontage only. A diagonal corner is not a usable street
		// connection or an entrance to a neighbouring industrial parcel.
		for (const auto &link : map.links) {
			const int a = link.a, b = link.b;
			if (distance(a, b) != pitch || map.patches[a].route_cost < 0 || map.patches[b].route_cost < 0) {
				continue;
			}
			graph[a].push_back({ b, link.cost });
			graph[b].push_back({ a, link.cost });
		}
		for (int i = 0; i < count; ++i) {
			for (auto e : graph[i]) {
				support[i] += map.patches[e.to].plots;
				for (auto f : graph[e.to]) {
					if (f.to != i) {
						support[i] += 0.25 * map.patches[f.to].plots;
					}
				}
			}
		}
	}

	// Choose promising patches rather than bearings on a prescribed ring.
	// Reward usable neighbours and short connections to the existing tree.
	void centres(Plan &plan, int target, int span) const {
		const int root = map.anchor;
		plan.cells[root] = { Plan::Plaza, 0, 0, -1 };
		plan.districts.push_back({ root });
		const double reach = std::max(double(pitch), (span - 2.0 * pitch) / (target == 2 ? 1.3 : 2.0));
		for (int k = 1; k < target; ++k) {
			const Paths paths(graph, plan);
			double best = unreachable;
			int chosen = -1;
			for (int i = 0; i < count; ++i) {
				if (paths.next[i] < 0 || support[i] < 3 || !map.patches[i].plots) {
					continue;
				}
				double nearest = unreachable, farthest = 0;
				for (const auto &district : plan.districts) {
					const double gap = distance(i, district.centre);
					nearest = std::min(nearest, gap);
					farthest = std::max(farthest, gap);
				}
				if (nearest < 2 * pitch || farthest + 2 * pitch > bounds.max_span) {
					continue;
				}
				const double target_gap = k < 3 ? reach : std::max(2.5 * pitch, 0.55 * reach);
				const double score = 1.6 * std::abs(nearest - target_gap) + 0.34 * paths.cost[i] - 9 * support[i]
						+ 0.10 * map.patches[i].route_cost + (k == 2 ? std::abs(farthest + 2 * pitch - span) : 0.0);
				if (score < best) {
					best = score;
					chosen = i;
				}
			}
			if (chosen < 0) {
				break;
			}
			paths.connect(plan, chosen);
			plan.districts.push_back({ chosen });
		}
	}

	// Add short branches where they unlock frontage. Never count both the
	// corridor and the frontage it replaces as housing capacity.
	void branches(Plan &plan, int span) const {
		std::vector<int> frontage(count), spine;
		int slots = 0;
		const auto expose = [&](int i) {
			spine.push_back(i);
			for (auto e : graph[i]) {
				if (!road(plan.cells[e.to].use) && !frontage[e.to]++) {
					slots += map.patches[e.to].plots;
				}
			}
		};
		for (int i = 0; i < count; ++i) {
			if (road(plan.cells[i].use)) {
				expose(i);
			}
		}
		for (int step = 0; step < request.homes && slots < request.homes * 1.12; ++step) {
			int choice = -1, parent = -1;
			double best = unreachable;
			for (int i = 0; i < count; ++i) {
				if (!frontage[i] || road(plan.cells[i].use)) {
					continue;
				}
				double nearest = unreachable, farthest = 0;
				for (const auto &d : plan.districts) {
					nearest = std::min(nearest, distance(i, d.centre));
					farthest = std::max(farthest, distance(i, d.centre));
				}
				if (farthest + pitch > bounds.max_span || std::any_of(spine.begin(), spine.end(), [&](int j) {
					return distance(i, j) + 2 * pitch > bounds.max_span;
				})) {
					continue;
				}
				int gain = -map.patches[i].plots, from = -1;
				double cost = unreachable;
				for (auto e : graph[i]) {
					if (road(plan.cells[e.to].use)) {
						if (e.cost < cost) {
							from = e.to;
							cost = e.cost;
						}
					} else if (!frontage[e.to]) {
						gain += map.patches[e.to].plots;
					}
				}
				const double score = 0.65 * nearest + cost - 22 * gain - 2 * support[i]
						+ 0.5 * std::max(0.0, farthest + pitch - span);
				if (score < best) {
					choice = i;
					parent = from;
					best = score;
				}
			}
			if (choice < 0) {
				break;
			}
			slots -= map.patches[choice].plots;
			plan.cells[choice] = { Plan::Corridor, -1, 0, parent };
			expose(choice);
		}
	}

	void housing(Plan &plan) const {
		// Partition only the connected street tree. A nearby lot across a
		// cliff cannot borrow frontage from an unreachable neighbourhood.
		std::queue<int> queue;
		std::vector<int> depth(count, -1);
		for (int d = 0; d < int(plan.districts.size()); ++d) {
			const int centre = plan.districts[d].centre;
			plan.cells[centre].district = d;
			depth[centre] = 0;
			queue.push(centre);
		}
		while (!queue.empty()) {
			const int i = queue.front();
			queue.pop();
			for (auto e : graph[i]) {
				auto &c = plan.cells[e.to];
				if (road(c.use) && depth[e.to] < 0 && (c.access == i || plan.cells[i].access == e.to)) {
					c.district = plan.cells[i].district;
					depth[e.to] = depth[i] + 1;
					queue.push(e.to);
				}
			}
		}
		std::vector<Visit> candidates;
		std::vector<int> access(count, -1), occupied;
		for (int i = 0; i < count; ++i) {
			if (road(plan.cells[i].use)) {
				occupied.push_back(i);
				continue;
			}
			const auto &p = map.patches[i];
			if (!p.plots || !p.frontage) {
				continue;
			}
			double best = unreachable;
			for (auto e : graph[i]) {
				const int d = plan.cells[e.to].district;
				if (d < 0) {
					continue;
				}
				const double score = 12 * depth[e.to] + e.cost + 8 * p.roughness - 6 * p.plots - (d == 0 ? 8 : 0);
				if (score < best) {
					access[i] = e.to;
					best = score;
				}
			}
			if (access[i] >= 0) {
				candidates.push_back({ best, i });
			}
		}
		// Protect separate service exits where frontage allows.
		int available = 0;
		for (auto candidate : candidates) {
			available += map.patches[candidate.second].plots;
		}
		std::vector<int> exits;
		const int services = int(demand.factory_m2 > 0) + int(demand.productive_m2 > 0) + int(demand.energy_m2 > 0);
		for (int k = 0; k < services && available >= request.homes + 2 * (k + 1); ++k) {
			int exit = -1;
			double far = -1;
			for (auto candidate : candidates) {
				const int i = candidate.second;
				double gap = distance(map.anchor, i);
				for (int other : exits) {
					gap = std::min(gap, distance(other, i));
				}
				if (gap > far && std::any_of(graph[i].begin(), graph[i].end(), [&](Edge e) {
					return !road(plan.cells[e.to].use) && access[e.to] < 0;
				})) {
					exit = i;
					far = gap;
				}
			}
			if (exit < 0) {
				break;
			}
			exits.push_back(exit);
		}
		std::sort(candidates.begin(), candidates.end());
		for (auto candidate : candidates) {
			const int i = candidate.second;
			if (std::find(exits.begin(), exits.end(), i) != exits.end() || plan.homes == request.homes) {
				continue;
			}
			if (std::any_of(occupied.begin(), occupied.end(), [&](int j) { return distance(i, j) + pitch > bounds.max_span; })) {
				continue;
			}
			const auto &p = map.patches[i];
			const int homes = std::min(request.homes - plan.homes, p.plots);
			const int d = plan.cells[access[i]].district;
			plan.cells[i] = { Plan::Housing, d, homes, access[i] };
			plan.districts[d].homes += homes;
			plan.districts[d].frontage += p.frontage;
			plan.homes += homes;
			occupied.push_back(i);
		}
		for (int i : occupied) {
			for (int j : occupied) {
				plan.span = std::max(plan.span, pitch + distance(i, j));
			}
		}
		plan.missing_homes = request.homes - plan.homes;
		plan.fits = !plan.missing_homes && plan.span >= bounds.min_span && plan.span <= bounds.max_span &&
				int(plan.districts.size()) >= bounds.min_clusters &&
				std::all_of(plan.districts.begin(), plan.districts.end(), [](const auto &d) { return d.homes > 0; });
	}

	// Reserve contiguous shelves from an accessible gate. A service lane is
	// never counted as productive area. Permit bounded splits, not scattered
	// single cells accumulated from across the survey.
	int reserve(Plan &plan, Plan::Use use, int wanted, int blocks = 5) const {
		if (wanted <= 0) {
			return 0;
		}
		const bool setback = (use == Plan::Factory && demand.factory_m2 >= 175000) || (use == Plan::Power && demand.nuclear);
		std::vector<int> capacity(count);
		for (int i = 0; i < count; ++i) {
			const auto &p = map.patches[i];
			if (p.route_cost < 0 || p.mask || plan.cells[i].use != Plan::Vacant) {
				continue;
			}
			if (use == Plan::Farm) {
				if ((demand.cultivation == SettlementDemand::Outdoor && p.climate >= FarmClimate::Cold) ||
						(p.climate == FarmClimate::Snowy && !demand.nuclear_required())) {
					continue;
				}
				capacity[i] = demand.cultivation == SettlementDemand::Outdoor ? p.farm_m2 : std::min(p.farm_m2, p.pad_m2);
			} else {
				if (use == Plan::Power && demand.solar && p.climate >= FarmClimate::Cold) {
					continue;
				}
				capacity[i] = p.pad_m2;
			}
			if (setback && capacity[i]) {
				for (int j = 0; j < count; ++j) {
					if (plan.cells[j].use == Plan::Housing && distance(i, j) < 4 * pitch) {
						capacity[i] = 0;
						break;
					}
				}
			}
		}
		int reserved = 0;
		for (int block = 0; block < blocks && reserved < wanted; ++block) {
			const Paths paths(graph, plan);
			int gate = -1;
			double best = unreachable;
			for (int i = 0; i < count; ++i) {
				if (paths.next[i] < 0 || !capacity[i]) {
					continue;
				}
				int room = 0;
				for (auto e : graph[i]) {
					room += capacity[e.to] && plan.cells[e.to].use == Plan::Vacant;
				}
				const double score = paths.cost[i] - 18 * room + 0.1 * map.patches[i].route_cost;
				if ((room || (blocks > 5 && wanted - reserved <= capacity[i])) && score < best) {
					gate = i;
					best = score;
				}
			}
			if (gate < 0) {
				break;
			}
			paths.connect(plan, paths.next[gate]);
			std::priority_queue<Visit, std::vector<Visit>, std::greater<Visit>> frontier;
			std::vector<int> parent(count, -1);
			parent[gate] = paths.next[gate];
			frontier.push({ 0, gate });
			while (!frontier.empty() && reserved < wanted) {
				const int i = frontier.top().second;
				frontier.pop();
				plan.cells[i] = { use, -1, 0, parent[i] };
				reserved += capacity[i];
				if (use == Plan::Farm) {
					plan.coldest_farm = std::max(plan.coldest_farm, map.patches[i].climate);
				}
				for (auto e : graph[i]) {
					if (parent[e.to] < 0 && capacity[e.to] && plan.cells[e.to].use == Plan::Vacant) {
						parent[e.to] = i;
						frontier.push({ distance(e.to, gate) + e.cost, e.to });
					}
				}
			}
		}
		return reserved;
	}
};
} // namespace

SettlementAllocation allocate_neighbourhoods(const SettlementCapacity &map,
		const SettlementRequest &request, const SettlementDemand &demand) {
	const int count = map.width * map.width;
	Plan result;
	result.missing_homes = request.homes;
	result.missing_farm_m2 = demand.productive_m2;
	result.missing_factory_m2 = demand.factory_m2;
	result.missing_power_m2 = demand.energy_m2;
	if (map.patches.size() != count || map.anchor < 0 || map.anchor >= count || !map.patches[map.anchor].plots ||
			request.category >= SettlementWeights::Count || request.homes <= 0) {
		return result;
	}
	const Planner planner(map, request, demand);
	const auto &range = planner.bounds;
	const int preferred = std::clamp(request.span_m, range.min_span, range.max_span);
	double best = unreachable;
	for (int n = range.min_clusters; n <= range.max_clusters; ++n) {
		for (int span : { preferred, range.min_span }) {
			Plan trial;
			trial.cells.resize(count);
			planner.centres(trial, n, span);
			planner.branches(trial, span);
			planner.housing(trial);
			// Compare actual non-overlapping reservations, not the survey's
			// independent totals. Never sacrifice a home for a utility pad.
			trial.factory_m2 = planner.reserve(trial, Plan::Factory, demand.factory_m2);
			trial.power_m2 = planner.reserve(trial, Plan::Power, demand.energy_m2);
			trial.farm_m2 = planner.reserve(trial, Plan::Farm, demand.productive_m2);
			trial.missing_farm_m2 = std::max(0, demand.productive_m2 - trial.farm_m2);
			trial.missing_factory_m2 = std::max(0, demand.factory_m2 - trial.factory_m2);
			trial.missing_power_m2 = std::max(0, demand.energy_m2 - trial.power_m2);
			const int missing = trial.missing_factory_m2 + trial.missing_power_m2 + trial.missing_farm_m2;
			const double score = (trial.fits ? 0 : 1e10) + 1e7 * trial.missing_homes + missing * 0.02 +
					90 * std::abs(int(trial.districts.size()) - request.clusters) + std::abs(trial.span - preferred);
			if (score < best) {
				best = score;
				result = std::move(trial);
			}
		}
	}
	return result;
}
void retry_services(const SettlementCapacity &map, const SettlementRequest &request,
		const SettlementDemand &demand, SettlementAllocation &plan, bool relocate) {
	if (plan.cells.empty() || plan.cells.size() != map.patches.size()) {
		return;
	}
	if (relocate) {
		// Housing corridors have a district owner; service spurs never do.
		for (auto &c : plan.cells) {
			if (c.district < 0) {
				c = {};
			}
		}
		plan.farm_m2 = plan.factory_m2 = plan.power_m2 = 0;
		plan.coldest_farm = FarmClimate::Warm;
	}
	const Planner planner(map, request, demand);
	const auto factory = [&]() {
		plan.factory_m2 += planner.reserve(plan, Plan::Factory, demand.factory_m2 - plan.factory_m2, 12);
	};
	if (!relocate) {
		factory();
	}
	plan.power_m2 += planner.reserve(plan, Plan::Power, demand.energy_m2 - plan.power_m2, 12);
	if (relocate) {
		factory();
	}
	plan.farm_m2 += planner.reserve(plan, Plan::Farm, demand.productive_m2 - plan.farm_m2, 12);
	plan.missing_farm_m2 = std::max(0, demand.productive_m2 - plan.farm_m2);
	plan.missing_factory_m2 = std::max(0, demand.factory_m2 - plan.factory_m2);
	plan.missing_power_m2 = std::max(0, demand.energy_m2 - plan.power_m2);
}

} // namespace ign
