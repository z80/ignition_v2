class_name FlightGuide
extends RefCounted
## Knows what a pilot would do next: says it in one sentence, shows the direction, and can also fly.

enum Goal { ORBIT, RETURN }
## On the way to orbit. Every step is finished before the next one begins, so that small changes of the
## path do not make the guide change its mind.
enum Phase { CLIMB, COAST, ROUND, IN_ORBIT }

var goal := Goal.ORBIT
var text := ""
var direction := Vector3.ZERO ## In the world; zero if there is nothing to aim at.
var throttle := 0.0 ## What the guide would set.
var wants_stage := false
var waits := INF ## Seconds until the next push, if there is one to wait for.
var may_hurry := false ## Nothing to do for a while.

const BRAKE_TO := 7500.0 ## Lowest point of the path home, m.

var _phase := Phase.CLIMB
var _brakes := false
var _way := {} ## See IgnVessel.get_way_to().
var _way_from := 0.0


func return_home() -> void:
	if goal != Goal.RETURN:
		goal = Goal.RETURN
		_brakes = false
		_way = {}


func update(vessel: Vessel) -> void:
	var i := vessel.instruments
	direction = Vector3.ZERO
	throttle = 0.0
	wants_stage = false
	waits = INF
	may_hurry = false
	if i.is_empty():
		return
	var up: Vector3 = i["up"]
	var east: Vector3 = i["east"]
	var top := vessel._top_of_air()
	var goal_height := maxf(top + 9500.0, 15000.0)
	var height: float = i["height"]
	var speed: float = i["surface_speed"]
	var falls: bool = i["vertical_speed"] < -1.0
	var stage := vessel.core.get_stage()
	var in_orbit: bool = i["periapsis"] > top - 500.0
	var only_capsule := not vessel.has_part(&"MainEngine") and not vessel.has_part(&"UpperEngine")

	if vessel.state == Vessel.State.RESTING:
		if only_capsule:
			text = "Landed! Press %s to get out." % Actions.label(&"leave_vessel")
		else:
			direction = up
			text = "Press %s to launch." % Actions.label(&"stage")
			throttle = 1.0
			wants_stage = true
			goal = Goal.ORBIT
			_phase = Phase.CLIMB
		return
	if goal == Goal.ORBIT and only_capsule:
		return_home()
	if goal == Goal.ORBIT and falls and not in_orbit and (height < top * 0.6 and speed > 100.0 and i["ground_height"] > 100.0 and not vessel.core.has_thrust()):
		return_home()

	if goal == Goal.ORBIT:
		_to_orbit(vessel, i, up, east, top, goal_height)
		return

	# On the way home.
	if in_orbit or (height > top and i["periapsis"] > BRAKE_TO):
		direction = -i["orbit_direction"]
		if in_orbit and not _brakes:
			_find_way(vessel)
			var left: float = _way.get("brake_in", 0.0) - (vessel.core.get_time() - _way_from)
			if left > 2.0 and _way.get("lands", false):
				text = "To land near the launch pad, brake in %s. Pass the time with %s." % [FlightHud.time(left), Actions.label(&"time_faster")]
				waits = maxf(left - 6.0, 0.0)
				may_hurry = waits > 25.0
				return
			_brakes = true
		var aims: bool = Vector3(i["nose"]).dot(direction) > 0.985
		text = "Turn backwards and brake until the lowest point is below 8 km."
		throttle = 1.0 if aims else 0.0
		return
	direction = -Vector3(i["surface_direction"])
	if stage >= 1 and height < top + 6000.0:
		text = "Only the capsule returns. Drop the rest with %s." % Actions.label(&"stage")
		wants_stage = true
	elif stage == 0:
		may_hurry = height > top + 1000.0
		text = "Press %s: the parachute opens by itself when it is safe." % Actions.label(&"stage")
		wants_stage = height < 12000.0 and speed < 1200.0
	elif i["ground_height"] > 5.0:
		text = "On the way down. The heat shield points forward." if i["ground_height"] > 2500.0 else "The parachute does the rest."
	else:
		text = "Down!"


