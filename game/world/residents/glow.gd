extends Node3D
## Too much radiation: somebody shines blue and ticks like a Geiger counter, until he is well again. Cherenkov
## would need water for it, but this is a game. See [method Agency.is_glowing].

const NAME := &"Glow"
const BLUE := Color(0.12, 0.5, 1.0)
const HEARD := 24.0 ## m

static var darkness := 0.0 ## 0: day, 1: night. The eye is used to the dark then, and less light is enough.

var is_player := false ## He hears himself all the time: fewer ticks.

var _skins: Array[MeshInstance3D] = []
var _look := ShaderMaterial.new()
var _lamp := OmniLight3D.new()
var _ticks := AudioStreamPlayer3D.new()
var _halo: MeshInstance3D
var _next := 0.5


static func put_on(figure: Node3D, of_player := false) -> void:
	if figure.has_node(NodePath(NAME)):
		return
	var out := new()
	out.name = NAME
	out.is_player = of_player
	figure.add_child(out)


static func take_off(figure: Node3D) -> void:
	var old := figure.get_node_or_null(NodePath(NAME))
	if old:
		old.free()


func _ready() -> void:
	_look.shader = preload("res://addons/ignition/shaders/glow.gdshader")
	for skin: MeshInstance3D in get_parent().find_children("*", "MeshInstance3D", true, false):
		_skins.append(skin)
	_lamp.light_color = BLUE
	_lamp.light_energy = 2.5
	_lamp.omni_range = 5.0
	_lamp.position.y = 0.7
	_lamp.distance_fade_enabled = true
	_lamp.distance_fade_begin = 80.0
	add_child(_lamp)
	_halo = _make_halo()
	add_child(_halo)
	_ticks.stream = preload("res://world/residents/tick.wav")
	_ticks.bus = Sound.EFFECTS
	_ticks.max_polyphony = 8
	_ticks.unit_size = 3.5
	_ticks.max_distance = HEARD
	_ticks.position.y = 0.7
	add_child(_ticks)


func _exit_tree() -> void:
	for skin in _skins:
		if is_instance_valid(skin):
			if skin.material_overlay == _look:
				skin.material_overlay = null
			elif skin.material_overlay and skin.material_overlay.next_pass == _look:
				skin.material_overlay.next_pass = null


func _process(delta: float) -> void:
	# Soot comes and goes on the same skin.
	for skin in _skins:
		if skin.material_overlay == null:
			skin.material_overlay = _look
		elif skin.material_overlay != _look and skin.material_overlay.next_pass == null:
			skin.material_overlay.next_pass = _look
	var pulse := 1.0 + 0.2 * sin(Time.get_ticks_msec() * 0.0027)
	_lamp.light_energy = lerpf(2.2, 0.16, darkness) * pulse
	_look.set_shader_parameter(&"light", lerpf(1.0, 0.16, darkness))
	((_halo.mesh as QuadMesh).material as StandardMaterial3D).albedo_color = Color(Color.WHITE * lerpf(1.0, 0.2, darkness), 1.0)
	_next -= delta
	if _next < 0.0:
		var camera := get_viewport().get_camera_3d()
		var away := camera.global_position.distance_to(global_position) if camera else INF
		if away < HEARD and is_visible_in_tree():
			_ticks.pitch_scale = randf_range(0.93, 1.08)
			_ticks.play()
		# As in reality: at random, and more often when one comes closer.
		_next = -log(maxf(randf(), 0.001)) / get_rate(away)


## Ticks in a second.
func get_rate(away: float) -> float:
	return 2.0 if is_player else 0.6 + 16.0 / (1.0 + away * away / 9.0)


static func _make_halo() -> MeshInstance3D:
	var fade := Gradient.new()
	fade.set_color(0, Color(BLUE, 0.55))
	fade.set_color(1, Color(BLUE, 0.0))
	fade.add_point(0.45, Color(BLUE, 0.16))
	var picture := GradientTexture2D.new()
	picture.gradient = fade
	picture.fill = GradientTexture2D.FILL_RADIAL
	picture.fill_from = Vector2(0.5, 0.5)
	picture.fill_to = Vector2(0.5, 0.0)
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	look.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	look.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	look.albedo_texture = picture
	look.proximity_fade_enabled = true
	look.proximity_fade_distance = 0.6
	var quad := QuadMesh.new()
	quad.size = Vector2(2.6, 2.6)
	quad.material = look
	var out := MeshInstance3D.new()
	out.mesh = quad
	out.position.y = 0.72
	out.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	out.visibility_range_end = 150.0
	return out
