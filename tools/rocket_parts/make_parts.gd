extends SceneTree
## Builds the shapes of the first rocket and stores them in game/parts/models.
##
##     godot --headless --path game --script <full path>/tools/rocket_parts/make_parts.gd
##
## Bodies of revolution from an outline, plus a few flat things. Origin: middle of the lower end.

const FOLDER := "res://parts/models/"
const SIDES := 40

var paints := {}


## Only some of them: names after "--", for example "-- thruster docking_port". Everything else stays.
func _init() -> void:
	DirAccess.make_dir_recursive_absolute(FOLDER)
	var wanted := OS.get_cmdline_user_args()
	if not wanted.is_empty():
		for file in DirAccess.get_files_at(FOLDER):
			if file.begins_with("paint_"):
				paints[file.get_basename().trim_prefix("paint_")] = load(FOLDER + file)
		for name in wanted:
			call("_" + name)
		quit()
		return
	_paint("white", Color(0.90, 0.90, 0.87), 0.0, 0.45)
	_paint("orange", Color(0.93, 0.40, 0.10), 0.0, 0.45)
	_paint("dark", Color(0.10, 0.105, 0.115), 0.2, 0.55)
	_paint("metal", Color(0.62, 0.63, 0.65), 0.9, 0.32)
	_paint("bell", Color(0.30, 0.27, 0.25), 0.85, 0.42)
	_paint("shield", Color(0.16, 0.11, 0.08), 0.0, 0.9)
	_paint("glass", Color(0.03, 0.05, 0.08), 0.3, 0.05)
	_paint("wall", Color(0.74, 0.76, 0.78), 0.0, 0.8)
	_paint("steel", Color(0.30, 0.33, 0.37), 0.4, 0.55)
	_paint("blue", Color(0.16, 0.32, 0.52), 0.0, 0.5)
	_paint("lamp", Color(1.0, 0.96, 0.88), 0.0, 0.5, false, 4.0)
	_paint("pane", Color(0.55, 0.70, 0.80, 0.22), 0.1, 0.05)
	_paint("cloth_orange", Color(0.95, 0.42, 0.12), 0.0, 0.9, true)
	_paint("cloth_white", Color(0.95, 0.94, 0.90), 0.0, 0.9, true)
	_capsule()
	_chute()
	_canopy()
	_shield()
	_ring("ring", 0.18)
	_tank("tank_small", 1.7)
	_tank("tank_large", 4.4)
	_tank("tank_medium", 2.6)
	_tank("tank_wide", 4.4, 1.25)
	_tank("tank_wide_short", 2.2, 1.25)
	_nose_cone()
	_booster()
	_side_ring()
	_thruster()
	_gas_bottle()
	_docking_port()
	_side_chute()
	_side_port()
	_lander_cabin()
	_capsule_three()
	_heat_shield_wide()
	_tank_flat()
	_ring("ring_wide", 0.22, 1.25)
	_interstage()
	_adapter()
	_leg()
	_engine("engine_small", 0.95, 0.50, 0.11)
	_engine("engine_large", 1.25, 0.66, 0.20)
	_engine("engine_wide", 1.25, 0.80, 0.25, 1.17)
	_engine_space()
	_crew_quarters()
	_tank_space()
	_fin()
	_pad()
	quit()


func _paint(name: String, color: Color, metallic: float, roughness: float, both_sides := false, shines := 0.0) -> void:
	var m := StandardMaterial3D.new()
	if color.a < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if shines > 0.0:
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = shines
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = roughness
	m.clearcoat_enabled = name in ["white", "orange"]
	m.clearcoat = 0.35
	if both_sides:
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	var path := FOLDER + "paint_%s.tres" % name
	ResourceSaver.save(m, path)
	paints[name] = load(path)


## `pieces`: [paint, outline], the outline as pairs of height and radius from below.
func _store(name: String, pieces: Array, more: Callable = Callable()) -> void:
	var by_paint := {}
	for piece: Array in pieces:
		if not by_paint.has(piece[0]):
			by_paint[piece[0]] = _tool()
		_turn(by_paint[piece[0]], piece[1])
	if more.is_valid():
		more.call(by_paint)
	var mesh := ArrayMesh.new()
	for paint: String in by_paint:
		by_paint[paint].index()
		by_paint[paint].generate_tangents()
		by_paint[paint].commit(mesh)
		mesh.surface_set_material(mesh.get_surface_count() - 1, paints[paint])
	var path := FOLDER + name + ".res"
	if ResourceLoader.exists(path):
		mesh.take_over_path(path)
	ResourceSaver.save(mesh, path, ResourceSaver.FLAG_COMPRESS)
	print("%s: %s" % [name, mesh.get_aabb()])


func _tool() -> SurfaceTool:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	return tool


func _of(by_paint: Dictionary, paint: String) -> SurfaceTool:
	if not by_paint.has(paint):
		by_paint[paint] = _tool()
	return by_paint[paint]


## Around the vertical axis. Flat bends of the outline are smooth, sharp ones stay edges.
func _turn(tool: SurfaceTool, outline: Array, sides := SIDES) -> void:
	var normals: Array[Vector2] = []
	for i in outline.size() - 1:
		var way := Vector2(outline[i + 1][1] - outline[i][1], outline[i + 1][0] - outline[i][0]).normalized()
		normals.append(Vector2(way.y, -way.x)) # Radius, height; outside is to the right when going up.
	for i in outline.size() - 1:
		var n0 := normals[i]
		var n1 := normals[i]
		if i > 0 and normals[i - 1].dot(n0) > 0.8:
			n0 = (n0 + normals[i - 1]).normalized()
		if i < normals.size() - 1 and normals[i + 1].dot(n1) > 0.8:
			n1 = (n1 + normals[i + 1]).normalized()
		for k in sides:
			var corners := []
			for c: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]:
				var a := TAU * (k + c.x) / sides
				var p: Array = outline[i + c.y]
				var n := n0 if c.y == 0 else n1
				corners.append([Vector3(cos(a) * p[1], p[0], sin(a) * p[1]), Vector3(cos(a) * n.x, n.y, sin(a) * n.x), Vector2(float(k + c.x) / sides * 4.0, p[0])])
			for index: int in [0, 1, 2, 0, 2, 3]:
				tool.set_normal(corners[index][1])
				tool.set_uv(corners[index][2])
				tool.add_vertex(corners[index][0])


func _box(tool: SurfaceTool, at: Transform3D, size: Vector3) -> void:
	for axis in 3:
		for side: float in [-1.0, 1.0]:
			var n := Vector3.ZERO
			n[axis] = side
			var u := Vector3.ZERO
			u[(axis + 1) % 3] = 1.0
			var v := n.cross(u)
			var corners := [n - u - v, n + u - v, n + u + v, n - u + v]
			for i: int in [0, 2, 1, 0, 3, 2]:
				tool.set_normal((at.basis * n).normalized())
				tool.set_uv(Vector2(corners[i].dot(u), corners[i].dot(v)))
				tool.add_vertex(at * (corners[i] * size * 0.5))


