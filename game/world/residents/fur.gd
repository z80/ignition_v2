class_name Fur
## Fluffy fur on the clothes for cold villages: the mesh "Fur" of a figure is drawn in many layers, each a little farther
## outside. Only close to the camera; from farther away the coat below looks the same.

const LAYERS := 14
const SEEN := 45.0 ## m

static var _first: ShaderMaterial


static func grow_on(figure: Node3D) -> void:
	var fur: MeshInstance3D = figure.find_child("Fur", true, false)
	if fur == null:
		return
	fur.material_override = _get_look()
	fur.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fur.visibility_range_end = SEEN
	fur.extra_cull_margin = 0.1


## All layers, chained. Everybody shares them.
static func _get_look() -> ShaderMaterial:
	if _first == null:
		var next: ShaderMaterial = null
		for k in range(LAYERS, 0, -1):
			var one := ShaderMaterial.new()
			one.shader = preload("res://addons/ignition/shaders/fur.gdshader")
			one.set_shader_parameter(&"layer", float(k) / LAYERS)
			one.next_pass = next
			next = one
		_first = next
	return _first
