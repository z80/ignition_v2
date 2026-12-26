@tool
class_name LegModule
extends PartModule
## Landing leg. Its child node named Strut turns around the Z axis of this node.

@export_range(0.0, 180.0, 0.1, "degrees") var open_angle := 146.2
@export var duration := 1.6 ## s

var _open := 0.0


func show_state(_state: Dictionary, vessel: Vessel) -> void:
	var wanted := 1.0 if vessel.legs_out else 0.0
	if _open == wanted:
		return
	# After loading, or while nobody looks, it is there at once.
	_open = move_toward(_open, wanted, vessel.get_process_delta_time() / duration)
	(get_node("Strut") as Node3D).rotation.z = -deg_to_rad(open_angle) * smoothstep(0.0, 1.0, _open)
	if _open == wanted:
		vessel.shape_changed()


func is_open() -> bool:
	return _open >= 1.0


## At once, for example after loading.
func put(open: bool) -> void:
	_open = 1.0 if open else 0.0
	(get_node("Strut") as Node3D).rotation.z = -deg_to_rad(open_angle) * _open
