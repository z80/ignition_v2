#pragma once

#include <future>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/typed_array.hpp>

#include "ign/plan.hpp"
#include "ign/vessel.hpp"

class IgnWorldView;

// Flight of one vessel. Knows two ways to move, and changes between them without a jump:
//
// - fly(): the core calculates everything, in space and in the air, in double precision.
// - get_push(): near the ground a RigidBody3D of Godot moves and collides, and only asks for the
//   forces. Tell it with from_body() where the body is.
//
// The scene around it is an IgnWorldView. All vectors that go in or out are in the axes of the world.
class IgnVessel : public godot::RefCounted {
	GDCLASS(IgnVessel, godot::RefCounted)

public:
	enum Hold { HOLD_OFF, HOLD_ATTITUDE, HOLD_DIRECTION };

	// Each part is a Dictionary with the names of the members of ign::VesselPart.
	void set_parts(const godot::Array &parts);
	// Part names whose mounting face is open in the current assembly.
	godot::Dictionary get_open_nacelles() const;
	// Triangles of all visible parts, in the axes of the vessel. The air forces follow from them; the
	// calculation takes a moment and happens in the background.
	// Optional ordered part name -> exclusive end in the face vertex array.
	// Optional part name -> extra thermal triangles in vessel coordinates (not pressure faces).
	void set_shape(const godot::PackedVector3Array &faces, bool paired = false, const godot::Dictionary &part_ends = {}, const godot::Dictionary &thermal_faces = {});
	// Flow points downstream in vessel axes. Empty until current ownership is available.
	godot::Dictionary get_exposed_areas(const godot::Vector3 &flow);
	static godot::Dictionary build_wing(const godot::Array &sections, double dihedral, bool port, const godot::Vector3 &cut);
	bool is_shape_ready(); // Until then the air presses on the shape before.

	void set_throttle(double value) { controls.throttle = value; }
	double get_throttle() const { return controls.throttle; }
	void set_afterburner(bool value) { controls.afterburner = value; }
	bool get_afterburner() const { return controls.afterburner; }
	void set_airbrakes(bool held) { controls.airbrakes = held; }
	bool get_airbrakes() const { return controls.airbrakes; }
	void set_turn(const godot::Vector3 &value) {
		controls.turn = { value.x, value.y, value.z };
		controls.jet_stick = false;
	}
	void set_jet_turn(const godot::Vector3 &value) {
		set_turn(value);
		controls.jet_stick = true;
	}
	godot::Vector3 get_turn() const { return godot::Vector3(controls.turn.x, controls.turn.y, controls.turn.z); }
	void set_hold(int value) { controls.hold = static_cast<ign::Controls::Hold>(value); }
	int get_hold() const { return static_cast<int>(controls.hold); }
	// `pointer`: what shall look there, in the axes of the vessel. Usually the nose.
	void aim(IgnWorldView *world, const godot::Vector3 &direction, const godot::Vector3 &pointer);

	// Cold gas: the switch, and the wanted push besides turning, m/s^2 in the axes of the world.
	void set_uses_gas(bool value) { controls.jets = value; }
	bool get_uses_gas() const { return controls.jets; }
	void push(IgnWorldView *world, const godot::Vector3 &acceleration);
	double get_push_limit(IgnWorldView *world, const godot::Vector3 &direction) const; // m/s^2
	bool has_jets() const { return vessel.has_jets(); }
	double get_gas() const { return vessel.gas(); }
	double get_gas_capacity() const { return vessel.gas_capacity(); }
	double get_gas_speed() const { return vessel.gas_speed(); }

