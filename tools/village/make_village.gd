extends SceneTree
## Builds the houses and the small things of a village, and the factories and power plants beside it, and stores them in
## game/world/villages/models.
##
##     godot --headless --path game --script <full path>/tools/village/make_village.gd
##
## The door looks to +Z, Y is up, the ground is at 0; foundations reach below it. The first surface uses the
## material house.tres. UV: m, for tiles and planks. UV2.x: one of [enum Paint]. UV2.y: random, for windows.

enum Paint {PLAIN, WALL, TILES, PLANKS, PANE, STONE, LAMP, ACCENT, HAY, STRIPES, METAL, CONCRETE, RED_LIGHT, SOLAR, RECEIVER, BULB, BAUBLE}

const FOLDER := "res://world/villages/models/"
const WHITE := Color(0.93, 0.92, 0.88)
const WOOD := Color(0.36, 0.25, 0.16)
const DARK := Color(0.12, 0.12, 0.13)
const STONE := Color(0.55, 0.53, 0.50)
const IRON := Color(0.16, 0.18, 0.20)
const BRICK := Color(0.55, 0.27, 0.20)
const GREEN := Color(0.22, 0.38, 0.14)
const SHEET := Color(0.80, 0.82, 0.84) ## Of a factory.
const STEEL := Color(0.52, 0.55, 0.58)
const CONCRETE := Color(0.70, 0.69, 0.66)
const RED := Color(0.75, 0.12, 0.08)

var _tool: SurfaceTool
var _detail: SurfaceTool
var _windows := 0


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(FOLDER))
	if "snowmen" not in OS.get_cmdline_user_args():
		_store("christmas_tree", _christmas_tree)
	if "tree" in OS.get_cmdline_user_args():
		quit()
		return
	_store("snowman", _snowman.bind(false))
	_store("snowman_cap", _snowman.bind(true))
	if "winter" in OS.get_cmdline_user_args() or "snowmen" in OS.get_cmdline_user_args():
		quit()
		return
	_store("cottage", _cottage)
	_store("long", _long)
	_store("tall", _tall)
	_store("corner", _corner)
	_store("barn", _barn)
	_store("shop", _shop)
	_store("mill", _mill)
	_store("sails", _sails)
	_store("lamp", _lamp)
	_store("bench", _bench)
	_store("well", _well)
	_store("sign", _sign)
	_store("fence", _fence)
	_store("bale", _bale)
	_store("cart", _cart)
	_store("hall", _hall)
	_store("office", _office)
	_store("silos", _silos)
	_store("container", _container)
	_store("truck", _truck)
	_store("mast", _mast)
	_store("nacelle", _nacelle)
	_store("rotor", _rotor)
	_store("solar_tower", _solar_tower)
	_store("tank", _tank)
	_store("generator", _generator)
	_store("cooler", _cooler)
	_store("mirror", _mirror)
	_store("cooling_tower", _cooling_tower)
	_store("reactor", _reactor)
	_store("turbine_hall", _turbine_hall)
	_store("annex", _annex)
	_store("stack", _stack)
	_store("transformer", _transformer)
	_store("pylon", _pylon)
	_store("barrier", _barrier)
	_store("floodlight", _floodlight)
	quit()


func _store(name: String, build: Callable) -> void:
	_tool = SurfaceTool.new()
	_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	_windows = 0
	build.call()
	_tool.index()
	_tool.generate_tangents()
	var mesh := _tool.commit()
	mesh.surface_set_material(0, load("res://world/villages/house.tres"))
	var triangles := mesh.surface_get_array_index_len(0) / 3
	if _detail:
		_detail.index()
		_detail.commit(mesh)
		triangles += mesh.surface_get_array_index_len(1) / 3
		_detail = null
	mesh.resource_name = name
	ResourceSaver.save(mesh, FOLDER + name + ".res", ResourceSaver.FLAG_COMPRESS)
	print("%s: %d triangles, %s" % [name, triangles, mesh.get_aabb()])


# --- Simple forms

## Corners in order, seen from outside against the clock.
## `normals`: for each corner, for something round. Otherwise the face is flat.
func _face(points: Array, uv: Array, paint: Paint, color: Color, number := 0.0, normals := []) -> void:
	var normal: Vector3 = (points[1] - points[0]).cross(points[2] - points[0]).normalized()
	for k in range(1, points.size() - 1):
		for i: int in [0, k + 1, k]: # Godot expects the other direction.
			_tool.set_color(color)
			_tool.set_normal(normal if normals.is_empty() else normals[i])
			_tool.set_uv(uv[i])
			_tool.set_uv2(Vector2(paint, number))
			_tool.add_vertex(points[i])


func _box(at: Vector3, size: Vector3, paint: Paint, color := Color.WHITE, turn := Basis()) -> void:
	var h := size * 0.5
	for side: Array in [[Vector3.RIGHT, Vector3.FORWARD], [Vector3.LEFT, Vector3.BACK], [Vector3.BACK, Vector3.RIGHT], [Vector3.FORWARD, Vector3.LEFT], [Vector3.UP, Vector3.RIGHT], [Vector3.DOWN, Vector3.RIGHT]]:
		var n: Vector3 = side[0]
		var u: Vector3 = side[1]
		var v := n.cross(u)
		var middle := n * absf(h.dot(n.abs()))
		var a := u * h.dot(u.abs())
		var b := v * h.dot(v.abs())
		var points: Array = [middle - a - b, middle + a - b, middle + a + b, middle - a + b]
		var uv: Array = points.map(func(p: Vector3) -> Vector2: return Vector2((p + at).dot(u), (p + at).dot(v)))
		if paint == Paint.PLANKS and size.x > size.y * 2.0 and absf(u.x) > 0.5:
			uv = uv.map(func(p: Vector2) -> Vector2: return Vector2(p.y, p.x)) # Along the beam.
		_face(points.map(func(p: Vector3) -> Vector3: return at + turn * p), uv, paint, color)


## Turned around an upright axis: [radius, height] from below. `sides`: corners.
func _turned(at: Vector3, outline: Array, sides: int, paint: Paint, color := Color.WHITE, turn := Basis(), closed := true) -> void:
	for k in sides:
		var a := TAU * k / sides
		var b := TAU * (k + 1) / sides
		for i in outline.size() - 1:
			var low: Array = outline[i]
			var high: Array = outline[i + 1]
			var points: Array = [Vector3(sin(a) * low[0], low[1], cos(a) * low[0]), Vector3(sin(b) * low[0], low[1], cos(b) * low[0]),
				Vector3(sin(b) * high[0], high[1], cos(b) * high[0]), Vector3(sin(a) * high[0], high[1], cos(a) * high[0])]
			var uv: Array = [Vector2(a * low[0], low[1]), Vector2(b * low[0], low[1]), Vector2(b * high[0], high[1]), Vector2(a * high[0], high[1])]
			var normals: Array = []
			if sides >= 14:
				var out := Vector2(high[1] - low[1], low[0] - high[0]).normalized()
				for angle: float in [a, b, b, a]:
					normals.append(turn * Vector3(sin(angle) * out.x, out.y, cos(angle) * out.x))
			for list: Array in [points, uv, normals]:
				if not list.is_empty():
					if low[0] < 0.001:
						list.remove_at(1)
					elif high[0] < 0.001:
						list.remove_at(3)
			var phase := 1.0 + fposmod(at.dot(Vector3(1.37, 3.1, 0.72)), TAU) if paint == Paint.BULB else 0.0
			_face(points.map(func(p: Vector3) -> Vector3: return at + turn * p), uv, paint, color, phase, normals)
	if closed and outline[-1][0] > 0.001:
		var top: Array = []
		var flat: Array = []
		for k in sides:
			var a := TAU * k / sides
			var p := Vector3(sin(a) * outline[-1][0], outline[-1][1], cos(a) * outline[-1][0])
			top.append(at + turn * p)
			flat.append(Vector2(p.x, p.z))
		_face(top, flat, paint, color)


# --- Parts of a house

## Walls with a gable at both ends of the x axis, on a foundation, and two sides of a roof.
func _body(at: Vector3, half: Vector2, high: float, roof: float, wall := Paint.WALL, color := Color.WHITE, turned := false, over := 0.45) -> void:
	var turn := Basis(Vector3.UP, PI * 0.5) if turned else Basis()
	_box(at + Vector3(0.0, -0.55, 0.0), Vector3(half.x * 2.0 + 0.16, 1.5, half.y * 2.0 + 0.16), Paint.STONE, STONE, turn)
	var place := func(x: float, y: float, z: float) -> Vector3: return at + turn * Vector3(x, y, z)
	for side: float in [-1.0, 1.0]:
		var w := half.x
		var d := half.y
		# Front and back.
		_face([place.call(-side * w, 0.2, side * d), place.call(side * w, 0.2, side * d), place.call(side * w, high, side * d), place.call(-side * w, high, side * d)],
			[Vector2(-w, 0.2), Vector2(w, 0.2), Vector2(w, high), Vector2(-w, high)], wall, color)
		# The ends, with the gable.
		_face([place.call(side * w, 0.2, side * d), place.call(side * w, 0.2, -side * d), place.call(side * w, high, -side * d), place.call(side * w, high + roof, 0.0), place.call(side * w, high, side * d)],
			[Vector2(-d, 0.2), Vector2(d, 0.2), Vector2(d, high), Vector2(0.0, high + roof), Vector2(-d, high)], wall, color)
		# One side of the roof: a slab.
		var slope := Vector2(d, roof).normalized()
		var long := Vector2(d, roof).length() + over
		var eaves := Vector3(0.0, high + roof - slope.y * long, side * slope.x * long)
		var ridge := Vector3(0.0, high + roof, 0.0)
		var thick := Vector3(0.0, slope.x, side * slope.y) * 0.16
		var wide := w + over * 0.8
		var x := Vector3(wide * side, 0.0, 0.0)
		var corner := func(p: Vector3) -> Vector3: return at + turn * p
		_face([eaves - x + thick, eaves + x + thick, ridge + x + thick, ridge - x + thick].map(corner), [Vector2(-wide, 0.0), Vector2(wide, 0.0), Vector2(wide, long), Vector2(-wide, long)], Paint.TILES, Color.WHITE)
		_face([eaves + x, eaves - x, ridge - x, ridge + x].map(corner), [Vector2(0.0, 0.0), Vector2(0.0, wide), Vector2(long, wide), Vector2(long, 0.0)], Paint.PLANKS, WOOD.lightened(0.15))
		_face([eaves - x, eaves + x, eaves + x + thick, eaves - x + thick].map(corner), [Vector2(0.0, 0.0), Vector2(0.0, 1.0), Vector2(0.16, 1.0), Vector2(0.16, 0.0)], Paint.PLANKS, WOOD)
		_face([eaves + x, ridge + x, ridge + x + thick, eaves + x + thick].map(corner), [Vector2(0.0, 0.0), Vector2(0.0, long), Vector2(0.16, long), Vector2(0.16, 0.0)], Paint.PLANKS, WOOD)
		_face([ridge - x, eaves - x, eaves - x + thick, ridge - x + thick].map(corner), [Vector2(0.0, 0.0), Vector2(0.0, long), Vector2(0.16, long), Vector2(0.16, 0.0)], Paint.PLANKS, WOOD)
	_box(at + Vector3(0.0, high + roof + 0.17, 0.0), Vector3(half.x * 2.0 + over * 1.6 + 0.04, 0.14, 0.3), Paint.PLAIN, BRICK.darkened(0.25), turn)