## A plate on a cone or cylinder: middle angle and height, size, distance from the wall.
func _plate(tool: SurfaceTool, angle: float, y: float, wide: float, high: float, radius: Callable, off: float, round_corners := 0.3) -> void:
	var points := PackedVector2Array()
	for corner in 4:
		var center := Vector2([1, -1, -1, 1][corner] * (0.5 - round_corners * 0.5), [1, 1, -1, -1][corner] * (0.5 - round_corners * 0.5))
		for k in 5:
			var a := PI / 2.0 * (corner + k / 4.0)
			points.append(center + Vector2(cos(a), sin(a)) * round_corners * 0.5)
	var place := func(p: Vector2, out: float) -> Vector3:
		var height := y + p.y * high
		var r: float = radius.call(height) + out
		var a := angle + p.x * wide / r
		return Vector3(cos(a) * r, height, sin(a) * r)
	var slope: float = (radius.call(y - 0.1) - radius.call(y + 0.1)) / 0.2
	var normal := Vector3(cos(angle), slope, sin(angle)).normalized()
	for i in points.size():
		var a := points[i]
		var b := points[(i + 1) % points.size()]
		for v: Array in [[Vector2.ZERO, off], [a, off], [b, off], [a, off], [a, -0.01], [b, off], [b, off], [a, -0.01], [b, -0.01]]:
			tool.set_normal(normal)
			tool.set_uv(v[0])
			tool.add_vertex(place.call(v[0], v[1]))


func _capsule() -> void:
	var wall := func(y: float) -> float: return lerpf(0.93, 0.40, clampf((y - 0.12) / 1.40, 0.0, 1.0))
	_store("capsule", [
		["dark", [[0.0, 0.0], [0.0, 0.86], [0.04, 0.92], [0.12, 0.93]]],
		["white", [[0.12, 0.93], [1.30, wall.call(1.30)]]],
		["orange", [[1.30, wall.call(1.30)], [1.46, wall.call(1.46)]]],
		["white", [[1.46, wall.call(1.46)], [1.52, 0.40], [1.55, 0.36]]],
		["dark", [[1.55, 0.36], [1.55, 0.30], [1.62, 0.30], [1.62, 0.0]]],
	], func(by_paint: Dictionary) -> void:
		for i in 3:
			var a := -PI / 2.0 + (i - 1) * 0.72
			_plate(_of(by_paint, "metal"), a, 0.98, 0.36, 0.36, wall, 0.012, 0.5)
			_plate(_of(by_paint, "glass"), a, 0.98, 0.28, 0.28, wall, 0.020, 0.5)
		# The hatch, opposite the windows.
		_plate(_of(by_paint, "dark"), PI / 2.0, 0.72, 0.66, 0.86, wall, 0.006, 0.35)
		_plate(_of(by_paint, "orange"), PI / 2.0, 0.72, 0.60, 0.80, wall, 0.016, 0.35)
		_plate(_of(by_paint, "glass"), PI / 2.0, 0.90, 0.20, 0.20, wall, 0.024, 1.0)
		_box(_of(by_paint, "metal"), Transform3D(Basis(), Vector3(0.18, 0.62, wall.call(0.62) + 0.03)), Vector3(0.12, 0.035, 0.04))
		# Small control nozzles.
		for i in 4:
			var a := PI / 4.0 + i * PI / 2.0
			_plate(_of(by_paint, "dark"), a, 0.30, 0.20, 0.13, wall, 0.03, 0.4))


func _chute() -> void:
	_store("chute", [["orange", [[0.0, 0.0], [0.0, 0.33], [0.10, 0.33], [0.22, 0.28], [0.31, 0.18], [0.35, 0.07], [0.355, 0.0]]]])


## Open parachute of radius 1; the lines meet at the origin, 2 below the rim.
func _canopy() -> void:
	var by_paint := {}
	var gores := 16
	for k in gores:
		var tool := _of(by_paint, "cloth_orange" if k % 2 == 0 else "cloth_white")
		for ring in 6:
			var corners := []
			for c: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]:
				var a := TAU * (k + c.x) / gores
				var t := lerpf(0.06, 1.0, (ring + c.y) / 6.0) * PI / 2.0
				corners.append(Vector3(cos(a) * sin(t), 2.0 + cos(t) * 0.62, sin(a) * sin(t)))
			for index: int in [0, 2, 1, 0, 3, 2]:
				tool.set_normal((corners[index] - Vector3.UP * 1.7).normalized())
				tool.set_uv(Vector2.ZERO)
				tool.add_vertex(corners[index])
		var rope := _of(by_paint, "dark")
		var a := TAU * k / gores
		var rim := Vector3(cos(a), 2.0, sin(a))
		var wide := Vector3(-sin(a), 0.0, cos(a)) * 0.004
		for pair: Array in [[wide, Vector3.ZERO], [Vector3(cos(a), 0.0, sin(a)) * 0.004, Vector3.ZERO]]:
			for v: Vector3 in [-pair[0], pair[0], rim + pair[0], -pair[0], rim + pair[0], rim - pair[0], pair[0], -pair[0], rim + pair[0], rim + pair[0], -pair[0], rim - pair[0]]:
				rope.set_normal(Vector3.UP)
				rope.set_uv(Vector2.ZERO)
				rope.add_vertex(v)
	var mesh := ArrayMesh.new()
	for paint: String in by_paint:
		by_paint[paint].commit(mesh)
		mesh.surface_set_material(mesh.get_surface_count() - 1, paints[paint])
	ResourceSaver.save(mesh, FOLDER + "canopy.res", ResourceSaver.FLAG_COMPRESS)


func _shield() -> void:
	_store("heat_shield", [["shield", [[0.0, 0.0], [0.02, 0.35], [0.07, 0.65], [0.14, 0.86], [0.20, 0.945]]], ["metal", [[0.20, 0.945], [0.25, 0.93], [0.25, 0.0]]]])


func _ring(name: String, height: float, r := 0.90) -> void:
	_store(name, [["dark", [[0.0, 0.0], [0.0, r], [0.03, r + 0.015], [height - 0.03, r + 0.015], [height, r], [height, 0.0]]]], func(by_paint: Dictionary) -> void:
		for i in 12:
			var a := TAU * i / 12.0
			_box(_of(by_paint, "metal"), Transform3D(Basis(Vector3.UP, -a), Vector3(cos(a) * (r + 0.02), height * 0.5, sin(a) * (r + 0.02))), Vector3(0.03, height * 0.5, 0.10)))


