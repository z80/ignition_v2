#pragma once

#include <random>

#include "doctest.h"
#include "ign/rigid.hpp"
#include "ign/state.hpp"
#include "ign/system.hpp"

namespace ign {

struct Random {
	std::mt19937_64 engine{ 1234 };
	double value(double low = -1.0, double high = 1.0) { return std::uniform_real_distribution<double>(low, high)(engine); }
	Vec3 vector(double size = 1.0) { return Vec3(value(), value(), value()) * size; }
	Quat rotation() { return Quat(value(), value(), value(), value()).normalized(); }
	State state() { return { vector(10), rotation(), vector(5), vector(2) }; }
};

inline double distance(const Vec3 &a, const Vec3 &b) { return (a - b).length(); }

constexpr double degree = pi / 180.0;
constexpr double day = 86400.0;
constexpr double au = 1.495978707e11;

// Real sizes. Earth and Moon carry slightly tilted orbits so that nothing is accidentally flat.
inline System real_system() {
	System s;
	Body sun{ "sun", -1, 1.32712440018e20, 6.957e8 };
	s.add(sun);
	Body earth{ "earth", 0, 3.986004418e14, 6.371e6, Elements::from_semi_major_axis(au, 0.0167, 0.0, 0.0, 1.8, 6.24) };
	earth.rotation_period = 86164.1;
	earth.rotation_axis = Vec3(std::sin(23.44 * degree), std::cos(23.44 * degree), 0);
	s.add(earth);
	s.add({ "moon", 1, 4.9048695e12, 1.7374e6, Elements::from_semi_major_axis(3.844e8, 0.0549, 5.145 * degree, 2.18, 5.55, 2.36) });
	s.add({ "mars", 0, 4.282837e13, 3.3895e6, Elements::from_semi_major_axis(1.52368 * au, 0.0934, 1.85 * degree, 0.865, 5.0, 0.34) });
	s.add({ "jupiter", 0, 1.26686534e17, 6.9911e7, Elements::from_semi_major_axis(5.2044 * au, 0.0489, 1.3 * degree, 1.75, 4.78, 0.35) });
	return s;
}

// The home system of the game: the real one divided by 31.855, with the same gravity on the ground.
inline System home_system() {
	constexpr double k = 6371.0 / 200.0;
	System s;
	const double radius_sun = 6.957e8 / k, radius_moon = 1.7374e6 / k;
	s.add({ "sun", -1, 274.0 * radius_sun * radius_sun, radius_sun });
	s.add({ "home", 0, 9.81 * 200e3 * 200e3, 200e3, Elements::from_semi_major_axis(au / k, 0.0167, 0, 0, 1.8, 0) });
	s.add({ "moon", 1, 1.62 * radius_moon * radius_moon, radius_moon, Elements::from_semi_major_axis(3.844e8 / k, 0.045, 5 * degree, 2.18, 5.55, 2.36) });
	return s;
}

} // namespace ign
