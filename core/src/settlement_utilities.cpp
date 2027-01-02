// Offline, after residential acceptance. No landmark failure can reject a town.
#include "ign/terrain.hpp"
#include "ign/noise.hpp"

#include <algorithm>
#include <unordered_map>

namespace ign {
namespace {
using Site = SettlementLayout::Landmark;
using Plan = SettlementAllocation;
using Pad = SettlementLayout::Pad;
using Point = Village::Point;

// Conservative 3-D reservations avoid seams at poles and at the dateline.
struct Space {
	struct Obstacle { Vec3 at; double radius; int owner; bool home; };
	std::unordered_map<uint64_t, std::vector<Obstacle>> bins;
	static int cell(double v) { return int(std::floor(v / 256)); }
	static uint64_t key(int x, int y, int z) {
		constexpr uint64_t mask = (1u << 21) - 1;
		return ((x & mask) << 42) | ((y & mask) << 21) | (z & mask);
	}
	template <class F> bool visit(Vec3 at, double r, F callback) {
		for (int x = cell(at.x-r); x <= cell(at.x+r); ++x) {
			for (int y = cell(at.y-r); y <= cell(at.y+r); ++y) {
				for (int z = cell(at.z-r); z <= cell(at.z+r); ++z) {
					if (callback(key(x,y,z))) {
						return true;
					}
				}
			}
		}
		return false;
	}
	void hold(Vec3 at, double r, int owner = -1, bool home = false) {
		visit(at, r, [&](uint64_t k) {
			bins[k].push_back({at, r, owner, home});
			return false;
		});
	}
	bool blocked(Vec3 at, double r, double strip = 0, int ignore = -2) {
		return visit(at, r + strip, [&](uint64_t k) {
			const auto it = bins.find(k);
			if (it == bins.end()) {
				return false;
			}
			for (const auto &o : it->second) {
				const double gap = o.radius + r + (o.home ? strip : 0);
				if (o.owner != ignore && (o.at-at).length_squared() < gap*gap) {
					return true;
				}
			}
			return false;
		});
	}
};

Point offset(int cell, int width) {
	return { 32.0 * (cell % width - width/2), 32.0 * (cell / width - width/2) };
}

double bearing(Vec3 up, Vec3 target) {
	const auto east = Vec3(0,1,0).cross(up).normalized();
	return std::atan2(target.dot(up.cross(east)), target.dot(east));
}
} // namespace

void Terrain::plan_landmarks(std::vector<SettlementLayout> &layouts, const std::vector<TerrainStamp> &sites,
		const SettlementSearch &settings) const {
	Space space;
	const double dry = settings.plots.water_level + settings.plots.dry_margin;
	for (size_t i = 0; i < layouts.size(); ++i) {
		const auto &layout = layouts[i];
		ResidentialCluster frame;
		frame.centre = layout.origin;
		for (const auto &c : layout.cells) {
			space.hold(frame.direction(offset(c.index, layout.width), radius) * radius, 23, int(i), c.use == Plan::Housing);
		}
		if (!layout.width) {
			for (const auto &c : layout.clusters) {
				space.hold(c.centre * radius, c.plan.built + c.blend_width, -1, true);
			}
			for (const auto &f : layout.facilities) {
				space.hold(f.site.direction * radius, f.site.size + 8);
				for (const auto &p : f.access.samples) {
					space.hold(p.direction * radius, 6);
				}
			}
			for (const auto &road : layout.links) {
				for (const auto &p : road.samples) {
					space.hold(p.direction * radius, 6);
				}
			}
		}
	}
	for (const auto &site : prepared) {
		if (site.stamp.kind != TerrainStamp::Kind::Village) {
			space.hold(site.stamp.direction * radius, site.reach + (site.stamp.keeps_free ? 2500 : 2));
		}
	}
	for (const auto &r : rock_reserves) {
		space.hold(r.direction * radius, r.radius);
	}
	for (size_t i = 0; i < layouts.size(); ++i) {
		auto &layout = layouts[i];
		if (!layout.width || !sites[i].settlement) {
			continue;
		}
		const int w = layout.width;
		const uint32_t seed = sites[i].seed;
		const auto &d = layout.demand;
		ResidentialCluster frame;
		frame.centre = layout.origin;
		std::vector<Vec3> homes, ports;
		std::vector<int> use(w*w);
		for (const auto &cell : layout.cells) {
			use[cell.index] = cell.use;
			const auto up = frame.direction(offset(cell.index, w), radius);
			if (cell.use == Plan::Housing) {
				homes.push_back(up);
			} else if (cell.use == Plan::Corridor || cell.use == Plan::Plaza) {
				ports.push_back(up);
			}
		}
		std::vector<bool> lanes(w*w);
		for (const auto &r : layout.service) {
			if (r.half_width > 2.1) {
				lanes[r.to] = true;
				ports.push_back(r.samples.back().direction);
			}
		}
		if (homes.empty() || ports.empty()) {
			continue;
		}
		const auto gap = [&](Vec3 a, Vec3 b) { return (a-b).length() * radius; };
		auto place = [&](int kind, int variant, int units, double hx, double hy, double minimum, double maximum, int serial) {
			const bool original = kind == Site::Original, mill = kind == Site::Mill;
			const bool farm = kind == Site::Glasshouse || kind == Site::PolarHall;
			const double strip = mill ? 0 : farm ? 16 : 32;
			Site result;
			result.kind = kind;
			result.variant = variant;
			result.units = units;
			result.seed = hash3(kind, variant, serial + 188, seed);
			result.half_x = hx;
			result.half_y = hy;
			Random rng(result.seed);
			const int attempts = mill ? 96 : original ? 112 : 64;
			const double footprint = original ? hx : std::hypot(hx,hy);
			for (int k = 0; k < attempts; ++k) {
				const double angle = tau * rng.next();
				const double dx = std::cos(angle), dy = std::sin(angle);
				double edge = 0;
				for (auto up : homes) {
					const auto p = frame.local(up, radius);
					edge = std::max(edge, p.x*dx + p.y*dy);
				}
				const double reach = edge + footprint + 23 + minimum + (maximum-minimum) * rng.next() * (k < attempts*3/4 ? 1 : 1.7);
				auto up = frame.direction({dx*reach,dy*reach}, radius);
				// Look along the productive district edge first, then on open satellite land.
				if (!original && !mill && k < 20 && !layout.pads.empty()) {
					const auto &p = layout.pads[size_t(rng.next()*layout.pads.size())];
					if (use[p.cell] != (farm ? Plan::Farm : Plan::Factory)) {
						continue;
					}
					const auto c = offset(p.cell, w);
					up = frame.direction({c.x + dx*(footprint+82), c.y + dy*(footprint+82)}, radius);
				}
				if (space.blocked(up*radius, footprint + (original ? 8 : mill ? 8 : 30), strip)) {
					continue;
				}
				const double residential = gap(up,*std::min_element(homes.begin(), homes.end(), [&](Vec3 a, Vec3 b) { return gap(up,a) < gap(up,b); }));
				if (mill && residential > 250) {
					continue;
				}
				if (!mill && !farm && d.factory_m2 >= 175000 && residential < footprint + 128) {
					continue;
				}
				const auto port = *std::min_element(ports.begin(), ports.end(), [&](Vec3 a, Vec3 b) { return gap(up,a) < gap(up,b); });
				result.centre = up;
				result.turn = bearing(up,port) + (original ? 0 : pi/2);
				result.level = layers_height(up,0);
				result.edit = 0;
				result.blend = 0;
				if (result.level <= dry) {
					continue;
				}
				if (original) {
					const bool wind = variant == Works::Wind;
					if (!is_level(up,hx,wind ? 0.35 : 0.085,dry) || (variant == Works::Solar &&
							parcel_climate(up, 0, 2*hx, 2*hx) >= FarmClimate::Cold)) {
						continue;
					}
				} else {
					ResidentialCluster pad;
					pad.centre = up;
					const auto h = [&](double x, double y) { return layers_height(pad.direction({x,y},radius),0); };
					const double contour = std::atan2(h(0,20)-h(0,-20), h(20,0)-h(-20,0)) + pi/2;
					double best = 1e30, turn = result.turn;
					for (double trial : { turn, turn + pi/2, contour, contour + pi/2 }) {
						pad.turn = trial;
						double low = 1e30, high = -1e30, sum = 0;
						const int nx = int(std::ceil(hx/6)), ny = int(std::ceil(hy/6));
						for (int x = -nx; x <= nx; ++x) {
							for (int y = -ny; y <= ny; ++y) {
								const double value = h(x*hx/nx, y*hy/ny);
								low = std::min(low,value);
								high = std::max(high,value);
								sum += value;
							}
						}
						const double datum = 0.5 * (sum / ((2*nx+1)*(2*ny+1)) + 0.5*(low+high));
						const double edit = std::max(high-datum,datum-low);
						const double blend = mill ? 8 : std::clamp(5.0 * edit, 30.0, 120.0);
						if (low <= dry || edit > (mill ? 1.6 : k < 48 ? 20.0 : 30.0) || edit >= best ||
								space.blocked(up*radius, footprint + blend, strip)) {
							continue;
						}
						best = edit;
						result.level = datum;
						result.edit = edit;
						result.blend = blend;
						result.turn = trial;
						if (mill) {
							break;
						}
					}
					if (best == 1e30) {
						continue;
					}
					pad.turn = result.turn;
					if (pad.local(port,radius).y > 0) {
						result.turn += pi;
					}
					if (farm && parcel_climate(up,result.turn,hx*2,hy*2) == FarmClimate::Snowy && !d.nuclear_required()) {
						continue;
					}
				}
				const double envelope = footprint + result.blend + 2;
				if (near_path(up*radius,envelope)) {
					continue;
				}
				bool wet = false;
				for (int j = 0; j < 24; ++j) {
					const double phi = tau*j/24;
					const auto rim = up;
					const auto axis = up.any_perpendicular();
					const auto check = (rim*radius + (axis*std::cos(phi)+up.cross(axis)*std::sin(phi))*envelope).normalized();
					wet |= layers_height(check,0) <= dry;
				}
				if (wet) {
					continue;
				}
				// Paint a narrow, terrain-following trail; never cut a new shelf
				// through a field or another settlement to force a connection.
				ResidentialCluster local;
				local.centre = up;
				local.turn = result.turn;
				const auto entry = local.direction(original ? Point{hx*0.96,0} : Point{0,-(mill ? 3.2 : hy-8)},radius);
				std::vector<Vec3> exits = ports;
				const auto limit = std::min<size_t>(exits.size(), 12);
				std::partial_sort(exits.begin(), exits.begin()+limit, exits.end(), [&](Vec3 a, Vec3 b) {
					return gap(a,entry) < gap(b,entry);
				});
				for (size_t trial = 0; trial < limit && result.trail.empty(); ++trial) {
					const auto start = exits[trial];
					const int steps = std::max(2,int(std::ceil(gap(start,entry)/5)));
					double last = layers_height(start,0);
					for (int j = 0; j <= steps; ++j) {
						const double f = double(j)/steps;
						const auto at = (start*(1-f)+entry*f).normalized();
						const auto p = frame.local(at,radius);
						const int x = int(std::round(p.x/32))+w/2, y = int(std::round(p.y/32))+w/2;
						const int u = x >= 0 && y >= 0 && x < w && y < w ? use[y*w+x] : 0;
						const double height = layers_height(at,0);
						if (height < dry || std::abs(height-last) > 1.55 || space.blocked(at*radius,2,0,int(i)) ||
								(u >= Plan::Housing && !lanes[y*w+x]) || near_path(at*radius,2)) {
							result.trail.clear();
							break;
						}
						result.trail.push_back(at);
						last = height;
					}
				}
				if (mill && result.trail.empty()) {
					continue;
				}
				space.hold(up*radius,envelope);
				for (const auto &p : result.trail) {
					space.hold(p*radius,3);
				}
				layout.landmarks.push_back(std::move(result));
				return true;
			}
			return false;
		};
		Random choice(hash3(18,11,3,seed));
		const double chance = d.cultivation == SettlementDemand::Outdoor ? 0.75 :
			d.production == SettlementDemand::Food ? 0.65 : d.climate == FarmClimate::Snowy ? 0.15 :
			d.climate == FarmClimate::Cold ? 0.25 : d.production == SettlementDemand::NoFactory ? 0.35 : 0.2;
		if (choice.next() < chance) {
			place(Site::Mill,0,0,7,7,30,180,0);
			if (layout.homes > 60 && d.productive_m2 && choice.next() < 0.3) {
				place(Site::Mill,0,0,7,7,30,180,1);
			}
		}
		if (sites[i].settlement->fixed) {
			continue;
		}
		const auto works = [&](int variant, double lo, double hi) {
			const double r = Works::size_of(variant);
			return place(Site::Original,variant,0,r,r,lo,hi,0);
		};
		if (d.production != SettlementDemand::NoFactory) {
			works(Works::Factory,200,800);
		}
		if (d.solar && choice.next() < 0.70) {
			works(Works::Solar,300,1500);
		}
		if (d.nuclear || (d.nuclear_required() && choice.next() < 0.4)) {
			works(Works::Nuclear,500,2000);
		}
		if (d.wind) {
			works(Works::Wind,300,2000);
		}
		if (d.factory_m2) {
			const bool heavy = d.factory_m2 >= 175000;
			if (!heavy || !place(Site::Hall,0,0,80,112,120,650,0)) {
				if (!place(Site::Hall,0,0,48,80,60,450,1)) {
					place(Site::Hall,0,0,32,48,45,300,2);
				}
			}
		}
		if (d.lighting_required()) {
			const int kind = d.cultivation == SettlementDemand::Insulated ? Site::PolarHall : Site::Glasshouse;
			const int target = int(std::ceil(d.productive_m2 / SettlementLayout::bed_area));
			int fitted = int(std::round(layout.planted_m2 / SettlementLayout::bed_area));
			int relocated = 0;
			for (int k = 0; k < 3; ++k) {
				const int room = target - fitted;
				if (k && room < 6) {
					break;
				}
				const int units = k == 0 || room >= 24 ? 24 : room >= 12 ? 12 : 6;
				if (!place(kind,0,units, units == 24 ? 64 : 48, units == 24 ? 96 : units == 12 ? 64 : 48,60,490,k)) {
					continue;
				}
				relocated += std::max(0,units-room);
				fitted = std::min(target,fitted+units);
			}
			// Retire only terminal driveways. A shared lane is never removed
			// while another platform can still depend on it.
			std::vector<bool> removed(w*w);
			for (auto it = layout.pads.rbegin(); it != layout.pads.rend() && relocated > 0; ++it) {
				if (it->kind == Pad::Glass || it->kind == Pad::Polar) {
					removed[it->cell] = true;
					--relocated;
				}
			}
			auto &pads = layout.pads;
			pads.erase(std::remove_if(pads.begin(),pads.end(),[&](auto p){ return removed[p.cell]; }),pads.end());
			auto &roads = layout.service;
			roads.erase(std::remove_if(roads.begin(),roads.end(),[&](const auto &r){ return removed[r.to]; }),roads.end());
			layout.planted_m2 = cultivated_area(layout);
		}
		// Optional local plant buildings use existing energy pads, never fields.
		for (auto &p : layout.pads) {
			if (use[p.cell] == Plan::Power && p.kind == Pad::Utility) {
				p.kind = d.nuclear ? Pad::Nuclear : d.solar ? Pad::SolarHeat : Pad::WindHeat;
				break;
			}
		}
	}
}
} // namespace ign
