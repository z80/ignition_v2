extends SceneTree
## Builds the shapes of stones and plants and stores them in game/world/nature.
##
##     godot --headless --path game --script <full path>/tools/surface_assets/make_assets.gd
##
## Everything is calculated from fixed random numbers, so the result is always the same.
## Afterwards run bake_far_trees.gd if a tree has changed.

const FOLDER := "res://world/nature/"

var rng := RandomNumberGenerator.new()


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(FOLDER)
	for i in 6:
		_store(_stone(100 + i, 4), "stone_%d" % (i + 1))
	for i in 3:
		_store(_stone(200 + i, 1), "pebble_%d" % (i + 1), false)
	for i in 3:
		_store(_grass(300 + i), "grass_%d" % (i + 1), false)
	for i in 3:
		_store(_flower(400 + i, [Color(0.95, 0.94, 0.9), Color(0.97, 0.78, 0.16), Color(0.42, 0.36, 0.85)][i]), "flower_%d" % (i + 1), false)
	for i in 2:
		_store(_broad_tree(500 + i, [9.5, 7.5][i]), "broad_tree_%d" % (i + 1), false)
		_store(_spruce(600 + i, [14.0, 10.0][i]), "spruce_%d" % (i + 1), false)
		_store(_bush(700 + i), "bush_%d" % (i + 1), false)
	_store(_palm(800, 7.5), "palm_1", false)
	_store(_palm(803, 6.0), "palm_2", false)
	quit()


func _store(tool: SurfaceTool, name: String, with_lods := true) -> void:
	var mesh: ArrayMesh = tool.commit()
	if with_lods:
		var importer := ImporterMesh.new()
		importer.add_surface(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(0))
		importer.generate_lods(60.0, 25.0, [])
		mesh = importer.get_mesh()
	var path := FOLDER + name + ".res"
	if ResourceLoader.exists(path): # Keep its identity, so nothing that uses it must change.
		mesh.take_over_path(path)
	ResourceSaver.save(mesh, path, ResourceSaver.FLAG_COMPRESS)
	print("%s: %d triangles, %s" % [name, mesh.surface_get_array_index_len(0) / 3 if mesh.surface_get_array_index_len(0) else mesh.surface_get_array_len(0) / 3, mesh.get_aabb()])


# --- Stones

## A ball, cut by random planes and roughened. Diameter about 1.
func _stone(number: int, finer: int) -> SurfaceTool:
	rng.seed = number
	var noise := FastNoiseLite.new()
	noise.seed = number
	noise.frequency = 1.1
	noise.fractal_octaves = 4 if finer > 2 else 1
	var planes: Array[Plane] = []
	for i in 13:
		planes.append(Plane(_direction(), rng.randf_range(0.52, 0.9)))
	var stretch := Vector3(1.0, rng.randf_range(0.6, 0.85), rng.randf_range(0.7, 1.0))
	var sphere := _ball(finer)
	var points: PackedVector3Array = sphere[0]
	for i in points.size():
		var p := points[i] * 1.0
		for plane in planes:
			var out := plane.normal.dot(p) - plane.d
			if out > 0.0:
				p -= plane.normal * out * 0.93
		p *= 1.0 + 0.16 * noise.get_noise_3dv(points[i] * 1.6)
		points[i] = p * stretch * 0.62
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	tool.set_smooth_group(0 if finer > 2 else -1)
	for p in points:
		tool.add_vertex(p)
	for i: int in sphere[1]:
		tool.add_index(i)
	if finer <= 2:
		tool.deindex()
	tool.generate_normals()
	if finer <= 2:
		tool.index()
	return tool


func _direction() -> Vector3:
	var z := rng.randf_range(-1.0, 1.0)
	var a := rng.randf_range(0.0, TAU)
	return Vector3(sqrt(1.0 - z * z) * cos(a), z, sqrt(1.0 - z * z) * sin(a))


