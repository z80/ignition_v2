class_name Agency
extends Node3D
## The people of the space agency: who is at home, who is on board, and who stands around somewhere.
##
## Who sits in a capsule for ten days has had enough and only wants to go home, or into a bed. Nothing worse
## happens. Crew quarters have beds.
##
## Whoever is on board is known by his vessel (Vessel.crew). Here are only those who were left behind
## on foot, far from home. Everybody else is at home.

const PEOPLE: Array[String] = ["Lin", "Ada", "Edwin", "Maya", "Ravi", "Otto"]

const ENOUGH := 10.0 * 86400.0 ## s without a bed.
const RECOVERS := 4.0 ## Times as fast as he gets tired.

var world: IgnWorldView
var fleet: Fleet

## name: {"body", "latitude", "longitude", "heading"}
var _standing: Dictionary[String, Dictionary] = {}
var _figures: Dictionary[String, Placed] = {}
var _weary: Dictionary[String, float] = {} ## s without a bed, of everybody in space.
var _seen_at := NAN


func get_standing() -> Array[String]:
	return _standing.keys()


func get_place(who: String) -> Dictionary:
	return _standing.get(who, {})


func is_at_home(who: String) -> bool:
	return not _standing.has(who) and fleet.find_crew(who) == null


## Somebody who can start now. The agency never runs out of people.
func get_free(wish := "") -> String:
	if wish != "" and is_at_home(wish):
		return wish
	for who in PEOPLE:
		if is_at_home(who):
			return who
	var number := 1
	while not is_at_home("Recruit %d" % number):
		number += 1
	return "Recruit %d" % number


## Somebody else who is at home.
func get_free_besides(those: Array[String]) -> String:
	for who in PEOPLE:
		if is_at_home(who) and not who in those:
			return who
	var number := 1
	while not is_at_home("Recruit %d" % number) or "Recruit %d" % number in those:
		number += 1
	return "Recruit %d" % number


# --- Beds

func _process(_delta: float) -> void:
	var now := world.get_time_seconds()
	var step := now - _seen_at if is_finite(_seen_at) else 0.0
	_seen_at = now
	if step > 0.0:
		live(step)


## So much time passes for everybody.
func live(step: float) -> void:
	for who in _weary.keys():
		if is_at_home(who):
			_weary.erase(who)
	for vessel in fleet.get_ships():
		var is_down: bool = vessel.state != Vessel.State.FLYING and vessel.instruments.get("body", "home") == "home"
		# The most tired ones get the beds.
		var people := vessel.crew.duplicate()
		people.sort_custom(func(a: String, b: String) -> bool: return get_weariness(a) > get_weariness(b))
		for k in people.size():
			var who: String = people[k]
			var before := get_weariness(who)
			if is_down:
				_weary.erase(who)
			elif k < vessel.get_beds():
				_weary[who] = maxf(before - step * RECOVERS, 0.0)
			else:
				_weary[who] = before + step
				if before < ENOUGH and _weary[who] >= ENOUGH:
					fleet.news.emit("%s has been in %s for ten days without a bed, and wants to go home." % [who, vessel.vessel_name])


func get_weariness(who: String) -> float:
	return _weary.get(who, 0.0)


## Those on board who have had enough.
func get_tired(vessel: Vessel) -> Array[String]:
	return vessel.crew.filter(func(who: String) -> bool: return get_weariness(who) >= ENOUGH)


func describe_tired(vessel: Vessel) -> String:
	var tired := get_tired(vessel)
	return "%s %s to go home" % [" and ".join(tired), "want" if tired.size() > 1 else "wants"] if not tired.is_empty() else ""


## How long this crew agrees to stay in space, s. INF: there is a bed for everybody.
func get_patience(vessel: Vessel) -> float:
	if vessel.get_beds() >= vessel.crew.size():
		return INF
	var worst := 0.0
	for who in vessel.crew:
		worst = maxf(worst, get_weariness(who))
	return maxf(ENOUGH - worst, 0.0)


func write_weariness() -> Dictionary:
	return _weary.duplicate()


func read_weariness(data: Dictionary) -> void:
	_weary.clear()
	_seen_at = NAN
	for who: String in data:
		_weary[who] = data[who]


func leave_standing(who: String, place: Dictionary) -> void:
	_standing[who] = place
	_show(who)


func pick_up(who: String) -> void:
	_standing.erase(who)
	if _figures.has(who):
		_figures[who].queue_free()
		_figures.erase(who)


func clear() -> void:
	for who in get_standing():
		pick_up(who)


func _show(who: String) -> void:
	if _figures.has(who):
		_figures[who].queue_free()
	var place := _standing[who]
	var spot := Placed.new()
	spot.world = world
	spot.body = StringName(place["body"])
	spot.latitude = place["latitude"]
	spot.longitude = place["longitude"]
	spot.heading = place["heading"]
	spot.visible_to = 1500.0
	var needs_suit := true
	for def in world.system.bodies:
		if def.id == spot.body:
			needs_suit = Figure.needs_suit(def)
	var figure := Figure.make(who, needs_suit)
	figure.rotation.y = PI # The figures look along +Z.
	spot.add_child(figure)
	add_child(spot)
	Figure.get_player(figure).play(&"idle")
	_figures[who] = spot


func write() -> Dictionary:
	return _standing.duplicate(true)


func read(data: Dictionary) -> void:
	clear()
	for who: String in data:
		leave_standing(who, data[who])
