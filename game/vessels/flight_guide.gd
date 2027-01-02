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
const MOON_ORBIT := 15000.0 ## m, where there is no air.
const ENTRY_LEAD := 100.0 ## s. Stop automatic warp before a short moon encounter.
# Heights above datum, in metres. Phobos has no reliable parking orbit in the
# narrow shell between its terrain and the Mars reference boundary.
const SMALL_MOONS := {
	&"phobos": {"approach": 2250.0, "floor": 1700.0, "direct": true, "escape": 55.0},
	&"deimos": {"approach": 2200.0, "floor": 850.0, "direct": false, "escape": 38.0},
}
const DAY := 86400.0 ## s
const LEAD := 1.0 * DAY ## So long before leaving for another planet the burns are planned exactly.

var goal := Goal.ORBIT
var text := ""
var direction := Vector3.ZERO ## In the world; zero if there is nothing to aim at.
var throttle := 0.0 ## What the guide would set.
var wants_stage := false
var wants_legs := false
var wants_gas := false ## The cold gas thrusters should be on.
var wants_fuel := &"" ## Tanks that should be filled from the other ship, see IgnVessel.get_tanks().
var push := Vector3.ZERO ## With cold gas, m/s², in the world.
var port_aim := {} ## See [method Meeting.get_port_aim].
var close := {} ## Close to a docking port: "ahead", "beside", "lean", "closing", "drift".
var meeting := Meeting.new()
var waits := INF ## Seconds until something has to be done.
var may_hurry := false ## Nothing to do for a while.
var knows_arrival := false ## The path really leads to the destination.
var is_idle := false ## Waits for a decision: next_step() goes on.

var visited := false ## Has landed at the destination.
var target := &"" ## Body to which the vessel travels.

var _climb := Climb.UP
var _landing := Landing.DROP
var _way := {} ## See IgnVessel.get_way_to().
var _way_from := 0.0
var _brakes := false
var _corrections := 0
var _stuck_since := 0.0 ## s. Still around the planet that it wanted to leave.
var _next_correction := 0.0
var correction_log: Array = []
var review_at := 0.0
var _needed := 0.0 ## Thrust for braking.
var _needed_at := -1.0 ## s
var _spot := Vector3.INF ## Zero as soon as a flat place to land on is chosen.
var _spot_place := Vector2.ZERO
var _last_direction := Vector3.ZERO
var _window := {} ## See IgnVessel.get_launch_window().
var _window_from := 0.0
var departs := 0.0 ## When it leaves for another planet, s; 0: already on the way, or no such plan.
var arrives := 0.0 ## When it should be there; 0: it only goes to a moon.
var _was_told := false ## That there is no lander.
var _pushes := PackedFloat64Array() ## Several burns that belong together, as they were planned.


func write() -> Dictionary:
	return {"goal": goal, "climb": _climb, "landing": _landing, "visited": visited,
		"target": String(target), "brakes": _brakes, "corrections": _corrections,
		"review": review_at, "correction_log": correction_log.duplicate(true), "next_correction": _next_correction, "pushes": _pushes, "departs": departs, "arrives": arrives}


func read(data: Dictionary) -> void:
	goal = data.get("goal", Goal.ORBIT)
	_climb = data.get("climb", Climb.UP)
	_landing = data.get("landing", Landing.DROP)
	visited = data.get("visited", false)
	target = StringName(data.get("target", ""))
	_brakes = data.get("brakes", false)
	_corrections = data.get("corrections", 0)
	_next_correction = data.get("next_correction", 0.0)
	review_at = data.get("review", 0.0)
	correction_log = data.get("correction_log", []).duplicate(true)
	_pushes = PackedFloat64Array(data.get("pushes", []))
	departs = data.get("departs", 0.0)
	arrives = data.get("arrives", 0.0)
	_way = {}


func set_goal(new_goal: Goal) -> void:
	goal = new_goal
	is_idle = false
	_climb = Climb.UP
	_landing = Landing.DROP
	_brakes = false
	_way = {}
	_corrections = 0
	_next_correction = 0.0
	review_at = 0.0
	_spot = Vector3.INF
	_pushes = PackedFloat64Array()
	departs = 0.0
	arrives = 0.0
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
	if not goal in [Goal.TRAVEL, Goal.GO_HOME] or was_changed or vessel.get_burn_count() == 0:
		return
	var to := target if goal == Goal.TRAVEL else &"home"
	var better := vessel.core.plan_again(vessel.world, vessel.plan, to, get_height_at(vessel, to), arrives)
	if not better.is_empty():
		vessel.set_plan(better, "Departure")
	_pushes = vessel.plan.duplicate()


func return_home() -> void:
	if goal != Goal.RETURN:
		set_goal(Goal.RETURN)


## Where a ship should go around a body, or how low its path should lead at home.
static func get_height_at(vessel: Vessel, body: StringName) -> float:
	if body == &"home":
		return BRAKE_TO - 500.0
	for def in vessel.world.system.bodies:
		if def.id == body:
			return get_height_above(def)
	return MOON_ORBIT


