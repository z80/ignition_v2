extends Crowd
## A standalone fitting plaza. F6 runs the same Spectator brains and figures without a planet.

const LIMIT := Vector3(12.3, 0, 8.3)
@export var animal_preview := false

@onready var _camera: Camera3D = $Camera3D
@onready var _roster: OptionButton = $HUD/Bar/Roster
var _selected := -1
var _paused := false
var _target := Vector3.ZERO
var _yaw := 0.0
var _pitch := 0.0
var _distance := 0.0
var _height := 0.8


func _ready() -> void:
	if animal_preview:
		var foxes := CheckButton.new()
		foxes.name = "FoxesOnly"
		foxes.text = "Foxes only"
		foxes.focus_mode = Control.FOCUS_NONE
		foxes.button_pressed = true
		foxes.toggled.connect(_populate)
		$HUD/Bar.add_child(foxes)
	_roster.item_selected.connect(func(index: int): _select(index - 1))
	$HUD/Bar/Previous.pressed.connect(_cycle.bind(-1))
	$HUD/Bar/Next.pressed.connect(_cycle.bind(1))
	$HUD/Bar/Outfit.pressed.connect(_other_outfit)
	$HUD/Bar/Pause.pressed.connect(_pause)
	$HUD/Bar/Overview.pressed.connect(_select.bind(-1))
	_populate(animal_preview)


func _populate(foxes_only: bool) -> void:
	for person in people:
		person.free()
	people.clear()
	_roster.clear()
	_roster.add_item("Overview")
	var cast: Array = Figure.ANIMAL_PREVIEW.keys() if animal_preview else Agency.PEOPLE + Figure.CROWD + [Spectators.GUEST] + Figure.VILLAGERS
	for who: String in cast:
		if foxes_only and Figure.ANIMAL_PREVIEW[who] != "fox":
			continue
		_add_variant(who)
		if animal_preview or who in Figure.VILLAGERS:
			for coat: String in Figure.winter_options(who):
				_add_variant(who, false, true, coat)
		elif who in Agency.PEOPLE or who in Figure.CROWD.slice(0, Figure.VOLUNTEERS):
			_add_variant(who, true)
	if not animal_preview:
		for style: String in Figure.HAIR_PREVIEWS:
			_add_variant(Figure.HAIR_PREVIEWS[style].who, false, false, style)
	_roster.set_item_text(0, "All %d variants" % people.size())
	# Give the first walkers a head start instead of waiting for every initial idle.
	for tick in 30:
		_step(0.1)
	for person in people:
		person.reset_physics_interpolation()
		Figure.still_hair(person)
	_select(-1)


func _add_variant(who: String, suited := false, winter := false, coat := "") -> void:
	var person := Spectator.new()
	$People.add_child(person)
	person.setup(who, self, people.size(), suited, winter, coat)
	var outfit := "Flight suit" if suited else ("Winter" if winter else "Everyday")
	var title := Spectators.GUEST_NAME if who == Spectators.GUEST else who
	if animal_preview:
		title = "%s · %s" % [String(Figure.ANIMAL_PREVIEW[who]).capitalize(), Figure.PREVIEW_NAMES.get(who, who)]
		outfit = "Winter" if winter else "Summer"
	if not coat.is_empty():
		outfit = "Winter · " + String({"short": "Short coat", "fur": "Fur front"}.get(coat, coat.capitalize()))
	if coat == "quilted":
		outfit = "Winter · Fur coat"
	if coat in Figure.HAIR_PREVIEWS:
		outfit = Figure.HAIR_PREVIEWS[coat].title
	_roster.add_item("%s  /  %s" % [title, outfit])
	people.append(person)


func find_free_place(rng: RandomNumberGenerator, _now: Vector3) -> Vector3:
	if animal_preview:
		return Vector3(rng.randf_range(-7.0, 7.0), 0, rng.randf_range(-4.5, 4.5))
	return Vector3(rng.randf_range(-LIMIT.x, LIMIT.x), 0, rng.randf_range(-LIMIT.z, LIMIT.z))


func keep_out(place: Vector3) -> Vector3:
	return place.clamp(-LIMIT, LIMIT)


func get_ground(_place: Vector3) -> float:
	return 0.0


func get_wind(_place: Vector3) -> Vector3:
	return Vector3.ZERO


func _step(delta: float) -> void:
	time += delta
	for person in people:
		person.live(delta)


func _pause() -> void:
	_paused = not _paused
	$People.process_mode = Node.PROCESS_MODE_DISABLED if _paused else Node.PROCESS_MODE_INHERIT
	$HUD/Bar/Pause.text = " Resume " if _paused else " Pause "


