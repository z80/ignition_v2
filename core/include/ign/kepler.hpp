// Two-body motion: ellipse, parabola, hyperbola and straight fall with one formula.
#pragma once

#include <vector>

#include "ign/math.hpp"

namespace ign {

struct Motion {
	Vec3 r; // m
	Vec3 v; // m/s
};

// Moves a body along its conic for `dt` seconds (may be negative). `mu` is G*M in m^3/s^2.
Motion kepler_advance(const Motion &start, double dt, double mu);

// Classical orbital elements. The reference plane is XZ and "north" is +Y, as in Godot.
struct Elements {
	double semi_latus_rectum = 0.0; // m. Defined for every conic, unlike the semi-major axis.
	double eccentricity = 0.0;
	double inclination = 0.0; // All angles in radians.
	double ascending_node = 0.0;
	double argument_of_periapsis = 0.0;
	double true_anomaly = 0.0;

	static Elements from_semi_major_axis(double a, double e, double i, double node, double periapsis, double mean_anomaly);
	static Elements from_motion(const Motion &motion, double mu);

	Motion to_motion(double mu) const;
	// Position at another true anomaly on the same orbit.
	Vec3 position_at(double anomaly) const;

	bool is_closed() const { return eccentricity < 1.0; }
	double periapsis() const { return semi_latus_rectum / (1.0 + eccentricity); }
	// Infinite for open orbits.
	double apoapsis() const;
	double semi_major_axis() const; // Negative for hyperbolas, infinite for parabolas.
	double period(double mu) const; // Infinite for open orbits.
	// Seconds since the closest periapsis; negative before it.
	double time_since_periapsis(double mu) const;
	double time_to_periapsis(double mu) const; // Negative for open orbits that have passed it.
	double time_to_apoapsis(double mu) const; // Infinite for open orbits.
};

// Eccentric anomaly from mean anomaly, for ellipses.
double eccentric_from_mean(double mean_anomaly, double eccentricity);

struct OrbitPoint {
	Vec3 r;
	double part = 0.0; // 0 at the body, 1 after one revolution.
};

// Points for drawing a closed orbit. The first point is the current position, so the line always
// passes exactly through the body. Points lie closer together where the orbit bends more.
// The last point repeats the first one.
//
// Between the `count` regular points, more are added where a viewer near `eye` would otherwise see
// corners: nowhere does the line differ from the true orbit by more than `tolerance` radians.
std::vector<OrbitPoint> orbit_points(const Elements &elements, int count, const Vec3 &eye = Vec3(), double tolerance = 5e-4);

} // namespace ign
