class_name FlightGuide
extends RefCounted
## Knows what a pilot would do next: says it in one sentence, shows the direction, and can also fly.
##
## A flight is a chain of goals. Within a goal, every step is finished before the next one begins, so
## that small changes of the path do not make the guide change its mind.

enum Goal {
	ORBIT, ## From the ground into an orbit.
	STAY, ## Finished for now, in an orbit.
	TRAVEL, ## To the destination, along burns that are planned.
	LAND, ## Without air, with the engine.
	GO_HOME, ## From a moon back to its planet.
	RETURN, ## From an orbit through the air to the ground.
	MEET, ## Another ship, and dock.
}
enum Climb { UP, COAST, ROUND }
enum Landing { DROP, WAIT, LOWER, FALL, BRAKE, TOUCH }

const BRAKE_TO := 7500.0 ## Lowest point of the path home, m.
const MOON_ORBIT := 15000.0 ## m

var goal := Goal.ORBIT
var text := ""
var direction := Vector3.ZERO ## In the world; zero if there is nothing to aim at.
var throttle := 0.0 ## What the guide would set.
var wants_stage := false
var wants_legs := false
var wants_gas := false ## The cold gas thrusters should be on.
var push := Vector3.ZERO ## With cold gas, m/s², in the world.
var close := {} ## Close to a docking port: "ahead", "beside", "lean", "closing", "drift".
var meeting := Meeting.new()
var waits := INF ## Seconds until something has to be done.
var may_hurry := false ## Nothing to do for a while.
var is_idle := false ## Waits for a decision: next_step() goes on.

var visited := false ## Has landed at the destination.
var target := &"" ## Body to which the vessel travels.

var _climb := Climb.UP
var _landing := Landing.DROP
var _way := {} ## See IgnVessel.get_way_to().
var _way_from := 0.0
var _brakes := false
var _corrections := 0
var _next_correction := 0.0
var _needed := 0.0 ## Thrust for braking.
var _needed_at := -1.0 ## s
var _spot := Vector3.INF ## Zero as soon as a flat place to land on is chosen.
var _spot_place := Vector2.ZERO
var _last_direction := Vector3.ZERO
var _window := {} ## See IgnVessel.get_launch_window().
var _window_from := 0.0
var _pushes := PackedFloat64Array() ## Several burns that belong together, as they were planned.


func write() -> Dictionary:
	return {"goal": goal, "climb": _climb, "landing": _landing, "visited": visited, "target": String(target), "brakes": _brakes, "corrections": _corrections, "pushes": _pushes}


func read(data: Dictionary) -> void:
	goal = data.get("goal", Goal.ORBIT)
	_climb = data.get("climb", Climb.UP)
	_landing = data.get("landing", Landing.DROP)
	visited = data.get("visited", false)
	target = StringName(data.get("target", ""))
	_brakes = data.get("brakes", false)
	_corrections = data.get("corrections", 0)
	_pushes = PackedFloat64Array(data.get("pushes", []))
	_way = {}


func set_goal(new_goal: Goal) -> void:
	goal = new_goal
	_climb = Climb.UP
	_landing = Landing.DROP
	_brakes = false
	_way = {}
	_corrections = 0
	_next_correction = 0.0
	_spot = Vector3.INF
	_pushes = PackedFloat64Array()
	meeting.reset()


## `burns`: the way there. Weak engines need several of them.
func travel_to(body: StringName, burns := PackedFloat64Array()) -> void:
	target = body
	set_goal(Goal.TRAVEL)
	_pushes = burns


## After one push of several the next ones follow from what was really flown.
func _plan_the_rest(vessel: Vessel) -> void:
	var was_changed := _pushes.slice(4) != vessel.plan # By the player: then it is his plan.
	_pushes = PackedFloat64Array()
	if goal != Goal.TRAVEL or was_changed or vessel.get_burn_count() == 0:
		return
	var better := vessel.core.plan_again(vessel.world, vessel.plan, target, MOON_ORBIT)
	if not better.is_empty():
		vessel.set_plan(better)
	_pushes = vessel.plan.duplicate()


func return_home() -> void:
	if goal != Goal.RETURN:
		set_goal(Goal.RETURN)


