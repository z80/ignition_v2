class_name AnimalShapes
## The bodies of all animals, made from rings and flat wings. They look along -Z, and Y is up. See animal.gdshader
## for what the UVs mean.

const WHITE := Color(0.94, 0.94, 0.93)
const GREY := Color(0.62, 0.66, 0.70)
const BLACK := Color(0.10, 0.10, 0.11)
const BEAK := Color(0.95, 0.68, 0.15)

static var _meshes: Dictionary[StringName, ArrayMesh] = {}


static func get_mesh(kind: StringName) -> ArrayMesh:
	if not _meshes.has(kind):
		var tool := SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		match kind:
			&"gull":
				_gull(tool)
			&"bird":
				_bird(tool)
			&"butterfly":
				_butterfly(tool)
			&"dolphin":
				_dolphin(tool)
		tool.index()
		var mesh := tool.commit()
		var material := ShaderMaterial.new()
		material.shader = preload("res://world/nature/animals/animal.gdshader")
		material.set_shader_parameter("elbow", {&"gull": 0.30, &"bird": 0.12, &"butterfly": 0.2, &"dolphin": 9.0}[kind])
		material.set_shader_parameter("shine", 0.4 if kind == &"dolphin" else 0.05)
		mesh.surface_set_material(0, material)
		_meshes[kind] = mesh
	return _meshes[kind]


## Rings around the Z axis. Each: [z, half width, half height, y of its middle, colour above, colour below, UV.y].
static func _body(tool: SurfaceTool, rings: Array, sides := 8) -> void:
	var points: Array[PackedVector3Array] = []
	for ring: Array in rings:
		var line := PackedVector3Array()
		for k in sides:
			var angle := TAU * k / sides
			line.append(Vector3(cos(angle) * float(ring[1]), float(ring[3]) + sin(angle) * float(ring[2]), ring[0]))
		points.append(line)
	for r in rings.size() - 1:
		for k in sides:
			var next := (k + 1) % sides
			for corner: Vector2i in [Vector2i(r, k), Vector2i(r + 1, k), Vector2i(r + 1, next), Vector2i(r, k), Vector2i(r + 1, next), Vector2i(r, next)]:
				var ring: Array = rings[corner.x]
				var angle := TAU * corner.y / sides
				tool.set_normal(Vector3(cos(angle), sin(angle), 0.0))
				tool.set_color((ring[5] as Color).lerp(ring[4], smoothstep(-0.35, 0.25, sin(angle))))
				tool.set_uv(Vector2(0.0, ring[6] if (ring as Array).size() > 6 else 0.0))
				tool.add_vertex(points[corner.x][corner.y])


## A flat piece from its outline, in the order around it. Each corner: [place, colour].
static func _flat(tool: SurfaceTool, corners: Array, is_wing: bool, normal := Vector3.UP, back := 0.0) -> void:
	for k in range(1, corners.size() - 1):
		for corner: Array in [corners[0], corners[k], corners[k + 1]]:
			tool.set_normal(normal)
			tool.set_color(corner[1])
			tool.set_uv(Vector2(1.0 if is_wing else 0.0, back))
			tool.add_vertex(corner[0])


static func _both(tool: SurfaceTool, corners: Array, is_wing := true, normal := Vector3.UP, back := 0.0) -> void:
	_flat(tool, corners, is_wing, normal, back)
	var other := corners.map(func(corner: Array) -> Array: return [(corner[0] as Vector3) * Vector3(-1.0, 1.0, 1.0), corner[1]])
	other.reverse()
	_flat(tool, other, is_wing, normal, back)


static func _gull(tool: SurfaceTool) -> void:
	_body(tool, [
		[-0.36, 0.008, 0.008, 0.012, BEAK, BEAK], [-0.30, 0.018, 0.018, 0.018, BEAK, BEAK], [-0.295, 0.035, 0.036, 0.02, WHITE, WHITE],
		[-0.23, 0.05, 0.052, 0.025, WHITE, WHITE], [-0.16, 0.05, 0.05, 0.012, WHITE, WHITE], [-0.05, 0.085, 0.085, 0.0, GREY, WHITE],
		[0.09, 0.078, 0.075, 0.0, GREY, WHITE], [0.24, 0.03, 0.028, 0.012, WHITE, WHITE], [0.27, 0.012, 0.01, 0.014, WHITE, WHITE]])
	for side: float in [-1.0, 1.0]: # Eyes.
		_flat(tool, [[Vector3(side * 0.046, 0.05, -0.262), BLACK], [Vector3(side * 0.05, 0.036, -0.25), BLACK], [Vector3(side * 0.047, 0.05, -0.236), BLACK], [Vector3(side * 0.042, 0.06, -0.25), BLACK]], false, Vector3(side, 0.0, 0.0))
	_both(tool, [[Vector3(0.05, 0.03, -0.11), GREY], [Vector3(0.30, 0.045, -0.17), GREY], [Vector3(0.30, 0.035, 0.03), GREY], [Vector3(0.05, 0.02, 0.09), WHITE]])
	_both(tool, [[Vector3(0.30, 0.045, -0.17), GREY], [Vector3(0.62, 0.04, -0.06), GREY], [Vector3(0.56, 0.035, 0.035), GREY], [Vector3(0.30, 0.035, 0.03), GREY]])
	_both(tool, [[Vector3(0.62, 0.04, -0.06), BLACK], [Vector3(0.80, 0.035, 0.07), BLACK], [Vector3(0.56, 0.035, 0.035), GREY]])
	_both(tool, [[Vector3(0.0, 0.016, 0.2), WHITE], [Vector3(0.09, 0.016, 0.38), WHITE], [Vector3(0.0, 0.016, 0.40), WHITE]], false)


