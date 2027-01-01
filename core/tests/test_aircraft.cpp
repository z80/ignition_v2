// A0: small, unpowered aeroplane in a wind tunnel and in free flight.
// +X right, +Y nose, +Z up. No reaction wheels, attitude hold or pilot.
#include "doctest.h"

#include <algorithm>
#include <cstdio>

#include "ign/vessel.hpp"
#include "ign/wing.hpp"

using namespace ign;

namespace {

constexpr double deg = pi / 180.0;
constexpr double chord = 1.7, area = 10.0 * chord, speed = 40.0;
constexpr double radius = 200000.0, altitude = 1000.0;
const AirState air{ 1.225, 1.0 };

bool report() { return doctest::getContextOptions()->duration; }

Controls stick(double elevator = 0.0) {
	Controls c;
	c.hold = Controls::Hold::Off;
	c.turn.x = elevator;
	return c;
}

using Triangles = std::vector<Vec3>;

// Join two closed outlines. The wind view does not depend on winding.
void skin(Triangles &mesh, const std::vector<Vec3> &a, const std::vector<Vec3> &b) {
	for (size_t i = 0; i < a.size(); ++i) {
		const size_t j = (i + 1) % a.size();
		mesh.insert(mesh.end(), { a[i], b[i], b[j], a[i], b[j], a[j] });
	}
}

Triangles body() {
	Triangles mesh;
	std::vector<Vec3> prev;
	for (const auto &section : { Vec3(-4.5, 0, 0), Vec3(-3.9, 0.12, 0), Vec3(-0.7, 0.45, 0),
			Vec3(1.6, 0.45, 0), Vec3(2.6, 0.30, 0), Vec3(3, 0, 0) }) {
		std::vector<Vec3> ring;
		for (int i = 0; i < 16; ++i) {
			const double a = tau * i / 16;
			ring.emplace_back(section.y * std::cos(a), section.x, section.y * std::sin(a));
		}
		if (!prev.empty()) {
			skin(mesh, prev, ring);
		}
		prev = ring;
	}
	return mesh;
}

enum class Model { Mesh, MeshAndFins, BodyAndFins, Paired };

struct Glider {
	Triangles mesh = body();
	Vessel v;

	void panel(Vec3 root, double length, double width, double tilt, bool port, double steer = 0.0) {
		const WingMesh wing = build_wing({ { 0, 0, width }, { length, 0, width } }, tilt, port);
		for (const WingPanel &p : wing.panels) {
			v.parts[0].fins.push_back({ root + p.center, p.normal, p.area, steer });
		}
		for (const auto &triangle : wing.triangles) {
			for (int index : triangle) {
				mesh.push_back(root + wing.points[index]);
			}
		}
	}

