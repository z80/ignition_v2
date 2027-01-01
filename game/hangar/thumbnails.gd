class_name Thumbnails
extends Node
## Small pictures of all parts, made once from the parts themselves.

signal ready_for(id: StringName, picture: Texture2D)

const SIZE := 160

var _pictures: Dictionary[StringName, Texture2D] = {}


func get_picture(id: StringName) -> Texture2D:
	return _pictures.get(id)


func make_all() -> void:
	if DisplayServer.get_name() == "headless" or not _pictures.is_empty():
		return
	var camera := _studio()
	var port := camera.get_parent() as SubViewport
	for info in PartCatalogue.get_all():
		var part := PartCatalogue.make(info.id)
		port.add_child(part)
		var look := Vector3(-0.55, -0.42, -1.0).normalized()
		var middle := Vector3(info.radius if info.goes_on_walls else 0.0, info.height * 0.5, 0.0)
		if part is WingPart:
			middle = (part.get_node("Model") as MeshInstance3D).get_aabb().get_center()
			look = Vector3(-0.12, -0.20, -1.0).normalized()
		if part.has_method(&"align_axle"):
			part.rotation.z = -PI / 2
			part.align_axle(Transform3D(Basis(Vector3.UP, PI / 2), Vector3.ZERO))
			middle = Vector3.DOWN * (part.axle.x + 0.24) * 0.5
		elif info.id == &"propeller":
			look = Vector3(-0.30, -1.0, -0.32).normalized()
		if info.legs:
			middle = Vector3(0.0, 0.9, 0.0)
		camera.global_transform = Transform3D(Basis.looking_at(look), middle - look * 12.0)
		camera.size = maxf(maxf(info.height, 1.8 if info.legs else 0.0), info.radius * 2.0) * 1.22 + 0.15
		if part is WingPart:
			camera.size = (part.get_node("Model") as MeshInstance3D).get_aabb().get_longest_axis_size() * 1.20
		elif part.has_method(&"align_axle"):
			camera.size = part.axle.x + 0.62
		elif info.id == &"propeller":
			camera.size = 2.52
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		if not is_inside_tree():
			return
		var picture := ImageTexture.create_from_image(port.get_texture().get_image())
		_pictures[info.id] = picture
		ready_for.emit(info.id, picture)
		part.free()
	port.queue_free()


## Photograph the complete assembly, not just the part at the attachment point.
func photograph(assembly: VesselDesign, picture: TextureRect, pixels := SIZE) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var camera := _studio(pixels)
	var port := camera.get_parent() as SubViewport
	var model := Node3D.new()
	if assembly.horizontal:
		model.basis = BuildDesk.LEVEL
	port.add_child(model)
	var parts := assembly.build_parts(model)
	var look := Vector3(-0.48, -0.32, -1.0).normalized()
	if assembly.horizontal:
		look = Vector3(-0.72, -1.25, 0.64).normalized()
	var view := Basis.looking_at(look)
	var bounds := AABB()
	for part in parts:
		for mesh: MeshInstance3D in part.get_own("MeshInstance3D"):
			if mesh.mesh == null or not mesh.is_visible_in_tree():
				continue
			var box := Transform3D(view.transposed(), Vector3.ZERO) * mesh.global_transform * mesh.get_aabb()
			bounds = bounds.merge(box) if bounds.has_surface() else box
	var span := maxf(bounds.size.length(), 0.5)
	camera.global_transform = Transform3D(view, view * bounds.get_center() - look * span)
	camera.size = maxf(0.5, maxf(bounds.size.x, bounds.size.y) * 1.08)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	if is_instance_valid(picture) and picture.is_inside_tree():
		picture.texture = ImageTexture.create_from_image(port.get_texture().get_image())
	port.queue_free()


func _studio(pixels := SIZE) -> Camera3D:
	var port := SubViewport.new()
	port.size = Vector2i(pixels, pixels)
	port.own_world_3d = true
	port.transparent_bg = true
	port.msaa_3d = Viewport.MSAA_4X
	port.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(port)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	port.add_child(camera)
	for about: Array in [[Vector3(-0.8, -0.7, -0.5), 1.5], [Vector3(0.9, -0.2, -0.4), 0.45]]:
		var light := DirectionalLight3D.new()
		light.basis = Basis.looking_at(about[0])
		light.light_energy = about[1]
		port.add_child(light)
	var around := WorldEnvironment.new()
	around.environment = Environment.new()
	around.environment.background_mode = Environment.BG_CLEAR_COLOR
	around.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	around.environment.ambient_light_color = Color(0.6, 0.68, 0.8)
	around.environment.ambient_light_energy = 0.6
	port.add_child(around)
	return camera