## In a wall whose outside looks to `out`. `at`: the middle of the pane.
func _window(at: Vector3, out: Vector3, size := Vector2(0.85, 1.05), shutters := true, flowers := false) -> void:
	var turn := Basis(Vector3.UP, atan2(out.x, out.z))
	_windows += 1
	var h := size * 0.5
	var pane := [Vector3(-h.x, -h.y, 0.035), Vector3(h.x, -h.y, 0.035), Vector3(h.x, h.y, 0.035), Vector3(-h.x, h.y, 0.035)]
	_face(pane.map(func(p: Vector3) -> Vector3: return at + turn * p), [Vector2(-h.x, -h.y), Vector2(h.x, -h.y), Vector2(h.x, h.y), Vector2(-h.x, h.y)], Paint.PANE, DARK, fposmod(_windows * 0.618034, 1.0))
	var box := func(p: Vector3, s: Vector3, paint: Paint, color: Color) -> void: _box(at + turn * p, s, paint, color, turn)
	for side: float in [-1.0, 1.0]:
		box.call(Vector3(side * (h.x + 0.04), 0.0, 0.05), Vector3(0.09, size.y + 0.17, 0.1), Paint.PLAIN, WHITE)
		if shutters:
			box.call(Vector3(side * (h.x + 0.32), 0.0, 0.03), Vector3(0.44, size.y + 0.1, 0.05), Paint.ACCENT, Color.WHITE)
	box.call(Vector3(0.0, h.y + 0.04, 0.05), Vector3(size.x, 0.09, 0.1), Paint.PLAIN, WHITE)
	box.call(Vector3(0.0, -h.y - 0.05, 0.09), Vector3(size.x + 0.24, 0.08, 0.2), Paint.PLAIN, WHITE)
	box.call(Vector3(0.0, 0.0, 0.05), Vector3(0.045, size.y, 0.05), Paint.PLAIN, WHITE)
	box.call(Vector3(0.0, h.y * 0.3, 0.05), Vector3(size.x, 0.045, 0.05), Paint.PLAIN, WHITE)
	if flowers:
		box.call(Vector3(0.0, -h.y - 0.02, 0.26), Vector3(size.x, 0.18, 0.2), Paint.PLANKS, WOOD)
		for k in 7:
			var color: Color = [Color(0.85, 0.12, 0.16), Color(0.95, 0.75, 0.15), Color(0.88, 0.35, 0.6), Color(0.95, 0.95, 0.95)][(k * 3 + _windows) % 4]
			var x := -h.x + 0.08 + k * (size.x - 0.16) / 6.0
			box.call(Vector3(x, -h.y + 0.12, 0.26 + 0.05 * (k % 2)), Vector3(0.12, 0.14, 0.14), Paint.PLAIN, GREEN)
			box.call(Vector3(x, -h.y + 0.22, 0.28 + 0.05 * (k % 2)), Vector3(0.09, 0.08, 0.09), Paint.PLAIN, color)


func _door(at: Vector3, size := Vector2(0.95, 1.75), lamp := true) -> void:
	_box(at + Vector3(0.0, size.y * 0.5, 0.03), Vector3(size.x, size.y, 0.08), Paint.ACCENT)
	for side: float in [-1.0, 1.0]:
		_box(at + Vector3(side * (size.x * 0.5 + 0.06), size.y * 0.5, 0.05), Vector3(0.12, size.y + 0.02, 0.14), Paint.PLAIN, WHITE)
	_box(at + Vector3(0.0, size.y + 0.06, 0.05), Vector3(size.x + 0.24, 0.12, 0.14), Paint.PLAIN, WHITE)
	_box(at + Vector3(size.x * 0.34, size.y * 0.48, 0.1), Vector3(0.06, 0.06, 0.06), Paint.PLAIN, Color(0.8, 0.65, 0.25))
	_windows += 1
	var h := Vector2(size.x * 0.26, 0.2)
	var y := size.y * 0.78
	_face([at + Vector3(-h.x, y - h.y, 0.08), at + Vector3(h.x, y - h.y, 0.08), at + Vector3(h.x, y + h.y, 0.08), at + Vector3(-h.x, y + h.y, 0.08)],
		[Vector2(-h.x, -h.y), Vector2(h.x, -h.y), h, Vector2(-h.x, h.y)], Paint.PANE, DARK, 0.1)
	# Steps down to the ground.
	_box(at + Vector3(0.0, -0.13, 0.5), Vector3(size.x + 0.7, 0.24, 0.9), Paint.STONE, STONE)
	_box(at + Vector3(0.0, -0.45, 0.72), Vector3(size.x + 1.1, 0.54, 1.3), Paint.STONE, STONE)
	if lamp:
		var place := at + Vector3(size.x * 0.5 + 0.42, size.y * 0.92, 0.16)
		_box(place, Vector3(0.14, 0.2, 0.14), Paint.LAMP)
		_box(place + Vector3(0.0, 0.13, -0.03), Vector3(0.2, 0.05, 0.24), Paint.PLAIN, IRON)


func _chimney(at: Vector3, high: float) -> void:
	_box(at + Vector3(0.0, high * 0.5, 0.0), Vector3(0.62, high, 0.62), Paint.STONE, BRICK)
	_box(at + Vector3(0.0, high + 0.05, 0.0), Vector3(0.76, 0.1, 0.76), Paint.STONE, STONE)
	for side: float in [-1.0, 1.0]:
		_box(at + Vector3(side * 0.15, high + 0.2, 0.0), Vector3(0.2, 0.22, 0.2), Paint.PLAIN, BRICK.darkened(0.2))


## Corner posts and beams.
func _timber(half: Vector2, low: float, high: float) -> void:
	for x: float in [-1.0, 1.0]:
		for z: float in [-1.0, 1.0]:
			_box(Vector3(x * half.x, (low + high) * 0.5, z * half.y), Vector3(0.2, high - low, 0.2), Paint.PLANKS, WOOD)
	for z: float in [-1.0, 1.0]:
		for y: float in [low, high - 0.08]:
			_box(Vector3(0.0, y, z * half.y), Vector3(half.x * 2.0, 0.18, 0.16), Paint.PLANKS, WOOD)
		for x: float in [-1.0, 1.0]:
			_box(Vector3(x * half.x * 0.78, (low + high) * 0.5, z * half.y), Vector3(0.14, (high - low) * 1.12, 0.1), Paint.PLANKS, WOOD, Basis(Vector3.BACK, x * 0.42))
			_box(Vector3(x * half.x * 0.33, (low + high) * 0.5, z * half.y), Vector3(0.14, high - low, 0.1), Paint.PLANKS, WOOD)
	for x: float in [-1.0, 1.0]:
		for y: float in [low, high - 0.08]:
			_box(Vector3(x * half.x, y, 0.0), Vector3(0.16, 0.18, half.y * 2.0), Paint.PLANKS, WOOD)


# --- The houses. Footprints as in core/src/village.cpp

func _cottage() -> void:
	var half := Vector2(4.2, 3.4)
	_body(Vector3.ZERO, half, 2.75, 2.5)
	_door(Vector3(0.0, 0.2, half.y))
	for x: float in [-2.55, 2.55]:
		_window(Vector3(x, 1.55, half.y), Vector3.BACK, Vector2(0.95, 1.05), true, true)
		_window(Vector3(x * 0.8, 1.55, -half.y), Vector3.FORWARD)
	for side: float in [-1.0, 1.0]:
		_window(Vector3(side * half.x, 1.55, 0.6), Vector3.RIGHT * side)
		_window(Vector3(side * half.x, 3.7, 0.0), Vector3.RIGHT * side, Vector2(0.7, 0.75), false)
	_chimney(Vector3(-2.4, 3.6, -1.0), 2.2)


func _long() -> void:
	var half := Vector2(5.8, 3.4)
	_body(Vector3.ZERO, half, 2.7, 2.3)
	_door(Vector3(0.0, 0.2, half.y))
	# A small roof over the door.
	for side: float in [-1.0, 1.0]:
		_box(Vector3(side * 0.95, 1.15, half.y + 1.0), Vector3(0.12, 2.1, 0.12), Paint.PLANKS, WOOD)
		_box(Vector3(side * 0.52, 2.45, half.y + 0.55), Vector3(1.25, 0.1, 1.4), Paint.TILES, Color.WHITE, Basis(Vector3.BACK, -side * 0.5))
	for x: float in [-4.2, -2.2, 2.2, 4.2]:
		_window(Vector3(x, 1.5, half.y), Vector3.BACK, Vector2(0.8, 1.05), true, absf(x) < 3.0)
	for x: float in [-3.4, 0.0, 3.4]:
		_window(Vector3(x, 1.5, -half.y), Vector3.FORWARD)
	for side: float in [-1.0, 1.0]:
		_window(Vector3(side * half.x, 1.5, 0.0), Vector3.RIGHT * side)
		_window(Vector3(side * half.x, 3.5, 0.0), Vector3.RIGHT * side, Vector2(0.65, 0.7), false)
	_chimney(Vector3(3.4, 3.5, -0.9), 2.1)
	_chimney(Vector3(-3.9, 3.5, 0.9), 2.0)


