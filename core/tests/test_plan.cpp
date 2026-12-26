#include "doctest.h"

#include <chrono>
#include <cstdio>

#include "ign/plan.hpp"

using namespace ign;

namespace {

const bool print_plans = false;

// The home system of the game.
System home_system() {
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
	planet.orbit = Elements::from_semi_major_axis(4.696e9, 0.0167, 0.0, 0.0, 1.8, 0.0);
	s.add(planet);
	Body moon;
	moon.id = "moon";
	moon.parent = 1;
	moon.radius = 54540.0;
	moon.mu = 1.62 * moon.radius * moon.radius;
	moon.orbit = Elements::from_semi_major_axis(1.2067e7, 0.045, 0.0873, 2.18, 5.55, 2.356);
	s.add(moon);
	return s;
}

Flight low_orbit(const System &s, double inclination, double node) {
	Elements e;
	e.semi_latus_rectum = 2.42e5;
	e.eccentricity = 0.005;
	e.inclination = inclination;
	e.ascending_node = node;
	return { 1, 5000.0, e.to_motion(s.body(1).mu) };
}

} // namespace

TEST_CASE("speeds for a flight between two places in a given time") {
	const double mu = 3.9e11;
	const Motion start{ Vec3(2.5e5, 3e4, 1e4), Vec3(-100, 200, 1500) };
	for (const double time : { 300.0, 3000.0, 9000.0 }) {
		const Motion end = kepler_advance(start, time, mu);
		const double turned = start.r.cross(end.r).dot(start.r.cross(start.v));
		Vec3 a, b;
		if (Elements::from_motion(start, mu).period(mu) < time || std::abs(turned) < 1e-3) {
			continue;
		}
		REQUIRE(lambert(start.r, end.r, time, mu, start.r.cross(start.v), a, b));
		CHECK((a - start.v).length() < 1e-2);
		CHECK((b - end.v).length() < 1e-2);
	}
}

TEST_CASE("a planned path is what happens") {
	const System s = home_system();
	const Flight start = low_orbit(s, 0.3, 1.0);
	const Burn burn{ start.time + 700.0, Vec3(120.0, 15.0, -30.0) };
	const Prediction path = predict(s, start, { burn });
	REQUIRE(path.legs.size() == 1);
	REQUIRE(path.at_burns.size() == 1);
	CHECK(path.legs[0].burns.size() == 1);
	const Flight after = apply(s, start, burn);
	const Elements e = Elements::from_motion(after.motion, s.body(1).mu);
	REQUIRE(!path.legs[0].highest.empty());
	CHECK(path.legs[0].highest.back().motion.r.length() == doctest::Approx(e.apoapsis()).epsilon(1e-4));
	const PathPoint &last = path.legs[0].points.back();
	CHECK((fly(s, after, last.time).motion.r - last.r).length() < 1.0);
}

TEST_CASE("to the moon and back again") {
	const System s = home_system();
	const double wanted = s.body(2).radius + 15000.0;
	for (const double node : { 0.2, 1.9, 4.0 }) {
		const Flight start = low_orbit(s, 0.38, node);
		const auto began = std::chrono::steady_clock::now();
		const Plan go = plan_to_moon(s, start, 2, wanted, 2.2e5);
		const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - began).count();
		REQUIRE(go.found);
		CHECK(go.burn.change.length() < 640.0);
		const Prediction path = predict(s, start, { go.burn });
		if (print_plans) {
			std::printf("to the moon: wait %.1f h, change %.0f %.0f %.0f m/s, %zu legs, planned in %.0f ms\n", (go.burn.time - start.time) / 3600, go.burn.change.x, go.burn.change.y, go.burn.change.z, path.legs.size(), ms);
		}
		REQUIRE(path.legs.size() >= 2);
		REQUIRE(path.legs[1].reference == 2);
		REQUIRE(!path.legs[1].lowest.empty());
		const Flight low = path.legs[1].lowest[0];
		CHECK(std::abs(low.motion.r.length() - wanted) < 1000.0);

		// A clumsy burn, corrected on the way.
		Burn clumsy = go.burn;
		clumsy.change = clumsy.change * 1.004 + Vec3(0, 1.5, 0);
		Flight on_the_way = apply(s, start, clumsy);
		on_the_way = fly(s, on_the_way, on_the_way.time + 15000.0);
		const Plan better = plan_correction(s, on_the_way, 2, wanted, on_the_way.time + 100.0);
		REQUIRE(better.found);
		CHECK(better.burn.change.length() < 40.0);
		Flight f = apply(s, on_the_way, better.burn);
		while (f.reference != 2) {
			f = fly(s, f, f.time + 500.0);
		}
		const Prediction close = predict(s, f, {}, 1);
		REQUIRE(!close.legs[0].lowest.empty());
		CHECK(std::abs(close.legs[0].lowest[0].motion.r.length() - wanted) < 700.0);

		// Stay there.
		const Plan stay = plan_round(s, f, false);
		REQUIRE(stay.found);
		const Flight around = apply(s, f, stay.burn);
		CHECK(Elements::from_motion(around.motion, s.body(2).mu).eccentricity < 0.01);

		const auto began_home = std::chrono::steady_clock::now();
		const Plan home = plan_home(s, around, 2e5 + 9000.0);
		const double home_ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - began_home).count();
		REQUIRE(home.found);
		if (print_plans) {
			std::printf("correction %.1f m/s, capture %.0f m/s, home %.0f m/s, planned in %.0f ms\n", better.burn.change.length(), stay.burn.change.length(), home.burn.change.length(), home_ms);
		}
		CHECK(home.burn.change.length() < 260.0);
		const Prediction back = predict(s, around, { home.burn });
		REQUIRE(back.legs.size() >= 2);
		REQUIRE(back.legs[1].reference == 1);
		REQUIRE(!back.legs[1].lowest.empty());
		CHECK(std::abs(back.legs[1].lowest[0].motion.r.length() - 2e5 - 9000.0) < 1000.0);
	}
}
