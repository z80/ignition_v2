@tool
class_name WheelModule
extends PartModule
## Reaction wheels: turn the vessel without fuel.

@export var torque := 3500.0 ## N m


func describe(part: Dictionary, _place: Transform3D) -> void:
	part["wheel_torque"] = part.get("wheel_torque", 0.0) + torque
