@tool
extends "res://parts/rocket_part.gd"
## One indexed skin per part, including the recesses. UV is the original side elevation
## even after reflection; UV2 selects finishes without adding surfaces to the wind mesh.

enum Form { COCKPIT, FUSELAGE, TURBOJET, AFTERBURNER }
enum Finish { SKIN, BORE, PETALS, SCOOP, DUCT }

const AIRFRAME := preload("res://parts/models/airframe.gd")
const PAINT := preload("res://parts/models/jet_airframe.gdshader")

# Y, radius, additional canopy height. Leave the keel circular for the nose gear.
const NOSE := [
	Vector3(0, 0.6, 0), Vector3(0.12, 0.6, 0.024), Vector3(0.28, 0.6, 0.13),
	Vector3(0.45, 0.6, 0.26), Vector3(0.62, 0.6, 0.336), Vector3(0.80, 0.6, 0.36),
	Vector3(1.0, 0.6, 0.35), Vector3(1.20, 0.6, 0.308), Vector3(1.48, 0.594, 0.222),
	Vector3(1.82, 0.573, 0.115), Vector3(2.12, 0.537, 0.031), Vector3(2.32, 0.50, 0),
	Vector3(2.65, 0.425, 0), Vector3(3.04, 0.315, 0), Vector3(3.42, 0.18, 0),
	Vector3(3.85, 0, 0),
]

# From the turbine face out through the throat, then forward over the petals and jacket.
# Y, radius, radial relief between leaves. The extension seats on the circular exit lip.
const NOZZLE := [
	Vector3(0.36, 0.31, 0), Vector3(0.14, 0.355, 0), Vector3(0.018, 0.395, 0),
	Vector3(0, 0.41, 0), Vector3(0, 0.462, 0), Vector3(0.042, 0.478, 0.016),
	Vector3(0.31, 0.545, 0.023), Vector3(0.475, 0.565, 0.012),
	Vector3(0.49, 0.579, 0), Vector3(0.55, 0.579, 0), Vector3(0.58, 0.566, 0),
	Vector3(0.72, 0.594, 0), Vector3(0.88, 0.6, 0), Vector3(1.6, 0.6, 0),
]
const EXTENSION := [
	Vector3(0.31, 0.35, 0), Vector3(0.13, 0.38, 0), Vector3(0.018, 0.417, 0),
	Vector3(0, 0.43, 0), Vector3(0, 0.478, 0), Vector3(0.036, 0.493, 0.015),
	Vector3(0.24, 0.55, 0.022), Vector3(0.36, 0.57, 0.012),
	Vector3(0.38, 0.59, 0), Vector3(0.49, 0.59, 0), Vector3(0.54, 0.572, 0),
	Vector3(0.66, 0.465, 0), Vector3(0.7, 0.462, 0),
]

# Y, stand-off from the circular skin, half width, half height. Roll the leading
# edge into the duct; the rake makes the upper, inboard corner lead the lower one.
const INTAKE := [
	Vector4(4.70, -0.055, 0.05, 0.14), Vector4(4.93, 0.015, 0.087, 0.20),
	Vector4(5.19, 0.095, 0.15, 0.262), Vector4(5.40, 0.13, 0.177, 0.28),
	Vector4(5.475, 0.135, 0.174, 0.275), Vector4(5.49, 0.143, 0.153, 0.249),
	Vector4(5.465, 0.15, 0.133, 0.23), Vector4(5.29, 0.134, 0.111, 0.195),
]

@export var form := Form.COCKPIT

static var _skins: Dictionary[int, ArrayMesh] = {}
static var _hulls: Dictionary[int, ConvexPolygonShape3D] = {}
static var _intakes: Dictionary[int, ConvexPolygonShape3D] = {}


func describe(place: Transform3D) -> Dictionary:
	var part := super.describe(place)
	if form == Form.AFTERBURNER:
		part["afterburner"] = true
	return part


