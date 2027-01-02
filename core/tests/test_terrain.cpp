#include "doctest.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <limits>
#include <map>
#include <set>
#include <thread>

#include "ign/noise.hpp"
#include "ign/propagator.hpp"
#include "ign/surface.hpp"
#include "ign/terrain_tree.hpp"

using namespace ign;

namespace {

Terrain example(double radius = 200000.0) {
	Terrain t;
	t.radius = radius;
	TerrainLayer land;
	land.height = 2500.0;
	land.wavelength = 150000.0;
	land.finest = 4.0;
	t.layers.push_back(land);
	TerrainLayer mountains;
	mountains.shape = TerrainLayer::Shape::Ridges;
	mountains.height = 3500.0;
	mountains.wavelength = 25000.0;
	mountains.finest = 4.0;
	mountains.coverage = 0.4;
	mountains.lowest = 200.0;
	mountains.seed = 7;
	t.layers.push_back(mountains);
	TerrainScatter craters;
	craters.smallest = 10.0;
	craters.largest = 5000.0;
	t.scatters.push_back(craters);
	return t;
}

const bool print_times = false; // For measurements.

double seconds() {
	return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

} // namespace

TEST_CASE("noise is smooth, bounded and the same every time") {
	Random random(5);
	double lowest = 1.0, highest = -1.0, sum = 0.0;
	for (int i = 0; i < 20000; ++i) {
		const Vec3 p((random.next() - 0.5) * 1e6, (random.next() - 0.5) * 1e6, (random.next() - 0.5) * 1e6);
		const double n = noise(p, 3);
		lowest = std::min(lowest, n);
		highest = std::max(highest, n);
		sum += n;
		CHECK(std::abs(noise(p + Vec3(1e-4, 0, 0), 3) - n) < 1e-3);
	}
	CHECK(lowest > -1.05);
	CHECK(highest < 1.05);
	CHECK(highest > 0.7);
	CHECK(std::abs(sum / 20000) < 0.02);
	for (int i = 0; i < 1000; ++i) {
		Vec3 p[4];
		uint32_t seed[4];
		float four[4];
		for (int k = 0; k < 4; ++k) {
			p[k] = Vec3((random.next() - 0.5) * 1e7, (random.next() - 0.5) * 100.0, (random.next() - 0.5) * 1e4);
			seed[k] = static_cast<uint32_t>(random.next() * 1e9);
		}
		noise4(p, seed, four);
		for (int k = 0; k < 4; ++k) {
			CHECK(std::abs(four[k] - noise(p[k], seed[k])) < 1e-6);
		}
	}
	CHECK(noise(Vec3(3, 4, 5), 1) == 0.0);
	// These values must never change, otherwise saved places would lie under new mountains.
	CHECK(hash3(1, 2, 3, 4) == 1329170749u);
	CHECK(noise(Vec3(0.3, 10.7, -5.2), 42) == doctest::Approx(0.247328));
}

TEST_CASE("the ground lies between the limits and value() agrees with ground()") {
	Terrain t = example();
	t.finish();
	Random random(1);
	for (int i = 0; i < 300; ++i) {
		const Vec3 d = Vec3(random.next() - 0.5, random.next() - 0.5, random.next() - 0.5).normalized();
		const double h = t.ground(d);
		CHECK(h > t.lowest());
		CHECK(h < t.highest());
		CHECK(std::abs(t.value(d * (t.radius + h))) < 1e-6);
		CHECK(t.value(d * (t.radius + h + 5.0)) > 0.0);
	}
}

TEST_CASE("an optional moon shape underlies layers, craters, rocks and each mesh level") {
	Terrain round = example();
	round.finish();
	Terrain disabled = round;
	disabled.shape.distortion = 100.0;
	disabled.shape.faces.push_back({ { 1, 0, 0 }, 1500.0, 100.0 });
	disabled.finish();
	Terrain moon;
	moon.radius = 4500.0;
	moon.shape.axes = { 5600, 3750, 4500 };
	moon.shape.faces.push_back({ { 1, 0, 0 }, 4800.0, 150.0 });
	moon.finish();
	CHECK(moon.ground({ 1, 0, 0 }) == doctest::Approx(300));
	CHECK(moon.ground({ -1, 0, 0 }) == doctest::Approx(1100));
	CHECK(moon.ground({ 0, 1, 0 }) == doctest::Approx(-750));
	moon.shape.longitude = pi / 2;
	CHECK(moon.ground({ 0, 0, -1 }) == doctest::Approx(1100));
	moon.shape.distortion = 500;
	moon.shape.seed = 137;
	TerrainStamp crater;
	crater.kind = TerrainStamp::Kind::Crater;
	crater.direction = { 0, 1, 0 };
	crater.size = 1200;
	crater.height = 450;
	moon.stamps.push_back(crater);
	moon.finish();
	const auto coarse = moon.collect({}, moon.radius, 50.0);
	CHECK(moon.ground(crater.direction) == doctest::Approx(moon.layers_height(crater.direction, 0.0) - 450));
	Random rng(31);
	for (int k = 0; k < 400; ++k) {
		const Vec3 d = Vec3(rng.next() - 0.5, rng.next() - 0.5, rng.next() - 0.5).normalized();
		CHECK(disabled.ground(d) == round.ground(d));
		const double h = moon.ground(d);
		CHECK(h >= moon.lowest());
		CHECK(h <= moon.highest());
		const Vec3 p = d * (moon.radius + h);
		CHECK(std::abs(moon.value(coarse, p)) < 1e-6);
		CHECK(std::abs(moon.ray(p + d * 500.0, -d, 1000.0) - 500.0) < 0.001);
	}
	SurfaceRule rock;
	rock.steepest = 1.2;
	int found = 0;
	for (const Vec3 &up : { Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, -1) }) {
		const Vec3 p = up * (moon.radius + moon.ground(up));
		for (double edge : { 16.0, 64.0, 256.0 }) {
			const auto mesh = build_terrain_mesh(moon, p, edge);
			REQUIRE(mesh.surface_indices > 0);
			for (size_t i = 0; i < mesh.surface_points; ++i) {
				const float *v = mesh.positions.data() + 3 * i;
				CHECK(std::abs(moon.value(p + Vec3(v[0], v[1], v[2]))) < 0.1 * edge / TerrainMesh::cells);
			}
		}
		for (const auto &object : fill_cell(moon, rock, cell_at(moon, rock, p))) {
			CHECK(std::abs(moon.value(object.place)) < 1e-6);
			++found;
		}
	}
	CHECK(found > 0);
}

TEST_CASE("coasting contacts the rotating surface, not the nominal sphere") {
	auto terrain = std::make_shared<Terrain>();
	terrain->radius = 2500;
	terrain->shape.axes = { 3150, 2100, 2600 };
	terrain->finish();
	Body body;
	body.id = "irregular";
	body.radius = terrain->radius;
	body.mu = 0.14 * body.radius * body.radius;
	body.rotation_period = 19000.0;
	body.surface = terrain;
	System system;
	REQUIRE(system.add(body) == 0);
	for (const Vec3 &axis : { Vec3(1, 0, 0), Vec3(0, 1, 0) }) {
		int hit = -1;
		const Flight start{ 0, 0, { axis * 3500.0, axis * -20.0 } };
		const Flight end = fly(system, start, 100, {}, {}, &hit);
		CHECK(hit == 0);
		CHECK(std::abs(terrain->value(system.orientation(0, end.time).conjugate() * end.motion.r)) < 0.001);
	}
}

TEST_CASE("a level layer deepens the sea without a step at the coast") {
	Terrain t = example();
	const Terrain before = t;
	TerrainLayer basin;
	basin.shape = TerrainLayer::Shape::Level;
	basin.height = -2000.0;
	basin.highest = -400.0;
	basin.fade = 380.0;
	t.layers.insert(t.layers.begin() + 1, basin);
	t.finish();
	Random random(3);
	for (int i = 0; i < 300; ++i) {
		const Vec3 d = Vec3(random.next() - 0.5, random.next() - 0.5, random.next() - 0.5).normalized();
		const double old = before.layers_height(d, 0.0), now = t.layers_height(d, 0.0);
		CHECK((old < -20.0 || now == old));
		CHECK((old > -400.0 || now == doctest::Approx(old - 2000.0)));
	}
}

TEST_CASE("objects act only where they are, without a step at their border") {
	for (const auto kind : { TerrainStamp::Kind::Hill, TerrainStamp::Kind::Mesa, TerrainStamp::Kind::Crater, TerrainStamp::Kind::Flat, TerrainStamp::Kind::Canyon, TerrainStamp::Kind::Volcano }) {
		Terrain t;
		t.finish();
		Terrain with = t;
		TerrainStamp s;
		s.kind = kind;
		s.direction = Vec3(0.3, 0.8, 0.5).normalized();
		s.size = 300.0;
		s.height = 60.0;
		s.raise = kind == TerrainStamp::Kind::Flat ? 60.0 : 0.0;
		with.stamps.push_back(s);
		with.finish();
		const Vec3 across = s.direction.any_perpendicular();
		double before = with.ground(s.direction), largest = 0.0, highest = 0.0;
		for (double x = 0.0; x < 900.0; x += 1.0) {
			const double h = with.ground((s.direction * t.radius + across * x).normalized());
			largest = std::max(largest, std::abs(h - before));
			highest = std::max(highest, std::abs(h));
			before = h;
		}
		CHECK(highest > 40.0);
		CHECK(largest < (kind == TerrainStamp::Kind::Canyon ? 12.0 : 3.0)); // Its walls are nearly vertical.
		CHECK(before == 0.0);
	}
}

TEST_CASE("a volcano has a crater, and lava only on itself") {
	Terrain t;
	TerrainStamp s;
	s.kind = TerrainStamp::Kind::Volcano;
	s.direction = Vec3(0.3, 0.8, 0.5).normalized();
	s.size = 3000.0;
	s.height = 650.0;
	t.stamps.push_back(s);
	t.finish();
	const Vec3 across = s.direction.any_perpendicular();
	const auto at = [&](double x) { return (s.direction * t.radius + across * x).normalized(); };
	const double floor = t.ground(s.direction), rim = t.ground(at(400.0));
	CHECK(rim > 550.0);
	CHECK(rim < 720.0);
	CHECK(floor < rim - 120.0);
	double steepest = 0.0;
	for (double x = 450.0; x < 3000.0; x += 50.0) {
		steepest = std::max(steepest, (t.ground(at(x)) - t.ground(at(x + 50.0))) / 50.0);
	}
	CHECK(steepest < 1.0); // One can climb it.
	const auto lava = [&](double x) { return t.lava(t.collect(at(x) * t.radius, 10.0, 0.0), at(x)); };
	CHECK(lava(0.0) > 0.9);
	CHECK(lava(3100.0) == 0.0);
}

TEST_CASE("regional masks blend relief and protect sites from generated impacts") {
	Terrain t;
	t.radius = 10000.0;
	TerrainLayer layer;
	layer.shape = TerrainLayer::Shape::Level;
	layer.height = 600.0;
	const Vec3 north(0, 1, 0), south(0, -1, 0);
	CHECK(layer.mask.weight(south) == 1.0); // Unset: unchanged worldwide.
	layer.mask.inner_cos = 0.5;
	layer.mask.outer_cos = -0.5;
	layer.mask.outside = 0.0;
	t.layers.push_back(layer);
	CHECK(t.layers_height(north, 0.0) == 600.0);
	CHECK(t.layers_height(south, 0.0) == 0.0);
	CHECK(t.layers_height(Vec3(1, 0, 0), 0.0) == 300.0);
	TerrainScatter impacts;
	impacts.smallest = impacts.largest = 500.0;
	impacts.share = 0.15;
	impacts.mask = layer.mask;
	t.scatters.push_back(impacts);
	t.finish();
	const auto before = t.collect(north * t.radius, 2000.0, 0.0);
	REQUIRE_FALSE(before.placed.empty());
	CHECK(t.collect(south * t.radius, 2000.0, 0.0).placed.empty());
	TerrainStamp site;
	site.direction = north;
	site.size = 2000.0;
	site.protected_site = true;
	t.stamps.push_back(site);
	t.finish();
	const auto after = t.collect(north * t.radius, 5000.0, 0.0);
	REQUIRE(after.placed.size() > 1);
	for (const auto &p : after.placed) {
		if (p.stamp.kind == TerrainStamp::Kind::Crater) {
			CHECK((north - p.stamp.direction).length() * t.radius >= site.size + 2.0 * p.stamp.size);
		}
	}
}

TEST_CASE("a shield volcano has a broad flank, basal cliff and sunken summit") {
	Terrain t;
	t.radius = 106404.0;
	TerrainStamp s;
	s.kind = TerrainStamp::Kind::ShieldVolcano;
	s.direction = Vec3(1, 0, 0);
	s.size = 20000.0;
	s.roughness = 0.0;
	const auto at = [&](double u) {
		const double a = 2.0 * std::asin(0.5 * u * s.size / t.radius);
		return Vec3(std::cos(a), 0, -std::sin(a));
	};
	for (double height : { 1350.0, 4200.0 }) {
		s.height = height;
		t.stamps = { s };
		t.finish();
		const auto h = [&](double u) { return t.ground(at(u)) / height; };
		CHECK(h(0.18) > 0.93);
		CHECK(h(0.0) < h(0.18) - 0.12);
		CHECK(h(0.50) > 0.55);
		CHECK(h(0.86) - h(0.91) > 0.15);
		CHECK(std::abs(h(0.9999)) < 0.00001);
		CHECK(h(1.01) == 0.0);
		CHECK(t.has_cliffs(at(0.88) * t.radius, 10.0));
		const auto region = t.collect(s.direction * t.radius, s.size, 0.0);
		CHECK(t.lava(region, at(1.01)) == 0.0);
		CHECK(t.lava(region, at(0.0)) > 0.6);
	}
}

TEST_CASE("canyons and volcanoes are placed by a rule, where they may stand") {
	Terrain t = example();
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Flat;
	site.size = 400.0;
	site.keeps_free = true;
	site.direction = Vec3(0.2, 0.1, 0.9).normalized();
	t.stamps.push_back(site);
	TerrainScatter s;
	s.kind = TerrainStamp::Kind::Volcano;
	s.smallest = 1500.0;
	s.largest = 3000.0;
	s.share = 0.004;
	s.height = 0.22;
	s.lowest = 50.0;
	s.highest = 1500.0;
	t.scatters.push_back(s);
	s.kind = TerrainStamp::Kind::Canyon;
	s.height = 0.12;
	s.seed = 5;
	t.scatters.push_back(s);
	const double before = seconds();
	t.finish();
	if (print_times) {
		std::printf("finish with %zu placed: %.0f ms\n", t.listed().size(), 1000.0 * (seconds() - before));
	}
	const auto placed = t.listed();
	CHECK(placed.size() > 100);
	int volcanoes = 0;
	for (size_t i = 0; i < placed.size(); ++i) {
		volcanoes += placed[i].kind == TerrainStamp::Kind::Volcano;
		const double ground = t.layers_height(placed[i].direction, 0.0);
		CHECK(ground >= 50.0);
		CHECK(ground <= 1500.0);
		CHECK((placed[i].direction - site.direction).length() * t.radius > 400.0 + 2500.0);
		for (size_t j = 0; j < i; ++j) {
			CHECK((placed[i].direction - placed[j].direction).length() * t.radius > 0.89 * (placed[i].size + placed[j].size));
		}
	}
	CHECK(volcanoes > 20);
	CHECK(volcanoes < static_cast<int>(placed.size()));
	Terrain again = t;
	again.finish();
	REQUIRE(again.listed().size() == placed.size());
	CHECK(again.listed()[7].size == placed[7].size);
	// The ground follows them, and the rest of the planet is as before.
	Terrain bare = t;
	bare.scatters.resize(1);
	bare.finish();
	for (const TerrainStamp &p : placed) {
		if (p.kind == TerrainStamp::Kind::Volcano) {
			const Vec3 rim = (p.direction * t.radius + p.direction.any_perpendicular() * (0.14 * p.size)).normalized();
			CHECK(t.ground(rim) - bare.ground(rim) > 0.6 * p.height);
		}
	}
	CHECK(t.ground(site.direction) == doctest::Approx(bare.ground(site.direction)));
}

TEST_CASE("cave size, layout and passage dimensions are independent") {
	CaveSettings recipe;
	recipe.winding = 0.0;
	recipe.complexity = 0.0;
	recipe.chamber_count = 0;
	recipe.passage_width = 8.0;
	recipe.passage_height = 6.0;
	recipe.maximum_slope = 0.0;
	const auto tube = plan_cave(1500, 300, 0, 8, recipe);
	CHECK(tube.run > 1000.0);
	CHECK(tube.drop == 0.0);
	CHECK(tube.slabs.size() > 50);
	for (double x = 16; x < tube.run; x += 16) {
		const double y = tube.floor(x);
		CHECK(tube.distance({ x, y + 1, 3.9 }) < 0.0);
		CHECK(tube.distance({ x, y + 1, 4.5 }) > 0.0);
		CHECK(tube.distance({ x, y + 5.8, 0 }) < 0.0);
		CHECK(tube.distance({ x, y + 6.5, 0 }) > 0.0);
		CHECK(tube.intersects({ x, y, 0 }, 0.5));
		CHECK(tube.slabs[tube.slab(x)].size() < 10);
	}
	recipe.complexity = 1.0;
	recipe.branch_probability = 1.0;
	recipe.loop_probability = 1.0;
	recipe.chamber_count = 12;
	recipe.chamber_size = 22.0;
	recipe.winding = 0.75;
	const auto maze = plan_cave(1500, 300, 0, 8, recipe);
	const auto other = plan_cave(1500, 300, 0, 9, recipe);
	CHECK(maze.run == tube.run);
	CHECK(maze.passages.size() > 2 * tube.passages.size());
	CHECK(maze.passages[1].way.z != other.passages[1].way.z);
	int rooms = 0;
	for (const auto &p : maze.passages) {
		if (p.inverse_length_squared == 0.0) {
			++rooms;
			CHECK(p.radius == 11.0);
		}
	}
	CHECK(rooms == 12);
}

