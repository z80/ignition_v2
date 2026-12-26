class_name Agency
extends Node3D
## The people of the space agency: who is at home, who is on board, and who stands around somewhere.
##
## Whoever is on board is known by his vessel (Vessel.crew). Here are only those who were left behind
## on foot, far from home. Everybody else is at home.

const PEOPLE: Array[String] = ["Lin", "Ada", "Edwin", "Maya", "Ravi", "Otto"]

var world: IgnWorldView
var fleet: Fleet

## name: {"body", "latitude", "longitude", "heading"}
var _standing: Dictionary[String, Dictionary] = {}
var _figures: Dictionary[String, Placed] = {}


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
