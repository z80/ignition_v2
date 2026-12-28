@tool
class_name WingPart
extends RocketPart
## Wall-mounted half-wing. The attachment is at mid-chord, not at the trailing edge.
## One set of dimensions feeds the picture, contact hull, balance and fixed lifting panel.

enum Pattern { RECTANGULAR, TAPERED, DELTA }

const PAINT := preload("res://parts/wing_paint.gdshader")
const DENSITY := 18.0 ## kg per square metre of a 10% wing, initial game balance.

@export var pattern := Pattern.RECTANGULAR
var settings := {}
var area := 0.0
var panel: Dictionary
var points: PackedVector3Array
var span_axis: Vector3
var axes: PackedVector3Array


## Key, label, units, minimum, maximum, step and starting value. Only the controls
## belonging to this pattern are accepted from a saved design.
static func controls(kind: int) -> Array:
	var out := [
		["span", "Half-span", "m", 0.5, 8.0, 0.05, [3.0, 4.0, 2.6][kind]],
		["chord", "Chord" if kind == Pattern.RECTANGULAR else "Root chord", "m", 0.4, 5.0, 0.05, [1.4, 1.7, 3.2][kind]],
	]
	if kind == Pattern.TAPERED:
		out.append(["tip", "Tip chord", "m", 0.15, 5.0, 0.05, 0.8])
		out.append(["sweep", "Sweep", "°", -20.0, 45.0, 1.0, 12.0])
	elif kind == Pattern.DELTA:
		out.append(["clip", "Tip / root", "%", 0.0, 50.0, 1.0, 0.0])
		out.append(["sweep", "Rear sweep", "°", -15.0, 30.0, 1.0, 0.0])
	out.append_array([
		["thickness", "Thickness", "%", 5.0, 20.0, 1.0, 10.0],
		["dihedral", "Dihedral", "°", -20.0, 30.0, 1.0, 0.0],
		["incidence", "Incidence", "°", -10.0, 15.0, 0.5, 0.0],
	])
	return out


func _notification(what: int) -> void:
	if what == NOTIFICATION_SCENE_INSTANTIATED:
		configure({}) # Catalogue and previews also work before entering the tree.


func configure(values: Dictionary) -> void:
	var next := {}
	for field: Array in controls(pattern):
		var value: Variant = values.get(field[0], field[6])
		if not (value is float or value is int) or not is_finite(float(value)):
			value = field[6]
		next[field[0]] = clampf(snappedf(value, field[5]), field[3], field[4])
	if pattern == Pattern.TAPERED:
		next.tip = minf(next.tip, next.chord)
	next.port = values.get("port") is bool and values.port
	if settings == next:
		return
	settings = next
	var span: float = settings.span
	var chord: float = settings.chord
	var tip: float = settings.get("tip", chord)
	var back := span * tan(deg_to_rad(settings.get("sweep", 0.0)))
	if pattern == Pattern.DELTA:
		tip = chord * settings.clip * 0.01
		back += (chord - tip) * 0.5 # Zero rear sweep gives a straight trailing edge.
	var tilt := deg_to_rad(settings.dihedral)
	var incidence := deg_to_rad(settings.incidence)
	var thick: float = settings.thickness * 0.01
	var shape := IgnVessel.build_wing([
		{"chord": chord, "thickness": thick, "incidence": incidence},
		{"span": span, "forward": -back, "chord": tip, "thickness": thick, "incidence": incidence},
	], tilt, settings.port)
	# The usual radial wall mount points +X outwards on both sides. Undo its
	# half-turn on the port side, keeping the core's mirrored winding and normal.
	var mount := Basis(Vector3.LEFT, Vector3.UP, Vector3.FORWARD) if settings.port else Basis.IDENTITY
	points = Transform3D(mount, Vector3.ZERO) * (shape.points as PackedVector3Array)
	panel = shape.panels[0]
	panel.at = mount * (panel.at as Vector3)
	panel.normal = mount * (panel.normal as Vector3)
	span_axis = Vector3(cos(tilt), 0.0, -sin(tilt) if settings.port else sin(tilt))
	var normal: Vector3 = panel.normal
	var along := Vector3.UP.rotated(span_axis, -incidence if settings.port else incidence)
	axes = PackedVector3Array([Vector3.RIGHT, span_axis, normal, along])
	for side: float in [-1.0, 1.0]:
		var edge := span_axis * span - Vector3.UP * back + along * (0.5 * side * (tip - chord))
		axes.append(normal.cross(edge).normalized())
	area = shape.area
	dry_mass = area * DENSITY * (0.7 + 3.0 * thick)
	price = ceilf(dry_mass * 1.5)
	height = chord
	radius = span * 0.5
	$Model.mesh = _surface(shape.indices, chord, tip, back, along)
	var hull := ConvexPolygonShape3D.new()
	hull.points = points
	$Collision.shape = hull


func _surface(indices: PackedInt32Array, chord: float, tip: float, back: float, along: Vector3) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var paint := ShaderMaterial.new()
	paint.shader = PAINT
	surface.set_material(paint)
	for k in range(0, indices.size(), 3):
		var a := points[indices[k]]
		var b := points[indices[k + 1]]
		var c := points[indices[k + 2]]
		var normal := (c - a).cross(b - a).normalized()
		for p: Vector3 in [a, b, c]:
			var fraction := clampf(p.dot(span_axis) / settings.span, 0.0, 1.0)
			var width := lerpf(chord, tip, fraction)
			var from_center := (p + Vector3.UP * back * fraction).dot(along)
			# Actual distance to the leading edge also works at a pointed tip.
			surface.set_uv(Vector2(fraction, width * 0.5 - from_center))
			surface.set_normal(normal)
			surface.add_vertex(p)
	return surface.commit()


func describe(place: Transform3D) -> Dictionary:
	var out := super.describe(place)
	out.center = place * (panel.at as Vector3)
	out.fins.append({"at": out.center, "normal": place.basis * (panel.normal as Vector3), "area": area, "steer": 0.0})
	# The core approximates each part by a cylinder. Align its long axis with the span.
	out.turn = (place.basis * Basis(Quaternion(Vector3.UP, span_axis))).get_rotation_quaternion()
	out.height = settings.span
	out.radius = area / settings.span / sqrt(6.0)
	return out
