extends SceneTree
## Pictures of all faces for the panel of the crew. Needs a window, because something has to be drawn:
##
##     godot --path game --script ../tools/residents/make_faces.gd

const SIZE := 96
const FOLDER := "res://world/residents/faces/"

var _stage: SubViewport
var _names: Array[String] = []
var _figure: Node3D
var _wait := 0


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(FOLDER))
	_names.assign(["Lin", "Ada", "Edwin", "Maya", "Ravi", "Otto"] + Figure.CROWD.slice(0, Figure.VOLUNTEERS))
	_stage = SubViewport.new()
	_stage.size = Vector2i(SIZE * 4, SIZE * 4)
	_stage.own_world_3d = true
	_stage.transparent_bg = true
	_stage.msaa_3d = Viewport.MSAA_4X
	_stage.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_stage)
	var around := WorldEnvironment.new()
	around.environment = Environment.new()
	around.environment.background_mode = Environment.BG_COLOR
	around.environment.background_color = Color(0.0, 0.0, 0.0, 0.0)
	around.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	around.environment.ambient_light_color = Color(0.85, 0.9, 1.0)
	around.environment.ambient_light_energy = 0.6
	_stage.add_child(around)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-30.0, 25.0, 0.0)
	sun.light_energy = 0.9
	_stage.add_child(sun)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.56
	camera.position = Vector3(0.0, 1.235, 3.0)
	_stage.add_child(camera)


func _process(_delta: float) -> bool:
	if _wait > 0:
		_wait -= 1
		return false
	if _figure:
		var picture := _stage.get_texture().get_image()
		picture.resize(SIZE, SIZE, Image.INTERPOLATE_LANCZOS)
		picture.save_png(FOLDER + _names.pop_front().to_lower() + ".png")
		_figure.free()
		_figure = null
	if _names.is_empty():
		return true
	_figure = Figure.make(_names[0], false)
	_figure.find_child("Blink", true, false).process_mode = Node.PROCESS_MODE_DISABLED # Eyes open for portraits.
	_figure.rotation_degrees.y = 14.0
	_stage.add_child(_figure)
	Figure.get_player(_figure).play(&"idle")
	_wait = 12
	return false
