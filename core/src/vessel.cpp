#include "ign/vessel.hpp"

#include <algorithm>
#include <array>
#include <map>

namespace ign {

MassProperties Vessel::mass() const {
	std::vector<MassPart> list;
	list.reserve(parts.size());
	for (const VesselPart &p : parts) {
		const double m = p.dry_mass + p.fuel + p.gas;
		const Mat3 turn = p.turn.matrix();
		list.push_back({ m, p.center, turn * cylinder_inertia(m, p.radius, p.height) * turn.transposed() });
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
			const bool child = parts[k].parent == i && !parts[k].splits && !is_docked(k), parent = parts[i].parent == k && !parts[i].splits && !is_docked(i);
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
			if (parts[i].turbojet && inlet(i, 0.0).supply == 0.0) {
				continue;
			}
			for (const int tank : reachable_tanks(i)) {
				if (parts[tank].fuel > 0.0) {
					return true;
				}
			}
		}
	}
	return false;
}

double Vessel::fuel_of_engines(bool rockets_only) const {
	std::vector<bool> counted(parts.size(), false);
	double sum = 0.0;
	for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
		if (parts[i].running && !(rockets_only && parts[i].is_air_breathing())) {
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

Vec3 Vessel::wanted_torque(const Controls &controls, const MassProperties &m, const Vec3 &w, const Vec3 &strength, bool aircraft) {
	const Vec3 spin = q.conjugate() * w;
	const Mat3 &i = m.inertia;
	const double inertia[3] = { i.row[0].x, i.row[1].y, i.row[2].z };
	const double strong[3] = { strength.x, strength.y, strength.z };
	const double turn[3] = { std::clamp(controls.turn.x, -1.0, 1.0), std::clamp(controls.turn.y, -1.0, 1.0), std::clamp(controls.turn.z, -1.0, 1.0) };
	const bool steered = controls.turn.length_squared() > 1e-6;
	if (controls.hold == Controls::Hold::Off) {
		if (aircraft) {
			holding = false;
		}
		return { turn[0] * strong[0], turn[1] * strong[1], turn[2] * strong[2] };
	}
	Vec3 error; // Rotation still to do, axes of the vessel.
	const bool assist = aircraft && controls.hold == Controls::Hold::Attitude;
	const auto manual = [&](int axis) {
		return steered && (!assist || std::abs(turn[axis]) > 1e-3);
	};
	if (assist) {
		// A plane may never slow below the spacecraft capture threshold.
		// Hold now, yielding just the axes the pilot is steering.
		if (!holding) {
			held = q;
			holding = true;
		}
		Quat d = q.conjugate() * held;
		if (steered) {
			// Project out only the commanded components. Renormalising the
			// quaternion avoids bleeding off the other errors on each sample.
			d.x = manual(0) ? 0.0 : d.x;
			d.y = manual(1) ? 0.0 : d.y;
			d.z = manual(2) ? 0.0 : d.z;
			d = d.w * d.w + d.vector().length_squared() > 1e-12 ? d.normalized() : Quat();
			held = (q * d).normalized();
		}
		error = d.vector() * (d.w < 0.0 ? -2.0 : 2.0);
	} else if (steered) {
		holding = false;
	} else if (controls.hold == Controls::Hold::Direction) {
		const Vec3 aim = q.conjugate() * controls.direction.normalized();
		const Vec3 pointer = controls.pointer.normalized();
		const Vec3 axis = pointer.cross(aim);
		const double sine = axis.length(), cosine = pointer.dot(aim);
		const double angle = std::atan2(sine, cosine);
		error = (sine > 1e-9 ? axis * (1.0 / sine) : pointer.any_perpendicular().normalized()) * (sine > 1e-9 || cosine < 0.0 ? angle : 0.0);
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
		if (manual(k)) {
			rate = turn[k] * (k == 1 ? 1.4 : 0.7);
		} else {
			// Fast while far away, and slow enough to stop in time.
			const double far = std::abs(errors[k]);
			rate = std::min({ (assist ? 3.0 : 1.6) * far, std::sqrt(1.0 * most * far), k == 1 ? 1.4 : 0.7 });
			rate = errors[k] < 0.0 ? -rate : rate;
		}
		const double gain = assist && !manual(k) ? 12.0 : 6.0;
		out[k] = std::clamp((rate - spins[k]) * gain * inertia[k], -strong[k], strong[k]);
	}
	return { out[0], out[1], out[2] };
}

// Assign only the requested axes. Determine the sign from the actual moment
// arm, including on a canard, inverted mounting or a reflected half-wing.
Vec3 Fin::mix(const Vec3 &center) const {
	const Vec3 arm = (at - center).cross(normal);
	const auto sign = [](double v) { return std::abs(v) < 1e-6 ? 0.0 : std::copysign(1.0, v); };
	return { role == Elevator || role == Elevon ? sign(arm.x) : 0.0,
		role == Aileron || role == Elevon ? sign(arm.y) : 0.0, role == Rudder ? sign(arm.z) : 0.0 };
}

double Fin::command(const Vec3 &center, const Vec3 &turn) const {
	return std::clamp(steer * mix(center).dot(turn) + trim, -steer, steer);
}

void Fin::step(double target, double dt) {
	if (role == Automatic || steer <= 0.0 || dt <= 0.0 || target == deflection) {
		return;
	}
	// Seconds per nominal throw. Trim shifts the neutral point, not the motor speed.
	struct Travel {
		double outward, returning;
	};
	static constexpr Travel times[] = {
		{ 0, 0 }, // Automatic rocket fins are not hinged.
		{ 0.20, 0.045 }, // Aileron
		{ 0.25, 0.065 }, // Elevator
		{ 0.30, 0.070 }, // Rudder
		{ 0.22, 0.040 }, // Elevon
	};
	const Travel &time = times[role];
	target = std::clamp(target, -steer, steer);
	const double neutral = std::clamp(trim, -steer, steer);
	if ((target - deflection) * (neutral - deflection) > 0.0) {
		// Stop at a partial target, or spend only the time needed to reach
		// neutral before using the outward rate on the opposite side.
		const double stop = std::clamp(target, std::min(deflection, neutral), std::max(deflection, neutral));
		// An opposing command should arrest the old input faster than a key release.
		const double return_time = (target - neutral) * (deflection - neutral) < 0.0 ? 0.020 : time.returning;
		const double returning = std::abs(stop - deflection) * return_time / steer;
		if (dt < returning) {
			deflection += std::copysign(steer * dt / return_time, stop - deflection);
			return;
		}
		deflection = stop;
		dt -= returning;
	}
	const double limit = steer * dt / time.outward;
	deflection = std::clamp(target, deflection - limit, deflection + limit);
}

namespace {

// The forward part's bottom socket must coincide with the rear part's top.
// Work in vessel coordinates, not the scene graph (flattened after docking).
bool axial_joint(const VesselPart &forward, const VesselPart &rear) {
	const Vec3 axis = forward.turn * Vec3(0, 1, 0);
	const Vec3 nose = rear.turn * Vec3(0, 1, 0);
	const Vec3 gap = forward.center - axis * (0.5 * forward.height) - (rear.center + nose * (0.5 * rear.height));
	return forward.member == rear.member && axis.dot(nose) > 0.999 && gap.length() < 0.05;
}

} // namespace

int Vessel::intake_owner(int intake) const {
	if (intake < 0 || intake >= static_cast<int>(parts.size()) || parts[intake].intake == VesselPart::None ||
			parts[intake].wall_intake()) {
		return -1;
	}
	const auto &duct = parts[intake];
	for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
		const auto &motor = parts[i];
		if (motor.turbojet && (duct.parent == i || motor.parent == intake) && axial_joint(duct, motor)) {
			return i;
		}
	}
	return -1;
}

bool Vessel::open_intake(int intake) const {
	if (intake < 0 || intake >= static_cast<int>(parts.size()) || parts[intake].intake == VesselPart::None) {
		return false;
	}
	const auto &duct = parts[intake];
	bool shared = false;
	for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
		const auto &motor = parts[i];
		if (!motor.turbojet || motor.member != duct.member) {
			continue;
		}
		if (!duct.wall_intake() && (duct.parent == i || motor.parent == intake)) {
			return axial_joint(duct, motor);
		}
		shared = true;
	}
	return shared;
}

