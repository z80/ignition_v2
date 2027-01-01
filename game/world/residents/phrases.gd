class_name Phrases
extends Resource
## What somebody says in a balloon when he waves. Lines are used in random order, and none comes back before all have
## been said. An empty list: the one for waving is used instead.
##
## One of these belongs to everybody, and each character can have his own, see the nodes LaunchSite/People and Villages/People.

@export var waving: Array[String] = [] ## At the player, or at a rocket that waits.
@export var launch: Array[String] = [] ## While a rocket flies.
@export var crash: Array[String] = [] ## In the minute after a crash, or to somebody with a crutch.
@export var glowing: Array[String] = [] ## To somebody who has had too much radiation.
@export var blown_away: Array[String] = [] ## With soot on the face.
@export var landed: Array[String] = [] ## Beside a ship that stands where none belongs, for example in a village.


## An override must match the occasion itself, before the waving fallback.
func has_lines_for(occasion: StringName) -> bool:
	var lines: Array[String] = get(occasion)
	return not lines.is_empty()


func get_lines(occasion: StringName) -> Array[String]:
	var out: Array[String] = get(occasion)
	return out if not out.is_empty() else waving


func is_empty() -> bool:
	return waving.is_empty() and launch.is_empty() and crash.is_empty() and glowing.is_empty() and blown_away.is_empty() and landed.is_empty()
