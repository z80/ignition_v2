extends RefCounted
## Shared exterior assemblies. Metres, Y up, +Z towards the service lane.
## One cached prototype per recipe, not one mesh or node per piece of trim.

const HALF_LOT := 16.0
const CLEARANCE := 1.5
const DETAIL_RANGE := 520.0
# Selection belongs to the baked compound planner. These are asset keys only.
const TYPES := [&"workshop", &"high_bay", &"dispatch", &"process", &"gantry", &"exchange", &"array", &"glass", &"polar",
	&"nuclear", &"wind_heat", &"solar_heat"]
const STEEL := Color("465967")
const SEAM := Color("273742")
const LIGHT := Color("c0c8c5")
const WALL := Color("979d99")
const STONE := Color("858781")
const TILE := Color("a55439")
const TEAL := Color("217579")
const GLASS := Color("315669")
const GOLD := Color("efa633")
const BLUE := Color("376180")
const SILVER := Color("b5c1c3")

static var _library := {}
static var _primitives := {}
static var _paint: StandardMaterial3D

# Local module contracts survive batching. The assembly's access is a clear
# approach on the ground; part sockets can instead be wall/roof connections.
var parts: Array[Dictionary] = []
var obstacles: Array[Rect2] = []
var access := Vector3(0, 0, 13.8)
var datum := Vector3.ZERO
var bounds := AABB()
var clearance := Rect2()
var shell: ArrayMesh
var detail: ArrayMesh
var lamps: ArrayMesh
var _glazing: SurfaceTool
var _lights: SurfaceTool
var solid: ConcavePolygonShape3D
var _main := SurfaceTool.new()
var _trim := SurfaceTool.new()


static func prototype(kind: StringName):
	if not _library.has(kind):
		var kit = new()
		kit._build(kind)
		_library[kind] = kit
	return _library[kind]


func _build(kind: StringName) -> void:
	_main.begin(Mesh.PRIMITIVE_TRIANGLES)
	_trim.begin(Mesh.PRIMITIVE_TRIANGLES)
	match kind:
		&"glass", &"polar":
			_lights = SurfaceTool.new()
			_lights.begin(Mesh.PRIMITIVE_TRIANGLES)
			if kind == &"glass":
				_glasshouse()
			else:
				_polar_hall()
		&"nuclear", &"wind_heat", &"solar_heat": _station(kind)
		&"array": _array_rows()
		&"gantry": _lifting_yard()
		&"process": _tank_battery()
		&"exchange", &"workshop", &"high_bay", &"dispatch": _hall(kind)
		_: assert(false, "Unknown district recipe")
	for part in parts:
		var box: AABB = part.bounds
		part.footprint = Rect2(box.position.x, box.position.z, box.size.x, box.size.z)
		part.clearance = part.footprint.grow(CLEARANCE)
		bounds = bounds.merge(box)
	clearance = Rect2(bounds.position.x, bounds.position.z, bounds.size.x, bounds.size.z).grow(CLEARANCE)
	if not _paint:
		_paint = StandardMaterial3D.new()
		_paint.vertex_color_use_as_albedo = true
		_paint.vertex_color_is_srgb = true
		_paint.roughness = 0.72
	_main.set_material(_paint)
	_trim.set_material(_paint)
	shell = _main.commit()
	if _glazing:
		var glass := StandardMaterial3D.new()
		glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		glass.albedo_color = Color(0.43, 0.79, 0.82, 0.29)
		glass.roughness = 0.19
		glass.metallic_specular = 0.62
		_glazing.set_material(glass)
		_glazing.commit(shell)
		_glazing = null
	if _lights:
		lamps = _lights.commit()
		_lights = null
	detail = _trim.commit()
	solid = ConcavePolygonShape3D.new()
	solid.set_faces(shell.get_faces())
	_main = null
	_trim = null


func _part(kind: StringName, socket: Vector3) -> void:
	parts.append({"kind": kind, "socket": socket, "triangles": 0})


