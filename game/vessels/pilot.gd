class_name Pilot
extends Node
## The hands of the player on the controls of a vessel. When he leaves, a copy stays on board
## (Vessel.own_pilot): with AP on it flies on without him, otherwise it only remembers the switches.
##
## Three switches build on each other, and each has a lamp on the screen:
## ATT holds the attitude, AIM turns the nose to a target, AP flies by itself.

enum Aim { NONE, FORWARD, BACKWARD, RING, TARGET }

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
var warp_event := {}
var _has_stopped := false ## The clock has slowed down for what comes next, and may run again.


func take(new_vessel: Vessel) -> void:
	vessel = new_vessel
	vessel.is_followed = true
	message = ""
	if vessel.own_pilot:
		_become(vessel.own_pilot)
		vessel.own_pilot.queue_free()
		vessel.own_pilot = null
	else:
		guide = FlightGuide.new()
		autopilot = false
		holds = not vessel.aircraft
		aim = Aim.NONE
		_was_flying = false
	if vessel.state == Vessel.State.RESTING:
		_was_flying = false # Whoever starts from here has not just landed.
	blinks = 0.0
	active = true
	Actions.activate(Actions.Set.FLIGHT)


## The vessel goes on without the player, with everything switched as it is now.
func let_go() -> void:
	cancel_event()
	active = false
	if vessel == null:
		return
	if is_instance_valid(vessel) and vessel.state != Vessel.State.DESTROYED:
		vessel.core.turn = Vector3.ZERO
		vessel.brakes = false
		vessel.is_followed = false
		vessel.get_pilot()._become(self)
	vessel = null
	guide = FlightGuide.new()
	autopilot = false


func _become(other: Pilot) -> void:
	guide = other.guide
	autopilot = other.autopilot
	holds = other.holds
	aim = other.aim
	_last_aim = other._last_aim
	_was_flying = other._was_flying
	_hurried = true # Whoever comes on board wants to look around first.


func write() -> Dictionary:
	return {"guide": guide.write(), "autopilot": autopilot, "holds": holds, "aim": aim}


func read(data: Dictionary) -> void:
	guide.read(data.get("guide", {}))
	autopilot = data.get("autopilot", false)
	holds = data.get("holds", true)
	aim = int(data.get("aim", Aim.NONE)) as Aim


## Without the player, until this moment: in long steps while nothing happens, in short ones when it
## matters. The same guide and the same engines as under his eyes.
func fly_alone(until: float) -> void:
	const MOST_STEPS := 700 ## In one picture. What is left follows in the next one.
	var core := vessel.core
	var step := 0.0
	for count in MOST_STEPS:
		var left := until - core.get_time()
		if left < 1.0e-4 or vessel.state != Vessel.State.FLYING or not autopilot:
			return
		vessel.look(step)
		guide.update(vessel)
		_fly_by_itself(step)
		if not autopilot:
			return
		_steer()
		var quiet := core.throttle == 0.0 and guide.push == Vector3.ZERO and not guide.wants_stage and (guide.may_hurry or guide.is_idle)
		if quiet:
			step = minf(left, maxf(guide.waits, 0.25))
		else:
			step = minf(left, 0.1 if vessel.instruments["ground_height"] < 3000.0 else 0.25)
		vessel.go_on(step, quiet)


## Without the player and without AP: exactly as he has left it. The same thrust, ATT and AIM, until the tanks are empty;
## stages are for the autopilot.
func carry_on(until: float) -> void:
	const MOST_STEPS := 700
	var core := vessel.core
	var step := 0.0
	for count in MOST_STEPS:
		var left := until - core.get_time()
		if left < 1.0e-4 or not carries_on():
			return
		steer_unwatched(step)
		step = minf(left, 0.1 if vessel.instruments["ground_height"] < 3000.0 else 0.25)
		vessel.go_on(step, false)


## The nose follows its aim, also without engines: a booster that falls tail first goes on like that.
func steer_unwatched(step: float) -> void:
	vessel.look(step)
	if aim == Aim.RING:
		guide.update(vessel)
	_steer()


## Do the engines push, although nobody looks and AP is off?
func carries_on() -> bool:
	return not active and not autopilot and vessel.state == Vessel.State.FLYING and vessel.is_pushing()


