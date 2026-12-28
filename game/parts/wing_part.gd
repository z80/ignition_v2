@tool
class_name WingPart
extends RocketPart
## Wall-mounted half-wing. The attachment is at mid-chord, not at the trailing edge.
## One set of dimensions feeds the picture, contact hull, balance and lifting panels.

enum Pattern { RECTANGULAR, TAPERED, DELTA, SWEPT, DOUBLE_DELTA, CRANKED, COMPOUND, ELLIPTICAL, OGIVAL }
enum Profile { STRAIGHT, GULL, INVERTED }
const PROFILES := ["Straight", "Gull", "Inverted gull"]
const BENT := [Pattern.DOUBLE_DELTA, Pattern.CRANKED, Pattern.COMPOUND]
const THIN := [Pattern.SWEPT, Pattern.DOUBLE_DELTA, Pattern.CRANKED, Pattern.OGIVAL]
const BEND_FIELDS := [
	["inner_angle", "Inner angle", "°", 1.0, 40.0, 1.0, 18.0],
	["outer_angle", "Outer angle", "°", 0.0, 35.0, 1.0, 6.0],
	["bend", "Bend at", "%", 10.0, 90.0, 1.0, 32.0],
]

# Stable numeric IDs shared with ign::Fin::Role. Zero means an uncut wing.
const ROLES := ["Fixed", "Aileron", "Elevator", "Rudder", "Elevon"]
const SURFACE := [
	["start", "Span start", "%", 2.0, 90.0, 1.0, 35.0],
	["end", "Span end", "%", 10.0, 98.0, 1.0, 95.0],
	["depth", "Chord depth", "%", 10.0, 45.0, 1.0, 25.0],
	["travel", "Travel", "°", 5.0, 30.0, 1.0, 15.0],
	["trim", "Trim", "°", -30.0, 30.0, 0.5, 0.0],
]
const PAINT := preload("res://parts/wing_paint.gdshader")
const DENSITY := 18.0 ## kg per square metre of a 10% wing, initial game balance.

@export var pattern := Pattern.RECTANGULAR
var settings := {}
var area := 0.0
var panel: Dictionary
var points: PackedVector3Array
var span_axis: Vector3
var axes: PackedVector3Array
var wind_faces := PackedVector3Array() # Neutral envelope, independent of stick and trim.
var flap: MeshInstance3D
var hinge: Vector3
var axis: Vector3
var control_center: Vector3
var control_area := 0.0


var panels: Array[Dictionary] = []
var hulls: Array[PackedVector3Array] = []
var hinges: Array[Dictionary] = []
var _extra_shapes: Array[CollisionShape3D] = []


