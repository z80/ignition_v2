extends Crowd
## Standalone inspection plaza. Build the filter lists from metadata, never by loading every mesh.

enum Population { ORIGINAL, ORDINARY, FOX }
const Catalogue := VillageRoster.Catalogue
const BASE_LIMIT := Vector3(12.3, 0, 8.3)
@export var animal_preview := false
@export_range(1.0, 32.0, 0.5) var area_multiplier := 8.0

@onready var _camera: Camera3D = $Camera3D
@onready var _roster: OptionButton = $HUD/Bar/Roster
@onready var _population: OptionButton = $HUD/Filters/Population
@onready var _sex: OptionButton = $HUD/Filters/Sex
@onready var _season: OptionButton = $HUD/Filters/Season
@onready var _hair: OptionButton = $HUD/Filters/Hair
@onready var _outfit: OptionButton = $HUD/Filters/Outfit
var _selected := -1
var _paused := false
var _target := Vector3.ZERO
var _yaw := 0.0
var _pitch := 0.0
var _distance := 0.0
var _height := 0.8
var _limit := BASE_LIMIT
var _zoom_max := 120.0
var _overview := false
var _foxes_only: CheckButton
var _entries: Array[Dictionary] = []
var _shown: Array[Dictionary] = []
var _compared := -1


func _ready() -> void:
	var side := sqrt(area_multiplier)
	_limit = BASE_LIMIT * side
	for ground: Node3D in [$Plaza, $Border]:
		ground.scale = Vector3(side, 1, side)
	$Sun.directional_shadow_max_distance = 65.0 * side
	if animal_preview:
		_foxes_only = CheckButton.new()
		_foxes_only.name = "FoxesOnly"
		_foxes_only.text = "Foxes only"
		_foxes_only.focus_mode = Control.FOCUS_NONE
		_foxes_only.button_pressed = true
		_foxes_only.toggled.connect(func(_on: bool): _change_population())
		$HUD/Bar.add_child(_foxes_only)
	_population.add_item("Original cast" if animal_preview else "Regular parade")
	_population.add_item("Ordinary villagers")
	_population.add_item("Fox villagers")
	_population.item_selected.connect(func(_index: int): _change_population())
	for menu in [_sex, _season, _hair, _outfit]:
		menu.item_selected.connect(func(_index: int): _filter())
	$HUD/Filters/Reset.pressed.connect(_change_population)
	_roster.item_selected.connect(func(index: int): _select(index - 1))
	$HUD/Bar/Previous.pressed.connect(_cycle.bind(-1))
	$HUD/Bar/Next.pressed.connect(_cycle.bind(1))
	$HUD/Bar/Outfit.pressed.connect(_other_outfit)
	$HUD/Bar/Pause.pressed.connect(_pause)
	$HUD/Bar/Overview.pressed.connect(_select.bind(-1))
	get_viewport().size_changed.connect(_on_resize)
	_change_population()


func _choices(menu: OptionButton, options: Dictionary, wanted := "") -> void:
	menu.clear()
	for value: String in options:
		menu.add_item(options[value])
		menu.set_item_metadata(menu.item_count - 1, value)
		if value == wanted:
			menu.select(menu.item_count - 1)
	menu.disabled = menu.item_count < 2


func _value(menu: OptionButton) -> String:
	return menu.get_selected_metadata() if menu.selected >= 0 else ""


func _entry(who: String, title: String, season: String, coat := "", preferred := true) -> void:
	var path := Figure.model_path(who, season == "Suit", season == "Winter", coat)
	var info: Dictionary = Catalogue.OUTFITS[path.trim_prefix(Figure.FOLDER)]
	var hair_name := String(info.hair).capitalize()
	if info.hair in Figure.HAIR_PREVIEWS:
		hair_name = Figure.HAIR_PREVIEWS[info.hair].title
	_entries.append({"who": who, "name": title, "path": path, "season": season, "coat": coat,
		"sex": info.sex, "hair": info.hair, "hair_name": hair_name, "outfit": info.outfit,
		"preferred": preferred})