func _select(index: int) -> void:
	if index < 0:
		_target = Vector3(0, 0.7, 0)
		_pitch = deg_to_rad(22 if animal_preview else 41)
		_yaw = 0.0
		_distance = 16.0 if animal_preview else 28.0
	elif _selected < 0:
		_pitch = deg_to_rad(8)
		_yaw = 0.0
		_distance = 2.65
		_height = 0.8
	_selected = index
	_roster.select(index + 1)
	$HUD/Bar/Outfit.disabled = _alternate() < 0
	_update_camera()


func _cycle(direction: int) -> void:
	var start := 0 if _selected < 0 and direction < 0 else _selected
	_select(posmod(start + direction, people.size()))


func _alternate() -> int:
	if _selected >= 0:
		for step in range(1, people.size()):
			var i := (_selected + step) % people.size()
			if people[i].who == people[_selected].who:
				return i
	return -1


func _other_outfit() -> void:
	var alternate := _alternate()
	if alternate >= 0:
		_select(alternate)


func _process(delta: float) -> void:
	if not _paused:
		_step(minf(delta, 0.1))
	var lift := float(Input.is_key_pressed(KEY_E)) - float(Input.is_key_pressed(KEY_Q))
	var right := float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A))
	var back := float(Input.is_key_pressed(KEY_S)) - float(Input.is_key_pressed(KEY_W))
	if _selected >= 0 and (right != 0 or back != 0):
		_yaw += people[_selected].rotation.y
		_selected = -1
		_roster.select(0)
		$HUD/Bar/Outfit.disabled = true
	if _selected < 0:
		var move := Vector3(right, 0, back).rotated(Vector3.UP, _yaw)
		_target += move * clampf(_distance, 2, 12) * delta
		_target = keep_out(_target) + Vector3.UP * clampf(_target.y + lift * delta, 0.1, 2.5)
	else:
		_height = clampf(_height + lift * delta, 0.1, 1.7)
	_update_camera()


func _update_camera() -> void:
	var angle := _yaw
	if _selected >= 0:
		var person := people[_selected]
		_target = person.position + Vector3.UP * _height
		angle += person.rotation.y
	var offset := Vector3.BACK.rotated(Vector3.RIGHT, -_pitch).rotated(Vector3.UP, angle)
	_camera.position = _target + offset * _distance
	_camera.position.y = maxf(_camera.position.y, 0.08)
	_camera.look_at(_target)
	# Keep walkers in the simulation even when they cross the sight line.
	for i in people.size():
		var walker := people[i]
		var obstructs := false
		if _selected >= 0 and i != _selected:
			var floor_point := walker.position
			var closest := Geometry3D.get_closest_points_between_segments(
				_camera.position, _target, floor_point, floor_point + Vector3.UP * 1.5)
			obstructs = closest[0].distance_squared_to(closest[1]) < 0.65 * 0.65
		walker._figure.visible = not obstructs


func _pick(mouse: Vector2) -> void:
	var origin := _camera.project_ray_origin(mouse)
	var end := origin + _camera.project_ray_normal(mouse) * 100.0
	var nearest := INF
	var index := -1
	for i in people.size():
		var foot := people[i].position
		var pair := Geometry3D.get_closest_points_between_segments(origin, end, foot + Vector3.UP * 0.18, foot + Vector3.UP * 1.32)
		var distance := origin.distance_to(pair[0])
		if pair[0].distance_to(pair[1]) < 0.32 and distance < nearest:
			index = i
			nearest = distance
	if index >= 0:
		_select(index)


func _unhandled_input(event_input: InputEvent) -> void:
	if event_input is InputEventMouseMotion and event_input.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		_yaw -= event_input.relative.x * 0.008
		_pitch = clampf(_pitch + event_input.relative.y * 0.008, -0.35, 1.48)
	elif event_input is InputEventMouseButton and event_input.pressed:
		match event_input.button_index:
			MOUSE_BUTTON_LEFT: _pick(event_input.position)
			MOUSE_BUTTON_WHEEL_UP: _distance = maxf(0.55, _distance / 1.14)
			MOUSE_BUTTON_WHEEL_DOWN: _distance = minf(48.0, _distance * 1.14)
	elif event_input is InputEventKey and event_input.pressed and not event_input.echo:
		match event_input.keycode:
			KEY_SPACE: _pause()
			KEY_LEFT: _cycle(-1)
			KEY_RIGHT: _cycle(1)
			KEY_O: _other_outfit()
			KEY_ESCAPE, KEY_HOME: _select(-1)
			KEY_H: $HUD.visible = not $HUD.visible
