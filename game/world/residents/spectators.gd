class_name Spectators
extends Node3D
## The people around the launch pad. They stroll about while it is empty, gather in front of a rocket, wave when
## somebody gets into it, cheer at the launch, and are blown away by its exhaust if they stand too close. They always get up again.

enum Event {NOTHING, WAITS, READY, LAUNCH} ## Empty; a rocket on the pad; with somebody in it; in the air.

const PAD := 20.0 ## m around the middle of the pad where nobody walks.
const HALL := Vector3(0.0, 0.0, 100.0)
const HALL_SIZE := Vector2(17.0, 22.0) ## Half of it, with some room around, m.
const MONUMENT := Vector3(-13.0, 0.0, 29.0) ## Of the node with this name, see [Monument].
const MONUMENT_SIZE := 3.0 ## m around its middle where nobody walks.
const GUEST := "Braun" ## He belongs to nobody's crew, and will be proud of the monument.
const GUEST_STAND := Vector3(36.9, 0.0, 25.8) ## 45 m from the pad, beside the others.
const GUEST_NAME := "Wernher von Braun"
const RESPECT := 3.0 ## m between somebody who glows and all others.
const FAR := 105.0 ## m. Nobody walks farther away from the pad.
const FRONT := 0.75 ## From the pad to the middle of the crowd, radians from the road to the east. The tower is not in the way there.
## Where the groups stand: radians beside the middle, and metres from the pad. The first ones are right in front of
## the [LaunchCamera], which sees the pad between them.
const GROUPS: Array[Vector2] = [
	Vector2(-0.036, 57.0), Vector2(0.05, 57.5), Vector2(-0.13, 43.0), Vector2(0.12, 41.0), Vector2(0.15, 52.0),
	Vector2(-0.17, 53.0), Vector2(0.27, 36.0), Vector2(-0.25, 36.0), Vector2(0.33, 47.0), Vector2(-0.33, 46.0),
	Vector2(-0.45, 40.0), Vector2(0.48, 41.0), Vector2(0.62, 50.0), Vector2(-0.6, 50.0)]

@export var count := 34 ## People of the crowd. Those of the agency who are at home come too.

@export_group("Speech")
@export var shared_phrases: Phrases ## For everybody who has none of his own.
## Name of a character, for example "Edwin": what only he says.
@export var own_phrases: Dictionary[String, Phrases] = {}
@export_range(0.0, 1.0, 0.01) var speech_chance_player := 1.0 ## Of each wave at the player. 0: never, 1: always.
@export_range(0.0, 1.0, 0.01) var speech_chance_rocket := 0.1 ## Of each wave or cheer for a rocket. 0: never, 1: always.
@export_range(0.5, 20.0, 0.1, "suffix:s") var balloon_seconds := 4.0 ## So long a balloon stays.
@export_range(5.0, 200.0, 1.0, "suffix:m") var balloon_reach := 45.0 ## From farther away it cannot be read.
@export var wave_pause := Vector2(25.0, 50.0) ## s, at least and at most, until the same person waves at the player again.

var world: IgnWorldView
var fleet: Fleet
var blast: Blast
var agency: Agency
var event := Event.NOTHING
var watched := Vector3.ZERO ## Where the rocket is, seen from the pad.
var has_player := false
var player_place := Vector3.ZERO
var time := 0.0
var has_monument := false
var away := "" ## Who the player is at the moment: not in the crowd.

var people: Array[Spectator] = []
## "who", "words", "age" and "left" (s) for each. Drawn by balloons.gd, which adds a "lift" once it has found a place.
var balloons: Array[Dictionary] = []

var _look := 0.0
var _since_crash := INF ## s
var _unsaid: Dictionary[String, Array] = {} ## Lines that somebody has not used yet.


func setup(new_world: IgnWorldView, new_fleet: Fleet, new_blast: Blast, new_agency: Agency) -> void:
	world = new_world
	fleet = new_fleet
	blast = new_blast
	agency = new_agency
	process_priority = 64 # After the launch site and the engines.
	blast.exploded.connect(_on_exploded)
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


func _process(delta: float) -> void:
	if world == null:
		return
	var camera := get_viewport().get_camera_3d()
	var is_near := is_visible_in_tree() and camera != null and camera.global_position.distance_to(global_position) < 1200.0
	for someone in people:
		var here := is_near and someone.who != away and agency.is_at_home(someone.who)
		someone.is_hurt = agency.is_hurt(someone.who)
		someone.glows = agency.is_glowing(someone.who)
		if someone.visible != here:
			someone.visible = here
			someone.process_mode = Node.PROCESS_MODE_INHERIT if here else Node.PROCESS_MODE_DISABLED
	if not is_near:
		balloons.clear()
		return
	delta = minf(delta, 0.1)
	time += delta
	_since_crash += delta
	_let_balloons_go(delta)
	_look -= delta
	if _look < 0.0:
		_look = 0.15
		_see_what_happens()
	for someone in people:
		if someone.visible:
			someone.live(delta)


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


func find(who: String) -> Spectator:
	for someone in people:
		if someone.who == who:
			return someone
	return null


