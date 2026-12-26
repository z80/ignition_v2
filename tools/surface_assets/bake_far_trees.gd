extends SceneTree
## Takes the pictures of the trees that are shown far away: eight sides of each, once the colour
## and once the direction of the surface, so they are lit like the real ones.
##
##     godot --path game --script <full path>/tools/surface_assets/bake_far_trees.gd
##
## Needs a window for a moment. The rows and sizes belong into the far materials; they are printed.

const FOLDER := "res://world/nature/"
const TREES := [["broad_tree_1", "broad_tree"], ["broad_tree_2", "broad_tree"], ["spruce_1", "spruce"], ["spruce_2", "spruce"], ["palm_1", "palm"], ["palm_2", "palm"]]
const TILE := 256
const FINER := 4


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var view := SubViewport.new()
	view.size = Vector2i.ONE * TILE * FINER
	view.transparent_bg = true
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.far = 200.0
	view.add_child(camera)
	var tree := MeshInstance3D.new()
	view.add_child(tree)
	var sheets: Array[Image] = []
	for kind in 2:
		sheets.append(Image.create_empty(TILE * 8, TILE * TREES.size(), false, Image.FORMAT_RGBA8))
	var sizes := []
	for row in TREES.size():
		tree.mesh = load(FOLDER + TREES[row][0] + ".res")
		var material: ShaderMaterial = load(FOLDER + TREES[row][1] + ".tres").duplicate()
		material.set_shader_parameter("ground_colors", load("res://addons/ignition/textures/ground_color.jpg"))
		tree.material_override = material
		var box := tree.mesh.get_aabb()
		var wide := 2.0 * maxf(maxf(absf(box.position.x), absf(box.end.x)), maxf(absf(box.position.z), absf(box.end.z)))
		var size := maxf(box.end.y, wide) * 1.03
		sizes.append(snappedf(size, 0.001))
		camera.size = size
		for side in 8:
			var angle := TAU * side / 8.0
			var way := Vector3(sin(angle), 0.0, cos(angle))
			camera.look_at_from_position(way * 60.0 + Vector3.UP * size * 0.5, Vector3.UP * size * 0.5)
			for kind in 2:
				material.set_shader_parameter("bake", kind + 1)
				for i in 3:
					await process_frame
				var picture := view.get_texture().get_image()
				picture.convert(Image.FORMAT_RGBA8)
				picture.fix_alpha_edges()
				picture.resize(TILE, TILE, Image.INTERPOLATE_LANCZOS)
				sheets[kind].blit_rect(picture, Rect2i(0, 0, TILE, TILE), Vector2i(side, row) * TILE)
	for kind in 2:
		sheets[kind].fix_alpha_edges()
		sheets[kind].save_png(FOLDER + ["far_trees_color.png", "far_trees_direction.png"][kind])
	print("SIZES ", sizes)
	quit()
