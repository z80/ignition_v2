class_name Wildlife
extends Node3D
## Birds, butterflies and dolphins. They exist only around the camera, like the grass: whoever comes to a place finds
## those that live there. Nothing of them is saved, and nobody is hurt: they flee from engines and from people in a hurry.

@export_range(0, 80) var gulls := 32 ## At a coast and over the sea.
@export_range(0, 120) var birds := 48 ## Over meadows and between trees.
@export_range(0, 80) var butterflies := 30 ## Low over the ground, only by day and close to the camera.
@export_range(0, 12) var dolphins := 5 ## In one group. They visit whatever floats in the sea.
@export_range(1.0, 60.0, 0.5, "suffix:m") var shy_distance := 7.0 ## Closer to a person they fly up.
@export_range(0.0, 1.0, 0.05) var voices := 0.6 ## How loud they are.

const REACH := 260.0 ## m around the camera.
const HIGHEST := 600.0 ## m over the ground: from higher up nobody sees them.
const FASTEST := 75.0 ## m/s of the camera.
const FEARS_WIND := 2.0 ## m/s of the storm of an engine.
const FLOWER_COLORS: Array[Color] = [Color(1.0, 0.62, 0.12), Color(1.0, 0.95, 0.55), Color(0.45, 0.65, 1.0), Color(1.0, 1.0, 1.0), Color(0.95, 0.35, 0.25)]
const FEATHERS: Array[Color] = [Color(0.75, 0.52, 0.35), Color(0.95, 0.45, 0.25), Color(0.45, 0.62, 0.95), Color(1.0, 0.88, 0.35)]


class Animal:
	var place := Vector3.ZERO ## In the coordinates of the anchor: Y is up.
	var velocity := Vector3.ZERO
	var facing := Vector3.FORWARD
	var bank := 0.0
	var beat := randf() * TAU
	var strong := 0.0 ## Of the beat of its wings.
	var folded := 0.0
	var size := randf_range(0.88, 1.12)
	var color := Color.WHITE
	var offset := Vector3.ZERO ## Its place within the flock.
	var mood := 0 ## See [enum Mood].
	var left := 0.0 ## s until it does something else.
	var perch: Node3D ## What it sits on, or null: ground or water.
	var seat := Vector3.ZERO ## Where, in the coordinates of the perch or of the anchor.
	var ground := 0.0 ## Height below it, not always the newest.


class Flock:
	var kind: StringName
	var center := Vector3.ZERO
	var goal := Vector3.ZERO
	var animals: Array[Animal] = []
	var left := 0.0 ## s
	var scared := 0.0 ## s
	var from := Vector3.ZERO ## What scares it.
	var is_down := false ## Looks for food on the ground.


enum Mood { FLIES, COMES, SITS }

var world: IgnWorldView
var blast: Blast
var fleet: Fleet
var player: Walker
var perches: Array[Node3D] = [] ## Roofs and towers on which a gull may sit.
var flocks: Array[Flock] = []

var _anchor := Placed.new()
var _drawn: Dictionary[StringName, MultiMeshInstance3D] = {}
var _voices: Array[AudioStreamPlayer3D] = []
var _eye := Vector3.ZERO
var _eye_before := Vector3.INF
var _look := 0.0
var _next_voice := 3.0
var _turn := 0 ## Whose ground is measured next.
var _is_coast := false
var _speed := 0.0


func setup(new_world: IgnWorldView, new_fleet: Fleet, new_blast: Blast, new_player: Walker) -> void:
	world = new_world
	fleet = new_fleet
	blast = new_blast
	player = new_player
	_anchor.world = world
	_anchor.visible_to = 3000.0
	add_child(_anchor)
	process_priority = 63 # After the camera, the world and all that stands in it.
	blast.exploded.connect(func(place: Vector3, _energy: float) -> void: _scare_all(_anchor.to_local(place), 350.0))
	var counts := {&"gull": gulls, &"bird": birds, &"butterfly": butterflies, &"dolphin": dolphins}
	for kind: StringName in counts:
		var node := MultiMeshInstance3D.new()
		node.multimesh = MultiMesh.new()
		node.multimesh.transform_format = MultiMesh.TRANSFORM_3D
		node.multimesh.use_colors = true
		node.multimesh.use_custom_data = true
		node.multimesh.mesh = AnimalShapes.get_mesh(kind)
		node.multimesh.instance_count = maxi(counts[kind], 1)
		node.multimesh.visible_instance_count = 0
		node.custom_aabb = AABB(Vector3.ONE * -900.0, Vector3.ONE * 1800.0)
		node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		if kind == &"butterfly":
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_anchor.add_child(node)
		_drawn[kind] = node
	for k in 3:
		var voice := AudioStreamPlayer3D.new()
		voice.bus = Sound.EFFECTS
		voice.unit_size = 9.0
		voice.max_distance = 260.0
		_anchor.add_child(voice)
		_voices.append(voice)


