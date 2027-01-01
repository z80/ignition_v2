#include "ign/village.hpp"

#include <algorithm>
#include <cmath>

#include "ign/noise.hpp"

namespace ign {

std::optional<SettlementWeights::Values> SettlementWeights::probabilities() const {
	double largest = 0.0;
	for (double weight : weights) {
		if (!std::isfinite(weight) || weight < 0.0) {
			return std::nullopt;
		}
		largest = std::max(largest, weight);
	}
	if (largest == 0.0) {
		return std::nullopt;
	}
	// Rescale before summing so even very large finite weights cannot overflow the total.
	Values result = weights;
	double total = 0.0;
	for (double &value : result) {
		value /= largest;
		total += value;
	}
	for (double &value : result) {
		value /= total;
	}
	return result;
}

static SettlementRequest settlement_details(Random &random, SettlementWeights::Category category);

SettlementRequest request_settlement(uint32_t site_seed, const SettlementWeights::Values &probabilities) {
	// A dedicated stream: never advance placement, works, house layout or population draws.
	Random random(hash3(1, 0, 0x533143, site_seed));
	const double draw = random.next();
	double cumulative = 0.0;
	int selected = 0;
	for (int i = 0; i < SettlementWeights::Count; ++i) {
		if (probabilities[i] > 0.0) {
			selected = i; // Last enabled class absorbs any rounding gap at 1.
			cumulative += probabilities[i];
			if (draw < cumulative) {
				break;
			}
		}
	}
	return settlement_details(random, static_cast<SettlementWeights::Category>(selected));
}

SettlementRequest fixed_settlement(uint32_t site_seed, SettlementWeights::Category category) {
	Random random(hash3(1, 0, 0x533144, site_seed));
	SettlementRequest request = settlement_details(random, category);
	request.fixed = true;
	return request;
}

static SettlementRequest settlement_details(Random &random, SettlementWeights::Category category) {
	struct Range {
		int min_homes, max_homes, min_clusters, max_clusters, min_span, max_span;
	};
	static constexpr Range ranges[SettlementWeights::Count] = {
		{ 5, 10, 1, 1, 80, 140 }, // Hamlet
		{ 11, 24, 1, 1, 140, 220 }, // Small village
		{ 25, 44, 1, 2, 220, 350 }, // Standard village
		{ 45, 74, 2, 4, 350, 600 }, // Large village
		{ 75, 150, 4, 7, 600, 1000 }, // Small town
	};
	const auto between = [&](int low, int high) { return low + static_cast<int>(random.next() * (high - low + 1)); };
	const Range &r = ranges[category];
	return { category, between(r.min_homes, r.max_homes),
		between(r.min_clusters, r.max_clusters), between(r.min_span, r.max_span) };
}

namespace {

using Point = Village::Point;
using House = Village::House;
using Thing = Village::Thing;

double mix(double a, double b, double t) { return a + (b - a) * t; }

double distance_to(const std::vector<Point> &line, const Point &p) {
	double nearest = 1e30;
	for (size_t i = 0; i + 1 < line.size(); ++i) {
		const double x = line[i + 1].x - line[i].x, y = line[i + 1].y - line[i].y;
		const double px = p.x - line[i].x, py = p.y - line[i].y;
		const double t = std::clamp((px * x + py * y) / std::max(x * x + y * y, 1e-9), 0.0, 1.0);
		nearest = std::min(nearest, std::hypot(px - x * t, py - y * t));
	}
	return nearest;
}

// In the directions of something that is turned.
Point local(const Point &p, const Point &at, double turn) {
	const double x = p.x - at.x, y = p.y - at.y, c = std::cos(turn), s = std::sin(turn);
	return { x * c + y * s, y * c - x * s };
}
Point outside(const Point &p, const Point &at, double turn) {
	const double c = std::cos(turn), s = std::sin(turn);
	return { at.x + p.x * c - p.y * s, at.y + p.x * s + p.y * c };
}

// To the edge of a rectangle; below 0 inside.
double distance_to_box(const Point &p, double half_x, double half_y) {
	const double x = std::abs(p.x) - half_x, y = std::abs(p.y) - half_y;
	return std::hypot(std::max(x, 0.0), std::max(y, 0.0)) + std::min(std::max(x, y), 0.0);
}

struct Place {
	Point at;
	double turn;
};
Place walk(const std::vector<Point> &line, double way) {
	for (size_t i = 0; i + 1 < line.size(); ++i) {
		const double x = line[i + 1].x - line[i].x, y = line[i + 1].y - line[i].y, length = std::hypot(x, y);
		if (way <= length || i + 2 == line.size()) {
			const double t = way / std::max(length, 1e-9);
			return { { line[i].x + x * t, line[i].y + y * t }, std::atan2(y, x) };
		}
		way -= length;
	}
	return { line.front(), 0.0 };
}
double length_of(const std::vector<Point> &line) {
	double out = 0.0;
	for (size_t i = 0; i + 1 < line.size(); ++i) {
		out += std::hypot(line[i + 1].x - line[i].x, line[i + 1].y - line[i].y);
	}
	return out;
}

struct Size {
	double half_x, half_y;
};
// Half width and depth of each kind of house, as in tools/village/make_village.gd.
constexpr Size sizes[] = { { 4.2, 3.4 }, { 5.8, 3.4 }, { 4.0, 3.8 }, { 5.2, 4.6 }, { 6.2, 4.2 }, { 4.8, 3.8 }, { 3.4, 3.4 } };

} // namespace

Village::Point Village::House::entrance() const {
	// Match the door origins in the village mesh generator, where +Z faces the street.
	const double x = kind == Tall ? -1.2 : kind == Corner ? 1.1 : 0.0;
	const double depth = kind == Corner ? 2.2 : kind == Mill ? 3.12 : half_y;
	return outside({ x, -depth }, at, turn);
}

double Village::distance_to_way(const Point &p) const {
	double nearest = std::hypot(p.x, p.y) - square;
	for (const Way &way : ways) {
		nearest = std::min(nearest, distance_to(way.points, p) - way.half_width);
	}
	return nearest;
}

double Village::distance_to_house(const Point &p) const {
	double nearest = 1e30;
	for (const House &house : houses) {
		nearest = std::min(nearest, distance_to_box(local(p, house.at, house.turn), house.half_x, house.half_y));
	}
	return nearest;
}

double Village::inside_field(const Point &p, double &tone) const {
	double deepest = -1e30;
	for (const Field &field : fields) {
		const double inside = -distance_to_box(local(p, field.at, field.turn), field.half_x, field.half_y);
		if (inside > deepest) {
			deepest = inside;
			tone = field.tone;
		}
	}
	return deepest;
}

Village plan_village(double size, uint32_t seed) {
	Village out;
	Random random(hash3(77, 13, 5, seed));
	const auto between = [&](double a, double b) { return mix(a, b, random.next()); };
	out.size = size;
	out.built = 0.62 * size;
	const double built = out.built;

	// The main street winds a little and leaves the village at both ends, where tracks may begin.
	const double sway = between(-0.10, 0.10) * size, second = between(-0.05, 0.05) * size;
	Village::Way street;
	street.half_width = 1.9;
	for (int i = -12; i <= 12; ++i) {
		const double u = i / 12.0, fade = (1.0 - u * u) * (1.0 - u * u);
		street.points.push_back({ u * size, fade * (sway * std::sin(2.2 * u) + second * std::sin(5.0 * u)) });
	}
	out.ways.push_back(street);
	// Lanes to the sides.
	const int lanes = size > 205.0 ? 3 : 2;
	for (int k = 0; k < lanes; ++k) {
		const double side = k % 2 ? -1.0 : 1.0;
		const Place start = walk(street.points, 0.5 * length_of(street.points) + (k == 2 ? between(0.30, 0.38) : (k ? between(0.10, 0.18) : between(-0.24, -0.14))) * size);
		const double turn = start.turn + side * between(1.25, 1.75), bend = between(-0.45, 0.45), length = between(0.78, 0.95) * built;
		Village::Way lane;
		lane.half_width = 1.4;
		Point p = start.at;
		for (int i = 0; i <= 6; ++i) {
			lane.points.push_back(p);
			const double way = turn + bend * i / 6.0;
			p = { p.x + std::cos(way) * length / 6.0, p.y + std::sin(way) * length / 6.0 };
		}
		out.ways.push_back(lane);
	}

	// Houses along both sides, each where there is room. The door looks to the street.
	const size_t streets = out.ways.size();
	std::vector<Village::Way> paths;
	const auto fits = [&](const House &house, double to_street) {
		// First what is quick.
		if (std::hypot(house.at.x, house.at.y) + house.half_x > built || out.distance_to_house(house.at) < 3.2 + house.half_y) {
			return false;
		}
		if (out.distance_to_way(house.at) < to_street + house.half_y) {
			return false;
		}
		for (int i = -2; i <= 2; ++i) {
			for (int j = -2; j <= 2; ++j) {
				const Point p = outside({ 0.5 * i * house.half_x, 0.5 * j * house.half_y }, house.at, house.turn);
				if (out.distance_to_way(p) < to_street || out.distance_to_house(p) < 3.2) {
					return false;
				}
			}
		}
		// Also the other way round: nobody's corner inside of this one.
		return std::none_of(out.houses.begin(), out.houses.end(), [&](const House &other) {
			for (int i = -1; i <= 1; ++i) {
				for (int j = -1; j <= 1; ++j) {
					if (distance_to_box(local(outside({ i * other.half_x, j * other.half_y }, other.at, other.turn), house.at, house.turn), house.half_x, house.half_y) < 3.2) {
						return true;
					}
				}
			}
			return false;
		});
	};
	int barns = 0;
	for (size_t w = 0; w < streets; ++w) {
		const std::vector<Point> line = out.ways[w].points;
		const double longest = length_of(line);
		for (const double side : { 1.0, -1.0 }) {
			for (double way = w == 0 ? 0.30 * size : 11.0; way < longest - (w == 0 ? 0.30 * size : 0.0); way += 3.0) {
				House house;
				const Place at = walk(line, way);
				const bool at_square = std::hypot(at.at.x, at.at.y) < 30.0;
				const double pick = random.next();
				if (random.next() < 0.22) {
					way += between(4.0, 14.0); // An empty place.
					continue;
				}
				house.kind = at_square && pick < 0.45 ? House::Shop : pick < 0.36 ? House::Cottage : pick < 0.58 ? House::Long : pick < 0.78 ? House::Tall : pick < 0.93 ? House::Corner : House::Barn;
				if (house.kind == House::Barn && (at_square || barns > 1)) {
					house.kind = House::Cottage;
				}
				house.half_x = sizes[house.kind].half_x;
				house.half_y = sizes[house.kind].half_y;
				const double garden = house.kind == House::Shop ? between(1.6, 2.4) : between(3.0, 9.0);
				const double beside = side * (out.ways[w].half_width + garden + house.half_y);
				house.at = { at.at.x - std::sin(at.turn) * beside, at.at.y + std::cos(at.turn) * beside };
				house.turn = at.turn + (side > 0.0 ? 0.0 : pi) + between(-0.16, 0.16);
				house.seed = hash3(static_cast<int32_t>(w), static_cast<int32_t>(way), side > 0.0 ? 1 : 2, seed);
				if (!fits(house, 1.2)) {
					continue;
				}
				barns += house.kind == House::Barn;
				out.houses.push_back(house);
				// From the door to the street.
				Village::Way path;
				path.half_width = house.kind == House::Barn ? 1.3 : 0.55;
				path.points = { outside({ 0.0, -house.half_y + 0.2 }, house.at, house.turn), at.at };
				paths.push_back(path);
				way += 2.0 * house.half_x + between(6.0, 20.0);
			}
		}
	}

	// The mill stands alone at the edge, where it can be seen from far away.
	House mill;
	mill.kind = House::Mill;
	mill.half_x = sizes[House::Mill].half_x;
	mill.half_y = sizes[House::Mill].half_y;
	mill.seed = seed;
	const double begin = tau * random.next();
	for (int k = 0; k < 24; ++k) {
		const double angle = begin + tau * k / 24.0;
		mill.at = { 0.60 * size * std::cos(angle), 0.60 * size * std::sin(angle) };
		if (out.distance_to_way(mill.at) < 13.0 || out.distance_to_house(mill.at) < 12.0) {
			continue;
		}
		mill.turn = angle - 0.5 * pi; // It looks to the village.
		// A path to the nearest street.
		Point nearest;
		double least = 1e30;
		for (size_t w = 0; w < streets; ++w) {
			for (const Point &p : out.ways[w].points) {
				const double far = std::hypot(p.x - mill.at.x, p.y - mill.at.y);
				if (far < least && out.distance_to_house({ 0.5 * (p.x + mill.at.x), 0.5 * (p.y + mill.at.y) }) > 2.0) {
					least = far;
					nearest = p;
				}
			}
		}
		if (least < 1e29) {
			Village::Way path;
			path.half_width = 0.9;
			const double x = mill.at.x - nearest.x, y = mill.at.y - nearest.y, bow = between(-0.14, 0.14);
			for (int i = 0; i <= 8; ++i) {
				const double t = i / 8.0, side = bow * 4.0 * t * (1.0 - t);
				path.points.push_back({ nearest.x + x * t - y * side, nearest.y + y * t + x * side });
			}
			paths.push_back(path);
		}
		out.houses.push_back(mill);
		break;
	}
	out.ways.insert(out.ways.end(), paths.begin(), paths.end());

	// Small things.
	const auto put = [&](int kind, const Point &at, double turn, double room) {
		if (out.distance_to_house(at) < room) {
			return false;
		}
		Thing thing;
		thing.kind = kind;
		thing.at = at;
		thing.turn = turn;
		thing.seed = hash3(static_cast<int32_t>(out.things.size()), kind, 3, seed);
		out.things.push_back(thing);
		return true;
	};
	put(Thing::Well, { 0.0, 0.0 }, 0.0, 1.0);
	const double first = tau * random.next();
	for (int k = 0; k < 3; ++k) {
		const double angle = first + tau * k / 3.0;
		put(Thing::Bench, { 5.6 * std::cos(angle), 5.6 * std::sin(angle) }, angle - 0.5 * pi, 0.8);
	}
	for (const double side : { -1.0, 1.0 }) {
		const Place at = walk(street.points, length_of(street.points) * 0.5 + side * 0.90 * size);
		put(Thing::Sign, { at.at.x - std::sin(at.turn) * 3.6 * side, at.at.y + std::cos(at.turn) * 3.6 * side }, at.turn + (side > 0.0 ? 0.5 * pi : -0.5 * pi), 1.0);
	}
	for (size_t w = 0; w < streets; ++w) {
		const double longest = length_of(out.ways[w].points);
		const double skip = w == 0 ? 0.36 * size : 16.0;
		double side = 1.0;
		for (double way = skip; way < longest - (w == 0 ? skip : 0.0); way += 27.0) {
			const Place at = walk(out.ways[w].points, way);
			const double beside = side * (out.ways[w].half_width + 0.6);
			const Point p = { at.at.x - std::sin(at.turn) * beside, at.at.y + std::cos(at.turn) * beside };
			if (out.distance_to_way(p) > 0.3) {
				put(Thing::Lamp, p, at.turn + (side > 0.0 ? 0.0 : pi), 0.5);
			}
			side = -side;
		}
	}
	const size_t houses = out.houses.size();
	for (size_t h = 0; h < houses; ++h) {
		const House house = out.houses[h];
		if (house.kind == House::Mill) {
			continue;
		}
		if (house.kind == House::Barn) {
			put(Thing::Cart, outside({ house.half_x + 2.2, -1.0 }, house.at, house.turn), house.turn + 0.3, 0.9);
			continue;
		}
		// Fences in front, left and right of the path, two metres each.
		if (house.kind != House::Shop && random.next() < 0.75) {
			for (int k = 0; k < 4; ++k) {
				const Point p = outside({ (k < 2 ? -1.0 : 1.0) * (2.1 + 2.0 * (k % 2)), -house.half_y - 2.2 }, house.at, house.turn);
				if (out.distance_to_way(p) > 0.5) {
					put(Thing::Fence, p, house.turn, 0.6);
				}
			}
		}
		for (const double side : { -1.0, 1.0 }) {
			if (random.next() < 0.6) {
				const Point p = outside({ side * between(1.6, house.half_x - 0.4), -house.half_y - 0.65 }, house.at, house.turn);
				if (out.distance_to_way(p) > 0.6) {
					put(Thing::Bush, p, tau * random.next(), 0.3);
				}
			}
			if (random.next() < 0.5) {
				const Point p = outside({ side * between(0.0, house.half_x + 1.0), house.half_y + between(4.0, 7.5) }, house.at, house.turn);
				if (out.distance_to_way(p) > 2.5) {
					put(Thing::Tree, p, tau * random.next(), 3.0);
				}
			}
		}
	}

	// Fields around it.
	const double from = tau * random.next();
	const int count = 9;
	for (int k = 0; k < count; ++k) {
		Village::Field field;
		const double angle = from + tau * (k + between(-0.12, 0.12)) / count;
		field.half_x = between(0.17, 0.25) * size;
		field.half_y = between(0.085, 0.115) * size;
		field.at = { 0.845 * size * std::cos(angle), 0.845 * size * std::sin(angle) };
		field.turn = angle + 0.5 * pi + between(-0.12, 0.12);
		const double pick = random.next();
		field.tone = pick < 0.45 ? 0.0 : pick < 0.72 ? 0.5 : 1.0;
		bool is_free = true;
		for (int i = -4; i <= 4 && is_free; ++i) {
			for (int j = -2; j <= 2 && is_free; ++j) {
				const Point p = outside({ 0.25 * i * field.half_x, 0.5 * j * field.half_y }, field.at, field.turn);
				is_free = out.distance_to_way(p) > 2.0 && out.distance_to_house(p) > 6.0;
			}
		}
		double tone;
		for (int i = -1; i <= 1 && is_free; ++i) {
			for (int j = -1; j <= 1 && is_free; ++j) {
				is_free = out.inside_field(outside({ i * field.half_x, j * field.half_y }, field.at, field.turn), tone) < -3.0;
			}
		}
		if (!is_free) {
			continue;
		}
		out.fields.push_back(field);
		if (field.tone == 0.0) {
			for (int i = 0; i < 5; ++i) {
				const Point p = outside({ between(-0.8, 0.8) * field.half_x, between(-0.75, 0.75) * field.half_y }, field.at, field.turn);
				put(Thing::Bale, p, tau * random.next(), 2.0);
			}
		}
	}
	return out;
}

std::optional<Village> plan_neighbourhood(int homes, double residential_radius, bool central, uint32_t seed) {
	if (homes < 1 || homes > 150 || !std::isfinite(residential_radius) || residential_radius < 20.0) {
		return std::nullopt;
	}
	Village plan;
	plan.size = plan.built = residential_radius;
	plan.square = central ? 7.5 : 0.0;
	Random random(hash3(2, 2, 17, seed));
	const auto put = [&](int kind, Point at, double angle) {
		plan.things.push_back({ at, angle, kind, hash3(static_cast<int>(plan.things.size()), kind, 41, seed) });
	};
	if (central) {
		put(Thing::Well, {}, 0.0);
		put(Thing::Bench, { 4.8, 4.8 }, pi * 0.25);
		put(Thing::Bench, { -4.8, -4.8 }, -pi * 0.75);
	}
	// Two rows per contour lane. Leave a central cross street and space between back gardens.
	constexpr double pitch = 15.0, separation = 36.0;
	const int wanted = homes + (central ? 1 : 0);
	std::vector<Village::Way> doors;
	std::vector<Point> junctions;
	for (int row = 0; static_cast<int>(doors.size()) < wanted; ++row) {
		const double y = ((row + 1) / 2) * separation * (row % 2 ? 1 : -1);
		if (std::abs(y) + 2.0 >= residential_radius) {
			return std::nullopt;
		}
		Village::Way lane;
		lane.half_width = row == 0 ? 1.9 : 1.4;
		const double reach = std::sqrt(residential_radius * residential_radius - y * y);
		lane.points = { { -reach, y }, { reach, y } };
		if (central && row == 0) {
			lane.points.insert(lane.points.end(), { { -6, 0 }, { 0, 5 }, { 6, 0 } });
		} else {
			lane.points.push_back({ 0, y });
		}
		const size_t before = doors.size();
		for (double distance = 15.0; distance < reach && static_cast<int>(doors.size()) < wanted; distance += pitch) {
			const int phase = static_cast<int>(4 * random.next());
			for (int k = 0; k < 4 && static_cast<int>(doors.size()) < wanted; ++k) {
				const int slot = (k + phase) % 4;
				const double x = (slot & 1 ? -1.0 : 1.0) * distance;
				const double side = (slot == 0 || slot == 3) ? 1.0 : -1.0;
				House h;
				h.kind = central && doors.empty() ? House::Shop : static_cast<int>(4 * random.next());
				h.half_x = sizes[h.kind].half_x;
				h.half_y = sizes[h.kind].half_y;
				const double setback = mix(5.2, 6.8, random.next());
				h.at = { x, y + side * (setback + h.half_y) };
				h.turn = side > 0.0 ? 0.0 : pi;
				if (std::hypot(distance + h.half_x, std::abs(h.at.y) + h.half_y) > residential_radius) {
					continue;
				}
				h.seed = hash3(row, static_cast<int>(distance), slot, seed);
				plan.houses.push_back(h);
				const Point door = h.entrance();
				doors.push_back({ { door, { door.x, y } }, 0.6 });
				lane.points.push_back({ door.x, y });
				put(Thing::Bush, { x + 3.0, y + side * 3.0 }, h.turn);
				if (side > 0.0) {
					put(Thing::Lamp, { x - 2.7, y + 2.8 }, 0.0);
				}
			}
		}
		if (before == doors.size()) {
			return std::nullopt;
		}
		// Every junction, including the foot of a door path, is an explicit shared vertex.
		std::sort(lane.points.begin(), lane.points.end(), [](Point a, Point b) { return a.x < b.x; });
		lane.points.erase(std::unique(lane.points.begin(), lane.points.end(), [](Point a, Point b) { return a.x == b.x; }), lane.points.end());
		plan.ways.push_back(std::move(lane));
		if (central && row == 0) {
			plan.ways.push_back({ { { -6, 0 }, { 0, -5 }, { 6, 0 } }, 1.4 });
		} else {
			junctions.push_back({ 0, y });
		}
	}
	for (double side : { -1.0, 1.0 }) {
		Village::Way link;
		link.points.push_back({ 0, central ? side * 5.0 : 0.0 });
		for (const Point &point : junctions) {
			if (point.y * side > 0.0) {
				link.points.push_back(point);
			}
		}
		if (link.points.size() > 1) {
			plan.ways.push_back(std::move(link));
		}
	}
	plan.ways.insert(plan.ways.end(), doors.begin(), doors.end());
	return plan;
}

double Works::size_of(int kind) {
	constexpr double sizes_of_works[] = { 120.0, 190.0, 210.0, 450.0 };
	return sizes_of_works[std::clamp(kind, 0, 3)];
}

bool Works::is_free(const Point &p, bool is_small) const {
	const double r = std::hypot(p.x, p.y);
	if (kind == Wind) {
		return std::any_of(masts.begin(), masts.end(), [&](const Point &mast) { return std::hypot(p.x - mast.x, p.y - mast.y) < (is_small ? 4.0 : 26.0); });
	}
	if (r < (is_small ? 0.0 : 0.95) * size || (kind == Solar && r < 0.84 * size)) {
		return true; // Between the mirrors the ground is bare.
	}
	return std::any_of(slabs.begin(), slabs.end(), [&](const Area &slab) { return distance_to_box({ p.x - slab.at.x, p.y - slab.at.y }, slab.half_x, slab.half_y) < 0.4; });
}

Works plan_works(int kind, double size, uint32_t seed) {
	Works out;
	out.kind = kind;
	out.size = size;
	Random random(hash3(31, 7, kind, seed));
	switch (kind) {
		case Works::Factory:
			out.slabs = { { { -8.0, 0.0 }, 66.0, 44.0 }, { { 88.0, 0.0 }, 30.0, 3.6 } };
			break;
		case Works::Solar:
			out.slabs = { { { 0.0, 0.0 }, 27.0, 21.0 }, { { 107.0, 0.0 }, 80.0, 3.2 } };
			break;
		case Works::Nuclear:
			out.slabs = { { { 4.0, -22.0 }, 92.0, 46.0 }, { { 151.0, 0.0 }, 55.0, 3.6 } };
			break;
		default: {
			// In a row across the wind, not quite straight.
			const int count = 5;
			for (int k = 0; k < count; ++k) {
				const double across = mix(-0.86, 0.86, k / (count - 1.0)) + 0.05 * (random.next() - 0.5);
				out.masts.push_back({ 0.30 * size * (random.next() - 0.5), across * size });
			}
		}
	}
	return out;
}

} // namespace ign
