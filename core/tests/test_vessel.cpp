#include "doctest.h"

#include <algorithm>
#include <cstdio>

#include "ign/vessel.hpp"

using namespace ign;

namespace {

const bool print_flight = false;

System home() {
	System s;
	Body sun;
	sun.id = "sun";
	sun.radius = 2.2e7;
	sun.mu = 274.0 * sun.radius * sun.radius;
	s.add(sun);
	Body planet;
	planet.id = "home";
	planet.parent = 0;
	planet.radius = 2e5;
	planet.mu = 9.81 * 4e10;
	planet.rotation_period = 4.25228571 * 3600.0;
	planet.orbit = Elements::from_semi_major_axis(4.696e9, 0.0167, 0.0, 0.0, 1.8, 0.0);
	s.add(planet);
	Body moon;
	moon.id = "moon";
	moon.parent = 1;
	moon.radius = 54540.0;
	moon.mu = 1.62 * moon.radius * moon.radius;
	moon.orbit = Elements::from_semi_major_axis(1.2067e7, 0.045, 0.09, 2.18, 5.5, 2.36);
	s.add(moon);
	return s;
}

// Triangles of a body of revolution around Y. Pairs of height and radius, from below.
std::vector<Vec3> turned(const std::vector<std::pair<double, double>> &outline, int sides = 24) {
	std::vector<Vec3> out;
	const auto at = [&](const std::pair<double, double> &p, int k) { return Vec3(p.second * std::cos(tau * k / sides), p.first, p.second * std::sin(tau * k / sides)); };
	for (size_t i = 0; i + 1 < outline.size(); ++i) {
		for (int k = 0; k < sides; ++k) {
			const Vec3 a = at(outline[i], k), b = at(outline[i], k + 1), c = at(outline[i + 1], k + 1), d = at(outline[i + 1], k);
			for (const Vec3 &p : { a, c, b, a, d, c }) {
				out.push_back(p);
			}
		}
	}
	return out;
}

VesselPart part(const char *name, int parent, double y, double height, double radius, double mass) {
	VesselPart p;
	p.name = name;
	p.parent = parent;
	p.center = Vec3(0, y, 0);
	p.height = height;
	p.radius = radius;
	p.dry_mass = mass;
	return p;
}

// About the rocket of the game: 11 m tall, two stages.
Vessel rocket() {
	Vessel v;
	VesselPart capsule = part("capsule", -1, 9.6, 1.7, 0.9, 850.0);
	capsule.wheel_torque = 3500.0;
	v.parts.push_back(capsule);
	VesselPart chute = part("chute", 0, 10.6, 0.4, 0.3, 70.0);
	chute.chute = 420.0;
	chute.chute_at = Vec3(0, 10.8, 0);
	chute.stage = 0;
	v.parts.push_back(chute);
	VesselPart shield = part("shield", 0, 8.6, 0.25, 0.95, 130.0);
	v.parts.push_back(shield);
	VesselPart upper_ring = part("upper_ring", 2, 8.4, 0.2, 0.9, 50.0);
	upper_ring.splits = true;
	upper_ring.stage = 1;
	v.parts.push_back(upper_ring);
	VesselPart tank = part("upper_tank", 3, 7.4, 1.7, 0.9, 150.0);
	tank.fuel = tank.capacity = 900.0;
	v.parts.push_back(tank);
	VesselPart engine = part("upper_engine", 4, 6.2, 0.9, 0.5, 170.0);
	engine.thrust = 32000.0;
	engine.exhaust_space = 3150.0;
	engine.exhaust_ground = 2000.0;
	engine.gimbal = 0.07;
	engine.nozzle = Vec3(0, 5.8, 0);
	engine.stage = 2;
	v.parts.push_back(engine);
	VesselPart lower_ring = part("lower_ring", 5, 6.0, 1.0, 0.9, 80.0);
	lower_ring.splits = true;
	lower_ring.stage = 2;
	v.parts.push_back(lower_ring);
	VesselPart big = part("lower_tank", 6, 3.3, 4.4, 0.9, 480.0);
	big.fuel = big.capacity = 3300.0;
	v.parts.push_back(big);
	VesselPart main = part("main_engine", 7, 0.6, 1.2, 0.7, 520.0);
	main.thrust = 125000.0;
	main.exhaust_space = 2850.0;
	main.exhaust_ground = 2550.0;
	main.gimbal = 0.09;
	main.nozzle = Vec3(0, 0.1, 0);
	main.stage = 3;
	for (int k = 0; k < 4; ++k) {
		const double a = 0.5 * pi * k;
		main.fins.push_back({ Vec3(std::cos(a) * 1.3, 0.8, std::sin(a) * 1.3), Vec3(-std::sin(a), 0, std::cos(a)), 0.7, 0.25 });
	}
	v.parts.push_back(main);
	v.wind = WindTable(turned({ { 0.0, 0.0 }, { 0.0, 0.6 }, { 1.0, 0.9 }, { 8.6, 0.9 }, { 10.3, 0.35 }, { 10.8, 0.25 }, { 10.9, 0.0 } }));
	return v;
}

struct Place {
	System system = home();
	double ground = 20.0;

	AirState air(const Flight &f) const {
		AirState a;
		const double height = f.motion.r.length() - 2e5;
		a.density = height < 35000.0 ? 1.225 * std::exp(-height / 2800.0) : 0.0;
		a.pressure = a.density / 1.225;
		a.velocity = system.spin(1).cross(f.motion.r);
		a.height = height - ground;
		return a;
	}
	void put(Vessel &v) const {
		const double lat = 7.2 * pi / 180.0;
		const Vec3 up = system.orientation(1, 0.0) * Vec3(std::cos(lat), std::sin(lat), 0.0);
		v.flight = { 1, 0.0, {} };
		v.flight.motion.r = up * (2e5 + ground + v.mass().center.y);
		v.flight.motion.v = system.spin(1).cross(v.flight.motion.r);
		const Vec3 axis = Vec3(0, 1, 0).cross(up);
		v.q = Quat::from_axis_angle(axis.normalized(), std::acos(up.y));
		v.set_spin(system.spin(1));
	}
};

} // namespace

