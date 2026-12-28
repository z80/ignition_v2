class_name Villages
extends Node3D
## All villages of a planet. The rules of its terrain say where they are. Those near the camera are built, the others are
## a point of light at night.

const FROM := 9000.0 ## m. Closer than this a village is built,
const TO := 12000.0 ## and beyond this it is taken away again.
const BODY := &"home"
const HOME := "Little Apogee" ## The one closest to the launch site,
const HOME_REACH := 1500.0 ## if it is not farther away than this, m.
const PAD := Vector2(7.215, -177.36) ## Latitude and longitude, as in first_flight.gd.
const LIGHTS := preload("res://addons/ignition/shaders/village_lights.gdshader")

@export var world: IgnWorldView ## Or call [method setup].

var entries: Array = [] ## From [method IgnTerrainDef.get_villages].
var near: Dictionary[int, Village] = {} ## By number in the list.
var dark := 0.0

var _radius := 1.0
var _middles: PackedVector3Array = [] ## In the axes of the planet.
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
	var group := MultiMesh.new()
	group.transform_format = MultiMesh.TRANSFORM_3D
	group.use_custom_data = true
	group.use_colors = true
	group.mesh = QuadMesh.new()
	(group.mesh as QuadMesh).size = Vector2(2.0, 2.0)
	group.instance_count = entries.size()
	var least := HOME_REACH
	for k in entries.size():
		var away := (Vector2(entries[k]["latitude"], entries[k]["longitude"]) - PAD).length() * PI / 180.0 * _radius
		if away < least:
			least = away
			_home = k
		var latitude := deg_to_rad(entries[k]["latitude"])
		var longitude := deg_to_rad(entries[k]["longitude"])
		var up := Vector3(cos(latitude) * cos(longitude), sin(latitude), -cos(latitude) * sin(longitude))
		_middles.append(up * _radius)
		group.set_instance_transform(k, Transform3D(Basis(), up * (_radius + float(entries[k]["height"]) + 6.0)))
		group.set_instance_custom_data(k, Color(entries[k]["size"] * 0.62, fposmod(k * 0.618, 1.0), entries[k]["houses"]))
		group.set_instance_color(k, Color(up.x * 0.5 + 0.5, up.y * 0.5 + 0.5, up.z * 0.5 + 0.5))
	_look.shader = LIGHTS
	_lights = MultiMeshInstance3D.new()
	_lights.multimesh = group
	_lights.material_override = _look
	_lights.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lights.custom_aabb = AABB(Vector3.ONE * -1.0e7, Vector3.ONE * 2.0e7)
	add_child(_lights)


func get_title(number: int) -> String:
	return HOME if number == _home else Village.NAMES[(number * 17 + 5) % Village.NAMES.size()]


func _process(delta: float) -> void:
	if world == null or entries.is_empty():
		return
	var is_here := world.get_reference() == BODY
	_lights.visible = is_here
	if not is_here:
		for number: int in near.keys():
			_remove(number)
		return
	var planet := world.get_planet_transform()
	_lights.global_transform = planet
	var light := lerpf(1.0, 0.16, Night.darkness(world))
	_look.set_shader_parameter(&"to_sun", planet.basis.inverse() * world.get_direction(&"sun"))
	_look.set_shader_parameter(&"light", light * 4.0)
	Village.LAMPLIGHT.set_shader_parameter(&"night", smoothstep(0.1, 0.6, Night.darkness(world)))
	Village.LAMPLIGHT.set_shader_parameter(&"light", light * 1.6)
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	dark = Night.darkness(world)
	Village.LOOK.set_shader_parameter(&"dark", dark)
	Village.LOOK.set_shader_parameter(&"light", light)
	for village: Village in near.values():
		village.shine(dark, light)
	_next -= delta
	if _next < 0.0:
		_next = 0.25
		_choose(planet.affine_inverse() * camera.global_position)


## At most one is built at a time.
func _choose(eye: Vector3) -> void:
	var nearest := -1
	var least := FROM
	for k in _middles.size():
		var away := eye.distance_to(_middles[k])
		if near.has(k):
			if away > TO:
				_remove(k)
		elif away < least:
			least = away
			nearest = k
	if nearest >= 0:
		var village := Village.new()
		village.setup(world, BODY, entries[nearest], get_title(nearest))
		near[nearest] = village
		add_child(village)


func _remove(number: int) -> void:
	near[number].queue_free()
	near.erase(number)


## The village nearest to a point of the world, if it is closer than `reach` (m, from its middle).
func find_near(point: Vector3, reach: float) -> Village:
	var out: Village = null
	for village: Village in near.values():
		var away := village.global_position.distance_to(point)
		if village.visible and away < reach:
			reach = away
			out = village
	return out


## How far it is from here to the nearest house, m: no crater reaches it. See [method Blast.dig].
func get_free_radius(body: StringName, place: Vector2) -> float:
	var out := INF
	if body != BODY:
		return out
	for k in entries.size():
		var entry: Dictionary = entries[k]
		var way := place - Vector2(entry["latitude"], entry["longitude"])
		var level := Vector2(wrapf(way.y, -180.0, 180.0) * cos(deg_to_rad(place.x)), -way.x) * PI / 180.0 * _radius # East and south.
		if level.length() > float(entry["size"]) + 150.0:
			continue
		if not _plans.has(k):
			_plans[k] = IgnTerrainDef.get_village_plan(entry["size"], entry["seed"])
		var here := level.rotated(-deg_to_rad(entry["heading"]))
		for house: Dictionary in _plans[k]["houses"]:
			var beside := (here - (house["at"] as Vector2)).rotated(float(house["turn"])).abs() - (house["half"] as Vector2)
			out = minf(out, beside.max(Vector2.ZERO).length() - 1.5)
		for thing: Dictionary in _plans[k]["things"]:
			if thing["kind"] in [0, 1, 2, 3, 4]:
				out = minf(out, here.distance_to(thing["at"]) - 1.2)
	return out
