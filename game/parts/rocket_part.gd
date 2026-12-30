@tool
class_name RocketPart
extends Node3D
## One part of a vessel. What it can do comes from modules, which are child nodes. A part that is a
## child of another part is attached to it.
##
## Axes: +Y points to the nose. The origin is the middle of the lower end.

enum Category { COMMAND, TANKS, ENGINES, CONNECT, AIR, LANDING }

@export var title := ""
@export_multiline var description := "" ## One or two sentences for the hangar.
@export var category := Category.TANKS
@export var price := 0.0
@export var required_technology := &""
@export var dry_mass := 100.0: ## kg, without fuel.
	set(value):
		dry_mass = value
		update_configuration_warnings()
@export var radius := 0.9 ## m, for the balance.
@export var height := 1.0
## Is activated together with all other parts of this stage. The highest number comes first.
@export_range(-1, 20) var stage := -1
## Only for the capsule of a ship that is docked from the start: the name of that ship.
@export var ship_name := ""
## Separates from the part it is attached to, with everything below it.
@export var is_decoupler := false
@export var seats := 0 ## Places for people. The ship can be steered from each of them.
@export var is_sheltered := false ## Thick walls keep the radiation out, see [Agency].

@export_group("Thermal")
## Effective skin heat capacity. Zero uses 80 J/K per kg of dry mass, including procedural wings.
@export_range(0.0, 1000000.0, 1.0, "or_greater", "suffix:J/K") var heat_capacity := 0.0
## Temperature of a newly built part. Flight saves keep the actual temperature.
@export_range(1.0, 4000.0, 0.01, "or_greater", "suffix:K") var initial_temperature := 293.15
## At this temperature the part fails immediately in flight.
@export_range(1.0, 4000.0, 1.0, "or_greater", "suffix:K") var failure_temperature := 700.0
## Fraction of ideal thermal radiation emitted by the skin.
@export_range(0.0, 1.0, 0.01) var emissivity := 0.8
## Visual charring and rim sparks only. Neither mass nor thermal protection is consumed.
@export var ablative := false

@export_group("Building")
## Is put onto the wall of another part. Its +X axis points away from the wall.
@export var goes_on_walls := false
@export var wall_distance := 0.0 ## m
## Other parts can be put onto its wall.
@export var has_walls := false
## Becomes as long as the engine that it surrounds needs.
@export var can_stretch := false


var stretch := 1.0: ## Along the axis. Only for parts that can.
	set(value):
		if not can_stretch or is_equal_approx(value, stretch):
			return
		var change := value / stretch
		stretch = value
		height *= change
		for child in get_children():
			if child is RocketPart:
				continue
			child.position.y *= change
			if child is MeshInstance3D:
				child.scale.y = value
			elif child is CollisionShape3D and child.shape is CylinderShape3D:
				child.shape = child.shape.duplicate()
				child.shape.height *= change


# The local Z reflection complements the vessel's X reflection. No node or
# physics shape ever inherits a negative scale. Share the immutable reflected mesh.
const FLIP := Basis(Vector3.RIGHT, Vector3.UP, Vector3.FORWARD)
static var _reflections: Dictionary[Mesh, ArrayMesh] = {}
var reflected := false


static func _reflect_mesh(source: Mesh) -> ArrayMesh:
	if _reflections.has(source):
		return _reflections[source]
	var result := ArrayMesh.new()
	for surface in source.get_surface_count():
		var arrays := source.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var change := Transform3D(FLIP, Vector3.ZERO)
		arrays[Mesh.ARRAY_VERTEX] = change * vertices
		if arrays[Mesh.ARRAY_NORMAL] != null:
			arrays[Mesh.ARRAY_NORMAL] = change * (arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array)
		if arrays[Mesh.ARRAY_TANGENT] != null:
			var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
			for i in range(0, tangents.size(), 4):
				tangents[i + 2] *= -1
				tangents[i + 3] *= -1
			arrays[Mesh.ARRAY_TANGENT] = tangents
		var indices := PackedInt32Array()
		if arrays[Mesh.ARRAY_INDEX] != null:
			indices = arrays[Mesh.ARRAY_INDEX]
		else:
			indices = PackedInt32Array(range(vertices.size()))
		for i in range(0, indices.size(), 3):
			var swap := indices[i + 1]
			indices[i + 1] = indices[i + 2]
			indices[i + 2] = swap
		arrays[Mesh.ARRAY_INDEX] = indices
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		result.surface_set_material(surface, source.surface_get_material(surface))
	_reflections[source] = result
	return result


func reflect_part() -> void:
	if reflected:
		return
	reflected = true
	_reflect_children(self)


func _reflect_children(parent: Node) -> void:
	for child in parent.get_children():
		if child is RocketPart:
			continue
		if child is Node3D:
			child.transform = Transform3D(FLIP * child.basis * FLIP, FLIP * child.position)
		if child is MeshInstance3D and child.mesh:
			child.mesh = _reflect_mesh(child.mesh)
		if child is CollisionShape3D and child.shape is ConvexPolygonShape3D:
			var hull := ConvexPolygonShape3D.new()
			hull.points = Transform3D(FLIP, Vector3.ZERO) * (child.shape as ConvexPolygonShape3D).points
			child.shape = hull
		_reflect_children(child)


func get_points() -> Array[AttachPoint]:
	var out: Array[AttachPoint] = []
	for child in get_children():
		if child is AttachPoint:
			out.append(child)
	return out


func _get_configuration_warnings() -> PackedStringArray:
	var out := PackedStringArray()
	if get_points().is_empty() and not goes_on_walls:
		out.append("Without an AttachPoint nobody can use this part in the hangar.")
	if dry_mass <= 0.0:
		out.append("A part needs a mass.")
	if find_children("*", "CollisionShape3D", true, false).is_empty():
		out.append("Without a CollisionShape3D nothing can touch this part.")
	return out


## For the crew it is a capsule with one seat, unless it says something else.
func get_seats() -> int:
	return seats if seats > 0 or category != Category.COMMAND else 1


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
		"heat_capacity": heat_capacity, "temperature": initial_temperature,
		"failure_temperature": failure_temperature, "emissivity": emissivity,
		"ablative": ablative,
		"turn": place.basis.get_rotation_quaternion(), "seats": get_seats(),
	}
	if goes_on_walls:
		out["eject"] = place.basis.x
		out["eject_speed"] = 3.0
	for module in get_modules():
		module.describe(out, place * _relative(module))
	return out


## In model coordinates. Parts with open flow passages can supply a different aerodynamic skin.
func wind_faces_of(model: MeshInstance3D, _open_joint := false) -> PackedVector3Array:
	if model.has_meta(&"rotor"):
		return PackedVector3Array()
	return model.mesh.get_faces()


## Additional exterior faces in part coordinates that receive heat but already have analytical drag.
func thermal_faces(_open_joint: bool) -> PackedVector3Array:
	return PackedVector3Array()


## Meshes or shapes of this part, also those that a module moves, but not those of parts attached to it.
func get_own(type: String) -> Array[Node3D]:
	var found: Array[Node3D] = []
	_collect_own(self, type, found)
	return found


func _collect_own(node: Node, type: String, found: Array[Node3D]) -> void:
	for child in node.get_children():
		if child is RocketPart or child is Flame:
			continue
		if child.is_class(type) and not child.top_level:
			found.append(child)
		_collect_own(child, type, found)


func _relative(node: Node3D) -> Transform3D:
	var out := node.transform
	var above := node.get_parent()
	while above != self:
		out = (above as Node3D).transform * out
		above = above.get_parent()
	return out
