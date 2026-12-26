// Tree of reference frames. Changing parent changes an index; nothing else moves.
#pragma once

#include <vector>

#include "ign/state.hpp"

namespace ign {

class FrameTree {
public:
	static constexpr int none = -1;

	int add(int parent, const State &state);
	int parent(int frame) const { return frames_.at(frame).parent; }
	const State &state(int frame) const { return frames_.at(frame).state; }
	void set_state(int frame, const State &state) { frames_.at(frame).state = state; }
	int size() const { return static_cast<int>(frames_.size()); }

	// State of `frame` relative to `origin`, calculated through their closest common ancestor,
	// so that large distances above it never enter the calculation.
	State relative(int frame, int origin) const;

	// Gives the frame another parent without moving it in space.
	// Returns false, and changes nothing, if the new parent lies below the frame.
	bool set_parent(int frame, int new_parent);

private:
	struct Entry {
		int parent;
		State state;
	};
	int depth(int frame) const;
	int common_ancestor(int a, int b) const;
	State up_to(int frame, int ancestor) const;

	std::vector<Entry> frames_;
};

} // namespace ign