	// Docking. Both become one vessel, this one is steered. The names of the parts must differ. Returns the
	// axes of the other one in those of this one.
	godot::Transform3D join(const godot::Ref<IgnVessel> &other, const godot::StringName &port, const godot::StringName &other_port, int id, int other_id);
	// The numbers of the ships that are joined here; empty if it is alone.
	godot::PackedInt32Array get_members() const;
	int get_active() const { return vessel.active; }
	int get_member_of(const godot::StringName &part) const;
	// Separates at this port. "vessel", "moved" (old axes in the new ones of what leaves). Empty: not docked.
	godot::Dictionary undock(const godot::StringName &port);
	// Steers another one of the ships. Returns the old axes in the new ones.
	godot::Transform3D control(int id);
	// Ships that were docked in the hangar get numbers, from `next_id` on: "id" and "seat" (name of the part).
	godot::Array name_ships(int own_id, int next_id);
	void renumber(int from, int to) { vessel.renumber(from, to); }
	godot::Transform3D get_moved() const; // Old axes in the new ones, for a part that fell off.
	// Groups of tanks between docking ports: "key", "member", "fuel", "capacity".
	godot::Array get_tanks() const;
	// Up to `amount` kg from all others into this group. Returns how much it was.
	double pump(const godot::StringName &key, double amount);
	godot::Ref<IgnVessel> copy() const;
	void rename(const godot::StringName &part, const godot::StringName &name);
	bool is_port_free(const godot::StringName &part) const;
	bool is_alone() const { return vessel.members.size() < 2; }
	// Places and directions of all ports that are free: "name", "at", "axis" (world), "own_at", "own_axis" (vessel).
	godot::Array get_free_ports(IgnWorldView *world) const;
	godot::PackedStringArray get_docked_ports() const; // One name for each connection.
	// Another vessel seen from this one, at the time of this one: "place", "velocity" (world axes, exact also
	// far away), "distance", "speed", "same_body".
	godot::Dictionary get_relative(IgnWorldView *world, const godot::Ref<IgnVessel> &other) const;
	// Turns it: N m s, world axes.
	void twist(IgnWorldView *world, const godot::Vector3 &impulse);

	// To another vessel. Burns as in predict(): eight numbers, or nothing. `arrives`: 0, or a fixed time.
	godot::PackedFloat64Array plan_meeting(IgnWorldView *world, const godot::Ref<IgnVessel> &other, double behind, double arrives) const;
	// "found", "time", "distance", "speed", "place", "other": along the path of predict().
	godot::Dictionary get_closest(IgnWorldView *world, const godot::Ref<IgnVessel> &other, double horizon) const;
	// From the ground into the plane of another one: "wait" (s), "off" (degrees then), "direction" (world).
	godot::Dictionary get_launch_window(IgnWorldView *world, const godot::Ref<IgnVessel> &other) const;

	// Flies for `delta` seconds of the game, in one go or in many small steps. False if it has hit
	// the ground of a body.
	bool fly(IgnWorldView *world, double delta, bool stop_on_failure = false);
	// Long times without engines and air: exact and quick. Spin is stopped.
	bool coast(IgnWorldView *world, double delta);

	// Without the eyes of a player: until this time (s), through space in long steps and through the air
	// in short ones, without engines. `burns_up`: nothing protects it from the heat of the air.
	enum Fate { FLIES, HITS, BURNT };
	int drift(IgnWorldView *world, double until, bool burns_up, bool stop_on_failure = false);
	// Height of the lowest corner of its shape above the ground, m. The shape is taken as a box.
	double get_clearance(IgnWorldView *world) const;
	double get_sea_clearance(IgnWorldView *world) const; // The same above water only. Over land: infinite.
	// Lies or stands on the ground from now on: where it is, or put down exactly onto the ground.
	void begin_rest(IgnWorldView *world);
	void settle(IgnWorldView *world);
	// Goes along with the ground on which it rests, until now.
	void keep(IgnWorldView *world);
	// Contacts with other vessels, everywhere, also in space. Places and vectors in the world.
	double get_yield(IgnWorldView *world, const godot::Vector3 &at, const godot::Vector3 &direction) const; // m/s per N s
	godot::Vector3 get_velocity_at(IgnWorldView *world, const godot::Vector3 &at) const; // Over the ground.
	void hit(IgnWorldView *world, const godot::Vector3 &at, const godot::Vector3 &impulse); // N s
	void shift(IgnWorldView *world, const godot::Vector3 &offset);
	// The same as hit(), exact also far from the origin of the world. `lever`: from the centre of mass, world axes.
	void kick(IgnWorldView *world, const godot::Vector3 &impulse, const godot::Vector3 &lever);
	// What the path of predict() runs into: "kind" (air, ground), "body", "time". Empty: nothing.
	godot::Dictionary get_danger(IgnWorldView *world) const;
	// For the last metres of a landing: the flattest place close below, and the way to a place.
	godot::Vector2 get_flat_place(IgnWorldView *world, double wide) const;
	godot::Vector3 get_way_over_ground(IgnWorldView *world, double latitude, double longitude) const;

