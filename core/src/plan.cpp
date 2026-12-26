#include "ign/plan.hpp"

#include <algorithm>
#include <functional>

namespace ign {

namespace {

struct Axes {
	Vec3 forward, sideways, outward;
};

Axes axes_of(const Motion &m) {
	const Vec3 forward = m.v.normalized(), sideways = m.r.cross(m.v).normalized();
	return { forward, sideways, forward.cross(sideways) };
}

} // namespace

Vec3 burn_direction(const Flight &flight, const Vec3 &change) {
	const Axes a = axes_of(flight.motion);
	return a.forward * change.x + a.sideways * change.y + a.outward * change.z;
}

Vec3 to_burn(const Flight &flight, const Vec3 &fixed) {
	const Axes a = axes_of(flight.motion);
	return { fixed.dot(a.forward), fixed.dot(a.sideways), fixed.dot(a.outward) };
}

Flight apply(const System &system, const Flight &flight, const Burn &burn) {
	Flight f = burn.time > flight.time ? fly(system, flight, burn.time) : flight;
	f.motion.v += burn_direction(f, burn.change);
	return f;
}

Prediction predict(const System &system, const Flight &start, const std::vector<Burn> &burns, int most_legs) {
	Prediction out;
	Flight now = start;
	size_t next = 0;
	double angle = 0.0;
	out.legs.push_back({ now.reference, { { now.time, now.motion.r } }, -1, {}, {}, {} });
	for (int count = 0; count < 4000; ++count) {
		Leg &leg = out.legs.back();
		if (next < burns.size() && now.time >= burns[next].time - 1e-6) {
			out.at_burns.push_back(now);
			now.motion.v += burn_direction(now, burns[next].change);
			leg.burns.push_back(static_cast<int>(next));
			++next;
			angle = 0.0;
			continue;
		}
		const double mu = system.body(now.reference).mu, r = now.motion.r.length();
		// About 100 points per revolution.
		double dt = 0.07 * std::min(std::sqrt(r * r * r / mu), 2.0 * r / std::max(now.motion.v.length(), 1e-3));
		dt = std::max(dt, 0.05);
		if (next < burns.size()) {
			dt = std::min(dt, burns[next].time - now.time);
			// Many equal revolutions before the burn: one is enough to draw.
			const double period = Elements::from_motion(now.motion, mu).period(mu), left = burns[next].time - now.time;
			if (angle >= tau && std::isfinite(period) && left > 1.5 * period) {
				now = fly(system, now, now.time + std::floor(left / period - 0.5) * period);
				angle = 0.0;
				continue;
			}
		}
		int hit = -1;
		Flight then = fly(system, now, now.time + dt, {}, {}, &hit);
		if (hit >= 0 && hit != now.reference) {
			then = seen_from(system, then, hit);
		}
		// Closest and farthest points.
		const bool falls = now.motion.r.dot(now.motion.v) < 0.0;
		const Flight same = seen_from(system, then, now.reference);
		if (hit < 0 && falls != (same.motion.r.dot(same.motion.v) < 0.0)) {
			const Elements e = Elements::from_motion(now.motion, mu);
			const double wait = falls ? e.time_to_periapsis(mu) : e.time_to_apoapsis(mu);
			if (e.eccentricity > 1e-4 && std::isfinite(wait) && wait >= 0.0 && wait <= 1.5 * dt) {
				(falls ? leg.lowest : leg.highest).push_back(fly(system, now, now.time + wait));
			}
		}
		angle += std::acos(std::clamp(now.motion.r.normalized().dot(same.motion.r.normalized()), -1.0, 1.0));
		leg.points.push_back({ same.time, same.motion.r });
		if (hit >= 0) {
			leg.hit = hit;
			break;
		}
		if (then.reference != now.reference) {
			if (static_cast<int>(out.legs.size()) >= most_legs && next >= burns.size()) {
				break;
			}
			out.legs.push_back({ then.reference, { { then.time, then.motion.r } }, -1, {}, {}, {} });
			angle = 0.0;
		}
		now = then;
		if (next >= burns.size() && angle >= tau) {
			break;
		}
	}
	return out;
}

Plan plan_round(const System &system, const Flight &flight, bool at_highest) {
	const double mu = system.body(flight.reference).mu;
	const Elements e = Elements::from_motion(flight.motion, mu);
	const double wait = at_highest ? e.time_to_apoapsis(mu) : e.time_to_periapsis(mu);
	Plan out;
	if (!std::isfinite(wait) || wait < 0.0) {
		return out;
	}
	int hit = -1;
	const Flight there = fly(system, flight, flight.time + wait, {}, {}, &hit);
	if (hit >= 0 || there.reference != flight.reference) {
		return out;
	}
	const Vec3 up = there.motion.r.normalized(), level = (there.motion.v - up * there.motion.v.dot(up)).normalized();
	out.found = true;
	out.burn = { there.time, to_burn(there, level * std::sqrt(mu / there.motion.r.length()) - there.motion.v) };
	return out;
}

// Universal variables after Bate, Mueller and White; the unknown is found by halving, which always works.
bool lambert(const Vec3 &from, const Vec3 &to, double duration, double mu, const Vec3 &normal, Vec3 &v_from, Vec3 &v_to) {
	const double r1 = from.length(), r2 = to.length();
	const Vec3 cross = from.cross(to);
	double angle = std::acos(std::clamp(from.dot(to) / (r1 * r2), -1.0, 1.0));
	if (cross.dot(normal) < 0.0) {
		angle = tau - angle;
	}
	const double a = std::sin(angle) * std::sqrt(r1 * r2 / (1.0 - std::cos(angle)));
	if (std::abs(a) < 1e-6 * std::sqrt(r1 * r2)) {
		return false;
	}
	const auto stumpff = [](double z, double &c, double &s) {
		if (z > 1e-6) {
			const double q = std::sqrt(z);
			c = (1.0 - std::cos(q)) / z;
			s = (q - std::sin(q)) / (q * z);
		} else if (z < -1e-6) {
			const double q = std::sqrt(-z);
			c = (std::cosh(q) - 1.0) / -z;
			s = (std::sinh(q) - q) / (q * -z);
		} else {
			c = 0.5 - z / 24.0;
			s = 1.0 / 6.0 - z / 120.0;
		}
	};
	double low = -4.0 * pi * pi, high = 4.0 * pi * pi - 1e-6, y = 0.0;
	for (int i = 0; i < 60; ++i) {
		const double z = 0.5 * (low + high);
		double c, s;
		stumpff(z, c, s);
		y = r1 + r2 + a * (z * s - 1.0) / std::sqrt(c);
		if (y < 0.0) {
			low = z;
			continue;
		}
		const double x = std::sqrt(y / c);
		(((x * x * x * s + a * std::sqrt(y)) / std::sqrt(mu)) < duration ? low : high) = z;
	}
	if (y <= 0.0) {
		return false;
	}
	const double f = 1.0 - y / r1, g = a * std::sqrt(y / mu), g_dot = 1.0 - y / r2;
	v_from = (to - from * f) / g;
	v_to = (to * g_dot - from) / g;
	// Did it really find this time?
	return (kepler_advance({ from, v_from }, duration, mu).r - to).length() < 1e-3 * r2;
}

namespace {

// Flies without burns until `target` is the reference. `limit`: s.
bool reach(const System &system, Flight &f, int target, double limit) {
	const double end = f.time + limit;
	while (f.reference != target) {
		if (f.time >= end) {
			return false;
		}
		const double r = f.motion.r.length(), scale = std::sqrt(r * r * r / system.body(f.reference).mu);
		int hit = -1;
		const Flight next = fly(system, f, f.time + std::clamp(0.3 * scale, 20.0, 4000.0), {}, {}, &hit);
		if (hit >= 0) {
			return false;
		}
		f = next;
	}
	return true;
}

// How far a flight misses its aim, in m. Two numbers for a body that it passes from outside, one for
// the lowest point of an orbit. `side`: on which side of the moon it should pass, +1 or -1.
int miss(const System &system, const Flight &after, int target, double lowest, double side, double out[2]) {
	Flight f = after;
	const bool outside = f.reference != target;
	if (outside && !reach(system, f, target, 3e6)) {
		return 0;
	}
	const double mu = system.body(target).mu;
	// Far away, the other bodies still change the path. Its elements are only right close to the target.
	double near = 0.3 * system.sphere_of_influence(target);
	for (int i = 0; i < system.size(); ++i) {
		if (system.body(i).parent == target) {
			near = std::min(near, 0.3 * system.relative(i, target, f.time).r.length());
		}
	}
	for (int i = 0; i < 400 && f.motion.r.length() > near; ++i) {
		const double r = f.motion.r.length(), fall = std::max(f.motion.v.length(), std::sqrt(mu / r));
		int hit = -1;
		const Flight next = fly(system, f, f.time + 0.12 * r / fall, {}, {}, &hit);
		if (hit >= 0 || next.reference != target) {
			break;
		}
		if (f.motion.r.dot(f.motion.v) < 0.0 && next.motion.r.dot(next.motion.v) > 0.0) {
			break; // Does not come closer than this.
		}
		f = next;
	}
	const Elements e = Elements::from_motion(f.motion, mu);
	const double energy = 0.5 * f.motion.v.length_squared() - mu / f.motion.r.length();
	if (!outside || energy <= 0.0 || system.body(target).parent != after.reference) {
		out[0] = e.periapsis() - lowest;
		return 1;
	}
	// The path far away from the moon is a straight line. `b` is its distance from the centre.
	const double fast = std::sqrt(2.0 * energy);
	const Vec3 h = f.motion.r.cross(f.motion.v);
	const Vec3 to_low = (f.motion.v.cross(h) / mu - f.motion.r.normalized()).normalized();
	const Vec3 beside = h.normalized().cross(to_low);
	const double bend = 1.0 / e.eccentricity;
	const Vec3 arrives = to_low * bend + beside * std::sqrt(std::max(1.0 - bend * bend, 0.0));
	const Vec3 b = arrives.cross(h) / fast;
	const Vec3 north = system.relative(target, after.reference, f.time).r.cross(system.relative(target, after.reference, f.time).v).normalized();
	const Vec3 east = arrives.cross(north).normalized();
	const double wanted = std::sqrt(lowest * lowest + 2.0 * mu * lowest / (fast * fast));
	out[0] = b.dot(east) - side * wanted;
	out[1] = b.dot(arrives.cross(east));
	return 2;
}

// Improves a burn until nothing is missed, with the smallest possible changes.
bool refine(const System &system, const Flight &before, Vec3 &change, int target, double lowest, double side, double tolerance, double most_step) {
	const auto fly_with = [&](const Vec3 &c, double out[2]) {
		Flight f = before;
		f.motion.v += burn_direction(before, c);
		return miss(system, f, target, lowest, side, out);
	};
	for (int round = 0; round < 25; ++round) {
		double now[2] = {};
		const int size = fly_with(change, now);
		if (size == 0) {
			return false;
		}
		if (std::abs(now[0]) < tolerance && std::abs(now[1]) < tolerance) {
			return true;
		}
		// How each part of the change acts on the miss.
		Vec3 act[2];
		constexpr double little = 0.02;
		for (int k = 0; k < 3; ++k) {
			const Vec3 way(k == 0 ? little : 0.0, k == 1 ? little : 0.0, k == 2 ? little : 0.0);
			double more[2] = {}, less[2] = {};
			if (fly_with(change + way, more) != size || fly_with(change - way, less) != size) {
				return false;
			}
			for (int j = 0; j < size; ++j) {
				(k == 0 ? act[j].x : k == 1 ? act[j].y : act[j].z) = (more[j] - less[j]) / (2.0 * little);
			}
		}
		Vec3 step;
		if (size == 1) {
			step = act[0] * (-now[0] / std::max(act[0].length_squared(), 1e-12));
		} else {
			const double aa = act[0].length_squared(), ab = act[0].dot(act[1]), bb = act[1].length_squared();
			const double d = aa * bb - ab * ab;
			if (d < 1e-9 * aa * bb) {
				return false;
			}
			step = act[0] * (-(bb * now[0] - ab * now[1]) / d) + act[1] * (-(aa * now[1] - ab * now[0]) / d);
		}
		const double length = step.length();
		change += length > most_step ? step * (most_step / length) : step;
	}
	return false;
}

} // namespace

Plan plan_to_moon(const System &system, const Flight &flight, int moon, double lowest, double horizon) {
	Plan out;
	if (moon < 0 || system.body(moon).parent != flight.reference) {
		return out;
	}
	const double mu = system.body(flight.reference).mu;
	const Elements orbit = Elements::from_motion(flight.motion, mu);
	if (!orbit.is_closed()) {
		return out;
	}
	const double period = orbit.period(mu), first = flight.time + 90.0;
	const Vec3 normal = flight.motion.r.cross(flight.motion.v).normalized();
	const double r1 = orbit.semi_major_axis(), r2 = system.relative(moon, flight.reference, flight.time).r.length();
	const double usual = pi * std::sqrt(std::pow(0.5 * (r1 + r2), 3.0) / mu);
	// First without the pull of the moon: the best of all departures and durations.
	double best = HUGE_VAL, best_time = 0.0;
	Vec3 best_change;
	constexpr int phases = 40;
	const int turns = std::max(static_cast<int>(horizon / period), 1);
	const int stride = std::max(turns / 60, 1);
	for (int turn = 0; turn < turns; turn += stride) {
		for (int k = 0; k < phases; ++k) {
			const double time = first + (turn + static_cast<double>(k) / phases) * period;
			const Motion here = kepler_advance(flight.motion, time - flight.time, mu);
			for (const double factor : { 0.62, 0.78, 0.92, 1.0 }) {
				const Vec3 there = system.relative(moon, flight.reference, time + factor * usual).r;
				Vec3 v1, v2;
				if (!lambert(here.r, there, factor * usual, mu, normal, v1, v2)) {
					continue;
				}
				const Vec3 change = v1 - here.v;
				const double arrives = (v2 - system.relative(moon, flight.reference, time + factor * usual).v).length();
				// Waiting costs a little, and fast arrival has to be braked.
				const double cost = change.length() + 0.35 * arrives + (time - first) / 3600.0 * 1.0;
				if (cost < best) {
					best = cost;
					best_time = time;
					best_change = change;
				}
			}
		}
	}
	if (!std::isfinite(best)) {
		return out;
	}
	const Flight before = fly(system, flight, best_time);
	const Vec3 rough = to_burn(before, best_change);
	double least = HUGE_VAL;
	for (const double side : { 1.0, -1.0 }) {
		Vec3 change = rough;
		if (refine(system, before, change, moon, lowest, side, 200.0, 12.0) && change.length() < least) {
			least = change.length();
			out.found = true;
			out.burn = { best_time, change };
		}
	}
	return out;
}

Plan plan_correction(const System &system, const Flight &flight, int target, double lowest, double time) {
	Plan out;
	const Flight before = time > flight.time ? fly(system, flight, time) : flight;
	double least = HUGE_VAL;
	for (const double side : { 1.0, -1.0 }) {
		Vec3 change;
		if (refine(system, before, change, target, lowest, side, 200.0, 20.0) && change.length() < least) {
			least = change.length();
			out.found = true;
			out.burn = { before.time, change };
		}
	}
	return out;
}

Plan plan_home(const System &system, const Flight &flight, double lowest) {
	Plan out;
	const int moon = flight.reference, home = system.body(moon).parent;
	if (home < 0) {
		return out;
	}
	const double mu = system.body(moon).mu;
	const Elements orbit = Elements::from_motion(flight.motion, mu);
	if (!orbit.is_closed()) {
		return out;
	}
	const double period = orbit.period(mu), first = flight.time + 60.0;
	double best = HUGE_VAL;
	constexpr int phases = 40;
	for (int k = 0; k < phases; ++k) {
		const Flight before = fly(system, flight, first + period * k / phases);
		const double escape = std::sqrt(2.0 * mu / before.motion.r.length()) - before.motion.v.length();
		// The first and therefore smallest push that comes down far enough.
		for (double extra = 6.0; extra < 160.0 && escape + extra < best; extra += extra < 40.0 ? 4.0 : 8.0) {
			Flight f = before;
			f.motion.v += burn_direction(before, Vec3(escape + extra, 0, 0));
			if (reach(system, f, home, 4e5) && Elements::from_motion(f.motion, system.body(home).mu).periapsis() < lowest * 1.5) {
				Vec3 change(escape + extra, 0, 0);
				if (refine(system, before, change, home, lowest, 1.0, 300.0, 12.0) && change.length() < best) {
					best = change.length();
					out.found = true;
					out.burn = { before.time, change };
				}
				break;
			}
		}
	}
	return out;
}

} // namespace ign
