extends SceneTree
## Builds the shapes of the first rocket and stores them in game/parts/models.
##
##     godot --headless --path game --script <full path>/tools/rocket_parts/make_parts.gd
##
## Bodies of revolution from an outline, plus a few flat things. Origin: middle of the lower end.

const FOLDER := "res://parts/models/"
const SIDES := 40

var paints := {}


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(FOLDER)
	_paint("white", Color(0.90, 0.90, 0.87), 0.0, 0.45)
	_paint("orange", Color(0.93, 0.40, 0.10), 0.0, 0.45)
	_paint("dark", Color(0.10, 0.105, 0.115), 0.2, 0.55)
	_paint("metal", Color(0.62, 0.63, 0.65), 0.9, 0.32)
	_paint("bell", Color(0.30, 0.27, 0.25), 0.85, 0.42)
	_paint("shield", Color(0.16, 0.11, 0.08), 0.0, 0.9)
	_paint("glass", Color(0.03, 0.05, 0.08), 0.3, 0.05)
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
	_interstage()
	_adapter()
	_leg()
	_engine("engine_small", 0.95, 0.50, 0.11)
	_engine("engine_large", 1.25, 0.66, 0.20)
	_engine("engine_wide", 1.25, 0.80, 0.25, 1.17)
	_fin()
	_pad()
	quit()


func _paint(name: String, color: Color, metallic: float, roughness: float, both_sides := false) -> void:
	var m := StandardMaterial3D.new()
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


func _ring(name: String, height: float) -> void:
	_store(name, [["dark", [[0.0, 0.0], [0.0, 0.90], [0.03, 0.915], [height - 0.03, 0.915], [height, 0.90], [height, 0.0]]]], func(by_paint: Dictionary) -> void:
		for i in 12:
			var a := TAU * i / 12.0
			_box(_of(by_paint, "metal"), Transform3D(Basis(Vector3.UP, -a), Vector3(cos(a) * 0.92, height * 0.5, sin(a) * 0.92)), Vector3(0.03, height * 0.5, 0.10)))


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


func _engine(name: String, height: float, exit: float, throat: float, plate := 0.84) -> void:
	var bell := height * 0.62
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
	_tower("tower", 13.0, 9.35)
	_tower("tower_tall", 17.1, 13.1)


func _tower(name: String, tall: float, arm: float) -> void:
	_store(name, [["dark", [[0.0, 0.0], [0.0, 0.05]]]], func(by_paint: Dictionary) -> void:
		var levels := int((tall - 0.6) / 2.05) + 1
		for x: float in [-0.9, 0.9]:
			for z: float in [-0.9, 0.9]:
				_box(_of(by_paint, "orange"), Transform3D(Basis(), Vector3(x, tall / 2.0, z)), Vector3(0.14, tall, 0.14))
		for level in levels:
			var y := 0.2 + level * 2.05
			for side in 4:
				var turn := Basis(Vector3.UP, side * PI / 2.0)
				_box(_of(by_paint, "orange"), Transform3D(turn, turn * Vector3(0.0, 0.0, 0.9) + Vector3.UP * y), Vector3(1.8, 0.09, 0.09))
				if level < levels - 1:
					_box(_of(by_paint, "metal"), Transform3D(turn * Basis(Vector3.BACK, 0.85 * (1.0 if level % 2 else -1.0)), turn * Vector3(0.0, 0.0, 0.9) + Vector3.UP * (y + 1.02)), Vector3(0.05, 2.65, 0.05))
			if level > 0:
				_box(_of(by_paint, "dark"), Transform3D(Basis(), Vector3(0.0, y + 0.06, 0.0)), Vector3(1.75, 0.05, 1.75))
		# The arm to the hatch.
		_box(_of(by_paint, "dark"), Transform3D(Basis(), Vector3(0.0, arm, -1.9)), Vector3(0.9, 0.08, 2.2))
		for x: float in [-0.45, 0.45]:
			_box(_of(by_paint, "orange"), Transform3D(Basis(), Vector3(x, arm + 0.6, -1.9)), Vector3(0.05, 0.05, 2.2))
			for k in 4:
				_box(_of(by_paint, "orange"), Transform3D(Basis(), Vector3(x, arm + 0.3, -0.9 - k * 0.68)), Vector3(0.05, 0.62, 0.05)))
