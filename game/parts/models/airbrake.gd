@tool
extends "res://parts/rocket_part.gd"
## Shared AB family. +Y faces the nose. Model a single bay facing +Z and
## clock it about the stack axis. Only transforms vary between instances.

const PAINT := preload("res://parts/models/airbrake.gdshader")
const SIDES := 48
const RADIUS := 0.6
const LENGTH := 1.2
const AFT := 0.13
const FRONT := 1.05
const FLOOR_Z := 0.34
const PANEL_REAR := 0.146
const PANEL_FRONT := 1.009
const EDGE_INSET := 0.10 # Fraction of the outermost facet reserved for the seal.
const HINGE := Vector3(0, 1.014, 0.565)
const BASE := Vector3(0, 0.206, 0.394)
const EYE := Vector3(0, 0.705, 0.519)
const TRAVEL := deg_to_rad(65.0)
const BARREL := 0.444
const ROD := 0.448

enum Finish { SKIN, PANEL, LINER, WELL, STEEL, ORANGE, SEAL, CHROME, CAP }
@export_enum("Single:1", "Twin:2", "Quad:4") var panel_count := 1
static var _shells: Dictionary[int, ArrayMesh] = {}
static var _closed := PackedVector3Array()
static var _panel: ArrayMesh
static var _barrel: ArrayMesh
static var _rod: ArrayMesh
static var _material: ShaderMaterial
var bays: Array[Node3D] = []


func _notification(what: int) -> void:
	if what != NOTIFICATION_SCENE_INSTANTIATED:
		return
	if not _material:
		_material = ShaderMaterial.new()
		_material.shader = PAINT
		_closed = _shell(0).get_faces()
		_panel = _flap()
		_barrel = _cylinder_body()
		_rod = _piston()
	if not _shells.has(panel_count):
		_shells[panel_count] = _shell(panel_count)
	$Model.mesh = _shells[panel_count]
	for i in panel_count:
		var bay := Node3D.new()
		bay.name = "Bay%d" % (i + 1)
		bay.basis = _clock(panel_count, i)
		add_child(bay)
		bays.append(bay)
		var pieces := {"Panel": _panel, "Barrel": _barrel, "Rod": _rod}
		for key: String in pieces:
			var piece := MeshInstance3D.new()
			piece.name = key
			piece.mesh = pieces[key]
			bay.add_child(piece)
	pose_panels(0.0)


static func _clock(count: int, index: int) -> Basis:
	return Basis(Vector3.UP, TAU * index / count + (PI / 2 if count == 2 else 0.0))


## Absolute pose, not an animation clock. Both pins stay attached. The piston
## slides inside the barrel; neither the rod nor its fittings change scale.
func pose_panels(extension: float) -> void:
	var swing := Basis(Vector3.RIGHT, -TRAVEL * clampf(extension, 0.0, 1.0))
	var flap := Transform3D(swing, HINGE - swing * HINGE)
	var eye := flap * EYE
	var axis := (eye - BASE).normalized()
	var piston := Basis(Vector3.RIGHT, axis, Vector3.RIGHT.cross(axis))
	for bay in bays:
		bay.get_node("Panel").transform = _handed(flap)
		bay.get_node("Barrel").transform = _handed(Transform3D(piston, BASE))
		bay.get_node("Rod").transform = _handed(Transform3D(piston, eye))


func _handed(pose: Transform3D) -> Transform3D:
	return Transform3D(FLIP * pose.basis * FLIP, FLIP * pose.origin) if reflected else pose


## Only the closed cylinder belongs in the wind table, even on a gear rebuild.
func wind_faces_of(model: MeshInstance3D, _open_joint := false) -> PackedVector3Array:
	return _closed if model == $Model else PackedVector3Array()


