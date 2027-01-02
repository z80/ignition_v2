// Settlement centreline proposals. S5 applies the profiles to the shared terrain.
#include "ign/terrain.hpp"
#include "ign/noise.hpp"

#include <algorithm>
#include <map>
#include <set>

namespace ign {
namespace {

using Point = Village::Point;
using Road = SettlementRoad;

struct Frame {
	Vec3 up, x, y;
	double radius;
	Frame(const ResidentialCluster &cluster, double r) : up(cluster.centre), radius(r) {
		const Vec3 horizontal = Vec3(0, 1, 0).cross(up);
		const Vec3 east = horizontal.length_squared() > 1e-24 ? horizontal.normalized() : Vec3(1, 0, 0);
		x = east * std::cos(cluster.turn) + up.cross(east) * std::sin(cluster.turn);
		y = up.cross(x);
	}
	Vec3 direction(Point p) const { return (up * radius + x * p.x + y * p.y).normalized(); }
	Point local(Vec3 d) const {
		const double scale = radius / d.dot(up);
		return { d.dot(x) * scale, d.dot(y) * scale };
	}
};

// Propagate reachable height intervals, then pick the least change to the sampled
// surface working backwards. Endpoints are pinned, including all street junctions.
} // namespace
bool SettlementRoad::fit_profile(double radius, double limit, double earthwork, double dry) {
	auto &road = *this;
	if (road.samples.size() < 2) {
		return false;
	}
	road.length = road.peak_grade = 0.0;
	auto &p = road.samples;
	struct Interval { double low, high, run; };
	std::vector<Interval> allowed{ { p.front().elevation, p.front().elevation, 0.0 } };
	for (size_t i = 1; i < p.size(); ++i) {
		const double run = (p[i].direction - p[i - 1].direction).length() * radius;
		if (run < 1e-7) {
			return false;
		}
		const double edit = i + 1 == p.size() ? 0.0 : earthwork;
		const double low = std::max({ dry, p[i].elevation - edit, allowed.back().low - limit * run });
		const double high = std::min(p[i].elevation + edit, allowed.back().high + limit * run);
		if (low > high) {
			return false;
		}
		allowed.push_back({ low, high, run });
		road.length += run;
	}
	for (size_t i = p.size() - 1; i > 0; --i) {
		const double run = allowed[i].run;
		const auto &range = allowed[i - 1];
		const double target = std::clamp(p[i - 1].elevation, p[i].elevation - limit * run, p[i].elevation + limit * run);
		p[i - 1].elevation = std::clamp(target, range.low, range.high);
		road.peak_grade = std::max(road.peak_grade, std::abs(p[i].elevation - p[i - 1].elevation) / run);
	}
	return road.peak_grade <= limit + 1e-9;
}

namespace {
// Trial 0 is direct. Alternate sides of the contour with successively wider
// bends and two-turn switchbacks. Re-sample every leg, including its corners.
template <class Surface>
Road route(Vec3 a, Vec3 b, double radius, double width, const SettlementSearch &settings,
		SettlementLayout::Diagnostics &stats, const Surface &surface, double max_offset) {
	const double dry = settings.plots.water_level + settings.plots.dry_margin;
	const double length = (b - a).length() * radius;
	if (length < 1e-7) {
		return {};
	}
	const Vec3 side = a.cross(b).normalized();
	const int trials = std::clamp(settings.route_attempts, 1, 25);
	for (int pass = 0; pass < (settings.mountain_roads ? 2 : 1); ++pass) {
		const double limit = pass ? 0.20 : 0.15;
		for (int k = 0; k < trials; ++k) {
			++stats.route_trials;
			Road road;
			road.half_width = width;
			std::vector<Vec3> controls{ a };
			if (k) {
				const int pair = (k - 1) / 2;
				const double offset = std::min(max_offset, (0.18 + 0.19 * (pair / 2)) * length);
				const Vec3 bend = side * ((k % 2 ? 1 : -1) * offset / radius);
				if (pair % 2) {
					controls.push_back((a * 0.70 + b * 0.30 + bend).normalized());
					controls.push_back((a * 0.30 + b * 0.70 - bend).normalized());
				} else {
					controls.push_back(((a + b) * 0.5 + bend).normalized());
				}
			}
			road.bends = static_cast<int>(controls.size()) - 1;
			controls.push_back(b);
			bool open = true;
			for (size_t j = 1; open && j < controls.size(); ++j) {
				const Vec3 start = controls[j - 1], delta = controls[j] - start;
				const int steps = std::max(1, static_cast<int>(std::ceil(delta.length() * radius)));
				for (int i = j == 1 ? 0 : 1; i <= steps; ++i) {
					const Vec3 up = (start + delta * (double(i) / steps)).normalized();
					const auto h = surface(up);
					if (!h || !std::isfinite(*h) || *h < dry) {
						open = false;
						break;
					}
					road.samples.push_back({ up, *h });
				}
			}
			if (!open) {
				continue;
			}
			// Prefer the lowest feasible grade band on this alignment.
			for (double band : { 0.05, 0.10, limit }) {
				Road graded = road;
				if (graded.fit_profile(radius, band, settings.road_earthwork, dry)) {
					return graded;
				}
			}
		}
	}
	return {};
}

bool streets(const Terrain &terrain, ResidentialCluster &cluster, const SettlementSearch &settings,
		SettlementLayout::Diagnostics &stats) {
	auto &plan = cluster.plan;
	if (plan.ways.size() <= plan.houses.size() || cluster.plots.size() != plan.houses.size()) {
		return false;
	}
	const Frame frame(cluster, terrain.radius);
	const size_t count = plan.ways.size() - plan.houses.size();
	cluster.streets.clear();
	for (size_t i = 0; i < count; ++i) {
		auto &way = plan.ways[i];
		if (way.points.size() < 2) {
			return false;
		}
		Road street;
		street.half_width = way.half_width;
		const auto surface = [&](Vec3 up) -> std::optional<double> {
			const auto p = frame.local(up);
			if (std::hypot(p.x, p.y) > plan.built + 1e-5 || plan.distance_to_house(p) < way.half_width + 0.35) {
				return {};
			}
			for (const auto &thing : plan.things) {
				const double space = thing.kind == Village::Thing::Well ? 1.15 : thing.kind == Village::Thing::Bench ? 0.95 : 0.35;
				if (std::hypot(p.x - thing.at.x, p.y - thing.at.y) < way.half_width + space) {
					return {};
				}
			}
			return terrain.cluster_height(cluster, p);
		};
		std::vector<Point> revised{ way.points.front() };
		for (size_t j = 1; j < way.points.size(); ++j) {
			const auto piece = route(frame.direction(way.points[j - 1]), frame.direction(way.points[j]),
					terrain.radius, way.half_width, settings, stats, surface, 8.0);
			if (piece.samples.empty()) {
				return false;
			}
			if (piece.bends) {
				for (size_t n = 1; n + 1 < piece.samples.size(); ++n) {
					revised.push_back(frame.local(piece.samples[n].direction));
				}
			}
			revised.push_back(way.points[j]);
			street.samples.insert(street.samples.end(), piece.samples.begin() + (j > 1), piece.samples.end());
			street.length += piece.length;
			street.peak_grade = std::max(street.peak_grade, piece.peak_grade);
			street.bends += piece.bends;
		}
		way.points = std::move(revised);
		cluster.streets.push_back(std::move(street));
	}
	// Include the S2c paths in the graph. A close pass is not a shared junction.
	using Node = std::pair<double, double>;
	std::map<Node, std::vector<Node>> edges;
	for (const auto &way : plan.ways) {
		for (size_t j = 1; j < way.points.size(); ++j) {
			const auto a = way.points[j - 1], b = way.points[j];
			edges[{ a.x, a.y }].push_back({ b.x, b.y });
			edges[{ b.x, b.y }].push_back({ a.x, a.y });
		}
	}
	std::set<Node> seen;
	std::vector<Node> pending{ edges.begin()->first };
	while (!pending.empty()) {
		const auto at = pending.back();
		pending.pop_back();
		if (seen.insert(at).second) {
			pending.insert(pending.end(), edges.at(at).begin(), edges.at(at).end());
		}
	}
	return seen.size() == edges.size();
}

} // namespace

bool Terrain::fit_streets(ResidentialCluster &cluster, const SettlementSearch &settings, SettlementLayout::Diagnostics &stats) const {
	return streets(*this, cluster, settings, stats);
}

bool Terrain::connect_cluster(SettlementLayout &layout, ResidentialCluster candidate, const TerrainStamp &site,
		const SettlementSearch &settings, const std::vector<SettlementLayout> &reserved) const {
	auto &stats = layout.attempts;
	if (candidate.central != layout.clusters.empty() || !std::isfinite(settings.road_earthwork) || settings.road_earthwork < 0.0 ||
			!fit_streets(candidate, settings, stats)) {
		++stats.street_failures;
		return false;
	}
	if (layout.clusters.empty()) {
		layout.clusters.push_back(std::move(candidate));
		return true;
	}
	// Each link lands on an existing street vertex at the residential perimeter.
	// Connecting only to an earlier accepted cluster makes a rooted spanning tree.
	struct Pair { Vec3 a, b; int parent; double distance; };
	std::vector<Pair> pairs;
	const auto ports = [](const ResidentialCluster &c) {
		std::vector<Vec3> out;
		for (const auto &road : c.streets) {
			for (const auto &p : { road.samples.front(), road.samples.back() }) {
				out.push_back(p.direction);
			}
		}
		return out;
	};
	const auto ends = ports(candidate);
	for (size_t i = 0; i < layout.clusters.size(); ++i) {
		const auto &parent = layout.clusters[i];
		for (const Vec3 &a : ports(parent)) {
			if ((a - parent.centre).length() * radius < parent.plan.built - 0.1) {
				continue;
			}
			for (const Vec3 &b : ends) {
				if ((b - candidate.centre).length() * radius >= candidate.plan.built - 0.1) {
					pairs.push_back({ a, b, static_cast<int>(i), (a - b).length_squared() });
				}
			}
		}
	}
	std::stable_sort(pairs.begin(), pairs.end(), [](const Pair &a, const Pair &b) { return a.distance < b.distance; });
	constexpr double width = 1.65;
	std::vector<const SettlementLayout *> neighbours;
	for (const auto &r : reserved) {
		if (!r.clusters.empty() && (r.clusters.front().centre - candidate.centre).length() * radius < r.span + 4500.0) {
			neighbours.push_back(&r);
		}
	}
	for (const Pair &pair : pairs) {
		const auto &parent = layout.clusters[pair.parent];
		const Frame left(parent, radius), right(candidate, radius);
		const auto surface = [&](Vec3 up) -> std::optional<double> {
			const double da = (up - parent.centre).length() * radius - parent.plan.built;
			const double db = (up - candidate.centre).length() * radius - candidate.plan.built;
			if (da < -0.10 || db < -0.10 || near_path(up * radius, width + 0.5)) {
				return {};
			}
			for (const auto &p : prepared) {
				const auto &s = p.stamp;
				if ((s.kind == TerrainStamp::Kind::Track && !s.protected_site) || (s.kind == TerrainStamp::Kind::Village &&
						s.seed == site.seed && (s.direction - site.direction.normalized()).length() * radius < 0.001)) {
					continue;
				}
				const double buffer = s.keeps_free && site.settlement && !site.settlement->fixed ? 2500.0 : 0.0;
				if ((s.direction - up).length() * radius < p.reach + buffer + width + 0.5) {
					return {};
				}
			}
			const auto occupied = [&](const ResidentialCluster &c) {
				return &c != &parent && (up - c.centre).length() * radius < c.plan.built + c.blend_width + width;
			};
			// Unplanned crossings can put two different heights at the same point.
			// Allow a short shared junction only when leaving the very same port.
			const auto crossing = [&](const SettlementRoad &other) {
				const double gap = other.half_width + width + 0.5;
				if ((other.samples.front().direction - up).length() * radius > other.length + gap) {
					return false;
				}
				if ((pair.a - up).length() * radius < 2.0 * gap &&
						((other.samples.front().direction - pair.a).length() * radius < 0.001 ||
						(other.samples.back().direction - pair.a).length() * radius < 0.001)) {
					return false;
				}
				return std::any_of(other.samples.begin(), other.samples.end(), [&](const auto &sample) {
					return (sample.direction - up).length() * radius < gap;
				});
			};
			if (std::any_of(layout.clusters.begin(), layout.clusters.end(), occupied) ||
					std::any_of(layout.links.begin(), layout.links.end(), crossing)) {
				return {};
			}
			for (const auto *r : neighbours) {
				if (std::any_of(r->clusters.begin(), r->clusters.end(), occupied) || std::any_of(r->links.begin(), r->links.end(), crossing)) {
					return {};
				}
			}
			if (da <= parent.blend_width) {
				return cluster_height(parent, left.local(up));
			}
			if (db <= candidate.blend_width) {
				return cluster_height(candidate, right.local(up));
			}
			return layers_height(up, 0.0);
		};
		auto link = route(pair.a, pair.b, radius, width, settings, stats, surface, 180.0);
		if (!link.samples.empty()) {
			link.from = pair.parent;
			link.to = static_cast<int>(layout.clusters.size());
			layout.links.push_back(std::move(link));
			layout.clusters.push_back(std::move(candidate));
			return true;
		}
	}
	++stats.link_failures;
	return false;
}

// Reserve housing first. A failed industrial search never reopens residential placement.
void Terrain::plan_industry(const TerrainStamp &site, SettlementLayout &layout, const SettlementSearch &settings,
		const std::vector<SettlementLayout> &reserved) const {
	if (!site.settlement || site.settlement->fixed || !site.settlement->industry_selected || layout.clusters.empty()) {
		return;
	}
	Random random(hash3(5, 91, 17, site.seed));
	// Keep the existing placement stream after the three demand draws.
	for (int i = 0; i < 3; ++i) {
		random.next();
	}
	const auto &d = layout.demand;
	std::vector<int> wanted;
	if (d.production != SettlementDemand::NoFactory) {
		wanted.push_back(Works::Factory);
	}
	if (d.solar || d.nuclear) {
		wanted.push_back(d.solar ? Works::Solar : Works::Nuclear);
	}
	if (d.wind) {
		wanted.push_back(Works::Wind);
	}
	auto &stats = layout.attempts;
	stats.industry_requested = static_cast<int>(wanted.size());
	const double dry = settings.plots.water_level + settings.plots.dry_margin;
	const auto distance = [&](Vec3 a, Vec3 b) { return (a - b).length() * radius; };
	// All attempted facilities lie within this conservative neighbourhood.
	std::vector<const SettlementLayout *> neighbours{ &layout };
	for (const auto &other : reserved) {
		if (&other != &layout && !other.clusters.empty() && distance(other.clusters[0].centre, layout.clusters[0].centre) <
				layout.span + other.span + 4000.0) {
			neighbours.push_back(&other);
		}
	}
	const auto blocked = [&](Vec3 up, double reach, const ResidentialCluster *source) {
		if (near_path(up * radius, reach)) {
			return true;
		}
		for (const auto &p : prepared) {
			if (p.stamp.kind == TerrainStamp::Kind::Track && !p.stamp.protected_site) {
				continue;
			}
			if (distance(up, p.stamp.direction) < reach + p.reach + (p.stamp.keeps_free ? 2500.0 : 0.0)) {
				return true;
			}
		}
		const auto crosses = [&](const Road &r) {
			const double gap = reach + r.half_width + 2.0;
			if (distance(up, r.samples.front().direction) > r.length + gap) {
				return false;
			}
			return std::any_of(r.samples.begin(), r.samples.end(), [&](const auto &p) { return distance(p.direction, up) < gap; });
		};
		for (const auto *other : neighbours) {
			for (const auto &c : other->clusters) {
				if (&c != source && distance(c.centre, up) < reach + c.plan.built + c.blend_width) {
					return true;
				}
			}
			if (std::any_of(other->links.begin(), other->links.end(), crosses)) {
				return true;
			}
			for (const auto &plant : other->facilities) {
				if (distance(plant.site.direction, up) < reach + plant.site.size || crosses(plant.access)) {
					return true;
				}
			}
		}
		return false;
	};
	for (int kind : wanted) {
		TerrainStamp plant;
		plant.kind = TerrainStamp::Kind::Works;
		plant.variant = kind;
		plant.seed = hash3(kind, 3, 8, site.seed);
		plant.size = Works::size_of(kind);
		plant.height = 0;
		plant.protected_site = true;
		for (int k = 0; k < std::clamp(settings.industry_attempts, 0, 32); ++k) {
			const int index = static_cast<int>(random.next() * layout.clusters.size());
			const auto &c = layout.clusters[index];
			const auto &main = c.streets.front().samples;
			const Vec3 port = (random.next() < 0.5 ? main.front() : main.back()).direction;
			const Vec3 forward = (port - c.centre * c.centre.dot(port)).normalized();
			const double angle = (random.next() - 0.5) * 2.4;
			const Vec3 along = forward * std::cos(angle) + port.cross(forward) * std::sin(angle);
			plant.direction = (port * radius + along * (plant.size + 50.0 + 180.0 * random.next())).normalized();
			if (blocked(plant.direction, plant.size + 10.0, nullptr)) {
				++stats.industry_space;
				continue;
			}
			const double base = layers_height(plant.direction, 0.0);
			if (base < dry || (kind == Works::Solar && parcel_climate(plant.direction, 0, 2 * plant.size, 2 * plant.size) >= FarmClimate::Cold) ||
					!is_level(plant.direction, plant.size, kind == Works::Wind ? 0.35 : 0.085, dry)) {
				++stats.industry_ground;
				continue;
			}
			const Vec3 east = Vec3(0, 1, 0).cross(plant.direction).normalized();
			plant.turn = std::atan2(port.dot(plant.direction.cross(east)), port.dot(east));
			const auto model = plan_works(kind, plant.size, plant.seed);
			const double gate_offset = model.is_levelled() ? model.slabs.back().at.x + model.slabs.back().half_x - 1.0 : plant.size;
			const Vec3 toward = (port - plant.direction * port.dot(plant.direction)).normalized();
			const Vec3 gate = (plant.direction * radius + toward * gate_offset).normalized();
			const auto surface = [&](Vec3 up) -> std::optional<double> {
				const double d = distance(c.centre, up) - c.plan.built;
				if (d < -0.10 || distance(up, plant.direction) < gate_offset - 0.2 || blocked(up, 4.5, &c)) {
					return {};
				}
				if (d <= c.blend_width) {
					return cluster_height(c, c.local(up, radius));
				}
				const double ground = layers_height(up, 0.0);
				if (ground < dry) {
					return {};
				}
				const double blend = std::clamp((plant.size + 15.0 - distance(up, plant.direction)) / 15.0, 0.0, 1.0);
				return model.is_levelled() ? ground + (base - ground) * blend : ground;
			};
			auto access = route(port, gate, radius, 2.5, settings, stats, surface, 100.0);
			if (access.samples.empty()) {
				++stats.industry_route;
				continue;
			}
			access.from = index;
			layout.facilities.push_back({ plant, std::move(access), base });
			// Recheck the actual blended entrance against the graded road. A failed
			// connection discards only this facility, never the residential plan.
			const auto fitted = with_settlements({ layout });
			const auto &samples = layout.facilities.back().access.samples;
			bool valid = true;
			for (size_t j = 0; j < samples.size(); ++j) {
				const auto &sample = samples[j];
				const double height = fitted->ground(sample.direction);
				if (!std::isfinite(height) || height < dry || std::abs(height - sample.elevation) > 0.002) {
					valid = false;
					break;
				}
				if (j > 0) {
					const auto &prev = samples[j - 1];
					const double mid = fitted->ground((prev.direction + sample.direction).normalized());
					const double allowed = distance(prev.direction, sample.direction) * (settings.mountain_roads ? 0.10 : 0.075);
					if (!std::isfinite(mid) || mid < dry || std::max(std::abs(height - mid), std::abs(mid - prev.elevation)) > allowed + 1e-6) {
						valid = false;
						break;
					}
				}
			}
			if (!valid) {
				layout.facilities.pop_back();
				++stats.industry_route;
				continue;
			}
			break;
		}
	}
}

} // namespace ign
