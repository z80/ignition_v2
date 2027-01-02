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
	Body mars;
	mars.id = "rust";
	mars.parent = 0;
	mars.radius = 106404.0;
	mars.mu = 3.72 * mars.radius * mars.radius;
	mars.orbit = Elements::from_semi_major_axis(7.1556e9, 0.0934, 0.0323, 0.855, 4.99, 0.3316);
	s.add(mars);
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

TEST_CASE("to the moon and back with a weak engine") {
	const System s = home_system();
	const double wanted = s.body(2).radius + 15000.0;
	for (const double strength : { 9.0, 4.0 }) { // m/s^2
		CAPTURE(strength);
		const Pace pace = [&](double speed) { return speed / strength; };
		const Flight start = low_orbit(s, 0.38, 1.9);
		const Plan go = plan_to_moon(s, start, 2, wanted, 2.2e5, pace);
		REQUIRE(go.found);
		CHECK(go.burn.lasts == doctest::Approx(pace(go.burn.change.length())));
		CHECK(go.burn.change.length() < 700.0);
		// The path that is drawn, and one that is flown.
		const Prediction path = predict(s, start, { go.burn });
		REQUIRE(path.legs.size() >= 2);
		REQUIRE(path.legs[1].reference == 2);
		REQUIRE(!path.legs[1].lowest.empty());
		CHECK(std::abs(path.legs[1].lowest[0].motion.r.length() - wanted) < 1500.0);
		Flight f = apply(s, start, go.burn);
		CHECK(f.time == doctest::Approx(go.burn.time + 0.5 * go.burn.lasts));
		while (f.reference != 2) {
			f = fly(s, f, f.time + 500.0);
		}
		const Plan stay = plan_round(s, f, false);
		REQUIRE(stay.found);
		Burn slow = stay.burn;
		slow.lasts = pace(slow.change.length());
		const Flight around = apply(s, f, slow);
		const Elements e = Elements::from_motion(around.motion, s.body(2).mu);
		CHECK(e.eccentricity < 0.1);
		CHECK(e.periapsis() > s.body(2).radius + 9000.0);

		const Plan home = plan_home(s, around, 2e5 + 9000.0, pace);
		REQUIRE(home.found);
		const Prediction back = predict(s, around, { home.burn });
		REQUIRE(back.legs.size() >= 2);
		REQUIRE(!back.legs[1].lowest.empty());
		CHECK(std::abs(back.legs[1].lowest[0].motion.r.length() - 2e5 - 9000.0) < 2000.0);
		if (print_plans) {
			std::printf("%.1f m/s2: %.0f m/s in %.0f s, stay %.0f, home %.0f\n", strength, go.burn.change.length(), go.burn.lasts, slow.change.length(), home.burn.change.length());
		}
	}
}

TEST_CASE("a very weak engine pushes several times") {
	const System s = home_system();
	const double wanted = s.body(2).radius + 15000.0;
	for (const double strength : { 2.0, 1.2, 0.6 }) { // m/s^2
		CAPTURE(strength);
		const Pace pace = [&](double speed) { return speed / strength; };
		const Flight start = low_orbit(s, 0.38, 1.9);
		const Plan go = plan_to_moon(s, start, 2, wanted, 2.2e5, pace);
		REQUIRE(go.found);
		CHECK(!go.before.empty());
		std::vector<Burn> burns = go.before;
		burns.push_back(go.burn);
		double speed = 0.0, longest = 0.0;
		for (const Burn &burn : burns) {
			speed += burn.change.length();
			longest = std::max(longest, burn.lasts);
		}
		if (print_plans) {
			std::printf("%.1f m/s2: %zu pushes, %.0f m/s, the longest takes %.0f s, %.1f h in all\n", strength, burns.size(), speed, longest, (go.burn.time - burns[0].time) / 3600.0);
		}
		CHECK(speed < 590.0);
		CHECK(longest < 260.0);
		const Prediction path = predict(s, start, burns);
		REQUIRE(path.at_burns.size() == burns.size());
		REQUIRE(path.legs.size() >= 2);
		REQUIRE(path.legs[1].reference == 2);
		REQUIRE(!path.legs[1].lowest.empty());
		CHECK(std::abs(path.legs[1].lowest[0].motion.r.length() - wanted) < 2000.0);

		// The first push was a little wrong. The last one makes up for it.
		Burn clumsy = burns[0];
		clumsy.change.x += 0.3;
		const Flight after = apply(s, start, clumsy);
		const Plan again = plan_again(s, after, { burns.begin() + 1, burns.end() }, 2, wanted, pace);
		REQUIRE(again.found);
		CHECK(again.before.size() + 2 == burns.size());
		std::vector<Burn> rest = again.before;
		rest.push_back(again.burn);
		const Prediction better = predict(s, after, rest);
		REQUIRE(better.legs.size() >= 2);
		REQUIRE(!better.legs[1].lowest.empty());
		CHECK(std::abs(better.legs[1].lowest[0].motion.r.length() - wanted) < 2000.0);
	}
}

