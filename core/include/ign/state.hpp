// Motion state of one frame relative to another (the old SE3 class).
#pragma once

#include "ign/math.hpp"

namespace ign {

// All vectors are given in the axes of the reference frame.
struct State {
	Vec3 r; // Position, m.
	Quat q; // Orientation.
	Vec3 v; // Velocity, m/s.
	Vec3 w; // Angular velocity, rad/s.

	// `*this` is B relative to A, `child` is C relative to B. Returns C relative to A.
	State compose(const State &child) const;
	// A relative to B, when `*this` is B relative to A.
	State inverse() const;
	// `*this` and `origin` share a reference frame. Returns `*this` relative to `origin`.
	State relative_to(const State &origin) const { return origin.inverse().compose(*this); }
	// Velocity of a point fixed to this frame, in reference axes.
	Vec3 velocity_at(const Vec3 &local_point) const { return v + w.cross(q * local_point); }
};

// Extra acceleration felt in a frame that turns with constant `w` around its origin
// (centrifugal and Coriolis). `w`, `r` and `v` are all in the axes of the turning frame.
inline Vec3 turning_frame_acceleration(const Vec3 &w, const Vec3 &r, const Vec3 &v) {
	return -w.cross(w.cross(r)) - 2.0 * w.cross(v);
}

} // namespace ign