func _nose_cone() -> void:
	var outline := []
	for i in 13:
		var t := i / 12.0
		outline.append([0.08 + 1.42 * t, 0.90 * sqrt(1.0 - t * t) * (1.0 - 0.12 * t) if i < 12 else 0.0])
	_store("nose_cone", [["metal", [[0.0, 0.0], [0.0, 0.88], [0.08, 0.90]]], ["white", outline.slice(0, 9)], ["orange", outline.slice(8)]])


## Solid booster with its own nose and nozzle.
func _booster() -> void:
	var r := 0.60
	var nose := []
	for i in 11:
		var t := i / 10.0
		nose.append([4.55 + 0.95 * t, r * sqrt(1.0 - t * t) if i < 10 else 0.0])
	_store("booster", [
		["bell", [[0.0, 0.40], [0.10, 0.385], [0.25, 0.33], [0.40, 0.24], [0.48, 0.17]]],
		["dark", [[0.48, 0.15], [0.40, 0.22], [0.25, 0.31], [0.10, 0.365], [0.0, 0.38]]],
		["metal", [[0.42, 0.0], [0.42, 0.50], [0.50, r - 0.02], [0.60, r]]],
		["white", [[0.60, r], [1.55, r]]],
		["dark", [[1.55, r - 0.005], [1.57, r + 0.01], [1.65, r + 0.01], [1.67, r - 0.005]]],
		["white", [[1.67, r], [3.05, r]]],
		["dark", [[3.05, r - 0.005], [3.07, r + 0.01], [3.15, r + 0.01], [3.17, r - 0.005]]],
		["white", [[3.17, r], [4.25, r]]],
		["orange", [[4.25, r], [4.55, r]]],
		["orange", nose],
	])


## Holds a booster beside a tank. The wall is at x = 0.
func _side_ring() -> void:
	_store("side_ring", [], func(by_paint: Dictionary) -> void:
		for y: float in [0.12, 1.08]:
			_box(_of(by_paint, "metal"), Transform3D(Basis(), Vector3(0.08, y, 0.0)), Vector3(0.18, 0.10, 0.34))
		_box(_of(by_paint, "dark"), Transform3D(Basis(), Vector3(0.13, 0.60, 0.0)), Vector3(0.07, 1.20, 0.24))
		_box(_of(by_paint, "orange"), Transform3D(Basis(), Vector3(0.172, 0.60, 0.0)), Vector3(0.02, 0.50, 0.16)))


## The same as _turn(), but somewhere else and in any direction.
func _turn_at(tool: SurfaceTool, at: Transform3D, outline: Array, sides := 20) -> void:
	var own := _tool()
	_turn(own, outline, sides)
	tool.append_from(own.commit(), 0, at)


## Four nozzles for cold gas on a small box. The wall is at x = 0.
func _thruster() -> void:
	_store("thruster", [], func(by_paint: Dictionary) -> void:
		_box(_of(by_paint, "dark"), Transform3D(Basis(), Vector3(0.015, 0.0, 0.0)), Vector3(0.05, 0.30, 0.30))
		_box(_of(by_paint, "white"), Transform3D(Basis(), Vector3(0.09, 0.0, 0.0)), Vector3(0.12, 0.21, 0.21))
		_box(_of(by_paint, "orange"), Transform3D(Basis(), Vector3(0.152, 0.0, 0.0)), Vector3(0.012, 0.09, 0.09))
		for turn: float in [0.0, 0.5, 1.0, 1.5]:
			var basis := Basis(Vector3.RIGHT, turn * PI)
			_turn_at(_of(by_paint, "bell"), Transform3D(basis, Vector3(0.09, 0.0, 0.0)), [[0.10, 0.028], [0.13, 0.034], [0.17, 0.050], [0.215, 0.060]])
			_turn_at(_of(by_paint, "dark"), Transform3D(basis, Vector3(0.09, 0.0, 0.0)), [[0.215, 0.060], [0.214, 0.052], [0.17, 0.042], [0.12, 0.0]]))


## Pressure bottle beside a tank. The wall is at x = 0.
func _gas_bottle() -> void:
	_store("gas_bottle", [], func(by_paint: Dictionary) -> void:
		var at := Transform3D(Basis(), Vector3(0.23, 0.0, 0.0))
		var low := []
		var high := []
		for i in 9:
			var a := PI / 2.0 * i / 8.0
			low.append([0.20 - 0.20 * cos(a), 0.20 * sin(a)])
			high.append([0.62 + 0.20 * sin(a), 0.20 * cos(a)])
		_turn_at(_of(by_paint, "metal"), at, low + [[0.29, 0.20]], 28)
		_turn_at(_of(by_paint, "orange"), at, [[0.29, 0.202], [0.36, 0.202]], 28)
		_turn_at(_of(by_paint, "metal"), at, [[0.36, 0.20], [0.62, 0.20]] + high.slice(1), 28)
		for y: float in [0.22, 0.58]:
			_box(_of(by_paint, "dark"), Transform3D(Basis(), Vector3(0.05, y, 0.0)), Vector3(0.14, 0.06, 0.26)))


## A ring with a funnel that finds the other one, and three claws.
func _docking_port() -> void:
	_store("docking_port", [
		["dark", [[0.0, 0.0], [0.0, 0.36], [0.03, 0.39]]],
		["white", [[0.03, 0.39], [0.20, 0.44]]],
		["orange", [[0.20, 0.442], [0.245, 0.452]]],
		["metal", [[0.245, 0.45], [0.33, 0.45], [0.35, 0.43], [0.35, 0.33], [0.30, 0.27]]],
		["dark", [[0.30, 0.27], [0.22, 0.24], [0.22, 0.0]]],
	], func(by_paint: Dictionary) -> void:
		for i in 3:
			var a := TAU * i / 3.0
			var out := Vector3(cos(a), 0.0, sin(a))
			_box(_of(by_paint, "metal"), Transform3D(Basis(Vector3.UP, -a) * Basis(Vector3.BACK, 0.35), out * 0.285 + Vector3(0.0, 0.325, 0.0)), Vector3(0.025, 0.10, 0.16))
			_box(_of(by_paint, "lamp"), Transform3D(Basis(Vector3.UP, -a - 1.05), Vector3(cos(a + 1.05), 0.0, sin(a + 1.05)) * 0.452 + Vector3(0.0, 0.29, 0.0)), Vector3(0.015, 0.03, 0.05)))


## A small parachute for the side of a capsule. The wall is at x = 0.
func _side_chute() -> void:
	_store("side_chute", [], func(by_paint: Dictionary) -> void:
		_box(_of(by_paint, "dark"), Transform3D(Basis(), Vector3(0.02, 0.26, 0.0)), Vector3(0.08, 0.54, 0.40))
		var at := Transform3D(Basis(), Vector3(0.05, 0.03, 0.0))
		_turn_at(_of(by_paint, "orange"), at, [[0.0, 0.0], [0.0, 0.14], [0.03, 0.165], [0.36, 0.165], [0.43, 0.13], [0.46, 0.07], [0.465, 0.0]], 24)
		_turn_at(_of(by_paint, "white"), at, [[0.16, 0.167], [0.21, 0.167]], 24))