static func get_height_above(def: IgnBodyDef) -> float:
	if def.id in SMALL_MOONS:
		return SMALL_MOONS[def.id].approach
	return def.air.thickness_km * 1000.0 + 12000.0 if def.air else MOON_ORBIT


static func arrival_hint(body: IgnBodyDef) -> String:
	if body.id in SMALL_MOONS and SMALL_MOONS[body.id].direct:
		return "Direct descent. Bring landing legs; no parking orbit is planned."
	return "Capture at %s above datum." % FlightHud.length(get_height_above(body))


func fly_to_satellite(vessel: Vessel, to: StringName) -> String:
	var here := StringName(vessel.instruments.body)
	if vessel.state != Vessel.State.FLYING or not is_finite(vessel.instruments.apoapsis) or vessel.instruments.periapsis < vessel._top_of_air() - 500.0:
		return "First reach an orbit."
	for body in vessel.world.system.bodies:
		if body.id != to or body.parent_id != here:
			continue
		if to in SMALL_MOONS and SMALL_MOONS[to].direct and not vessel.has_legs():
			return "Phobos needs a lander for direct descent."
		var burn := vessel.core.plan_to_moon(vessel.world, to, get_height_above(body), 6.0 if to in SMALL_MOONS else 60.0)
		if burn.is_empty():
			return "No way found from this orbit."
		vessel.destination = to
		vessel.wish.clear()
		vessel.itinerary.clear()
		vessel.set_plan(burn, "Transfer")
		visited = false
		travel_to(to, burn)
		return ""
	return "That satellite does not orbit this planet."


func leave_satellite(vessel: Vessel) -> String:
	var parent := vessel.get_body_def().parent_id
	if vessel.state != Vessel.State.FLYING or not is_finite(vessel.instruments.apoapsis):
		return "Launch first to leave the surface."
	var burn := vessel.core.plan_home(vessel.world, get_height_at(vessel, parent))
	if burn.is_empty():
		return "No way back found from this orbit."
	vessel.destination = parent
	vessel.wish.clear()
	vessel.itinerary.clear()
	vessel.set_plan(burn, "Return")
	visited = true
	travel_to(parent, burn)
	return ""


static func is_planet(vessel: Vessel, body: StringName) -> bool:
	return vessel.world.system.bodies.any(func(def: IgnBodyDef) -> bool: return def.id == body and def.parent_id == &"sun")


## A date accepted in either planner takes precedence, even when it is now stale.
func fly_to_planet(vessel: Vessel, to: StringName, when := 0.0, until := 0.0, selected := {}) -> String:
	var core := vessel.core
	var here := StringName(vessel.instruments.body)
	var now := core.get_time()
	if here == to or not is_planet(vessel, to) or (here != &"sun" and not is_planet(vessel, here)):
		return "Select another planet from parking orbit or solar flight."
	var explicit := when > 0.0
	var from_desk := not explicit and vessel.wish.size() == 2 and vessel.destination == to
	if from_desk:
		when = vessel.wish[0]
		until = vessel.wish[1]
		explicit = true
	if explicit and (when < now + MissionRoutes.PREPARE or until <= when):
		return "Departure is stale. Choose a replacement in Mission planner."
	if not explicit:
		selected = MissionRoutes.nearest(vessel, to)
		if selected.has("error"):
			return selected.error
		when = selected.departs
		until = selected.arrives
	elif selected.is_empty() and from_desk:
		selected = core.get_transfer(vessel.world, here, to, MissionRoutes.height(vessel.world, to), when, until)
		if not selected.get("found", false):
			return "Accepted route no longer fits. Choose a replacement in Mission planner."
		var problem := MissionRoutes.validate(vessel, to, selected)
		if problem != "":
			return problem
	var agency := vessel.fleet.agency if vessel.fleet else null
	# Only a word. Who sits where is up to the player.
	var victims: Array = vessel.crew.filter(func(who: String) -> bool: return agency.forecast(who, vessel, until - when) >= 1.0) if agency else []
	if not victims.is_empty():
		vessel.fleet.news.emit("%s of flight: too much radiation for %s outside of crew quarters." % [FlightHud.time(until - when), " and ".join(victims)])
	# After redocking, an eccentric parking orbit can dip into Mars's air over the
	# weeks until departure. Raise the low point now, before starting the long coast.
	var parking := PackedFloat64Array()
	if here == &"rust" and to == &"home" and when - now > LEAD + DAY:
		var low_point: float = vessel.instruments["periapsis"]
		var high_point: float = vessel.instruments["apoapsis"]
		if is_finite(high_point) and low_point < get_height_at(vessel, here) + 10000.0 and high_point - low_point > 10000.0:
			parking = core.plan_round(vessel.world, true)
	vessel.destination = to
	vessel.wish = PackedFloat64Array([when, until]) if explicit else PackedFloat64Array()
	vessel.itinerary = {"from": String(here), "to": String(to), "departure": when, "arrival": until,
		"explicit": explicit, "capture": selected.get("stay", 0.0), "started": false}
	correction_log.clear()
	travel_to(to)
	if to == &"home":
		set_goal(Goal.GO_HOME)
	departs = when
	arrives = until
	if selected.has("burns") and (here == &"sun" or when <= now + LEAD) and parking.is_empty():
		_depart(vessel, selected.burns, here == &"sun")
	else:
		vessel.set_plan(parking, "Parking orbit")
	return ""


