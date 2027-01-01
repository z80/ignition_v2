// A rocket: parts, fuel, engines, steering, staging. One rigid body.
//
// Axes of a vessel: +Y is the nose, and the engines push towards it.
#pragma once

#include <algorithm>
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
	// Automatic preserves the original rocket fin. A hinged surface owns only
	// its cut-out area, not a second copy of the whole wing.
	enum Role { Automatic, Aileron, Elevator, Rudder, Elevon } role = Automatic;
	Vec3 hinge{}, axis{};
	double trim = 0.0, deflection = 0.0; // Radians. Positive moves the trailing edge down.
	Vec3 mix(const Vec3 &center) const;
	double command(const Vec3 &center, const Vec3 &turn) const;
	void step(double target, double dt);
};

// Nozzle for cold gas.
struct Jet {
	Vec3 at;
	Vec3 push; // On the vessel, N.
};

struct AirState;

// Aircraft only. Timed locally on each part, independent of recovery stages.
struct BrakeChute {
	double area = 0.0; // Fully inflated effective drag area, m². Zero if not fitted.
	Vec3 at; // Tether outlet, vessel axes.
	enum State { Ready, Opening, Open, Spent, Repacking } state = Ready;
	double progress = 0.0; // 0..1 through extraction/inflation or repacking.
	double inflation() const;
	void step(double dt);
	void begin_repack();
};

// A segment has one actuator setting. Panel geometry is in vessel axes:
// arm points from the hinge to the closed pressure centre, lift is that
// same vector after a right-angle rotation in the direction of opening.
struct Airbrake {
	struct Panel {
		Vec3 hinge, arm, lift;
	};
	std::vector<Panel> panels;
	double area = 0.0; // Per panel, including drag coefficient, before projection (m²).
	double travel = 0.0; // Maximum opening in radians.
	double extension = 0.0; // Mechanical stroke, 0..1.
	void step(bool held, double dt);
};

struct VesselPart {
	std::string name;
	Quat turn; // Its own axes to those of the vessel.
	int parent = -1; // The part it is attached to. The first part of a vessel has none.
	int stage = -1; // Is activated with this stage. -1: never.
	Vec3 center; // Of its mass.
	double dry_mass = 0.0;
	double radius = 0.5, height = 1.0; // For the inertia.

	// One temperature for the part's skin, independent of fuel and neighbouring parts.
	double heat_capacity = 0.0; // J/K. Zero uses the standard skin per kg of dry mass.
	double temperature = 293.15, failure_temperature = 700.0; // K
	double initial_temperature = 293.15; // K, fixed reference for warnings
	double emissivity = 0.8;
	double skin_area = 0.0; // m², or use the cylinder when unspecified.
	// Observations only. Scorch is a permanent visual mark, never a resource.
	bool ablative = false;
	double scorch = 0.0; // 0..1
	double heating_rate = 0.0, aero_flux = 0.0; // K/s net, W/m² incoming averaged over the skin
	double thermal_capacity() const { return heat_capacity > 0.0 ? heat_capacity : 80.0 * std::max(dry_mass, 1.0); }

	double fuel = 0.0, capacity = 0.0; // kg
	bool splits = false; // Decoupler: separates from its parent, together with everything below.
	Vec3 eject = Vec3(0, -1, 0); // Where it flies when it separates, axes of the vessel.
	double eject_speed = 0.9; // m/s, for the lighter half.

	double thrust = 0.0; // N in space, or static at sea level for air-breathing engines (dry).
	double exhaust_space = 0.0, exhaust_ground = 0.0; // m/s. For air breathers, rated thrust divided by fuel flow only.
	double gimbal = 0.0; // rad
	Vec3 nozzle;
	bool running = false;
	bool burns = false; // Actually drawing fuel in the last force sample.
	bool propeller = false;
	bool turbojet = false;
	enum Intake { None, Standard, Fixed, Adjustable, Side, Heavy, Ramp, Recessed } intake = None;
	bool wall_intake() const { return intake == Side || intake == Heavy || intake == Ramp || intake == Recessed; }
	bool integral_intakes = false; // Original jet fuselage, not a default property of engines.
	double intake_capacity() const {
		switch (intake) {
			case None: return 0.0;
			case Recessed: return 0.25;
			case Side:
			case Ramp: return 0.5;
			default: return 1.0;
		}
	}
	bool afterburner = false; // Unpowered exhaust extension, not an engine.
	double mouth_radius = 0.0, lip_radius = 0.0; // Inner and outer opening radii, m, from the part profile.
	static constexpr double reheat_throttle = 0.85;
	bool reheat = false; // Turbojet actually using its extension in the last force sample.
	bool is_air_breathing() const { return propeller || turbojet; }
	bool solid = false; // Burns at full thrust until it is empty, whatever the throttle says.
	struct Output {
		double thrust = 0.0, flow = 0.0; // N, kg/s, assuming fuel is available.
		bool reheat = false;
	};
	Output engine_output(const AirState &air, double forward, double throttle, bool use_reheat, double recovery) const;

	std::vector<Jet> jets;
	double jet_exhaust = 700.0; // m/s
	double gas = 0.0, gas_capacity = 0.0; // kg, for all jets of the vessel.