## A docking port on an arm, for the wall of a tank. The wall is at x = 0, the front looks along +X.
func _side_port() -> void:
	_store("side_port", [], func(by_paint: Dictionary) -> void:
		var at := Transform3D(Basis(Vector3.BACK, -PI / 2.0), Vector3.ZERO)
		_turn_at(_of(by_paint, "dark"), at, [[-0.05, 0.0], [-0.05, 0.50], [0.05, 0.50], [0.10, 0.40]], 32)
		_turn_at(_of(by_paint, "white"), at, [[0.10, 0.38], [0.24, 0.42]], 32)
		_turn_at(_of(by_paint, "orange"), at, [[0.24, 0.442], [0.285, 0.452]], 32)
		_turn_at(_of(by_paint, "metal"), at, [[0.285, 0.45], [0.38, 0.45], [0.40, 0.43], [0.40, 0.33], [0.35, 0.27]], 32)
		_turn_at(_of(by_paint, "dark"), at, [[0.35, 0.27], [0.27, 0.24], [0.27, 0.0]], 32)
		for i in 3:
			var a := TAU * i / 3.0
			_box(_of(by_paint, "metal"), at * Transform3D(Basis(Vector3.UP, -a) * Basis(Vector3.BACK, 0.35), Vector3(cos(a) * 0.285, 0.375, sin(a) * 0.285)), Vector3(0.025, 0.10, 0.16)))


## Light, for places without air: room for two, large windows that look down.
func _lander_cabin() -> void:
	var wall := func(y: float) -> float: return 0.90 if y < 0.55 else lerpf(0.90, 0.46, clampf((y - 0.55) / 0.85, 0.0, 1.0))
	_store("lander_cabin", [
		["metal", [[0.0, 0.0], [0.0, 0.84], [0.05, 0.90]]],
		["orange", [[0.05, 0.90], [0.14, 0.90]]],
		["white", [[0.14, 0.90], [0.55, 0.90], [1.40, wall.call(1.40)]]],
		["dark", [[1.40, wall.call(1.40)], [1.46, 0.42], [1.50, 0.36], [1.50, 0.0]]],
	], func(by_paint: Dictionary) -> void:
		for side: float in [-1.0, 1.0]:
			var a := -PI / 2.0 + side * 0.42
			_plate(_of(by_paint, "dark"), a, 0.92, 0.46, 0.44, wall, 0.012, 0.25)
			_plate(_of(by_paint, "glass"), a, 0.92, 0.38, 0.36, wall, 0.022, 0.25)
			# Boxes with instruments at the sides.
			_box(_of(by_paint, "wall"), Transform3D(Basis(), Vector3(side * 0.92, 0.33, 0.12)), Vector3(0.20, 0.42, 0.62))
			_box(_of(by_paint, "dark"), Transform3D(Basis(), Vector3(side * 1.025, 0.33, 0.12)), Vector3(0.012, 0.30, 0.48))
		_plate(_of(by_paint, "dark"), PI / 2.0, 0.46, 0.62, 0.70, wall, 0.008, 0.2)
		_plate(_of(by_paint, "orange"), PI / 2.0, 0.46, 0.55, 0.62, wall, 0.018, 0.2)
		_box(_of(by_paint, "metal"), Transform3D(Basis(), Vector3(0.16, 0.42, 0.93)), Vector3(0.12, 0.035, 0.04))
		# An antenna.
		_turn_at(_of(by_paint, "metal"), Transform3D(Basis(Vector3.RIGHT, -0.7), Vector3(-0.42, 1.22, 0.36)), [[0.0, 0.012], [0.22, 0.012]], 8)
		_turn_at(_of(by_paint, "wall"), Transform3D(Basis(Vector3.RIGHT, -0.7), Vector3(-0.42, 1.22, 0.36)), [[0.20, 0.0], [0.21, 0.07], [0.26, 0.13], [0.255, 0.13], [0.215, 0.07], [0.215, 0.0]], 16))


func _capsule_three() -> void:
	var wall := func(y: float) -> float: return lerpf(1.29, 0.44, clampf((y - 0.16) / 1.74, 0.0, 1.0))
	_store("capsule_three", [
		["dark", [[0.0, 0.0], [0.0, 1.20], [0.05, 1.27], [0.16, 1.29]]],
		["white", [[0.16, 1.29], [1.62, wall.call(1.62)]]],
		["orange", [[1.62, wall.call(1.62)], [1.80, wall.call(1.80)]]],
		["white", [[1.80, wall.call(1.80)], [1.90, 0.44], [1.94, 0.40]]],
		["dark", [[1.94, 0.40], [1.94, 0.32], [2.00, 0.32], [2.00, 0.0]]],
	], func(by_paint: Dictionary) -> void:
		for i in 5:
			var a := -PI / 2.0 + (i - 2) * 0.50
			_plate(_of(by_paint, "metal"), a, 1.12, 0.36, 0.38, wall, 0.012, 0.5)
			_plate(_of(by_paint, "glass"), a, 1.12, 0.28, 0.30, wall, 0.020, 0.5)
		_plate(_of(by_paint, "dark"), PI / 2.0, 0.86, 0.80, 0.98, wall, 0.006, 0.35)
		_plate(_of(by_paint, "orange"), PI / 2.0, 0.86, 0.73, 0.91, wall, 0.016, 0.35)
		_plate(_of(by_paint, "glass"), PI / 2.0, 1.08, 0.22, 0.22, wall, 0.024, 1.0)
		_box(_of(by_paint, "metal"), Transform3D(Basis(), Vector3(0.20, 0.74, wall.call(0.74) + 0.03)), Vector3(0.14, 0.04, 0.045))
		for i in 8:
			_plate(_of(by_paint, "dark"), TAU * (i + 0.5) / 8.0, 0.34, 0.22, 0.12, wall, 0.02, 0.4))


func _heat_shield_wide() -> void:
	_store("heat_shield_wide", [["shield", [[0.0, 0.0], [0.03, 0.49], [0.10, 0.90], [0.19, 1.19], [0.27, 1.305]]], ["metal", [[0.27, 1.305], [0.33, 1.29], [0.33, 0.0]]]])


func _tank_flat() -> void:
	_store("tank_flat", [
		["metal", [[0.0, 0.0], [0.0, 0.86], [0.04, 0.885], [0.08, 0.90]]],
		["orange", [[0.08, 0.90], [0.20, 0.90]]],
		["white", [[0.20, 0.90], [0.62, 0.90]]],
		["dark", [[0.62, 0.90], [0.72, 0.90]]],
		["metal", [[0.72, 0.90], [0.76, 0.885], [0.80, 0.86], [0.80, 0.0]]],
	], func(by_paint: Dictionary) -> void:
		_box(_of(by_paint, "metal"), Transform3D(Basis(), Vector3(0.0, 0.4, 0.925)), Vector3(0.13, 0.68, 0.07)))