func _depart(vessel: Vessel, burns: PackedFloat64Array, intercept := false) -> void:
	departs = 0.0
	vessel.itinerary.started = true
	vessel.set_plan(burns, "Intercept" if intercept else "Departure")
	_pushes = burns.duplicate()


## In orbit, before it leaves for another planet.
func _wait_to_leave(vessel: Vessel, to: StringName) -> void:
	var now := vessel.core.get_time()
	direction = vessel.instruments["orbit_direction"]
	waits = maxf(departs - LEAD - now, 0.0)
	may_hurry = waits > 25.0
	text = "%s leaves for %s in %s and arrives %s later. Pass the time with %s." % [vessel.vessel_name, call_body(vessel, to), FlightHud.time(departs - now), FlightHud.time(arrives - departs), Actions.label(&"time_faster")]
	if waits > 0.0:
		return
	var burns := PackedFloat64Array()
	if departs > now + MissionRoutes.PREPARE:
		burns = vessel.core.plan_transfer(vessel.world, to, get_height_at(vessel, to), departs, arrives)
	var keep := MissionRoutes.reserve(to)
	var cost := MissionRoutes.cost(burns) + float(vessel.itinerary.get("capture", 0.0))
	if burns.is_empty() or not MissionRoutes.affordable(cost, MissionRoutes.available(vessel.core), keep):
		# Parking manoeuvres, docking and fuel transfers can invalidate the first
		# estimate. Re-solve only an automatic choice, never a date the player set.
		if vessel.itinerary.get("explicit", not vessel.wish.is_empty()):
			text = "Departure is stale or unaffordable. Choose a replacement in Mission planner."
		else:
			text = fly_to_planet(vessel, to)
			if text.is_empty():
				text = "Orbit or budget changed. Recalculated the nearest feasible departure."
				return
		vessel.itinerary.stale = text
		set_goal(Goal.STAY)
		return
	_depart(vessel, burns)


func _resume_transfer(vessel: Vessel, to: StringName) -> String:
	var now := vessel.core.get_time()
	var here := StringName(vessel.instruments.body)
	var leg := encounter(vessel.path, to)
	if here != &"sun" and here != to and leg.is_empty() and float(vessel.itinerary.get("arrival", arrives)) <= now:
		return "Escaping %s. No predicted %s encounter yet. Check again in the Sun’s frame." % [call_body(vessel, here), call_body(vessel, to)]
	if here == &"sun" and leg.is_empty() and float(vessel.itinerary.get("arrival", arrives)) <= now + 1200.0:
		var old_wish := vessel.wish
		vessel.wish = PackedFloat64Array()
		var error := fly_to_planet(vessel, to)
		if error != "":
			vessel.wish = old_wish
		return error
	var arrival := float(vessel.itinerary.get("arrival", arrives))
	if arrival <= now and not leg.is_empty():
		arrival = maxf(leg.lowest_time, leg.begins)
	if target != to or goal not in [Goal.TRAVEL, Goal.GO_HOME]:
		travel_to(to)
		if to == &"home":
			set_goal(Goal.GO_HOME)
	arrives = arrival
	_travel(vessel, vessel.instruments, to)
	if here == &"sun" and leg.is_empty() and vessel.plan.is_empty() and not is_finite(waits):
		return "Missed encounter. Choose a new intercept in Mission planner."
	return ""


static func encounter(path: Array, to: StringName) -> Dictionary:
	for leg: Dictionary in path:
		if StringName(leg.body) == to:
			return leg
	return {}


