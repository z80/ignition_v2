#include "ign/rigid.hpp"

namespace ign {

namespace {

// Steiner's theorem.
Mat3 shifted(const Mat3 &inertia, double mass, const Vec3 &d) {
	return inertia + (Mat3::diagonal(Vec3(1, 1, 1) * d.length_squared()) - Mat3::outer(d, d)) * mass;
}

Vec3 divide(const Vec3 &a, const Vec3 &b) { return { a.x / b.x, a.y / b.y, a.z / b.z }; }

} // namespace

MassProperties combine(const std::vector<MassPart> &parts) {
	MassProperties out;
	for (const MassPart &p : parts) {
		out.mass += p.mass;
		out.center += p.position * p.mass;
	}
	if (out.mass > 0.0) {
		out.center = out.center / out.mass;
	}
	for (const MassPart &p : parts) {
		out.inertia = out.inertia + shifted(p.inertia, p.mass, p.position - out.center);
	}
	return out;
}

Mat3 cylinder_inertia(double mass, double radius, double height) {
	const double across = mass * (3.0 * radius * radius + height * height) / 12.0;
	return Mat3::diagonal({ across, 0.5 * mass * radius * radius, across });
}

Mat3 box_inertia(double mass, const Vec3 &s) {
	return Mat3::diagonal(Vec3(s.y * s.y + s.z * s.z, s.x * s.x + s.z * s.z, s.x * s.x + s.y * s.y) * (mass / 12.0));
}

RigidState join(const std::vector<RigidState> &bodies) {
	RigidState out;
	for (const RigidState &b : bodies) {
		out.mass += b.mass;
		out.r += b.r * b.mass;
		out.v += b.v * b.mass;
	}
	out.r = out.r / out.mass;
	out.v = out.v / out.mass;
	Vec3 momentum;
	for (const RigidState &b : bodies) {
		const Vec3 arm = b.r - out.r;
		out.inertia = out.inertia + shifted(b.inertia, b.mass, arm);
		momentum += b.spin_momentum() + arm.cross(b.v - out.v) * b.mass;
	}
	out.w = out.inertia.inverse() * momentum;
	return out;
}

void separate(const RigidState &whole, std::vector<RigidState> &parts) {
	for (RigidState &p : parts) {
		p.v = whole.v + whole.w.cross(p.r - whole.r);
		p.w = whole.w;
	}
}

void push_apart(RigidState &first, RigidState &second, const Vec3 &impulse, const Vec3 &at) {
	first.v -= impulse / first.mass;
	first.w -= first.inertia.inverse() * (at - first.r).cross(impulse);
	second.v += impulse / second.mass;
	second.w += second.inertia.inverse() * (at - second.r).cross(impulse);
}

Vec3 Tumble::spin(const Vec3 &principal) const {
	return q * divide(q.conjugate() * momentum, principal);
}

Vec3 Tumble::spin_for_step(const Vec3 &principal, double dt) const {
	// Spin in the middle of the step: turn half a step, look again, repeat.
	Vec3 w = spin(principal);
	for (int i = 0; i < 4; ++i) {
		w = Tumble{ Quat::from_rotation_vector(w * (0.5 * dt)) * q, momentum }.spin(principal);
	}
	return w;
}

void Tumble::advance(const Vec3 &principal, const Vec3 &torque, double dt) {
	momentum += torque * (0.5 * dt);
	q = (Quat::from_rotation_vector(spin_for_step(principal, dt) * dt) * q).normalized();
	momentum += torque * (0.5 * dt);
}

} // namespace ign