func _tank(name: String, height: float, r := 0.90) -> void:
	var pieces := [
		["metal", [[0.0, 0.0], [0.0, r - 0.04], [0.05, r - 0.015], [0.10, r]]],
		["orange", [[0.10, r], [0.34, r]]],
		["white", [[0.34, r], [height - 0.30, r]]],
		["dark", [[height - 0.30, r], [height - 0.10, r]]],
		["metal", [[height - 0.10, r], [height - 0.05, r - 0.015], [height, r - 0.04], [height, 0.0]]],
	]
	# Seams.
	var y := 1.25
	while y < height - 0.6:
		pieces.append(["metal", [[y, r - 0.005], [y + 0.01, r + 0.008], [y + 0.03, r + 0.008], [y + 0.04, r - 0.005]]])
		y += 1.0
	_store(name, pieces, func(by_paint: Dictionary) -> void:
		# A cable duct along the side, and a chequered field that shows the rolling.
		_box(_of(by_paint, "metal"), Transform3D(Basis(), Vector3(0.0, height * 0.5, r + 0.025)), Vector3(0.13, height - 0.12, 0.07))
		var wall := func(_y: float) -> float: return r
		for i in 4:
			for k in 2:
				if height > 2.0:
					_plate(_of(by_paint, "dark"), i * PI / 2.0 + PI / 4.0 + (k - 0.5) * 0.32 / r, height - 0.62 - k * 0.32, 0.32, 0.32, wall, 0.004, 0.02))


func _interstage() -> void:
	_store("interstage", [
		["dark", [[0.0, 0.0], [0.0, 0.88], [0.06, 0.90]]],
		["white", [[0.06, 0.90], [0.98, 0.90]]],
		["orange", [[0.98, 0.90], [1.10, 0.90]]],
		["dark", [[1.10, 0.90], [1.15, 0.89], [1.15, 0.80], [0.06, 0.80], [0.06, 0.0]]],
	])


## From the wide first stage to the slimmer one above it.
func _adapter() -> void:
	_store("adapter", [
		["dark", [[0.0, 0.0], [0.0, 1.22], [0.05, 1.25], [0.14, 1.25]]],
		["white", [[0.14, 1.25], [0.98, 0.90]]],
		["orange", [[0.98, 0.90], [1.10, 0.90]]],
		["dark", [[1.10, 0.90], [1.15, 0.89], [1.15, 0.80], [0.95, 0.80], [0.14, 1.12], [0.06, 1.12], [0.06, 0.0]]],
	])


## Folded, standing against the wall of a tank that is at x = -0.07. The hinge is at the origin.
func _leg() -> void:
	var down := Vector3(0.95, -1.42, 0.0).normalized() # Where it points when it is open.
	var long := 1.71
	_store("leg", [], func(by_paint: Dictionary) -> void:
		for side: float in [-1.0, 1.0]:
			var from := Vector3(0.0, 0.0, side * 0.24)
			var to := Vector3(0.0, long * 0.86, side * 0.02)
			var way := to - from
			var y := way.normalized()
			var basis := Basis(Vector3.RIGHT, y, Vector3.RIGHT.cross(y)).orthonormalized()
			_box(_of(by_paint, "white"), Transform3D(basis, (from + to) * 0.5), Vector3(0.075, way.length(), 0.075))
		_box(_of(by_paint, "metal"), Transform3D(Basis(), Vector3(0.0, long * 0.88, 0.0)), Vector3(0.06, long * 0.22, 0.06))
		_box(_of(by_paint, "dark"), Transform3D(Basis(), Vector3(0.0, 0.0, 0.0)), Vector3(0.13, 0.13, 0.62))
		_box(_of(by_paint, "white"), Transform3D(Basis(), Vector3(0.0, 0.62, 0.0)), Vector3(0.045, 0.05, 0.26))
		# The foot is level when the leg is open.
		var turned := Basis(Vector3.BACK, acos(down.y))
		var foot := _of(by_paint, "orange")
		for k in 14:
			var a := TAU * k / 14.0
			var b := TAU * (k + 1) / 14.0
			for v: Array in [[Vector3.ZERO, 0.05], [Vector3(cos(a), 0, sin(a)), 0.05], [Vector3(cos(b), 0, sin(b)), 0.05],
					[Vector3(cos(a), 0, sin(a)), 0.05], [Vector3(cos(a), 0, sin(a)), 0.0], [Vector3(cos(b), 0, sin(b)), 0.05],
					[Vector3(cos(b), 0, sin(b)), 0.05], [Vector3(cos(a), 0, sin(a)), 0.0], [Vector3(cos(b), 0, sin(b)), 0.0],
					[Vector3.ZERO, 0.0], [Vector3(cos(b), 0, sin(b)), 0.0], [Vector3(cos(a), 0, sin(a)), 0.0]]:
				foot.set_normal(turned * (Vector3.UP if v[1] > 0.0 else Vector3.DOWN))
				foot.set_uv(Vector2.ZERO)
				foot.add_vertex(Vector3(0.0, long, 0.0) + turned * (v[0] * 0.20 + Vector3.UP * v[1])))


## Outline of a nozzle, from the exit upwards.
func _bell(bell: float, exit: float, throat: float) -> Array:
	# Contour after Rao: a parabola that opens steeply behind the throat and is almost straight at the
	# exit, so that the exhaust leaves in parallel. From the exit upwards.
	var steep := tan(deg_to_rad(50.0))
	var flat := tan(deg_to_rad(8.0))
	var corner := (exit - throat - bell * flat) / (steep - flat) # Where both tangents meet, from the throat.
	var outline := []
	for i in 17:
		var t := 1.0 - i / 16.0
		var down := 2.0 * (1.0 - t) * t * corner + t * t * bell
		var wide := (1.0 - t) * (1.0 - t) * throat + 2.0 * (1.0 - t) * t * (throat + corner * steep) + t * t * exit
		outline.append([bell - down, wide])
	return outline


func _engine(name: String, height: float, exit: float, throat: float, plate := 0.84) -> void:
	var bell := height * 0.62
	var outline := _bell(bell, exit, throat)
	var inside := []
	for i in 17:
		inside.append([outline[16 - i][0], outline[16 - i][1] - 0.018])
	_store(name, [
		["bell", outline],
		["dark", inside],
		["metal", [[0.0, exit - 0.018], [0.0, exit], [0.02, exit + 0.014], [0.05, exit + 0.004]]],
		["metal", [[bell, throat], [bell + 0.06, throat * 1.5], [height - 0.16, throat * 1.6], [height - 0.12, throat * 1.2]]],
		["dark", [[height - 0.12, 0.0], [height - 0.12, plate * 0.83], [height - 0.02, plate], [height, plate], [height, 0.0]]],
	], func(by_paint: Dictionary) -> void:
		for i in 6:
			var a := TAU * (i + 0.5) / 6.0
			var r := throat * 1.6 + 0.10
			_box(_of(by_paint, "metal" if i % 2 else "orange"), Transform3D(Basis(Vector3.UP, -a), Vector3(cos(a) * r, height - 0.27, sin(a) * r)), Vector3(0.10, 0.22, 0.10))
			_box(_of(by_paint, "metal"), Transform3D(Basis(Vector3.UP, -a) * Basis(Vector3.BACK, 0.5), Vector3(cos(a) * (r + 0.02), bell + 0.02, sin(a) * (r + 0.02))), Vector3(0.03, 0.34, 0.03)))


