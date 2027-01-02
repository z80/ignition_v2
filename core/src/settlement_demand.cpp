// S8b: decide what the settlement needs before searching for a layout.
#include "ign/terrain.hpp"
#include "ign/noise.hpp"

#include <algorithm>

namespace ign {
using Demand = SettlementDemand;

FarmClimate farm_climate(double axis_y, double elevation, double snow_height) {
	// Use the persistent onset of the shader's snow bands, not its surface
	// flecks, weather, or the clothing latitude. Pole and highland rules combine.
	const double latitude = std::abs(axis_y);
	const double height = elevation / std::max(1.0, snow_height);
	if (latitude >= 0.80 || height >= 0.90) {
		return FarmClimate::Snowy;
	}
	if (latitude >= 0.70 || height >= 0.70) {
		return FarmClimate::Cold;
	}
	return latitude >= 0.42 || height >= 0.42 ? FarmClimate::Temperate : FarmClimate::Warm;
}

FarmClimate Terrain::parcel_climate(Vec3 centre, double turn, double width, double length) const {
	// Include the corners, centre and edges with a maximum 25 m sampling pitch.
	ResidentialCluster frame;
	frame.centre = centre;
	frame.turn = turn;
	const int nx = std::max(1, int(std::ceil(width / 50.0)));
	const int ny = std::max(1, int(std::ceil(length / 50.0)));
	FarmClimate coldest = FarmClimate::Warm;
	for (int y = -ny; y <= ny; ++y) {
		for (int x = -nx; x <= nx; ++x) {
			const Vec3 up = frame.direction({ x * width / (2 * nx), y * length / (2 * ny) }, radius);
			coldest = std::max(coldest, farm_climate(up.y, layers_height(up, 0.0), snow_height));
			if (coldest == FarmClimate::Snowy) {
				return coldest;
			}
		}
	}
	return coldest;
}

namespace {
// First establish suppliers, then weight downstream industries against those
// requests. No dependence on encounter order, civilian identities or population.
constexpr double market_radius = 30000.0;
constexpr double farm_share = 0.38;

void agriculture(const Terrain &terrain, const TerrainStamp &site, Demand &d) {
	Random farm(hash3(6, 1, 0, site.seed));
	if (farm.next() >= farm_share) {
		return;
	}
	// A prospective productive rectangle. The capacity planner must resample
	// each actual replacement parcel if it moves or splits this request.
	d.parcel_width = 150.0;
	d.parcel_length = 100.0 * (1 + int(farm.next() * 3));
	d.productive_m2 = int(d.parcel_width * d.parcel_length);
	ResidentialCluster frame;
	frame.centre = site.direction.normalized();
	frame.turn = tau * farm.next();
	d.parcel_centre = frame.direction({ site.size + 180.0, 0 }, terrain.radius);
	d.parcel_climate = terrain.parcel_climate(d.parcel_centre, 0, d.parcel_width, d.parcel_length);
	const double choice = farm.next();
	switch (d.parcel_climate) {
		case FarmClimate::Warm: d.cultivation = choice < 0.10 ? Demand::Glasshouse : Demand::Outdoor; break;
		case FarmClimate::Temperate: d.cultivation = choice < 0.35 ? Demand::Glasshouse : Demand::Outdoor; break;
		case FarmClimate::Cold: d.cultivation = choice < 0.75 ? Demand::Glasshouse : Demand::Insulated; break;
		case FarmClimate::Snowy: d.cultivation = Demand::Insulated; break;
	}
	// Trial service loads per productive square metre, not crop yield.
	d.electricity_kw = d.productive_m2 * (d.lighting_required() ? 100 : 2) / 1000;
	if (d.lighting_required()) {
		d.heat_kw = d.productive_m2 * (d.nuclear_required() ? 180 : 100) / 1000;
	}
}

void finish_demand(Demand &d) {
	// Index order follows Product. Reserve productive works separately from
	// power, cultivation, access corridors and residential space.
	constexpr int area[] = { 0, 30000, 60000, 87500, 175000, 240000, 37500, 45000 };
	constexpr int load[] = { 0, 1500, 3000, 5000, 12000, 30000, 6000, 4500 };
	d.factory_m2 = area[d.production];
	d.electricity_kw += load[d.production];
	for (int kind : { Works::Solar, Works::Wind, Works::Nuclear }) {
		if (kind == Works::Solar ? d.solar : kind == Works::Wind ? d.wind : d.nuclear) {
			const double r = Works::size_of(kind);
			d.energy_m2 += int(std::ceil(pi * r * r));
		}
	}
	const bool farm = d.productive_m2 > 0, factory = d.factory_m2 > 0, energy = d.energy_m2 > 0;
	if (int(farm) + int(factory) + int(energy) >= 2) {
		d.primary = Demand::Mixed;
	} else {
		d.primary = farm ? Demand::Agricultural : factory ? Demand::Industrial : energy ? Demand::Energy : Demand::Residential;
	}
}
} // namespace

std::vector<SettlementDemand> Terrain::plan_demands(const std::vector<TerrainStamp> &sites) const {
	std::vector<Demand> plans(sites.size());
	for (size_t i = 0; i < sites.size(); ++i) {
		const auto &site = sites[i];
		auto &d = plans[i];
		const auto up = site.direction.normalized();
		d.climate = farm_climate(up.y, layers_height(up, 0.0), snow_height);
		d.parcel_climate = d.climate;
		if (!site.settlement || site.settlement->fixed) {
			continue; // Preserve hand-authored works and their roles.
		}
		agriculture(*this, site, d);
		if (site.settlement->industry_selected) {
			Random works(hash3(5, 91, 17, site.seed));
			const bool factory = works.next() < 0.75;
			const double power = works.next();
			d.solar = power < 0.42 && d.climate < FarmClimate::Cold;
			d.nuclear = !d.solar && power < 0.70;
			d.wind = works.next() < 0.75;
			if (factory) {
				const double supplier = Random(hash3(6, 2, 0, site.seed)).next();
				d.production = supplier < 0.14 ? Demand::Metallurgy : supplier < 0.28 ? Demand::Electronics : Demand::General;
			}
		}
	}
	for (size_t i = 0; i < sites.size(); ++i) {
		auto &d = plans[i];
		if (d.production == Demand::General) {
			bool farms = false, materials = false, electronics = false;
			for (size_t j = 0; j < sites.size(); ++j) {
				if ((sites[i].direction - sites[j].direction).length() * radius > market_radius) {
					continue;
				}
				farms |= plans[j].productive_m2 > 0;
				materials |= plans[j].production == Demand::Metallurgy;
				electronics |= plans[j].production == Demand::Electronics;
			}
			const int food = farms ? 4 : 1, machinery = materials ? 4 : 1, robotics = electronics ? 4 : 1;
			const double pick = Random(hash3(6, 3, 0, sites[i].seed)).next() * (food + machinery + robotics + 4);
			if (pick < food) {
				d.production = Demand::Food;
			} else if (pick < food + machinery) {
				d.production = Demand::Machinery;
			} else if (pick < food + machinery + robotics) {
				d.production = Demand::Robotics;
			} else if (pick < food + machinery + robotics + 2) {
				d.production = Demand::Heavy;
			}
		}
		finish_demand(d);
	}
	return plans;
}
} // namespace ign
