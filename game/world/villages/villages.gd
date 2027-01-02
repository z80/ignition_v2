class_name Villages
extends Node3D
## All villages, factories and power plants of a planet. The rules of its terrain say where they are. Those near the camera
## are built, the other villages are a point of light at night.

const FROM := 9000.0 ## m. Closer than this a village is built,
const TO := 12000.0 ## and beyond this it is taken away again.
const WORKS_FROM := 16000.0 ## The same for factories and power plants, which are higher.
const WORKS_TO := 20000.0
const BODY := &"home"
const HOME := "Little Apogee" ## The one closest to the launch site,
const HOME_REACH := 1500.0 ## if it is not farther away than this, m.
const PAD := Vector2(7.215, -177.36) ## Latitude and longitude, as in first_flight.gd.
const LIGHTS := preload("res://addons/ignition/shaders/village_lights.gdshader")

@export var world: IgnWorldView ## Or call [method setup].

var entries: Array = [] ## From [method IgnTerrainDef.get_villages].
var near: Dictionary[int, Village] = {} ## By number in the list.
var works: Array = [] ## From [method IgnTerrainDef.get_works].
var near_works: Dictionary[int, Works] = {}
var dark := 0.0

var _radius := 1.0
var _middles: PackedVector3Array = [] ## In the axes of the planet.
var _districts: Array[PackedVector3Array] = [] ## One or more centres per logical settlement.
var _middles_of_works: PackedVector3Array = []
var _lights: MultiMeshInstance3D
var _home := -1 ## Number of the one at the launch site.
var _look := ShaderMaterial.new()
var _next := 0.0
var _plans: Dictionary[int, Dictionary] = {}


func _ready() -> void:
	if world and entries.is_empty():
		setup.call_deferred(world)


func setup(new_world: IgnWorldView) -> void:
	world = new_world
	process_priority = 61 # After the world was moved for this picture.
	for def in world.system.bodies:
		if def.id == BODY and def.terrain:
			_radius = def.radius_km * 1000.0
			entries = def.terrain.get_villages(def.radius_km)
			works = def.terrain.get_works(def.radius_km)
	for entry: Dictionary in works:
		_middles_of_works.append(_get_up(entry) * _radius)
	var group := MultiMesh.new()
	group.transform_format = MultiMesh.TRANSFORM_3D
	group.use_custom_data = true
	group.use_colors = true
	group.mesh = QuadMesh.new()
	(group.mesh as QuadMesh).size = Vector2(2.0, 2.0)
	var lights := 0
	for entry: Dictionary in entries:
		lights += entry.clusters.size() if entry.has("clusters") else 1
	group.instance_count = lights
	var light_index := 0
	var least := HOME_REACH
	for k in entries.size():
		var away := (Vector2(entries[k]["latitude"], entries[k]["longitude"]) - PAD).length() * PI / 180.0 * _radius
		if away < least:
			least = away
			_home = k
		var up := _get_up(entries[k])
		_middles.append(up * _radius)
		for satellite: Dictionary in entries[k].get("landmarks", []):
			satellite.up = _get_up(satellite)
			var far: float = up.distance_to(satellite.up) * _radius + (satellite.half as Vector2).length() + satellite.blend
			entries[k].extent_m = maxf(entries[k].extent_m, far)
		var centres := PackedVector3Array()
		for part: Dictionary in entries[k].get("clusters", [entries[k]]):
			var local_up := _get_up(part)
			centres.append(local_up * _radius)
			var height: float = part.get("elevation_m", entries[k].height)
			var built: float = part.get("built", entries[k].size * 0.62)
			var homes: int = part.get("homes", entries[k].houses)
			group.set_instance_transform(light_index, Transform3D(Basis(), local_up * (_radius + height + 6.0)))
			group.set_instance_custom_data(light_index, Color(built, fposmod(light_index * 0.618, 1.0), homes))
			group.set_instance_color(light_index, Color(local_up.x * 0.5 + 0.5, local_up.y * 0.5 + 0.5, local_up.z * 0.5 + 0.5))
			light_index += 1
		_districts.append(centres)
	_look.shader = LIGHTS
	_lights = MultiMeshInstance3D.new()
	_lights.multimesh = group
	_lights.material_override = _look
	_lights.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lights.custom_aabb = AABB(Vector3.ONE * -1.0e7, Vector3.ONE * 2.0e7)
	add_child(_lights)