TEST_CASE("seeded walking caves have continuous floors and clearance") {
	for (double size : { 40.0, 110.0, 250.0 }) {
		for (uint32_t seed : { 1u, 427u, 81u, 311u }) {
			const Cave cave = plan_cave(size, 100.0, 1.0, seed);
			const Cave again = plan_cave(size, 100.0, 1.0, seed);
			CHECK(cave.drop <= 0.65 * cave.run * std::tan(12.0 * pi / 180.0));
			REQUIRE(cave.passages.size() == again.passages.size());
			int chambers = 0;
			for (const auto &passage : cave.passages) {
				chambers += passage.way.length_squared() == 0.0;
				for (int i = 0; i <= 20; ++i) {
					Vec3 p = passage.start + passage.way * (i / 20.0);
					p.y = cave.floor(p.x);
					CHECK(std::abs(cave.distance(p)) < 1e-6);
					CHECK(cave.distance(p - Vec3(0, 0.2, 0)) > 0.0);
					const Vec3 eye = p + Vec3(0, 1.6, 0);
					CHECK(cave.distance(eye) < -0.27);
					CHECK(cave.distance(eye) == again.distance(eye));
					CHECK(cave.intersects(eye, 0.0));
				}
			}
			CHECK(chambers == 3);
		}
	}
}

TEST_CASE("a cave cuts an earlier hill but leaves grass above the roof") {
	Terrain t;
	TerrainStamp hill;
	hill.size = 500.0;
	hill.height = 30.0;
	hill.roughness = 0.0;
	t.stamps.push_back(hill);
	TerrainStamp stamp;
	stamp.kind = TerrainStamp::Kind::Cave;
	stamp.size = 110.0;
	stamp.height = 12.0;
	stamp.seed = 427;
	t.stamps.push_back(stamp);
	t.finish();
	const Vec3 origin = stamp.direction * (t.radius + hill.height);
	const auto region = t.collect(origin, 130.0, 0.0);
	const auto &placed = region.placed.back();
	REQUIRE(static_cast<bool>(placed.cave));
	CHECK(placed.base == doctest::Approx(hill.height));
	const auto &cave = *placed.cave;
	for (const auto &passage : cave.passages) {
		const Vec3 p = passage.start + passage.way * 0.5;
		const Vec3 floor = origin + placed.east * p.x + placed.north * p.z + stamp.direction * cave.floor(p.x);
		CHECK(t.value(floor + stamp.direction * 1.5) > 0.0);
		CHECK(t.value(floor - stamp.direction * 0.5) < 0.0);
		CHECK(t.has_overhangs(floor, 0.5));
		if (p.x > 0.8 * cave.run) {
			CHECK(t.underground(region, floor).darkness > 0.95);
			const Vec3 above = floor.normalized() * (t.radius + t.ground(floor));
			CHECK(t.underground(region, above).rock == 0.0);
		}
	}
	const Vec3 at = origin + placed.east * (0.5 * cave.run) - stamp.direction * 8.0;
	const auto mesh = build_terrain_mesh(t, at, 16.0);
	REQUIRE_FALSE(mesh.empty());
	REQUIRE(mesh.underground.size() == 2 * mesh.heights.size());
	CHECK(*std::max_element(mesh.underground.begin(), mesh.underground.end()) > 0.99f);
	CHECK((t.with_dug({})->collect(at, 0, 0).placed.back().cave == placed.cave));
}

TEST_CASE("caves and arches have a roof") {
	Terrain t;
	TerrainStamp cave;
	cave.kind = TerrainStamp::Kind::Cave;
	cave.size = 60.0;
	cave.height = 40.0;
	t.stamps.push_back(cave);
	TerrainStamp arch;
	arch.kind = TerrainStamp::Kind::Arch;
	arch.direction = Vec3(1, 0, 0);
	arch.size = 40.0;
	arch.height = 30.0;
	t.stamps.push_back(arch);
	t.finish();
	const auto changes = [&](const Vec3 &beside) {
		int count = 0;
		bool rock = true;
		for (double h = -100.0; h < 100.0; h += 0.25) {
			const bool now = t.value(beside + beside.normalized() * h) < 0.0;
			count += now != rock;
			rock = now;
		}
		return count;
	};
	bool cave_has_roof = false;
	for (double x = -60.0; x < 60.0; x += 2.0) {
		for (double z = -60.0; z < 60.0; z += 2.0) {
			cave_has_roof = cave_has_roof || changes(Vec3(x, t.radius, z)) == 3;
		}
	}
	CHECK(cave_has_roof);
	CHECK(changes(Vec3(t.radius, 0, 0)) == 3);
	CHECK(t.has_overhangs(Vec3(0, t.radius, 0), 10.0));
	CHECK_FALSE(t.has_overhangs(Vec3(0, 0, t.radius), 1000.0));
	CHECK(t.ground(Vec3(1, 0, 0)) > 20.0);
}

TEST_CASE("outcrop seed, burial, contact and mesh detail share the same terrain") {
	Terrain t;
	t.radius = 2500.0;
	TerrainStamp host;
	host.kind = TerrainStamp::Kind::InfilledBasin;
	host.height = 37.0;
	host.size = 400.0;
	TerrainStamp rock;
	rock.kind = TerrainStamp::Kind::Outcrop;
	rock.size = 21.0;
	rock.height = 29.0;
	rock.seed = 427;
	rock.roughness = 0.48;
	rock.burial = 0.26;
	rock.weathering = 0.13;
	rock.fracture = 0.9;
	t.stamps = { host, rock };
	t.finish();
	const Vec3 up = rock.direction;
	const double top = t.ground(up);
	CHECK(top > -host.height + 14.0);
	CHECK(top < -host.height + rock.height);
	CHECK(t.value(up * (t.radius + top)) == doctest::Approx(0.0).epsilon(0.00015));
	CHECK(t.ray(up * (t.radius + top + 5.0), -up, 10.0) == doctest::Approx(5.0).epsilon(0.0001));
	for (double h = -host.height; h < top - 0.1; h += 0.25) {
		CHECK(t.value(up * (t.radius + h)) < 0.0);
	}
	const Vec3 centre = up * (t.radius + top);
	for (double size : { 16.0, 32.0, 64.0 }) {
		const auto mesh = build_terrain_mesh(t, centre, size);
		REQUIRE(mesh.surface_indices > 0);
		REQUIRE(mesh.underground.size() == 2 * mesh.heights.size());
		CHECK(*std::max_element(mesh.underground.begin(), mesh.underground.end()) > 0.9f);
		// Intersect the actual surface triangles at the survey point, excluding skirts.
		double highest = -1e10;
		const auto point = [&](int i) { return Vec3(mesh.positions[3 * i], mesh.positions[3 * i + 1], mesh.positions[3 * i + 2]); };
		for (size_t i = 0; i < mesh.surface_indices; i += 3) {
			const Vec3 a = point(mesh.indices[i]), b = point(mesh.indices[i + 1]), c = point(mesh.indices[i + 2]);
			const double x = b.cross(c).y, y = c.cross(a).y, z = a.cross(b).y;
			const double sum = x + y + z;
			if (std::abs(sum) > 1e-10 && x / sum >= 0.0 && y / sum >= 0.0 && z / sum >= 0.0) {
				highest = std::max(highest, (x * a.y + y * b.y + z * c.y) / sum);
			}
		}
		CHECK(std::abs(highest) < size / TerrainMesh::cells);
	}
	t.finish();
	CHECK(t.ground(up) == top);
	t.stamps.back().seed++;
	t.finish();
	CHECK(std::abs(t.ground(up) - top) > 0.01);
	t.stamps.back() = rock;
	t.stamps.back().weathering = 0.88;
	t.stamps.back().burial = 0.67;
	t.finish();
	CHECK(t.ground(up) < top - 6.0);
	CHECK(t.ground(up) > -host.height + 3.0);
	CHECK(t.same_rocks(*t.with_dug({})));
}

TEST_CASE("outcrops stay clear of reserves and scatter only near a placed block") {
	Terrain t;
	t.radius = 4500.0;
	TerrainStamp rock;
	rock.kind = TerrainStamp::Kind::Outcrop;
	rock.size = 15.0;
	rock.height = 18.0;
	rock.debris_density = 1.0;
	t.stamps = { rock };
	t.rock_reserves = { { rock.direction, 35.0 } };
	t.finish();
	CHECK(t.listed().empty());
	CHECK(t.ground(rock.direction) == 0.0);
	CHECK_FALSE(t.near_debris(rock.direction * t.radius, 100.0));
	t.stamps[0].search_radius = 180.0;
	t.finish();
	REQUIRE(t.listed().size() == 1);
	const Vec3 centre = t.listed()[0].direction;
	CHECK((centre - rock.direction).length() * t.radius > 35.0 + 3.0 * rock.size);
	t.finish();
	CHECK((t.listed()[0].direction - centre).length() < 1e-10);
	SurfaceRule rule;
	rule.formation_debris = true;
	rule.density = 0.08;
	int count = 0;
	for (const auto &cell : cells_near(t, rule, centre * t.radius, 0.0, 65.0)) {
		const auto stones = fill_cell(t, rule, cell.cell);
		const auto repeated = fill_cell(t, rule, cell.cell);
		REQUIRE(stones.size() == repeated.size());
		for (size_t i = 0; i < stones.size(); ++i) {
			const Vec3 pos = stones[i].place;
			CHECK((pos - repeated[i].place).length() == 0.0);
			CHECK((pos.normalized() - centre).length() * t.radius <= 3.0 * rock.size);
			CHECK(std::abs(t.value(pos)) < 0.001);
			++count;
		}
	}
	CHECK(count > 10);
	t.stamps[0].debris_density = 0.0;
	t.finish();
	CHECK_FALSE(t.near_debris(centre * t.radius, 100.0));
	CHECK(t.ground(centre) > 5.0);
}

TEST_CASE("the scattered craters cover the wanted share") {
	Terrain t;
	TerrainScatter s;
	s.smallest = s.largest = 500.0;
	s.share = 0.1;
	s.roughness = 0.0;
	t.scatters.push_back(s);
	t.finish();
	Random random(9);
	int inside = 0;
	const int count = 20000;
	for (int i = 0; i < count; ++i) {
		const Vec3 d = Vec3(random.next() - 0.5, random.next() - 0.5, random.next() - 0.5).normalized();
		for (const auto &p : t.collect(d * t.radius, 0.0, 0.0).placed) {
			if ((p.stamp.direction - d).length() * t.radius < p.stamp.size) {
				++inside;
				break;
			}
		}
	}
	CHECK(inside / static_cast<double>(count) == doctest::Approx(0.1).epsilon(0.25));
}

TEST_CASE("the mesh lies on the ground, faces outwards and has no holes") {
	Terrain t = example();
	t.finish();
	const Vec3 d = Vec3(0.4, 0.5, -0.7).normalized();
	const double size = 512.0;
	const Vec3 on = d * (t.radius + t.ground(d));
	const Vec3 center(std::floor(on.x / size) * size + 0.5 * size, std::floor(on.y / size) * size + 0.5 * size, std::floor(on.z / size) * size + 0.5 * size);
	const TerrainMesh mesh = build_terrain_mesh(t, center, size);
	REQUIRE_FALSE(mesh.empty());
	const auto at = [&](int32_t i) { return Vec3(mesh.positions[3 * i], mesh.positions[3 * i + 1], mesh.positions[3 * i + 2]); };
	const Terrain::Region region = t.collect(center, size, 0.5 * size / TerrainMesh::cells);
	double worst = 0.0;
	for (size_t i = 0; i < mesh.surface_points; ++i) {
		worst = std::max(worst, std::abs(t.value(region, center + at(static_cast<int32_t>(i)))));
	}
	CHECK(worst < 0.25 * size / TerrainMesh::cells);
	std::map<std::pair<int32_t, int32_t>, int> edges;
	int wrong = 0;
	const double limit = 0.5 * size - 1.01 * size / TerrainMesh::cells;
	int holes = 0;
	for (size_t i = 0; i < mesh.surface_indices; i += 3) {
		const int32_t a = mesh.indices[i], b = mesh.indices[i + 1], c = mesh.indices[i + 2];
		const Vec3 n = (at(b) - at(a)).cross(at(c) - at(a));
		const Vec3 expected(mesh.normals[3 * a], mesh.normals[3 * a + 1], mesh.normals[3 * a + 2]);
		wrong += n.length() > 1e-3 && n.normalized().dot(expected) < 0.0;
		++edges[{ a, b }];
		++edges[{ b, c }];
		++edges[{ c, a }];
	}
	for (const auto &e : edges) {
		const Vec3 p = at(e.first.first), q = at(e.first.second);
		const bool inside = std::max({ std::abs(p.x), std::abs(p.y), std::abs(p.z), std::abs(q.x), std::abs(q.y), std::abs(q.z) }) < limit;
		holes += inside && !edges.count({ e.first.second, e.first.first });
	}
	CHECK(holes == 0);
	CHECK(wrong <= static_cast<int>(mesh.surface_indices / 3 / 100));
}

TEST_CASE("a cliff chunk grazing the centre searches at most the whole moon") {
	Terrain t;
	t.radius = 4500.0;
	TerrainScatter craters;
	craters.smallest = craters.largest = 350.0;
	t.scatters = { craters };
	t.finish();
	const Vec3 center(1024, 1024, 1024);
	const auto all = t.collect(center, center.length(), 32.0);
	const auto grazing = t.collect(center, center.length() - 0.01, 32.0);
	CHECK_FALSE(all.placed.empty());
	CHECK(grazing.placed.size() == all.placed.size());
}

TEST_CASE("terraced crater cuts a broad bowl with a low lip and a rotating breach") {
	Terrain t;
	t.radius = 4500.0;
	TerrainStamp stamp;
	stamp.kind = TerrainStamp::Kind::TerracedCrater;
	stamp.direction = Vec3(1, 0, 0);
	stamp.size = 2000.0;
	stamp.height = 1140.0;
	stamp.roughness = 0.0;
	t.stamps = { stamp };
	t.finish();
	const auto sample = [&](double u, Vec3 along) {
		const double angle = 2.0 * std::asin(u * stamp.size / (2.0 * t.radius));
		return t.ground(stamp.direction * std::cos(angle) + along * std::sin(angle));
	};
	const Vec3 north(0, 1, 0), east(0, 0, -1);
	CHECK(sample(0.0, north) == doctest::Approx(-stamp.height));
	CHECK(sample(0.5, east) < -0.6 * stamp.height);
	CHECK(sample(1.0, east) > 0.04 * stamp.height);
	CHECK(sample(1.0, east) < 0.10 * stamp.height);
	// With no faults the wall should rise continuously, not in concentric stairs.
	for (int i = 25; i <= 95; ++i) {
		const double rise = sample(i * 0.01, east) - sample((i - 1) * 0.01, east);
		CHECK(rise > 0.0);
		CHECK(rise < stamp.size * 0.012);
	}
	CHECK(sample(1.0, north) < 0.0);
	CHECK(sample(1.1, east) > 0.0);
	CHECK(sample(1.349, east) == doctest::Approx(0.0));
	t.stamps[0].turn = std::acos(-1.0);
	t.finish();
	CHECK(sample(1.0, north) == doctest::Approx(sample(1.0, east)));
	CHECK(sample(1.0, north * -1.0) < 0.0);
}

TEST_CASE("an infilled basin buries irregular relief without a high rim or sharp seam") {
	Terrain t;
	t.radius = 2500.0;
	t.shape.axes = Vec3(3120, 2190, 2600);
	TerrainStamp basin;
	basin.direction = Vec3(1, 0, 0);
	basin.kind = TerrainStamp::Kind::InfilledBasin;
	basin.size = 525.0;
	basin.height = 74.0;
	basin.roughness = 0.48;
	t.finish();
	const Terrain original = t;
	t.stamps = { basin };
	t.finish();
	const double level = original.ground(basin.direction) - basin.height;
	for (const Vec3 side : { Vec3(0, 1, 0), Vec3(0, 0, 1) }) {
		for (int i = -110; i <= 110; ++i) {
			const double angle = 2.0 * std::asin(0.005 * i * basin.size / t.radius);
			const Vec3 ray = basin.direction * std::cos(angle) + side * std::sin(angle);
			const double height = t.ground(ray);
			if (std::abs(i) <= 30) {
				CHECK(height == doctest::Approx(level));
			}
			if (std::abs(i) >= 100) {
				CHECK(height == doctest::Approx(original.ground(ray)));
			}
			CHECK(height <= std::max(level, original.ground(ray)) + 0.21 * basin.height);
		}
	}
}