TEST_CASE("clumsy pushes do not move the last one away from the lowest point") {
	const System s = home_system();
	const double lowest = s.body(3).radius + 40000.0, mu = s.body(1).mu;
	const Pace pace = [](double speed) { return speed / 1.6; };
	for (const double strength : { 0.95, 0.98, 1.02, 1.05 }) {
		for (const double wait : { 0.0, 500.0, 1100.0 }) {
			CAPTURE(strength);
			CAPTURE(wait);
			Flight f = low_orbit(s, 0.38, 1.9);
			const Transfer t = best_transfer(s, 1, 3, f.time + 86400.0, f.time + 1.1 * transfer_rhythm(s, 1, 3), f.motion.r.length(), lowest, f.motion.r.cross(f.motion.v));
			REQUIRE(t.found);
			f = fly(s, f, t.departs - 60000.0 + wait);
			const Plan go = plan_transfer(s, f, 3, lowest, t, pace);
			REQUIRE(go.found);
			std::vector<Burn> burns = go.before;
			burns.push_back(go.burn);
			REQUIRE(burns.size() > 1);
			while (!burns.empty()) {
				Burn burn = burns.front();
				if (burns.size() > 1) {
					burn.change = burn.change * strength;
				} else {
					const Flight there = fly(s, f, burn.time);
					const Elements orbit = Elements::from_motion(there.motion, mu);
					CHECK(there.motion.r.length() < 1.6 * orbit.periapsis());
					CHECK(burn.change.length() < 520.0);
				}
				f = apply(s, f, burn);
				burns.erase(burns.begin());
				if (!burns.empty()) {
					const Plan again = plan_again(s, f, burns, 3, lowest, pace, t.arrives);
					REQUIRE(again.found);
					burns = again.before;
					burns.push_back(again.burn);
				}
			}
			f = fly(s, f, f.time + 200000.0);
			CHECK(f.reference == 0); // On its way, not in a circle around home.
		}
	}
}