func _tall() -> void:
	var half := Vector2(4.0, 3.8)
	_body(Vector3.ZERO, half, 5.1, 2.9)
	_timber(half, 2.75, 5.1)
	_door(Vector3(-1.2, 0.2, half.y))
	_window(Vector3(1.5, 1.55, half.y), Vector3.BACK, Vector2(1.3, 1.1), true, true)
	for x: float in [-2.1, 0.0, 2.1]:
		_window(Vector3(x, 3.9, half.y), Vector3.BACK, Vector2(0.75, 0.95), false, x == 0.0)
		_window(Vector3(x, 3.9, -half.y), Vector3.FORWARD, Vector2(0.75, 0.95), false)
	_window(Vector3(1.2, 1.55, -half.y), Vector3.FORWARD)
	for side: float in [-1.0, 1.0]:
		_window(Vector3(side * half.x, 1.55, 0.5), Vector3.RIGHT * side)
		_window(Vector3(side * half.x, 3.9, 0.0), Vector3.RIGHT * side, Vector2(0.8, 0.95), false)
		_window(Vector3(side * half.x, 6.0, 0.0), Vector3.RIGHT * side, Vector2(0.6, 0.7), false)
	_chimney(Vector3(2.4, 6.0, -1.1), 2.3)
	# Somebody here listens to satellites.
	var dish := Basis(Vector3.UP, 0.6) * Basis(Vector3.RIGHT, 0.9)
	_box(Vector3(-3.0, 7.4, 1.4), Vector3(0.08, 1.4, 0.08), Paint.PLAIN, IRON)
	_turned(Vector3(-3.0, 8.05, 1.5), [[0.0, 0.0], [0.32, 0.06], [0.55, 0.22]], 14, Paint.PLAIN, WHITE, dish, false)
	_turned(Vector3(-3.0, 8.05, 1.5), [[0.52, 0.23], [0.3, 0.09], [0.0, 0.03]], 14, Paint.PLAIN, WHITE, dish, false)
	_box(Vector3(-3.0, 8.05, 1.5) + dish * Vector3(0.0, 0.25, 0.0), Vector3(0.04, 0.5, 0.04), Paint.PLAIN, IRON, dish)


func _corner() -> void:
	_body(Vector3(0.0, 0.0, -1.2), Vector2(5.2, 3.4), 2.8, 2.4)
	_body(Vector3(-2.6, 0.0, 1.2), Vector2(3.2, 2.6), 2.8, 1.95, Paint.WALL, Color.WHITE, true)
	_door(Vector3(1.1, 0.2, 2.2))
	_window(Vector3(3.6, 1.55, 2.2), Vector3.BACK, Vector2(1.1, 1.05), true, true)
	_window(Vector3(-2.6, 1.55, 4.4), Vector3.BACK, Vector2(1.5, 1.1), true, true)
	_window(Vector3(-2.6, 3.4, 4.4), Vector3.BACK, Vector2(0.7, 0.75), false)
	for x: float in [-3.4, -0.6, 2.6]:
		_window(Vector3(x, 1.55, -4.6), Vector3.FORWARD)
	for side: float in [-1.0, 1.0]:
		_window(Vector3(side * 5.2, 1.55, -1.4), Vector3.RIGHT * side)
		_window(Vector3(side * 5.2, 3.6, -1.2), Vector3.RIGHT * side, Vector2(0.65, 0.7), false)
	_chimney(Vector3(1.6, 3.8, -2.0), 2.1)


func _barn() -> void:
	var half := Vector2(6.2, 4.2)
	var red := Color(0.46, 0.13, 0.10)
	_body(Vector3.ZERO, half, 3.9, 3.0, Paint.PLANKS, red)
	# Two doors with crosses.
	for side: float in [-1.0, 1.0]:
		_box(Vector3(side * 0.95, 1.5, half.y + 0.06), Vector3(1.86, 2.7, 0.1), Paint.PLANKS, red.darkened(0.25))
		for y: float in [0.25, 2.75]:
			_box(Vector3(side * 0.95, y, half.y + 0.13), Vector3(1.86, 0.18, 0.08), Paint.PLAIN, WHITE)
		for x: float in [0.1, 1.8]:
			_box(Vector3(side * x, 1.5, half.y + 0.13), Vector3(0.16, 2.6, 0.08), Paint.PLAIN, WHITE)
		_box(Vector3(side * 0.95, 1.5, half.y + 0.12), Vector3(0.15, 2.95, 0.07), Paint.PLAIN, WHITE, Basis(Vector3.BACK, -side * 0.6))
		_window(Vector3(side * 4.3, 2.2, half.y), Vector3.BACK, Vector2(0.8, 0.7), false)
		_box(Vector3(side * (half.x + 0.05), 4.6, 0.0), Vector3(0.08, 1.4, 1.2), Paint.PLANKS, red.darkened(0.3))
		for x: float in [-1.0, 1.0]:
			_box(Vector3(side * half.x, 2.0, x * half.y), Vector3(0.22, 3.8, 0.22), Paint.PLAIN, WHITE)
	_turned(Vector3(4.8, 0.0, half.y + 1.0), [[0.35, 0.0], [0.42, 0.45], [0.35, 0.9]], 10, Paint.PLANKS, WOOD)


func _shop() -> void:
	var half := Vector2(4.8, 3.8)
	_body(Vector3.ZERO, half, 5.0, 2.4)
	_door(Vector3(0.0, 0.2, half.y), Vector2(1.1, 1.85))
	for side: float in [-1.0, 1.0]:
		_window(Vector3(side * 2.7, 1.45, half.y), Vector3.BACK, Vector2(2.0, 1.5), false)
		_window(Vector3(side * half.x, 1.6, 0.0), Vector3.RIGHT * side)
		_window(Vector3(side * half.x, 4.0, 0.0), Vector3.RIGHT * side)
		_window(Vector3(side * 2.2, 1.6, -half.y), Vector3.FORWARD)
	# The awning over the windows.
	for side: float in [-1.0, 1.0]:
		_box(Vector3(side * 2.7, 2.62, half.y + 0.62), Vector3(2.7, 0.06, 1.35), Paint.STRIPES, WHITE, Basis(Vector3.RIGHT, 0.33))
		_box(Vector3(side * 2.7, 2.3, half.y + 1.25), Vector3(2.7, 0.22, 0.04), Paint.STRIPES, WHITE)
	for x: float in [-3.2, -1.1, 1.1, 3.2]:
		_window(Vector3(x, 4.05, half.y), Vector3.BACK, Vector2(0.8, 1.0), true, absf(x) < 2.0)
		_window(Vector3(x, 4.05, -half.y), Vector3.FORWARD, Vector2(0.8, 1.0))
	_box(Vector3(0.0, 3.05, half.y + 0.1), Vector3(4.2, 0.45, 0.12), Paint.ACCENT)
	_chimney(Vector3(-2.6, 5.6, -1.0), 2.2)
	# A weather vane, of course with a rocket.
	var top := Vector3(1.8, 7.5, 0.0)
	_box(top + Vector3(0.0, 0.45, 0.0), Vector3(0.05, 0.9, 0.05), Paint.PLAIN, IRON)
	var lies := Basis(Vector3.BACK, -PI * 0.5)
	_turned(top + Vector3(-0.35, 0.95, 0.0), [[0.05, 0.0], [0.1, 0.1], [0.1, 0.5], [0.0, 0.75]], 8, Paint.PLAIN, IRON, lies)
	for k in 3:
		_box(top + Vector3(-0.28, 0.95, 0.0) + Basis(Vector3.RIGHT, TAU * k / 3.0) * Vector3(0.0, 0.14, 0.0), Vector3(0.2, 0.16, 0.02), Paint.PLAIN, IRON, Basis(Vector3.RIGHT, TAU * k / 3.0))


func _mill() -> void:
	_turned(Vector3(0.0, -1.2, 0.0), [[3.5, 0.0], [3.5, 1.5]], 12, Paint.STONE, STONE)
	_turned(Vector3.ZERO, [[3.3, 0.3], [2.75, 4.5], [2.2, 9.6]], 12, Paint.PLAIN, WHITE)
	_turned(Vector3.ZERO, [[2.35, 9.5], [2.5, 9.9], [2.1, 11.2], [1.1, 12.3], [0.0, 12.7]], 12, Paint.TILES)
	# A gallery.
	_turned(Vector3.ZERO, [[2.7, 4.35], [3.55, 4.4], [3.55, 4.5], [2.7, 4.5]], 12, Paint.PLANKS, WOOD, Basis(), false)
	for k in 12:
		var way := Vector3(sin(TAU * (k + 0.5) / 12.0), 0.0, cos(TAU * (k + 0.5) / 12.0))
		var next := Vector3(sin(TAU * (k + 1.5) / 12.0), 0.0, cos(TAU * (k + 1.5) / 12.0))
		_box(way * 3.45 + Vector3.UP * 4.95, Vector3(0.09, 0.95, 0.09), Paint.PLANKS, WOOD)
		_box((way + next) * 1.725 + Vector3.UP * 5.35, Vector3((next - way).length() * 3.45, 0.08, 0.08), Paint.PLANKS, WOOD, Basis(Vector3.UP, TAU * (k + 1.0) / 12.0))
	_door(Vector3(0.0, 0.3, 3.12), Vector2(1.0, 1.8))
	_window(Vector3(0.0, 6.4, 2.48), Vector3.BACK, Vector2(0.6, 0.8), false)
	_window(Vector3(0.0, 3.2, -2.86), Vector3.FORWARD, Vector2(0.6, 0.8), false)
	for side: float in [-1.0, 1.0]:
		_window(Vector3(side * 2.86, 3.0, 0.0), Vector3.RIGHT * side, Vector2(0.6, 0.8), false)
		_window(Vector3(side * 2.38, 7.6, 0.0), Vector3.RIGHT * side, Vector2(0.55, 0.7), false)
	_box(Vector3(0.0, 10.3, 2.2), Vector3(0.5, 0.5, 1.4), Paint.PLANKS, WOOD)