## The decision of the player to go on. Returns what to tell him if it is not possible.
func next_step(vessel: Vessel) -> String:
	var i := vessel.instruments
	var at_home: bool = i["body"] == "home"
	if vessel.state != Vessel.State.FLYING or i["periapsis"] < vessel._top_of_air() - 500.0 or not is_finite(i["apoapsis"]):
		return "First reach an orbit."
	var lander := vessel.get_lander()
	var tired := _get_tired(vessel)
	if tired != "" and vessel.get_target() == null and not visited:
		visited = true # Nothing else will be done any more: home.
		vessel.fleet.news.emit("%s. Without a bed, ten days are enough." % tired)
	if lander > 0 and not at_home and not visited:
		if not vessel.start_lander(lander):
			return "Nothing can be undocked here."
		set_goal(Goal.LAND)
		return ""
	if vessel.mother_id > 0 and vessel.ships.has(vessel.mother_id):
		vessel.leave_lander() # Home with the other ship; that was the last flight of this one.
	if vessel.get_target():
		var problem := meeting.plan(vessel)
		if problem == "":
			set_goal(Goal.MEET)
		return problem
	if vessel.destination != &"" and at_home and not visited:
		var burn := vessel.core.plan_to_moon(vessel.world, vessel.destination, MOON_ORBIT, 60.0)
		if burn.is_empty():
			return "No way found from this orbit."
		vessel.set_plan(burn)
		travel_to(vessel.destination, burn)
	elif at_home:
		return_home()
	elif not visited and not vessel.has_legs():
		visited = true
		return "Without landing legs this ship stays in orbit. %s plans the way home." % Actions.label(&"next_step")
	elif not visited:
		set_goal(Goal.LAND)
	else:
		var burn := vessel.core.plan_home(vessel.world, BRAKE_TO - 500.0)
		if burn.is_empty():
			return "No way found from this orbit."
		vessel.set_plan(burn)
		set_goal(Goal.GO_HOME)
	return ""


func update(vessel: Vessel) -> void:
	var i := vessel.instruments
	direction = Vector3.ZERO
	throttle = 0.0
	wants_stage = false
	wants_legs = false
	wants_gas = false
	push = Vector3.ZERO
	close = {}
	waits = INF
	may_hurry = false
	is_idle = false
	if i.is_empty():
		return
	var top := vessel._top_of_air()
	if vessel.state == Vessel.State.RESTING:
		_on_the_ground(vessel, i)
		return
	if not vessel.core.has_engines():
		return_home()
	if goal == Goal.MEET and vessel.get_target() and vessel.get_burn_count() > 0:
		meeting.correct(vessel, vessel.get_target())
	if vessel.get_burn_count() > 0 and i["height"] > top - 3000.0 and (goal != Goal.LAND or _landing < Landing.LOWER):
		_follow_plan(vessel, i)
		return
	match goal:
		Goal.ORBIT:
			_to_orbit(vessel, i, top)
		Goal.STAY:
			_stay(vessel, i, top)
		Goal.TRAVEL:
			_travel(vessel, i, target)
		Goal.LAND:
			_land(vessel, i)
		Goal.GO_HOME:
			_travel(vessel, i, &"home")
		Goal.RETURN:
			_return(vessel, i, top)
		Goal.MEET:
			_meet(vessel)


func _on_the_ground(vessel: Vessel, i: Dictionary) -> void:
	if not vessel.core.has_engines():
		text = "Landed! Press %s to get out." % Actions.label(&"leave_vessel")
		return
	direction = i["up"]
	throttle = 1.0
	wants_stage = not vessel.core.has_thrust()
	if goal != Goal.ORBIT:
		set_goal(Goal.ORBIT)
	var window := _get_window(vessel)
	if window.get("wait", 0.0) > 20.0:
		waits = window["wait"]
		may_hurry = waits > 25.0
		throttle = 0.0
		wants_stage = false
		text = "Launch in %s, then the pad lies in the plane of %s. Pass the time with %s." % [FlightHud.time(waits), vessel.get_target().vessel_name, Actions.label(&"time_faster")]
		return
	if i["body"] == "home":
		text = "Press %s to launch." % Actions.label(&"stage")
	else:
		visited = true
		text = "Landed on the %s! %s: get out and walk. %s: launch, the guide flies." % [_name_of(vessel, i["body"]), Actions.label(&"leave_vessel"), Actions.label(&"autopilot")]


# --- Into orbit