TEST_CASE("the wind presses on what it sees") {
	// A closed cylinder, 1 m radius, 4 m long.
	const auto shape = turned({ { -2.0, 0.0 }, { -2.0, 1.0 }, { 2.0, 1.0 }, { 2.0, 0.0 } }, 48);
	const WindForce along = look_with_the_wind(shape, Vec3(0, -1, 0));
	CHECK(along.force.y / -pi == doctest::Approx(1.17).epsilon(0.04)); // Drag of a flat disc.
	CHECK(std::abs(along.force.x) < 0.05);
	CHECK(along.torque.length() < 0.1);
	const WindForce across = look_with_the_wind(shape, Vec3(1, 0, 0));
	CHECK(across.force.x > 5.0); // 8 m^2 seen from the side.
	CHECK(across.force.x < 8.0);
	// A second one behind the first is hidden.
	auto two = shape;
	for (const Vec3 &p : shape) {
		two.push_back(p + Vec3(0, -6, 0));
	}
	CHECK(look_with_the_wind(two, Vec3(0, -1, 0)).force.y == doctest::Approx(along.force.y).epsilon(0.02));
	// Pressure on one end turns it.
	const WindForce off = look_with_the_wind(turned({ { 0.0, 0.0 }, { 0.0, 1.0 }, { 4.0, 1.0 }, { 4.0, 0.0 } }, 48), Vec3(1, 0, 0));
	CHECK(off.torque.z == doctest::Approx(-2.0 * off.force.x).epsilon(0.02));
	const WindTable table(shape);
	for (const Vec3 &way : { Vec3(0, -1, 0), Vec3(1, 0, 0), Vec3(0.6, -0.64, 0.48) }) {
		const Vec3 exact = look_with_the_wind(shape, way).force;
		CHECK((table.at(way).force - exact).length() < 0.12 * exact.length());
	}
}

TEST_CASE("wind exposure: only the first surface owns each projected cell") {
	// Two square faces normal to Y. One is a shield in front of the other for +Y flow.
	const auto square = [](double y, double r) {
		return std::vector<Vec3>{ { -r, y, -r }, { r, y, -r }, { r, y, r },
			{ -r, y, -r }, { r, y, r }, { -r, y, r } };
	};
	const Vec3 up(0, 1, 0);
	const WindOwners owners{ 3, { 0, 0, 1, 1 } }; // Part 2 is a stowed item.
	for (const double radius : { 1.0, 0.5 }) {
		auto mesh = square(-1, radius);
		const auto back = square(1, 1);
		mesh.insert(mesh.end(), back.begin(), back.end());
		const WindTable tracked(mesh, 220, 40, owners), original(mesh);
		const auto front = tracked.exposed_areas(up * 230.0);
		REQUIRE(front.size() == 3);
		CHECK(front[0] == doctest::Approx(4 * radius * radius));
		CHECK(front[1] == doctest::Approx(4 - 4 * radius * radius));
		CHECK(front[2] == 0.0);
		const auto reverse = tracked.exposed_areas(-up);
		CHECK(reverse[0] == 0.0);
		CHECK(reverse[1] == doctest::Approx(4));
		CHECK(tracked.exposed_areas({}) == std::vector<double>(3, 0.0));
		CHECK(original.exposed_areas(up).empty());
		const auto oblique = tracked.exposed_areas({ 0.4, 1, 0 });
		CHECK(oblique[0] > 0);
		CHECK(oblique[1] > 0);
		CHECK(oblique[2] == 0.0);
		const auto paired = WindTable::paired(mesh, 220, 40, owners);
		const auto plain_pair = WindTable::paired(mesh);
		for (const Vec3 &flow : { up, -up, Vec3(0.6, -0.64, 0.48) }) {
			const auto compare = [&](const WindTable &a, const WindTable &b) {
				CHECK((a.at(flow).force - b.at(flow).force).length_squared() == 0);
				CHECK((a.at(flow).torque - b.at(flow).torque).length_squared() == 0);
			};
			compare(original, tracked);
			compare(plain_pair, paired);
			const auto one = paired.exposed_areas(flow);
			const auto other = paired.exposed_areas({ -flow.x, flow.y, flow.z });
			for (size_t i = 0; i < one.size(); ++i) {
				CHECK(one[i] == doctest::Approx(other[i]));
			}
		}
		auto changed = tracked;
		changed.forget_exposure();
		CHECK(changed.exposed_areas(up).empty());
		CHECK(tracked.exposed_areas(up) == front);
	}
}

TEST_CASE("nacelle: thermal-only geometry shields and heats without changing pressure or torque") {
	const auto square = [](double y, double r) {
		return std::vector<Vec3>{ { -r, y, -r }, { r, y, -r }, { r, y, r },
			{ -r, y, -r }, { r, y, r }, { -r, y, r } };
	};
	const auto motor = square(0, 1);
	const auto pressure = WindTable::paired(motor, 80, 40, { 2, { 0, 0 } });
	for (double radius : { 0.5, 1.0, 2.0 }) {
		auto mesh = motor;
		const auto duct = square(1, radius);
		mesh.insert(mesh.end(), duct.begin(), duct.end());
		const auto heated = WindTable::paired(mesh, 80, 40, { 2, { 0, 0, 1, 1 }, 2 });
		const auto front = heated.exposed_areas({ 0, -1, 0 });
		REQUIRE(front.size() == 2);
		CHECK(front[1] == doctest::Approx(4 * radius * radius));
		CHECK(front[0] == doctest::Approx(std::max(0.0, 4 - front[1])));
		const auto rear = heated.exposed_areas({ 0, 1, 0 });
		CHECK(rear[0] == doctest::Approx(4));
		CHECK(rear[1] == doctest::Approx(std::max(0.0, 4 * radius * radius - 4)));
		for (const Vec3 &flow : { Vec3(0, -1, 0), Vec3(0, 1, 0), Vec3(1, -2, 3).normalized() }) {
			CHECK((pressure.at(flow).force - heated.at(flow).force).length_squared() == 0);
			CHECK((pressure.at(flow).torque - heated.at(flow).torque).length_squared() == 0);
		}
		Vessel v;
		v.parts = { part("motor", -1, 0, 1, 1, 100), part("inlet", 0, 1, 1, 1, 100) };
		v.wind = heated;
		v.flight.motion.v = { 0, 340, 0 };
		v.update_temperatures({ 1.225, 1.0 }, 0.1);
		CHECK(v.parts[1].aero_flux > 0.0);
		CHECK((v.parts[0].aero_flux > 0.0) == (radius < 1.0));
	}
}