## Key, label, units, minimum, maximum, step and initial value.
static func controls(kind: int) -> Array:
	var out := [
		["span", "Half-span", "m", 0.5, 8.0, 0.05, [3.0, 4.0, 2.6, 4.25, 4.0, 4.5, 5.0, 4.5, 3.5][kind]],
		["chord", "Chord" if kind == Pattern.RECTANGULAR else "Root chord", "m", 0.4, 5.0, 0.05,
			[1.4, 1.7, 3.2, 3.15, 4.8, 4.0, 2.2, 2.0, 4.6][kind]],
	]
	if kind in [Pattern.TAPERED, Pattern.COMPOUND]:
		out.append(["tip", "Tip chord", "m", 0.15, 5.0, 0.05, 0.8])
		out.append(["sweep", "Sweep", "°", -20.0, 45.0, 1.0, 12.0])
	elif kind == Pattern.SWEPT:
		out.append(["tip", "Tip chord", "m", 0.2, 4.0, 0.05, 1.05])
		out.append(["sweep", "LE sweep", "°", -50.0, 65.0, 1.0, 40.0])
	elif kind in [Pattern.DOUBLE_DELTA, Pattern.CRANKED]:
		out.append(["sweep", "Inner sweep", "°", 0.0, 72.0, 1.0, 59.0])
		out.append(["outer", "Outer sweep", "°", 0.0, 65.0, 1.0, 32.0])
		if kind == Pattern.CRANKED:
			out.append(["tip", "Tip chord", "m", 0.1, 5.0, 0.05, 0.85])
	elif kind == Pattern.ELLIPTICAL:
		out.append(["tip", "Tip chord", "m", 0.0, 5.0, 0.05, 0.0])
		out.append(["sweep", "Sweep", "°", -25.0, 45.0, 1.0, 0.0])
		out.append(["ellipse", "Ellipticity", "%", 0.0, 100.0, 1.0, 100.0])
	elif kind in [Pattern.DELTA, Pattern.OGIVAL]:
		out.append(["sweep", "Rear sweep", "°", -15.0, 30.0, 1.0, 0.0])
		if kind == Pattern.OGIVAL:
			out.append(["curve", "Curvature", "%", 0.0, 100.0, 1.0, 75.0])
	if kind in [Pattern.DELTA, Pattern.DOUBLE_DELTA, Pattern.OGIVAL]:
		out.append(["clip", "Tip / root", "%", 0.0, 50.0, 1.0, 0.0])
	if kind in BENT:
		out.append(["kink", "Break at", "%", 10.0, 90.0, 1.0, 40.0])
	if kind in [Pattern.CRANKED, Pattern.COMPOUND]:
		out.append(["knee", "Break / root", "%", 10.0, 100.0, 1.0, 65.0 if kind == Pattern.CRANKED else 88.0])
	out.append_array([
		["thickness", "Thickness", "%", 3.0, 10.0, 0.5, 5.0] if kind in THIN else ["thickness", "Thickness", "%", 5.0, 20.0, 1.0, 10.0],
		["dihedral", "Dihedral", "°", -20.0, 30.0, 1.0, 0.0],
		["incidence", "Incidence", "°", -10.0, 15.0, 0.5, 0.0],
	])
	return out


func _notification(what: int) -> void:
	if what == NOTIFICATION_SCENE_INSTANTIATED:
		configure({}) # Catalogue and previews also work before entering the tree.


func configure(values: Dictionary) -> void:
	var next := {}
	var fields := controls(pattern)
	var profile: Variant = values.get("profile", 0)
	if (profile is float or profile is int) and (profile == 1 or profile == 2):
		next.profile = int(profile)
		fields.append_array(BEND_FIELDS)
	var role: Variant = values.get("role", 0)
	if (role is float or role is int) and role > 0 and role < ROLES.size() and role == int(role):
		next.role = int(role)
		fields.append_array(SURFACE)
	for field: Array in fields:
		var value: Variant = values.get(field[0], field[6])
		if not (value is float or value is int) or not is_finite(float(value)):
			value = field[6]
		next[field[0]] = clampf(snappedf(value, field[5]), field[3], field[4])
	if next.has("tip"):
		next.tip = minf(next.tip, next.chord)
	if next.has("knee"):
		var minimum := 0.15 if pattern == Pattern.COMPOUND else 0.1
		next.knee = maxf(next.knee, ceilf(minimum * 100.0 / next.chord - 0.00001))
		next.tip = minf(next.tip, floorf(next.chord * next.knee * 0.2 + 0.00001) * 0.05)
	if pattern == Pattern.DOUBLE_DELTA:
		# Straight trailing edge fixes the chord at the break. Limit inner sweep before it vanishes.
		var split: float = next.kink * 0.01
		var chord_at_break := lerpf(next.chord, next.chord * next.clip * 0.01, split)
		var slope: float = tan(deg_to_rad(next.outer)) + (chord_at_break - 0.04) / (next.span * split * (1.0 - split))
		next.sweep = clampf(next.sweep, 0.0, maxf(0.0, floorf(rad_to_deg(atan(slope)))))
	if next.has("role"):
		next.end = maxf(next.start + 5.0, next.end)
		next.trim = clampf(next.trim, -next.travel, next.travel)
	next.port = values.get("port") is bool and values.port
	if settings == next:
		return
	settings = next
	_rebuild()


