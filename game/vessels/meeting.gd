class_name Meeting
extends RefCounted
## The way to another ship and into its docking port. Used by the [FlightGuide], which shows and says what to
## do, and by the autopilot, which does it.
##
## First two burns with the engine: one to leave, one to have the same speed on arrival. On the way the
## path is corrected. For the last kilometres the cold gas is enough: to a point in front of the port,
## around the other ship if necessary, and then slowly in.

const BEHIND := 150.0 ## m. So far away the engine is used for the last time.
const FAR := 3000.0 ## m. From here on a new path is planned.
const FRONT := 12.0 ## m in front of the port: there everything is made straight.
const CLEAR := 5.0 ## m in front of the port. From here on nothing of the other ship is in the way.

var _next_look := 0.0
var _fixes := 0
var _port := &"" ## Of the other ship.
var _own_port := &""
var _goes_in := false


func reset() -> void:
	_next_look = 0.0
	_fixes = 0
	_port = &""
	_own_port = &""
	_goes_in = false


## Two burns to the other ship. Says why not, or nothing.
func plan(vessel: Vessel) -> String:
	var target := vessel.get_target()
	if target == null:
		return "First choose a ship: %s, or click it on the map." % Actions.label(&"target")
	var seen := vessel.core.get_relative(vessel.world, target.core)
	if not seen["same_body"] or target.state != Vessel.State.FLYING:
		return "%s is somewhere else." % target.vessel_name
	reset()
	if seen["distance"] < FAR:
		return ""
	var burns := vessel.core.plan_meeting(vessel.world, target.core, BEHIND, 0.0)
	if burns.is_empty():
		return "No way found from this orbit."
	vessel.set_plan(burns)
	return ""


## Between the two burns: is the path still right? True if there is something new.
func correct(vessel: Vessel, target: Vessel) -> bool:
	var now := vessel.core.get_time()
	var arrives := vessel.plan[-4]
	if vessel.get_burn_count() != 1 or vessel.core.is_burning() or _fixes >= 6 or now < _next_look or arrives - now < 150.0:
		return false
	_next_look = now + maxf(90.0, (arrives - now) * 0.35)
	var closest := vessel.core.get_closest(vessel.world, target.core, arrives - now + 120.0)
	if closest["found"] and closest["distance"] < BEHIND * 3.0 and closest["distance"] > 50.0 and absf(closest["time"] - arrives) < 60.0:
		return false
	var burns := vessel.core.plan_meeting(vessel.world, target.core, BEHIND, arrives)
	# To arrive at the same time as planned can be expensive, or lead through the air. Then all of it anew.
	var last := Vector3(vessel.plan[-3], vessel.plan[-2], vessel.plan[-1]).length()
	if burns.is_empty() or _get_cost(burns) > last + 4.0:
		var anew := vessel.core.plan_meeting(vessel.world, target.core, BEHIND, 0.0)
		if not anew.is_empty() and (burns.is_empty() or _get_cost(anew) < _get_cost(burns)):
			burns = anew
	if burns.size() != 8 or Vector3(burns[1], burns[2], burns[3]).length() < 0.1:
		return false
	_fixes += 1
	vessel.set_plan(burns)
	return true


## m/s of all burns together.
static func _get_cost(burns: PackedFloat64Array) -> float:
	var out := 0.0
	for k in range(0, burns.size(), 4):
		out += Vector3(burns[k + 1], burns[k + 2], burns[k + 3]).length()
	return out