# Keep details out of the physics mesh. Visible structural pieces and their
# collision triangles always share one transform, including pitched roofs.
func _piece(at: Vector3, size: Vector3, paint: Color, shape := &"box", rotation := Basis.IDENTITY, trim := false) -> void:
	if not _primitives.has(shape):
		var primitive: PrimitiveMesh
		match shape:
			&"drum":
				var drum := CylinderMesh.new()
				drum.radial_segments = 16
				drum.rings = 0
				drum.height = 1.0
				drum.bottom_radius = 0.5
				drum.top_radius = 0.5
				primitive = drum
			&"gable":
				var prism := PrismMesh.new()
				prism.size = Vector3.ONE
				primitive = prism
			_: primitive = BoxMesh.new()
		_primitives[shape] = primitive.get_mesh_arrays()
	var arrays: Array = _primitives[shape]
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var surface := _trim if trim else _main
	var part: Dictionary = parts.back()
	var box: AABB = part.get("bounds", AABB(at, Vector3.ZERO))
	for j in indices:
		var point := at + rotation * (vertices[j] * size)
		box = box.expand(point)
		surface.set_normal(rotation * (normals[j] / size).normalized())
		surface.set_color(paint)
		surface.add_vertex(point)
	part.bounds = box
	if not trim:
		part.triangles += indices.size() / 3


func _line(at: Vector3, size: Vector3, paint: Color, rotation := Basis.IDENTITY) -> void:
	_piece(at, size, paint, &"box", rotation, true)


func _block(x: float, z: float, width: float, depth: float, height: float, color: Color) -> void:
	# Deep skirts until district grading. Keep entrances at the front datum.
	_piece(Vector3(x, (height - 6) / 2, z), Vector3(width, height + 6, depth), color)
	obstacles.append(Rect2(x - width / 2, z - depth / 2, width, depth))


func _roof(x: float, z: float, width: float, depth: float, y: float, rise: float, color: Color) -> void:
	_part(&"roof", Vector3(x, y, z))
	_piece(Vector3(x, y + rise / 2, z), Vector3(width, rise, depth), color, &"gable" if rise > 0.5 else &"box")
	_piece(Vector3(x, y, z), Vector3(width + 0.24, 0.24, depth + 0.24), STEEL)
	if rise > 0.5:
		_line(Vector3(x, y + rise, z), Vector3(0.22, 0.13, depth + 0.16), LIGHT)


func _door(x: float, z: float, wide: bool, band: Color) -> void:
	var w := 4.4 if wide else 1.55
	var h := 4.1 if wide else 2.45
	# Loading doors can be above a dock. Only a personnel door replaces
	# the ground reference; for a single roll-up use its own sill.
	if not wide or datum == Vector3.ZERO:
		datum = Vector3(x, 0, z + (0.45 if wide else 1.06))
	_part(&"door", Vector3(x, 0, z + 0.45))
	_piece(Vector3(x, h / 2, z + 0.065), Vector3(w + 0.36, h + 0.2, 0.16), SEAM)
	_line(Vector3(x, h / 2, z + 0.16), Vector3(w, h, 0.06), SILVER if wide else band)
	_line(Vector3(x, h + 0.23, z + 0.28), Vector3(w + 0.65, 0.16, 0.65), band)
	if wide:
		for col in 3:
			_line(Vector3(x + (col - 1) * 1.25, 2.75, z + 0.22), Vector3(1.0, 0.36, 0.05), GLASS)
		for k in 7:
			_line(Vector3(x, 0.5 + k * 0.5, z + 0.2), Vector3(w, 0.04, 0.04), STEEL)
	else:
		_line(Vector3(x, 1.65, z + 0.21), Vector3(1.05, 0.68, 0.04), GLASS)
		_line(Vector3(x + 0.48, 1.03, z + 0.25), Vector3(0.35, 0.075, 0.08), SEAM)
		_piece(Vector3(x, -1.49, z + 0.53), Vector3(w + 0.52, 3.01, 1.06), STONE)


func _vent(x: float, y: float, z: float) -> void:
	_part(&"vent", Vector3(x, y, z))
	_piece(Vector3(x, y + 0.62, z), Vector3(2.4, 1.35, 3.2), SILVER)
	_piece(Vector3(x, y + 1.48, z), Vector3(1.9, 0.45, 1.9), STEEL, &"drum")
	for j in 4:
		_line(Vector3(x, y + 0.25 + j * 0.23, z + 1.62), Vector3(1.9, 0.09, 0.08), SEAM)


