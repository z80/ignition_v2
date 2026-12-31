@tool
class_name BrakeChuteModule
extends PartModule
## Manually deployed, not a staged capsule recovery parachute.
## Matches ign::BrakeChute::State. Opening progress includes bag extraction;
## brake_chute_open is the radius fraction for the future canopy animation.
enum State { READY, OPENING, OPEN, SPENT, REPACKING }

@export var drag_area := 6.0 ## Effective area in m² when fully inflated.


func describe(part: Dictionary, place: Transform3D) -> void:
	part["brake_chute_area"] = drag_area
	part["brake_chute_at"] = place.origin
