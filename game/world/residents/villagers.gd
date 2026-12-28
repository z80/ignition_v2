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

var villages: Villages
var village: Village

var _walls: Array[Dictionary] = [] ## "at" (x, z), "turn", "half" (Vector2), "reach".
var _posts: Array[Vector3] = [] ## x, z, radius: well, trees, lamps.
var _strolls: PackedVector2Array = [] ## Places on the streets and paths.
var _ship := 0 ## Instance id of the ship at which they look.
var _guard := 0.0
var _has_coats := false
var _undressed: Array[Spectator] = [] ## They still wear the clothes of another climate.


func setup(new_villages: Villages, new_world: IgnWorldView, new_fleet: Fleet, new_blast: Blast, new_agency: Agency) -> void:
	_begin(new_world, new_fleet, new_blast, new_agency)
	villages = new_villages
	seen_from = 700.0
	hide()
	for k in mini(count, Figure.VILLAGERS.size()):
		var someone := Spectator.new()
		add_child(someone)
		someone.setup(Figure.VILLAGERS[k], self, 200 + k)
		someone.visible = false
		someone.process_mode = Node.PROCESS_MODE_DISABLED
		people.append(someone)


func _process(delta: float) -> void:
	if villages == null:
		return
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
				ResourceLoader.load_threaded_request(Figure.get_villager_path(someone.who, true))
	if is_instance_valid(village):
		global_transform = village.global_transform
		if not _undressed.is_empty():
			(_undressed.pop_back() as Spectator).dress(village.is_cold or winter_everywhere)
	super(delta)


func _exit_tree() -> void:
	if _has_coats:
		for someone in people:
			ResourceLoader.load_threaded_get(Figure.get_villager_path(someone.who, true))


func _move_to(new_village: Village) -> void:
	village = new_village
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
	_strolls.clear()
	for house: Dictionary in village.plan["houses"]:
		var half: Vector2 = house["half"] + Vector2(0.4, 0.4)
		_walls.append({"at": house["at"], "turn": float(house["turn"]), "half": half, "reach": half.length()})
	for thing: Dictionary in village.plan["things"]:
		var room: float = {&"well": 1.5, &"tree": 0.55, &"lamp": 0.35, &"bale": 1.1, &"cart": 1.7}.get(Village.THINGS[thing["kind"]], 0.0)
		if room > 0.0:
			_posts.append(Vector3(thing["at"].x, thing["at"].y, room))
	for way: PackedVector2Array in village.plan["ways"]:
		for k in way.size() - 1:
			for t in ceili(way[k].distance_to(way[k + 1]) / 5.0):
				var place := way[k].lerp(way[k + 1], t * 5.0 / way[k].distance_to(way[k + 1]))
				if place.length() < village.built:
					_strolls.append(place)
	var chance := RandomNumberGenerator.new()
	chance.seed = int(village.latitude * 1000.0)
	for someone in people:
		someone.tumble = null
		someone.soot = 0.0
		var at := _strolls[chance.randi() % _strolls.size()] * chance.randf_range(0.35, 1.0)
		someone.group = keep_out(Vector3(at.x, 0.0, at.y))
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


func _get_occasion(someone: Spectator) -> StringName:
	var out := super(someone)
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


## Along a wall instead of against it.
func around(place: Vector3, way: Vector3) -> Vector3:
	var ahead := place + way * 1.4
	var free := keep_out(ahead)
	if free.is_equal_approx(ahead):
		return way
	var out := free - ahead
	out.y = 0.0
	out = out.normalized()
	var along := way - out * way.dot(out)
	if along.length() < 0.25:
		along = out.cross(Vector3.UP)
	return (along.normalized() + out * 0.25).normalized()


## Somewhere on the streets, if nothing is in the way.
func find_free_place(from: RandomNumberGenerator, now: Vector3) -> Vector3:
	if _strolls.is_empty():
		return now
	var out := now
	for attempt in 12:
		var spot := _strolls[from.randi() % _strolls.size()]
		out = keep_out(Vector3(spot.x + from.randf_range(-1.2, 1.2), 0.0, spot.y + from.randf_range(-1.2, 1.2)))
		var way := Vector2(out.x - now.x, out.z - now.z)
		if way.length() < 4.0 or way.length() > 45.0:
			continue
		var is_open := true
		for k in range(1, ceili(way.length() / 2.0)):
			var between := Vector3(now.x, 0.0, now.z).lerp(Vector3(out.x, 0.0, out.z), k * 2.0 / way.length())
			is_open = is_open and keep_out(between).is_equal_approx(between)
		if is_open:
			break
	out.y = get_ground(out)
	return out