func _dock(x: float, z: float, width: float) -> void:
	_part(&"dock", Vector3(x, 0, z + 3.8))
	_block(x, z + 1.6, width, 3.2, 0.85, STONE)
	_piece(Vector3(x, 4.95, z + 1.85), Vector3(width, 0.28, 3.8), STEEL)
	for side: int in [-1, 1]:
		var post := x + side * (width / 2 - 0.24)
		_piece(Vector3(post, 2.85, z + 2.85), Vector3(0.24, 4.25, 0.24), GOLD)
	for k in int(width):
		_line(Vector3(x - width / 2 + k + 0.5, 0.71, z + 3.23), Vector3(1, 0.24, 0.09), GOLD if k % 2 else SEAM)


func _hall(kind: StringName) -> void:
	var high := kind == &"high_bay"
	var low := kind == &"exchange"
	var dispatch := kind == &"dispatch"
	var h := 12.0 if high else (6.2 if low else 8.0)
	var accent := TEAL if low else (GOLD if high else TILE)
	var width := 24.0 if dispatch else 19.0
	var half := width / 2
	_part(&"hall", Vector3(0, 0, 7))
	_block(0, -2.5, width, 19, h, LIGHT if low else WALL)
	for side: int in [-1, 1]:
		var sign_x := side * (half + 0.06)
		_line(Vector3(sign_x, h - 1.53, -2.5), Vector3(0.14, 1.74, 18.9), GLASS)
		_line(Vector3(sign_x, h - 2.48, -2.5), Vector3(0.19, 0.16, 19.0), accent)
		for j in 9:
			_line(Vector3(sign_x, h / 2, -11.82 + j * 2.33), Vector3(0.24, h, 0.13), STEEL)
	for j in 5:
		var x := (j - 2.0) * width / 4.1
		if absf(x - (half - 1.8)) > 1.0 and absf(x + 3.0) > 2.6 and (not dispatch or absf(x - 3.0) > 2.6):
			_line(Vector3(x, h / 2, 7.09), Vector3(0.17, h, 0.23), STEEL)
	for j in 6:
		_line(Vector3((j - 2.5) * width / 6, h - 1.27, 7.06), Vector3(width / 6 - 0.25, 1.18, 0.14), GLASS)
	_piece(Vector3(0, h - 0.27, 7.15), Vector3(width, 0.36, 0.36), accent)
	if high:
		_roof(0, -2.5, width, 19.3, h, 2.65, STEEL)
		_piece(Vector3(0, h + 2.65, -2.5), Vector3(3.5, 1.4, 15), GLASS)
		_piece(Vector3(0, h + 3.4, -2.5), Vector3(3.9, 0.22, 15.4), SILVER)
	else:
		_roof(0, -2.5, width, 19.3, h, 0.38, BLUE if low else STEEL)
		for x in [-5.0, 5.0]:
			_vent(x, h + 0.38, -6)
			if low:
				_vent(x, h + 0.38, 1)
		for x in [-2.6, 2.6]:
			_piece(Vector3(x, h + 0.55, -2.5), Vector3(1.3, 0.43, 13), SILVER)
	_door(-3.0, 7, true, accent)
	_door(half - 1.8, 7, false, accent)
	if dispatch:
		_door(3.0, 7, true, accent)
		_dock(0, 7, 13)
	elif not low:
		_dock(-3, 7, 7)
	if high or low:
		_pipe(half + 1.4, -10, 4, 4.2)


# The cultivation platform is common to both climates. Use full-height
# transparent planes only on the outside, never between adjacent bays.
const LANES := [-8.0, 0.0, 8.0]
const EAVES := 4.4
const RIDGE := 6.6
const END := 11.0
const HALF_BAY := 4.0
const HALF_HOUSE := 12.0
const CROPS := [Color("579234"), Color("80ae37"), Color("407a42"), Color("789630")]


func _pane(a: Vector3, b: Vector3, c: Vector3, normal: Vector3) -> void:
	# Clockwise when looking in from outside. Glass belongs to the solid
	# envelope too; a ray cannot pass through a pane to the crops.
	var vertices := [a, b, c] if (b - a).cross(c - a).dot(normal) < 0 else [a, c, b]
	for p: Vector3 in vertices:
		_glazing.set_normal(normal)
		_glazing.add_vertex(p)


func _panel(a: Vector3, b: Vector3, c: Vector3, d: Vector3, normal: Vector3) -> void:
	_pane(a, b, c, normal)
	_pane(a, c, d, normal)