static func _get_up(entry: Dictionary) -> Vector3:
	var latitude := deg_to_rad(entry["latitude"])
	var longitude := deg_to_rad(entry["longitude"])
	return Vector3(cos(latitude) * cos(longitude), sin(latitude), -cos(latitude) * sin(longitude))


## Number of the village at the launch site, or -1.
func get_home() -> int:
	return _home


func get_title(number: int) -> String:
	return HOME if number == _home else Village.NAMES[(number * 17 + 5) % Village.NAMES.size()]


## Surface radius around the actual vehicle, independent of the camera and loaded buildings.
func below(point: Vector3, reach: float) -> PackedInt32Array:
	var result := PackedInt32Array()
	if _middles.is_empty() or world.get_reference() != BODY:
		return result
	var local := world.get_planet_transform().affine_inverse() * point
	var projected := local.normalized() * _radius
	var chord := 2.0 * _radius * sin(minf(PI, reach / _radius) * 0.5)
	for k in _districts.size():
		if entries[k].has("footprint"):
			if projected.distance_to(_middles[k]) <= chord + entries[k].extent_m:
				var position_on_ground := world.get_place(point)
				if Village.footprint_distance(entries[k].footprint, _get_place_in(entries[k], position_on_ground)) <= chord or _landmark_gap(entries[k], projected / _radius) <= chord:
					result.append(k)
			continue
		for centre in _districts[k]:
			if projected.distance_squared_to(centre) <= chord * chord:
				result.append(k)
				break
	return result


## Apparent diameter of the globe, in viewport heights. Keep the night sky
## unchanged in low orbit; let unresolved clusters vanish as the disc shrinks.
static func disc_visibility(radius: float, distance: float, projection_y: float) -> float:
	if distance <= radius:
		return 1.0
	var diameter := absf(projection_y) * radius / sqrt((distance - radius) * (distance + radius))
	return smoothstep(0.22, 1.1, diameter)


func _process(delta: float) -> void:
	if world == null or entries.is_empty():
		return
	var is_here := world.get_reference() == BODY
	if not is_here:
		_lights.hide()
		for list: Dictionary in [near, near_works]:
			for number: int in list.keys():
				_remove(list, number)
		return
	var planet := world.get_planet_transform()
	_lights.global_transform = planet
	var light := lerpf(1.0, 0.16, Night.darkness(world))
	_look.set_shader_parameter(&"to_sun", planet.basis.inverse() * world.get_direction(&"sun"))
	_look.set_shader_parameter(&"light", light * 4.0)
	for lamps: ShaderMaterial in [Settlement.LAMPLIGHT, Settlement.RED_LIGHT]:
		lamps.set_shader_parameter(&"night", smoothstep(0.1, 0.6, Night.darkness(world)))
		lamps.set_shader_parameter(&"light", light * 1.6)
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var distance := camera.global_position.distance_to(planet.origin)
	var fade := disc_visibility(_radius, distance, camera.get_camera_projection().y.y)
	_lights.visible = fade > 0.0
	_look.set_shader_parameter(&"disc_fade", fade)
	dark = Night.darkness(world)
	Settlement.LOOK.set_shader_parameter(&"dark", dark)
	Settlement.LOOK.set_shader_parameter(&"light", light)
	for place: Settlement in near.values() + near_works.values():
		place.shine(dark, light)
		if place is Village:
			for satellite in place.satellites:
				satellite.shine(dark, light)
	_next -= delta
	if _next < 0.0:
		_next = 0.25
		_choose(planet.affine_inverse() * camera.global_position)


## Reposition existing solids before the first physics tick at a new origin.
## Only the nearest missing settlement is built; distant sites keep streaming.
func prepare_arrival(eye: Vector3) -> void:
	if world.get_reference() == BODY:
		_choose(world.get_planet_transform().affine_inverse() * eye)
	for place: Settlement in near.values() + near_works.values():
		place.put_right()
		if place is Village:
			for satellite in place.satellites:
				satellite.put_right()
			for landmark in place.outlying:
				landmark.put_right()


## At most one is built at a time.
func _choose(eye: Vector3) -> void:
	var number := _find_next(eye, near, _middles, FROM, TO, true)
	if number >= 0:
		var village := Village.new()
		village.setup(world, BODY, entries[number], get_title(number))
		near[number] = village
		add_child(village)
		return
	number = _find_next(eye, near_works, _middles_of_works, WORKS_FROM, WORKS_TO)
	if number >= 0:
		var plant := Works.new()
		plant.setup(world, BODY, works[number])
		near_works[number] = plant
		add_child(plant)