	// Where the origin of the vessel is, and how it moves.
	godot::Transform3D get_transform(IgnWorldView *world) const;
	godot::Vector3 get_center_of_mass() const;
	double get_mass() const;
	godot::Vector3 get_inertia() const;
	godot::Vector3 get_ground_velocity(IgnWorldView *world) const; // Of the centre of mass.
	godot::Vector3 get_ground_spin(IgnWorldView *world) const;
	void set_surface_pose() { vessel.set_surface_pose(vessel.mass().center, controls.turn); }
	void from_body(IgnWorldView *world, const godot::Transform3D &transform, const godot::Vector3 &velocity, const godot::Vector3 &spin);
	// Force and torque for a RigidBody3D, with gravity, and burns the fuel for this step.
	godot::PackedVector3Array get_push(IgnWorldView *world, double delta);

	int get_stage() const { return vessel.current_stage(); }
	// Returns what falls off, as vessels of their own.
	godot::Array activate_stage();
	bool set_brake_chutes(bool deploy) { return vessel.set_brake_chutes(deploy); }
	bool overheated() const { return vessel.overheated(); }
	godot::Array fracture(const godot::PackedStringArray &lost, const godot::StringName &preferred);
	godot::PackedStringArray get_part_names() const;
	// For flames, nozzles and parachutes: a Dictionary for each part.
	godot::Dictionary get_part_state(const godot::StringName &name) const;
	godot::Array get_stages(double mach = -1.0, double height = 0.0) const;
	bool has_thrust() const { return vessel.has_thrust(); }

	// Everything that instruments show.
	godot::Dictionary get_instruments(IgnWorldView *world) const;

	// Where the capsule will come down: "lands", "wait" (s until then), "latitude", "longitude",
	// "sun" (degrees above the horizon at that moment). `brake_to`: height of the lowest point of
	// the path after braking now; -1: without braking.
	godot::Dictionary get_landing(IgnWorldView *world, double brake_to) const;
	// The same with the best moment to brake, to land close to a place of the same body: "brake_in" (s).
	godot::Dictionary get_way_to(IgnWorldView *world, double latitude, double longitude, double brake_to) const;

	// Planned burns: four numbers each, time (s), then change of speed forward, sideways, outward (m/s).
	// Calculates the path with these burns, for the map and for all functions below.
	void predict(IgnWorldView *world, const godot::PackedFloat64Array &burns);
	bool has_path() const { return !path.legs.empty(); }
	const ign::Prediction &get_prediction() const { return path; }
	const ign::Prediction &get_coast() const { return unpowered; }
	double first_ignition() const { return planned.empty() ? HUGE_VAL : planned.front().time - 0.5 * planned.front().lasts; }
	// One Dictionary for each body on the way: "body", "begins" and "ends" (s), "lowest", "lowest_time",
	// "highest" (heights in m, -1 if there is none), "hits".
	godot::Array get_legs(IgnWorldView *world) const;
	godot::Array get_coast_legs(IgnWorldView *world) const;
	// Ready-made burns: four numbers, or nothing if there is no way. Heights above the surface, m.
	godot::PackedFloat64Array plan_round(IgnWorldView *world, bool at_highest) const;
	godot::PackedFloat64Array plan_to_moon(IgnWorldView *world, const godot::StringName &body, double height, double hours) const;
	godot::PackedFloat64Array plan_again(IgnWorldView *world, const godot::PackedFloat64Array &burns, const godot::StringName &body, double height, double arrives) const;
	// To another planet. `height`: of the orbit there; 0: straight into the air. Times in s.
	godot::Dictionary find_transfer(IgnWorldView *world, const godot::StringName &from, const godot::StringName &to, double height, double first, double last) const;
	godot::Dictionary get_transfer(IgnWorldView *world, const godot::StringName &from, const godot::StringName &to, double height, double departs, double arrives) const;
	godot::Dictionary get_transfer_chart(IgnWorldView *world, const godot::StringName &from, const godot::StringName &to, double height, double first, double last, int wide, int high) const;
	godot::PackedFloat64Array plan_transfer(IgnWorldView *world, const godot::StringName &body, double height, double departs, double arrives) const;
	godot::PackedFloat64Array plan_home(IgnWorldView *world, double height) const;
	godot::PackedFloat64Array plan_correction(IgnWorldView *world, const godot::StringName &body, double height, double time, double arrives) const;