## With cold gas, for the last kilometres.
func approach(vessel: Vessel, target: Vessel, guide: FlightGuide) -> void:
	var core := vessel.core
	var world := vessel.world
	var seen := core.get_relative(world, target.core)
	var place: Vector3 = seen["place"]
	var velocity: Vector3 = -Vector3(seen["velocity"]) # Of this ship, seen from the other one.
	var away: float = seen["distance"]
	guide.direction = place.normalized()
	if not core.has_jets() or core.get_gas() <= 0.0:
		guide.text = "%s is %s away. To dock, a ship needs thruster blocks with gas." % [target.vessel_name, FlightHud.length(away)]
		return
	guide.wants_gas = true
	var ports := _choose_ports(vessel, target, place)
	if ports.is_empty():
		guide.text = "%s is %s away, but both ships need a free docking port." % [target.vessel_name, FlightHud.length(away)]
		_go(vessel, guide, place.normalized() * (away - 60.0), velocity, INF)
		return
	var front: Vector3 = ports["front"] # Of the other port, from our centre of mass.
	var axis: Vector3 = ports["axis"]
	var lever: Vector3 = ports["lever"] # Of our port.
	var own_axis: Vector3 = ports["own_axis"]
	guide.direction = get_direction(vessel, target)
	guide.port_aim = get_port_aim(vessel, target)
	var lean := own_axis.angle_to(-axis)
	var gap := lever - front # From the other port to ours.
	var ahead := gap.dot(axis)
	var beside := gap - axis * ahead
	guide.close = {"ahead": ahead, "beside": beside.length(), "lean": lean, "closing": -velocity.dot(axis), "drift": (velocity - axis * velocity.dot(axis)).length()}

	if _goes_in and (beside.length() > 0.6 + 0.12 * maxf(ahead, 0.0) or lean > 0.35 or ahead < -0.3):
		_goes_in = false # Once more.
	if not _goes_in and absf(ahead - FRONT) < 1.5 and beside.length() < 0.5 and lean < 0.07 and velocity.length() < 0.3:
		_goes_in = true
	if _goes_in:
		var closing := clampf(ahead * 0.09, 0.14, 0.7) if beside.length() < 0.12 + 0.05 * ahead and lean < 0.12 else 0.0
		var wanted := axis * -closing - (beside * 0.35).limit_length(0.25)
		guide.push = _push(vessel, wanted - velocity, 0.012)
		guide.text = "Straight in: %.1f m, %.2f m/s. Beside it: %.2f m. %s" % [maxf(ahead, 0.0), -velocity.dot(axis), beside.length(), _keys()]
		return

	var goal := front + axis * FRONT - lever
	var free := target.radius + vessel.radius + 5.0
	var text := "To %s: %s, %.1f m/s. Brake in front of its port. %s" % [target.vessel_name, FlightHud.length(goal.length()), velocity.length(), _keys()]
	# Not through the other ship: around it.
	var along := goal.normalized()
	var nearest := along * clampf(place.dot(along), 0.0, goal.length())
	var miss := nearest - place
	var is_blocked := miss.length() < free and place.dot(along) > 0.0 and nearest.length() < goal.length() - 0.5 or place.length() < free * 0.8 and goal.length() > 3.0
	if is_blocked and ahead < CLEAR:
		# First to the side, until there is room; then forward, until the port lies ahead.
		var from_axis := axis * place.dot(axis) - place
		var side := from_axis if from_axis.length() > 0.5 else miss - axis * miss.dot(axis)
		if side.length() < 0.5:
			side = axis.cross(vessel.get_up_vector())
		if side.length() < 0.1:
			side = axis.cross(Vector3.RIGHT)
		goal = side.normalized() * free * 1.25 - from_axis
		if from_axis.length() > free * 0.95:
			goal += axis * (FRONT - ahead)
		text = "Around %s to its port: %s. %s" % [target.vessel_name, FlightHud.length(goal.length()), _keys()]
	guide.text = text
	_go(vessel, guide, goal, velocity, away)


## Where the nose belongs: towards the other ship, and close to it so that both ports look at each other.
func get_direction(vessel: Vessel, target: Vessel) -> Vector3:
	var place: Vector3 = vessel.core.get_relative(vessel.world, target.core)["place"]
	var ports := _choose_ports(vessel, target, place)
	if place.length() > 250.0 or ports.is_empty():
		return place.normalized()
	# Our port looks at the other one. The nose turns along with it.
	var own_axis: Vector3 = ports["own_axis"]
	var axis: Vector3 = ports["axis"]
	var turn := Quaternion(own_axis, -axis) if own_axis.dot(-axis) > -0.999 else Quaternion(own_axis.cross(Vector3.UP if absf(own_axis.y) < 0.9 else Vector3.RIGHT).normalized(), PI)
	return turn * vessel.core.get_transform(vessel.world).basis.y