## They turn around the z axis; their middle is the origin.
func _sails() -> void:
	_turned(Vector3(0.0, 0.0, -0.2), [[0.32, 0.0], [0.32, 0.45], [0.12, 0.7]], 10, Paint.PLANKS, WOOD, Basis(Vector3.RIGHT, PI * 0.5))
	for k in 4:
		var turn := Basis(Vector3.BACK, PI * 0.5 * k)
		_box(turn * Vector3(0.0, 3.4, 0.0), Vector3(0.16, 6.8, 0.14), Paint.PLANKS, WOOD, turn)
		for i in 9:
			_box(turn * Vector3(0.5, 1.5 + i * 0.64, 0.02), Vector3(1.25, 0.06, 0.05), Paint.PLANKS, WOOD, turn)
		_box(turn * Vector3(1.1, 4.05, 0.02), Vector3(0.07, 5.2, 0.05), Paint.PLANKS, WOOD, turn)
		_box(turn * Vector3(0.6, 4.05, 0.06), Vector3(0.92, 5.1, 0.02), Paint.PLAIN, Color(0.90, 0.86, 0.76), turn)


# --- Small things

func _ball(at: Vector3, radius: float, paint: Paint, color: Color, sides := 8) -> void:
	var profile := []
	var steps := sides / 2
	for k in steps + 1:
		var angle := PI * k / steps
		profile.append([radius * sin(angle), -radius * cos(angle)])
	_turned(at, profile, sides, paint, color)


func _twig(a: Vector3, b: Vector3, radius: float) -> void:
	_turned(a, [[radius, 0.0], [radius * 0.8, a.distance_to(b)]], 6, Paint.PLAIN, WOOD, Basis(Quaternion(Vector3.UP, a.direction_to(b))))


## Lumps follow the surface across the seam. Keep the front under the coal and carrot smooth.
func _snowball(at: Vector3, radius: float, number: int, squash: float) -> void:
	var noise := FastNoiseLite.new()
	noise.seed = number
	noise.frequency = 1.55
	noise.fractal_octaves = 2
	var sphere := SphereMesh.new()
	sphere.radial_segments = 24
	sphere.rings = 13
	var data := sphere.get_mesh_arrays()
	var indices: PackedInt32Array = data[Mesh.ARRAY_INDEX]
	var points: PackedVector3Array = []
	var normals: Dictionary[Vector3, Vector3] = {}
	for direction: Vector3 in data[Mesh.ARRAY_NORMAL]:
		var n := direction.snapped(Vector3.ONE * 0.00001)
		var free := 1.0 if at.y < 0.5 else 1.0 - smoothstep(0.55, 0.82, n.z)
		var p := n * radius * (1.0 + 0.135 * free * noise.get_noise_3dv(n))
		p.y *= squash
		points.append(p)
		normals[p] = Vector3.ZERO
	# Average adjacent face normals so the dents catch light without sharp edges.
	for k in range(0, indices.size(), 3):
		var a := points[indices[k]]
		var b := points[indices[k + 1]]
		var c := points[indices[k + 2]]
		var normal := (c - a).cross(b - a)
		for p: Vector3 in [a, b, c]:
			normals[p] += normal
	for index in indices:
		var p := points[index]
		_detail.set_normal(normals[p].normalized())
		_detail.add_vertex(at + p)


func _snowman(cap: bool) -> void:
	var snow := ShaderMaterial.new()
	snow.shader = load("res://addons/ignition/shaders/packed_snow.gdshader")
	_detail = SurfaceTool.new()
	_detail.begin(Mesh.PRIMITIVE_TRIANGLES)
	_detail.set_material(snow)
	var lean := 0.034 if cap else -0.029
	var head := Vector3(lean, 1.32, 0.025)
	var number := 47 if cap else 12
	_snowball(Vector3(-lean, 0.32, 0.0), 0.46, number, 0.90)
	_snowball(Vector3.UP * 0.90, 0.34, number + 1, 1.0)
	_snowball(head, 0.255, number + 2, 0.97)
	for side: float in [-1.0, 1.0]:
		_ball(head + Vector3(side * 0.09, 0.055, 0.226), 0.033, Paint.PLAIN, DARK)
		var elbow := Vector3(side * 0.52, 1.02, 0.0)
		var tip := Vector3(side * 0.78, 1.09 if cap and side < 0.0 else 1.31, 0.05)
		_twig(Vector3(side * 0.26, 0.94, 0.0), elbow, 0.031)
		_twig(elbow, tip, 0.025)
		_twig(elbow.lerp(tip, 0.57), tip + Vector3(0.08 * side, -0.14, 0.0), 0.016)
	for k in range(-2, 3):
		_ball(head + Vector3(k * 0.054, -0.11 + 0.009 * k * k, 0.224 - 0.003 * k * k), 0.019, Paint.PLAIN, DARK)
	_turned(head + Vector3.BACK * 0.21, [[0.057, 0.0], [0.041, 0.13], [0.007, 0.26]], 10, Paint.PLAIN, Color(1.0, 0.42, 0.045), Basis(Vector3.RIGHT, 1.49))
	for y: float in [-0.13, 0.0, 0.13]:
		_ball(Vector3(0.0, 0.90 + y, sqrt(0.34 * 0.34 - y * y)), 0.034, Paint.PLAIN, DARK)
	_turned(Vector3.UP * 1.1, [[0.24, -0.02], [0.30, 0.01], [0.27, 0.12], [0.19, 0.13]], 20, Paint.ACCENT)
	_box(Vector3(-0.16, 0.97, 0.29), Vector3(0.13, 0.41, 0.06), Paint.ACCENT, WHITE, Basis(Vector3.RIGHT, -0.19))
	var hat := head + Vector3.UP * 0.12
	var tilt := Basis(Vector3.BACK, -0.16 if cap else 0.13)
	if cap:
		_turned(hat, [[0.25, 0.0], [0.24, 0.08], [0.18, 0.18], [0.05, 0.24]], 18, Paint.ACCENT, WHITE, tilt)
		_turned(hat, [[0.26, -0.035], [0.26, 0.04]], 18, Paint.PLAIN, WHITE, tilt)
		_ball(hat + tilt * Vector3.UP * 0.26, 0.085, Paint.PLAIN, WHITE, 14)
	else:
		_turned(hat, [[0.0, 0.0], [0.32, 0.0], [0.32, 0.035], [0.205, 0.035], [0.22, 0.30]], 20, Paint.PLAIN, DARK, tilt)
		_turned(hat, [[0.21, 0.04], [0.213, 0.11]], 20, Paint.ACCENT, WHITE, tilt)


## A pair of crossed sprays per bough, using the same spruce twig as the wild trees.
func _spray(start: Vector3, end: Vector3, width: Vector3, tint: float) -> void:
	var points := [start - width, end - width, end + width, start + width]
	var uv := [Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)]
	var crown := start - Vector3.UP * start.distance_to(end) * 0.65
	for i: int in [0, 1, 2, 0, 2, 3]:
		_detail.set_normal((points[i] - crown).normalized())
		_detail.set_uv(uv[i])
		_detail.set_color(Color(tint, tint, tint))
		_detail.add_vertex(points[i])


func _christmas_tree() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2512
	var gold := Color(1.0, 0.76, 0.24)
	var colors := [Color(1.0, 0.15, 0.12), gold, Color(0.28, 0.67, 1.0), Color(1.0, 0.94, 0.72)]
	_turned(Vector3.ZERO, [[0.19, -0.4], [0.13, 2.1], [0.025, 8.18]], 14, Paint.PLANKS, WOOD)
	_detail = SurfaceTool.new()
	_detail.begin(Mesh.PRIMITIVE_TRIANGLES)
	var foliage := ShaderMaterial.new()
	foliage.shader = load("res://addons/ignition/shaders/christmas_spruce.gdshader")
	foliage.set_shader_parameter(&"leaves", load("res://world/nature/leaves.png"))
	_detail.set_material(foliage)
	var tips: Array[Vector3] = []
	# Older limbs droop, the new growth points up. Stagger the forks around the stem.
	for k in 270:
		var t := k / 270.0
		var start := Vector3.UP * (1.18 + 6.64 * t + rng.randf_range(-0.12, 0.12))
		var angle := k * 2.4 + rng.randf_range(-0.29, 0.29)
		var out := Vector3(sin(angle), 0.0, cos(angle))
		var reach: float = (0.13 + 1.77 * pow(1.0 - t, 0.82)) * rng.randf_range(0.75, 1.0)
		var rise := lerpf(-0.48, 0.27, t) + rng.randf_range(-0.19, 0.19)
		var tip := start + out * reach + Vector3.UP * rise
		var side := out.cross(Vector3.UP)
		var half := start.distance_to(tip) * rng.randf_range(0.29, 0.42)
		var tint := rng.randf_range(0.66, 0.99)
		for roll: float in [-0.62, 0.62]:
			var width := side.rotated(start.direction_to(tip), roll) * half
			_spray(start, tip, width, tint)
		if reach > 0.31:
			tips.append(start.lerp(tip, rng.randf_range(0.87, 0.98)))
	# Choose real tips without replacement. Leave a gap between neighbouring decorations.
	var occupied: Array[Vector3] = []
	var bulbs := 0
	var baubles := 0
	while not tips.is_empty() and (bulbs < 60 or baubles < 44):
		var tip: Vector3 = tips.pop_at(rng.randi_range(0, tips.size() - 1))
		if occupied.any(func(p: Vector3) -> bool: return tip.distance_to(p) < 0.39):
			continue
		occupied.append(tip)
		var color: Color = colors[rng.randi_range(0, colors.size() - 1)]
		if bulbs < 60 and (baubles >= 44 or rng.randf() < 0.57):
			_ball(tip, 0.056, Paint.BULB, color)
			bulbs += 1
		else:
			var drop := rng.randf_range(0.10, 0.17)
			_turned(tip - Vector3.UP * drop, [[0.022, 0.0], [0.008, drop]], 6, Paint.BAUBLE, gold)
			_ball(tip - Vector3.UP * (drop + 0.085), 0.104, Paint.BAUBLE, color, 10)
			baubles += 1
	print("Tree: %d bulbs, %d baubles" % [bulbs, baubles])
	# Faceted five-point star, with a raised centre on both sides.
	var center := Vector3.UP * 8.24
	for k in 10:
		var a := center + Vector3.UP.rotated(Vector3.BACK, TAU * k / 10) * (0.52 if k % 2 == 0 else 0.24)
		var b := center + Vector3.UP.rotated(Vector3.BACK, TAU * (k + 1) / 10) * (0.24 if k % 2 == 0 else 0.52)
		var uv := [Vector2.ZERO, Vector2.RIGHT, Vector2.UP]
		_face([a, b, center + Vector3.BACK * 0.19], uv, Paint.BULB, gold)
		_face([b, a, center + Vector3.FORWARD * 0.19], uv, Paint.BULB, gold)