## Points and triangles of an icosahedron, divided several times.
func _ball(times: int) -> Array:
	var t := (1.0 + sqrt(5.0)) / 2.0
	var points := PackedVector3Array([Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0), Vector3(0, -1, t), Vector3(0, 1, t),
		Vector3(0, -1, -t), Vector3(0, 1, -t), Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)])
	for i in points.size():
		points[i] = points[i].normalized()
	var faces := PackedInt32Array([0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
		3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1])
	for round in times:
		var middle := {}
		var finer := PackedInt32Array()
		for f in range(0, faces.size(), 3):
			var corner := [faces[f], faces[f + 1], faces[f + 2]]
			var mid := []
			for k in 3:
				var a: int = mini(corner[k], corner[(k + 1) % 3])
				var b: int = maxi(corner[k], corner[(k + 1) % 3])
				var key := Vector2i(a, b)
				if not middle.has(key):
					middle[key] = points.size()
					points.append((points[a] + points[b]).normalized())
				mid.append(middle[key])
			finer.append_array([corner[0], mid[0], mid[2], corner[1], mid[1], mid[0], corner[2], mid[2], mid[1], mid[0], mid[1], mid[2]])
		faces = finer
	# Godot expects the other direction of rotation.
	for f in range(0, faces.size(), 3):
		var swap := faces[f + 1]
		faces[f + 1] = faces[f + 2]
		faces[f + 2] = swap
	return [points, faces]


# --- Grass

func _blade(tool: SurfaceTool, foot: Vector3, way: Vector3, height: float, width: float, bend: float) -> void:
	var side := way.cross(Vector3.UP).normalized() * width * 0.5
	var points: Array[Vector3] = []
	var heights := [0.0, 0.5, 1.0]
	for h: float in heights:
		var center := foot + Vector3.UP * height * (h - 0.25 * bend * h * h) + way * height * bend * h * h
		var w := 1.0 - h * h
		if h < 1.0:
			points.append(center - side * w)
			points.append(center + side * w)
		else:
			points.append(center)
	var normal := (Vector3.UP + way * 0.3).normalized()
	for t: Array in [[0, 1, 2], [2, 1, 3], [2, 3, 4]]:
		for i: int in t:
			tool.set_normal(normal)
			tool.set_uv(Vector2(heights[i / 2], 1.0))
			tool.set_color(Color.WHITE)
			tool.add_vertex(points[i])


func _grass(number: int) -> SurfaceTool:
	rng.seed = number
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 11:
		var a := rng.randf_range(0.0, TAU)
		var foot := Vector3(cos(a), 0.0, sin(a)) * 0.19 * sqrt(rng.randf())
		var b := a + rng.randf_range(-1.0, 1.0)
		_blade(tool, foot, Vector3(cos(b), 0.0, sin(b)), rng.randf_range(0.16, 0.36), rng.randf_range(0.018, 0.030), rng.randf_range(0.15, 0.75))
	return tool


func _flower(number: int, color: Color) -> SurfaceTool:
	rng.seed = number
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for stem in 3:
		var a := rng.randf_range(0.0, TAU)
		var foot := Vector3(cos(a), 0.0, sin(a)) * rng.randf_range(0.03, 0.14)
		var top := foot * 1.5 + Vector3.UP * rng.randf_range(0.22, 0.38)
		var side := Vector3(-sin(a), 0.0, cos(a)) * 0.006
		_flat(tool, [foot - side, foot + side, top + side, top - side], Vector3.UP, Color(0.24, 0.36, 0.14), [0.0, 0.0, 1.0, 1.0])
		var tilt := Basis(_direction(), rng.randf_range(0.1, 0.5))
		var petals := 7 if number % 3 == 0 else 5
		var size := rng.randf_range(0.035, 0.05)
		for k in petals:
			var b := TAU * k / petals
			var way := tilt * Vector3(cos(b), 0.25, sin(b))
			var wide := tilt * Vector3(-sin(b), 0.0, cos(b)) * size * 2.4 / petals
			_flat(tool, [top, top + way * size * 0.6 + wide, top + way * size * 1.15, top + way * size * 0.6 - wide], tilt * Vector3.UP, color * rng.randf_range(0.88, 1.0), [1.0, 1.0, 1.0, 1.0])
		var heart := Color(0.85, 0.6, 0.1) if number % 3 != 1 else Color(0.6, 0.4, 0.1)
		var x := tilt * Vector3.RIGHT * size * 0.3
		var z := tilt * Vector3.BACK * size * 0.3
		var up := tilt * Vector3.UP * size * 0.25
		_flat(tool, [top + up - x, top + up + z, top + up + x, top + up - z], tilt * Vector3.UP, heart, [1.0, 1.0, 1.0, 1.0])
	return tool


