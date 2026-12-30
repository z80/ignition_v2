@tool
extends EditorPlugin
## Edits the ground of a planet in the 3D view. Select a World (IgnWorldView) to use it:
## choose an object and click on the ground, drag its handle to move it, press Delete to remove it.

const KINDS: PackedStringArray = ["Hill", "Mesa", "Crater", "Flat", "Canyon", "Cave", "Arch", "Volcano", "Village", "Track", "Works", "Shield Volcano", "Basin"]
const HANDLE_SIZE := 9.0

var export_module: EditorExportPlugin = preload("export_module.gd").new()
var world: IgnWorldView
var bar: HBoxContainer
var kind_button: OptionButton
var message: Label
var selected: IgnTerrainStamp
var dragging := false
var delete_is_held := false
var drag_start: Vector2 ## Latitude and longitude before dragging.
var changed_systems: Array[IgnSystemDef] = []


func _enter_tree() -> void:
	add_export_plugin(export_module)
	bar = HBoxContainer.new()
	bar.add_child(VSeparator.new())
	kind_button = OptionButton.new()
	kind_button.tooltip_text = "Click on the ground to place this object."
	kind_button.add_item("Select and move")
	for kind in KINDS:
		kind_button.add_item("Place: " + kind)
	bar.add_child(kind_button)
	_add_button("Go here", "Moves the world so that the middle of the view becomes the place where you stand.", _go_to_middle)
	_add_button("Ground", "Look from the height of the eyes.", _set_altitude.bind(1.7))
	_add_button("1 km", "Look from a height of one kilometre.", _set_altitude.bind(1000.0))
	_add_button("Orbit", "Look from a height of 60 kilometres.", _set_altitude.bind(60000.0))
	message = Label.new()
	bar.add_child(message)
	bar.hide()
	add_control_to_container(CONTAINER_SPATIAL_EDITOR_MENU, bar)


func _exit_tree() -> void:
	remove_export_plugin(export_module)
	remove_control_from_container(CONTAINER_SPATIAL_EDITOR_MENU, bar)
	bar.queue_free()