func _notification(what: int) -> void:
	if what != NOTIFICATION_SCENE_INSTANTIATED:
		return
	if not _skins.has(form):
		_build_skin()
	$Model.mesh = _skins[form]
	if form == Form.FUSELAGE:
		$LeftIntake.shape = _intakes[-1]
		$RightIntake.shape = _intakes[1]
	else:
		$Collision.shape = _hulls[form]


func _build_skin() -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var stations := NOSE
	match form:
		Form.FUSELAGE:
			stations = [Vector3(0, radius, 0), Vector3(height, radius, 0)]
		Form.TURBOJET:
			stations = NOZZLE
		Form.AFTERBURNER:
			stations = EXTENSION
	var exhaust := form == Form.TURBOJET or form == Form.AFTERBURNER
	var contacts := PackedVector3Array()
	var previous := PackedVector3Array()
	for k in stations.size():
		var station: Vector3 = stations[k]
		var ring := PackedVector3Array()
		for i in AIRFRAME.SIDES:
			var angle := TAU * i / AIRFRAME.SIDES - PI
			var r := station.y
			if exhaust and i % 3 == 0:
				r -= station.z
			var p := Vector3(r * sin(angle), station.x, r * cos(angle))
			if form == Form.COCKPIT and absf(angle) < PI / 3.0:
				p.x += station.z * 0.12 * sin(3.0 * angle)
				p.z += station.z * cos(1.5 * angle)
			ring.append(p)
			if i % 3 == 0 and (r > 0.0 or i == 0):
				contacts.append(Vector3(station.y * sin(angle), p.y, station.y * cos(angle)) if exhaust else p)
		var finish := Finish.SKIN
		if exhaust:
			if k <= 3:
				finish = Finish.BORE
			elif k <= 7:
				finish = Finish.PETALS
		surface.set_uv2(Vector2(finish, 0))
		if previous.is_empty():
			AIRFRAME._cap(surface, ring, Vector3.UP * station.x, true)
		else:
			surface.set_smooth_group(2 + finish)
			AIRFRAME._join(surface, previous, ring)
		previous = ring
	AIRFRAME._cap(surface, previous, Vector3.UP * height, false)
	if form == Form.FUSELAGE:
		_build_intake(surface, -1)
		_build_intake(surface, 1)
	else:
		_hulls[form] = _hull(contacts)
	var paint := ShaderMaterial.new()
	paint.shader = PAINT
	paint.set_shader_parameter("form", form)
	surface.set_material(paint)
	surface.generate_normals()
	surface.index()
	_skins[form] = surface.commit()


func _build_intake(surface: SurfaceTool, side: int) -> void:
	var contacts := PackedVector3Array()
	var previous := PackedVector3Array()
	for k in INTAKE.size():
		var station: Vector4 = INTAKE[k]
		var ring := PackedVector3Array()
		for i in 16:
			var angle := TAU * i / 16.0
			# Rounded rectangle wrapped around the flank. Reverse the left loop too.
			var u := side * signf(sin(angle)) * pow(absf(sin(angle)), 0.68)
			var v := signf(cos(angle)) * pow(absf(cos(angle)), 0.68)
			var z := -0.105 + v * station.w
			var x := sqrt(radius * radius - z * z) + station.y + u * station.z
			var y := station.x + (0.064 * v - 0.05 * u) * smoothstep(4.7, 5.4, station.x)
			var p := Vector3(side * x, y, z)
			ring.append(p)
			if k <= 5 and i % 2 == 0:
				contacts.append(p)
		var finish := Finish.SCOOP if k <= 5 else Finish.DUCT
		surface.set_uv2(Vector2(finish, 0))
		surface.set_smooth_group(2 + finish)
		if not previous.is_empty():
			AIRFRAME._join(surface, previous, ring)
		previous = ring
	AIRFRAME._cap(surface, previous, Vector3(side * 0.72, 5.29, -0.105), false)
	_intakes[side] = _hull(contacts)


static func _hull(points: PackedVector3Array) -> ConvexPolygonShape3D:
	var hull := ConvexPolygonShape3D.new()
	hull.points = points
	return hull
