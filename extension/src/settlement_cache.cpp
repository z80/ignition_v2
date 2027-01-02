#include "settlement_cache.hpp"

#include <godot_cpp/classes/dir_access.hpp>
#include <godot_cpp/classes/file_access.hpp>
#include <godot_cpp/classes/hashing_context.hpp>
#include <godot_cpp/classes/os.hpp>
#include <algorithm>
#include <cstring>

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
	void field(SettlementLayout &v) {
		field(v.demand);
		int category = v.category;
		fields(category, v.homes, v.moved_satellites, v.centre_shift, v.span);
		if (!valid || category < 0 || category > SettlementWeights::Count) {
			valid = false;
			return;
		}
		v.category = static_cast<SettlementWeights::Category>(category);
		auto &d = v.attempts;
		fields(d.patches, d.clearance, d.wet, d.slope, d.rough, d.footprint, d.foundation, d.street_failures,
				d.link_failures, d.route_trials, d.surface_failures, d.industry_requested, d.industry_space, d.industry_ground, d.industry_route);
		list(v.clusters, 7);
		list(v.links, 6);
		list(v.facilities, 3);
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

PackedByteArray key(const Terrain &terrain, const SettlementSearch &options, const std::vector<TerrainStamp> &sites) {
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