## Does the crew work at this moment, so that time must not run too fast?
func is_busy() -> bool:
	return carries_on() or autopilot and not (guide.may_hurry or guide.is_idle)


## So close to another ship that every second matters?
func is_docking() -> bool:
	return autopilot and not guide.close.is_empty() and guide.close["ahead"] < 60.0


## Both ships are one now. The rest is up to the player.
func finish_docking(other_name: String) -> void:
	guide.set_goal(FlightGuide.Goal.STAY)
	if vessel:
		vessel.core.uses_gas = false
	if vessel and vessel.mother_id > 0 and vessel.ships.has(vessel.mother_id):
		message = "Docked with %s." % other_name # The mission goes on: home.
		_message_left = 4.0
		return
	if autopilot:
		_switch_itself_off()
	message = "Docked with %s. %s: undock, or steer the other ship." % [other_name, Actions.label(&"undock")]
	_message_left = 7.0


func _process(delta: float) -> void:
	if not active or vessel == null or vessel.state == Vessel.State.DESTROYED:
		return
	_message_left -= delta
	blinks = maxf(blinks - delta, 0.0)
	if _message_left < 0.0:
		message = ""
	guide.update(vessel)
	_forget_missed_burn()
	var core := vessel.core
	# Pitch around the right wing, yaw around the back, roll around the nose.
	var turn := Vector3(
		Input.get_axis(&"pitch_up", &"pitch_down"),
		Input.get_axis(&"roll_right", &"roll_left"),
		Input.get_axis(&"yaw_right", &"yaw_left"))
	# Aircraft use +Z as up: nose-up is +X, right wing down is +Y.
	# Keep the original rocket camera convention for other craft.
	if vessel.has_control_surfaces:
		turn.x = -turn.x
		turn.y = -turn.y
	if turn != Vector3.ZERO:
		if vessel.warp_index > 0:
			vessel.stop_warp()
		# The hands of the player come first, and nothing turns the nose back afterwards.
		autopilot = false
		aim = Aim.NONE
	if vessel.jet_cockpit and vessel.aircraft:
		# The flight core schedules each axis at the current dynamic pressure.
		core.set_jet_turn(turn)
	else:
		core.turn = turn
	vessel.brakes = Input.is_action_pressed(&"wheel_brake")
	if core.airbrakes and vessel.warp_index > 0:
		vessel.stop_warp()
	if autopilot:
		_fly_by_itself(delta)
	else:
		var change := Input.get_axis(&"throttle_down", &"throttle_up")
		core.throttle = clampf(core.throttle + change * delta * 0.7, 0.0, 1.0)
	_steer()
	vessel.next_event = _get_next_event()
	_update_event()


## When the clock slows down, s from now. Without the autopilot only once: whoever makes the time pass again
## does not want this burn. And never for a journey that has not begun.
func _get_next_event() -> float:
	var waits := guide.waits
	# The guide can create a burn on this very frame, before _follow_plan
	# has had a chance to set its countdown. Never coast past ignition.
	if is_inf(waits) and vessel.get_burn_count() > 0 and not vessel.core.is_burning():
		var duration := vessel.core.get_burn_time(vessel.core.get_burn_left(vessel.world).length())
		waits = maxf(vessel.plan[0] - vessel.core.get_time() - 0.5 * duration, 0.0)
	if autopilot:
		_has_stopped = false
		return waits
	if vessel.get_burn_count() == 0 and guide.goal in [FlightGuide.Goal.TRAVEL, FlightGuide.Goal.GO_HOME] and not guide.knows_arrival:
		return INF
	if waits > 12.0:
		_has_stopped = false
	elif vessel.warp_index == 0:
		_has_stopped = true
	return INF if _has_stopped else waits


## By hand: what was not done is not in the plan any more, and nothing else depends on it.
func _forget_missed_burn() -> void:
	var core := vessel.core
	if autopilot or vessel.get_burn_count() == 0 or core.is_burning() or core.throttle > 0.0:
		return
	if core.get_time() < vessel.plan[0] + 45.0 + 0.5 * core.get_burn_time(core.get_burn_left(vessel.world).length()):
		return
	discard_burn(0)
	message = "The burn was not made, so it is off the plan. %s plans again." % Actions.label(&"next_step")
	_message_left = 6.0