TEST_CASE("wind exposure: mirrored partial shadows, part order and heated area conservation") {
	const auto body = turned({ { -1, 0 }, { -1, 0.5 }, { 1, 0.5 }, { 1, 0 } });
	std::vector<Vec3> mesh;
	WindOwners owners;
	owners.parts = 2;
	for (int side : { -1, 1 }) {
		for (const auto &p : body) {
			mesh.push_back({ side * (0.7 + p.x), p.y, p.z }); // Exact reflected copies, including the polygon edges.
		}
		owners.triangle.insert(owners.triangle.end(), body.size() / 3, side < 0 ? 1 : 0);
	}
	const auto pair = WindTable::paired(mesh, 80, 32, owners);
	const auto all = WindTable::paired(mesh, 80, 32, { 1, std::vector<int>(mesh.size() / 3, 0) });
	for (double x : { 0.0, 0.1, 0.5, 1.0 }) {
		const Vec3 flow(x, 1 - x, 0);
		const auto a = pair.exposed_areas(flow), b = pair.exposed_areas({ -x, 1 - x, 0 });
		CHECK(a[0] == doctest::Approx(b[1]));
		CHECK(a[1] == doctest::Approx(b[0]));
		CHECK(a[0] + a[1] == doctest::Approx(all.exposed_areas(flow)[0]));
	}
	const auto side = pair.exposed_areas({ 1, 0, 0 });
	CHECK(side[1] > 4 * side[0]);
}

TEST_CASE("thermal: only exposed skin heats, without conduction or force-preview side effects") {
	Vessel v;
	v.parts = { part("shield", -1, 0, 0.3, 1, 100), part("capsule", 0, 1, 1, 1, 100) };
	v.wind = WindTable({ { -1, 0, -1 }, { 1, 0, -1 }, { 0, 0, 1 },
			{ -1, 1, -1 }, { 1, 1, -1 }, { 0, 1, 1 } }, 40, 24, { 2, { 0, 1 } });
	const AirState air{ 1.225, 1.0 };
	v.flight.motion.v = Vec3(0, -1200, 0);
	const double start = v.parts[0].temperature;
	v.forces(air, {}, v.mass(), 1.0);
	CHECK(v.parts[0].temperature == start);
	Vessel heavy = v;
	heavy.parts[0].heat_capacity = 2 * v.parts[0].thermal_capacity();
	heavy.consume(air, {}, 0.01);
	v.consume(air, {}, 0.01);
	CHECK(v.parts[0].temperature > heavy.parts[0].temperature);
	CHECK(heavy.parts[0].temperature > start);
	CHECK(v.parts[1].temperature == start);
	v.update_temperatures(air, 30);
	CHECK(v.parts[0].temperature < start + 720.0);
	CHECK(v.parts[1].temperature == start);
	v.q = Quat::from_axis_angle(Vec3(1, 0, 0), pi);
	v.update_temperatures(air, 0.1);
	CHECK(v.parts[1].temperature > start);
	AirState matching = air;
	matching.velocity = v.flight.motion.v;
	const double warm = v.parts[1].temperature;
	v.update_temperatures(matching, 1);
	CHECK(v.parts[1].temperature < warm);
}

TEST_CASE("thermal visuals: scorch follows direct heating, persists and never consumes material") {
	Vessel v;
	v.parts = { part("shield", -1, 0, 0.3, 1, 130), part("back", 0, 1, 0.3, 1, 130) };
	v.wind = WindTable({ { -1, 0, -1 }, { 1, 0, -1 }, { 0, 0, 1 },
			{ -1, 1, -1 }, { 1, 1, -1 }, { 0, 1, 1 } }, 40, 24, { 2, { 0, 1 } });
	v.flight.motion.v = Vec3(0, -1200, 0);
	Vessel plain = v;
	v.parts[0].ablative = v.parts[1].ablative = true;
	const double before = v.mass().mass;
	const AirState air{ 1.225, 1.0 };
	v.update_temperatures(air, 1);
	plain.update_temperatures(air, 1);
	const double mark = v.parts[0].scorch;
	CHECK(mark > 0.0);
	CHECK(mark <= 1.0);
	CHECK(v.parts[0].heating_rate > 0.0);
	CHECK(v.parts[0].aero_flux > 0.0);
	CHECK(v.parts[1].scorch == 0.0);
	CHECK(v.parts[1].aero_flux == 0.0);
	CHECK(plain.parts[0].scorch == 0.0);
	CHECK(v.parts[0].temperature == plain.parts[0].temperature);
	v.update_temperatures({}, 1e6);
	CHECK(v.parts[0].heating_rate < 0.0);
	CHECK(v.parts[0].aero_flux == 0.0);
	CHECK(v.parts[0].scorch == mark);
	CHECK(v.mass().mass == before);
}

TEST_CASE("thermal: radiation, atmospheric cooling and warp") {
	Vessel hot;
	hot.parts = { part("tank", -1, 0, 1, 0.5, 100) };
	hot.parts[0].temperature = 900.0;
	hot.flight.motion.v = Vec3(8000, 0, 0);
	Vessel insulated = hot;
	insulated.parts[0].emissivity = 0;
	insulated.update_temperatures({}, 1e7);
	CHECK(insulated.parts[0].temperature == 900.0);
	insulated.flight.motion.v = {};
	Vessel thin = insulated;
	thin.update_temperatures({ 0.01225, 0.01 }, 5);
	insulated.update_temperatures({ 1.225, 1.0 }, 5);
	CHECK(thin.parts[0].temperature < 900);
	CHECK(insulated.parts[0].temperature < thin.parts[0].temperature);
	Vessel warp = hot;
	warp.update_temperatures({}, 120);
	for (int i = 0; i < 6000; ++i) {
		hot.update_temperatures({}, 0.02);
	}
	CHECK(hot.parts[0].temperature < 900);
	CHECK(warp.parts[0].temperature == doctest::Approx(hot.parts[0].temperature).epsilon(0.025));
	warp.update_temperatures({}, 1e9);
	CHECK(warp.parts[0].temperature == doctest::Approx(230));
	warp.update_temperatures({ 1.225, 1.0 }, 1e6);
	CHECK(warp.parts[0].temperature == doctest::Approx(293.15));
}

TEST_CASE("thermal: separation retains independent temperatures on both stages") {
	Vessel v = rocket();
	v.parts[0].temperature = 499.0;
	v.parts[6].temperature = 550.0;
	v.activate_stage();
	const auto fallen = v.activate_stage();
	REQUIRE(fallen.size() == 1);
	CHECK(v.parts[0].temperature == 499.0);
	CHECK(fallen.front().parts.front().temperature == 550.0);
}

