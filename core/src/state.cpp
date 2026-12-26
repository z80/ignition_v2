#include "ign/state.hpp"

namespace ign {

State State::compose(const State &child) const {
	const Vec3 arm = q * child.r;
	return { r + arm, (q * child.q).normalized(), v + q * child.v + w.cross(arm), w + q * child.w };
}

State State::inverse() const {
	const Quat back = q.conjugate();
	return { -(back * r), back, -(back * (v - w.cross(r))), -(back * w) };
}

} // namespace ign
