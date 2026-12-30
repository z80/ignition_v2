class_name Villagers
extends Crowd
## The people of the village that is nearest to the camera. They follow the same rules as those at the launch site, but
## have other clothes and other worries. There is one group for all villages: nobody can see two at the same time.
##
## X is the main street of the village, the well is the origin.

const VISIT := 170.0 ## m. A ship that stands closer to the middle than this is an event.
const FIRST := 12.0 ## m between the ship and the first ones who look at it.

@export_range(0, 14) var count := 14
## This part of them stays at home at night.
@export_range(0.0, 1.0, 0.05) var sleepers := 0.5
## What they say while they wave, where it is cold. Half of the time; otherwise the shared ones.
@export var cold_phrases: Phrases
## Everybody wears winter clothes, wherever he lives. For trying them out.
@export var winter_everywhere := false:
	set(value):
		winter_everywhere = value
		_undressed = people.duplicate()

@export_group("Fox villages", "fox_")
## Change only the villagers' appearance. Off leaves the ordinary cast everywhere.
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
@export_range(0, 1000, 1, "or_greater") var fox_summer_count := 3:
	set(value):
		fox_summer_count = maxi(value, 0)
		_selection_dirty = true
## Number of cold-climate villages with fox residents.
@export_range(0, 1000, 1, "or_greater") var fox_winter_count := 4:
	set(value):
		fox_winter_count = maxi(value, 0)
		_selection_dirty = true

var villages: Villages
var village: Village

var _selection_dirty := true
var _fox_villages: Dictionary[int, bool] = {} ## Indices in Villages.entries.
var _fox_models: Array[String] = []
var _wearing_foxes := false
var _village_number := -1

var _walls: Array[Dictionary] = [] ## "at" (x, z), "turn", "half" (Vector2), "reach".
var _posts: Array[Vector3] = [] ## x, z, radius: well, trees, lamps.
var _strolls: PackedVector2Array = [] ## Places on the streets and paths.
var _streets := AStar2D.new() ## How they hang together. Same numbers.
var _ship := 0 ## Instance id of the ship at which they look.
var _guard := 0.0
var _has_coats := false
var _undressed: Array[Spectator] = [] ## They still wear the clothes of another climate.


func setup(new_villages: Villages, new_world: IgnWorldView, new_fleet: Fleet, new_blast: Blast, new_agency: Agency) -> void:
	_begin(new_world, new_fleet, new_blast, new_agency)
	villages = new_villages
	for model: String in Figure.ANIMAL_PREVIEW:
		if Figure.ANIMAL_PREVIEW[model] == "fox":
			_fox_models.append(model)
	seen_from = 700.0
	hide()
	for k in mini(count, Figure.VILLAGERS.size()):
		var someone := Spectator.new()
		add_child(someone)
		someone.setup(Figure.VILLAGERS[k], self, 200 + k)
		someone.visible = false
		someone.process_mode = Node.PROCESS_MODE_DISABLED
		people.append(someone)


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


func _dress(person: Spectator) -> void:
	var cold := village.is_cold or winter_everywhere
	var model := _fox_models[person.get_index() % _fox_models.size()] if _wearing_foxes else ""
	var coat := ""
	if cold:
		var village_seed: int = villages.entries[_village_number]["seed"]
		if model in Figure.FOX_ORIGINAL:
			# Rotate all three groups together: four women in each cut, stable on revisits.
			var first := Figure.FOX_CUTS.find(Figure.FOX_ORIGINAL[model])
			coat = Figure.FOX_CUTS[posmod(first + village_seed, Figure.FOX_CUTS.size())]
		elif model.is_empty() and person.who in Figure.COATS:
			var options := Figure.winter_options(person.who)
			var pick := hash(village.latitude) if person.who == "Imani" else hash([village_seed, person.who])
			coat = options[posmod(pick, options.size())]
	person.dress(cold, coat, model)


func _process(delta: float) -> void:
	if villages == null:
		return
	if _selection_dirty:
		_choose_fox_villages()
	_guard -= delta
	if _guard < 0.0 or not is_instance_valid(village):
		_guard = 0.5
		var camera := get_viewport().get_camera_3d()
		var nearest: Village = null if camera == null else villages.find_near(camera.global_position, 900.0)
		if nearest != village:
			_move_to(nearest)
		if not _has_coats and villages.near.values().any(func(one: Village) -> bool: return one.is_cold):
			# In time, so that the picture does not stop when somebody needs them.
			_has_coats = true
			for someone in people:
				for coat: String in Figure.winter_options(someone.who):
					ResourceLoader.load_threaded_request(Figure.get_villager_path(someone.who, true, coat))
	if is_instance_valid(village):
		global_transform = village.global_transform
		var use_foxes := fox_enabled and _fox_villages.has(_village_number)
		if use_foxes != _wearing_foxes:
			# Change the whole cast together, never a few frames of mixed residents.
			_wearing_foxes = use_foxes
			_undressed.clear()
			for person in people:
				_dress(person)
		elif not _undressed.is_empty():
			_dress(_undressed.pop_back())
	super(delta)


func _exit_tree() -> void:
	if _has_coats:
		for someone in people:
			for coat: String in Figure.winter_options(someone.who):
				ResourceLoader.load_threaded_get(Figure.get_villager_path(someone.who, true, coat))


func _move_to(new_village: Village) -> void:
	village = new_village
	# The old node can outlive its entry in `near` until the end of the frame.
	_village_number = villages.near.find_key(village) if village != null else -1
	visible = village != null
	balloons.clear()
	_ship = 0
	event = Event.NOTHING
	if village == null:
		return
	global_transform = village.global_transform
	_undressed = people.duplicate()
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
	var chance := RandomNumberGenerator.new()
	chance.seed = int(village.latitude * 1000.0)
	for someone in people:
		someone.tumble = null
		someone.soot = 0.0
		var at := _strolls[chance.randi() % _strolls.size()]
		someone.group = keep_out(Vector3(at.x + chance.randf_range(-1.0, 1.0), 0.0, at.y + chance.randf_range(-1.0, 1.0)))
		someone.stand = someone.group
		someone.go_to_stand()


## Some go to bed. Nobody sees how.
func _is_present(someone: Spectator) -> bool:
	if village == null:
		return false
	var sleeps := someone.get_index() < roundi(people.size() * sleepers) and villages.dark > 0.5 and event == Event.NOTHING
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
	if occasion == &"waving" and cold_phrases and is_instance_valid(village) and village.is_cold and randf() < 0.5:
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
