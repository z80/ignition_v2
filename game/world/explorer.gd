extends Camera3D
## Free flight for looking around: from standing on the ground to the edge of the system.
##
## The camera stays at the origin of the world, and the world moves around it. The speed follows
## the height, so the same keys work at every scale.

@export var world: IgnWorldView
@export var eye_height: float = 1.7
@export var info: Label
## Things that stand on the ground at the first place.
@export var on_the_ground: Node3D
## Walks when Enter is pressed.
@export var walker: Walker

## `sun`: wanted height of the sun in degrees, `morning` or evening. `look`: a body, or empty for
## a direction relative to the sun, `beside` degrees to the left.
const PLACES: Array[Dictionary] = [
	{"name": "Beach", "body": "home", "latitude": 7.2145, "longitude": -177.5122, "height": 1.7,
		"sun": 40.0, "morning": true, "look": "", "beside": 140.0, "pitch": 2.0},
	{"name": "Sunset", "body": "home", "latitude": 7.2145, "longitude": -177.5122, "height": 1.7,
		"sun": 3.0, "morning": false, "look": "", "beside": -12.0, "pitch": 5.0},
	{"name": "Above the coast", "body": "home", "latitude": 6.4, "longitude": -178.4, "height": 2500.0,
		"sun": 30.0, "morning": true, "look": "", "beside": 80.0, "pitch": -10.0},
	{"name": "Mountains", "body": "home", "latitude": 9.4, "longitude": -178.1, "height": 150.0,
		"sun": 25.0, "morning": false, "look": "", "beside": 80.0, "pitch": -6.0},
	{"name": "Orbit", "body": "home", "latitude": 0.0, "longitude": 178.0, "height": 6.0e4,
		"sun": 45.0, "morning": true, "look": "", "beside": 70.0, "pitch": -36.0},
	{"name": "Far away", "body": "home", "latitude": 12.0, "longitude": -170.0, "height": 8.0e5,
		"sun": 40.0, "morning": true, "look": "home", "beside": 0.0, "pitch": 0.0},
	{"name": "Above the Moon", "body": "moon", "latitude": 8.0, "longitude": 107.0, "height": 250.0,
		"sun": 25.0, "morning": true, "look": "home", "beside": 0.0, "pitch": 0.0},
	{"name": "Canyon on Mars", "body": "rust", "latitude": 10.0, "longitude": 20.0, "height": 30.0,
		"sun": 20.0, "morning": true, "look": "", "beside": 70.0, "pitch": -2.0},
	{"name": "Forest", "body": "home", "latitude": 8.0, "longitude": -177.0, "height": 1.7,
		"sun": 35.0, "morning": true, "look": "", "beside": 70.0, "pitch": -2.0},
	{"name": "Hillside cave", "body": "home", "latitude": 7.4083552, "longitude": -177.2925388, "height": 1.7,
		"sun": 35.0, "morning": false, "heading": 11.285, "look": "", "pitch": -8.0},
]

## Shift + 1–9. Seconds from the epoch, not local sunrise: preserve the alignment of all three bodies.
const MARS_VIEWS: Array[Dictionary] = [
	{"name": "Both moons at dusk", "body": "rust", "latitude": 10.0, "longitude": 140.0,
		"height": 18.0, "seconds": 178680.0, "look": "phobos", "fov": 40.0},
	{"name": "Approaching Phobos", "body": "phobos", "latitude": -6.0, "longitude": -24.0,
		"height": 6800.0, "seconds": 18280.0, "look": "phobos"},
	{"name": "Mars from Phobos", "body": "phobos", "latitude": -8.0, "longitude": 70.0,
		"height": 8.0, "seconds": 15376.0, "look": "rust"},
	{"name": "Approaching Deimos", "body": "deimos", "latitude": 7.0, "longitude": 92.0,
		"height": 3800.0, "seconds": 1328.0, "look": "deimos"},
	{"name": "Mars from Deimos", "body": "deimos", "latitude": -5.0, "longitude": -17.0,
		"height": 8.0, "seconds": 13576.0, "look": "rust"},
	{"name": "Stickney and the Claw Marks", "body": "phobos", "latitude": -8.0, "longitude": -26.0,
		"height": 4650.0, "seconds": 2180.0, "look": "phobos"},
	{"name": "Down the middle trench", "body": "phobos", "latitude": -9.0, "longitude": 18.0,
		"height": 98.0, "seconds": 2500.0, "look": "", "heading": 161.0, "pitch": -12.0},
	{"name": "Rubble Sea approach", "body": "phobos", "latitude": 25.0, "longitude": -52.0,
		"height": 420.0, "seconds": 3300.0, "look": "", "heading": -90.0, "pitch": -38.0},
	{"name": "Mars over Stickney", "body": "phobos", "latitude": -6.0, "longitude": -52.0,
		"height": 1.7, "seconds": 4030.0, "look": "rust", "fov": 72.0},
]

