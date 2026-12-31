@tool
extends PartModule
## One actuator per segment. Send the geometry once; the flight core owns
## extension and evaluates local flow at the rotating panel centres.

@export var drag_coefficient := 1.2 ## Initial gameplay value, shared by all AB variants.

var _shown := -1.0


func describe(part: Dictionary, place: Transform3D) -> void:
	var segment := get_parent() as RocketPart
	var panels: Array[Dictionary] = []
	var hinge: Vector3 = segment.HINGE
	var arm: Vector3 = segment.panel_center() - hinge
	var lift := Vector3.LEFT.cross(arm)
	# Reflection acts on the already rotated offset, not a reflected hinge axis.
	var mirror := RocketPart.FLIP if segment.reflected else Basis.IDENTITY
	for bay: Node3D in segment.bays:
		var axes := place * bay.transform * Transform3D(mirror, Vector3.ZERO)
		panels.append({"hinge": axes * hinge, "arm": axes.basis * arm, "lift": axes.basis * lift})
	part["airbrake_panels"] = panels
	part["airbrake_area"] = segment.panel_area() * drag_coefficient
	part["airbrake_travel"] = segment.TRAVEL


## Use the measured position, not the command or a second animation clock.
## The next visible frame also catches up after a reload or a skipped update.
func show_state(state: Dictionary, _vessel: Vessel) -> void:
	var extension: float = state.get("airbrake_extension", 0.0)
	if extension != _shown:
		get_parent().pose_panels(extension)
		_shown = extension
