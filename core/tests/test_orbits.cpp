#include "helpers.hpp"

#include <chrono>
#include <tuple>

#include "ign/clock.hpp"
#include "ign/propagator.hpp"

using namespace ign;

namespace {
constexpr double mu = 3.986004418e14;

double energy(const Motion &m) { return 0.5 * m.v.length_squared() - mu / m.r.length(); }

Motion start_with(double eccentricity, double periapsis = 7e6, double anomaly = 0.4) {
	Elements e;
	e.semi_latus_rectum = periapsis * (1 + eccentricity);
	e.eccentricity = eccentricity;
	e.inclination = 0.7;
	e.ascending_node = 1.1;
	e.argument_of_periapsis = 2.3;
	e.true_anomaly = anomaly;
	return e.to_motion(mu);
}
} // namespace

TEST_CASE("Kepler motion: every kind of orbit, forwards and backwards") {
	for (const double e : { 0.0, 1e-9, 0.3, 0.9, 0.9999, 0.9999999, 1.0, 1.0000001, 1.0001, 1.5, 8.0 }) {
		for (const double dt : { 0.01, 60.0, 3600.0, 1e5, -900.0, -2e5 }) {
			CAPTURE(e);
			CAPTURE(dt);
			const Motion a = start_with(e);
			const Motion b = kepler_advance(a, dt, mu);
			const Motion back = kepler_advance(b, -dt, mu);
			CHECK(distance(back.r, a.r) / a.r.length() < 2e-9);
			CHECK(distance(a.r.cross(a.v), b.r.cross(b.v)) / a.r.cross(a.v).length() < 1e-11);
			const double kinetic = 0.5 * a.v.length_squared();
			CHECK(std::abs(energy(a) - energy(b)) / kinetic < 1e-11);
			// Two half steps are one whole step.
			const Motion half = kepler_advance(kepler_advance(a, 0.37 * dt, mu), 0.63 * dt, mu);
			CHECK(distance(half.r, b.r) / b.r.length() < 1e-9);
		}
	}
}

TEST_CASE("Kepler motion: almost straight at the centre, from far away") {
	// Found on the way to Mars: the iteration left the only solution and never came back.
	const double pull = 42117137723.520004;
	const Motion found[] = {
		{ Vec3(5113645.5611408297, 1407085.3602294042, -6408566.5790159712), Vec3(-420.69952547176916, -115.04818700216325, 523.93149656599462) },
		{ Vec3(5748372.7441406306, 1582204.2339035438, -7241073.7235680427), Vec3(-420.19248166051955, -114.82230996834365, 523.24972245690105) },
		{ Vec3(5183831.5820070365, 1390779.4332495916, -6458256.7392581906), Vec3(-422.72642405135571, -113.74069936906572, 523.04581746843223) },
	};
	const auto check = [&](const Motion &a, double dt) {
		const Motion b = kepler_advance(a, dt, pull);
		const double before = 0.5 * a.v.length_squared() - pull / a.r.length(), after = 0.5 * b.v.length_squared() - pull / b.r.length();
		CHECK(std::abs(before - after) < 1e-6 * (0.5 * b.v.length_squared() + pull / b.r.length()));
		CHECK(b.r.length() < a.r.length() + 1.2 * a.v.length() * std::abs(dt));
		CHECK(distance(kepler_advance(b, -dt, pull).r, a.r) < 1e-4 * a.r.length());
	};
	for (const Motion &a : found) {
		for (const double dt : { 1464.3048770927901, 1653.2258129550662, 1477.4003146175178, 9000.0, 14000.0, 40000.0 }) {
			check(a, dt);
		}
	}
	// Many more of the same kind.
	for (int i = 0; i < 4000; ++i) {
		const double beside = 1e2 * std::pow(1.004, i % 2000), fast = 30.0 + i * 0.31, far = 2e6 + 7919.0 * (i % 2311);
		check({ Vec3(far, beside, 0), Vec3(-fast, 0, 0.001 * fast) }, 0.02 * far / fast * (1 + i % 90));
	}
}

TEST_CASE("Kepler motion obeys the law of gravity") {
	const double h = 0.5;
	for (const double e : { 0.0, 0.7, 1.0, 2.0 }) {
		const Motion m = start_with(e);
		const Vec3 a = (kepler_advance(m, h, mu).r + kepler_advance(m, -h, mu).r - m.r * 2.0) / (h * h);
		const double d = m.r.length();
		CHECK(distance(a, m.r * (-mu / (d * d * d))) / a.length() < 1e-6);
	}
}

