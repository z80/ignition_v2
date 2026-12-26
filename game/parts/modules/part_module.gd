@tool
class_name PartModule
extends Node3D
## An ability of a rocket part. New behaviour is a new module, not a new kind of part.


## Adds what the core needs to the description of the part. `place`: this node in the axes of the
## vessel.
func describe(_part: Dictionary, _place: Transform3D) -> void:
	pass


## Called for every picture while flying. `state`: see IgnVessel.get_part_state().
func show_state(_state: Dictionary, _vessel: Vessel) -> void:
	pass