## The same exactly: "to" where in the world, and "pointer": what shall look there, in the axes of this ship. A
## port at a side needs more than the direction of the nose. Empty: too far away, the nose is enough.
func get_port_aim(vessel: Vessel, target: Vessel) -> Dictionary:
	var place: Vector3 = vessel.core.get_relative(vessel.world, target.core)["place"]
	var ports := _choose_ports(vessel, target, place)
	if place.length() > 250.0 or ports.is_empty():
		return {}
	return {"to": -Vector3(ports["axis"]), "pointer": ports["pointer"]}


## Names of both ports that will be used: "own" and "theirs". Empty if one of them has none.
func get_port_names(vessel: Vessel, target: Vessel) -> Dictionary:
	if _choose_ports(vessel, target, vessel.core.get_relative(vessel.world, target.core)["place"]).is_empty():
		return {}
	return {"own": _own_port, "theirs": _port}


func _keys() -> String:
	return "Cold gas: %s." % Actions.label(&"gas")


## To a place as quickly as the gas allows, and with no speed left on arrival.
func _go(vessel: Vessel, guide: FlightGuide, way: Vector3, velocity: Vector3, away: float) -> void:
	var far := way.length()
	var strong := maxf(vessel.core.get_push_limit(vessel.world, -way) * 0.4, 0.01)
	var most := clampf(vessel.core.get_gas_speed() * 0.17, 0.6, 5.0)
	if away < 80.0:
		most = minf(most, 1.2)
	var speed := minf(sqrt(2.0 * strong * far), most)
	if far < 12.0:
		speed = minf(speed, far * 0.16 + 0.03)
	var wanted := way.normalized() * speed
	guide.push = _push(vessel, wanted - velocity, 0.05 if far > 40.0 else 0.015)
	if guide.push == Vector3.ZERO and far > 400.0:
		guide.waits = far / maxf(speed, 0.1) * 0.4
		guide.may_hurry = guide.waits > 25.0


## Nothing for small mistakes: every correction costs gas.
func _push(vessel: Vessel, missing: Vector3, least: float) -> Vector3:
	if missing.length() < least:
		return Vector3.ZERO
	return (missing / 0.9).limit_length(vessel.core.get_push_limit(vessel.world, missing))


## One port of each, and where they are. Those that the player has chosen; otherwise the other one that looks most
## towards us, and our own nose, and then no others.
func _choose_ports(vessel: Vessel, target: Vessel, place: Vector3) -> Dictionary:
	var world := vessel.world
	var mine := vessel.core.get_free_ports(world)
	var theirs := target.core.get_free_ports(world)
	if mine.is_empty() or theirs.is_empty():
		return {}
	var turn := target.core.get_transform(world).basis
	var own_turn := vessel.core.get_transform(world).basis
	if theirs.any(func(port: Dictionary) -> bool: return port["name"] == vessel.target_port):
		_port = vessel.target_port
	elif not theirs.any(func(port: Dictionary) -> bool: return port["name"] == _port):
		var best := -INF
		for port: Dictionary in theirs:
			# Better on the nose than at the side: then the engine pushes through the middle of both.
			var looks := (turn * Vector3(port["own_axis"])).dot(-place.normalized()) + 0.6 * absf(Vector3(port["own_axis"]).y)
			if looks > best:
				best = looks
				_port = port["name"]
	if mine.any(func(port: Dictionary) -> bool: return port["name"] == vessel.own_port):
		_own_port = vessel.own_port
	elif not mine.any(func(port: Dictionary) -> bool: return port["name"] == _own_port):
		var best := -INF
		for port: Dictionary in mine:
			if Vector3(port["own_axis"]).y > best:
				best = Vector3(port["own_axis"]).y
				_own_port = port["name"]
	var out := {}
	for port: Dictionary in theirs:
		if port["name"] == _port:
			out["front"] = place + turn * (Vector3(port["own_at"]) - target.core.get_center_of_mass())
			out["axis"] = (turn * Vector3(port["own_axis"])).normalized()
	for port: Dictionary in mine:
		if port["name"] == _own_port:
			out["lever"] = own_turn * (Vector3(port["own_at"]) - vessel.core.get_center_of_mass())
			out["own_axis"] = (own_turn * Vector3(port["own_axis"])).normalized()
			out["pointer"] = Vector3(port["own_axis"]).normalized()
	return out
