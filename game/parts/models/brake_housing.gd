@tool
extends "res://parts/rocket_part.gd"
## Brake chute housings. As on the jet skins, +Y points forward.
## The hatch origin is the centre of the aft opening, not the wall mount.

const SKIN := preload("res://parts/models/airframe.gd")
const PAINT := preload("res://parts/models/brake_housing.gdshader")
enum Finish { SHELL, WELL, RIM, DOOR, FOOT }

# Axial distance and radius in metres. The first station is the outer rim.
const POD := [
	Vector2(0, 0.140), Vector2(0.009, 0.149), Vector2(0.036, 0.149),
	Vector2(0.042, 0.146), Vector2(0.066, 0.154), Vector2(0.13, 0.16),
	Vector2(0.57, 0.16), Vector2(0.64, 0.156), Vector2(0.716, 0.144),
	Vector2(0.778, 0.125), Vector2(0.832, 0.099), Vector2(0.867, 0.072),
	Vector2(0.891, 0.039), Vector2(0.9, 0),
]
const TAIL := [
	Vector2(0, 0.245), Vector2(0.014, 0.259), Vector2(0.056, 0.259),
	Vector2(0.064, 0.255), Vector2(0.100, 0.271), Vector2(0.24, 0.341),
	Vector2(0.45, 0.438), Vector2(0.65, 0.514), Vector2(0.84, 0.565),
	Vector2(1.02, 0.593), Vector2(1.14, 0.6), Vector2(1.20, 0.6),
]

static var _shells: Dictionary[bool, ArrayMesh] = {}
static var _doors: Dictionary[bool, ArrayMesh] = {}
static var _hulls: Dictionary[bool, ConvexPolygonShape3D] = {}


func _notification(what: int) -> void:
	if what != NOTIFICATION_SCENE_INSTANTIATED:
		return
	# Build before the catalogue or wind tunnel queries this off-tree part.
	var pod := goes_on_walls
	if not _shells.has(pod):
		_build(pod)
	var axis := Vector3.RIGHT * radius if pod else Vector3.ZERO
	$Model.position = axis
	$Hatch.position = axis
	$BrakeChute.position = axis
	$Collision.position = axis
	$Model.mesh = _shells[pod]
	$Hatch.mesh = _doors[pod]
	$Collision.shape = _hulls[pod]


func describe(place: Transform3D) -> Dictionary:
	var part := super.describe(place)
	part.center = place * ($Model.position + Vector3.UP * (height * 0.5))
	return part


# The lid and shell share an origin when shut. Keep this skin unchanged even
# if the pilot cycles the gear (and rebuilds the wind table) during deployment.
func wind_faces_of(model: MeshInstance3D, _open_joint := false) -> PackedVector3Array:
	if model != $Model:
		return PackedVector3Array()
	return model.mesh.get_faces() + $Hatch.mesh.get_faces()


static func _ring(station: Vector2) -> PackedVector3Array:
	var ring := PackedVector3Array()
	for i in SKIN.SIDES:
		var a := TAU * i / SKIN.SIDES
		ring.append(Vector3(station.y * sin(a), station.x, station.y * cos(a)))
	return ring


static func _build(pod: bool) -> void:
	var profile := POD if pod else TAIL
	var bore := 0.112 if pod else 0.198
	var paint := ShaderMaterial.new()
	paint.shader = PAINT
	paint.set_shader_parameter("pod", pod)
	paint.set_shader_parameter("bore", bore)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Return down the inside of the reinforced lip to a dark, blind well.
	var well := _ring(Vector2(bore * 1.6, bore * 0.94))
	var lip := _ring(Vector2(0, bore))
	var previous := _ring(profile[0])
	surface.set_uv2(Vector2(Finish.WELL, 0))
	SKIN._cap(surface, well, Vector3.UP * well[0].y, true)
	SKIN._join(surface, well, lip)
	surface.set_uv2(Vector2(Finish.RIM, 0))
	SKIN._join(surface, lip, previous)
	var contacts := PackedVector3Array()
	for i in range(1, profile.size()):
		var ring := _ring(profile[i])
		surface.set_uv2(Vector2(Finish.RIM if i <= 3 else Finish.SHELL, 0))
		SKIN._join(surface, previous, ring)
		for j in range(0, SKIN.SIDES, 3):
			contacts.append(previous[j])
		previous = ring
	contacts.append_array(previous)
	SKIN._cap(surface, previous, Vector3.UP * previous[0].y, false)
	if pod:
		for y in [0.21, 0.52]:
			_foot(surface, y, contacts)
	_shells[pod] = _finish(surface, paint)
	var hull := ConvexPolygonShape3D.new()
	hull.points = contacts
	_hulls[pod] = hull

	# A separate shallow dished lid with a small annular gap around the seal.
	var door := SurfaceTool.new()
	door.begin(Mesh.PRIMITIVE_TRIANGLES)
	door.set_uv2(Vector2(Finish.DOOR, 0))
	previous = _ring(Vector2(0.014, 0.68) * bore)
	SKIN._cap(door, previous, Vector3.UP * previous[0].y, true)
	for station: Vector2 in [Vector2(0.055, 0.84), Vector2(0.055, 0.93), Vector2(0.085, 0.96), Vector2(0.13, 0.96)]:
		var ring := _ring(station * bore)
		SKIN._join(door, previous, ring)
		previous = ring
	SKIN._cap(door, previous, Vector3.UP * previous[0].y, false)
	_doors[pod] = _finish(door, paint)


## Two chamfered mounting shoes bridge the gap to the curved fuselage wall.
static func _foot(surface: SurfaceTool, y: float, contacts: PackedVector3Array) -> void:
	surface.set_uv2(Vector2(Finish.FOOT, 0))
	var section := PackedVector3Array([
		Vector3(-0.18, y, 0.057), Vector3(-0.154, y, 0.057), Vector3(-0.138, y, 0.037),
		Vector3(-0.138, y, -0.037), Vector3(-0.154, y, -0.057), Vector3(-0.18, y, -0.057),
		Vector3(-0.19, y, -0.048), Vector3(-0.19, y, 0.048)])
	var end := Transform3D(Basis.IDENTITY, Vector3.UP * 0.082) * section
	var center := Vector3(-0.164, y, 0)
	SKIN._cap(surface, section, center, true)
	SKIN._join(surface, section, end)
	SKIN._cap(surface, end, center + Vector3.UP * 0.082, false)
	contacts.append_array(section)
	contacts.append_array(end)


static func _finish(surface: SurfaceTool, paint: ShaderMaterial) -> ArrayMesh:
	surface.set_material(paint)
	surface.generate_normals()
	surface.index()
	return surface.commit()