TEST_CASE("flood channels and deposits cross a sediment basin without adding twice") {
	Terrain t;
	t.radius = 106404.0;
	TerrainStamp basin;
	basin.kind = TerrainStamp::Kind::Basin;
	basin.size = 12000.0;
	basin.height = 750.0;
	basin.roughness = 0.0;
	t.stamps.push_back(basin);
	t.finish();
	const Vec3 centre(0, 1, 0);
	const double floor = t.ground(centre);
	CHECK(floor < -700.0);
	CHECK(t.ground(Vec3(9700.0, t.radius, 0)) > 100.0);
	CHECK(t.ground(Vec3(13000.0, t.radius, 0)) == doctest::Approx(0.0));
	TerrainPath flood;
	flood.profile = TerrainPath::Profile::Flood;
	flood.roughness = 0.0;
	flood.points = { { Vec3(-0.1, 1, 0), 2000, 350 }, { Vec3(0.1, 1, 0), 2000, 350 } };
	t.paths = { flood, flood };
	t.finish();
	CHECK(t.ground(centre) == doctest::Approx(floor - 350.0));
	TerrainPath island;
	island.profile = TerrainPath::Profile::Deposit;
	island.roughness = 0.0;
	island.points = { { Vec3(-0.01, 1, 0), 520, 240 }, { Vec3(0.01, 1, 0), 520, 240 } };
	t.paths = { island, flood, island };
	t.finish();
	CHECK(t.ground(centre) == doctest::Approx(floor - 110.0));
	CHECK(t.ground(Vec3(0, t.radius, 850)) < floor - 250.0);
	CHECK(t.ground(Vec3(0, t.radius, 2100)) == doctest::Approx(floor));
}

TEST_CASE("rift paths cross the longitude seam and join without doubling the depth") {
	Terrain t;
	t.radius = 106404.0;
	const auto point = [](double lat, double lon, double width, double depth) {
		lat *= pi / 180.0;
		lon *= pi / 180.0;
		return TerrainPath::Point{ Vec3(std::cos(lat) * std::cos(lon), std::sin(lat), -std::cos(lat) * std::sin(lon)), width, depth };
	};
	TerrainPath rift, branch;
	rift.points = { point(0, 175, 1800, 800), point(0, -175, 3200, 1600) };
	branch.points = { point(-5, 180, 1700, 900), point(0, 180, 1700, 900), point(5, 180, 1700, 900) };
	t.paths = { rift, branch };
	t.finish();
	const Vec3 centre(-t.radius, 0, 0);
	CHECK(t.ground(centre) == doctest::Approx(-1200.0));
	CHECK(t.has_cliffs(centre, 64.0));
	CHECK(t.collect(-centre, 64.0, 0.0).segments.empty());
	const auto whole = t.collect(centre, 30000.0, 0.0);
	for (int i = -240; i <= 240; ++i) {
		const Vec3 p = Vec3(-t.radius, 900, i * 64.0).normalized() * t.radius;
		CHECK(t.value(p) == doctest::Approx(t.value(whole, p)));
		CHECK(t.value(p) <= -t.lowest() + 1e-6);
	}
	const auto start = std::chrono::steady_clock::now();
	for (int i = -6; i < 6; ++i) {
		const Vec3 dir = Vec3(-t.radius, 0, i * 512.0).normalized();
		const Vec3 on = dir * (t.radius + t.ground(dir));
		const Vec3 center(std::floor(on.x / 512.0) * 512.0 + 256.0, 256.0, i * 512.0 + 256.0);
		CHECK_FALSE(build_terrain_mesh(t, center, 512.0).empty());
	}
	const auto elapsed = std::chrono::steady_clock::now() - start;
	MESSAGE("Rift crossing, 512 m mesh: ", std::chrono::duration<double, std::milli>(elapsed).count() / 12.0, " ms per cube");
}

TEST_CASE("the mesh of a deep canyon has no holes, not even where a mesa stands at its edge") {
	Terrain t;
	t.radius = 106404.0;
	TerrainStamp canyon;
	canyon.kind = TerrainStamp::Kind::Canyon;
	canyon.direction = Vec3(0.35, 0.18, 0.92).normalized();
	canyon.size = 2600.0;
	canyon.height = 420.0;
	canyon.roughness = 0.5;
	canyon.seed = 2;
	t.stamps.push_back(canyon);
	const Vec3 east = Vec3(0, 1, 0).cross(canyon.direction).normalized(), north = canyon.direction.cross(east);
	TerrainStamp mesa = canyon;
	mesa.kind = TerrainStamp::Kind::Mesa;
	mesa.direction = (canyon.direction * t.radius - east * 1000.0).normalized();
	mesa.size = 500.0;
	mesa.height = 260.0;
	t.stamps.push_back(mesa);
	t.finish();
	for (const double size : { 128.0, 512.0 }) {
		std::set<std::array<long long, 3>> cubes;
		for (double x = -2700.0; x <= 2700.0; x += 0.25 * size) {
			for (double y = -2700.0; y <= 2700.0; y += 0.25 * size) {
				const Vec3 d = (canyon.direction * t.radius + east * x + north * y).normalized();
				const Vec3 on = d * (t.radius + t.ground(d));
				cubes.insert({ std::llround(std::floor(on.x / size)), std::llround(std::floor(on.y / size)), std::llround(std::floor(on.z / size)) });
			}
		}
		int holes = 0, broken = 0;
		for (const auto &cube : cubes) {
			const TerrainMesh mesh = build_terrain_mesh(t, Vec3(cube[0] + 0.5, cube[1] + 0.5, cube[2] + 0.5) * size, size);
			std::set<std::pair<int32_t, int32_t>> edges;
			for (size_t i = 0; i < mesh.surface_indices; i += 3) {
				for (int k = 0; k < 3; ++k) {
					edges.insert({ mesh.indices[i + k], mesh.indices[i + (k + 1) % 3] });
				}
			}
			const double limit = 0.5 * size - 1.01 * size / TerrainMesh::cells;
			int here = 0;
			for (const auto &e : edges) {
				bool inside = !edges.count({ e.second, e.first });
				for (int k = 0; k < 3; ++k) {
					inside = inside && std::abs(mesh.positions[3 * e.first + k]) < limit && std::abs(mesh.positions[3 * e.second + k]) < limit;
				}
				here += inside;
			}
			holes += here;
			broken += here > 0;
		}
		MESSAGE("cubes of " << size << " m: " << cubes.size() << ", with holes " << broken << ", open edges " << holes);
		CHECK(holes == 0);
	}
	// The tree does not leave out a cube through which a wall passes.
	const auto shared = std::make_shared<Terrain>(t);
	TerrainTree tree(shared, std::make_shared<Workers>());
	TerrainTree::View view;
	const Vec3 between = (canyon.direction * t.radius - east * 600.0).normalized();
	view.eye = between * (t.radius + t.ground(between) + 20.0);
	const std::vector<TerrainNode *> *drawn = nullptr;
	do {
		drawn = &tree.update(view);
		for (std::vector<TerrainNode *> done = tree.finished(); !done.empty(); done = tree.finished()) {
			tree.set_ready(done.front());
		}
		std::this_thread::sleep_for(std::chrono::microseconds(200));
	} while (!tree.complete());
	int open = 0, count = 0;
	for (double x = -900.0; x <= 900.0; x += 9.0) {
		for (double y = -900.0; y <= 900.0; y += 9.0) {
			const Vec3 d = (between * t.radius + east * x + north * y).normalized();
			const Vec3 on = d * (t.radius + t.ground(d));
			++count;
			open += std::none_of(drawn->begin(), drawn->end(), [&](const TerrainNode *node) {
				const Vec3 off = on - node->center;
				// Seen from far away, the ground is a little different.
				const double slack = node->size < 20.0 ? 0.0 : 2.0 * node->size / TerrainMesh::cells;
				return std::max({ std::abs(off.x), std::abs(off.y), std::abs(off.z) }) <= 0.5 * node->size + slack;
			});
		}
	}
	MESSAGE(open << " of " << count << " places are not covered, " << drawn->size() << " cubes drawn");
	CHECK(open == 0);
}

TEST_CASE("a village lies on level ground, and nothing grows on its paths and houses") {
	Terrain t = example();
	TerrainStamp village;
	village.kind = TerrainStamp::Kind::Village;
	village.direction = Vec3(0.4, 0.5, -0.7).normalized();
	village.size = 200.0;
	village.height = 0.0;
	village.seed = 5;
	const Terrain before = [&] {
		Terrain out = t;
		out.finish();
		return out;
	}();
	t.stamps.push_back(village);
	TerrainStamp track = village;
	track.kind = TerrainStamp::Kind::Track;
	track.direction = (village.direction * t.radius + Vec3(0, 1, 0).cross(village.direction).normalized() * 400.0).normalized();
	track.height = 3.0;
	track.roughness = 0.0; // Straight.
	t.stamps.push_back(track);
	t.finish();
	REQUIRE(t.villages().size() == 1);
	const Terrain::Region::Placed placed = t.villages()[0];
	const auto direction = [&](const Village::Point &p) { return (placed.stamp.direction * t.radius + placed.east * p.x + placed.north * p.y).normalized(); };
	const auto used = [&](const Vec3 &d) { return t.used(t.collect(d * t.radius, 0.0, 0.0), d); };
	double rough = 0.0, rough_before = 0.0;
	for (const Village::House &house : placed.village->houses) {
		CHECK(t.is_kept_free(direction(house.at), true));
		CHECK(t.is_kept_free(direction(house.at), false));
		rough = std::max(rough, std::abs(t.ground(direction(house.at)) - t.ground(village.direction)));
		rough_before = std::max(rough_before, std::abs(before.ground(direction(house.at)) - before.ground(village.direction)));
	}
	CHECK(rough < 0.4 * rough_before);
	for (const Village::Way &way : placed.village->ways) {
		const Village::Point &p = way.points[way.points.size() / 2];
		if (std::hypot(p.x, p.y) < placed.village->built) {
			CHECK(t.is_kept_free(direction(p), true));
			CHECK(used(direction(p)).path > 0.5);
		}
	}
	for (const Village::Field &field : placed.village->fields) {
		CHECK(used(direction(field.at)).field > 0.9);
		CHECK(used(direction(field.at)).tone == field.tone);
	}
	CHECK(used(track.direction).path > 0.5);
	const Vec3 far = (placed.stamp.direction * t.radius - placed.east * 260.0).normalized();
	CHECK(used(far).path + used(far).field + used(far).garden == 0.0);
	CHECK_FALSE(t.is_kept_free(far, false));
	// The tracks and villages change nothing where they are not.
	CHECK(t.ground(far) == doctest::Approx(before.ground(far)));
}

TEST_CASE("settlement survey fits inclined ground in every direction and respects grade boundaries") {
	using Plane = SettlementPlane;
	const auto &points = Plane::unit_offsets();
	Plane::Heights heights;
	for (int k = 0; k < 8; ++k) {
		const double east = std::cos(k * pi / 4), north = std::sin(k * pi / 4);
		for (size_t band = 0; band < Plane::default_limits.size(); ++band) {
			for (double shift : { -0.00001, 0.0, 0.00001 }) {
				const double grade = Plane::default_limits[band] + shift;
				for (size_t i = 0; i < points.size(); ++i) {
					heights[i] = 1200.0 + grade * 80.0 * (east * points[i].x + north * points[i].y);
				}
				const auto plane = Plane::fit(heights, 80.0, 0.0);
				REQUIRE(plane.has_value());
				CHECK(plane->grade() == doctest::Approx(grade));
				CHECK(plane->treatment() == static_cast<Plane::Treatment>(band + (shift > 0.0)));
				CHECK(std::abs(plane->downhill().x + east) < 1e-10);
				CHECK(std::abs(plane->downhill().y + north) < 1e-10);
				CHECK(plane->height(7, -4) == doctest::Approx(1200.0 + grade * (7 * east - 4 * north)));
				CHECK(plane->rms < 1e-10);
			}
		}
	}
	Plane custom;
	custom.east_grade = 0.08;
	CHECK(custom.treatment() == Plane::Smooth);
	CHECK(custom.treatment({ 0.09, 0.10, 0.15, 0.25, 0.35 }) == Plane::Preserve);
	CHECK(custom.treatment({ 0.09, 0.08, 0.15, 0.25, 0.35 }) == Plane::Reject);
}

TEST_CASE("settlement survey separates uneven ground and wet hollows from overall slope") {
	using Plane = SettlementPlane;
	Plane::Heights heights;
	const auto &points = Plane::unit_offsets();
	for (size_t i = 0; i < points.size(); ++i) {
		heights[i] = 30.0 - 15.0 * std::abs(points[i].x);
	}
	const auto ridge = Plane::fit(heights, 100.0, 0.0).value();
	CHECK(ridge.grade() < 1e-12);
	CHECK(ridge.rms > 3.0);
	CHECK(ridge.above > 5.0);
	CHECK(ridge.below > 5.0);
	CHECK(ridge.dry_clearance == doctest::Approx(15.0));
	heights.fill(10.0);
	heights[0] = 1.0;
	const auto hollow = Plane::fit(heights, 100.0, 2.0).value();
	CHECK(hollow.centre == 1.0);
	CHECK(hollow.elevation > 9.0);
	CHECK(hollow.dry_clearance == -1.0);
	CHECK(hollow.below > 8.0);
	CHECK(hollow.grade() < 1e-12);
	heights[17] = -3.0;
	CHECK(Plane::fit(heights, 100.0, 0.0)->dry_clearance == -3.0);
	heights[17] = std::numeric_limits<double>::quiet_NaN();
	CHECK_FALSE(Plane::fit(heights, 100.0, 0.0).has_value());
}

TEST_CASE("settlement sampling uses radial layer heights and ignores village earthworks") {
	Terrain t;
	TerrainLayer base;
	base.shape = TerrainLayer::Shape::Level;
	base.height = 54.0;
	t.layers.push_back(base);
	for (Vec3 centre : { Vec3(0, 1, 0), Vec3(0, -1, 0), Vec3(-1, 0, 0) }) {
		const auto flat = t.survey_settlement(centre, 500.0, 4.0).value();
		CHECK(flat.elevation == 54.0);
		CHECK(flat.dry_clearance == 50.0);
		CHECK(flat.rms == 0.0);
		CHECK(flat.downhill().x == 0.0);
		CHECK(flat.downhill().y == 0.0);
	}
	const Vec3 up(1, 0, 0);
	CHECK_FALSE(t.survey_settlement({}, 50.0).has_value());
	CHECK_FALSE(t.survey_settlement(up, 0.0).has_value());
	// A smooth mask rises towards geographic east at the equator.
	base.mask.axis = Vec3(0, 0, -1);
	base.mask.outside = 0.0;
	base.mask.inner_cos = 0.004;
	base.mask.outer_cos = -0.004;
	t.layers.push_back(base);
	const auto before = t.survey_settlement(up, 80.0).value();
	CHECK(before.east_grade > 0.04);
	CHECK(std::abs(before.north_grade) < 1e-12);
	CHECK(before.downhill().x == doctest::Approx(-1.0));
	TerrainStamp village;
	village.kind = TerrainStamp::Kind::Village;
	village.direction = up;
	village.raise = 10.0;
	t.stamps.push_back(village);
	t.finish();
	const auto after = t.survey_settlement(up, 80.0).value();
	CHECK(t.ground(up) > before.centre + 5.0);
	CHECK(after.elevation == before.elevation);
	CHECK(after.grade() == before.grade());
	CHECK(after.rms == before.rms);
	CHECK(after.dry_clearance == before.dry_clearance);
}

TEST_CASE("settlement roads reject a steep middle even with identical endpoint heights") {
	Terrain terrain;
	TerrainLayer level;
	level.shape = TerrainLayer::Shape::Level;
	level.height = 30.0;
	terrain.layers.push_back(level);
	TerrainStamp site;
	site.direction = { 1, 0, 0 };
	ResidentialCluster cluster;
	cluster.centre = site.direction;
	cluster.central = true;
	cluster.blend_width = 8.0;
	cluster.plan.built = 40.0;
	cluster.plan.ways.push_back({ { { -10, 0 }, { 10, 0 } }, 1.4 });
	SettlementLayout layout;
	SettlementSearch settings;
	settings.road_earthwork = 0.0;
	settings.route_attempts = 1;
	REQUIRE(terrain.connect_cluster(layout, cluster, site, settings));
	CHECK(layout.clusters.front().streets[0].peak_grade == 0.0);
	CHECK(layout.clusters.front().streets[0].bends == 0);
	TerrainLayer bump = level;
	bump.height = 3.0;
	bump.mask.axis = site.direction;
	bump.mask.outside = 0.0;
	bump.mask.inner_cos = 1.0;
	bump.mask.outer_cos = std::cos(4.0 / terrain.radius);
	terrain.layers.push_back(bump);
	layout = {};
	CHECK(terrain.cluster_height(cluster, { -10, 0 }) == terrain.cluster_height(cluster, { 10, 0 }));
	CHECK(terrain.cluster_height(cluster, { 0, 0 }) == doctest::Approx(33.0));
	CHECK_FALSE(terrain.connect_cluster(layout, cluster, site, settings));
	CHECK(layout.clusters.empty());
	settings.route_attempts = 13;
	REQUIRE(terrain.connect_cluster(layout, cluster, site, settings));
	CHECK(layout.clusters[0].streets.front().bends > 0);
}