func _to_orbit(vessel: Vessel, i: Dictionary, top: float) -> void:
	var up: Vector3 = i["up"]
	var east: Vector3 = i["east"]
	var window := _get_window(vessel)
	if window.get("off", 90.0) < 25.0:
		east = window["direction"] # Into the plane of the other ship.
	var height: float = i["height"]
	var has_air := vessel.get_body_def().air != null
	var goal_height := maxf(top + 9500.0, 15000.0) if has_air else MOON_ORBIT
	var enough := top + 2500.0 if has_air else MOON_ORBIT - 4000.0
	var lead := _burn_time(vessel, i) * 0.5 + 3.0
	var rises: bool = i["vertical_speed"] > 0.0
	if i["periapsis"] > enough:
		set_goal(Goal.STAY)
		_stay(vessel, i, top)
		return
	match _climb:
		Climb.UP:
			if i["apoapsis"] >= goal_height:
				_climb = Climb.COAST
		Climb.COAST:
			if i["apoapsis"] < goal_height - 6000.0 and height < top - 2000.0:
				_climb = Climb.UP # The air has braked too much.
			elif not rises or i["time_to_apoapsis"] < lead:
				_climb = Climb.ROUND
	if _climb == Climb.UP and not rises and i["surface_speed"] > 100.0 and i["ground_height"] > 100.0 and not vessel.core.has_thrust() and not vessel.core.has_sleeping_engines():
		return_home()
		return

	if _climb == Climb.COAST:
		direction = _level(i, up)
		waits = maxf(i["time_to_apoapsis"] - lead, 0.0)
		may_hurry = height > top and waits > 25.0
		if vessel.core.throttle > 0.0:
			text = "High enough. Engines off with %s." % Actions.label(&"throttle_cut")
		else:
			text = "Turn to the ring. At the highest point comes the next push, in %s." % FlightHud.time(waits)
		return

	throttle = 1.0
	direction = _climb_direction(i, up, east, top, goal_height, has_air)
	if vessel.core.next_stage_is_due():
		_ask_for_stage(vessel)
	elif _climb == Climb.UP:
		if has_air and height < 700.0:
			text = "Full thrust. Straight up at first."
		else:
			text = "Full thrust. Lean slowly towards the east: keep the nose on the orange ring."
	else:
		# Level, but against rising or sinking, so that the highest point does not run away.
		var missing := maxf(float(i["circular_speed"]) - float(i["orbit_speed"]), 0.0)
		var lift := clampf(-float(i["vertical_speed"]) / (missing + 40.0), -0.3, 0.45)
		direction = (_level(i, up) + up * lift).normalized()
		var low: float = i["periapsis"]
		var now := "below the ground" if low < 0.0 else FlightHud.length(low)
		if vessel.core.throttle > 0.0:
			text = "Keep going until the lowest point is at %s. Now: %s, still about %s." % [FlightHud.length(enough), now, FlightHud.speed(missing)]
		else:
			text = "Full thrust with %s, nose on the ring, until the lowest point is at %s. Now: %s." % [Actions.label(&"throttle_full"), FlightHud.length(enough), now]


func _ask_for_stage(vessel: Vessel) -> void:
	wants_stage = true
	if vessel.core.has_thrust():
		text = "The boosters are burnt out. Drop them with %s." % Actions.label(&"stage")
	else:
		text = "The tanks are empty. Press %s for the next stage." % Actions.label(&"stage")


func _stay(vessel: Vessel, i: Dictionary, top: float) -> void:
	direction = i["orbit_direction"]
	if vessel.path.size() > 1 and vessel.path[0]["body"] == "home" and vessel.path[1]["lowest"] > 0.0 and vessel.path[1]["body"] != "sun":
		# The player has found a way by himself.
		travel_to(StringName(vessel.path[1]["body"]))
		_corrections = 6
		return
	is_idle = true
	if vessel.core.throttle > 0.0:
		text = "The orbit is round. Engines off with %s." % Actions.label(&"throttle_cut")
		return
	if i["periapsis"] < top - 1000.0 and is_finite(i["apoapsis"]) and i["body"] == "home":
		# The player has changed his mind, or the path.
		set_goal(Goal.ORBIT)
		_climb = Climb.COAST
		return
	var next := Actions.label(&"next_step")
	var map := Actions.label(&"map")
	var body := _name_of(vessel, i["body"])
	var target_ship := vessel.get_target()
	var lander := vessel.get_lander()
	var tired := _get_tired(vessel)
	if tired != "" and target_ship == null:
		text = "%s: ten days without a bed. To fly home, press %s." % [tired, next]
	elif lander > 0 and i["body"] != "home" and not visited:
		text = "In orbit around the %s! To go down with %s, press %s. The rest waits here." % [body, vessel.ships[lander]["name"], next]
	elif vessel.mother_id > 0 and vessel.ships.has(vessel.mother_id):
		text = "Everybody is back. To leave %s and plan the way home, press %s." % [vessel.vessel_name, next]
	elif target_ship:
		text = "In orbit. To plan the way to %s, press %s." % [target_ship.vessel_name, next]
	elif i["body"] == "home" and vessel.destination != &"" and not visited:
		text = "You are in orbit! To plan the way to the %s, press %s. The map is on %s." % [_name_of(vessel, vessel.destination), next, map]
	elif i["body"] == "home":
		text = "You are in orbit! Look around, or open the map with %s. To return, press %s." % [map, next]
	elif visited:
		text = "In orbit around the %s. To plan the way home, press %s." % [body, next]
	else:
		text = "In orbit around the %s! To land, press %s." % [body, next]


