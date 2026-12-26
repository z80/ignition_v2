@tool
class_name RocketPart
extends Node3D
## One part of a vessel. What it can do comes from modules, which are child nodes. A part that is a
## child of another part is attached to it.
##
## Axes: +Y points to the nose. The origin is the middle of the lower end.

@export var title := ""
@export var dry_mass := 100.0: ## kg, without fuel.
	set(value):
		dry_mass = value
		update_configuration_warnings()
@export var radius := 0.9 ## m, for the balance.
@export var height := 1.0
## Is activated together with all other parts of this stage. The highest number comes first.
@export_range(-1, 20) var stage := -1
## Separates from the part it is attached to, with everything below it.
@export var is_decoupler := false


func _get_configuration_warnings() -> PackedStringArray:
	var out := PackedStringArray()
	if dry_mass <= 0.0:
		out.append("A part needs a mass.")
	if find_children("*", "CollisionShape3D", true, false).is_empty():
		out.append("Without a CollisionShape3D nothing can touch this part.")
	return out


## Modules of this part, not those of parts attached to it.
func get_modules() -> Array[PartModule]:
	var found: Array[PartModule] = []
	_collect(self, found)
	return found


func _collect(node: Node, found: Array[PartModule]) -> void:
	for child in node.get_children():
		if child is RocketPart:
			continue
		if child is PartModule:
			found.append(child)
		_collect(child, found)


## What the core needs to know. `place`: this part in the axes of the vessel.
func describe(place: Transform3D) -> Dictionary:
	var out := {
		"name": String(name), "stage": stage, "center": place * Vector3(0.0, height * 0.5, 0.0),
		"dry_mass": dry_mass, "radius": radius, "height": height, "splits": is_decoupler, "fins": [],
	}
	for module in get_modules():
		module.describe(out, place * _relative(module))
	return out


func _relative(node: Node3D) -> Transform3D:
	var out := node.transform
	var above := node.get_parent()
	while above != self:
		out = (above as Node3D).transform * out
		above = above.get_parent()
	return out
