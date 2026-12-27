class_name Docking
extends Node
## The last metre between two docking ports: magnets pull them together and turn them front on front.
## Then two vessels become one.
##
## Works by the cores alone, so also far away from the player.

signal joined(vessel: Vessel, other_name: String)

const REACH := 1.3 ## m
const LEAN := 0.6 ## rad
const FASTEST := 1.5 ## m/s
const PULL := 0.5 ## m/s², at most.
const AGAIN := 2.5 ## m. After undocking, the magnets work again from this distance on.

var fleet: Fleet

var _released: Dictionary[Vector2i, bool] = {}
var _before := 0.0 ## Time of the world, s.


func _init() -> void:
	process_priority = 48


func clear() -> void:
	_released.clear()


## Both were together until now.
func released(a: Vessel, b: Vessel) -> void:
	_released[Vector2i(mini(a.id, b.id), maxi(a.id, b.id))] = true


func _process(_delta: float) -> void:
	var now := fleet.world.get_time_seconds()
	var delta := clampf(now - _before, 0.0, 0.25)
	_before = now
	var ready := fleet.vessels.filter(func(vessel: Vessel) -> bool:
		return vessel.has_ports and vessel.state == Vessel.State.FLYING and not vessel.is_queued_for_deletion())
	for vessel: Vessel in ready:
		vessel.is_captured = false
	for i in ready.size():
		for k in range(i + 1, ready.size()):
			if _treat(ready[i], ready[k], delta):
				return # The list has changed.


## The nearest pair of free ports. Places relative to the centre of mass of `a`, world axes.
static func measure(a: Vessel, b: Vessel) -> Dictionary:
	var world := a.world
	var seen := a.core.get_relative(world, b.core)
	var turn_a := a.core.get_transform(world).basis
	var turn_b := b.core.get_transform(world).basis
	var spin := b.core.get_ground_spin(world) - a.core.get_ground_spin(world)
	var out := {"distance": INF, "seen": seen}
	var only := _get_chosen(a, b)
	for mine: Dictionary in a.core.get_free_ports(world):
		if only[0] != &"" and mine["name"] != only[0]:
			continue
		var lever_a := turn_a * (Vector3(mine["own_at"]) - a.core.get_center_of_mass())
		for theirs: Dictionary in b.core.get_free_ports(world):
			if only[1] != &"" and theirs["name"] != only[1]:
				continue
			var lever_b := turn_b * (Vector3(theirs["own_at"]) - b.core.get_center_of_mass())
			var way := Vector3(seen["place"]) + lever_b - lever_a
			if way.length() < out["distance"]:
				var axis_a := turn_a * Vector3(mine["own_axis"])
				var axis_b := turn_b * Vector3(theirs["own_axis"])
				out.merge({
					"distance": way.length(), "way": way, "port": mine["name"], "other_port": theirs["name"],
					"axis": axis_a, "other_axis": axis_b, "lever": lever_a, "other_lever": lever_b,
					"lean": axis_a.angle_to(-axis_b), "spin": spin,
					"velocity": Vector3(seen["velocity"]) + b.core.get_ground_spin(world).cross(lever_b) - a.core.get_ground_spin(world).cross(lever_a),
				}, true)
	return out


## The ports of both that the player has chosen: then all others stay off. Empty names: any.
static func _get_chosen(a: Vessel, b: Vessel) -> Array[StringName]:
	var out: Array[StringName] = [&"", &""]
	if a.target_id == b.id:
		out = [a.own_port, a.target_port]
	elif b.target_id == a.id:
		out = [b.target_port, b.own_port]
	for k in 2:
		var vessel: Vessel = [a, b][k]
		if out[k] != &"" and not vessel.core.get_free_ports(vessel.world).any(func(port: Dictionary) -> bool: return port["name"] == out[k]):
			out[k] = &"" # It is taken by now.
	return out


## True if both have become one.
func _treat(a: Vessel, b: Vessel, delta: float) -> bool:
	var rough := a.to_global(a.center_of_mass).distance_to(b.to_global(b.center_of_mass))
	# Far from the origin, single precision is only good to some metres.
	if rough > a.radius + b.radius + 10.0 + rough * 1.0e-3 + a.global_position.length() * 1.0e-5:
		_released.erase(Vector2i(mini(a.id, b.id), maxi(a.id, b.id)))
		return false
	var now := measure(a, b)
	var key := Vector2i(mini(a.id, b.id), maxi(a.id, b.id))
	if _released.has(key):
		if now["distance"] > AGAIN:
			_released.erase(key)
		return false
	if now["distance"] > REACH or now["lean"] > LEAN or Vector3(now["velocity"]).length() > FASTEST or a.warp > 4.0 or b.warp > 4.0:
		return false
	a.is_captured = true
	b.is_captured = true
	var velocity: Vector3 = now["velocity"]
	if now["distance"] < 0.10 and now["lean"] < 0.09 and velocity.length() < 0.4:
		_join(a, b, now)
		return true
	for one: Vessel in [a, b]:
		one.core.hold = IgnVessel.HOLD_OFF
		one.core.push(one.world, Vector3.ZERO)
	# As a soft spring with much friction, equally strong on both. What counts is how easily the *ports* give way:
	# a push beside the centre of mass turns a ship too, and a long, thin one rolls much more easily than it
	# pitches. Anything stronger than that would shake itself up instead of calming down.
	var pull := (Vector3(now["way"]) * -1.3 - velocity * 1.9).limit_length(PULL)
	if pull.length() > 1.0e-6:
		var way := pull.normalized()
		var gives := 1.0 / a.mass + 1.0 / b.mass + _gives_turn(a, Vector3(now["lever"]).cross(way)) + _gives_turn(b, Vector3(now["other_lever"]).cross(way))
		b.core.kick(b.world, pull * delta / gives, now["other_lever"])
		a.core.kick(a.world, -pull * delta / gives, now["lever"])
	var axis: Vector3 = now["axis"]
	var turn := Vector3(now["other_axis"]).cross(-axis) * 1.2 - Vector3(now["spin"]) * 1.8
	var roll := axis * turn.dot(axis)
	for part: Vector3 in [roll, turn - roll]:
		if part.length() > 1.0e-6:
			var around := part.normalized()
			var twist := part * delta / (_gives_turn(a, around) + _gives_turn(b, around))
			b.core.twist(b.world, twist)
			a.core.twist(a.world, -twist)
	return false


## How much faster this ship turns around `axis` (world axes) for a torque of `axis` there. For a lever crossed
## with a direction: how fast that point moves. 1/(kg m²), or 1/kg.
static func _gives_turn(vessel: Vessel, axis: Vector3) -> float:
	var own := vessel.core.get_transform(vessel.world).basis.inverse() * axis
	var inertia := vessel.core.get_inertia()
	return own.x * own.x / maxf(inertia.x, 1.0) + own.y * own.y / maxf(inertia.y, 1.0) + own.z * own.z / maxf(inertia.z, 1.0)


func _join(a: Vessel, b: Vessel, now: Dictionary) -> void:
	# The one of the player stays. Otherwise the one that has looked for the other.
	var swap := b.is_followed or not a.is_followed and b.target_id == a.id
	var stays := b if swap else a
	var goes := a if swap else b
	var other_name := goes.vessel_name
	stays.dock(goes, now["other_port"] if swap else now["port"], now["port"] if swap else now["other_port"])
	fleet.vessels.erase(goes)
	goes.queue_free()
	for one in [stays]:
		one.core.hold = IgnVessel.HOLD_ATTITUDE
	joined.emit(stays, other_name)