	explicit Glider(double dihedral = 5.0, Model model = Model::MeshAndFins) {
		VesselPart cabin;
		cabin.dry_mass = 900;
		cabin.height = 7.5;
		cabin.radius = 0.45;
		v.parts.push_back(cabin);
		const double c = std::cos(dihedral * deg), s = std::sin(dihedral * deg);
		for (double side : { -1.0, 1.0 }) {
			const Vec3 span(side * c, 0, s);
			panel({ 0.45 * side, 0, 0 }, 5, chord, dihedral * deg, side < 0);
			VesselPart wing;
			wing.parent = 0;
			wing.dry_mass = 150;
			wing.center = { side * (0.45 + 2.5 * c), 0, 2.5 * s };
			wing.height = 5;
			wing.radius = chord / std::sqrt(6.0);
			wing.turn = Quat::from_axis_angle(Vec3(0, 1, 0).cross(span), pi / 2);
			v.parts.push_back(wing);
		}
		panel({ -2, -3.6, 0 }, 4, 0.85, 0, false, 14 * deg);
		panel({ 0, -3.6, 0 }, 1.6, 1.0, pi / 2, true);
		if (model == Model::Mesh) {
			v.parts[0].fins.clear();
		}
		v.wind = model == Model::Paired ? WindTable::paired(mesh) : WindTable(model == Model::BodyAndFins ? body() : mesh);
	}
};

Vec3 direction(double alpha, double beta = 0) {
	return { std::sin(beta), std::cos(beta) * std::cos(alpha), -std::cos(beta) * std::sin(alpha) };
}

Vessel::Forces sample(Vessel &v, double alpha, double beta = 0, double elevator = 0, Vec3 rates = {}) {
	v.flight.motion.v = direction(alpha, beta) * speed;
	v.set_spin(rates);
	return v.forces(air, stick(elevator), v.mass(), 0.0);
}

struct Polar {
	double lift, drag;
};

Polar coefficients(Vec3 per_pressure, double alpha) {
	return { per_pressure.dot({ 0, std::sin(alpha), std::cos(alpha) }) / area, -per_pressure.dot(direction(alpha)) / area };
}

TEST_CASE("aircraft: visible airframe, wind table and fin lift") {
	Glider plane(5, Model::Mesh);
	Vessel combined = Glider().v;
	for (double angle : { -5., 0., 2., 5., 8., 12., 16., 20., 25. }) {
		CAPTURE(angle);
		const double a = angle * deg;
		const auto at_grid = [&](int cells) {
			return coefficients(look_with_the_wind(plane.mesh, -direction(a), cells).force, a);
		};
		const Polar coarse = at_grid(40), fine = at_grid(400);
		const auto mesh = sample(plane.v, a), both = sample(combined, a);
		const Polar table = coefficients(mesh.force / mesh.pressure, a), fins = coefficients(both.force / both.pressure, a);
		if (report()) {
			std::printf("%3.0f deg: CL direct40/400 %7.4f %7.4f; table CL/CD %7.4f %7.4f; +fins %7.4f %7.4f; L/D %5.2f; roll %7.2f Nm\n",
					angle, coarse.lift, fine.lift, table.lift, table.drag, fins.lift, fins.drag, fins.lift / fins.drag, mesh.torque.y);
		}
		CHECK(fins.drag > 0);
		if (angle == 5) {
			CHECK(fine.lift > 0);
			CHECK(fins.lift > 0.25);
			CHECK(fins.lift > 2 * table.lift);
		}
	}
}

TEST_CASE("aircraft: dihedral responds to sideslip, anhedral reverses it") {
	for (double angle : { -10., -5., 0., 5., 10., 15. }) {
		CAPTURE(angle);
		Vessel v = Glider(angle).v;
		Vessel without = v;
		without.parts[0].fins.erase(without.parts[0].fins.begin(), without.parts[0].fins.begin() + 2);
		const auto torque = [](Vessel &plane, double beta) { return sample(plane, 5 * deg, beta * deg).torque; };
		const Vec3 left = torque(v, -3), right = torque(v, 3);
		const double wing_left = left.y - torque(without, -3).y, wing_right = right.y - torque(without, 3).y;
		if (report()) {
			std::printf("%3.0f deg: roll (-3,0,+3) %8.2f %8.2f %8.2f; wing fins %8.2f %8.2f; yaw half-delta %8.2f Nm\n",
					angle, left.y, torque(v, 0).y, right.y, wing_left, wing_right, (right.z - left.z) / 2);
		}
		CHECK(std::abs(wing_left + wing_right) < 1e-7);
		if (angle == 0) {
			CHECK(std::abs(wing_right) < 1e-7);
		} else {
			CHECK(wing_right * angle < 0);
		}
		CHECK(right.z < left.z);
	}
}

TEST_CASE("aircraft: paired wind removes sampling bias but not a real imbalance") {
	Glider plane(5, Model::Paired);
	for (double angle : { -5., 0., 5., 12. }) {
		const Vec3 flow = -direction(angle * deg);
		const WindForce f = plane.v.wind.at(flow);
		CAPTURE(angle);
		CHECK(std::abs(f.force.x) < 1e-6);
		CHECK(std::abs(f.torque.y) < 1e-6);
		CHECK(std::abs(f.torque.z) < 1e-6);
	}
	// Standalone starboard wing, then the same shape reflected to port.
	const size_t first = plane.mesh.size();
	plane.panel({ 0.45, 0, 0 }, 5, chord, 0, false);
	Triangles wing(plane.mesh.begin() + first, plane.mesh.end());
	const Vec3 flow = -direction(8 * deg);
	const WindForce right = WindTable::paired(wing).at(flow);
	for (Vec3 &p : wing) {
		p.x = -p.x;
	}
	const WindForce left = WindTable::paired(wing).at(flow);
	CHECK(right.torque.y < -0.1);
	CHECK(left.torque.y == doctest::Approx(-right.torque.y));
	CHECK(left.force.z == doctest::Approx(right.force.z));
}

// Shift only ballast, not the aircraft shape. Positive Y is forward.
double neutral_point(Vessel &v, double alpha, double elevator) {
	const auto lo = sample(v, alpha - 2 * deg, 0, elevator), hi = sample(v, alpha + 2 * deg, 0, elevator);
	return v.mass().center.y + (hi.torque.x - lo.torque.x) / (hi.force.z - lo.force.z);
}

TEST_CASE("aircraft: pitch neutral point predicts the change of stability as mass moves aft") {
	Vessel v = Glider().v;
	const double alpha = 5 * deg;
	const double neutral = neutral_point(v, alpha, 0);
	if (report()) {
		std::printf("neutral Y %.4f m; rocket air center %.4f m\n", neutral, v.air_center());
	}
	for (double offset : { 0.25, 0.0, -0.25 }) {
		v.parts[0].center.y = (neutral + offset) * v.mass().mass / v.parts[0].dry_mass;
		const auto down = sample(v, alpha - 2 * deg), up = sample(v, alpha + 2 * deg);
		const double moment = (up.torque.x - down.torque.x) / 2;
		if (report()) {
			std::printf("CoM Y %.4f m: pitch half-delta %.2f Nm\n", v.mass().center.y, moment);
		}
		CHECK(neutral_point(v, alpha, 0) == doctest::Approx(neutral));
		if (offset == 0) {
			CHECK(std::abs(moment) < 1e-6);
		} else {
			CHECK(offset * moment < 0);
		}
	}
}

// At a chosen angle of attack, find a fixed elevator setting to balance pitch.
// Below Mach 0.75 the forces scale with speed squared. Balance their resultant
// against weight to get the glide speed, and tilt the path down by atan(D/L).
struct Trim {
	double elevator, velocity, descent;
};

Trim trim(Vessel &v, double alpha, double gravity) {
	double lo = -1, hi = 1;
	REQUIRE(sample(v, alpha, 0, lo).torque.x < 0);
	REQUIRE(sample(v, alpha, 0, hi).torque.x > 0);
	for (int i = 0; i < 45; ++i) {
		const double mid = (lo + hi) / 2;
		if (sample(v, alpha, 0, mid).torque.x < 0) {
			lo = mid;
		} else {
			hi = mid;
		}
	}
	const auto f = sample(v, alpha, 0, hi);
	REQUIRE(std::abs(f.torque.x) < 1e-6);
	const Polar p = coefficients(f.force / f.pressure, alpha);
	REQUIRE(p.lift > 0);
	REQUIRE(p.drag > 0);
	const double velocity = speed * std::sqrt(v.mass().mass * gravity / std::hypot(f.force.y, f.force.z));
	return { hi, velocity, std::atan2(p.drag, p.lift) };
}

TEST_CASE("aircraft: fixed trim, rate damping and free glide after a pitch disturbance") {
	Body earth;
	earth.id = "earth";
	earth.radius = radius;
	earth.mu = 9.81 * radius * radius;
	System system;
	REQUIRE(system.add(earth) == 0);
	const double height = radius + altitude, gravity = earth.mu / (height * height);
	const double alpha = 5 * deg;
	for (Model model : { Model::MeshAndFins, Model::BodyAndFins, Model::Paired }) {
		Vessel plane = Glider(5, model).v;
		const Trim t = trim(plane, alpha, gravity);
		if (report()) {
			std::printf("%s and fins: stick %.4f, speed %.2f m/s, glide %.2f deg, L/D %.2f\n",
					model == Model::Paired ? "Paired" : (model == Model::MeshAndFins ? "Full mesh" : "Body"), t.elevator, t.velocity, t.descent / deg, 1 / std::tan(t.descent));
		}
		for (Vec3 rate : { Vec3(0.1, 0, 0), Vec3(0, 0.1, 0), Vec3(0, 0, 0.1) }) {
			const Vec3 pos = sample(plane, alpha, 0, t.elevator, rate).torque;
			const Vec3 neg = sample(plane, alpha, 0, t.elevator, -rate).torque;
			CHECK((pos - neg).dot(rate) < 0);
		}
		for (double disturbance : { 0., 2., -2. }) {
			CAPTURE(disturbance);
			Vessel v = plane;
			v.momentum = {};
			v.flight.motion = { { 0, 0, height }, direction(t.descent) * t.velocity };
			v.q = Quat::from_axis_angle({ 1, 0, 0 }, alpha - t.descent + disturbance * deg);
			double peak_bank = 0, late_error = 0;
			for (int i = 1; i <= 60 * 30; ++i) {
				v.advance(system, [](const Flight &) { return air; }, stick(t.elevator), 1.0 / 60);
				const Vec3 local = v.q.conjugate() * v.flight.motion.v;
				const Vec3 up = v.q.conjugate() * v.flight.motion.r.normalized();
				const double angle = std::atan2(-local.z, local.y);
				peak_bank = std::max(peak_bank, std::abs(std::atan2(-up.x, up.z)) / deg);
				if (i >= 60 * 5) {
					late_error = std::max(late_error, std::abs(angle - alpha) / deg);
				}
			}
			const double loss = height - v.flight.motion.r.length();
			if (report()) {
				std::printf("%+.0f deg: loss %.2f m, final speed %.2f m/s, peak bank %.3f deg, late AoA error %.3f deg\n",
						disturbance, loss, v.flight.motion.v.length(), peak_bank, late_error);
			}
			CHECK(loss > 0);
			CHECK(loss < altitude);
			CHECK(late_error < 0.5);
			CHECK(peak_bank < (model == Model::Paired ? 0.1 : 10));
			CHECK(std::abs(v.flight.motion.v.length() - t.velocity) < 1);
		}
	}
}

TEST_CASE("aircraft: ATT yields commanded axes and never reacquires an old bank") {
	Vessel v;
	v.parts.resize(1);
	v.parts[0].dry_mass = 1000;
	for (double side : { -1., 1. }) {
		v.parts[0].fins.push_back({ { 3 * side, -2, 0 }, { 0, 0, 1 }, 0.5, 15 * deg,
			Fin::Aileron, { 3 * side, -1.8, 0 }, { 1, 0, 0 } });
	}
	v.flight.motion.v = direction(0) * speed;
	const auto mass = v.mass();
	Controls input = stick();
	input.hold = Controls::Hold::Attitude;
	const auto roll = [&]() {
		v.set_surface_pose(mass.center, {});
		return v.forces(air, input, mass, 0.01, 0.01).torque.y;
	};
	CHECK(std::abs(roll()) < 1e-8);
	v.q = Quat::from_axis_angle({ 0, 1, 0 }, 12 * deg);
	CHECK(roll() < 0); // Uncommanded bank is corrected.
	input.turn.x = 0.5;
	CHECK(roll() < 0); // Pitch input must not cancel roll correction.
	input.turn = { 0, 1, 0 };
	CHECK(roll() > 0); // The pilot now commands more bank.
	input.turn = {};
	CHECK(std::abs(roll()) < 1e-8); // Capture that bank, not the initial one.
	input.hold = Controls::Hold::Off;
	v.q = Quat::from_axis_angle({ 0, 1, 0 }, -18 * deg);
	CHECK(std::abs(roll()) < 1e-8);
	input.hold = Controls::Hold::Attitude;
	CHECK(std::abs(roll()) < 1e-8);
	v.q = Quat::from_axis_angle({ 0, 1, 0 }, -24 * deg);
	CHECK(roll() > 0);
}

TEST_CASE("aircraft: hinged surfaces use simulation time and reverse through trim") {
	struct Timing {
		Fin::Role role;
		double outward, returning;
	};
	for (auto timing : { Timing{ Fin::Aileron, 0.20, 0.045 }, Timing{ Fin::Elevator, 0.25, 0.065 },
			Timing{ Fin::Rudder, 0.30, 0.070 }, Timing{ Fin::Elevon, 0.22, 0.040 } }) {
		CAPTURE(timing.role);
		Fin fin;
		fin.role = timing.role;
		fin.steer = 20 * deg;
		fin.step(fin.steer, timing.outward / 4);
		CHECK(fin.deflection == doctest::Approx(5 * deg));
		fin.step(0, 0);
		CHECK(fin.deflection == doctest::Approx(5 * deg));
		fin.step(2 * deg, timing.returning);
		CHECK(fin.deflection == doctest::Approx(2 * deg));
		fin.step(40 * deg, timing.outward);
		CHECK(fin.deflection == fin.steer);
		fin.step(0, timing.returning / 2);
		CHECK(fin.deflection == doctest::Approx(10 * deg));
		fin.step(0, timing.returning / 2);
		CHECK(std::abs(fin.deflection) < 1e-12);
		fin.deflection = fin.steer;
		constexpr double reversal = 0.020;
		const double interval = reversal + 0.3 * timing.outward;
		for (int count : { 1, 3, 17, 120 }) {
			Fin copy = fin;
			for (int tick = 0; tick < count; ++tick) {
				copy.step(-fin.steer, interval / count);
			}
			CHECK(copy.deflection == doctest::Approx(-6 * deg));
			copy.step(-fin.steer, 0.7 * timing.outward);
			CHECK(copy.deflection == doctest::Approx(-fin.steer));
		}
		fin.trim = -4 * deg;
		fin.deflection = 6 * deg;
		fin.step(-fin.steer, reversal / 2 + timing.outward / 4);
		CHECK(fin.deflection == doctest::Approx(-9 * deg));
		fin.step(fin.trim, timing.returning);
		CHECK(fin.deflection == fin.trim);
	}
}

TEST_CASE("aircraft: mixed elevon advances once and force probes preserve its actual position") {
	Vessel v;
	v.parts.resize(1);
	v.parts[0].dry_mass = 1000;
	v.parts[0].fins.push_back({ { 3, -2, 0 }, { 0, 0, 1 }, 0.5, 20 * deg, Fin::Elevon,
		{ 3, -1.8, 0 }, { 1, 0, 0 } });
	auto &fin = v.parts[0].fins[0];
	v.flight.motion.v = direction(0) * speed;
	const auto mass = v.mass();
	Controls input = stick(1);
	input.turn.y = 1;
	const double dt = 0.055;
	const auto partial = v.forces(air, input, mass, dt, dt);
	CHECK(fin.deflection == doctest::Approx(-5 * deg));
	CHECK(partial.torque.x > 0);
	CHECK(partial.torque.y > 0);
	const auto probe = v.forces(air, stick(-1), mass, 0.02);
	CHECK((probe.torque - partial.torque).length() < 1e-9);
	CHECK(fin.deflection == doctest::Approx(-5 * deg));
	const auto full = v.forces(air, input, mass, 0.165, 0.165);
	CHECK(full.torque.x > partial.torque.x);
	CHECK(fin.deflection == doctest::Approx(-20 * deg));
	input.turn.y = -1;
	v.forces(air, input, mass, 0.020, 0.020);
	CHECK(fin.deflection == doctest::Approx(-10 * deg));
}

TEST_CASE("aircraft: hinges mix mirrored controls, limit travel and require air") {
	Vessel v;
	v.parts.resize(1);
	v.parts[0].dry_mass = 1000;
	auto &fins = v.parts[0].fins;
	for (double side : { -1., 1. }) {
		fins.push_back({ { 3 * side, -2, 0 }, { 0, 0, 1 }, 0.5, 15 * deg, Fin::Aileron, { 3 * side, -1.8, 0 }, { 1, 0, 0 } });
	}
	v.flight.motion.v = direction(0) * speed;
	const auto control = [&](Vec3 input) {
		Controls c = stick();
		c.turn = input;
		v.set_surface_pose(v.mass().center, input); // Steady authority, independent of servo time.
		return v.forces(air, c, v.mass(), 0).torque;
	};
	CHECK(control({ 1, 0, 1 }).length() < 1e-8);
	const Vec3 roll = control({ 0, 1, 0 });
	CHECK(roll.y > 100);
	CHECK(std::abs(roll.x) < 1e-8);
	CHECK(fins[0].deflection == -fins[1].deflection);
	fins[0].role = fins[1].role = Fin::Elevator;
	CHECK(control({ 0, 1, 1 }).length() < 1e-8);
	CHECK(control({ 1, 0, 0 }).x > 100);
	CHECK(fins[0].deflection == fins[1].deflection);
	fins[0].role = fins[1].role = Fin::Elevon;
	control({ 1, 1, 0 });
	CHECK(fins[0].deflection == 0);
	CHECK(fins[1].deflection == -15 * deg);
	fins[0].trim = fins[1].trim = 3 * deg;
	CHECK(control({}).x < 0);
	fins = { { { 0, -3, 1 }, { 1, 0, 0 }, 0.6, 18 * deg, Fin::Rudder, { 0, -2.8, 1 }, { 0, 0, -1 } } };
	CHECK(control({ 1, 1, 0 }).length() < 1e-8);
	CHECK(control({ 0, 0, 1 }).z > 100);
	v.flight.motion.v = {};
	CHECK(control({ 0, 0, 1 }).length() == 0);
	CHECK(fins[0].deflection == 18 * deg);
}

Vessel prop_plane() {
	Vessel v;
	VesselPart tank;
	tank.dry_mass = 300;
	tank.fuel = tank.capacity = 10;
	VesselPart prop;
	prop.parent = 0;
	prop.dry_mass = 50;
	prop.propeller = prop.running = true;
	prop.thrust = 5200;
	prop.exhaust_space = prop.exhaust_ground = 104000;
	prop.nozzle = { 0, 2, 0 };
	v.parts = { tank, prop };
	return v;
}

TEST_CASE("aircraft: propeller pulls along the nose and fades with forward airspeed") {
	Vessel v = prop_plane();
	v.parts[1].gimbal = 0.2; // Even a steering command cannot tilt a prop.
	v.parts[0].wheel_torque = 10;
	Controls c = stick(1);
	c.throttle = 1;
	AirState wind = air;
	wind.velocity = { 0, 200, 0 };
	const auto at = [&](double forward) {
		v.flight.motion.v = wind.velocity + Vec3(0, forward, 0);
		return v.forces(wind, c, v.mass(), 0.02);
	};
	const auto still = at(0);
	CHECK(still.thrust == doctest::Approx(5200));
	CHECK(still.rocket_thrust == 0);
	CHECK(still.jet_thrust == 0);
	CHECK(still.push.y == doctest::Approx(5200));
	CHECK(still.push.x == 0);
	CHECK(still.push.z == 0);
	CHECK(still.flow == doctest::Approx(0.05));
	CHECK(v.parts[1].burns);
	CHECK(at(-40).thrust == doctest::Approx(5200));
	CHECK(at(40).thrust / still.thrust == doctest::Approx(0.8).epsilon(0.05));
	const auto fast = at(100);
	CHECK(fast.thrust > 0);
	CHECK(fast.thrust < 0.3 * still.thrust);
	CHECK(at(130).thrust == 0);
	CHECK(at(160).flow == 0);
	CHECK_FALSE(v.parts[1].burns);
	v.consume(wind, c, 1);
	CHECK(v.parts[0].fuel == 10);
}

TEST_CASE("aircraft: propeller needs air, throttle and accessible fuel") {
	Vessel v = prop_plane();
	Controls c = stick();
	const auto step = [&](AirState now, double throttle, double power) {
		c.throttle = throttle;
		const double before = v.parts[0].fuel;
		const auto f = v.forces(now, c, v.mass(), 1);
		CHECK(f.thrust == doctest::Approx(5200 * power));
		CHECK(f.flow == doctest::Approx(0.05 * power));
		CHECK(v.parts[1].burns == (power > 0));
		v.consume(now, c, 1);
		CHECK(before - v.parts[0].fuel == doctest::Approx(f.flow));
	};
	step(air, 1, 1);
	step(air, 0.5, 0.5);
	step({ 0.6125, 1.0 }, 0.5, 0.25);
	step(air, 0, 0);
	step(air, -1, 0);
	step({}, 1, 0);
	AirState submerged = air;
	submerged.underwater = true;
	step(submerged, 1, 0);
	v.parts[1].splits = true;
	step(air, 1, 0);
	v.parts[1].splits = false;
	v.parts[0].fuel = 0.01;
	v.consume(air, c, 1);
	CHECK(v.parts[0].fuel == 0);
	step(air, 1, 0);
}

TEST_CASE("aircraft: staging shows static endurance but no propeller rocket performance") {
	Vessel v = prop_plane();
	v.parts[1].running = false;
	v.parts[1].stage = 1;
	CHECK_FALSE(v.has_thrust());
	CHECK(v.next_stage_is_due());
	const auto stages = v.stages();
	REQUIRE(stages.size() == 2);
	CHECK(stages[1].stage == 1);
	CHECK(stages[1].thrust_ground == doctest::Approx(5200));
	CHECK(stages[1].ground_flow == doctest::Approx(0.05));
	CHECK(stages[1].duration == doctest::Approx(200));
	CHECK(stages[1].thrust_space == 0);
	CHECK(stages[1].speed_change == 0);
	v.activate_stage();
	CHECK(v.has_thrust());
	CHECK(v.burn_time(10) == 0);
	Body earth;
	earth.id = "earth";
	earth.radius = radius;
	earth.mu = 9.81 * radius * radius;
	System system;
	REQUIRE(system.add(earth) == 0);
	v.flight = { 0, 0.0, { { 0, 0, radius + 100 }, { 0, 0, -10 } } };
	const auto ground = [](const Flight &f) { return f.motion.r.length() - radius; };
	CHECK_FALSE(v.brake(system, ground, 1).stops);
	const auto burn = v.last_burn(system, [](const Flight &) { return air; }, ground, 1, 20);
	CHECK(burn.falls);
	CHECK_FALSE(burn.is_strong);
	CHECK_FALSE(burn.possible);
}

TEST_CASE("aircraft: a rocket sharing the propeller tank keeps its vacuum performance") {
	Vessel v = prop_plane();
	VesselPart rocket;
	rocket.parent = 0;
	rocket.dry_mass = 20;
	rocket.running = true;
	rocket.thrust = rocket.exhaust_space = 3000;
	rocket.exhaust_ground = 2500;
	v.parts.push_back(rocket);
	const auto stages = v.stages();
	REQUIRE(stages.size() == 1);
	CHECK(stages[0].thrust_ground == doctest::Approx(7700));
	CHECK(stages[0].duration == doctest::Approx(10 / 1.05));
	CHECK(stages[0].thrust_space == doctest::Approx(3000));
	CHECK(stages[0].speed_change == doctest::Approx(3000 * std::log(380.0 / 370.0)));
	CHECK(v.burn_time(stages[0].speed_change) == doctest::Approx(10));
	Controls c = stick();
	c.throttle = 1;
	CHECK(v.forces(air, c, v.mass(), 1).thrust == doctest::Approx(7700));
	CHECK(v.parts[1].burns);
	const auto vacuum = v.forces({}, c, v.mass(), 1);
	CHECK(vacuum.thrust == doctest::Approx(3000));
	CHECK(vacuum.rocket_thrust == vacuum.thrust);
	CHECK(vacuum.flow == doctest::Approx(1));
	CHECK_FALSE(v.parts[1].burns);
	CHECK(v.parts[2].burns);
	v.consume({}, c, 1);
	CHECK(v.parts[0].fuel == doctest::Approx(9));
}

Vessel jet_plane() {
	Vessel v;
	VesselPart tank, jet, extension;
	tank.dry_mass = 1000;
	tank.seats = 1;
	tank.fuel = tank.capacity = 30;
	tank.integral_intakes = true; // Original jet fuselage.
	jet.parent = 0;
	jet.dry_mass = 400;
	jet.turbojet = jet.running = true;
	jet.thrust = 40000;
	jet.exhaust_space = jet.exhaust_ground = 32000;
	jet.height = 2;
	jet.center = { 0, -1.5, 0 };
	jet.nozzle = { 0, -2.5, 0 };
	extension.parent = 1;
	extension.afterburner = true;
	extension.dry_mass = 50;
	extension.center = { 0, -3, 0 };
	v.parts = { tank, jet, extension };
	return v;
}

TEST_CASE("aircraft: fractional side intakes meter thrust, reheat and fuel until the last scoop separates") {
	Vessel v = jet_plane();
	v.parts[0].integral_intakes = false;
	VesselPart scoop;
	scoop.parent = 0;
	scoop.intake = VesselPart::Side;
	scoop.dry_mass = 15;
	Controls power = stick();
	power.throttle = 1;
	power.afterburner = true;
	for (int count = 0; count <= 4; ++count) {
		const double share = std::min(1.0, count * 0.5);
		CHECK(v.has_thrust() == (count > 0));
		CHECK(v.inlet(1, 0).supply == share);
		CHECK(v.inlet(1, 1).recovery == doctest::Approx(share * 1.42));
		CHECK(v.inlet(1, 2.2).recovery == 0);
		const auto dry = v.stages()[0];
		CHECK(dry.supply == share);
		CHECK(dry.thrust_ground == doctest::Approx(40000 * share));
		CHECK(dry.ground_flow == doctest::Approx(1.25 * share));
		const auto wet = v.forces(air, power, v.mass(), 1);
		CHECK(wet.jet_thrust == doctest::Approx(62000 * share));
		CHECK(v.parts[1].reheat == (count > 0));
		const double before = v.parts[0].fuel;
		v.consume(air, power, 1);
		CHECK(before - v.parts[0].fuel == doctest::Approx(3 * share));
		if (count < 4) {
			v.parts.push_back(scoop);
		}
	}
	v.parts.resize(4);
	v.parts.back().splits = true;
	v.parts.back().stage = 0;
	CHECK(v.inlet(1, 0).supply == 0.5);
	REQUIRE(v.activate_stage().size() == 1);
	CHECK_FALSE(v.has_thrust());
	CHECK(v.forces(air, power, v.mass(), 1).jet_thrust == 0);
	CHECK_FALSE(v.parts[1].reheat);
	CHECK_FALSE(v.parts[1].burns);
}

TEST_CASE("aircraft: staging drops only the wall ducts on the separated branch") {
	for (auto kind : { VesselPart::Side, VesselPart::Ramp, VesselPart::Recessed, VesselPart::Heavy }) {
		CAPTURE(kind);
		Vessel v = jet_plane();
		v.parts[0].integral_intakes = false;
		VesselPart splitter;
		splitter.parent = 0;
		splitter.splits = true;
		splitter.dry_mass = 10;
		splitter.stage = 1;
		v.parts.push_back(splitter);
		VesselPart duct;
		duct.intake = kind;
		duct.dry_mass = 8;
		duct.parent = 3;
		v.parts.push_back(duct);
		// Complete the unit on the retained airframe using quarter ducts.
		const double remaining = 1.0 - duct.intake_capacity();
		duct.intake = VesselPart::Recessed;
		duct.parent = 0;
		for (int i = 0; i < 4 * remaining; ++i) {
			v.parts.push_back(duct);
		}
		CHECK(v.inlet(1, 0).supply == 1.0);
		const auto dropped = v.activate_stage();
		REQUIRE(dropped.size() == 1);
		REQUIRE(dropped[0].parts.size() == 2);
		CHECK(dropped[0].parts[1].intake == kind);
		CHECK_FALSE(dropped[0].open_intake(1));
		CHECK(v.inlet(1, 0).supply == remaining);
		CHECK(v.stages()[0].intake_capacity == remaining);
		CHECK(v.stages()[0].thrust_ground == doctest::Approx(40000 * remaining));
		CHECK(v.engine_output(1, air, 0, 1, true).flow == doctest::Approx(3 * remaining));
	}
}

TEST_CASE("aircraft: intake feedback separates capacity, recovery and power availability") {
	Vessel v = jet_plane();
	CHECK(v.stages()[0].integral);
	v.parts[0].integral_intakes = false;
	CHECK(v.flight_air_supply(air, 0) == 0);
	CHECK(v.flight_air_supply({}, 0) == 1); // Not an intake warning in vacuum.
	CHECK(v.flight_air_supply(air, -100) == 1);
	VesselPart scoop;
	scoop.parent = 0;
	scoop.intake = VesselPart::Side;
	v.parts.push_back(scoop);
	CHECK(v.flight_air_supply(air, 0) == 0.5);
	v.parts[0].fuel = 0;
	CHECK(v.flight_air_supply(air, 0) == 1);
	v.parts[0].fuel = 30;
	v.parts[1].running = false;
	CHECK(v.flight_air_supply(air, 0) == 1);
	v.parts[1].running = true;
	v.parts.push_back(scoop);
	CHECK(v.flight_air_supply(air, 2.4 * air.sound) == 1);
	CHECK(v.stage_estimates(false, false, air, 2.4)[0].recovery == 0);
	v.parts[4].intake = VesselPart::Adjustable;
	const auto mixed = v.stage_estimates(false, false, air, 2.4)[0];
	CHECK(mixed.jets == 1);
	CHECK(mixed.intake_capacity == 1.5);
	CHECK(mixed.supply == 1.0);
	CHECK(mixed.recovery == doctest::Approx(v.inlet(1, 2.4).recovery));
	v.parts[4].member = 2;
	CHECK(v.stages()[0].intake_capacity == 0.5);
	CHECK(v.flight_air_supply(air, 0) == 0.5);
}

TEST_CASE("aircraft: shared intake capacity follows demand, direct ownership and member boundaries") {
	Vessel v = jet_plane();
	v.parts[0].integral_intakes = false;
	v.parts.push_back(v.parts[1]);
	v.parts[3].center.x = 2;
	VesselPart scoop;
	scoop.parent = 0;
	scoop.intake = VesselPart::Side;
	v.parts.push_back(scoop);
	CHECK(v.inlet(1, 0).supply == 0.25);
	CHECK(v.inlet(3, 0).supply == 0.25);
	SUBCASE("only running engines share") {
		v.parts.push_back(scoop);
		CHECK(v.inlet(1, 0).supply == 0.5);
		CHECK(v.inlet(3, 0).supply == 0.5);
		v.parts[3].running = false;
		CHECK(v.inlet(1, 0).supply == 1);
		CHECK(v.inlet(3, 0).supply == 0);
	}
	SUBCASE("a side scoop never opens an axial socket") {
		v.parts[4].parent = 1;
		CHECK(v.intake_owner(4) == -1);
		CHECK(v.inlet(3, 0).supply == 0.25);
	}
	SUBCASE("a dedicated nose does not top up the other engine") {
		VesselPart nose;
		nose.intake = VesselPart::Fixed;
		nose.parent = 1;
		v.parts.push_back(nose);
		CHECK(v.inlet(1, 0).recovery == doctest::Approx(0.95));
		CHECK(v.inlet(3, 0).recovery == 0.5);
		v.parts[1].running = false;
		CHECK(v.inlet(3, 0).supply == 0.5);
	}
	SUBCASE("mixed recovery and bypass are weighted by capacity") {
		VesselPart cone;
		cone.parent = 0;
		cone.intake = VesselPart::Adjustable;
		v.parts.push_back(cone);
		CHECK(v.inlet(1, 0).supply == 0.75);
		CHECK(v.inlet(1, 0).recovery == doctest::Approx(0.7));
		CHECK(v.inlet(3, 0).adjustable == 0.5);
		v.parts[3].running = false;
		CHECK(v.inlet(1, 0).recovery == doctest::Approx(1.4 / 1.5));
		CHECK(v.inlet(1, 0).adjustable == doctest::Approx(1.0 / 1.5));
		CHECK(v.inlet(1, 2.4).recovery == doctest::Approx((0.90 + 0.46 * 1.44 + 0.20) / 1.5));
	}
	SUBCASE("neither legacy nor shared air crosses a docking port") {
		v.parts[4].member = 2;
		v.parts[0].member = 2;
		v.parts[0].integral_intakes = true;
		CHECK(v.inlet(1, 0).supply == 0);
		v.parts[3].member = 2;
		CHECK(v.inlet(3, 0).supply == 0.5);
		v.parts.pop_back();
		CHECK(v.inlet(3, 0).supply == 1);
		CHECK(v.inlet(1, 0).supply == 0);
	}
}

TEST_CASE("aircraft: intake supply, direct priority, bypass and drag") {
	Vessel v = jet_plane();
	VesselPart cone;
	cone.parent = 0;
	cone.intake = VesselPart::Adjustable;
	cone.dry_mass = 160;
	cone.height = 2;
	cone.radius = 0.6;
	cone.center = { 1.2, 0.5, 0 };
	v.parts.push_back(cone);
	CHECK(v.stages()[0].thrust_ground == doctest::Approx(36000));
	CHECK(v.stages(true)[0].ground_flow == doctest::Approx(2.7));
	v.flight.motion.v.y = 3.0 * air.sound;
	Controls power = stick();
	power.throttle = 1;
	const auto fast = v.forces(air, power, v.mass(), 1);
	CHECK(fast.thrust > 40000);
	CHECK(v.stage_estimates(false, false, air, 3)[0].thrust_ground == doctest::Approx(fast.thrust));
	v.consume(air, power, 1);
	CHECK(v.parts[0].fuel == doctest::Approx(30 - fast.flow));
	CHECK(v.engine_output(1, air, 3.6 * air.sound, 1, true).thrust == 0);
	const auto idle = v.forces(air, stick(0), v.mass(), 1);
	CHECK(idle.force.y < 0);
	CHECK(idle.torque.z < 0);
	v.parts[3].intake = VesselPart::Fixed;
	CHECK(v.engine_output(1, air, 2.5 * air.sound, 1, false).thrust > 0);
	CHECK(v.engine_output(1, air, 2.8 * air.sound, 1, false).thrust == 0);
	v.parts[3].intake = VesselPart::Standard;
	CHECK(v.engine_output(1, air, 2.2 * air.sound, 1, false).thrust == 0);
	v.parts.push_back(v.parts[1]);
	CHECK(v.inlet(1, 0).supply == 0.5);
	CHECK(v.inlet(4, 0).supply == 0.5);
	cone.parent = 1;
	cone.center.x = 0;
	v.parts.push_back(cone);
	CHECK(v.inlet(1, 3).adjustable == 1);
	CHECK(v.inlet(4, 3).recovery == 0);
	CHECK(v.inlet(4, 0).supply == 1);
	cone.parent = 0;
	v.parts.push_back(cone);
	CHECK(v.inlet(4, 0).supply == 1);
	CHECK(v.inlet(4, 0).recovery == doctest::Approx(0.95));
	CHECK(v.inlet(4, 0).adjustable == 0.5);
}

TEST_CASE("aircraft: nacelle openings follow the physical joint, not shared supply") {
	Vessel v = jet_plane();
	VesselPart intake;
	intake.intake = VesselPart::Adjustable;
	intake.parent = 1;
	intake.center = { 0, 0, 0 };
	v.parts.push_back(intake);
	CHECK(v.open_intake(3));
	CHECK(v.intake_owner(3) == 1);
	CHECK(v.exhaust_extension(1) == 2);
	SUBCASE("same socket, opposite tree order") {
		v.parts[3].parent = 0;
		v.parts[1].parent = 3;
		CHECK(v.intake_owner(3) == 1);
		CHECK(v.open_intake(3));
	}
	SUBCASE("remote wall mount supplies air without opening a motor face") {
		v.parts[3].parent = 0;
		v.parts[3].center.x = 1.5;
		CHECK(v.intake_owner(3) == -1);
		CHECK(v.open_intake(3));
		CHECK(v.inlet(1, 0).supply == 1);
	}
	SUBCASE("bad axial connections are not converted to remote inlets") {
		SUBCASE("gap") { v.parts[3].center.y += 0.06; }
		SUBCASE("offset") { v.parts[3].center.z += 0.06; }
		SUBCASE("reversed") { v.parts[3].turn = Quat::from_axis_angle({ 1, 0, 0 }, pi); }
		CHECK_FALSE(v.open_intake(3));
		CHECK(v.intake_owner(3) == -1);
		CHECK(v.inlet(1, 0).supply == 0);
	}
	SUBCASE("docked member cannot provide the duct or extension") {
		v.parts[3].member = v.parts[2].member = 2;
		CHECK_FALSE(v.open_intake(3));
		CHECK(v.intake_owner(3) == -1);
		CHECK(v.exhaust_extension(1) == -1);
	}
}

TEST_CASE("aircraft: SI-3 recessed wall ducts add in quarters and mix by capacity") {
	Vessel v = jet_plane();
	v.parts[0].integral_intakes = false;
	VesselPart duct;
	duct.parent = 0;
	duct.intake = VesselPart::Recessed;
	duct.dry_mass = 8;
	for (int count = 1; count <= 5; ++count) {
		v.parts.push_back(duct);
		const double share = std::min(1.0, count * 0.25);
		const auto stage = v.stages()[0];
		CHECK(stage.intake_capacity == count * 0.25);
		CHECK(v.inlet(1, 0).supply == share);
		CHECK(stage.thrust_ground == doctest::Approx(40000 * share));
		CHECK(stage.ground_flow == doctest::Approx(1.25 * share));
		CHECK(v.inlet(1, 1.0).recovery == doctest::Approx(1.24 * share));
		CHECK(v.inlet(1, 1.3).recovery == doctest::Approx(0.62 * share));
		CHECK(v.inlet(1, 1.6).recovery == 0.0);
	}
	v.parts.resize(6); // Two recessed ducts plus one half-unit scoop.
	v.parts.back().intake = VesselPart::Side;
	CHECK(v.inlet(1, 0).supply == 1.0);
	CHECK(v.inlet(1, 1.0).recovery == doctest::Approx(1.33));
	CHECK(v.inlet(1, 1.6).recovery == doctest::Approx(0.8024));
	v.parts.back().member = 1;
	CHECK(v.inlet(1, 0).supply == 0.5);
	CHECK(v.intake_owner(3) == -1);
}

TEST_CASE("aircraft: SI-2 wall ramps exchange low-speed power for supersonic recovery") {
	Vessel v = jet_plane();
	v.parts[0].integral_intakes = false;
	VesselPart duct;
	duct.parent = 0;
	duct.intake = VesselPart::Ramp;
	duct.dry_mass = 22;
	duct.radius = 0.255;
	v.parts.push_back(duct);
	CHECK(v.inlet(1, 0).supply == 0.5);
	CHECK(v.stages()[0].thrust_ground == doctest::Approx(18800));
	v.parts.push_back(duct);
	CHECK(v.stages()[0].intake_capacity == 1.0);
	CHECK(v.stages()[0].thrust_ground == doctest::Approx(37600));
	CHECK(v.stages(true)[0].thrust_ground == doctest::Approx(58280));
	CHECK(v.inlet(1, 1.0).recovery == doctest::Approx(1.39));
	CHECK(v.inlet(1, 1.6).recovery == doctest::Approx(1.668));
	CHECK(v.inlet(1, 2.2).recovery == doctest::Approx(1.748));
	CHECK(v.inlet(1, 2.6).recovery == doctest::Approx(0.874));
	CHECK(v.inlet(1, 3.0).supply == 1.0);
	CHECK(v.engine_output(1, air, 3.0 * air.sound, 1, true).flow == 0.0);
	v.parts[4].intake = VesselPart::Side;
	CHECK(v.inlet(1, 0).recovery == doctest::Approx(0.97));
	CHECK(v.inlet(1, 2.2).recovery == doctest::Approx(0.874));
	v.parts[4].member = 2;
	v.parts[3].parent = 1;
	CHECK(v.intake_owner(3) == -1);
	CHECK(v.inlet(1, 0).supply == 0.5);
	v.parts.pop_back();
	v.parts.pop_back();
	CHECK(v.inlet(1, 0).supply == 0.0);
}

TEST_CASE("aircraft: SI-4 is a full standard wall supply, not a motor opening") {
	Vessel v = jet_plane();
	v.parts[0].integral_intakes = false;
	VesselPart chin;
	chin.parent = 0;
	chin.intake = VesselPart::Heavy;
	chin.dry_mass = 30;
	chin.center = { 0, 1.5, -0.76 };
	chin.radius = 0.44;
	v.parts.push_back(chin);
	CHECK(v.intake_owner(3) == -1);
	CHECK(v.open_intake(3));
	CHECK(v.stages()[0].intake_capacity == 1.0);
	CHECK(v.stages()[0].thrust_ground == doctest::Approx(40000));
	CHECK(v.stages(true)[0].ground_flow == doctest::Approx(3.0));
	CHECK(v.inlet(1, 1.0).recovery == doctest::Approx(1.42));
	CHECK(v.inlet(1, 2.2).recovery == 0.0);
	SUBCASE("even at a motor socket a wall scoop cannot own the motor") {
		v.parts[3].parent = 1;
		v.parts[3].center = {};
		CHECK(v.intake_owner(3) == -1);
		CHECK(v.inlet(1, 0).supply == 1.0);
	}
	SUBCASE("two jets share SI-4 and SI-1 units; a dedicated cone wins") {
		v.parts.push_back(v.parts[1]);
		CHECK(v.inlet(4, 0).supply == 0.5);
		VesselPart small = chin;
		small.intake = VesselPart::Side;
		v.parts.push_back(small);
		CHECK(v.inlet(1, 0).supply == 0.75);
		CHECK(v.inlet(4, 0).supply == 0.75);
		v.parts[5].intake = VesselPart::Adjustable;
		CHECK(v.inlet(1, 0).recovery == doctest::Approx(0.95));
		v.parts[5].parent = 1;
		v.parts[5].center = {};
		CHECK(v.inlet(1, 0).recovery == doctest::Approx(0.90));
		CHECK(v.inlet(4, 0).recovery == 1.0);
	}
	SUBCASE("crossflow depends on the housing; no leakage across a docking port") {
		v.flight.motion.v = { 100, 0, 0 };
		const auto side = v.forces(air, stick(), v.mass(), 0);
		CHECK(-side.force.x == doctest::Approx(side.pressure * pi * 0.5 * chin.radius * chin.radius));
		CHECK(v.forces({}, stick(), v.mass(), 0).force.length() == 0);
		v.parts[3].member = 2;
		CHECK_FALSE(v.open_intake(3));
		CHECK(v.inlet(1, 0).supply == 0);
		CHECK(v.forces(air, stick(), v.mass(), 0).force.length() == 0);
	}
}

TEST_CASE("aircraft: SI-1 inlet losses and moments track the surviving connected scoops") {
	Vessel v = jet_plane();
	v.parts[0].integral_intakes = false;
	v.parts[1].running = false; // Drag depends on the connection, not throttle.
	VesselPart scoop;
	scoop.parent = 0;
	scoop.intake = VesselPart::Side;
	scoop.radius = 0.23;
	scoop.mouth_radius = 0.18;
	scoop.lip_radius = 0.22;
	scoop.dry_mass = 15;
	scoop.center = { 0.7, 1.5, 0 };
	v.parts.push_back(scoop);
	scoop.center.x = -0.7;
	v.parts.push_back(scoop);
	const double scoop_area = pi * (0.035 * 0.18 * 0.18 + 0.08 * (0.22 * 0.22 - 0.18 * 0.18));
	for (double mach : { 0.5, 1.0, 1.2 }) {
		v.flight.motion.v = { 0, mach * air.sound, 0 };
		const auto pair = v.forces(air, stick(), v.mass(), 0);
		// Remove the terminal nozzle's force and its lever about the shifted CG.
		Vessel bare = v;
		bare.parts.resize(3);
		const double outlet = -bare.forces(air, stick(), bare.mass(), 0).force.y;
		const double drag = pair.pressure * mach_factor(mach) * scoop_area;
		CHECK(-pair.force.y - outlet == doctest::Approx(2 * drag));
		CHECK(pair.torque.z == doctest::Approx(0));
		for (int lost : { 3, 4 }) {
			Vessel one = v;
			one.parts.erase(one.parts.begin() + lost);
			const auto mass = one.mass();
			const auto single = one.forces(air, stick(), mass, 0);
			CHECK(-single.force.y - outlet == doctest::Approx(drag));
			CHECK(single.torque.z - outlet * mass.center.x == doctest::Approx(-drag * (one.parts[3].center.x - mass.center.x)));
		}
	}
	v.flight.motion.v = { 100, 0, 0 };
	const auto side = v.forces(air, stick(), v.mass(), 0);
	CHECK(-side.force.x == doctest::Approx(side.pressure * pi * 0.23 * 0.23));
	CHECK(v.forces({}, stick(), v.mass(), 0).force.length() == 0);
	v.parts[1].member = 2;
	CHECK_FALSE(v.open_intake(3));
	CHECK_FALSE(v.open_intake(4));
	CHECK(v.forces(air, stick(), v.mass(), 0).force.length() == 0); // No analytical loss on a solid scoop.
}

TEST_CASE("aircraft: nacelle drag charges one inlet, one terminal outlet and their rims") {
	Vessel v = jet_plane();
	VesselPart intake;
	intake.parent = 1;
	intake.intake = VesselPart::Adjustable;
	intake.mouth_radius = 0.50;
	intake.lip_radius = 0.53;
	intake.radius = 0.60;
	v.parts.push_back(intake);
	v.parts[1].mouth_radius = 0.41;
	v.parts[1].lip_radius = 0.462;
	v.parts[2].mouth_radius = 0.43;
	v.parts[2].lip_radius = 0.478;
	const double inlet = 0.048 * 0.50 * 0.50 + 0.08 * (0.53 * 0.53 - 0.50 * 0.50);
	const double outlet = 0.020 * 0.43 * 0.43 + 0.08 * (0.478 * 0.478 - 0.43 * 0.43);
	const double bare = 0.020 * 0.41 * 0.41 + 0.08 * (0.462 * 0.462 - 0.41 * 0.41);
	Controls input = stick();
	input.throttle = 1;
	for (bool boost : { false, true }) {
		input.afterburner = boost;
		for (double mach : { 0.5, 1.0 }) {
			v.flight.motion.v = { 0, air.sound * mach, 0 };
			const auto f = v.forces(air, input, v.mass(), 0);
			CHECK(f.push.y - f.force.y == doctest::Approx(f.pressure * mach_factor(mach) * pi * (inlet + outlet)));
		}
	}
	v.parts[2].parent = 0;
	v.flight.motion.v = { 0, 100, 0 };
	const auto dry = v.forces(air, input, v.mass(), 0);
	CHECK(dry.push.y - dry.force.y == doctest::Approx(dry.pressure * pi * (inlet + bare)));
	v.flight.motion.v = { 100, 0, 0 };
	const auto side = v.forces(air, input, v.mass(), 0);
	CHECK(-side.force.x == doctest::Approx(side.pressure * pi * 0.5 * 0.60 * 0.60));
	CHECK(v.forces({}, input, v.mass(), 0).force.length() == 0.0);
}

TEST_CASE("aircraft: turbojet burns dry or reheated fuel through one fixed nozzle") {
	Vessel v = jet_plane();
	v.parts[1].gimbal = 0.3;
	Controls c = stick(1);
	CHECK_FALSE(c.afterburner);
	CHECK(v.has_reheat(1));
	const auto step = [&](double throttle, double thrust, double flow, bool wet) {
		c.throttle = throttle;
		const auto f = v.forces(air, c, v.mass(), 1);
		CHECK(f.thrust == doctest::Approx(thrust));
		CHECK(f.jet_thrust == f.thrust);
		CHECK(f.rocket_thrust == 0);
		CHECK(f.push.y == doctest::Approx(thrust));
		CHECK(f.push.x == 0);
		CHECK(f.push.z == 0);
		CHECK(f.flow == doctest::Approx(flow));
		CHECK(v.parts[1].burns == (flow > 0));
		CHECK(v.parts[1].reheat == wet);
		CHECK_FALSE(v.parts[2].burns);
		const double before = v.parts[0].fuel;
		v.consume(air, c, 1);
		CHECK(before - v.parts[0].fuel == doctest::Approx(flow));
	};
	step(1, 40000, 1.25, false);
	c.afterburner = true;
	step(1, 62000, 3, true);
	step(0.85, 52700, 2.55, true);
	step(0.84, 33600, 1.05, false);
	step(1, 62000, 3, true);
	step(0, 0, 0, false);
	v.parts[1].splits = true;
	step(1, 0, 0, false);
	v.parts[1].splits = false;
	v.parts[0].fuel = 0.1;
	v.consume(air, c, 1);
	CHECK(v.parts[0].fuel == 0);
	step(1, 0, 0, false);
}

TEST_CASE("aircraft: only a direct, aligned aft extension supplies reheat") {
	Vessel v = jet_plane();
	Controls c = stick();
	c.afterburner = true;
	c.throttle = 1;
	SUBCASE("bare engine") { v.parts.pop_back(); }
	SUBCASE("on tank") { v.parts[2].parent = 0; }
	SUBCASE("in front") { v.parts[2].center.y = 0; }
	SUBCASE("off axis") { v.parts[2].center.x = 0.5; }
	SUBCASE("gap") { v.parts[2].center.y -= 1; }
	SUBCASE("reversed") { v.parts[2].turn = Quat::from_axis_angle({ 1, 0, 0 }, pi); }
	SUBCASE("jettisoned") {
		v.parts[2].splits = true;
		v.parts[2].stage = 0;
		CHECK(v.forces(air, c, v.mass(), 1).jet_thrust == doctest::Approx(62000));
		REQUIRE(v.activate_stage().size() == 1);
		v.flight.motion.v = {};
	}
	CHECK_FALSE(v.has_reheat(1));
	CHECK(v.forces(air, c, v.mass(), 1).jet_thrust == doctest::Approx(40000));
	CHECK_FALSE(v.parts[1].reheat);
}

TEST_CASE("aircraft: turbojet ram recovery, supersonic flight and flameout") {
	Vessel v = jet_plane();
	Controls c = stick();
	c.throttle = 1;
	AirState wind = air;
	wind.sound = 300;
	wind.velocity.y = 200;
	const auto at = [&](double forward) {
		v.flight.motion.v = wind.velocity + Vec3(0, forward, 0);
		return v.forces(wind, c, v.mass(), 1).jet_thrust;
	};
	CHECK(at(300) == doctest::Approx(40000 * 1.42));
	CHECK(v.forces(wind, c, v.mass(), 1).flow == doctest::Approx(1.25 * 1.42));
	CHECK(at(360) == doctest::Approx(at(450)));
	CHECK(at(540) > 20000);
	wind.density *= 0.5;
	CHECK(at(0) == doctest::Approx(20000));
	c.afterburner = true;
	const auto stopped = [&](double forward) {
		CHECK(at(forward) == 0);
		CHECK_FALSE(v.parts[1].burns);
		CHECK_FALSE(v.parts[1].reheat);
		v.consume(wind, c, 1);
		CHECK(v.parts[0].fuel == 30);
	};
	stopped(700);
	stopped(-100);
	wind.underwater = true;
	stopped(0);
	wind.underwater = false;
	wind.height = 30000;
	stopped(0);
	wind = {};
	stopped(0);
}

TEST_CASE("aircraft: jet stages give static endurance but only rockets give vacuum delta-v") {
	Vessel v = jet_plane();
	v.parts[1].running = false;
	v.parts[1].stage = 1;
	const auto dry = v.stages(), wet = v.stages(true);
	REQUIRE(dry.size() == 2);
	REQUIRE(wet.size() == 2);
	CHECK(dry[1].duration == doctest::Approx(24));
	CHECK(dry[1].thrust_ground == doctest::Approx(40000));
	CHECK(dry[1].ground_flow == doctest::Approx(1.25));
	CHECK(dry[1].ground_mass == doctest::Approx(v.mass().mass));
	CHECK(dry[1].ground_fuel == doctest::Approx(30));
	CHECK(wet[1].duration == doctest::Approx(10));
	CHECK(wet[1].thrust_ground == doctest::Approx(62000));
	CHECK(wet[1].ground_flow == doctest::Approx(3));
	CHECK(wet[1].ground_mass == doctest::Approx(dry[1].ground_mass));
	CHECK(wet[1].thrust_space == 0);
	CHECK(wet[1].speed_change == 0);
	v.activate_stage();
	CHECK(v.has_thrust());
	CHECK(v.fuel_of_engines(true) == 0);
	CHECK(v.burn_time(10) == 0);
	VesselPart rocket;
	rocket.running = true;
	rocket.parent = 0;
	rocket.thrust = rocket.exhaust_space = rocket.exhaust_ground = 3000;
	v.parts.push_back(rocket);
	const auto mixed = v.stages(true);
	REQUIRE(mixed.size() == 1);
	CHECK(mixed[0].duration == doctest::Approx(7.5));
	CHECK(mixed[0].thrust_space == doctest::Approx(3000));
	CHECK(mixed[0].speed_change == doctest::Approx(3000 * std::log(1480.0 / 1450.0)));
}

TEST_CASE("aircraft: docking transforms and reindexes the turbojet and its extension together") {
	Vessel host = prop_plane(), plane = jet_plane();
	host.parts[0].seats = 1;
	host.parts[0].port = plane.parts[0].port = true;
	Controls c = stick();
	c.throttle = 1;
	c.afterburner = true;
	plane.forces(air, c, plane.mass(), 1);
	host.join(plane, 0, 0, 1, 2);
	CHECK(host.has_reheat(3));
	CHECK_FALSE(host.parts[3].reheat);
	CHECK(host.forces(air, c, host.mass(), 1).jet_thrust == 0);
	host.control(2);
	CHECK(host.forces(air, c, host.mass(), 1).jet_thrust == doctest::Approx(62000));
	Vessel::Member moved;
	host.undock(2, moved);
	CHECK(host.has_reheat(1));
}

TEST_CASE("aircraft: airbrake strokes reverse in place and drag tracks the rotating panel") {
	Vessel v;
	VesselPart p;
	p.dry_mass = 1600;
	p.center = Vec3(0, 2, 0);
	p.airbrake.area = 0.6;
	p.airbrake.travel = 65 * deg;
	p.airbrake.panels.push_back({ Vec3(0, 3, 0.55), Vec3(0, -0.4, 0), Vec3(0, 0, 0.4) });
	v.parts.push_back(p);
	auto &a = v.parts[0].airbrake;
	auto c = stick();
	AirState wind = air;
	wind.velocity = Vec3(0, 20, 0);
	v.flight.motion.v = Vec3(0, 100, 0);
	const auto sample = [&]() { return v.forces(wind, c, v.mass(), 1.0 / 120); };
	c.airbrakes = true;
	CHECK(sample().force.length() == 0); // Sampling must not advance the clock.
	v.consume(wind, c, 0.2);
	CHECK(a.extension == doctest::Approx(0.2));
	c.airbrakes = false;
	v.consume(wind, c, 0.15);
	CHECK(a.extension == doctest::Approx(0.1));
	c.airbrakes = true;
	v.consume(wind, c, 0.4);
	CHECK(a.extension == doctest::Approx(0.5));
	const double sine = std::sin(32.5 * deg);
	const double drag = 0.5 * wind.density * 80 * 80 * a.area * sine;
	CHECK(sample().force.y == doctest::Approx(-drag));
	CHECK(sample().torque.x == doctest::Approx((0.55 + 0.4 * sine) * drag));
	CHECK(sample().torque.z == 0);
	for (int i = 0; i < 60; ++i) {
		v.consume(wind, c, 1.0 / 120);
	}
	CHECK(a.extension == 1);
	CHECK(sample().force.y == doctest::Approx(-drag * std::sin(65 * deg) / sine));
	wind.underwater = true;
	CHECK(sample().force.length() == 0);
	wind = {};
	CHECK(sample().force.length() == 0);
	CHECK(sample().torque.length() == 0);
	c.airbrakes = false;
	for (int i = 0; i < 180; ++i) {
		v.consume(wind, c, 1.0 / 120);
	}
	CHECK(a.extension == 0);
}

TEST_CASE("aircraft: symmetric airbrakes sum across segments and damp local spin") {
	Vessel v;
	VesselPart p;
	p.dry_mass = 1000;
	p.airbrake.area = 0.5;
	p.airbrake.travel = 65 * deg;
	for (double side : { -1.0, 1.0 }) {
		p.airbrake.panels.push_back({ Vec3(0.55 * side, 0, 0), Vec3(0, -0.4, 0), Vec3(0.4 * side, 0, 0) });
	}
	v.parts.push_back(p);
	v.parts.push_back(p);
	v.flight.motion.v = Vec3(0, 100, 0);
	auto c = stick();
	c.airbrakes = true;
	v.consume(air, c, 2.0);
	const auto sample = [&]() { return v.forces(air, c, v.mass(), 0.01); };
	const double drag = 0.5 * air.density * 100 * 100 * 4 * p.airbrake.area * std::sin(65 * deg);
	CHECK(sample().force.y == doctest::Approx(-drag));
	CHECK(sample().torque.length() == 0);
	v.flight.motion.v = {};
	v.set_spin(Vec3(0, 2, 0));
	CHECK(sample().force.length() == 0);
	CHECK(sample().torque.y < 0);
}

TEST_CASE("aircraft: brake chute extraction, inflation, abort and reuse are independent of stages") {
	Vessel v;
	VesselPart body;
	body.dry_mass = 2000;
	body.center = Vec3(0.3, 2, 0);
	v.parts.push_back(body);
	CHECK_FALSE(v.set_brake_chutes(true));
	auto &b = v.parts[0].brake_chute;
	b.area = 6;
	b.at = body.center + Vec3(0.4, -3, 0.7);
	v.flight.motion.v = Vec3(0, 50, 0);
	const auto sample = [&]() { return v.forces(air, stick(), v.mass(), 1.0 / 120); };
	CHECK(v.current_stage() == -1);
	CHECK(sample().force.length() == 0);
	CHECK(v.set_brake_chutes(true));
	v.consume(air, stick(), 0.2);
	CHECK(sample().force.length() == 0);
	v.consume(air, stick(), 0.4);
	CHECK_FALSE(v.set_brake_chutes(true));
	CHECK(b.inflation() == doctest::Approx(0.5));
	const double full = 0.5 * air.density * 50 * 50 * b.area;
	CHECK(sample().force.y == doctest::Approx(-full * 0.25));
	for (int i = 0; i < 48; ++i) {
		v.consume(air, stick(), 1.0 / 120);
	}
	CHECK(b.state == BrakeChute::Open);
	const auto f = sample();
	CHECK(f.force.y == doctest::Approx(-full));
	CHECK(f.torque.x == doctest::Approx(0.7 * full));
	CHECK(f.torque.z == doctest::Approx(-0.4 * full));
	CHECK_FALSE(v.parts[0].chute_armed);
	CHECK(v.parts[0].chute_open == 0);
	CHECK(v.set_brake_chutes(false));
	CHECK(sample().force.length() == 0);
	v.consume(air, stick(), 10);
	CHECK_FALSE(v.set_brake_chutes(true));
	b.begin_repack();
	b.step(0.5);
	b.begin_repack(); // Placing a resting vessel again must not reset the clock.
	CHECK_FALSE(v.set_brake_chutes(true));
	b.step(0.5);
	CHECK(v.set_brake_chutes(true));
	CHECK(v.set_brake_chutes(false)); // Abort during extraction too.
}

TEST_CASE("aircraft: brake chutes see local wind, sum mirrored pulls and dissipate energy") {
	Vessel v;
	VesselPart p;
	p.dry_mass = 1000;
	p.brake_chute.area = 10;
	for (double side : { -1.0, 1.0 }) {
		p.brake_chute.at = Vec3(side, 0, 0);
		v.parts.push_back(p);
	}
	REQUIRE(v.set_brake_chutes(true));
	v.consume(air, stick(), 1.0);
	AirState local = air;
	local.velocity = Vec3(0, 20, 0);
	v.flight.motion.v = Vec3(0, 60, 0);
	auto sample = [&]() { return v.forces(local, stick(), v.mass(), 0.01); };
	CHECK(sample().force.y == doctest::Approx(-19600.0));
	CHECK(sample().torque.length() == 0);
	local.density *= 0.5;
	CHECK(sample().force.y == doctest::Approx(-9800.0));
	local.density = 0;
	CHECK(sample().force.length() == 0);
	local.density = air.density;
	local.underwater = true;
	CHECK(sample().force.length() == 0);
	local.underwater = false;
	v.flight.motion.v = local.velocity;
	v.set_spin(Vec3(0, 0, 2));
	CHECK(sample().force.length() == 0);
	CHECK(sample().torque.z == doctest::Approx(-49));
	v.set_spin(Vec3(0, 2, 0));
	CHECK(sample().torque.y == doctest::Approx(-49));
	v.set_spin(Vec3(2, 0, 0));
	CHECK(sample().torque.length() == 0); // Spin around the two outlets sees no wind.
	v.set_spin({});
	v.flight.motion.v = Vec3(0, 60, 0);
	const double dt = 10.0;
	const auto limited = v.forces(local, stick(), v.mass(), dt);
	CHECK(40.0 + limited.force.y * dt / v.mass().mass == doctest::Approx(0.0));
}

} // namespace
