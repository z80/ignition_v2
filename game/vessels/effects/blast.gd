class_name Blast
extends Node
## What engines and explosions do to the ground and to everything on it: craters, soot, flying stones, and a
## storm that others can ask for, see [method get_storm].

## Something has exploded here. `energy`: J.
signal exploded(place: Vector3, energy: float)

const FUEL := 4.5e6 ## J/kg, that burn at once when a ship breaks.
const DIGS_BELOW := 15.0 ## m between nozzle and ground.
const LAST := 4.5 ## m. Closer to the ground nothing changes any more: soon legs will stand on it.
const SAND := 2.5e-4 ## m³ that one newton second blows away. Much more than in reality, to be seen.
const SAUCER := 0.12 ## Depth of a crater of an engine, relative to its radius. Flat enough to stand in.
const BOWL := 0.36 ## The same for a crash.

var world: IgnWorldView
var fleet: Fleet

## Another who knows how far it is to what cannot be dug away, or an empty one. Gets body and place, returns m.
var get_shield := Callable()
var propeller_wind := Callable() # Only people feel this, not the crater or debris systems.

var _jets: Array[Dictionary] = [] ## Of this picture: "at", "up", "thrust" (what arrives at the ground, N).
var _shields: Array[Dictionary] = [] ## "body", "place" (latitude, longitude), "radius": nothing is dug here.
## By instance id of the vessel: N s that its engines have blown against the ground, not dug yet.
var _blown: Dictionary[int, float] = {}
var _is_low: Dictionary[int, bool] = {}
var _next_stones := 0.0


func _init() -> void:
	process_priority = 62 # After everything has moved.


## Concrete and steel: no crater reaches this place.
func protect(body: StringName, place: Vector2, radius: float) -> void:
	_shields.append({"body": body, "place": place, "radius": radius})


func watch(vessel: Vessel) -> void:
	vessel.crashed.connect(_on_crashed.bind(vessel))


# --- Engines

func _process(delta: float) -> void:
	_jets.clear()
	for id: int in _blown.keys():
		if not is_instance_id_valid(id):
			_blown.erase(id)
			_is_low.erase(id)
	for vessel in fleet.vessels:
		if is_instance_valid(vessel) and vessel._is_near and vessel.state != Vessel.State.DESTROYED and not vessel.instruments.is_empty():
			_blow(vessel, delta)
	_next_stones -= delta
	if _next_stones < 0.0:
		_next_stones = 0.2
		_throw_stones()


func _blow(vessel: Vessel, delta: float) -> void:
	var i := vessel.instruments
	var id := vessel.get_instance_id()
	var height: float = i["ground_height"] - (vessel.center_of_mass.y - vessel.lowest.y)
	if height > 160.0:
		return
	var up: Vector3 = i["up"]
	var way := -vessel.global_basis.y
	var down := -way.dot(up)
	if height > LAST * 1.4 and i["vertical_speed"] > 0.5:
		_is_low[id] = false
		_dig_what_was_blown(vessel)
	if i["rocket_thrust"] <= 0.0 or down < 0.35:
		return
	var tail := vessel.to_global(Vector3(vessel.center_of_mass.x, vessel.lowest.y, vessel.center_of_mass.z))
	var at := world.get_ground(tail + way * maxf(height, 0.0) / down)
	_jets.append({"at": at, "up": up, "thrust": float(i["rocket_thrust"]) * down * exp(-maxf(height, 0.0) / 45.0)})

	var near := clampf(1.0 - height / DIGS_BELOW, 0.0, 1.0) * down
	if near <= 0.0 or _is_low.get(id, false):
		if near > 0.0 and i["vertical_speed"] > -0.5:
			_blown[id] = _blown.get(id, 0.0) + float(i["rocket_thrust"]) * near * delta * vessel.warp
		return
	_blown[id] = _blown.get(id, 0.0) + float(i["rocket_thrust"]) * near * delta * vessel.warp
	if height < LAST and vessel.state != Vessel.State.RESTING:
		if i["vertical_speed"] < -0.2:
			# The last metres are counted in advance.
			_blown[id] += float(i["rocket_thrust"]) * near * height / maxf(-float(i["vertical_speed"]), 0.7)
			# Where it will stand, if it still drifts.
			var drift := vessel.ground_velocity - up * vessel.ground_velocity.dot(up)
			_dig_what_was_blown(vessel, drift * 0.5 * height / maxf(-float(i["vertical_speed"]), 0.7))
		_is_low[id] = true
	elif _blown[id] > 150000.0 and height >= LAST:
		_dig_what_was_blown(vessel) # It hovers.