func _lamp() -> void:
	_turned(Vector3(0.0, -0.3, 0.0), [[0.14, 0.0], [0.13, 0.55], [0.05, 0.7], [0.045, 3.0]], 8, Paint.PLAIN, IRON)
	_turned(Vector3(0.0, 2.72, 0.0), [[0.1, 0.0], [0.17, 0.32]], 6, Paint.LAMP)
	_turned(Vector3(0.0, 3.04, 0.0), [[0.24, 0.0], [0.05, 0.2], [0.0, 0.26]], 6, Paint.PLAIN, IRON)


func _bench() -> void:
	for x: float in [-0.65, 0.65]:
		_box(Vector3(x, 0.12, 0.0), Vector3(0.08, 0.64, 0.42), Paint.PLAIN, IRON)
		_box(Vector3(x, 0.62, -0.2), Vector3(0.06, 0.5, 0.06), Paint.PLAIN, IRON)
	for k in 3:
		_box(Vector3(0.0, 0.46, -0.14 + k * 0.15), Vector3(1.6, 0.05, 0.13), Paint.PLANKS, WOOD.lightened(0.2))
	for k in 2:
		_box(Vector3(0.0, 0.64 + k * 0.18, -0.17), Vector3(1.6, 0.13, 0.04), Paint.PLANKS, WOOD.lightened(0.2))


func _well() -> void:
	_turned(Vector3(0.0, -0.6, 0.0), [[1.05, 0.0], [1.05, 1.45]], 16, Paint.STONE, STONE, Basis(), false)
	_turned(Vector3(0.0, 0.85, 0.0), [[1.13, 0.0], [1.13, 0.1], [0.75, 0.1]], 16, Paint.STONE, STONE.lightened(0.15), Basis(), false)
	_turned(Vector3(0.0, 0.0, 0.0), [[0.0, 0.62], [0.8, 0.62]], 16, Paint.PLAIN, Color(0.03, 0.06, 0.09), Basis(Vector3.RIGHT, 0.0), true)
	for x: float in [-1.0, 1.0]:
		_box(Vector3(x * 0.95, 1.5, 0.0), Vector3(0.14, 2.0, 0.14), Paint.PLANKS, WOOD)
	_box(Vector3(0.0, 2.05, 0.0), Vector3(1.8, 0.14, 0.14), Paint.PLANKS, WOOD)
	_turned(Vector3(0.0, 1.35, 0.0), [[0.13, 0.0], [0.17, 0.3]], 8, Paint.PLANKS, WOOD.lightened(0.15))
	_box(Vector3(0.0, 1.85, 0.0), Vector3(0.03, 0.4, 0.03), Paint.PLAIN, WHITE)
	for side: float in [-1.0, 1.0]:
		_box(Vector3(0.0, 2.72, side * 0.52), Vector3(2.5, 0.08, 1.3), Paint.TILES, Color.WHITE, Basis(Vector3.RIGHT, side * 0.55))


## The name is written on both sides by village.gd.
func _sign() -> void:
	for x: float in [-1.15, 1.15]:
		_box(Vector3(x, 0.75, 0.0), Vector3(0.12, 2.1, 0.12), Paint.PLANKS, WOOD)
	_box(Vector3(0.0, 1.45, 0.0), Vector3(2.6, 0.7, 0.07), Paint.PLAIN, WHITE)
	for y: float in [1.08, 1.82]:
		_box(Vector3(0.0, y, 0.0), Vector3(2.7, 0.07, 0.11), Paint.PLANKS, WOOD)


## Two metres long.
func _fence() -> void:
	for x: float in [-0.8, -0.4, 0.0, 0.4, 0.8]:
		_box(Vector3(x, 0.4, 0.0), Vector3(0.12, 1.0, 0.04), Paint.PLAIN, WHITE)
	for y: float in [0.35, 0.7]:
		_box(Vector3(0.0, y, -0.035), Vector3(2.0, 0.09, 0.04), Paint.PLAIN, WHITE)


func _bale() -> void:
	_turned(Vector3(0.0, 0.68, -0.6), [[0.0, 0.0], [0.72, 0.02], [0.75, 0.08], [0.75, 1.12], [0.72, 1.18], [0.0, 1.2]], 18, Paint.HAY, Color(0.72, 0.56, 0.24), Basis(Vector3.RIGHT, PI * 0.5), false)


func _cart() -> void:
	_box(Vector3(0.0, 0.85, 0.0), Vector3(1.3, 0.1, 2.3), Paint.PLANKS, WOOD.lightened(0.15))
	for x: float in [-1.0, 1.0]:
		_box(Vector3(x * 0.65, 1.1, 0.0), Vector3(0.06, 0.45, 2.3), Paint.PLANKS, WOOD.lightened(0.15))
		_turned(Vector3(x * 0.78 - 0.05, 0.55, 0.1), [[0.0, 0.0], [0.55, 0.0], [0.55, 0.1], [0.0, 0.1]], 14, Paint.PLANKS, WOOD, Basis(Vector3.BACK, -PI * 0.5), false)
		_box(Vector3(x * 0.4, 0.62, 1.9), Vector3(0.07, 0.07, 1.7), Paint.PLANKS, WOOD, Basis(Vector3.RIGHT, 0.24))
	_box(Vector3(0.0, 1.1, -1.13), Vector3(1.3, 0.45, 0.06), Paint.PLANKS, WOOD.lightened(0.15))
	_turned(Vector3(0.0, 0.9, -0.1), [[0.9, 0.0], [0.62, 0.45], [0.0, 0.62]], 9, Paint.HAY, Color(0.72, 0.56, 0.24), Basis(), false)


# --- Industry. Everything stands on a slab of concrete whose top is at 0

## A row of windows in a long wall. `at`: its middle, `along`: the direction of the wall, `out`: its outside.
func _ribbon(at: Vector3, along: Vector3, out: Vector3, long: float, high: float, step := 3.0) -> void:
	var count := maxi(int(long / step), 1)
	var wide := long / count
	for k in count:
		_windows += 1
		var middle := at + along * ((k + 0.5) * wide - long * 0.5) + out * 0.06
		var a := along * (wide * 0.47)
		var b := Vector3.UP * (high * 0.5)
		_face([middle - a - b, middle + a - b, middle + a + b, middle - a + b], [Vector2(-wide, -high) * 0.5, Vector2(wide, -high) * 0.5, Vector2(wide, high) * 0.5, Vector2(-wide, high) * 0.5],
			Paint.PANE, DARK, fposmod(_windows * 0.618034, 1.0))
	_box(at + Vector3.UP * (high * 0.5 + 0.12) + out * 0.08, along.abs() * long + Vector3.UP * 0.2 + out.abs() * 0.2, Paint.PLAIN, STEEL)
	_box(at - Vector3.UP * (high * 0.5 + 0.12) + out * 0.08, along.abs() * long + Vector3.UP * 0.2 + out.abs() * 0.2, Paint.PLAIN, STEEL)


func _ladder(at: Vector3, high: float) -> void:
	for x: float in [-0.25, 0.25]:
		_box(at + Vector3(x, high * 0.5, 0.0), Vector3(0.06, high, 0.06), Paint.PLAIN, STEEL)
	for k in int(high / 0.8):
		_box(at + Vector3(0.0, 0.5 + k * 0.8, 0.0), Vector3(0.5, 0.05, 0.05), Paint.PLAIN, STEEL)


## A railing around a round platform.
func _railing(at: Vector3, radius: float, sides: int) -> void:
	for k in sides:
		var a := TAU * k / sides
		var b := TAU * (k + 1) / sides
		var p := Vector3(sin(a), 0.0, cos(a)) * radius
		var q := Vector3(sin(b), 0.0, cos(b)) * radius
		_box(at + p + Vector3.UP * 0.5, Vector3(0.06, 1.0, 0.06), Paint.PLAIN, STEEL)
		_box(at + (p + q) * 0.5 + Vector3.UP, Vector3((q - p).length(), 0.06, 0.06), Paint.PLAIN, STEEL, Basis(Vector3.UP, (a + b) * 0.5))


func _red_light(at: Vector3) -> void:
	_box(at, Vector3(0.45, 0.55, 0.45), Paint.RED_LIGHT, RED)


func _roll_door(at: Vector3, size: Vector2) -> void:
	_box(at + Vector3(0.0, size.y * 0.5, 0.05), Vector3(size.x, size.y, 0.12), Paint.METAL, STEEL.lightened(0.25))
	for side: float in [-1.0, 1.0]:
		_box(at + Vector3(side * (size.x * 0.5 + 0.15), size.y * 0.5, 0.12), Vector3(0.3, size.y + 0.3, 0.3), Paint.PLAIN, Color(0.90, 0.66, 0.10))
	_box(at + Vector3(0.0, size.y + 0.15, 0.12), Vector3(size.x + 0.6, 0.3, 0.3), Paint.PLAIN, Color(0.90, 0.66, 0.10))
	_box(at + Vector3(0.0, size.y + 0.75, 0.2), Vector3(0.8, 0.25, 0.3), Paint.LAMP)