TEST_CASE("settlement roads use switchbacks before exceptional mountain grades") {
	Terrain terrain;
	TerrainLayer hill;
	hill.shape = TerrainLayer::Shape::Level;
	hill.mask.axis = { 0, 0, -1 };
	hill.mask.outside = 0.0;
	hill.mask.inner_cos = 0.004;
	hill.mask.outer_cos = -0.004;
	hill.height = 0.20 * 800.0 / 0.75;
	terrain.layers.push_back(hill);
	TerrainStamp site;
	ResidentialCluster cluster;
	cluster.central = true;
	cluster.centre = { 1, 0, 0 };
	cluster.plan.built = 40;
	cluster.blend_width = 6;
	cluster.plan.ways.push_back({ { { -10, 0 }, { 10, 0 } }, 1.4 });
	SettlementSearch settings;
	settings.road_earthwork = 0.0;
	SettlementLayout layout;
	REQUIRE(terrain.connect_cluster(layout, cluster, site, settings));
	const auto &street = layout.clusters[0].streets.front();
	CHECK(street.bends == 2);
	CHECK(street.length > 26.0);
	CHECK(street.peak_grade <= 0.15 + 1e-9);
	layout = {};
	settings.route_attempts = 1;
	CHECK_FALSE(terrain.connect_cluster(layout, cluster, site, settings));
	settings.mountain_roads = true;
	REQUIRE(terrain.connect_cluster(layout, cluster, site, settings));
	CHECK(layout.clusters[0].streets.front().peak_grade > 0.15);
	CHECK(layout.clusters[0].streets.front().peak_grade <= 0.20 + 1e-9);
	layout = {};
	terrain.layers[0].height *= 1.2;
	CHECK_FALSE(terrain.connect_cluster(layout, cluster, site, settings));
}

TEST_CASE("settlement roads reroute around protected land and never commit a disconnected satellite") {
	Terrain t;
	TerrainLayer level;
	level.shape = TerrainLayer::Shape::Level;
	level.height = 45.0;
	t.layers.push_back(level);
	TerrainStamp site;
	site.direction = { 1, 0, 0 };
	SettlementSearch settings;
	auto main = t.plan_cluster({ t.radius, 0, 120 }, 40, 5, true, 21, 0.0).value();
	auto next = t.plan_cluster({ t.radius, 0, -120 }, 40, 5, false, 42, 0.0).value();
	REQUIRE(t.fit_plots(main));
	REQUIRE(t.fit_plots(next));
	SettlementLayout layout;
	REQUIRE(t.connect_cluster(layout, main, site, settings));
	auto flat = layout;
	REQUIRE(t.connect_cluster(flat, next, site, settings));
	REQUIRE(flat.links.size() == 1);
	CHECK(flat.links.front().bends == 0);
	CHECK(flat.links.front().length == doctest::Approx(160.0).epsilon(1e-5));
	TerrainStamp obstacle;
	obstacle.kind = TerrainStamp::Kind::Flat;
	obstacle.protected_site = true;
	obstacle.size = 15.0;
	obstacle.direction = site.direction;
	t.stamps.push_back(obstacle);
	t.finish();
	settings.route_attempts = 1;
	CHECK_FALSE(t.connect_cluster(layout, next, site, settings));
	CHECK(layout.clusters.size() == 1);
	CHECK(layout.links.empty());
	CHECK(layout.attempts.link_failures == 1);
	settings.route_attempts = 13;
	REQUIRE(t.connect_cluster(layout, next, site, settings));
	REQUIRE(layout.links.size() == 1);
	const auto &road = layout.links.front();
	CHECK(road.from == 0);
	CHECK(road.to == 1);
	CHECK(road.bends > 0);
	for (const auto &p : road.samples) {
		CHECK((p.direction - site.direction).length() * t.radius > obstacle.size + road.half_width);
	}
	auto broken = main;
	broken.plan.ways.back().points.back().x += 0.25;
	SettlementLayout empty;
	CHECK_FALSE(t.connect_cluster(empty, broken, site, settings));
}

TEST_CASE("settlement fallback protects authored centres and limits procedural relocation") {
	Terrain t;
	TerrainLayer base;
	base.shape = TerrainLayer::Shape::Level;
	base.height = 60;
	t.layers.push_back(base);
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	site.settlement = SettlementRequest{ SettlementWeights::Hamlet, 6, 1, 120, true, false };
	t.rock_reserves.push_back({ site.direction, 8 });
	t.finish();
	const auto fixed = t.resolve_settlement(site, {});
	CHECK_FALSE(fixed.accepted);
	CHECK(fixed.shift == 0);
	CHECK(fixed.surveys == 1);
	CHECK(fixed.plan.missing_homes == 6);
	site.settlement->fixed = false;
	const auto moved = t.resolve_settlement(site, {});
	REQUIRE(moved.accepted);
	CHECK(moved.shift > 0);
	CHECK(moved.shift <= 160);
	CHECK(moved.request.category == site.settlement->category);
	CHECK(moved.plan.homes == site.settlement->homes);
	CHECK(moved.streets.surface_valid);
	CHECK(moved.surveys <= 5);
	SettlementSearch settings;
	settings.centre_retries = 0;
	settings.allow_downgrade = false;
	CHECK_FALSE(t.resolve_settlement(site, {}, settings).accepted);
	settings.plots.water_level = 120;
	settings.centre_retries = 10000;
	const auto drowned = t.resolve_settlement(site, {}, settings);
	CHECK_FALSE(drowned.accepted);
	CHECK(drowned.surveys <= 5);
	CHECK(drowned.decisions.size() <= SettlementResolution::max_trials);
}

TEST_CASE("settlement fallback tries the original category before any downgrade") {
	Terrain t;
	TerrainLayer base;
	base.shape = TerrainLayer::Shape::Level;
	base.height = 120;
	t.layers.push_back(base);
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	ResidentialCluster frame;
	frame.centre = site.direction;
	for (double edge : { -96.0, 96.0 }) {
		for (int i = -3; i <= 3; ++i) {
			t.rock_reserves.push_back({ frame.direction({ edge, i * 32.0 }, t.radius), 1 });
			t.rock_reserves.push_back({ frame.direction({ i * 32.0, edge }, t.radius), 1 });
		}
	}
	t.finish();
	SettlementSearch settings;
	settings.centre_retries = 0;
	for (bool authored : { true, false }) {
		site.settlement = SettlementRequest{ SettlementWeights::StandardVillage, 44, 2, 330, authored, false };
		const auto r = t.resolve_settlement(site, {}, settings);
		REQUIRE(r.decisions.size() >= 6);
		CHECK(std::string(r.decisions[3].stage) == "expand");
		CHECK(std::string(r.decisions[4].stage) == "trim");
		CHECK(r.decisions[5].requested == 25);
		if (!authored) {
			CHECK(std::string(r.decisions.back().stage) == "downgrade");
			CHECK(r.request.category == SettlementWeights::SmallVillage);
		}
		CHECK(r.shift == 0);
		CHECK(r.surveys == 2);
		CHECK(r.accepted != authored);
	}
}

TEST_CASE("settlement fallback attempts local repairs in order on a steep shelf") {
	Terrain t;
	TerrainLayer hill;
	hill.shape = TerrainLayer::Shape::Level;
	hill.height = 187;
	hill.mask.axis = { 0, 1, 0 };
	hill.mask.outside = 0;
	hill.mask.inner_cos = 0.004;
	hill.mask.outer_cos = -0.004;
	t.layers.push_back(hill);
	t.finish();
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	site.settlement = SettlementRequest{ SettlementWeights::SmallVillage, 16, 1, 180, true, false };
	SettlementSearch settings;
	settings.mountain_roads = true;
	const auto result = t.resolve_settlement(site, {}, settings);
	REQUIRE(result.decisions.size() >= 4);
	CHECK(std::string(result.decisions[0].stage) == "initial");
	CHECK(std::string(result.decisions[1].stage) == "shift_lot");
	CHECK(std::string(result.decisions[2].stage) == "reshape_terrace");
	CHECK(std::string(result.decisions[3].stage) == "reroute");
	CHECK(result.decisions[1].affected == result.decisions[0].affected);
	CHECK(result.shift == 0);
	CHECK(result.decisions.size() <= SettlementResolution::max_trials);
	CHECK(result.request.category == site.settlement->category);
}

TEST_CASE("settlement fallback expands service land without consuming homes or changing seeds") {
	Terrain t;
	TerrainLayer base;
	base.shape = TerrainLayer::Shape::Level;
	base.height = 60;
	t.layers.push_back(base);
	t.finish();
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	site.settlement = SettlementRequest{ SettlementWeights::SmallVillage, 16, 1, 180, false, true };
	SettlementDemand demand;
	demand.energy_m2 = 1200000;
	demand.wind = true;
	const auto original = t.survey_capacity(site);
	const auto plan = allocate_neighbourhoods(original, *site.settlement, demand);
	const auto before = t.grow_streets(original, plan, site.seed);
	CHECK(plan.missing_power_m2 > 0);
	const auto r = t.resolve_settlement(site, demand);
	REQUIRE(r.accepted);
	CHECK(r.plan.missing_power_m2 == 0);
	CHECK(r.map.width == 41);
	CHECK(r.surveys == 2);
	CHECK(r.streets.complete);
	CHECK(r.shift == 0);
	REQUIRE(r.streets.layout.clusters.size() == before.layout.clusters.size());
	for (size_t i = 0; i < before.layout.clusters.size(); ++i) {
		const auto &a = before.layout.clusters[i];
		const auto &b = r.streets.layout.clusters[i];
		CHECK((a.centre - b.centre).length() < 1e-12);
		REQUIRE(a.plan.houses.size() == b.plan.houses.size());
		for (size_t j = 0; j < a.plan.houses.size(); ++j) {
			CHECK(a.plan.houses[j].seed == b.plan.houses[j].seed);
			CHECK(a.plots[j].base == b.plots[j].base);
		}
	}
	demand.energy_m2 = 2200000;
	const auto shortage = t.resolve_settlement(site, demand);
	CHECK(shortage.accepted);
	CHECK(shortage.plan.homes == 16);
	CHECK(shortage.plan.missing_power_m2 == demand.energy_m2 - shortage.plan.power_m2);
	CHECK(shortage.plan.missing_power_m2 > 0);
	CHECK(shortage.shift == 0);
	CHECK(shortage.decisions.size() <= SettlementResolution::max_trials);
}

TEST_CASE("town trials keep the production category limits and reject insufficient capacity") {
	Terrain t;
	TerrainLayer base;
	base.shape = TerrainLayer::Shape::Level;
	base.height = 60;
	t.layers.push_back(base);
	t.finish();
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	site.settlement = SettlementRequest{ SettlementWeights::SmallTown, 150, 7, 768 };
	auto map = t.survey_capacity(site, {}, {}, nullptr, true);
	REQUIRE(map.plots >= 350);
	const auto trial = t.trial_town(map, 2493519492u, 350, 7, 1100);
	REQUIRE(trial.complete);
	CHECK(trial.layout.homes == 350);
	CHECK(trial.layout.centres.size() == 7);
	CHECK(trial.layout.clusters.size() > 150);
	CHECK(trial.connected);
	CHECK(trial.surface_valid);
	CHECK(trial.peak_grade <= 0.150001);
	CHECK(SettlementWeights::ranges[SettlementWeights::SmallTown].max_homes == 150);
	CHECK_FALSE(t.trial_town(map, 1, 351, 7, 1100).complete);
	CHECK_FALSE(t.trial_town(map, 1, 350, 8, 1100).complete);
	map.plots = 349;
	CHECK_FALSE(t.trial_town(map, 1, 350, 7, 1100).complete);
}

TEST_CASE("settlement allocation adapts the same brief to plain, valley, ridge and coast") {
	using Plan = SettlementAllocation;
	using Map = SettlementCapacity;
	const SettlementRequest request{ SettlementWeights::SmallTown, 100, 5, 700, false, true };
	SettlementDemand demand;
	demand.cultivation = SettlementDemand::Outdoor;
	demand.productive_m2 = 30000;
	demand.factory_m2 = 30000;
	demand.energy_m2 = 20000;
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	site.settlement = request;
	for (int kind = 0; kind < 4; ++kind) {
		Terrain terrain;
		TerrainLayer base;
		base.shape = TerrainLayer::Shape::Level;
		base.height = 120;
		terrain.layers.push_back(base);
		// Long shelves either side of the anchor, with steep flanks or sea.
		for (int sign : { 1, -1 }) {
			if (!kind || (kind == 3 && sign < 0)) {
				continue;
			}
			auto flank = base;
			flank.mask.axis = { 0, double(sign), 0 };
			flank.mask.outer_cos = (kind == 1 ? 115 : kind == 2 ? 78 : 52) / terrain.radius;
			flank.mask.inner_cos = flank.mask.outer_cos + 100 / terrain.radius;
			flank.mask.outside = 0.0;
			flank.height = kind == 1 ? 90 : kind == 2 ? -90 : -150;
			terrain.layers.push_back(flank);
		}
		terrain.finish();
		const auto map = terrain.survey_capacity(site);
		const auto plan = allocate_neighbourhoods(map, request, demand);
		const auto again = allocate_neighbourhoods(map, request, demand);
		const auto network = terrain.grow_streets(map, plan, 21);
		MESSAGE("streets on terrain " << kind << " homes " << network.layout.homes << " failed " << network.failed.size()
				<< " gates " << network.gates.size() << " surface " << network.surface_valid << " connected " << network.connected);
		CHECK(network.complete);
		CHECK(network.layout.homes == request.homes);
		CHECK(network.gates.size() >= 3);
		if (kind == 0) {
			auto broken = plan;
			const int gate = network.gates.front();
			broken.cells[gate].access = -1;
			const auto cut = terrain.grow_streets(map, broken, 21);
			CHECK_FALSE(cut.connected);
			CHECK_FALSE(cut.complete);
			CHECK(std::find(cut.failed.begin(), cut.failed.end(), gate) != cut.failed.end());
		}
		for (const auto &link : network.layout.links) {
			CHECK(link.peak_grade <= 0.150001);
			if (plan.cells[link.to].access != link.from) {
				CHECK(plan.cells[link.to].use == Plan::Housing);
				CHECK(plan.cells[link.from].use == Plan::Housing);
			}
		}
		for (const auto &row : network.layout.clusters) {
			CHECK(row.frontage);
			CHECK(row.streets.size() == 1);
			CHECK(row.plan.houses.size() == row.plots.size());
			for (size_t h = 0; h < row.plots.size(); ++h) {
				const auto &path = row.plan.ways[h + 1].points;
				const auto door = row.plan.houses[h].entrance();
				CHECK(path.front().x == door.x);
				CHECK(path.front().y == door.y);
				CHECK(row.plots[h].peak_grade <= 0.150001);
			}
		}
		std::string split;
		for (const auto &d : plan.districts) {
			split += std::to_string(d.homes) + " ";
			CHECK(d.frontage >= 16 * d.homes);
		}
		MESSAGE("terrain " << kind << " homes " << split << " span " << plan.span << " areas " << plan.farm_m2 << ", " << plan.factory_m2 << ", " << plan.power_m2);
		CHECK(plan.fits);
		CHECK(plan.homes == request.homes);
		CHECK(plan.span >= 600);
		CHECK(plan.span <= 1000);
		CHECK(plan.districts.size() >= 4);
		CHECK(plan.districts.size() <= 7);
		REQUIRE(plan.cells.size() == map.patches.size());
		REQUIRE(plan.cells.size() == again.cells.size());
		CHECK(plan.cells[map.anchor].use == Plan::Plaza);
		int homes = 0, farms = 0, factory = 0, energy = 0;
		for (int i = 0; i < int(plan.cells.size()); ++i) {
			const auto &c = plan.cells[i];
			const auto &p = map.patches[i];
			CHECK(c.use == again.cells[i].use);
			CHECK(c.access == again.cells[i].access);
			CHECK(c.homes == again.cells[i].homes);
			if (c.use == Plan::Vacant) {
				continue;
			}
			CHECK(p.route_cost >= 0);
			if (c.use == Plan::Housing) {
				CHECK(c.homes <= p.plots);
				CHECK(c.homes > 0);
				homes += c.homes;
			} else if (c.use == Plan::Factory) {
				factory += p.pad_m2;
			} else if (c.use == Plan::Power) {
				energy += p.pad_m2;
			} else if (c.use == Plan::Farm) {
				farms += p.farm_m2;
			}
			int j = i;
			for (size_t k = 0; k < plan.cells.size() && j != map.anchor; ++k) {
				j = plan.cells[j].access;
				REQUIRE(j >= 0);
			}
			CHECK(j == map.anchor);
		}
		CHECK(homes == plan.homes);
		CHECK(farms == plan.farm_m2);
		CHECK(factory == plan.factory_m2);
		CHECK(energy == plan.power_m2);
		CHECK(plan.missing_farm_m2 == std::max(0, demand.productive_m2 - farms));
		CHECK(plan.missing_factory_m2 == std::max(0, demand.factory_m2 - factory));
		CHECK(plan.missing_power_m2 == std::max(0, demand.energy_m2 - energy));
	}
}