func _process(delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if world == null or camera == null or not _is_place_for_animals(camera, delta):
		if not flocks.is_empty():
			flocks.clear()
			_draw_all()
		return
	delta = minf(delta, 0.1)
	_look -= delta
	if _look < 0.0:
		_look = 0.3
		_forget_far_ones()
		_find_new_ones()
	for flock in flocks:
		flock.left -= delta
		flock.scared -= delta
		_listen(flock)
		match flock.kind:
			&"gull":
				_live_gulls(flock, delta)
			&"bird":
				_live_birds(flock, delta)
			&"butterfly":
				_live_butterflies(flock, delta)
			&"dolphin":
				_live_dolphins(flock, delta)
	_draw_all()
	_call(delta)


# --- Where they live

func _is_place_for_animals(camera: Camera3D, delta: float) -> bool:
	var def := world.get_body_def()
	if def == null or def.air == null or not def.air.breathable or def.terrain == null or not is_visible_in_tree():
		_eye_before = Vector3.INF
		return false
	var there := camera.global_position
	var height := world.get_height_of(there)
	if height > HIGHEST + 4000.0 or height - world.get_height_of(world.get_ground(there)) > HIGHEST:
		_eye_before = Vector3.INF
		return false
	if _anchor.body != world.get_reference() or not _eye_before.is_finite() or Vector2(_eye.x, _eye.z).length() > 180.0:
		_move_anchor(there)
	_eye = _anchor.to_local(there)
	var before := _eye_before if _eye_before.is_finite() else _eye
	var jump := (_eye - before).length() / maxf(delta, 0.001)
	_speed = lerpf(_speed, minf(jump, 500.0), 1.0 - exp(-3.0 * delta)) if jump < 5000.0 else 0.0
	_eye_before = _eye
	return _speed < FASTEST


## The animals stay where they are, but count from a place that is closer.
func _move_anchor(there: Vector3) -> void:
	var is_far := _anchor.body != world.get_reference() or not _eye_before.is_finite()
	var before := _anchor.global_transform
	var place := world.get_place(there)
	_anchor.body = world.get_reference()
	_anchor.latitude = place.x
	_anchor.longitude = place.y
	_anchor.put_right()
	var change := _anchor.global_transform.affine_inverse() * before
	if is_far or change.origin.length() > 1500.0:
		flocks.clear()
	else:
		for flock in flocks:
			flock.center = change * flock.center
			flock.goal = change * flock.goal
			flock.from = change * flock.from
			for animal in flock.animals:
				animal.place = change * animal.place
				animal.velocity = change.basis * animal.velocity
				animal.ground += change.origin.y
				if animal.perch == null:
					animal.seat = change * animal.seat
	_eye_before = Vector3.INF if is_far else _anchor.to_local(there)
	_eye = _anchor.to_local(there)
	_is_coast = false
	for far: float in [500.0, 1400.0, 2600.0]:
		for k in 8:
			_is_coast = _is_coast or _is_sea(Vector3(cos(TAU * k / 8.0), 0.0, sin(TAU * k / 8.0)) * far)


## Height of the ground or the sea below this place.
func _get_ground(place: Vector3) -> float:
	return _anchor.to_local(world.get_ground(_anchor.to_global(place))).y


func _is_sea(place: Vector3) -> bool:
	return world.has_sea() and world.get_height_of(world.get_ground(_anchor.to_global(place))) < 0.02


func _get_depth(place: Vector3) -> float:
	if not _is_sea(place):
		return 0.0
	var on := world.get_ground(_anchor.to_global(place))
	var up := world.get_vertical(on)
	return world.look_for_ground(on + up, -up) - 1.0


func _count(kind: StringName) -> int:
	return flocks.reduce(func(sum: int, flock: Flock) -> int: return sum + (flock.animals.size() if flock.kind == kind else 0), 0)


func _forget_far_ones() -> void:
	var reach := {&"gull": REACH * 1.5, &"bird": REACH, &"butterfly": 48.0, &"dolphin": REACH * 1.4}
	var is_day := world.get_sun_elevation() > 1.0
	flocks = flocks.filter(func(flock: Flock) -> bool:
		var far := Vector2(flock.center.x - _eye.x, flock.center.z - _eye.z).length()
		return far < reach[flock.kind] and (is_day or flock.kind in [&"gull", &"dolphin"]))


func _find_new_ones() -> void:
	var sun := world.get_sun_elevation()
	var around := func(least: float, most: float) -> Vector3:
		var angle := randf() * TAU
		var far := randf_range(least, most)
		return Vector3(_eye.x + cos(angle) * far, 0.0, _eye.z + sin(angle) * far)
	if sun > -4.0 and _count(&"gull") + 5 <= gulls:
		var place: Vector3 = around.call(25.0, 190.0)
		place.y = _get_ground(place)
		if _is_sea(place) or _is_coast and world.get_height_of(_anchor.to_global(place)) < 45.0:
			_add_flock(&"gull", place, mini(randi_range(5, 8), gulls - _count(&"gull")))
	if sun > 2.0 and _count(&"bird") + 8 <= birds:
		var place: Vector3 = around.call(35.0, 130.0)
		place.y = _get_ground(place)
		var height := world.get_height_of(_anchor.to_global(place))
		if height > 6.0 and height < 1500.0:
			_add_flock(&"bird", place, mini(randi_range(9, 16), birds - _count(&"bird")))
	if sun > 6.0 and _count(&"butterfly") < butterflies and _eye.y - _get_ground(_eye) < 30.0:
		var place: Vector3 = around.call(5.0, 34.0)
		place.y = _get_ground(place)
		# Only where something is in blossom.
		var blossoms: Array = world.get_things_near(_anchor.to_global(place), 3.5).filter(func(thing: Dictionary) -> bool: return thing["rule"] == "flowers")
		if not blossoms.is_empty():
			place = _anchor.to_local(blossoms.pick_random()["place"])
			_add_flock(&"butterfly", place, mini(randi_range(1, 4), butterflies - _count(&"butterfly")))
	if dolphins > 0 and _count(&"dolphin") == 0 and randf() < 0.35:
		var place: Vector3 = around.call(45.0, 170.0)
		var depth := _get_depth(place)
		if depth > 9.0:
			place.y = _get_ground(place)
			_add_flock(&"dolphin", place, dolphins)


func _add_flock(kind: StringName, place: Vector3, count: int) -> void:
	var flock := Flock.new()
	flock.kind = kind
	flock.center = place
	flock.goal = place
	flock.left = randf_range(4.0, 14.0)
	var color: Color = FEATHERS.pick_random()
	for k in count:
		var animal := Animal.new()
		var angle := TAU * (k + randf()) / count
		match kind:
			&"gull":
				animal.offset = Vector3(randf_range(9.0, 26.0), randf_range(6.0, 22.0), angle) # Radius, height, where on its circle.
				animal.place = place + Vector3(cos(angle) * animal.offset.x, animal.offset.y, sin(angle) * animal.offset.x)
				if _is_sea(place) and randf() < 0.45:
					animal.mood = Mood.SITS
					animal.seat = Vector3(animal.place.x, place.y, animal.place.z)
				animal.left = randf_range(6.0, 40.0)
			&"bird":
				animal.offset = Vector3(randfn(0.0, 1.9), randfn(0.0, 0.9), randfn(0.0, 1.9))
				animal.place = place + animal.offset + Vector3(0.0, 5.0, 0.0)
				animal.color = color
			&"butterfly":
				animal.place = place + Vector3(randf_range(-3.0, 3.0), randf_range(0.4, 1.4), randf_range(-3.0, 3.0))
				animal.color = FLOWER_COLORS.pick_random()
				animal.size *= 1.6 # Really they are smaller, but nobody would see them.
			&"dolphin":
				animal.offset = Vector3(randf_range(-3.2, 3.2), 0.0, k * 2.3 - count * 1.1)
				animal.place = place + animal.offset + Vector3(0.0, -2.0, 0.0)
				animal.left = randf_range(0.5, 6.0)
		animal.ground = place.y
		animal.velocity = Vector3(cos(angle), 0.0, sin(angle)) * 3.0
		flock.animals.append(animal)
	flocks.append(flock)


# --- What scares them

func _scare_all(place: Vector3, reach: float) -> void:
	for flock in flocks:
		if flock.center.distance_to(place) < reach:
			flock.scared = randf_range(4.0, 7.0)
			flock.from = place


func _listen(flock: Flock) -> void:
	if flock.kind == &"dolphin":
		return
	var there := _anchor.to_global(flock.center)
	if blast.get_storm(there).length() > FEARS_WIND:
		if flock.scared < 0.0:
			flock.scared = randf_range(5.0, 8.0)
			flock.from = flock.center - _anchor.global_basis.inverse() * blast.get_storm(there).normalized() * 30.0


func _get_person() -> Vector3:
	return _anchor.to_local(player.global_position) if player.is_active() else Vector3.INF


# --- Flying

## Turns the velocity towards the wanted one, as fast as such a small thing can.
func _steer(animal: Animal, wanted: Vector3, agile: float, delta: float) -> void:
	var before := animal.velocity
	animal.velocity = animal.velocity.move_toward(wanted, agile * delta)
	animal.place += animal.velocity * delta
	var level := Vector3(animal.velocity.x, 0.0, animal.velocity.z)
	if level.length() > 0.3:
		# Leans into the curve.
		var side := level.normalized().cross(Vector3.UP)
		var pull := (animal.velocity - before).dot(side) / maxf(delta, 0.001)
		animal.bank = lerpf(animal.bank, clampf(pull * 0.11, -1.0, 1.0), 1.0 - exp(-4.0 * delta))
		animal.facing = animal.facing.slerp(animal.velocity.normalized(), 1.0 - exp(-7.0 * delta)).normalized() if animal.facing.dot(animal.velocity) > -0.98 * animal.velocity.length() else animal.velocity.normalized()


## Not through hills. Only a few animals measure the ground in each picture.
func _measure(animal: Animal) -> void:
	animal.ground = _get_ground(animal.place)


func _live_gulls(flock: Flock, delta: float) -> void:
	var person := _get_person()
	if flock.left < 0.0:
		flock.left = randf_range(9.0, 25.0)
		var way := Vector3(randf_range(-60.0, 60.0), 0.0, randf_range(-60.0, 60.0))
		var next := flock.center + way
		if _is_sea(next) or _is_coast and world.get_height_of(_anchor.to_global(next)) < 60.0:
			flock.goal = next
	flock.center = flock.center.move_toward(flock.goal, 2.5 * delta)
	if randi() % 20 == 0:
		flock.center.y = _get_ground(flock.center)
	if not flock.animals.is_empty():
		_turn += 1
		_measure(flock.animals[_turn % flock.animals.size()])
	for animal in flock.animals:
		animal.left -= delta
		if animal.mood == Mood.SITS:
			_sit(animal, flock, person, delta)
			continue
		var speed := 9.5
		var wanted: Vector3
		if flock.scared > 0.0:
			var away := animal.place - flock.from
			away.y = 0.0
			wanted = (away.normalized() + Vector3(0.0, 0.35, 0.0)).normalized() * 15.0
			animal.mood = Mood.FLIES
			animal.left = maxf(animal.left, 12.0)
			speed = 15.0
		elif animal.mood == Mood.COMES:
			var to := _get_seat(animal) + Vector3(0.0, 0.12, 0.0) - animal.place
			var far := to.length()
			wanted = to.normalized() * clampf(far * 0.8, 1.3, 10.0)
			if Vector2(to.x, to.z).length() > 7.0:
				wanted.y = maxf(wanted.y, -2.0) if to.y < 0.0 else wanted.y
			if far < 0.35:
				animal.mood = Mood.SITS
				animal.left = randf_range(12.0, 50.0)
			elif animal.left < -25.0:
				animal.mood = Mood.FLIES
				animal.left = randf_range(5.0, 20.0)
		else:
			# Around the middle of the flock, each on a circle of its own.
			animal.offset.z += speed / animal.offset.x * delta
			var on_circle := flock.center + Vector3(cos(animal.offset.z) * animal.offset.x, 0.0, sin(animal.offset.z) * animal.offset.x)
			on_circle.y = maxf(flock.center.y, animal.ground) + animal.offset.y + 2.0 * sin(animal.offset.z * 0.37 + animal.offset.x)
			var ahead := Vector3(-sin(animal.offset.z), 0.0, cos(animal.offset.z))
			wanted = ahead * speed + (on_circle - animal.place).limit_length(8.0) * 0.9
			if animal.left < 0.0:
				_choose_seat(animal, flock)
		if animal.place.y < animal.ground + 1.0 and animal.mood == Mood.FLIES:
			wanted.y = 4.0
		_steer(animal, wanted, 9.0 if animal.mood == Mood.COMES else 7.0, delta)
		# Long glides, and a few strong beats when it has to climb.
		var works := animal.velocity.y > 0.7 or flock.scared > 0.0 or animal.mood == Mood.COMES and animal.velocity.length() < 5.0 or sin(animal.offset.z * 1.7 + animal.offset.x) > 0.55
		animal.strong = lerpf(animal.strong, 0.62 if works else 0.05, 1.0 - exp(-4.0 * delta))
		animal.beat += delta * (21.0 if flock.scared > 0.0 else 15.0)
		animal.folded = maxf(animal.folded - delta * 3.0, 0.0)


func _get_seat(animal: Animal) -> Vector3:
	if is_instance_valid(animal.perch):
		return _anchor.to_local(animal.perch.to_global(animal.seat))
	return animal.seat


## Something high with a view, a ship that floats or stands quietly, or simply the water.
func _choose_seat(animal: Animal, flock: Flock) -> void:
	animal.left = randf_range(8.0, 20.0)
	var spots: Array[Node3D] = []
	for perch in perches:
		if is_instance_valid(perch) and perch.is_visible_in_tree() and _anchor.to_local(perch.global_position).distance_to(flock.center) < 120.0:
			spots.append(perch)
	for ship in fleet.vessels:
		if is_instance_valid(ship) and ship.visible and ship.state in [Vessel.State.RESTING, Vessel.State.TOUCHING] and not ship.is_pushing() and ship.ground_velocity.length() < 2.0 \
				and _anchor.to_local(ship.global_position).distance_to(flock.center) < 150.0:
			spots.append(ship)
			spots.append(ship) # New things are interesting.
	if not spots.is_empty() and randf() < 0.55:
		var perch: Node3D = spots.pick_random()
		var seat := _find_top(perch)
		var is_taken := flocks.any(func(others: Flock) -> bool: return others.animals.any(func(other: Animal) -> bool:
			return other != animal and is_same(other.perch, perch) and other.seat.distance_to(perch.to_local(seat)) < 0.9))
		if seat.is_finite() and not is_taken:
			animal.perch = perch
			animal.seat = perch.to_local(seat)
			animal.mood = Mood.COMES
			return
	animal.perch = null
	var there := flock.center + Vector3(randf_range(-14.0, 14.0), 0.0, randf_range(-14.0, 14.0))
	there.y = _get_ground(there)
	var person := _get_person()
	if person.is_finite() and person.distance_to(there) < shy_distance * 2.0:
		return
	animal.seat = there
	animal.mood = Mood.COMES


## The highest point of a thing near its middle, by a look from above.
func _find_top(thing: Node3D) -> Vector3:
	var up := _anchor.global_basis.y
	var side := _anchor.global_basis.x
	var middle := thing.to_global((thing as Vessel).center_of_mass) if thing is Vessel else thing.global_position
	var wide := 6.0 if not thing is Vessel else 0.5
	var spot := middle + side.rotated(up, randf() * TAU) * randf() * wide
	var question := PhysicsRayQueryParameters3D.create(spot + up * 60.0, spot - up * 2.0)
	var hit := get_world_3d().direct_space_state.intersect_ray(question)
	return hit["position"] if not hit.is_empty() and (hit["normal"] as Vector3).dot(up) > 0.35 else Vector3.INF


func _sit(animal: Animal, flock: Flock, person: Vector3, delta: float) -> void:
	if not is_instance_valid(animal.perch) and typeof(animal.perch) == TYPE_OBJECT:
		animal.perch = null
		animal.left = -1.0 # What it sat on is no more.
	var is_gone := animal.perch != null and not animal.perch.is_visible_in_tree()
	if animal.perch != null and animal.perch is Vessel and not is_gone:
		var ship := animal.perch as Vessel
		is_gone = ship.is_pushing() or ship.state == Vessel.State.DESTROYED or ship.ground_velocity.length() > 3.0
	var is_close := person.is_finite() and person.distance_to(animal.place) < shy_distance
	if is_gone or is_close or flock.scared > 0.0 or animal.left < 0.0:
		if is_close:
			flock.from = person
		animal.mood = Mood.FLIES
		animal.perch = null
		animal.left = randf_range(15.0, 45.0)
		var away := animal.place - (person if is_close else flock.center)
		animal.velocity = Vector3(away.x, 0.0, away.z).normalized() * 3.0 + Vector3(0.0, 4.5, 0.0)
		return
	var seat := _get_seat(animal)
	var swims := animal.perch == null and _is_low(animal)
	animal.place = seat + Vector3(0.0, 0.03 + 0.05 * sin(Time.get_ticks_msec() * 0.0016 + animal.offset.x) if swims else 0.06, 0.0)
	animal.velocity = Vector3.ZERO
	animal.strong = 0.0
	animal.folded = minf(animal.folded + delta * 2.5, 1.0)
	animal.bank = 0.0
	# Looks around now and then.
	var look := Vector3(sin(animal.offset.x * 5.0 + floorf(animal.left * 0.35) * 0.9), 0.0, cos(animal.offset.x * 5.0 + floorf(animal.left * 0.35) * 0.9))
	animal.facing = animal.facing.slerp(look, 1.0 - exp(-3.0 * delta)).normalized() if animal.facing.dot(look) > -0.95 else look


func _is_low(animal: Animal) -> bool:
	return world.has_sea() and world.get_height_of(_anchor.to_global(animal.seat)) < 0.1


func _live_birds(flock: Flock, delta: float) -> void:
	var person := _get_person()
	var is_down := flock.is_down
	var is_close := person.is_finite() and person.distance_to(flock.center) < shy_distance + 5.0
	if is_down and (flock.scared > 0.0 or is_close or flock.left < 0.0):
		flock.is_down = false
		flock.left = randf_range(18.0, 40.0)
		if is_close:
			flock.scared = 2.5
			flock.from = person
		_choose_way(flock)
	elif not is_down and flock.left < 0.0:
		flock.left = randf_range(8.0, 20.0)
		if randf() < 0.3 and not is_close and flock.scared < 0.0 and not _is_sea(flock.center):
			flock.is_down = true
			for animal in flock.animals:
				animal.seat = flock.center + Vector3(randfn(0.0, 2.6), 0.0, randfn(0.0, 2.6))
				animal.seat.y = _get_ground(animal.seat)
		else:
			_choose_way(flock)
	if not is_down:
		var way := flock.goal - flock.center
		if flock.scared > 0.0:
			way = flock.center - flock.from
		way.y = 0.0
		if way.length() < 6.0:
			_choose_way(flock)
		flock.center += way.normalized() * (14.0 if flock.scared > 0.0 else 8.0) * delta
		if randi() % 6 == 0:
			var ground := _get_ground(flock.center + way.normalized() * 6.0)
			flock.center.y = lerpf(flock.center.y, ground + 4.0 + 3.0 * sin(flock.left * 0.4), 0.35)
	var time := Time.get_ticks_msec() * 0.001
	for animal in flock.animals:
		if is_down:
			var to := animal.seat - animal.place
			if to.length() > 0.12 and animal.mood != Mood.SITS:
				_steer(animal, to.normalized() * clampf(to.length() * 2.0, 0.8, 7.0), 22.0, delta)
				animal.strong = 0.75
				animal.beat += delta * 48.0
			else:
				# Hops and pecks.
				animal.mood = Mood.SITS
				animal.folded = minf(animal.folded + delta * 5.0, 1.0)
				animal.strong = 0.0
				animal.bank = 0.0
				animal.place = animal.seat + Vector3(0.0, 0.045, 0.0)
				var look := Vector3(sin(animal.beat + floorf(time * 0.6 + animal.beat)), 0.0, cos(animal.beat + floorf(time * 0.6 + animal.beat)))
				animal.facing = Vector3(look.x, -0.75 if fmod(time * 1.4 + animal.beat, 2.0) < 0.35 else 0.0, look.z).normalized()
			continue
		animal.mood = Mood.FLIES
		animal.folded = maxf(animal.folded - delta * 8.0, 0.0)
		# All together, but each a little by itself.
		var there := flock.center + animal.offset.rotated(Vector3.UP, time * 0.35) + Vector3(sin(time * 1.3 + animal.beat * 0.01), sin(time * 1.9 + animal.offset.x), cos(time * 1.1 + animal.offset.z)) * 0.6
		var wanted := (there - animal.place) * 2.2 + (flock.goal - flock.center).normalized() * 6.0
		_steer(animal, wanted.limit_length(17.0), 30.0, delta)
		animal.strong = lerpf(animal.strong, 0.12 if sin(time * 3.1 + animal.offset.x * 3.0) > 0.72 else 0.8, 1.0 - exp(-14.0 * delta))
		animal.beat += delta * 50.0


func _choose_way(flock: Flock) -> void:
	for attempt in 6:
		var goal := Vector3(_eye.x + randf_range(-95.0, 95.0), 0.0, _eye.z + randf_range(-95.0, 95.0))
		if not _is_sea(goal):
			flock.goal = goal
			return


func _live_butterflies(flock: Flock, delta: float) -> void:
	var time := Time.get_ticks_msec() * 0.001
	if not flock.animals.is_empty() and randi() % 3 == 0:
		_measure(flock.animals.pick_random())
	for animal in flock.animals:
		animal.left -= delta
		if animal.left < 0.0:
			animal.left = randf_range(0.4, 1.6)
			var home := flock.goal - animal.place
			animal.offset = Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.0, 1.0)) * 1.7 + Vector3(home.x, 0.0, home.z).limit_length(3.0) * 0.25
		var high := animal.ground + 0.75 + 0.4 * sin(time * 0.9 + animal.beat * 0.02) - animal.place.y
		var wanted := animal.offset + Vector3(0.0, high * 1.6 + 0.9 * sin(time * 9.0 + animal.size * 40.0), 0.0)
		if flock.scared > 0.0:
			var away := animal.place - flock.from
			wanted = Vector3(away.x, 1.5, away.z).normalized() * 6.0
		_steer(animal, wanted, 11.0, delta)
		animal.bank = 0.0
		animal.strong = 1.05
		animal.beat += delta * 34.0