int Vessel::exhaust_extension(int engine) const {
	if (engine < 0 || engine >= static_cast<int>(parts.size()) || !parts[engine].turbojet) {
		return -1;
	}
	for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
		const auto &child = parts[i];
		if (child.parent == engine && child.afterburner && axial_joint(parts[engine], child)) {
			return i;
		}
	}
	return -1;
}

bool Vessel::has_reheat(int engine) const { return exhaust_extension(engine) >= 0; }

// Each running jet needs one unit. Re-evaluate connections after separation or docking.
Vessel::Inlet Vessel::inlet(int engine, double mach) const {
	const auto &jet = parts[engine];
	if (!jet.turbojet || !jet.running) {
		return {};
	}
	const auto recovery = [mach](VesselPart::Intake kind) {
		const double ram = std::min(mach * mach, 1.44);
		if (kind == VesselPart::Recessed) {
			// SI-3: full static power, limited ram rise and early transonic losses.
			return (1.0 + 0.24 * std::min(ram, 1.0)) * std::clamp((1.6 - mach) / 0.6, 0.0, 1.0);
		}
		if (kind == VesselPart::Ramp) {
			// SI-2: match the automatic plate's smooth 1.0–2.2 Mach stroke.
			const double t = std::clamp((mach - 1.0) / 1.2, 0.0, 1.0);
			const double ramp = t * t * (3.0 - 2.0 * t);
			return (0.94 + 0.45 * ram + 0.16 * ramp) * std::clamp((3.0 - mach) / 0.8, 0.0, 1.0);
		}
		if (kind == VesselPart::Fixed) {
			return (0.95 + 0.48 * ram) * std::clamp((2.8 - mach) / 0.9, 0.0, 1.0);
		}
		if (kind == VesselPart::Adjustable) {
			// Compressor bypass progressively takes over as the spike travels aft.
			const double bypass = std::clamp((mach - 1.2) / 1.0, 0.0, 1.0);
			return (0.90 + 0.46 * ram + 0.20 * bypass) * std::clamp((3.6 - mach) / 0.8, 0.0, 1.0);
		}
		return (1.0 + 0.42 * ram) * std::clamp((2.2 - mach) / 0.6, 0.0, 1.0);
	};
	int demand = 0;
	double capacity = 0.0, total = 0.0, adjustable = 0.0;
	bool fitted = false, integral = false;
	for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
		const auto &p = parts[i];
		if (p.member != jet.member) {
			continue;
		}
		integral |= p.integral_intakes;
		if (p.turbojet && p.running) {
			++demand;
		}
		if (p.intake == VesselPart::None) {
			continue;
		}
		fitted = true;
		const int owner = intake_owner(i);
		if (owner >= 0) {
			// Dedicated nose ducts cannot be borrowed when their motor stops.
			if (owner == engine) {
				return { recovery(p.intake), 1.0, p.intake == VesselPart::Adjustable ? 1.0 : 0.0 };
			}
			if (parts[owner].running) {
				--demand;
			}
			continue;
		}
		if (!open_intake(i)) {
			continue; // A failed axial joint is not a wall-mounted supply.
		}
		const double units = p.intake_capacity();
		capacity += units;
		total += units * recovery(p.intake);
		if (p.intake == VesselPart::Adjustable) {
			adjustable += units;
		}
	}
	if (!fitted && integral) {
		return { recovery(VesselPart::Standard), 1.0, 0.0 };
	}
	// Shortage scales both thrust and fuel. Surplus averages the recovery
	// curves by available capacity, never multiplying rated engine power.
	const double divisor = std::max(capacity, double(std::max(1, demand)));
	return { total / divisor, capacity / divisor, adjustable / divisor };
}

double Vessel::flight_air_supply(const AirState &air, double forward) const {
	int jets = 0;
	double supplied = 0.0;
	for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
		const auto &p = parts[i];
		// Reuse the motor's atmospheric gates. A high-Mach recovery cutoff is
		// not a hardware shortage: supply is independent of the recovery curve.
		if (!p.turbojet || !p.running || p.engine_output(air, forward, 1.0, false, 1.0).thrust <= 0.0) {
			continue;
		}
		const auto tanks = reachable_tanks(i);
		if (std::any_of(tanks.begin(), tanks.end(), [&](int tank) { return parts[tank].fuel > 0.0; })) {
			++jets;
			supplied += inlet(i, 0.0).supply;
		}
	}
	return jets ? supplied / jets : 1.0;
}

VesselPart::Output Vessel::engine_output(int engine, const AirState &air, double forward, double throttle, bool boost) const {
	const auto &part = parts[engine];
	const double mach = std::max(0.0, forward) / std::max(1.0, air.sound);
	const double recovery = part.turbojet && part.running ? inlet(engine, mach).recovery : 1.0;
	return part.engine_output(air, forward, throttle, boost && has_reheat(engine), recovery);
}

VesselPart::Output VesselPart::engine_output(const AirState &air, double forward, double throttle, bool use_reheat, double recovery) const {
	if (!running || afterburner || thrust <= 0.0 || exhaust_space <= 0.0) {
		return {};
	}
	throttle = solid && !is_air_breathing() ? 1.0 : std::clamp(throttle, 0.0, 1.0);
	const double full = thrust / exhaust_space;
	if (turbojet) {
		if (air.underwater || air.density <= 0.02 || air.height >= 25000.0 || forward <= -80.0 || throttle <= 0.0) {
			return {};
		}
		const double inlet = std::min(1.0, 1.0 + forward / 80.0) * recovery;
		const double power = throttle * std::min(air.density / 1.225, 1.0) * inlet;
		const bool wet = use_reheat && throttle >= reheat_throttle && power > 0.0;
		return { thrust * power * (wet ? 1.55 : 1.0), full * power * (wet ? 2.4 : 1.0), wet };
	}
	if (propeller) {
		if (air.underwater || air.density <= 0.0 || forward >= 130.0) {
			return {};
		}
		// A fixed-pitch prop loses pull as the air catches up with it. Backwards
		// flight gives at most static thrust. Fuel follows power, not useful pull.
		const double x = std::max(forward, 0.0) / 130.0;
		const double pull = (1.0 - x) * (1.0 - x) * (1.0 + 2.0 * x);
		const double power = throttle * std::min(air.density / 1.225, 1.0);
		return { thrust * power * pull, full * power };
	}
	const double exhaust = exhaust_space + (exhaust_ground - exhaust_space) * air.pressure;
	return { std::max(full * exhaust, 0.0) * throttle, full * throttle };
}

void Airbrake::step(bool held, double dt) {
	if (panels.empty() || dt <= 0.0) {
		return;
	}
	constexpr double extend_time = 1.0, retract_time = 1.5;
	extension += held ? dt / extend_time : -dt / retract_time;
	// Land exactly on the stops even after many fractional ticks.
	if (extension >= 1.0 - 1e-12) {
		extension = 1.0;
	} else if (extension <= 1e-12) {
		extension = 0.0;
	}
}

double BrakeChute::inflation() const {
	if (state == Open) {
		return 1.0;
	}
	// Extract the bag for 0.2 s, then ease the canopy radius out over 0.8 s.
	const double t = state == Opening ? std::clamp((progress - 0.2) / 0.8, 0.0, 1.0) : 0.0;
	return t * t * (3.0 - 2.0 * t);
}

void BrakeChute::step(double dt) {
	if ((state != Opening && state != Repacking) || dt <= 0.0) {
		return;
	}
	progress += dt; // Both sequences take one second, independent of frame rate.
	if (progress >= 1.0 - 1e-10) {
		state = state == Opening ? Open : Ready;
		progress = state == Open ? 1.0 : 0.0;
	}
}

void BrakeChute::begin_repack() {
	if (state == Opening || state == Open || state == Spent) {
		state = Repacking;
		progress = 0.0;
	}
}

bool Vessel::set_brake_chutes(bool deploy) {
	bool changed = false;
	for (VesselPart &p : parts) {
		BrakeChute &b = p.brake_chute;
		if (b.area <= 0.0) {
			continue;
		}
		if (deploy ? b.state == BrakeChute::Ready : (b.state == BrakeChute::Opening || b.state == BrakeChute::Open)) {
			b.state = deploy ? BrakeChute::Opening : BrakeChute::Spent;
			b.progress = 0.0;
			changed = true;
		}
	}
	return changed;
}