## Ctrl + 1–6. Keep Shift + 1–9 and the original unmodified keys intact.
const DEIMOS_VIEWS: Array[Dictionary] = [
	{"name": "The dust moon", "body": "deimos", "latitude": -8.0, "longitude": 100.0,
		"height": 2890.0, "seconds": 1820.5, "look": "deimos"},
	{"name": "Ivory Plains", "body": "deimos", "latitude": 30.0, "longitude": 106.0,
		"height": 1.7, "seconds": 3200.0, "look": "", "heading": -5.0, "pitch": 4.0},
	{"name": "Swift", "body": "deimos", "latitude": 16.0, "longitude": 126.0,
		"height": 700.0, "seconds": 3600.0, "look": "", "heading": 210.0, "pitch": -55.0},
	{"name": "Voltaire", "body": "deimos", "latitude": -13.0, "longitude": 98.0,
		"height": 965.0, "seconds": 1150.0, "look": "", "heading": 218.0, "pitch": -51.0},
	{"name": "Ivory Overlook", "body": "deimos", "latitude": 27.0, "longitude": 137.0,
		"height": 1.7, "seconds": 800.0, "look": "", "heading": 192.0, "pitch": -11.0, "fov": 80.0},
	{"name": "Above the overlook", "body": "deimos", "latitude": 27.0, "longitude": 137.0,
		"height": 180.0, "seconds": 800.0, "look": "", "heading": 190.0, "pitch": -12.0, "fov": 86.0},
]

## Ctrl + Shift + 1–7. The last view starts outside the lip so Enter lands on the slope.
const PHOBOS_SITES: Array[Dictionary] = [
	{"name": "The Monolith", "body": "phobos", "latitude": 28.903316, "longitude": -70.470688,
		"height": 1.7, "seconds": 3990.0, "look": "", "heading": 10.74, "pitch": 11.16, "fov": 58.0},
	{"name": "West rockfall", "body": "phobos", "latitude": -0.817082, "longitude": -60.337296,
		"height": 65.0, "seconds": 2800.0, "look": "", "heading": -134.98, "pitch": -21.98, "fov": 58.0},
	{"name": "South rockfall", "body": "phobos", "latitude": -10.12791, "longitude": -47.176132,
		"height": 35.0, "seconds": 3700.0, "look": "", "heading": -52.92, "pitch": -8.18, "fov": 58.0},
	{"name": "The Chasm", "body": "phobos", "latitude": -11.6335, "longitude": 25.988611,
		"height": 245.0, "seconds": 1250.0, "look": "", "heading": -21.2, "pitch": -48.39, "fov": 58.0},
	{"name": "Below the collapse", "body": "phobos", "latitude": -13.642942, "longitude": 33.502724,
		"height": 54.0, "seconds": 1580.0, "look": "", "heading": 148.92, "pitch": 13.71, "fov": 58.0},
	{"name": "The Broken Shelf", "body": "phobos", "latitude": -1.255411, "longitude": -44.873405,
		"height": 1.7, "seconds": 4030.0, "look": "", "heading": -40.47, "pitch": 8.85, "fov": 58.0},
	{"name": "Shelf approach", "body": "phobos", "latitude": -2.0, "longitude": -44.749,
		"height": 1.7, "seconds": 4180.0, "look": "", "heading": 0.0, "pitch": 30.0, "fov": 74.0},
]

