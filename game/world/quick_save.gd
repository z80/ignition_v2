extends Node
## Saves and loads the place, the time, and everything that was moved on the planets.

const NAME := "planet_quick"

@export var world: IgnWorldView
@export var explorer: Camera3D
@export var walker: Walker
@export var message: Label


func _ready() -> void:
	Saves.register(&"place", 1, _write_place, _read_place)
	Saves.register(&"things", 1, world.get_changes, world.set_changes)


func _exit_tree() -> void:
	Saves.unregister(&"place")
	Saves.unregister(&"things")


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"quick_save"):
		var error := Saves.save(NAME)
		_say("Saved" if error == OK else "Could not be saved: " + error_string(error))
	elif event.is_action_pressed(&"quick_load"):
		var error := Saves.load_save(NAME)
		_say("Loaded" if error == OK else ("Nothing saved yet" if error == ERR_FILE_NOT_FOUND else "Could not be loaded: " + error_string(error)))


func _say(text: String) -> void:
	if message == null:
		return
	message.text = text
	message.modulate.a = 1.0
	var tween := create_tween()
	tween.tween_interval(1.0)
	tween.tween_property(message, "modulate:a", 0.0, 0.7)


func _write_place() -> Dictionary:
	var walks := walker.is_active()
	var at := walker.global_position if walks else Vector3.ZERO
	var place := world.get_place(at)
	return {
		"body": String(world.get_reference()),
		"latitude": place.x,
		"longitude": place.y,
		"height": (at - world.get_ground(at)).dot(world.get_vertical(at)),
		"time_days": world.time_days,
		"walks": walks,
		"heading": walker.get_heading() if walks else 0.0,
	}


func _read_place(data: Dictionary) -> void:
	if data.is_empty():
		return
	explorer.go_to({"name": "", "body": StringName(data["body"]), "latitude": data["latitude"], "longitude": data["longitude"],
		"height": maxf(data["height"], 1.7), "sun": 30.0, "morning": true, "look": "", "beside": 0.0, "pitch": -5.0})
	world.time_days = data["time_days"]
	if data["walks"]:
		walker.enter(Vector3.ZERO, Vector3.FORWARD)
		walker.set_heading(data["heading"])