TEST_CASE("straight fall works and is not a special case") {
	// Thrown straight up from the ground, no sideways speed at all.
	const Motion up{ Vec3(0, 6.371e6, 0), Vec3(0, 3000, 0) };
	const Motion top = kepler_advance(up, 340.0, mu);
	CHECK(top.r.x == 0.0);
	CHECK(energy(top) == doctest::Approx(energy(up)).epsilon(1e-12));
	CHECK(top.r.y > up.r.y + 4e5);
	CHECK(distance(kepler_advance(top, -340.0, mu).r, up.r) < 1e-5);
}

TEST_CASE("orbital elements: there and back") {
	Random random;
	for (int i = 0; i < 500; ++i) {
		Elements e;
		e.semi_latus_rectum = random.value(7e6, 5e7);
		e.eccentricity = random.value(0, 2);
		e.inclination = random.value(0, pi);
		e.ascending_node = random.value(0, tau);
		e.argument_of_periapsis = random.value(0, tau);
		e.true_anomaly = random.value(-1.5, 1.5);
		const Motion m = e.to_motion(mu);
		const Elements f = Elements::from_motion(m, mu);
		CHECK(f.eccentricity == doctest::Approx(e.eccentricity).epsilon(1e-9));
		CHECK(f.semi_latus_rectum == doctest::Approx(e.semi_latus_rectum).epsilon(1e-9));
		CHECK(distance(f.to_motion(mu).r, m.r) < 1e-4);
		CHECK(distance(f.to_motion(mu).v, m.v) < 1e-7);
	}
	// Flat and circular orbits have no node and no periapsis, but must still work.
	for (const Vec3 &v : { Vec3(0, 0, -7546), Vec3(0, 0, 7546), Vec3(0, 7546, 0) }) {
		const Motion m{ Vec3(7e6, 0, 0), v * (std::sqrt(mu / 7e6) / 7546) };
		CHECK(distance(Elements::from_motion(m, mu).to_motion(mu).r, m.r) < 1e-4);
		CHECK(distance(Elements::from_motion(m, mu).to_motion(mu).v, m.v) < 1e-7);
	}
}

TEST_CASE("old defect 4: time since periapsis, also for parabolas") {
	for (const double e : { 0.001, 0.5, 0.99999, 1.0, 1.00001, 3.0 }) {
		CAPTURE(e);
		const Motion at_periapsis = start_with(e, 7e6, 0.0);
		for (const double t : { -5000.0, -10.0, 10.0, 1500.0, 2500.0 }) {
			const Elements now = Elements::from_motion(kepler_advance(at_periapsis, t, mu), mu);
			const double since = now.time_since_periapsis(mu);
			const double period = now.period(mu);
			CHECK(std::abs(now.is_closed() && e < 0.9 ? std::remainder(since - t, period) : since - t) < 1e-3);
		}
	}
	const Elements circle = Elements::from_motion(start_with(0.2, 7e6, 1.0), mu);
	const Motion top = kepler_advance(start_with(0.2, 7e6, 1.0), circle.time_to_apoapsis(mu), mu);
	CHECK(top.r.length() == doctest::Approx(circle.apoapsis()).epsilon(1e-12));
}

TEST_CASE("points of an orbit line start at the body and close") {
	const Motion m = start_with(0.6);
	const std::vector<OrbitPoint> points = orbit_points(Elements::from_motion(m, mu), 256);
	REQUIRE(points.size() >= 257);
	CHECK(distance(points.front().r, m.r) < 1e-4);
	CHECK(distance(points.front().r, points.back().r) == 0.0);
	CHECK(points.back().part == 1.0);
	const Vec3 ahead = points[1].r - points[0].r;
	CHECK(ahead.dot(m.v) > 0.0); // The line runs in the direction of flight.
}

TEST_CASE("an orbit line has no visible corners, even right beside the body") {
	// The orbit of the Earth, seen from the Earth.
	const Elements earth = Elements::from_semi_major_axis(au, 0.0167, 0.1, 0.4, 1.8, 0.7);
	const Vec3 eye = earth.position_at(earth.true_anomaly);
	const std::vector<OrbitPoint> points = orbit_points(earth, 512, eye);
	CHECK(points.size() < 600); // Only a few more points are needed.
	double sharpest = 0.0;
	for (size_t i = 2; i + 1 < points.size(); ++i) {
		const Vec3 a = (points[i].r - points[i - 1].r).normalized(), b = (points[i + 1].r - points[i].r).normalized();
		const Vec3 look = (points[i].r - eye).normalized();
		// Corner between two pieces as it appears from the Earth.
		const double off = distance(points[i].r - points[i - 1].r, Vec3()) * a.cross(b).length() / (points[i].r - eye).length();
		sharpest = std::max(sharpest, off * std::abs(look.cross(a).length()));
	}
	CHECK(sharpest < 0.005);
	for (size_t i = 1; i < points.size(); ++i) {
		CHECK(points[i].part > points[i - 1].part);
	}
}