## The decision of the player to go on. Returns what to tell him if it is not possible.
func next_step(vessel: Vessel, automatic := true) -> String:
	var i := vessel.instruments
	if vessel.state != Vessel.State.FLYING:
		return "First reach an orbit."
	if not vessel.plan.is_empty() or vessel.core.is_burning():
		return "" # Including a player's edited node.
	if vessel.itinerary.has("stale"):
		return vessel.itinerary.stale
	if departs > 0.0:
		if departs <= vessel.core.get_time() + MissionRoutes.PREPARE:
			return "Departure is stale. Choose a replacement in Mission planner."
		return ""
	var here := StringName(i.body)
	var to := vessel.destination
	var ship := vessel.get_target()
	var meeting_here: bool = ship != null and ship.instruments.get("body", "") == i.body
	if here == &"sun" and to == &"" and not meeting_here:
		return "Choose a planet on the map or open Mission planner."
	if to != &"" and to != here and not meeting_here and vessel.itinerary.get("selected", false):
		if here != &"sun" and vessel.get_body_def().parent_id == to:
			return leave_satellite(vessel)
		for body in vessel.world.system.bodies:
			if body.id == to and body.parent_id != &"sun" and body.parent_id != here:
				return "Reach %s orbit before planning a transfer to %s." % [call_body(vessel, body.parent_id), call_body(vessel, to)]
		if here != &"sun" and not is_planet(vessel, here):
			return "First return to orbit around %s." % call_body(vessel, vessel.get_body_def().parent_id)
	if to != &"" and is_planet(vessel, to) and not meeting_here:
		if here == &"sun" or not is_finite(i.apoapsis) or (here == to and i.apoapsis > 200000.0 and i.periapsis > 0.0):
			return _resume_transfer(vessel, to)
		if here != to and is_planet(vessel, here) and (not vessel.wish.is_empty() or vessel.itinerary.get("selected", false)):
			if i.periapsis < vessel._top_of_air() - 500.0:
				return "First reach an orbit."
			return fly_to_planet(vessel, to)
		if here == to and not automatic and not visited:
			if here == &"home":
				return_home()
				return ""
			if vessel.get_lander() > 0:
				return "Select the lander and undock before planning descent."
			if vessel.has_legs():
				set_goal(Goal.LAND)
				return ""
			return "Captured. Use orbit adjustment or select the lander before descent."
	var at_home: bool = i["body"] == "home"
	if i["periapsis"] < vessel._top_of_air() - 500.0 or not is_finite(i["apoapsis"]):
		return "First reach an orbit."
	var lander := vessel.get_lander()
	if lander > 0 and not at_home and not visited:
		if not automatic:
			return "Select the lander and undock before planning descent."
		if not vessel.start_lander(lander):
			return "Nothing can be undocked here."
		set_goal(Goal.LAND)
		return ""
	if vessel.mother_id > 0 and vessel.ships.has(vessel.mother_id):
		if not automatic:
			return "Transfer the crew and undock before planning the return."
		vessel.leave_lander() # Home with the other ship; that was the last flight of this one.
	# A lander can still have its mothership selected in Mars orbit. The next
	# step after local capture is descent, not a cross-body rendezvous.
	if target in SMALL_MOONS and target == i.body and not visited and vessel.has_legs():
		set_goal(Goal.LAND)
		return ""
	if vessel.get_target():
		var problem := meeting.plan(vessel)
		if problem == "":
			set_goal(Goal.MEET)
		return problem
	if vessel.destination != &"" and vessel.destination != here and at_home and not visited and is_planet(vessel, vessel.destination):
		if automatic and lander == 0 and not vessel.has_legs() and not _was_told:
			_was_told = true
			return "Nobody could land on %s: there is no lander on board. Dock one, or press %s again." % [call_body(vessel, vessel.destination), Actions.label(&"next_step")]
		return fly_to_planet(vessel, vessel.destination)
	elif vessel.destination != &"" and not visited and vessel.world.system.bodies.any(
			func(body: IgnBodyDef) -> bool: return body.id == vessel.destination and body.parent_id == i.body):
		return fly_to_satellite(vessel, vessel.destination)
	elif at_home:
		return_home()
	elif not visited and not vessel.has_legs():
		visited = true
		return "Without landing legs this ship stays in orbit. %s plans the way home." % Actions.label(&"next_step")
	elif not visited:
		set_goal(Goal.LAND)
	elif StringName(i.body) in SMALL_MOONS:
		return leave_satellite(vessel)
	elif is_planet(vessel, i["body"]):
		return fly_to_planet(vessel, &"home")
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
	wants_fuel = &""
	push = Vector3.ZERO
	close = {}
	port_aim = {}
	waits = INF
	may_hurry = false
	knows_arrival = false
	is_idle = false
	if i.is_empty():
		return
	if vessel.aircraft:
		if vessel.state == Vessel.State.RESTING:
			text = "%s: take off   ·   %s / %s: steer   ·   Hold %s: brakes" % [Actions.label(&"stage"), Actions.label(&"yaw_left"), Actions.label(&"yaw_right"), Actions.label(&"wheel_brake")]
		elif vessel.wheels_down > 0 and vessel.brake_chute_status().get("brake_chute_state") in [BrakeChuteModule.State.OPENING, BrakeChuteModule.State.OPEN]:
			text = "Hold %s: wheel brakes   ·   Stop to repack the chute" % Actions.label(&"wheel_brake")
		elif vessel.wheels_down > 0:
			text = "%s: cut power   ·   %s: brakes   ·   %s: gently raise nose" % [Actions.label(&"throttle_cut"), Actions.label(&"wheel_brake"), Actions.label(&"pitch_up")]
		elif vessel.jet_cockpit and not vessel.gear_up and i.ground_height > 5 and i.vertical_speed > 2:
			text = "%s: raise wheels to reduce drag" % Actions.label(&"legs")
		else:
			text = ""
		return
	var top := vessel._top_of_air()
	if vessel.state == Vessel.State.RESTING:
		_on_the_ground(vessel, i)
		return
	if not vessel.core.has_engines():
		return_home()
	if goal == Goal.MEET and vessel.get_target() and vessel.get_burn_count() > 0:
		meeting.correct(vessel, vessel.get_target())
	if goal == Goal.MEET and vessel.has_legs() and vessel.core.has_sleeping_engines() and i["height"] > top and not vessel.core.is_burning():
		# A lander docks alone. Its launcher is long and heavy, and nobody wants to take it along.
		direction = i["orbit_direction"]
		wants_stage = true
		text = "Only the lander docks. Drop the launcher with %s." % Actions.label(&"stage")
		return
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
		text = "Launch in %s, then this place lies in the plane of %s. Pass the time with %s." % [FlightHud.time(waits), vessel.get_target().vessel_name, Actions.label(&"time_faster")]
		return
	if i["body"] == "home":
		text = "Press %s to launch." % Actions.label(&"stage")
	else:
		visited = true
		text = "Landed on %s! %s: get out and walk. %s: launch, the guide flies." % [call_body(vessel, i["body"]), Actions.label(&"leave_vessel"), Actions.label(&"autopilot")]


