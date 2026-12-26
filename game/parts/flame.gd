class_name Flame
extends Node3D
## Exhaust of an engine. In dense air a narrow flame; the thinner the air, the wider it spreads.

var radius := 0.6 ## Of the nozzle exit, m.
var exit_pressure := 0.65 ## Atmospheres.
var glow := 1.0 ## 1: soot and flames; less: clean gas.
var tint := Color.WHITE
var strength := 0.0
var air := 1.225 ## Density around, kg/m³.

var _box: MeshInstance3D
var _light: OmniLight3D
var _shown := 0.0


func _ready() -> void:
	_box = MeshInstance3D.new()
	_box.mesh = BoxMesh.new()
	_box.material_override = ShaderMaterial.new()
	_box.material_override.shader = preload("res://parts/flame.gdshader")
	_box.material_override.render_priority = 2
	_box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_box)
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.72, 0.42)
	_light.omni_range = 40.0
	_light.shadow_enabled = false
	add_child(_light)


## How fast the flame gets wide, from the pressure in the nozzle exit and the pressure of the air.
func get_spread() -> float:
	var outside := maxf(air / 1.225, 1.0e-5)
	return clampf(log(exit_pressure / outside) / 6.8, 0.0, 1.0) * 1.15


func _process(delta: float) -> void:
	_shown = move_toward(_shown, strength, delta * 6.0)
	visible = _shown > 0.005
	if not visible:
		return
	var thin := 1.0 - clampf(air / 1.225, 0.0, 1.0)
	var spread := get_spread()
	var squeeze := clampf(1.0 - sqrt(exit_pressure * 1.225 / maxf(air, 1.0e-5)), 0.0, 0.45)
	var length := radius * lerpf(24.0, 62.0, clampf(spread, 0.0, 1.0)) * (0.35 + 0.65 * _shown) * randf_range(0.98, 1.02)
	var s := length / radius
	var wide := radius * (1.0 + spread * pow(s, 0.78) + 0.035 * s * (1.0 - thin)) * 1.35
	_box.scale = Vector3(wide * 2.0, length, wide * 2.0)
	_box.position.y = -length * 0.5
	var material: ShaderMaterial = _box.material_override
	material.set_shader_parameter("exit_radius", radius)
	material.set_shader_parameter("reach", length)
	material.set_shader_parameter("spread", spread)
	material.set_shader_parameter("squeeze", squeeze)
	material.set_shader_parameter("strength", _shown)
	material.set_shader_parameter("thin", thin)
	material.set_shader_parameter("glow", glow)
	material.set_shader_parameter("tint", Vector3(tint.r, tint.g, tint.b))
	_light.position.y = -minf(length * 0.25, 6.0)
	_light.light_color = Color(1.0, 0.72, 0.42).lerp(Color(0.8, 0.88, 1.0), thin)
	_light.light_energy = 9.0 * _shown * randf_range(0.85, 1.15) * lerpf(1.0, 0.12, thin) * glow