## "Lin wants to go home", or nothing.
func _get_tired(vessel: Vessel) -> String:
	return vessel.fleet.agency.describe_tired(vessel) if vessel.fleet and vessel.fleet.agency else ""


## When and where to launch, to come into the plane of the ship that we want to meet. Empty: no matter.
func _get_window(vessel: Vessel) -> Dictionary:
	var target := vessel.get_target()
	if target == null or target.state != Vessel.State.FLYING:
		return {}
	var now := vessel.core.get_time()
	if _window.is_empty() or absf(now - _window_from) > 5.0:
		_window = vessel.core.get_launch_window(vessel.world, target.core)
		_window_from = now
	if _window.is_empty():
		return {}
	return {"wait": maxf(_window["wait"] - (now - _window_from), 0.0), "direction": _window["direction"], "off": _window["off"]}


func _meet(vessel: Vessel) -> void:
	var target := vessel.get_target()
	if target == null or target.state != Vessel.State.FLYING:
		set_goal(Goal.STAY)
		return
	var seen := vessel.core.get_relative(vessel.world, target.core)
	if not seen["same_body"]:
		set_goal(Goal.STAY)
	elif seen["distance"] > Meeting.FAR:
		# Missed it, or the player has flown away.
		is_idle = true
		direction = vessel.instruments["orbit_direction"]
		text = "%s is %s away. To plan the way there, press %s." % [target.vessel_name, FlightHud.length(seen["distance"]), Actions.label(&"next_step")]
	else:
		meeting.approach(vessel, target, self)


func _climb_direction(i: Dictionary, up: Vector3, east: Vector3, top: float, goal_height: float, has_air: bool) -> Vector3:
	if not has_air:
		# Up only as long as necessary; then almost level, fast enough upwards to reach the height.
		if i["ground_height"] < 150.0 or i["vertical_speed"] < 8.0 and i["ground_height"] < 600.0:
			return up
		var missing := maxf(goal_height - float(i["height"]), 0.0)
		var wanted := sqrt(2.0 * float(i["gravity"]) * missing) * 0.55
		var lift := clampf((wanted - float(i["vertical_speed"])) / 60.0 + 0.25, 0.0, 0.9)
		return (east * sqrt(1.0 - lift * lift) + up * lift).normalized()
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


# --- Planned burns

func _follow_plan(vessel: Vessel, i: Dictionary) -> void:
	var core := vessel.core
	var now := core.get_time()
	var left := core.get_burn_left(vessel.world)
	if core.is_burning():
		throttle = _throttle_for(vessel, i, left.length())
		direction = left.normalized() if left.length() > 1.0 else _last_direction
		_last_direction = direction
		if left.length() < 0.02:
			vessel.remove_burn(0) # Ends the burn too.
			_plan_the_rest(vessel)
			core.throttle = 0.0
			throttle = 0.0
			text = "Done. The engines are off."
			return
		if core.next_stage_is_due():
			_ask_for_stage(vessel)
			return
		if not _aims(i):
			throttle = 0.0
		text = "Keep the nose on the ring: still %s. The engines stop by themselves." % FlightHud.speed(left.length())
		return
	var begins := vessel.plan[0] - core.get_burn_time(left.length()) * 0.5
	direction = left.normalized()
	_last_direction = direction
	if left.length() < 0.05:
		text = "This burn is empty. Open the map with %s and pull at its handles." % Actions.label(&"map")
		return
	waits = maxf(begins - now - 12.0, 0.0)
	may_hurry = waits > 25.0
	if not core.has_thrust() and core.has_sleeping_engines():
		wants_stage = waits <= 0.0
	if begins - now > 0.0:
		text = "Next burn: %s in %s. Nose to the ring with %s, pass the time with %s." % [FlightHud.speed(left.length()), FlightHud.time(begins - now), Actions.label(&"aim_guide"), Actions.label(&"time_faster")]
	else:
		text = "Now! Full thrust with %s, nose on the ring: %s." % [Actions.label(&"throttle_full"), FlightHud.speed(left.length())]
		throttle = _throttle_for(vessel, i, left.length()) if _aims(i) else 0.0
	if core.throttle > 0.0 and now > begins - 30.0:
		core.begin_burn()