TEST_CASE("thermal breakup: remove a branch point and a second part simultaneously without staging") {
	Vessel v;
	v.parts = { part("pilot", -1, 4, 1, 1, 100), part("tank", 0, 2, 2, 1, 100),
			part("engine", 1, 0, 1, 1, 50), part("other", 1, 1, 1, 1, 40), part("tip", 3, 1, 1, 1, 10) };
	v.parts[0].seats = v.parts[3].seats = 1;
	v.parts[1].fuel = 30;
	v.parts[2].running = true;
	v.parts[3].temperature = 411;
	v.flight.motion = { Vec3(10, 5, 20), Vec3(1, 2, 3) };
	v.q = Quat::from_axis_angle(Vec3(1, 0, 0), 0.3);
	v.set_spin(Vec3(0, 0, 2));
	const auto pieces = v.survivors({ 1, 4 }, 3);
	REQUIRE(pieces.size() == 3);
	CHECK(pieces.front().parts.front().name == "other");
	CHECK(pieces.front().parts.front().temperature == 411);
	double remaining = 0.0;
	for (const Vessel &one : pieces) {
		REQUIRE(one.parts.size() == 1);
		CHECK(one.parts.front().parent == -1);
		CHECK_FALSE(one.parts.front().running);
		remaining += one.mass().mass;
		const Vec3 offset = v.q * (one.mass().center - v.mass().center);
		CHECK((one.flight.motion.r - v.flight.motion.r - offset).length() < 1e-9);
		CHECK((one.flight.motion.v - v.flight.motion.v - v.spin().cross(offset)).length() < 1e-9);
		CHECK((one.spin() - v.spin()).length() < 1e-9);
	}
	CHECK(remaining == doctest::Approx(v.mass().mass - 130 - 10)); // Tank including fuel, and tip.
	const auto root_lost = v.survivors({ 0 }, 3);
	REQUIRE(root_lost.size() == 1);
	CHECK(root_lost.front().parts[2].parent == 0);
	CHECK(root_lost.front().parts[3].parent == 2);
	CHECK(v.survivors({ 0, 1, 2, 3, 4 }, -1).empty());
}

TEST_CASE("thermal breakup: a live step stops at the first threshold, not the end of a warp") {
	Place place;
	Vessel v = rocket();
	place.put(v);
	v.parts[0].temperature = 260;
	v.parts[0].failure_temperature = 260.00001;
	const auto air = [&](const Flight &f) { return place.air(f); };
	v.advance(place.system, air, {}, 0.25, true);
	CHECK(v.overheated());
	CHECK(v.flight.time > 0);
	CHECK(v.flight.time <= 0.02);
}

TEST_CASE("fuel, thrust and the change of speed agree with the rocket equation") {
	Vessel v = rocket();
	const auto stages = v.stages();
	REQUIRE(stages.size() == 5);
	const double full = v.mass().mass;
	CHECK(stages[1].stage == 3);
	CHECK(stages[1].speed_change == doctest::Approx(2850.0 * std::log(full / (full - 3300.0))).epsilon(1e-6));
	CHECK(stages[1].speed_change + stages[2].speed_change > 2400.0);
	// The same by flying, far away from everything.
	Place place;
	v.flight = { 0, 0.0, { Vec3(1e12, 0, 0), Vec3() } };
	v.activate_stage();
	CHECK(v.has_thrust());
	Controls c;
	c.throttle = 1.0;
	double time = 0.0;
	while (v.has_thrust()) {
		v.advance(place.system, [](const Flight &) { return AirState(); }, c, 0.02);
		time += 0.02;
	}
	CHECK(v.flight.motion.v.length() == doctest::Approx(stages[1].speed_change).epsilon(0.002));
	CHECK(time == doctest::Approx(stages[1].duration).epsilon(0.002));
	CHECK(v.mass().mass == doctest::Approx(full - 3300.0));
}

TEST_CASE("boosters burn out first and fall off to the sides") {
	Vessel v = rocket();
	const double alone = v.stages()[1].speed_change;
	// Two boosters on the big tank (part 7). The main engine is part 8.
	for (int side = 0; side < 2; ++side) {
		const double x = side ? 1.9 : -1.9;
		VesselPart ring = part("side_ring", 7, 3.0, 0.4, 0.2, 40.0);
		ring.center.x = 0.5 * x;
		ring.splits = true;
		ring.stage = 3;
		ring.eject = Vec3(x, 0, 0);
		ring.eject_speed = 3.0;
		v.parts.push_back(ring);
		VesselPart booster = part("booster", static_cast<int>(v.parts.size()) - 1, 3.0, 5.0, 0.6, 250.0);
		booster.center.x = x;
		booster.fuel = booster.capacity = 1200.0;
		booster.thrust = 90000.0;
		booster.exhaust_space = 2500.0;
		booster.exhaust_ground = 2300.0;
		booster.nozzle = Vec3(x, 0.4, 0);
		booster.solid = true;
		booster.stage = 4;
		v.parts.push_back(booster);
	}
	v.parts[8].stage = 4;
	const auto stages = v.stages();
	REQUIRE(stages.size() == 6);
	CHECK(stages[1].stage == 4);
	CHECK(stages[1].thrust_space == doctest::Approx(125000.0 + 180000.0));
	CHECK(stages[1].duration == doctest::Approx(1200.0 * 2500.0 / 90000.0).epsilon(0.01));
	CHECK(stages[2].stage == 3); // The main engine alone, with what is left.
	CHECK(stages[2].duration + stages[1].duration == doctest::Approx(3300.0 * 2850.0 / 125000.0).epsilon(0.01));
	CHECK(stages[1].speed_change + stages[2].speed_change > alone + 300.0);

	Place place;
	v.flight = { 0, 0.0, { Vec3(1e12, 0, 0), Vec3() } };
	v.activate_stage();
	Controls c; // No throttle at all.
	c.throttle = 0.0;
	double time = 0.0;
	CHECK(!v.next_stage_is_due());
	while (!v.next_stage_is_due() && time < 100.0) {
		c.throttle = 1.0;
		v.advance(place.system, [](const Flight &) { return AirState(); }, c, 0.02);
		time += 0.02;
	}
	CHECK(time == doctest::Approx(stages[1].duration).epsilon(0.01));
	CHECK(v.flight.motion.v.length() == doctest::Approx(stages[1].speed_change).epsilon(0.005));
	const auto fallen = v.activate_stage();
	REQUIRE(fallen.size() == 2);
	const Vec3 a = fallen[0].flight.motion.v - v.flight.motion.v, b = fallen[1].flight.motion.v - v.flight.motion.v;
	CHECK(a.length() > 2.5);
	CHECK(a.normalized().dot(b.normalized()) < -0.95); // Apart.
	CHECK(v.has_thrust());
}

TEST_CASE("fins move the centre of the air force down") {
	Vessel with = rocket(), without = rocket();
	without.parts[8].fins.clear();
	const double mass = with.mass().center.y;
	CHECK(with.air_center() < without.air_center() - 0.5);
	CHECK(without.air_center() > mass); // Wants to turn around.
	CHECK(with.air_center() > 0.0);
}