func _add_button(text: String, tooltip: String, action: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.flat = true
	button.tooltip_text = tooltip
	button.pressed.connect(action)
	bar.add_child(button)


func _handles(object: Object) -> bool:
	return object is IgnWorldView


func _edit(object: Object) -> void:
	world = object as IgnWorldView
	selected = null
	dragging = false
	update_overlays()


func _make_visible(visible: bool) -> void:
	bar.visible = visible
	if not visible:
		world = null
		selected = null
	update_overlays()


func _save_external_data() -> void:
	# The planets are stored in the file of the system, not in the scene.
	for system in changed_systems:
		if system.resource_path != "":
			ResourceSaver.save(system)
	changed_systems.clear()


# --- Where to look

func _go_to_middle() -> void:
	var camera := EditorInterface.get_editor_viewport_3d(0).get_camera_3d()
	var way := world.look_for_ground(camera.global_position, -camera.global_basis.z)
	if way < 0.0:
		message.text = "There is no ground in the middle of the view."
		return
	_go_to(world.get_place(camera.global_position - camera.global_basis.z * way))


func _go_to(place: Vector2) -> void:
	var undo := get_undo_redo()
	undo.create_action("Go to another place", UndoRedo.MERGE_DISABLE, world)
	undo.add_do_property(world, &"body", world.get_reference())
	undo.add_do_property(world, &"latitude", place.x)
	undo.add_do_property(world, &"longitude", place.y)
	undo.add_undo_property(world, &"body", world.body)
	undo.add_undo_property(world, &"latitude", world.latitude)
	undo.add_undo_property(world, &"longitude", world.longitude)
	undo.commit_action()
	update_overlays()


func _set_altitude(value: float) -> void:
	var undo := get_undo_redo()
	undo.create_action("Change altitude", UndoRedo.MERGE_DISABLE, world)
	undo.add_do_property(world, &"altitude", value)
	undo.add_undo_property(world, &"altitude", world.altitude)
	undo.commit_action()
	update_overlays()


# --- Objects

func _get_terrain() -> IgnTerrainDef:
	var def := world.get_body_def() if world else null
	return def.terrain if def else null


func _mark_changed() -> void:
	if world.system not in changed_systems:
		changed_systems.append(world.system)
	EditorInterface.mark_scene_as_unsaved()
	update_overlays()


func _handle_position(camera: Camera3D, stamp: IgnTerrainStamp) -> Vector2:
	var point := world.get_point(stamp.latitude, stamp.longitude)
	if camera.is_position_behind(point) or point.length() > 3.0e5:
		return Vector2(INF, INF)
	return camera.unproject_position(point)


func _find_handle(camera: Camera3D, mouse: Vector2) -> IgnTerrainStamp:
	var terrain := _get_terrain()
	if terrain:
		for stamp: IgnTerrainStamp in terrain.stamps:
			if stamp and _handle_position(camera, stamp).distance_to(mouse) < HANDLE_SIZE + 4.0:
				return stamp
	return null


func _ground_under(camera: Camera3D, mouse: Vector2) -> Variant:
	var from := camera.project_ray_origin(mouse)
	var direction := camera.project_ray_normal(mouse)
	var way := world.look_for_ground(from, direction)
	return null if way < 0.0 else world.get_place(from + direction * way)


func _forward_3d_gui_input(camera: Camera3D, event: InputEvent) -> int:
	if world == null:
		return AFTER_GUI_INPUT_PASS
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if not event.pressed:
			if dragging:
				_finish_dragging()
				return AFTER_GUI_INPUT_STOP
			return AFTER_GUI_INPUT_PASS
		if kind_button.selected > 0:
			_place(camera, event.position, kind_button.selected - 1)
			return AFTER_GUI_INPUT_STOP
		var stamp := _find_handle(camera, event.position)
		if stamp:
			_select(stamp)
			dragging = true
			drag_start = Vector2(stamp.latitude, stamp.longitude)
			return AFTER_GUI_INPUT_STOP
	elif event is InputEventMouseMotion and dragging:
		var place: Variant = _ground_under(camera, event.position)
		if place != null:
			selected.latitude = place.x
			selected.longitude = place.y
			update_overlays()
		return AFTER_GUI_INPUT_STOP
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE and selected:
		selected = null
		update_overlays()
	return AFTER_GUI_INPUT_PASS


## Delete is taken here, before the editor sees it. Otherwise the Scene panel would react too, and
## ask whether to delete the whole World.
func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or key.keycode != KEY_DELETE:
		return
	if not key.pressed:
		delete_is_held = false
	elif key.echo and delete_is_held:
		get_viewport().set_input_as_handled() # The key is still down after removing an object.
	elif world and selected and not dragging and _is_ours(get_viewport().gui_get_focus_owner()):
		delete_is_held = true
		_remove(selected)
		get_viewport().set_input_as_handled()


## True if the keyboard belongs to the 3D view or to the properties of the object, but not while
## text is edited, and not in other panels such as Scene or FileSystem.
func _is_ours(focus: Control) -> bool:
	if focus == null:
		return true
	if focus is LineEdit or focus is TextEdit:
		return false
	if EditorInterface.get_inspector().is_ancestor_of(focus):
		return true
	# The 3D editor is what contains both its view and our buttons.
	var editor: Node = EditorInterface.get_editor_viewport_3d(0)
	while editor and not editor.is_ancestor_of(bar):
		editor = editor.get_parent()
	return editor != null and editor.is_ancestor_of(focus)


func _select(stamp: IgnTerrainStamp) -> void:
	selected = stamp
	# Only the inspector: the world stays the edited object.
	EditorInterface.inspect_object(stamp, "", true)
	update_overlays()


func _place(camera: Camera3D, mouse: Vector2, kind: int) -> void:
	var terrain := _get_terrain()
	if terrain == null:
		message.text = "This planet has no terrain yet. Give its definition an IgnTerrainDef."
		return
	var place: Variant = _ground_under(camera, mouse)
	if place == null:
		return
	message.text = ""
	var stamp := IgnTerrainStamp.new()
	stamp.kind = kind
	stamp.latitude = place.x
	stamp.longitude = place.y
	# As large as it is easy to see from here.
	var away := camera.global_position.distance_to(world.get_point(place.x, place.y))
	stamp.size = clampf(snappedf(away * 0.2, 1.0), 5.0, 30000.0)
	stamp.height = snappedf(stamp.size * ([0.4, 0.5, 0.25, 0.0, 0.12, 0.6, 0.8, 0.23, 0.0, 0.02, 0.0, 0.10, 0.08] as Array[float])[kind], 0.1)
	if kind == 5: # A cave starts at the click. Turn points into the hill.
		stamp.size = clampf(stamp.size, 40.0, 2000.0)
		stamp.cave_settings = IgnCaveSettings.new()
		stamp.height = snappedf(0.11 * stamp.size, 0.1)
		stamp.roughness = 0.55
	stamp.seed = randi() % 10000
	var after := terrain.stamps.duplicate()
	after.append(stamp)
	_set_stamps(terrain, after, "Place " + KINDS[kind].to_lower())
	kind_button.select(0)
	_select(stamp)


func _remove(stamp: IgnTerrainStamp) -> void:
	var terrain := _get_terrain()
	var after := terrain.stamps.duplicate()
	after.erase(stamp)
	selected = null
	_set_stamps(terrain, after, "Remove object")


func _set_stamps(terrain: IgnTerrainDef, after: Array, name: String) -> void:
	var undo := get_undo_redo()
	undo.create_action(name, UndoRedo.MERGE_DISABLE, world)
	undo.add_do_property(terrain, &"stamps", after)
	undo.add_undo_property(terrain, &"stamps", terrain.stamps)
	undo.add_do_method(self, &"_mark_changed")
	undo.add_undo_method(self, &"_mark_changed")
	undo.commit_action()


func _finish_dragging() -> void:
	dragging = false
	if drag_start == Vector2(selected.latitude, selected.longitude):
		return
	var undo := get_undo_redo()
	undo.create_action("Move object", UndoRedo.MERGE_DISABLE, world)
	undo.add_do_property(selected, &"latitude", selected.latitude)
	undo.add_do_property(selected, &"longitude", selected.longitude)
	undo.add_undo_property(selected, &"latitude", drag_start.x)
	undo.add_undo_property(selected, &"longitude", drag_start.y)
	undo.add_do_method(self, &"_mark_changed")
	undo.add_undo_method(self, &"_mark_changed")
	undo.commit_action()


func _forward_3d_draw_over_viewport(overlay: Control) -> void:
	var terrain := _get_terrain()
	if terrain == null:
		return
	var camera := EditorInterface.get_editor_viewport_3d(0).get_camera_3d()
	var font := overlay.get_theme_default_font()
	for stamp: IgnTerrainStamp in terrain.stamps:
		if stamp == null:
			continue
		var at := _handle_position(camera, stamp)
		if not at.is_finite():
			continue
		var chosen := stamp == selected
		if chosen:
			_draw_border(overlay, camera, stamp)
		overlay.draw_circle(at, HANDLE_SIZE, Color(0, 0, 0, 0.6))
		overlay.draw_circle(at, HANDLE_SIZE - 2.0, Color(1.0, 0.75, 0.2) if chosen else Color(0.9, 0.9, 0.9))
		overlay.draw_string_outline(font, at + Vector2(14, 5), KINDS[stamp.kind], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 4, Color.BLACK)
		overlay.draw_string(font, at + Vector2(14, 5), KINDS[stamp.kind], HORIZONTAL_ALIGNMENT_LEFT, -1, 14)


## The circle on the ground inside which the object acts.
func _draw_border(overlay: Control, camera: Camera3D, stamp: IgnTerrainStamp) -> void:
	var per_degree := deg_to_rad(world.get_body_def().radius_km * 1000.0)
	var size := stamp.size * (2.0 if stamp.kind == 2 else 1.0)
	var before := Vector2(INF, INF)
	for i in 49:
		var angle := TAU * i / 48.0
		var point := world.get_point(stamp.latitude + sin(angle) * size / per_degree,
			stamp.longitude + cos(angle) * size / per_degree / maxf(cos(deg_to_rad(stamp.latitude)), 0.01))
		var at := Vector2(INF, INF) if camera.is_position_behind(point) else camera.unproject_position(point)
		if at.is_finite() and before.is_finite():
			overlay.draw_line(before, at, Color(1.0, 0.75, 0.2, 0.9), 2.0, true)
		before = at


func _process(_delta: float) -> void:
	if world and _get_terrain() and not _get_terrain().stamps.is_empty():
		update_overlays() # The camera may have moved.
