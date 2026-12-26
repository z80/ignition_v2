#include "ign/vessel.hpp"

#include <algorithm>
#include <map>

namespace ign {

MassProperties Vessel::mass() const {
	std::vector<MassPart> list;
	list.reserve(parts.size());
	for (const VesselPart &p : parts) {
		const double m = p.dry_mass + p.fuel;
		list.push_back({ m, p.center, cylinder_inertia(m, p.radius, p.height) });
	}
	return combine(list);
}

namespace {

// Spin that belongs to a momentum, both in the axes of the vessel.
Vec3 spin_of(const MassProperties &m, const Vec3 &momentum) { return m.inertia.inverse() * momentum; }

} // namespace

Vec3 Vessel::spin() const { return q * spin_of(mass(), q.conjugate() * momentum); }

void Vessel::set_spin(const Vec3 &w) { momentum = q * (mass().inertia * (q.conjugate() * w)); }

std::vector<int> Vessel::reachable_tanks(int engine) const {
	// Through the structure, but not across a decoupler.
	std::vector<int> open = { engine }, tanks;
	std::vector<bool> seen(parts.size(), false);
	seen[engine] = true;
	while (!open.empty()) {
		const int i = open.back();
		open.pop_back();
		if (parts[i].capacity > 0.0) {
			tanks.push_back(i);
		}
		for (int k = 0; k < static_cast<int>(parts.size()); ++k) {
			const bool child = parts[k].parent == i && !parts[k].splits, parent = parts[i].parent == k && !parts[i].splits;
			if (!seen[k] && (child || parent)) {
				seen[k] = true;
				open.push_back(k);
			}
		}
	}
	return tanks;
}

bool Vessel::has_thrust() const {
	for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
		if (parts[i].running && parts[i].thrust > 0.0) {
			for (const int tank : reachable_tanks(i)) {
				if (parts[tank].fuel > 0.0) {
					return true;
				}
			}
		}
	}
	return false;
}

double Vessel::fuel_of_engines() const {
	std::vector<bool> counted(parts.size(), false);
	double sum = 0.0;
	for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
		if (parts[i].running) {
			for (const int tank : reachable_tanks(i)) {
				sum += counted[tank] ? 0.0 : parts[tank].fuel;
				counted[tank] = true;
			}
		}
	}
	return sum;
}

double Vessel::capacity_of_engines() const {
	std::vector<bool> counted(parts.size(), false);
	double sum = 0.0;
	for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
		if (parts[i].running) {
			for (const int tank : reachable_tanks(i)) {
				sum += counted[tank] ? 0.0 : parts[tank].capacity;
				counted[tank] = true;
			}
		}
	}
	return sum;
}

Vec3 Vessel::wanted_torque(const Controls &controls, const MassProperties &m, const Vec3 &w, const Vec3 &strength) {
	const Vec3 spin = q.conjugate() * w;
	const Mat3 &i = m.inertia;
	const double inertia[3] = { i.row[0].x, i.row[1].y, i.row[2].z };
	const double strong[3] = { strength.x, strength.y, strength.z };
	const double turn[3] = { std::clamp(controls.turn.x, -1.0, 1.0), std::clamp(controls.turn.y, -1.0, 1.0), std::clamp(controls.turn.z, -1.0, 1.0) };
	const bool steered = controls.turn.length_squared() > 1e-6;
	if (controls.hold == Controls::Hold::Off) {
		return { turn[0] * strong[0], turn[1] * strong[1], turn[2] * strong[2] };
	}
	Vec3 error; // Rotation still to do, axes of the vessel.
	if (steered) {
		holding = false;
	} else if (controls.hold == Controls::Hold::Direction) {
		const Vec3 aim = q.conjugate() * controls.direction.normalized();
		const Vec3 axis = Vec3(0, 1, 0).cross(aim);
		const double sine = axis.length();
		const double angle = std::atan2(sine, aim.y);
		error = (sine > 1e-9 ? axis * (1.0 / sine) : Vec3(1, 0, 0)) * (sine > 1e-9 || aim.y < 0.0 ? angle : 0.0);
		holding = false;
	} else {
		if (!holding && spin.length() < 0.06) {
			holding = true; // Has come to rest: this is the attitude to keep.
			held = q;
		}
		if (holding) {
			const Quat d = q.conjugate() * held;
			const double sign = d.w < 0.0 ? -1.0 : 1.0;
			error = d.vector() * (2.0 * sign);
		}
	}
	const double errors[3] = { error.x, error.y, error.z }, spins[3] = { spin.x, spin.y, spin.z };
	double out[3];
	for (int k = 0; k < 3; ++k) {
		const double most = strong[k] / std::max(inertia[k], 1e-9); // rad/s^2
		double rate; // Wanted.
		if (steered) {
			rate = turn[k] * (k == 1 ? 1.4 : 0.7);
		} else {
			// Fast while far away, and slow enough to stop in time.
			const double far = std::abs(errors[k]);
			rate = std::min({ 1.6 * far, std::sqrt(1.0 * most * far), k == 1 ? 1.4 : 0.7 });
			rate = errors[k] < 0.0 ? -rate : rate;
		}
		out[k] = std::clamp((rate - spins[k]) * 6.0 * inertia[k], -strong[k], strong[k]);
	}
	return { out[0], out[1], out[2] };
}

