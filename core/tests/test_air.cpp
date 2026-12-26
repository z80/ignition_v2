#include "helpers.hpp"

#include <chrono>

#include "ign/air.hpp"

using namespace ign;

namespace {

// The home planet: air of the Earth squeezed to 35 %, with the same amount above each square metre.
Air home_air() {
	Air a;
	constexpr double k = 0.35;
	a.radius = 200e3;
	a.thickness *= k;
	a.gas_height *= k;
	a.haze_height *= k;
	a.layer_height *= k;
	a.layer_width *= k;
	a.gas = a.gas * (1 / k);
	a.haze = a.haze * (1 / k);
	a.haze_absorption = a.haze_absorption * (1 / k);
	a.layer = a.layer * (1 / k);
	return a;
}

Vec3 sun_at(double degrees) { return Vec3(std::cos(degrees * degree), std::sin(degrees * degree), 0); }

} // namespace

TEST_CASE("air: light from straight above matches the known optical depth") {
	const Air earth;
	const Vec3 t = earth.transmittance(0, 1, 400);
	const auto depth = [&](double gas, double layer) { return gas * 8000 + (3.996e-6 + 4.4e-6) * 1200 + layer * 15000; };
	CHECK(-std::log(t.x) == doctest::Approx(depth(5.802e-6, 0.650e-6)).epsilon(0.002));
	CHECK(-std::log(t.y) == doctest::Approx(depth(13.558e-6, 1.881e-6)).epsilon(0.002));
	CHECK(-std::log(t.z) == doctest::Approx(depth(33.1e-6, 0.085e-6)).epsilon(0.002));
	// Same amount of air on the small planet.
	CHECK(distance(home_air().transmittance(0, 1, 400), t) < 0.002);
}

TEST_CASE("air: the table agrees with the direct calculation") {
	for (const Air &air : { Air(), home_air() }) {
		const AirTables tables = calculate(air);
		for (const double part : { 0.0, 0.0005, 0.03, 0.2, 0.7 }) {
			const double h = part * air.thickness;
			for (const double above : { 0.02, 0.05, 0.2, 0.6, 0.95 }) {
				const double up = std::min(air.horizon(h) + above, 1.0);
				CAPTURE(h);
				CAPTURE(up);
				CHECK(distance(sunlight(air, tables, h, up), air.transmittance(h, up, 400)) < 0.015);
			}
			CHECK(sunlight(air, tables, h, air.horizon(h) - 0.02).length() == 0.0); // Shadow of the planet.
		}
	}
}

TEST_CASE("air: colours of the sky") {
	for (const Air &air : { Air(), home_air() }) {
		const AirTables tables = calculate(air);
		const Vec3 eye(0, air.radius + 2, 0);
		const Vec3 noon = look(air, tables, eye, Vec3(0, 1, 0), sun_at(50)).light;
		CHECK(noon.z > 1.8 * noon.x); // Blue above.
		const Vec3 low = look(air, tables, eye, Vec3(0, 0.02, 1).normalized(), sun_at(50)).light;
		CHECK(low.x / low.z > 1.5 * noon.x / noon.z); // Paler and
		CHECK(low.y > noon.y); // brighter at the horizon.
		const Vec3 evening = sunlight(air, tables, 0, std::sin(1.0 * degree));
		CHECK(evening.x > 1.5 * evening.z); // The low sun is yellow to red,
		CHECK(evening.y < 0.8); // and weaker.
		const Vec3 night = look(air, tables, eye, Vec3(0, 1, 0), sun_at(-40)).light;
		CHECK(night.length() < 1e-3 * noon.length());
	}
}

TEST_CASE("air: a stronger sunset changes only the low sun") {
	Air strong = home_air();
	strong.sunset = 2.5;
	const AirTables a = calculate(home_air()), b = calculate(strong);
	CHECK(distance(sunlight(strong, a, 0, 0.8), sunlight(strong, b, 0, 0.8)) < 1e-9);
	const Vec3 weak_evening = sunlight(strong, a, 0, 0.03), strong_evening = sunlight(strong, b, 0, 0.03);
	CHECK(strong_evening.x / strong_evening.z > 1.5 * weak_evening.x / weak_evening.z);
}

TEST_CASE("air: no light is created") {
	Air clear; // Without anything that absorbs, all light must go somewhere.
	clear.layer = {};
	clear.haze_absorption = {};
	const AirTables tables = calculate(clear);
	for (const double height : { 10.0, 30.0, 60.0, 90.0 }) {
		const double up = std::sin(height * degree);
		const Vec3 direct = sunlight(clear, tables, 0, up) * up;
		const Vec3 sky = tables.skylight.sample(up * 0.5 + 0.5, 0.5);
		CAPTURE(height);
		// Direct light and skylight together; up to 30 % of it was reflected by the ground before.
		CHECK((direct + sky).z < up * 1.1);
		CHECK((direct + sky).z > up * 0.6);
	}
}

TEST_CASE("air: seen from space, and without air in the way") {
	const Air air = home_air();
	const AirTables tables = calculate(air);
	const Vec3 eye(0, 5 * air.radius, 0);
	const SkyLight beside = look(air, tables, eye, Vec3(1, 0, 0), sun_at(20));
	CHECK(beside.light.length() == 0.0);
	CHECK(beside.transmittance.x == 1.0);
	const SkyLight down = look(air, tables, eye, Vec3(0, -1, 0), sun_at(60));
	CHECK(down.light.z > down.light.x); // The blue marble.
	CHECK(distance(down.transmittance, air.transmittance(0, 1)) < 0.02);
	// Looking from the side through both ends of the air.
	const Vec3 edge = Vec3(1.02 * air.radius, -5 * air.radius, 0).normalized();
	CHECK(look(air, tables, eye, edge, sun_at(20)).light.z > 0.01);
}

TEST_CASE("air: calculation time of the tables") {
	const auto begin = std::chrono::steady_clock::now();
	const AirTables tables = calculate(home_air());
	const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - begin).count();
	CHECK(tables.sunlight.data.size() == 128 * 48);
	MESSAGE("tables of one atmosphere: ", ms, " ms");
}