## Alt + 1–8. A wider view and a closer look at each site on Deimos.
const DEIMOS_SITES: Array[Dictionary] = [
	{"name": "The Sleeping Giant", "body": "deimos", "latitude": 28.727402, "longitude": 85.68837,
		"height": 143.0, "seconds": 5260.0, "look": "", "heading": 14.37, "pitch": -54.87, "fov": 42.0},
	{"name": "Below the Giant", "body": "deimos", "latitude": 30.401518, "longitude": 95.264122,
		"height": 1.7, "seconds": 1610.0, "look": "", "heading": -163.0, "pitch": 23.0, "fov": 68.0},
	{"name": "The Dark Islands", "body": "deimos", "latitude": 25.381735, "longitude": 110.249474,
		"height": 153.0, "seconds": 5880.0, "look": "", "heading": -10.67, "pitch": -30.64, "fov": 58.0},
	{"name": "Dust line", "body": "deimos", "latitude": 23.00174, "longitude": 114.837318,
		"height": 1.7, "seconds": 4880.0, "look": "", "heading": 31.16, "pitch": 8.76, "fov": 58.0},
	{"name": "Voltaire Falls", "body": "deimos", "latitude": -22.765879, "longitude": 82.234261,
		"height": 233.0, "seconds": 2400.0, "look": "", "heading": 136.94, "pitch": -14.43, "fov": 58.0},
	{"name": "Along the slide", "body": "deimos", "latitude": -18.518404, "longitude": 78.717918,
		"height": 42.0, "seconds": 3200.0, "look": "", "heading": 122.56, "pitch": -0.82, "fov": 58.0},
	{"name": "The Buried Crater", "body": "deimos", "latitude": -13.177669, "longitude": 7.30712,
		"height": 288.0, "seconds": 4690.0, "look": "", "heading": -107.64, "pitch": -50.58, "fov": 58.0},
	{"name": "Mars over the broken lip", "body": "deimos", "latitude": -18.371429, "longitude": 7.410517,
		"height": 1.7, "seconds": 12940.0, "look": "", "heading": 19.88, "pitch": 22.44, "fov": 58.0},
]

## The same seed at eye height. Shift + 0 for Phobos, Ctrl + 0 for Deimos.
const OUTCROP_VIEWS: Array[Dictionary] = [
	{"name": "Exposed block", "body": "phobos", "latitude": 8.28491, "longitude": 72.504395,
		"height": 1.7, "seconds": 730.0, "look": "", "heading": -150.33, "pitch": 16.0, "fov": 64.0},
	{"name": "Buried block", "body": "deimos", "latitude": 5.578506, "longitude": 131.018616,
		"height": 1.7, "seconds": 220.0, "look": "", "heading": -150.35, "pitch": 5.5, "fov": 64.0},
]

var _last_up := Vector3.UP
var _has_mars_views := false
var _normal_fov: float


func _ready() -> void:
	_normal_fov = fov
	var ids := world.system.bodies.map(func(body: IgnBodyDef) -> String: return String(body.id))
	_has_mars_views = "rust" in ids and "phobos" in ids and "deimos" in ids
	Actions.activate(Actions.Set.SPACE_WALK)
	Graphics.apply_to_world(world, "clouds")
	world.origin_moved.connect(_on_origin_moved)
	go_to(PLACES[0])


func _process(delta: float) -> void:
	if info:
		info.text = _describe()
	if walker and walker.is_active():
		return
	var direction := Vector3(
		Input.get_axis(&"move_left", &"move_right"),
		Input.get_axis(&"move_down", &"move_up"),
		Input.get_axis(&"move_forward", &"move_back"))
	if direction != Vector3.ZERO:
		var speed := clampf(world.get_height_above_ground(), 3.0, 2.0e10) * (5.0 if Input.is_key_pressed(KEY_ALT) else 1.0)
		travel((basis * Vector3(direction.x, 0.0, direction.z) + world.get_up() * direction.y) * speed * delta)
	_keep_level()