func _fixture(at: Vector3, size: Vector3) -> void:
	# One light mesh per assembly, instanced across a district. No per-bay
	# shadow lights or new physics objects for the glowing diffuser strips.
	var saved := _trim
	_trim = _lights
	_line(at, size, Color.WHITE)
	_trim = saved


func _planting(lane: float) -> void:
	for row in 4:
		var x := lane + (row - 1.5) * 1.84
		var index := (row + int(lane / 8) + 4) % CROPS.size()
		var foliage: Color = CROPS[index]
		var top := 0.92 + index * 0.13
		# Two benches, with a cross aisle and a clear entrance at the front.
		for side: int in [-1, 1]:
			var z := side * 4.95 - 0.45
			_line(Vector3(x, 0.39, z), Vector3(1.43, 0.62, 8.6), STEEL)
			_line(Vector3(x, 0.70, z), Vector3(1.48, 0.13, 8.64), SILVER)
			_line(Vector3(x, (top + 0.76) / 2, z), Vector3(1.29, top - 0.76, 8.5), foliage.darkened(0.21))
			for plant in 10:
				var stem := z + (plant - 4.5) * 0.84
				var tilt := 0.17 if (plant + row) % 2 else -0.17
				_line(Vector3(x, top, stem), Vector3(1.22, 0.47, 0.74), foliage, Basis(Vector3.BACK, tilt))
				_line(Vector3(x, top + 0.23, stem), Vector3(0.85, 0.27, 0.65), foliage.lightened(0.09), Basis(Vector3.RIGHT, tilt))


func _glasshouse() -> void:
	_glazing = SurfaceTool.new()
	_glazing.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pitch := atan2(RIDGE - EAVES, HALF_BAY)
	var rafter := Vector2(HALF_BAY, RIDGE - EAVES).length()
	for lane: float in LANES:
		_part(&"bay", Vector3(lane, 0, END))
		_block(lane, 0, 8, 22, 0.12, STONE)
		_planting(lane)
		for s: int in [-1, 1]:
			var z := s * END
			var a := Vector3(lane - HALF_BAY, EAVES, z)
			var b := Vector3(lane + HALF_BAY, EAVES, z)
			_panel(Vector3(a.x, 0.12, z), Vector3(b.x, 0.12, z), b, a, Vector3.BACK * s)
			_pane(a, b, Vector3(lane, RIDGE, z), Vector3.BACK * s)
			_piece(Vector3(lane, 0.29, z), Vector3(8, 0.39, 0.16), STEEL)
			_piece(Vector3(lane, EAVES, z), Vector3(8, 0.15, 0.2), LIGHT)
			for k in range(-1, 2):
				var height := RIDGE - absf(k) * (RIDGE - EAVES) / 2
				_line(Vector3(lane + 2 * k, height / 2, z), Vector3(0.09, height, 0.13), LIGHT)
			_line(Vector3(lane, 2.85, z), Vector3(8, 0.085, 0.13), LIGHT)
		_part(&"roof", Vector3(lane, EAVES, 0))
		_piece(Vector3(lane, RIDGE, 0), Vector3(0.20, 0.17, 22.3), LIGHT)
		for s: int in [-1, 1]:
			var x := lane + s * HALF_BAY
			var slope := Basis(Vector3.BACK, -s * pitch)
			_panel(Vector3(lane, RIDGE, -END), Vector3(x, EAVES, -END),
				Vector3(x, EAVES, END), Vector3(lane, RIDGE, END), slope.y)
			for k in 11:
				_line(Vector3(lane + s * 2, (RIDGE + EAVES) / 2, k * 2.2 - END),
					Vector3(rafter, 0.115, 0.11), LIGHT, slope)
			_line(Vector3(lane + s * 2, (RIDGE + EAVES) / 2, 0), Vector3(0.085, 0.1, 22), LIGHT, slope)
			_fixture(Vector3(lane + s * 1.95, 3.5, 0), Vector3(0.12, 0.085, 19.8))
	for x: float in [-12.0, -4.0, 4.0, 12.0]:
		_piece(Vector3(x, EAVES, 0), Vector3(0.24, 0.22, 22.35), TEAL)
		for k in 6:
			_piece(Vector3(x, EAVES / 2, k * 4.4 - END), Vector3(0.14, EAVES, 0.14), LIGHT)
		if absf(x) == HALF_HOUSE:
			_panel(Vector3(x, 0.12, -END), Vector3(x, 0.12, END), Vector3(x, EAVES, END),
				Vector3(x, EAVES, -END), Vector3.RIGHT * signf(x))
			_piece(Vector3(x, 0.29, 0), Vector3(0.16, 0.39, 22), STEEL)
			_line(Vector3(x, 2.85, 0), Vector3(0.12, 0.085, 22), LIGHT)
			for k in 5:
				_line(Vector3(x, EAVES / 2, k * 4.4 - 8.8), Vector3(0.095, EAVES, 0.095), LIGHT)
	_door(0, END, false, TEAL)
	_piece(Vector3(0, 2.91, 11.62), Vector3(3.3, 0.16, 1.5), TEAL)