## Points along +X; the hull is at x = 0. The flat side faces +Z.
## A reactor heats the gas: long, heavy, with a wide nozzle.
func _engine_space() -> void:
	const HEIGHT := 2.0
	const BELL := 1.02
	var outline := _bell(BELL, 0.84, 0.10)
	var inside := []
	for i in outline.size():
		var point: Array = outline[outline.size() - 1 - i]
		inside.append([point[0], point[1] - 0.018])
	_store("engine_space", [
		["bell", outline],
		["dark", inside],
		["metal", [[0.0, 0.822], [0.0, 0.84], [0.02, 0.854], [0.05, 0.842]]],
		["metal", [[0.42, _wide_at(outline, 0.42) - 0.01], [0.43, _wide_at(outline, 0.43) + 0.022], [0.47, _wide_at(outline, 0.47) + 0.022], [0.48, _wide_at(outline, 0.48) - 0.01]]],
		["metal", [[BELL, 0.10], [BELL + 0.05, 0.17], [BELL + 0.12, 0.38]]],
		["white", [[BELL + 0.12, 0.38], [BELL + 0.16, 0.43], [BELL + 0.60, 0.43]]],
		["orange", [[BELL + 0.60, 0.432], [BELL + 0.68, 0.432]]],
		["metal", [[BELL + 0.68, 0.43], [BELL + 0.74, 0.36], [HEIGHT - 0.12, 0.30]]],
		["dark", [[HEIGHT - 0.12, 0.0], [HEIGHT - 0.12, 0.70], [HEIGHT - 0.02, 0.84], [HEIGHT, 0.84], [HEIGHT, 0.0]]],
	], func(by_paint: Dictionary) -> void:
		for i in 12:
			# Rods around the reactor.
			var a := TAU * i / 12.0
			_box(_of(by_paint, "dark" if i % 3 else "orange"), Transform3D(Basis(Vector3.UP, -a), Vector3(cos(a) * 0.445, BELL + 0.38, sin(a) * 0.445)), Vector3(0.03, 0.40, 0.07))
		for i in 6:
			var a := TAU * (i + 0.5) / 6.0
			_box(_of(by_paint, "metal"), Transform3D(Basis(Vector3.UP, -a) * Basis(Vector3.BACK, 0.30), Vector3(cos(a) * 0.50, HEIGHT - 0.24, sin(a) * 0.50)), Vector3(0.045, 0.36, 0.045))
		for i in 3:
			var a := TAU * i / 3.0
			_box(_of(by_paint, "metal"), Transform3D(Basis(Vector3.UP, -a), Vector3(cos(a) * 0.50, BELL + 0.10, sin(a) * 0.50)), Vector3(0.16, 0.26, 0.16))
			_box(_of(by_paint, "white"), Transform3D(Basis(Vector3.UP, -a) * Basis(Vector3.BACK, 0.42), Vector3(cos(a) * 0.36, BELL - 0.10, sin(a) * 0.36)), Vector3(0.05, 0.34, 0.05)))


func _wide_at(outline: Array, y: float) -> float:
	for i in range(1, outline.size()):
		if outline[i][0] >= y:
			var share: float = (y - outline[i - 1][0]) / (outline[i][0] - outline[i - 1][0])
			return lerpf(outline[i - 1][1], outline[i][1], share)
	return outline[-1][1]


## Beds for three, a kitchen, and lettuce behind the long window.
func _crew_quarters() -> void:
	_paint("leaves", Color(0.24, 0.62, 0.20), 0.0, 0.7, false, 0.5)
	const R := 1.25
	const HEIGHT := 3.2
	var wall := func(y: float) -> float: return R + (0.05 if y > 1.75 and y < 2.65 else 0.0)
	_store("crew_quarters", [
		["metal", [[0.0, 0.0], [0.0, R - 0.05], [0.05, R - 0.02], [0.12, R]]],
		["orange", [[0.12, R], [0.30, R]]],
		["white", [[0.30, R], [1.70, R]]],
		["metal", [[1.70, R], [1.75, R + 0.05]]],
		["white", [[1.75, R + 0.05], [2.65, R + 0.05]]],
		["metal", [[2.65, R + 0.05], [2.70, R]]],
		["white", [[2.70, R], [2.90, R]]],
		["dark", [[2.90, R], [3.08, R]]],
		["metal", [[3.08, R], [3.15, R - 0.02], [3.20, R - 0.05], [3.20, 0.0]]],
	], func(by_paint: Dictionary) -> void:
		# Portholes of the cabins.
		for i in 10:
			var a := TAU * (i + 0.5) / 10.0
			_plate(_of(by_paint, "metal"), a, 2.20, 0.36, 0.42, wall, 0.014, 0.6)
			_plate(_of(by_paint, "glass" if i % 5 else "lamp"), a, 2.20, 0.26, 0.32, wall, 0.024, 0.6)
		for side in 2:
			var a := side * PI
			# The greenhouse.
			_plate(_of(by_paint, "metal"), a, 1.05, 1.30, 0.62, wall, 0.010, 0.25)
			_plate(_of(by_paint, "glass"), a, 1.05, 1.20, 0.52, wall, 0.020, 0.25)
			for k in 7:
				var b := a + (k - 3) * 0.125
				_plate(_of(by_paint, "leaves"), b, 0.95 + 0.05 * (k % 2), 0.13, 0.22 + 0.08 * (k % 3), wall, 0.030, 1.0)
			# Radiators against the wall.
			var c := a + PI / 2.0
			_plate(_of(by_paint, "wall"), c, 1.02, 1.05, 0.92, wall, 0.035, 0.06)
			for k in 5:
				_plate(_of(by_paint, "metal"), c, 0.66 + 0.18 * k, 0.95, 0.03, wall, 0.045, 0.1)
		# Handrails.
		for i in 4:
			var a := TAU * (i + 0.5) / 4.0
			_box(_of(by_paint, "orange"), Transform3D(Basis(Vector3.UP, -a), Vector3(cos(a) * (R + 0.07), 1.05, sin(a) * (R + 0.07))), Vector3(0.03, 1.0, 0.03))
			for y: float in [0.58, 1.05, 1.52]:
				_box(_of(by_paint, "orange"), Transform3D(Basis(Vector3.UP, -a), Vector3(cos(a) * (R + 0.03), y, sin(a) * (R + 0.03))), Vector3(0.08, 0.03, 0.03)))


