// Offline S8b.9c. No edits are published until a complete street check passes.
#include "ign/terrain.hpp"

#include <algorithm>
#include <chrono>

namespace ign {
namespace {
using Map = SettlementCapacity;
using Plan = SettlementAllocation;
using Result = SettlementResolution;
using Weights = SettlementWeights;

int unmet(const Plan &p) {
	return p.missing_factory_m2 + p.missing_power_m2 + p.missing_farm_m2;
}

// Move indices, not positions, into the outer survey. Existing frontage and
// access must remain identical, including the orientation of every house.
int reindex(int i, int old_width, int width) {
	if (i < 0) {
		return i;
	}
	const int ring = (width - old_width) / 2;
	return (i / old_width + ring) * width + i % old_width + ring;
}

Plan extend(const Plan &plan, int old_width, int width) {
	Plan copy = plan;
	copy.cells.assign(width * width, {});
	for (int i = 0; i < int(plan.cells.size()); ++i) {
		auto &c = copy.cells[reindex(i, old_width, width)];
		c = plan.cells[i];
		c.access = reindex(c.access, old_width, width);
	}
	for (auto &d : copy.districts) {
		d.centre = reindex(d.centre, old_width, width);
	}
	return copy;
}

void strip_services(Plan &plan, const SettlementDemand &d) {
	for (auto &c : plan.cells) {
		if (c.district < 0) {
			c = {};
		}
	}
	plan.farm_m2 = plan.factory_m2 = plan.power_m2 = 0;
	plan.missing_farm_m2 = d.productive_m2;
	plan.missing_factory_m2 = d.factory_m2;
	plan.missing_power_m2 = d.energy_m2;
	plan.coldest_farm = FarmClimate::Warm;
}
} // namespace

SettlementResolution Terrain::resolve_settlement(const TerrainStamp &site, const SettlementDemand &demand,
		const SettlementSearch &settings, const std::vector<SettlementLayout> &reserved, const SettlementLayout *exclude) const {
	Result result;
	if (!site.settlement || site.settlement->category >= Weights::Count || site.kind != TerrainStamp::Kind::Village) {
		return result;
	}
	const auto original = *site.settlement;
	const auto origin = site.direction.normalized();
	const int moves = original.fixed ? 0 : std::clamp(settings.centre_retries, 0, 4);
	const auto budget = [&]() { return result.decisions.size() < Result::max_trials; };
	SurveyScratch scratch;
	const auto survey = [&](const TerrainStamp &at, bool expanded) {
		++result.surveys;
		using namespace std::chrono;
		const auto start = steady_clock::now();
		auto m = survey_at(at, settings, reserved, exclude, expanded, scratch);
		if (settings.profile) {
			++settings.profile->surveys;
			settings.profile->survey_us += duration_cast<microseconds>(steady_clock::now() - start).count();
		}
		return m;
	};
	// Improve only service land after accepting the homes. Compare complete
	// proposals by unmet area; a failed new gate cannot invalidate the old plan.
	const auto services = [&](const TerrainStamp &at, std::vector<int> repairs) {
		for (int band = 0; band <= 1 && budget() && unmet(result.plan); ++band) {
			if (band && result.map.width != Map::side) {
				break;
			}
			Map m = band ? survey(at, true) : result.map;
			if (band) {
				std::vector<int> shifted(m.patches.size());
				for (int i = 0; i < int(repairs.size()); ++i) {
					shifted[reindex(i, result.map.width, m.width)] = repairs[i];
				}
				repairs = std::move(shifted);
			}
			for (bool relocate : { false, true }) {
				if (!budget() || !unmet(result.plan)) {
					break;
				}
				auto trial = extend(result.plan, result.map.width, m.width);
				retry_services(m, result.request, demand, trial, relocate);
				auto roads = grow_streets(m, trial, site.seed, settings, repairs);
				const bool improve = roads.complete && unmet(trial) < unmet(result.plan);
				result.decisions.push_back({ relocate ? "relocate_pads" : band ? "expand_pads" : "split_pads",
						result.request.homes, roads.layout.homes, int(trial.districts.size()), m.width, unmet(trial), improve, roads.failed });
				if (improve) {
					result.map = m;
					result.plan = std::move(trial);
					result.streets = std::move(roads);
				}
			}
		}
	};
	const auto attempt = [&](const char *stage, const TerrainStamp &at, const Map &m, SettlementRequest request, Plan plan,
			std::vector<int> &failed) {
		std::vector<int> repairs(m.patches.size());
		const char *labels[] = { stage, "shift_lot", "reshape_terrace", "reroute" };
		for (int pass = 0; pass < 4 && budget(); ++pass) {
			std::vector<int> affected;
			if (pass) {
				for (int i : failed) {
					if (pass == 3 || plan.cells[i].use == Plan::Housing) {
						repairs[i] = pass;
						affected.push_back(i);
					}
				}
				if (affected.empty()) {
					continue;
				}
			}
			auto roads = grow_streets(m, plan, site.seed, settings, repairs);
			failed = roads.failed;
			result.decisions.push_back({ labels[pass], request.homes, roads.layout.homes, int(plan.districts.size()),
					m.width, unmet(plan), roads.complete, pass ? affected : failed });
			if (!roads.complete && plan.fits && (demand.productive_m2 || demand.factory_m2 || demand.energy_m2) &&
					std::all_of(failed.begin(), failed.end(), [&](int i) { return plan.cells[i].district < 0; }) && budget()) {
				// Isolate service failures even if the final blended surface,
				// rather than an individual facility gate, was the failing check.
				auto housing = plan;
				strip_services(housing, demand);
				auto check = grow_streets(m, housing, site.seed, settings, repairs);
				result.decisions.push_back({ "isolate_services", request.homes, check.layout.homes, int(housing.districts.size()),
						m.width, unmet(housing), check.complete, check.failed });
				if (check.complete) {
					roads = std::move(check);
					plan = std::move(housing);
				}
			}
			if (roads.complete) {
				result.accepted = true;
				result.request = request;
				result.map = m;
				result.plan = std::move(plan);
				result.streets = std::move(roads);
				result.shift = (origin - m.origin).length() * radius;
				services(at, std::move(repairs));
				return true;
			}
			if (!plan.fits || failed.empty()) {
				break;
			}
		}
		return false;
	};
	TerrainStamp at = site;
	auto map = survey(at, false);
	result.request = original;
	result.map = map;
	const auto trial = [&](const char *stage, const SettlementRequest &request, const Map &m, std::vector<int> &failed) {
		if (!budget()) {
			return false;
		}
		return attempt(stage, at, m, request, allocate_neighbourhoods(m, request, demand), failed);
	};
	std::vector<int> failed;
	if (trial("initial", original, map, failed)) {
		return result;
	}
	// Do not send residential frontage back to a known failed lot. The
	// alternate counts let the allocator merge or split its connected rows.
	const auto &range = Weights::ranges[original.category];
	if (map.anchor >= 0 && map.patches[map.anchor].plots) {
		Map local = map;
		for (int i : failed) {
			if (i != local.anchor) {
				local.patches[i].plots = local.patches[i].frontage = 0;
			}
		}
		for (bool split : { false, true }) {
			auto adjusted = original;
			adjusted.clusters = split ? range.max_clusters : range.min_clusters;
			adjusted.span_m = split ? range.max_span : range.min_span;
			const char *action = adjusted.clusters == original.clusters ? "redistribute" : split ? "split" : "merge";
			if (trial(action, adjusted, local, failed)) {
				return result;
			}
		}
		map = survey(at, true);
		if (trial("expand", original, map, failed)) {
			return result;
		}
		for (int homes : { (original.homes + range.min_homes) / 2, range.min_homes }) {
			if (homes >= original.homes) {
				continue;
			}
			auto trimmed = original;
			trimmed.homes = homes;
			if (trial("trim", trimmed, map, failed)) {
				return result;
			}
			if (homes == range.min_homes) {
				break;
			}
		}
	}
	ResidentialCluster frame;
	frame.centre = origin;
	for (int k = 0; k < moves && budget(); ++k) {
		const double angle = 2.39996323 * k;
		const double displacement = 64.0 + 32.0 * k;
		at.direction = frame.direction({ displacement * std::cos(angle), displacement * std::sin(angle) }, radius);
		auto nearby = survey(at, false);
		if (trial("nearby_anchor", original, nearby, failed)) {
			return result;
		}
	}
	at = site;
	if (!original.fixed && settings.allow_downgrade) {
		for (int c = int(original.category) - 1; c >= 0 && budget(); --c) {
			if (site.settlement_rule >= 0 && size_t(site.settlement_rule) < scatters.size() &&
					scatters[site.settlement_rule].settlement_weights.weights[c] <= 0) {
				continue;
			}
			const auto &r = Weights::ranges[c];
			auto lower = original;
			lower.category = Weights::Category(c);
			lower.homes = r.max_homes;
			lower.clusters = r.max_clusters;
			lower.span_m = r.max_span;
			if (trial("downgrade", lower, map, failed)) {
				return result;
			}
		}
	}
	result.plan.missing_homes = original.homes;
	result.plan.missing_factory_m2 = demand.factory_m2;
	result.plan.missing_farm_m2 = demand.productive_m2;
	result.plan.missing_power_m2 = demand.energy_m2;
	return result;
}
} // namespace ign