func _polar_hall() -> void:
	# One weather envelope: no ice-catching valleys between adjacent bays.
	var eave := 6.4
	var rise := 4.8
	var roof_angle := atan2(rise, HALF_HOUSE)
	var run := Vector2(HALF_HOUSE, rise).length()
	_part(&"bay", Vector3(0, 0, END))
	_block(0, 0, HALF_HOUSE * 2, END * 2, eave, Color("a4b5ba"))
	_piece(Vector3(0, 0.58, 0), Vector3(24.18, 1.3, 22.18), STEEL)
	_piece(Vector3(0, 5.9, 0), Vector3(24.16, 0.55, 22.16), TEAL)
	for side: int in [-1, 1]:
		var x := side * HALF_HOUSE
		var z := side * END
		for k in 11:
			_line(Vector3(x, 3.4, -10 + k * 2), Vector3(0.15, 5.8, 0.08), STEEL)
		for k in 9:
			_line(Vector3(-12 + k * 3, 3.4, z), Vector3(0.13, 5.8, 0.18), STEEL)
		# Insulated strips of grow-room light, not a transparent roof.
		for k in 5:
			var at := Vector3(x, 4.64, k * 4.0 - 8)
			_line(at, Vector3(0.21, 1.29, 3.58), SEAM)
			_fixture(at + Vector3.RIGHT * side * 0.12, Vector3(0.06, 0.9, 3.12))
			_line(at + Vector3.RIGHT * side * 0.16, Vector3(0.07, 1.03, 0.09), STEEL)
		for k in [-1, 1]:
			var at := Vector3(k * 8, 4.6, z)
			_line(at, Vector3(5.55, 1.3, 0.22), SEAM)
			_fixture(at + Vector3.BACK * side * 0.13, Vector3(5.1, 0.87, 0.06))
			for bar in [-1, 1]:
				_line(at + Vector3(bar * 0.85, 0, side * 0.18), Vector3(0.08, 1.0, 0.09), STEEL)
	_roof(0, 0, 24, 22.2, eave, rise, BLUE)
	for side: int in [-1, 1]:
		var slope := Basis(Vector3.BACK, -side * roof_angle)
		var mid := Vector3(side * 6, eave + rise / 2 + 0.06, 0)
		_piece(mid, Vector3(run + 0.78, 0.24, 22.86), Color("e2edf1"), &"box", slope)
		for k in 12:
			_line(mid + Vector3(0, 0.14, k * 2 - 11), Vector3(run + 0.72, 0.11, 0.095), SILVER, slope)
		_piece(Vector3(side * 12.36, eave - 0.13, 0), Vector3(0.24, 0.46, 22.92), TEAL)
	# Raised ridge plinth and louvred extraction fans stand clear of snow.
	_piece(Vector3(0, 11.1, 0), Vector3(3.2, 1.3, 18), STEEL)
	for z in [-6.0, 0.0, 6.0]:
		_vent(0, 11.75, z)
	_pipe(13, -10, 9, 2.8)
	_door(0, END, true, GOLD)
	_door(-5.4, END, false, TEAL)
	_piece(Vector3(0, 4.73, 11.8), Vector3(6.3, 0.31, 1.88), STEEL)
	_fixture(Vector3(0, 4.52, 12.32), Vector3(4.2, 0.12, 0.17))
	for side: int in [-1, 1]:
		_piece(Vector3(side * 2.61, 2.3, 11.28), Vector3(0.39, 4.6, 0.6), GOLD)
		for k in 3:
			_line(Vector3(side * 2.61, 0.4 + k * 0.55, 11.59), Vector3(0.4, 0.21, 0.05), SEAM)


