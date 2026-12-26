// Simulation time. Keeps the rounding error of every addition, so that the time after months of
// play does not depend on the number of steps per second.
#pragma once

namespace ign {

class Clock {
public:
	explicit Clock(double time = 0.0) : time_(time) {}

	double time() const { return time_; }
	void set(double time) {
		time_ = time;
		lost_ = 0.0;
	}
	void advance(double seconds) {
		const double wanted = seconds - lost_;
		const double sum = time_ + wanted;
		lost_ = (sum - time_) - wanted;
		time_ = sum;
	}

private:
	double time_;
	double lost_ = 0.0;
};

} // namespace ign
