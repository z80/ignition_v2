// Inspection pass between capacity allocation and local fallback. The grid
// reserves land; all heights, bearings and junctions below are in real metres.
#include "ign/terrain.hpp"
#include "ign/noise.hpp"

#include <algorithm>
#include <chrono>
#include <set>

namespace ign {
namespace {
using Map = SettlementCapacity;
using Plan = SettlementAllocation;
using Point = Village::Point;
constexpr double pitch = Map::pitch;
double lane_position(int repair) {
	return repair == 2 ? -9.0 : repair >= 3 ? -10.6 : -10.0;
}

Point centre(int i, int side) {
	return { (i % side - side / 2) * pitch, (i / side - side / 2) * pitch };
}

bool street(Plan::Use u) { return u == Plan::Plaza || u == Plan::Corridor; }

// Local X follows the frontage. Turn it towards the contour within the
// reserved width; short single-house branches have more freedom to rotate.
bool make_row(const Terrain &t, ResidentialCluster &row, int cell, int side, int repair, const Plan::Cell &lot,
		uint32_t seed, double source_height, const SettlementSearch &settings, SettlementLayout::Diagnostics &stats) {
	const auto survey = t.survey_settlement(row.centre, 14, settings.plots.water_level);
	if (!survey || lot.homes < 1 || lot.homes > 2) {
		return false;
	}
	row.plane = *survey;
	const double lane = lane_position(repair);
	row.frontage = true;
	row.plan.size = row.plan.built = 16;
	row.blend_width = 8;
	row.smoothing = 1;
	const auto a = centre(lot.access, side), b = centre(cell, side);
	const double facing = std::atan2(a.x - b.x, b.y - a.y);
	const double along = survey->east_grade * std::cos(facing) + survey->north_grade * std::sin(facing);
	const double across = survey->north_grade * std::cos(facing) - survey->east_grade * std::sin(facing);
	const double swing = lot.homes == 1 ? 0.36 : 0.12;
	const double angle = survey->grade() < 0.01 ? 0.0 : std::remainder(std::atan2(-along, across), pi);
	row.turn = facing + std::clamp(angle, -swing, swing);
	if (repair == 1) {
		row.turn = facing + (angle > 0 ? -0.08 : 0.08);
	} else if (repair == 2) {
		row.turn = facing;
	}
	const double cs = std::cos(row.turn), sn = std::sin(row.turn);
	const double grade = std::clamp(survey->east_grade * cs + survey->north_grade * sn, -0.14, 0.14);
	const double fall = std::clamp(survey->north_grade * cs - survey->east_grade * sn, -0.115, 0.115);
	row.plane.east_grade = grade * cs - fall * sn;
	row.plane.north_grade = grade * sn + fall * cs;
	// The connection ends at the frontage, not at the centre of the cell.
	// Reserve the grade budget for this shorter run before pinning doors.
	const double rise = (pitch + lane) * 0.14;
	if (repair >= 2) {
		row.plane.elevation = 0.5 * (survey->centre + survey->elevation);
	}
	const double entry = row.reference_height({ 0, lane });
	row.plane.elevation += std::clamp(entry, source_height - rise, source_height + rise) - entry;
	// The shared T is a real vertex. Terminate at the last driveway rather
	// than extending a full-width lane into the next reservation.
	Village::Way way;
	way.half_width = 1.35;
	way.points.push_back({ 0, lane });
	for (int slot = 0; slot < lot.homes; ++slot) {
		Village::House h;
		const int stable = Map::side * (cell / side - side / 2 + Map::side / 2) + cell % side - side / 2 + Map::side / 2;
		h.seed = hash3(stable, slot, side == Map::side || (std::abs(b.x) <= 512 && std::abs(b.y) <= 512) ? 91 : cell + 1000, seed);
		Random rng(h.seed);
		const int kinds[] = { Village::House::Cottage, Village::House::Tall, Village::House::Corner, Village::House::Long };
		h.set_kind(kinds[int(rng.next() * (lot.homes == 1 ? 4 : 3))]);
		h.at = { lot.homes == 1 ? 0.0 : (slot ? 7.35 : -7.35), -0.75 + rng.next() };
		if (repair == 1) {
			h.at.y += 0.9;
		} else if (repair >= 2) {
			h.at.y = 0.5;
		}
		const auto door = h.entrance();
		const Point foot{ door.x, lane };
		row.plan.houses.push_back(h);
		row.plan.ways.push_back({ { door, foot }, 0.65 });
		if (foot.x != 0) {
			way.points.push_back(foot);
		}
	}
	if (way.points.size() == 1) {
		way.points.push_back({ 2, lane });
	}
	std::sort(way.points.begin(), way.points.end(), [](Point a, Point b) { return a.x < b.x; });
	row.plan.ways.insert(row.plan.ways.begin(), way);
	if (!t.fit_plots(row, settings.plots)) {
		++stats.foundation;
		return false;
	}
	if (!t.fit_streets(row, settings, stats)) {
		++stats.street_failures;
		return false;
	}
	for (const auto &h : row.plan.houses) {
		// Keep the true corners inside the supported part of the blend and
		// leave at least five metres beyond the rear of the building.
		if (std::hypot(std::abs(h.at.x) + h.half_x + 0.08, std::abs(h.at.y) + h.half_y + 0.08) > 14 ||
				h.at.y + h.half_y + 5 > 14) {
			return false;
		}
		const double base = row.plots[&h - row.plan.houses.data()].base;
		for (int x = -1; x <= 1; ++x) {
			for (int y = -1; y <= 1; ++y) {
				const Point corner{ h.at.x + x * h.half_x, h.at.y + y * h.half_y };
				const double natural = t.layers_height(row.direction(corner, t.radius), 0);
				if (base - natural > settings.plots.max_fill || natural - base > settings.plots.max_cut ||
						natural < settings.plots.water_level + settings.plots.dry_margin) {
					++stats.foundation;
					return false;
				}
			}
		}
	}
	return true;
}

// A bounded curve inside the two adjacent cells. Prefer a contour bend
// only when it costs less cut/fill or grade than the direct alignment.
SettlementRoad segment(const Terrain &t, Vec3 a, Vec3 b, double start, double end,
		double width, const SettlementSearch &settings, const ResidentialCluster *row, bool reroute = false) {
	const double dry = settings.plots.water_level + settings.plots.dry_margin;
	const Vec3 side_axis = a.cross(b).normalized();
	const double length = (b - a).length() * t.radius;
	const int steps = int(std::ceil(std::hypot(length, reroute ? 42.0 : 30.0)));
	SettlementRoad best;
	double least = 1e30;
	for (double bend : { 0.0, 2.5, -2.5, 5.0, -5.0, 7.5, -7.5, 9.0, -9.0, 10.5, -10.5 }) {
		if (!reroute && std::abs(bend) > 7.5) {
			break;
		}
		// The path must pass through the middle sample. Its two chords
		// lower-bound length, and rise / length lower-bounds peak grade.
		// Length + 10*rise/length increases on the feasible length range.
		if (!best.samples.empty()) {
			const double f = double(steps / 2) / steps;
			const Vec3 mid = (a * (1 - f) + b * f + side_axis * (4 * bend * f * (1 - f) / t.radius)).normalized();
			const double lower = ((a - mid).length() + (b - mid).length()) * t.radius;
			const double rise = std::abs(end - start);
			if (lower > 0 && lower * lower >= 10 * rise && lower + 10 * rise / lower > least + 1e-7) {
				continue;
			}
		}
		SettlementRoad road;
		road.samples.reserve(steps + 1);
		road.half_width = width;
		road.bends = bend != 0.0;
		double error = 0;
		for (int j = 0; j <= steps; ++j) {
			const double f = double(j) / steps;
			const Vec3 up = (a * (1 - f) + b * f + side_axis * (4 * bend * f * (1 - f) / t.radius)).normalized();
			double level = t.layers_height(up, 0);
			if (row) {
				const double d = (up - row->centre).length() * t.radius;
				if (d < 15.95) {
					const double u = std::clamp((15.95 - d) / 1.95, 0.0, 1.0);
					level += u * u * (3 - 2 * u) * (t.cluster_height(*row, row->local(up, t.radius)) - level);
				}
			}
			if (level < dry || !std::isfinite(level)) {
				break;
			}
			error += std::abs(level - (start + f * (end - start)));
			road.samples.push_back({ up, j == 0 ? start : j == steps ? end : level });
		}
		if (int(road.samples.size()) != steps + 1 || !road.fit_profile(t.radius, settings.mountain_roads ? 0.20 : 0.15,
				settings.road_earthwork, dry)) {
			continue;
		}
		const double score = road.length + 10 * road.peak_grade + 4 * error / steps;
		if (score < least) {
			best = std::move(road);
			least = score;
		}
	}
	return best;
}
} // namespace

// Keep every accepted road and doorstep. Only new access spurs and gates
// need fitting; edges internal to a farm are handled by its own lane tree.
bool Terrain::add_farm_roads(SettlementLayout &layout, const Map &map, const Plan &before,
		const Plan &after, const SettlementSearch &settings, int &failed) const {
	ResidentialCluster frame;
	frame.centre = map.origin;
	for (int i = 0; i < int(after.cells.size()); ++i) {
		const auto &cell = after.cells[i];
		if (before.cells[i].use != Plan::Vacant || cell.use == Plan::Vacant) {
			continue;
		}
		const int j = cell.access;
		if (j < 0 || (!street(after.cells[j].use) && cell.use != Plan::Corridor)) {
			continue;
		}
		const bool gate = cell.use == Plan::Farm;
		const auto start = frame.direction(centre(j, map.width), radius);
		auto end = frame.direction(centre(i, map.width), radius);
		if (gate) {
			end = (start + end).normalized();
		}
		auto road = segment(*this, start, end, map.patches[j].height,
				gate ? layers_height(end, 0) : map.patches[i].height, gate ? 2.4 : 1.9, settings, nullptr, true);
		const bool diagonal = i % map.width != j % map.width && i / map.width != j / map.width;
		if (road.samples.empty() || (diagonal && road.bends)) {
			failed = i;
			return false;
		}
		road.from = j;
		road.to = i;
		layout.links.push_back(std::move(road));
	}
	return true;
}

StreetPlan Terrain::grow_streets(const SettlementCapacity &map, const SettlementAllocation &plan,
		uint32_t seed, const SettlementSearch &settings, const std::vector<int> &repairs) const {
	using namespace std::chrono;
	const auto start = steady_clock::now();
	StreetPlan out;
	const int side = map.width, count = side * side;
	if (map.anchor < 0 || map.anchor >= count || map.patches.size() != count || plan.cells.size() != count ||
			plan.cells[map.anchor].use != Plan::Plaza) {
		return out;
	}
	auto &layout = out.layout;
	ResidentialCluster frame;
	frame.centre = map.origin;
	std::set<std::pair<int, int>> edges;
	for (const auto &e : map.links) {
		edges.insert(std::minmax(e.a, e.b));
	}
	std::vector<int> parent(count, -1);
	for (int i = 0; i < count; ++i) {
		const auto &cell = plan.cells[i];
		if (i == map.anchor || cell.use == Plan::Vacant) {
			continue;
		}
		const int repair = i < int(repairs.size()) ? repairs[i] : 0;
		const int j = cell.access;
		if (j < 0 || j >= count || !edges.count(std::minmax(i, j)) || map.patches[i].route_cost < 0 ||
				std::abs(i % side - j % side) + std::abs(i / side - j / side) != 1) {
			out.failed.push_back(i);
			continue;
		}
		const bool gate = cell.use == Plan::Farm || cell.use == Plan::Factory || cell.use == Plan::Power;
		if (!street(plan.cells[j].use)) {
			// Interior service land is not a street. Its access chain terminates
			// at the gate; internal module circulation belongs to I7.
			if (gate && plan.cells[j].use == cell.use) {
				parent[i] = j;
			} else {
				out.failed.push_back(i);
			}
			continue;
		}
		const auto from = frame.direction(centre(j, side), radius);
		Vec3 to = frame.direction(centre(i, side), radius);
		double level = map.patches[i].height;
		ResidentialCluster row;
		if (cell.use == Plan::Housing) {
			row.centre = to;
			if (!make_row(*this, row, i, side, repair, cell, seed, map.patches[j].height, settings, layout.attempts)) {
				out.failed.push_back(i);
				continue;
			}
			const double lane = lane_position(repair);
			to = row.direction({ 0, lane }, radius);
			level = cluster_height(row, { 0, lane });
		} else if (gate) {
			to = (from + to).normalized();
			level = layers_height(to, 0);
		}
		auto link = segment(*this, from, to, map.patches[j].height, level,
				gate ? 2.4 : cell.use == Plan::Housing ? 1.35 : 1.9, settings, cell.use == Plan::Housing ? &row : nullptr, repair >= 3);
		if (link.samples.empty()) {
			++layout.attempts.link_failures;
			out.failed.push_back(i);
			continue;
		}
		if (cell.use == Plan::Housing) {
			out.frontages.push_back(i);
			layout.homes += cell.homes;
			layout.clusters.push_back(std::move(row));
		} else if (gate) {
			out.gates.push_back(i);
		}
		parent[i] = j;
		link.from = j;
		link.to = i;
		layout.links.push_back(std::move(link));
	}
	// Where two neighbouring reservations face the same continuous street,
	// extend the two outer ends towards each other. Pin both driveway levels;
	// a steep interruption leaves the original short branches intact.
	for (size_t i = 0; i < out.frontages.size(); ++i) {
		const int a = out.frontages[i];
		const int forward = a - plan.cells[a].access;
		const int across = std::abs(forward) == side ? 1 : side;
		const int b = a + across;
		const auto it = std::lower_bound(out.frontages.begin(), out.frontages.end(), b);
		if (it == out.frontages.end() || *it != b || b - plan.cells[b].access != forward ||
				!edges.count({ a, b }) || !edges.count({ a - forward, b - forward })) {
			continue;
		}
		const auto &left = layout.clusters[i].streets.front().samples;
		const auto &right = layout.clusters[it - out.frontages.begin()].streets.front().samples;
		const bool positive = forward == side || forward == -1;
		const auto &start = positive ? left.back() : left.front();
		const auto &end = positive ? right.front() : right.back();
		auto join = segment(*this, start.direction, end.direction, start.elevation, end.elevation, 1.35, settings, nullptr);
		if (join.samples.empty() || join.bends) {
			continue; // Never bend a through lane into the houses behind it.
		}
		join.from = a;
		join.to = b;
		layout.links.push_back(std::move(join));
		++out.through_lanes;
	}
	out.connected = true;
	for (int i = 0; i < count; ++i) {
		if (plan.cells[i].use != Plan::Vacant) {
			int j = i;
			for (int hops = 0; j != map.anchor && j >= 0 && hops < count; ++hops) {
				j = parent[j];
			}
			if (j != map.anchor) {
				out.connected = false;
			}
		}
	}
	for (const auto &road : layout.links) {
		out.peak_grade = std::max(out.peak_grade, road.peak_grade);
	}
	for (const auto &row : layout.clusters) {
		for (const auto &road : row.streets) {
			out.peak_grade = std::max(out.peak_grade, road.peak_grade);
		}
	}
	const auto fitted = steady_clock::now();
	// Preserve full diagnostics for direct inspection. In the bake a known
	// failure cannot win, but its failed cells still drive the repair order.
	const bool check = !settings.skip_rejected_checks ||
			(plan.fits && out.connected && out.failed.empty() && layout.homes == plan.homes);
	out.surface_valid = check && with_settlements({ layout })->check_surface(layout, settings);
	if (auto *p = settings.profile) {
		const auto done = steady_clock::now();
		p->roads_us += duration_cast<microseconds>(fitted - start).count();
		p->surface_us += duration_cast<microseconds>(done - fitted).count();
		p->checks += int(check);
		if (p->trials++ > 0) {
			p->retry_us += duration_cast<microseconds>(done - start).count();
		}
	}
	out.complete = plan.fits && out.connected && out.surface_valid && out.failed.empty() && layout.homes == plan.homes;
	return out;
}
} // namespace ign