TEST_CASE("old defect 2: the clock does not depend on the frame rate") {
	const System s = real_system();
	const int moon = s.find("moon"), earth = s.find("earth");
	const double end = 30 * day;
	const Vec3 once = s.relative(moon, earth, end).r;
	for (const int rate : { 60, 120, 144 }) {
		Clock clock;
		const long long steps = static_cast<long long>(end) * rate;
		for (long long i = 0; i < steps; ++i) {
			clock.advance(1.0 / rate);
		}
		// The old clock lost 4 % of the time, more than a day per month. Simply adding up
		// would still move the Moon by 14 m.
		CHECK(distance(s.relative(moon, earth, clock.time()).r, once) < 1e-3);
	}
}

TEST_CASE("bodies: velocity and acceleration fit to the positions") {
	const System s = real_system();
	const double t = 12.3 * day, h = 20.0;
	const auto a = s.snapshot(t - h), b = s.snapshot(t), c = s.snapshot(t + h);
	for (int i = 0; i < s.size(); ++i) {
		CAPTURE(i);
		const Vec3 measured = (a.position[i] + c.position[i] - b.position[i] * 2.0) / (h * h);
		CHECK(distance(measured, b.acceleration[i]) < 1e-6);
		for (int k = 0; k < s.size(); ++k) {
			const Motion m = s.relative(i, k, t);
			CHECK(distance(m.r, b.position[i] - b.position[k]) < 1e-3);
			const Vec3 v = (s.relative(i, k, t + h).r - s.relative(i, k, t - h).r) / (2 * h);
			CHECK(distance(m.v, v) < 1e-4);
		}
	}
	// Earth moves around the common centre with the Moon, about 4,700 km inside it.
	const double lunar = s.relative(s.find("moon"), s.find("earth"), t).r.length();
	CHECK(lunar > 3.5e8);
	CHECK(lunar < 4.1e8);
}

TEST_CASE("bodies: wrong input is refused with a reason") {
	System s;
	CHECK(s.add({ "planet", 0, 1, 1 }) == -1);
	CHECK(s.add({ "star", -1, 1e20, 1e8 }) == 0);
	CHECK(s.add({ "star", 0, 1e14, 1e6, Elements::from_semi_major_axis(1e11, 0, 0, 0, 0, 0) }) == -1);
	CHECK(s.error().find("twice") != std::string::npos);
	CHECK(s.add({ "comet", 0, 1e14, 1e6, Elements::from_semi_major_axis(-1e11, 1.5, 0, 0, 0, 0) }) == -1);
	CHECK(s.size() == 1);
}

TEST_CASE("rotation of a body") {
	const System s = real_system();
	const int earth = s.find("earth");
	const double t = 5000.0, h = 0.01;
	const Vec3 place(6.371e6, 0, 0);
	const Vec3 v = (s.orientation(earth, t + h) * place - s.orientation(earth, t - h) * place) / (2 * h);
	CHECK(distance(v, s.spin(earth).cross(s.orientation(earth, t) * place)) < 1e-4);
	CHECK(distance(s.orientation(earth, t) * Vec3(0, 1, 0), s.body(earth).rotation_axis) < 1e-14);
}