Vessel::Forces Vessel::forces(const AirState &air, const Controls &controls, const MassProperties &m, double dt) {
	Forces out;
	const Quat to_vessel = q.conjugate();
	const Vec3 w = q * spin_of(m, to_vessel * momentum);
	const Vec3 spin = to_vessel * w;
	const Vec3 speed = to_vessel * (flight.motion.v - air.velocity); // Of the centre of mass, relative to the air.
	const double fast = speed.length();
	out.pressure = 0.5 * air.density * fast * fast;
	out.mach = fast / std::max(air.sound, 1.0);
	const double wanted_throttle = std::clamp(controls.throttle, 0.0, 1.0);

	// How strong each way of steering is.
	Vec3 strength;
	struct Burning {
		int part;
		double thrust;
	};
	std::vector<Burning> burning;
	for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
		const VesselPart &p = parts[i];
		strength += Vec3(1, 1, 1) * p.wheel_torque;
		const double throttle = p.solid ? 1.0 : wanted_throttle;
		if (p.running && p.thrust > 0.0 && throttle > 0.0) {
			double fuel = 0.0;
			for (const int tank : reachable_tanks(i)) {
				fuel += parts[tank].fuel;
			}
			if (fuel > 0.0) {
				const double full = p.thrust / p.exhaust_space; // kg/s
				const double exhaust = p.exhaust_space + (p.exhaust_ground - p.exhaust_space) * std::min(air.pressure, 1.5);
				const double thrust = std::max(full * exhaust, 0.0) * throttle;
				burning.push_back({ i, thrust });
				out.flow += full * throttle;
				const double arm = std::abs(m.center.y - p.nozzle.y);
				strength += Vec3(1, 0, 1) * (thrust * std::sin(p.gimbal) * arm);
			}
		}
	}
	constexpr double lift_slope = 3.2; // Per radian, for the short wings of rockets.
	for (const VesselPart &p : parts) {
		for (const Fin &fin : p.fins) {
			const Vec3 lever = (fin.at - m.center).cross(fin.normal);
			const double push = out.pressure * fin.area * lift_slope * fin.steer;
			strength += Vec3(std::abs(lever.x), std::abs(lever.y), std::abs(lever.z)) * push;
		}
	}
	const Vec3 torque = wanted_torque(controls, m, w, strength);
	const Vec3 part_of(strength.x > 0.0 ? torque.x / strength.x : 0.0, strength.y > 0.0 ? torque.y / strength.y : 0.0, strength.z > 0.0 ? torque.z / strength.z : 0.0);

	const auto add = [&](const Vec3 &force, const Vec3 &at) {
		out.force += force;
		out.torque += (at - m.center).cross(force);
	};
	for (const VesselPart &p : parts) {
		out.torque += part_of * p.wheel_torque;
	}
	for (const Burning &b : burning) {
		// The nozzle swings: a push to the side below the centre of mass turns the nose the other way.
		const VesselPart &p = parts[b.part];
		const double side = p.nozzle.y < m.center.y ? 1.0 : -1.0;
		const double tilt_x = part_of.z * p.gimbal * side, tilt_z = -part_of.x * p.gimbal * side;
		const Vec3 way = Vec3(std::sin(tilt_x), std::cos(tilt_x) * std::cos(tilt_z), std::sin(tilt_z));
		add(way * b.thrust, p.nozzle);
		out.push += way * b.thrust;
		out.thrust += b.thrust;
	}
	if (out.pressure > 1e-6) {
		const Vec3 flow = speed * (-1.0 / fast);
		if (!wind.empty()) {
			const WindForce f = wind.at(flow);
			const double strong = out.pressure * mach_factor(out.mach);
			out.force += f.force * strong;
			out.torque += (f.torque - m.center.cross(f.force)) * strong;
			// Air also slows down turning.
			const double drag = f.force.length() * out.pressure / std::max(fast, 1.0);
			const double reach = m.inertia.row[0].x / std::max(m.mass, 1e-9);
			out.torque += Vec3(-spin.x, -0.1 * spin.y, -spin.z) * (drag * reach * 1.5);
		}
		for (const VesselPart &p : parts) {
			for (const Fin &fin : p.fins) {
				const Vec3 lever = fin.at - m.center;
				const Vec3 v = speed + spin.cross(lever);
				const double fin_speed = v.length();
				if (fin_speed < 0.1) {
					continue;
				}
				const Vec3 turns = lever.cross(fin.normal); // Around which axes this fin can turn the vessel.
				const double steer = fin.steer * std::clamp(part_of.dot(turns.normalized()) * 1.3, -1.0, 1.0);
				const double angle = std::asin(std::clamp(v.dot(fin.normal) / fin_speed, -1.0, 1.0)) - steer;
				// Lift grows with the angle until the flow breaks away.
				const double most = 0.35;
				const double lift = std::abs(angle) < most ? lift_slope * angle : (angle < 0.0 ? -1.0 : 1.0) * std::max(lift_slope * most * (1.0 - 0.8 * (std::abs(angle) - most)), 0.6);
				add(fin.normal * (-0.5 * air.density * fin_speed * fin_speed * fin.area * lift), fin.at);
			}
		}
		for (const VesselPart &p : parts) {
			if (p.chute_open > 0.0) {
				// Never strong enough to turn the motion around within one step.
				const double open = p.chute_open * p.chute_open;
				const double brakes = 0.5 * air.density * fast * p.chute * open / std::max(m.mass, 1e-9);
				const double limited = brakes * dt > 1e-6 ? (1.0 - std::exp(-brakes * dt)) / dt : brakes;
				const Vec3 pull = speed * (-limited * m.mass);
				out.force += pull;
				// Turns the vessel below it, gently.
				out.torque += (p.chute_at - m.center).cross(pull) * 0.5 - spin * (m.inertia.row[0].x * 1.5 * open);
			}
		}
	}
	return out;
}