func _flat(tool: SurfaceTool, corners: Array, normal: Vector3, color: Color, heights: Array) -> void:
	for i: int in [0, 1, 2, 0, 2, 3]:
		tool.set_normal(normal)
		tool.set_uv(Vector2(heights[i], 0.0))
		tool.set_color(color.srgb_to_linear())
		tool.add_vertex(corners[i])


# --- Trees. COLOR: way in the wind, random, light, leaf.

func _tube(tool: SurfaceTool, path: Array[Vector3], radii: Array[float], sides: int, soft: Callable) -> void:
	var along := 0.0
	var phase := rng.randf()
	for ring in path.size() - 1:
		var length := path[ring].distance_to(path[ring + 1])
		var axis := (path[ring + 1] - path[ring]).normalized()
		var x := axis.cross(Vector3.FORWARD if absf(axis.z) < 0.9 else Vector3.RIGHT).normalized()
		var z := axis.cross(x)
		for k in sides:
			var quad := []
			for corner: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]:
				var a := TAU * (k + corner.x) / sides
				var way := x * cos(a) + z * sin(a)
				var p := path[ring + corner.y] + way * radii[ring + corner.y]
				quad.append([p, way, Vector2(round(maxf(radii[0] * TAU, 0.5)) * (k + corner.x) / sides, (along + length * corner.y) * 0.7)])
			for i: int in [0, 1, 2, 0, 2, 3]:
				tool.set_normal(quad[i][1])
				tool.set_uv(quad[i][2])
				tool.set_uv2(Vector2.ZERO)
				tool.set_color(Color(soft.call(quad[i][0]), phase, 0.75, 0.0))
				tool.add_vertex(quad[i][0])
		along += length


## A picture of leaves: middle, directions along and across it, half sizes.
func _card(tool: SurfaceTool, middle: Vector3, u: Vector3, v: Vector3, picture: int, crown: Vector3, soft: float, light: float) -> void:
	var phase := rng.randf()
	var corners := [middle - u - v, middle + u - v, middle + u + v, middle - u + v]
	var uvs := [Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)]
	for i: int in [0, 1, 2, 0, 2, 3]:
		tool.set_normal((corners[i] - crown).normalized())
		tool.set_uv(uvs[i])
		tool.set_uv2(Vector2(picture, 0.0))
		tool.set_color(Color(soft, phase, light, 1.0))
		tool.add_vertex(corners[i])


