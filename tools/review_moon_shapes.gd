extends SceneTree
## Godot Forward+ silhouette review. Each row is an in-memory variant of the playable system.
## --path game --windowed --resolution 1920x960 --script ../tools/review_moon_shapes.gd -- moon-shapes-p2
## Columns per moon: Mars-facing end, east side, north pole. Same orthographic scale in radii.

const HOME := "res://bodies/home_system.tres"


func _initialize() -> void:
	_review.call_deferred()


func _variant(terrain: IgnTerrainDef, row: int, phobos: bool) -> void:
	match row:
		0: # Same axes, no facets, gentle deformation.
			terrain.shape_faces = PackedVector4Array()
			terrain.shape_distortion_m *= 0.35
		1: # Playable variant.
			pass
		2: # More extreme proportions and deeper cuts.
			terrain.shape_axes_m *= Vector3(1.11, 0.96, 1.0)
			terrain.shape_distortion_m *= 1.35 if phobos else 1.6
			terrain.shape_seed += 6
			var faces := terrain.shape_faces
			for i in faces.size():
				faces[i].z *= 0.93
				faces[i].w *= 0.55
			terrain.shape_faces = faces


func _review() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not args[0].is_valid_filename() or DisplayServer.get_name() == "headless":
		push_error("Supply a new sheet name after -- and run with graphics")
		quit(1)
		return
	var path := ProjectSettings.globalize_path("res://../docs/images/%s.jpg" % args[0]).simplify_path()
	if FileAccess.file_exists(path):
		push_error("Already exists: " + path)
		quit(1)
		return
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 9.6
	camera.position.z = 10.0
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.background_color = Color("0b1019")
	camera.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	camera.environment.ambient_light_color = Color.WHITE
	camera.environment.ambient_light_energy = 0.27
	root.add_child(camera)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-37, -43, 0)
	sun.light_energy = 0.95
	root.add_child(sun)
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.68, 0.69, 0.72)
	stone.roughness = 1.0
	for row in 3:
		var system: IgnSystemDef = load(HOME).duplicate(true)
		var selected: Array[IgnBodyDef] = []
		for body in system.bodies:
			if body.id in [&"sun", &"rust", &"phobos", &"deimos"]:
				selected.append(body)
				if body.id == &"rust":
					body.terrain = null
				elif body.terrain:
					_variant(body.terrain, row, body.id == &"phobos")
		system.bodies = selected
		var view := IgnSpaceView.new()
		view.system = system
		view.visible = false
		root.add_child(view)
		var n := 0
		for child in view.get_children(true):
			if not child is MeshInstance3D or not child.material_override.get_shader_parameter("shaped"):
				continue
			var body := selected[2 + n]
			var mesh: Mesh = child.mesh
			var box := mesh.get_aabb()
			print(row, " ", body.display_name, " axis-aligned span in km: ", box.size * body.radius_km)
			for side in 3:
				var sample := MeshInstance3D.new()
				sample.mesh = mesh
				sample.material_override = stone
				var tip := Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(body.terrain.shape_longitude))
				var east := Vector3.UP.cross(tip)
				var from: Vector3 = [tip, east, Vector3.UP][side]
				sample.basis = Basis.looking_at(-from, east if side == 2 else Vector3.UP).inverse()
				sample.position = Vector3((n * 3 + side - 2.5) * 3.2, (1 - row) * 3.2, 0)
				root.add_child(sample)
			n += 1
		view.queue_free()
		if n != 2:
			push_error("Missing shaped map mesh")
			quit(1)
			return
	for frame in 8:
		await RenderingServer.frame_post_draw
	var result := root.get_texture().get_image().save_jpg(path, 0.96)
	print(path, ": ", error_string(result))
	quit(0 if result == OK else 1)