void Vessel::consume(const AirState &air, const Controls &controls, double dt) {
	for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
		VesselPart &p = parts[i];
		const double throttle = p.solid ? 1.0 : std::clamp(controls.throttle, 0.0, 1.0);
		if (p.running && p.thrust > 0.0 && throttle > 0.0) {
			const std::vector<int> tanks = reachable_tanks(i);
			double fuel = 0.0;
			for (const int tank : tanks) {
				fuel += parts[tank].fuel;
			}
			const double burns = std::min(p.thrust / p.exhaust_space * throttle * dt, fuel);
			for (const int tank : tanks) { // All tanks sink at the same rate.
				parts[tank].fuel = fuel > 0.0 ? std::max(parts[tank].fuel - burns * parts[tank].fuel / fuel, 0.0) : 0.0;
				parts[tank].fuel = parts[tank].fuel < 1e-6 ? 0.0 : parts[tank].fuel;
			}
		}
		if (p.chute > 0.0 && p.chute_armed) {
			// Opens by itself when it is safe: in dense air, slow enough, not too high.
			const double fast = (flight.motion.v - air.velocity).length();
			if (p.chute_open > 0.0 || (air.density > 0.02 && fast < 260.0 && air.height < 2500.0)) {
				// Half open until close to the ground, so the jerk is bearable.
				const double most = air.height > 700.0 ? 0.35 : 1.0;
				p.chute_open = std::min(p.chute_open + dt * 0.35, std::max(most, p.chute_open));
			}
		}
	}
}