# --- Into orbit

func _to_orbit(vessel: Vessel, i: Dictionary, top: float) -> void:
	if StringName(i.body) in SMALL_MOONS:
		target = StringName(i.body)
		_small_launch(vessel, i)
		return
	if target in SMALL_MOONS and visited and i.body == "rust":
		if not is_finite(i.apoapsis) or i.periapsis < top:
			text = "Check the Mars trajectory: not a safe orbit."
			waits = 0.0
			return
		set_goal(Goal.STAY)
		text = "Back in Mars orbit."
		return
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
	direction = _climb_direction(i, up, east, top, goal_height * _get_thickness(vessel), has_air)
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
	if vessel.path.size() > 1 and vessel.destination in [&"", StringName(vessel.path[1].body)] and vessel.path[0]["body"] == "home" and vessel.path[1]["lowest"] > 0.0 and vessel.path[1]["body"] != "sun":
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
	var body := call_body(vessel, i["body"])
	if vessel.itinerary.has("stale"):
		text = vessel.itinerary.stale
		return
	if i.body == "sun" and vessel.destination != &"":
		text = "Bound for %s. %s: check the encounter or plan recovery." % [call_body(vessel, vessel.destination), next]
		return
	var target_ship := vessel.get_target()
	var lander := vessel.get_lander()
	if lander > 0 and i["body"] != "home" and not visited and _fill_lander(vessel, lander):
		pass
	elif lander > 0 and i["body"] != "home" and not visited:
		text = "In orbit around %s! To go down with %s, press %s. The rest waits here." % [body, vessel.ships[lander]["name"], next]
	elif vessel.mother_id > 0 and vessel.ships.has(vessel.mother_id):
		text = "Everybody is back. To leave %s and plan the way home, press %s." % [vessel.vessel_name, next]
	elif target in SMALL_MOONS and target == i.body and not visited and vessel.has_legs():
		text = "Captured at %s. Press %s to descend." % [body, next]
	elif target_ship:
		text = "In orbit. To plan the way to %s, press %s." % [target_ship.vessel_name, next]
	elif i["body"] == "home" and vessel.destination != &"" and not visited:
		text = "You are in orbit! To plan the way to %s, press %s. The map is on %s." % [call_body(vessel, vessel.destination), next, map]
	elif i["body"] == "home":
		text = "You are in orbit! Look around, or open the map with %s. To return, press %s." % [map, next]
	elif visited and StringName(i.body) in SMALL_MOONS:
		text = "In orbit around %s. Press %s to return to Mars." % [body, next]
	elif visited:
		text = "In orbit around %s. To plan the way home, press %s." % [body, next]
	else:
		text = "In orbit around %s! To land, press %s." % [body, next]


## A lander starts with full tanks, if the ship that waits can spare the fuel. True as long as it takes.
func _fill_lander(vessel: Vessel, lander: int) -> bool:
	const FOR_HOME := MissionRoutes.HOME_RESERVE
	var small := {}
	for group: Dictionary in vessel.core.get_tanks():
		if group["member"] == lander:
			small = group
	var stages := vessel.core.get_stages()
	var left: float = stages.reduce(func(sum: float, stage: Dictionary) -> float: return sum + stage["speed_change"], 0.0)
	if small.is_empty() or small["fuel"] > small["capacity"] - 1.0 or left < FOR_HOME:
		return false
	wants_fuel = small["key"]
	is_idle = false
	waits = 0.0
	text = "Fill the tanks of %s first, on the left: %d of %d kg." % [vessel.ships[lander]["name"], roundi(small["fuel"]), roundi(small["capacity"])]
	return true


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


## In thin air a rocket may lean over much earlier. 1: like the air of Earth.
static func _get_thickness(vessel: Vessel) -> float:
	var def := vessel.get_body_def()
	return clampf(sqrt(def.air.density / 1.2), 0.3, 1.0) if def and def.air else 1.0


## Along the flight, but level.
func _level(i: Dictionary, up: Vector3) -> Vector3:
	var forward: Vector3 = i["orbit_direction"]
	return (forward - up * forward.dot(up)).normalized()