namespace {

// Independent check: plain RK4 on the full gravity with very short steps.
Flight plain(const System &s, Flight f, double end, double h) {
	const long long steps = std::llround((end - f.time) / h);
	const double t0 = f.time;
	auto now = s.snapshot(t0);
	for (long long i = 0; i < steps; ++i) {
		const auto mid = s.snapshot(t0 + (i + 0.5) * h), next = s.snapshot(t0 + (i + 1.0) * h);
		const Motion m = f.motion;
		const Vec3 k1 = s.gravity(now, f.reference, m.r), v2 = m.v + k1 * (h / 2);
		const Vec3 k2 = s.gravity(mid, f.reference, m.r + m.v * (h / 2)), v3 = m.v + k2 * (h / 2);
		const Vec3 k3 = s.gravity(mid, f.reference, m.r + v2 * (h / 2)), v4 = m.v + k3 * h;
		const Vec3 k4 = s.gravity(next, f.reference, m.r + v3 * h);
		f.motion = { m.r + (m.v + v2 * 2.0 + v3 * 2.0 + v4) * (h / 6), m.v + (k1 + k2 * 2.0 + k3 * 2.0 + k4) * (h / 6) };
		now = next;
	}
	f.time = end;
	return f;
}

Flight parked(int reference, double body_mu, double periapsis, double apoapsis) {
	const double speed = std::sqrt(body_mu * (2 / periapsis - 2 / (periapsis + apoapsis)));
	return { reference, 0.0, { Vec3(periapsis, 0, 0), Vec3(0, speed * 0.3, -speed * std::sqrt(1 - 0.09)) } };
}

} // namespace

TEST_CASE("old defect 1 and design table 6.2: Kepler frame plus RK4") {
	const System s = real_system();
	const int earth = s.find("earth");
	for (const double apoapsis : { 6.771e6, 6.6371e7 }) {
		CAPTURE(apoapsis);
		const Flight start = parked(earth, mu, 6.771e6, apoapsis);
		const double end = 1 * day;
		const Flight truth = plain(s, start, end, 1.0);
		const auto error = [&](double h) {
			Flight f = start;
			const int steps = static_cast<int>(end / h);
			for (int i = 0; i < steps; ++i) {
				f = fly_step(s, f, h);
			}
			return distance(f.motion.r, truth.motion.r);
		};
		MESSAGE("step 60 s: ", error(60.0), " m; step 300 s: ", error(300.0), " m; plain RK4 with 60 s: ",
				distance(plain(s, start, end, 60.0).motion.r, truth.motion.r), " m");
		CHECK(error(60.0) < 0.01);
		CHECK(error(300.0) < 1.0);
		// Steps chosen automatically.
		CHECK(distance(fly(s, start, end).motion.r, truth.motion.r) < 5.0);
	}
}

TEST_CASE("design 6.2: parked vessels in the small home system stay where they are") {
	const System s = home_system();
	const int home = s.find("home");
	const double home_mu = s.body(home).mu, radius = s.body(home).radius;
	// Height, time in days, allowed change of the height as a part of the orbit radius.
	for (const auto &[height, days, limit] : { std::tuple(60e3, 60.0, 0.001), std::tuple(200e3, 100.0, 0.001), std::tuple(1.1e6, 365.0, 0.01), std::tuple(3e6, 365.0, 0.06) }) {
		CAPTURE(height);
		const double r = radius + height;
		Flight f = parked(home, home_mu, r, r);
		double lowest = r, highest = r;
		for (int i = 1; i <= 100; ++i) {
			f = fly(s, f, days * day * i / 100, {}, { 0.3, 1e-3, false });
			const Elements e = Elements::from_motion(f.motion, home_mu);
			lowest = std::min(lowest, e.periapsis());
			highest = std::max(highest, e.apoapsis());
		}
		MESSAGE("parked at ", height / 1000, " km, ", days, " days: ", (lowest - radius) / 1000, " to ", (highest - radius) / 1000, " km");
		CHECK((highest - lowest) / r < limit);
	}
}

TEST_CASE("many vessels at high time warp") {
	const System s = home_system();
	const int home = s.find("home");
	const double r = 260e3;
	const auto begin = std::chrono::steady_clock::now();
	const int vessels = 100;
	const double seconds = 100000.0 / 60.0; // One frame at 60 per second and 100,000 x.
	for (int i = 0; i < vessels; ++i) {
		const Flight f = fly(s, parked(home, s.body(home).mu, r + i * 1000.0, r + i * 1500.0), seconds);
		CHECK(f.time == seconds);
	}
	const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - begin).count();
	MESSAGE("", vessels, " vessels, one frame at 100,000 x time warp: ", ms, " ms");
}

TEST_CASE("changing the reference body does not change the flight") {
	const System s = real_system();
	const int earth = s.find("earth"), moon = s.find("moon"), sun = s.find("sun");
	Flight f = parked(earth, mu, 6.771e6, 3.9e8);
	f = fly(s, f, 1.5 * day, {}, { 0.1, 1e-3, false });
	Flight a = f, b = seen_from(s, f, moon), c = seen_from(s, f, sun);
	for (int i = 0; i < 1000; ++i) {
		a = fly_step(s, a, 20.0);
		b = fly_step(s, b, 20.0);
		c = fly_step(s, c, 20.0);
	}
	CHECK(distance(a.motion.r, seen_from(s, b, earth).motion.r) < 0.01);
	CHECK(distance(a.motion.r, seen_from(s, c, earth).motion.r) < 1.0);
}

