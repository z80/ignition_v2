@tool
class_name LampModule
extends PartModule
## Lamps for landing at night: all lights that are children of this node.

@export var works_below := 700.0 ## Metres above the ground.

var _strengths: Dictionary[Light3D, float] = {}


func show_state(_state: Dictionary, vessel: Vessel) -> void:
	var on := 0.0
	if vessel.world and not vessel.instruments.is_empty() and vessel.instruments["ground_height"] < works_below:
		on = Night.darkness(vessel.world) * clampf(vessel.instruments["ground_height"] / 120.0, 0.05, 1.0) # Does not dazzle.
	for child in get_children():
		var lamp := child as Light3D
		if lamp:
			if not _strengths.has(lamp):
				_strengths[lamp] = lamp.light_energy
			lamp.light_energy = _strengths[lamp] * on
			lamp.visible = on > 0.001
