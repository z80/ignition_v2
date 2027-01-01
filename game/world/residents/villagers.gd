class_name Villagers
extends Crowd
## The people of the village that is nearest to the camera. They follow the same rules as those at the launch site, but
## have other clothes and other worries. There is one group for all villages: nobody can see two at the same time.
##
## X is the main street of the village, the well is the origin.

const VISIT := 170.0 ## m. A ship that stands closer to the middle than this is an event.
const FIRST := 12.0 ## m between the ship and the first ones who look at it.

## Daytime walkers in the smallest village. Zero disables the crowd.
@export_range(0, 125) var count := 32:
	set(value):
		count = clampi(value, 0, 125)
		_population_dirty = true
## Grow with residential diameter. Disable to use Count unchanged everywhere.
@export var scale_by_size := true:
	set(value):
		scale_by_size = value
		_population_dirty = true
## Zero uses each village's terrain seed directly. Changing this reshuffles
## residents without moving settlements or changing fox village selection.
@export var population_seed := 0:
	set(value):
		population_seed = value
		_population_dirty = true
## This part of them stays at home at night.
@export_range(0.0, 1.0, 0.05) var sleepers := 0.5
## In cold villages, each nonempty list replaces the regular lines for that occasion.
@export var cold_phrases: Phrases
## Everybody wears winter clothes, wherever he lives. For trying them out.
@export var winter_everywhere := false:
	set(value):
		winter_everywhere = value
		_population_dirty = true

@export_group("Fox villages", "fox_")
## Use the fox roster only in selected villages. Off restores ordinary residents everywhere.
@export var fox_enabled := false:
	set(value):
		fox_enabled = value
		_selection_dirty = true
## Changing this seed never changes the terrain or the villagers' behaviour.
@export var fox_seed := 42:
	set(value):
		fox_seed = value
		_selection_dirty = true
## Number of ordinary-climate villages with fox residents.
@export_range(0, 1000, 1, "or_greater") var fox_summer_count := 9:
	set(value):
		fox_summer_count = maxi(value, 0)
		_selection_dirty = true
## Number of cold-climate villages with fox residents.
@export_range(0, 1000, 1, "or_greater") var fox_winter_count := 12:
	set(value):
		fox_winter_count = maxi(value, 0)
		_selection_dirty = true

var villages: Villages
var village: Village

var _selection_dirty := true
var _fox_villages: Dictionary[int, bool] = {} ## Indices in Villages.entries.
var _wearing_foxes := false
var _village_number := -1
var _smallest_size := INF

var _walls: Array[Dictionary] = [] ## "at" (x, z), "turn", "half" (Vector2), "reach".
var _posts: Array[Vector3] = [] ## x, z, radius: well, trees, lamps.
var _strolls: PackedVector2Array = [] ## Places on the streets and paths.
var _streets := AStar2D.new() ## How they hang together. Same numbers.
var _ship := 0 ## Instance id of the ship at which they look.
var _guard := 0.0
var _population_dirty := true
var _loading := false
var _load_failed := false
var _pending: Array[Dictionary] = []
var _pending_fox := false
var _pending_cold := false
var _requests: Dictionary[String, bool] = {} # Includes unfinished loads from a previous approach.
var _models: Dictionary[String, PackedScene] = {} # Keep the selected models alive until instantiated.
var _staged: Array[Spectator] = []


func setup(new_villages: Villages, new_world: IgnWorldView, new_fleet: Fleet, new_blast: Blast, new_agency: Agency) -> void:
	_begin(new_world, new_fleet, new_blast, new_agency)
	villages = new_villages
	# Use the whole planet, not just the villages currently loaded near the camera.
	_smallest_size = INF
	for entry: Dictionary in villages.entries:
		if entry["size"] > 0.0:
			_smallest_size = minf(_smallest_size, entry["size"])
	seen_from = 700.0
	hide()