	bool port = false; // Docks with another port, front on front.
	Vec3 port_at, port_axis = Vec3(0, 1, 0); // Middle of its front, and outwards.
	int seats = 0; // Room for somebody who can steer.

	// Several ships that are docked are one vessel. Only one of them is steered; the stages and engines
	// of the others sleep until they are alone again.
	int member = 0;
	int kept_stage = -1;
	bool kept_running = false;

	double wheel_torque = 0.0; // Reaction wheels, N m around each axis.
	std::vector<Fin> fins;

	double chute = 0.0; // Drag area when open, m^2.
	Vec3 chute_at;
	bool chute_armed = false;
	double chute_open = 0.0; // 0 to 1
	BrakeChute brake_chute;
	Airbrake airbrake;
};

struct AirState {
	double density = 0.0; // kg/m^3
	double pressure = 0.0; // 1: at sea level of Earth.
	double sound = 340.0; // m/s
	Vec3 velocity; // Of the air, in the same axes as the flight.
	double height = 0.0; // Above the ground; parachutes wait for it.
	bool underwater = false; // Sea level is not necessarily the ground.
};

struct Controls {
	double throttle = 0.0; // 0 to 1
	Vec3 turn; // Wanted turning around the axes of the vessel, -1 to 1.
	enum class Hold { Off, Attitude, Direction } hold = Hold::Attitude;
	Vec3 direction = Vec3(0, 1, 0); // For Hold::Direction, in the axes of the flight.
	Vec3 pointer = Vec3(0, 1, 0); // What shall look there, in the axes of the vessel: the nose, or a docking port at a side.
	bool jets = false; // The cold gas thrusters are switched on.
	Vec3 push; // What they should do besides turning: m/s^2, axes of the vessel.
	bool afterburner = false;
	bool airbrakes = false; // Held: extend all fitted panels. Released: retract.
	bool jet_stick = false; // Manual jet cockpit input; turn contains raw stick and pedals.
};

class Vessel {
public:
	std::vector<VesselPart> parts;
	WindTable wind; // Around the origin of the vessel.

	Flight flight; // Of the centre of mass.
	Quat q; // Axes of the vessel to those of the flight.
	Vec3 momentum; // Spin, in the axes of the flight.

	// Explicit commands: retraction spends the pack until the vessel comes to rest.
	bool set_brake_chutes(bool deploy);
	MassProperties mass() const;
	Vec3 spin() const; // rad/s, axes of the flight.
	void set_spin(const Vec3 &w);

	struct Forces {
		Vec3 force; // N, axes of the vessel.
		Vec3 torque; // N m around the centre of mass, axes of the vessel.
		Vec3 push; // The part of the force that comes from the engines.
		double thrust = 0.0, flow = 0.0; // Of all engines: N, kg/s.
		double rocket_thrust = 0.0; // Only rockets cause rocket blast and smoke.
		double jet_thrust = 0.0; // Turbojets, including reheat, not cold gas.
		double pressure = 0.0; // Of the oncoming air, Pa.
		double mach = 0.0;
	};
	// Initialise a steady pose for the wind tunnel and trim solver, not flight input.
	void set_surface_pose(const Vec3 &center, const Vec3 &turn);
	// dt limits parachute impulses. Only integration steps supply surface_dt;
	// instrument and force samples must leave the hinges where they are.
	Forces forces(const AirState &air, const Controls &controls, const MassProperties &m, double dt, double surface_dt = 0.0);
	// Burns fuel, opens parachutes and updates temperatures. Call once per step.
	void consume(const AirState &air, const Controls &controls, double dt);
	// Also used on the ground and during long unpowered coasts, without consuming fuel.
	void update_temperatures(const AirState &air, double dt);
	bool overheated() const;
	// Surviving connected components, preferred seat first. No separation springs.
	std::vector<Vessel> survivors(const std::vector<int> &lost, int preferred) const;

	// Flies through space or air for a short time. The caller takes care of the ground.
	using Air = std::function<AirState(const Flight &)>;
	void advance(const System &system, const Air &air, const Controls &controls, double dt, bool stop_on_failure = false);

	// --- Cold gas
	bool has_jets() const;
	double gas() const; // kg
	double gas_capacity() const;
	double gas_speed() const; // Change of speed that the gas is good for, m/s.
	double push_limit(const Vec3 &direction) const; // m/s^2 in this direction, axes of the vessel.
	std::vector<double> jets_open; // 0 to 1 for every jet, in the order of the parts. For the picture.

	// --- Docking
	struct Member {
		int id = 0;
		Quat turn; // Its axes to those of the vessel.
		Vec3 at;
	};
	std::vector<Member> members; // Empty: alone.
	int active = 0; // The member that is steered.
	bool port_is_free(int part) const;
	// Both become one: this one is steered. Returns how the axes of the other one lie in those of this one.
	// The numbers are those of the ships, if they have none yet.
	Member join(const Vessel &other, int own_port, int other_port, int own_id, int other_id);
	// Separates at this port, or at the one that is docked to it. What stays here is steered as before.
	// `moved`: old axes to the new ones of the part that leaves.
	Vessel undock(int port, Member &moved);
	// Steers another member. Returns the old axes in the new ones.
	Member control(int id);
	Member moved; // The same, for a part that fell off and is a ship of its own.
	// For a vessel that was built with docked ships: each one with a seat becomes a member. The one of the
	// first part is steered and gets `own_id`, the others the numbers from `next_id` on.
	void name_members(int own_id, int next_id);
	// Another number for a member: both halves of a ship may have seats after a separation.
	void renumber(int from, int to);