## About how long the last push into the orbit takes.
func _burn_time(vessel: Vessel, i: Dictionary) -> float:
	var missing := maxf(float(i["circular_speed_at_apoapsis"]) - float(i["speed_at_apoapsis"]), 10.0)
	return missing / maxf(float(i["thrust_to_weight"]) * float(i["gravity"]), 2.0)


# --- Planned burns

## The commanded change is complete, or the player deliberately accepts an early cutoff.
func finish_burn(vessel: Vessel) -> void:
	if not vessel.core.is_burning() or vessel.plan.is_empty():
		return
	vessel.core.throttle = 0.0
	throttle = 0.0
	vessel.remove_burn(0)
	_plan_the_rest(vessel)
	text = "Done. The engines are off."


func _follow_plan(vessel: Vessel, i: Dictionary) -> void:
	var core := vessel.core
	var now := core.get_time()
	var left := core.get_burn_left(vessel.world)
	if core.is_burning():
		throttle = _throttle_for(vessel, i, left.length())
		direction = left.normalized() if left.length() > 1.0 or _last_direction == Vector3.ZERO else _last_direction
		_last_direction = direction
		if left.length() < minf(0.02, maxf(0.0002, MissionRoutes.cost(vessel.plan.slice(0, 4)) * 0.1)):
			finish_burn(vessel)
			return
		if core.next_stage_is_due():
			_ask_for_stage(vessel)
			return
		if not _aims(i):
			throttle = 0.0
		text = "Keep the nose on the ring: still %s. The engines stop by themselves." % FlightHud.burn_speed(left.length())
		return
	var begins := vessel.plan[0] - core.get_burn_time(left.length()) * 0.5
	direction = left.normalized()
	_last_direction = direction
	if left.length() < 0.00001:
		text = "This burn is empty. Open the map with %s and pull at its handles." % Actions.label(&"map")
		return
	waits = maxf(begins - now - 12.0, 0.0)
	may_hurry = waits > 25.0
	if not core.has_thrust() and core.has_sleeping_engines():
		wants_stage = waits <= 0.0
	if begins - now > 0.0:
		text = "Next burn: %s in %s. Nose to the ring with %s, pass the time with %s." % [FlightHud.burn_speed(left.length()), FlightHud.time(begins - now), Actions.label(&"aim_guide"), Actions.label(&"time_faster")]
	else:
		text = "Now! Full thrust with %s, nose on the ring: %s." % [Actions.label(&"throttle_full"), FlightHud.burn_speed(left.length())]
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
func _travel(vessel: Vessel, i: Dictionary, to: StringName) -> void:
	if departs > 0.0:
		_wait_to_leave(vessel, to)
		return
	var core := vessel.core
	var now := core.get_time()
	var here: StringName = i["body"]
	if here == to:
		review_at = 0.0
	if here == to and to in SMALL_MOONS and SMALL_MOONS[to].direct:
		set_goal(Goal.LAND)
		_land(vessel, i)
		return
	var is_home := to == &"home"
	var is_far := arrives > 0.0 ## From one planet to another.
	var title := "home" if is_home else "to " + call_body(vessel, to)
	var wanted := get_height_at(vessel, to)
	direction = i["orbit_direction"]
	var arrival := encounter(vessel.path, to)
	knows_arrival = not arrival.is_empty() or here == to
	var capture_limit := 5000.0 if to in SMALL_MOONS else 200000.0
	if here == to and is_finite(i["apoapsis"]) and i["apoapsis"] < capture_limit and not is_home:
		_finish_orbit(vessel, i, wanted)
		return
	var low: float = arrival.get("lowest", -1.0)
	var reach := FlightHud.length(low) if low > 0.0 else "hits the ground"
	if is_home and here == to and i["height"] < 400000.0:
		return_home()
		return
	if vessel.path.is_empty():
		text = "On the way %s." % title
		return
	if is_far and not here in [&"sun", to] and is_finite(i["apoapsis"]) and arrival.is_empty() and vessel.path.size() < 2:
		# The pushes were not enough: it still flies around the planet that it wanted to leave.
		if _stuck_since <= 0.0:
			_stuck_since = now
		if now - _stuck_since < 90.0: # The path in the picture may still be the old one.
			waits = 0.0
			text = "On the way %s." % title
			return
		_stuck_since = 0.0
		if _corrections < 20 and not vessel.itinerary.get("explicit", false):
			_corrections = 20
			var burns := core.plan_transfer(vessel.world, to, wanted, now + LEAD, arrives)
			if not burns.is_empty():
				vessel.set_plan(burns, "Departure")
				_pushes = burns
				text = "Not fast enough to leave. Once more."
				return
		if vessel.itinerary.get("explicit", false):
			text = "Departure missed. Choose a replacement in Mission planner."
			vessel.itinerary.stale = text
			set_goal(Goal.STAY)
			return
		var problem := fly_to_planet(vessel, to) # At the next good moment.
		text = problem if problem != "" else "Not fast enough to leave. At the next good moment once more."
		is_idle = problem != ""
		return
	var begins: float = arrival.get("begins", arrives if is_far else now)
	# Far away nobody can aim to the metre: 3 cm/s make a difference of a hundred kilometres after a month.
	var blur := 0.03 * maxf(begins - now, 0.0) if is_far and here != to else 0.0
	var fits: bool = not arrival.is_empty() and low > wanted - (2500.0 if is_home else 7000.0) - blur and low < wanted + (2500.0 if is_home else 15000.0) + blur
	if to in SMALL_MOONS:
		fits = not arrival.is_empty() and absf(low - wanted) < (400.0 if to == &"phobos" else 650.0)
	if low < 0.0 and blur > wanted and not arrival.is_empty():
		fits = true # It is aimed at the planet, and that is all one can say by now.
	if to in SMALL_MOONS and here != to and not arrival.is_empty() and begins - now < 160.0:
		waits = maxf(begins - now - ENTRY_LEAD, 0.0)
		may_hurry = waits > 25.0
		text = "%s in %s. %s" % [call_body(vessel, to), FlightHud.time(maxf(begins - now, 0.0)), "Direct braking on entry." if SMALL_MOONS[to].direct else "Prepare for capture."]
		return
	if is_far and here == &"sun" and arrival.is_empty() and arrives <= now + 1200.0:
		text = "Encounter missed. Use %s for a fresh intercept or open Mission planner." % Actions.label(&"next_step")
		set_goal(Goal.STAY)
		return
	if here == to and not is_finite(i.apoapsis) and i.vertical_speed > 0.0:
		text = "Past closest approach. Check for a fresh intercept after escape."
		return
	var far_enough: bool = here != to or i["height"] > (400000.0 if is_home else 300000.0)
	var may_correct := here == &"sun" or here == to if is_far else here == to or not is_home
	if is_far and here == &"sun" and begins - now > 3600.0:
		if review_at <= now:
			review_at = now + maxf(1200.0, (begins - now) * 0.35)
		if not fits and now >= _next_correction and _corrections < 12:
			# Review a marginal pass later. If we miss the sphere, act before it is lost.
			_next_correction = review_at
			if _try_correction(vessel, to, wanted, arrival, begins):
				return
		waits = review_at - now
		may_hurry = waits > 25.0
		text = "%s · %s · review in %s" % [title.capitalize(), "no encounter yet" if arrival.is_empty() else "encounter in " + FlightHud.time(begins - now) + ", low " + reach, FlightHud.time(waits)]
		return
	if not fits and far_enough and may_correct and _corrections < (12 if is_far else 6):
		if now >= _next_correction:
			_next_correction = now + maxf(1200.0, (begins - now) * 0.35)
			if _try_correction(vessel, to, wanted, arrival, begins):
				return
		text = "On the way %s. The next correction comes later." % title
		waits = maxf(_next_correction - now, 0.0)
		may_hurry = waits > 25.0
		return
	if here == to and not is_home:
		# Close to the body: brake at the lowest point, to stay. Weak engines begin long before it.
		var wait: float = i["time_to_periapsis"]
		if (i["height"] < 500000.0 or wait < 3600.0) and wait > 0.0:
			var burn := core.plan_round(vessel.world, false)
			if not burn.is_empty():
				vessel.set_plan(burn, "Capture")
				return
		text = "%s is catching you. Closest: %s." % [call_body(vessel, to).capitalize(), reach]
		waits = maxf(minf((i["height"] - 450000.0) / maxf(float(i["orbit_speed"]), 1.0), wait - 3500.0), 0.0)
		may_hurry = waits > 25.0
		return
	var time := begins - now if here != to else float(i["time_to_periapsis"])
	text = "On the way %s: %s. Lowest point there: %s. Pass the time with %s." % [title, FlightHud.time(maxf(time, 0.0)), reach, Actions.label(&"time_faster")]
	may_hurry = true
	if here != to:
		waits = maxf(time - ENTRY_LEAD, 0.0) if to in SMALL_MOONS else maxf(time + 30.0, 0.0)
		# On a long way it looks at the path again and again.
		if is_far:
			waits = minf(waits, maxf(time * 0.35, 1200.0))