# Flat mechanical details and smooth rolled sheet in a single draw per piece.
class BrakeMesh:
	var surface := SurfaceTool.new()
	var frame := Basis.IDENTITY

	func _init() -> void:
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)

	func vertex(p: Vector3, normal: Vector3, finish: int) -> void:
		surface.set_normal(frame * normal)
		surface.set_uv2(Vector2(finish, 0))
		surface.add_vertex(frame * p)

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, finish: int, curved := false) -> void:
		var normal := (c - a).cross(b - a).normalized()
		for p: Vector3 in [a, b, c, a, c, d]:
			var n := Vector3(p.x, 0, p.z).normalized() if curved else normal
			vertex(p, n, finish)

	func box(center: Vector3, size: Vector3, finish: int) -> void:
		for i in 3:
			var u := Vector3.ZERO
			var v := Vector3.ZERO
			var w := Vector3.ZERO
			u[i] = size[i] * 0.5
			v[(i + 1) % 3] = size[(i + 1) % 3] * 0.5
			w[(i + 2) % 3] = size[(i + 2) % 3] * 0.5
			var p := center + u
			quad(p - v - w, p - v + w, p + v + w, p + v - w, finish)
			p = center - u
			quad(p - v - w, p + v - w, p + v + w, p - v + w, finish)

	func tube(center: Vector3, length: float, r: float, finish: int, cross_pin := false) -> void:
		var basis := Basis(Vector3.BACK, -PI / 2) if cross_pin else Basis.IDENTITY
		var half := basis.y * length * 0.5
		for i in 16:
			var a := basis * Vector3.BACK.rotated(Vector3.UP, TAU * i / 16) * r
			var b := basis * Vector3.BACK.rotated(Vector3.UP, TAU * (i + 1) / 16) * r
			quad(center + a - half, center + a + half, center + b + half, center + b - half, finish)
			for side: float in [-1.0, 1.0]:
				var p := center + half * side
				var normal := basis.y * side
				vertex(p, normal, finish)
				vertex(p + (b if side > 0 else a), normal, finish)
				vertex(p + (a if side > 0 else b), normal, finish)

	func finish_mesh(paint: Material) -> ArrayMesh:
		surface.set_material(paint)
		surface.index()
		return surface.commit()


static func _arc(i: int) -> Vector3:
	return Vector3.BACK.rotated(Vector3.UP, TAU * i / SIDES) * RADIUS


static func _shell(count: int) -> ArrayMesh:
	var skin := BrakeMesh.new()
	var step := Vector3.UP * LENGTH
	for i in SIDES:
		var a := _arc(i)
		var b := _arc(i + 1)
		var slot := false
		for j in count:
			if _clock(count, j).z.dot((a + b).normalized()) > cos(PI / 6):
				slot = true
		if slot:
			var rear := Vector3.UP * AFT
			var front := Vector3.UP * FRONT
			skin.quad(a, a + rear, b + rear, b, Finish.SKIN, true)
			skin.quad(a + front, a + step, b + step, b + front, Finish.SKIN, true)
		else:
			skin.quad(a, a + step, b + step, b, Finish.SKIN, true)
		for p: Vector3 in [Vector3.ZERO, a, b]:
			skin.vertex(p, Vector3.DOWN, Finish.CAP)
		for p: Vector3 in [step, step + b, step + a]:
			skin.vertex(p, Vector3.UP, Finish.CAP)
	for j in count:
		skin.frame = _clock(count, j)
		_bay(skin)
	return skin.finish_mesh(_material)


static func _bay(skin: BrakeMesh) -> void:
	var depth := Vector3.UP * (FRONT - AFT)
	var left := _arc(-4) + Vector3.UP * AFT
	var right := _arc(4) + Vector3.UP * AFT
	var low := Vector3(left.x, AFT, FLOOR_Z)
	var high := Vector3(right.x, AFT, FLOOR_Z)
	skin.quad(low, low + depth, high + depth, high, Finish.WELL)
	skin.quad(low, left, left + depth, low + depth, Finish.LINER)
	skin.quad(high, high + depth, right + depth, right, Finish.LINER)
	for i in range(-4, 4):
		var a := _arc(i) + Vector3.UP * AFT
		var b := _arc(i + 1) + Vector3.UP * AFT
		var c := Vector3(a.x, AFT, FLOOR_Z)
		var d := Vector3(b.x, AFT, FLOOR_Z)
		skin.quad(c, d, b, a, Finish.SEAL)
		skin.quad(c + depth, a + depth, b + depth, d + depth, Finish.SEAL)
	for side: float in [-1, 1]:
		var hinge := HINGE + Vector3.RIGHT * side * 0.105
		skin.tube(hinge, 0.090, 0.014, Finish.STEEL, true)
		skin.tube(hinge, 0.047, 0.018, Finish.ORANGE, true)
		skin.box(hinge + Vector3(0, 0.020, -0.021), Vector3(0.086, 0.034, 0.036), Finish.LINER)
		skin.box(Vector3(0.063 * side, BASE.y, 0.373), Vector3(0.024, 0.076, 0.074), Finish.STEEL)
		skin.box(Vector3(0.242 * side, 0.59, 0.351), Vector3(0.023, 0.86, 0.022), Finish.STEEL)
		for y: float in [0.32, 0.59, 0.86]:
			skin.box(Vector3(0.16 * side, y, 0.352), Vector3(0.13, 0.022, 0.023), Finish.LINER)