func _on_origin_moved(offset: Vector3) -> void:
	if on_the_ground:
		on_the_ground.position -= offset


## Changes between flying and walking.
func _change_mode() -> void:
	if walker == null:
		return
	if walker.is_active():
		var view := walker.camera.global_transform
		walker.leave()
		world.move_origin(view.origin)
		_last_up = world.get_up()
		basis = view.basis.orthonormalized()
		make_current()
		Actions.activate(Actions.Set.SPACE_WALK)
	elif world.get_height_above_ground() < 3000.0:
		var up := world.get_up()
		var ahead := -basis.z - up * -basis.z.dot(up)
		if ahead.length() < 0.01:
			ahead = basis.y
		walker.enter(ahead.normalized() * minf(4.0, world.get_height_above_ground() * 2.0), ahead.normalized())


func travel(offset: Vector3) -> void:
	var height := world.get_height()
	world.move(offset, eye_height)
	if on_the_ground and on_the_ground.visible:
		var up := world.get_up()
		var along := offset - up * offset.dot(up)
		on_the_ground.position -= along + up * (world.get_height() - height)
		on_the_ground.visible = on_the_ground.position.length() < 3000.0


## The horizon stays level while the vertical turns below us.
func _keep_level() -> void:
	var up := world.get_up()
	if not up.is_equal_approx(_last_up):
		var axis := _last_up.cross(up)
		if axis.length() > 1.0e-9:
			basis = (Basis(axis.normalized(), _last_up.angle_to(up)) * basis).orthonormalized()
		_last_up = up


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var number: int = 9 if event.physical_keycode == KEY_0 else event.physical_keycode - KEY_1
		if event.physical_keycode == KEY_0 and _has_mars_views and (event.shift_pressed or event.ctrl_pressed):
			go_to(OUTCROP_VIEWS[0 if event.shift_pressed else 1])
			return
		if event.ctrl_pressed and event.shift_pressed and _has_mars_views and number >= 0 and number < PHOBOS_SITES.size():
			go_to(PHOBOS_SITES[number])
			return
		if event.shift_pressed and _has_mars_views and number >= 0 and number < MARS_VIEWS.size():
			go_to(MARS_VIEWS[number])
			return
		if event.ctrl_pressed and _has_mars_views and number >= 0 and number < DEIMOS_VIEWS.size():
			go_to(DEIMOS_VIEWS[number])
			return
		if event.alt_pressed and _has_mars_views and number >= 0 and number < DEIMOS_SITES.size():
			go_to(DEIMOS_SITES[number])
			return
		if number >= 0 and number < PLACES.size() and event.physical_keycode <= KEY_9:
			go_to(PLACES[number])
			return
		if event.physical_keycode == KEY_ENTER:
			_change_mode()
			return
	if event.is_action_pressed(&"time_faster"):
		world.time_warp = maxf(world.time_warp, 1.0) * 10.0
	elif event.is_action_pressed(&"time_slower"):
		world.time_warp = 0.0 if world.time_warp <= 1.0 else world.time_warp / 10.0
	elif walker and walker.is_active():
		return
	elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		var up := world.get_up()
		basis = Basis(up, -event.relative.x * 0.003) * basis
		var pitch := asin(clampf(-basis.z.dot(up), -1.0, 1.0))
		var change := clampf(pitch - event.relative.y * 0.003, -1.55, 1.55) - pitch
		basis = (Basis(basis.x, change) * basis).orthonormalized()