TEST_CASE("settlement allocation respects category bounds and unavailable land") {
	Terrain t;
	TerrainLayer plain;
	plain.shape = TerrainLayer::Shape::Level;
	plain.height = 80;
	t.layers.push_back(plain);
	t.finish();
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	auto map = t.survey_capacity(site);
	for (int category = 0; category < SettlementWeights::Count; ++category) {
		const auto r = SettlementWeights::ranges[category];
		for (int homes : { r.min_homes, r.max_homes }) {
			const SettlementRequest request{ SettlementWeights::Category(category), homes, r.max_clusters, r.max_span, true, false };
			const auto plan = allocate_neighbourhoods(map, request, {});
			INFO("category " << category << " homes " << homes << " placed " << plan.homes << " span " << plan.span);
			CHECK(plan.fits);
			CHECK(plan.homes == homes);
		}
	}
	SettlementDemand demand;
	demand.cultivation = SettlementDemand::Outdoor;
	demand.productive_m2 = 30000;
	for (auto &p : map.patches) {
		p.climate = FarmClimate::Cold;
	}
	const auto brief = fixed_settlement(16, SettlementWeights::LargeVillage);
	const auto cold = allocate_neighbourhoods(map, brief, demand);
	CHECK(cold.missing_farm_m2 == demand.productive_m2);
	map.anchor = -1;
	const auto blocked = allocate_neighbourhoods(map, brief, demand);
	CHECK_FALSE(blocked.fits);
	CHECK(blocked.missing_homes == brief.homes);
	CHECK(blocked.cells.empty());
}

TEST_CASE("residential buffers exclude corners and keep stricter heavy-industry separation") {
	using Plan = SettlementAllocation;
	SettlementLayout town;
	town.width = 33;
	Plan plan;
	plan.cells.resize(33*33);
	const int centre = 16*33+16;
	plan.cells[centre].use = Plan::Housing;
	for (int step : {1, -1, 33, -33, 32, 34, -32, -34}) {
		CHECK_FALSE(town.clear_site(centre+step, Plan::Factory, plan));
		CHECK_FALSE(town.clear_site(centre+step, Plan::Power, plan));
		CHECK(town.clear_site(centre+step, Plan::Farm, plan));
	}
	CHECK(town.clear_site(centre+2, Plan::Factory, plan));
	town.demand.cultivation = SettlementDemand::Insulated;
	CHECK_FALSE(town.clear_site(centre+34, Plan::Farm, plan));
	town.demand.factory_m2 = 175000;
	town.demand.nuclear = true;
	CHECK_FALSE(town.clear_site(centre+3, Plan::Power, plan));
	CHECK_FALSE(town.clear_site(centre+3, Plan::Factory, plan));
	CHECK(town.clear_site(centre+4, Plan::Factory, plan));
}

TEST_CASE("local settlement index agrees with ordered linear queries across buckets and new impacts") {
	Terrain t;
	TerrainLayer land;
	land.shape = TerrainLayer::Shape::Level;
	land.height = 80;
	t.layers.push_back(land);
	ResidentialCluster frame;
	frame.centre = {1,0,0};
	const auto at = [&](double x, double y) { return frame.direction({x,y},t.radius); };
	for (int i = -14; i <= 14; ++i) {
		TerrainStamp hill;
		hill.kind = TerrainStamp::Kind::Hill;
		hill.size = 95;
		hill.height = 12;
		hill.direction = at(i * 127.0, 0);
		hill.keeps_free = true;
		t.stamps.push_back(hill);
	}
	t.finish();
	SettlementLayout layout;
	layout.origin = frame.centre;
	layout.width = 33;
	layout.cells.push_back({544, SettlementAllocation::Plaza, 0});
	SettlementRoad road;
	road.samples = {{at(0,0), 80}, {at(24,0), 80}};
	layout.links.push_back(road);
	SettlementLayout::Landmark terrace;
	terrace.centre = at(1024, 12);
	terrace.level = 84;
	terrace.half_x = 48;
	terrace.half_y = 80;
	terrace.blend = 55;
	layout.landmarks.push_back(terrace);
	std::vector<SettlementLayout> many(9);
	many.front() = layout;
	TerrainStamp impact;
	impact.kind = TerrainStamp::Kind::Crater;
	impact.direction = at(-1024, 95);
	impact.size = 34;
	impact.height = 9;
	impact.keeps_free = true;
	const auto linear = t.with_settlements({layout})->with_dug({impact});
	const auto indexed = t.with_settlements(many)->with_dug({impact});
	for (double x : {-1100., -1025., -1023., -1., 0., 1., 26., 1023., 1025., 1100., 4000.}) {
		for (double y : {-25., 0., 95.}) {
			const auto up = at(x,y);
			const auto pos = up * t.radius;
			CHECK(indexed->ground(up) == linear->ground(up));
			CHECK(indexed->is_kept_free(up) == linear->is_kept_free(up));
			CHECK(indexed->is_kept_free(up,true) == linear->is_kept_free(up,true));
			for (double reach : {0., 32., 255., 257., 5000.}) {
				const auto a = linear->collect(pos, reach, 0);
				const auto b = indexed->collect(pos, reach, 0);
				CHECK(a.placed.size() == b.placed.size());
				CHECK(a.landmarks == b.landmarks);
				CHECK(a.districts == b.districts);
				CHECK(a.corridors == b.corridors);
				CHECK(linear->value(a, pos) == indexed->value(b, pos));
				CHECK(linear->used(a, up).path == indexed->used(b, up).path);
			}
		}
	}
}

TEST_CASE("wide rectangular shelves retain the original ground beyond their shoulder") {
	Terrain t;
	TerrainLayer land;
	land.shape = TerrainLayer::Shape::Level;
	land.height = 80;
	t.layers.push_back(land);
	t.finish();
	SettlementLayout town;
	SettlementLayout::Landmark site;
	site.centre = {1,0,0};
	site.turn = 0.73;
	site.half_x = 48;
	site.half_y = 80;
	site.level = 91;
	site.blend = 55;
	town.landmarks.push_back(site);
	ResidentialCluster frame;
	frame.centre = site.centre;
	frame.turn = site.turn;
	const auto built = t.with_settlements({town});
	const auto at = [&](double x, double y) { return frame.direction({x,y},t.radius); };
	CHECK(built->ground(at(47,79)) == doctest::Approx(91));
	CHECK(built->ground(at(75.5,0)) == doctest::Approx(85.5));
	CHECK(built->ground(at(105,0)) == doctest::Approx(80));
	CHECK(built->is_kept_free(at(40,40)));
	CHECK_FALSE(built->is_kept_free(at(120,0)));
	town.demand.cultivation = SettlementDemand::Insulated;
	town.demand.productive_m2 = 15000;
	town.width = 33;
	town.landmarks[0].kind = SettlementLayout::Landmark::PolarHall;
	town.landmarks[0].units = 12;
	CHECK(t.cultivated_area(town) == doctest::Approx(12 * SettlementLayout::bed_area));
}

TEST_CASE("farm balances count only occupied growing beds and never service or support land") {
	using Pad = SettlementLayout::Pad;
	using Plan = SettlementAllocation;
	Terrain t;
	SettlementLayout layout;
	layout.width = 33;
	layout.demand.cultivation = SettlementDemand::Glasshouse;
	layout.demand.productive_m2 = 15000;
	layout.cells = { { 1, Plan::Farm, -1 }, { 2, Plan::Farm, -1 }, { 3, Plan::Factory, -1 },
		{ 4, Plan::Power, -1 }, { 5, Plan::Corridor, -1 }, { 6, Plan::Farm, -1 } };
	layout.pads = { { 2, 5, 5, Pad::Utility, 80, 12, 13 }, { 3, 5, 5, Pad::Dispatch, 80, 13, 13 },
		{ 4, 5, 5, Pad::Array, 80, 12, 12 }, { 5, 5, 5, Pad::Glass, 80, 13, 13 } };
	CHECK(t.cultivated_area(layout) == 0);
	layout.pads.push_back({ 1, 5, 5, Pad::Glass, 80, 13, 13 });
	layout.pads.push_back(layout.pads.back());
	layout.service.resize(12);
	CHECK(t.cultivated_area(layout) == doctest::Approx(263.16));
	layout.demand.cultivation = SettlementDemand::Insulated;
	CHECK(t.cultivated_area(layout) == 0);
	layout.pads.push_back({ 6, 5, 5, Pad::Polar, 80, 14, 13 });
	CHECK(t.cultivated_area(layout) == doctest::Approx(263.16));
}

TEST_CASE("outdoor parcels paint connected crop blocks without editing the terrain") {
	Terrain t;
	TerrainLayer land;
	land.shape = TerrainLayer::Shape::Level;
	land.height = 80;
	t.layers.push_back(land);
	t.finish();
	SettlementLayout layout;
	layout.origin = { 1, 0, 0 };
	layout.width = 33;
	layout.demand.cultivation = SettlementDemand::Outdoor;
	ResidentialCluster frame;
	frame.centre = layout.origin;
	const auto at = [&](double x, double y) { return frame.direction({x, y}, t.radius); };
	const int mid = 33 * 16 + 16;
	for (int y = -2; y <= 2; ++y) {
		for (int x = 0; x < 9; ++x) {
			layout.cells.push_back({ mid + y * 33 + x, SettlementAllocation::Farm, -1 });
		}
	}
	SettlementRoad entry;
	entry.from = mid - 1;
	entry.to = mid;
	entry.samples = { { at(-32, 0), 80 }, { at(-16, 0), 80 } };
	layout.links.push_back(entry);
	layout.demand.productive_m2 = 45000;
	const double net = t.cultivated_area(layout);
	CHECK(net > 30000);
	CHECK(net < 45 * 1024);
	const auto fields = t.with_settlements({layout});
	const auto sample = [&](double x, double y) {
		const auto up = at(x, y);
		return fields->used(fields->collect(up * t.radius, 0, 0), up);
	};
	std::set<double> tones, headings;
	for (int x : { 32, 128, 224 }) {
		const auto crop = sample(x, 32);
		CHECK(crop.outdoor);
		CHECK(crop.field > 0.99);
		CHECK(fields->is_kept_free(at(x, 32), true));
		CHECK(fields->ground(at(x, 32)) == doctest::Approx(t.ground(at(x, 32))));
		tones.insert(crop.tone);
		headings.insert(sample(x+1, 32).row_phase - crop.row_phase);
	}
	CHECK(tones.size() == 3);
	CHECK(headings.size() == 3);
	CHECK(sample(-8, 0).path > 0.99);
	CHECK(sample(-8, 0).field == 0);
	CHECK(fields->is_kept_free(at(-8, 0), true));
	CHECK(sample(128, 79.9).field == 0);
	CHECK_FALSE(fields->is_kept_free(at(128, 79.9), true));
	CHECK(fields->is_kept_free(at(128, 79.9), false));
	CHECK_FALSE(sample(128, 82).outdoor);
	const auto mesh = build_terrain_mesh(*fields, at(224,32) * (t.radius + 80), 16);
	REQUIRE(!mesh.empty());
	CHECK(mesh.cultivation.size() == mesh.heights.size() * 4);
	CHECK(mesh.field.front() > 0.99);
	layout.cells.resize(4);
	layout.links[0].to = layout.cells.front().index;
	CHECK(t.cultivated_area(layout) == 0);
	const auto scrap = t.with_settlements({layout});
	const auto up = at(32,-64);
	CHECK_FALSE(scrap->used(scrap->collect(up * t.radius, 0, 0), up).outdoor);
}

TEST_CASE("compound platforms follow separate shelves and leave the intervening hillside alone") {
	using Plan = SettlementAllocation;
	Terrain t;
	TerrainLayer plain;
	plain.shape = TerrainLayer::Shape::Level;
	plain.height = 80;
	t.layers.push_back(plain);
	t.finish();
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	site.settlement = fixed_settlement(16, SettlementWeights::LargeVillage);
	auto map = t.survey_capacity(site);
	const int w = map.width, gate = map.anchor;
	Plan plan;
	plan.cells.resize(map.patches.size());
	SettlementLayout layout;
	layout.width = w;
	layout.origin = site.direction;
	ResidentialCluster frame;
	frame.centre = site.direction;
	const auto at = [&](double x, double y) { return frame.direction({ x, y }, t.radius); };
	SettlementRoad entry;
	entry.from = gate - 1;
	entry.to = gate;
	entry.samples = { { at(-32, 0), 80 }, { at(-16, 0), 80 } };
	layout.links.push_back(entry);
	// A single gate with three outward-facing neighbours. Vary the feasible
	// survey intervals independently to force three different bench heights.
	for (int id : { gate, gate + 1, gate + w, gate - w }) {
		plan.cells[id].use = Plan::Factory;
		layout.cells.push_back({ id, Plan::Factory, -1 });
		auto &p = map.patches[id];
		p.pad_low = p.pad_high = p.pad_level = id == gate + w ? 81.2 : id == gate - w ? 78.8 : 80;
	}
	t.fit_compounds(layout, map, plan, 42);
	REQUIRE(layout.pads.size() == 3);
	CHECK(layout.service.size() == 4);
	const auto built = t.with_settlements({ layout });
	std::set<double> heights;
	for (const auto &pad : layout.pads) {
		CHECK(pad.gate == gate);
		CHECK(pad.lane == gate);
		heights.insert(pad.height);
		const double x = 32 * (pad.cell % w - w/2), y = 32 * (pad.cell / w - w/2);
		for (double dx : { -10.0, 0.0, 10.0 }) {
			CHECK(built->ground(at(x + dx, y)) == doctest::Approx(pad.height).epsilon(1e-7));
		}
	}
	CHECK(heights.size() == 3);
	CHECK(built->ground(at(16, 32)) == doctest::Approx(t.ground(at(16, 32))));
	for (const auto &r : layout.service) {
		CHECK(r.peak_grade <= 0.150001);
		for (const auto &p : r.samples) {
			CHECK(built->ground(p.direction) == doctest::Approx(p.elevation).epsilon(1e-6));
		}
	}
	map.patches[gate + w].pad_low = 88;
	map.patches[gate + w].pad_high = 89;
	t.fit_compounds(layout, map, plan, 42);
	CHECK(layout.pads.size() == 2);
	CHECK(layout.unused_pads == 1);
	layout.links.clear();
	t.fit_compounds(layout, map, plan, 42);
	CHECK(layout.pads.empty());
	CHECK(layout.service.empty());
}

TEST_CASE("settlement capacity surveys a plain once and detours around neighbours") {
	using Map = SettlementCapacity;
	Terrain t;
	TerrainLayer plain;
	plain.shape = TerrainLayer::Shape::Level;
	plain.height = 80;
	t.layers.push_back(plain);
	t.finish();
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	site.settlement = fixed_settlement(16, SettlementWeights::LargeVillage);
	const auto flat = t.survey_capacity(site);
	constexpr int count = Map::side * Map::side, mid = count / 2;
	REQUIRE(flat.patches.size() == count);
	CHECK(flat.samples == 133 * 133);
	CHECK(flat.anchor == mid);
	CHECK(flat.components == 1);
	CHECK(flat.plots == count * 2);
	CHECK(flat.frontage == count * Map::pitch);
	CHECK(flat.pad_m2 == count * Map::pitch * Map::pitch);
	CHECK(flat.farm_m2 == flat.pad_m2);
	CHECK(flat.patches[mid].pad_level == doctest::Approx(80.0));
	CHECK(flat.patches[mid + 4].route_cost == doctest::Approx(128.0));
	ResidentialCluster frame;
	frame.centre = site.direction;
	ResidentialCluster neighbour;
	neighbour.centre = frame.direction({ 64, 0 }, t.radius);
	neighbour.plan.built = 18;
	neighbour.blend_width = 6;
	std::vector<SettlementLayout> occupied(1);
	occupied[0].clusters.push_back(neighbour);
	const auto around = t.survey_capacity(site, {}, occupied);
	CHECK((around.patches[mid + 2].mask & Map::Reserved) != 0);
	CHECK(around.patches[mid + 2].plots == 0);
	CHECK(around.patches[mid + 4].route_cost > 128.0);
	CHECK(around.plots < flat.plots);
	CHECK(around.samples < flat.samples);
	CHECK(t.survey_capacity(site, {}, occupied, &occupied[0]).plots == flat.plots);
	t.rock_reserves.push_back({ site.direction, 10 });
	const auto blocked = t.survey_capacity(site);
	CHECK(blocked.anchor == -1);
	CHECK((blocked.patches[mid].mask & Map::Protected) != 0);
	CHECK(blocked.components > 0);
	CHECK(blocked.plots == 0);
	CHECK(blocked.pad_m2 == 0);
	CHECK(t.ground(site.direction) == 80);
}

