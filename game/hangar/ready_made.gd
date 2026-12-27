class_name ReadyMade
## Rockets that come with the game. They are scenes, so they can be looked at and changed in the editor.

const SCENES := {
	&"Sparrow": "res://vessels/sparrow.tscn",
	&"Heron": "res://vessels/heron.tscn",
	&"Swift": "res://vessels/swift.tscn",
	&"Albatross": "res://vessels/albatross.tscn",
	&"Wren": "res://vessels/wren.tscn",
	&"Stork": "res://vessels/stork.tscn",
	&"Robin": "res://vessels/robin.tscn",
}


static func get_titles() -> Array:
	return SCENES.keys()


static func get_design(title: StringName) -> VesselDesign:
	var vessel: Vessel = load(SCENES[title]).instantiate()
	var out := VesselDesign.from_vessel(vessel)
	vessel.free()
	return out
