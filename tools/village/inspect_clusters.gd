extends SceneTree
## S5: repeat the S2d inspection with blended corridors, square and retaining walls.
## Run with Forward+ from the project root. See docs/building.md.

const CELLS := 576
const SIDE := CELLS + 1
const TILE := Vector2i(960, 540)
const GRADES := [0, 7, 18]
const VIEWS := ["Aerial", "Shop entrance", "Downhill house", "Rear bank  /  side", "Square and cross street"]
const OUTPUT := "res://../docs/images/settlement_s5.jpg"


class SampleVillage extends Village:
	# Use the real asset assembly without world streaming, physics or resident AI.
	func _ready() -> void:
		set_process(false)
		_body = StaticBody3D.new()
		add_child(_body)
		var groups := {}
		for house: Dictionary in plan.houses:
			var at: Vector2 = house.at
			var pos := Vector3(at.x, house.base_m - plan.elevation_m, at.y)
			var chance := RandomNumberGenerator.new()
			chance.seed = house.seed
			groups.get_or_add(house.kind, []).append([Transform3D(Basis(Vector3.UP, house.turn), pos), get_colors(chance)])
		for kind: int in groups:
			_add_group(_model(HOUSES[kind]), groups[kind], LOOK)
		_build_retaining_walls()
		_build_things()

	func get_ground(x: float, z: float) -> float:
		var grid: PackedVector2Array = plan.preview_grid
		var uv := Vector2(x, z) / float(plan.preview_step_m) + Vector2.ONE * (CELLS / 2)
		var ix := clampi(floori(uv.x), 0, CELLS - 1)
		var iz := clampi(floori(uv.y), 0, CELLS - 1)
		var i := iz * SIDE + ix
		# Match the two triangles used by the actual inspection mesh.
		var u := uv.x - ix
		var v := uv.y - iz
		if u + v <= 1.0:
			return grid[i].x * (1.0 - u - v) + u * grid[i + 1].x + v * grid[i + SIDE].x
		return grid[i + SIDE + 1].x * (u + v - 1.0) + (1.0 - u) * grid[i + SIDE].x + (1.0 - v) * grid[i + 1].x


func _initialize() -> void:
	_run.call_deferred()


func _proposal(grade: int) -> Dictionary:
	# A broad, smooth symmetric mask at the equator. Its derivative at the centre
	# sets the northward incline. The survey measures the resulting grade independently.
	var terrain := IgnTerrainDef.new()
	var base := IgnTerrainLayer.new()
	base.shape = 3
	base.height = 80.0
	var hill := IgnTerrainLayer.new()
	hill.shape = 3
	hill.height = grade * 0.01 * 800.0 / 0.75
	hill.region_latitude = 90.0
	hill.region_inner = rad_to_deg(acos(0.004))
	hill.region_outer = rad_to_deg(acos(-0.004))
	hill.outside_weight = 0.0
	terrain.layers = [base, hill]
	return terrain.plan_cluster(200.0, 0.0, 0.0, 44.0, 8, true, 16, 0.0, true, CELLS)


