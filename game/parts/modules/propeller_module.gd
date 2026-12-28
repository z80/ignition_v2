@tool
extends "res://parts/modules/engine_module.gd"
## The thrust point is the centre of the disk. Only the blades turn, not the cowling.

var _speed := 0.0


func describe(part: Dictionary, place: Transform3D) -> void:
	super.describe(part, place)
	part["propeller"] = true


func show_state(state: Dictionary, vessel: Vessel) -> void:
	var throttle: float = vessel.core.throttle if state.get("burns", false) else 0.0
	if throttle > 0.0:
		vessel.running_propellers.append(self)
	var delta := vessel.get_process_delta_time()
	# Slow the displayed rotation so three identical blades don't strobe backwards.
	_speed = move_toward(_speed, throttle * 28.0, 45.0 * delta)
	$Blades.rotate_y(_speed * delta)