TEST_CASE("a fresh Mars intercept starts from the real flight around the Sun") {
	const System s = home_system();
	constexpr double day = 86400.0;
	const double lowest = s.body(3).radius + 40000.0;
	const double start = 63.0 * day, arrival = start + 49.0 * day;
	const Motion earth = s.relative(1, 0, start);
	const Transfer original = transfer_at(s, 1, 3, start, arrival, 242000.0, lowest, earth.r.cross(earth.v));
	REQUIRE(original.found);
	// Already well clear of Earth. The error is large enough to miss the encounter.
	const Flight f{ 0, start + 10.0 * day,
		kepler_advance({ earth.r, earth.v + original.out + Vec3(60, 20, -5) }, 10.0 * day, s.body(0).mu) };
	const Pace pace = [](double speed) { return speed / 1.6; };
	const double burn = f.time + 1200.0;
	CHECK_FALSE(intercept_at(s, f, 3, f.time - 1.0, arrival, lowest).found);
	CHECK_FALSE(intercept_at(s, f, 3, burn, burn, lowest).found);
	const Transfer estimate = intercept_at(s, f, 3, burn, arrival, lowest);
	REQUIRE(estimate.found);
	CHECK(estimate.leave > 20.0);
	CHECK(estimate.leave < 200.0);
	const Plan recovery = plan_intercept(s, f, 3, lowest, burn, arrival, pace);
	REQUIRE(recovery.found);
	CHECK(recovery.burn.time == burn);
	CHECK(recovery.burn.lasts == pace(recovery.burn.change.length()));
	const auto coast = predict(s, f, {});
	CHECK((coast.legs.size() == 1 || coast.legs[1].reference != 3));
	const auto planned = predict(s, f, { recovery.burn });
	REQUIRE(planned.legs.size() >= 2);
	REQUIRE(planned.legs[1].reference == 3);
	REQUIRE_FALSE(planned.legs[1].lowest.empty());
	CHECK(std::abs(planned.legs[1].lowest.front().motion.r.length() - lowest) < 3000.0);
}

TEST_CASE("to another planet and back") {
	const System s = home_system();
	const double around_mars = s.body(3).radius + 40000.0;
	for (const double strength : { 9.0, 1.6 }) { // m/s^2
		CAPTURE(strength);
		const Pace pace = [&](double speed) { return speed / strength; };
		auto seconds = [began = std::chrono::steady_clock::now()]() mutable {
			const double out = std::chrono::duration<double>(std::chrono::steady_clock::now() - began).count();
			began = std::chrono::steady_clock::now();
			return out;
		};
		Flight f = low_orbit(s, 0.38, 1.9);
		const auto go_there = [&](int target, double low_to, double lowest, double most) {
			const double rhythm = transfer_rhythm(s, f.reference, target);
			const Transfer t = best_transfer(s, f.reference, target, f.time + 86400.0, f.time + 1.1 * rhythm, f.motion.r.length(), low_to, f.motion.r.cross(f.motion.v));
			REQUIRE(t.found);
			const double chart = seconds();
			f = fly(s, f, t.departs - 60000.0);
			const Plan go = plan_transfer(s, f, target, lowest, t, pace);
			REQUIRE(go.found);
			std::vector<Burn> burns = go.before;
			burns.push_back(go.burn);
			double speed = 0.0;
			for (const Burn &burn : burns) {
				speed += burn.change.length();
			}
			if (print_plans) {
				std::printf("%.1f m/s2 to %d: waits %.0f d, flies %.0f d, %.0f + %.0f m/s; %zu pushes with %.0f m/s; %.2f s and %.2f s\n", strength, target,
						(t.departs - f.time) / 86400.0, (t.arrives - t.departs) / 86400.0, t.leave, t.stay, burns.size(), speed, chart, seconds());
			}
			CHECK(speed < most);
			CHECK((burns.size() > 1) == (strength < 3.0 && target == 3));
			const Prediction path = predict(s, f, burns);
			REQUIRE(path.legs.size() >= 3);
			CHECK(path.legs[1].reference == 0);
			CHECK(path.legs[2].reference == target);
			REQUIRE(!path.legs[2].lowest.empty());
			CHECK(std::abs(path.legs[2].lowest[0].motion.r.length() - lowest) < 60000.0);

			// Flown, a little clumsily, and corrected twice.
			while (!burns.empty()) {
				Burn burn = burns.front();
				burn.change = burn.change * 1.0005;
				f = apply(s, f, burn);
				burns.erase(burns.begin());
				if (!burns.empty()) {
					const Plan again = plan_again(s, f, burns, target, lowest, pace, t.arrives);
					REQUIRE(again.found);
					burns = again.before;
					burns.push_back(again.burn);
				}
			}
			for (const double wait : { 100000.0, 0.7 * (t.arrives - t.departs) }) {
				f = fly(s, f, f.time + wait);
				const Plan better = plan_correction(s, f, target, lowest, f.time + 100.0, t.arrives);
				REQUIRE(better.found);
				if (print_plans) {
					std::printf("  correction %.2f m/s, %.2f s\n", better.burn.change.length(), seconds());
				}
				CHECK(better.burn.change.length() < 25.0);
				f = apply(s, f, better.burn);
			}
			while (f.reference != target) {
				f = fly(s, f, f.time + 3000.0);
			}
			CHECK(std::abs(Elements::from_motion(f.motion, s.body(target).mu).periapsis() - lowest) < 20000.0);
			CHECK(f.motion.r.cross(f.motion.v).y > 0.0); // Along with the rotation of the planet.
		};
		go_there(3, around_mars, around_mars, 760.0);
		const Plan stay = plan_round(s, f, false);
		REQUIRE(stay.found);
		Burn slow = stay.burn;
		slow.lasts = pace(slow.change.length());
		f = apply(s, f, slow);
		CHECK(Elements::from_motion(f.motion, s.body(3).mu).eccentricity < 0.15);
		go_there(1, 0.0, s.body(1).radius + 7000.0, 480.0);
	}
}

