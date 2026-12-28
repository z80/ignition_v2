class_name Village
extends Placed
## One village: houses, a mill, lamps and gardens. Its plan comes from the same rule that has drawn the paths and
## fields on the ground, see core/src/village.cpp. Nothing here can be destroyed.
##
## X is the main street, the middle is the origin.

const MODELS := "res://world/villages/models/"
const HOUSES: Array[StringName] = [&"cottage", &"long", &"tall", &"corner", &"barn", &"shop", &"mill"]
const THINGS: Array[StringName] = [&"lamp", &"bench", &"well", &"sign", &"tree", &"fence", &"bale", &"cart", &"bush"]
const MILL := 6
const LAMPS := 10 ## So many of them really light their surroundings.
const LOOK := preload("res://world/villages/house.tres")
const LAMPLIGHT := preload("res://world/villages/lamplight.tres")
const NATURE := "res://world/nature/"
const TREES: Array[StringName] = [&"broad_tree_1", &"broad_tree_2"]
const BUSHES: Array[StringName] = [&"bush_1", &"bush_2"]
const HUB := Vector3(0.0, 10.3, 3.0) ## Of the sails.

## What a village may be called.
const NAMES: Array[String] = [
	"Lower Nozzle", "Upper Nozzle", "Little Gimbal", "Perigee Bottom", "New Ullage", "Hold Point", "Much Thrusting", "Old Scrub",
	"Slow Countdown", "Splashford", "Umbilical End", "Great Staging", "Coldgas Green", "Kerbside", "Delta Vale", "Hydrazine Hill",
	"Orbit's Rest", "Turbopump", "Great Payload", "Fairing Cross", "Retrograde", "Prograde", "Nether Boosting", "Long Burnham",
	"Windowsill", "Tank's Corner", "Strutton", "Cape Cabbage", "Reentry-on-Sea", "Weather Hold", "Ignition Row", "Quiet Pad",
	"Bolt Hole", "Coasting", "Apsis Magna", "Apsis Parva", "Node Hollow", "Telemetry", "Ascot Ascent", "Little Drift"]

var title := ""
var plan := {}
var built := 100.0 ## m. Radius of the part with houses.

var _sails: Node3D
var _lamps: Array[OmniLight3D] = []
var _speed := 0.5
var _body: StaticBody3D
var _steps: Array[Callable] = []


## `entry`: from [method IgnTerrainDef.get_villages].
func setup(new_world: IgnWorldView, new_body: StringName, entry: Dictionary, new_title: String) -> void:
	world = new_world
	body = new_body
	latitude = entry["latitude"]
	longitude = entry["longitude"]
	heading = entry["heading"]
	visible_to = 14000.0
	title = new_title
	plan = IgnTerrainDef.get_village_plan(entry["size"], entry["seed"])
	built = plan["built"]


func _ready() -> void:
	super()
	put_right()
	_body = StaticBody3D.new()
	add_child(_body)
	_build_houses()
	_steps = [_build_things, _build_lights] # In the next pictures, so that no one takes long.


func _process(delta: float) -> void:
	super(delta)
	if not _steps.is_empty():
		_steps.pop_front().call()
	if _sails and visible:
		_sails.rotate_object_local(Vector3.BACK, delta * _speed)


## `dark`: 0 by day, 1 at night.
func shine(dark: float, light: float) -> void:
	for lamp in _lamps:
		lamp.visible = dark > 0.12
		lamp.light_energy = 2.2 * smoothstep(0.1, 0.5, dark) * light


## Height of the ground at a place of the village.
func get_ground(x: float, z: float) -> float:
	return to_local(world.get_ground(to_global(Vector3(x, 0.0, z)))).y


func _build_houses() -> void:
	var by_kind: Dictionary[int, Array] = {}
	for house: Dictionary in plan["houses"]:
		var at: Vector2 = house["at"]
		var turn := Basis(Vector3.UP, house["turn"])
		var door := turn * Vector3(0.0, 0.0, house["half"].y)
		var place := Transform3D(turn, Vector3(at.x, get_ground(at.x + door.x, at.y + door.z), at.y))
		house["place"] = place
		var chance := RandomNumberGenerator.new()
		chance.seed = house["seed"]
		by_kind.get_or_add(house["kind"], []).append([place, Color(chance.randf(), chance.randf(), chance.randf(), chance.randf())])
		var mesh := _model(HOUSES[house["kind"]])
		_add_shape(_solid(mesh), place)
		if house["kind"] == MILL:
			_sails = MeshInstance3D.new()
			_sails.mesh = _model(&"sails")
			_sails.position = place * HUB
			_sails.basis = turn
			_sails.rotate_object_local(Vector3.BACK, chance.randf() * TAU)
			_speed = chance.randf_range(0.35, 0.6)
			add_child(_sails)
	for kind: int in by_kind:
		_add_group(_model(HOUSES[kind]), by_kind[kind], LOOK)