# --- Dolphins

const JUMP := 1.25 ## s in the air.
const JUMP_HEIGHT := 1.9 ## m

func _live_dolphins(flock: Flock, delta: float) -> void:
	# They swim around whatever floats, otherwise wherever they like.
	var guest := _find_guest(flock)
	if flock.left < 0.0:
		flock.left = randf_range(1.0, 2.0)
		var angle := randf_range(-0.5, 0.5)
		var way := (flock.goal - flock.center)
		way.y = 0.0
		way = (way.normalized() if way.length() > 0.5 else Vector3.RIGHT).rotated(Vector3.UP, angle)
		if guest.is_finite():
			var beside := flock.center - guest
			beside.y = 0.0
			var far := beside.length()
			var around := beside.normalized().cross(Vector3.UP)
			way = (around + beside.normalized() * clampf((15.0 - far) * 0.09, -1.5, 1.0)).normalized()
		for attempt in 8: # Never onto the beach.
			if _get_depth(flock.center + way * 22.0) > 6.0:
				break
			way = way.rotated(Vector3.UP, 0.8)
		flock.goal = flock.center + way * 40.0
	var heading := flock.goal - flock.center
	heading.y = 0.0
	heading = heading.normalized()
	var speed := 5.2
	flock.center += heading * speed * delta
	flock.center.y = _anchor.to_local(world.get_ground(_anchor.to_global(flock.center))).y
	var side := heading.cross(Vector3.UP)
	for animal in flock.animals:
		animal.left -= delta
		var before := animal.place
		var there := flock.center + side * animal.offset.x - heading * animal.offset.z
		var on := animal.place.lerp(there, 1.0 - exp(-1.4 * delta))
		var height: float
		if animal.left < -JUMP:
			animal.left = randf_range(3.0, 11.0)
			_make_splash(animal.place, 0.9)
		if animal.left < 0.0:
			if animal.mood == Mood.SITS: # Has just left the water.
				animal.mood = Mood.FLIES
				_make_splash(animal.place, 0.6)
			var t := -animal.left / JUMP
			height = -0.35 + (JUMP_HEIGHT + 0.35) * 4.0 * t * (1.0 - t)
		else:
			animal.mood = Mood.SITS
			# Just below, and with the back above the surface to breathe.
			height = -0.75 + 0.55 * sin(animal.left * 1.5 + animal.size * 30.0) - 0.5 * smoothstep(1.4, 0.7, animal.left) * smoothstep(0.0, 0.7, animal.left)
		on.y = flock.center.y + (height if animal.left < 0.0 else lerpf(before.y - flock.center.y, height, 1.0 - exp(-5.0 * delta)))
		animal.place = on
		animal.velocity = (on - before) / maxf(delta, 0.001)
		if animal.velocity.length() > 0.5:
			var steep := Vector3(animal.velocity.x, clampf(animal.velocity.y, -6.0, 6.0), animal.velocity.z)
			animal.facing = animal.facing.slerp(steep.normalized(), 1.0 - exp(-9.0 * delta)).normalized() if animal.facing.dot(steep) > 0.0 else steep.normalized()
		animal.strong = 0.16
		animal.beat += delta * 8.5


