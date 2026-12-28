class_name Spectators
extends Crowd
## The people around the launch pad. They stroll about while it is empty, gather in front of a rocket, wave when
## somebody gets into it, cheer at the launch, and are blown away by its exhaust if they stand too close.

const PAD := 20.0 ## m around the middle of the pad where nobody walks.
const HALL := Vector3(0.0, 0.0, 100.0)
const HALL_SIZE := Vector2(17.0, 22.0) ## Half of it, with some room around, m.
const MONUMENT := Vector3(-13.0, 0.0, 29.0) ## Of the node with this name, see [Monument].
const MONUMENT_SIZE := 3.0 ## m around its middle where nobody walks.
const GUEST := "Braun" ## He belongs to nobody's crew, and will be proud of the monument.
const GUEST_STAND := Vector3(36.9, 0.0, 25.8) ## 45 m from the pad, beside the others.
const GUEST_NAME := "Wernher von Braun"
const FAR := 105.0 ## m. Nobody walks farther away from the pad.
const FRONT := 0.75 ## From the pad to the middle of the crowd, radians from the road to the east. The tower is not in the way there.
## Where the groups stand: radians beside the middle, and metres from the pad. The first ones are right in front of
## the [LaunchCamera], which sees the pad between them.
const GROUPS: Array[Vector2] = [
	Vector2(-0.036, 57.0), Vector2(0.05, 57.5), Vector2(-0.13, 43.0), Vector2(0.12, 41.0), Vector2(0.15, 52.0),
	Vector2(-0.17, 53.0), Vector2(0.27, 36.0), Vector2(-0.25, 36.0), Vector2(0.33, 47.0), Vector2(-0.33, 46.0),
	Vector2(-0.45, 40.0), Vector2(0.48, 41.0), Vector2(0.62, 50.0), Vector2(-0.6, 50.0)]

@export var count := 34 ## People of the crowd. Those of the agency who are at home come too.

var has_monument := false


func setup(new_world: IgnWorldView, new_fleet: Fleet, new_blast: Blast, new_agency: Agency) -> void:
	_begin(new_world, new_fleet, new_blast, new_agency)
	var names: Array[String] = []
	names.assign(Figure.CROWD.slice(0, count) + Agency.PEOPLE)
	var places := RandomNumberGenerator.new()
	places.seed = 5
	# In groups in a wide arc in front of the rocket, some bold and some careful.
	var group := 0
	var left := 0
	var middle := Vector3.ZERO
	for k in names.size():
		var someone := Spectator.new()
		add_child(someone)
		if left == 0:
			left = 3 if group < 2 else places.randi_range(2, 5)
			var where := GROUPS[group % GROUPS.size()]
			middle = Vector3(sin(FRONT + where.x), 0.0, cos(FRONT + where.x)) * (where.y + places.randf_range(-0.7, 0.7) + floorf(group / float(GROUPS.size())) * 3.0)
			group += 1
		left -= 1
		someone.group = middle
		someone.stand = middle + Vector3(1.05, 0.0, 0.0).rotated(Vector3.UP, left * 1.4 + group) * (0.0 if left == 0 else 1.0)
		someone.stand = keep_out(someone.stand)
		if absf(someone.stand.x) < 6.0:
			someone.stand.x = 6.0 * (1.0 if k % 2 else -1.0) # The road stays free.
		someone.setup(names[k], self, k)
		people.append(someone)
	var guest := Spectator.new()
	add_child(guest)
	guest.group = GUEST_STAND
	guest.stand = GUEST_STAND
	guest.setup(GUEST, self, people.size())
	people.append(guest)


func _is_present(someone: Spectator) -> bool:
	someone.is_hurt = agency.is_hurt(someone.who)
	someone.glows = agency.is_glowing(someone.who)
	return someone.who != away and agency.is_at_home(someone.who)


## The stone rocket comes and goes, see shows_monument in first_flight.gd. While it is there, the guest walks around it;
## otherwise he is one of the residents.
func set_monument(on: bool) -> void:
	has_monument = on
	var guest := find(GUEST)
	if guest == null:
		return
	guest.haunt = MONUMENT if on else Vector3.INF
	guest.group = MONUMENT if on else GUEST_STAND
	guest.stand = MONUMENT + Vector3(3.4, 0.0, -3.2) if on else GUEST_STAND # From both he sees the pad.
	if on:
		guest.go_to_stand()


