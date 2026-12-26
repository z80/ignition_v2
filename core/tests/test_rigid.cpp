#include "helpers.hpp"

using namespace ign;

namespace {

RigidState body(Random &random, double mass, double size, const Vec3 &r) {
	const Mat3 turn = random.rotation().matrix();
	const Mat3 inertia = turn * Mat3::diagonal(Vec3(0.1, 0.45, 0.5) * (mass * size * size)) * turn.transposed();
	return { mass, r, random.vector(0.5), random.vector(0.05), inertia };
}

struct Totals {
	Vec3 momentum, spin;
	double energy = 0;
};
Totals totals(const std::vector<RigidState> &bodies) {
	Totals t;
	for (const RigidState &b : bodies) {
		t.momentum += b.v * b.mass;
		t.spin += b.spin_momentum() + b.r.cross(b.v) * b.mass;
		t.energy += b.energy();
	}
	return t;
}

} // namespace

TEST_CASE("mass, balance and inertia of a vessel") {
	// Two halves of a cylinder are one cylinder.
	const Mat3 half = cylinder_inertia(500, 1.0, 2.0);
	const MassProperties whole = combine({ { 500, Vec3(0, 1, 0), half }, { 500, Vec3(0, 3, 0), half } });
	const Mat3 expected = cylinder_inertia(1000, 1.0, 4.0);
	CHECK(whole.mass == 1000);
	CHECK(distance(whole.center, Vec3(0, 2, 0)) < 1e-14);
	for (int i = 0; i < 3; ++i) {
		CHECK(distance(whole.inertia.row[i], expected.row[i]) < 1e-9);
	}
	// A tank on one side gives products of inertia, the part that Godot cannot store.
	const MassProperties uneven = combine({ { 1000, Vec3(0, 2, 0), expected }, { 300, Vec3(2, 0.5, 0.4), half } });
	CHECK(std::abs(uneven.inertia.row[0].y) > 100);
	const Eigen3 e = eigen_symmetric(uneven.inertia);
	CHECK(e.values.x > 0);
}

TEST_CASE("docking and undocking keep momentum and spin") {
	Random random;
	for (int i = 0; i < 50; ++i) {
		std::vector<RigidState> parts = { body(random, 30e3, 10, Vec3()), body(random, 120e3, 20, Vec3(12, 3, 0)), body(random, 100, 1, Vec3(-4, 0, 2)) };
		const Totals before = totals(parts);
		const RigidState docked = join(parts);
		const Totals together = totals({ docked });
		CHECK(distance(before.momentum, together.momentum) / before.momentum.length() < 1e-13);
		CHECK(distance(before.spin, together.spin) / before.spin.length() < 1e-12);
		CHECK(together.energy <= before.energy); // The latch takes up the rest.

		separate(docked, parts);
		const Totals apart = totals(parts);
		CHECK(distance(apart.momentum, together.momentum) / before.momentum.length() < 1e-13);
		CHECK(distance(apart.spin, together.spin) / before.spin.length() < 1e-12);
		CHECK(apart.energy == doctest::Approx(together.energy).epsilon(1e-12));

		push_apart(parts[0], parts[1], Vec3(5000, 100, 0), Vec3(6, 1, 0));
		const Totals pushed = totals(parts);
		CHECK(distance(pushed.momentum, apart.momentum) / before.momentum.length() < 1e-13);
		CHECK(distance(pushed.spin, apart.spin) / before.spin.length() < 1e-12);
	}
}

TEST_CASE("design 6.3: a tumbling vessel at 120 steps per second") {
	const Vec3 inertia(75.8e3, 305.5e3, 344.3e3);
	const Quat start = Quat::from_rotation_vector(Vec3(0.4, -0.2, 0.9));
	const Vec3 w0(0.3, 0.5, 0.2);
	const Vec3 momentum = start * (Mat3::diagonal(inertia) * (start.conjugate() * w0));
	Tumble game{ start, momentum }, exact{ start, momentum };
	for (int i = 0; i < 20 * 120; ++i) {
		game.advance(inertia, {}, 1.0 / 120);
	}
	for (int i = 0; i < 20 * 20000; ++i) {
		exact.advance(inertia, {}, 1.0 / 20000);
	}
	MESSAGE("error after 20 s: ", game.q.angle_to(exact.q) / degree, " degrees");
	CHECK(game.q.angle_to(exact.q) < 0.05 * degree);
	const auto energy = [&](const Tumble &t) { return 0.5 * t.momentum.dot(t.spin(inertia)); };
	CHECK(energy(game) == doctest::Approx(energy({ start, momentum })).epsilon(1e-4));
}

TEST_CASE("tumbling against the known solution for a symmetric body") {
	// The axis of a symmetric top circles around the momentum at the rate L / I_across.
	const Vec3 inertia(400, 100, 400);
	const Vec3 momentum(30, 80, 0);
	Tumble top{ Quat(), momentum };
	const double t = 10.0;
	for (int i = 0; i < 1200; ++i) {
		top.advance(inertia, {}, t / 1200);
	}
	const Vec3 axis = Quat::from_rotation_vector(momentum * (t / 400)) * Vec3(0, 1, 0);
	CHECK(distance(top.q * Vec3(0, 1, 0), axis) < 1e-4);
	CHECK(top.momentum.x == 30.0);
}

TEST_CASE("torque changes the spin by the right amount") {
	Tumble t{ Quat(), {} };
	for (int i = 0; i < 120; ++i) {
		t.advance(Vec3(10, 20, 30), Vec3(0, 40, 0), 1.0 / 120);
	}
	CHECK(t.spin(Vec3(10, 20, 30)).y == doctest::Approx(2.0));
	CHECK(t.q.angle_to(Quat::from_axis_angle(Vec3(0, 1, 0), 1.0)) < 1e-9);
}