TEST_CASE("settlement capacity keeps a valley usable across a ridge and rejects flooded ground") {
	using Map = SettlementCapacity;
	Terrain t;
	TerrainLayer plain;
	plain.shape = TerrainLayer::Shape::Level;
	plain.height = 50;
	t.layers.push_back(plain);
	TerrainLayer ridge = plain;
	ridge.height = 110;
	ridge.mask.axis = { 0, 1, 0 };
	ridge.mask.inner_cos = 0.001;
	ridge.mask.outer_cos = 0.0005;
	ridge.mask.outside = 0;
	t.layers.push_back(ridge);
	t.snow_height = 150;
	t.finish();
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	const auto valley = t.survey_capacity(site);
	CHECK(valley.components >= 2);
	CHECK(valley.plots > 0);
	CHECK(valley.refined < Map::side * Map::side);
	const auto &shelf = valley.patches.back();
	CHECK(shelf.climate == FarmClimate::Snowy);
	CHECK(shelf.route_cost < 0);
	CHECK(shelf.pad_level == doctest::Approx(160.0));
	CHECK(shelf.farm_m2 > 0);
	int plots = 0;
	for (const auto &p : valley.patches) {
		if (p.route_cost >= 0) {
			plots += p.plots;
		}
		if (p.parent >= 0) {
			CHECK(valley.patches[p.parent].route_cost < p.route_cost);
		}
	}
	CHECK(plots == valley.plots);
	for (const auto &link : valley.links) {
		CHECK(link.grade <= 0.150001);
		CHECK(link.cost >= link.length);
	}
	SettlementSearch settings;
	settings.plots.water_level = 60;
	const auto coast = t.survey_capacity(site, settings);
	CHECK((coast.patches.front().mask & Map::Water) != 0);
	CHECK(coast.patches.front().farm_m2 == 0);
	CHECK(coast.refined < valley.refined);
	CHECK(coast.patches.back().plots == 2);
	CHECK(coast.anchor == -1);
}

TEST_CASE("settlement climate uses both hemispheres, altitude and the coldest part of a parcel") {
	for (double sign : { -1.0, 1.0 }) {
		CHECK(farm_climate(sign * 0.41999, 0, 1000) == FarmClimate::Warm);
		CHECK(farm_climate(sign * 0.42, 0, 1000) == FarmClimate::Temperate);
		CHECK(farm_climate(sign * 0.70, 0, 1000) == FarmClimate::Cold);
		CHECK(farm_climate(sign * 0.80, 0, 1000) == FarmClimate::Snowy);
	}
	CHECK(farm_climate(0, 420, 1000) == FarmClimate::Temperate);
	CHECK(farm_climate(0, 700, 1000) == FarmClimate::Cold);
	CHECK(farm_climate(0, 899.9, 1000) == FarmClimate::Cold);
	CHECK(farm_climate(0, 900, 1000) == FarmClimate::Snowy);
	Terrain t;
	t.snow_height = 1000;
	TerrainLayer hill;
	hill.shape = TerrainLayer::Shape::Level;
	hill.height = 1200;
	hill.mask.axis = { 0, 1, 0 };
	hill.mask.outside = 0;
	hill.mask.inner_cos = 0.0005;
	hill.mask.outer_cos = 0.0001;
	t.layers.push_back(hill);
	t.finish();
	CHECK(t.parcel_climate({ 1, 0, 0 }, 0, 150, 10) == FarmClimate::Warm);
	CHECK(t.parcel_climate({ 1, 0, 0 }, 0, 150, 300) == FarmClimate::Snowy);
	CHECK(t.parcel_climate({ 1, 0, 0 }, pi / 2, 300, 10) == FarmClimate::Snowy);
}

TEST_CASE("settlement demand is independent of housing size and preserves the agricultural budget") {
	using D = SettlementDemand;
	Terrain low, high;
	TerrainLayer plateau;
	plateau.shape = TerrainLayer::Shape::Level;
	plateau.height = 2200.0;
	high.layers.push_back(plateau);
	high.snow_height = 2300.0;
	low.finish();
	high.finish();
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	site.settlement = SettlementRequest{ SettlementWeights::Hamlet, 6, 1, 90, false, true };
	int farms = 0, combined = 0, heavy = 0;
	for (site.seed = 1; site.seed <= 128; ++site.seed) {
		auto large = site;
		large.settlement = SettlementRequest{ SettlementWeights::SmallTown, 120, 5, 800, false, true };
		const auto a = low.plan_demands({ site }).front();
		const auto b = high.plan_demands({ large }).front();
		CHECK(a.primary == b.primary);
		CHECK(a.production == b.production);
		CHECK(a.productive_m2 == b.productive_m2);
		CHECK_FALSE(b.solar);
		if (a.production == D::Heavy) {
			CHECK(a.factory_m2 >= 175000);
			++heavy;
		}
		if (a.productive_m2) {
			++farms;
			combined += a.production != D::NoFactory;
			CHECK(a.productive_m2 >= 15000);
			CHECK(b.parcel_climate == FarmClimate::Snowy);
			CHECK(b.cultivation == D::Insulated);
			CHECK(b.nuclear_required());
			CHECK(b.heat_kw > 0);
			CHECK(b.lighting_required());
			large.settlement->industry_selected = false;
			const auto farm = low.plan_demands({ large }).front();
			CHECK(farm.primary == D::Agricultural);
			CHECK(farm.productive_m2 == a.productive_m2);
		}
	}
	CHECK(farms > 0);
	CHECK(combined > 0);
	CHECK(heavy > 0);
}

TEST_CASE("settlement demand weights downstream manufacturing without depending on site order") {
	using D = SettlementDemand;
	Terrain t;
	t.finish();
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	site.settlement = SettlementRequest{ SettlementWeights::Hamlet, 6, 1, 90, false, true };
	std::vector<TerrainStamp> suppliers;
	for (auto kind : { D::NoFactory, D::Metallurgy, D::Electronics }) {
		for (site.seed = 1; site.seed < 500; ++site.seed) {
			const auto d = t.plan_demands({ site }).front();
			if (d.production == kind && (kind == D::NoFactory) == (d.productive_m2 > 0)) {
				suppliers.push_back(site);
				break;
			}
		}
	}
	REQUIRE(suppliers.size() == 3);
	int index = 0;
	for (auto product : { D::Food, D::Machinery, D::Robotics }) {
		auto near_site = suppliers[index++];
		auto far_site = near_site;
		far_site.direction = { 0, 0, 1 };
		int near_count = 0, far_count = 0;
		for (site.seed = 500; site.seed < 700; ++site.seed) {
			const auto local = t.plan_demands({ site, near_site });
			const auto reversed = t.plan_demands({ near_site, site });
			CHECK(local.front().production == reversed.back().production);
			near_count += local.front().production == product;
			far_count += t.plan_demands({ site, far_site }).front().production == product;
		}
		CHECK(near_count > far_count);
	}
}

TEST_CASE("settlement retaining banks use both yards or request a different layout") {
	Terrain t;
	ResidentialCluster c;
	c.plan.built = 50.0;
	c.plan.houses = { { { 15, 9 }, 0.0 }, { { 15, 23 }, pi } };
	c.plan.ways = { { { { 15, 6 }, { 15, 0 } } }, { { { 15, 26 }, { 15, 32 } } } };
	c.plots.resize(2);
	c.blend_width = 30.0;
	c.plots[0].base = 20.0;
	c.plots[1].base = 22.0;
	REQUIRE(t.prepare_terraces(c));
	CHECK(c.walls.empty());
	for (double sign : { 1.0, -1.0 }) {
		c.plots[1].base = 20.0 + sign * 4.0;
		REQUIRE(t.prepare_terraces(c));
		REQUIRE(c.walls.size() == 1);
		const auto &wall = c.walls.front();
		CHECK(wall.a.y == 16.0);
		CHECK(wall.b.y == 16.0);
		const auto level = [&](double y) { return c.plot_height({ 15, y }, 20.0); };
		CHECK(level(13.5) == doctest::Approx(c.plots[0].base));
		CHECK(level(18.5) == doctest::Approx(c.plots[1].base));
		CHECK(sign * (level(16.6) - level(15.4)) == doctest::Approx(wall.max_step));
		for (const auto &f : c.plan.fields) {
			CHECK(std::abs(f.at.y - wall.a.y) > f.half_y + wall.half_width);
		}
	}
	c.plots[1].base = 27.0;
	CHECK_FALSE(t.prepare_terraces(c)); // Would require a cliff outside the stone.
	c.plots[1].base = 23.5;
	c.plan.houses[1].at.y -= 1.0;
	CHECK_FALSE(t.prepare_terraces(c)); // Not enough space in front of both windows.
}

TEST_CASE("settlement surface shares terraced ground, paths, planting and impact protection") {
	Terrain t;
	TerrainLayer hill;
	hill.shape = TerrainLayer::Shape::Level;
	hill.height = 192.0;
	hill.mask.axis = { 0, 1, 0 };
	hill.mask.outside = 0.0;
	hill.mask.inner_cos = 0.004;
	hill.mask.outer_cos = -0.004;
	t.layers.push_back(hill);
	t.finish();
	SettlementLayout layout;
	SettlementSearch settings;
	settings.mountain_roads = true;
	auto central = t.plan_cluster({ 1, 0, 0 }, 44, 8, true, 16, 0.0).value();
	REQUIRE(t.fit_plots(central));
	REQUIRE(t.connect_cluster(layout, central, {}, settings));
	auto &c = layout.clusters.front();
	REQUIRE(t.prepare_terraces(c));
	// One shared retaining face for the steep pair only, not one per house.
	REQUIRE(c.walls.size() == 1);
	const auto &wall = c.walls.front();
	CHECK(wall.half_gap - wall.half_width >= 3.0);
	REQUIRE_FALSE(c.plan.fields.empty());
	const auto blended = t.with_settlements({ layout });
	REQUIRE(blended->check_surface(layout, settings));
	// Both rows share a hillside. No narrow pedestal or trench at the back;
	// the order of otherwise identical homes must not determine the grading.
	auto reversed = c;
	std::reverse(reversed.plan.houses.begin(), reversed.plan.houses.end());
	std::reverse(reversed.plots.begin(), reversed.plots.end());
	std::reverse(reversed.plan.ways.end() - reversed.plots.size(), reversed.plan.ways.end());
	CHECK(c.blend_width >= 25.0);
	for (size_t i = 0; i < c.plan.houses.size(); ++i) {
		const auto &house = c.plan.houses[i];
		const double base = c.plots[i].base;
		const double side = std::cos(house.turn);
		INFO("lot " << i << " at " << house.at.x << ", " << house.at.y << " toward " << side);
		// At the outer edge there is room for a full 5 m yard. Across the
		// narrow interior strip two different floor levels share one bank.
		const bool outer = std::none_of(c.plan.houses.begin(), c.plan.houses.end(), [&](const auto &other) {
			return (other.at.y - house.at.y) * side > house.half_y + other.half_y &&
					std::abs(other.at.x - house.at.x) <= 15.01;
		});
		double previous = base;
		for (int step = 0; step <= 20; ++step) {
			const Village::Point rear{ house.at.x, house.at.y + side * (house.half_y + 0.25 * step) };
			const double level = blended->ground(c.direction(rear, t.radius));
			if (outer || step <= 8) {
				CHECK(std::abs(level - base) < 0.35);
			}
			// Protect the window apron even where the two rows are 5 m apart vertically.
			const double max_change = outer || step <= 5 ? 0.05 : 0.30;
			// Only the hidden part of the bank, inside solid stone, may be steeper.
			if (rear.x < wall.a.x || rear.x > wall.b.x || std::abs(rear.y - wall.a.y) > wall.half_width + 0.25) {
				CHECK(std::abs(level - previous) < max_change);
			}
			CHECK(t.cluster_height(reversed, rear) == doctest::Approx(level));
			previous = level;
		}
	}
	for (double y : { -10.0, 10.0 }) {
		for (double x = 14.0; x <= 30.0; x += 0.25) {
			const Village::Point p{ x, y };
			CHECK(t.cluster_height(c, p) == doctest::Approx(t.cluster_height(reversed, p)));
		}
	}
	// S8b.3: intersect the actual triangles, not just the analytic height field.
	// The steep test hill faces both rows of doors. Offset the sampling grid so
	// neither the edges of the treads nor the doorway lie on mesh vertices.
	for (size_t i = 0; i < c.plan.houses.size(); ++i) {
		const auto &house = c.plan.houses[i];
		const auto door = house.entrance();
		const double base = c.plots[i].base;
		const Vec3 up = c.direction(door, t.radius);
		const Vec3 middle = up * (t.radius + base) + Vec3(0.17, -0.23, 0.31);
		for (double size : { 16.0, 32.0 }) {
			const auto surface = build_terrain_mesh(*blended, middle, size);
			const auto vertex = [&](size_t j) {
				const size_t k = 3 * surface.indices[j];
				return Vec3(surface.positions[k], surface.positions[k + 1], surface.positions[k + 2]);
			};
			for (double side : { -1.0, 0.0, 1.0 }) {
				for (double forward : { 0.1, 0.95, 1.37 }) {
					const Village::Point p{ door.x + side * std::cos(house.turn) + forward * std::sin(house.turn),
							door.y + side * std::sin(house.turn) - forward * std::cos(house.turn) };
					const auto ray = c.direction(p, t.radius);
					const Vec3 target = ray * (t.radius + base) - middle;
					double error = 1e9;
					for (size_t j = 0; j < surface.surface_indices; j += 3) {
						const Vec3 a = vertex(j), ab = vertex(j + 1) - a, ac = vertex(j + 2) - a;
						const Vec3 normal = ab.cross(ac);
						const double det = normal.dot(ray);
						if (std::abs(det) < 1e-12) {
							continue;
						}
						const double u = (target - a).cross(ac).dot(ray) / det;
						const double v = ab.cross(target - a).dot(ray) / det;
						if (u >= 0 && v >= 0 && u + v <= 1) {
							error = (a - target).dot(normal) / det;
							break;
						}
					}
					INFO("house " << i << ", cube " << size << ", side " << side << ", forward " << forward << ", error " << error);
					CHECK(std::abs(error) < 0.02);
				}
			}
		}
	}
	const auto well = c.centre;
	const auto rim = c.direction({ 0, 3 }, t.radius);
	CHECK(t.ground(rim) - t.ground(well) > 0.5);
	CHECK(blended->ground(well) - blended->ground(rim) == doctest::Approx(0.036).epsilon(0.01));
	const auto far = c.direction({ 0, 90 }, t.radius);
	CHECK(blended->ground(far) == t.ground(far));
	CHECK_FALSE(blended->is_kept_free(far));
	const auto garden = c.direction(c.plan.fields.front().at, t.radius);
	CHECK(blended->is_kept_free(garden, true));
	CHECK(blended->used(blended->collect(garden * t.radius, 0, 0), garden).field > 0.95);
	CHECK(blended->is_kept_free(well, true));
	const Vec3 centre = well * (t.radius + blended->ground(well));
	const auto mesh = build_terrain_mesh(*blended, centre, 16.0);
	REQUIRE_FALSE(mesh.empty());
	REQUIRE_FALSE(mesh.path.empty());
	CHECK(*std::max_element(mesh.path.begin(), mesh.path.end()) > 0.9f);
	CHECK(blended->ray(centre + well * 5, -well, 10.0) == doctest::Approx(5.0).epsilon(0.01));
	TerrainStamp impact;
	impact.kind = TerrainStamp::Kind::Crater;
	impact.size = 4.0;
	impact.height = 2.0;
	impact.direction = well;
	CHECK(blended->with_dug({ impact })->ground(well) == blended->ground(well));
	impact.direction = far;
	CHECK(blended->with_dug({ impact })->ground(far) < blended->ground(far) - 1.5);
	settings.plots.water_level = 120.0;
	CHECK_FALSE(blended->check_surface(layout, settings));
}

TEST_CASE("settlement surface blends narrow corridors without flattening land between clusters") {
	Terrain t;
	TerrainLayer flat;
	flat.shape = TerrainLayer::Shape::Level;
	flat.height = 20.0;
	t.layers.push_back(flat);
	t.finish();
	SettlementLayout layout;
	SettlementRoad link;
	const auto at = [&](double x, double y) { return Vec3(t.radius, y, -x).normalized(); };
	for (int i = -50; i <= 50; ++i) {
		link.samples.push_back({ at(i, 0), 20.0 + 0.5 * std::cos(i * pi / 100.0) });
	}
	layout.links.push_back(link);
	const auto road = t.with_settlements({ layout });
	const auto large = road->collect(at(0, 0) * t.radius, 64.0, 0.0);
	for (int i = -50; i <= 50; ++i) {
		const auto d = at(i, 0);
		CHECK(road->ground(d) == doctest::Approx(link.samples[i + 50].elevation));
		CHECK(std::abs(road->value(large, d * (t.radius + road->ground(d)))) < 1e-6);
		CHECK(road->used(large, d).path > 0.95);
		CHECK(road->is_kept_free(d, true));
	}
	CHECK(road->ground(at(0, 2.5)) > 20.0);
	CHECK(road->ground(at(0, 2.5)) < 20.5);
	CHECK(road->ground(at(0, 5.0)) == t.ground(at(0, 5.0)));
	CHECK_FALSE(road->is_kept_free(at(0, 5.0)));
}

