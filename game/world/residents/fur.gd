class_name Fur
## Fluffy fur on the clothes for cold villages: the mesh "Fur" of a figure is drawn in many layers, each a little farther
## outside. From farther away there are fewer of them, and in the end none: then the coat below looks the same.

const LAYERS := 26 ## Close to the camera,
const FAR_LAYERS := 13 ## and from here on:
const FAR := 8.0 ## m
const SEEN := 45.0 ## m

static var _looks: Dictionary[int, ShaderMaterial] = {}


static func grow_on(figure: Node3D) -> void:
	var fur: MeshInstance3D = figure.find_child("Fur", true, false)
	if fur == null:
		return
	fur.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fur.extra_cull_margin = 0.2
	var far: MeshInstance3D = fur.duplicate()
	far.name = "FurFar"
	fur.get_parent().add_child(far)
	fur.material_override = _get_look(LAYERS)
	fur.visibility_range_end = FAR
	far.material_override = _get_look(FAR_LAYERS)
	far.visibility_range_begin = FAR
	far.visibility_range_end = SEEN


## All layers, chained. Everybody shares them.
static func _get_look(count: int) -> ShaderMaterial:
	if not _looks.has(count):
		var next: ShaderMaterial = null
		for k in range(count, 0, -1):
			var one := ShaderMaterial.new()
			one.shader = preload("res://addons/ignition/shaders/fur.gdshader")
			one.set_shader_parameter(&"layer", float(k) / count)
			one.next_pass = next
			next = one
		_looks[count] = next
	return _looks[count]