## Everybody at his place at once: when nobody has seen how he got there. `clean`: as if nothing had blown him away.
func gather(clean := false) -> void:
	_see_what_happens()
	for someone in people:
		if clean:
			someone.tumble = null
			someone.soot = 0.0
		if someone.tumble == null:
			someone.go_to_stand()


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


func _on_exploded(place: Vector3, energy: float) -> void:
	if world.get_reference() != &"home" or global_position.length() > 1.0e5:
		return
	var from := to_local(place)
	_since_crash = 0.0
	for someone in people:
		if someone.visible:
			var kick := Tumble.get_kick(from, energy, someone.position, Vector3.UP)
			if kick.length() > 3.4:
				someone.blow_away(kick)


# --- What they say

## Somebody begins to wave or to cheer: for the player, or for a rocket. Whoever still has a balloon finishes that first.
func somebody_waves(someone: Spectator) -> void:
	if randf() >= (speech_chance_player if someone.greets else speech_chance_rocket):
		return
	if balloons.any(func(balloon: Dictionary) -> bool: return balloon["who"] == someone):
		return
	var words := get_next_words(someone.who, _get_occasion(someone))
	if words != "":
		balloons.append({"who": someone, "words": words, "age": 0.0, "left": balloon_seconds})


func _let_balloons_go(delta: float) -> void:
	for balloon in balloons:
		balloon["age"] += delta
		balloon["left"] -= delta
	balloons = balloons.filter(func(balloon: Dictionary) -> bool:
		return balloon["left"] > 0.0 and balloon["who"].visible and balloon["who"].tumble == null)


func _get_occasion(someone: Spectator) -> StringName:
	if someone.greets:
		if agency.is_glowing(away):
			return &"glowing"
		if agency.is_hurt(away):
			return &"crash"
	if _since_crash < 60.0:
		return &"crash"
	if someone.soot > 0.15:
		return &"blown_away"
	return &"launch" if event == Event.LAUNCH else &"waving"


## Every line once, in random order, before one of them comes back.
func get_next_words(who: String, occasion: StringName) -> String:
	var phrases: Phrases = own_phrases.get(who)
	if phrases == null or phrases.is_empty():
		phrases = shared_phrases
	if phrases == null:
		return ""
	var key := "%s %s" % [who, occasion]
	var left: Array = _unsaid.get(key, [])
	if left.is_empty():
		left = phrases.get_lines(occasion).duplicate()
		left.shuffle()
		_unsaid[key] = left
	# The same joke twice at the same time is none.
	var said := balloons.map(func(balloon: Dictionary) -> String: return balloon["words"])
	for k in left.size():
		if not left[k] in said:
			return left.pop_at(k)
	return left.pop_back() if not left.is_empty() else ""


# --- What the people know about the place

func get_wind(place: Vector3) -> Vector3:
	var out := global_basis.inverse() * blast.get_storm(to_global(place)) * Tumble.COMIC
	out.y = 0.0
	return out


func get_ground(place: Vector3) -> float:
	return to_local(world.get_ground(to_global(place))).y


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


## Nobody walks through anybody else, or through the player.
func keep_apart(me: Spectator) -> Vector3:
	var out := Vector3.ZERO
	for other in people:
		if other != me and other.visible:
			var way := me.position - other.position
			way.y = 0.0
			var gap := way.length()
			if gap < 0.9:
				out += (way / gap if gap > 0.01 else Vector3.RIGHT.rotated(Vector3.UP, me.get_index())) * (0.9 - gap) * 2.0
	if has_player:
		var way := me.position - player_place
		way.y = 0.0
		if way.length() < 0.8 and way.length() > 0.01:
			out += way.normalized() * (0.8 - way.length()) * 8.0
	return out


## Where those are who glow, without the one who asks.
func _get_glowing(besides: Spectator) -> Array[Vector3]:
	var out: Array[Vector3] = []
	for other in people:
		if other.glows and other.visible and other != besides:
			out.append(other.position)
	if has_player and agency.is_glowing(away):
		out.append(player_place)
	return out


## The direction away from the nearest one who glows. ZERO: nobody is so close, or he glows himself.
func get_way_from_glow(me: Spectator, reach: float) -> Vector3:
	var out := Vector3.ZERO
	if me.glows:
		return out
	for place in _get_glowing(me):
		var way := Vector3(me.position.x - place.x, 0.0, me.position.z - place.z)
		if way.length() < reach:
			reach = way.length()
			out = way.normalized() if reach > 0.01 else Vector3.RIGHT
	return out


func is_near_glow(place: Vector3, me: Spectator) -> bool:
	return not me.glows and _get_glowing(me).any(func(other: Vector3) -> bool: return Vector2(place.x - other.x, place.z - other.z).length() < RESPECT + 1.5)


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


func find_free_place(from: RandomNumberGenerator) -> Vector3:
	for attempt in 20:
		var angle := from.randf_range(-2.6, 2.6)
		var out := Vector3(sin(angle), 0.0, cos(angle)) * from.randf_range(PAD + 3.0, FAR * 0.65)
		if keep_out(out) == out:
			out.y = get_ground(out)
			return out
	return Vector3(12.0, 0.0, 40.0)
