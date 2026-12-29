extends BoneAttachment3D
## Both eyes follow one clock, independent of the pose and speed of the body.

const Eyes := preload("res://world/residents/eyes.gd")
const CLOSE := 0.075
const HOLD := 0.045
const OPEN := 0.130

static var _shell: SphereMesh
var _look := ShaderMaterial.new()
var _random := RandomNumberGenerator.new()
var _elapsed: float


static func fit(skeleton: Skeleton3D, who: String) -> void:
	if not Eyes.FIT.has(who):
		return
	var lids := new()
	lids.name = "Blink"
	lids.bone_name = "head"
	lids._setup(Eyes.FIT[who])
	skeleton.add_child(lids)


func _setup(data: Array) -> void:
	var centre: Vector3 = data[0]
	var radii: Vector3 = data[1]
	_look.shader = preload("res://addons/ignition/shaders/blink.gdshader")
	_look.set_shader_parameter(&"open_lid", data[2])
	_look.set_shader_parameter(&"skin", data[3])
	_look.set_shader_parameter(&"iris", data[4])
	_look.set_shader_parameter(&"gaze", data[5])
	_look.set_shader_parameter(&"closed", 0.0)
	if not _shell:
		_shell = SphereMesh.new()
		_shell.radial_segments = 32
		_shell.rings = 16
	for side: float in [-1.0, 1.0]:
		var lid := MeshInstance3D.new()
		lid.mesh = _shell
		lid.material_override = _look
		lid.position = Vector3(side * centre.x, centre.y, centre.z)
		# Up close this shell draws both the eye and lids. The mesh colour takes over at distance.
		lid.scale = 2.0 * (radii + Vector3.ONE * 0.001)
		lid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		lid.visibility_range_end = 25.0
		add_child(lid)
	_elapsed = -_random.randf_range(0.6, 5.0)


func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed < 0.0:
		return
	if _elapsed >= CLOSE + HOLD + OPEN:
		_look.set_shader_parameter(&"closed", 0.0)
		_elapsed = -_random.randf_range(2.0, 5.5)
		return
	var closed := smoothstep(0.0, CLOSE, _elapsed) - smoothstep(CLOSE + HOLD, CLOSE + HOLD + OPEN, _elapsed)
	_look.set_shader_parameter(&"closed", closed)
