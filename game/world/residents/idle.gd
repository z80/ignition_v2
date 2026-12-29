extends Node3D
## Lets the residents below this node stand and breathe, until they get a life of their own.


func _ready() -> void:
	for resident in get_children():
		Figure.Blink.fit(resident.find_child("Skeleton3D"), resident.name)
		var player: AnimationPlayer = resident.find_child("AnimationPlayer")
		player.get_animation(&"idle").loop_mode = Animation.LOOP_LINEAR
		player.play(&"idle")
		player.seek(randf() * player.current_animation_length)
