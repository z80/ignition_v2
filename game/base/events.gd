extends Node
## Everything of importance that happens in the game. Autoload [code]Events[/code].
##
## Goals, technology, income, tutorial and achievements all listen here, so the parts of the game
## that report an event do not need to know them.

signal happened(event: StringName, details: Dictionary)

## Known events and the details that belong to them.
const LIST := {
	&"launched": ["vessel", "body"],
	&"reached_space": ["vessel", "body"],
	&"reached_orbit": ["vessel", "body"],
	&"landed": ["vessel", "body", "terrain"],
	&"docked": ["vessel", "other"],
	&"sample_taken": ["body", "terrain", "kind"],
	&"vessel_lost": ["vessel", "body"],
	&"vessel_recovered": ["vessel", "body"],
	&"walked_on": ["resident", "body"],
}


func report(event: StringName, details: Dictionary = {}) -> void:
	assert(LIST.has(event), "Unknown event '%s'." % event)
	for key: String in LIST[event]:
		assert(details.has(key), "Event '%s' needs '%s'." % [event, key])
	happened.emit(event, details)