## Compare the full prediction against coasting. A small push can save an encounter;
## its absolute size does not decide whether it is useful.
func _try_correction(vessel: Vessel, to: StringName, wanted: float, before: Dictionary, begins: float) -> bool:
	var core := vessel.core
	var now := core.get_time()
	var stellar: bool = vessel.instruments.body == "sun"
	var lead := clampf((begins - now) * 0.025, 180.0, 21600.0) if stellar else 90.0
	var burn := core.plan_correction(vessel.world, to, wanted, now + lead, arrives if stellar else 0.0)
	_corrections += 1
	if burn.is_empty():
		return false
	var speed := MissionRoutes.cost(burn)
	var duration := core.get_burn_time(speed)
	if speed > MissionRoutes.available(core) or lead < 0.5 * duration + 30.0:
		return false
	var trial := core.copy()
	trial.predict(vessel.world, burn)
	var after := encounter(trial.get_legs(vessel.world), to)
	if after.is_empty() or after.lowest < 0.0:
		return false
	var old_low := float(before.get("lowest", -1.0))
	var gain := absf(old_low - wanted) - absf(after.lowest - wanted) if old_low >= 0.0 else -1.0
	# Minimum throttle over one 50 ms control step, projected to arrival.
	var precision := maxf(0.001, float(vessel.instruments.thrust_to_weight) * float(vessel.instruments.gravity) * 0.004 * 0.05)
	if old_low >= 0.0 and gain <= precision * maxf(begins - now - lead, 1.0):
		return false
	correction_log.append({"time": now, "lead": lead, "speed": speed, "before": old_low, "missed": before.is_empty(), "after": after.lowest, "gain": gain})
	vessel.set_plan(burn, "Correction")
	text = "Course correction · %.3f m/s · approach %s" % [speed, FlightHud.length(after.lowest)]
	return true