TEST_CASE("flight to the Moon changes the reference, and finds the ground") {
	const System s = real_system();
	const int earth = s.find("earth"), moon = s.find("moon");
	// Straight at the Moon: start on the line to its place in 3 days.
	const Vec3 goal = s.relative(moon, earth, 3 * day).r;
	Vec3 aim = goal;
	Flight end;
	int hit = -1;
	for (int i = 0; i < 12; ++i) {
		const Vec3 out = aim.normalized();
		const double r0 = 6.8e6;
		// Speed that needs three days, found by bisection on the two-body path.
		double low = 10000, high = 14000;
		for (int k = 0; k < 60; ++k) {
			const double middle = 0.5 * (low + high);
			(kepler_advance({ out * r0, out * middle }, 3 * day, mu).r.length() < aim.length() ? low : high) = middle;
		}
		end = fly(s, { earth, 0.0, { out * r0, out * low } }, 4 * day, {}, {}, &hit);
		if (hit == moon) {
			break;
		}
		const Flight there = fly(s, { earth, 0.0, { out * r0, out * low } }, 3 * day);
		const Vec3 miss = goal - seen_from(s, there, earth).motion.r;
		aim += miss;
	}
	CHECK(hit == moon);
	CHECK(end.reference == moon);
	CHECK(end.motion.r.length() == doctest::Approx(s.body(moon).radius).epsilon(1e-8));
}

TEST_CASE("contact with the ground is found at any speed") {
	const System s = real_system();
	const int earth = s.find("earth");
	const double radius = s.body(earth).radius;
	for (const double speed : { 100.0, 8000.0, 300000.0 }) {
		CAPTURE(speed);
		int hit = -1;
		// Grazing shot: aims at a point 10 km below the surface.
		const Flight f = fly(s, { earth, 0.0, { Vec3(-5e8, radius - 1e4, 0), Vec3(speed, 0, 0) } }, 60 * day, {}, {}, &hit);
		CHECK(hit == earth);
		CHECK(f.motion.r.length() == doctest::Approx(radius).epsilon(1e-6));
		CHECK(f.motion.r.length() <= radius);
	}
}

TEST_CASE("sphere of influence and choice of reference") {
	const System s = real_system();
	const int earth = s.find("earth"), moon = s.find("moon"), sun = s.find("sun");
	CHECK(s.sphere_of_influence(earth) == doctest::Approx(9.25e8).epsilon(0.02));
	const double border = s.sphere_of_influence(earth);
	CHECK(s.choose_reference(Vec3(7e6, 0, 0), earth, 0.0) == earth);
	CHECK(s.choose_reference(s.relative(moon, earth, 0.0).r + Vec3(2e6, 0, 0), earth, 0.0) == moon);
	const Vec3 outside(0, border * 1.02, 0);
	CHECK(s.choose_reference(outside, earth, 0.0) == sun);
	CHECK(s.choose_reference(outside, earth, 0.0, earth) == earth); // Does not flicker.
	CHECK(s.choose_reference(outside, earth, 0.0, moon) == earth);
}

TEST_CASE("engines work together with the propagator") {
	const System s = real_system();
	const int earth = s.find("earth");
	const Flight start = parked(earth, mu, 6.771e6, 6.771e6);
	// Slow burn along the flight direction for one hour, in long steps.
	const Push push = [](const Flight &f) { return f.motion.v.normalized() * 0.05; };
	const auto burn = [&](int steps) {
		Flight f = start;
		for (int i = 0; i < steps; ++i) {
			f = fly_step(s, f, 3600.0 / steps, push);
		}
		return f;
	};
	const Flight fine = burn(3600);
	const double error60 = distance(burn(60).motion.r, fine.motion.r);
	const double error30 = distance(burn(120).motion.r, fine.motion.r);
	MESSAGE("burn of one hour: error with 60 s steps ", error60, " m, with 30 s steps ", error30, " m");
	CHECK(error60 < 0.5);
	CHECK(error60 / error30 > 12); // Fourth order: half the step, a sixteenth of the error.
	const double gained = energy(fine.motion) - energy(start.motion);
	CHECK(gained > 0.05 * 3600 * 7000);
}