void Vessel::advance(const System &system, const Air &air, const Controls &controls, double dt) {
	const int steps = std::max(1, static_cast<int>(std::ceil(dt / 0.02)));
	const double h = dt / steps;
	for (int i = 0; i < steps; ++i) {
		const AirState now = air(flight);
		const MassProperties m = mass();
		const Forces f = forces(now, controls, m, h);
		// Turning, around the principal axes of the vessel.
		const Eigen3 axes = eigen_symmetric(m.inertia);
		const Quat principal = Quat::from_matrix(axes.axes);
		Tumble tumble{ q * principal, momentum };
		tumble.advance(axes.values, q * f.torque, h);
		const Vec3 push = q * f.force * (1.0 / m.mass);
		pushed += q * f.push * (h / m.mass);
		consume(now, controls, h);
		flight = fly_step(system, flight, h, [&](const Flight &) { return push; });
		q = (tumble.q * principal.conjugate()).normalized();
		momentum = tumble.momentum;
	}
}

bool Vessel::has_engines() const {
	return std::any_of(parts.begin(), parts.end(), [](const VesselPart &p) { return p.thrust > 0.0; });
}

bool Vessel::has_sleeping_engines() const {
	return std::any_of(parts.begin(), parts.end(), [](const VesselPart &p) { return p.thrust > 0.0 && p.stage >= 0; });
}

double Vessel::burn_time(double speed_change) const {
	double time = 0.0;
	for (const StageInfo &stage : stages()) {
		if (stage.speed_change >= speed_change && stage.speed_change > 0.0) {
			// The mass falls, so the second half of the fuel gives more speed.
			const double part = speed_change / stage.speed_change;
			return time + stage.duration * part * (1.0 + 0.12 * (1.0 - part));
		}
		time += stage.duration;
		speed_change -= stage.speed_change;
	}
	return time;
}

Vessel::Braking Vessel::brake(const System &system, const std::function<double(const Flight &)> &ground, double throttle) const {
	Braking out;
	double thrust = 0.0, flow = 0.0;
	for (const VesselPart &p : parts) {
		if (p.running && p.thrust > 0.0) {
			thrust += p.thrust * throttle;
			flow += p.thrust / p.exhaust_space * throttle;
		}
	}
	double heavy = mass().mass, fuel = fuel_of_engines();
	Flight f = flight;
	const Vec3 turning = system.spin(f.reference);
	for (int i = 0; i < 1200; ++i) {
		const Vec3 speed = f.motion.v - turning.cross(f.motion.r);
		const double fast = speed.length(), a = fuel > 0.0 ? thrust / heavy : 0.0;
		out.height = ground(f);
		if (out.height <= 0.0) {
			return out;
		}
		const double g = system.body(f.reference).mu / f.motion.r.length_squared();
		if (fast < 2.0 || (fast < 25.0 && speed.dot(f.motion.r) > 0.0)) {
			out.stops = true;
			return out;
		}
		const double dt = std::clamp(0.2 * fast / std::max(a + g, 0.1), 0.1, 2.0);
		const Vec3 push = speed * (-std::min(a, 0.9 * fast / dt) / fast);
		f = fly_step(system, f, dt, [&](const Flight &) { return push; });
		heavy -= flow * dt;
		fuel -= flow * dt;
		out.duration += dt;
	}
	return out;
}