func _change_population() -> void:
	_entries.clear()
	var original := _population.selected == Population.ORIGINAL
	if animal_preview:
		_foxes_only.visible = original
	if original:
		var cast: Array = Figure.ANIMAL_PREVIEW.keys() if animal_preview else Agency.PEOPLE + Figure.CROWD + [Spectators.GUEST] + Figure.VILLAGERS
		for who: String in cast:
			var title := Spectators.GUEST_NAME if who == Spectators.GUEST else who
			if animal_preview:
				if _foxes_only.button_pressed and Figure.ANIMAL_PREVIEW[who] != "fox":
					continue
				title = "%s · %s" % [String(Figure.ANIMAL_PREVIEW[who]).capitalize(), Figure.PREVIEW_NAMES.get(who, who)]
			_entry(who, title, "Summer")
			if animal_preview or who in Figure.VILLAGERS:
				for coat: String in Figure.winter_options(who):
					_entry(who, title, "Winter", coat)
			elif who in Agency.PEOPLE or who in Figure.CROWD.slice(0, Figure.VOLUNTEERS):
				_entry(who, title, "Suit")
		if not animal_preview:
			for style: String in Figure.HAIR_PREVIEWS:
				var who: String = Figure.HAIR_PREVIEWS[style].who
				_entry(who, who, "Summer", style)
	else:
		var fox := _population.selected == Population.FOX
		for sex in ["f", "m"]:
			for item in VillageRoster.preview_group(sex, 42, fox):
				_entry(item.model, item.name, "Summer")
				for coat: String in Figure.winter_options(item.model):
					_entry(item.model, item.name, "Winter", coat, coat == item.coat)
	_choices(_sex, {"": "All residents", "f": "Women", "m": "Men"})
	var seasons := {"Summer": "Summer", "Winter": "Winter"}
	if original:
		seasons = {"": "All seasons", "Summer": "Summer", "Winter": "Winter"}
		if not animal_preview:
			seasons["Suit"] = "Flight suit"
	_choices(_season, seasons)
	_hair.clear()
	_outfit.clear()
	_filter(false)


func _filter(keep_person := true) -> void:
	var followed := ""
	var old_path := ""
	if keep_person and _selected >= 0:
		followed = people[_selected].who
		old_path = people[_selected]._figure.scene_file_path
	var sex := _value(_sex)
	var season := _value(_season)
	var styles := {"": "All hairstyles"}
	var available: Array[Dictionary] = []
	for item in _entries:
		if (sex.is_empty() or item.sex == sex) and (season.is_empty() or item.season == season):
			styles[item.hair] = item.hair_name
			available.append(item)
	_choices(_hair, styles, _value(_hair))
	var style := _value(_hair)
	var outfits := {"": "All clothing"}
	for item in available:
		if style.is_empty() or item.hair == style:
			outfits[item.outfit] = item.outfit
	_choices(_outfit, outfits, _value(_outfit))
	var outfit := _value(_outfit)
	var rows: Array[Dictionary] = []
	for item in available:
		if not style.is_empty() and item.hair != style:
			continue
		if not outfit.is_empty() and item.outfit != outfit:
			continue
		# Mixed winter lineups have one coat per identity. Explicit cuts include
		# every matching model, including all alternate ordinary coats.
		if outfit.is_empty() and not item.preferred:
			continue
		rows.append(item)
	_populate(rows, followed, old_path)


func _describe(item: Dictionary) -> String:
	return "%s  /  %s · %s" % [item.name, item.hair_name, item.outfit]


func _populate(rows: Array[Dictionary], followed: String, old_path: String) -> void:
	for person in people:
		person.free()
	people.clear()
	_shown = rows
	_compared = -1
	_roster.clear()
	_roster.add_item("Overview · %d shown" % rows.size())
	var next := -1
	for item in rows:
		var person := Spectator.new()
		$People.add_child(person)
		person.setup(item.who, self, people.size(), item.season == "Suit", item.season == "Winter", item.coat)
		if item.who == followed and (next == -1 or item.path == old_path):
			next = people.size()
		people.append(person)
		_roster.add_item(_describe(item))
		_roster.set_item_tooltip(people.size(), _describe(item))
	for tick in 30:
		_step(0.1)
	for person in people:
		person.reset_physics_interpolation()
		Figure.still_hair(person)
	$HUD/Bar/Previous.disabled = people.is_empty()
	$HUD/Bar/Next.disabled = people.is_empty()
	_select(next)


func find_free_place(rng: RandomNumberGenerator, _now: Vector3) -> Vector3:
	return Vector3(rng.randf_range(-_limit.x, _limit.x), 0, rng.randf_range(-_limit.z, _limit.z))


func keep_out(place: Vector3) -> Vector3:
	return place.clamp(-_limit, _limit)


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