TEST_CASE("multi-elevation settlement fits terraces on a hillside rejected by the old footprint") {
	Terrain t;
	TerrainLayer hill;
	hill.shape = TerrainLayer::Shape::Level;
	hill.height = 152.0;
	hill.mask.axis = { 0, 1, 0 };
	hill.mask.outside = 0.0;
	hill.mask.inner_cos = 0.004;
	hill.mask.outer_cos = -0.004;
	t.layers.push_back(hill);
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	site.size = 180.0;
	site.seed = 16;
	site.settlement = fixed_settlement(site.seed, SettlementWeights::LargeVillage);
	t.stamps.push_back(site);
	t.finish();
	const Vec3 edge = (site.direction * t.radius + Vec3(0, site.size, 0)).normalized();
	CHECK(t.layers_height(edge, 0) - t.layers_height(site.direction, 0) > 0.11 * site.size);
	const auto layout = t.plan_settlement(site);
	REQUIRE(layout.clusters.size() == 3);
	CHECK(layout.homes == 51);
	CHECK(layout.category == SettlementWeights::LargeVillage);
	CHECK(layout.centre_shift == 0.0);
	const auto repeat = t.plan_settlement(site);
	REQUIRE(repeat.clusters.size() == layout.clusters.size());
	double difference = 0.0;
	for (size_t i = 0; i < layout.clusters.size(); ++i) {
		const auto &c = layout.clusters[i];
		CHECK(c.central == (i == 0));
		CHECK(c.plots.size() == c.plan.houses.size());
		CHECK((c.centre - repeat.clusters[i].centre).length() == 0.0);
		CHECK(c.plane.elevation == repeat.clusters[i].plane.elevation);
		difference = std::max(difference, std::abs(c.plane.elevation - layout.clusters.front().plane.elevation));
	}
	CHECK(difference > 5.0);
	// Blocking just one satellite must not invalidate the original fixed centre.
	TerrainStamp obstacle;
	obstacle.kind = TerrainStamp::Kind::Flat;
	obstacle.protected_site = true;
	obstacle.direction = layout.clusters[1].centre;
	obstacle.size = 12.0;
	t.stamps.push_back(obstacle);
	t.finish();
	const auto moved = t.plan_settlement(site);
	REQUIRE(moved.clusters.size() == 3);
	CHECK(moved.moved_satellites > 0);
	CHECK(moved.centre_shift == 0.0);
	for (const auto &c : moved.clusters) {
		CHECK((c.centre - obstacle.direction).length() * t.radius > obstacle.size + c.plan.built + c.blend_width);
	}
}

TEST_CASE("settlement suitability on coast, opposite valley slopes and a high plateau") {
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	site.seed = 16;
	site.size = 180.0;
	site.settlement = SettlementRequest{ SettlementWeights::LargeVillage, 51, 4, 520, true };
	for (int terrain_kind = 0; terrain_kind < 3; ++terrain_kind) {
		Terrain t;
		TerrainLayer base;
		base.shape = TerrainLayer::Shape::Level;
		base.height = terrain_kind == 0 ? -73.0 : terrain_kind == 1 ? 35.0 : 1080.0;
		t.layers.push_back(base);
		TerrainLayer slope;
		slope.shape = TerrainLayer::Shape::Level;
		slope.mask.axis = { 0, 1, 0 };
		slope.mask.outside = 0.0;
		if (terrain_kind == 0) {
			slope.height = 160.0;
			slope.mask.inner_cos = 0.006;
			slope.mask.outer_cos = -0.006;
			t.layers.push_back(slope);
		} else if (terrain_kind == 1) {
			slope.height = 36.0;
			slope.mask.inner_cos = 0.002;
			slope.mask.outer_cos = 0.0;
			t.layers.push_back(slope);
			slope.mask.axis = { 0, -1, 0 };
			t.layers.push_back(slope);
		}
		t.finish();
		SettlementSearch settings;
		const auto radial = t.plan_settlement(site, settings);
		REQUIRE(radial.clusters.size() == 4);
		CHECK(radial.homes == 51);
		CHECK(radial.links.size() == 3);
		CHECK(t.with_settlements({ radial })->check_surface(radial, settings));
		double north = 0, south = 0;
		for (const auto &cluster : radial.clusters) {
			north = std::max(north, cluster.centre.y * t.radius);
			south = std::min(south, cluster.centre.y * t.radius);
			CHECK(cluster.plane.dry_clearance >= settings.plots.dry_margin);
		}
		if (terrain_kind == 0) {
			CHECK(t.ground(Vec3(t.radius, -100, 0).normalized()) < 0.0);
			CHECK(north > 70.0);
			CHECK(radial.moved_satellites > 0);
		} else if (terrain_kind == 1) {
			CHECK(north > 60.0);
			CHECK(south < -60.0);
		} else {
			settings.linear = true;
			const auto linear = t.plan_settlement(site, settings);
			REQUIRE(linear.clusters.size() == 4);
			CHECK(linear.clusters.front().plane.elevation == 1080.0);
			CHECK(linear.homes == radial.homes);
			CHECK((linear.clusters.back().centre - radial.clusters.back().centre).length() * t.radius > 20.0);
		}
	}
}

TEST_CASE("settlement industry can fail independently or reach a separately elevated facility") {
	Terrain t;
	TerrainLayer hill;
	hill.shape = TerrainLayer::Shape::Level;
	hill.height = 42.0;
	hill.mask.axis = { 0, 1, 0 };
	hill.mask.outside = 0.0;
	hill.mask.inner_cos = 0.004;
	hill.mask.outer_cos = -0.004;
	t.layers.push_back(hill);
	t.finish();
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	site.seed = 21;
	site.settlement = SettlementRequest{ SettlementWeights::SmallVillage, 15, 1, 170, false, true };
	SettlementSearch settings;
	auto housing = t.plan_settlement(site, settings);
	REQUIRE(housing.clusters.size() == 1);
	auto blocked = housing;
	TerrainStamp keep;
	keep.kind = TerrainStamp::Kind::Flat;
	keep.direction = site.direction;
	keep.size = 10;
	keep.keeps_free = true;
	auto unavailable = t;
	unavailable.stamps.push_back(keep);
	unavailable.finish();
	settings.industry_attempts = 2;
	unavailable.plan_industry(site, blocked, settings, {});
	REQUIRE(blocked.attempts.industry_requested > 0);
	CHECK(blocked.attempts.industry_space == 2 * blocked.attempts.industry_requested);
	CHECK(blocked.facilities.empty());
	CHECK(blocked.homes == housing.homes);
	CHECK(blocked.clusters[0].plots.size() == housing.clusters[0].plots.size());
	settings.industry_attempts = 14;
	t.plan_industry(site, housing, settings, {});
	REQUIRE_FALSE(housing.facilities.empty());
	const auto surface = t.with_settlements({ housing });
	CHECK(surface->check_surface(housing, settings));
	CHECK(surface->works().size() == housing.facilities.size());
	double rise = 0.0;
	for (const auto &plant : housing.facilities) {
		CHECK(plant.access.peak_grade <= 0.150001);
		CHECK(plant.access.from == 0);
		CHECK(plant.access.length > 0.0);
		rise = std::max(rise, std::abs(plant.elevation - housing.clusters[0].plane.elevation));
	}
	CHECK(rise > 1.0);
}

TEST_CASE("settlement clearance respects fixed sites, retry budgets and enabled downgrade categories") {
	Terrain t;
	TerrainLayer level;
	level.shape = TerrainLayer::Shape::Level;
	level.height = 55.0;
	t.layers.push_back(level);
	TerrainStamp site;
	site.kind = TerrainStamp::Kind::Village;
	site.direction = { 1, 0, 0 };
	site.size = 200.0;
	site.settlement = SettlementRequest{ SettlementWeights::SmallVillage, 18, 1, 180 };
	TerrainStamp obstacle;
	obstacle.kind = TerrainStamp::Kind::Flat;
	obstacle.direction = Vec3(t.radius, 66.0, 0).normalized();
	obstacle.size = 10.0;
	obstacle.protected_site = true;
	t.stamps.push_back(obstacle);
	t.finish();
	SettlementSearch search;
	search.centre_retries = 0;
	search.allow_downgrade = false;
	const auto reduced = t.plan_settlement(site, search);
	CHECK(reduced.category == SettlementWeights::SmallVillage);
	CHECK(reduced.homes == 11);
	// Shrink the clear radius until even the smallest small village cannot fit.
	// Allow 39 m for housing after the obstacle, blend and gap, below the 11-home minimum.
	t.stamps.front().direction = Vec3(t.radius, 61.0, 0).normalized();
	t.finish();
	CHECK(t.plan_settlement(site, search).clusters.empty());
	search.allow_downgrade = true;
	const auto smaller = t.plan_settlement(site, search);
	REQUIRE(smaller.category == SettlementWeights::Hamlet);
	CHECK(smaller.homes >= 5);
	CHECK(smaller.attempts.clearance > 0);
	search.centre_retries = 8;
	const auto shifted = t.plan_settlement(site, search);
	CHECK(shifted.category == SettlementWeights::SmallVillage);
	CHECK(shifted.homes == 18);
	CHECK(shifted.centre_shift > 0.0);
	site.settlement->fixed = true;
	CHECK(t.plan_settlement(site, search).clusters.empty());
	site.settlement->fixed = false;
	search.centre_retries = 0;
	TerrainScatter rule;
	rule.kind = TerrainStamp::Kind::Village;
	rule.share = 0.0;
	rule.settlement_weights.weights[SettlementWeights::Hamlet] = 0.0;
	t.scatters.push_back(rule);
	t.finish();
	site.settlement_rule = 0;
	CHECK(t.plan_settlement(site, search).clusters.empty());
}

TEST_CASE("residential clusters keep one centre and independent local planes") {
	Terrain terrain;
	TerrainLayer hill;
	hill.shape = TerrainLayer::Shape::Level;
	hill.height = 120.0;
	hill.mask.axis = { 0, 0, -1 };
	hill.mask.outside = 0.0;
	hill.mask.inner_cos = 0.004;
	hill.mask.outer_cos = -0.004;
	terrain.layers.push_back(hill);
	const auto main = terrain.plan_cluster({ 1, 0, 0 }, 60, 8, true, 21).value();
	const auto next = terrain.plan_cluster({ 1, 0, -0.002 }, 60, 8, false, 22, 0.0).value();
	CHECK(main.central);
	CHECK_FALSE(next.central);
	CHECK(main.plan.square > 0.0);
	CHECK(next.plan.square == 0.0);
	CHECK(next.reference_height({}) > main.reference_height({}) + 30);
	CHECK(main.reference_height({ 30, 0 }) == doctest::Approx(main.plane.elevation));
	CHECK(next.reference_height({ 30, 0 }) > next.plane.elevation);
	CHECK(main.smoothing_at({}) > 0.0);
	CHECK(main.smoothing_at({ 60 + main.blend_width / 2, 0 }) == doctest::Approx(main.smoothing / 2));
	CHECK(main.smoothing_at({ 60 + main.blend_width, 0 }) == 0.0);
	CHECK_FALSE(terrain.plan_cluster({ 1, 0, 0 }, 25, 30, true, 21).has_value());
	CHECK_FALSE(terrain.plan_cluster({ 1, 0, 0 }, 60, 0, true, 21).has_value());
}

TEST_CASE("residential foundations preserve flat ground and reject wet or conflicting plans atomically") {
	Terrain t;
	TerrainLayer level;
	level.shape = TerrainLayer::Shape::Level;
	level.height = 20.0;
	t.layers.push_back(level);
	auto cluster = t.plan_cluster({ 1, 0, 0 }, 60, 12, true, 17).value();
	PlotLimits wet;
	wet.water_level = 19.9;
	CHECK_FALSE(t.fit_plots(cluster, wet));
	CHECK(cluster.plots.empty());
	auto collision = cluster;
	collision.plan.houses.back() = collision.plan.houses.front();
	CHECK_FALSE(t.fit_plots(collision));
	CHECK(collision.plots.empty());
	REQUIRE(t.fit_plots(cluster));
	for (const auto &plot : cluster.plots) {
		CHECK_FALSE(plot.pad);
		CHECK_FALSE(plot.ramp);
		CHECK(plot.shift == 0.0);
		CHECK(plot.base == 20.0);
	}
	// The same bearing reserve is possible on the 1.3 m house base but not the 1.2 m mill.
	PlotLimits deep;
	deep.support_margin = 1.25;
	auto single = t.plan_cluster({ 1, 0, 0 }, 40, 1, false, 5).value();
	auto mill = single;
	REQUIRE(t.fit_plots(single, deep));
	mill.plan.houses[0].kind = Village::House::Mill;
	mill.plan.houses[0].half_x = mill.plan.houses[0].half_y = 3.4;
	CHECK_FALSE(t.fit_plots(mill, deep));
	CHECK(t.fit_plots(mill));
}

TEST_CASE("residential pads support uphill downhill and cross-slope doorways without moving street junctions") {
	Terrain t;
	TerrainLayer hill;
	hill.shape = TerrainLayer::Shape::Level;
	hill.height = 144.0;
	hill.mask.axis = { 0, 0, -1 };
	hill.mask.outside = 0.0;
	hill.mask.inner_cos = 0.004;
	hill.mask.outer_cos = -0.004;
	t.layers.push_back(hill);
	for (double turn : { 0.0, pi / 2, -pi / 2 }) {
		auto cluster = t.plan_cluster({ 1, 0, 0 }, 60, 12, true, 115, turn).value();
		auto original = cluster;
		PlotLimits no_edits;
		no_edits.max_fill = no_edits.max_cut = 0.0;
		CHECK_FALSE(t.fit_plots(cluster, no_edits));
		REQUIRE(t.fit_plots(cluster));
		int pads = 0;
		for (size_t i = 0; i < cluster.plots.size(); ++i) {
			const auto &plot = cluster.plots[i];
			pads += plot.pad;
			const auto &house = cluster.plan.houses[i];
			const auto &path = cluster.plan.ways[cluster.plan.ways.size() - cluster.plots.size() + i].points;
			CHECK(t.cluster_height(cluster, path.front()) == doctest::Approx(plot.base));
			CHECK(t.cluster_height(cluster, path.back()) == doctest::Approx(t.cluster_height(original, path.back())));
			CHECK(plot.peak_grade <= 0.150001);
			CHECK(plot.fill <= 2.5);
			CHECK(plot.cut <= 2.5);
			const double level = t.cluster_height(cluster, house.at);
			CHECK(level >= plot.base - house.foundation_depth() + 0.15);
			CHECK(level <= plot.base + 0.1);
		}
		CHECK(pads > 0);
	}
	t.layers[0].height = 600.0;
	auto steep = t.plan_cluster({ 1, 0, 0 }, 60, 12, true, 115, pi / 2).value();
	CHECK_FALSE(t.fit_plots(steep));
}

TEST_CASE("residential cluster streets reach every door and lots fit their radius") {
	using Node = std::pair<double, double>;
	for (uint32_t seed = 0; seed < 12; ++seed) {
		for (bool central : { false, true }) {
			for (int homes : { 5, 8, 10, 17, 28, 44 }) {
				const double radius = homes <= 8 ? 40 : homes <= 10 ? 55 : homes <= 28 ? 80 : 110;
				const auto made = plan_neighbourhood(homes, radius, central, seed);
				REQUIRE(made.has_value());
				const Village &plan = *made;
				CHECK(std::count_if(plan.things.begin(), plan.things.end(), [](const auto &t) { return t.kind == Village::Thing::Well; }) == int(central));
				CHECK(std::count_if(plan.houses.begin(), plan.houses.end(), [](const auto &h) { return h.kind <= Village::House::Corner; }) == homes);
				std::map<Node, std::vector<Node>> links;
				for (const auto &way : plan.ways) {
					for (size_t i = 1; i < way.points.size(); ++i) {
						const auto a = way.points[i - 1], b = way.points[i];
						links[{ a.x, a.y }].push_back({ b.x, b.y });
						links[{ b.x, b.y }].push_back({ a.x, a.y });
					}
				}
				std::set<Node> seen;
				std::vector<Node> pending{ links.begin()->first };
				while (!pending.empty()) {
					const auto at = pending.back();
					pending.pop_back();
					if (seen.insert(at).second) {
						pending.insert(pending.end(), links.at(at).begin(), links.at(at).end());
					}
				}
				CHECK(seen.size() == links.size());
				for (size_t i = 0; i < plan.houses.size(); ++i) {
					const auto &h = plan.houses[i];
					const auto &door = plan.ways[plan.ways.size() - plan.houses.size() + i].points.front();
					CHECK(door.x == h.entrance().x);
					CHECK(door.y == h.entrance().y);
					CHECK(std::hypot(std::abs(h.at.x) + h.half_x, std::abs(h.at.y) + h.half_y) <= radius);
					for (size_t j = 0; j < i; ++j) {
						const auto &other = plan.houses[j];
						CHECK((std::abs(h.at.x - other.at.x) >= h.half_x + other.half_x + 3.0 ||
								std::abs(h.at.y - other.at.y) >= h.half_y + other.half_y + 3.0));
					}
				}
			}
		}
	}
}