## 60 x 30 m, doors to +Z.
func _hall() -> void:
	_box(Vector3(0.0, 0.6, 0.0), Vector3(60.2, 1.2, 30.2), Paint.CONCRETE, CONCRETE)
	_box(Vector3(0.0, 6.0, 0.0), Vector3(60.0, 9.6, 30.0), Paint.METAL, SHEET)
	_box(Vector3(0.0, 9.9, 0.0), Vector3(60.3, 1.8, 30.3), Paint.ACCENT)
	for side: float in [-1.0, 1.0]:
		_ribbon(Vector3(0.0, 7.6, side * 15.0), Vector3.RIGHT * side, Vector3.BACK * side, 56.0, 1.6)
		_ribbon(Vector3(side * 30.0, 7.6, 0.0), Vector3.FORWARD * side, Vector3.RIGHT * side, 26.0, 1.6)
	# Saw teeth with glass on their steep side.
	for k in 6:
		var x := -30.0 + k * 10.0
		var p := [Vector3(x, 10.8, 14.8), Vector3(x + 10.0, 10.8, 14.8), Vector3(x + 10.0, 14.2, 14.8), Vector3(x, 10.8, -14.8), Vector3(x + 10.0, 10.8, -14.8), Vector3(x + 10.0, 14.2, -14.8)]
		_face([p[0], p[1], p[2]], [Vector2(0.0, 0.0), Vector2(10.0, 0.0), Vector2(10.0, 3.4)], Paint.METAL, SHEET)
		_face([p[4], p[3], p[5]], [Vector2(0.0, 0.0), Vector2(10.0, 0.0), Vector2(0.0, 3.4)], Paint.METAL, SHEET)
		_face([p[0], p[2], p[5], p[3]], [Vector2(0.0, 0.0), Vector2(0.0, 10.5), Vector2(29.6, 10.5), Vector2(29.6, 0.0)], Paint.METAL, SHEET.darkened(0.22))
		_ribbon(Vector3(x + 10.0, 12.5, 0.0), Vector3.FORWARD, Vector3.RIGHT, 29.0, 2.6, 2.4)
	for x: float in [-19.0, -8.0, 3.0]:
		_roll_door(Vector3(x, 0.0, 15.0), Vector2(6.0, 5.2))
	_door(Vector3(18.0, 0.0, 15.0), Vector2(1.3, 2.1))
	for x: float in [14.0, 22.0]:
		_window(Vector3(x, 2.4, 15.0), Vector3.BACK, Vector2(3.0, 1.5), false)
	_box(Vector3(18.0, 3.4, 16.0), Vector3(12.0, 0.2, 2.4), Paint.ACCENT)
	for k in 3:
		_turned(Vector3(-24.0 + k * 4.0, 10.0, -11.0), [[0.7, 0.0], [0.7, 9.0], [0.85, 9.0], [0.85, 9.8], [0.6, 9.8]], 12, Paint.METAL, STEEL)
	for x: float in [-14.0, 6.0, 26.0]:
		_box(Vector3(x, 14.0, 6.0), Vector3(2.4, 1.6, 2.4), Paint.METAL, STEEL)


## 34 x 22 m, glass to +Z, solar cells on the roof.
func _office() -> void:
	_box(Vector3(0.0, 4.0, -2.0), Vector3(34.0, 8.0, 18.0), Paint.METAL, SHEET.darkened(0.1))
	_box(Vector3(0.0, 4.6, 8.0), Vector3(26.0, 9.2, 6.0), Paint.PLAIN, WHITE)
	for y: float in [2.2, 5.0, 7.7]:
		_ribbon(Vector3(0.0, y, 11.0), Vector3.RIGHT, Vector3.BACK, 24.0, 1.9, 2.0)
		for side: float in [-1.0, 1.0]:
			_ribbon(Vector3(side * 13.0, y, 8.0), Vector3.FORWARD * side, Vector3.RIGHT * side, 5.0, 1.9, 2.0)
	_box(Vector3(0.0, 9.3, 8.0), Vector3(26.6, 0.4, 6.6), Paint.ACCENT)
	_door(Vector3(0.0, 0.0, 11.1), Vector2(2.2, 2.3), false)
	_box(Vector3(0.0, 2.9, 12.3), Vector3(6.0, 0.18, 2.6), Paint.ACCENT)
	for side: float in [-1.0, 1.0]:
		_ribbon(Vector3(side * 17.0, 5.8, -2.0), Vector3.FORWARD * side, Vector3.RIGHT * side, 15.0, 1.5)
	_ribbon(Vector3(0.0, 5.8, -11.0), Vector3.LEFT, Vector3.FORWARD, 31.0, 1.5)
	for row in 4:
		for k in 10:
			var at := Vector3(-14.4 + k * 3.2, 8.75, -8.6 + row * 3.7)
			_box(at, Vector3(3.0, 0.08, 2.2), Paint.SOLAR, Color(0.05, 0.08, 0.16), Basis(Vector3.RIGHT, 0.42))
			_box(at + Vector3(0.0, -0.4, -0.7), Vector3(0.1, 0.9, 0.1), Paint.PLAIN, STEEL)
	_turned(Vector3(11.0, 9.5, 7.6), [[0.08, 0.0], [0.05, 6.0]], 6, Paint.PLAIN, STEEL)
	var dish := Basis(Vector3.UP, -0.7) * Basis(Vector3.RIGHT, 0.9)
	_turned(Vector3(-10.0, 10.4, 7.8), [[0.0, 0.0], [0.8, 0.12], [1.35, 0.5]], 18, Paint.PLAIN, WHITE, dish, false)
	_turned(Vector3(-10.0, 10.4, 7.8), [[1.3, 0.52], [0.76, 0.17], [0.0, 0.06]], 18, Paint.PLAIN, WHITE, dish, false)
	_box(Vector3(-10.0, 9.8, 7.8), Vector3(0.2, 1.2, 0.2), Paint.PLAIN, STEEL)


func _silos() -> void:
	for k in 3:
		var at := Vector3(-7.4 + k * 7.4, 0.0, 0.0)
		_turned(at, [[3.2, 0.0], [3.2, 13.0], [3.3, 13.0], [3.3, 13.3], [0.6, 15.4], [0.6, 16.0]], 20, Paint.METAL, SHEET.lightened(0.1))
		_box(at + Vector3(0.0, 11.0, 3.2), Vector3(2.4, 1.6, 0.12), Paint.ACCENT)
	_box(Vector3(0.0, 16.2, 0.0), Vector3(17.5, 0.12, 1.4), Paint.METAL, STEEL)
	for z: float in [-0.65, 0.65]:
		_box(Vector3(0.0, 17.1, z), Vector3(17.5, 0.07, 0.07), Paint.PLAIN, STEEL)
		for k in 8:
			_box(Vector3(-8.6 + k * 2.46, 16.7, z), Vector3(0.06, 0.9, 0.06), Paint.PLAIN, STEEL)
	_ladder(Vector3(-10.7, 0.0, 0.0), 17.0)


func _container() -> void:
	_box(Vector3(0.0, 1.35, 0.0), Vector3(6.0, 2.5, 2.4), Paint.ACCENT)
	for x: float in [-3.0, 3.0]:
		for z: float in [-1.2, 1.2]:
			_box(Vector3(x, 1.3, z), Vector3(0.16, 2.62, 0.16), Paint.PLAIN, STEEL)
	for z: float in [-0.6, 0.6]:
		_box(Vector3(3.05, 1.3, z), Vector3(0.06, 2.3, 0.06), Paint.PLAIN, WHITE)


## Drives to +X.
func _truck() -> void:
	_box(Vector3(-1.4, 2.0, 0.0), Vector3(6.4, 2.5, 2.4), Paint.PLAIN, WHITE)
	_box(Vector3(-1.4, 1.9, 0.0), Vector3(6.42, 0.6, 2.44), Paint.ACCENT)
	_box(Vector3(0.0, 0.62, 0.0), Vector3(9.0, 0.3, 1.8), Paint.PLAIN, IRON)
	_box(Vector3(3.2, 1.6, 0.0), Vector3(2.0, 2.1, 2.3), Paint.ACCENT)
	_box(Vector3(4.22, 2.1, 0.0), Vector3(0.06, 0.8, 2.0), Paint.PANE, DARK)
	for side: float in [-1.0, 1.0]:
		_box(Vector3(3.5, 2.05, side * 1.16), Vector3(1.0, 0.7, 0.06), Paint.PANE, DARK)
		_box(Vector3(4.24, 0.95, side * 0.8), Vector3(0.08, 0.25, 0.4), Paint.LAMP)
		for x: float in [-3.4, -2.3, 3.1]:
			_turned(Vector3(x, 0.5, side * 0.9), [[0.0, 0.0], [0.5, 0.0], [0.5, 0.32], [0.0, 0.32]], 14, Paint.PLAIN, DARK, Basis(Vector3.RIGHT, side * PI * 0.5), false)


# Wind turbine: hub 62 m above the ground, rotor 56 m wide.

func _mast() -> void:
	_turned(Vector3(0.0, -1.5, 0.0), [[4.2, 0.0], [4.2, 1.8], [3.2, 1.9]], 20, Paint.CONCRETE, CONCRETE)
	_turned(Vector3.ZERO, [[1.95, 0.3], [1.55, 30.0], [1.15, 60.6]], 20, Paint.PLAIN, Color(0.95, 0.95, 0.95))
	_turned(Vector3.ZERO, [[1.97, 0.3], [1.93, 3.4]], 20, Paint.PLAIN, Color(0.35, 0.55, 0.30), Basis(), false)
	_box(Vector3(0.0, 1.5, 1.92), Vector3(0.9, 2.0, 0.12), Paint.PLAIN, STEEL)
	for k in 3:
		_box(Vector3(0.0, 0.42 - k * 0.0, 2.4 + k * 0.4), Vector3(1.2, 0.5 - k * 0.14, 0.42), Paint.METAL, STEEL)