	// --- Tanks. What lies between docking ports shares its fuel; from one such group to another it has to be pumped.
	struct Tanks {
		int root = 0; // The part on which the group hangs.
		int member = 0;
		double fuel = 0.0, capacity = 0.0;
	};
	std::vector<Tanks> tanks() const;
	// Up to `amount` kg from all others into this group. Returns how much it was.
	double pump(int into_root, double amount);

	int current_stage() const; // The one that comes next, or -1.
	// Activates the next stage. What falls off becomes vessels of their own.
	std::vector<Vessel> activate_stage();
	bool has_thrust() const; // An engine is running and has fuel.
	struct Inlet {
		double recovery = 0.0, supply = 0.0, adjustable = 0.0;
	};
	Inlet inlet(int engine, double mach) const;
	// Only engines that could run with an intake belong in the pilot warning.
	double flight_air_supply(const AirState &air, double forward) const;
	int intake_owner(int intake) const; // Directly connected motor, or -1 for a separate intake.
	bool open_intake(int intake) const; // Direct inlet or a shared duct on a powered airframe.
	int exhaust_extension(int engine) const; // Terminal nozzle if fitted, otherwise -1.
	VesselPart::Output engine_output(int engine, const AirState &air, double forward, double throttle, bool boost) const;
	bool has_reheat(int engine) const; // An extension is fitted to this turbojet's aft face.
	bool has_engines() const; // Running or not, with or without fuel.
	bool has_sleeping_engines() const; // A later stage has one.
	double burn_time(double speed_change) const; // s at full thrust, over several stages if necessary.
	double fuel_of_engines(bool rockets_only = false) const; // kg that the running engines can reach.
	double capacity_of_engines() const;
	struct StageInfo {
		int stage;
		double speed_change = 0.0; // m/s, in space.
		double duration = 0.0; // s at full thrust, static sea-level conditions for air breathers.
		double thrust_space = 0.0, thrust_ground = 0.0; // N, at its beginning.
		double mass = 0.0; // kg, at its beginning.
		// Static sea-level history can differ from vacuum after an air-breathing stage.
		double ground_mass = 0.0, ground_fuel = 0.0; // kg at ignition, including all tanks.
		int jets = 0;
		double supply = 0.0, adjustable = 0.0;
		double intake_capacity = 0.0, recovery = 0.0;
		bool integral = false;
		double ground_flow = 0.0; // kg/s at ignition, engines with reachable fuel only.
	};
	// First the one that burns now. Stages follow as soon as their time has come, so boosters fall off
	// while the engine between them goes on.
	std::vector<StageInfo> stages(bool afterburner = false) const;
	std::vector<StageInfo> stage_estimates(bool vacuum, bool afterburner = false,
			const AirState &air = { 1.225, 1.0 }, double mach = 0.0) const;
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

	// The last moment for braking with full thrust, engines first, so that it stops `reserve` metres above the
	// ground. With the drag of the air.
	struct LastBurn {
		bool falls = false; // Hits the ground within `horizon`; otherwise nothing of this matters.
		bool possible = false; // Can still be stopped.
		bool has_fuel = true, is_strong = true; // Why not: too little of it, or an engine weaker than the weight.
		double wait = 0.0; // s until then.
		double lasts = 0.0; // s
		double impact = 0.0; // s until it hits the ground without engines.
		double speed = 0.0; // At the ground with full thrust from now on, if that is too late, m/s.
		double height = 0.0; // Where full thrust from now on would stop it, m.
	};
	LastBurn last_burn(const System &system, const Air &air, const std::function<double(const Flight &)> &ground, double reserve, double horizon) const;

	Vec3 pushed; // Sum of all changes of speed by the engines, fixed axes, m/s.

	void forget_held_attitude() { holding = false; }

private:
	std::vector<int> reachable_tanks(int engine) const;
	bool is_docked(int child) const; // To the part on which it hangs.
	std::vector<int> groups() const; // For each part the first one between the same docking ports.
	void sort_members(const std::vector<Member> &all); // Only those whose seats are here.
	// `slack`: so much wrong torque the wheels take care of, N m.
	void choose_jets(const MassProperties &m, const Vec3 &force, const Vec3 &torque, const Vec3 &slack);
	void move_axes(const Quat &turn, const Vec3 &at);
	void hang_on(int root); // Turns the tree of the parts around.
	void sleep(int id, bool asleep);
	Vessel split_at(int part);
	Vec3 wanted_torque(const Controls &controls, const MassProperties &m, const Vec3 &w, const Vec3 &strength, bool aircraft);

	bool holding = false;
	Quat held;
};

} // namespace ign
