class_name Flame
extends Node3D
## Exhaust of an engine: a glowing cone that widens where the air is thin.

var radius := 0.6
var strength := 0.0
var air := 1.225

var _cone: MeshInstance3D
var _light: OmniLight3D
var _shown := 0.0


func _ready() -> void:
	_cone = MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = 1.0
	mesh.bottom_radius = 1.0
	mesh.height = 1.0
	mesh.radial_segments = 32
	mesh.rings = 24
	mesh.cap_top = false
	mesh.cap_bottom = false
	_cone.mesh = mesh
	_cone.material_override = ShaderMaterial.new()
	_cone.material_override.shader = preload("res://parts/flame.gdshader")
	_cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_cone)
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.72, 0.42)
	_light.omni_range = 40.0
	_light.shadow_enabled = false
	add_child(_light)


func _process(delta: float) -> void:
	_shown = move_toward(_shown, strength, delta * 6.0)
	visible = _shown > 0.005
	if not visible:
		return
	var thin := 1.0 - clampf(air / 1.225, 0.0, 1.0)
	var length := radius * lerpf(14.0, 22.0, thin) * (0.35 + 0.65 * _shown) * randf_range(0.97, 1.03)
	_cone.scale = Vector3(radius, length, radius)
	_cone.position.y = -length * 0.5
	_cone.material_override.set_shader_parameter("spread", lerpf(0.05, 3.2, pow(thin, 3.0)))
	_cone.material_override.set_shader_parameter("strength", _shown)
	_cone.material_override.set_shader_parameter("thin", thin)
	_light.position.y = -length * 0.25
	_light.light_energy = 9.0 * _shown * randf_range(0.85, 1.15) * lerpf(1.0, 0.35, thin)