func _broad_tree(number: int, height: float) -> SurfaceTool:
	rng.seed = number
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var soft := func(p: Vector3) -> float: return 0.12 * pow(maxf(p.y, 0.0) / height, 2.0)
	var fork := height * rng.randf_range(0.28, 0.36)
	var lean := Vector3(rng.randf_range(-0.3, 0.3), 0.0, rng.randf_range(-0.3, 0.3))
	var thick := height * 0.026
	_tube(tool, [Vector3(0, -0.4, 0), Vector3(0, 0.15, 0), lean * 0.4 + Vector3.UP * fork * 0.5, lean + Vector3.UP * fork], [thick * 1.7, thick * 1.15, thick * 0.9, thick * 0.8], 9, soft)
	var blobs: Array = []
	var arms := 6
	for i in arms:
		var a := TAU * i / arms + rng.randf_range(-0.35, 0.35)
		var out := height * rng.randf_range(0.17, 0.27)
		var up := height * rng.randf_range(0.55, 0.78)
		if i == 0:
			out = height * 0.04
			up = height * 0.86
		var end := lean + Vector3(cos(a) * out, up, sin(a) * out)
		var knee := (lean + Vector3.UP * fork).lerp(end, 0.5) + Vector3(cos(a), -0.35, sin(a)) * height * 0.03
		_tube(tool, [lean + Vector3.UP * fork * 0.93, knee, end], [thick * 0.62, thick * 0.4, thick * 0.12], 6, soft)
		blobs.append([end, height * rng.randf_range(0.15, 0.20)])
		for twig in 2:
			var to := knee.lerp(end, 0.5) + _direction() * height * 0.13 + Vector3.UP * height * 0.04
			_tube(tool, [knee.lerp(end, 0.2), to], [thick * 0.28, thick * 0.07], 5, soft)
			blobs.append([to, height * rng.randf_range(0.11, 0.15)])
	var crown := lean + Vector3.UP * height * 0.60
	for blob: Array in blobs:
		var center: Vector3 = blob[0]
		var size: float = blob[1]
		for i in int(26.0 * size / (height * 0.15)):
			var way := _direction()
			if way.y < -0.45:
				way.y *= -0.5
			var middle := center + way.normalized() * size * pow(rng.randf_range(0.25, 1.0), 0.45)
			var face := (way + _direction() * 0.7).normalized()
			var u := face.cross(_direction()).normalized()
			var half := height * rng.randf_range(0.055, 0.080)
			# Darker inside and below.
			var light := clampf(0.35 + 0.65 * (middle - crown).length() / (height * 0.36) + 0.25 * way.y, 0.2, 1.0)
			_card(tool, middle, u * half, face.cross(u) * half, 0, center.lerp(crown, 0.55), soft.call(middle) + 0.03, light)
	return tool


func _spruce(number: int, height: float) -> SurfaceTool:
	rng.seed = number
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var soft := func(p: Vector3) -> float: return 0.22 * pow(maxf(p.y, 0.0) / height, 2.0)
	var thick := height * 0.014
	_tube(tool, [Vector3(0, -0.4, 0), Vector3(0, 0.2, 0), Vector3.UP * height * 0.5, Vector3.UP * height * 0.985], [thick * 1.6, thick * 1.15, thick * 0.7, thick * 0.08], 8, soft)
	var y := height * 0.09
	var turn := 0.0
	while y < height * 0.965:
		var t := y / height
		var reach := height * (0.215 * pow(1.0 - t, 0.82) + 0.018)
		var count := maxi(int(round(lerpf(9.0, 5.0, t))), 5)
		for i in count:
			var a := turn + TAU * i / count + rng.randf_range(-0.16, 0.16)
			var length := reach * rng.randf_range(0.82, 1.12)
			var drop := lerpf(0.42, -0.35, t) + rng.randf_range(-0.08, 0.08)
			var way := Vector3(cos(a), -drop, sin(a)).normalized()
			var across := Vector3(-sin(a), 0.0, cos(a))
			var up := across.cross(way).normalized()
			if up.y < 0.0:
				up = -up
			var from := Vector3.UP * y
			var half := length * 0.42
			for roll: float in [0.5, -0.5]:
				var v := (across * cos(roll) + up * sin(roll)) * half
				_card(tool, from + way * length * 0.5, way * length * 0.5, v, 1, Vector3.UP * (y - reach * 0.75), soft.call(from) + 0.025, clampf(0.55 + 0.45 * t + 0.1 * rng.randf(), 0.0, 1.0))
		turn += 2.4
		y += height * lerpf(0.052, 0.030, t)
	_card(tool, Vector3.UP * height * 0.965, Vector3.UP * height * 0.045, Vector3.RIGHT * height * 0.018, 1, Vector3.UP * height * 0.8, 0.22, 1.0)
	_card(tool, Vector3.UP * height * 0.965, Vector3.UP * height * 0.045, Vector3.BACK * height * 0.018, 1, Vector3.UP * height * 0.8, 0.22, 1.0)
	return tool