## Mid-chord position and width in the unfolded half-wing. Sweep refers to the
## leading edge for the sharp cranked patterns and to the rear for the deltas.
func section(t: float) -> Vector2:
	var root: float = settings.chord
	var tip: float = settings.get("tip", root * settings.get("clip", 100.0) * 0.01)
	var width := lerpf(root, tip, t)
	var split: float = settings.get("kink", 50.0) * 0.01
	var slope := tan(deg_to_rad(settings.get("sweep", 0.0)))
	var back: float = t * settings.span * slope
	if settings.has("knee"):
		var knee: float = root * settings.knee * 0.01
		width = lerpf(root, knee, t / split) if t <= split else lerpf(knee, tip, (t - split) / (1.0 - split))
	match pattern:
		Pattern.ELLIPTICAL:
			width = lerpf(width, tip + (root - tip) * sqrt(maxf(0.0, 1.0 - t * t)), settings.ellipse * 0.01)
		Pattern.OGIVAL, Pattern.DELTA:
			width -= (root - tip) * settings.get("curve", 0.0) * 0.01 * t * (1.0 - t)
			back += (root - width) * 0.5
		Pattern.SWEPT:
			back -= (root - width) * 0.5
		Pattern.DOUBLE_DELTA, Pattern.CRANKED:
			var outer := tan(deg_to_rad(settings.outer))
			back = settings.span * (minf(t, split) * slope + maxf(0, t - split) * outer)
			if pattern == Pattern.DOUBLE_DELTA:
				var end_back: float = settings.span * (split * slope + (1.0 - split) * outer)
				width += t * end_back - back
			back -= (root - width) * 0.5
	return Vector2(-back, tip if t == 1.0 else width)


func tilt_at(t: float) -> float:
	if not settings.has("profile"):
		return deg_to_rad(settings.dihedral)
	var degrees: float = settings.inner_angle if t < settings.bend * 0.01 else -settings.outer_angle
	return deg_to_rad(degrees if settings.profile == Profile.GULL else -degrees)


func _direction(tilt: float) -> Vector3:
	return Vector3(cos(tilt), 0, -sin(tilt) if settings.port else sin(tilt))


func span_point(t: float) -> Vector3:
	var bend: float = settings.get("bend", 100.0) * 0.01
	return settings.span * (_direction(tilt_at(0)) * minf(bend, t) + _direction(tilt_at(1)) * maxf(0, t - bend))


func _fractions() -> Array[float]:
	var cuts: Array[float] = [0.0, 1.0]
	if settings.has("kink"):
		cuts.append(settings.kink * 0.01)
	if settings.has("bend") and settings.bend != settings.get("kink", -1):
		cuts.append(settings.bend * 0.01)
	if pattern in [Pattern.ELLIPTICAL, Pattern.OGIVAL]:
		for i in range(1, 17):
			var t := sin(PI * 0.5 * i / 17.0) if pattern == Pattern.ELLIPTICAL else i / 17.0
			if absf(t - settings.get("bend", -100.0) * 0.01) > 0.006:
				cuts.append(t)
	cuts.sort()
	return cuts


func _rebuild() -> void:
	for item in hinges:
		item.mesh.free()
	for item in _extra_shapes:
		item.free()
	_extra_shapes.clear()
	hinges.clear()
	panels.clear()
	hulls.clear()
	points.clear()
	wind_faces.clear()
	axes.clear()
	flap = null
	control_area = 0.0
	area = 0.0
	var cuts := _fractions()
	var skin := _begin_surface(false)
	var thick: float = settings.thickness * 0.01
	for i in cuts.size() - 1:
		_build_panel(skin, cuts[i], cuts[i + 1], thick)
	$Model.mesh = skin.commit()
	span_axis = span_point(1.0).normalized()
	var moment := Vector3.ZERO
	for piece in panels:
		moment += piece.at * piece.area
	panel = {"at": moment / area, "normal": panels[0].normal, "area": area}
	dry_mass = area * DENSITY * (0.7 + 3.0 * thick)
	price = ceilf(dry_mass * 1.5)
	height = settings.chord
	radius = settings.span * 0.5
	if not hinges.is_empty():
		flap = hinges[0].mesh
		hinge = hinges[0].hinge
		axis = hinges[0].axis
		control_center = hinges[0].center
		set_deflection(deg_to_rad(settings.trim))


