#include "settlement_cache.hpp"

#include <godot_cpp/classes/dir_access.hpp>
#include <godot_cpp/classes/file_access.hpp>
#include <godot_cpp/classes/hashing_context.hpp>
#include <godot_cpp/classes/os.hpp>
#include <algorithm>
#include <cstring>
#include <cstdio>
#include <atomic>
#include <chrono>
#include <thread>

namespace settlement_cache {
using namespace godot;
using namespace ign;
namespace {
// Bump for changes to layout algorithms, terrain evaluation, asset footprints or format.
constexpr uint32_t revision = 5;
constexpr uint32_t magic = 0x534e4749; // IGNS
constexpr uint32_t max_bytes = 256u << 20;
constexpr uint32_t header = 4 + 4 + 32 + 4 + 32;

PackedByteArray digest(const PackedByteArray &data) {
	Ref<HashingContext> hash;
	hash.instantiate();
	hash->start(HashingContext::HASH_SHA256);
	hash->update(data);
	return hash->finish();
}

// Explicit little-endian scalars. Never persist padding, raw structs, pointers or Variants.
struct Archive {
	const uint8_t *input = nullptr;
	size_t remaining = 0;
	std::vector<uint8_t> bytes;
	bool valid = true;
	void scalar(void *value, size_t n) {
		if (!valid) {
			return;
		}
		const uint16_t one = 1;
		const bool little = *reinterpret_cast<const uint8_t *>(&one) == 1;
		auto *p = static_cast<uint8_t *>(value);
		if (input) {
			if (n > remaining) {
				valid = false;
				return;
			}
			std::memcpy(p, input, n);
			if (!little) {
				std::reverse(p, p + n);
			}
			input += n;
			remaining -= n;
		} else if (bytes.size() + n <= max_bytes) {
			bytes.insert(bytes.end(), p, p + n);
			if (!little) {
				std::reverse(bytes.end() - n, bytes.end());
			}
		} else {
			valid = false;
		}
	}
	void field(uint32_t &v) { scalar(&v, 4); }
	void field(int &v) { static_assert(sizeof(int) == 4); scalar(&v, 4); }
	void field(double &v) { scalar(&v, 8); valid = valid && std::isfinite(v); }
	void field(bool &v) {
		uint8_t b = v ? 1 : 0;
		scalar(&b, 1);
		valid = valid && b <= 1;
		v = b != 0;
	}
	template<class... T> void fields(T &...v) { (field(v), ...); }
	void field(Vec3 &v) { fields(v.x, v.y, v.z); }
	void field(Village::Point &p) { fields(p.x, p.y); }
	template<class T> void list(std::vector<T> &items, uint32_t limit) {
		uint32_t count = static_cast<uint32_t>(items.size());
		field(count);
		if (!valid || count > limit || (input && count > remaining / 4)) {
			valid = false;
			return;
		}
		if (input) {
			items.resize(count);
		}
		for (auto &item : items) {
			if (!valid) {
				break;
			}
			field(item);
		}
	}
	void field(Village::House &h) {
		fields(h.at, h.turn, h.kind, h.half_x, h.half_y, h.seed);
		valid = valid && h.kind >= 0 && h.kind <= Village::House::Mill && h.half_x > 0 && h.half_y > 0;
	}
	void field(Village::Thing &t) {
		fields(t.at, t.turn, t.kind, t.seed);
		valid = valid && t.kind >= 0 && t.kind <= Village::Thing::Bush;
	}
	void field(Village::Field &f) { fields(f.at, f.turn, f.half_x, f.half_y, f.tone); }
	void field(Village::Way &w) {
		field(w.half_width);
		list(w.points, 16384);
		valid = valid && w.points.size() >= 2 && w.half_width > 0;
	}
	void field(ResidentialPlot &p) { fields(p.base, p.street, p.shift, p.cut, p.fill, p.peak_grade, p.pad, p.ramp); }
	void field(ResidentialCluster::Wall &w) {
		fields(w.a, w.b, w.half_gap, w.south, w.north);
		valid = valid && w.a.x < w.b.x && w.a.y == w.b.y && w.half_gap >= w.clearance + w.half_width;
	}
	void field(SettlementRoad::Sample &p) { fields(p.direction, p.elevation); }
	void field(SettlementRoad &r) {
		fields(r.length, r.peak_grade, r.half_width, r.from, r.to, r.bends);
		list(r.samples, 32768);
		valid = valid && r.samples.size() >= 2 && r.half_width > 0 && r.length > 0;
	}
	void field(ResidentialCluster &c) {
		auto &p = c.plane;
		fields(c.centre, c.turn, c.smoothing, c.blend_width, c.central, p.centre, p.elevation, p.east_grade,
				p.north_grade, p.rms, p.above, p.below, p.dry_clearance);
		auto &v = c.plan;
		fields(v.size, v.built, v.square);
		list(v.ways, 512);
		list(v.houses, 151);
		list(v.things, 2048);
		list(v.fields, 256);
		list(c.walls, 2048);
		list(c.plots, 151);
		list(c.streets, 256);
		valid = valid && std::abs(c.centre.length_squared() - 1.0) < 1e-8 && v.built > 0 && c.blend_width > 0 &&
				!c.streets.empty() && !v.houses.empty() && c.plots.size() == v.houses.size() &&
				v.ways.size() == c.streets.size() + c.plots.size();
	}
	void field(SettlementLayout::Facility &f) {
		auto &s = f.site;
		s.kind = TerrainStamp::Kind::Works;
		fields(s.direction, s.size, s.height, s.raise, s.turn, s.roughness, s.seed, s.variant, s.protected_site, f.elevation, f.access);
		valid = valid && s.variant >= 0 && s.variant <= Works::Wind && s.size == Works::size_of(s.variant);
	}
	template<class T> void choice(T &value, T last) {
		int id = static_cast<int>(value);
		field(id);
		if (id < 0 || id > static_cast<int>(last)) {
			valid = false;
			return;
		}
		value = static_cast<T>(id);
	}
	void field(SettlementDemand &d) {
		choice(d.primary, SettlementDemand::Mixed);
		choice(d.cultivation, SettlementDemand::Insulated);
		choice(d.production, SettlementDemand::Robotics);
		choice(d.climate, FarmClimate::Snowy);
		choice(d.parcel_climate, FarmClimate::Snowy);
		fields(d.solar, d.wind, d.nuclear, d.parcel_centre, d.parcel_width, d.parcel_length,
				d.productive_m2, d.factory_m2, d.energy_m2, d.electricity_kw, d.heat_kw);
		valid = valid && d.productive_m2 >= 0 && d.factory_m2 >= 0 && d.energy_m2 >= 0 && d.electricity_kw >= 0 && d.heat_kw >= 0 &&
				(d.productive_m2 == 0 || (std::abs(d.parcel_centre.length_squared() - 1.0) < 1e-8 && d.parcel_width > 0 && d.parcel_length > 0));
	}
	void field(SettlementLayout::Cell &cell) {
		fields(cell.index, cell.use, cell.district);
		valid = valid && cell.use >= SettlementAllocation::Plaza && cell.use <= SettlementAllocation::Power;
	}
	// The service solver uses straight normalized chords. Persist only the
	// endpoints and vertical profile, not a redundant direction per sample.
	void service_profiles(std::vector<SettlementRoad> &roads) {
		uint32_t count = uint32_t(roads.size());
		field(count);
		if (!valid || count > 1681) {
			valid = false;
			return;
		}
		roads.resize(count);
		for (auto &r : roads) {
			uint32_t size = uint32_t(r.samples.size());
			fields(r.from, r.to, r.half_width, r.length, r.peak_grade, size);
			if (!valid || size < 2 || size > 32 || r.half_width <= 0 || r.length <= 0) {
				valid = false;
				return;
			}
			r.samples.resize(size);
			auto &start = r.samples.front().direction;
			auto &end = r.samples.back().direction;
			fields(start, end);
			for (uint32_t j = 0; j < size; ++j) {
				field(r.samples[j].elevation);
				if (j && j + 1 < size) {
					const double f = double(j) / (size - 1);
					const auto up = (start * (1 - f) + end * f).normalized();
					if (input) {
						r.samples[j].direction = up;
					} else if ((r.samples[j].direction - up).length() > 1e-12) {
						valid = false;
					}
				}
			}
		}
	}
	void field(SettlementLayout::Pad &p) {
		fields(p.cell, p.lane, p.gate, p.kind, p.height, p.half_width, p.half_depth);
		valid = valid && p.kind >= 0 && p.kind < SettlementLayout::Pad::Count && p.half_width > 0 &&
				p.half_width <= 14.5 && p.half_depth > 0 && p.half_depth <= 14.5;
	}
	bool compound_valid(const SettlementLayout &v) {
		const int w = v.width, n = w * w;
		std::vector<int> use(n), root(n, -1), lane(n, -1);
		std::vector<const SettlementRoad::Sample *> ends(n);
		for (const auto &c : v.cells) {
			use[c.index] = c.use;
		}
		for (const auto &r : v.links) {
			if (use[r.to] >= SettlementAllocation::Farm) {
				ends[r.to] = &r.samples.back();
			}
		}
		for (const auto &r : v.service) {
			const int a = r.from, b = r.to;
			if (a < 0 || a >= n || b < 0 || b >= n || root[b] != -1 || use[b] < SettlementAllocation::Farm ||
					std::abs(a % w - b % w) + std::abs(a / w - b / w) != 1 || r.peak_grade > 0.150001) {
				return false;
			}
			// If a gate extension fails, another lane may still reach its cell.
			const bool gate = use[a] < SettlementAllocation::Farm;
			const auto *start = gate ? ends[b] : ends[a];
			if (!start || (!gate && (root[a] < 0 || use[a] != use[b])) ||
					(start->direction - r.samples.front().direction).length() > 1e-10 ||
					std::abs(start->elevation - r.samples.front().elevation) > 1e-6) {
				std::fprintf(stderr, "Unmatched service junction %d to %d (gate %d)\n", a, b, int(gate));
				return false;
			}
			root[b] = gate ? b : root[a];
			lane[b] = a;
			ends[b] = &r.samples.back();
		}
		for (const auto &p : v.pads) {
			if (p.cell < 0 || p.cell >= n || !ends[p.cell] || p.gate < 0 || root[p.cell] != p.gate ||
					lane[p.cell] != p.lane || std::abs(ends[p.cell]->elevation - p.height) > 1e-6) {
				std::fprintf(stderr, "Invalid building access for pad %d, lane %d\n", p.cell, p.lane);
				return false;
			}
			ends[p.cell] = nullptr;
		}
		return v.unused_pads >= 0 && v.unused_pads <= n;
	}
	void field(SettlementLayout::Landmark &p) {
		fields(p.kind, p.variant, p.units, p.seed, p.centre, p.turn, p.level, p.half_x, p.half_y, p.blend, p.edit);
		list(p.trail, 1024);
		valid = valid && p.kind >= 0 && p.kind <= SettlementLayout::Landmark::Original &&
				p.variant >= 0 && p.variant <= Works::Wind && p.units >= 0 && p.units <= 100 &&
				std::abs(p.centre.length_squared() - 1) < 1e-8 && p.half_x > 0 && p.half_y > 0 &&
				p.blend >= 0 && p.blend <= 120 && p.edit <= 30.001;
		for (auto up : p.trail) {
			valid = valid && std::abs(up.length_squared() - 1) < 1e-8;
		}
	}
	void field(SettlementLayout &v) {
		field(v.demand);
		int category = int(v.category) + (v.width ? 100 : 0);
		fields(category, v.homes, v.moved_satellites, v.centre_shift, v.span);
		const bool adaptive = category >= 100;
		if (adaptive) {
			category -= 100;
			fields(v.origin, v.plaza_height, v.width);
			list(v.centres, 7);
			list(v.cells, 1681);
			list(v.pads, 1681);
			service_profiles(v.service);
			fields(v.unused_pads, v.planted_m2, v.initial_m2, v.farm_passes, v.buffered);
			list(v.landmarks, 12);
			valid = valid && v.initial_m2 >= 0 && v.planted_m2 >= 0 && v.farm_passes >= 0 &&
					v.farm_passes <= SettlementLayout::farm_trials && v.planted_m2 <= v.demand.productive_m2 * 1.2;
			valid = valid && (v.width == 33 || v.width == 41) && !v.centres.empty() && !v.cells.empty() &&
					std::abs(v.origin.length_squared() - 1) < 1e-8;
		}
		if (!valid || category < 0 || category > SettlementWeights::Count) {
			valid = false;
			return;
		}
		v.category = static_cast<SettlementWeights::Category>(category);
		auto &d = v.attempts;
		fields(d.patches, d.clearance, d.wet, d.slope, d.rough, d.footprint, d.foundation, d.street_failures,
				d.link_failures, d.route_trials, d.surface_failures, d.industry_requested, d.industry_space, d.industry_ground, d.industry_route);
		// Each adaptive record is a frontage (1–2 homes), not a neighbourhood.
		list(v.clusters, adaptive ? 350 : 7);
		list(v.links, adaptive ? 2500 : 6);
		list(v.facilities, 3);
		if (adaptive) {
			int homes = 0, rows = 0, previous = -1;
			for (const auto &cell : v.cells) {
				valid = valid && cell.index > previous && cell.index < v.width * v.width && cell.district >= -1 &&
						cell.district < int(v.centres.size());
				previous = cell.index;
				if (cell.use == SettlementAllocation::Housing) {
					valid = valid && cell.district >= 0;
					++rows;
				}
			}
			for (int id : v.centres) {
				valid = valid && id >= 0 && id < v.width * v.width;
			}
			for (auto &c : v.clusters) {
				c.frontage = true;
				homes += int(c.plan.houses.size());
			}
			for (const auto &r : v.links) {
				valid = valid && r.from >= 0 && r.to >= 0 && r.from < v.width * v.width && r.to < v.width * v.width;
			}
			valid = valid && !v.links.empty() && rows == int(v.clusters.size()) && homes == v.homes && homes > 0 && homes <= 350 &&
					category < SettlementWeights::Count && v.facilities.empty() && compound_valid(v);
			if (v.demand.lighting_required()) {
				int units = 0;
				for (const auto &pad : v.pads) {
					units += pad.kind == SettlementLayout::Pad::Glass || pad.kind == SettlementLayout::Pad::Polar;
				}
				for (const auto &site : v.landmarks) {
					units += site.units;
				}
				valid = valid && std::abs(v.planted_m2 - units * SettlementLayout::bed_area) < 0.001;
			}
			return;
		}
		const int count = static_cast<int>(v.clusters.size());
		valid = valid && (category == SettlementWeights::Count) == (count == 0) && int(v.links.size()) == std::max(0, count - 1);
		int homes = 0;
		for (int i = 0; valid && i < count; ++i) {
			const auto &c = v.clusters[i];
			homes += static_cast<int>(c.plan.houses.size()) - int(c.central);
			valid = c.central == (i == 0) && (!i || (v.links[i-1].to == i && v.links[i-1].from >= 0 && v.links[i-1].from < i));
		}
		valid = valid && homes == v.homes;
		for (const auto &f : v.facilities) {
			valid = valid && f.access.from >= 0 && f.access.from < count;
		}
	}
	PackedByteArray packed() const {
		PackedByteArray out;
		if (valid && !bytes.empty()) {
			out.resize(bytes.size());
			std::memcpy(out.ptrw(), bytes.data(), bytes.size());
		}
		return out;
	}
};
} // namespace

PackedByteArray key(const Terrain &terrain, const SettlementSearch &options, const std::vector<TerrainStamp> &sites, bool terrain_first) {
	Archive a;
	const auto put = [&](auto... values) { a.fields(values...); };
	const auto mask = [&](const TerrainMask &m) { put(m.axis, m.inner_cos, m.outer_cos, m.outside, m.irregularity); };
	const auto cave = [&](const std::shared_ptr<const CaveSettings> &c) {
		put(bool(c));
		if (c) {
			put(c->complexity, c->passage_width, c->passage_height, c->chamber_count, c->chamber_size, c->branch_probability,
					c->loop_probability, c->winding, c->maximum_slope, c->minimum_roof_thickness);
		}
	};
	const auto stamp = [&](const TerrainStamp &s) {
		put(int(s.kind), s.direction, s.size, s.height, s.raise, s.turn, s.roughness, s.seed, s.variant, s.keeps_free,
				s.soot, s.protected_site, s.settlement_rule, bool(s.settlement));
		cave(s.cave_settings);
		if (s.settlement) {
			const auto &r = *s.settlement;
			put(int(r.category), r.homes, r.clusters, r.span_m, r.fixed, r.industry_selected);
		}
	};
	const auto &o = options;
	const auto &p = o.plots;
	if (terrain_first) {
		put(uint32_t(0x53111802)); // S8b.I11-I18: buffered districts, shared grid and landmarks.
	}
	put(revision, terrain.radius, terrain.snow_height, o.linear, o.industry_attempts, o.centre_retries, o.satellite_attempts, o.orientations,
			o.allow_downgrade, o.gap, o.max_rms, o.route_attempts, o.mountain_roads, o.road_earthwork,
			p.support_margin, p.max_burial, p.max_cut, p.max_fill, p.max_path_grade, p.water_level, p.dry_margin);
	put(uint32_t(terrain.layers.size()));
	for (const auto &l : terrain.layers) {
		put(int(l.shape), l.height, l.wavelength, l.finest, l.roughness, l.warp, l.seed, l.coverage, l.patch_size, l.lowest, l.highest, l.fade);
		mask(l.mask);
	}
	put(uint32_t(terrain.scatters.size()));
	for (const auto &s : terrain.scatters) {
		put(int(s.kind), s.smallest, s.largest, s.share, s.height, s.roughness, s.seed, s.lowest, s.highest, s.farthest,
				s.industry, s.village_density_multiplier, s.village_attempt_limit);
		for (double w : s.settlement_weights.weights) {
			put(w);
		}
		mask(s.mask);
		cave(s.cave_settings);
	}
	put(uint32_t(terrain.paths.size()));
	for (const auto &path : terrain.paths) {
		put(int(path.profile), path.roughness, path.seed, uint32_t(path.points.size()));
		for (const auto &point : path.points) {
			put(point.direction, point.half_width, point.depth);
		}
	}
	put(uint32_t(terrain.stamps.size()));
	for (const auto &s : terrain.stamps) {
		stamp(s);
	}
	put(uint32_t(sites.size()));
	for (const auto &s : sites) {
		stamp(s);
	}
	return a.valid ? digest(a.packed()) : PackedByteArray();
}

PackedByteArray trial_key(const PackedByteArray &base, uint32_t seed, int homes, int span) {
	auto input = base.duplicate();
	input.append_array((String(":S8b11v1:") + String::num_int64(seed) + ":" + String::num_int64(homes) + ":" + String::num_int64(span)).to_utf8_buffer());
	return digest(input);
}

// Proposal work reads only the baseline. Commit in catalogue order so the
// worker count cannot change which proposal wins a shared strip of land.
bool build_comparison(const Terrain &terrain, const SettlementSearch &settings,
		const std::vector<TerrainStamp> &sites, Plans &plans, Dictionary &info, const String &control_path) {
	using namespace std::chrono;
	auto milestone = steady_clock::now();
	const auto stage = [&](const char *name) {
		const auto now = steady_clock::now();
		info[name] = duration_cast<microseconds>(now - milestone).count();
		milestone = now;
	};
	std::vector<SettlementProfile> profiles(sites.size());
	Plans control;
	if (!read(control_path, key(terrain, settings, sites), sites.size(), control)) {
		return false;
	}
	stage("control_us");
	plans.resize(sites.size());
	std::vector<SettlementCapacity> surveys(sites.size());
	std::vector<SettlementAllocation> allocations(sites.size());
	std::atomic<size_t> next{ 0 };
	auto propose = [&]() {
		while (true) {
			const size_t i = next++;
			if (i >= sites.size()) {
				break;
			}
			const auto &site = sites[i];
			auto measured = settings;
			measured.profile = &profiles[i];
			measured.skip_rejected_checks = true;
			auto r = terrain.resolve_settlement(site, control[i].demand, measured, control, &control[i]);
			if (!r.accepted) {
				continue;
			}
			auto &layout = plans[i];
			layout = std::move(r.streets.layout);
			layout.demand = control[i].demand;
			layout.origin = r.map.origin;
			layout.width = r.map.width;
			layout.plaza_height = r.map.patches[r.map.anchor].height;
			layout.category = r.request.category;
			layout.span = r.plan.span;
			layout.centre_shift = r.shift;
			terrain.fit_compounds(layout, r.map, r.plan, site.seed, settings);
			for (const auto &d : r.plan.districts) {
				layout.centres.push_back(d.centre);
			}
			for (int k = 0; k < int(r.plan.cells.size()); ++k) {
				const auto &cell = r.plan.cells[k];
				if (cell.use != SettlementAllocation::Vacant) {
					layout.cells.push_back({ k, int(cell.use), cell.district });
				}
			}
			if (layout.demand.productive_m2) {
				surveys[i] = std::move(r.map);
				allocations[i] = std::move(r.plan);
			}
		}
	};
	std::vector<std::thread> workers;
	for (unsigned k = 0; k < std::clamp(std::thread::hardware_concurrency() / 2, 1u, 6u); ++k) {
		workers.emplace_back(propose);
	}
	for (auto &worker : workers) {
		worker.join();
	}
	stage("proposals_us");
	SettlementProfile total;
	for (const auto &p : profiles) {
		total.survey_us += p.survey_us;
		total.roads_us += p.roads_us;
		total.surface_us += p.surface_us;
		total.retry_us += p.retry_us;
		total.surveys += p.surveys;
		total.reused_samples += p.reused_samples;
		total.trials += p.trials;
		total.checks += p.checks;
	}
	info["workers"] = int(workers.size());
	info["surveys"] = total.surveys;
	info["reused_samples"] = total.reused_samples;
	info["trials"] = total.trials;
	info["checks"] = total.checks;
	info["worker_survey_us"] = total.survey_us;
	info["worker_roads_us"] = total.roads_us;
	info["worker_surface_us"] = total.surface_us;
	info["worker_retry_subset_us"] = total.retry_us;
	std::vector<std::vector<Vec3>> occupied(plans.size());
	for (size_t i = 0; i < sites.size(); ++i) {
		auto &layout = plans[i];
		ResidentialCluster frame;
		frame.centre = layout.origin;
		for (const auto &cell : layout.cells) {
			const int w = layout.width;
			occupied[i].push_back(frame.direction({ 32.0 * (cell.index % w - w / 2),
					32.0 * (cell.index / w - w / 2) }, terrain.radius));
		}
		bool conflict = false;
		for (size_t j = 0; j < i && !conflict && layout.width; ++j) {
			if (!plans[j].width || (layout.origin - plans[j].origin).length() * terrain.radius > 2000) {
				continue;
			}
			for (const auto &a : occupied[i]) {
				if (std::any_of(occupied[j].begin(), occupied[j].end(), [&](Vec3 b) {
					return (a - b).length() * terrain.radius < 46.0 + settings.gap;
				})) {
					conflict = true;
					break;
				}
			}
		}
		if (!layout.width || conflict) {
			layout = std::move(control[i]);
			occupied[i].clear();
		}
	}
	stage("conflicts_us");
	// A farm can read land from every settlement within 2 km. Build the
	// dependency graph before starting workers: overlapping farms run in
	// catalogue order, other components share only immutable neighbours.
	std::vector<std::vector<size_t>> neighbours(plans.size()), groups;
	std::vector<bool> farm(plans.size()), seen(plans.size());
	for (size_t i = 0; i < plans.size(); ++i) {
		farm[i] = plans[i].width && plans[i].demand.productive_m2;
		if (farm[i]) {
			for (size_t j = 0; j < plans.size(); ++j) {
				if (i != j && !occupied[j].empty() && (plans[i].origin - plans[j].origin).length() * terrain.radius <= 2000) {
					neighbours[i].push_back(j);
				}
			}
		}
	}
	for (size_t i = 0; i < plans.size(); ++i) {
		if (!farm[i] || seen[i]) {
			continue;
		}
		auto &group = groups.emplace_back();
		group.push_back(i);
		seen[i] = true;
		for (size_t k = 0; k < group.size(); ++k) {
			for (size_t j : neighbours[group[k]]) {
				if (farm[j] && !seen[j]) {
					seen[j] = true;
					group.push_back(j);
				}
			}
		}
		std::sort(group.begin(), group.end());
	}
	const auto balance = [&](size_t i) {
		auto &layout = plans[i];
		auto &map = surveys[i];
		auto &plan = allocations[i];
		ResidentialCluster frame;
		frame.centre = layout.origin;
		const int w = layout.width;
		const auto position = [&](int k) {
			return frame.direction({ 32.0 * (k % w - w/2), 32.0 * (k / w - w/2) }, terrain.radius);
		};
		for (size_t j : neighbours[i]) {
			for (int k = 0; k < w*w; ++k) {
				if (plan.cells[k].use != SettlementAllocation::Vacant) {
					continue;
				}
				const auto a = position(k);
				for (auto b : occupied[j]) {
					if ((a - b).length() * terrain.radius < 46.0 + settings.gap) {
						map.patches[k].mask |= SettlementCapacity::Reserved;
						map.patches[k].route_cost = -1;
						break;
					}
				}
			}
		}
		terrain.balance_farm(layout, map, std::move(plan), sites[i].seed, settings);
		// Shared regional power: never replace crops with a captive generator.
		occupied[i].clear();
		for (const auto &cell : layout.cells) {
			occupied[i].push_back(position(cell.index));
		}
	};
	next = 0;
	const auto grow = [&]() {
		while (true) {
			const size_t k = next++;
			if (k >= groups.size()) {
				return;
			}
			for (size_t i : groups[k]) {
				balance(i);
			}
		}
	};
	info["farm_groups"] = int(groups.size());
	for (auto &worker : workers) {
		worker = std::thread(grow);
	}
	for (auto &worker : workers) {
		worker.join();
	}
	stage("agriculture_us");
	terrain.plan_landmarks(plans, sites, settings);
	stage("landmarks_us");
	return true;
}

bool read(const String &path, const PackedByteArray &key, size_t count, Plans &plans) {
	if (key.size() != 32 || !FileAccess::file_exists(path)) {
		return false;
	}
	auto file = FileAccess::open(path, FileAccess::READ);
	if (file.is_null() || file->get_length() <= header || file->get_length() > max_bytes + header ||
			file->get_32() != magic || file->get_32() != revision || file->get_buffer(32) != key) {
		return false;
	}
	const uint32_t size = file->get_32();
	if (size < 4 || size > max_bytes) {
		return false;
	}
	const auto checksum = file->get_buffer(32);
	const auto compressed = file->get_buffer(file->get_length() - header);
	if (digest(compressed) != checksum) {
		return false;
	}
	const auto raw = compressed.decompress(size, FileAccess::COMPRESSION_ZSTD);
	if (raw.size() != size || raw.decode_u32(0) != int64_t(count)) {
		return false;
	}
	Archive a;
	a.input = raw.ptr();
	a.remaining = size;
	Plans decoded;
	a.list(decoded, 100000);
	if (!a.valid || a.remaining != 0) {
		return false;
	}
	plans.swap(decoded);
	return true;
}

bool write(const String &path, const PackedByteArray &key, Plans &plans) {
	if (key.size() != 32 || DirAccess::make_dir_recursive_absolute(path.get_base_dir()) != OK) {
		return false;
	}
	Archive a;
	a.list(plans, 100000);
	const auto raw = a.packed();
	if (raw.is_empty()) {
		return false;
	}
	const auto data = raw.compress(FileAccess::COMPRESSION_ZSTD);
	const String tmp = path + String(".tmp-") + String::num_int64(OS::get_singleton()->get_process_id());
	auto file = FileAccess::open(tmp, FileAccess::WRITE);
	if (file.is_null()) {
		return false;
	}
	const bool saved = !data.is_empty() && file->store_32(magic) && file->store_32(revision) && file->store_buffer(key) &&
			file->store_32(static_cast<uint32_t>(raw.size())) && file->store_buffer(digest(data)) && file->store_buffer(data);
	file->flush();
	const bool complete = saved && file->get_error() == OK;
	file->close();
	Plans check;
	if (complete && read(tmp, key, plans.size(), check) && DirAccess::rename_absolute(tmp, path) == OK) {
		return true;
	}
	DirAccess::remove_absolute(tmp);
	return false;
}
} // namespace settlement_cache