## The built radius is proportional to the village size; industrial sites are separate.
## VillageRoster.build applies the distinct-identity cap after scaling.
func daytime_count(size: float) -> int:
	if not scale_by_size or count == 0 or size <= _smallest_size:
		return count
	return roundi(count * size / _smallest_size)


## Rank every village once by its own seed. Taking the first N in each climate
## makes the two counts independent and preserves earlier picks when N increases.
func _choose_fox_villages() -> void:
	_selection_dirty = false
	_fox_villages.clear()
	if not fox_enabled:
		return
	var order := range(villages.entries.size())
	var ranks := PackedInt64Array()
	for entry: Dictionary in villages.entries:
		ranks.append(hash([fox_seed, entry["seed"]]))
	order.sort_custom(func(a: int, b: int) -> bool:
		return ranks[a] < ranks[b] if ranks[a] != ranks[b] else a < b)
	var summer := fox_summer_count
	var winter := fox_winter_count
	for index: int in order:
		if absf(villages.entries[index]["latitude"]) > Village.COLD:
			if winter <= 0:
				continue
			winter -= 1
		else:
			if summer <= 0:
				continue
			summer -= 1
		_fox_villages[index] = true


func population_ready() -> bool:
	return is_instance_valid(village) and not (_loading or _load_failed or _population_dirty or _selection_dirty)


func _process(delta: float) -> void:
	if villages == null:
		return
	if _selection_dirty:
		_choose_fox_villages()
	_guard -= delta
	if _guard < 0.0 or not is_instance_valid(village):
		_guard = 0.5
		var camera := get_viewport().get_camera_3d()
		# Prepare the local cast before the crowd visibility threshold.
		var nearest: Village = null if camera == null else villages.find_near(camera.global_position, 1200.0)
		if nearest != village or (nearest == null and _village_number >= 0):
			_move_to(nearest)
	if is_instance_valid(village):
		global_transform = village.global_transform
		var fox := fox_enabled and _fox_villages.has(_village_number)
		if _population_dirty or fox != _pending_fox:
			_prepare_population(fox)
	if not _requests.is_empty():
		_collect_models()
	if _loading and is_instance_valid(village):
		_stage_population()
	super(delta)


func _discard_pending() -> void:
	for person in _staged:
		person.free()
	_staged.clear()
	_models.clear()
	_pending.clear()
	_loading = false


func _clear_people() -> void:
	hide()
	_wearing_foxes = false
	balloons.clear()
	_unsaid.clear()
	for person in people:
		person.free()
	people.clear()
	_ship = 0
	event = Event.NOTHING
	_look = 0.0


func _prepare_population(fox: bool) -> void:
	_discard_pending()
	_population_dirty = false
	_load_failed = false
	_pending_fox = fox
	_pending_cold = village.is_cold or winter_everywhere
	var village_seed: int = villages.entries[_village_number]["seed"]
	if population_seed != 0:
		village_seed = hash([village_seed, population_seed])
	# Clothing overrides never change identities, regional names or dialogue.
	var requested := daytime_count(villages.entries[_village_number]["size"])
	_pending = VillageRoster.build(village_seed, village.is_cold, fox, requested)
	if not fox and _wearing_foxes:
		_clear_people() # The hard switch must never leave foxes visible.
	_loading = true
	for entry in _pending:
		var path: String = entry.winter if _pending_cold else entry.summer
		_models[path] = null
		if not _requests.has(path):
			var err := ResourceLoader.load_threaded_request(path, "PackedScene")
			if err != OK:
				push_error("Cannot load village outfit: " + path)
				_load_failed = true
				_discard_pending()
				return
			_requests[path] = true


func _collect_models() -> void:
	# Pair every request with a get, even if the camera has since moved on.
	for path: String in _requests.keys():
		if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		var model := ResourceLoader.load_threaded_get(path) as PackedScene
		_requests.erase(path)
		if not _models.has(path):
			continue
		if model == null:
			push_error("Missing village outfit: " + path)
			_load_failed = true
			_discard_pending()
			continue
		_models[path] = model


