extends MultiMeshInstance3D
## A single camera-local draw for rain, snow or a mix. Stable instance IDs
## place both types in rotating planet axes. The field sets the phase split.

@export var world: IgnWorldView
var surfaces := preload("res://world/surface_weather.gd").new()
@onready var _villages := get_node_or_null("../Villages") as Villages
var storms := preload("res://world/thunderstorm.gd").new()
var active := true
var intensity := 0.0

const LIMITS := [0, 6000, 18000]
const CELL := 32.0 # metres; see IgnWorldView::get_weather
var _quality := 0
var _sound := AudioStreamPlayer.new()
var _material := ShaderMaterial.new()
var _drift := Vector3.ZERO
var _snow_drift := Vector3.ZERO
var _last_point := Vector3.ZERO
var _last_time := 0.0


func _ready() -> void:
	process_priority = 90 # Follow the active camera after flight and origin changes.
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	custom_aabb = AABB(-Vector3.ONE * CELL, Vector3.ONE * (2.0 * CELL))
	hide()
	world.add_child(storms)
	_sound.bus = Sound.EFFECTS
	add_child(_sound)
	Settings.changed.connect(_setting)
	_setting("graphics", "precipitation")


func _setting(section: String, key: String) -> void:
	if section != "graphics" or key not in ["", "precipitation", "clouds"]:
		return
	set_quality(Graphics.precipitation_level())


## Apply only to this view. The profiler must never change the player's preferences.
func set_quality(value: int) -> void:
	_quality = clampi(value, 0, LIMITS.size() - 1)
	set_process(_quality > 0)
	set_physics_process(_quality > 0)
	if _quality < 2:
		world.set_showers(false)
	if _quality == 0:
		storms.stop()
		surfaces.clear(world, _villages, _material)
		_clear()
		multimesh = null


func _clear() -> void:
	if intensity > 0.0:
		intensity = 0.0
		hide()
		_sound.stop()
		if is_instance_valid(world) and world.air_effect:
			world.air_effect.set_precipitation(0.0, 0.0)


func _exit_tree() -> void:
	if is_instance_valid(world):
		storms.stop()
		surfaces.clear(world, _villages, _material)
		world.set_showers(false)
	_clear()


func _rain_sound(liquid: float) -> void:
	if liquid < 0.003:
		if _sound.playing:
			_sound.stop()
		return
	if not _sound.stream:
		var loop: AudioStreamWAV = load("res://world/nature/sounds/rain.wav")
		loop.loop_mode = AudioStreamWAV.LOOP_FORWARD
		loop.loop_end = roundi(loop.get_length() * loop.mix_rate)
		_sound.stream = loop
	_sound.volume_db = linear_to_db(0.33 * pow(liquid, 0.7))
	if not _sound.playing:
		_sound.play()


func _prepare(count: int) -> void:
	_material.shader = preload("res://addons/ignition/shaders/rain.gdshader")
	var quad := QuadMesh.new()
	quad.material = _material
	var drops := MultiMesh.new()
	drops.transform_format = MultiMesh.TRANSFORM_3D
	drops.mesh = quad
	drops.instance_count = count
	# All motion is computed in the vertex shader. Upload the identity transforms once.
	var buffer := PackedFloat32Array()
	buffer.resize(count * 12)
	for i in count:
		buffer[i * 12] = 1.0
		buffer[i * 12 + 5] = 1.0
		buffer[i * 12 + 10] = 1.0
	drops.buffer = buffer
	multimesh = drops


func _physics_process(delta: float) -> void:
	surfaces.physics(world, delta)


func _process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	# A dry observer can see a distant shower. Don't gate it on local intensity.
	var outside := active and camera != null and world.get_reference() in [&"home", &"earth"]
	world.set_showers(outside and _quality == 2)
	if not outside or world.get_height_of(camera.global_position) > 10000.0:
		storms.stop()
		surfaces.clear(world, _villages, _material)
		_clear()
		return
	var eye := camera.global_position
	var state := world.get_weather(eye)
	surfaces.update(world, _villages, eye, state, _quality == 2, _material)
	storms.update(eye, state.get("storm", 0.0), surfaces.sheltered)
	var total: float = state.get("precipitation", 0.0)
	if total < 0.003:
		_clear()
		return
	var exposed := 1.0 - world.get_cave_darkness(eye)
	var amount := total * exposed
	if amount < 0.003:
		_clear()
		return
	var count: int = LIMITS[_quality]
	if not multimesh or multimesh.instance_count != count:
		_prepare(count)
	var now := world.get_time_seconds()
	var cell: Vector3 = state.cell_position
	var body := world.get_planet_transform().basis
	var up := body.transposed() * world.get_vertical(eye)
	var east := Vector3.UP.cross(up)
	var fall := -up * 11.0 + east * 2.1
	var snowfall := -up * 1.25 + east * 1.6
	var relative := fall
	if intensity > 0.0 and absf(now - _last_time) < 1.0:
		# Stay attached to the rotating ground, not to the camera. A change
		# of origin alone does not produce a motion streak. Skip time jumps.
		var travel := (cell - _last_point + Vector3.ONE * (CELL * 0.5)).posmod(CELL) - Vector3.ONE * (CELL * 0.5)
		_drift = (_drift + fall * (now - _last_time)).posmod(CELL)
		_snow_drift = (_snow_drift + snowfall * (now - _last_time)).posmod(CELL)
		if delta > 0.0:
			relative -= travel / delta
	_last_time = now
	_last_point = cell
	intensity = amount
	var liquid: float = state.rain * exposed
	var frozen: float = state.snow * exposed
	var visible_count := roundi(count * pow(amount, 0.7))
	var flakes := clampi(roundi(visible_count * frozen / amount), 0, visible_count)
	# Reserve a few of the liquid slots for airborne splash beads, not an extra draw.
	var spray := 0
	if surfaces.has_impacts():
		spray = 3 * floori((visible_count - flakes) / 42.0)
	_material.set_shader_parameter("spray_count", spray)
	if flakes > 0 or spray > 0:
		_material.set_shader_parameter("phase", fposmod(now, 32.0) * TAU / 32.0)
	global_transform = Transform3D(body, eye)
	_material.set_shader_parameter("flake_count", flakes)
	if flakes > 0:
		_material.set_shader_parameter("snow_offset_m", (_snow_drift - cell).posmod(CELL))
		_material.set_shader_parameter("up_body", up)
	if flakes < visible_count:
		_material.set_shader_parameter("offset_m", (_drift - cell).posmod(CELL))
		_material.set_shader_parameter("streak_m", (relative * 0.020).limit_length(1.5))
	_material.set_shader_parameter("daylight", smoothstep(-7.0, 22.0, world.get_sun_elevation()))
	_material.set_shader_parameter("strength", smoothstep(0.0, 0.12, amount) * (0.6 if _quality == 2 else 1.0))
	multimesh.visible_instance_count = visible_count
	show()
	if world.air_effect:
		# The overhead mask clips the particles individually. Keep the view
		# through the door, but no local fog or full-volume rain inside.
		if surfaces.sheltered:
			world.air_effect.set_precipitation(0.0, 0.0)
		else:
			world.air_effect.set_precipitation(liquid, frozen)
	_rain_sound(liquid * (0.12 if surfaces.sheltered else 1.0))
