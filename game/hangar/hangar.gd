class_name Hangar
extends Node3D
## The hall beside the launch pad. The astronaut walks in, then building begins.

signal launched(design: VesselDesign)
signal left

const SOUNDS := {
	&"put": preload("res://hangar/sounds/put.wav"),
	&"take": preload("res://hangar/sounds/take.wav"),
	&"no": preload("res://hangar/sounds/no.wav"),
}

var desk := BuildDesk.new()
var camera := BuildCamera.new()
var screen := BuildScreen.new()
var planner := TransferPanel.new()
var agency: Agency ## Who can fly. Null: this hall stands alone.

var _layer := CanvasLayer.new()
var _cable: MeshInstance3D
var _mass_mark: Node3D
var _air_mark: Node3D
var _reach := Vector2.ZERO
var _sounds: Dictionary[StringName, AudioStreamPlayer] = {}


func _ready() -> void:
	desk.position.y = 0.15
	desk.camera = camera
	add_child(desk)
	camera.top_level = false
	add_child(camera)
	screen.desk = desk
	screen.launch.connect(_on_launch)
	screen.leave.connect(func() -> void:
		close()
		left.emit())
	var marks := preload("res://hangar/build_marks.gd").new()
	marks.desk = desk
	_layer.add_child(marks) # Behind the lists at both sides.
	_layer.add_child(screen)
	screen.planner = planner
	screen.add_child(planner)
	_layer.layer = 2
	_layer.hide()
	add_child(_layer)
	desk.changed.connect(_on_changed)
	desk.design_opened.connect(_frame_rocket)
	desk.layout_changed.connect(_frame_rocket)
	desk.lifted.connect(camera.follow)
	desk.panned.connect(camera.pan)
	desk.hand_changed.connect(_on_changed)
	for sound: StringName in SOUNDS:
		var player := AudioStreamPlayer.new()
		player.stream = SOUNDS[sound]
		player.volume_db = -10.0
		player.bus = Sound.EFFECTS
		add_child(player)
		_sounds[sound] = player
	desk.did.connect(func(what: StringName) -> void: _sounds[what].play())
	_cable = MeshInstance3D.new()
	_cable.mesh = CylinderMesh.new()
	_cable.mesh.top_radius = 0.03
	_cable.mesh.bottom_radius = 0.03
	_cable.mesh.height = 1.0
	_cable.material_override = preload("res://parts/models/paint_dark.tres")
	add_child(_cable)
	_mass_mark = _make_mark(Color(1.0, 0.85, 0.2))
	_air_mark = _make_mark(Color(0.3, 0.7, 1.0))
	set_process(false)
	set_process_unhandled_input(false)
	_cable.hide()


func _exit_tree() -> void:
	for player: AudioStreamPlayer in _sounds.values():
		player.stop()


func _make_mark(color: Color) -> Node3D:
	var out := MeshInstance3D.new()
	var ball := SphereMesh.new()
	ball.radius = 0.24
	ball.height = 0.48
	out.mesh = ball
	var paint := StandardMaterial3D.new()
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	paint.albedo_color = Color(color, 0.75)
	paint.no_depth_test = true
	paint.render_priority = 10
	out.material_override = paint
	out.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	desk.add_child(out)
	out.hide()
	return out


## At night the lamps of the hall must not dazzle those who stand outside.
func dim(dark: float) -> void:
	for lamp: Light3D in $Lights.get_children():
		if not lamp.has_meta(&"energy"):
			lamp.set_meta(&"energy", lamp.light_energy)
		lamp.light_energy = float(lamp.get_meta(&"energy")) * lerpf(1.0, 0.12, dark)


func is_open() -> bool:
	return _layer.visible


## Is this place in the hall, or close to its door?
func is_near(place: Vector3) -> bool:
	var local := to_local(place)
	return absf(local.x) < 13.0 and local.z > -19.0 and local.z < 13.0 and absf(local.y) < 8.0


## `who`: the player, who gets a place in the rocket by himself.
func open(design: VesselDesign, who := "", world: IgnWorldView = null, library_state := {}) -> void:
	planner.world = world
	planner.hide()
	desk.player = who
	if agency:
		desk.can_fly = agency.can_fly
		screen.get_candidates = agency.get_candidates
	Actions.activate(Actions.Set.HANGAR)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	desk.show()
	_layer.show()
	screen.thumbnails.make_all()
	desk.set_design(design, library_state)
	desk.is_active = true
	camera.is_active = true
	camera.make_current()
	_cable.visible = not desk.design.horizontal
	set_process(true)
	set_process_unhandled_input(true)


func close() -> void:
	desk.finish_drag(false)
	desk.put_back()
	desk.is_active = false
	desk.hide()
	camera.is_active = false
	_layer.hide()
	_cable.hide()
	_mass_mark.hide()
	_air_mark.hide()
	set_process(false)
	set_process_unhandled_input(false)


func _on_launch() -> void:
	var design := desk.design.duplicate()
	close()
	launched.emit(design)


func _frame_rocket() -> void:
	if camera.horizontal != desk.design.horizontal:
		camera.horizontal = desk.design.horizontal
		camera.yaw = 1.04 if camera.horizontal else 0.35
		camera.pitch = -0.52 if camera.horizontal else -0.06
	_cable.visible = is_open() and not camera.horizontal
	_reach = desk.get_extent()
	camera.frame(_reach.x + desk.position.y, _reach.y)


## The view follows the rocket while it grows unless the player chose a section.
func _on_changed() -> void:
	var reach := desk.get_extent()
	if camera.is_active and camera.automatic and not desk.design.is_empty() and absf(reach.y - _reach.y) > 0.3:
		camera.frame(reach.x + desk.position.y, reach.y)
	_reach = reach


func _process(_delta: float) -> void:
	screen.scale = Vector2.ONE * MenuLook.get_scale(get_viewport())
	screen.size = get_viewport().get_visible_rect().size / screen.scale
	var top := desk.get_top() + desk.position.y
	_cable.position = Vector3(0.0, (27.0 + top) * 0.5, 0.0)
	_cable.scale.y = maxf(27.0 - top, 0.1)
	var shows := screen.shows_balance() and not desk.design.is_empty() and desk.held == null
	_mass_mark.visible = shows
	_air_mark.visible = false
	if shows:
		var middle: Vector3 = screen.aircraft.get("center", screen.facts.get_center_of_mass())
		_mass_mark.position = desk._shown.transform * middle
		var air: float = screen.aircraft.get("neutral", NAN) if screen._tunnel.visible else screen.facts.get_air_center()
		if is_finite(air):
			_air_mark.visible = true
			_air_mark.position = desk._shown.transform * Vector3(middle.x, air, middle.z)


func _unhandled_input(event: InputEvent) -> void:
	if not (get_viewport().gui_get_focus_owner() is LineEdit):
		if event.is_action_pressed(&"frame_rocket"):
			_frame_rocket()
		elif event.is_action_pressed(&"focus_part") and desk.hovered >= 0 and not desk.held:
			var part := desk.design.parts[desk.hovered]
			var info := part.get_info()
			var length := info.height * part.stretch
			var middle := part.at * (Vector3.UP * (0.5 * length))
			if not info.wing.is_empty():
				var bounds := (desk.nodes[desk.hovered].get_node("Model") as MeshInstance3D).get_aabb()
				middle = part.at * bounds.get_center()
				length = bounds.get_longest_axis_size()
			camera.focus_part(desk.position + desk._shown.transform * middle, maxf(length, 2.0 * info.radius))
	# A click with the right button puts the part back; turning the view does not.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and not event.pressed and camera.was_click():
		desk.put_back()
