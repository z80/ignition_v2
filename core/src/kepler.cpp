#include "ign/kepler.hpp"

#include <algorithm>
#include <limits>

namespace ign {

namespace {

constexpr double infinity = std::numeric_limits<double>::infinity();

// Stumpff functions C(z) and S(z).
void stumpff(double z, double &c, double &s) {
	if (std::abs(z) < 0.1) {
		// Series: accurate where the closed formulas lose digits.
		c = 0.0;
		s = 0.0;
		double term_c = 0.5, term_s = 1.0 / 6.0;
		for (int k = 1; k < 12; ++k) {
			c += term_c;
			s += term_s;
			term_c *= -z / ((2.0 * k + 1.0) * (2.0 * k + 2.0));
			term_s *= -z / ((2.0 * k + 2.0) * (2.0 * k + 3.0));
		}
	} else if (z > 0.0) {
		const double x = std::sqrt(z);
		const double h = std::sin(0.5 * x);
		c = 2.0 * h * h / z;
		s = (x - std::sin(x)) / (x * z);
	} else {
		const double x = std::sqrt(-z);
		const double h = std::sinh(0.5 * x);
		c = 2.0 * h * h / -z;
		s = (std::sinh(x) - x) / (x * -z);
	}
}

double wrap(double angle) {
	angle = std::fmod(angle, tau);
	return angle < 0.0 ? angle + tau : angle;
}

Quat orbit_plane(const Elements &e) {
	const Vec3 north(0, 1, 0), reference(1, 0, 0);
	return Quat::from_axis_angle(north, e.ascending_node) * Quat::from_axis_angle(reference, e.inclination) *
			Quat::from_axis_angle(north, e.argument_of_periapsis);
}

} // namespace

Motion kepler_advance(const Motion &start, double dt, double mu) {
	const double r0 = start.r.length();
	if (dt == 0.0 || r0 == 0.0) {
		return start;
	}
	if (mu <= 0.0) {
		return { start.r + start.v * dt, start.v };
	}
	const double root_mu = std::sqrt(mu);
	const double alpha = 2.0 / r0 - start.v.length_squared() / mu; // 1 / semi-major axis
	const double sigma = start.r.dot(start.v) / root_mu;
	if (alpha > 0.0) {
		// Whole revolutions change nothing.
		dt = std::remainder(dt, tau / (root_mu * alpha * std::sqrt(alpha)));
	}

	// First guess of the universal anomaly.
	double chi;
	if (alpha * r0 > 1e-6) {
		chi = root_mu * dt * alpha;
	} else if (alpha * r0 < -1e-6) {
		const double a = 1.0 / alpha;
		const double side = dt < 0.0 ? -1.0 : 1.0;
		const double inner = (-2.0 * mu * alpha * dt) / (start.r.dot(start.v) + side * std::sqrt(-mu * a) * (1.0 - r0 * alpha));
		chi = inner > 0.0 ? side * std::sqrt(-a) * std::log(inner) : root_mu * dt / r0;
	} else {
		chi = root_mu * dt / r0;
	}

	// Laguerre's method: converges from almost any start, also for extreme orbits. The time always grows with
	// the anomaly, so there is one solution, between `low` and `high`: whatever leaves this interval is wrong.
	double low = dt > 0.0 ? 0.0 : -infinity, high = dt > 0.0 ? infinity : 0.0;
	if (!(chi > low && chi < high)) {
		chi = root_mu * dt / r0;
	}
	double c = 0.5, s = 1.0 / 6.0;
	const double target = root_mu * dt;
	for (int i = 0; i < 200; ++i) {
		const double z = alpha * chi * chi;
		stumpff(z, c, s);
		const double f = sigma * chi * chi * c + (1.0 - alpha * r0) * chi * chi * chi * s + r0 * chi - target;
		const double f1 = sigma * chi * (1.0 - z * s) + (1.0 - alpha * r0) * chi * chi * c + r0;
		const double f2 = sigma * (1.0 - z * c) + (1.0 - alpha * r0) * chi * (1.0 - z * s);
		const double root = std::sqrt(std::abs(16.0 * f1 * f1 - 20.0 * f * f2));
		const double denominator = f1 >= 0.0 ? f1 + root : f1 - root;
		const double step = 5.0 * f / denominator;
		if (std::abs(step) <= 1e-15 * std::abs(chi)) {
			chi -= step;
			break;
		}
		const bool too_far = std::isfinite(f) ? f > 0.0 : chi > 0.0;
		(too_far ? high : low) = chi;
		double next = chi - step;
		if (!(next > low && next < high)) {
			next = std::isinf(low) || std::isinf(high) ? 2.0 * chi : 0.5 * (low + high);
			if (next == low || next == high) {
				break;
			}
		}
		chi = next;
	}
	const double z = alpha * chi * chi;
	stumpff(z, c, s);
	const double f = 1.0 - chi * chi * c / r0;
	const double g = dt - chi * chi * chi * s / root_mu;
	const Vec3 r = start.r * f + start.v * g;
	const double length = r.length();
	const double f_dot = root_mu / (length * r0) * chi * (z * s - 1.0);
	const double g_dot = 1.0 - chi * chi * c / length;
	return { r, start.r * f_dot + start.v * g_dot };
}

double eccentric_from_mean(double mean_anomaly, double e) {
	const double m = std::remainder(mean_anomaly, tau);
	double low = -pi, high = pi;
	double anomaly = e < 0.8 ? m : (m < 0.0 ? -pi : pi);
	for (int i = 0; i < 60; ++i) {
		const double f = anomaly - e * std::sin(anomaly) - m;
		(f > 0.0 ? high : low) = anomaly;
		double next = anomaly - f / (1.0 - e * std::cos(anomaly));
		if (next <= low || next >= high) {
			next = 0.5 * (low + high);
		}
		const double step = next - anomaly;
		anomaly = next;
		if (std::abs(step) < 1e-15) {
			break;
		}
	}
	return anomaly;
}

Elements Elements::from_semi_major_axis(double a, double e, double i, double node, double periapsis, double mean_anomaly) {
	Elements out;
	out.semi_latus_rectum = a * (1.0 - e * e);
	out.eccentricity = e;
	out.inclination = i;
	out.ascending_node = node;
	out.argument_of_periapsis = periapsis;
	const double anomaly = eccentric_from_mean(mean_anomaly, e);
	out.true_anomaly = 2.0 * std::atan2(std::sqrt(1.0 + e) * std::sin(0.5 * anomaly), std::sqrt(1.0 - e) * std::cos(0.5 * anomaly));
	return out;
}

Elements Elements::from_motion(const Motion &motion, double mu) {
	Elements out;
	const Vec3 north(0, 1, 0);
	const Vec3 h = motion.r.cross(motion.v);
	const double distance = motion.r.length();
	const Vec3 e = motion.v.cross(h) / mu - motion.r / distance;
	out.semi_latus_rectum = h.length_squared() / mu;
	out.eccentricity = e.length();
	const Vec3 normal = h.length_squared() > 0.0 ? h.normalized() : motion.r.any_perpendicular();
	out.inclination = std::atan2(north.cross(normal).length(), normal.dot(north));

	// The node and the periapsis have no direction on flat or circular orbits; fixed
	// directions are used there, so that all angles stay well defined.
	Vec3 node = north.cross(normal);
	node = node.length() > 1e-11 ? node.normalized() : Vec3(1, 0, 0);
	const Vec3 periapsis = out.eccentricity > 1e-11 ? e / out.eccentricity : node;
	out.ascending_node = wrap(std::atan2(-node.z, node.x));
	out.argument_of_periapsis = wrap(std::atan2(normal.dot(node.cross(periapsis)), node.dot(periapsis)));
	out.true_anomaly = std::atan2(normal.dot(periapsis.cross(motion.r)), periapsis.dot(motion.r));
	return out;
}

Vec3 Elements::position_at(double anomaly) const {
	const double distance = semi_latus_rectum / (1.0 + eccentricity * std::cos(anomaly));
	return orbit_plane(*this) * Vec3(distance * std::cos(anomaly), 0.0, -distance * std::sin(anomaly));
}

Motion Elements::to_motion(double mu) const {
	const double k = std::sqrt(mu / semi_latus_rectum);
	const Vec3 v(-k * std::sin(true_anomaly), 0.0, -k * (eccentricity + std::cos(true_anomaly)));
	return { position_at(true_anomaly), orbit_plane(*this) * v };
}

double Elements::apoapsis() const {
	return is_closed() ? semi_latus_rectum / (1.0 - eccentricity) : infinity;
}

double Elements::semi_major_axis() const {
	return eccentricity == 1.0 ? infinity : semi_latus_rectum / (1.0 - eccentricity * eccentricity);
}

double Elements::period(double mu) const {
	if (!is_closed()) {
		return infinity;
	}
	const double a = semi_major_axis();
	return tau * std::sqrt(a / mu) * a;
}

double Elements::time_since_periapsis(double mu) const {
	// Valid for every conic, also very close to a parabola: the time is integrated from the
	// periapsis with the universal formula.
	const double q = periapsis();
	const double alpha = (1.0 - eccentricity) / q;
	const double t = std::tan(0.5 * true_anomaly);
	// atan(w) / w for ellipses, atanh(w) / w for hyperbolas; both are 1 for a parabola.
	const double w2 = (1.0 - eccentricity) / (1.0 + eccentricity) * t * t;
	const double w = std::sqrt(std::abs(w2));
	double ratio;
	if (w < 1e-3) {
		ratio = 1.0 - w2 / 3.0 + w2 * w2 / 5.0;
	} else if (w2 > 0.0) {
		ratio = std::atan(w) / w;
	} else {
		ratio = std::atanh(std::min(w, 1.0 - 1e-16)) / w;
	}
	const double chi = 2.0 * t * std::sqrt(q / (1.0 + eccentricity)) * ratio;
	double c, s;
	stumpff(alpha * chi * chi, c, s);
	return (eccentricity * chi * chi * chi * s + q * chi) / std::sqrt(mu);
}

double Elements::time_to_periapsis(double mu) const {
	const double since = time_since_periapsis(mu);
	return is_closed() && since > 0.0 ? period(mu) - since : -since;
}

double Elements::time_to_apoapsis(double mu) const {
	return is_closed() ? 0.5 * period(mu) - time_since_periapsis(mu) : infinity;
}

std::vector<OrbitPoint> orbit_points(const Elements &elements, int count, const Vec3 &eye, double tolerance) {
	std::vector<OrbitPoint> points;
	if (!elements.is_closed() || count < 3) {
		return points;
	}
	points.reserve(count + 64);
	const double e = elements.eccentricity;
	const double root = std::sqrt(1.0 - e * e);
	const double a = elements.semi_major_axis();
	const double start = 2.0 * std::atan2(std::sqrt(1.0 - e) * std::sin(0.5 * elements.true_anomaly), std::sqrt(1.0 + e) * std::cos(0.5 * elements.true_anomaly));
	const Quat plane = orbit_plane(elements);
	const auto at = [&](double part) {
		const double anomaly = start + tau * part;
		return OrbitPoint{ plane * Vec3(a * (std::cos(anomaly) - e), 0.0, -a * root * std::sin(anomaly)), part };
	};
	// Adds everything after `from`, up to and including `to`.
	const auto refine = [&](const auto &self, const OrbitPoint &from, const OrbitPoint &to, int depth) -> void {
		const OrbitPoint middle = at(0.5 * (from.part + to.part));
		const double off = (middle.r - (from.r + to.r) * 0.5).length();
		if (depth > 0 && off > tolerance * (middle.r - eye).length()) {
			self(self, from, middle, depth - 1);
			self(self, middle, to, depth - 1);
		} else {
			points.push_back(to);
		}
	};
	const OrbitPoint body{ elements.position_at(elements.true_anomaly), 0.0 };
	points.push_back(body);
	for (int i = 0; i < count; ++i) {
		refine(refine, points.back(), i + 1 < count ? at(static_cast<double>(i + 1) / count) : OrbitPoint{ body.r, 1.0 }, 12);
	}
	return points;
}

} // namespace ign