func _surface(plan: Dictionary) -> MeshInstance3D:
	var grid: PackedVector2Array = plan.preview_grid
	var step: float = plan.preview_step_m
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var grass := Color("87a65d")
	var dirt := Color("c8aa80")
	var bank := Color("977650")
	for z in SIDE:
		for x in SIDE:
			var i := z * SIDE + x
			var dx := grid[i + int(x < CELLS)].x - grid[i - int(x > 0)].x
			var dz := grid[i + SIDE * int(z < CELLS)].x - grid[i - SIDE * int(z > 0)].x
			var normal := Vector3(-dx, 2 * step, -dz).normalized()
			var point := Vector3((x - CELLS / 2) * step, grid[i].x, (z - CELLS / 2) * step)
			vertices.append(point)
			normals.append(normal)
			var tint := grass.lerp(bank, smoothstep(0.12, 0.42, 1.0 - normal.y))
			tint = tint.lerp(dirt, 1.0 - smoothstep(-0.10, 0.16, grid[i].y))
			var grain := 0.035 * sin(x * 132.7 + z * 58.9 + sin(x * z))
			colors.append(tint.lightened(grain))
			if x < CELLS and z < CELLS:
				indices.append_array(PackedInt32Array([i, i + 1, i + SIDE, i + 1, i + SIDE + 1, i + SIDE]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 1.0
	instance.material_override = mat
	return instance


func _view(camera: Camera3D, village: SampleVillage, index: int) -> void:
	camera.fov = 51.0
	if index == 0:
		camera.position = Vector3(14, 60, 50)
		camera.look_at(Vector3(0, 1, 0))
		return
	if index == 4:
		camera.position = Vector3(10, village.get_ground(10, 1) + 2.5, 1)
		camera.look_at(Vector3(0, 0.7, -4))
		return
	var side := 1 if index == 2 else -1
	var at := Vector2(15, 0)
	for h: Dictionary in village.plan.houses:
		if signf(h.at.y) == side and absf(h.at.x - 15) < 0.01:
			at = h.at
	var eye := Vector2(21.5 if index == 1 else 7.5, -side * 1.7)
	var target := Vector2(at.x, at.y - side * 3.4)
	if index == 3:
		eye = Vector2(23.0, at.y + side * 8.0)
		target = Vector2(at.x, at.y + side * 4.0)
		camera.position = Vector3(eye.x, village.get_ground(eye.x, eye.y) + 5.5, eye.y)
		camera.look_at(Vector3(target.x, village.get_ground(target.x, target.y) + 0.45, target.y))
		return
	camera.position = Vector3(eye.x, village.get_ground(eye.x, eye.y) + 1.65, eye.y)
	camera.look_at(Vector3(target.x, village.get_ground(target.x, target.y) + 1.55, target.y))


func _inspect(village: SampleVillage) -> bool:
	var min_cover := INF
	var max_burial := -INF
	var worst_gap := 0.0
	var worst_prop := ""
	var plan := village.plan
	for house: Dictionary in plan.houses:
		var mesh := Settlement._model(Village.HOUSES[house.kind])
		var verts: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for vert in verts:
			if vert.y > -1.29:
				continue
			var p: Vector2 = house.at + Vector2(vert.x, vert.z).rotated(-house.turn)
			var level: float = village.get_ground(p.x, p.y) - (house.base_m - plan.elevation_m)
			min_cover = minf(min_cover, level - vert.y)
			max_burial = maxf(max_burial, level)
	for prop: Dictionary in plan.things:
		var kind: StringName = Village.THINGS[prop.kind]
		if kind not in [&"bench", &"well", &"lamp"]:
			continue
		var mesh := Settlement._model(kind)
		var base := village.get_ground(prop.at.x, prop.at.y)
		var bottom := mesh.get_aabb().position.y
		var verts: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for vert in verts:
			if vert.y > bottom + 0.01:
				continue
			var p: Vector2 = prop.at + Vector2(vert.x, vert.z).rotated(-prop.turn)
			var gap := base + vert.y - village.get_ground(p.x, p.y)
			if gap > worst_gap:
				worst_gap = gap
				worst_prop = str(kind)
	print("S5 min foundation cover=", min_cover, " max burial=", max_burial, " prop bottom gap=", worst_gap, " ", worst_prop)
	return is_finite(min_cover) and min_cover >= 0.15 and max_burial <= 0.1 and worst_gap < 0.01


func _run() -> void:
	if not RenderingServer.get_rendering_device():
		push_error("Run the inspection with Forward+ and a window")
		quit(1)
		return
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	root.content_scale_size = TILE
	root.msaa_3d = Viewport.MSAA_4X
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("b7d5ed")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("e3efff")
	env.ambient_light_energy = 0.72
	env.ssao_enabled = true
	var world := WorldEnvironment.new()
	world.environment = env
	root.add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-41, -35, 0)
	sun.light_color = Color("fff1d6")
	sun.light_energy = 1.45
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 155.0
	root.add_child(sun)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	var bar := ColorRect.new()
	bar.color = Color("152a3c")
	bar.size = Vector2(TILE.x, 48)
	root.add_child(bar)
	var label := Label.new()
	label.position = Vector2(19, 6)
	label.add_theme_font_size_override("font_size", 24)
	bar.add_child(label)
	var sheet := Image.create(TILE.x * GRADES.size(), TILE.y * VIEWS.size(), false, Image.FORMAT_RGB8)
	var passed := true
	for column in GRADES.size():
		var grade: int = GRADES[column]
		var plan := _proposal(grade)
		if plan.is_empty() or plan.houses.size() != 9 or absf(plan.north_grade - grade * 0.01) > 0.001:
			push_error("Unexpected plot fit or incline at %d%%" % grade)
			quit(1)
			return
		var village := SampleVillage.new()
		village.plan = plan
		village.add_child(_surface(plan))
		root.add_child(village)
		if not _inspect(village):
			passed = false
		var pads := 0
		var peak := 0.0
		for house: Dictionary in plan.houses:
			pads += int(house.pad)
			peak = maxf(peak, house.peak_path_grade)
		print("S5 grade=", plan.north_grade, " pads=", pads, " peak=", peak, " wall sections=", plan.walls.size(), " checked=", plan.surface_valid)
		passed = passed and plan.surface_valid
		for row in VIEWS.size():
			_view(camera, village, row)
			label.text = "%d%% grade    /    %s" % [grade, VIEWS[row]]
			for frame in 5:
				await RenderingServer.frame_post_draw
			var capture := root.get_texture().get_image()
			capture.convert(Image.FORMAT_RGB8)
			sheet.blit_rect(capture, Rect2i(Vector2i.ZERO, TILE), Vector2i(column * TILE.x, row * TILE.y))
		village.free()
	var result := sheet.save_jpg(ProjectSettings.globalize_path(OUTPUT), 0.96)
	quit(0 if result == OK and passed else 1)
