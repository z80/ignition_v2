// One immutable set of edits for the terrain mesh, contact queries and ground cover.
#include "ign/terrain.hpp"
#include "ign/noise.hpp"

#include <algorithm>
#include <unordered_map>

namespace ign {
namespace {

using Point = Village::Point;
constexpr double verge = 2.0;

double fade(double d, double inner, double outer) {
	const double t = std::clamp((outer - d) / (outer - inner), 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}

// Outdoor cultivation is a surface treatment only. The bake already excluded
// cold, wet, protected, occupied and road cells. Never grow beyond that mask.
struct Farmland {
	static constexpr int pitch = SettlementCapacity::pitch;
	static constexpr int minimum = 12; // gross 1.23 ha; smaller scraps stay grass
	static constexpr int target = 15;
	struct Parcel {
		double tone, margin, east, north, phase;
	};
	struct Segment { Point a, b; };
	int width = 0;
	std::vector<int> owner;
	std::vector<Parcel> parcels;
	std::vector<Segment> tracks;

	Point centre(int i) const {
		return { double((i % width - width/2) * pitch), double((i / width - width/2) * pitch) };
	}
	int adjacent(int i, int step) const {
		const int j = i + step;
		return j >= 0 && j < width * width && std::abs(j % width - i % width) <= 1 ? j : -1;
	}
	// Split only if both halves stay connected, have real depth and enough
	// area. Prefer a short common edge and avoid isolated one-cell fingers.
	bool connected(const std::vector<int> &cells) const {
		std::vector<bool> open(owner.size());
		for (int i : cells) {
			open[i] = true;
		}
		std::vector<int> queue{ cells.front() };
		open[queue[0]] = false;
		for (size_t k = 0; k < queue.size(); ++k) {
			for (int step : { 1, -1, width, -width }) {
				const int j = adjacent(queue[k], step);
				if (j >= 0 && open[j]) {
					open[j] = false;
					queue.push_back(j);
				}
			}
		}
		return queue.size() == cells.size();
	}
	void divide(const Terrain &t, const ResidentialCluster &frame, const std::vector<int> &cells, int count, uint32_t seed) {
		std::vector<int> first, rest;
		double best = 1e9;
		if (count > 1) {
			for (int axis : { 0, 1 }) {
				for (int cut = 1; cut < width; ++cut) {
					std::vector<int> a, b;
					int shared = 0;
					for (int i : cells) {
						const int pos = axis ? i / width : i % width;
						(pos < cut ? a : b).push_back(i);
						if (pos == cut && std::find(cells.begin(), cells.end(), i - (axis ? width : 1)) != cells.end()) {
							++shared;
						}
					}
					const double score = std::abs(double(a.size()) - double(cells.size()) / count) + shared * 0.5;
					if (int(a.size()) >= minimum && int(b.size()) >= minimum * (count - 1) && score < best && connected(a) && connected(b)) {
						first = std::move(a);
						rest = std::move(b);
						best = score;
					}
				}
			}
		}
		if (!first.empty()) {
			divide(t, frame, first, 1, seed);
			divide(t, frame, rest, count - 1, seed);
			return;
		}
		if (count > 2) {
			divide(t, frame, cells, count - 1, seed);
			return;
		}
		const int id = int(parcels.size());
		double gx = 0, gy = 0;
		for (int i : cells) {
			owner[i] = id;
			const auto p = centre(i);
			const auto height = [&](double x, double y) {
				return t.layers_height(frame.direction({ p.x + x, p.y + y }, t.radius), 0);
			};
			gx += height(12, 0) - height(-12, 0);
			gy += height(0, 12) - height(0, -12);
		}
		const auto h = hash3(cells.front(), id, 62, seed);
		// Row phase increases across the slope, so furrows follow the contour.
		const double angle = std::hypot(gx, gy) > 0.24 * cells.size() ? std::atan2(gy, gx) + (int(h % 21) - 10) * 0.01 : (h % 314) * 0.01;
		const double spacing = 1.55 + 0.13 * ((h >> 8) % 5);
		parcels.push_back({ 0.5 * ((seed % 3 + id) % 3), 2.4 + 0.35 * ((h >> 12) % 5),
			std::cos(angle) / spacing, std::sin(angle) / spacing, (h % 628) * 0.01 });
	}

	void plan(const Terrain &t, const ResidentialCluster &frame, const SettlementLayout &layout, const std::vector<int> &uses) {
		width = layout.width;
		owner.assign(uses.size(), -1);
		const uint32_t seed = hash3(int(frame.centre.x * 1e6), int(frame.centre.y * 1e6), int(frame.centre.z * 1e6), 606);
		std::vector<int> parent(uses.size(), -1);
		for (const auto &link : layout.links) {
			const int gate = link.to;
			if (gate < 0 || gate >= int(uses.size()) || uses[gate] != SettlementAllocation::Farm || parent[gate] >= 0) {
				continue;
			}
			std::vector<int> block{ gate };
			parent[gate] = gate;
			for (size_t k = 0; k < block.size(); ++k) {
				for (int step : { 1, -1, width, -width }) {
					const int j = adjacent(block[k], step);
					if (j >= 0 && uses[j] == SettlementAllocation::Farm && parent[j] < 0) {
						parent[j] = block[k];
						block.push_back(j);
					}
				}
			}
			if (int(block.size()) < minimum) {
				continue;
			}
			divide(t, frame, block, std::max(1, int(block.size() + target/2) / target), seed);
			// The gate enters the first field. Extend only as far as the first
			// reachable headland of each additional parcel, sharing the stem.
			tracks.push_back({ frame.local(link.samples.back().direction, t.radius), centre(gate) });
			std::vector<bool> reached(parcels.size()), laid(uses.size());
			laid[gate] = true;
			for (int i : block) {
				if (reached[owner[i]]) {
					continue;
				}
				reached[owner[i]] = true;
				for (int j = i; !laid[j]; j = parent[j]) {
					laid[j] = true;
					tracks.push_back({ centre(j), centre(parent[j]) });
				}
			}
		}
	}

	void paint(Point p, Terrain::Used &use, double detail = 0) const {
		const int x = int(std::round(p.x / pitch)), y = int(std::round(p.y / pitch));
		if (std::abs(x) > width/2 || std::abs(y) > width/2) {
			return;
		}
		const int cell = (y + width/2) * width + x + width/2;
		if (owner[cell] < 0) {
			return;
		}
		const auto &crop = parcels[owner[cell]];
		const double u = p.x - x * pitch, v = p.y - y * pitch;
		// Smooth shared-cell coverage rounds the outside corners. The distance
		// guard also keeps diagonal notches and protected boundaries clear.
		double coverage = 0, edge = pitch;
		const auto weight = [](double f, int k) {
			const double a = 0.5 + k * f;
			return k == 0 ? 0.75 - f*f : 0.5 * a*a;
		};
		for (int j = -1; j <= 1; ++j) {
			for (int i = -1; i <= 1; ++i) {
				if (std::abs(x+i) <= width/2 && std::abs(y+j) <= width/2 && owner[cell+i+j*width] == owner[cell]) {
					coverage += weight(u / pitch, i) * weight(v / pitch, j);
				} else {
					edge = std::min(edge, std::hypot(std::max(0.0, std::abs(u-i*pitch) - pitch/2),
						std::max(0.0, std::abs(v-j*pitch) - pitch/2)));
				}
			}
		}
		double track = 1e6;
		for (const auto &s : tracks) {
			const double dx = s.b.x - s.a.x, dy = s.b.y - s.a.y;
			const double f = std::clamp(((p.x-s.a.x)*dx + (p.y-s.a.y)*dy) / std::max(1e-9, dx*dx + dy*dy), 0.0, 1.0);
			track = std::min(track, std::hypot(p.x-s.a.x-f*dx, p.y-s.a.y-f*dy));
		}
		const double bend = std::sin(p.x * 0.065 + crop.phase) + 0.7 * std::cos(p.y * 0.08 - crop.phase);
		const double rim = std::min(edge, (coverage - 0.5) * pitch) - crop.margin + 0.8 * bend;
		// Cover the coarse sample spacing on approach without changing the
		// actual track width used by vegetation or the ground-level view.
		const double shoulder = std::clamp(detail * 1.25 - 0.4, 0.0, 4.5);
		use.path = std::max(use.path, fade(track, 1.25 + shoulder, 2.15 + shoulder));
		use.field = (1 - fade(rim, -0.7, 0.7)) * (1 - fade(track, 2.55 + shoulder, 3.65 + shoulder));
		use.tone = crop.tone;
		use.row_phase = p.x * crop.east + p.y * crop.north + 0.32 * std::sin((p.y * crop.east - p.x * crop.north) * 0.09 + crop.phase);
		use.outdoor = true;
	}
};

// Short groups let collect() discard distant sections of a winding road.
struct Corridor {
	Vec3 centre;
	double reach, width;
	std::vector<SettlementRoad::Sample> points;
	bool trail = false;
};

struct Contact {
	double distance = 1e30, level = 0.0;
};

Contact nearest(const Corridor &road, Vec3 up, double radius) {
	Contact result;
	for (size_t i = 1; i < road.points.size(); ++i) {
		const auto &a = road.points[i - 1], &b = road.points[i];
		const Vec3 line = b.direction - a.direction, offset = up - a.direction;
		const double t = std::clamp(offset.dot(line) / std::max(1e-24, line.length_squared()), 0.0, 1.0);
		const double distance = (offset - line * t).length() * radius;
		if (distance < result.distance) {
			result = { distance, a.elevation + (b.elevation - a.elevation) * t };
		}
	}
	return result;
}

double door_distance(const ResidentialCluster &cluster, Point p) {
	double nearest_door = 1e30;
	const size_t first = cluster.plan.ways.size() - cluster.plan.houses.size();
	for (size_t i = first; i < cluster.plan.ways.size(); ++i) {
		const auto &path = cluster.plan.ways[i].points;
		const Point a = path.front(), b = path.back();
		const double x = b.x - a.x, y = b.y - a.y;
		const double t = std::clamp(((p.x - a.x) * x + (p.y - a.y) * y) / std::max(1e-12, x*x + y*y), 0.0, 1.0);
		const double distance = std::hypot(p.x - a.x - t*x, p.y - a.y - t*y);
		// Hold the landing across its full width, taper back to the path axis
		// before the street junction. Keep the road centreline authoritative.
		const double shield = cluster.plan.houses[i - first].landing_half_width() *
				fade(t * std::hypot(x, y), Village::House::landing_depth, Village::House::landing_depth + 1.0);
		nearest_door = std::min(nearest_door, std::max(0.0, distance - shield));
	}
	return nearest_door;
}

} // namespace

// Measure horizontal productive footprint, not yield, lane cells or total
// reserved area. Outdoor boundaries use the same coverage as ground cover.
double Terrain::cultivated_area(const SettlementLayout &layout) const {
	using Pad = SettlementLayout::Pad;
	using Plan = SettlementAllocation;
	if (!layout.width || !layout.demand.productive_m2) {
		return 0;
	}
	std::vector<int> uses(layout.width * layout.width);
	for (const auto &cell : layout.cells) {
		uses[cell.index] = cell.use;
	}
	if (layout.demand.lighting_required()) {
		const auto kind = layout.demand.cultivation == SettlementDemand::Insulated ? Pad::Polar : Pad::Glass;
		int fitted = 0;
		for (const auto &p : layout.pads) {
			if (p.kind == kind && uses[p.cell] == Plan::Farm) {
				++fitted;
				uses[p.cell] = Plan::Vacant; // Never credit the same ground twice.
			}
		}
		for (const auto &site : layout.landmarks) {
			if (site.kind == (kind == Pad::Polar ? SettlementLayout::Landmark::PolarHall : SettlementLayout::Landmark::Glasshouse)) {
				fitted += site.units;
			}
		}
		return fitted * SettlementLayout::bed_area;
	}
	if (layout.demand.cultivation != SettlementDemand::Outdoor) {
		return 0;
	}
	ResidentialCluster frame;
	frame.centre = layout.origin;
	Farmland farm;
	farm.plan(*this, frame, layout, uses);
	double area = 0;
	// Midpoint quadrature on a one-metre grid. Tracks and grass headlands
	// are absent from the mask. Street and service cells are not farm cells.
	for (const auto &cell : layout.cells) {
		if (cell.use != Plan::Farm || farm.owner[cell.index] < 0) {
			continue;
		}
		const auto c = farm.centre(cell.index);
		for (int x = -16; x < 16; ++x) {
			for (int y = -16; y < 16; ++y) {
				Used sample;
				farm.paint({ c.x + x + 0.5, c.y + y + 0.5 }, sample);
				area += sample.field;
			}
		}
	}
	return std::round(area);
}

// A point or small tile only needs objects whose bounds meet its bucket.
// Pad every insertion by the maximum query radius, so lookup needs one
// bucket, no merging, and preserves the original evaluation order.
struct Terrain::LocalIndex {
	static constexpr double query_limit = 256.0;
	static constexpr double pitch = 1024.0;
	struct Bucket {
		std::vector<size_t> stamps, terraces, zones;
	};
	std::unordered_map<uint64_t, Bucket> bins;
	static int cell(double v) { return int(std::floor(v / pitch)); }
	static uint64_t key(int x, int y, int z) {
		constexpr uint64_t mask = (1u << 21) - 1;
		return ((x & mask) << 42) | ((y & mask) << 21) | (z & mask);
	}
	void insert(Vec3 point, double extent, size_t index, std::vector<size_t> Bucket::*list) {
		const double r = extent + query_limit + 0.01;
		for (int x = cell(point.x-r); x <= cell(point.x+r); ++x) {
			for (int y = cell(point.y-r); y <= cell(point.y+r); ++y) {
				for (int z = cell(point.z-r); z <= cell(point.z+r); ++z) {
					(bins[key(x,y,z)].*list).push_back(index);
				}
			}
		}
	}
	const Bucket &at(Vec3 point) const {
		static const Bucket empty;
		const auto found = bins.find(key(cell(point.x), cell(point.y), cell(point.z)));
		return found == bins.end() ? empty : found->second;
	}
};

struct Terrain::SettlementSurface {
	struct Terrace {
		ResidentialCluster frame;
		double half_x, half_y, level, blend, reach;
		double outside(Vec3 up, double radius) const {
			const auto p = frame.local(up, radius);
			return std::hypot(std::max(0.0, std::abs(p.x) - half_x), std::max(0.0, std::abs(p.y) - half_y));
		}
	};
	std::vector<Terrace> terraces;
	struct District {
		ResidentialCluster frame;
		int width;
		bool outdoor;
		Farmland farm;
		std::vector<int> uses, lookup;
		std::vector<SettlementLayout::Pad> pads;
		// Only the occupied cell can edit this sample. The shoulder vanishes
		// before its edge; even adjacent shelves keep the natural boundary.
		double bench(Vec3 up, double radius, double &level) const {
			if (pads.empty()) {
				return 0;
			}
			const auto p = frame.local(up, radius);
			const int x = int(std::round(p.x / 32)), y = int(std::round(p.y / 32));
			if (std::abs(x) > width / 2 || std::abs(y) > width / 2) {
				return 0;
			}
			const int id = lookup[(y + width / 2) * width + x + width / 2];
			if (id < 0) {
				return 0;
			}
			const auto &pad = pads[id];
			const int dx = pad.lane % width - pad.cell % width, dy = pad.lane / width - pad.cell / width;
			const double u = p.x - x * 32, v = p.y - y * 32;
			const double side = std::abs(dy * u - dx * v), front = dx * u + dy * v;
			level = pad.height;
			const double apron = front > 0 ? std::max(pad.half_depth, 14.0 * fade(side, 3.0, 7.0)) : pad.half_depth;
			return fade(side, pad.half_width, 15.95) * fade(std::abs(front), apron, 15.95);
		}
		int use(Vec3 up, double radius) const {
			const auto p = frame.local(up, radius);
			const int x = int(std::round(p.x / 32)) + width / 2, y = int(std::round(p.y / 32)) + width / 2;
			return x >= 0 && x < width && y >= 0 && y < width ? uses[y * width + x] : 0;
		}
	};
	std::vector<District> districts;
	struct Zone {
		Vec3 centre;
		double reach;
		size_t first_cluster, end_cluster, first_road, end_road;
		int district;
	};
	std::vector<Zone> zones;
	std::vector<ResidentialCluster> clusters;
	std::vector<Corridor> roads;