func _to_orbit(vessel: Vessel, i: Dictionary, up: Vector3, east: Vector3, top: float, goal_height: float) -> void:
	var height: float = i["height"]
	var lead := _burn_time(vessel, i) * 0.5 + 3.0
	var rises: bool = i["vertical_speed"] > 0.0
	match _phase:
		Phase.CLIMB:
			if i["periapsis"] > top + 2500.0:
				_phase = Phase.IN_ORBIT
			elif i["apoapsis"] >= goal_height:
				_phase = Phase.COAST
		Phase.COAST:
			if i["apoapsis"] < top + 3500.0 and height < top - 2000.0:
				_phase = Phase.CLIMB # The air has braked too much.
			elif not rises or i["time_to_apoapsis"] < lead:
				_phase = Phase.ROUND
		Phase.ROUND:
			if i["periapsis"] > top + 2500.0:
				_phase = Phase.IN_ORBIT
		Phase.IN_ORBIT:
			if i["periapsis"] < top - 1000.0:
				_phase = Phase.COAST

	direction = _climb(i, up, east, top, goal_height)
	if _phase == Phase.IN_ORBIT:
		direction = i["orbit_direction"]
		if vessel.core.throttle > 0.0:
			text = "The orbit is round. Engines off with %s." % Actions.label(&"throttle_cut")
		else:
			text = "You are in orbit! Look around, or open the map with %s. To return, press %s." % [Actions.label(&"map"), Actions.label(&"aim_backward")]
		return
	if _phase == Phase.COAST:
		direction = _level(i, up)
		waits = maxf(i["time_to_apoapsis"] - lead, 0.0)
		may_hurry = height > top and waits > 25.0
		if vessel.core.throttle > 0.0:
			text = "High enough. Engines off with %s." % Actions.label(&"throttle_cut")
		else:
			text = "Turn to the ring. At the highest point comes the next push, in %s." % FlightHud.time(waits)
		return

	throttle = 1.0
	if not vessel.core.has_thrust() and vessel.core.get_stage() >= 2:
		text = "The tanks are empty. Press %s for the next stage." % Actions.label(&"stage")
		wants_stage = true
	elif _phase == Phase.CLIMB:
		if height < 700.0:
			text = "Full thrust. Straight up at first."
		else:
			text = "Lean slowly towards the east: keep the nose on the orange ring."
	else:
		# Level, but against rising or sinking, so that the highest point does not run away.
		var missing := maxf(float(i["circular_speed"]) - float(i["orbit_speed"]), 0.0)
		var lift := clampf(-float(i["vertical_speed"]) / (missing + 40.0), -0.3, 0.45)
		direction = (_level(i, up) + up * lift).normalized()
		var low: float = i["periapsis"]
		var now := "below the ground" if low < 0.0 else FlightHud.length(low)
		var wanted := FlightHud.length(top + 2500.0)
		if vessel.core.throttle > 0.0:
			text = "Keep going until the lowest point is at %s. Now: %s, still about %s." % [wanted, now, FlightHud.speed(missing)]
		else:
			text = "Full thrust with %s, nose on the ring, until the lowest point is at %s. Now: %s." % [Actions.label(&"throttle_full"), wanted, now]


func _find_way(vessel: Vessel) -> void:
	if vessel.core.throttle > 0.0:
		_way = {} # The engines change the path.
	if _way.is_empty():
		_way = vessel.core.get_way_to(vessel.world, vessel.home.x, vessel.home.y, BRAKE_TO)
		_way_from = vessel.core.get_time()


func _climb(i: Dictionary, up: Vector3, east: Vector3, top: float, goal_height: float) -> Vector3:
	var high: float = maxf(i["height"] - (500.0 if top > 4000.0 else 100.0), 0.0)
	var lean := minf(sqrt(high / (goal_height * 0.67)), 0.97) * PI / 2.0
	if high > top:
		return _level(i, up)
	return (up * cos(lean) + east * sin(lean)).normalized()


## Along the flight, but level.
func _level(i: Dictionary, up: Vector3) -> Vector3:
	var forward: Vector3 = i["orbit_direction"]
	return (forward - up * forward.dot(up)).normalized()


## About how long the last push into the orbit takes.
func _burn_time(vessel: Vessel, i: Dictionary) -> float:
	var missing := maxf(float(i["circular_speed_at_apoapsis"]) - float(i["speed_at_apoapsis"]), 10.0)
	return missing / maxf(float(i["thrust_to_weight"]) * float(i["gravity"]), 2.0)