double Vessel::braking_throttle(const System &system, const std::function<double(const Flight &)> &ground, double stop_height) const {
	const auto enough = [&](double throttle) {
		const Braking b = brake(system, ground, throttle);
		return b.stops && b.height >= stop_height;
	};
	if (!enough(1.0)) {
		return 1.1;
	}
	double low = 0.0, high = 1.0;
	for (int i = 0; i < 7; ++i) {
		const double middle = 0.5 * (low + high);
		(enough(middle) ? high : low) = middle;
	}
	return high;
}

constexpr double blunt_drag = 1.04; // Of a capsule with its heat shield first.

Vessel::Landing Vessel::landing(const System &system, const Air &air, const std::function<double(const Flight &)> &ground, double top, double brake_to) const {
	Landing out;
	const double mu = system.body(flight.reference).mu;
	Vessel last = *this;
	last.set_spin(Vec3());
	double springs = 0.0; // Separating backwards brakes a little more. That matters: 1 m/s is some kilometres.
	while (last.current_stage() > 0) {
		const Vec3 before = last.flight.motion.v;
		last.activate_stage();
		springs += (last.flight.motion.v - before).length();
	}
	double radius = 0.0, chute = 0.0;
	for (const VesselPart &p : last.parts) {
		radius = std::max(radius, p.radius);
		chute += p.chute;
	}
	// The shape is known if nothing falls off any more. It flies with its lower end first.
	const bool complete = current_stage() <= 0 && !wind.empty();
	const double area = complete ? std::abs(wind.at(Vec3(0, 1, 0)).force.y) : blunt_drag * pi * radius * radius, mass_left = last.mass().mass;
	Flight f = flight;
	Elements path = Elements::from_motion(f.motion, mu);
	if (brake_to > 0.0 && path.periapsis() > brake_to) {
		double least = 0.0, most = 1.0; // Part of the speed that remains.
		for (int i = 0; i < 40; ++i) {
			const double part = 0.5 * (least + most);
			(Elements::from_motion({ f.motion.r, f.motion.v * part }, mu).periapsis() > brake_to ? most : least) = part;
		}
		out.brakes = f.motion.v.length() * (1.0 - most);
		f.motion.v *= most;
	}
	f.motion.v -= f.motion.v.normalized() * springs;
	path = Elements::from_motion(f.motion, mu);
	if (path.periapsis() > top) {
		return out;
	}
	if (f.motion.r.length() > top) {
		// Falls exactly until the air begins.
		if (!path.is_closed() && path.true_anomaly > 0.0) {
			return out;
		}
		Elements entry = path;
		entry.true_anomaly = -std::acos(std::clamp((path.semi_latus_rectum / top - 1.0) / path.eccentricity, -1.0, 1.0));
		int hit = -1;
		f = fly(system, f, f.time + std::max(path.time_to_periapsis(mu) + entry.time_since_periapsis(mu), 0.0), {}, {}, &hit);
		if (hit >= 0 || f.reference != flight.reference) {
			out.lands = hit >= 0;
			out.flight = f;
			return out;
		}
	}
	double open = 0.0;
	for (int i = 0; i < 20000; ++i) {
		const double height = ground(f);
		if (height <= 0.5) {
			out.lands = true;
			break;
		}
		const AirState now = air(f);
		const Vec3 speed = f.motion.v - now.velocity;
		const double fast = speed.length(), dt = height > 3000.0 || fast > 100.0 ? 0.25 : 0.5;
		if (open > 0.0 || (now.density > 0.02 && fast < 260.0 && height < 2500.0)) {
			open = std::min(open + dt * 0.35, height > 700.0 ? std::max(0.35, open) : 1.0);
		}
		const double brakes = 0.5 * now.density * fast * (area * mach_factor(fast / std::max(now.sound, 1.0)) + chute * open * open) / mass_left;
		const Vec3 push = speed * -(brakes * dt > 1e-6 ? (1.0 - std::exp(-brakes * dt)) / dt : brakes);
		f = fly_step(system, f, dt, [&](const Flight &) { return push; });
	}
	out.flight = f;
	return out;
}