func _stage_population() -> void:
	# Instantiate only a few walkers per frame. Neither the crowd simulation
	# nor player targeting can see the staging list.
	for step in 4:
		var index := _staged.size()
		if index == _pending.size():
			break
		var entry := _pending[index]
		var path: String = entry.winter if _pending_cold else entry.summer
		if _models[path] == null:
			return
		var person := Spectator.new()
		person.hide()
		person.process_mode = Node.PROCESS_MODE_DISABLED
		add_child(person)
		person.setup(entry.model, self, 200 + index, false, _pending_cold, entry.coat if _pending_cold else "")
		person.resident_id = entry.id
		person.given_name = entry.name
		_staged.append(person)
	if _staged.size() != _pending.size():
		return
	# Keep positions for unchanged identities during an in-place wardrobe or count change.
	var positions := {}
	for person in people:
		positions[person.resident_id] = person.position
	_clear_people()
	people.assign(_staged)
	_staged.clear()
	_wearing_foxes = _pending_fox
	_discard_pending()
	_place_people(positions)
	visible = not people.is_empty()


func _exit_tree() -> void:
	for path: String in _requests:
		ResourceLoader.load_threaded_get(path)
	_requests.clear()


func _move_to(new_village: Village) -> void:
	village = new_village
	# The old node can outlive its entry in `near` until the end of the frame.
	_village_number = villages.near.find_key(village) if village != null else -1
	_discard_pending()
	_clear_people()
	_population_dirty = true
	if village == null:
		return
	global_transform = village.global_transform
	_walls.clear()
	_posts.clear()
	for house: Dictionary in village.plan["houses"]:
		var half: Vector2 = house["half"] + Vector2(0.4, 0.4)
		_walls.append({"at": house["at"], "turn": float(house["turn"]), "half": half, "reach": half.length()})
	for thing: Dictionary in village.plan["things"]:
		var room: float = {&"well": 1.5, &"tree": 0.55, &"lamp": 0.35, &"bale": 1.1, &"cart": 1.7}.get(Village.THINGS[thing["kind"]], 0.0)
		if room > 0.0:
			_posts.append(Vector3(thing["at"].x, thing["at"].y, room))
	_build_streets()


func _place_people(positions: Dictionary) -> void:
	var chance := RandomNumberGenerator.new()
	chance.seed = villages.entries[_village_number]["seed"]
	for person in people:
		var at := _strolls[chance.randi() % _strolls.size()]
		var start := keep_out(Vector3(at.x + chance.randf_range(-1.0, 1.0), 0.0, at.y + chance.randf_range(-1.0, 1.0)))
		person.group = positions.get(person.resident_id, start)
		person.stand = person.group
		person.go_to_stand()
		person.reset_physics_interpolation()
		person.visible = not _sleeping(person)
		person.process_mode = Node.PROCESS_MODE_INHERIT if person.visible else Node.PROCESS_MODE_DISABLED


func _sleeping(person: Spectator) -> bool:
	return person.get_index() < roundi(people.size() * sleepers) and villages.dark > 0.5 and event == Event.NOTHING


## Some go to bed. Nobody sees how.
func _is_present(someone: Spectator) -> bool:
	if village == null:
		return false
	var sleeps := _sleeping(someone)
	if sleeps == someone.visible:
		var camera := get_viewport().get_camera_3d()
		var head := to_global(someone.position + Vector3.UP)
		if camera.is_position_in_frustum(head) and camera.global_position.distance_to(head) < 150.0:
			return someone.visible
	return not sleeps