## Gives the attitude control its target.
func _steer() -> void:
	var core := vessel.core
	if vessel.is_captured:
		core.hold = IgnVessel.HOLD_OFF
		core.push(vessel.world, Vector3.ZERO)
		return
	core.push(vessel.world, guide.push if autopilot else (_get_hand_push() if active else Vector3.ZERO))
	var direction := Vector3.ZERO
	var pointer := Vector3.UP # The nose.
	var port_aim := {}
	match get_aim():
		Aim.FORWARD:
			direction = _flight_direction()
		Aim.BACKWARD:
			direction = -_flight_direction()
		Aim.RING:
			direction = guide.direction
			port_aim = guide.port_aim
		Aim.TARGET:
			if vessel.get_target():
				direction = guide.meeting.get_direction(vessel, vessel.get_target())
				port_aim = guide.meeting.get_port_aim(vessel, vessel.get_target())
	if not port_aim.is_empty():
		direction = port_aim["to"]
		pointer = port_aim["pointer"]
	if direction != Vector3.ZERO and core.turn == Vector3.ZERO:
		core.hold = IgnVessel.HOLD_DIRECTION
		core.aim(vessel.world, direction, pointer)
	else:
		core.hold = IgnVessel.HOLD_ATTITUDE if holds else IgnVessel.HOLD_OFF


## With the keys, as the player sees it: right is right on the screen, and forward is away from him.
func _get_hand_push() -> Vector3:
	if not vessel.core.uses_gas:
		return Vector3.ZERO
	var wish := Vector3(
		Input.get_axis(&"push_left", &"push_right"),
		Input.get_axis(&"push_down", &"push_up"),
		Input.get_axis(&"push_away", &"push_closer"))
	var camera := get_viewport().get_camera_3d()
	if wish == Vector3.ZERO or camera == null:
		return Vector3.ZERO
	var way := (camera.global_basis * wish).normalized()
	return way * vessel.core.get_push_limit(vessel.world, way)


func toggle_gas() -> void:
	vessel.core.uses_gas = not vessel.core.uses_gas and vessel.core.has_jets()
	if not vessel.core.has_jets():
		message = "This ship has no thruster blocks."
		_message_left = 3.0


## Which port of this ship meets which one of the target. An empty name: the best one.
func choose_port(own: bool, port: StringName) -> void:
	if own:
		vessel.own_port = port
	else:
		vessel.target_port = port


func next_port(own: bool) -> void:
	var target := vessel.get_target()
	if target == null:
		message = "First choose a target: %s." % Actions.label(&"target")
		_message_left = 3.0
		return
	var ports := (vessel if own else target).get_ports()
	if ports.is_empty():
		message = "%s has no free docking port." % (vessel if own else target).vessel_name
		_message_left = 3.0
		return
	var names := guide.meeting.get_port_names(vessel, target)
	var now: StringName = names.get("own" if own else "theirs", &"")
	var at := ports.find_custom(func(port: Dictionary) -> bool: return port["name"] == now)
	var next := ports[(at + 1) % ports.size()]
	choose_port(own, next["name"])
	message = "%s port: %s." % ["Own" if own else "Their", next["title"]]
	_message_left = 2.5


## The next nearest ship, and after the last one none.
func choose_target() -> void:
	var others := vessel.fleet.get_ships().filter(func(other: Vessel) -> bool: return other != vessel) if vessel.fleet else []
	others.sort_custom(func(a: Vessel, b: Vessel) -> bool:
		return vessel.core.get_relative(vessel.world, a.core)["distance"] < vessel.core.get_relative(vessel.world, b.core)["distance"])
	var next := others.find(vessel.get_target()) + 1
	set_target(others[next] if next < others.size() else null)