int Vessel::current_stage() const {
	int next = -1;
	for (const VesselPart &p : parts) {
		next = std::max(next, p.stage);
	}
	return next;
}

Vessel Vessel::split_at(int root) {
	const MassProperties before = mass();
	const Vec3 w = spin();
	std::vector<bool> falls(parts.size(), false);
	falls[root] = true;
	for (bool more = true; more;) {
		more = false;
		for (size_t k = 0; k < parts.size(); ++k) {
			if (!falls[k] && parts[k].parent >= 0 && falls[parts[k].parent]) {
				falls[k] = true;
				more = true;
			}
		}
	}
	Vessel lower;
	std::vector<VesselPart> kept;
	std::vector<int> number(parts.size(), -1);
	for (size_t k = 0; k < parts.size(); ++k) {
		std::vector<VesselPart> &list = falls[k] ? lower.parts : kept;
		number[k] = static_cast<int>(list.size());
		list.push_back(parts[k]);
	}
	for (size_t k = 0; k < parts.size(); ++k) {
		VesselPart &p = falls[k] ? lower.parts[number[k]] : kept[number[k]];
		p.parent = static_cast<int>(k) == root || p.parent < 0 ? -1 : number[p.parent];
	}
	parts = std::move(kept);
	const auto place = [&](Vessel &v) {
		const Vec3 beside = q * (v.mass().center - before.center);
		const Vec3 r = flight.motion.r + beside, speed = flight.motion.v + w.cross(beside);
		v.q = q;
		v.flight = flight;
		v.flight.motion = { r, speed };
	};
	const Flight old = flight;
	place(lower);
	flight = old;
	const Vec3 beside = q * (mass().center - before.center);
	lower.set_spin(w);
	flight.motion.r += beside;
	flight.motion.v += w.cross(beside);
	set_spin(w);
	holding = false;
	return lower;
}

std::vector<Vessel> Vessel::activate_stage() {
	std::vector<Vessel> fallen;
	const int stage = current_stage();
	if (stage < 0) {
		return fallen;
	}
	for (bool more = true; more;) {
		more = false;
		for (size_t i = 0; i < parts.size(); ++i) {
			VesselPart &p = parts[i];
			if (p.stage != stage) {
				continue;
			}
			p.stage = -1;
			more = true;
			p.running = p.thrust > 0.0;
			p.chute_armed = p.chute > 0.0;
			if (p.splits && p.parent >= 0) {
				Vessel lower = split_at(static_cast<int>(i));
				// Springs push both halves apart, equally strong.
				const VesselPart &splitter = lower.parts[0].splits ? lower.parts[0] : *std::find_if(lower.parts.begin(), lower.parts.end(), [](const VesselPart &x) { return x.parent < 0; });
				const Vec3 push = q * splitter.eject.normalized() * (-splitter.eject_speed * std::min(mass().mass, lower.mass().mass));
				flight.motion.v += push * (1.0 / mass().mass);
				lower.flight.motion.v -= push * (1.0 / lower.mass().mass);
				for (VesselPart &off : lower.parts) {
					off.running = false;
					off.stage = -1;
				}
				fallen.push_back(std::move(lower));
				break; // The list has changed.
			}
		}
	}
	return fallen;
}

bool Vessel::next_stage_is_due() const {
	const int stage = current_stage();
	if (stage < 0) {
		return false;
	}
	// Everything that would fall off.
	std::vector<bool> falls(parts.size(), false);
	bool brings_engine = false;
	for (size_t i = 0; i < parts.size(); ++i) {
		falls[i] = parts[i].stage == stage && parts[i].splits;
		brings_engine = brings_engine || (parts[i].stage == stage && parts[i].thrust > 0.0);
	}
	for (bool more = true; more;) {
		more = false;
		for (size_t i = 0; i < parts.size(); ++i) {
			if (!falls[i] && parts[i].parent >= 0 && falls[parts[i].parent]) {
				falls[i] = true;
				more = true;
			}
		}
	}
	if (!has_thrust()) {
		return brings_engine;
	}
	bool burnt_out = false;
	for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
		if (!falls[i] || parts[i].thrust <= 0.0 || !parts[i].running) {
			continue;
		}
		double fuel = 0.0;
		for (const int tank : reachable_tanks(i)) {
			fuel += parts[tank].fuel;
		}
		if (fuel > 0.0) {
			return false;
		}
		burnt_out = true;
	}
	return burnt_out;
}