	// A coarse terrain tile can see thousands of road sections. Keep the
	// original ordering inside each bucket to preserve the grading result.
	struct Bucket {
		std::vector<size_t> neighbourhoods, corridors;
	};
	std::unordered_map<uint64_t, Bucket> grid;
	static int cell(double x) { return int(std::floor(x / 64)); }
	static uint64_t key(int x, int y, int z) {
		constexpr uint64_t mask = (1u << 21) - 1;
		return ((x & mask) << 42) | ((y & mask) << 21) | (z & mask);
	}
	void index(Vec3 at, double reach, size_t id, bool road) {
		for (int x = cell(at.x - reach); x <= cell(at.x + reach); ++x) {
			for (int y = cell(at.y - reach); y <= cell(at.y + reach); ++y) {
				for (int z = cell(at.z - reach); z <= cell(at.z + reach); ++z) {
					auto &bucket = grid[key(x, y, z)];
					(road ? bucket.corridors : bucket.neighbourhoods).push_back(id);
				}
			}
		}
	}
	const Bucket &near(Vec3 at) const {
		static const Bucket empty;
		auto it = grid.find(key(cell(at.x), cell(at.y), cell(at.z)));
		return it == grid.end() ? empty : it->second;
	}
	void add(const SettlementRoad &road, double radius, bool trail = false) {
		for (size_t start = 0; start + 1 < road.samples.size(); start += 16) {
			const size_t last = std::min(start + 16, road.samples.size() - 1);
			const Vec3 centre = road.samples[(start + last) / 2].direction;
			double extent = 0.0;
			for (size_t i = start; i <= last; ++i) {
				extent = std::max(extent, (road.samples[i].direction - centre).length() * radius);
			}
			roads.push_back({ centre, extent + road.half_width + verge + 0.1, road.half_width,
					{ road.samples.begin() + start, road.samples.begin() + last + 1 }, trail });
		}
	}
};

std::shared_ptr<const Terrain> Terrain::with_settlements(const std::vector<SettlementLayout> &layouts) const {
	auto terrain = std::make_shared<Terrain>(*this);
	auto surface = std::make_shared<SettlementSurface>();
	terrain->prepared.resize(fixed_count());
	for (const auto &layout : layouts) {
		// Keep remote trails in separate spatial zones. They must not enlarge
		// the terrain query bounds of every house and local service road.
		for (const auto &p : layout.landmarks) {
			if (p.kind == SettlementLayout::Landmark::Original) {
				TerrainStamp stamp;
				stamp.kind = TerrainStamp::Kind::Works;
				stamp.direction = p.centre;
				stamp.variant = p.variant;
				stamp.size = p.half_x;
				stamp.turn = p.turn;
				stamp.seed = p.seed;
				stamp.height = 0;
				stamp.protected_site = true;
				terrain->stamps.push_back(stamp);
				terrain->prepared.push_back(prepare(stamp));
			} else {
				ResidentialCluster frame;
				frame.centre = p.centre;
				frame.turn = p.turn;
				surface->terraces.push_back({std::move(frame), p.half_x, p.half_y, p.level, p.blend,
						std::hypot(p.half_x, p.half_y) + p.blend});
				terrain->high_before = std::max(terrain->high_before, p.level);
				terrain->low_before = std::min(terrain->low_before, p.level);
			}
			if (p.trail.size() > 1) {
				SettlementRoad path;
				path.half_width = p.kind == SettlementLayout::Landmark::Mill ? 1.0 : 2.2;
				for (auto up : p.trail) {
					path.samples.push_back({up, p.level});
				}
				const size_t start = surface->roads.size();
				surface->add(path, radius, true);
				const auto mid = p.trail[p.trail.size()/2];
				surface->zones.push_back({mid, (mid - p.trail.front()).length() * radius + 12, 0, 0,
						start, surface->roads.size(), -1});
			}
		}
		const auto first_cluster = surface->clusters.size(), first_road = surface->roads.size();
		for (const auto &cluster : layout.clusters) {
			surface->clusters.push_back(cluster);
			for (const auto &road : cluster.streets) {
				surface->add(road, radius);
			}
		}
		for (const auto &road : layout.links) {
			surface->add(road, radius);
		}
		for (const auto &road : layout.service) {
			surface->add(road, radius);
		}
		for (const auto &facility : layout.facilities) {
			surface->add(facility.access, radius);
			terrain->stamps.push_back(facility.site);
			terrain->prepared.push_back(prepare(facility.site));
		}
		if (first_cluster == surface->clusters.size() && first_road == surface->roads.size()) {
			continue;
		}
		const Vec3 centre = layout.clusters.empty() ? surface->roads[first_road].centre : layout.clusters.front().centre;
		double reach = 0.0;
		for (const auto &c : layout.clusters) {
			reach = std::max(reach, (centre - c.centre).length() * radius + c.plan.built + c.blend_width);
		}
		for (size_t i = first_road; i < surface->roads.size(); ++i) {
			const auto &road = surface->roads[i];
			reach = std::max(reach, (centre - road.centre).length() * radius + road.reach);
		}
		int district = -1;
		if (layout.width) {
			district = int(surface->districts.size());
			auto &d = surface->districts.emplace_back();
			d.frame.centre = layout.origin;
			d.width = layout.width;
			d.outdoor = layout.demand.cultivation == SettlementDemand::Outdoor;
			d.uses.resize(d.width * d.width);
			d.pads = layout.pads;
			d.lookup.assign(d.uses.size(), -1);
			for (int i = 0; i < int(d.pads.size()); ++i) {
				d.lookup[d.pads[i].cell] = i;
			}
			for (const auto &cell : layout.cells) {
				const auto up = d.frame.direction({ 32.0 * (cell.index % d.width - d.width / 2),
						32.0 * (cell.index / d.width - d.width / 2) }, radius);
				reach = std::max(reach, (centre - up).length() * radius + 24.0);
				d.uses[cell.index] = cell.use;
			}
			if (d.outdoor) {
				d.farm.plan(*this, d.frame, layout, d.uses);
			}
		}
		surface->zones.push_back({ centre, reach, first_cluster, surface->clusters.size(), first_road, surface->roads.size(), district });
	}
	if (!surface->districts.empty()) {
		for (size_t i = 0; i < surface->clusters.size(); ++i) {
			const auto &c = surface->clusters[i];
			surface->index(c.centre * radius, c.plan.built + c.blend_width, i, false);
		}
		for (size_t i = 0; i < surface->roads.size(); ++i) {
			const auto &r = surface->roads[i];
			surface->index(r.centre * radius, r.reach + 4.0, i, true);
		}
	}
	terrain->settlements = surface;
	terrain->local_index.reset();
	// Do not build a planet index for every single-site proposal. Keep the
	// linear path for exceptional extents rather than expanding giant bins.
	if (layouts.size() > 8) {
		auto index = std::make_shared<LocalIndex>();
		using Bin = LocalIndex::Bucket;
		bool bounded = true;
		for (size_t i = 0; i < terrain->prepared.size(); ++i) {
			const auto &p = terrain->prepared[i];
			if (p.village) {
				continue;
			}
			const double extent = std::max(p.reach, 1.2 * p.stamp.size);
			if (extent > 8192) {
				bounded = false;
				break;
			}
			index->insert(p.stamp.direction * radius, extent, i, &Bin::stamps);
		}
		for (size_t i = 0; bounded && i < surface->terraces.size(); ++i) {
			const auto &p = surface->terraces[i];
			index->insert(p.frame.centre * radius, p.reach, i, &Bin::terraces);
		}
		for (size_t i = 0; bounded && i < surface->zones.size(); ++i) {
			const auto &zone = surface->zones[i];
			if (zone.reach > 8192) {
				bounded = false;
				break;
			}
			index->insert(zone.centre * radius, zone.reach, i, &Bin::zones);
		}
		if (bounded) {
			terrain->local_index = std::move(index);
		}
	}
	for (const auto &c : surface->clusters) {
		const double rise = c.plane.grade() * (c.plan.built + c.blend_width);
		terrain->high_before = std::max(terrain->high_before, c.plane.elevation + rise);
		terrain->low_before = std::min(terrain->low_before, c.plane.elevation - rise);
		for (const auto &plot : c.plots) {
			terrain->high_before = std::max(terrain->high_before, plot.base);
			terrain->low_before = std::min(terrain->low_before, plot.base);
		}
	}
	for (const auto &road : surface->roads) {
		for (const auto &p : road.points) {
			terrain->high_before = std::max(terrain->high_before, p.elevation);
			terrain->low_before = std::min(terrain->low_before, p.elevation);
		}
	}
	terrain->add_dug();
	return terrain;
}

const std::vector<size_t> *Terrain::local_stamps(Vec3 position, double reach) const {
	return local_index && reach <= LocalIndex::query_limit ? &local_index->at(position).stamps : nullptr;
}

void Terrain::collect_settlements(Region &region, Vec3 position, double reach) const {
	const auto *local = local_index && reach <= LocalIndex::query_limit ? &local_index->at(position) : nullptr;
	const size_t terraces = local ? local->terraces.size() : settlements->terraces.size();
	for (size_t k = 0; k < terraces; ++k) {
		const size_t i = local ? local->terraces[k] : k;
		const auto &p = settlements->terraces[i];
		if ((p.frame.centre * radius - position).length_squared() <= (reach + p.reach) * (reach + p.reach)) {
			region.landmarks.push_back(i);
		}
	}
	const size_t zones = local ? local->zones.size() : settlements->zones.size();
	for (size_t k = 0; k < zones; ++k) {
		const auto &zone = settlements->zones[local ? local->zones[k] : k];
		if ((zone.centre * radius - position).length_squared() > (zone.reach + reach) * (zone.reach + reach)) {
			continue;
		}
		if (zone.district >= 0) {
			region.districts.push_back(zone.district);
		}
		for (size_t i = zone.first_cluster; i < zone.end_cluster; ++i) {
			const auto &c = settlements->clusters[i];
			if ((c.centre * radius - position).length() <= reach + c.plan.built + c.blend_width) {
				region.neighbourhoods.push_back(i);
			}
		}
		for (size_t i = zone.first_road; i < zone.end_road; ++i) {
			const auto &road = settlements->roads[i];
			if ((road.centre * radius - position).length() <= reach + road.reach + (zone.district >= 0 ? 4.0 : 0.0)) {
				region.corridors.push_back(i);
			}
		}
	}
}

double Terrain::settlement_height(const Region &region, Vec3 up, double ground) const {
	for (size_t i : region.landmarks) {
		const auto &p = settlements->terraces[i];
		ground += (p.level - ground) * fade(p.outside(up, radius), 0, p.blend);
	}
	for (size_t i : region.districts) {
		double level = ground;
		const double weight = settlements->districts[i].bench(up, radius, level);
		ground += weight * (level - ground);
	}
	double door = 1e30, square = 0.0;
	const auto *bucket = region.corridors.size() > 24 && !settlements->grid.empty() ? &settlements->near(up * radius) : nullptr;
	for (size_t i : bucket ? bucket->neighbourhoods : region.neighbourhoods) {
		const auto &c = settlements->clusters[i];
		const double d = (up - c.centre).length() * radius;
		if (d >= c.plan.built + c.blend_width) {
			continue;
		}
		const auto p = c.local(up, radius);
		// Keep the well's drainage crown clear of the shoulders of the two
		// streets around it. Fade back to full road influence before their axes.
		if (c.central && c.plan.square > 0.0 && !c.plan.houses.empty()) {
			square = fade(std::hypot(p.x, p.y), 3.0, 3.75);
		}
		// A frontage is inscribed in one reserved cell. Stop its grade at the
		// boundary, before the next lot's edit, regardless of iteration order.
		const double weight = c.frontage ? fade(d, 14.0, 15.95) : fade(d, c.plan.built + 5.0, c.plan.built + c.blend_width);
		ground += weight * (cluster_height(c, p) - ground);
		door = std::min(door, door_distance(c, p));
	}
	// Distance-weighted joins, with the sampled centreline pinned exactly and a
	// smooth shoulder. Preserve S2c access heights where driveways meet the road.
	double sum = 0.0, weights = 0.0, influence = 0.0;
	for (size_t i : bucket ? bucket->corridors : region.corridors) {
		const auto &road = settlements->roads[i];
		if (road.trail || (up - road.centre).length() * radius > road.reach) {
			continue;
		}
		const auto hit = nearest(road, up, radius);
		const double mask = fade(hit.distance, road.width, road.width + verge);
		if (mask == 0.0) {
			continue;
		}
		const double weight = mask / std::max(1e-12, hit.distance * hit.distance);
		weights += weight;
		sum += hit.level * weight;
		const double junction = door / std::max(1e-9, std::hypot(door, hit.distance));
		influence = std::max(influence, mask * junction * junction);
	}
	return weights > 0.0 ? ground + (sum / weights - ground) * influence * (1.0 - square) : ground;
}

void Terrain::settlement_use(const Region &region, Vec3 up, Used &use) const {
	for (size_t i : region.landmarks) {
		const auto &p = settlements->terraces[i];
		const double mask = fade(p.outside(up, radius), 0, 3);
		use.garden = std::max(use.garden, mask);
		if (p.half_x > 10) {
			use.path = std::max(use.path, 0.85 * mask);
		}
	}
	const double soft = std::max(0.3, 1.6 * region.detail);
	const auto *bucket = region.corridors.size() > 24 && !settlements->grid.empty() ? &settlements->near(up * radius) : nullptr;
	for (size_t i : region.districts) {
		const auto &d = settlements->districts[i];
		const int kind = d.use(up, radius);
		if (kind) {
			use.garden = 1.0;
		}
		if (kind == SettlementAllocation::Plaza) {
			const auto p = d.frame.local(up, radius);
			use.path = std::max(use.path, fade(std::hypot(p.x, p.y), 6, 8));
		}
		if (kind == SettlementAllocation::Farm && d.outdoor) {
			d.farm.paint(d.frame.local(up, radius), use, region.detail);
		} else if (kind >= SettlementAllocation::Farm) {
			double level = 0;
			use.path = std::max(use.path, 0.78 * d.bench(up, radius, level));
		}
	}
	for (size_t i : bucket ? bucket->neighbourhoods : region.neighbourhoods) {
		const auto &c = settlements->clusters[i];
		const double d = (up - c.centre).length() * radius;
		if (d > c.plan.built + c.blend_width) {
			continue;
		}
		const auto p = c.local(up, radius);
		use.garden = std::max(use.garden, fade(d, c.plan.built, c.plan.built + c.blend_width));
		use.path = std::max(use.path, fade(c.plan.distance_to_way(p), -soft, soft));
		double tone = 0.0;
		const double field = fade(-c.plan.inside_field(p, tone), -soft, soft);
		if (field > use.field) {
			use.field = field;
			use.tone = tone;
		}
	}
	for (size_t i : bucket ? bucket->corridors : region.corridors) {
		const auto &road = settlements->roads[i];
		const double shoulder = region.districts.empty() ? 0 : std::min(4.0, 0.45 * region.detail);
		if ((up - road.centre).length() * radius <= road.reach + shoulder) {
			use.path = std::max(use.path, fade(nearest(road, up, radius).distance - road.width - shoulder, -soft, soft));
		}
	}
	use.field *= 1.0 - use.path;
}

bool Terrain::settlement_overlap(Vec3 up, double reach, bool small) const {
	Region nearby;
	collect_settlements(nearby, up * radius, reach);
	for (size_t i : nearby.landmarks) {
		const auto &p = settlements->terraces[i];
		if (p.outside(up, radius) <= reach + (small ? 0.5 : p.blend)) {
			return true;
		}
	}
	for (size_t i : nearby.districts) {
		const auto &d = settlements->districts[i];
		const int kind = d.use(up, radius);
		if (small && kind == SettlementAllocation::Farm && d.outdoor) {
			Used cover;
			d.farm.paint(d.frame.local(up, radius), cover);
			if (cover.field > 0.01 || cover.path > 0.01) {
				return true;
			}
		} else if (kind && (!small || kind >= SettlementAllocation::Farm || kind == SettlementAllocation::Plaza)) {
			return true;
		}
		if (reach > 0) {
			const auto p = d.frame.local(up, radius);
			for (int k = 0; k < int(d.uses.size()); ++k) {
				if (d.uses[k] && std::hypot(std::max(0.0, std::abs(p.x - 32 * (k % d.width - d.width / 2)) - 16),
						std::max(0.0, std::abs(p.y - 32 * (k / d.width - d.width / 2)) - 16)) <= reach) {
					return true;
				}
			}
		}
	}
	for (size_t i : nearby.neighbourhoods) {
		const auto &c = settlements->clusters[i];
		if ((c.centre - up).length() * radius > c.plan.built + c.blend_width + reach) {
			continue;
		}
		if (!small) {
			return true;
		}
		const auto p = c.local(up, radius);
		double tone = 0.0;
		if (c.plan.distance_to_house(p) < 1.4 || c.plan.distance_to_way(p) < 0.25 || c.plan.inside_field(p, tone) > 0.0) {
			return true;
		}
	}
	for (size_t i : nearby.corridors) {
		const auto &road = settlements->roads[i];
		if ((road.centre - up).length() * radius <= road.reach + reach &&
				nearest(road, up, radius).distance <= road.width + verge + reach) {
			return true;
		}
	}
	return false;
}

bool Terrain::prepare_terraces(ResidentialCluster &c) const {
	using Wall = ResidentialCluster::Wall;
	c.walls.clear();
	c.plan.fields.clear();
	// Cluster lots are aligned along X. Visit each opposing pair once, from
	// south to north, regardless of which house has the higher threshold.
	if (c.plots.size() != c.plan.houses.size()) {
		return false;
	}
	for (size_t i = 0; i < c.plots.size(); ++i) {
		const auto &a = c.plan.houses[i];
		if (std::cos(a.turn) < 0.99) {
			continue;
		}
		for (size_t j = 0; j < c.plots.size(); ++j) {
			const auto &b = c.plan.houses[j];
			const double start = a.at.y + a.half_y, end = b.at.y - b.half_y;
			const double gap = end - start;
			if (std::cos(b.turn) > -0.99 || std::abs(a.at.x - b.at.x) > 0.01 || gap <= 0 || gap > 22.0) {
				continue;
			}
			const double south = c.plots[i].base, north = c.plots[j].base;
			const double rise = std::abs(north - south);
			if (rise <= 0.42 * gap) {
				continue; // A continuous planted bank fits.
			}
			// Leave a usable yard on BOTH sides. Retry a cramped layout rather
			// than pushing masonry against a window or making a taller cliff.
			if (gap * 0.5 < Wall::clearance + Wall::half_width || rise > Wall::max_step + 0.50 * (gap - 2 * (Wall::half_width + Wall::apron))) {
				return false;
			}
			const double y = (start + end) * 0.5;
			const double extent = std::min(a.half_x, b.half_x) + 1.5;
			c.walls.push_back({ { a.at.x - extent, y }, { a.at.x + extent, y }, gap * 0.5, south, north });
		}
	}
	for (const auto &h : c.plan.houses) {
		const double cs = std::cos(h.turn), sn = std::sin(h.turn);
		const auto behind = [&](double x, double y) -> Point {
			return { h.at.x + x * cs - y * sn, h.at.y + x * sn + y * cs };
		};
		// Small kitchen gardens in unused strips behind lots. Do not tile gaps
		// between clusters or paint crops across roads or adjoining foundations.
		Village::Field field;
		field.at = behind(0, h.half_y + 6.0);
		field.half_x = 3.5;
		field.half_y = 2.0;
		field.turn = h.turn;
		field.tone = 0.5 * (h.seed % 3);
		const double r = std::hypot(field.half_x, field.half_y);
		double tone;
		const bool retained = std::any_of(c.walls.begin(), c.walls.end(), [&](const auto &wall) {
			return field.at.x + field.half_x >= wall.a.x && field.at.x - field.half_x <= wall.b.x &&
					std::abs(field.at.y - wall.a.y) < field.half_y + wall.half_width + 1.0;
		});
		if (!retained && std::hypot(field.at.x, field.at.y) + r < c.plan.built && c.plan.distance_to_way(field.at) > r + 1 &&
				c.plan.distance_to_house(field.at) > r + 1 && c.plan.inside_field(field.at, tone) < -r - 1 &&
				parcel_climate(c.direction(field.at, radius), c.turn + field.turn, 2 * field.half_x, 2 * field.half_y) < FarmClimate::Cold) {
			c.plan.fields.push_back(field);
		}
	}
	return true;
}

bool Terrain::check_surface(const SettlementLayout &layout, const SettlementSearch &settings, const char **failure) const {
	const auto checking = [&](const char *part) {
		if (failure) {
			*failure = part;
		}
	};
	if (!settlements || layout.clusters.empty()) {
		return false;
	}
	const auto &limits = settings.plots;
	const double dry = limits.water_level + limits.dry_margin;
	const double road_grade = settings.mountain_roads ? 0.20 : 0.15;
	const auto valid_road = [&](const SettlementRoad &road) {
		double last = 0.0;
		for (size_t i = 0; i < road.samples.size(); ++i) {
			const auto &p = road.samples[i];
			const double level = ground(p.direction);
			if (!std::isfinite(level) || level < dry || std::abs(level - p.elevation) > 0.002) {
				return false;
			}
			if (i) {
				const auto &a = road.samples[i - 1];
				const double middle = ground((p.direction + a.direction).normalized());
				const double rise = road_grade * radius * (p.direction - a.direction).length() * 0.5;
				if (!std::isfinite(middle) || middle < dry || std::max(std::abs(level - middle), std::abs(middle - last)) > rise + 1e-6) {
					return false;
				}
			}
			last = level;
		}
		return road.samples.size() >= 2;
	};
	for (const auto &c : layout.clusters) {
		checking("residential street");
		if (c.plots.size() != c.plan.houses.size() || !std::all_of(c.streets.begin(), c.streets.end(), valid_road)) {
			return false;
		}
		const auto height = [&](Point p) { return ground(c.direction(p, radius)); };
		checking("retaining wall");
		// Recheck the final edit, including road shoulders. The high and low
		// toes must remain in the intended order along the exposed face.
		for (const auto &wall : c.walls) {
			const double sign = wall.north > wall.south ? 1.0 : -1.0;
			const int sections = static_cast<int>(std::ceil((wall.b.x - wall.a.x) / 0.5));
			for (int k = 0; k <= sections; ++k) {
				const Point p{ wall.a.x + (wall.b.x - wall.a.x) * k / sections, wall.a.y };
				const double toe = height({ p.x, p.y - sign * wall.half_width });
				const double crest = height({ p.x, p.y + sign * wall.half_width });
				if (c.plan.distance_to_house(p) < wall.clearance + wall.half_width - 1e-6 ||
						c.plan.distance_to_way(p) < wall.half_width + 1.0 || !std::isfinite(toe + crest) || toe < dry ||
						crest - toe > wall.max_step + 0.05 || (std::min(p.x - wall.a.x, wall.b.x - p.x) >= 1.5 && crest - toe < 0.65)) {
					return false;
				}
			}
		}
		if (c.central) {
			checking("plaza drainage");
			const double well = height({});
			for (int i = 0; i < 12; ++i) {
				const double angle = tau * i / 12;
				const double rim = height({ 3.0 * std::cos(angle), 3.0 * std::sin(angle) });
				if (rim < dry || rim > well + 1e-5 || well - rim > 0.15) {
					return false;
				}
			}
		}
		for (size_t i = 0; i < c.plots.size(); ++i) {
			const auto &h = c.plan.houses[i];
			const auto &plot = c.plots[i];
			const auto &path = c.plan.ways[c.plan.ways.size() - c.plots.size() + i].points;
			const auto a = path.front(), b = path.back();
			checking("doorstep");
			for (double forward : { 0.0, 0.95, 1.37, Village::House::landing_depth }) {
				for (int k = -2; k <= 2; ++k) {
					const double side = h.landing_half_width() * k / 2;
					const double level = height({ a.x + side * std::cos(h.turn) + forward * std::sin(h.turn),
							a.y + side * std::sin(h.turn) - forward * std::cos(h.turn) });
					if (!std::isfinite(level) || level < dry || std::abs(level - plot.base) > 0.002) {
						return false;
					}
				}
			}
			const double run = std::hypot(a.x - b.x, a.y - b.y);
			const int steps = static_cast<int>(std::ceil(run / 0.2));
			checking("door approach");
			double last = plot.base;
			for (int j = 0; j <= steps; ++j) {
				const double t = double(j) / steps;
				const double level = height({ a.x + t * (b.x - a.x), a.y + t * (b.y - a.y) });
				if (!std::isfinite(level) || level < dry || std::abs(level - last) > limits.max_path_grade * run / steps + 1e-6 ||
						(j == 0 && std::abs(level - plot.base) > 0.002) || (j == steps && std::abs(level - plot.street) > 0.002)) {
					return false;
				}
				last = level;
			}
			checking("foundation");
			const auto supported = [&](double x, double z, double w, double d) {
				for (int ix = -2; ix <= 2; ++ix) {
					for (int iz = -2; iz <= 2; ++iz) {
						const double u = x + ix * w * 0.5, v = z + iz * d * 0.5;
						const double level = height({ h.at.x + u * std::cos(h.turn) + v * std::sin(h.turn),
								h.at.y + u * std::sin(h.turn) - v * std::cos(h.turn) });
						if (!std::isfinite(level) || level < dry || level < plot.base - std::min(0.30, h.foundation_depth() - limits.support_margin) ||
								level > plot.base + limits.max_burial + 1e-6) {
							return false;
						}
					}
				}
				return true;
			};
			if (h.kind == Village::House::Corner ? (!supported(0, -1.2, 5.28, 3.48) || !supported(-2.6, 1.2, 2.68, 3.28)) :
					!supported(0, 0, h.half_x + 0.08, h.half_y + 0.08)) {
				return false;
			}
		}
	}
	for (const auto &facility : layout.facilities) {
		checking("facility access");
		if (!valid_road(facility.access)) {
			return false;
		}
	}
	checking("connecting road");
	return std::all_of(layout.links.begin(), layout.links.end(), valid_road);
}

Terrain::Audit Terrain::audit_layout(const Terrain &installed, const TerrainStamp &site, const SettlementLayout &layout) const {
	using Plan = SettlementAllocation;
	using Landmark = SettlementLayout::Landmark;
	Audit audit;
	audit.approaches = installed.check_surface(layout, {}, &audit.failure);
	if (!audit.approaches) {
		audit.isolated_ok = with_settlements({layout})->check_surface(layout, {});
	}
	audit.area = std::abs(cultivated_area(layout) - layout.planted_m2) < 0.001;
	const bool fixed = site.settlement && site.settlement->fixed;
	const auto protected_overlap = [&](Vec3 up, double extent) {
		if (near_path(up * radius, extent)) {
			return true;
		}
		for (const auto &p : prepared) {
			const auto &s = p.stamp;
			if (s.kind == TerrainStamp::Kind::Village && s.seed == site.seed) {
				continue;
			}
			if (s.keeps_free || s.protected_site || s.kind == TerrainStamp::Kind::Works) {
				const double gap = extent + p.reach + (s.keeps_free && !fixed ? 2500.0 : 0.0);
				if ((s.direction - up).length() * radius < gap) {
					return true;
				}
			}
		}
		for (const auto &r : rock_reserves) {
			if ((r.direction - up).length() * radius < extent + r.radius) {
				return true;
			}
		}
		return false;
	};
	if (!layout.width) {
		for (const auto &c : layout.clusters) {
			audit.protected_hits += protected_overlap(c.centre, c.plan.built + c.blend_width);
			for (const auto &field : c.plan.fields) {
				const auto up = c.direction(field.at, radius);
				audit.climate += parcel_climate(up, c.turn + field.turn, 2*field.half_x, 2*field.half_y) >= FarmClimate::Cold;
			}
		}
		for (const auto &f : layout.facilities) {
			audit.protected_hits += protected_overlap(f.site.direction, f.site.size);
			audit.factory += f.site.variant == Works::Factory;
			audit.power += f.site.variant != Works::Factory;
		}
		return audit;
	}
	ResidentialCluster frame;
	frame.centre = layout.origin;
	const int w = layout.width;
	const auto at = [&](int k) {
		return frame.direction({32.0*(k%w-w/2), 32.0*(k/w-w/2)},radius);
	};
	SettlementAllocation grid;
	grid.cells.resize(w*w);
	std::vector<Vec3> homes;
	for (const auto &cell : layout.cells) {
		const auto up = at(cell.index);
		grid.cells[cell.index].use = Plan::Use(cell.use);
		audit.protected_hits += protected_overlap(up, std::sqrt(512.0));
		if (cell.use == Plan::Housing) {
			homes.push_back(up);
		} else if (cell.use == Plan::Farm && layout.demand.cultivation == SettlementDemand::Outdoor) {
			audit.climate += parcel_climate(up,0,32,32) >= FarmClimate::Cold;
		}
	}
	for (const auto &pad : layout.pads) {
		const int use = grid.cells[pad.cell].use;
		audit.factory += use == Plan::Factory;
		audit.power += use == Plan::Power;
		audit.buffers += !layout.clear_site(pad.cell, use, grid);
		if (pad.kind == SettlementLayout::Pad::Glass) {
			audit.climate += parcel_climate(at(pad.cell),0,32,32) == FarmClimate::Snowy;
		}
	}
	for (const auto &p : layout.landmarks) {
		const double r = p.kind == Landmark::Original ? p.half_x : std::hypot(p.half_x,p.half_y) + p.blend;
		audit.protected_hits += protected_overlap(p.centre,r);
		audit.factory += p.kind == Landmark::Hall || (p.kind == Landmark::Original && p.variant == Works::Factory);
		audit.power += p.kind == Landmark::Original && p.variant != Works::Factory;
		if (p.kind == Landmark::Glasshouse) {
			audit.climate += parcel_climate(p.centre,p.turn,2*p.half_x,2*p.half_y) == FarmClimate::Snowy;
		}
		if (p.kind != Landmark::Mill) {
			const double strip = p.units ? 16 : 32;
			for (auto home : homes) {
				audit.buffers += (p.centre-home).length()*radius < r + std::sqrt(512.0) + strip;
			}
		}
	}
	for (const auto &road : layout.service) {
		if (road.peak_grade > 0.150001 || std::any_of(road.samples.begin(), road.samples.end(), [&](const auto &p) {
			const double level = installed.ground(p.direction);
			return !std::isfinite(level) || level < 0.25 || std::abs(level-p.elevation) > 0.002;
		})) {
			++audit.service;
		}
	}
	return audit;
}

} // namespace ign