# Frontal projection uses the chord across the curved sheet. The centre
# of pressure is the centroid of this strip, weighted by projected width.
static func _panel_edge(i: int) -> Vector3:
	return _arc(i).lerp(_arc(3 * signi(i)), EDGE_INSET) if absi(i) == 4 else _arc(i)


static func panel_area() -> float:
	return 2.0 * _panel_edge(4).x * (PANEL_FRONT - PANEL_REAR)


static func panel_center() -> Vector3:
	var moment := 0.0
	for i in 4:
		var a := _panel_edge(i)
		var b := _panel_edge(i + 1)
		moment += (b.x - a.x) * (a.z + b.z) * 0.5
	return Vector3(0, (PANEL_FRONT + PANEL_REAR) * 0.5, moment / _panel_edge(4).x)


static func _flap() -> ArrayMesh:
	var skin := BrakeMesh.new()
	var reach := Vector3.UP * (PANEL_FRONT - PANEL_REAR)
	var wall := Vector3.FORWARD * 0.022
	for i in range(-4, 4):
		var a := _panel_edge(i) + Vector3.UP * PANEL_REAR
		var b := _panel_edge(i + 1) + Vector3.UP * PANEL_REAR
		if i == -4:
			skin.quad(a, a + wall, a + wall + reach, a + reach, Finish.SEAL)
		if i == 3:
			skin.quad(b, b + reach, b + wall + reach, b + wall, Finish.SEAL)
		skin.quad(a, a + reach, b + reach, b, Finish.PANEL, true)
		skin.quad(a + wall, b + wall, b + wall + reach, a + wall + reach, Finish.LINER)
		skin.quad(a, b, b + wall, a + wall, Finish.ORANGE)
		skin.quad(a + reach, a + wall + reach, b + wall + reach, b + reach, Finish.SEAL)
	for side: float in [-1, 1]:
		skin.box(Vector3(0.208 * side, 0.572, 0.524), Vector3(0.025, 0.79, 0.045), Finish.STEEL)
		skin.box(Vector3(0.058 * side, EYE.y, 0.545), Vector3(0.022, 0.064, 0.081), Finish.STEEL)
	for y: float in [0.22, 0.435, 0.89]:
		skin.box(Vector3(0, y, 0.536), Vector3(0.412, 0.024, 0.040), Finish.STEEL)
	return skin.finish_mesh(_material)


static func _cylinder_body() -> ArrayMesh:
	var skin := BrakeMesh.new()
	skin.tube(Vector3.ZERO, 0.16, 0.028, Finish.CHROME, true)
	skin.tube(Vector3.UP * BARREL * 0.5, BARREL, 0.039, Finish.STEEL)
	for y: float in [0.032, BARREL - 0.032]:
		skin.tube(Vector3.UP * y, 0.042, 0.047, Finish.SEAL)
		skin.tube(Vector3.UP * y, 0.02, 0.048, Finish.ORANGE)
	return skin.finish_mesh(_material)


static func _piston() -> ArrayMesh:
	var skin := BrakeMesh.new()
	skin.tube(Vector3.ZERO, 0.15, 0.027, Finish.STEEL, true)
	skin.tube(Vector3.DOWN * ROD * 0.5, ROD, 0.021, Finish.CHROME)
	return skin.finish_mesh(_material)