## White where the colour of the instance shall be seen.
static func _bird(tool: SurfaceTool) -> void:
	var back := Color(0.62, 0.62, 0.62)
	var belly := Color(1.0, 0.97, 0.9)
	_body(tool, [
		[-0.135, 0.003, 0.003, 0.012, BLACK, BLACK], [-0.112, 0.008, 0.008, 0.014, BLACK, BLACK], [-0.108, 0.02, 0.02, 0.016, back, belly],
		[-0.08, 0.029, 0.03, 0.018, back, belly], [-0.045, 0.034, 0.033, 0.006, back, belly], [0.01, 0.04, 0.04, 0.0, back, belly],
		[0.06, 0.028, 0.027, 0.002, back, belly], [0.10, 0.01, 0.009, 0.008, back, back]], 7)
	_both(tool, [[Vector3(0.02, 0.012, -0.045), back], [Vector3(0.12, 0.018, -0.06), back], [Vector3(0.12, 0.014, 0.02), back], [Vector3(0.02, 0.01, 0.045), back]])
	_both(tool, [[Vector3(0.12, 0.018, -0.06), back], [Vector3(0.25, 0.015, 0.02), Color(0.35, 0.35, 0.35)], [Vector3(0.12, 0.014, 0.02), back]])
	_both(tool, [[Vector3(0.0, 0.008, 0.08), back], [Vector3(0.035, 0.008, 0.175), Color(0.4, 0.4, 0.4)], [Vector3(0.0, 0.008, 0.155), Color(0.4, 0.4, 0.4)]], false)


static func _butterfly(tool: SurfaceTool) -> void:
	var edge := Color(0.18, 0.15, 0.15)
	_body(tool, [[-0.028, 0.002, 0.002, 0.0, BLACK, BLACK], [-0.015, 0.004, 0.004, 0.0, BLACK, BLACK], [0.02, 0.003, 0.003, 0.0, BLACK, BLACK], [0.034, 0.001, 0.001, 0.0, BLACK, BLACK]], 5)
	_both(tool, [[Vector3(0.002, 0.002, -0.012), Color.WHITE], [Vector3(0.036, 0.002, -0.046), Color.WHITE], [Vector3(0.062, 0.002, -0.044), edge], [Vector3(0.056, 0.002, -0.012), edge], [Vector3(0.03, 0.002, 0.004), Color.WHITE]])
	_both(tool, [[Vector3(0.002, 0.002, 0.0), Color.WHITE], [Vector3(0.036, 0.002, 0.0), Color.WHITE], [Vector3(0.046, 0.002, 0.022), edge], [Vector3(0.028, 0.002, 0.044), edge], [Vector3(0.008, 0.002, 0.026), Color.WHITE]])


static func _dolphin(tool: SurfaceTool) -> void:
	var back := Color(0.36, 0.43, 0.50)
	var side := Color(0.80, 0.84, 0.87)
	_body(tool, [
		[-1.30, 0.01, 0.01, -0.06, back, side, 0.0], [-1.27, 0.035, 0.028, -0.06, back, side, 0.0], [-1.09, 0.05, 0.04, -0.055, back, side, 0.0],
		[-1.05, 0.10, 0.11, -0.01, back, side, 0.0], [-0.90, 0.16, 0.18, 0.02, back, side, 0.0], [-0.62, 0.215, 0.235, 0.01, back, side, 0.0],
		[-0.20, 0.235, 0.26, 0.0, back, side, 0.05], [0.25, 0.19, 0.21, 0.01, back, side, 0.25], [0.70, 0.10, 0.125, 0.03, back, side, 0.6],
		[1.02, 0.04, 0.06, 0.04, back, back, 0.9], [1.12, 0.02, 0.03, 0.04, back, back, 1.0]], 12)
	# Fin on the back, tail and flippers.
	_flat(tool, [[Vector3(0.0, 0.22, -0.20), back], [Vector3(0.0, 0.52, 0.14), back], [Vector3(0.0, 0.42, 0.13), back], [Vector3(0.0, 0.18, 0.26), back]], false, Vector3.RIGHT, 0.1)
	_both(tool, [[Vector3(0.0, 0.04, 1.03), back], [Vector3(0.33, 0.04, 1.27), back], [Vector3(0.10, 0.04, 1.23), back], [Vector3(0.0, 0.04, 1.17), back]], false, Vector3.UP, 1.0)
	_both(tool, [[Vector3(0.17, -0.12, -0.62), back], [Vector3(0.46, -0.27, -0.32), back], [Vector3(0.40, -0.25, -0.28), back], [Vector3(0.17, -0.13, -0.38), back]], false, Vector3(0.4, 0.9, 0.0).normalized())
	for turn: float in [-1.0, 1.0]:
		_flat(tool, [[Vector3(turn * 0.125, 0.0, -0.97), BLACK], [Vector3(turn * 0.142, -0.015, -0.945), BLACK], [Vector3(turn * 0.15, 0.0, -0.92), BLACK], [Vector3(turn * 0.138, 0.02, -0.945), BLACK]], false, Vector3(turn, 0.0, 0.0))