func _see_what_happens() -> void:
	event = Event.NOTHING
	var nearest := 9000.0
	for ship in fleet.vessels:
		if not is_instance_valid(ship) or ship.state == Vessel.State.DESTROYED or ship.instruments.is_empty() or not ship._is_near:
			continue
		var place := to_local(ship.to_global(ship.center_of_mass))
		if ship.state == Vessel.State.RESTING:
			if event != Event.LAUNCH and Vector2(place.x, place.z).length() < 15.0:
				event = Event.WAITS if ship.crew.is_empty() else Event.READY
		elif place.length() < nearest and (ship.instruments["thrust"] > 0.0 or ship.instruments["vertical_speed"] > 20.0 or not ship.crew.is_empty()):
			nearest = place.length()
			event = Event.LAUNCH
			watched = place


## The nearest place where somebody can stand: not on the pad and not in a wall.
func keep_out(place: Vector3) -> Vector3:
	var flat := Vector2(place.x, place.z)
	if flat.length() < PAD:
		flat = flat.normalized() * PAD if flat.length() > 0.1 else Vector2(0.0, PAD)
	var beside := flat - Vector2(HALL.x, HALL.z)
	if absf(beside.x) < HALL_SIZE.x and absf(beside.y) < HALL_SIZE.y:
		if HALL_SIZE.x - absf(beside.x) < HALL_SIZE.y - absf(beside.y):
			beside.x = HALL_SIZE.x * (1.0 if beside.x >= 0.0 else -1.0)
		else:
			beside.y = HALL_SIZE.y * (1.0 if beside.y >= 0.0 else -1.0)
		flat = Vector2(HALL.x, HALL.z) + beside
	var stone := flat - Vector2(MONUMENT.x, MONUMENT.z)
	if has_monument and stone.length() < MONUMENT_SIZE and place.y < 12.0:
		flat += (stone.normalized() if stone.length() > 0.1 else Vector2.RIGHT) * (MONUMENT_SIZE - stone.length())
	return Vector3(flat.x, place.y, flat.y)


## Around the pad and the hall instead of through them.
func around(place: Vector3, way: Vector3) -> Vector3:
	for thing: Array in [[Vector3.ZERO, PAD, 5.0], [HALL, 27.0, 5.0]] + ([[MONUMENT, MONUMENT_SIZE, 1.2]] if has_monument else []):
		var middle: Vector3 = thing[0]
		var beside := Vector3(place.x - middle.x, 0.0, place.z - middle.z)
		var gap: float = beside.length() - float(thing[1])
		var room: float = thing[2]
		if gap < room and way.dot(beside) < 0.0:
			var out := beside.normalized()
			var along := way - out * way.dot(out)
			if along.length() < 0.2:
				along = out.cross(Vector3.UP)
			way = way.lerp(along.normalized() + out * maxf(-gap, 0.0) * 0.2, clampf(1.0 - gap / room, 0.0, 1.0)).normalized()
	return way


## The next stop on a walk around something: never through it.
func find_place_around(middle: Vector3, now: Vector3, from: RandomNumberGenerator) -> Vector3:
	var beside := Vector3(now.x - middle.x, 0.0, now.z - middle.z)
	if beside.length() < 0.5:
		beside = Vector3.RIGHT
	var step := from.randf_range(0.7, 1.4)
	if beside.length() > 9.0:
		step = 0.0 # He comes back from farther away.
	var out := middle + beside.normalized().rotated(Vector3.UP, step) * from.randf_range(MONUMENT_SIZE + 1.2, MONUMENT_SIZE + 2.4)
	out.y = get_ground(out)
	return out


## Whom somebody has right in front of him, if he has a name that everybody should know. Otherwise empty.
func get_name_near(place: Vector3) -> String:
	var guest := find(GUEST)
	return GUEST_NAME if guest and guest.visible and guest.position.distance_to(place) < 3.5 else ""


func find_free_place(from: RandomNumberGenerator, _now: Vector3) -> Vector3:
	for attempt in 20:
		var angle := from.randf_range(-2.6, 2.6)
		var out := Vector3(sin(angle), 0.0, cos(angle)) * from.randf_range(PAD + 3.0, FAR * 0.65)
		if keep_out(out) == out:
			out.y = get_ground(out)
			return out
	return Vector3(12.0, 0.0, 40.0)