## The nearest one that is missing, or -1. Takes away what is too far.
func _find_next(eye: Vector3, list: Dictionary, middles: PackedVector3Array, from: float, to: float, residential := false) -> int:
	var nearest := -1
	var least := from
	for k in middles.size():
		var away := eye.distance_to(middles[k])
		if residential and entries[k].has("extent_m"):
			away -= entries[k].extent_m
		elif residential and _districts[k].size() > 1:
			for centre in _districts[k]:
				away = minf(away, eye.distance_to(centre))
		if list.has(k):
			if away > to:
				_remove(list, k)
		elif away < least:
			least = away
			nearest = k
	return nearest


func _remove(list: Dictionary, number: int) -> void:
	(list[number] as Node).queue_free()
	list.erase(number)


## The village nearest to a point of the world, if it is closer than `reach` (m, from its middle).
func find_near(point: Vector3, reach: float) -> Village:
	var out: Village = null
	for village: Village in near.values():
		var away := village.nearest_centre_distance(point)
		if village.visible and away < reach:
			reach = away
			out = village
	return out


## How far it is from here to the nearest house, factory or power plant, m: no crater reaches it. See [method Blast.dig].
func get_free_radius(body: StringName, place: Vector2) -> float:
	var out := INF
	if body != BODY:
		return out
	for k in entries.size():
		if entries[k].has("footprint"):
			var offset := _get_place_in(entries[k], place)
			if offset.length() < entries[k].extent_m + 150.0:
				out = minf(out, Village.footprint_distance(entries[k].footprint, offset) - 2.0)
				out = minf(out, _landmark_gap(entries[k], _get_up({"latitude": place.x, "longitude": place.y})) - 2.0)
			continue
		if entries[k].has("clusters"):
			for part: Dictionary in entries[k].clusters:
				var offset := _get_place_in(part, place)
				out = minf(out, offset.length() - part.built - part.blend_width_m)
			continue
		var here := _get_place_in(entries[k], place)
		if here.length() > float(entries[k]["size"]) + 150.0:
			continue
		if not _plans.has(k):
			_plans[k] = IgnTerrainDef.get_village_plan(entries[k]["size"], entries[k]["seed"])
		for house: Dictionary in _plans[k]["houses"]:
			var beside := (here - (house["at"] as Vector2)).rotated(float(house["turn"])).abs() - (house["half"] as Vector2)
			out = minf(out, beside.max(Vector2.ZERO).length() - 1.5)
		for thing: Dictionary in _plans[k]["things"]:
			if thing["kind"] in [0, 1, 2, 3, 4]:
				out = minf(out, here.distance_to(thing["at"]) - 1.2)
	for entry: Dictionary in works:
		var here := _get_place_in(entry, place)
		if here.length() < float(entry["size"]) + 150.0:
			out = minf(out, Works.get_free_radius(entry, here))
	return out


func _landmark_gap(entry: Dictionary, direction: Vector3) -> float:
	var result := INF
	for site: Dictionary in entry.landmarks:
		var up: Vector3 = site.up
		if site.kind == 4:
			result = minf(result, up.distance_to(direction) * _radius - site.half.x)
			continue
		var east := Vector3.UP.cross(up).normalized()
		var p := Vector2(direction.dot(east), -direction.dot(up.cross(east))) * (_radius / up.dot(direction))
		var edge: Vector2 = p.rotated(-deg_to_rad(site.heading)).abs() - site.half
		result = minf(result, edge.max(Vector2.ZERO).length() - site.blend)
	return result


## From latitude and longitude to x and z of a village or works, m.
func _get_place_in(entry: Dictionary, place: Vector2) -> Vector2:
	if entry.has("footprint"):
		var up := _get_up(entry)
		var east := Vector3.UP.cross(up).normalized()
		var at := _get_up({"latitude": place.x, "longitude": place.y})
		var dot := up.dot(at)
		if dot <= 0.0:
			return Vector2.INF
		return Vector2(at.dot(east), -at.dot(up.cross(east))) * (_radius / dot)
	var way := place - Vector2(entry["latitude"], entry["longitude"])
	var level := Vector2(wrapf(way.y, -180.0, 180.0) * cos(deg_to_rad(place.x)), -way.x) * PI / 180.0 * _radius # East and south.
	var heading: float = entry.heading if entry.has("heading") else -float(entry.turn_degrees)
	return level.rotated(-deg_to_rad(heading))