func _see_what_happens() -> void:
	event = Event.NOTHING
	if village == null:
		return
	var nearest := 9000.0
	var guest: Vessel = null
	for ship in fleet.vessels:
		if not is_instance_valid(ship) or ship.state == Vessel.State.DESTROYED or ship.instruments.is_empty() or not ship._is_near:
			continue
		var place := to_local(ship.to_global(ship.center_of_mass))
		if ship.state == Vessel.State.RESTING:
			if event != Event.LAUNCH and Vector2(place.x, place.z).length() < VISIT:
				event = Event.WAITS if ship.crew.is_empty() else Event.READY
				watched = place
				guest = ship
		elif place.length() < nearest and (ship.instruments["thrust"] > 0.0 or ship.instruments["vertical_speed"] > 20.0 or not ship.crew.is_empty()):
			nearest = place.length()
			event = Event.LAUNCH
			watched = place
	if event != Event.LAUNCH and guest and _ship != guest.get_instance_id():
		_ship = guest.get_instance_id()
		_gather_around(watched)
	elif event == Event.NOTHING and _ship != 0:
		_ship = 0


## In a ring around it, not one behind the other.
func _gather_around(place: Vector3) -> void:
	for k in people.size():
		var angle := k * 2.399963
		var far := FIRST + 1.7 * sqrt(k * 2.0)
		people[k].stand = keep_out(Vector3(place.x + sin(angle) * far, 0.0, place.z + cos(angle) * far))
		people[k].group = people[k].stand


func get_sight() -> Vector3:
	return Vector3(watched.x, 0.0, watched.z) if event != Event.NOTHING else Vector3.ZERO


func _get_occasion(someone: Spectator, asked := false) -> StringName:
	var out := super(someone, asked)
	return &"landed" if out == &"waving" and (event == Event.WAITS or event == Event.READY) else out


func _get_phrases(who: String, occasion: StringName) -> Phrases:
	if cold_phrases and is_instance_valid(village) and village.is_cold and cold_phrases.has_lines_for(occasion):
		return cold_phrases
	return super(who, occasion)


func keep_out(place: Vector3) -> Vector3:
	if place.y > 40.0:
		return place
	var flat := Vector2(place.x, place.z)
	for wall in _walls:
		var way: Vector2 = flat - wall["at"]
		if way.length_squared() > wall["reach"] * wall["reach"]:
			continue
		var beside := way.rotated(wall["turn"])
		var half: Vector2 = wall["half"]
		var inside := half - beside.abs()
		if inside.x <= 0.0 or inside.y <= 0.0:
			continue
		if inside.x < inside.y:
			beside.x = half.x * (1.0 if beside.x >= 0.0 else -1.0)
		else:
			beside.y = half.y * (1.0 if beside.y >= 0.0 else -1.0)
		flat = wall["at"] + beside.rotated(-float(wall["turn"]))
	for post in _posts:
		var way := flat - Vector2(post.x, post.y)
		if way.length_squared() < post.z * post.z:
			flat = Vector2(post.x, post.y) + (way.normalized() if way.length() > 0.01 else Vector2.RIGHT) * post.z
	return Vector3(flat.x, place.y, flat.y)


## Somewhere on the streets, not too far away.
func find_free_place(from: RandomNumberGenerator, now: Vector3) -> Vector3:
	for attempt in 12:
		if _strolls.is_empty():
			break
		var spot := _strolls[from.randi() % _strolls.size()]
		var out := Vector3(spot.x + from.randf_range(-1.2, 1.2), 0.0, spot.y + from.randf_range(-1.2, 1.2))
		var far := Vector2(out.x - now.x, out.z - now.z).length()
		if far > 4.0 and far < 45.0 and _is_free(out):
			return out
	return now


## Straight on if nothing is in the way, otherwise along the streets.
func find_route(from: Vector3, to: Vector3) -> Array[Vector3]:
	var goal := keep_out(Vector3(to.x, 0.0, to.z))
	var far := Vector2(goal.x - from.x, goal.z - from.z).length()
	if far < 0.6:
		return []
	if far < 60.0 and _is_open(from, goal):
		return [to]
	var first := _find_node(from)
	var last := _find_node(goal)
	if first < 0 or last < 0:
		return []
	var out: Array[Vector3] = []
	for spot in _streets.get_point_path(first, last):
		out.append(Vector3(spot.x, 0.0, spot.y))
	if out.is_empty():
		return out
	# No detour at the beginning: the farthest corner that he can see is the first one.
	while out.size() > 1 and Vector2(out[1].x - from.x, out[1].z - from.z).length() < 14.0 and _is_open(from, out[1]):
		out.pop_front()
	out.append(to)
	return out


