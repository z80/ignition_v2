class_name PartInfo
extends RefCounted
## What the hangar knows about a part without having one.

var id: StringName
var scene: PackedScene
var title := ""
var description := ""
var category := 0
var price := 0.0
var required_technology := &"" ## Progress asks for it.
var radius := 0.0
var height := 0.0
var dry_mass := 0.0
var fuel := 0.0
var thrust := 0.0
var thrust_ground := 0.0
var exhaust_speed := 0.0
var intake := 0
var is_solid := false
var gas := 0.0 ## Cold gas, kg.
var has_jets := false
var is_port := false
var chute := false
var legs := false
var fins := false
var wing := {} ## Immutable dimensions of this variant, empty for non-wings.
var pattern := -1
var wing_points := PackedVector3Array()
var wing_hulls: Array[PackedVector3Array] = []
var control_hulls: Array[PackedVector3Array] = []
var wing_axes := PackedVector3Array()
var area := 0.0
var _opposite: PartInfo
var is_command := false
var seats := 0
var is_sheltered := false
var is_decoupler := false
var goes_on_walls := false
var wall_distance := 0.0
var has_walls := false
var can_stretch := false
var points: Array[Dictionary] = [] ## "name", "kind", "size", "at" (Transform3D) for each.


## A nacelle keeps its stack axis, even when mounted beside a tank.
func dual_mount() -> bool:
	return (intake > 0 and not goes_on_walls) or id == &"turbojet"


func read(new_id: StringName, new_scene: PackedScene, dimensions := {}) -> bool:
	var part := new_scene.instantiate() as RocketPart
	if part == null:
		return false
	if part is WingPart:
		if not dimensions.is_empty():
			part.configure(dimensions)
		wing = part.settings
		pattern = part.pattern
		wing_points = part.points
		wing_hulls = part.hulls
		for item in part.hinges:
			control_hulls.append(item.mesh.mesh.get_faces())
		wing_axes = part.axes
		area = part.area
	id = new_id
	scene = new_scene
	for key: String in ["title", "description", "category", "price", "required_technology", "radius", "height", "dry_mass",
			"is_decoupler", "goes_on_walls", "wall_distance", "has_walls", "can_stretch", "is_sheltered"]:
		set(key, part.get(key))
	is_command = part.get_seats() > 0
	for point in part.get_points():
		points.append({"name": StringName(point.name), "kind": point.kind, "size": point.size, "at": point.transform})
	var about := part.describe(Transform3D.IDENTITY)
	intake = about.get("intake", 0)
	fuel = about.get("capacity", 0.0)
	thrust = about.get("thrust", 0.0)
	exhaust_speed = about.get("exhaust_space", 0.0)
	thrust_ground = thrust * about.get("exhaust_ground", 0.0) / maxf(exhaust_speed, 1.0)
	is_solid = about.get("solid", false)
	chute = about.get("chute", 0.0) > 0.0
	seats = about.get("seats", 0)
	gas = about.get("gas", 0.0)
	has_jets = about.has("jets")
	is_port = about.get("port", false)
	fins = not about["fins"].is_empty()
	for module in part.get_modules():
		legs = legs or module is LegModule
	part.free()
	return true


## Do not mutate the catalogue entry or a sibling when a player edits a wing.
func resized(dimensions: Dictionary) -> PartInfo:
	var out := PartInfo.new()
	out.read(id, scene, dimensions)
	return out


## Orient the upper skin consistently on opposite radial mounts. Store the result
## on placement so rotating or docking a complete vessel cannot change its shape.
func on_mount(at: Transform3D) -> PartInfo:
	if wing.is_empty():
		return self
	var up := at.basis.z
	var port := up.z < 0.0 if absf(up.z) > 0.0001 else up.x > 0.0
	if port == wing.port:
		return self
	if not _opposite:
		var other := wing.duplicate()
		other.port = port
		_opposite = resized(other)
	return _opposite


func get_point(point_name: StringName) -> Dictionary:
	for point in points:
		if point["name"] == point_name:
			return point
	return {}


## Place of a point, also of a stretched part.
func get_point_at(point_name: StringName, stretch := 1.0) -> Transform3D:
	var at: Transform3D = get_point(point_name).get("at", Transform3D.IDENTITY)
	at.origin.y *= stretch
	return at