func _pipe(x: float, start: float, stop: float, y: float) -> void:
	_part(&"pipe", Vector3(x, y, start))
	_piece(Vector3(x, y, (start + stop) / 2), Vector3(0.62, stop - start, 0.62), SILVER, &"drum", Basis(Vector3.RIGHT, PI / 2))
	for z in [start, stop]:
		_piece(Vector3(x, (y - 6) / 2, z), Vector3(0.64, y + 6, 0.64), SILVER, &"drum")
		_piece(Vector3(x, y, z), Vector3(0.79, 0.79, 0.79), TEAL)
		obstacles.append(Rect2(x - 0.36, z - 0.36, 0.72, 0.72))
		_line(Vector3(x, y - 0.84, z), Vector3(0.77, 0.23, 0.77), GOLD)


func _tank_battery() -> void:
	for x in [-7.8, 0, 7.8]:
		var h := 12.6 if x == 0 else 9.4
		_part(&"tank", Vector3(x, 1, 1.2))
		_piece(Vector3(x, (h - 6) / 2, -3), Vector3(6.8, h + 6, 6.8), SILVER, &"drum")
		obstacles.append(Rect2(x - 3.4, -6.4, 6.8, 6.8))
		_piece(Vector3(x, h - 1.7, -3), Vector3(6.94, 1.02, 6.94), TEAL, &"drum")
		_piece(Vector3(x, h, -3), Vector3(7.03, 0.28, 7.03), LIGHT, &"drum")
		_piece(Vector3(x, h + 0.44, -3), Vector3(1.6, 0.7, 1.6), STEEL, &"drum")
		for j in 12:
			_line(Vector3(x, 1.0 + j * 0.71, 0.58), Vector3(0.86, 0.08, 0.16), GOLD)
		for side: int in [-1, 1]:
			_line(Vector3(x + side * 0.4, h / 2, 0.55), Vector3(0.09, h, 0.13), STEEL)
	_pipe(-10, 1.6, 10, 3.1)
	_pipe(10, 1.6, 10, 3.1)
	_part(&"storage", Vector3(0, 0, 10))
	_block(0, 7, 12, 6, 4, WALL)
	_roof(0, 7, 12, 6.1, 4, 0.38, TEAL)
	_door(0, 10, false, TEAL)


func _lifting_yard() -> void:
	_part(&"crane", Vector3(0, 0, 8))
	for side: int in [-1, 1]:
		var x := side * 10.6
		_block(x, -1, 1.4, 19, 0.45, STEEL)
		for z in [-5, 2]:
			_piece(Vector3(x, 6.5, z), Vector3(0.95, 12.5, 0.95), GOLD)
			_piece(Vector3(x, 1.1, z), Vector3(1.2, 1.6, 2.0), STEEL)
		_piece(Vector3(x, 12.4, -1.5), Vector3(1.5, 1.0, 10.3), GOLD)
		_piece(Vector3(0, 13.5, side * 1.4 - 1.5), Vector3(25, 1.45, 1.05), GOLD)
		for z in [-5, 2]:
			_line(Vector3(x, 7, (z - 1.5) / 2), Vector3(0.19, 11.6, 0.22), STEEL, Basis(Vector3.RIGHT, -signf(z + 1.5) * 0.311))
	_piece(Vector3(-3, 14.7, -1.5), Vector3(4, 1.3, 4.8), STEEL)
	_piece(Vector3(-3, 13.55, 1.6), Vector3(2.1, 2.7, 1.8), GOLD)
	_line(Vector3(-3, 13.7, 2.52), Vector3(1.9, 1.4, 0.1), GLASS)
	for x in [-4, -2]:
		_piece(Vector3(x, 10.7, -1.5), Vector3(0.1, 6.8, 0.1), SEAM)
	_piece(Vector3(-3, 7.3, -1.5), Vector3(3.8, 0.68, 1.4), GOLD)
	for row in 2:
		var z := -9.0 + row * 13.5
		for col in 2:
			var x := -4.5 + col * 8.6
			_part(&"storage", Vector3(x, 0, z + 2.2))
			_block(x, z, 7.5, 3, 0.24, STONE)
			for layer in 1 + ((row + col) % 2):
				var y := 1.57 + layer * 2.68
				_piece(Vector3(x, y, z), Vector3(7.2, 2.64, 2.8), [BLUE, TILE, TEAL][(row + col + layer) % 3])
				for rib in 10:
					_line(Vector3(x - 3.25 + rib * 0.72, y, z + 1.42), Vector3(0.1, 2.54, 0.09), STEEL)


