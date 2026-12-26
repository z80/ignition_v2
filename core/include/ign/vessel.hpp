// A rocket: parts, fuel, engines, steering, staging. One rigid body.
//
// Axes of a vessel: +Y is the nose, and the engines push towards it.
#pragma once

#include <functional>
#include <string>
#include <vector>

#include "ign/propagator.hpp"
#include "ign/rigid.hpp"
#include "ign/wind.hpp"

namespace ign {

constexpr double standard_gravity = 9.80665;

struct Fin {
	Vec3 at; // Centre of its area.
	Vec3 normal;
	double area = 0.0; // m^2
	double steer = 0.0; // Largest deflection, radians.
};

struct VesselPart {
	std::string name;
	int parent = -1; // The part it is attached to. The first part of a vessel has none.
	int stage = -1; // Is activated with this stage. -1: never.
	Vec3 center; // Of its mass.
	double dry_mass = 0.0;
	double radius = 0.5, height = 1.0; // For the inertia.

	double fuel = 0.0, capacity = 0.0; // kg
	bool splits = false; // Decoupler: separates from its parent, together with everything below.
	Vec3 eject = Vec3(0, -1, 0); // Where it flies when it separates, axes of the vessel.
	double eject_speed = 0.9; // m/s, for the lighter half.

	double thrust = 0.0; // In space, N.
	double exhaust_space = 0.0, exhaust_ground = 0.0; // Speed of the exhaust, m/s.
	double gimbal = 0.0; // rad
	Vec3 nozzle;
	bool running = false;
	bool solid = false; // Burns at full thrust until it is empty, whatever the throttle says.

	double wheel_torque = 0.0; // Reaction wheels, N m around each axis.
	std::vector<Fin> fins;

	double chute = 0.0; // Drag area when open, m^2.
	Vec3 chute_at;
	bool chute_armed = false;
	double chute_open = 0.0; // 0 to 1
};

struct AirState {
	double density = 0.0; // kg/m^3
	double pressure = 0.0; // 1: at sea level of Earth.
	double sound = 340.0; // m/s
	Vec3 velocity; // Of the air, in the same axes as the flight.
	double height = 0.0; // Above the ground; parachutes wait for it.
};

struct Controls {
	double throttle = 0.0; // 0 to 1
	Vec3 turn; // Wanted turning around the axes of the vessel, -1 to 1.
	enum class Hold { Off, Attitude, Direction } hold = Hold::Attitude;
	Vec3 direction = Vec3(0, 1, 0); // For Hold::Direction, in the axes of the flight.
};

class Vessel {
public:
	std::vector<VesselPart> parts;
	WindTable wind; // Around the origin of the vessel.

	Flight flight; // Of the centre of mass.
	Quat q; // Axes of the vessel to those of the flight.
	Vec3 momentum; // Spin, in the axes of the flight.

	MassProperties mass() const;
	Vec3 spin() const; // rad/s, axes of the flight.
	void set_spin(const Vec3 &w);

	struct Forces {
		Vec3 force; // N, axes of the vessel.
		Vec3 torque; // N m around the centre of mass, axes of the vessel.
		Vec3 push; // The part of the force that comes from the engines.
		double thrust = 0.0, flow = 0.0; // Of all engines: N, kg/s.
		double pressure = 0.0; // Of the oncoming air, Pa.
		double mach = 0.0;
	};
	// Everything except gravity, for the present state and controls. `dt` limits parachutes.
	Forces forces(const AirState &air, const Controls &controls, const MassProperties &m, double dt);
	// Burns fuel, opens parachutes. Call once per step.
	void consume(const AirState &air, const Controls &controls, double dt);

	// Flies through space or air for a short time. The caller takes care of the ground.
	using Air = std::function<AirState(const Flight &)>;
	void advance(const System &system, const Air &air, const Controls &controls, double dt);

	int current_stage() const; // The one that comes next, or -1.
	// Activates the next stage. What falls off becomes vessels of their own.
	std::vector<Vessel> activate_stage();
	bool has_thrust() const; // An engine is running and has fuel.
	bool has_engines() const; // Running or not, with or without fuel.
	bool has_sleeping_engines() const; // A later stage has one.
	double burn_time(double speed_change) const; // s at full thrust, over several stages if necessary.
	double fuel_of_engines() const; // kg that the running engines can reach.
	double capacity_of_engines() const;
	struct StageInfo {
		int stage;
		double speed_change = 0.0; // m/s, in space.
		double duration = 0.0; // s at full thrust
		double thrust_space = 0.0, thrust_ground = 0.0; // N, at its beginning.
		double mass = 0.0; // kg, at its beginning.
	};
	// First the one that burns now. Stages follow as soon as their time has come, so boosters fall off
	// while the engine between them goes on.
	std::vector<StageInfo> stages() const;
	// The time has come for the next stage: nothing burns any more and it brings an engine, or everything
	// that it drops has burnt out.
	bool next_stage_is_due() const;

	// Height of the point where the air pushes from the side, axes of the vessel. Below the centre of
	// mass, the vessel flies like an arrow. NaN without a shape.
	double air_center(double angle = 0.08) const;

	// Where the last stage comes down without engines, with its parachute. `brake_to`: first brakes
	// at once until the lowest point of the path has this radius (0: does not brake).
	struct Landing {
		bool lands = false; // Within the next revolution.
		Flight flight; // At the moment of landing.
		double brakes = 0.0; // Change of speed for braking, m/s.
	};
	// `ground`: height above the ground or sea. `top`: from this radius on there is air, or mountains.
	Landing landing(const System &system, const Air &air, const std::function<double(const Flight &)> &ground, double top, double brake_to = 0.0) const;

	// Braking against the motion over the ground, for landing without air.
	struct Braking {
		bool stops = false; // Before it hits the ground.
		double height = 0.0; // Above the ground when it has stopped, m.
		double duration = 0.0; // s
	};
	Braking brake(const System &system, const std::function<double(const Flight &)> &ground, double throttle) const;
	// Thrust with which it stops at this height. More than 1: too late.
	double braking_throttle(const System &system, const std::function<double(const Flight &)> &ground, double stop_height) const;

	Vec3 pushed; // Sum of all changes of speed by the engines, fixed axes, m/s.

	void forget_held_attitude() { holding = false; }

private:
	std::vector<int> reachable_tanks(int engine) const;
	Vessel split_at(int part);
	Vec3 wanted_torque(const Controls &controls, const MassProperties &m, const Vec3 &w, const Vec3 &strength);

	bool holding = false;
	Quat held;
};

} // namespace ign
