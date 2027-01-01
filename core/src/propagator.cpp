#include "ign/propagator.hpp"
#include "ign/terrain.hpp"

#include <algorithm>

namespace ign {

namespace {

// Difference between the pull of a body on two points close to each other:
// rho / |rho|^3 - r / |r|^3 with r = rho + delta. Battin's form keeps all digits.
Vec3 pull_difference(const Vec3 &rho, const Vec3 &delta) {
	const Vec3 r = rho + delta;
	const double q = delta.dot(delta - 2.0 * r) / r.length_squared();
	const double f = q * (3.0 + q * (3.0 + q)) / (1.0 + std::pow(1.0 + q, 1.5));
	const double d = rho.length();
	return (delta + r * f) * (-1.0 / (d * d * d));
}

} // namespace

Flight fly_step(const System &system, const Flight &start, double h, const Push &push) {
	const int ref = start.reference;
	const double mu = system.body(ref).mu;
	const System::Snapshot at[3] = { system.snapshot(start.time), system.snapshot(start.time + 0.5 * h), system.snapshot(start.time + h) };
	const Motion rail[3] = { start.motion, kepler_advance(start.motion, 0.5 * h, mu), kepler_advance(start.motion, h, mu) };

	const auto acceleration = [&](int stage, const Motion &d) {
		const Vec3 r = rail[stage].r + d.r;
		Vec3 a = pull_difference(rail[stage].r, d.r) * mu + system.gravity(at[stage], ref, r, false);
		if (push) {
			a += push({ ref, at[stage].time, { r, rail[stage].v + d.v } });
		}
		return a;
	};
	// The deviation from the rail starts at zero.
	const Vec3 a1 = acceleration(0, {});
	const Motion d2 = { Vec3(), a1 * (0.5 * h) };
	const Vec3 a2 = acceleration(1, d2);
	const Motion d3 = { d2.v * (0.5 * h), a2 * (0.5 * h) };
	const Vec3 a3 = acceleration(1, d3);
	const Motion d4 = { d3.v * h, a3 * h };
	const Vec3 a4 = acceleration(2, d4);
	const Vec3 dr = (d2.v * 2.0 + d3.v * 2.0 + d4.v) * (h / 6.0);
	const Vec3 dv = (a1 + a2 * 2.0 + a3 * 2.0 + a4) * (h / 6.0);
	return { ref, start.time + h, { rail[2].r + dr, rail[2].v + dv } };
}

Flight seen_from(const System &system, const Flight &flight, int reference) {
	if (reference == flight.reference) {
		return flight;
	}
	const Motion shift = system.relative(flight.reference, reference, flight.time);
	return { reference, flight.time, { flight.motion.r + shift.r, flight.motion.v + shift.v } };
}

namespace {

// Only evaluate rotating relief inside the shell that may contain ground.
bool below_surface(const System &system, int index, const Vec3 &r, double time) {
	const auto &body = system.body(index);
	const double height = r.length() - body.radius;
	if (!body.surface) {
		return height < 0.0;
	}
	if (height > body.surface->highest()) {
		return false;
	}
	return height < body.surface->lowest() || height < body.surface->ground(system.orientation(index, time).conjugate() * r);
}

// Does the path between two moments run through the ground of a body? Both moments come from one
// step, which is short compared with the distance to every body, so a smooth curve through the
// two positions and velocities is close enough to find out.
bool passes_ground(const Motion &a, const Motion &b, double h, const System &system, int index, double start, double &part) {
	const auto &body = system.body(index);
	const double outer = body.radius + (body.surface ? body.surface->highest() : 0.0);
	for (int i = 1; i <= 16; ++i) {
		const double t = i / 16.0, u = 1.0 - t;
		const Vec3 r = a.r * (u * u * (1.0 + 2.0 * t)) + a.v * (h * t * u * u) + b.r * (t * t * (3.0 - 2.0 * t)) - b.v * (h * t * t * u);
		if (r.length_squared() < outer * outer && (!body.surface || below_surface(system, index, r, start + h * t))) {
			part = t;
			return true;
		}
	}
	return false;
}

} // namespace

Flight fly(const System &system, const Flight &start, double end_time, const Push &push, const PropagatorOptions &options, int *hit) {
	Flight now = start;
	if (hit) {
		*hit = -1;
	}
	// Motion relative to a body.
	const auto seen = [&](const Flight &f, const System::Snapshot &s, int i) {
		return Motion{ f.motion.r + s.position[f.reference] - s.position[i], f.motion.v + s.velocity[f.reference] - s.velocity[i] };
	};
	System::Snapshot s = system.snapshot(now.time);
	while (now.time < end_time) {
		if (options.change_reference) {
			now = seen_from(system, now, system.choose_reference(now.motion.r, now.reference, now.time, now.reference));
		}
		// The body with the shortest time scale decides about the step: either its pull changes
		// quickly, or the vessel comes close to it quickly.
		double scale = HUGE_VAL;
		for (int i = 0; i < system.size(); ++i) {
			const Motion m = seen(now, s, i);
			const double d = m.r.length();
			if (below_surface(system, i, m.r, now.time)) {
				if (hit) {
					*hit = i;
				}
				return now;
			}
			scale = std::min({ scale, d * std::sqrt(d / system.body(i).mu), d / m.v.length() });
		}
		const double left = end_time - now.time;
		double h = std::max(options.step * scale, options.shortest_step);
		if (h >= left) {
			h = left;
		} else if (2.0 * h > left) {
			h = 0.5 * left; // Avoids a tiny last step.
		}
		Flight next = fly_step(system, now, h, push);
		if (h == left) {
			next.time = end_time;
		}
		System::Snapshot after = system.snapshot(next.time);
		for (int i = 0; i < system.size(); ++i) {
			double high;
			if (!passes_ground(seen(now, s, i), seen(next, after, i), h, system, i, now.time, high)) {
				continue;
			}
			// Find the moment of contact.
			double low = 0.0;
			for (int k = 0; k < 40 && (high - low) * h > 1e-6; ++k) {
				const double middle = 0.5 * (low + high);
				const Flight f = fly_step(system, now, middle * h, push);
				(below_surface(system, i, seen(f, system.snapshot(f.time), i).r, f.time) ? high : low) = middle;
			}
			if (hit) {
				*hit = i;
			}
			return seen_from(system, fly_step(system, now, high * h, push), i);
		}
		now = next;
		s = std::move(after);
	}
	return now;
}

} // namespace ign
