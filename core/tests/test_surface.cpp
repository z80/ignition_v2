#include "doctest.h"

#include <set>

#include "ign/noise.hpp"
#include "ign/surface.hpp"

using namespace ign;

namespace {

Terrain hills() {
	Terrain t;
	TerrainLayer layer;
	layer.height = 400.0;
	layer.wavelength = 5000.0;
	t.layers.push_back(layer);
	t.finish();
	return t;
}

// All things of a rule around a place.
std::vector<SurfaceObject> around(const Terrain &t, const SurfaceRule &rule, const Vec3 &direction, double reach) {
	std::vector<SurfaceObject> all;
	for (const NearCell &near : cells_near(t, rule, direction * t.radius, 0.0, reach)) {
		const auto cell = fill_cell(t, rule, near.cell);
		all.insert(all.end(), cell.begin(), cell.end());
	}
	return all;
}

} // namespace

TEST_CASE("things stand on the ground, evenly and with the wanted density") {
	const Terrain t = hills();
	SurfaceRule rule;
	rule.density = 0.03;
	rule.steepest = 2.0;
	for (const Vec3 &way : { Vec3(0, 1, 0), Vec3(1, 1, 1), Vec3(0.3, -0.8, 0.5) }) {
		const Vec3 d = way.normalized();
		int inside = 0;
		std::set<std::array<long long, 3>> places;
		for (const SurfaceObject &o : around(t, rule, d, 400.0)) {
			const Vec3 up = o.place.normalized();
			CHECK(std::abs(o.place.length() - t.radius - t.ground(up)) < 0.25);
			CHECK((o.turn * Vec3(0, 1, 0)).dot(up) > 0.9999);
			CHECK(places.insert({ std::llround(o.place.x * 1000), std::llround(o.place.y * 1000), std::llround(o.place.z * 1000) }).second);
			inside += (up - d).length() * t.radius < 300.0;
		}
		CHECK(inside == doctest::Approx(0.03 * pi * 300.0 * 300.0).epsilon(0.05));
	}
}

TEST_CASE("the same cell always has the same things") {
	const Terrain t = hills();
	SurfaceRule rule;
	rule.any_side_up = true;
	const SurfaceCell cell = cell_at(t, rule, Vec3(1, 2, 3));
	const auto first = fill_cell(t, rule, cell), second = fill_cell(t, rule, cell);
	REQUIRE(first.size() == second.size());
	REQUIRE(first.size() > 3);
	std::set<uint32_t> numbers;
	for (size_t i = 0; i < first.size(); ++i) {
		CHECK((first[i].place - second[i].place).length() == 0.0);
		CHECK(first[i].scale == second[i].scale);
		CHECK(numbers.insert(first[i].number).second);
	}
	SurfaceRule other = rule;
	other.seed = 2;
	const auto different = fill_cell(t, other, cell);
	CHECK((different.empty() || (different[0].place - first[0].place).length() > 0.01));
}

TEST_CASE("rules keep to heights, slopes and patches") {
	const Terrain t = hills();
	SurfaceRule rule;
	rule.density = 0.05;
	rule.lowest = 20.0;
	rule.height_fade = 5.0;
	rule.steepest = 0.12;
	rule.coverage = 0.4;
	rule.patch_size = 300.0;
	const auto all = around(t, rule, Vec3(1, 1, 1).normalized(), 3000.0);
	REQUIRE(all.size() > 100);
	for (const SurfaceObject &o : all) {
		CHECK(o.place.length() - t.radius > 14.0);
		CHECK(patch_at(rule, o.place.normalized() * t.radius) > 0.0);
	}
	// Part of the planet inside the patches.
	Random random(3);
	double share = 0.0;
	for (int i = 0; i < 20000; ++i) {
		share += patch_at(rule, Vec3(random.next() - 0.5, random.next() - 0.5, random.next() - 0.5).normalized() * t.radius) / 20000;
	}
	CHECK(share == doctest::Approx(0.4).epsilon(0.2));
}

TEST_CASE("cells near a place reach far enough, and not from high above") {
	const Terrain t = hills();
	SurfaceRule rule;
	const Vec3 here = Vec3(0.2, 0.7, 0.4).normalized();
	const auto near = cells_near(t, rule, here * t.radius, 0.0, 200.0);
	std::set<SurfaceCell> cells;
	for (const NearCell &n : near) {
		cells.insert(n.cell);
	}
	CHECK(near.front().distance == 0.0);
	for (double angle = 0.0; angle < tau; angle += 0.1) {
		const Vec3 side = here.any_perpendicular(), other = here.cross(side);
		const Vec3 p = here * t.radius + (side * std::cos(angle) + other * std::sin(angle)) * 199.0;
		CHECK(cells.count(cell_at(t, rule, p)) == 1);
	}
	CHECK(cells_near(t, rule, here * t.radius, 201.0, 200.0).empty());
	CHECK(cells_near(t, rule, here * t.radius, 150.0, 200.0).size() < near.size());
}
