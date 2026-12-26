@tool
class_name GasModule
extends PartModule
## Cold gas for the thrusters, under pressure.

@export var capacity := 25.0 ## kg


func describe(part: Dictionary, _place: Transform3D) -> void:
	part["gas"] = part.get("gas", 0.0) + capacity
	part["gas_capacity"] = part.get("gas_capacity", 0.0) + capacity
