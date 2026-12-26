#include "helpers.hpp"

#include "ign/frames.hpp"
#include "ign/view_scale.hpp"

using namespace ign;

TEST_CASE("quaternions and matrices agree") {
	Random random;
	for (int i = 0; i < 200; ++i) {
		const Quat a = random.rotation(), b = random.rotation();
		const Vec3 v = random.vector(3);
		CHECK(distance((a * b) * v, a * (b * v)) < 1e-14);
		CHECK(distance(a.matrix() * v, a * v) < 1e-14);
		CHECK(Quat::from_matrix(a.matrix()).angle_to(a) < 1e-14);
		CHECK((a * v).length() == doctest::Approx(v.length()).epsilon(1e-14));
	}
}

TEST_CASE("inverse and eigenvectors of matrices") {
	Random random;
	for (int i = 0; i < 100; ++i) {
		const Mat3 turn = random.rotation().matrix();
		const Vec3 values(random.value(1, 5), random.value(6, 9), random.value(10, 20));
		const Mat3 m = turn * Mat3::diagonal(values) * turn.transposed();
		const Vec3 v = random.vector();
		CHECK(distance(m.inverse() * (m * v), v) < 1e-13);
		const Eigen3 e = eigen_symmetric(m);
		CHECK(distance(e.axes * (Mat3::diagonal(e.values) * (e.axes.transposed() * v)), m * v) < 1e-12);
		CHECK(e.axes.determinant() == doctest::Approx(1.0));
	}
}

TEST_CASE("old defect 3: inverse of a moving, turning state") {
	Random random;
	for (int i = 0; i < 200; ++i) {
		const State s = random.state();
		for (const State &none : { s.compose(s.inverse()), s.inverse().compose(s) }) {
			CHECK(none.r.length() < 1e-13);
			CHECK(none.v.length() < 1e-13);
			CHECK(none.w.length() < 1e-13);
			CHECK(none.q.angle_to(Quat()) < 1e-14);
		}
	}
}

TEST_CASE("velocities of composed states are the change of their positions") {
	Random random;
	const auto later = [](const State &s, double dt) {
		return State{ s.r + s.v * dt, Quat::from_rotation_vector(s.w * dt) * s.q, s.v, s.w };
	};
	const double dt = 1e-6;
	for (int i = 0; i < 100; ++i) {
		const State a = random.state(), b = random.state();
		const Vec3 change = (later(a, dt).compose(later(b, dt)).r - later(a, -dt).compose(later(b, -dt)).r) / (2 * dt);
		CHECK(distance(change, a.compose(b).v) < 1e-7);
		const Vec3 back = (later(a, dt).inverse().r - later(a, -dt).inverse().r) / (2 * dt);
		CHECK(distance(back, a.inverse().v) < 1e-7);
	}
}

TEST_CASE("frame tree: relative states and changing parent") {
	Random random;
	FrameTree tree;
	const int root = tree.add(FrameTree::none, {});
	const int planet = tree.add(root, { Vec3(4.5e12, 1e11, 0), random.rotation(), Vec3(0, 0, 5e3), random.vector(1e-4) });
	const int ground = tree.add(planet, { random.vector(6e6), random.rotation(), {}, random.vector(1e-4) });
	const int ship = tree.add(ground, random.state());
	const int other = tree.add(planet, { random.vector(6e6), random.rotation(), random.vector(10), {} });

	const State before = tree.relative(ship, other);
	CHECK(distance(before.r, tree.relative(other, ship).inverse().r) < 1e-8);
	REQUIRE(tree.set_parent(ship, other));
	CHECK(tree.parent(ship) == other);
	const State after = tree.relative(ship, other);
	// Neptune's distance above the common ancestor must not cost precision.
	CHECK(distance(before.r, after.r) < 1e-8);
	CHECK(distance(before.v, after.v) < 1e-9);
	CHECK(before.q.angle_to(after.q) < 1e-14);
	CHECK_FALSE(tree.set_parent(planet, ship)); // A frame cannot lie inside itself.
	CHECK(tree.parent(planet) == root);
}

TEST_CASE("old defect 5: forces in a turning frame that is not aligned with the axis") {
	Random random;
	for (int run = 0; run < 20; ++run) {
		// Straight, force-free flight, seen from a frame that turns around a tilted axis.
		const Quat start = random.rotation();
		const Vec3 w_world = random.vector(0.3);
		const Vec3 w = start.conjugate() * w_world; // Constant also in the turning frame.
		const Vec3 r0 = random.vector(10), v0 = random.vector(2);
		Vec3 r = start.conjugate() * r0;
		Vec3 v = start.conjugate() * (v0 - w_world.cross(r0));
		const double dt = 1e-3;
		for (int i = 0; i < 5000; ++i) {
			const auto a = [&](const Vec3 &p, const Vec3 &u) { return turning_frame_acceleration(w, p, u); };
			const Vec3 k1 = a(r, v), v2 = v + k1 * (dt / 2);
			const Vec3 k2 = a(r + v * (dt / 2), v2), v3 = v + k2 * (dt / 2);
			const Vec3 k3 = a(r + v2 * (dt / 2), v3), v4 = v + k3 * dt;
			const Vec3 k4 = a(r + v3 * dt, v4);
			r += (v + v2 * 2.0 + v3 * 2.0 + v4) * (dt / 6);
			v += (k1 + k2 * 2.0 + k3 * 2.0 + k4) * (dt / 6);
		}
		const Quat now = Quat::from_rotation_vector(w_world * 5.0) * start;
		CHECK(distance(now * r, r0 + v0 * 5.0) < 1e-9);
	}
}

TEST_CASE("old defect 6: drawing distance and its inverse") {
	const ViewScale scale;
	for (const double d : { 0.0, 1.0, 4.9e9, 5e9, 5.1e9, 1.5e11, 4.5e12 }) {
		CHECK(scale.real(scale.drawn(d)) == doctest::Approx(d).epsilon(1e-12));
	}
	CHECK(scale.drawn(1e9) == 1e9);
	CHECK(scale.drawn(6e12) < 1e10); // The whole Solar System fits.
	// Io in front of Jupiter stays in front, because both use the factor of Jupiter.
	const double jupiter = 6e11, factor = scale.factor(jupiter);
	CHECK((jupiter - 4.217e8) * factor < (jupiter - 6.99e7) * factor);
}