## Something that floats, or somebody who swims. In the coordinates of the anchor.
func _find_guest(flock: Flock) -> Vector3:
	var out := Vector3.INF
	var nearest := 320.0
	for ship in fleet.vessels:
		if is_instance_valid(ship) and ship.state in [Vessel.State.RESTING, Vessel.State.TOUCHING] and not ship.instruments.is_empty() and world.has_sea() and float(ship.instruments["height"]) < 4.0 and is_finite(ship.core.get_sea_clearance(world)):
			var place := _anchor.to_local(ship.to_global(ship.center_of_mass))
			if place.distance_to(flock.center) < nearest:
				nearest = place.distance_to(flock.center)
				out = place
	var person := _get_person()
	if person.is_finite() and _is_sea(person) and person.distance_to(flock.center) < nearest:
		out = person
	return out


func _make_splash(place: Vector3, size: float) -> void:
	if place.distance_to(_eye) > 160.0:
		return
	var splash := Splash.new()
	splash.size = size
	splash.volume = -13.0
	splash.high = 0.32
	splash.position = Vector3(place.x, _get_ground(place), place.z)
	_anchor.add_child(splash)


# --- Drawing and calling

func _draw_all() -> void:
	for kind in _drawn:
		var mesh := _drawn[kind].multimesh
		var count := 0
		for flock in flocks:
			if flock.kind != kind:
				continue
			for animal in flock.animals:
				if count >= mesh.instance_count:
					break
				var up := Vector3.UP if absf(animal.facing.y) < 0.97 else Vector3.BACK
				var turn := Basis.looking_at(animal.facing, up) * Basis(Vector3.BACK, -animal.bank)
				mesh.set_instance_transform(count, Transform3D(turn.scaled(Vector3.ONE * animal.size), animal.place))
				mesh.set_instance_color(count, animal.color)
				mesh.set_instance_custom_data(count, Color(fmod(animal.beat, TAU), animal.strong, animal.folded, 0.0))
				count += 1
		mesh.visible_instance_count = count


func _call(delta: float) -> void:
	_next_voice -= delta
	if _next_voice > 0.0 or voices <= 0.0:
		return
	_next_voice = randf_range(1.8, 7.0)
	var near := flocks.filter(func(flock: Flock) -> bool: return flock.kind in [&"gull", &"bird"] and flock.center.distance_to(_eye) < 140.0)
	if near.is_empty():
		return
	var flock: Flock = near.pick_random()
	for voice in _voices:
		if not voice.playing:
			voice.stream = preload("res://world/nature/sounds/gull.wav") if flock.kind == &"gull" else preload("res://world/nature/sounds/bird.wav")
			voice.position = (flock.animals.pick_random() as Animal).place
			voice.volume_db = linear_to_db(voices) - (2.0 if flock.kind == &"gull" else 6.0)
			voice.pitch_scale = randf_range(0.88, 1.15)
			voice.play()
			return