func go_to(place: Dictionary) -> void:
	if walker and walker.is_active():
		walker.leave()
		make_current()
		Actions.activate(Actions.Set.SPACE_WALK)
	var body: StringName = place["body"]
	var def: IgnBodyDef = null
	for candidate: IgnBodyDef in world.system.bodies:
		if candidate.id == body:
			def = candidate
	if def == null: # Another system: the same place on its own planet.
		body = world.body
		for candidate: IgnBodyDef in world.system.bodies:
			if candidate.id == body:
				def = candidate
	fov = place.get("fov", _normal_fov)
	world.time_warp = 0.0
	world.place(body, place["latitude"], place["longitude"], place["height"])
	if place.has("seconds"):
		world.time_days = place["seconds"] / 86400.0
	else:
		_wait_for_sun(place["sun"], place["morning"], def.rotation_period_hours / 24.0)
	_last_up = world.get_up()
	var ahead := -basis.z
	if place["look"] != "":
		ahead = world.get_direction(place["look"] if body == place["body"] else String(body))
	else:
		var sun := world.get_direction(world.system.bodies[0].id)
		var level := Vector3(sun.x, 0.0, sun.z).normalized()
		if place.has("heading"):
			level = Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(place["heading"]))
		else:
			level = level.rotated(Vector3.UP, deg_to_rad(place["beside"]))
		ahead = level.rotated(level.cross(Vector3.UP), deg_to_rad(place["pitch"]))
	basis = Basis.looking_at(ahead, Vector3.FORWARD if absf(ahead.y) > 0.999 else Vector3.UP)
	if on_the_ground:
		on_the_ground.visible = place == PLACES[0] or place == PLACES[1]
		on_the_ground.position = Vector3.ZERO
		if on_the_ground.visible:
			for thing: Node3D in on_the_ground.get_children():
				thing.position = world.get_ground(thing.position)


## Goes to the time of this day when the sun has the wanted height.
func _wait_for_sun(elevation: float, morning: bool, day: float) -> void:
	var start := floorf(world.time_days / day) * day
	var best := start
	var smallest := INF
	for step in 720:
		world.time_days = start + day * step / 720.0
		# The sun rises in the east, which is +X here.
		var in_the_east := world.get_direction(world.system.bodies[0].id).x > 0.0
		var off := absf(world.get_sun_elevation() - elevation) + (0.0 if in_the_east == morning else 90.0)
		if off < smallest:
			smallest = off
			best = world.time_days
	world.time_days = best


func _describe() -> String:
	var walks := walker and walker.is_active()
	var height := world.get_height_above_ground()
	if walks:
		var at := walker.global_position
		height = (at - world.get_ground(at)).dot(world.get_vertical(at))
	var keys := "Enter fly   WASD walk   Shift run   Space jump%s   V view   mouse look" % (", hold for the jetpack" if walker.has_jetpack else "") if walks \
		else "Enter walk   1-9 places   0 cave   WASD, Shift, Ctrl move   Alt faster   right mouse button look"
	if walks and world.get_reference() in [&"phobos", &"deimos"]:
		keys += "\nSpace hop   Run + Space long leap"
	if not walks and _has_mars_views:
		keys += "\nShift + 1 Mars sky   2–3 Phobos   4–5 Deimos   6–9 Stickney & Claw Marks"
		keys += "\nCtrl + 1 Deimos   2 Ivory Plains   3 Swift   4 Voltaire   5–6 Overlook"
		keys += "\nShift + 0 exposed rock   Ctrl + 0 buried rock"
		keys += "\nCtrl + Shift + 1 Monolith   2–3 rockfalls   4–5 Chasm   6–7 Broken Shelf"
		keys += "\nAlt + 1–2 Giant   3–4 Dark Islands   5–6 Voltaire Falls   7–8 Buried Crater"
	return "%s   height %s   sun %.1f°   time x%s\n%s   , . time" % [
		String(world.get_reference()).capitalize(), _length(height), world.get_sun_elevation(), String.num(world.time_warp, 0), keys]


func _length(metres: float) -> String:
	if metres < 2000.0:
		return "%.1f m" % metres
	if metres < 1.0e7:
		return "%.1f km" % (metres / 1000.0)
	return "%.2f million km" % (metres / 1.0e9)