TEST_CASE("separating keeps the momentum, and the lower part has no command") {
	Vessel v = rocket();
	Place place;
	place.put(v);
	v.activate_stage();
	const double mass = v.mass().mass;
	const Vec3 before = v.flight.motion.v * mass;
	const auto fallen = v.activate_stage();
	REQUIRE(fallen.size() == 1);
	CHECK(fallen[0].mass().mass + v.mass().mass == doctest::Approx(mass));
	CHECK((v.flight.motion.v * v.mass().mass + fallen[0].flight.motion.v * fallen[0].mass().mass - before).length() < 1e-6 * before.length());
	CHECK((v.flight.motion.v - fallen[0].flight.motion.v).dot(v.q * Vec3(0, 1, 0)) > 0.8);
	CHECK(fallen[0].parts.size() == 3);
	CHECK(fallen[0].parts[0].parent == -1);
	CHECK(v.has_thrust()); // The upper engine burns.
	CHECK(fallen[0].current_stage() == -1);
}

TEST_CASE("the vessel turns to a wanted direction and stays there") {
	Vessel v = rocket();
	Place place;
	v.flight = { 0, 0.0, { Vec3(1e12, 0, 0), Vec3() } };
	Controls c;
	c.hold = Controls::Hold::Direction;
	for (const Vec3 &aim : { Vec3(1, 0, 0), Vec3(0, -1, 0), Vec3(0.3, 0.5, -0.8) }) {
		c.direction = aim.normalized();
		for (int i = 0; i < 60 * 40; ++i) {
			v.advance(place.system, [](const Flight &) { return AirState(); }, c, 1.0 / 60.0);
		}
		CHECK((v.q * Vec3(0, 1, 0)).dot(c.direction) > 0.9999);
		CHECK(v.spin().length() < 0.01);
	}
	// Released controls stop the turn.
	c.hold = Controls::Hold::Attitude;
	c.turn = Vec3(1, 0, 0);
	for (int i = 0; i < 120; ++i) {
		v.advance(place.system, [](const Flight &) { return AirState(); }, c, 1.0 / 60.0);
	}
	CHECK(v.spin().length() > 0.1);
	c.turn = Vec3();
	for (int i = 0; i < 60 * 20; ++i) {
		v.advance(place.system, [](const Flight &) { return AirState(); }, c, 1.0 / 60.0);
	}
	CHECK(v.spin().length() < 0.005);
}

TEST_CASE("the ready-made rocket reaches orbit, comes back and lands softly") {
	Vessel v = rocket();
	Place place;
	place.put(v);
	const auto air = [&](const Flight &f) { return place.air(f); };
	Controls c;
	c.throttle = 1.0;
	v.activate_stage();
	const double weight = v.mass().mass * 9.81;
	CHECK(v.forces(place.air(v.flight), c, v.mass(), 0.01).thrust / weight > 1.4);
	const double dt = 1.0 / 60.0;
	double most_pressure = 0.0, worst_angle = 0.0;
	const auto elements = [&] { return Elements::from_motion(v.flight.motion, place.system.body(1).mu); };
	const auto height = [&] { return v.flight.motion.r.length() - 2e5; };
	const auto say = [&](const char *what) {
		if (print_flight) {
			const Elements e = elements();
			std::printf("%-22s t %6.1f s, height %6.2f km, speed %6.0f m/s, orbit %7.1f x %7.1f km, mass %5.0f kg, fuel %4.0f\n", what, v.flight.time, height() / 1000, v.flight.motion.v.length(),
					(e.periapsis() - 2e5) / 1000, (e.apoapsis() - 2e5) / 1000, v.mass().mass, v.fuel_of_engines());
		}
	};
	const auto fly = [&](double pitch) {
		const Vec3 up = v.flight.motion.r.normalized(), east = Vec3(0, 1, 0).cross(up).normalized();
		c.hold = Controls::Hold::Direction;
		c.direction = up * std::sin(pitch) + east * std::cos(pitch);
		if (!v.has_thrust() && v.current_stage() == 2 && c.throttle > 0.0) {
			say("first stage empty");
			v.activate_stage();
		}
		const auto f = v.forces(place.air(v.flight), c, v.mass(), dt);
		most_pressure = std::max(most_pressure, f.pressure);
		if (f.pressure > 3000.0) {
			const Vec3 fast = (v.flight.motion.v - place.air(v.flight).velocity).normalized();
			worst_angle = std::max(worst_angle, std::acos(std::min(fast.dot(v.q * Vec3(0, 1, 0)), 1.0)));
		}
		v.advance(place.system, air, c, dt);
	};
	while (elements().apoapsis() < 2e5 + 45000.0 && v.flight.time < 600.0) {
		const double h = std::max(height() - 500.0, 0.0);
		fly(0.5 * pi * (1.0 - std::min(std::sqrt(h / 30000.0), 0.97)));
	}
	say("engine off");
	c.throttle = 0.0;
	while (elements().time_to_apoapsis(place.system.body(1).mu) > 25.0 && v.flight.motion.r.dot(v.flight.motion.v) > 0.0) {
		fly(0.0);
	}
	say("burn at the top");
	c.throttle = 1.0;
	while (elements().periapsis() < 2e5 + 40000.0 && v.flight.time < 1500.0) {
		fly(0.0);
	}
	c.throttle = 0.0;
	say("orbit");
	CHECK(elements().periapsis() > 2e5 + 39000.0);
	CHECK(elements().apoapsis() < 2e5 + 90000.0);
	double fuel = 0.0;
	for (const VesselPart &p : v.parts) {
		fuel += p.fuel;
	}
	CHECK(fuel > 250.0); // Enough left for mistakes and for the way back.
	CHECK(most_pressure < 60000.0);
	CHECK(worst_angle < 0.25);

	// Half a revolution later: back.
	for (int i = 0; i < 60 * 300; ++i) {
		v.advance(place.system, air, c, dt);
	}
	c.throttle = 1.0;
	while (elements().periapsis() > 2e5 + 5000.0 && v.has_thrust()) {
		c.direction = v.flight.motion.v.normalized() * -1.0;
		if ((v.q * Vec3(0, 1, 0)).dot(c.direction) < 0.98) {
			c.throttle = 0.0;
		} else {
			c.throttle = 1.0;
		}
		v.advance(place.system, air, c, dt);
	}
	say("on the way back");
	c.throttle = 0.0;
	const Vessel::Landing expected = v.landing(place.system, air, [&](const Flight &f) { return f.motion.r.length() - 2e5 - place.ground; }, 2e5 + 35000.0);
	CHECK(expected.lands);
	CHECK(v.activate_stage().size() == 1); // Only the capsule remains.
	v.wind = WindTable(turned({ { 8.45, 0.0 }, { 8.45, 0.9 }, { 8.7, 0.95 }, { 10.3, 0.35 }, { 10.8, 0.25 }, { 10.9, 0.0 } }));
	v.activate_stage();
	double hardest = 0.0;
	while (height() > place.ground + 1.0 && v.flight.time < 9000.0) {
		c.direction = (v.flight.motion.v - place.air(v.flight).velocity).normalized() * -1.0;
		const auto f = v.forces(place.air(v.flight), c, v.mass(), dt);
		hardest = std::max(hardest, f.force.length() / v.mass().mass / 9.81);
		v.advance(place.system, air, c, dt);
	}
	say("landed");
	// The prediction for the map was right, on the turning ground.
	const auto on_ground = [&](const Flight &f) { return place.system.orientation(1, f.time).conjugate() * f.motion.r; };
	const double wrong = (on_ground(expected.flight) - on_ground(v.flight)).length();
	if (print_flight) {
		std::printf("prediction: %.1f km away, %.0f s earlier\n", wrong / 1000.0, v.flight.time - expected.flight.time);
	}
	CHECK(wrong < 6000.0);
	const double landing = (v.flight.motion.v - place.air(v.flight).velocity).length();
	if (print_flight) {
		std::printf("strongest pressure %.0f Pa, largest angle %.2f, landing %.1f m/s, hardest braking %.1f g\n", most_pressure, worst_angle, landing, hardest);
	}
	CHECK(landing < 7.5);
	CHECK(landing > 3.0);
	CHECK(hardest < 14.0);
}

