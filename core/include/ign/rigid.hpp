// Mass, balance and spin of vessels; joining and separating them.
#pragma once

#include <vector>

#include "ign/math.hpp"

namespace ign {

struct MassPart {
	double mass = 0.0; // kg
	Vec3 position; // Centre of mass of the part, in the axes of the vessel.
	Mat3 inertia = Mat3::zero(); // Around its own centre of mass, in the axes of the vessel.
};

struct MassProperties {
	double mass = 0.0;
	Vec3 center;
	Mat3 inertia = Mat3::zero(); // Around `center`.
};

MassProperties combine(const std::vector<MassPart> &parts);
Mat3 cylinder_inertia(double mass, double radius, double height); // Axis along Y.
Mat3 box_inertia(double mass, const Vec3 &size);

// A moving rigid body. `r` and `v` belong to the centre of mass; all axes are world axes.
struct RigidState {
	double mass = 0.0;
	Vec3 r, v, w;
	Mat3 inertia = Mat3::zero();

	Vec3 spin_momentum() const { return inertia * w; }
	double energy() const { return 0.5 * mass * v.length_squared() + 0.5 * w.dot(inertia * w); }
};

// Docking, boarding: several bodies become one. Momentum and spin are kept exactly.
RigidState join(const std::vector<RigidState> &bodies);

// Decoupling, undocking, breaking, leaving a vessel. Each part has its mass, centre and inertia
// filled in, in world axes; the function sets its velocity and spin.
void separate(const RigidState &whole, std::vector<RigidState> &parts);
// The same with a push between two parts, in newton seconds, acting on the second one.
void push_apart(RigidState &first, RigidState &second, const Vec3 &impulse, const Vec3 &at);

// Orientation and angular momentum of a tumbling body. The momentum is the quantity that is kept,
// because the spin of an uneven body changes all the time without any force.
struct Tumble {
	Quat q; // Principal axes of inertia to world.
	Vec3 momentum; // World axes.

	Vec3 spin(const Vec3 &principal_inertia) const;
	// Spin that turns the body correctly during the next `dt` seconds. This is what Jolt receives.
	Vec3 spin_for_step(const Vec3 &principal_inertia, double dt) const;
	void advance(const Vec3 &principal_inertia, const Vec3 &torque, double dt);
};

} // namespace ign