## The rotor looks to +Z; the origin is on the axis above the mast.
func _nacelle() -> void:
	_box(Vector3(0.0, 0.2, -1.6), Vector3(3.0, 3.0, 8.4), Paint.PLAIN, Color(0.95, 0.95, 0.95))
	_box(Vector3(0.0, 0.1, -5.9), Vector3(2.4, 2.4, 0.6), Paint.PLAIN, Color(0.85, 0.86, 0.87))
	_box(Vector3(0.0, 0.5, -1.6), Vector3(3.04, 0.7, 5.0), Paint.ACCENT)
	_box(Vector3(0.0, 1.9, -4.0), Vector3(1.6, 0.6, 1.6), Paint.METAL, STEEL)
	_red_light(Vector3(0.0, 2.1, -1.5))
	_turned(Vector3(0.0, -1.8, 0.0), [[1.3, 0.0], [1.5, 0.8]], 16, Paint.PLAIN, Color(0.9, 0.9, 0.9))


## Turns around the z axis.
func _rotor() -> void:
	_turned(Vector3(0.0, 0.0, 2.4), [[1.5, 0.0], [1.5, 1.2], [1.2, 2.2], [0.6, 2.9], [0.0, 3.1]], 16, Paint.PLAIN, Color(0.95, 0.95, 0.95), Basis(Vector3.RIGHT, PI * 0.5))
	for k in 3:
		var turn := Basis(Vector3.BACK, TAU * k / 3.0)
		var before: Array = []
		for i in 11:
			var t := i / 10.0
			var y := 1.0 + t * 27.0
			var wide := lerpf(0.55, 2.3, smoothstep(0.0, 0.18, t)) * lerpf(1.0, 0.24, smoothstep(0.18, 1.0, t))
			var thick := lerpf(0.55, 0.10, smoothstep(0.0, 0.5, t))
			var twist := Basis(Vector3.UP, lerpf(0.75, 0.06, sqrt(t)))
			var ring: Array = []
			for p: Vector3 in [Vector3(-0.35 * wide, 0.0, 0.0), Vector3(-0.05 * wide, 0.0, 0.5 * thick), Vector3(0.65 * wide, 0.0, 0.0), Vector3(-0.05 * wide, 0.0, -0.5 * thick)]:
				ring.append(turn * (twist * p + Vector3(0.0, y, 3.4)))
			if i > 0:
				for j in 4:
					var n := (j + 1) % 4
					_face([before[j], before[n], ring[n], ring[j]], [Vector2(0.0, y - 2.7), Vector2(1.0, y - 2.7), Vector2(1.0, y), Vector2(0.0, y)], Paint.PLAIN, RED if i == 9 else Color(0.95, 0.95, 0.95))
			before = ring
		_face(before, [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN], Paint.PLAIN, Color(0.95, 0.95, 0.95))


# Solar tower plant.

func _solar_tower() -> void:
	_turned(Vector3.ZERO, [[6.4, 0.0], [6.4, 3.0], [5.2, 3.2]], 24, Paint.CONCRETE, CONCRETE)
	_turned(Vector3.ZERO, [[5.0, 3.0], [3.9, 34.0], [3.5, 58.0], [4.6, 59.5], [4.6, 60.2]], 24, Paint.CONCRETE, CONCRETE.lightened(0.2))
	_railing(Vector3(0.0, 60.2, 0.0), 4.5, 16)
	# Here the salt is heated.
	_turned(Vector3.ZERO, [[3.4, 60.2], [3.4, 61.0]], 24, Paint.METAL, STEEL)
	_turned(Vector3.ZERO, [[3.9, 61.0], [3.9, 70.0]], 24, Paint.RECEIVER, Color(0.09, 0.08, 0.08), Basis(), false)
	_turned(Vector3.ZERO, [[4.2, 70.0], [4.2, 71.0], [2.4, 72.4], [2.4, 74.0]], 24, Paint.METAL, SHEET)
	for k in 3:
		_red_light(Vector3(sin(k * TAU / 3.0) * 2.0, 74.3, cos(k * TAU / 3.0) * 2.0))
		_red_light(Vector3(sin(k * TAU / 3.0 + 1.0) * 4.15, 36.0, cos(k * TAU / 3.0 + 1.0) * 4.15))
	for y: float in [16.0, 30.0, 44.0]:
		_window(Vector3(0.0, y, lerpf(5.0, 3.5, (y - 3.0) / 55.0) + 0.02), Vector3.BACK, Vector2(0.9, 1.6), false)
	_door(Vector3(0.0, 0.0, 6.45), Vector2(1.4, 2.2))


## For molten salt.
func _tank() -> void:
	_turned(Vector3.ZERO, [[6.9, 0.0], [6.9, 0.7], [6.5, 0.7], [6.5, 9.0], [6.7, 9.0], [6.7, 9.3], [4.6, 10.6], [0.0, 11.2]], 28, Paint.METAL, SHEET.lightened(0.1))
	_turned(Vector3.ZERO, [[6.55, 6.6], [6.55, 7.8]], 28, Paint.ACCENT, Color.WHITE, Basis(), false)
	_railing(Vector3(0.0, 9.3, 0.0), 6.5, 18)
	_ladder(Vector3(0.0, 0.0, 7.0), 9.8)


## 24 x 14 m.
func _generator() -> void:
	_box(Vector3(0.0, 5.5, 0.0), Vector3(24.0, 11.0, 14.0), Paint.METAL, SHEET)
	_box(Vector3(0.0, 11.3, 0.0), Vector3(24.4, 0.8, 14.4), Paint.ACCENT)
	for side: float in [-1.0, 1.0]:
		_ribbon(Vector3(0.0, 8.0, side * 7.0), Vector3.RIGHT * side, Vector3.BACK * side, 21.0, 1.5)
	_roll_door(Vector3(-6.0, 0.0, 7.0), Vector2(4.6, 4.8))
	_door(Vector3(4.0, 0.0, 7.0), Vector2(1.1, 2.0))
	for k in 2:
		_turned(Vector3(6.0 + k * 3.4, 11.6, -2.0), [[0.8, 0.0], [0.8, 4.4], [1.0, 4.4], [1.0, 5.0]], 14, Paint.METAL, STEEL)
	for y: float in [3.0, 4.6]: # Pipes on the back.
		_box(Vector3(0.0, y, -8.0), Vector3(23.0, 0.7, 0.7), Paint.METAL, STEEL.lightened(0.3))


## Four large fans on legs.
func _cooler() -> void:
	for x: float in [-4.6, 4.6]:
		for z: float in [-4.0, 4.0]:
			_box(Vector3(x, 2.2, z), Vector3(0.4, 4.4, 0.4), Paint.PLAIN, STEEL)
	_box(Vector3(0.0, 5.2, 0.0), Vector3(10.4, 1.8, 9.2), Paint.METAL, SHEET.darkened(0.15))
	for x: float in [-2.5, 2.5]:
		for z: float in [-2.2, 2.2]:
			_turned(Vector3(x, 6.1, z), [[2.0, 0.0], [2.1, 0.9]], 18, Paint.METAL, STEEL, Basis(), false)
			_turned(Vector3(x, 6.1, z), [[1.9, 0.5]] + [[0.0, 0.5]], 18, Paint.PLAIN, DARK, Basis(), false)


## Its glass turns to the sun by heliostat.gdshader: everything with UV2.y = 1, around the point (0, 4, 0).
func _mirror() -> void:
	_turned(Vector3(0.0, -0.5, 0.0), [[0.30, 0.0], [0.22, 4.3]], 8, Paint.METAL, STEEL)
	var half := Vector2(4.0, 3.1)
	var middle := Vector3(0.0, 4.0, 0.0)
	for side: float in [-1.0, 1.0]:
		for part: float in [-1.0, 1.0]: # Two halves with a gap for the post.
			var x0 := 0.16 if part > 0.0 else -half.x
			var x1 := half.x if part > 0.0 else -0.16
			var z := 0.22 + 0.04 * side
			var points: Array = [Vector3(x0, -half.y, z), Vector3(x1, -half.y, z), Vector3(x1, half.y, z), Vector3(x0, half.y, z)]
			if side < 0.0:
				points.reverse()
			_face(points.map(func(p: Vector3) -> Vector3: return middle + p), points.map(func(p: Vector3) -> Vector2: return Vector2(p.x, p.y)), Paint.SOLAR if side > 0.0 else Paint.METAL, WHITE if side > 0.0 else STEEL, 1.0)


# Nuclear power plant.

## 62 m high, 52 m wide. Narrowest above the middle; open at the top.
func _cooling_tower() -> void:
	var outside: Array = []
	var inside: Array = []
	for k in 15:
		var y := 5.0 + k * 57.0 / 14.0
		var r := 15.4 * sqrt(1.0 + pow((y - 47.0) / 30.5, 2.0))
		outside.append([r, y])
		inside.push_front([r - 0.6, y])
	_turned(Vector3.ZERO, outside, 48, Paint.CONCRETE, CONCRETE.lightened(0.25), Basis(), false)
	_turned(Vector3.ZERO, inside, 48, Paint.CONCRETE, CONCRETE.darkened(0.2), Basis(), false)
	_turned(Vector3.ZERO, [[outside[-1][0], 62.0], [inside[0][0], 62.0]], 48, Paint.CONCRETE, CONCRETE, Basis(), false)
	_turned(Vector3.ZERO, [[27.5, -0.8], [27.5, 0.9], [26.7, 0.9], [26.7, 0.4], [0.0, 0.4]], 48, Paint.CONCRETE, CONCRETE, Basis(), false)
	# Leaning pillars, through which the air comes in.
	var foot: float = outside[0][0]
	for k in 48:
		var a := TAU * k / 48.0
		var b := a + (TAU / 48.0) * (1.0 if k % 2 else -1.0) * 0.8
		var p := Vector3(sin(a), 0.0, cos(a)) * (foot + 0.9) + Vector3.UP * 0.6
		var q := Vector3(sin(b), 0.0, cos(b)) * (foot - 0.2) + Vector3.UP * 5.2
		var way := (q - p).normalized()
		var side := way.cross(Vector3(sin(a), 0.0, cos(a))).normalized()
		_box((p + q) * 0.5, Vector3(0.6, (q - p).length(), 0.6), Paint.CONCRETE, CONCRETE, Basis(side, way, side.cross(way)))
	for k in 4:
		var a := TAU * (k + 0.5) / 4.0
		_red_light(Vector3(sin(a) * 17.0, 62.4, cos(a) * 17.0))


