#include "doctest.h"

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
