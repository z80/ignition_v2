// Farm-only peak allocations. These are game balance settings, not a grid
// simulation. A requested generator or an unbuilt reservation supplies nothing.
#include "ign/terrain.hpp"

#include <algorithm>
#include <queue>
#include <functional>

namespace ign {
namespace {
using Pad = SettlementLayout::Pad;
using Plan = SettlementAllocation;
bool grower(int kind) { return kind == Pad::Glass || kind == Pad::Polar; }

bool clear_of_homes(const SettlementLayout &layout, int cell) {
	const int w = layout.width;
	for (const auto &c : layout.cells) {
		if (c.use == Plan::Housing && std::hypot(cell % w - c.index % w, cell / w - c.index / w) < 4) {
			return false;
		}
	}
	return true;
}
} // namespace

// Reconstruct on cache load as well as bake. Gate endpoints sit halfway
// between cells: use a separate node so a missing half-road cannot connect.
bool SettlementLayout::verify_supply() {
	supply = {};
	const int n = width * width;
	Supply result;
	for (const auto &pad : pads) {
		if (grower(pad.kind)) {
			if (!demand.lighting_required() || (pad.kind == Pad::Polar) != (demand.cultivation == SettlementDemand::Insulated)) {
				return false;
			}
			++result.halls;
		} else if (pad.kind >= Pad::Nuclear) {
			if (result.source >= 0 || pad.kind >= Pad::Count || pad.cell < 0 || pad.cell >= n) {
				return false;
			}
			result.source = pad.cell;
			result.kind = pad.kind;
		}
	}
	if (!result.halls) {
		return result.source < 0;
	}
	if (result.source < 0 || (demand.nuclear_required() && result.kind != Pad::Nuclear) ||
			(result.kind == Pad::SolarHeat && std::max(demand.climate, demand.parcel_climate) >= FarmClimate::Cold) ||
			(result.kind == Pad::Nuclear && !clear_of_homes(*this, result.source))) {
		return false;
	}
	const double area = result.halls * bed_area;
	result.heat_kw = int(std::ceil(area * (demand.nuclear_required() ? 0.18 : 0.10)));
	result.power_kw = int(std::ceil(area * 0.10));
	// Renewable hubs include storage and electric heat pumps (trial COP 3).
	if (result.kind != Pad::Nuclear) {
		result.power_kw += (result.heat_kw + 2) / 3;
	}
	result.available_kw = result.kind == Pad::Nuclear ? 10000 : 6500;
	result.thermal_kw = result.kind == Pad::Nuclear ? 12000 : 5000;
	if (result.power_kw > result.available_kw || result.heat_kw > result.thermal_kw) {
		return false;
	}
	std::vector<int> use(n);
	for (const auto &c : cells) {
		use[c.index] = c.use;
	}
	struct Edge { int to, id; double run; };
	std::vector<std::vector<Edge>> graph(2*n);
	std::vector<SettlementRoad::Sample> junction(2*n);
	std::vector<bool> marked(2*n);
	if (use[result.source] != Plan::Power) {
		return false;
	}
	const auto meets = [&](int i, const SettlementRoad::Sample &p) {
		if (!marked[i]) {
			junction[i] = p;
			marked[i] = true;
		}
		return (junction[i].direction - p.direction).length() < 1e-9 && std::abs(junction[i].elevation - p.elevation) < 0.002;
	};
	const int split = int(links.size()), count = split + int(service.size());
	for (int i = 0; i < count; ++i) {
		const auto &r = i < split ? links[i] : service[i-split];
		int a = r.from, b = r.to;
		if (a < 0 || b < 0 || a >= n || b >= n || use[a] == Plan::Housing || use[b] == Plan::Housing ||
				r.samples.size() < 2 || r.length <= 0 || r.peak_grade > 0.150001) {
			continue;
		}
		if (i < split && use[b] >= Plan::Farm) {
			b += n;
		} else if (i >= split && use[a] < Plan::Farm) {
			a = n + b;
		}
		if (!meets(a, r.samples.front()) || !meets(b, r.samples.back())) {
			continue;
		}
		graph[a].push_back({ b, i, r.length });
		graph[b].push_back({ a, i, r.length });
	}
	using Visit = std::pair<double, int>;
	std::priority_queue<Visit, std::vector<Visit>, std::greater<Visit>> queue;
	std::vector<double> distance(2*n, 1e30);
	std::vector<int> prev(2*n, -1), edge(2*n, -1);
	distance[result.source] = 0;
	queue.push({ 0, result.source });
	while (!queue.empty()) {
		const auto [d, i] = queue.top();
		queue.pop();
		if (d > distance[i]) {
			continue;
		}
		for (auto e : graph[i]) {
			if (d + e.run < distance[e.to]) {
				distance[e.to] = d + e.run;
				prev[e.to] = i;
				edge[e.to] = e.id;
				queue.push({ distance[e.to], e.to });
			}
		}
	}
	std::vector<bool> used(count);
	for (const auto &pad : pads) {
		if (!grower(pad.kind)) {
			continue;
		}
		if (pad.cell < 0 || pad.cell >= n || use[pad.cell] != Plan::Farm || distance[pad.cell] > 4000) {
			return false;
		}
		result.longest = std::max(result.longest, distance[pad.cell]);
		for (int j = pad.cell; j != result.source && !used[edge[j]]; j = prev[j]) {
			used[edge[j]] = true;
			result.routes.push_back(edge[j]);
		}
	}
	supply = std::move(result);
	return true;
}

// Try an existing energy platform, then an extra graded pad off a farm
// lane. Only as a last resort trade one growing hall for its own utility.
void Terrain::supply_farms(SettlementLayout &layout, const SettlementCapacity &map,
		const SettlementSearch &settings) const {
	const auto &d = layout.demand;
	if (!d.lighting_required() || layout.planted_m2 <= 0) {
		return;
	}
	const int w = layout.width, n = w*w;
	std::vector<int> use(n), occupied(n);
	for (const auto &c : layout.cells) {
		use[c.index] = c.use;
	}
	for (const auto &p : layout.pads) {
		occupied[p.cell] = 1;
	}
	const auto source_kind = [&](int i) {
		if (d.nuclear_required() || (d.nuclear && clear_of_homes(layout, i))) {
			return Pad::Nuclear;
		}
		return d.solar && std::max({ d.climate, d.parcel_climate, map.patches[i].climate }) < FarmClimate::Cold ?
				Pad::SolarHeat : Pad::WindHeat;
	};
	const auto allowed = [&](int i) {
		return !d.nuclear_required() || clear_of_homes(layout, i);
	};
	for (auto &p : layout.pads) {
		if (use[p.cell] != Plan::Power || !allowed(p.cell)) {
			continue;
		}
		const int previous = p.kind;
		p.kind = source_kind(p.cell);
		if (layout.verify_supply()) {
			return;
		}
		p.kind = previous;
	}
	ResidentialCluster frame;
	frame.centre = layout.origin;
	const double dry = settings.plots.water_level + settings.plots.dry_margin;
	const size_t original = layout.service.size();
	for (size_t k = 0; k < original; ++k) {
		const int lane = layout.service[k].to;
		if (use[lane] != Plan::Farm || occupied[lane]) {
			continue;
		}
		const auto start = layout.service[k].samples.back();
		for (int delta : { 1, -1, w, -w }) {
			const int i = lane + delta;
			if (i < 0 || i >= n || std::abs(i%w - lane%w) > 1 || use[i] != Plan::Vacant || !allowed(i)) {
				continue;
			}
			const auto &p = map.patches[i];
			if (p.mask || !p.pad_m2 || p.route_cost < 0 || p.pad_level < dry) {
				continue;
			}
			const auto end = frame.direction({ 32.0 * (i%w - w/2) + 13.8 * (lane%w - i%w),
					32.0 * (i/w - w/2) + 13.8 * (lane/w - i/w) }, radius);
			SettlementRoad spur;
			spur.from = lane;
			spur.to = i;
			spur.half_width = 2.0;
			spur.samples.push_back(start);
			for (int j = 1; j < 6; ++j) {
				const double f = double(j) / 6;
				const auto up = (start.direction * (1-f) + end * f).normalized();
				const double level = layers_height(up, 0);
				if (level < dry) {
					break;
				}
				spur.samples.push_back({ up, level });
			}
			spur.samples.push_back({ end, p.pad_level });
			if (spur.samples.size() != 7 || !spur.fit_profile(radius, 0.15, settings.road_earthwork, dry)) {
				continue;
			}
			int gate = lane;
			for (auto it = layout.service.rbegin(); it != layout.service.rend(); ++it) {
				if (it->to == gate && use[it->from] == Plan::Farm) {
					gate = it->from;
				}
			}
			layout.service.push_back(std::move(spur));
			layout.pads.push_back({ i, lane, gate, source_kind(i), p.pad_level, 12, 12 });
			layout.cells.push_back({ i, Plan::Power, -1 });
			if (layout.verify_supply()) {
				std::sort(layout.cells.begin(), layout.cells.end(), [](auto a, auto b) { return a.index < b.index; });
				return;
			}
			layout.cells.pop_back();
			layout.pads.pop_back();
			layout.service.pop_back();
		}
	}
	for (auto &pad : layout.pads) {
		if (!grower(pad.kind) || !allowed(pad.cell) || layout.planted_m2 <= SettlementLayout::bed_area) {
			continue;
		}
		auto &cell = *std::find_if(layout.cells.begin(), layout.cells.end(), [&](auto c) { return c.index == pad.cell; });
		const auto previous = pad.kind;
		cell.use = Plan::Power;
		pad.kind = source_kind(pad.cell);
		if (layout.verify_supply()) {
			layout.planted_m2 = cultivated_area(layout);
			return;
		}
		pad.kind = previous;
		cell.use = Plan::Farm;
	}
	// Never publish an unheated fallback or turn polar reservations into crops.
	std::vector<bool> abandoned(n);
	for (const auto &p : layout.pads) {
		abandoned[p.cell] = grower(p.kind);
		layout.unused_pads += int(abandoned[p.cell]);
	}
	auto &pads = layout.pads;
	pads.erase(std::remove_if(pads.begin(), pads.end(), [&](auto p) { return abandoned[p.cell]; }), pads.end());
	auto &roads = layout.service;
	roads.erase(std::remove_if(roads.begin(), roads.end(), [&](const auto &r) { return abandoned[r.to]; }), roads.end());
	layout.planted_m2 = 0;
	layout.supply = {};
}
} // namespace ign
