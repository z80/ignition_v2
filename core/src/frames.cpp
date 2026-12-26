#include "ign/frames.hpp"

#include <stdexcept>

namespace ign {

int FrameTree::add(int parent, const State &state) {
	if (parent != none) {
		static_cast<void>(frames_.at(parent)); // Throws if it does not exist.
	}
	frames_.push_back({ parent, state });
	return size() - 1;
}

int FrameTree::depth(int frame) const {
	int d = 0;
	for (; frame != none; frame = parent(frame)) {
		++d;
	}
	return d;
}

int FrameTree::common_ancestor(int a, int b) const {
	int depth_a = depth(a), depth_b = depth(b);
	for (; depth_a > depth_b; --depth_a) {
		a = parent(a);
	}
	for (; depth_b > depth_a; --depth_b) {
		b = parent(b);
	}
	while (a != b) {
		a = parent(a);
		b = parent(b);
	}
	return a;
}

State FrameTree::up_to(int frame, int ancestor) const {
	State total;
	for (; frame != ancestor; frame = parent(frame)) {
		total = state(frame).compose(total);
	}
	return total;
}

State FrameTree::relative(int frame, int origin) const {
	const int common = common_ancestor(frame, origin);
	return up_to(frame, common).relative_to(up_to(origin, common));
}

bool FrameTree::set_parent(int frame, int new_parent) {
	for (int above = new_parent; above != none; above = parent(above)) {
		if (above == frame) {
			return false;
		}
	}
	frames_.at(frame) = { new_parent, new_parent == none ? up_to(frame, none) : relative(frame, new_parent) };
	return true;
}

} // namespace ign
