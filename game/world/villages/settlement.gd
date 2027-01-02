class_name Settlement
extends Placed
## Something that people have built at one place of a planet: a [Village] or [Works]. Built from the shapes of
## tools/village/make_village.gd, solid, and never destroyed.

const MODELS := "res://world/villages/models/"
const LOOK := preload("res://world/villages/house.tres")
const LAMPLIGHT := preload("res://world/villages/lamplight.tres")
const RED_LIGHT := preload("res://world/villages/red_light.tres")
const WIND_FROM := 250.0 ## Degrees from north to east, for mills, turbines and steam.

static var _solids: Dictionary[Mesh, Shape3D] = {}

var snow := 0.0 ## 0 to 1, see [method get_snow].

var _film := 0.0
var _body: StaticBody3D
var _steps: Array[Callable] = [] ## One in each picture, so that no one takes long.


## How much snow lies there, as in terrain_surface.gdshader.
static func get_snow(at_latitude: float) -> float:
	return smoothstep(0.80, 0.93, absf(sin(deg_to_rad(at_latitude))))


## `entry`: from [method IgnTerrainDef.get_villages] or [method IgnTerrainDef.get_works].
func _begin(new_world: IgnWorldView, new_body: StringName, entry: Dictionary) -> void:
	world = new_world
	body = new_body
	latitude = entry["latitude"]
	longitude = entry["longitude"]
	heading = entry["heading"]
	snow = get_snow(latitude)


func _ready() -> void:
	super()
	put_right()
	_body = StaticBody3D.new()
	add_child(_body)


func _process(delta: float) -> void:
	super(delta)
	if not _steps.is_empty():
		_steps.pop_front().call()


## `dark`: 0 by day, 1 at night. `light`: strength of all lamps for an eye that is used to the dark.
func shine(_dark: float, _light: float) -> void:
	pass


## Height of the ground at a place, seen from here.
func get_ground(x: float, z: float) -> float:
	return to_local(world.get_ground(to_global(Vector3(x, 0.0, z)))).y


## Where the wind blows to, seen from here.
func get_wind() -> Vector3:
	return Vector3.FORWARD.rotated(Vector3.UP, -deg_to_rad(WIND_FROM + 180.0 - heading))


static func _model(kind: StringName) -> ArrayMesh:
	return load(MODELS + kind + ".res")


static func _solid(mesh: Mesh) -> Shape3D:
	if not _solids.has(mesh):
		_solids[mesh] = mesh.create_trimesh_shape()
	return _solids[mesh]


func _add_shape(shape: Shape3D, place: Transform3D) -> void:
	var owner_ := _body.create_shape_owner(_body)
	_body.shape_owner_set_transform(owner_, place)
	_body.shape_owner_add_shape(owner_, shape)


# A blade has its actual swept position, not a solid invisible disc. The
# collision follows the animated local transform and the moving planet frame.
func _add_rotating_solid(rotor: MeshInstance3D) -> void:
	var moving := AnimatableBody3D.new()
	moving.sync_to_physics = false
	var collision := CollisionShape3D.new()
	collision.shape = _solid(rotor.mesh)
	moving.add_child(collision)
	rotor.add_child(moving)


func _add_box(size: Vector3, place: Transform3D) -> void:
	var box := BoxShape3D.new()
	box.size = size
	_add_shape(box, place)


func set_rain_film(amount: float) -> void:
	if is_equal_approx(amount, _film):
		return
	_film = amount
	for item in get_children():
		if item is MultiMeshInstance3D and item.material_override == LOOK:
			item.set_instance_shader_parameter(&"rain_film", amount)


## `entries`: a place and a colour with random numbers for each.
func _add_group(mesh: Mesh, entries: Array, look: Material) -> MultiMeshInstance3D:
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
	if look == LOOK:
		out.set_instance_shader_parameter(&"snow", snow)
		out.set_instance_shader_parameter(&"rain_film", _film)
	add_child(out)
	return out


## One thing that is there once.
func _add_one(kind: StringName, place: Transform3D, chance: RandomNumberGenerator, is_solid := true) -> void:
	_add_group(_model(kind), [[place, get_colors(chance)]], LOOK)
	if is_solid:
		_add_shape(_solid(_model(kind)), place)


static func get_colors(chance: RandomNumberGenerator) -> Color:
	return Color(chance.randf(), chance.randf(), chance.randf(), chance.randf())


## From farther away a lamp or a window is smaller than a point of the screen. Each gets a point of light then.
func _add_lights(places: Array[Vector3], look := LAMPLIGHT) -> void:
	var square := QuadMesh.new()
	square.size = Vector2(2.0, 2.0)
	var entries := []
	for k in places.size():
		entries.append([Transform3D(Basis(), places[k]), Color(0.3, fposmod(k * 0.618, 1.0), 8.0 + 14.0 * fposmod(k * 0.381, 1.0))])
	_add_group(square, entries, look).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
