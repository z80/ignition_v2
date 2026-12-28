@tool
extends "res://parts/rocket_part.gd"
## Fixed airframe sections share their meshes and contact shapes across previews and vessels.

enum Form { COCKPIT, FUSELAGE, TAIL, PROPELLER }

const PAINT := preload("res://parts/models/airframe.gdshader")
const SIDES := 48
# Stations from aft to forward: distance along +Y, radius, extra height of the canopy.
const PROFILES := [
	[
		Vector3(0, 0.6, 0), Vector3(0.10, 0.6, 0.012), Vector3(0.22, 0.6, 0.070),
		Vector3(0.38, 0.6, 0.215), Vector3(0.52, 0.6, 0.345), Vector3(0.66, 0.6, 0.438),
		Vector3(0.81, 0.6, 0.488), Vector3(0.96, 0.6, 0.50), Vector3(1.12, 0.6, 0.48),
		Vector3(1.27, 0.6, 0.425), Vector3(1.42, 0.6, 0.332), Vector3(1.60, 0.6, 0.165),
		Vector3(1.74, 0.6, 0.052), Vector3(1.86, 0.6, 0.008), Vector3(2, 0.6, 0),
	],
	[Vector3(0, 0.6, 0), Vector3(4.8, 0.6, 0)],
	[
		Vector3(0, 0, 0), Vector3(0.055, 0.082, 0), Vector3(0.18, 0.20, 0),
		Vector3(0.38, 0.35, 0), Vector3(0.60, 0.47, 0), Vector3(0.82, 0.55, 0),
		Vector3(1.02, 0.59, 0), Vector3(1.2, 0.6, 0),
	],
	[
		Vector3(0, 0.6, 0), Vector3(0.12, 0.6, 0), Vector3(0.26, 0.58, 0),
		Vector3(0.37, 0.545, 0), Vector3(0.44, 0.50, 0), Vector3(0.475, 0.46, 0),
		# Turn back inside the intake lip, then out over the shaft and spinner.
		Vector3(0.485, 0.43, 0), Vector3(0.475, 0.405, 0), Vector3(0.445, 0.39, 0),
		Vector3(0.40, 0.38, 0), Vector3(0.40, 0.235, 0), Vector3(0.425, 0.205, 0),
		Vector3(0.49, 0.185, 0), Vector3(0.515, 0.213, 0), Vector3(0.54, 0.228, 0),
		Vector3(0.64, 0.224, 0), Vector3(0.71, 0.204, 0), Vector3(0.79, 0.159, 0),
		Vector3(0.85, 0.108, 0), Vector3(0.886, 0.061, 0), Vector3(0.90, 0, 0),
	],
]

@export var form := Form.COCKPIT

static var _skins: Dictionary[int, ArrayMesh] = {}
static var _hulls: Dictionary[int, ConvexPolygonShape3D] = {}
static var _blades: ArrayMesh


func _notification(what: int) -> void:
	if what != NOTIFICATION_SCENE_INSTANTIATED:
		return
	# The catalogue and wind tunnel read the scene before it enters the tree.
	if not _skins.has(form):
		_build_skin()
	$Model.mesh = _skins[form]
	if form != Form.FUSELAGE: # The straight section uses an exact cylinder.
		$Collision.shape = _hulls[form]
	if form == Form.PROPELLER:
		if _blades == null:
			_blades = _build_blades()
		$Engine/Blades.mesh = _blades


func _build_skin() -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var contacts := PackedVector3Array()
	var previous := PackedVector3Array()
	for station: Vector3 in PROFILES[form]:
		var ring := PackedVector3Array()
		for i in SIDES:
			var angle := TAU * i / SIDES - PI
			var p := Vector3(sin(angle) * station.y, station.x, cos(angle) * station.y)
			# Loft just the upper third. The canopy meets the circular skin at its sill.
			if absf(angle) < PI / 3.0:
				p.x += station.z * 0.145 * sin(3.0 * angle)
				p.z += station.z * cos(1.5 * angle)
			ring.append(p)
			if i % 3 == 0 and (station.y > 0.0 or i == 0):
				contacts.append(p)
		if previous.is_empty():
			_cap(surface, ring, Vector3.UP * station.x, true)
		else:
			_join(surface, previous, ring)
		previous = ring
	_cap(surface, previous, Vector3.UP * height, false)
	_skins[form] = _finish(surface, form)
	if form != Form.FUSELAGE:
		var hull := ConvexPolygonShape3D.new()
		hull.points = contacts
		_hulls[form] = hull


static func _build_blades() -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Radius, half chord, half thickness, pitch and sweep in degrees. The shanks
	# start inside the spinner and the washout flattens each blade towards the tip.
	var sections := [
		[0.16, 0.048, 0.040, 45, 0], [0.255, 0.051, 0.034, 41, 0],
		[0.34, 0.072, 0.025, 36, 1], [0.49, 0.093, 0.020, 29, 2],
		[0.66, 0.098, 0.016, 23, 2], [0.84, 0.089, 0.013, 18, 0],
		[0.98, 0.073, 0.011, 14, -2], [1.045, 0.056, 0.009, 12, -3.5],
		[1.07, 0.033, 0.006, 11, -4], [1.08, 0.0, 0.0, 11, -4.2],
	]
	for blade in 3:
		var previous := PackedVector3Array()
		for section: Array in sections:
			var azimuth := TAU * blade / 3.0 + deg_to_rad(section[4])
			var pitch := deg_to_rad(section[3])
			var ring := PackedVector3Array()
			for i in 12:
				var angle := TAU * i / 12.0
				var p := Vector3(section[1] * sin(angle), -section[2] * cos(angle), section[0])
				ring.append(p.rotated(Vector3.BACK, pitch).rotated(Vector3.UP, azimuth))
			if previous.is_empty():
				_cap(surface, ring, Vector3.BACK.rotated(Vector3.UP, azimuth) * section[0], true)
			else:
				_join(surface, previous, ring)
			previous = ring
	return _finish(surface, Form.PROPELLER, true)


# Clockwise from outside. A zero-radius station ends in a fan, not a row of slivers.
static func _join(surface: SurfaceTool, a: PackedVector3Array, b: PackedVector3Array) -> void:
	for i in a.size():
		var j := (i + 1) % a.size()
		if a[i] != a[j]:
			_vertex(surface, a[i])
			_vertex(surface, b[i])
			_vertex(surface, a[j])
		if b[i] != b[j]:
			_vertex(surface, a[j])
			_vertex(surface, b[i])
			_vertex(surface, b[j])


static func _cap(surface: SurfaceTool, ring: PackedVector3Array, center: Vector3, aft: bool) -> void:
	if ring[0] == ring[1]:
		return
	surface.set_smooth_group(1)
	for i in ring.size():
		_vertex(surface, center)
		_vertex(surface, ring[i - 1] if aft else ring[i])
		_vertex(surface, ring[i] if aft else ring[i - 1])
	surface.set_smooth_group(0)


static func _vertex(surface: SurfaceTool, p: Vector3) -> void:
	# Original side elevation keeps the paint on the correct side of a reflected mesh.
	surface.set_uv(Vector2(p.y, p.z))
	surface.add_vertex(p)


static func _finish(surface: SurfaceTool, kind: int, rotor := false) -> ArrayMesh:
	var paint := ShaderMaterial.new()
	paint.shader = PAINT
	paint.set_shader_parameter("form", kind)
	paint.set_shader_parameter("rotor", rotor)
	surface.set_material(paint)
	surface.generate_normals()
	surface.index()
	return surface.commit()