## Less thrust for the last metres per second.
func _throttle_for(vessel: Vessel, i: Dictionary, missing: float) -> float:
	var strongest := maxf(float(i["thrust_to_weight"]) * float(i["gravity"]), 0.1)
	return clampf(missing / (strongest * 0.7), 0.004, 1.0)


func _aims(i: Dictionary) -> bool:
	return Vector3(i["nose"]).dot(direction) > 0.985


## Between burns: looks whether the path still goes where it should, and corrects it.
func _travel(vessel: Vessel, i: Dictionary, target: StringName) -> void:
	var core := vessel.core
	var now := core.get_time()
	var here: StringName = i["body"]
	var is_home := target == &"home"
	var title := "home" if is_home else "to the " + _name_of(vessel, target)
	var wanted := BRAKE_TO - 500.0 if is_home else MOON_ORBIT
	direction = i["orbit_direction"]
	var arrival := {}
	for leg: Dictionary in vessel.path:
		if leg["body"] == String(target):
			arrival = leg
			break
	if here == target and is_finite(i["apoapsis"]) and i["apoapsis"] < 200000.0 and not is_home:
		set_goal(Goal.STAY)
		return
	var low: float = arrival.get("lowest", -1.0)
	var reach := FlightHud.length(low) if low > 0.0 else "hits the ground"
	var fits: bool = not arrival.is_empty() and low > wanted - (2500.0 if is_home else 7000.0) and low < wanted + (2500.0 if is_home else 15000.0)
	if is_home and here == target and i["height"] < 400000.0:
		return_home()
		return
	if vessel.path.is_empty():
		text = "On the way %s." % title
		return
	var far_enough: bool = here != target or i["height"] > (400000.0 if is_home else 300000.0)
	if not fits and far_enough and _corrections < 6 and (here == target or not is_home):
		if now >= _next_correction:
			_corrections += 1
			_next_correction = now + maxf(1200.0, (float(arrival.get("begins", now)) - now) * 0.35)
			var burn := core.plan_correction(vessel.world, target, wanted, now + 90.0)
			if not burn.is_empty() and Vector3(burn[1], burn[2], burn[3]).length() > 0.3:
				vessel.set_plan(burn)
				text = "The path needs a small correction."
				return
		text = "On the way %s. The next correction comes later." % title
		waits = maxf(_next_correction - now, 0.0)
		may_hurry = waits > 25.0
		return
	if here == target and not is_home:
		# Close to the moon: brake at the lowest point, to stay.
		var wait: float = i["time_to_periapsis"]
		if i["height"] < 500000.0 and wait > 0.0:
			var burn := core.plan_round(vessel.world, false)
			if not burn.is_empty():
				vessel.set_plan(burn)
				return
		text = "The %s is catching you. Closest: %s." % [_name_of(vessel, target), reach]
		waits = maxf((i["height"] - 450000.0) / maxf(float(i["orbit_speed"]), 1.0), 0.0)
		may_hurry = waits > 25.0
		return
	var time := float(arrival.get("begins", now)) - now if here != target else float(i["time_to_periapsis"])
	text = "On the way %s: %s. Lowest point there: %s. Pass the time with %s." % [title, FlightHud.time(maxf(time, 0.0)), reach, Actions.label(&"time_faster")]
	may_hurry = true
	if here != target:
		waits = maxf(time + 30.0, 0.0)


# --- Landing without air

