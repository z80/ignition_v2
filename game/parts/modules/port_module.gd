@tool
class_name PortModule
extends PartModule
## Docks with the port of another vessel, front on front. The node lies in the middle of the front, its +Y
## axis points outwards.


func describe(part: Dictionary, place: Transform3D) -> void:
	part["port"] = true
	part["port_at"] = place.origin
	part["port_axis"] = place.basis.y.normalized()
