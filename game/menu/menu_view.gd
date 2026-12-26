class_name MenuView
extends Camera3D
## The view behind the main menu: the rocket on the pad, on the right side of the screen.

const SWING := 0.22 ## rad to both sides.
const PERIOD := 95.0 ## s

@export var distance := 25.0
@export var height := 2.2 ## Above the pad, m.
@export var direction := 0.93 ## Around the vertical, rad.

var site: Node3D ## The launch pad.
var tall := 14.0 ## Of the rocket, m.

var _time := 0.0


func _init() -> void:
	near = 0.1
	far = 100000.0
	fov = 50.0
	process_priority = 50


func start(new_site: Node3D, new_tall: float) -> void:
	site = new_site
	tall = new_tall
	_time = 0.0
	make_current()
	_process(0.0)


func _process(delta: float) -> void:
	if not current or site == null:
		return
	_time += delta
	var angle := direction + sin(_time * TAU / PERIOD) * SWING
	var far_away := distance * maxf(tall / 14.0, 0.8)
	var place := Vector3(sin(angle) * far_away, height, cos(angle) * far_away)
	var look := (Vector3(0.0, tall * 0.55, 0.0) - place).normalized()
	# The menu covers the left side.
	look = look.rotated(Vector3.UP, atan(0.42 * tan(deg_to_rad(fov * 0.5)) * 16.0 / 9.0))
	global_transform = site.global_transform * Transform3D(Basis.looking_at(look), place)