TEST_CASE("the way to another vessel") {
	const System s = home_system();
	const auto orbit = [&](double height, double inclination, double node, double place) {
		Elements e;
		e.semi_latus_rectum = 2e5 + height;
		e.eccentricity = 0.003;
		e.inclination = inclination;
		e.ascending_node = node;
		e.true_anomaly = place;
		return Flight{ 1, 5000.0, e.to_motion(s.body(1).mu) };
	};
	struct Try {
		Flight from, to;
		double most; // m/s
	};
	for (const Try &t : {
				 Try{ orbit(4.2e4, 0.13, 1.0, 0.0), orbit(6.0e4, 0.13, 1.0, 1.5), 90.0 }, // Behind, lower: natural.
				 Try{ orbit(6.0e4, 0.13, 1.0, 2.0), orbit(6.0e4, 0.13, 1.0, 0.5), 60.0 }, // The same orbit, in front.
				 Try{ orbit(4.2e4, 0.13, 1.0, 0.0), orbit(9.0e4, 0.13, 1.06, 4.0), 160.0 }, // Slightly turned.
		 }) {
		const auto start = std::chrono::steady_clock::now();
		const Meeting m = plan_meeting(s, t.from, t.to, t.from.time + 60.0, 7000.0, 200.0, 2.36e5);
		const double took = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
		REQUIRE(m.found);
		CHECK(m.speed_change < t.most);
		CHECK(took < 0.5);
		const Flight before = apply(s, t.from, m.burns[0]);
		const Flight there = apply(s, before, m.burns[1]), other = fly(s, t.to, m.arrives);
		CHECK((there.motion.r - other.motion.r).length() == doctest::Approx(200.0).epsilon(0.05));
		CHECK((there.motion.v - other.motion.v).length() < 0.05);
		// The same as the search for the closest place finds.
		const Closest c = find_closest(s, t.from, m.burns, t.to, m.arrives - t.from.time + 600.0);
		REQUIRE(c.found);
		CHECK(c.distance < 215.0);
		if (print_plans) {
			std::printf("meeting: %.0f m/s, %.1f h, %.0f ms\n", m.speed_change, (m.arrives - t.from.time) / 3600.0, took * 1000.0);
		}
		// A bad burn is corrected on the way.
		Burn bad = m.burns[0];
		bad.change = bad.change * 1.02 + Vec3(0.2, 0.3, 0.1);
		const Flight wrong = apply(s, t.from, bad);
		const Meeting again = correct_meeting(s, wrong, t.to, wrong.time + 60.0, m.arrives, 200.0);
		REQUIRE(again.found);
		CHECK(again.burns[0].change.length() < 12.0);
		const Flight right = apply(s, wrong, again.burns[0]);
		CHECK((fly(s, right, m.arrives).motion.r - other.motion.r).length() < 230.0);
	}
}
