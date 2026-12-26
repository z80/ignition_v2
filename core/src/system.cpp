#include "ign/system.hpp"

#include <algorithm>

namespace ign {

namespace {

Motion operator+(const Motion &a, const Motion &b) { return { a.r + b.r, a.v + b.v }; }
Motion operator-(const Motion &a, const Motion &b) { return { a.r - b.r, a.v - b.v }; }

Vec3 pull(double mu, const Vec3 &towards) {
	const double d2 = towards.length_squared();
	return d2 > 0.0 ? towards * (mu / (d2 * std::sqrt(d2))) : Vec3();
}

} // namespace

int System::add(const Body &body) {
	error_.clear();
	if (body.id.empty()) {
		error_ = "a body needs a permanent name";
	} else if (find(body.id) >= 0) {
		error_ = "the name '" + body.id + "' is used twice";
	} else if (bodies_.empty() != (body.parent < 0)) {
		error_ = bodies_.empty() ? "the first body must be the central star" : "'" + body.id + "' needs a parent; only the first body has none";
	} else if (body.parent >= size()) {
		error_ = "'" + body.id + "' must be added after its parent";
	} else if (!(body.mu > 0.0) || !(body.radius > 0.0)) {
		error_ = "'" + body.id + "' needs a positive mass and radius";
	} else if (body.parent >= 0 && (!(body.orbit.eccentricity >= 0.0) || !body.orbit.is_closed() || !(body.orbit.semi_latus_rectum > 0.0))) {
		error_ = "'" + body.id + "' needs a closed orbit";
	}
	if (!error_.empty()) {
		return -1;
	}
	bodies_.push_back(body);
	bodies_.back().rotation_axis = body.rotation_axis.length_squared() > 0.0 ? body.rotation_axis.normalized() : Vec3(0, 1, 0);
	children_.emplace_back();
	total_mu_.push_back(body.mu);
	const int index = size() - 1;
	if (body.parent >= 0) {
		children_[body.parent].push_back(index);
	}
	for (int above = body.parent; above >= 0; above = bodies_[above].parent) {
		total_mu_[above] += body.mu;
	}
	return index;
}

int System::find(const std::string &id) const {
	for (int i = 0; i < size(); ++i) {
		if (bodies_[i].id == id) {
			return i;
		}
	}
	return -1;
}

double System::orbit_mu(int index) const {
	const int parent = body(index).parent;
	return parent < 0 ? 0.0 : bodies_[parent].mu + total_mu_[index];
}

Elements System::orbit(int index, double time) const {
	const Body &b = body(index);
	Elements now = b.orbit;
	if (b.parent < 0) {
		return now;
	}
	const double e = now.eccentricity;
	const double root = std::sqrt((1.0 - e) / (1.0 + e));
	const double start = 2.0 * std::atan(root * std::tan(0.5 * now.true_anomaly));
	const double period = now.period(orbit_mu(index));
	// Absolute time in, absolute angle out: errors cannot add up.
	const double mean = start - e * std::sin(start) + tau * (std::fmod(time, period) / period);
	const double anomaly = eccentric_from_mean(mean, e);
	now.true_anomaly = 2.0 * std::atan2(std::sin(0.5 * anomaly), root * std::cos(0.5 * anomaly));
	return now;
}

Motion System::around_parent(int index, double time) const {
	return bodies_[index].parent < 0 ? Motion() : orbit(index, time).to_motion(orbit_mu(index));
}

Motion System::offset(int index, double time) const {
	Motion sum;
	for (const int child : children_[index]) {
		const Motion m = around_parent(child, time);
		const double share = total_mu_[child] / total_mu_[index];
		sum = { sum.r - m.r * share, sum.v - m.v * share };
	}
	return sum;
}

Motion System::up_to(int index, int ancestor, double time) const {
	Motion total;
	for (int i = index; i != ancestor; i = bodies_[i].parent) {
		total = total + around_parent(i, time) + offset(i, time);
	}
	return total;
}

Motion System::relative(int index, int origin, double time) const {
	body(index);
	body(origin);
	// Closest common ancestor, so that nothing above it is added and subtracted again.
	std::vector<int> above;
	for (int i = index; i >= 0; i = bodies_[i].parent) {
		above.push_back(i);
	}
	int common = origin;
	while (std::find(above.begin(), above.end(), common) == above.end()) {
		common = bodies_[common].parent;
	}
	return up_to(index, common, time) - up_to(origin, common, time);
}

Quat System::orientation(int index, double time) const {
	const Body &b = body(index);
	const Vec3 north(0, 1, 0);
	const Vec3 turn_axis = north.cross(b.rotation_axis);
	const double tilt = std::atan2(turn_axis.length(), north.dot(b.rotation_axis));
	const Quat tilted = Quat::from_axis_angle(turn_axis.length_squared() > 1e-24 ? turn_axis : Vec3(1, 0, 0), tilt);
	const double angle = b.rotation_at_epoch + (b.rotation_period != 0.0 ? tau * (std::fmod(time, b.rotation_period) / b.rotation_period) : 0.0);
	return tilted * Quat::from_axis_angle(north, angle);
}

Vec3 System::spin(int index) const {
	const Body &b = body(index);
	return b.rotation_period != 0.0 ? b.rotation_axis * (tau / b.rotation_period) : Vec3();
}

double System::sphere_of_influence(int index) const {
	const Body &b = body(index);
	if (b.parent < 0) {
		return HUGE_VAL;
	}
	return b.orbit.semi_major_axis() * std::pow(total_mu_[index] / bodies_[b.parent].mu, 0.4);
}

int System::choose_reference(const Vec3 &position, int origin, double time, int current) const {
	int best = 0;
	for (bool deeper = true; deeper;) {
		deeper = false;
		for (const int child : children_[best]) {
			const double distance = (position - relative(child, origin, time).r).length();
			bool keep = false; // Is `current` this child, or below it?
			for (int i = current; i >= 0; i = bodies_[i].parent) {
				keep = keep || i == child;
			}
			if (distance < sphere_of_influence(child) * (keep ? 1.05 : 1.0)) {
				best = child;
				deeper = true;
				break;
			}
		}
	}
	return best;
}

System::Snapshot System::snapshot(double time) const {
	Snapshot out;
	out.time = time;
	const int n = size();
	std::vector<Vec3> orbit_r(n), orbit_v(n), orbit_a(n), offset_r(n), offset_v(n), offset_a(n);
	for (int i = 1; i < n; ++i) {
		const Motion m = around_parent(i, time);
		orbit_r[i] = m.r;
		orbit_v[i] = m.v;
		orbit_a[i] = pull(orbit_mu(i), -orbit_r[i]);
		const double share = total_mu_[i] / total_mu_[bodies_[i].parent];
		offset_r[bodies_[i].parent] -= orbit_r[i] * share;
		offset_v[bodies_[i].parent] -= orbit_v[i] * share;
		offset_a[bodies_[i].parent] -= orbit_a[i] * share;
	}
	out.position.resize(n);
	out.velocity.resize(n);
	out.acceleration.resize(n);
	for (int i = 0; i < n; ++i) {
		const int parent = bodies_[i].parent;
		out.position[i] = (parent < 0 ? Vec3() : out.position[parent] + orbit_r[i]) + offset_r[i];
		out.velocity[i] = (parent < 0 ? Vec3() : out.velocity[parent] + orbit_v[i]) + offset_v[i];
		out.acceleration[i] = (parent < 0 ? Vec3() : out.acceleration[parent] + orbit_a[i]) + offset_a[i];
	}
	return out;
}

Vec3 System::gravity(const Snapshot &s, int reference, const Vec3 &position, bool own_pull) const {
	Vec3 total = -s.acceleration[reference];
	for (int i = 0; i < size(); ++i) {
		if (i != reference) {
			total += pull(bodies_[i].mu, s.position[i] - s.position[reference] - position);
		} else if (own_pull) {
			total += pull(bodies_[i].mu, -position);
		}
	}
	return total;
}

} // namespace ign
