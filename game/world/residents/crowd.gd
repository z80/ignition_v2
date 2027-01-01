class_name Crowd
extends Node3D
## People who live their own life at one place: they stroll about, wave at the player, watch rockets, say something, and are
## blown away if an engine or an explosion is too close. They always get up again.
##
## What is special about the place is in [Spectators] (the launch site) and [Villagers].

enum Event {NOTHING, WAITS, READY, LAUNCH} ## Nothing; a rocket stands there; with somebody in it; in the air.

const RESPECT := 3.0 ## m between somebody who glows and all others.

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
var watched := Vector3.ZERO ## Where the rocket is, seen from the middle of the place.
var has_player := false
var player_place := Vector3.ZERO
var time := 0.0
var away := "" ## Who the player is at the moment: not in the crowd.
var seen_from := 1200.0 ## m. Farther from the camera nobody is there.

var people: Array[Spectator] = []
## "who", "words", "age" and "left" (s) for each. Drawn by balloons.gd, which adds a "lift" once it has found a place.
var balloons: Array[Dictionary] = []

var _look := 0.0
var _since_crash := INF ## s
var _unsaid: Dictionary[String, Array] = {} ## Lines that somebody has not used yet.


func _begin(new_world: IgnWorldView, new_fleet: Fleet, new_blast: Blast, new_agency: Agency) -> void:
	world = new_world
	fleet = new_fleet
	blast = new_blast
	agency = new_agency
	process_priority = 64 # After the launch site and the engines.
	blast.exploded.connect(_on_exploded)


# --- What is different at each place

## Is he here at the moment? Also the place to change how he looks.
func _is_present(_someone: Spectator) -> bool:
	return true


func _see_what_happens() -> void:
	pass


## Where everybody looks who has nothing else to look at.
func get_sight() -> Vector3:
	return Vector3.ZERO


## The nearest place where somebody can stand: not in a wall.
func keep_out(place: Vector3) -> Vector3:
	return place


## Around things instead of through them.
func around(_place: Vector3, way: Vector3) -> Vector3:
	return way


func find_free_place(_from: RandomNumberGenerator, now: Vector3) -> Vector3:
	return now


## The corners of a way to a place, the last one is the place itself. Empty: nobody can get there.
func find_route(_from: Vector3, to: Vector3) -> Array[Vector3]:
	return [to]


## The next stop on a walk around something: never through it.
func find_place_around(_middle: Vector3, now: Vector3, from: RandomNumberGenerator) -> Vector3:
	return find_free_place(from, now)


# --- Their life

func _near_camera(camera: Camera3D) -> bool:
	return camera.global_position.distance_to(global_position) < seen_from


func _process(delta: float) -> void:
	if world == null:
		return
	var camera := get_viewport().get_camera_3d()
	var is_near := is_visible_in_tree() and camera != null and _near_camera(camera)
	for someone in people:
		var here := is_near and _is_present(someone)
		if someone.visible != here:
			if not here:
				someone.end_reply()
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

## Spontaneous waves respect probability and existing balloons. A direct question always gets a fresh reply.
func somebody_waves(someone: Spectator, asked := false) -> void:
	if not asked:
		if randf() >= (speech_chance_player if someone.greets else speech_chance_rocket):
			return
		if balloons.any(func(balloon: Dictionary) -> bool: return balloon["who"] == someone):
			return
	# Pick before replacing the balloon so its current line is avoided.
	var words := get_next_words(someone.who, _get_occasion(someone, asked))
	if asked:
		stop_speaking(someone)
	if words != "":
		balloons.append({"who": someone, "words": words, "age": 0.0, "left": balloon_seconds, "asked": asked})


func stop_speaking(someone: Spectator) -> void:
	balloons = balloons.filter(func(line: Dictionary) -> bool: return line["who"] != someone)


func _let_balloons_go(delta: float) -> void:
	for balloon in balloons:
		balloon["age"] += delta
		balloon["left"] -= delta
	balloons = balloons.filter(func(balloon: Dictionary) -> bool:
		return balloon["left"] > 0.0 and balloon["who"].visible and balloon["who"].tumble == null)


func _get_occasion(someone: Spectator, asked := false) -> StringName:
	if someone.greets or asked:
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
	var phrases := _get_phrases(who, occasion)
	if phrases == null:
		return ""
	var key := "%s %s %s" % [who, occasion, phrases.resource_path]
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


func _get_phrases(who: String, _occasion: StringName) -> Phrases:
	var phrases: Phrases = own_phrases.get(who)
	return shared_phrases if phrases == null or phrases.is_empty() else phrases


# --- What the people know about the place

func get_wind(place: Vector3) -> Vector3:
	var out := global_basis.inverse() * blast.wind_for_people(to_global(place)) * Tumble.COMIC
	out.y = 0.0
	return out


func get_ground(place: Vector3) -> float:
	return to_local(world.get_ground(to_global(place))).y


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