## Compact utility stations, front towards the booked access lane. All fit
## the smallest existing power bench, including the agricultural fallback.
func _station(kind: StringName) -> void:
	var nuclear := kind == &"nuclear"
	var accent := GOLD if nuclear else TEAL
	_part(&"exchange", Vector3(0, 0, 9))
	_block(0, 4.8, 18, 8, 6.4, LIGHT)
	_roof(0, 4.8, 18.2, 8.3, 6.4, 0.38, STEEL)
	_piece(Vector3(0, 5.6, 8.91), Vector3(18, 0.48, 0.3), accent)
	for k in 4:
		_line(Vector3(3.4 + k * 1.42, 3.35, 8.87), Vector3(1.28, 1.82, 0.18), GLASS)
	for x in [-6.0, 6.0]:
		_vent(x, 6.78, 4.8)
	_door(-4, 8.8, true, accent)
	_door(0, 8.8, false, TEAL)
	_pipe(10.1, -6, 8, 3.9)
	_part(&"accumulator", Vector3(-9, 0, -1))
	for x in [-8.0, -4.0]:
		_piece(Vector3(x, 3.5, -5), Vector3(3.6, 11, 3.6), SILVER, &"drum")
		_piece(Vector3(x, 8.1, -5), Vector3(3.72, 0.68, 3.72), accent, &"drum")
		_piece(Vector3(x, 9.15, -5), Vector3(3.74, 0.28, 3.74), STEEL, &"drum")
		obstacles.append(Rect2(x - 1.8, -6.8, 3.6, 3.6))
	_part(kind, Vector3(4, 0, 0))
	if nuclear:
		# Game landmark: cylindrical powerhouse with a white segmented crown.
		_piece(Vector3(4, 5, -5), Vector3(10, 14, 10), LIGHT, &"drum")
		obstacles.append(Rect2(-1, -10, 10, 10))
		for k in 5:
			var width := 10.0 - 0.31 * k * k
			_piece(Vector3(4, 12.3 + 0.62 * k, -5), Vector3(width, 0.65, width), SILVER, &"drum")
		for y in [2.7, 10.9]:
			_piece(Vector3(4, y, -5), Vector3(10.18, 0.8, 10.18), GOLD, &"drum")
		_piece(Vector3(4, 11.65, -5), Vector3(10.22, 0.32, 10.22), STEEL, &"drum")
	elif kind == &"wind_heat":
		_piece(Vector3(1, 12, -6), Vector3(1.35, 27, 1.35), LIGHT, &"drum")
		obstacles.append(Rect2(0.25, -6.75, 1.5, 1.5))
		_piece(Vector3(1, 25, -5.3), Vector3(2, 2, 4), STEEL)
		for k in 3:
			var turn := Basis(Vector3.BACK, TAU * k / 3)
			var hub := Vector3(1, 25, -3.1)
			_piece(hub + turn.y * 5.2, Vector3(0.76, 10.4, 0.36), LIGHT, &"box", turn)
			_piece(hub + turn.y * 9.6, Vector3(0.8, 0.82, 0.4), TILE, &"box", turn)
	else:
		for z in [-8.0, -4.0]:
			_block(4, z, 8.8, 2, 1.4, STEEL)
			_piece(Vector3(4, 2, z), Vector3(10, 0.24, 3.8), Color("213d64"), &"box", Basis(Vector3.RIGHT, 0.32))
			for j in 5:
				_line(Vector3(j * 2, 2.14, z), Vector3(0.06, 0.06, 3.8), SILVER, Basis(Vector3.RIGHT, 0.32))


func _array_rows() -> void:
	for z in [-9, -3, 3, 9]:
		_part(&"solar_rack", Vector3(0, 0, z + 2.8))
		var tilt := Basis(Vector3.RIGHT, 0.32)
		_piece(Vector3(0, 2.45, z), Vector3(23, 0.3, 4.7), Color("234263"), &"box", tilt)
		for side: int in [-1, 1]:
			_block(side * 8, z, 0.34, 0.4, 2.4, STEEL)
		for x in 11:
			_line(Vector3(x * 2.26 - 11.3, 2.64, z), Vector3(0.065, 0.075, 4.7), SILVER, tilt)
		_line(Vector3(0, 2.63, z), Vector3(23, 0.08, 0.08), SILVER, tilt)
