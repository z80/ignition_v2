extends Camera3D
## Camera that circles around the focus of a space view. Drag with the right mouse button to turn,
## use the wheel to come closer, press Tab to go to the next body.

@export var view: IgnSpaceView
@export var distance: float = 7.5
@export var yaw_degrees: float = 0.0
@export var pitch_degrees: float = -40.0


func _ready() -> void:
	_place()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		yaw_degrees = wrapf(yaw_degrees - event.relative.x * 0.3, -180.0, 180.0)
		pitch_degrees = clampf(pitch_degrees - event.relative.y * 0.3, -89.0, 89.0)
	elif event.is_action_pressed(&"map_zoom_in"):
		distance = maxf(distance * 0.85, 0.02)
	elif event.is_action_pressed(&"map_zoom_out"):
		distance = minf(distance / 0.85, 1.0e7)
	elif event.is_action_pressed(&"map_focus_next") and view and view.get_star_system():
		var ids := view.get_star_system().get_body_ids()
		view.focus = ids[(ids.find(view.focus) + 1) % ids.size()]
	elif event.is_action_pressed(&"time_faster") and view:
		view.time_warp = maxf(view.time_warp, 1.0) * 10.0
	elif event.is_action_pressed(&"time_slower") and view:
		view.time_warp = 0.0 if view.time_warp <= 1.0 else view.time_warp / 10.0
	else:
		return
	_place()


func _place() -> void:
	basis = Basis.from_euler(Vector3(deg_to_rad(pitch_degrees), deg_to_rad(yaw_degrees), 0.0))
	position = basis.z * distance
	# Godot draws reliably while far / near stays below about four million. Bodies and orbits
	# have no far limit; this is for everything else.
	near = distance * 1.0e-3
	far = near * 1.0e6