TEST_CASE("village placement scales requests before rounding and caps each size separately") {
	TerrainScatter rule;
	rule.kind = TerrainStamp::Kind::Village;
	rule.share = 0.00019;
	CHECK(rule.listed_attempts(200000.0, 260.0) == 803);
	rule.village_density_multiplier = 3.0;
	CHECK(rule.listed_attempts(200000.0, 260.0) == 2409);
	CHECK(rule.listed_attempts(200000.0, 130.0) == 4500);
	rule.village_attempt_limit = 1500;
	CHECK(rule.listed_attempts(200000.0, 260.0) == 1500);
	rule.village_density_multiplier = 1e20;
	CHECK(rule.listed_attempts(200000.0, 260.0) == 1500);
	rule.village_density_multiplier = 0.5;
	CHECK(rule.listed_attempts(200000.0, 260.0) == 402);
	rule.village_density_multiplier = 0.0;
	CHECK(rule.listed_attempts(200000.0, 260.0) == 0);
	rule.village_density_multiplier = 1.0;
	rule.village_attempt_limit = 0;
	CHECK(rule.listed_attempts(200000.0, 260.0) == 0);
	rule.village_density_multiplier = 3.0;
	using Kind = TerrainStamp::Kind;
	for (auto kind : { Kind::Cave, Kind::Canyon, Kind::Volcano, Kind::ShieldVolcano }) {
		rule.kind = kind;
		CHECK(rule.listed_attempts(200000.0, 260.0) == 803);
		CHECK(rule.listed_attempts(200000.0, 130.0) == 1500);
	}
}

TEST_CASE("settlement weights normalize, disable categories and reject invalid rules") {
	SettlementWeights mix;
	const auto p = mix.probabilities();
	REQUIRE(p.has_value());
	for (int i = 0; i < SettlementWeights::Count; ++i) {
		CHECK((*p)[i] == doctest::Approx((8.0 - i) / 30.0));
	}
	mix.weights = { 0, 0, 1.5, 0, 0.5 };
	const auto two = mix.probabilities();
	REQUIRE(two.has_value());
	CHECK((*two)[SettlementWeights::StandardVillage] == doctest::Approx(0.75));
	CHECK((*two)[SettlementWeights::SmallTown] == doctest::Approx(0.25));
	for (uint32_t seed = 0; seed < 1000; ++seed) {
		const auto category = request_settlement(seed, *two).category;
		CHECK((category == SettlementWeights::StandardVillage || category == SettlementWeights::SmallTown));
	}
	mix.weights.fill(std::numeric_limits<double>::max());
	CHECK(mix.probabilities().value()[0] == doctest::Approx(0.2));
	for (double bad : { -1.0, std::numeric_limits<double>::infinity(), std::numeric_limits<double>::quiet_NaN() }) {
		mix.weights[1] = bad;
		CHECK_FALSE(mix.probabilities().has_value());
	}
	mix.weights.fill(0.0);
	CHECK_FALSE(mix.probabilities().has_value());
}

TEST_CASE("settlement requests cover both endpoints of each category and repeat for the same seed") {
	using Triple = std::array<int, 3>;
	const Triple low[] = { { 5, 1, 80 }, { 11, 1, 140 }, { 25, 1, 220 }, { 45, 2, 350 }, { 75, 4, 600 } };
	const Triple high[] = { { 10, 1, 140 }, { 24, 1, 220 }, { 44, 2, 350 }, { 74, 4, 600 }, { 150, 7, 1000 } };
	for (int i = 0; i < SettlementWeights::Count; ++i) {
		SettlementWeights::Values only{};
		only[i] = 1.0;
		Triple smallest = high[i], largest = low[i];
		for (uint32_t seed = 0; seed < 10000; ++seed) {
			const auto r = request_settlement(seed, only);
			REQUIRE(r.category == i);
			const Triple values = { r.homes, r.clusters, r.span_m };
			for (int k = 0; k < 3; ++k) {
				smallest[k] = std::min(smallest[k], values[k]);
				largest[k] = std::max(largest[k], values[k]);
			}
		}
		CHECK(smallest == low[i]);
		CHECK(largest == high[i]);
	}
	const auto mix = SettlementWeights{}.probabilities().value();
	std::array<int, SettlementWeights::Count> counts{};
	for (uint32_t seed = 0; seed < 10000; ++seed) {
		const auto a = request_settlement(seed, mix);
		const auto b = request_settlement(seed, mix);
		CHECK((a.category == b.category && a.homes == b.homes && a.clusters == b.clusters && a.span_m == b.span_m));
		++counts[a.category];
	}
	for (int i = 0; i < SettlementWeights::Count; ++i) {
		CHECK(std::abs(counts[i] / 10000.0 - mix[i]) < 0.02);
	}
}

TEST_CASE("works stand on level ground, beside villages and not in them") {
	Terrain t;
	t.radius = 200000.0;
	TerrainLayer land;
	land.height = 300.0;
	land.wavelength = 60000.0;
	land.finest = 100.0;
	t.layers.push_back(land);
	TerrainScatter rule;
	rule.kind = TerrainStamp::Kind::Village;
	rule.smallest = 170.0;
	rule.largest = 260.0;
	rule.share = 0.0002;
	rule.lowest = 7.0;
	rule.industry = 1.0;
	t.scatters.push_back(rule);
	t.finish();
	const auto works = t.works();
	const auto villages = t.villages();
	CHECK(villages.size() > 100);
	CHECK(works.size() > villages.size());
	int kinds[4] = {};
	for (const auto &w : works) {
		++kinds[w.stamp.variant];
		const Vec3 middle = w.stamp.direction * t.radius;
		double nearest = 1e30;
		for (const auto &v : villages) {
			nearest = std::min(nearest, (v.stamp.direction * t.radius - middle).length() - v.stamp.size - w.stamp.size);
		}
		CHECK(nearest > 0.0);
		CHECK(nearest < 300.0);
		if (w.works->is_levelled()) {
			for (const Works::Area &slab : w.works->slabs) {
				const Vec3 d = (middle + w.east * slab.at.x + w.north * slab.at.y).normalized();
				if (std::hypot(slab.at.x, slab.at.y) < 0.75 * w.stamp.size) {
					CHECK(std::abs(t.ground(d) - w.base) < 0.02);
				}
				CHECK(t.is_kept_free(d, true));
			}
		} else {
			CHECK(w.works->masts.size() == 5);
		}
	}
	for (const int count : kinds) {
		CHECK(count > 10);
	}
	// The same again.
	Terrain again = t;
	std::vector<Terrain::SettlementAttempt> trace;
	again.finish(&trace);
	CHECK(trace.size() == static_cast<size_t>(rule.listed_attempts(t.radius, rule.largest)));
	size_t accepted = 0, facilities = 0;
	for (const auto &attempt : trace) {
		if (attempt.outcome == Terrain::SettlementAttempt::Placed) {
			REQUIRE(accepted < villages.size());
			CHECK(attempt.category == villages[accepted].stamp.settlement->category);
			CHECK(attempt.industry);
			++accepted;
		} else {
			CHECK_FALSE(attempt.industry);
			CHECK(attempt.facilities == 0);
		}
		facilities += attempt.facilities;
	}
	CHECK(accepted == villages.size());
	CHECK(facilities == works.size());
	CHECK(again.works().size() == works.size());
	CHECK((again.works().back().stamp.direction - works.back().stamp.direction).length() == 0.0);
}

TEST_CASE("neighbours of the same size share their points exactly") {
	Terrain t = example();
	t.finish();
	const Vec3 d = Vec3(0.1, 0.9, 0.3).normalized();
	const double size = 256.0;
	const Vec3 on = d * (t.radius + t.ground(d));
	const Vec3 a(std::floor(on.x / size) * size + 0.5 * size, std::floor(on.y / size) * size + 0.5 * size, std::floor(on.z / size) * size + 0.5 * size);
	const Vec3 b = a + Vec3(size, 0, 0);
	const TerrainMesh left = build_terrain_mesh(t, a, size), right = build_terrain_mesh(t, b, size);
	std::set<std::array<long long, 3>> points;
	const auto rounded = [](const TerrainMesh &m, size_t i, const Vec3 &c) {
		return std::array<long long, 3>{ std::llround((c.x + m.positions[3 * i]) * 200), std::llround((c.y + m.positions[3 * i + 1]) * 200), std::llround((c.z + m.positions[3 * i + 2]) * 200) };
	};
	int shared = 0, expected = 0;
	for (size_t i = 0; i < left.surface_points; ++i) {
		points.insert(rounded(left, i, a));
	}
	for (size_t i = 0; i < right.surface_points; ++i) {
		if (right.positions[3 * i] < -0.5 * size) {
			++expected;
			shared += static_cast<int>(points.count(rounded(right, i, b)));
		}
	}
	CHECK(expected > 5);
	CHECK(shared >= expected - 1); // One may be rounded to the other side.
}

TEST_CASE("the tree covers the view and follows the eye") {
	for (const double radius : { 200000.0, 6371000.0 }) {
		auto t = std::make_shared<Terrain>(example(radius));
		t->finish();
		auto workers = std::make_shared<Workers>();
		TerrainTree tree(t, workers);
		const Vec3 d = Vec3(0.4, 0.5, -0.7).normalized();
		int removed = 0;
		tree.removed = [&](TerrainNode &) { ++removed; };
		for (const double height : { 2.0, 3000.0, 100000.0, 5e6 }) {
			TerrainTree::View view;
			view.sea = -20.0;
			view.eye = d * (radius + t->ground(d) + height);
			const double start = seconds();
			int rounds = 0, built = 0, samples = 0;
			size_t triangles = 0;
			double slowest = 0.0;
			const std::vector<TerrainNode *> *drawn = nullptr;
			do {
				const double before = seconds();
				drawn = &tree.update(view);
				slowest = std::max(slowest, seconds() - before);
				for (std::vector<TerrainNode *> done = tree.finished(); !done.empty(); done = tree.finished()) {
					TerrainNode *node = done.front();
					++built;
					samples += node->job->mesh.samples;
					triangles += node->job->mesh.indices.size() / 3;
					tree.set_ready(node);
				}
				std::this_thread::sleep_for(std::chrono::microseconds(200));
				REQUIRE(++rounds < 200000);
			} while (!tree.complete());
			// Under the eye the ground is drawn once.
			int covering = 0;
			const Vec3 below = d * (radius + t->ground(d));
			double finest = 1e30;
			for (const TerrainNode *node : *drawn) {
				const Vec3 off = below - node->center;
				covering += std::max({ std::abs(off.x), std::abs(off.y), std::abs(off.z) }) <= 0.5 * node->size;
				finest = std::min(finest, node->size);
			}
			CHECK(covering == 1);
			if (height < 10.0) {
				CHECK(finest <= 16.0);
			}
			if (print_times) {
				std::printf("R %7.0f km, height %9.0f m: %4d built, %4zu drawn, %5.2f M triangles built, %5.2f s, %5.0f samples each, update %.2f ms\n", radius / 1000,
						height, built, drawn->size(), triangles / 1e6, seconds() - start, static_cast<double>(samples) / std::max(built, 1), slowest * 1000);
			}
		}
		CHECK(removed > 0);
	}
}

TEST_CASE("a change of the terrain rebuilds only what it touches") {
	Terrain first = example();
	first.finish();
	Terrain second = first;
	TerrainStamp hill;
	hill.direction = Vec3(0.4, 0.5, -0.7).normalized();
	hill.size = 100.0;
	hill.height = 50.0;
	second.stamps.push_back(hill);
	second.finish();
	TerrainTree tree(std::make_shared<Terrain>(first), std::make_shared<Workers>());
	TerrainTree::View view;
	view.eye = hill.direction * (first.radius + first.ground(hill.direction) + 300.0);
	int built = 0;
	const auto finish = [&] {
		built = 0;
		do {
			tree.update(view);
			for (std::vector<TerrainNode *> done = tree.finished(); !done.empty(); done = tree.finished()) {
				TerrainNode *node = done.front();
				++built;
				tree.set_ready(node);
			}
			std::this_thread::sleep_for(std::chrono::microseconds(200));
		} while (!tree.complete());
	};
	finish();
	const int all = built;
	const size_t before = tree.update(view).size();
	tree.change(std::make_shared<Terrain>(second), { { hill.direction * second.radius, 200.0 } });
	CHECK(tree.update(view).size() >= before - 5); // The old ground stays until the new one is ready.
	finish();
	CHECK(built > 3);
	CHECK(built < all / 3);
}

TEST_CASE("an empty cube may take finished ones with it") {
	// Quick jumps to and fro, and slow taking over: whatever was removed must not be offered any more.
	auto t = std::make_shared<Terrain>(example());
	t->finish();
	std::set<uint64_t> gone;
	TerrainTree tree(t, std::make_shared<Workers>());
	tree.removed = [&](TerrainNode &node) { gone.insert(node.id); };
	int lost = 0;
	for (int i = 0; i < 60; ++i) {
		const Vec3 d = Vec3(std::cos(i * 0.7), 0.3 * std::sin(i * 1.3), std::sin(i * 0.7)).normalized();
		TerrainTree::View view;
		view.eye = d * (t->radius + t->ground(d) + (i % 3 ? 40.0 : 4000.0));
		for (int k = 0; k < 6; ++k) {
			tree.update(view);
			std::this_thread::sleep_for(std::chrono::milliseconds(3));
			std::vector<uint64_t> offered;
			for (const TerrainNode *node : tree.finished()) {
				offered.push_back(node->id);
			}
			for (std::vector<TerrainNode *> done = tree.finished(); !done.empty(); done = tree.finished()) {
				REQUIRE(gone.count(done.front()->id) == 0);
				tree.set_ready(done.front());
			}
			for (const uint64_t id : offered) {
				lost += gone.count(id) ? 1 : 0;
			}
		}
	}
	CHECK(lost > 0); // Otherwise this test has shown nothing.
}

TEST_CASE("craters that are dug during the game") {
	Terrain t;
	t.radius = 54540.0;
	TerrainLayer hills;
	hills.height = 300.0;
	hills.wavelength = 9000.0;
	t.layers.push_back(hills);
	t.finish();
	const Vec3 middle = Vec3(1.0, 0.3, -0.2).normalized(), side = middle.any_perpendicular().normalized();
	TerrainStamp crater;
	crater.kind = TerrainStamp::Kind::Crater;
	crater.direction = middle;
	crater.size = 5.0;
	crater.height = 1.5;
	crater.roughness = 0.0;
	crater.soot = 0.9;
	crater.keeps_free = true;
	const std::shared_ptr<const Terrain> dug = t.with_dug({ crater });
	const auto at = [&](double metres) { return (middle * t.radius + side * metres).normalized(); };
	CHECK(dug->ground(at(0.0)) - t.ground(at(0.0)) == doctest::Approx(-1.5).epsilon(0.02));
	CHECK(dug->ground(at(5.0)) > t.ground(at(5.0)) + 0.2); // The rim.
	CHECK(dug->ground(at(11.0)) == doctest::Approx(t.ground(at(11.0))).epsilon(1e-9)); // And nothing beyond.
	CHECK(dug->is_kept_free(at(4.0)));
	CHECK(!dug->is_kept_free(at(7.0)));
	CHECK(dug->lowest() <= t.lowest());
	const Terrain::Region region = dug->collect(middle * t.radius, 20.0, 0.25);
	CHECK(dug->soot(region, at(0.0)) > 0.85);
	CHECK(dug->soot(region, at(12.0)) == 0.0);
	// Without them again, everything is as before.
	CHECK(dug->with_dug({})->ground(at(0.0)) == t.ground(at(0.0)));
	const TerrainMesh mesh = build_terrain_mesh(*dug, middle * (t.radius + t.ground(middle)), 16.0);
	REQUIRE(mesh.soot.size() == mesh.heights.size());
	CHECK(*std::max_element(mesh.soot.begin(), mesh.soot.end()) > 0.8);
	CHECK(build_terrain_mesh(t, middle * (t.radius + t.ground(middle)), 16.0).soot.empty());
}

TEST_CASE("a new crater is drawn everywhere on the planet") {
	Terrain bare;
	bare.radius = 54540.0;
	TerrainLayer hills;
	hills.height = 300.0;
	hills.wavelength = 9000.0;
	bare.layers.push_back(hills);
	bare.finish();
	auto workers = std::make_shared<Workers>();
	Random random(17);
	for (int i = 0; i < 40; ++i) {
		const Vec3 place = Vec3(random.next() - 0.5, random.next() - 0.5, random.next() - 0.5).normalized();
		CAPTURE(place.x);
		CAPTURE(place.y);
		CAPTURE(place.z);
		const auto terrain = std::make_shared<const Terrain>(bare);
		TerrainTree tree(terrain, workers);
		TerrainTree::View view;
		view.eye = place * (bare.radius + bare.ground(place) + 8.0);
		view.pixels_per_cell = 60.0;
		const auto build = [&] {
			for (int k = 0; k < 20000; ++k) {
				tree.update(view);
				for (std::vector<TerrainNode *> done = tree.finished(); !done.empty(); done = tree.finished()) {
					tree.set_ready(done.front());
				}
				if (tree.complete()) {
					return;
				}
				std::this_thread::sleep_for(std::chrono::microseconds(200));
			}
		};
		build();
		REQUIRE(tree.complete());
		TerrainStamp crater;
		crater.kind = TerrainStamp::Kind::Crater;
		crater.direction = place;
		crater.size = 2.0;
		crater.height = 0.3;
		crater.soot = 0.8;
		const auto dug = terrain->with_dug({ crater });
		tree.change(dug, { { place * bare.radius, 4.3 } });
		// The cube that lies around the place must be built again.
		bool found = false;
		const Vec3 at = place * (bare.radius + bare.ground(place));
		for (const TerrainNode *node : tree.update(view)) {
			const Vec3 d = at - node->center;
			if (std::max({ std::abs(d.x), std::abs(d.y), std::abs(d.z) }) <= 0.5 * node->size) {
				found = true;
				CHECK(node->stale);
			}
		}
		CHECK(found);
	}
}