	// The burn that is next: its whole change of speed, and what is still missing while it goes on.
	godot::Vector3 get_burn(IgnWorldView *world) const;
	void begin_burn();
	void end_burn() { burning = false; }
	bool is_burning() const { return burning; }
	godot::Vector3 get_burn_left(IgnWorldView *world) const;
	godot::PackedFloat64Array get_burn_left_as_plan() const; // For saving in the middle of it.
	double get_burn_time(double speed_change) const { return vessel.burn_time(speed_change); }

	// Landing without air: thrust to come to a stop at this height above the ground. Above 1: too late.
	double get_braking_throttle(IgnWorldView *world, double stop_height) const;
	// "body", "latitude", "longitude" (degrees), "height" above the ground, m.
	godot::Dictionary get_place(IgnWorldView *world) const;
	godot::Dictionary get_last_burn(IgnWorldView *world, double reserve, double horizon) const; // See ign::Vessel::LastBurn.
	// The next moment to brake down to `brake_to`, so that it lands in daylight: "brake_in" and the
	// values of get_landing().
	godot::Dictionary get_way_to_daylight(IgnWorldView *world, double brake_to) const;

	// Height of the point where the air pushes from the side, axes of the vessel. NaN without a shape.
	double get_air_center();
	godot::Dictionary test_aircraft(const godot::Vector3 &turn, double fuel);
	// Nothing burns any more and the next stage has an engine, or all that it drops has burnt out.
	bool next_stage_is_due() const { return vessel.next_stage_is_due(); }
	bool has_engines() const { return vessel.has_engines(); }
	bool has_sleeping_engines() const { return vessel.has_sleeping_engines(); }

	double get_time() const { return vessel.flight.time; }
	godot::Dictionary write() const;
	void read(const godot::Dictionary &data);

	const ign::Vessel &core() const { return vessel; }
	// Waits for calculations in the background and forgets their results. At the end of the program.
	static void forget_wind_tables();

protected:
	static void _bind_methods();

private:
	void take_shape();
	ign::Vessel::Landing find_landing(IgnWorldView *world, const ign::Flight &start, double brake_to) const;

	double reach_down(const ign::Vec3 &up) const; // From the centre of mass to the lowest corner, m.

	ign::Vessel vessel;
	ign::Controls controls;
	ign::Vec3 low, high; // Corners of the box around its shape.
	ign::Vec3 rest_place; // On the ground: in the axes that turn with the body.
	ign::Quat rest_turn;
	double hot = 0.0; // Seconds in air that is hot enough to destroy it.
	ign::Prediction path, unpowered;
	std::vector<ign::Burn> planned;
	bool burning = false;
	ign::Vec3 burn_total, pushed_before;
	ign::Vessel::Forces last;
	std::shared_future<ign::WindTable> new_wind;
};

VARIANT_ENUM_CAST(IgnVessel::Hold);
VARIANT_ENUM_CAST(IgnVessel::Fate);