func _build_panel(skin: SurfaceTool, first: float, last: float, thick: float) -> void:
	var a := section(first)
	var b := section(last)
	var length: float = settings.span * (last - first)
	var incidence := deg_to_rad(settings.incidence)
	var lens := pattern in THIN
	var cut := Vector3.ZERO
	if settings.has("role"):
		# Keep a narrow seam at each change of hinge direction. One shared role and trim.
		var start := maxf(0.0001, (settings.start * 0.01 - first) / (last - first))
		var end := minf(0.9999, (settings.end * 0.01 - first) / (last - first))
		if end - start > 0.0001:
			cut = Vector3(start, end, settings.depth * 0.01)
	var tilt := tilt_at((first + last) * 0.5)
	var bent := settings.has("profile")
	var shape := IgnVessel.build_wing([
		{"forward": a.x, "chord": a.y, "thickness": thick, "incidence": incidence, "biconvex": lens},
		{"span": length, "forward": b.x, "chord": b.y, "thickness": thick, "incidence": incidence, "biconvex": lens},
	], 0.0 if bent else tilt, settings.port, cut)
	# For a bend keep cross sections vertical so the two skins meet without a gap.
	# Reflect local X and Z together to undo the port wall mount's half turn.
	var mount := Basis(Vector3.LEFT, Vector3.UP, Vector3.FORWARD) if settings.port else Basis.IDENTITY
	var direction := _direction(tilt)
	var frame := Basis(direction, Vector3.UP, Vector3.BACK) if bent else Basis.IDENTITY
	var local := Transform3D(frame * mount, span_point(first))
	var vertices := local * (shape.points as PackedVector3Array)
	var piece: Dictionary = shape.panels[0]
	piece.at = local * (piece.at as Vector3)
	piece.normal = (local.basis.inverse().transposed() * (piece.normal as Vector3)).normalized()
	panels.append(piece)
	area += piece.area
	points.append_array(vertices)
	hulls.append(vertices)
	var along := Vector3.UP.rotated(direction, -incidence if settings.port else incidence)
	var normal: Vector3 = piece.normal
	axes.append_array(PackedVector3Array([Vector3.RIGHT, direction, normal, along]))
	for side: float in [-1.0, 1.0]:
		var edge := direction * length + Vector3.UP * (b.x - a.x) + along * (0.5 * side * (b.y - a.y))
		axes.append(normal.cross(edge).normalized())
	var hull := ConvexPolygonShape3D.new()
	hull.points = vertices
	var collision: CollisionShape3D = $Collision
	if panels.size() > 1:
		collision = CollisionShape3D.new()
		add_child(collision)
		_extra_shapes.append(collision)
	collision.shape = hull
	var projection := Vector3.RIGHT if bent else direction
	var bounds := Vector2(projection.dot(span_point(first)), projection.dot(span_point(last)))
	var neutral := _outside(vertices, shape.indices, projection, bounds, first, last)
	for index: int in neutral:
		wind_faces.append(vertices[index])
	var fixed: Dictionary = shape.get("fixed", shape)
	var shell := local * (fixed.points as PackedVector3Array)
	var faces := _outside(shell, fixed.indices, projection, bounds, first, last) if shape.has("moving") else neutral
	_append_skin(skin, shell, faces, first, last, a, b, local)
	if shape.has("moving"):
		var moving := MeshInstance3D.new()
		moving.name = "ControlSurface%d" % hinges.size()
		add_child(moving)
		var surface := _begin_surface(true)
		_append_skin(surface, local * (shape.moving.points as PackedVector3Array), shape.moving.indices, first, last, a, b, local)
		moving.mesh = surface.commit()
		piece.control = {"mesh": moving, "area": shape.control_area, "hinge": local * (shape.hinge as Vector3),
			"axis": (local.basis * (shape.axis as Vector3)).normalized(), "center": local * (shape.control_center as Vector3)}
		hinges.append(piece.control)
		control_area += shape.control_area


