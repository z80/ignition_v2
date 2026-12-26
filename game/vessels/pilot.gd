class_name Pilot
extends Node
## The hands of the player on the controls of a vessel.

##
## Three switches build on each other, and each has a lamp on the screen:
## ATT holds the attitude, AIM turns the nose to a target, AP flies by itself.

enum Aim { NONE, FORWARD, BACKWARD, RING }

const BLINKS := 3.0 ## s

@export var vessel: Vessel
var guide := FlightGuide.new()
var holds := true ## ATT
var aim := Aim.NONE ## AIM
## AP. Whether it goes on or off: afterwards nothing is left of an old aim, and the attitude is held.
var autopilot := false:
	set(value):
		if value == autopilot:
			return
		autopilot = value
		holds = true
		aim = Aim.NONE
		blinks = 0.0
var blinks := 0.0 ## Seconds for which the lamp still shows that the autopilot has switched itself off.
var active := false
var message := "" ## An answer that the guide could not give in its sentence.

var _wait := 0.0
var _hurried := false
var _was_flying := false
var _message_left := 0.0
var _last_aim := Aim.RING


func take(new_vessel: Vessel) -> void:
	if vessel != new_vessel:
		guide = FlightGuide.new()
	vessel = new_vessel
	message = ""
	vessel.is_followed = true
	autopilot = false
	holds = true
	aim = Aim.NONE
	blinks = 0.0
	active = true
	Actions.activate(Actions.Set.FLIGHT)


func release() -> void:
	active = false
	if vessel:
		vessel.core.turn = Vector3.ZERO


func _process(delta: float) -> void:
	if not active or vessel == null or vessel.state == Vessel.State.DESTROYED:
		return
	_message_left -= delta
	blinks = maxf(blinks - delta, 0.0)
	if _message_left < 0.0:
		message = ""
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
		# The hands of the player come first, and nothing turns the nose back afterwards.
		autopilot = false
		aim = Aim.NONE
	core.turn = turn
	if autopilot:
		_fly_by_itself(delta)
	else:
		var change := Input.get_axis(&"throttle_down", &"throttle_up")
		core.throttle = clampf(core.throttle + change * delta * 0.7, 0.0, 1.0)
	var direction := Vector3.ZERO
	match get_aim():
		Aim.FORWARD:
			direction = _flight_direction()
		Aim.BACKWARD:
			direction = -_flight_direction()
		Aim.RING:
			direction = guide.direction
	if direction != Vector3.ZERO and turn == Vector3.ZERO:
		core.hold = IgnVessel.HOLD_DIRECTION
		core.aim(vessel.world, direction)
	else:
		core.hold = IgnVessel.HOLD_ATTITUDE if holds else IgnVessel.HOLD_OFF


# --- The three switches

## What the nose follows now. The autopilot always follows the ring.
func get_aim() -> Aim:
	return Aim.RING if autopilot else aim


func toggle_hold() -> void:
	if autopilot:
		autopilot = false # Taking over: the attitude stays.
		return
	holds = not holds
	aim = Aim.NONE # An aim needs the attitude control.


func toggle_aim(target: Aim) -> void:
	var before := aim
	autopilot = false
	aim = target if before != target else Aim.NONE
	if aim != Aim.NONE:
		holds = true
		_last_aim = aim


## For the lamp: off, or on with the target of the last time.
func toggle_any_aim() -> void:
	toggle_aim(aim if aim != Aim.NONE else (Aim.RING if autopilot else _last_aim))


func toggle_autopilot() -> void:
	autopilot = not autopilot
	_was_flying = false
	if autopilot and guide.is_idle:
		_go_on()


## Not by the player: the lamp blinks, so that he notices.
func _switch_itself_off() -> void:
	autopilot = false
	blinks = BLINKS


## In the air the motion against the air counts, in space the orbit.
func _flight_direction() -> Vector3:
	var i := vessel.instruments
	return i["surface_direction"] if i["height"] < vessel._top_of_air() else i["orbit_direction"]


func _fly_by_itself(delta: float) -> void:
	_wait -= delta * vessel.warp
	if vessel.state == Vessel.State.RESTING and _was_flying:
		_switch_itself_off() # The rest of the way is on foot.
		_was_flying = false
		vessel.core.throttle = 0.0
		return
	_was_flying = vessel.state != Vessel.State.RESTING
	var wanted := guide.throttle
	vessel.core.throttle = wanted
	if guide.wants_legs:
		vessel.legs_out = true
	if guide.wants_stage and _wait <= 0.0:
		_wait = 1.0
		vessel.activate_stage()
	if guide.is_idle and vessel.destination != &"" and vessel.core.throttle == 0.0:
		_go_on()
	if guide.may_hurry and not _hurried:
		vessel.warp_index = Vessel.WARPS.size() - 1 # Only once, so that the player can still choose.
	_hurried = guide.may_hurry


func _go_on() -> void:
	var problem := guide.next_step(vessel)
	message = problem
	_message_left = 4.0
	if problem != "" and autopilot:
		_switch_itself_off()


func _unhandled_input(event: InputEvent) -> void:
	if not active or vessel == null:
		return
	if event.is_action_pressed(&"stage"):
		# The first press starts the engines at full thrust, so something happens.
		var waited := vessel.state == Vessel.State.RESTING and vessel.core.throttle == 0.0
		if waited:
			vessel.core.throttle = 1.0
		vessel.stop_warp()
		if not (waited and vessel.core.has_thrust()): # On the Moon the engine is already there.
			vessel.activate_stage()
	elif event.is_action_pressed(&"throttle_full"):
		vessel.core.throttle = 1.0
	elif event.is_action_pressed(&"throttle_cut"):
		vessel.core.throttle = 0.0
		autopilot = false
	elif event.is_action_pressed(&"stabilise"):
		toggle_hold()
	elif event.is_action_pressed(&"aim_forward"):
		toggle_aim(Aim.FORWARD)
	elif event.is_action_pressed(&"aim_backward"):
		toggle_aim(Aim.BACKWARD)
	elif event.is_action_pressed(&"aim_guide"):
		toggle_aim(Aim.RING)
	elif event.is_action_pressed(&"autopilot"):
		toggle_autopilot()
	elif event.is_action_pressed(&"next_step"):
		_go_on() # Only plans. It does not touch the switches.
	elif event.is_action_pressed(&"legs"):
		vessel.legs_out = not vessel.legs_out
	elif event.is_action_pressed(&"time_faster"):
		vessel.change_warp(1)
	elif event.is_action_pressed(&"time_slower"):
		vessel.change_warp(-1)