## The nearest place on the streets to which the way is free, or -1.
func _find_node(place: Vector3) -> int:
	var near := []
	for k in _strolls.size():
		var away := _strolls[k].distance_squared_to(Vector2(place.x, place.z))
		if away < 8000.0:
			near.append([away, k])
	near.sort()
	for one: Array in near.slice(0, 60):
		var spot := _strolls[one[1]]
		if _is_open(place, Vector3(spot.x, 0.0, spot.y)):
			return one[1]
	return -1


func _is_free(place: Vector3) -> bool:
	return keep_out(place).is_equal_approx(place)


## Can somebody walk straight from here to there?
func _is_open(from: Vector3, to: Vector3) -> bool:
	var a := Vector3(from.x, 0.0, from.z)
	var b := Vector3(to.x, 0.0, to.z)
	var count := ceili(a.distance_to(b) / 0.6)
	for k in range(1, count):
		if not _is_free(a.lerp(b, float(k) / count)):
			return false
	return true


## Streets and paths as a net, for [method find_route].
func _build_streets() -> void:
	_streets.clear()
	_strolls.clear()
	for way: PackedVector2Array in village.plan["ways"]:
		var before := -1
		for k in way.size() - 1:
			var steps := ceili(way[k].distance_to(way[k + 1]) / 5.0)
			for t in steps + (1 if k == way.size() - 2 else 0):
				var place := way[k].lerp(way[k + 1], float(t) / steps)
				if place.length() > village.built or not _is_free(Vector3(place.x, 0.0, place.y)):
					before = -1
					continue
				var number := _strolls.size()
				_strolls.append(place)
				_streets.add_point(number, place)
				if before >= 0:
					_streets.connect_points(before, number)
				before = number
	# Around the well, which stands in the middle of the main street.
	var first := _strolls.size()
	for k in 8:
		var spot := Vector2.from_angle(TAU * k / 8.0) * 3.0
		_strolls.append(spot)
		_streets.add_point(first + k, spot)
		if k > 0:
			_streets.connect_points(first + k - 1, first + k)
	_streets.connect_points(first + 7, first)
	# Where they meet.
	for a in _strolls.size():
		for b in range(a + 2, _strolls.size()):
			if _strolls[a].distance_squared_to(_strolls[b]) < 20.0 and not _streets.are_points_connected(a, b):
				_connect_if_open(a, b)
	_join_parts(first)


func _connect_if_open(a: int, b: int) -> bool:
	var is_open := _is_open(Vector3(_strolls[a].x, 0.0, _strolls[a].y), Vector3(_strolls[b].x, 0.0, _strolls[b].y))
	if is_open:
		_streets.connect_points(a, b)
	return is_open


## A path that ends a little before the next one, for example because a tree stands there: over the grass. What cannot be
## reached from the well at all is left out.
func _join_parts(well: int) -> void:
	for attempt in 6:
		var joined: Dictionary[int, bool] = {well: true}
		var queue: Array[int] = [well]
		while not queue.is_empty():
			for next in _streets.get_point_connections(queue.pop_back()):
				if not joined.has(next):
					joined[next] = true
					queue.append(next)
		if joined.size() == _strolls.size():
			return
		var gaps := []
		for a in _strolls.size():
			if not joined.has(a):
				for b in joined:
					var far := _strolls[a].distance_squared_to(_strolls[b])
					if far < 900.0:
						gaps.append([far, a, b])
		gaps.sort()
		var is_better := false
		for gap: Array in gaps.slice(0, 25):
			if _connect_if_open(gap[1], gap[2]):
				is_better = true
				break
		if not is_better:
			return