## The ship that waits must be out of the way before the engine burns.
func _stay_clear(vessel: Vessel) -> bool:
	var mother := vessel.fleet.find(vessel.mother_id) if vessel.mother_id > 0 and vessel.fleet else null
	if mother == null or mother == vessel or mother.state != Vessel.State.FLYING:
		return false
	var seen := vessel.core.get_relative(vessel.world, mother.core)
	if not seen["same_body"] or seen["distance"] > 70.0:
		return false
	wants_gas = true
	may_hurry = false
	waits = 0.0
	direction = vessel.instruments["nose"]
	var away := -Vector3(seen["place"]).normalized()
	var speed := Vector3(seen["velocity"]).dot(-away)
	push = away * clampf(1.2 - -Vector3(seen["velocity"]).dot(away), 0.0, 0.3) if speed < 50.0 else Vector3.ZERO
	text = "Away from %s with cold gas, %s and the arrow keys: %s." % [mother.vessel_name, Actions.label(&"gas"), FlightHud.length(seen["distance"])]
	return true


func _land(vessel: Vessel, i: Dictionary) -> void:
	if _landing in [Landing.DROP, Landing.WAIT] and _stay_clear(vessel):
		return
	var core := vessel.core
	var body := _name_of(vessel, i["body"])
	var now := core.get_time()
	var back := -Vector3(i["surface_direction"])
	match _landing:
		Landing.DROP:
			direction = -Vector3(i["orbit_direction"])
			if core.has_sleeping_engines():
				text = "Only the lander goes down. Drop the rest with %s." % Actions.label(&"stage")
				wants_stage = true
			else:
				_landing = Landing.WAIT
		Landing.WAIT:
			direction = -Vector3(i["orbit_direction"])
			wants_legs = true
			if _way.is_empty():
				_way = core.get_way_to_daylight(vessel.world, -20000.0)
				_way_from = now
			var left: float = _way.get("brake_in", 0.0) - (now - _way_from)
			waits = maxf(left - 12.0, 0.0)
			may_hurry = waits > 25.0
			text = "Legs out with %s. To land in daylight, brake in %s." % [Actions.label(&"legs"), FlightHud.time(maxf(left, 0.0))]
			if vessel.legs_out:
				text = "To land on the %s in daylight, brake in %s." % [body, FlightHud.time(maxf(left, 0.0))]
			if left <= 0.0:
				_landing = Landing.LOWER
		Landing.LOWER:
			direction = -Vector3(i["orbit_direction"])
			throttle = 1.0 if _aims(i) else 0.0
			text = "Nose backward and full thrust, until the path meets the ground."
			if i["periapsis"] < -19000.0:
				_landing = Landing.FALL
				_way = {}
				vessel.set_plan(PackedFloat64Array())
		Landing.FALL:
			direction = back
			if _way.is_empty():
				_way = core.get_landing(vessel.world)
				_way_from = now
			var speed: float = i["surface_speed"]
			waits = maxf(float(_way.get("wait", 0.0)) - (now - _way_from) - core.get_burn_time(speed) * 1.7 - 15.0, 0.0)
			may_hurry = waits > 25.0
			if waits <= 0.0:
				_think(vessel, 100.0)
			text = "Falling towards the %s. Engines off, nose against the flight. Braking begins in about %s." % [body, FlightHud.time(waits)] if waits > 0.0 else "Get ready to brake."
			if _needed > 0.80:
				_landing = Landing.BRAKE
		Landing.BRAKE:
			direction = back
			_think(vessel, 80.0)
			throttle = minf(_needed, 1.0)
			text = "Brake! Thrust about %d %%, nose on the ring." % roundi(throttle * 100.0)
			if i["surface_speed"] < 14.0 or i["ground_height"] < 60.0:
				_landing = Landing.TOUCH
		Landing.TOUCH:
			_touch_down(vessel, i)


func _think(vessel: Vessel, stop_height: float) -> void:
	var now := vessel.core.get_time()
	if absf(now - _needed_at) > 0.1:
		_needed_at = now
		_needed = vessel.core.get_braking_throttle(vessel.world, stop_height)


