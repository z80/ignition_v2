class_name Pilot
extends Node
## The hands of the player on the controls of a vessel.

enum Aim { FREE, ATTITUDE, FORWARD, BACKWARD, GUIDE }

@export var vessel: Vessel
var guide := FlightGuide.new()
var aim := Aim.ATTITUDE
var autopilot := false
var active := false

var _wait := 0.0
var _hurried := false


func take(new_vessel: Vessel) -> void:
	vessel = new_vessel
	vessel.is_followed = true
	aim = Aim.ATTITUDE
	autopilot = false
	active = true
	guide.goal = FlightGuide.Goal.ORBIT if vessel.has_part(&"MainEngine") else FlightGuide.Goal.RETURN
	Actions.activate(Actions.Set.FLIGHT)


func release() -> void:
	active = false
	if vessel:
		vessel.core.turn = Vector3.ZERO


func _process(delta: float) -> void:
	if not active or vessel == null or vessel.state == Vessel.State.DESTROYED:
		return
	guide.update(vessel)
	vessel.next_event = guide.waits
	var core := vessel.core
	# Pitch around the right wing, yaw around the back, roll around the nose.
	var turn := Vector3(
		Input.get_axis(&"pitch_up", &"pitch_down"),
		Input.get_axis(&"roll_right", &"roll_left"),
		Input.get_axis(&"yaw_right", &"yaw_left"))
	if turn != Vector3.ZERO:
		if vessel.warp_index > 0:
			vessel.stop_warp()
		if autopilot or aim > Aim.ATTITUDE:
			autopilot = false
			aim = Aim.ATTITUDE
	core.turn = turn
	if autopilot:
		_fly_by_itself(delta)
	else:
		var change := Input.get_axis(&"throttle_down", &"throttle_up")
		core.throttle = clampf(core.throttle + change * delta * 0.7, 0.0, 1.0)
	var direction := Vector3.ZERO
	match Aim.GUIDE if autopilot else aim:
		Aim.FORWARD:
			direction = _flight_direction()
		Aim.BACKWARD:
			direction = -_flight_direction()
		Aim.GUIDE:
			direction = guide.direction
	if direction != Vector3.ZERO and turn == Vector3.ZERO:
		core.hold = IgnVessel.HOLD_DIRECTION
		core.aim(vessel.world, direction)
	else:
		core.hold = IgnVessel.HOLD_OFF if aim == Aim.FREE else IgnVessel.HOLD_ATTITUDE


## In the air the motion against the air counts, in space the orbit.
func _flight_direction() -> Vector3:
	var i := vessel.instruments
	return i["surface_direction"] if i["height"] < vessel._top_of_air() else i["orbit_direction"]


func _fly_by_itself(delta: float) -> void:
	_wait -= delta * vessel.warp
	vessel.core.throttle = guide.throttle
	if guide.may_hurry and not _hurried:
		vessel.change_warp(4) # Only once, so that the player can still choose.
	_hurried = guide.may_hurry
	if guide.wants_stage and _wait <= 0.0:
		_wait = 1.0
		vessel.activate_stage()


func _unhandled_input(event: InputEvent) -> void:
	if not active or vessel == null:
		return
	if event.is_action_pressed(&"stage"):
		# The first press starts the engines at full thrust, so something happens.
		if vessel.state == Vessel.State.RESTING and vessel.core.throttle == 0.0:
			vessel.core.throttle = 1.0
		vessel.stop_warp()
		vessel.activate_stage()
	elif event.is_action_pressed(&"throttle_full"):
		vessel.core.throttle = 1.0
	elif event.is_action_pressed(&"throttle_cut"):
		vessel.core.throttle = 0.0
		autopilot = false
	elif event.is_action_pressed(&"stabilise"):
		aim = Aim.FREE if aim != Aim.FREE else Aim.ATTITUDE
	elif event.is_action_pressed(&"aim_forward"):
		aim = Aim.FORWARD if aim != Aim.FORWARD else Aim.ATTITUDE
	elif event.is_action_pressed(&"aim_backward"):
		aim = Aim.BACKWARD if aim != Aim.BACKWARD else Aim.ATTITUDE
		if vessel.instruments["periapsis"] > vessel._top_of_air() - 500.0:
			guide.return_home()
	elif event.is_action_pressed(&"aim_guide"):
		aim = Aim.GUIDE if aim != Aim.GUIDE else Aim.ATTITUDE
	elif event.is_action_pressed(&"autopilot"):
		autopilot = not autopilot
		if vessel.instruments["periapsis"] > vessel._top_of_air() - 500.0:
			guide.return_home()
	elif event.is_action_pressed(&"time_faster"):
		vessel.change_warp(1)
	elif event.is_action_pressed(&"time_slower"):
		vessel.change_warp(-1)