// --- Cold gas and docking

namespace {

// Capsule and tank with an engine, a port in front, and four blocks with four jets each.
Vessel ship(double blocks_at = 3.0) {
	Vessel v;
	VesselPart capsule = part("capsule", -1, 5.0, 1.6, 0.9, 850.0);
	capsule.wheel_torque = 3500.0;
	capsule.seats = 1;
	v.parts.push_back(capsule);
	VesselPart port = part("port", 0, 6.0, 0.4, 0.4, 60.0);
	port.port = true;
	port.port_at = Vec3(0, 6.2, 0);
	v.parts.push_back(port);
	VesselPart ring = part("ring", 0, 4.1, 0.2, 0.9, 50.0);
	ring.splits = true;
	ring.stage = 1;
	v.parts.push_back(ring);
	VesselPart tank = part("tank", 2, 3.0, 2.0, 0.9, 200.0);
	tank.fuel = tank.capacity = 1500.0;
	v.parts.push_back(tank);
	VesselPart engine = part("engine", 3, 1.5, 0.9, 0.5, 170.0);
	engine.thrust = 32000.0;
	engine.exhaust_space = 3150.0;
	engine.exhaust_ground = 2000.0;
	engine.nozzle = Vec3(0, 1.0, 0);
	engine.running = true;
	v.parts.push_back(engine);
	for (int k = 0; k < 4; ++k) {
		const double a = 0.5 * pi * k;
		const Vec3 out(std::cos(a), 0, std::sin(a)), along(-std::sin(a), 0, std::cos(a));
		VesselPart block = part("block", 3, blocks_at, 0.2, 0.1, 15.0);
		block.center = out * 0.95 + Vec3(0, blocks_at, 0);
		block.gas = block.gas_capacity = 25.0;
		for (const Vec3 &way : { Vec3(0, 1, 0), Vec3(0, -1, 0), along, along * -1.0 }) {
			block.jets.push_back({ out * 1.0 + Vec3(0, blocks_at, 0), way * 300.0 });
		}
		v.parts.push_back(block);
	}
	v.flight = { 1, 0.0, { Vec3(2.6e5, 0, 0), Vec3(0, 0, -1228.0) } };
	return v;
}

Vessel::Air no_air() {
	return [](const Flight &) { return AirState(); };
}

struct Sums {
	double mass;
	Vec3 middle, speed, spin;
};

Sums sums(const std::vector<const Vessel *> &all) {
	Sums s{};
	for (const Vessel *v : all) {
		const double m = v->mass().mass;
		s.mass += m;
		s.middle += v->flight.motion.r * m;
		s.speed += v->flight.motion.v * m;
	}
	s.middle *= 1.0 / s.mass;
	s.speed *= 1.0 / s.mass;
	for (const Vessel *v : all) {
		s.spin += v->momentum + (v->flight.motion.r - s.middle).cross(v->flight.motion.v - s.speed) * v->mass().mass;
	}
	return s;
}

} // namespace

TEST_CASE("cold gas pushes without turning, and turns without pushing") {
	for (const double at : { 3.0, 1.6, 4.4 }) { // Also far from the centre of mass.
		Vessel v = ship(at);
		Controls c;
		c.hold = Controls::Hold::Off;
		c.jets = true;
		const MassProperties m = v.mass();
		for (const Vec3 &way : { Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, -1, 0), Vec3(0, 0, -1), Vec3(0.6, 0.5, -0.6) }) {
			c.push = way.normalized() * 0.1;
			const Vessel::Forces f = v.forces({}, c, m, 0.02);
			CHECK((f.force / m.mass - c.push).length() < 0.012);
			CHECK(f.torque.length() < 40.0); // The wheels hold that easily.
			CHECK(f.push.length() == doctest::Approx(f.force.length()));
		}
	}
	// It helps where the wheels are too weak, and only there.
	Vessel v = ship();
	Controls c;
	c.jets = true;
	c.hold = Controls::Hold::Off;
	c.turn = Vec3(1, 0, 0);
	const Vessel::Forces strong = v.forces({}, c, v.mass(), 0.02);
	CHECK(strong.torque.x > 3700.0);
	CHECK(strong.force.length() < 60.0);
	c.turn = Vec3(0.3, 0, 0);
	v.forces({}, c, v.mass(), 0.02);
	CHECK((v.jets_open.empty() || *std::max_element(v.jets_open.begin(), v.jets_open.end()) < 0.05));
}

TEST_CASE("the gas is good for the speed that is shown") {
	const System system = home();
	Vessel v = ship();
	Controls c;
	c.jets = true;
	c.push = Vec3(1, 0, 0) * v.push_limit(Vec3(1, 0, 0));
	const double shown = v.gas_speed();
	CHECK(shown > 15.0);
	CHECK(shown < 40.0);
	const Vec3 side = v.q * Vec3(1, 0, 0);
	double time = 0.0;
	while (v.gas() > 0.0 && time < 600.0) {
		v.advance(system, no_air(), c, 0.5);
		time += 0.5;
	}
	CHECK(v.gas() == 0.0);
	CHECK(v.pushed.dot(side) == doctest::Approx(shown).epsilon(0.08));
	CHECK(v.spin().length() < 0.02);
}