std::vector<Vessel::StageInfo> Vessel::stages() const {
	std::vector<StageInfo> out;
	Vessel copy = *this;
	StageInfo info;
	info.stage = copy.current_stage() + 1;
	info.mass = copy.mass().mass;
	for (int round = 0; round < 400; ++round) {
		// Engines that burn, and how long the tanks of each of them last.
		double thrust = 0.0, thrust_ground = 0.0, flow = 0.0, shortest = HUGE_VAL;
		std::vector<double> drain(copy.parts.size(), 0.0);
		for (int i = 0; i < static_cast<int>(copy.parts.size()); ++i) {
			const VesselPart &p = copy.parts[i];
			if (!p.running || p.thrust <= 0.0) {
				continue;
			}
			const std::vector<int> tanks = copy.reachable_tanks(i);
			double fuel = 0.0;
			for (const int tank : tanks) {
				fuel += copy.parts[tank].fuel;
			}
			if (fuel <= 1e-6) {
				continue;
			}
			thrust += p.thrust;
			thrust_ground += p.thrust * p.exhaust_ground / p.exhaust_space;
			flow += p.thrust / p.exhaust_space;
			for (const int tank : tanks) {
				drain[tank] += p.thrust / p.exhaust_space * copy.parts[tank].fuel / fuel;
			}
		}
		const bool due = copy.next_stage_is_due();
		if (thrust > 0.0 && !due) {
			for (size_t i = 0; i < drain.size(); ++i) {
				if (drain[i] > 0.0) {
					shortest = std::min(shortest, copy.parts[i].fuel / drain[i]);
				}
			}
			if (info.duration == 0.0) {
				info.thrust_space = thrust;
				info.thrust_ground = thrust_ground;
			}
			const double before = copy.mass().mass;
			for (size_t i = 0; i < drain.size(); ++i) {
				copy.parts[i].fuel = std::max(copy.parts[i].fuel - drain[i] * shortest, 0.0);
				copy.parts[i].fuel = copy.parts[i].fuel < 1e-4 ? 0.0 : copy.parts[i].fuel;
			}
			info.speed_change += thrust / flow * std::log(before / copy.mass().mass);
			info.duration += shortest;
			continue;
		}
		out.push_back(info);
		if (copy.current_stage() < 0) {
			break;
		}
		info = StageInfo();
		info.stage = copy.current_stage();
		copy.activate_stage();
		info.mass = copy.mass().mass;
	}
	return out;
}

double Vessel::air_center(double angle) const {
	if (wind.empty()) {
		return NAN;
	}
	double side = 0.0, turning = 0.0;
	// Flies upwards, a little to the side; from both directions and both sides, because shapes are not round.
	for (const Vec3 &way : { Vec3(1, 0, 0), Vec3(-1, 0, 0), Vec3(0, 0, 1), Vec3(0, 0, -1) }) {
		const Vec3 speed = Vec3(0, std::cos(angle), 0) + way * std::sin(angle);
		Vec3 force, torque;
		const WindForce f = wind.at(speed * -1.0);
		force += f.force;
		torque += f.torque;
		for (const VesselPart &p : parts) {
			for (const Fin &fin : p.fins) {
				const double lift = 3.2 * std::asin(std::clamp(speed.dot(fin.normal), -1.0, 1.0)) * fin.area;
				force += fin.normal * -lift;
				torque += fin.at.cross(fin.normal * -lift);
			}
		}
		// Only the push from the side turns the vessel: torque = r x F.
		const double push = -force.dot(way);
		side += push;
		turning += -torque.dot(Vec3(0, 1, 0).cross(way));
	}
	return side > 1e-6 ? turning / side : NAN;
}

} // namespace ign
