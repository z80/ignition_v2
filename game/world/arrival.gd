extends CanvasLayer
## Only the interactive flight scene uses this gate. Simulation remains paused;
## the main thread pumps terrain uploads and the loading UI, not the world clock.

const GROUND := 1
const CONTACT := 2
const TIMEOUT_MS := 60000

var timings := {}
var _label := Label.new()
var _pulse := ColorRect.new()
var _started := 0
var _previous_pause := false
var _ready_frame := false
var _failed := false
var _focus: Node3D
var _contact := false
var _world: IgnWorldView
var _villages: Villages
var _residents: Villagers
var _camera: Camera3D
var _placed := false


func _ready() -> void:
	layer = 120
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = 100
	var cover := ColorRect.new()
	cover.color = Color("101925")
	cover.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(cover)
	var centre := CenterContainer.new()
	cover.add_child(centre)
	centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 16)
	centre.add_child(column)
	var title := Label.new()
	title.text = "I G N I T I O N"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 30)
	column.add_child(title)
	var track := ColorRect.new()
	track.custom_minimum_size = Vector2(280, 3)
	track.color = Color("31445c")
	column.add_child(track)
	_pulse.color = Color("74d6e5")
	_pulse.size = Vector2(64, 3)
	track.add_child(_pulse)
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.modulate = Color("c1d6ed")
	column.add_child(_label)
	hide()
	set_process(false)
	set_process_input(false)


func begin(reason: String, world: IgnWorldView, villages: Villages, residents: Villagers, focus: Node3D, contact: bool) -> void:
	if not visible:
		_previous_pause = get_tree().paused
	_world = world
	_villages = villages
	_residents = residents
	_focus = focus
	_contact = contact
	_started = Time.get_ticks_usec()
	_ready_frame = false
	_failed = false
	_placed = false
	_camera = null
	timings = {"reason": reason, "frames": 0, "terrain_work_ms": 0.0, "resident_work_ms": 0.0}
	_label.text = "Preparing local terrain"
	get_tree().paused = true
	show()
	set_process(true)
	set_process_input(true)


func _input(event: InputEvent) -> void:
	if _failed and event.is_action_pressed(&"menu"):
		get_tree().quit(1)
	get_viewport().set_input_as_handled()


func _elapsed() -> float:
	return (Time.get_ticks_usec() - _started) * 0.001


func _process(_delta: float) -> void:
	var elapsed := _elapsed()
	if elapsed > TIMEOUT_MS or not is_instance_valid(_focus):
		_failed = true
		push_error("Could not prepare arrival: " + str(timings))
		_label.text = "Ground unavailable. Press Esc to quit."
		set_process(false)
		return
	_pulse.position.x = 216.0 * pingpong(elapsed / 950.0, 1.0)
	timings.frames += 1
	var camera := get_viewport().get_camera_3d()
	if not camera:
		return
	if camera != _camera:
		_camera = camera
		_ready_frame = false
		if camera is FlightCamera:
			camera._process(0.0)
	var start := Time.get_ticks_usec()
	var flags := _world.prepare_arrival(_focus.global_position, _contact)
	timings.terrain_work_ms += (Time.get_ticks_usec() - start) * 0.001
	if flags & GROUND and not timings.has("ground_ms"):
		timings.ground_ms = _elapsed()
	if _contact and flags & CONTACT and not timings.has("collision_ms"):
		timings.collision_ms = _elapsed()
	if not _placed:
		_placed = true
		var buildings := Time.get_ticks_usec()
		_villages.prepare_arrival(camera.global_position)
		timings.buildings_ms = (Time.get_ticks_usec() - buildings) * 0.001
	if not timings.has("residents_ms"):
		var residents_start := Time.get_ticks_usec()
		if _residents.prepare_arrival(timings.frames == 1):
			timings.residents_ms = _elapsed()
			timings.residents = _residents.people.size()
		timings.resident_work_ms += (Time.get_ticks_usec() - residents_start) * 0.001
	if flags != (GROUND | CONTACT):
		_ready_frame = false
		_label.text = "Preparing local terrain" if (flags & GROUND) == 0 else "Checking ground contact"
		return
	# Leave a complete render frame under the opaque cover before exposing actors.
	if not _ready_frame:
		_ready_frame = true
		_label.text = "Ready"
		return
	timings.playable_ms = _elapsed()
	timings.whole_view_ready = _world.is_terrain_ready()
	print("Arrival: ", JSON.stringify(timings))
	hide()
	set_process(false)
	set_process_input(false)
	get_tree().paused = _previous_pause