func _dig_what_was_blown(vessel: Vessel, ahead := Vector3.ZERO) -> void:
	var impulse: float = _blown.get(vessel.get_instance_id(), 0.0)
	_blown[vessel.get_instance_id()] = 0.0
	if impulse < 2000.0:
		return
	var size := pow(SAND * impulse / (PI * 0.5 * SAUCER), 1.0 / 3.0)
	var place := world.get_place(vessel.to_global(vessel.center_of_mass) + ahead.limit_length(4.0))
	dig(world.get_reference(), place, size, size * SAUCER, 0.88)


# --- Crashes

static func get_energy(mass: float, speed: float, fuel: float) -> float:
	return 0.5 * mass * speed * speed + FUEL * fuel


## Radius, m. Twice as large as it would really be.
static func get_crater_size(energy: float) -> float:
	return 0.5 * pow(energy / 1.0e6, 1.0 / 3.0)


## A failed part has no impact energy. Only the fuel in that part can drive a blast.
## Offset is measured from the surviving reference body's centre, in world axes.
func part_failed(source: Vessel, offset: Vector3, fuel: float, radius: float) -> void:
	var energy := get_energy(0.0, 0.0, fuel)
	var at := source.to_global(source.core.get_center_of_mass()) + offset
	if source._is_near:
		var flash := Explosion.new()
		flash.fragments_only = energy <= 0.0
		flash.size = clampf(get_crater_size(energy) * 0.5, 0.6, 5.0) if energy > 0.0 else clampf(radius, 0.25, 1.6)
		add_child(flash)
		flash.global_position = at
		if energy > 0.0:
			exploded.emit(at, energy)
	if energy <= 0.0:
		return
	# Distribute a small, bounded gameplay share of the fuel energy. Nearby surfaces
	# intercept more of it. Use relative positions even when the camera is on another planet.
	var reach := 12.0 * pow(energy / 1.0e8, 1.0 / 3.0)
	var hits: Array[Dictionary] = []
	var total := 0.0
	for target in fleet.vessels:
		if target.state == Vessel.State.DESTROYED or target.is_queued_for_deletion():
			continue
		var seen := source.core.get_relative(world, target.core)
		var way := Vector3(seen.place) - offset
		if not seen.same_body or way.length() > reach + target.radius:
			continue
		var axes := target.core.get_transform(world).basis
		var areas := target.core.get_exposed_areas(axes.inverse() * way)
		var lever := Vector3.ZERO
		var weight := 0.0
		for key: StringName in areas:
			if areas[key] <= 0.0:
				continue
			var part := target.get_part(key)
			var center: Vector3 = part.describe(target._place_of(part)).center
			var arm := axes * (center - target.center_of_mass)
			var distance := maxf((way + arm).length(), maxf(radius, 0.5))
			var share: float = areas[key] * maxf(1.0 - distance / reach, 0.0) / (4.0 * PI * distance * distance)
			lever += arm * share
			weight += share
		if weight > 0.0:
			lever /= weight
			hits.append({"body": target, "lever": lever, "out": (way + lever).normalized(), "weight": weight})
			total += weight
	for hit in hits:
		var body: Vessel = hit.body
		var share: float = energy * 0.0004 * hit.weight / maxf(total, 1.0)
		var direction: Vector3 = hit.out
		var point := body.to_global(body.center_of_mass) + Vector3(hit.lever)
		if body.is_resting:
			body.wake()
		var response := maxf(body.get_yield(point, direction), 1.0 / body.mass)
		var impulse := direction * minf(sqrt(2.0 * share / response), 45.0 / response)
		if body.state == Vessel.State.FLYING:
			body.core.kick(world, impulse, hit.lever)
			body.ground_velocity = body.core.get_ground_velocity(world)
			body._path_age = INF
		else:
			body.push_at(point, impulse)