func _restore_outfit() -> void:
	if _compared >= 0:
		var item := _shown[_selected]
		people[_selected].dress(item.season == "Winter", item.coat)
		_roster.set_item_text(_selected + 1, _describe(item))
		_compared = -1


func _select(index: int) -> void:
	if index != _selected:
		_restore_outfit()
	_overview = index < 0
	if _overview:
		_target = Vector3(0, 0.7, 0)
		_pitch = deg_to_rad(41)
		_yaw = 0.0
		_distance = _fit_distance()
	elif _selected < 0:
		_pitch = deg_to_rad(8)
		_yaw = 0.0
		# Allow room above the tallest pompom for the filter controls. Use the
		# same framing for both seasons when comparing a village resident.
		var winter_fit: bool = _population.selected != Population.ORIGINAL or _shown[index].season == "Winter"
		_distance = 3.30 if winter_fit else 2.70
		_height = 1.10 if winter_fit else 0.85
	_selected = index
	_roster.select(index + 1)
	$HUD/Bar/Outfit.disabled = index < 0 or (_population.selected == Population.ORIGINAL and _alternate() < 0)
	_update_camera()


func _fit_distance() -> float:
	# Distance to fit the nearest corners, including headroom for hats and the HUD.
	var size := get_viewport().get_visible_rect().size
	var half := Vector2($Border.mesh.size) * sqrt(area_multiplier) * 0.5
	var slope := tan(deg_to_rad(_camera.fov * 0.5))
	var across := half.x / (0.94 * slope * size.aspect())
	var vertical := (half.y * sin(_pitch) + 1.5) / (slope * 0.83)
	var distance := half.y * cos(_pitch) + maxf(across, vertical) + 1.5
	_zoom_max = distance * 1.7
	return distance


func _on_resize() -> void:
	var distance := _fit_distance()
	if _overview:
		_distance = distance


func _cycle(direction: int) -> void:
	if people.is_empty():
		return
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
	if _selected < 0:
		return
	if _population.selected == Population.ORIGINAL:
		var alternate := _alternate()
		if alternate >= 0:
			_select(alternate)
		return
	# Compare only this person, at the same position and animation phase. The
	# rest of the filtered group stays loaded and keeps walking.
	var person := people[_selected]
	var i := _compared if _compared >= 0 else _entries.find(_shown[_selected])
	for step in range(1, _entries.size()):
		var index := (i + step) % _entries.size()
		var item := _entries[index]
		if item.who == person.who:
			person.dress(item.season == "Winter", item.coat)
			_compared = index if item.path != _shown[_selected].path else -1
			_roster.set_item_text(_selected + 1, _describe(item))
			_update_camera()
			return


func _process(delta: float) -> void:
	if not _paused:
		_step(minf(delta, 0.1))
	var lift := float(Input.is_key_pressed(KEY_E)) - float(Input.is_key_pressed(KEY_Q))
	var right := float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_A))
	var back := float(Input.is_key_pressed(KEY_S)) - float(Input.is_key_pressed(KEY_W))
	if _selected >= 0 and (right != 0 or back != 0):
		_restore_outfit()
		_yaw += people[_selected].rotation.y
		_selected = -1
		_roster.select(0)
		$HUD/Bar/Outfit.disabled = true
	if _selected < 0:
		var move := Vector3(right, 0, back).rotated(Vector3.UP, _yaw)
		_target += move * clampf(_distance, 2, 25) * delta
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
	var end := origin + _camera.project_ray_normal(mouse) * (_distance + 2.0 * _limit.length() + 5.0)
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
		_overview = false
		_yaw -= event_input.relative.x * 0.008
		_pitch = clampf(_pitch + event_input.relative.y * 0.008, -0.35, 1.48)
	elif event_input is InputEventMouseButton and event_input.pressed:
		if event_input.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_overview = false
		match event_input.button_index:
			MOUSE_BUTTON_LEFT: _pick(event_input.position)
			MOUSE_BUTTON_WHEEL_UP: _distance = maxf(0.55, _distance / 1.14)
			MOUSE_BUTTON_WHEEL_DOWN: _distance = minf(_zoom_max, _distance * 1.14)
	elif event_input is InputEventKey and event_input.pressed and not event_input.echo:
		match event_input.keycode:
			KEY_SPACE: _pause()
			KEY_LEFT: _cycle(-1)
			KEY_RIGHT: _cycle(1)
			KEY_O: _other_outfit()
			KEY_ESCAPE, KEY_HOME: _select(-1)
			KEY_H: $HUD.visible = not $HUD.visible