func _build_things() -> void:
	var groups: Dictionary[StringName, Array] = {}
	for thing: Dictionary in plan["things"]:
		var at: Vector2 = thing["at"]
		var kind: StringName = THINGS[thing["kind"]]
		var chance := RandomNumberGenerator.new()
		chance.seed = thing["seed"]
		var place := Transform3D(Basis(Vector3.UP, thing["turn"]), Vector3(at.x, get_ground(at.x, at.y), at.y))
		var custom := Color(chance.randf(), chance.randf(), chance.randf(), chance.randf())
		match kind:
			&"tree", &"bush":
				var size := chance.randf_range(0.55, 0.85) if kind == &"tree" else chance.randf_range(0.42, 0.62)
				place.basis = place.basis.scaled(Vector3.ONE * size)
				var number := chance.randi() % 2
				custom = Color(number, chance.randf(), size, 4000.0)
				groups.get_or_add((TREES if kind == &"tree" else BUSHES)[number], []).append([place, custom])
				if kind == &"tree":
					var trunk := CylinderShape3D.new()
					trunk.radius = 0.25 * size
					trunk.height = 4.0
					_add_shape(trunk, place.orthonormalized().translated_local(Vector3.UP * 1.5))
				continue
			&"sign":
				var post := Signpost.new()
				post.words = title
				post.transform = place
				add_child(post)
			&"lamp":
				if _lamps.size() < LAMPS:
					var lamp := OmniLight3D.new()
					lamp.position = place * Vector3(0.0, 2.85, 0.0)
					lamp.light_color = Color(1.0, 0.78, 0.5)
					lamp.omni_range = 13.0
					lamp.omni_attenuation = 1.3
					lamp.distance_fade_enabled = true
					lamp.distance_fade_begin = 220.0
					lamp.distance_fade_length = 60.0
					lamp.hide()
					add_child(lamp)
					_lamps.append(lamp)
		if kind != &"sign":
			groups.get_or_add(kind, []).append([place, custom])
		if kind != &"lamp":
			var room := _model(kind).get_aabb()
			var block := BoxShape3D.new()
			block.size = room.size
			_add_shape(block, place.translated_local(room.get_center()))
	for kind: StringName in groups:
		if kind in TREES or kind in BUSHES:
			_add_group(load(NATURE + kind + ".res"), groups[kind], load(NATURE + ("broad_tree.tres" if kind in TREES else "bush.tres")))
		else:
			_add_group(_model(kind), groups[kind], LOOK)


## From farther away a lamp or a window is smaller than a point of the screen. Each gets a point of light then.
func _build_lights() -> void:
	var places: Array[Vector3] = []
	for thing: Dictionary in plan["things"]:
		if THINGS[thing["kind"]] == &"lamp":
			places.append(Vector3(thing["at"].x, get_ground(thing["at"].x, thing["at"].y) + 2.85, thing["at"].y))
	for house: Dictionary in plan["houses"]:
		for side: float in [-1.0, 1.0]:
			places.append(house["place"] * Vector3(side * 1.7, 2.0, house["half"].y + 0.3))
	var group := MultiMesh.new()
	group.transform_format = MultiMesh.TRANSFORM_3D
	group.use_custom_data = true
	var square := QuadMesh.new()
	square.size = Vector2(2.0, 2.0)
	group.mesh = square
	group.instance_count = places.size()
	for k in places.size():
		group.set_instance_transform(k, Transform3D(Basis(), places[k]))
		group.set_instance_custom_data(k, Color(0.3, fposmod(k * 0.618, 1.0), 8.0 + 14.0 * fposmod(k * 0.381, 1.0)))
	var out := MultiMeshInstance3D.new()
	out.multimesh = group
	out.material_override = LAMPLIGHT
	out.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(out)


func _model(kind: StringName) -> ArrayMesh:
	return load(MODELS + kind + ".res")


static var _solids: Dictionary[Mesh, Shape3D] = {}

static func _solid(mesh: Mesh) -> Shape3D:
	if not _solids.has(mesh):
		_solids[mesh] = mesh.create_trimesh_shape()
	return _solids[mesh]


func _add_shape(shape: Shape3D, place: Transform3D) -> void:
	var out := CollisionShape3D.new()
	out.shape = shape
	out.transform = place
	_body.add_child(out)


## `entries`: a place and a colour with random numbers for each.
func _add_group(mesh: Mesh, entries: Array, look: Material) -> void:
	var group := MultiMesh.new()
	group.transform_format = MultiMesh.TRANSFORM_3D
	group.use_custom_data = true
	group.mesh = mesh
	group.instance_count = entries.size()
	for k in entries.size():
		group.set_instance_transform(k, entries[k][0])
		group.set_instance_custom_data(k, entries[k][1])
	var out := MultiMeshInstance3D.new()
	out.multimesh = group
	out.material_override = look
	add_child(out)