## After a long burn the orbit is rarely round. One more push at its highest point, if it comes too low.
func _finish_orbit(vessel: Vessel, i: Dictionary, wanted: float) -> void:
	var lowest_allowed := maxf(vessel._top_of_air() + 3000.0, wanted * 0.45)
	if StringName(i.body) in SMALL_MOONS:
		lowest_allowed = vessel._top_of_air()
	if i["periapsis"] < lowest_allowed and _corrections < 20:
		_corrections = 20
		var burn := vessel.core.plan_round(vessel.world, true)
		if not burn.is_empty():
			vessel.set_plan(burn)
			text = "One more push at the highest point."
			return
	vessel.wish.clear()
	vessel.itinerary.clear()
	set_goal(Goal.STAY)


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


# Brake relative to the rotating ground. There is too little room to aim for
# a negative 20 km periapsis or to coast through a second pass at Phobos.
func _small_descent(vessel: Vessel, i: Dictionary) -> void:
	waits = 0.0
	var up: Vector3 = i.up
	var gap: float = i.ground_height
	wants_legs = true
	if gap < 100.0 and i.surface_speed < 12.0:
		_landing = Landing.TOUCH
		_touch_down(vessel, i)
		return
	var sink := clampf((gap - 40.0) * 0.07, 3.0, 21.0)
	var velocity := vessel.ground_velocity
	var error := -up * sink - velocity
	var push_needed := error * 0.55 + up * float(i.gravity)
	direction = push_needed.normalized()
	var strongest := maxf(float(i.thrust_to_weight) * float(i.gravity), 0.1)
	if direction.dot(i.nose) > 0.92:
		throttle = minf(push_needed.length() / strongest, 1.0)
	var stopping := velocity.length_squared() / (2.0 * maxf(strongest - float(i.gravity), 0.1))
	var action := "Brake now" if error.length() > 3.0 else "Controlled descent"
	text = "%s · %s above terrain · %.1f m/s %s · stop in ~%s" % [action, FlightHud.length(gap),
		absf(i.vertical_speed), "down" if i.vertical_speed <= 0 else "up", FlightHud.length(stopping)]


# Both moons move in bound Mars orbits. Leave vertically with a modest excess
# speed instead of attempting to circularise above the sphere of influence.
func _small_launch(vessel: Vessel, i: Dictionary) -> void:
	waits = 0.0
	direction = i.up
	var speed: float = SMALL_MOONS[StringName(i.body)].escape
	var missing := speed - float(i.vertical_speed)
	if _climb == Climb.UP and missing > 0.35:
		throttle = _throttle_for(vessel, i, missing)
		text = "Lift off vertically to %.0f m/s for Mars." % speed
	else:
		_climb = Climb.COAST
		text = "Coast clear of %s into Mars orbit." % call_body(vessel, i.body)
		waits = 10.0


func _land(vessel: Vessel, i: Dictionary) -> void:
	if StringName(i.body) in SMALL_MOONS:
		if _landing == Landing.DROP and _stay_clear(vessel):
			return
		_landing = Landing.BRAKE
		_small_descent(vessel, i)
		return
	if _landing in [Landing.DROP, Landing.WAIT] and _stay_clear(vessel):
		return
	var core := vessel.core
	var body := call_body(vessel, i["body"])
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
				text = "To land on %s in daylight, brake in %s." % [body, FlightHud.time(maxf(left, 0.0))]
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
			text = "Falling towards %s. Engines off, nose against the flight. Braking begins in about %s." % [body, FlightHud.time(waits)] if waits > 0.0 else "Get ready to brake."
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
	if way.length() > 1.5 + height * 0.25: # Below, the exhaust digs: nobody should move on from there.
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


## "the Moon", but "Earth".
static func call_body(vessel: Vessel, body: String) -> String:
	var title := _name_of(vessel, body)
	return "the " + title if title in ["Moon", "Sun"] else title


static func _name_of(vessel: Vessel, body: String) -> String:
	for def in vessel.world.system.bodies:
		if String(def.id) == body:
			return def.display_name
	return body