## Thin walls in golden foil, held by a cage.
func _tank_space() -> void:
	_paint("foil", Color(0.95, 0.70, 0.28), 0.75, 0.30)
	const R := 1.25
	const HEIGHT := 2.2
	var folds := []
	# The foil is not smooth: small waves between the rings.
	for i in 25:
		var y := 0.22 + (HEIGHT - 0.44) * i / 24.0
		folds.append([y, R - 0.09 + (0.018 if i % 2 else 0.0)])
	_store("tank_space", [
		["metal", [[0.0, 0.0], [0.0, R - 0.05], [0.05, R - 0.02], [0.12, R], [0.20, R], [0.22, R - 0.09]]],
		["foil", folds],
		["metal", [[HEIGHT - 0.22, R - 0.09], [HEIGHT - 0.20, R], [HEIGHT - 0.12, R], [HEIGHT - 0.05, R - 0.02], [HEIGHT, R - 0.05], [HEIGHT, 0.0]]],
		["dark", [[HEIGHT * 0.5 - 0.06, R - 0.075], [HEIGHT * 0.5 - 0.05, R - 0.02], [HEIGHT * 0.5 + 0.05, R - 0.02], [HEIGHT * 0.5 + 0.06, R - 0.075]]],
	], func(by_paint: Dictionary) -> void:
		for i in 8:
			var a := TAU * (i + 0.5) / 8.0
			_box(_of(by_paint, "metal"), Transform3D(Basis(Vector3.UP, -a), Vector3(cos(a) * (R - 0.045), HEIGHT * 0.5, sin(a) * (R - 0.045))), Vector3(0.05, HEIGHT - 0.3, 0.05))
		_box(_of(by_paint, "white"), Transform3D(Basis(), Vector3(0.0, HEIGHT * 0.5, R + 0.01)), Vector3(0.16, HEIGHT - 0.24, 0.10)))


func _fin() -> void:
	var outline := PackedVector2Array([Vector2(-0.03, 0.0), Vector2(0.80, -0.32), Vector2(0.86, 0.10), Vector2(0.42, 1.02), Vector2(-0.03, 1.22)])
	var by_paint := {"white": _tool(), "orange": _tool()}
	var middle := Vector2(0.36, 0.42)
	var thick := func(p: Vector2) -> float: return lerpf(0.055, 0.018, clampf(p.x / 0.86, 0.0, 1.0))
	for i in outline.size():
		var a := outline[i]
		var b := outline[(i + 1) % outline.size()]
		for side: float in [-1.0, 1.0]:
			var order := [middle, a, b] if side < 0.0 else [middle, b, a]
			for p: Vector2 in order:
				by_paint["white"].set_normal(Vector3(0, 0, side))
				by_paint["white"].set_uv(p)
				by_paint["white"].add_vertex(Vector3(p.x, p.y, side * (thick.call(p) if p != middle else 0.045)))
		var out := Vector3(b.y - a.y, a.x - b.x, 0.0).normalized()
		var corners := [Vector3(a.x, a.y, -thick.call(a)), Vector3(b.x, b.y, -thick.call(b)), Vector3(b.x, b.y, thick.call(b)), Vector3(a.x, a.y, thick.call(a))]
		for index: int in [0, 1, 2, 0, 2, 3]:
			by_paint["orange"].set_normal(out)
			by_paint["orange"].set_uv(Vector2.ZERO)
			by_paint["orange"].add_vertex(corners[index])
	var mesh := ArrayMesh.new()
	for paint: String in by_paint:
		by_paint[paint].commit(mesh)
		mesh.surface_set_material(mesh.get_surface_count() - 1, paints[paint])
	ResourceSaver.save(mesh, FOLDER + "fin.res", ResourceSaver.FLAG_COMPRESS)


# --- Launch pad

func _pad() -> void:
	var concrete := StandardMaterial3D.new()
	concrete.albedo_texture = load("res://parts/models/concrete.png") if ResourceLoader.exists("res://parts/models/concrete.png") else null
	concrete.albedo_color = Color(0.55, 0.54, 0.51)
	concrete.roughness = 0.95
	ResourceSaver.save(concrete, FOLDER + "paint_concrete.tres")
	paints["concrete"] = load(FOLDER + "paint_concrete.tres")
	_store("pad", [
		["concrete", [[-3.0, 14.6], [0.0, 13.6], [0.45, 13.2], [0.50, 13.1], [0.50, 1.25]]],
		["dark", [[0.50, 1.25], [0.20, 1.20], [0.20, 0.0]]],
		["orange", [[0.505, 12.2], [0.512, 12.2], [0.512, 11.8], [0.505, 11.8]]],
	], func(by_paint: Dictionary) -> void:
		# Four holders on which the rocket stands.
		for i in 4:
			var a := i * PI / 2.0
			_box(_of(by_paint, "metal"), Transform3D(Basis(Vector3.UP, -a), Vector3(cos(a) * 1.05, 1.15, sin(a) * 1.05)), Vector3(0.45, 1.4, 0.22))
		# Ramp.
		_box(_of(by_paint, "concrete"), Transform3D(Basis(Vector3.RIGHT, 0.13), Vector3(0.0, -0.18, 15.4)), Vector3(5.0, 0.5, 7.5)))
	_tower_segment()
	_tower_arm()
	_hangar()


const TOWER_STEP := 2.05

## One floor of the launch tower; the game puts them on top of each other.
func _tower_segment() -> void:
	_store("tower_segment", [], func(by_paint: Dictionary) -> void:
		for x: float in [-0.9, 0.9]:
			for z: float in [-0.9, 0.9]:
				_box(_of(by_paint, "orange"), Transform3D(Basis(), Vector3(x, TOWER_STEP / 2.0, z)), Vector3(0.14, TOWER_STEP, 0.14))
		for side in 4:
			var turn := Basis(Vector3.UP, side * PI / 2.0)
			_box(_of(by_paint, "orange"), Transform3D(turn, turn * Vector3(0.0, 0.0, 0.9) + Vector3.UP * 0.05), Vector3(1.8, 0.09, 0.09))
			_box(_of(by_paint, "metal"), Transform3D(turn * Basis(Vector3.BACK, 0.85 if side % 2 else -0.85), turn * Vector3(0.0, 0.0, 0.9) + Vector3.UP * 1.05), Vector3(0.05, 2.65, 0.05))
		_box(_of(by_paint, "dark"), Transform3D(Basis(), Vector3(0.0, 0.1, 0.0)), Vector3(1.75, 0.05, 1.75)))


