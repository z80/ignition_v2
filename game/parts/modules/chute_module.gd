@tool
class_name ChuteModule
extends PartModule
## Parachute. Once activated, it opens by itself as soon as that is safe.

@export var drag_area := 420.0 ## m²
@export var canopy: Mesh
@export var canopy_radius := 5.5 ## m, as shown.

var _shown: MeshInstance3D


func describe(part: Dictionary, place: Transform3D) -> void:
	part["chute"] = drag_area
	part["chute_at"] = place.origin


func show_state(state: Dictionary, vessel: Vessel) -> void:
	var open: float = state.get("chute_open", 0.0)
	if open <= 0.01:
		if _shown:
			_shown.hide()
		return
	if _shown == null:
		_shown = MeshInstance3D.new()
		_shown.mesh = canopy
		_shown.top_level = true
		add_child(_shown)
	# Against the wind; upright when it has come to rest.
	var up := vessel.get_up_vector()
	var way := (up * 4.0 - vessel.ground_velocity).normalized()
	var wide := canopy_radius * lerpf(0.12, 1.0, smoothstep(0.1, 1.0, open))
	var side := way.cross(up if absf(way.dot(up)) < 0.98 else vessel.global_basis.x).normalized()
	_shown.global_transform = Transform3D(Basis(side * wide, way * canopy_radius * 1.15, side.cross(way) * wide), global_position)
	_shown.visible = not vessel.is_resting
