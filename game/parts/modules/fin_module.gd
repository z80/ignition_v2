@tool
class_name FinModule
extends PartModule
## A wing or fin. The node is the centre of its area; its Z axis stands on the flat side.

@export var area := 0.7 ## m²
@export_range(0.0, 45.0, 0.5, "degrees") var steering := 14.0


func describe(part: Dictionary, place: Transform3D) -> void:
	part["fins"].append({"at": place.origin, "normal": place.basis.z.normalized(), "area": area, "steer": deg_to_rad(steering)})
