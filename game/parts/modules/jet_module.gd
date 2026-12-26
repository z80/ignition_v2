@tool
class_name JetModule
extends PartModule
## Nozzles for cold gas. Every child node is one of them: its +Y axis is where it pushes the vessel, so the
## gas leaves towards -Y. All jets of a vessel share all its gas.

@export var thrust := 300.0 ## N, of each nozzle.
@export var exhaust_speed := 700.0 ## m/s

var _puffs: Array[MeshInstance3D] = []


func describe(part: Dictionary, place: Transform3D) -> void:
	var jets: Array = part.get("jets", [])
	for nozzle: Node3D in _get_nozzles():
		var at := place * nozzle.transform
		jets.append({"at": at.origin, "push": at.basis.y.normalized() * thrust})
	part["jets"] = jets
	part["jet_exhaust"] = exhaust_speed


func _get_nozzles() -> Array[Node]:
	return get_children().filter(func(child: Node) -> bool: return child is Marker3D)


func show_state(state: Dictionary, vessel: Vessel) -> void:
	var open: PackedFloat32Array = state.get("jets", PackedFloat32Array())
	var works := vessel.state == Vessel.State.FLYING or vessel.state == Vessel.State.TOUCHING
	if _puffs.is_empty():
		if not works or open.is_empty() or Array(open).max() < 0.02:
			return
		for nozzle: Node3D in _get_nozzles():
			var puff := MeshInstance3D.new()
			puff.mesh = _make_puff()
			puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			nozzle.add_child(puff)
			_puffs.append(puff)
	for k in _puffs.size():
		var strong := open[k] if works and k < open.size() else 0.0
		_puffs[k].visible = strong > 0.02
		if strong > 0.02:
			var long := lerpf(0.35, 1.25, strong) * randf_range(0.9, 1.1)
			_puffs[k].scale = Vector3(lerpf(0.6, 1.0, strong), long, lerpf(0.6, 1.0, strong))
			_puffs[k].position.y = -0.5 * long


static var _puff: CylinderMesh


## A pale cone that fades away.
static func _make_puff() -> Mesh:
	if _puff:
		return _puff
	_puff = CylinderMesh.new()
	_puff.top_radius = 0.045
	_puff.bottom_radius = 0.24
	_puff.height = 1.0
	_puff.radial_segments = 14
	_puff.rings = 1
	_puff.cap_top = false
	_puff.cap_bottom = false
	var fade := GradientTexture2D.new()
	fade.gradient = Gradient.new()
	fade.gradient.colors = PackedColorArray([Color(1.0, 1.0, 1.0, 0.75), Color(0.85, 0.92, 1.0, 0.0)])
	fade.gradient.offsets = PackedFloat32Array([0.0, 1.0])
	fade.fill_from = Vector2(0.0, 0.0)
	fade.fill_to = Vector2(0.0, 0.5) # The sides of the cylinder use the upper half of the picture.
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	look.cull_mode = BaseMaterial3D.CULL_DISABLED
	look.albedo_texture = fade
	look.albedo_color = Color(0.9, 0.95, 1.0, 0.8)
	_puff.material = look
	return _puff