func set_target(other: Vessel) -> void:
	if (other.id if other else 0) != vessel.target_id:
		vessel.forget_ports()
	vessel.target_id = other.id if other else 0
	guide._window = {}
	guide.meeting.reset()
	if guide.goal == FlightGuide.Goal.MEET:
		vessel.set_plan(PackedFloat64Array())
		guide.set_goal(FlightGuide.Goal.STAY)
	message = "Target: %s." % other.vessel_name if other else "No target."
	_message_left = 3.0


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
	if vessel and vessel.aircraft:
		message = "The orbital autopilot cannot fly an aircraft. Use the stick and throttle."
		_message_left = 4.0
		return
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
	if guide.wants_gas:
		vessel.core.uses_gas = true
	if guide.wants_fuel != &"":
		vessel.pump_into = guide.wants_fuel
	if guide.wants_stage and _wait <= 0.0:
		_wait = 1.0
		vessel.activate_stage()
	var is_back := vessel.mother_id > 0 and vessel.ships.has(vessel.mother_id)
	# A local moon excursion must not automatically resume an older Mars/Earth itinerary.
	if guide.is_idle and guide.target in FlightGuide.SMALL_MOONS and vessel.instruments.body == "rust":
		_switch_itself_off()
		return
	if guide.is_idle and (vessel.destination != &"" or vessel.get_target() or is_back) and vessel.core.throttle == 0.0:
		_go_on()
	if guide.may_hurry and not _hurried and active:
		vessel.warp_index = Vessel.WARPS.size() - 1 # Only once, so that the player can still choose.
	_hurried = guide.may_hurry


## Celestial navigation never owns the docking ports or a surface flag.
func set_destination(body: StringName) -> void:
	if vessel.destination == body:
		return
	cancel_event()
	vessel.destination = body
	vessel.wish.clear()
	vessel.itinerary = {"selected": true} if body != &"" else {}
	if guide.goal in [FlightGuide.Goal.TRAVEL, FlightGuide.Goal.GO_HOME]:
		if not vessel.core.is_burning() and vessel.burn_purpose != "Manual":
			vessel.set_plan(PackedFloat64Array())
		guide.set_goal(FlightGuide.Goal.STAY)
	guide.visited = false
	guide.target = body
	message = "Destination: " + FlightGuide.call_body(vessel, body) if body != &"" else "Destination cleared."
	_message_left = 4.0


func discard_burn(index: int) -> void:
	if index < 0 or index >= vessel.get_burn_count() or vessel.core.is_burning():
		return
	cancel_event()
	if vessel.burn_purpose == "Departure" and vessel.itinerary.get("explicit", false):
		vessel.itinerary.stale = "Departure interrupted. Choose a replacement in Mission planner."
	# Subsequent nodes were computed from a state we will no longer reach.
	vessel.set_plan(vessel.plan.slice(0, index * 4), vessel.burn_purpose)
	guide.set_goal(FlightGuide.Goal.STAY)


## Event ids are independent of list order. A change of epoch or reference invalidates a warp.
func events() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not active or vessel == null or vessel.state != Vessel.State.FLYING:
		return result
	var now := vessel.core.get_time()
	var spent := 0.0
	var elapsed := 0.0
	for index in vessel.get_burn_count():
		var k := index * 4
		var speed := Vector3(vessel.plan[k + 1], vessel.plan[k + 2], vessel.plan[k + 3]).length()
		if index == 0 and vessel.core.is_burning():
			speed = vessel.core.get_burn_left(vessel.world).length()
		spent += speed
		var total := vessel.core.get_burn_time(spent)
		var duration := total - elapsed
		elapsed = total
		var purpose := vessel.burn_purpose
		if guide.goal == FlightGuide.Goal.MEET:
			purpose = "Rendezvous"
		var start := vessel.plan[k] - duration * 0.5
		result.append({"id": "burn:%d" % index, "index": index, "at": start, "lead": 45.0,
			"label": "%d · %s" % [index + 1, purpose], "duration": duration, "speed": speed})
	if guide.departs > now:
		result.append({"id": "departure", "at": guide.departs, "lead": 90.0, "label": "Departure window"})
	if guide.review_at > now:
		result.append({"id": "review", "at": guide.review_at, "lead": 60.0, "label": "Course review"})
	var i := vessel.instruments
	for name_ in ["periapsis", "apoapsis"]:
		var wait: float = i["time_to_" + name_]
		if is_finite(wait) and wait > 0.0:
			result.append({"id": name_, "at": now + wait, "lead": 45.0, "label": "Current " + name_})
	for index in range(1, vessel.path.size()):
		var leg: Dictionary = vessel.path[index]
		var title := FlightGuide.call_body(vessel, leg.body)
		if leg.begins > now:
			result.append({"id": "entry:%s:%d" % [leg.body, index], "at": leg.begins, "lead": FlightGuide.ENTRY_LEAD, "label": "Enter " + title})
		if leg.lowest_time > now:
			result.append({"id": "close:%s:%d" % [leg.body, index], "at": leg.lowest_time, "lead": 120.0, "label": "Closest · " + title})
	return result