## Bridge to the hatch, towards -Z.
func _tower_arm() -> void:
	_store("tower_arm", [], func(by_paint: Dictionary) -> void:
		_box(_of(by_paint, "dark"), Transform3D(Basis(), Vector3(0.0, 0.0, -1.9)), Vector3(0.9, 0.08, 2.2))
		for x: float in [-0.45, 0.45]:
			_box(_of(by_paint, "orange"), Transform3D(Basis(), Vector3(x, 0.6, -1.9)), Vector3(0.05, 0.05, 2.2))
			for k in 4:
				_box(_of(by_paint, "orange"), Transform3D(Basis(), Vector3(x, 0.3, -0.9 - k * 0.68)), Vector3(0.05, 0.62, 0.05)))


## The hall in which rockets are built. The origin is the middle of the floor, the door looks to -Z.
func _hangar() -> void:
	var w := 13.0 # Half of the inner width and depth.
	var h := 30.0
	var door := 8.5
	var door_high := 26.0
	_store("hangar", [
		["orange", [[0.155, 4.0], [0.165, 4.0], [0.165, 3.7], [0.155, 3.7]]],
		["orange", [[0.155, 1.0], [0.165, 1.0], [0.165, 0.85], [0.155, 0.85]]],
	], func(p: Dictionary) -> void:
		var box := func(paint: String, x: float, y: float, z: float, sx: float, sy: float, sz: float) -> void:
			_box(_of(p, paint), Transform3D(Basis(), Vector3(x, y, z)), Vector3(sx, sy, sz))
		box.call("concrete", 0.0, 0.0, 0.0, 2.0 * w + 2.4, 0.3, 2.0 * w + 2.4)
		for side: float in [-1.0, 1.0]:
			# Side walls with a band of windows.
			box.call("wall", side * (w + 0.2), 9.0, 0.0, 0.4, 18.0, 2.0 * w + 0.8)
			box.call("pane", side * (w + 0.2), 20.5, 0.0, 0.08, 5.0, 2.0 * w)
			box.call("wall", side * (w + 0.2), 26.5, 0.0, 0.4, 7.0, 2.0 * w + 0.8)
			for k in 9:
				box.call("steel", side * (w + 0.2), 20.5, -w + k * w / 4.0, 0.3, 5.0, 0.12)
			# Front beside the door.
			box.call("wall", side * (door + (w - door + 0.4) * 0.5), h * 0.5, -w - 0.2, w - door + 0.4, h, 0.4)
			box.call("orange", side * door, door_high * 0.5, -w - 0.2, 0.5, door_high, 0.7)
			# Doors, pushed aside.
			box.call("wall", side * (door + 4.4), door_high * 0.5, -w - 0.75, 8.6, door_high - 0.4, 0.3)
			for k in 6:
				box.call("steel", side * (door + 4.4), 2.2 + k * 4.4, -w - 0.95, 8.6, 0.25, 0.16)
			# Pillars and what stands on the floor.
			for k in 5:
				var z := -w + 0.6 + k * (2.0 * w - 1.2) / 4.0
				box.call("steel", side * (w - 0.3), h * 0.5, z, 0.45, h, 0.45)
				box.call("orange", side * (w - 0.3), 1.2, z, 0.5, 1.8, 0.5)
			for floor_ in 3:
				var y := 6.5 + floor_ * 6.5
				box.call("steel", side * (w - 1.2), y, 0.0, 2.0, 0.15, 2.0 * w)
				for rail: float in [0.55, 1.05]:
					box.call("orange", side * (w - 2.2), y + rail, 0.0, 0.05, 0.05, 2.0 * w)
				for k in 14:
					box.call("orange", side * (w - 2.2), y + 0.55, -w + 0.4 + k * (2.0 * w - 0.8) / 13.0, 0.05, 1.05, 0.05)
			# Rails of the crane.
			box.call("orange", side * (w - 0.9), 27.6, 0.0, 0.4, 0.5, 2.0 * w)
		box.call("wall", 0.0, h * 0.5, w + 0.2, 2.0 * w + 0.8, h, 0.4)
		box.call("wall", 0.0, (door_high + h) * 0.5, -w - 0.2, 2.0 * door, h - door_high, 0.4)
		box.call("orange", 0.0, door_high, -w - 0.2, 2.0 * door + 0.5, 0.5, 0.7)
		box.call("steel", 0.0, h + 0.2, 0.0, 2.0 * w + 2.0, 0.4, 2.0 * w + 2.0)
		# Bands around the outside.
		for y: float in [28.6]:
			box.call("orange", 0.0, y, w + 0.45, 2.0 * w + 1.0, 0.8, 0.1)
			for side: float in [-1.0, 1.0]:
				box.call("orange", side * (w + 0.45), y, 0.0, 0.1, 0.8, 2.0 * w + 1.0)
		# Roof beams with lamps.
		for k in 5:
			var z := -w + 2.6 + k * (2.0 * w - 5.2) / 4.0
			box.call("steel", 0.0, h - 0.5, z, 2.0 * w, 0.7, 0.3)
			for x: float in [-8.0, 0.0, 8.0]:
				if k != 2 or x != 0.0:
					box.call("lamp", x, h - 0.95, z, 2.6, 0.08, 0.5)
		# Crane above the middle.
		box.call("orange", 0.0, 27.9, 0.0, 2.0 * w - 1.6, 0.8, 1.1)
		box.call("steel", 0.0, 27.3, 0.0, 1.8, 0.7, 1.5)
		# Work benches, shelves and boxes along the back wall.
		for x: float in [-9.0, -5.5, 5.5, 9.0]:
			box.call("blue", x, 0.62, w - 0.9, 2.8, 0.95, 0.9)
			box.call("metal", x, 1.13, w - 0.9, 2.9, 0.07, 1.0)
			for y: float in [2.0, 2.8, 3.6]:
				box.call("steel", x, y, w - 0.5, 2.8, 0.06, 0.7)
				for k in 4:
					box.call(["orange", "white", "blue", "metal"][(k + int(y * 3.0)) % 4], x - 1.0 + k * 0.66, y + 0.22, w - 0.5, 0.42, 0.38, 0.42)
		for spot: Array in [[-11.0, 3.0, 1.1], [-11.2, 4.4, 0.8], [10.9, -6.0, 1.2], [10.8, -4.5, 0.9], [11.0, -5.2, 0.7]]:
			box.call("orange" if spot[2] > 1.0 else "blue", spot[0], 0.15 + spot[2] * 0.5, spot[1], spot[2], spot[2], spot[2]))
	_store("road", [], func(p: Dictionary) -> void:
		_box(_of(p, "concrete"), Transform3D(Basis(), Vector3(0.0, 0.0, 0.0)), Vector3(7.0, 0.16, 68.0))
		for side: float in [-1.0, 1.0]:
			_box(_of(p, "orange"), Transform3D(Basis(), Vector3(side * 3.2, 0.085, 0.0)), Vector3(0.18, 0.02, 68.0)))