## Round, with a dome.
func _reactor() -> void:
	var outline: Array = [[14.6, 0.0], [14.6, 24.0], [15.0, 24.0], [15.0, 25.4], [14.4, 25.4]]
	for k in range(1, 10):
		var a := PI * 0.5 * k / 9.0
		outline.append([14.4 * cos(a) if k < 9 else 0.0, 25.4 + 10.5 * sin(a)])
	_turned(Vector3.ZERO, outline, 40, Paint.CONCRETE, WHITE)
	for k in 8: # Ribs.
		var a := TAU * (k + 0.5) / 8.0
		_box(Vector3(sin(a), 0.0, cos(a)) * 14.7 + Vector3.UP * 12.0, Vector3(1.4, 24.0, 0.9), Paint.CONCRETE, CONCRETE, Basis(Vector3.UP, a))
	_turned(Vector3(0.0, 35.6, 0.0), [[1.2, 0.0], [1.2, 1.2], [0.0, 1.5]], 14, Paint.METAL, STEEL)
	_red_light(Vector3(0.0, 37.3, 0.0))
	_box(Vector3(13.5, 4.5, 0.0), Vector3(9.0, 9.0, 14.0), Paint.CONCRETE, CONCRETE)
	_ribbon(Vector3(13.5, 6.6, 7.0), Vector3.RIGHT, Vector3.BACK, 7.5, 1.3, 2.4)


## 68 x 26 m.
func _turbine_hall() -> void:
	_box(Vector3(0.0, 1.0, 0.0), Vector3(68.3, 2.0, 26.3), Paint.CONCRETE, CONCRETE)
	_box(Vector3(0.0, 9.0, 0.0), Vector3(68.0, 15.0, 26.0), Paint.METAL, SHEET)
	_box(Vector3(0.0, 15.6, 0.0), Vector3(68.4, 2.2, 26.4), Paint.ACCENT)
	_box(Vector3(0.0, 17.4, 0.0), Vector3(60.0, 1.6, 10.0), Paint.METAL, STEEL.lightened(0.2))
	for side: float in [-1.0, 1.0]:
		for y: float in [5.4, 11.6]:
			_ribbon(Vector3(0.0, y, side * 13.0), Vector3.RIGHT * side, Vector3.BACK * side, 63.0, 1.9, 3.5)
		_ribbon(Vector3(side * 34.0, 11.6, 0.0), Vector3.FORWARD * side, Vector3.RIGHT * side, 22.0, 1.9, 3.5)
	_roll_door(Vector3(-24.0, 0.0, 13.0), Vector2(6.5, 6.5))
	_door(Vector3(12.0, 0.0, 13.0), Vector2(1.3, 2.1))
	for k in 5:
		_box(Vector3(-24.0 + k * 12.0, 18.8, 0.0), Vector3(3.0, 1.4, 5.0), Paint.METAL, STEEL)
	for z: float in [-3.0, 3.0]: # Steam pipes to the reactor.
		_box(Vector3(-39.5, 11.0, z), Vector3(12.0, 1.3, 1.3), Paint.METAL, STEEL.lightened(0.35))


func _annex() -> void:
	_box(Vector3(0.0, 4.5, 0.0), Vector3(34.0, 9.0, 13.0), Paint.CONCRETE, WHITE.darkened(0.08))
	_box(Vector3(0.0, 9.2, 0.0), Vector3(34.5, 0.5, 13.5), Paint.PLAIN, STEEL)
	for side: float in [-1.0, 1.0]:
		for y: float in [2.6, 6.2]:
			_ribbon(Vector3(0.0, y, side * 6.5), Vector3.RIGHT * side, Vector3.BACK * side, 31.0, 1.5, 2.6)
	_box(Vector3(-9.0, 10.4, 0.0), Vector3(5.0, 2.0, 4.0), Paint.METAL, STEEL)
	_door(Vector3(4.0, 0.0, 6.6), Vector2(1.3, 2.1))


func _stack() -> void:
	_turned(Vector3.ZERO, [[2.6, 0.0], [2.6, 3.0], [2.0, 3.2]], 20, Paint.CONCRETE, CONCRETE)
	for k in 9:
		_turned(Vector3.ZERO, [[lerpf(2.0, 1.4, k / 9.0), 3.0 + k * 5.0], [lerpf(2.0, 1.4, (k + 1) / 9.0), 8.0 + k * 5.0]], 20, Paint.PLAIN, RED if k in [6, 8] else Color(0.93, 0.92, 0.90), Basis(), k == 8)
	for k in 2:
		_red_light(Vector3(1.6 if k else -1.6, 48.0, 0.0))


func _transformer() -> void:
	_box(Vector3(0.0, 0.2, 0.0), Vector3(6.0, 0.4, 4.4), Paint.CONCRETE, CONCRETE)
	_box(Vector3(0.0, 2.2, 0.0), Vector3(3.6, 3.6, 2.2), Paint.METAL, STEEL)
	for side: float in [-1.0, 1.0]:
		for k in 6:
			_box(Vector3(-1.5 + k * 0.6, 2.1, side * 1.5), Vector3(0.12, 2.8, 0.7), Paint.PLAIN, STEEL.lightened(0.15))
	for x: float in [-1.1, 0.0, 1.1]:
		_turned(Vector3(x, 4.0, 0.0), [[0.14, 0.0], [0.24, 0.1], [0.12, 0.3], [0.24, 0.5], [0.12, 0.7], [0.24, 0.9], [0.1, 1.5]], 8, Paint.PLAIN, Color(0.42, 0.20, 0.14))


## 24 m high. The wires hang at x = -4.4, 4.4 (y = 16) and -3.2, 3.2 (y = 20.4), see works.gd.
func _pylon() -> void:
	var beam := func(p: Vector3, q: Vector3, thick: float) -> void:
		var way := (q - p).normalized()
		var side := way.cross(Vector3.FORWARD if absf(way.z) < 0.9 else Vector3.RIGHT).normalized()
		_box((p + q) * 0.5, Vector3(thick, (q - p).length(), thick), Paint.PLAIN, STEEL, Basis(side, way, side.cross(way)))
	var levels := [0.0, 5.0, 9.5, 13.2, 16.0, 20.4, 24.0]
	var halves := [2.3, 1.75, 1.25, 0.9, 0.7, 0.45, 0.06]
	for k in 6:
		for i in 4:
			var a := Vector3(1.0 if i in [0, 3] else -1.0, 0.0, 1.0 if i < 2 else -1.0)
			var n := (i + 1) % 4
			var b := Vector3(1.0 if n in [0, 3] else -1.0, 0.0, 1.0 if n < 2 else -1.0)
			var low: Vector3 = a * halves[k] + Vector3.UP * (levels[k] - (0.8 if k == 0 else 0.0))
			var high: Vector3 = a * halves[k + 1] + Vector3.UP * levels[k + 1]
			beam.call(low, high, 0.20)
			beam.call(low, b * halves[k + 1] + Vector3.UP * levels[k + 1], 0.10)
			beam.call(high, b * halves[k + 1] + Vector3.UP * levels[k + 1], 0.10)
	for arm: Array in [[16.0, 4.6], [20.4, 3.4]]:
		for side: float in [-1.0, 1.0]:
			beam.call(Vector3(0.0, arm[0], 0.0), Vector3(side * arm[1], arm[0], 0.0), 0.16)
			beam.call(Vector3(0.0, arm[0] + 1.5, 0.0), Vector3(side * arm[1], arm[0], 0.0), 0.12)
			_turned(Vector3(side * (arm[1] - 0.2), arm[0] - 1.1, 0.0), [[0.12, 0.0], [0.2, 0.3], [0.1, 0.5], [0.2, 0.8], [0.08, 1.1]], 6, Paint.PLAIN, Color(0.42, 0.20, 0.14))


## Fence, 5 m long.
func _barrier() -> void:
	for x: float in [-2.5, 0.0]:
		_box(Vector3(x, 1.2, 0.0), Vector3(0.09, 2.6, 0.09), Paint.PLAIN, STEEL)
	for k in 9:
		_box(Vector3(0.0, 0.25 + k * 0.27, 0.0), Vector3(5.0, 0.03, 0.03), Paint.PLAIN, STEEL.lightened(0.15))
	for k in 10:
		_box(Vector3(-2.25 + k * 0.5, 1.25, 0.0), Vector3(0.03, 2.3, 0.03), Paint.PLAIN, STEEL.lightened(0.15))


## A mast with lamps to both sides, 9 m high.
func _floodlight() -> void:
	_turned(Vector3(0.0, -0.3, 0.0), [[0.45, 0.0], [0.45, 0.6]], 12, Paint.CONCRETE, CONCRETE)
	_turned(Vector3.ZERO, [[0.16, 0.3], [0.09, 9.0]], 10, Paint.PLAIN, STEEL)
	_box(Vector3(0.0, 8.9, 0.0), Vector3(3.2, 0.12, 0.12), Paint.PLAIN, STEEL)
	for side: float in [-1.0, 1.0]:
		_box(Vector3(side * 1.6, 8.92, 0.0), Vector3(1.1, 0.16, 0.45), Paint.PLAIN, STEEL)
		_box(Vector3(side * 1.6, 8.80, 0.0), Vector3(0.95, 0.08, 0.36), Paint.LAMP)