func warp_to(event: Dictionary) -> void:
	if not active or autopilot or vessel.state != Vessel.State.FLYING or vessel.core.throttle > 0.0 or vessel.core.is_burning():
		message = "For event warp, switch off AP and cut thrust first."
		_message_left = 4.0
		return
	if event.at - event.lead <= vessel.core.get_time():
		message = "Already inside the preparation interval."
		_message_left = 4.0
		return
	warp_event = event.duplicate()
	warp_event.body = vessel.instruments.body
	warp_event.plan = vessel.plan.duplicate()
	vessel.change_warp(Vessel.WARPS.size())
	_update_event()


func cancel_event(reason := "") -> void:
	if warp_event.is_empty():
		return
	warp_event = {}
	if is_instance_valid(vessel):
		vessel.stop_warp()
	if reason != "":
		message = reason
		_message_left = 4.0


func _update_event() -> void:
	if warp_event.is_empty():
		return
	if vessel.warp_index == 0 or autopilot or vessel.core.throttle > 0.0 or vessel.most_warp <= 1.0:
		cancel_event("Event warp interrupted.")
		return
	var now := vessel.core.get_time()
	if vessel.plan != warp_event.plan or vessel.instruments.body != warp_event.body:
		cancel_event("Flight plan or reference changed. Check the next event.")
		return
	for event in events():
		if event.id != warp_event.id:
			continue
		var remaining: float = warp_event.at - now
		if absf(event.at - warp_event.at) > maxf(5.0, remaining * 0.02):
			break
		var left := minf(event.at, warp_event.at) - float(event.lead) - now
		if left <= 8.0:
			cancel_event("Prepare for " + event.label + ".")
		else:
			vessel.next_event = minf(vessel.next_event, left)
		return
	cancel_event("That event has changed or disappeared.")


func plan_next() -> void:
	if not active or not is_instance_valid(vessel):
		return
	var problem := guide.next_step(vessel, false)
	message = problem
	_message_left = 6.0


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
	elif event.is_action_pressed(&"brake_chute"):
		message = vessel.toggle_brake_chutes()
		_message_left = 2.5
	elif event.is_action_pressed(&"afterburner"):
		if vessel.instruments.get("has_reheat", false):
			vessel.core.afterburner = not vessel.core.afterburner
			message = "Afterburner armed · 85% throttle or higher" if vessel.core.afterburner else "Afterburner off"
		else:
			message = "Fit an afterburner to the back of a turbojet first."
		_message_left = 2.0
	elif event.is_action_pressed(&"throttle_cut"):
		vessel.core.afterburner = false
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
	elif event.is_action_pressed(&"aim_target"):
		if vessel.get_target() == null:
			choose_target()
		if vessel.get_target():
			toggle_aim(Aim.TARGET)
	elif event.is_action_pressed(&"gas"):
		toggle_gas()
	elif event.is_action_pressed(&"target"):
		choose_target()
	elif event.is_action_pressed(&"target_port"):
		next_port(false)
	elif event.is_action_pressed(&"own_port"):
		next_port(true)
	elif event.is_action_pressed(&"autopilot"):
		toggle_autopilot()
	elif event.is_action_pressed(&"next_step"):
		plan_next() # The same command as the map button.
	elif event.is_action_pressed(&"legs"):
		if vessel.jet_cockpit and vessel.aircraft:
			if not vessel.toggle_wheels():
				message = "Lift clear of the runway before raising the wheels."
				_message_left = 2.0
		else:
			vessel.legs_out = not vessel.legs_out
	elif event.is_action_pressed(&"time_faster"):
		vessel.change_warp(1)
	elif event.is_action_pressed(&"time_slower"):
		if not warp_event.is_empty():
			cancel_event("Event warp cancelled.")
		else:
			vessel.change_warp(-1)