void Vessel::set_surface_pose(const Vec3 &center, const Vec3 &turn) {
	for (auto &part : parts) {
		for (auto &fin : part.fins) {
			if (fin.role != Fin::Automatic) {
				fin.deflection = fin.command(center, turn);
			}
		}
	}
}

Vessel::Forces Vessel::forces(const AirState &air, const Controls &controls, const MassProperties &m, double dt, double surface_dt) {
	Forces out;
	const Quat to_vessel = q.conjugate();
	const Vec3 w = q * spin_of(m, to_vessel * momentum);
	const Vec3 spin = to_vessel * w;
	const Vec3 speed = to_vessel * (flight.motion.v - air.velocity); // Of the centre of mass, relative to the air.
	const double fast = speed.length();
	out.pressure = 0.5 * air.density * fast * fast;
	out.mach = fast / std::max(air.sound, 1.0);

	// How strong each way of steering is.
	Vec3 strength;
	struct Burning {
		int part;
		double thrust;
	};
	std::vector<Burning> burning;
	for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
		VesselPart &p = parts[i];
		strength += Vec3(1, 1, 1) * p.wheel_torque;
		p.burns = p.reheat = false;
		const auto engine = engine_output(i, air, speed.y, controls.throttle, controls.afterburner);
		if (engine.flow <= 0.0) {
			continue;
		}
		for (const int tank : reachable_tanks(i)) {
			if (parts[tank].fuel > 0.0) {
				p.burns = true;
				break;
			}
		}
		if (!p.burns) {
			continue;
		}
		p.reheat = engine.reheat;
		burning.push_back({ i, engine.thrust });
		out.flow += engine.flow;
		if (!p.is_air_breathing()) {
			const double arm = std::abs(m.center.y - p.nozzle.y);
			strength += Vec3(1, 0, 1) * (engine.thrust * std::sin(p.gimbal) * arm);
		}
	}
	bool hinged = false;
	constexpr double lift_slope = 3.2; // Per radian, for the short wings of rockets.
	for (const VesselPart &p : parts) {
		for (const Fin &fin : p.fins) {
			const Vec3 lever = (fin.at - m.center).cross(fin.normal);
			const double push = out.pressure * fin.area * lift_slope * fin.steer;
			if (fin.role == Fin::Automatic) {
				strength += Vec3(std::abs(lever.x), std::abs(lever.y), std::abs(lever.z)) * push;
			} else {
				hinged = true;
				const Vec3 mix = fin.mix(m.center);
				const double effective = std::abs(fin.axis.cross(fin.normal).y);
				strength += Vec3(lever.x * mix.x, lever.y * mix.y, lever.z * mix.z) * (push * effective);
			}
		}
	}
	// The gas only helps where the rest is too weak.
	Vec3 by_gas;
	const bool uses_gas = controls.jets && gas() > 0.0;
	if (uses_gas) {
		for (const VesselPart &p : parts) {
			for (const Jet &jet : p.jets) {
				const Vec3 lever = (jet.at - m.center).cross(jet.push);
				by_gas += Vec3(std::abs(lever.x), std::abs(lever.y), std::abs(lever.z)) * 0.4;
			}
		}
	}
	const Vec3 available = strength + by_gas;
	Vec3 torque = wanted_torque(controls, m, w, available, hinged && out.pressure > 1e-6);
	constexpr double approach = 4200.0, transition = 8000.0; // Pa
	if (controls.jet_stick && out.pressure > 0.0 && controls.turn.length_squared() > 0.0) {
		// Blend into direct surface control independently on each commanded axis.
		// At centre, keep the original ATT servo, including its rate damping.
		const auto manual = [&](double &axis, double authority, double input, double pressure, double travel, double damping) {
			if (input == 0.0 || pressure <= approach) {
				return;
			}
			const double excess = pressure - approach;
			const double fade = std::min(excess / transition, 1.0);
			const double stick = std::clamp(input, -1.0, 1.0);
			const double weight = controls.hold == Controls::Hold::Off ? 1.0 : std::abs(stick);
			const double command = stick * travel / (travel + excess) / (1.0 + damping * damping);
			axis += fade * weight * (command * authority - axis);
		};
		// Speed times pitch rate approximates normal acceleration in a steady pull.
		// Soften sustained turns, never the input that reverses one. Not a hard g cap.
		const double pull = spin.x * controls.turn.x > 0.0 ? fast * spin.x / (9.0 * standard_gravity) : 0.0;
		manual(torque.x, available.x, controls.turn.x, out.pressure, 14000.0, pull);
		// In thin air, aerodynamic rate damping weakens at the same dynamic pressure.
		// Schedule lateral travel with a reference density floor (kg/m³) only;
		// forces and available torque still use the actual atmosphere.
		const double lateral = std::max(out.pressure, 0.5 * 0.75 * fast * fast);
		// Half the scheduled travel at 1.6 rad/s roll or 0.32 rad/s yaw.
		const double roll = spin.y * controls.turn.y > 0.0 ? spin.y / 1.6 : 0.0;
		manual(torque.y, available.y, controls.turn.y, lateral, 18000.0, roll);
		const double yaw = spin.z * controls.turn.z > 0.0 ? spin.z / 0.32 : 0.0;
		manual(torque.z, available.z, controls.turn.z, lateral, 13000.0, yaw);
		// Rudder-induced sideslip can also roll the wings. Use aileron authority
		// to damp that rate while on the pedals; yield to deliberate bank input.
		const double pedals = std::min(std::abs(controls.turn.z), 1.0);
		const double free_roll = 1.0 - std::min(std::abs(controls.turn.y), 1.0);
		const double counter = std::clamp(spin.y * 0.15, -0.15, 0.15);
		const double fade = std::clamp((lateral - approach) / transition, 0.0, 1.0);
		torque.y -= fade * pedals * free_roll * counter * strength.y;
	}
	const auto share = [](double wanted, double strong) { return strong > 0.0 ? std::clamp(wanted / strong, -1.0, 1.0) : 0.0; };
	const Vec3 part_of(share(torque.x, strength.x), share(torque.y, strength.y), share(torque.z, strength.z));

	// Mix and limit the target first. Both lift and the rendered hinge use
	// the same actual angle, even when a command reverses during travel.
	if (surface_dt > 0.0) {
		const Vec3 &input = out.pressure > 1e-6 ? part_of : controls.turn;
		for (auto &part : parts) {
			for (auto &fin : part.fins) {
				if (fin.role != Fin::Automatic) {
					fin.step(fin.command(m.center, input), surface_dt);
				}
			}
		}
	}

	const auto add = [&](const Vec3 &force, const Vec3 &at) {
		out.force += force;
		out.torque += (at - m.center).cross(force);
	};
	double wheels = 0.0;
	Vec3 brake_force, brake_torque;
	double brake_power = 0.0;
	// Chutes and panels see the air at their own attachment or pressure centre.
	// A spinning vehicle can have local flow even with zero speed at its centre.
	const auto brake = [&](const Vec3 &at, double area) {
		const Vec3 arm = at - m.center;
		const Vec3 local = speed + spin.cross(arm);
		const Vec3 pull = local * (-0.5 * air.density * area * local.length());
		brake_force += pull;
		brake_torque += arm.cross(pull);
		brake_power -= local.dot(pull);
	};
	for (const VesselPart &p : parts) {
		out.torque += part_of * p.wheel_torque;
		wheels += p.wheel_torque;
		if (air.density <= 0.0 || air.underwater) {
			continue;
		}
		const BrakeChute &b = p.brake_chute;
		if (b.area > 0.0) {
			const double radius = b.inflation();
			if (radius > 0.0) {
				brake(b.at, b.area * radius * radius);
			}
		}
		const Airbrake &a = p.airbrake;
		if (a.extension > 0.0 && !a.panels.empty()) {
			const double angle = a.extension * a.travel;
			const double sine = std::sin(angle), cosine = std::cos(angle);
			for (const auto &panel : a.panels) {
				brake(panel.hinge + panel.arm * cosine + panel.lift * sine, a.area * sine);
			}
		}
	}
	if (brake_power > 0.0) {
		// Limit only an oversized impulse (light debris or many brakes). Stop at
		// the minimum kinetic energy along the combined linear/angular impulse.
		const double rate = brake_force.length_squared() / std::max(m.mass, 1e-9) + brake_torque.dot(m.inertia.inverse() * brake_torque);
		const double scale = dt * rate > brake_power ? brake_power / (dt * rate) : 1.0;
		out.force += brake_force * scale;
		out.torque += brake_torque * scale;
	}
	jets_open.clear();
	if (uses_gas) {
		const Vec3 missing(torque.x - part_of.x * strength.x, torque.y - part_of.y * strength.y, torque.z - part_of.z * strength.z);
		const bool turns = std::abs(missing.x) > 0.03 * by_gas.x || std::abs(missing.y) > 0.03 * by_gas.y || std::abs(missing.z) > 0.03 * by_gas.z;
		if (turns || controls.push.length_squared() > 1e-10) {
			// Wheels hold the attitude against a push that does not go through the centre of mass.
			const bool holds = controls.hold != Controls::Hold::Off;
			const Vec3 slack = holds ? Vec3(wheels * 0.6, wheels * 0.6, wheels * 0.6) : Vec3();
			choose_jets(m, controls.push * m.mass, turns ? missing : Vec3(), slack);
			Vec3 turned;
			size_t k = 0;
			for (const VesselPart &p : parts) {
				for (const Jet &jet : p.jets) {
					const Vec3 push = jet.push * jets_open[k++];
					add(push, jet.at);
					turned += (jet.at - m.center).cross(push);
					out.push += push;
				}
			}
			const Vec3 wrong = turned - (turns ? missing : Vec3());
			out.torque -= Vec3(std::clamp(wrong.x, -slack.x, slack.x), std::clamp(wrong.y, -slack.y, slack.y), std::clamp(wrong.z, -slack.z, slack.z));
		}
	}
	for (const Burning &b : burning) {
		// The nozzle swings: a push to the side below the centre of mass turns the nose the other way.
		const VesselPart &p = parts[b.part];
		const double side = p.nozzle.y < m.center.y ? 1.0 : -1.0;
		const double gimbal = p.is_air_breathing() ? 0.0 : p.gimbal;
		const double tilt_x = part_of.z * gimbal * side, tilt_z = -part_of.x * gimbal * side;
		const Vec3 way = Vec3(std::sin(tilt_x), std::cos(tilt_x) * std::cos(tilt_z), std::sin(tilt_z));
		add(way * b.thrust, p.nozzle);
		out.push += way * b.thrust;
		out.thrust += b.thrust;
		if (p.turbojet) {
			out.jet_thrust += b.thrust;
		} else if (!p.is_air_breathing()) {
			out.rocket_thrust += b.thrust;
		}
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
		// Game coefficients, not a nozzle flow simulation. The wind mesh already
		// accounts for the engine jacket, but not the openings or rolled lips.
		const auto opening_drag = [&](const VesselPart &part, double duct_cd, bool inlet) {
			const Vec3 axis = part.turn * Vec3(0, 1, 0);
			const double axial = std::min(1.0, std::abs(flow.dot(axis)));
			const double mouth = part.mouth_radius > 0.0 ? part.mouth_radius : part.radius;
			const double lip = std::max(mouth, part.lip_radius);
			const double rim = lip * lip - mouth * mouth;
			const double end_area = (duct_cd * mouth * mouth + 0.08 * rim) * axial * axial;
			// Only intake housings are omitted entirely from the mesh. Retain their side loss.
			const double side_area = inlet ? 0.5 * part.radius * part.radius * (1.0 - axial) : 0.0;
			const Vec3 at = inlet ? part.center : part.center - axis * (0.5 * part.height);
			add(flow * (out.pressure * mach_factor(out.mach) * pi * (end_area + side_area)), at);
		};
		for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
			const VesselPart &p = parts[i];
			if (p.intake != VesselPart::None && open_intake(i)) {
				// The projected opening sets the area; don't scale by supply again.
				double cd = 0.035;
				if (p.intake == VesselPart::Adjustable) {
					cd = 0.048;
				} else if (p.intake == VesselPart::Fixed || p.intake == VesselPart::Ramp) {
					cd = 0.041;
				}
				opening_drag(p, cd, true);
			}
			if (p.turbojet) {
				// One exposed exhaust per motor, regardless of whether reheat is lit.
				const int extension = exhaust_extension(i);
				opening_drag(extension >= 0 ? parts[extension] : p, 0.020, false);
			}
			for (const Fin &fin : p.fins) {
				Vec3 at = fin.at, normal = fin.normal;
				if (fin.role != Fin::Automatic && fin.deflection != 0.0) {
					const Quat rotation = Quat::from_axis_angle(fin.axis, fin.deflection);
					normal = rotation * normal;
					at = fin.hinge + rotation * (at - fin.hinge);
				}
				const Vec3 lever = at - m.center;
				const Vec3 v = speed + spin.cross(lever);
				const double fin_speed = v.length();
				if (fin_speed < 0.1) {
					continue;
				}
				const Vec3 turns = lever.cross(fin.normal); // Around which axes this fin can turn the vessel.
				const double steer = fin.role == Fin::Automatic ? fin.steer * std::clamp(part_of.dot(turns.normalized()) * 1.3, -1.0, 1.0) : 0.0;
				const double angle = std::asin(std::clamp(v.dot(normal) / fin_speed, -1.0, 1.0)) - steer;
				// Lift grows with the angle until the flow breaks away.
				const double most = 0.35;
				const double lift = std::abs(angle) < most ? lift_slope * angle : (angle < 0.0 ? -1.0 : 1.0) * std::max(lift_slope * most * (1.0 - 0.8 * (std::abs(angle) - most)), 0.6);
				add(normal * (-0.5 * air.density * fin_speed * fin_speed * fin.area * lift), at);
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

void Vessel::update_temperatures(const AirState &air, double dt) {
	if (dt <= 0.0) {
		return;
	}
	constexpr double ambient = 293.15, space = 230.0; // K. Effective background, not a solar model.
	constexpr double sigma = 5.670374419e-8; // W/(m² K⁴)
	const double density = std::max(air.density, 0.0);
	const double air_factor = std::sqrt(density / 1.225);
	const double background = space + (ambient - space) * std::min(1.0, 2.0 * air_factor);
	const Vec3 flow = q.conjugate() * (air.velocity - flight.motion.v);
	const double speed = density > 0.0 && !air.underwater ? flow.length() : 0.0;
	const auto exposed = speed > 1.0 ? wind.exposed_areas(flow) : std::vector<double>();
	// Game-scale recovery temperature and heat transfer. At ambient temperature
	// the input is proportional to sqrt(density) * speed³, capped by the kinetic
	// power of the intercepted air in the very thin upper atmosphere.
	const double recovery = ambient + 0.0005 * speed * speed;
	const double transfer = speed * std::min(0.9 * air_factor, 1000.0 * density);
	for (size_t i = 0; i < parts.size(); ++i) {
		VesselPart &p = parts[i];
		const double skin = p.skin_area > 0.0 ? p.skin_area : tau * p.radius * (p.height + p.radius);
		const double capacity = p.thermal_capacity();
		const double front = exposed.size() == parts.size() ? exposed[i] : 0.0;
		const double air_loss = skin * air_factor * (8.0 + 0.04 * speed);
		const double radiation = skin * sigma * std::clamp(p.emissivity, 0.0, 1.0);
		const double start = p.temperature;
		double left = dt;
		while (left > 0.0) {
			const double t = p.temperature;
			// Factor the difference of fourth powers into a conductance and a
			// temperature difference. Only direct aerodynamic input needs visibility.
			const double radiative = radiation * (t + background) * (t * t + background * background);
			const double incoming = t < recovery ? transfer * front : 0.0;
			p.aero_flux = incoming * (recovery - t) / std::max(0.01, skin);
			const double total = incoming + air_loss + radiative;
			if (total <= 0.0) {
				break;
			}
			const double power = incoming * (recovery - t) + air_loss * (ambient - t) + radiative * (background - t);
			const double gap = power / total;
			// An ordinary flight tick takes one step. Re-evaluate the nonlinear
			// losses during long time warps rather than overshooting absolute zero.
			const bool steady = std::abs(gap) < 1e-8;
			const double step = steady ? left : std::min(left, 0.05 * capacity / total);
			if (p.ablative && p.aero_flux > 3000.0) {
				// Game-scale cosmetic dose. A hot shield resting on the pad does not char further.
				p.scorch = std::min(1.0, p.scorch + step * (p.aero_flux - 3000.0) / 1.1e6);
			}
			if (steady) {
				break;
			}
			p.temperature -= gap * std::expm1(-step * total / capacity);
			left -= step;
		}
		p.heating_rate = (p.temperature - start) / dt;
	}
}

void Vessel::consume(const AirState &air, const Controls &controls, double dt) {
	update_temperatures(air, dt);
	const double forward = (q.conjugate() * (flight.motion.v - air.velocity)).y;
	double flow = 0.0;
	size_t jet = 0;
	for (const VesselPart &p : parts) {
		for (const Jet &j : p.jets) {
			flow += jet < jets_open.size() ? jets_open[jet] * j.push.length() / p.jet_exhaust : 0.0;
			++jet;
		}
	}
	if (flow > 0.0) {
		const double all = gas(), rest = std::max(1.0 - flow * dt / std::max(all, 1e-9), 0.0);
		for (VesselPart &p : parts) {
			p.gas = p.gas * rest < 1e-6 ? 0.0 : p.gas * rest;
		}
	}
	for (int i = 0; i < static_cast<int>(parts.size()); ++i) {
		VesselPart &p = parts[i];
		const auto engine = engine_output(i, air, forward, controls.throttle, controls.afterburner);
		if (engine.flow > 0.0) {
			const std::vector<int> tanks = reachable_tanks(i);
			double fuel = 0.0;
			for (const int tank : tanks) {
				fuel += parts[tank].fuel;
			}
			const double burns = std::min(engine.flow * dt, fuel);
			for (const int tank : tanks) { // All tanks sink at the same rate.
				parts[tank].fuel = fuel > 0.0 ? std::max(parts[tank].fuel - burns * parts[tank].fuel / fuel, 0.0) : 0.0;
				parts[tank].fuel = parts[tank].fuel < 1e-6 ? 0.0 : parts[tank].fuel;
			}
		}
		p.brake_chute.step(dt);
		p.airbrake.step(controls.airbrakes, dt);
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

bool Vessel::overheated() const {
	return std::any_of(parts.begin(), parts.end(), [](const VesselPart &p) { return p.temperature >= p.failure_temperature; });
}

void Vessel::advance(const System &system, const Air &air, const Controls &controls, double dt, bool stop_on_failure) {
	const int steps = std::max(1, static_cast<int>(std::ceil(dt / 0.02)));
	const double h = dt / steps;
	for (int i = 0; i < steps; ++i) {
		const AirState now = air(flight);
		const MassProperties m = mass();
		const Forces f = forces(now, controls, m, h, h);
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
		if (stop_on_failure && overheated()) {
			break;
		}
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
	for (const StageInfo &stage : stage_estimates(true)) {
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
		if (p.running && !p.is_air_breathing() && p.thrust > 0.0) {
			thrust += p.thrust * throttle;
			flow += p.thrust / p.exhaust_space * throttle;
		}
	}
	double heavy = mass().mass, fuel = fuel_of_engines(true);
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

Vessel::LastBurn Vessel::last_burn(const System &system, const Air &real_air, const std::function<double(const Flight &)> &ground, double reserve, double horizon) const {
	LastBurn out;
	const double heavy = mass().mass, fuel = fuel_of_engines(true);
	const double area = wind.empty() ? 0.0 : std::abs(wind.at(Vec3(0, 1, 0)).force.y);
	const Vec3 turning = system.spin(flight.reference);
	const double mu = system.body(flight.reference).mu;
	// The air by height, once: it is asked for thousands of times.
	const double top = flight.motion.r.length(), bottom = top - std::max(ground(flight), 1.0) - 3000.0;
	constexpr int layers = 160;
	std::array<AirState, layers + 1> table;
	for (int i = 0; i <= layers; ++i) {
		Flight there = flight;
		there.motion.r = flight.motion.r * ((bottom + (top - bottom) * i / layers) / top);
		table[static_cast<size_t>(i)] = real_air(there);
	}
	const auto air = [&](const Flight &f) {
		const double at = (f.motion.r.length() - bottom) / (top - bottom) * layers;
		if (at < 0.0 || at >= layers) {
			return real_air(f);
		}
		const size_t k = static_cast<size_t>(at);
		const double t = at - static_cast<double>(k);
		AirState now = table[k];
		now.density += (table[k + 1].density - now.density) * t;
		now.pressure += (table[k + 1].pressure - now.pressure) * t;
		now.sound += (table[k + 1].sound - now.sound) * t;
		return now;
	};
	const auto thrust_at = [&](const AirState &now, double &flow) {
		double thrust = 0.0;
		flow = 0.0;
		for (const VesselPart &p : parts) {
			if (p.running && !p.is_air_breathing() && p.thrust > 0.0) {
				const double full = p.thrust / p.exhaust_space;
				flow += full;
				thrust += std::max(full * (p.exhaust_space + (p.exhaust_ground - p.exhaust_space) * std::min(now.pressure, 1.5)), 0.0);
			}
		}
		return thrust;
	};
	// Against the motion over the ground: drag, and the engines.
	const auto step = [&](const Flight &f, double dt, double m, double engines, const AirState &now) {
		// Only the pull of this body: the others do nothing that matters within minutes, but cost most of the time.
		const auto change = [&](const Vec3 &r, const Vec3 &velocity) {
			const Vec3 v = velocity - turning.cross(r);
			const double fast = std::max(v.length(), 1e-6), away = r.length();
			const double drag = now.density > 0.0 ? 0.5 * now.density * fast * fast * area * mach_factor(fast / std::max(now.sound, 1.0)) / m : 0.0;
			return v * (-(drag + engines) / fast) - r * (mu / (away * away * away));
		};
		const Vec3 r = f.motion.r, v = f.motion.v;
		const Vec3 a1 = change(r, v), v2 = v + a1 * (0.5 * dt);
		const Vec3 a2 = change(r + v * (0.5 * dt), v2), v3 = v + a2 * (0.5 * dt);
		const Vec3 a3 = change(r + v2 * (0.5 * dt), v3), v4 = v + a3 * dt;
		const Vec3 a4 = change(r + v3 * dt, v4);
		Flight out_ = f;
		out_.time += dt;
		out_.motion.r = r + (v + v2 * 2.0 + v3 * 2.0 + v4) * (dt / 6.0);
		out_.motion.v = v + (a1 + a2 * 2.0 + a3 * 2.0 + a4) * (dt / 6.0);
		return out_;
	};
	const auto speed_of = [&](const Flight &f) { return (f.motion.v - turning.cross(f.motion.r)).length(); };

	// The fall without engines.
	std::vector<Flight> fall = { flight };
	for (int i = 0; i < 700; ++i) {
		const Flight &f = fall.back();
		const double height = ground(f);
		if (height <= 0.0) {
			out.falls = true;
			break;
		}
		if (f.time - flight.time > horizon) {
			return out;
		}
		const double dt = std::clamp(0.12 * height / std::max(speed_of(f), 1.0), 0.05, 5.0);
		fall.push_back(step(f, dt, heavy, 0.0, air(f)));
	}
	if (!out.falls || fall.size() < 2) {
		return out;
	}
	out.impact = fall.back().time - flight.time;

	struct Stop {
		bool stops = false, empty = false;
		double height = 0.0, speed = 0.0, lasts = 0.0;
	};
	const auto brake_from = [&](Flight f) {
		Stop s;
		double m = heavy, left = fuel;
		// Asking for the ground is slow. It cannot come closer than by twice the way flown since the last answer.
		double known = ground(f), flown = 0.0;
		for (int i = 0; i < 900; ++i) {
			s.speed = speed_of(f);
			const auto ask = [&] {
				known = ground(f);
				flown = 0.0;
			};
			if (known - 2.0 * flown <= 0.0) {
				ask();
			}
			s.height = known - flown;
			if (known <= 0.0) {
				return s;
			}
			const Vec3 v = f.motion.v - turning.cross(f.motion.r);
			if (s.speed < 0.5 || v.dot(f.motion.r) > 0.0) {
				ask();
				s.height = known;
				s.stops = known > 0.0;
				return s;
			}
			const AirState now = air(f);
			double flow;
			const double thrust = thrust_at(now, flow);
			const double a = left > 0.0 ? thrust / m : 0.0;
			s.empty = s.empty || left <= 0.0;
			const double g = system.body(f.reference).mu / f.motion.r.length_squared();
			// Short steps at the end: there every metre counts.
			const double dt = std::clamp(0.08 * s.speed / std::max(a, g), 0.02, 1.0);
			f = step(f, dt, m, a, now);
			flown += s.speed * dt;
			m -= flow * dt;
			left -= flow * dt;
			s.lasts += dt;
		}
		return s;
	};
	const AirState low = air(fall.back());
	double flow;
	out.is_strong = thrust_at(low, flow) / heavy > 1.02 * system.body(flight.reference).mu / fall.back().motion.r.length_squared();
	const Stop at_once = brake_from(flight);
	out.speed = at_once.stops ? 0.0 : at_once.speed;
	out.height = at_once.stops ? at_once.height : 0.0;
	out.lasts = at_once.lasts;
	const auto works = [&](const Stop &s) { return s.stops && s.height >= reserve; };
	// From the end backwards: whoever brakes too early may run out of fuel, although later would do.
	int latest = -1;
	for (int i = static_cast<int>(fall.size()) - 2; i >= 0; --i) {
		const Stop s = i == 0 ? at_once : brake_from(fall[i]);
		if (works(s)) {
			latest = i;
			out.lasts = s.lasts;
			break;
		}
		if (s.empty) {
			out.has_fuel = false;
			break; // Even longer burns earlier.
		}
	}
	if (latest < 0) {
		return out;
	}
	out.possible = out.has_fuel = true;
	double early = fall[latest].time, late = fall[latest + 1].time;
	for (int i = 0; i < 9 && late - early > 0.02; ++i) {
		const double middle = 0.5 * (early + late);
		const Stop s = brake_from(step(fall[latest], middle - fall[latest].time, heavy, 0.0, air(fall[latest])));
		(works(s) ? early : late) = middle;
	}
	out.wait = early - flight.time;
	return out;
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

// --- Cold gas

bool Vessel::has_jets() const {
	return std::any_of(parts.begin(), parts.end(), [](const VesselPart &p) { return !p.jets.empty(); });
}

double Vessel::gas() const {
	double sum = 0.0;
	for (const VesselPart &p : parts) {
		sum += p.gas;
	}
	return sum;
}

double Vessel::gas_capacity() const {
	double sum = 0.0;
	for (const VesselPart &p : parts) {
		sum += p.gas_capacity;
	}
	return sum;
}

double Vessel::gas_speed() const {
	for (const VesselPart &p : parts) {
		if (!p.jets.empty()) {
			const double heavy = mass().mass;
			return p.jet_exhaust * std::log(heavy / std::max(heavy - gas(), 1e-9));
		}
	}
	return 0.0;
}

double Vessel::push_limit(const Vec3 &direction) const {
	const Vec3 way = direction.normalized();
	double sum = 0.0;
	for (const VesselPart &p : parts) {
		for (const Jet &jet : p.jets) {
			sum += std::max(jet.push.dot(way), 0.0);
		}
	}
	return sum / std::max(mass().mass, 1e-9);
}

// Every jet can only push, and only up to its full strength. Looks for the openings that come closest to
// the wanted force and torque, one jet after the other, several times around.
void Vessel::choose_jets(const MassProperties &m, const Vec3 &force, const Vec3 &torque, const Vec3 &slack) {
	constexpr double arm = 1.4; // m: how much a wrong torque counts against a wrong force.
	struct Row {
		Vec3 push, turn;
		double size;
	};
	std::vector<Row> rows;
	for (const VesselPart &p : parts) {
		for (const Jet &jet : p.jets) {
			const Vec3 turn = (jet.at - m.center).cross(jet.push) * (1.0 / arm);
			rows.push_back({ jet.push, turn, jet.push.length_squared() * 1.002 + turn.length_squared() });
		}
	}
	jets_open.assign(rows.size(), 0.0);
	Vec3 f = force, t = torque * (1.0 / arm); // Still missing.
	const Vec3 free = slack * (1.0 / arm);
	const auto beyond = [](double x, double most) { return x > most ? x - most : (x < -most ? x + most : 0.0); };
	for (int round = 0; round < 30; ++round) {
		double changed = 0.0;
		for (size_t k = 0; k < rows.size(); ++k) {
			const Row &row = rows[k];
			if (row.size <= 0.0) {
				continue;
			}
			// A little less than perfect, to save gas.
			const Vec3 matters(beyond(t.x, free.x), beyond(t.y, free.y), beyond(t.z, free.z));
			const double gradient = f.dot(row.push) + matters.dot(row.turn) - 0.002 * jets_open[k] * row.push.length_squared();
			const double now = std::clamp(jets_open[k] + gradient / row.size, 0.0, 1.0), change = now - jets_open[k];
			if (change != 0.0) {
				f -= row.push * change;
				t -= row.turn * change;
				jets_open[k] = now;
				changed = std::max(changed, std::abs(change));
			}
		}
		if (changed < 1e-3) {
			break;
		}
	}
	for (double &open : jets_open) {
		open = open < 0.01 ? 0.0 : open;
	}
}

// --- Docking

bool Vessel::is_docked(int child) const {
	const int parent = parts[child].parent;
	return parent >= 0 && parts[child].port && parts[parent].port;
}

bool Vessel::port_is_free(int part) const {
	if (!parts[part].port || is_docked(part)) {
		return false;
	}
	for (int k = 0; k < static_cast<int>(parts.size()); ++k) {
		if (parts[k].parent == part && parts[k].port) {
			return false;
		}
	}
	return true;
}

void Vessel::move_axes(const Quat &turn, const Vec3 &at) {
	const auto place = [&](Vec3 &v) { v = turn * v + at; };
	const auto way = [&](Vec3 &v) { v = turn * v; };
	for (VesselPart &p : parts) {
		p.turn = (turn * p.turn).normalized();
		place(p.center);
		way(p.eject);
		place(p.nozzle);
		for (Fin &fin : p.fins) {
			place(fin.at);
			way(fin.normal);
			place(fin.hinge);
			way(fin.axis);
		}
		for (Jet &jet : p.jets) {
			place(jet.at);
			way(jet.push);
		}
		place(p.chute_at);
		place(p.brake_chute.at);
		for (auto &panel : p.airbrake.panels) {
			place(panel.hinge);
			way(panel.arm);
			way(panel.lift);
		}
		place(p.port_at);
		way(p.port_axis);
	}
	for (Member &m : members) {
		m.turn = (turn * m.turn).normalized();
		place(m.at);
	}
	q = (q * turn.conjugate()).normalized();
	wind = WindTable();
	holding = false;
}

void Vessel::hang_on(int root) {
	std::vector<int> chain = { root };
	while (parts[chain.back()].parent >= 0) {
		chain.push_back(parts[chain.back()].parent);
	}
	// A decoupler belongs to the connection with its parent. It goes over to the part that is now below.
	struct Joint {
		bool splits;
		int stage;
		Vec3 eject;
		double speed;
	};
	std::vector<Joint> joints;
	for (const int k : chain) {
		joints.push_back({ parts[k].splits, parts[k].splits ? parts[k].stage : -1, parts[k].eject, parts[k].eject_speed });
	}
	for (size_t i = 1; i < chain.size(); ++i) {
		VesselPart &p = parts[chain[i]];
		const Joint &joint = joints[i - 1];
		const bool had_only_joint = p.splits && p.thrust <= 0.0 && p.chute <= 0.0;
		p.parent = chain[i - 1];
		p.splits = joint.splits;
		p.eject = joint.eject * -1.0;
		p.eject_speed = joint.speed;
		p.stage = joint.splits ? std::max(joint.stage, had_only_joint ? -1 : p.stage) : (had_only_joint ? -1 : p.stage);
	}
	VesselPart &first = parts[root];
	if (first.splits && first.thrust <= 0.0 && first.chute <= 0.0) {
		first.stage = -1;
	}
	first.splits = false;
	first.parent = -1;
}

void Vessel::sleep(int id, bool asleep) {
	for (VesselPart &p : parts) {
		if (p.member != id) {
			continue;
		}
		if (asleep) {
			p.kept_stage = p.stage;
			p.kept_running = p.running;
			p.burns = p.reheat = false;
			p.stage = -1;
			p.running = false;
		} else {
			p.stage = p.kept_stage;
			p.running = p.kept_running;
			p.kept_stage = -1;
			p.kept_running = false;
		}
	}
}

Vessel::Member Vessel::join(const Vessel &other_, int own_port, int other_port, int own_id, int other_id) {
	Vessel other = other_;
	const auto name = [](Vessel &v, int id) {
		if (v.members.empty()) {
			v.members.push_back({ id, Quat(), Vec3() });
			v.active = id;
			for (VesselPart &p : v.parts) {
				p.member = id;
			}
		}
	};
	name(*this, own_id);
	name(other, other_id);
	other.sleep(other.active, true);
	other.hang_on(other_port);
	// How the other one lies here: as it does now, but exactly front on front.
	Quat turn = q.conjugate() * other.q;
	const Vec3 has = (turn * other.parts[other_port].port_axis).normalized(), wants = parts[own_port].port_axis.normalized() * -1.0;
	const Vec3 axis = has.cross(wants);
	const double sine = axis.length(), cosine = has.dot(wants);
	if (sine > 1e-12) {
		turn = Quat::from_axis_angle(axis, std::atan2(sine, cosine)) * turn;
	} else if (cosine < 0.0) {
		turn = Quat::from_axis_angle(has.any_perpendicular(), pi) * turn;
	}
	turn = turn.normalized();
	const Vec3 at = parts[own_port].port_at - turn * other.parts[other_port].port_at;

	// Momentum and spin of both together.
	const MassProperties a = mass(), b = other.mass();
	const double all = a.mass + b.mass;
	const Vec3 middle = (flight.motion.r * a.mass + other.flight.motion.r * b.mass) * (1.0 / all);
	const Vec3 speed = (flight.motion.v * a.mass + other.flight.motion.v * b.mass) * (1.0 / all);
	const Vec3 whole = momentum + other.momentum + (flight.motion.r - middle).cross(flight.motion.v - speed) * a.mass + (other.flight.motion.r - middle).cross(other.flight.motion.v - speed) * b.mass;

	other.move_axes(turn, at);
	const int offset = static_cast<int>(parts.size());
	for (VesselPart p : other.parts) {
		p.parent = p.parent < 0 ? own_port : p.parent + offset;
		parts.push_back(p);
	}
	for (const Member &m : other.members) {
		members.push_back(m);
	}
	flight.motion = { middle, speed };
	momentum = whole;
	wind = WindTable();
	holding = false;
	return { other_id, turn, at };
}

Vessel::Member Vessel::control(int id) {
	const auto found = std::find_if(members.begin(), members.end(), [&](const Member &m) { return m.id == id; });
	if (found == members.end() || id == active) {
		return {};
	}
	const Quat back = found->turn.conjugate();
	const Vec3 at = back * found->at * -1.0;
	sleep(active, true);
	move_axes(back, at);
	active = id;
	for (size_t k = 0; k < parts.size(); ++k) {
		if (parts[k].member == id && parts[k].seats > 0) {
			hang_on(static_cast<int>(k));
			break;
		}
	}
	sleep(active, false);
	return { id, back, at };
}

std::vector<int> Vessel::groups() const {
	std::vector<int> out(parts.size(), -1);
	for (int k = 0; k < static_cast<int>(parts.size()); ++k) {
		int up = k;
		while (parts[up].parent >= 0 && !is_docked(up)) {
			up = parts[up].parent;
		}
		out[k] = up;
	}
	return out;
}

void Vessel::name_members(int own_id, int next_id) {
	if (!members.empty()) {
		return;
	}
	const std::vector<int> group = groups();
	int first = 0;
	while (first < static_cast<int>(parts.size()) && parts[first].parent >= 0) {
		++first;
	}
	std::vector<std::pair<int, int>> seats; // Group and the part with its seat.
	for (int k = 0; k < static_cast<int>(parts.size()); ++k) {
		const bool known = std::any_of(seats.begin(), seats.end(), [&](const auto &s) { return s.first == group[k]; });
		if (parts[k].seats > 0 && group[k] != first && !known) {
			seats.push_back({ group[k], k });
		}
	}
	if (seats.empty()) {
		return;
	}
	members.push_back({ own_id, Quat(), Vec3() });
	active = own_id;
	for (VesselPart &p : parts) {
		p.member = own_id;
	}
	for (const auto &seat : seats) {
		// Its nose is where its capsule looks.
		members.push_back({ next_id, parts[seat.second].turn, Vec3() });
		for (size_t k = 0; k < parts.size(); ++k) {
			parts[k].member = group[k] == seat.first ? next_id : parts[k].member;
		}
		sleep(next_id, true);
		++next_id;
	}
}

std::vector<Vessel::Tanks> Vessel::tanks() const {
	const std::vector<int> group = groups();
	std::vector<Tanks> out;
	for (size_t k = 0; k < parts.size(); ++k) {
		if (parts[k].capacity <= 0.0 || parts[k].solid) {
			continue;
		}
		auto found = std::find_if(out.begin(), out.end(), [&](const Tanks &t) { return t.root == group[k]; });
		if (found == out.end()) {
			out.push_back({ group[k], parts[k].member, 0.0, 0.0 });
			found = out.end() - 1;
		}
		found->fuel += parts[k].fuel;
		found->capacity += parts[k].capacity;
	}
	return out;
}

double Vessel::pump(int into_root, double amount) {
	const std::vector<int> group = groups();
	double room = 0.0, there = 0.0;
	const auto is_tank = [&](size_t k) { return parts[k].capacity > 0.0 && !parts[k].solid; };
	for (size_t k = 0; k < parts.size(); ++k) {
		if (is_tank(k)) {
			(group[k] == into_root ? room : there) += group[k] == into_root ? parts[k].capacity - parts[k].fuel : parts[k].fuel;
		}
	}
	const double moves = std::min({ amount, room, there });
	if (moves <= 0.0) {
		return 0.0;
	}
	for (size_t k = 0; k < parts.size(); ++k) {
		if (is_tank(k)) {
			parts[k].fuel += group[k] == into_root ? moves * (parts[k].capacity - parts[k].fuel) / room : -moves * parts[k].fuel / there;
			parts[k].fuel = std::clamp(parts[k].fuel, 0.0, parts[k].capacity);
		}
	}
	return moves;
}

void Vessel::renumber(int from, int to) {
	for (Member &m : members) {
		m.id = m.id == from ? to : m.id;
	}
	for (VesselPart &p : parts) {
		p.member = p.member == from ? to : p.member;
	}
	active = active == from ? to : active;
}

void Vessel::sort_members(const std::vector<Member> &all) {
	members.clear();
	for (const Member &m : all) {
		if (std::any_of(parts.begin(), parts.end(), [&](const VesselPart &p) { return p.member == m.id && p.seats > 0; })) {
			members.push_back(m);
		}
	}
}

Vessel Vessel::undock(int port, Member &moved_) {
	moved_ = {};
	int child = -1;
	for (int k = 0; k < static_cast<int>(parts.size()); ++k) {
		if (is_docked(k) && (k == port || parts[k].parent == port)) {
			child = k;
		}
	}
	if (child < 0) {
		return Vessel();
	}
	const Vec3 out = q * parts[parts[child].parent].port_axis.normalized();
	const std::vector<Member> all = members;
	const int steered = active;
	Vessel lower = split_at(child); // Everybody goes along with his seat.
	const auto has = [](const Vessel &v, int id) { return std::any_of(v.members.begin(), v.members.end(), [&](const Member &m) { return m.id == id; }); };
	double side = 1.0;
	if (!all.empty() && !has(*this, steered) && has(lower, steered)) {
		std::swap(*this, lower);
		side = -1.0;
	}
	if (!lower.members.empty() && !has(lower, lower.active)) {
		// `active` is not there any more, so nothing has to go to sleep.
		moved_ = lower.control(lower.members[0].id);
	}
	// Two weak springs.
	const double spring = 0.25 * std::min(mass().mass, lower.mass().mass);
	flight.motion.v -= out * (side * spring / mass().mass);
	lower.flight.motion.v += out * (side * spring / lower.mass().mass);
	return lower;
}

std::vector<Vessel> Vessel::survivors(const std::vector<int> &lost, int preferred) const {
	const int count = static_cast<int>(parts.size());
	std::vector<bool> removed(count, false);
	for (int i : lost) {
		if (i >= 0 && i < count) {
			removed[i] = true;
		}
	}
	// The attachment tree can be rerooted by docking. A parent need not precede its children.
	std::map<int, int> groups;
	std::vector<int> group(count, -1), index(count, -1);
	std::vector<Vessel> result;
	int first = -1;
	for (int i = 0; i < count; ++i) {
		if (removed[i]) {
			continue;
		}
		int root = i;
		while (parts[root].parent >= 0 && !removed[parts[root].parent]) {
			root = parts[root].parent;
		}
		const auto entry = groups.emplace(root, static_cast<int>(result.size()));
		if (entry.second) {
			result.emplace_back();
		}
		group[i] = entry.first->second;
		auto &kept = result[group[i]].parts;
		index[i] = static_cast<int>(kept.size());
		kept.push_back(parts[i]);
		if (i == preferred || (first < 0 && parts[i].seats > 0)) {
			first = i;
		}
	}
	if (result.empty()) {
		return result;
	}
	const MassProperties before = mass();
	const Vec3 w = spin();
	for (size_t k = 0; k < result.size(); ++k) {
		Vessel &piece = result[k];
		bool command = false;
		for (VesselPart &p : piece.parts) {
			command = command || p.seats > 0;
			if (p.parent >= 0 && removed[p.parent]) {
				p.parent = -1;
				if (p.splits && !p.thrust && !p.chute) {
					p.stage = -1;
				}
				p.splits = false;
			} else if (p.parent >= 0) {
				p.parent = index[p.parent];
			}
			p.burns = p.reheat = false;
		}
		// Compute all offsets from the original body, never from a partly stripped one.
		const Vec3 offset = q * (piece.mass().center - before.center);
		piece.flight = flight;
		piece.flight.motion.r += offset;
		piece.flight.motion.v += w.cross(offset);
		piece.q = q;
		piece.set_spin(w);
		piece.pushed = pushed;
		piece.sort_members(members);
		piece.active = active;
		if (!piece.members.empty()) {
			int next = piece.members.front().id;
			for (const Member &m : piece.members) {
				if (m.id == active) {
					next = active;
				}
			}
			if (first >= 0 && group[first] == static_cast<int>(k) && parts[first].seats > 0) {
				next = parts[first].member;
			}
			piece.moved = piece.control(next);
		} else if (!command) {
			piece.active = 0;
			for (VesselPart &p : piece.parts) {
				p.running = p.kept_running = false;
				p.stage = p.kept_stage = -1;
			}
		}
	}
	if (first >= 0 && group[first] != 0) {
		std::swap(result.front(), result[group[first]]);
	}
	return result;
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
	wind.forget_exposure(); // Part indices changed. Drag can still use the previous shape until rebuilt.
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
	const std::vector<Member> all = members;
	lower.sort_members(all);
	sort_members(all);
	lower.active = active;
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
				const std::vector<Member> &stays = lower.members;
				// Somebody can sit there: it stays a ship, with engines that can be used again.
				const bool is_ship = stays.empty() && std::any_of(lower.parts.begin(), lower.parts.end(), [](const VesselPart &x) { return x.seats > 0; });
				for (VesselPart &off : lower.parts) {
					if (!is_ship && std::none_of(stays.begin(), stays.end(), [&](const Member &m) { return m.id == off.member; })) {
						off.running = off.burns = off.reheat = false;
						off.stage = -1;
					}
				}
				if (!stays.empty()) {
					lower.moved = lower.control(stays[0].id); // A ship with somebody's seat: it wakes up.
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

std::vector<Vessel::StageInfo> Vessel::stages(bool afterburner) const {
	// Shared tanks last longer in vacuum. Simulate the two fuel histories
	// separately so air-breathing engines never contribute to delta-v.
	auto out = stage_estimates(true);
	if (std::any_of(parts.begin(), parts.end(), [](const VesselPart &p) { return p.is_air_breathing(); })) {
		const auto ground = stage_estimates(false, afterburner);
		for (size_t i = 0; i < out.size() && i < ground.size(); ++i) {
			out[i].duration = ground[i].duration;
			out[i].thrust_ground = ground[i].thrust_ground;
			out[i].ground_mass = ground[i].ground_mass;
			out[i].ground_fuel = ground[i].ground_fuel;
			out[i].ground_flow = ground[i].ground_flow;
			out[i].jets = ground[i].jets;
			out[i].supply = ground[i].supply;
			out[i].adjustable = ground[i].adjustable;
			out[i].intake_capacity = ground[i].intake_capacity;
			out[i].recovery = ground[i].recovery;
			out[i].integral = ground[i].integral;
		}
	}
	return out;
}

std::vector<Vessel::StageInfo> Vessel::stage_estimates(bool vacuum, bool afterburner, const AirState &air, double mach) const {
	std::vector<StageInfo> out;
	Vessel copy = *this;
	if (vacuum) {
		for (VesselPart &p : copy.parts) {
			if (p.is_air_breathing()) {
				p.thrust = 0.0;
			}
		}
	}
	StageInfo info;
	info.stage = copy.current_stage() + 1;
	info.mass = copy.mass().mass;
	for (int round = 0; round < 400; ++round) {
		// Engines that burn, and how long the tanks of each of them last.
		double thrust = 0.0, thrust_ground = 0.0, flow = 0.0, shortest = HUGE_VAL;
		std::vector<double> drain(copy.parts.size(), 0.0);
		for (int i = 0; i < static_cast<int>(copy.parts.size()); ++i) {
			const VesselPart &p = copy.parts[i];
			if (!p.running || p.thrust <= 0.0 || p.exhaust_space <= 0.0) {
				continue;
			}
			if (p.turbojet && info.duration == 0.0) {
				const auto mix = copy.inlet(i, mach);
				++info.jets;
				info.supply += mix.supply;
				info.adjustable += mix.adjustable;
				info.recovery += mix.recovery;
			}
			const std::vector<int> tanks = copy.reachable_tanks(i);
			double fuel = 0.0;
			for (const int tank : tanks) {
				fuel += copy.parts[tank].fuel;
			}
			if (fuel <= 1e-6) {
				continue;
			}
			const auto ground = copy.engine_output(i, air, mach * air.sound, 1.0, afterburner);
			thrust += p.is_air_breathing() ? 0.0 : p.thrust;
			thrust_ground += ground.thrust;
			flow += ground.flow;
			for (const int tank : tanks) {
				drain[tank] += ground.flow * copy.parts[tank].fuel / fuel;
			}
		}
		if (info.duration == 0.0 && info.jets > 0) {
			// Count usable hardware once, including surplus wall capacity. Never
			// count a stopped jet's private duct or an unrelated docked member.
			for (int i = 0; i < static_cast<int>(copy.parts.size()); ++i) {
				const auto &p = copy.parts[i];
				if (p.intake == VesselPart::None || !copy.open_intake(i)) {
					continue;
				}
				const int owner = copy.intake_owner(i);
				if (owner >= 0 ? copy.parts[owner].running : std::any_of(copy.parts.begin(), copy.parts.end(),
						[&](const VesselPart &jet) { return jet.member == p.member && jet.turbojet && jet.running; })) {
					info.intake_capacity += p.intake_capacity();
				}
			}
			if (info.intake_capacity == 0.0 && info.supply > 0.0) {
				info.integral = true;
				info.intake_capacity = info.supply;
			}
		}
		const bool due = copy.next_stage_is_due();
		if (flow > 0.0 && !due) {
			for (size_t i = 0; i < drain.size(); ++i) {
				if (drain[i] > 0.0) {
					shortest = std::min(shortest, copy.parts[i].fuel / drain[i]);
				}
			}
			if (info.duration == 0.0) {
				info.thrust_space = thrust;
				info.thrust_ground = thrust_ground;
				info.ground_mass = info.mass;
				info.ground_flow = flow;
				for (const auto &part : copy.parts) {
					info.ground_fuel += part.fuel;
				}
			}
			const double before = copy.mass().mass;
			for (size_t i = 0; i < drain.size(); ++i) {
				copy.parts[i].fuel = std::max(copy.parts[i].fuel - drain[i] * shortest, 0.0);
				copy.parts[i].fuel = copy.parts[i].fuel < 1e-4 ? 0.0 : copy.parts[i].fuel;
			}
			if (vacuum) {
				info.speed_change += thrust / flow * std::log(before / copy.mass().mass);
			}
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