TEST_CASE("two ships dock, fly as one, and part unchanged") {
	const System system = home();
	Vessel a = ship(), b = ship(1.7);
	b.parts[3].fuel = 400.0;
	// Nose to nose, a little crooked and turning.
	b.q = Quat::from_axis_angle(Vec3(0, 0, 1), pi) * Quat::from_axis_angle(Vec3(0, 1, 0), 0.7) * Quat::from_axis_angle(Vec3(1, 0, 0), 0.03);
	const auto front = [](const Vessel &v) { return v.flight.motion.r + v.q * (v.parts[1].port_at - v.mass().center); };
	b.flight.motion.r += front(a) - front(b) + Vec3(0.02, 0.05, -0.01);
	b.flight.motion.v += Vec3(0.05, -0.3, 0.1);
	a.set_spin(Vec3(0.01, 0.0, 0.02));
	b.set_spin(Vec3(0.0, 0.03, -0.01));
	const Vessel a_before = a, b_before = b;
	const Sums before = sums({ &a, &b });
	const double fuel = b.fuel_of_engines();
	const Vessel::Member lies = a.join(b, 1, 1, 7, 9);
	CHECK(a.parts.size() == 2 * a_before.parts.size());
	Sums after = sums({ &a });
	CHECK(after.mass == doctest::Approx(before.mass));
	CHECK((after.speed - before.speed).length() < 1e-9);
	CHECK((after.spin - before.spin).length() < 1e-6 * std::max(before.spin.length(), 1.0));
	CHECK((after.middle - before.middle).length() < 1e-9);
	CHECK((lies.turn * Vec3(0, 1, 0) - Vec3(0, -1, 0)).length() < 1e-9); // Exactly nose to nose.
	// Only the engine of the first one works, with its own fuel only.
	int running = 0;
	for (const VesselPart &p : a.parts) {
		running += p.running;
	}
	CHECK(running == 1);
	CHECK(a.current_stage() == 1);
	CHECK(a.fuel_of_engines() == doctest::Approx(1500.0));
	CHECK(!a.port_is_free(1));
	Controls c;
	c.throttle = 1.0;
	a.advance(system, no_air(), c, 1.0);
	CHECK(a.pushed.length() > 3.0);

	// The other one takes over: its nose is up now, its engine runs.
	Vessel turned = a;
	turned.control(9);
	CHECK(turned.active == 9);
	CHECK(turned.fuel_of_engines() == doctest::Approx(fuel));
	CHECK((turned.q * Vec3(0, 1, 0) - a.q * Vec3(0, -1, 0)).length() < 1e-9);
	CHECK((turned.mass().center - b_before.parts[1].port_at).length() < 5.0);
	CHECK((turned.parts[a_before.parts.size()].center - b_before.parts[0].center).length() < 1e-9); // Like alone.
	CHECK(turned.parts[a_before.parts.size()].parent == -1);
	turned.control(7);
	for (size_t k = 0; k < a.parts.size(); ++k) {
		CHECK((turned.parts[k].center - a.parts[k].center).length() < 1e-9);
		CHECK(turned.parts[k].stage == a.parts[k].stage);
		CHECK(turned.parts[k].splits == a.parts[k].splits);
	}

	// And apart again.
	const Sums together = sums({ &a });
	Vessel::Member moved;
	Vessel left = a.undock(1, moved);
	REQUIRE(left.parts.size() == b_before.parts.size());
	const Sums apart = sums({ &a, &left });
	CHECK((apart.speed - together.speed).length() < 1e-9);
	CHECK((apart.spin - together.spin).length() < 1e-5 * std::max(together.spin.length(), 1.0));
	CHECK(left.active == 9);
	CHECK(left.current_stage() == 1);
	CHECK(left.has_thrust());
	CHECK(a.current_stage() == 1);
	CHECK(a.port_is_free(1));
	for (const VesselPart &p : left.parts) {
		const auto same = std::find_if(b_before.parts.begin(), b_before.parts.end(), [&](const VesselPart &x) { return x.name == p.name && (x.center - p.center).length() < 1e-9; });
		REQUIRE(same != b_before.parts.end());
		CHECK(same->splits == p.splits);
		CHECK(same->stage == p.stage);
		CHECK(same->running == p.running);
	}
	CHECK((left.flight.motion.v - a.flight.motion.v).dot(a.q * Vec3(0, 1, 0)) > 0.1); // Slowly away.
	// Its stage works as if nothing had happened.
	const std::vector<Vessel> fallen = left.activate_stage();
	REQUIRE(fallen.size() == 1);
	CHECK(left.parts.size() == 2); // Capsule and port.
}

TEST_CASE("the one that is steered may leave") {
	Vessel a = ship(), b = ship();
	b.q = Quat::from_axis_angle(Vec3(0, 0, 1), pi);
	a.join(b, 1, 1, 7, 9);
	a.control(9);
	Vessel::Member moved;
	const Vessel left = a.undock(1, moved);
	CHECK(a.active == 9);
	CHECK(left.active == 7);
	CHECK(left.has_thrust());
	CHECK(a.has_thrust());
	CHECK((left.mass().center - ship().mass().center).length() < 1e-9);
}