## Internal end caps belong to collision pieces, not the visible or wind skin.
func _outside(vertices: PackedVector3Array, indices: PackedInt32Array, projection: Vector3, bounds: Vector2, first: float, last: float) -> PackedInt32Array:
	if first == 0.0 and last == 1.0:
		return indices
	var result := PackedInt32Array()
	for k in range(0, indices.size(), 3):
		var x := projection.dot(vertices[indices[k]])
		if (first > 0 and absf(x - bounds.x) < 0.000002) or (last < 1 and absf(x - bounds.y) < 0.000002):
			if absf(x - projection.dot(vertices[indices[k + 1]])) < 0.000002 and absf(x - projection.dot(vertices[indices[k + 2]])) < 0.000002:
				continue
		result.append(indices[k])
		result.append(indices[k + 1])
		result.append(indices[k + 2])
	return result


func set_deflection(angle: Variant) -> void:
	for i in hinges.size():
		var item := hinges[i]
		var turn := Basis(item.axis, angle[i] if angle is PackedFloat64Array else angle)
		item.mesh.transform = Transform3D(turn, item.hinge - turn * item.hinge)


func _begin_surface(moving: bool) -> SurfaceTool:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var paint := ShaderMaterial.new()
	paint.shader = PAINT
	paint.set_shader_parameter("control_surface", moving)
	surface.set_material(paint)
	return surface


func _append_skin(surface: SurfaceTool, vertices: PackedVector3Array, indices: PackedInt32Array,
		first: float, last: float, inner: Vector2, outer: Vector2, local: Transform3D) -> void:
	var inverse := local.affine_inverse()
	var length: float = (last - first) * settings.span
	var incidence := deg_to_rad(settings.incidence)
	var along := Vector3.UP.rotated(Vector3.RIGHT, incidence)
	for k in range(0, indices.size(), 3):
		var a := vertices[indices[k]]
		var b := vertices[indices[k + 1]]
		var c := vertices[indices[k + 2]]
		var normal := (c - a).cross(b - a).normalized()
		for p: Vector3 in [a, b, c]:
			var flat := inverse * p
			if not settings.has("profile"):
				flat = flat.rotated(Vector3.UP, deg_to_rad(settings.dihedral) * (-1 if settings.port else 1))
			var t := clampf(absf(flat.x) / length, 0.0, 1.0)
			var line := inner.lerp(outer, t)
			var depth := line.y * 0.5 - (flat - Vector3.UP * line.x).dot(along)
			surface.set_uv(Vector2(lerpf(first, last, t), depth))
			surface.set_normal(normal)
			surface.add_vertex(p)


func describe(place: Transform3D) -> Dictionary:
	var out := super.describe(place)
	out.center = place * (panel.at as Vector3)
	for piece in panels:
		var normal := place.basis * (piece.normal as Vector3)
		var fixed_center := place * (piece.at as Vector3)
		var fixed_area: float = piece.area
		if piece.has("control"):
			var control: Dictionary = piece.control
			var at := place * (control.center as Vector3)
			fixed_area -= control.area
			fixed_center = (fixed_center * piece.area - at * control.area) / fixed_area
			out.fins.append({"at": at, "normal": normal, "area": control.area,
				"steer": deg_to_rad(settings.travel), "trim": deg_to_rad(settings.trim), "role": settings.role,
				"hinge": place * control.hinge, "axis": place.basis * control.axis})
		out.fins.append({"at": fixed_center, "normal": normal, "area": fixed_area, "steer": 0.0})
	# A single rigid part with its inertia axis along the root-to-tip direction.
	out.turn = (place.basis * Basis(Quaternion(Vector3.UP, span_axis))).get_rotation_quaternion()
	out.height = settings.span
	out.radius = area / settings.span / sqrt(6.0)
	out.skin_area = 2.0 * area # Both faces of the developed wing, not its inertia cylinder.
	return out