func _bush(number: int) -> SurfaceTool:
	rng.seed = number
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var soft := func(p: Vector3) -> float: return 0.05 * maxf(p.y, 0.0)
	for i in 6:
		var a := TAU * i / 6.0 + rng.randf_range(-0.4, 0.4)
		_tube(tool, [Vector3(0, -0.1, 0), Vector3(cos(a) * 0.4, rng.randf_range(0.5, 0.8), sin(a) * 0.4)], [0.025, 0.006], 4, soft)
	for i in 46:
		var way := _direction()
		way.y = absf(way.y)
		var middle := Vector3(way.x * 0.62, 0.12 + way.y * 0.72, way.z * 0.62) * pow(rng.randf_range(0.3, 1.0), 0.4)
		var face := (way + _direction() * 0.7).normalized()
		var u := face.cross(_direction()).normalized()
		var half := rng.randf_range(0.20, 0.30)
		_card(tool, middle, u * half, face.cross(u) * half, 3, Vector3(0, 0.05, 0), 0.03, clampf(0.35 + 0.75 * middle.length(), 0.0, 1.0))
	return tool


func _palm(number: int, height: float) -> SurfaceTool:
	rng.seed = number
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var soft := func(p: Vector3) -> float: return 0.3 * pow(maxf(p.y, 0.0) / height, 2.0)
	var bend := Vector3(rng.randf_range(0.6, 1.5), 0.0, rng.randf_range(-0.7, 0.7))
	var path: Array[Vector3] = [Vector3(0, -0.5, 0)]
	var radii: Array[float] = [0.24]
	for i in 11:
		var t := i / 10.0
		path.append(bend * t * t + Vector3.UP * height * t)
		radii.append(lerpf(0.19, 0.10, t) * (1.0 + 0.06 * (i % 2)))
	_tube(tool, path, radii, 8, soft)
	var top := path[-1]
	for i in 17:
		var a := i * 2.4 + rng.randf_range(-0.15, 0.15)
		var rise := lerpf(1.15, -0.45, i / 16.0)
		var length := rng.randf_range(2.3, 2.9)
		var out := Vector3(cos(a), 0.0, sin(a))
		var across := Vector3(-sin(a), 0.0, cos(a))
		var points: Array[Vector3] = []
		for k in 7:
			var t := k / 6.0
			var angle := rise - 1.5 * t
			points.append((points[-1] if k else top) + (out * cos(angle) + Vector3.UP * sin(angle)) * (length / 6.0 if k else 0.0))
		var phase := rng.randf()
		for k in 6:
			for side: float in [-1.0, 1.0]:
				# Both halves hang down from the rib.
				var quad := [points[k], points[k + 1], points[k + 1] + (across * side - Vector3.UP * 0.45) * 0.52, points[k] + (across * side - Vector3.UP * 0.45) * 0.52]
				var uvs := [Vector2(k / 6.0, 0.5), Vector2((k + 1) / 6.0, 0.5), Vector2((k + 1) / 6.0, 0.5 + 0.5 * side), Vector2(k / 6.0, 0.5 + 0.5 * side)]
				for c: int in [0, 1, 2, 0, 2, 3]:
					tool.set_normal((quad[c] - top + Vector3.UP * 1.6).normalized())
					tool.set_uv(uvs[c])
					tool.set_uv2(Vector2(2.0, 0.0))
					tool.set_color(Color(0.28 + 0.10 * k / 6.0, phase, lerpf(0.65, 1.0, k / 6.0), 1.0))
					tool.add_vertex(quad[c])
	return tool