TEST_CASE("a lander that is docked from the start") {
	const System system = home();
	// Built like in the hangar: the lander hangs upside down on the port of the ship.
	Vessel v = ship();
	const Vessel lander = ship();
	const Quat over = Quat::from_axis_angle(Vec3(0, 0, 1), pi);
	const Vec3 at = v.parts[1].port_at - over * lander.parts[1].port_at;
	const int offset = static_cast<int>(v.parts.size());
	for (VesselPart p : lander.parts) {
		p.turn = over;
		p.center = over * p.center + at;
		p.nozzle = over * p.nozzle + at;
		p.port_at = over * p.port_at + at;
		p.port_axis = over * p.port_axis;
		for (Jet &jet : p.jets) {
			jet = { over * jet.at + at, over * jet.push };
		}
		p.parent = p.parent < 0 ? offset + 1 : p.parent + offset; // The capsule hangs on its port.
		p.running = false;
		p.stage = p.name == "engine" ? 1 : (p.name == "ring" ? 0 : -1);
		v.parts.push_back(p);
	}
	v.parts[offset + 1].parent = 1;
	v.name_members(3, 4);
	REQUIRE(v.members.size() == 2);
	CHECK(v.active == 3);
	CHECK(v.current_stage() == 1); // Only its own.
	CHECK(v.parts[offset].member == 4);

	// Fuel from one to the other.
	const std::vector<Vessel::Tanks> tanks = v.tanks();
	REQUIRE(tanks.size() == 2);
	v.parts[3].fuel = 500.0;
	const double heavy = v.mass().mass;
	CHECK(v.pump(tanks[0].root, 300.0) == doctest::Approx(300.0));
	CHECK(v.parts[3].fuel == doctest::Approx(800.0));
	CHECK(v.parts[offset + 3].fuel == doctest::Approx(1200.0));
	CHECK(v.pump(tanks[0].root, 5000.0) == doctest::Approx(700.0)); // Full.
	CHECK(v.pump(tanks[0].root, 10.0) == 0.0);
	CHECK(v.mass().mass == doctest::Approx(heavy));

	// Into the lander, off, and its engine works in its own direction.
	v.control(4);
	CHECK(v.current_stage() == 1);
	Vessel::Member moved;
	const Vessel left = v.undock(1, moved);
	CHECK(left.active == 3);
	CHECK(v.active == 4);
	v.activate_stage();
	CHECK(v.has_thrust());
	Controls c;
	c.throttle = 1.0;
	const Vec3 nose = v.q * Vec3(0, 1, 0);
	v.advance(system, no_air(), c, 0.5);
	CHECK(v.pushed.normalized().dot(nose) > 0.99);
}

TEST_CASE("a stage that carries a ship lets it live") {
	const System system = home();
	Vessel v = ship();
	// Below its engine a decoupler with another ship.
	Vessel other = ship();
	const Vec3 down(0, -8, 0);
	const int offset = static_cast<int>(v.parts.size());
	VesselPart ring = part("carrier", 4, 0.8, 0.2, 0.9, 50.0);
	ring.splits = true;
	ring.stage = 2;
	v.parts.push_back(ring);
	VesselPart port = part("carrier port", offset, 0.5, 0.3, 0.4, 60.0);
	port.port = true;
	port.port_at = Vec3(0, 0.3, 0);
	port.port_axis = Vec3(0, -1, 0);
	v.parts.push_back(port);
	for (VesselPart p : other.parts) {
		p.center += down;
		p.nozzle += down;
		p.port_at += down;
		p.parent = p.parent < 0 ? offset + 2 + 1 : p.parent + offset + 2;
		p.running = false;
		v.parts.push_back(p);
	}
	v.parts[offset + 3].parent = offset + 1;
	v.name_members(1, 2);
	CHECK(v.current_stage() == 2);
	std::vector<Vessel> fallen = v.activate_stage();
	REQUIRE(fallen.size() == 1);
	CHECK(fallen[0].members.size() == 1);
	CHECK(fallen[0].active == 2);
	CHECK(fallen[0].current_stage() == 1);
	CHECK(v.members.size() == 1);
}

TEST_CASE("the last moment for full thrust") {
	const System s = home();
	const double g = 1.62, r = s.body(2).radius;
	Vessel v;
	VesselPart cabin = part("cabin", -1, 3.0, 1.5, 0.9, 1000.0);
	v.parts.push_back(cabin);
	VesselPart tank = part("tank", 0, 1.5, 1.0, 0.9, 100.0);
	tank.fuel = tank.capacity = 900.0;
	v.parts.push_back(tank);
	VesselPart engine = part("engine", 1, 0.5, 0.9, 0.5, 170.0);
	engine.thrust = 20000.0;
	engine.exhaust_space = engine.exhaust_ground = 3150.0;
	engine.running = true;
	v.parts.push_back(engine);
	const auto space = [](const Flight &) { return AirState(); };
	const auto ground = [&](const Flight &f) { return f.motion.r.length() - r; };
	const auto put = [&](double height, double down, double sideways) {
		v.flight = { 2, 0.0, { Vec3(r + height, 0, 0), Vec3(-down, 0, sideways) } };
	};
	for (const double sideways : { 0.0, 120.0 }) {
		CAPTURE(sideways);
		put(3000.0, 40.0, sideways);
		const Vessel::LastBurn burn = v.last_burn(s, space, ground, 2.0, 600.0);
		REQUIRE(burn.falls);
		REQUIRE(burn.possible);
		CHECK(burn.wait > 10.0);
		CHECK(burn.impact > burn.wait);
		// Done exactly like that: it stops just above the ground.
		Vessel flown = v;
		flown.flight = fly(s, v.flight, burn.wait);
		Controls full;
		full.throttle = 1.0;
		double lowest = 1e9, speed = 0.0;
		for (int i = 0; i < 4000; ++i) {
			const Vec3 way = flown.flight.motion.v;
			speed = way.length();
			if (way.dot(flown.flight.motion.r) > 0.0 || speed < 0.4 || ground(flown.flight) < 0.0) {
				break;
			}
			// The nose always exactly against the motion.
			const Vec3 up = way.normalized() * -1.0, axis = Vec3(0, 1, 0).cross(up);
			flown.q = axis.length() > 1e-9 ? Quat::from_axis_angle(axis.normalized(), std::acos(std::clamp(up.y, -1.0, 1.0))) : Quat();
			flown.set_spin(Vec3());
			full.hold = Controls::Hold::Off;
			flown.advance(s, space, full, 0.02);
			lowest = std::min(lowest, ground(flown.flight));
		}
		CHECK(speed < 1.0);
		CHECK(lowest > 0.0);
		CHECK(lowest < 6.0);
		// A little later is too late, and it says how bad it will be.
		v.flight = fly(s, v.flight, burn.wait + 1.5);
		const Vessel::LastBurn late = v.last_burn(s, space, ground, 2.0, 600.0);
		CHECK(!late.possible);
		CHECK(late.has_fuel);
		CHECK(late.speed > 5.0);
	}
	put(3000.0, 40.0, 0.0);
	v.parts[1].fuel = 20.0;
	CHECK(!v.last_burn(s, space, ground, 2.0, 600.0).has_fuel);
	v.parts[1].fuel = 900.0;
	v.parts[2].thrust = 3000.0;
	CHECK(!v.last_burn(s, space, ground, 2.0, 600.0).is_strong);
	v.parts[2].thrust = 20000.0;
	// Round and round: nothing to say.
	v.flight = { 2, 0.0, { Vec3(r + 20000.0, 0, 0), Vec3(0, 0, std::sqrt(g * r * r / (r + 20000.0))) } };
	CHECK(!v.last_burn(s, space, ground, 2.0, 600.0).falls);
}
