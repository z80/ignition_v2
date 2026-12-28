extends SceneTree
## Builds the houses and the small things of a village and stores them in game/world/villages/models.
##
##     godot --headless --path game --script <full path>/tools/village/make_village.gd
##
## The door looks to +Z, Y is up, the ground is at 0; foundations reach below it. Every mesh has one surface with the
## material house.tres. UV: m, for tiles and planks. UV2.x: one of [enum Paint]. UV2.y: random, for windows.

enum Paint {PLAIN, WALL, TILES, PLANKS, PANE, STONE, LAMP, ACCENT, HAY, STRIPES}

const FOLDER := "res://world/villages/models/"
const WHITE := Color(0.93, 0.92, 0.88)
const WOOD := Color(0.36, 0.25, 0.16)
const DARK := Color(0.12, 0.12, 0.13)
const STONE := Color(0.55, 0.53, 0.50)
const IRON := Color(0.16, 0.18, 0.20)
const BRICK := Color(0.55, 0.27, 0.20)
const GREEN := Color(0.22, 0.38, 0.14)

var _tool: SurfaceTool
var _windows := 0


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(FOLDER))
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
	mesh.resource_name = name
	ResourceSaver.save(mesh, FOLDER + name + ".res", ResourceSaver.FLAG_COMPRESS)
	print("%s: %d triangles, %s" % [name, mesh.surface_get_array_index_len(0) / 3, mesh.get_aabb()])


# --- Simple forms

## Corners in order, seen from outside against the clock.
func _face(points: Array, uv: Array, paint: Paint, color: Color, number := 0.0) -> void:
	var normal: Vector3 = (points[1] - points[0]).cross(points[2] - points[0]).normalized()
	for k in range(1, points.size() - 1):
		for i: int in [0, k + 1, k]: # Godot expects the other direction.
			_tool.set_color(color)
			_tool.set_normal(normal)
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
			if low[0] < 0.001:
				points.remove_at(1)
				uv.remove_at(1)
			elif high[0] < 0.001:
				points.remove_at(3)
				uv.remove_at(3)
			_face(points.map(func(p: Vector3) -> Vector3: return at + turn * p), uv, paint, color)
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