## The last hundred metres: over to a flat place, and slowly down.
func _touch_down(vessel: Vessel, i: Dictionary) -> void:
	var up: Vector3 = i["up"]
	var feet: float = vessel.center_of_mass.y - vessel.lowest.y
	var height: float = i["ground_height"] - feet
	if _spot == Vector3.INF:
		_spot_place = vessel.core.get_flat_place(vessel.world, feet)
		_spot = Vector3.ZERO
	var way := vessel.core.get_way_over_ground(vessel.world, _spot_place.x, _spot_place.y)
	var speed := vessel.ground_velocity
	var sinks := -speed.dot(up)
	var sideways := speed + up * sinks
	var g: float = i["gravity"]
	# First over the place, then down.
	var wanted_down := clampf(height * 0.13, 1.0, 9.0)
	if way.length() > 6.0 + height * 0.2:
		wanted_down = clampf((height - 18.0) * 0.13, 0.0, 9.0)
	var wanted_side := way * 0.16
	wanted_side = wanted_side.limit_length(7.0) if height > 2.0 else Vector3.ZERO
	# Leans over by 25 degrees at most.
	var lift := maxf(g + (sinks - wanted_down) * 1.3, 0.3 * g)
	var push := up * lift + ((wanted_side - sideways) * 0.75).limit_length(0.45 * lift)
	direction = push.normalized()
	var strongest: float = i["thrust_to_weight"] * g
	throttle = clampf(push.length() / maxf(strongest, 0.1), 0.0, 1.0)
	if height < 0.25 or vessel.state == Vessel.State.TOUCHING and height < 1.2 and absf(sinks) < 0.25 and sideways.length() < 0.4:
		throttle = 0.0
		direction = up
		text = "Contact. Engines off with %s." % Actions.label(&"throttle_cut")
	else:
		text = "%s above the ground, sinks with %.1f m/s, better %.1f. Follow the ring." % [FlightHud.length(maxf(height, 0.0)), sinks, wanted_down]


# --- Back to the ground of the home planet

func _return(vessel: Vessel, i: Dictionary, top: float) -> void:
	var height: float = i["height"]
	var in_orbit: bool = i["periapsis"] > top - 500.0
	var from_far: bool = not is_finite(i["apoapsis"]) or i["apoapsis"] > 1.0e6
	if in_orbit or (height > top and i["periapsis"] > BRAKE_TO + (4000.0 if from_far else 0.0)):
		direction = -i["orbit_direction"]
		if in_orbit and not _brakes and not from_far:
			_find_way(vessel)
			var left: float = _way.get("brake_in", 0.0) - (vessel.core.get_time() - _way_from)
			if left > 2.0 and _way.get("lands", false):
				text = "To land near the launch pad, brake in %s. Pass the time with %s." % [FlightHud.time(left), Actions.label(&"time_faster")]
				waits = maxf(left - 6.0, 0.0)
				may_hurry = waits > 25.0
				return
			_brakes = true
		text = "Turn backwards and brake until the lowest point is below 8 km."
		throttle = 1.0 if _aims(i) else 0.0
		if not vessel.core.has_thrust() and vessel.core.has_sleeping_engines():
			wants_stage = true
		return
	direction = -Vector3(i["surface_direction"])
	var stage := vessel.core.get_stage()
	if stage >= 1:
		if height < top + 6000.0:
			text = "Only the capsule returns. Drop the rest with %s." % Actions.label(&"stage")
			wants_stage = true
		else:
			text = "On the way down. Air begins at %s." % FlightHud.length(top - 500.0)
			may_hurry = height > top + 8000.0
			waits = maxf((height - top - 6000.0) / maxf(-float(i["vertical_speed"]), 1.0), 0.0) if i["vertical_speed"] < 0.0 else INF
	elif stage == 0:
		may_hurry = height > top + 1000.0
		text = "Press %s: the parachute opens by itself when it is safe." % Actions.label(&"stage")
		wants_stage = height < 12000.0 and i["surface_speed"] < 1200.0
	elif i["ground_height"] > 5.0:
		text = "On the way down. The heat shield points forward." if i["ground_height"] > 2500.0 else "The parachute does the rest."
	else:
		text = "Down!"


func _find_way(vessel: Vessel) -> void:
	if vessel.core.throttle > 0.0:
		_way = {} # The engines change the path.
	if _way.is_empty():
		_way = vessel.core.get_way_to(vessel.world, vessel.home.x, vessel.home.y, BRAKE_TO)
		_way_from = vessel.core.get_time()


## "the Moon", but "Home".
static func call_body(vessel: Vessel, body: String) -> String:
	var title := _name_of(vessel, body)
	return "the " + title if title in ["Moon", "Sun"] else title


static func _name_of(vessel: Vessel, body: String) -> String:
	for def in vessel.world.system.bodies:
		if String(def.id) == body:
			return def.display_name
	return body