func _on_crashed(speed: float, vessel: Vessel) -> void:
	var place := vessel.core.get_place(world)
	if place["height"] > 150.0:
		return # It has burnt up in the air.
	var energy := get_energy(vessel.mass, speed, vessel.get_fuel())
	var size := get_crater_size(energy)
	if vessel._is_near:
		exploded.emit(vessel.to_global(vessel.center_of_mass), energy)
	if size < 1.0:
		dig(StringName(place["body"]), Vector2(place["latitude"], place["longitude"]), 1.0 + size, 0.0, 0.85)
	else:
		dig(StringName(place["body"]), Vector2(place["latitude"], place["longitude"]), size, size * BOWL, 0.9)


# --- The ground

## `place`: latitude and longitude. False if nothing has changed.
func dig(body: StringName, place: Vector2, size: float, depth: float, soot: float) -> bool:
	var free := _get_free_radius(body, place) / 1.4 # The rim and what is thrown out need room too.
	if free < 0.8:
		return false
	if size > free:
		depth *= free / size
		size = free
	if size < 0.9:
		depth = 0.0
		size = 0.9
	return world.dig(body, place.x, place.y, size, depth, soot)


func _get_free_radius(body: StringName, place: Vector2) -> float:
	var out := INF
	var radius := 0.0
	for def in world.system.bodies:
		if def.id == body:
			radius = def.radius_km * 1000.0
	for shield in _shields:
		if shield["body"] == body:
			var way := place - (shield["place"] as Vector2)
			var far := Vector2(way.x, wrapf(way.y, -180.0, 180.0) * cos(deg_to_rad(place.x))).length() * PI / 180.0 * radius
			out = minf(out, far - float(shield["radius"]))
	return minf(out, get_shield.call(body, place)) if get_shield.is_valid() else out


# --- The storm

## Speed and direction of the wind that all engines make here, m/s, as strong as such a wind in the air of
## Earth. Without air it is the exhaust itself.
func get_storm(point: Vector3) -> Vector3:
	var out := Vector3.ZERO
	for jet in _jets:
		var way: Vector3 = point - Vector3(jet["at"])
		var up: Vector3 = jet["up"]
		way -= up * way.dot(up)
		var far := way.length()
		if far < 0.1 or far > 600.0:
			continue
		# The exhaust spreads over the ground in a layer that gets thicker and slower.
		var pressure := 0.8 * float(jet["thrust"]) / ((far + 3.0) * (far + 3.0))
		out += way / far * sqrt(2.0 * pressure / 1.2)
	return out


func wind_for_people(point: Vector3) -> Vector3:
	var wind := get_storm(point)
	if propeller_wind.is_valid():
		wind += propeller_wind.call(point) as Vector3
	return wind


func _throw_stones() -> void:
	for jet in _jets:
		if jet["thrust"] < 3000.0:
			continue
		for thing: Dictionary in world.get_things_near(jet["at"], 9.0):
			var body: RID = thing["body"]
			if not thing["movable"] or not body.is_valid():
				continue
			var storm := get_storm(thing["place"])
			var up: Vector3 = jet["up"]
			world.push(body, thing["place"], storm.limit_length(28.0) * 0.45 + up * minf(storm.length() * 0.12, 4.0), storm.length_squared() * 0.12)
