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

namespace {

constexpr double sudden = 1.0; // Shorter burns are treated as if they took no time, s.

double begin_of(const Burn &burn) {
	return burn.time - (burn.lasts > sudden ? 0.5 * burn.lasts : 0.0);
}

// With engines on, until `end`.
Flight push_on(const System &system, const Flight &flight, double end, const Vec3 &a, int *hit = nullptr) {
	PropagatorOptions short_steps;
	short_steps.step = 0.08; // The engines are stronger than anything else that disturbs the orbit.
	return fly(system, flight, end, [&](const Flight &) { return a; }, short_steps, hit);
}

} // namespace

Flight apply(const System &system, const Flight &flight, const Burn &burn) {
	Flight f = burn.time > flight.time ? fly(system, flight, burn.time) : flight;
	const Vec3 push = burn_direction(f, burn.change);
	if (burn.lasts <= sudden) {
		f.motion.v += push;
		return f;
	}
	const double begin = std::max(begin_of(burn), flight.time);
	const Vec3 a = push / burn.lasts;
	return push_on(system, fly(system, flight, begin), begin + burn.lasts, a);
}

Prediction predict(const System &system, const Flight &start, const std::vector<Burn> &burns, int most_legs) {
	Prediction out;
	Flight now = start;
	size_t next = 0;
	double angle = 0.0;
	out.legs.push_back({ now.reference, { { now.time, now.motion.r } }, -1, {}, {}, {} });
	for (int count = 0; count < 4000; ++count) {
		Leg &leg = out.legs.back();
		if (next < burns.size() && now.time >= begin_of(burns[next]) - 1e-6) {
			const Burn &burn = burns[next];
			const Flight there = burn.time > now.time ? fly(system, now, burn.time) : now;
			const Vec3 push = burn_direction(there, burn.change);
			out.at_burns.push_back(there);
			leg.burns.push_back(static_cast<int>(next));
			++next;
			angle = 0.0;
			if (burn.lasts <= sudden) {
				now.motion.v += push;
				continue;
			}
			const Vec3 a = push / burn.lasts;
			const int pieces = std::clamp(static_cast<int>(burn.lasts / 8.0), 4, 60);
			const double begin = now.time;
			int hit = -1;
			const Flight before = now;
			for (int i = 1; i <= pieces && hit < 0; ++i) {
				// The last one in the same steps as in apply(): to another planet every millimetre counts.
				Flight then = i < pieces ? push_on(system, now, begin + burn.lasts * i / pieces, a, &hit) : push_on(system, before, begin + burn.lasts, a, &hit);
				if (hit >= 0) {
					then = seen_from(system, then, hit);
				}
				const Flight same = seen_from(system, then, out.legs.back().reference);
				out.legs.back().points.push_back({ same.time, same.motion.r });
				if (hit < 0 && then.reference != now.reference) {
					out.legs.push_back({ then.reference, { { then.time, then.motion.r } }, -1, {}, {}, {} });
				}
				now = then;
			}
			if (hit >= 0) {
				out.legs.back().hit = hit;
				break;
			}
			continue;
		}
		const double mu = system.body(now.reference).mu, r = now.motion.r.length();
		// About 100 points per revolution.
		double dt = 0.07 * std::min(std::sqrt(r * r * r / mu), 2.0 * r / std::max(now.motion.v.length(), 1e-3));
		for (int i = 0; i < system.size(); ++i) {
			if (i != now.reference && system.body(i).parent == now.reference &&
					(system.body(now.reference).parent < 0 || system.sphere_of_influence(i) < 4.0 * system.body(i).radius)) {
				// Resolve short encounters as well as the long steps between planets.
				const Motion there = system.relative(i, now.reference, now.time);
				dt = std::min(dt, 0.2 * (there.r - now.motion.r).length() / std::max((there.v - now.motion.v).length(), 1e-3));
			}
		}
		dt = std::max(dt, 0.05);
		if (next < burns.size()) {
			dt = std::min(dt, begin_of(burns[next]) - now.time);
			// Many equal revolutions before the burn: one is enough to draw.
			const double period = Elements::from_motion(now.motion, mu).period(mu), left = begin_of(burns[next]) - now.time;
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
				// A parent apsis can fall just inside a satellite encounter. Never
				// subtract the planet's radius from a moon-relative position.
				const Flight apsis = fly(system, now, now.time + wait);
				if (apsis.reference == leg.reference) {
					(falls ? leg.lowest : leg.highest).push_back(apsis);
				}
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
bool lambert(const Vec3 &from, const Vec3 &to, double duration, double mu, const Vec3 &normal, Vec3 &v_from, Vec3 &v_to, int turns, bool higher) {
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
	bool falls = false; // The time gets shorter with a growing z.
	if (turns > 0) {
		// The time has a minimum between two whole revolutions.
		low = 4.0 * pi * pi * turns * turns * (1.0 + 1e-9);
		high = 4.0 * pi * pi * (turns + 1) * (turns + 1) * (1.0 - 1e-9);
		const auto lasts = [&](double z) {
			double c, s;
			stumpff(z, c, s);
			const double h = r1 + r2 + a * (z * s - 1.0) / std::sqrt(c);
			if (h < 0.0) {
				return 1e30;
			}
			const double x = std::sqrt(h / c);
			return (x * x * x * s + a * std::sqrt(h)) / std::sqrt(mu);
		};
		double left = low, right = high;
		for (int i = 0; i < 40; ++i) {
			const double p = left + 0.382 * (right - left), q = left + 0.618 * (right - left);
			(lasts(p) < lasts(q) ? right : left) = lasts(p) < lasts(q) ? q : p;
		}
		const double middle = 0.5 * (left + right);
		if (lasts(middle) > duration) {
			return false;
		}
		falls = higher;
		(higher ? high : low) = middle;
	}
	for (int i = 0; i < (turns > 0 ? 44 : 60); ++i) {
		const double z = 0.5 * (low + high);
		double c, s;
		stumpff(z, c, s);
		y = r1 + r2 + a * (z * s - 1.0) / std::sqrt(c);
		if (y < 0.0) {
			(falls ? high : low) = z;
			continue;
		}
		const double x = std::sqrt(y / c);
		((((x * x * x * s + a * std::sqrt(y)) / std::sqrt(mu)) < duration) != falls ? low : high) = z;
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
		double step = std::clamp(0.3 * scale, 20.0, system.body(f.reference).parent < 0 ? 200000.0 : 4000.0);
		if (system.body(f.reference).parent < 0) {
			// Not from outside into the ground in one step.
			const Motion there = system.relative(target, f.reference, f.time);
			step = std::min(step, std::max(0.3 * (there.r - f.motion.r).length() / std::max((there.v - f.motion.v).length(), 1.0), 20.0));
		} else if (system.body(target).parent == f.reference && system.sphere_of_influence(target) < 4.0 * system.body(target).radius) {
			// A Mars-scale step can cross the entire encounter. Sample the approach
			// before even a centre-aimed Lambert seed meets the irregular surface.
			const Motion there = system.relative(target, f.reference, f.time);
			const double closing = std::max((there.v - f.motion.v).length(), 1.0);
			step = std::min(step, std::max(0.15 * (there.r - f.motion.r).length() / closing, 0.25));
		}
		int hit = -1;
		const Flight next = fly(system, f, f.time + step, {}, {}, &hit);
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
	if (outside && !reach(system, f, target, system.body(target).parent == 0 ? 2e7 : 3e6)) {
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
	if (!outside || energy <= 0.0 || system.body(after.reference).parent == target) {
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
	const Motion orbit = system.relative(target, system.body(target).parent, f.time);
	const Vec3 north = orbit.r.cross(orbit.v).normalized();
	const Vec3 east = arrives.cross(north).normalized();
	const double wanted = std::sqrt(lowest * lowest + 2.0 * mu * lowest / (fast * fast));
	out[0] = b.dot(east) - side * wanted;
	out[1] = b.dot(arrives.cross(east));
	return 2;
}

// Around another planet it is better to go along with its rotation (`side` +1): starts from its ground, and
// landings through its air, are cheaper then. m/s that this may cost.
double against_rotation(double side, double arrives) {
	return side < 0.0 && arrives > 0.0 ? 8.0 : 0.0;
}

// First roughly: improves a burn until the path comes close to a planet that is still far away.
bool come_close(const System &system, const Flight &before, double time, Vec3 &change, int target, double arrives, const Pace &pace) {
	const double enough = 0.5 * system.sphere_of_influence(target);
	const auto fly_with = [&](const Vec3 &c, Vec3 &out) {
		Flight f = apply(system, before, { time, c, pace ? pace(c.length()) : 0.0 });
		const bool is_there = reach(system, f, target, arrives - f.time);
		// The last part as if the planet did not pull: a smooth measure of how far beside it the path leads.
		const Flight seen = seen_from(system, f, target);
		out = seen.motion.r + seen.motion.v * (arrives - f.time);
		return is_there || f.time >= arrives;
	};
	for (int round = 0; round < 25; ++round) {
		Vec3 now;
		if (!fly_with(change, now)) {
			return false;
		}
		if (now.length() < enough) {
			return true;
		}
		Vec3 act[3];
		constexpr double little = 0.05;
		for (int k = 0; k < 3; ++k) {
			const Vec3 way(k == 0 ? little : 0.0, k == 1 ? little : 0.0, k == 2 ? little : 0.0);
			Vec3 more;
			if (!fly_with(change + way, more)) {
				return false;
			}
			act[k] = (more - now) / little;
		}
		// Cramer's rule: which change moves the end by -now?
		const double d = act[0].dot(act[1].cross(act[2]));
		if (std::abs(d) < 1e-9 * act[0].length() * act[1].length() * act[2].length()) {
			return false;
		}
		const Vec3 to = now * -1.0;
		const Vec3 step(to.dot(act[1].cross(act[2])) / d, act[0].dot(to.cross(act[2])) / d, act[0].dot(act[1].cross(to)) / d);
		const double length = step.length();
		change += length > 60.0 ? step * (60.0 / length) : step;
	}
	return false;
}

// Improves a burn until nothing is missed, with the smallest possible changes. `before`: any moment
// before the burn begins. `arrives`: when it should be at another planet, or 0.
bool refine(const System &system, const Flight &before, double time, Vec3 &change, int target, double lowest, double side, double tolerance, double most_step, const Pace &pace = {}, double arrives = 0.0) {
	if (arrives > 0.0 && before.reference != target && !come_close(system, before, time, change, target, arrives, pace)) {
		return false;
	}
	const auto fly_with = [&](const Vec3 &c, double out[2]) {
		return miss(system, apply(system, before, { time, c, pace ? pace(c.length()) : 0.0 }), target, lowest, side, out);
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

// From a sudden burn to one that takes as long as the engines need, little by little: weak engines turn
// far around the planet while they push.
bool stretch(const System &system, const Flight &flight, Burn &burn, int target, double lowest, double side, double tolerance, double most_step, const Pace &pace, double arrives = 0.0) {
	if (!pace) {
		return true;
	}
	const double lasts = pace(burn.change.length());
	if (lasts <= sudden) {
		return true;
	}
	const Flight before = fly(system, flight, std::max(burn.time - 0.7 * lasts, flight.time));
	const int steps = arrives > 0.0 ? std::clamp(static_cast<int>(lasts / 40.0), 1, 12) : std::clamp(static_cast<int>(lasts / 12.0), 1, 40);
	for (int i = 1; i <= steps; ++i) {
		const auto part = [&](double speed) { return pace(speed) * i / steps; };
		if (!refine(system, before, burn.time, burn.change, target, lowest, side, tolerance, most_step, part, arrives)) {
			return false;
		}
	}
	burn.lasts = pace(burn.change.length());
	return true;
}

} // namespace

namespace {

// The pace after some speed has already been gained.
Pace later(const Pace &pace, double gained) {
	if (!pace) {
		return {};
	}
	return [pace, gained](double speed) { return pace(gained + speed) - pace(gained); };
}

struct Way {
	double cost = HUGE_VAL;
	double time = 0.0;
	Vec3 change;
};

// Two bodies only: the cheapest way from here to the moon.
void look_for_way(const System &system, const Motion &here, double time, int reference, int moon, double usual, double waited, const Vec3 &normal, double moment, Way &best) {
	const double mu = system.body(reference).mu;
	for (const double factor : { 0.62, 0.78, 0.92, 1.0 }) {
		const Motion there = system.relative(moon, reference, time + factor * usual);
		Vec3 v1, v2;
		if (!lambert(here.r, there.r, factor * usual, mu, normal, v1, v2)) {
			continue;
		}
		const Vec3 change = v1 - here.v;
		// Waiting costs a little, and fast arrival has to be braked.
		const double cost = change.length() + 0.35 * (v2 - there.v).length() + waited / 3600.0;
		if (cost < best.cost) {
			best = { cost, moment, change };
		}
	}
}

} // namespace

Plan plan_to_moon(const System &system, const Flight &flight, int moon, double lowest, double horizon, const Pace &pace) {
	Plan out;
	if (moon < 0 || system.body(moon).parent != flight.reference) {
		return out;
	}
	const double mu = system.body(flight.reference).mu;
	const Elements orbit = Elements::from_motion(flight.motion, mu);
	if (!orbit.is_closed()) {
		return out;
	}
	const double period = orbit.period(mu);
	const Vec3 normal = flight.motion.r.cross(flight.motion.v).normalized();
	const double r1 = orbit.semi_major_axis(), r2 = system.relative(moon, flight.reference, flight.time).r.length();
	const double usual = pi * std::sqrt(std::pow(0.5 * (r1 + r2), 3.0) / mu);
	// A push should not turn farther around the planet than about 45 degrees. What needs longer is done in
	// several revolutions, always at the same place.
	const double rough_speed = std::max(std::sqrt(mu * (2.0 / r1 - 2.0 / (r1 + r2))) - std::sqrt(mu / r1), 0.0);
	const int pushes = pace ? std::clamp(static_cast<int>(std::ceil(pace(rough_speed) / (0.125 * period))), 1, 9) : 1;
	const double kick = rough_speed / pushes;
	const double first = flight.time + 90.0 + (pace ? 0.6 * pace(kick) : 0.0);
	// First without the pull of the moon: the best of all departures and durations.
	Way best;
	constexpr int phases = 40;
	const int turns = std::max(static_cast<int>(horizon / period), 1);
	const int stride = std::max(turns / 60, 1);
	for (int turn = 0; turn < turns; turn += stride) {
		for (int k = 0; k < phases; ++k) {
			const double begin = first + (turn + static_cast<double>(k) / phases) * period;
			Motion here = kepler_advance(flight.motion, begin - flight.time, mu);
			const Vec3 forward = here.v.normalized();
			double time = begin;
			for (int i = 1; i < pushes; ++i) {
				here.v += forward * kick;
				time += Elements::from_motion(here, mu).period(mu);
			}
			if (std::isfinite(time)) {
				look_for_way(system, here, time, flight.reference, moon, usual, begin - first, normal, begin, best);
			}
		}
	}
	if (!std::isfinite(best.cost)) {
		return out;
	}
	// The pushes before the last one, with the pull of everything. Each at the lowest point of the orbit
	// that the one before has left. They take a little longer than thought, so moments nearby may be better.
	Flight now = flight;
	double time = best.time;
	if (pushes > 1) {
		const double begin = best.time;
		best = {};
		for (const double shift : { 0.0, 0.01, -0.01, 0.02, -0.02, 0.04, -0.04, 0.07, -0.07, 0.1, -0.1 }) {
			if (begin + shift * period < first) {
				continue;
			}
			Flight f = flight;
			double moment = begin + shift * period;
			std::vector<Burn> burns;
			for (int i = 1; i < pushes; ++i) {
				burns.push_back({ moment, Vec3(kick, 0, 0), pace(kick * i) - pace(kick * (i - 1)) });
				f = apply(system, f, burns.back());
				moment = f.time + Elements::from_motion(f.motion, mu).time_to_periapsis(mu);
				if (f.reference != flight.reference || !std::isfinite(moment)) {
					return out;
				}
			}
			const double before = best.cost;
			look_for_way(system, fly(system, f, moment).motion, moment, flight.reference, moon, usual, 0.0, normal, moment, best);
			if (best.cost < before) {
				now = f;
				time = moment;
				out.before = burns;
			}
		}
	}
	const Flight before = fly(system, now, time);
	const Pace rest = later(pace, kick * (pushes - 1));
	const Vec3 rough = to_burn(before, best.change);
	const double tolerance = std::min(200.0, 0.005 * system.sphere_of_influence(moon));
	double least = HUGE_VAL;
	for (const double side : { 1.0, -1.0 }) {
		Burn burn{ time, rough };
		if (refine(system, before, time, burn.change, moon, lowest, side, tolerance, 12.0) && burn.change.length() < least &&
				stretch(system, now, burn, moon, lowest, side, tolerance, 12.0, rest) && burn.change.length() < least) {
			least = burn.change.length();
			out.found = true;
			out.burn = burn;
		}
	}
	return out;
}

Plan plan_again(const System &system, const Flight &flight, const std::vector<Burn> &burns, int target, double lowest, const Pace &pace, double arrives) {
	Plan out;
	if (burns.empty()) {
		return out;
	}
	Flight now = flight;
	double gained = 0.0;
	// All these pushes belong to the lowest point of the orbit. The last one has made it a little longer or
	// shorter than planned, and after some hours that is half a revolution.
	const auto at_lowest = [&](const Flight &f, double planned, double lasts) {
		const double mu = system.body(f.reference).mu;
		const Elements orbit = Elements::from_motion(f.motion, mu);
		if (!orbit.is_closed()) {
			return planned;
		}
		const double period = orbit.period(mu);
		double when = f.time + orbit.time_to_periapsis(mu);
		when += std::max(std::round((planned - when) / period), 0.0) * period;
		if (when < f.time + 0.6 * lasts + 30.0) {
			when += period;
		}
		const Flight close = fly(system, f, std::max(when - 0.3 * period, f.time)); // With the pull of all bodies.
		return close.reference == f.reference ? close.time + Elements::from_motion(close.motion, mu).time_to_periapsis(mu) : when;
	};
	for (size_t i = 0; i + 1 < burns.size(); ++i) {
		Burn burn = burns[i];
		const double speed = burn.change.length();
		burn.lasts = pace(gained + speed) - pace(gained);
		burn.time = at_lowest(now, burn.time, burn.lasts);
		gained += speed;
		now = apply(system, now, burn);
		out.before.push_back(burn);
	}
	const Pace rest = later(pace, gained);
	const double planned = burns.back().time, lasts = rest(burns.back().change.length());
	const double low = at_lowest(now, planned, lasts), period = Elements::from_motion(now.motion, system.body(now.reference).mu).period(system.body(now.reference).mu);
	double least = HUGE_VAL;
	std::vector<double> times = { low };
	if (std::isfinite(period)) {
		for (const double shift : { -0.03, 0.03 }) {
			times.push_back(low + shift * std::min(period, 7200.0));
		}
	}
	if (std::abs(planned - low) < 0.05 * period) {
		times.push_back(planned);
	}
	for (const double time : times) {
		if (time < now.time + 0.6 * lasts) {
			continue;
		}
		const Flight before = fly(system, now, std::max(time - 0.7 * lasts, now.time));
		for (const double side : { 1.0, -1.0 }) {
			Burn burn = burns.back();
			burn.time = time;
			if (refine(system, before, time, burn.change, target, lowest, side, 200.0, 12.0, rest, arrives) && burn.change.length() + against_rotation(side, arrives) < least) {
				least = burn.change.length() + against_rotation(side, arrives);
				burn.lasts = rest(burn.change.length());
				out.found = true;
				out.burn = burn;
			}
		}
	}
	if (!out.found) {
		// At least at the right place. The path is corrected later.
		out.found = true;
		out.burn = burns.back();
		out.burn.time = low;
		out.burn.lasts = lasts;
	}
	return out;
}

Plan plan_correction(const System &system, const Flight &flight, int target, double lowest, double time, double arrives) {
	Plan out;
	const Flight before = time > flight.time ? fly(system, flight, time) : flight;
	double least = HUGE_VAL;
	for (const double side : { 1.0, -1.0 }) {
		Vec3 change;
		if (refine(system, before, before.time, change, target, lowest, side, 200.0, 20.0, {}, arrives) && change.length() + against_rotation(side, arrives) < least) {
			least = change.length() + against_rotation(side, arrives);
			out.found = true;
			out.burn = { before.time, change };
		}
	}
	return out;
}

// --- To another planet

namespace {

// Speed at `r` on a path that leaves for good and has the speed `far` in the end. After Battin.
Vec3 speed_to_leave(const Vec3 &r, const Vec3 &far, double mu) {
	const double v = far.length();
	const Vec3 s = far / v, up = r.normalized();
	const double d = std::sqrt(mu / (r.length() * std::max(1.0 + up.dot(s), 1e-6)) + 0.25 * v * v);
	return s * (d + 0.5 * v) + up * (d - 0.5 * v);
}

double from_low_orbit(double mu, double r, double far) {
	return std::sqrt(far * far + 2.0 * mu / r) - std::sqrt(mu / r);
}

// The same from a round orbit that lies in a certain plane: turning it is expensive.
double from_tilted_orbit(double mu, double r, const Vec3 &far, const Vec3 &normal) {
	const Vec3 n = normal.normalized(), x = n.any_perpendicular().normalized(), y = n.cross(x);
	const double fast = std::sqrt(mu / r);
	const auto cost = [&](double angle) {
		const Vec3 up = x * std::cos(angle) + y * std::sin(angle);
		const Vec3 v = speed_to_leave(up * r, far, mu);
		if (v.dot(up) < 0.0 && Elements::from_motion({ up * r, v }, mu).periapsis() < 0.95 * r) {
			return 1e9;
		}
		return (v - n.cross(up) * fast).length();
	};
	constexpr int parts = 36;
	double best = 1e9, where = 0.0;
	for (int k = 0; k < parts; ++k) {
		const double now = cost(tau * k / parts);
		if (now < best) {
			best = now;
			where = tau * k / parts;
		}
	}
	for (double step = 0.4 * tau / parts; step > 0.002; step *= 0.5) {
		for (const double way : { -step, step }) {
			const double now = cost(where + way);
			if (now < best) {
				best = now;
				where += way;
				break;
			}
		}
	}
	return best;
}

} // namespace

Transfer transfer_at(const System &system, int from, int to, double departs, double arrives, double low_from, double low_to, const Vec3 &normal) {
	Transfer out;
	const int star = system.body(from).parent;
	if (star < 0 || system.body(to).parent != star || from == to || arrives <= departs) {
		return out;
	}
	const Motion a = system.relative(from, star, departs), b = system.relative(to, star, arrives);
	Vec3 v1, v2;
	if (!lambert(a.r, b.r, arrives - departs, system.body(star).mu, a.r.cross(a.v), v1, v2)) {
		return out;
	}
	out.found = true;
	out.departs = departs;
	out.arrives = arrives;
	out.out = v1 - a.v;
	out.in = v2 - b.v;
	const double mu = system.body(from).mu;
	out.leave = normal.length() > 0.0 ? from_tilted_orbit(mu, low_from, out.out, normal) : from_low_orbit(mu, low_from, out.out.length());
	out.stay = low_to > 0.0 ? from_low_orbit(system.body(to).mu, low_to, out.in.length()) : 0.0;
	return out;
}

Transfer intercept_at(const System &system, const Flight &flight, int target, double departs, double arrives, double low_to) {
	Transfer out;
	const int star = flight.reference;
	if (star < 0 || star >= system.size() || target < 0 || target >= system.size() || system.body(target).parent != star ||
			departs < flight.time || arrives <= departs || !std::isfinite(departs) || !std::isfinite(arrives) || flight.motion.r.length() == 0.0) {
		return out;
	}
	const double mu = system.body(star).mu;
	const Motion start = kepler_advance(flight.motion, departs - flight.time, mu);
	const Motion finish = system.relative(target, star, arrives);
	Vec3 v1, v2;
	if (!lambert(start.r, finish.r, arrives - departs, mu, start.r.cross(start.v), v1, v2)) {
		return out;
	}
	out.departs = departs;
	out.arrives = arrives;
	out.out = v1 - start.v;
	out.in = v2 - finish.v;
	out.leave = out.out.length();
	out.stay = low_to > 0.0 ? from_low_orbit(system.body(target).mu, low_to, out.in.length()) : 0.0;
	out.found = std::isfinite(out.leave + out.stay);
	return out;
}

Plan plan_intercept(const System &system, const Flight &flight, int target, double lowest, double departs, double arrives, const Pace &pace) {
	Plan best;
	if (!pace || departs <= flight.time || arrives <= departs || !std::isfinite(departs) || !std::isfinite(arrives)) {
		return best;
	}
	const Flight there = fly(system, flight, departs);
	if (there.reference != flight.reference || there.time < departs) {
		return best;
	}
	const Transfer route = intercept_at(system, there, target, departs, arrives, lowest);
	if (!route.found || departs - flight.time < 0.5 * pace(route.leave) + 30.0) {
		return best;
	}
	// Seed the full gravity and finite burn solver with the two-body intercept.
	for (double side : { 1.0, -1.0 }) {
		Vec3 change = to_burn(there, route.out);
		if (refine(system, flight, departs, change, target, lowest, side, 200.0, 30.0, pace, arrives) &&
				(!best.found || change.length() < best.burn.change.length())) {
			best.found = true;
			best.burn = { departs, change, pace(change.length()) };
		}
	}
	return best;
}

double usual_transfer(const System &system, int from, int to) {
	const int star = system.body(from).parent;
	const double a = 0.5 * (system.body(from).orbit.semi_major_axis() + system.body(to).orbit.semi_major_axis());
	return pi * std::sqrt(a * a * a / system.body(star).mu);
}

double transfer_rhythm(const System &system, int from, int to) {
	const double mu = system.body(system.body(from).parent).mu;
	return 1.0 / std::abs(1.0 / system.body(from).orbit.period(mu) - 1.0 / system.body(to).orbit.period(mu));
}

Transfer best_transfer(const System &system, int from, int to, double first, double last, double low_from, double low_to, const Vec3 &normal) {
	const double usual = usual_transfer(system, from, to);
	Transfer best;
	double least = HUGE_VAL;
	const auto look = [&](double departs, double lasts) {
		if (departs < first || departs > last || lasts < 0.4 * usual || lasts > 2.0 * usual) {
			return false;
		}
		const Transfer t = transfer_at(system, from, to, departs, departs + lasts, low_from, low_to, normal);
		// A day of waiting is worth half a metre per second. Coming in very fast is not good for a heat shield.
		const double cost = t.leave + t.stay + 0.5 * (departs - first + lasts) / 86400.0 + (low_to > 0.0 ? 0.0 : 0.25 * t.in.length());
		if (!t.found || cost >= least) {
			return false;
		}
		least = cost;
		best = t;
		return true;
	};
	for (int i = 0; i <= 120; ++i) {
		for (int k = 0; k <= 32; ++k) {
			look(first + (last - first) * i / 120.0, usual * (0.45 + 1.35 * k / 32.0));
		}
	}
	if (!best.found) {
		return best;
	}
	double wait = (last - first) / 120.0, lasts = usual * 0.04;
	for (int i = 0; i < 400 && (wait > 600.0 || lasts > 600.0); ++i) {
		const double d = best.departs, l = best.arrives - best.departs;
		if (!(look(d + wait, l) || look(d - wait, l) || look(d, l + lasts) || look(d, l - lasts) || look(d + wait, l - lasts) || look(d - wait, l + lasts))) {
			wait *= 0.5;
			lasts *= 0.5;
		}
	}
	return best;
}

Plan plan_transfer(const System &system, const Flight &flight, int target, double lowest, const Transfer &transfer, const Pace &pace) {
	Plan out;
	const int here = flight.reference;
	const double mu = system.body(here).mu;
	const Elements orbit = Elements::from_motion(flight.motion, mu);
	if (!transfer.found || !orbit.is_closed() || system.body(here).parent != system.body(target).parent) {
		return out;
	}
	const double period = orbit.period(mu), r = orbit.semi_major_axis(), floor = 0.5 * (orbit.periapsis() + system.body(here).radius);
	// The pushes before the last one must not reach a moon, and not the end of the pull of the planet.
	double far = 0.12 * system.sphere_of_influence(here);
	for (int i = 0; i < system.size(); ++i) {
		if (system.body(i).parent == here) {
			far = std::min(far, 0.3 * system.body(i).orbit.semi_major_axis());
		}
	}
	const double before_far = std::max(std::sqrt(2.0 * mu * (1.0 / r - 1.0 / (r + std::max(far, 1.5 * r)))) - std::sqrt(mu / r), 1.0);
	const int pushes = pace ? std::clamp(static_cast<int>(std::ceil(pace(transfer.leave) / (0.125 * period))), 1, 9) : 1;
	const double kick = pushes > 1 ? std::min(transfer.leave / pushes, before_far / (pushes - 1)) : 0.0;
	double waits = 0.0;
	{
		Motion ahead = flight.motion;
		for (int i = 1; i < pushes; ++i) {
			ahead.v += ahead.v.normalized() * kick;
			waits += Elements::from_motion(ahead, mu).period(mu);
		}
	}
	const double first = flight.time + 90.0 + (pace ? 0.6 * pace(pushes > 1 ? kick : transfer.leave) : 0.0);
	const double about = std::max(transfer.departs - waits - 0.5 * period, first);

	// Where on the orbit? With real pushes, so that the last one is looked for where the ship really is.
	const auto last_push = [&](const Flight &f, double &cost) {
		const Vec3 v = speed_to_leave(f.motion.r, transfer.out, mu);
		const Elements e = Elements::from_motion({ f.motion.r, v }, mu);
		const Vec3 push = v - f.motion.v;
		cost = v.dot(f.motion.r) < 0.0 && e.periapsis() < floor ? HUGE_VAL : push.length();
		return push;
	};
	double least = HUGE_VAL, time = 0.0;
	Vec3 change;
	const Flight start = fly(system, flight, std::max(about - (first - flight.time), flight.time));
	Flight now = start;
	double center = about + 0.5 * period, wide = 0.5 * period;
	for (int round = 0; round < 3; ++round) {
		const double middle = center;
		const int parts = round == 0 ? 36 : 5;
		for (int k = -parts; k <= parts; ++k) {
			const double begin = middle + wide * k / parts;
			if (begin < first) {
				continue;
			}
			Flight f = start;
			double moment = begin;
			std::vector<Burn> burns;
			bool fine = true;
			for (int i = 1; i < pushes && fine; ++i) {
				burns.push_back({ moment, Vec3(kick, 0, 0), pace(kick * i) - pace(kick * (i - 1)) });
				f = apply(system, f, burns.back());
				moment = f.time + Elements::from_motion(f.motion, mu).time_to_periapsis(mu);
				fine = f.reference == here && std::isfinite(moment);
			}
			if (!fine) {
				continue;
			}
			const Flight there = fly(system, f, moment);
			double cost;
			const Vec3 push = last_push(there, cost);
			if (there.reference == here && cost < least) {
				least = cost;
				time = moment;
				change = to_burn(there, push);
				now = f;
				center = begin;
				out.before = burns;
			}
		}
		wide /= parts;
	}
	if (!std::isfinite(least)) {
		return out;
	}
	const Pace rest = later(pace, kick * (pushes - 1));
	const Flight before = fly(system, now, time);
	least = HUGE_VAL;
	double side = 1.0;
	for (const double way : { 1.0, -1.0 }) {
		Vec3 better = change;
		if (refine(system, before, time, better, target, lowest, way, 1000.0, 12.0, {}, transfer.arrives) && better.length() + against_rotation(way, transfer.arrives) < least) {
			least = better.length() + against_rotation(way, transfer.arrives);
			side = way;
			out.burn = { time, better };
		}
	}
	out.found = std::isfinite(least) && stretch(system, now, out.burn, target, lowest, side, 1000.0, 12.0, rest, transfer.arrives);
	return out;
}

Plan plan_home(const System &system, const Flight &flight, double lowest, const Pace &pace) {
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
	const double period = orbit.period(mu), first = flight.time + 60.0 + (pace ? 0.6 * pace(200.0) : 0.0);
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
				if (refine(system, before, before.time, change, home, lowest, 1.0, 300.0, 12.0) && change.length() < best) {
					best = change.length();
					out.found = true;
					out.burn = { before.time, change };
				}
				break;
			}
		}
	}
	if (out.found && !stretch(system, flight, out.burn, home, lowest, 1.0, 300.0, 12.0, pace)) {
		out.found = false;
	}
	return out;
}

// --- To another vessel

namespace {

// From one flight to another in a given time, calculated with the pull of all bodies.
bool shoot(const System &system, const Flight &from, const Flight &to, double behind, Vec3 &leave, Vec3 &arrive, int turns = 0, bool higher = false) {
	const double mu = system.body(from.reference).mu, lasts = to.time - from.time;
	const Vec3 goal = to.motion.r - to.motion.v.normalized() * behind, normal = from.motion.r.cross(from.motion.v);
	Vec3 aim = goal;
	for (int i = 0; i < 6; ++i) {
		Vec3 v, end;
		if (!lambert(from.motion.r, aim, lasts, mu, normal, v, end, turns, higher)) {
			return false;
		}
		leave = v - from.motion.v;
		Flight f = from;
		f.motion.v = v;
		int hit = -1;
		f = fly(system, f, to.time, {}, {}, &hit);
		if (hit >= 0 || f.reference != to.reference) {
			return false;
		}
		arrive = to.motion.v - f.motion.v;
		const Vec3 miss = f.motion.r - goal;
		if (miss.length() < 1.0) {
			return true;
		}
		aim -= miss;
	}
	return true;
}

Meeting make_meeting(const Flight &from, const Vec3 &leave, const Flight &to, const Vec3 &arrive) {
	Meeting out;
	out.found = true;
	out.arrives = to.time;
	out.speed_change = leave.length() + arrive.length();
	Flight then = to; // The axes of the second burn are those just before it.
	then.motion.v = to.motion.v - arrive;
	out.burns = { { from.time, to_burn(from, leave) }, { to.time, to_burn(then, arrive) } };
	return out;
}

} // namespace

Meeting plan_meeting(const System &system, const Flight &flight, const Flight &other_, double first, double horizon, double behind, double lowest) {
	Meeting out;
	const Flight other = other_.time < flight.time ? fly(system, other_, flight.time) : other_;
	if (other.reference != flight.reference) {
		return out;
	}
	const double mu = system.body(flight.reference).mu;
	const double period = Elements::from_motion(flight.motion, mu).period(mu), theirs = Elements::from_motion(other.motion, mu).period(mu);
	if (!std::isfinite(period) || !std::isfinite(theirs)) {
		return out;
	}
	const double usual = 0.5 * (period + theirs), begin = std::max(first, flight.time);
	const Vec3 normal = flight.motion.r.cross(flight.motion.v);
	// Two bodies only: quick enough to look at thousands of ways.
	const auto cost = [&](double wait, double lasts, int turns, bool higher) {
		if (wait < 0.0 || wait > horizon || lasts < 0.12 * usual || lasts > 7.0 * usual) {
			return 1e30;
		}
		const Motion a = kepler_advance(flight.motion, begin + wait - flight.time, mu), b = kepler_advance(other.motion, begin + wait + lasts - other.time, mu);
		Vec3 leave, arrive;
		if (!lambert(a.r, b.r, lasts, mu, normal, leave, arrive, turns, higher)) {
			return 1e30;
		}
		const Elements e = Elements::from_motion({ a.r, leave }, mu);
		if (e.periapsis() < lowest) {
			return 1e30;
		}
		// One revolution of waiting is worth 4 m/s.
		return (leave - a.v).length() + (b.v - arrive).length() + 4.0 * (wait + lasts) / usual;
	};
	double best = 1e30, wait = 0.0, lasts = 0.5 * usual;
	int turns = 0;
	bool higher = false;
	for (double w = 0.0; w <= horizon; w += usual / 14.0) {
		for (double l = 0.14; l < 6.5; l += l < 1.6 ? 0.07 : 0.11) {
			for (int n = std::max(static_cast<int>(l) - 1, 0); n <= static_cast<int>(l); ++n) {
				for (const bool up : { false, true }) {
					if (n == 0 && up) {
						continue;
					}
					// Nothing that takes longer can be better any more.
					const double now = 4.0 * (w / usual + l) < best ? cost(w, l * usual, n, up) : 1e30;
					if (now < best) {
						best = now;
						wait = w;
						lasts = l * usual;
						turns = n;
						higher = up;
					}
				}
			}
		}
	}
	if (best > 1e29) {
		return out;
	}
	for (double step = usual / 40.0; step > 0.5; step *= 0.6) {
		for (bool better = true; better;) {
			better = false;
			for (const auto &way : { std::pair<double, double>(step, 0.0), { -step, 0.0 }, { 0.0, step }, { 0.0, -step }, { step, -step }, { -step, step } }) {
				const double now = cost(wait + way.first, lasts + way.second, turns, higher);
				if (now < best - 1e-9) {
					best = now;
					wait += way.first;
					lasts += way.second;
					better = true;
				}
			}
		}
	}
	int hit = -1;
	const Flight from = fly(system, flight, begin + wait, {}, {}, &hit), to = fly(system, other, begin + wait + lasts);
	Vec3 leave, arrive;
	if (hit >= 0 || from.reference != flight.reference || !shoot(system, from, to, behind, leave, arrive, turns, higher)) {
		return out;
	}
	return make_meeting(from, leave, to, arrive);
}

Meeting correct_meeting(const System &system, const Flight &flight, const Flight &other, double time, double arrives, double behind, double lowest) {
	const Flight from = fly(system, flight, std::max(time, flight.time)), to = fly(system, other, std::max(arrives, other.time));
	Meeting best;
	if (from.reference != to.reference || to.time < from.time + 20.0) {
		return best;
	}
	const double period = Elements::from_motion(from.motion, system.body(from.reference).mu).period(system.body(from.reference).mu);
	const int most = std::isfinite(period) ? static_cast<int>((to.time - from.time) / period) : 0;
	for (int turns = std::max(most - 1, 0); turns <= most; ++turns) {
		for (const bool higher : { false, true }) {
			Vec3 leave, arrive;
			if (!(turns == 0 && higher) && shoot(system, from, to, behind, leave, arrive, turns, higher)) {
				if (Elements::from_motion({ from.motion.r, from.motion.v + leave }, system.body(from.reference).mu).periapsis() < lowest) {
					continue;
				}
				const Meeting m = make_meeting(from, leave, to, arrive);
				if (!best.found || m.speed_change < best.speed_change) {
					best = m;
				}
			}
		}
	}
	return best;
}

Closest find_closest(const System &system, const Flight &flight, const std::vector<Burn> &burns, const Flight &other_, double horizon) {
	Closest out;
	Flight a = flight, b = other_.time < flight.time ? fly(system, other_, flight.time) : other_;
	const double end = flight.time + horizon;
	size_t next = 0;
	double best = 1e30;
	Flight near_a, near_b;
	double step_there = 0.0;
	const auto apart = [&](const Flight &x, const Flight &y) { return seen_from(system, y, x.reference).motion.r - x.motion.r; };
	while (a.time < end) {
		const double away = apart(a, b).length();
		const double mu = system.body(a.reference).mu, r = a.motion.r.length();
		double dt = std::min(0.06 * std::sqrt(r * r * r / mu), end - a.time);
		if (away < best) {
			best = away;
			near_a = a;
			near_b = b;
			step_there = dt;
		}
		const bool burns_now = next < burns.size() && burns[next].time <= a.time + dt;
		const double until = burns_now ? std::max(burns[next].time, a.time) : a.time + std::max(dt, 0.01);
		int hit = -1;
		a = fly(system, a, until, {}, {}, &hit);
		b = fly(system, b, until);
		if (hit >= 0) {
			break;
		}
		if (burns_now) {
			a.motion.v += burn_direction(a, burns[next].change);
			++next;
		}
	}
	if (best > 1e29) {
		return out;
	}
	// Exactly, around the closest of these moments. Straight lines are good enough for the rest.
	for (int i = 0; i < 4; ++i) {
		const Flight y = seen_from(system, near_b, near_a.reference);
		const Vec3 r = y.motion.r - near_a.motion.r, v = y.motion.v - near_a.motion.v;
		const double shift = std::clamp(-r.dot(v) / std::max(v.length_squared(), 1e-9), 0.0, step_there);
		if (shift < 0.01) {
			break;
		}
		const Flight a2 = fly(system, near_a, near_a.time + shift), b2 = fly(system, near_b, near_a.time + shift);
		const bool burnt = std::any_of(burns.begin(), burns.end(), [&](const Burn &x) { return x.time > near_a.time && x.time <= a2.time; });
		if (burnt || apart(a2, b2).length() >= apart(near_a, near_b).length()) {
			break;
		}
		near_a = a2;
		near_b = b2;
	}
	const Flight y = seen_from(system, near_b, near_a.reference);
	out.found = true;
	out.time = near_a.time;
	out.distance = (y.motion.r - near_a.motion.r).length();
	out.speed = (y.motion.v - near_a.motion.v).length();
	out.place = near_a.motion.r;
	out.other = y.motion.r;
	return out;
}

} // namespace ign
