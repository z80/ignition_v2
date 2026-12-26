@tool
class_name TankModule
extends PartModule
## Holds fuel for engines that are connected without a decoupler in between.

@export var capacity := 1000.0 ## kg
@export_range(0.0, 1.0) var filled := 1.0


func describe(part: Dictionary, _place: Transform3D) -> void:
	part["capacity"] = capacity
	part["fuel"] = capacity * filled
