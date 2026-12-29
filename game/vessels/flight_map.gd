class_name FlightMap
extends SubViewportContainer
## The map over the whole screen: the bodies, the path of the vessel, its highest and lowest point.
##
## In the middle is a body, or a ship. Around a ship, up is away from the ground, and one looks at its path from the
## side. A click chooses something, a double click brings it to the middle.

const MapChoice := preload("res://vessels/map_choice.gd")

var fleet: Fleet
var vessel: Vessel
var world: IgnWorldView
var pilot: Pilot
var navigation: SurfaceNavigation
var active_destination: SurfaceNavigation.Destination
var can_navigate := false
var _tracked: SurfaceNavigation.Destination
var _pins: Dictionary[SurfaceNavigation.Destination, Vector2] = {}

var _view: IgnSpaceView
var _camera: Camera3D
var _marks: Control
var _distance := 1.2
var _yaw := 0.6
var _pitch := -0.7
var _landing := {} ## See IgnVessel.get_landing().
var _landing_age := 0.0
var _focus := &"" ## The body from which everything is measured; empty: the one around which the vessel flies.
var _ship: Vessel ## The ship in the middle. Null: the body.
var _ship_yaw := 0.0
var _ship_pitch := -0.2
var _chosen := {} ## What was clicked: "body", "ship" or "place".
var _choice := MapChoice.new()
var _glide := 0.0 ## From 1 to 0 while the camera moves to a new middle.
var _glide_from := Vector3.ZERO ## Seen from the new middle.
var _glide_turn := Quaternion.IDENTITY
var _glide_distance := 1.0
var _was := {} ## Where the camera was, before something else came to the middle.
var _panel := BurnPanel.new()
var _transfer := TransferPanel.new()
var _handles := [] ## Of the chosen burn: [place on the screen, which number, sign, direction on the screen].
var _held := -1 ## Handle under the mouse button, or MOVES.
var _pull := Vector2.ZERO
var _moved := 0.0
var _bodies_before := 1
var _used: Array[Rect2] = [] ## Places that already have words.

const MOVES := 100 ## The burn itself is held: it moves along the path.
const REACH := 46.0 ## Distance of the handles from the burn, pixels.
const HANDLE_COLORS := [Color(0.55, 1.0, 0.4), Color(0.8, 0.5, 1.0), Color(0.4, 0.8, 1.0)]


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	stretch = true
	hide()


func _ready() -> void:
	var port := SubViewport.new()
	port.own_world_3d = true
	port.msaa_3d = Viewport.MSAA_4X
	port.handle_input_locally = false
	add_child(port)
	var sky := WorldEnvironment.new()
	sky.environment = Environment.new()
	sky.environment.background_mode = Environment.BG_COLOR
	sky.environment.background_color = Color(0.012, 0.016, 0.028)
	port.add_child(sky)
	_view = IgnSpaceView.new()
	_view.system = world.system
	_view.km_per_unit = 1000.0
	_view.orbit_width = 2.2
	port.add_child(_view)
	_camera = Camera3D.new()
	# The camera and markers are updated together in _process at the map's time.
	# Physics interpolation would project this frame's landmarks through an old pose.
	_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_camera.fov = 50.0
	port.add_child(_camera)
	_marks = Control.new()
	_marks.set_anchors_preset(Control.PRESET_FULL_RECT)
	_marks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_marks.draw.connect(_draw_marks)
	add_child(_marks)
	process_priority = 65
	_panel.pilot = pilot
	add_child(_panel)
	_transfer.pilot = pilot
	add_child(_transfer)
	add_child(_choice)
	_choice.centre_wanted.connect(func() -> void: center_on(_chosen))
	_choice.closed.connect(func() -> void: _chosen = {})
	_panel.wants_planet.connect(func(id: StringName) -> void:
		if not _transfer.open(id):
			pilot.message = "No way found from here."
			pilot._message_left = 4.0)


func toggle() -> void:
	visible = not visible
	_held = -1
	_transfer.hide()
	_chosen = {}
	_ship = null
	_tracked = null
	_pins.clear()
	_was.clear()
	_glide = 0.0
	if visible and not _has_vessel():
		_focus = &""
		_distance = world.get_body_def().radius_km / 1000.0 * 5.0
	elif visible and not vessel.instruments.is_empty():
		_focus = &""
		var far: float = vessel.instruments["apoapsis"]
		var radius := world.get_body_def().radius_km / 1000.0
		_distance = clampf((far if is_finite(far) else float(vessel.instruments["height"])) / 1.0e6 * 3.0 + radius * 2.8, radius * 3.0, 60.0)
		_show_whole_path()
		if _is_small_path():
			# At the launch the whole flight is only a scratch on the planet.
			_ship = vessel
			_ship_yaw = 0.0
			_ship_pitch = -0.2
			_distance = clampf(maxf(far, 8000.0) / 1.0e6 * 2.6, 0.02, 3.0)


## Neither in an orbit yet, nor from far away: launch, landing, or on the ground.
func _is_small_path() -> bool:
	var i := vessel.instruments
	return is_finite(i["apoapsis"]) and i["periapsis"] < vessel._top_of_air() and i["apoapsis"] < world.get_body_def().radius_km * 1500.0


## The window with the dates is open.
func is_planning() -> bool:
	return visible and _transfer.visible


## So far away that the path to the next body is visible.
func _show_whole_path() -> void:
	if _has_vessel() and vessel.path.size() > 2 and vessel.path[1]["body"] == "sun":
		_focus = &"sun"
		_distance = 0.0
		for def in world.system.bodies:
			if String(def.id) in [vessel.path[0]["body"], vessel.path[2]["body"]]:
				_distance = maxf(_distance, def.semi_major_axis_km / 1000.0 * 2.7)
		return
	if not _has_vessel() or vessel.path.size() < 2 or vessel.path[0]["body"] != String(_get_focus()):
		return
	for def in world.system.bodies:
		if String(def.id) == vessel.path[1]["body"] and def.parent_id == _get_focus():
			_distance = def.semi_major_axis_km / 1000.0 * 2.1


func _process(delta: float) -> void:
	if not visible:
		return
	var has := _has_vessel()
	_panel.visible = has and not _transfer.visible
	_view.set_others(_get_others().filter(func(other: Vessel) -> bool: return other.is_ship() and other.state == Vessel.State.FLYING).map(func(other: Vessel) -> IgnVessel: return other.core))
	var time := vessel.core.get_time() / 86400.0 if has and vessel.state == Vessel.State.FLYING else world.time_days
	if _ship and (not is_instance_valid(_ship) or _ship.state == Vessel.State.DESTROYED):
		_ship = null
		_distance = maxf(_distance, _get_radius() * 3.0)
	_view.show_moment(_get_focus(), time, vessel.core if has else null)
	if _tracked:
		# Surface points rotate with their body. Use the map's time, not the flight camera.
		var radial := _place_position(_tracked).normalized()
		_yaw = atan2(radial.x, radial.z)
		_pitch = -asin(clampf(radial.y, -1.0, 1.0))
	_place_camera(delta)
	_project_places()
	_show_choice()
	_marks.queue_redraw()
	if not has:
		return
	_landing_age -= delta
	if _landing_age < 0.0:
		_landing_age = 1.0
		_landing = vessel.core.get_landing(world) if vessel.state == Vessel.State.FLYING and vessel.get_burn_count() == 0 else {}
	# A new plan reaches farther: show it.
	if not _tracked and vessel.path.size() > 1 and _bodies_before < 2 and _held < 0:
		_show_whole_path()
	_bodies_before = vessel.path.size()
	if _held >= 0 and _held < MOVES:
		_pull_handle(delta)


## The player may look at the map from the ground or from the hangar too.
func _has_vessel() -> bool:
	return pilot.active and vessel != null and is_instance_valid(vessel) and vessel.state != Vessel.State.DESTROYED


func _get_others() -> Array[Vessel]:
	var none: Array[Vessel] = []
	if fleet == null:
		return none
	return fleet.vessels.filter(func(other: Vessel) -> bool: return other.state != Vessel.State.DESTROYED and not (_has_vessel() and other == vessel))


func _get_focus() -> StringName:
	if _ship:
		return world.get_reference() if _ship == vessel and _has_vessel() else StringName(_ship.instruments.get("body", "home"))
	return _focus if _focus != &"" else world.get_reference()


## Of the body from which everything is measured, in units of the map.
func _get_radius() -> float:
	for def in world.system.bodies:
		if def.id == _get_focus():
			return def.radius_km / _view.km_per_unit
	return 0.0


# --- What is in the middle

func _get_middle() -> Vector3:
	return _view.get_place_of(_ship.core) if _ship else Vector3.ZERO


## Which way the camera looks. Around a ship: from the side of its path, with the ground below.
func _get_turn() -> Quaternion:
	if _ship == null:
		return Quaternion.from_euler(Vector3(_pitch, _yaw, 0.0))
	var up := _get_middle().normalized()
	var ahead := Vector3.UP.cross(up) # East.
	if _ship == vessel and _has_vessel() and vessel.state == Vessel.State.FLYING:
		var places := _view.get_path_places()
		for k in range(1, mini(places.size(), 40)):
			var way := places[k] - places[0]
			way -= up * way.dot(up)
			if way.length() > 1.0e-4:
				ahead = way
				break
	if ahead.length() < 1.0e-6:
		ahead = up.cross(Vector3.RIGHT)
	ahead = ahead.normalized()
	var side := Basis(ahead, up, ahead.cross(up))
	return Quaternion(side * Basis.from_euler(Vector3(_ship_pitch, _ship_yaw, 0.0)))


## Of a body only the height above its ground counts: that is what one sees change.
func _get_height() -> float:
	return _distance if _ship else maxf(_distance - _get_radius(), 0.002)


func _place_camera(delta: float) -> void:
	var middle := _get_middle()
	var turn := _get_turn()
	if not _was.is_empty():
		_glide = 1.0
		_glide_from = _view.get_body_position(_was["focus"]) + _was["middle"] - middle
		_glide_turn = _was["turn"]
		_glide_distance = _was["distance"]
		_was = {}
	_glide = maxf(_glide - delta * 2.2, 0.0)
	var part := smoothstep(0.0, 1.0, _glide)
	var distance := exp(lerpf(log(_distance), log(_glide_distance), part))
	turn = turn.slerp(_glide_turn, part) if part > 0.0 else turn
	_camera.basis = Basis(turn)
	_camera.position = middle + _glide_from * part + _camera.basis.z * distance
	var close := distance if _ship or part > 0.0 else minf(distance, _get_height() * 2.0)
	_camera.v_offset = 0.0 if _tracked else -close * 0.09 # Above the attitude ball.
	_camera.near = close * 0.002
	_camera.far = distance * 4000.0


func _place_position(item: SurfaceNavigation.Destination) -> Vector3:
	return _view.get_place_position(item.body, item.place.x, item.place.y)


## Inspecting a place is not a command to steer or to change destinations.
func show_place(item: SurfaceNavigation.Destination) -> void:
	_ship = null
	_focus = item.body
	_tracked = item
	_chosen = {"place": item}
	_held = -1
	_was.clear()
	_glide = 0.0
	_distance = _get_radius() * 2.9 # Frame the whole globe, even for a location on its night side.


func forget_place(item: SurfaceNavigation.Destination) -> void:
	_pins.erase(item)
	if _chosen.get("place") == item:
		_chosen = {}
	if _tracked == item:
		_tracked = null


## `what`: "body", "ship" or "place", as in _chosen.
func center_on(what: Dictionary) -> void:
	if what.has("place"):
		show_place(what.place)
		return
	if what.is_empty() or _is_middle(what):
		return
	_tracked = null
	_was = {"focus": _get_focus(), "middle": _get_middle(), "turn": _get_turn(), "distance": _distance}
	if what.has("ship"):
		_ship = what["ship"]
		_ship_yaw = 0.0
		_ship_pitch = -0.2
		var high: float = _ship.instruments.get("height", 0.0)
		_distance = clampf(high / 1.0e6 * 2.6, 0.02, 3.0)
		return
	_ship = null
	_focus = what["body"] if what["body"] != world.get_reference() else &""
	_distance = maxf(_get_radius() * 6.0, 0.2)


func _is_middle(what: Dictionary) -> bool:
	if what.has("place"):
		return _tracked == what.place
	if _tracked:
		return false
	return what["ship"] == _ship if what.has("ship") else _ship == null and what.get("body", &"") == _get_focus()


## The own ship, or the body around which it flies: however many others there are.
func _change_focus() -> void:
	if _has_vessel() and _ship != vessel:
		center_on({"ship": vessel})
	else:
		center_on({"body": world.get_reference()})


func _show_choice() -> void:
	var ship: Variant = _chosen.get("ship")
	if _chosen.is_empty() or _transfer.visible or _chosen.has("ship") and (not is_instance_valid(ship) or (ship as Vessel).state == Vessel.State.DESTROYED):
		_chosen = {}
		_choice.hide()
		return
	var title := ""
	var landmark: SurfaceNavigation.Destination = _chosen.get("place")
	if ship:
		title = (ship as Vessel).vessel_name
	elif landmark:
		title = landmark.title
		for def in world.system.bodies:
			if def.id == landmark.body:
				title += "  ·  " + def.display_name
				break
	else:
		for def in world.system.bodies:
			if def.id == _chosen["body"]:
				title = def.display_name
	_choice.show_choice(title, ship, _has_vessel() and ship == vessel, _is_middle(_chosen),
		landmark if can_navigate else null, landmark == active_destination)
	var s := MenuLook.get_scale(get_viewport())
	_choice.scale = Vector2.ONE * s
	_choice.position = Vector2((size.x - _choice.size.x * s) * 0.5, 128.0 * s)


# --- Mouse

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask != 0:
		_moved += event.relative.length()
		if _held == MOVES:
			_move_burn(event.position)
		elif _held >= 0:
			_pull = event.position
		else:
			var way := Actions.get_view_change(event) * 0.006
			if _ship:
				_ship_yaw -= way.x
				_ship_pitch = clampf(_ship_pitch - way.y, -1.55, 1.55)
			else:
				# Close to the ground the same turn is a much longer way.
				_tracked = null
				way *= clampf(_get_height() / maxf(_get_radius(), 0.001), 0.02, 1.0)
				_yaw -= way.x
				_pitch = clampf(_pitch - way.y, -1.55, 1.55)
		accept_event()
	elif event is InputEventMouseButton:
		if event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom(0.86)
			accept_event()
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom(1.0 / 0.86)
			accept_event()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed and event.double_click and _find_thing(event.position) != {}:
				center_on(_find_thing(event.position))
				_moved = 100.0 # Nothing else happens when the button goes up.
			elif event.pressed:
				_moved = 0.0
				_held = _find_handle(event.position) if _has_vessel() else -1
				_pull = event.position
			else:
				if _held < 0 and _moved < 5.0:
					_click(event.position)
				_held = -1
			accept_event()


func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed(&"map_focus_next"):
		_change_focus()
		get_viewport().set_input_as_handled()


func _find_handle(at: Vector2) -> int:
	for k in _handles.size():
		if at.distance_to(_handles[k][0]) < 13.0:
			return k
	if _panel.index >= 0:
		for mark: Dictionary in _view.get_path_marks():
			if mark["kind"] == "burn" and mark["index"] == _panel.index and at.distance_to(_on_screen(mark["place"])) < 13.0:
				return MOVES
	return -1


func _on_screen(place: Vector3) -> Vector2:
	var there := _view.to_global(place)
	return Vector2.INF if _camera.is_position_behind(there) else _camera.unproject_position(there)


func _zoom(factor: float) -> void:
	if _ship:
		# Far from the Sun the numbers of the pictures are too coarse for less.
		_distance = clampf(_distance * factor, maxf(0.001, _get_middle().length() * 2.0e-5), 60000.0)
	else:
		_distance = minf(_get_radius() + _get_height() * factor, 60000.0)


## Project only known places. At interplanetary scales the flag identifies the
## destination body, not an apparent surface point on a planet only a pixel wide.
func _project_places() -> void:
	_pins.clear()
	if not navigation or _transfer.visible or _glide > 0.0:
		return
	var s := MenuLook.get_scale(get_viewport())
	var focus := _get_focus()
	var resolved := _distance < _get_radius() * 30.0
	var eye := _view.to_local(_camera.get_camera_transform().origin)
	var screen := Rect2(Vector2.ZERO, size)
	for item in navigation.places.values():
		var at: Vector2
		if item.body == focus and resolved:
			var point := _place_position(item)
			if point.dot(eye - point) <= 0.0:
				continue # The far side of the globe.
			at = _on_screen(point) + Vector2.UP * 12.0 * s
		elif item == active_destination:
			var centre := _view.get_body_position(item.body)
			if item.body != focus and _is_hidden(_view.to_global(centre)):
				continue
			at = _on_screen(centre) + Vector2.UP * 30.0 * s
		else:
			continue
		if screen.has_point(at):
			_pins[item] = at


## The ship, surface flag or body at this point. Empty: nothing.
func _find_thing(at: Vector2) -> Dictionary:
	var ships := _get_others().filter(func(other: Vessel) -> bool: return other.is_ship())
	if _has_vessel():
		ships.push_front(vessel)
	for ship: Vessel in ships:
		var place := _view.get_place_of(ship.core)
		if at.distance_to(_on_screen(place)) < 14.0 and not _is_hidden(_view.to_global(place)):
			return {"ship": ship}
	var pin: SurfaceNavigation.Destination
	var reach := 13.0 * MenuLook.get_scale(get_viewport())
	for item in _pins:
		var distance := at.distance_to(_pins[item])
		if distance < reach or (is_equal_approx(distance, reach) and item == active_destination):
			reach = distance
			pin = item
	if pin:
		return {"place": pin}
	var out := {}
	var nearest := INF
	for def in world.system.bodies:
		var place := _view.to_global(_view.get_body_position(def.id))
		var away := _camera.global_position.distance_to(place)
		var radius: float = def.radius_km / _view.km_per_unit
		var ray := _camera.project_ray_normal(at)
		var beside := (place - _camera.global_position).cross(ray).length()
		var is_ahead := (place - _camera.global_position).dot(ray) > 0.0
		if is_ahead and away < nearest and (beside < radius or at.distance_to(_on_screen(_view.get_body_position(def.id))) < 14.0):
			nearest = away
			out = {"body": def.id}
	return out


## Chooses a ship, a burn or a body, or puts a new burn onto the path.
func _click(at: Vector2) -> void:
	var thing := _find_thing(at)
	if thing.has("ship") or thing.has("place"):
		_chosen = thing
		return
	if _has_vessel():
		for mark: Dictionary in _view.get_path_marks():
			if mark["kind"] == "burn" and at.distance_to(_on_screen(mark["place"])) < 14.0:
				_panel.choose(mark["index"])
				return
		if vessel.state == Vessel.State.FLYING:
			var time := _time_at(at, 12.0)
			if time > vessel.core.get_time() + 5.0:
				_panel.choose(vessel.add_burn(time))
				return
		_panel.choose(-1)
	_chosen = thing


## Time at which the vessel passes the point of its path under the mouse; -1 if there is none.
func _time_at(at: Vector2, reach: float) -> float:
	var places := _view.get_path_places()
	var times := _view.get_path_times()
	var found := -1.0
	var before := Vector2.INF
	for k in places.size():
		var here := _on_screen(places[k]) if not _is_hidden(_view.to_global(places[k])) else Vector2.INF
		if here != Vector2.INF and before != Vector2.INF and here.distance_to(before) < 400.0:
			var on := Geometry2D.get_closest_point_to_segment(at, before, here)
			if on.distance_to(at) < reach and times[k] > vessel.core.get_time():
				reach = on.distance_to(at)
				found = lerpf(times[k - 1], times[k], before.distance_to(on) / maxf(before.distance_to(here), 0.01))
		before = here
	return found


## Slowly near the handle, faster and faster when the mouse is far away.
func _pull_handle(delta: float) -> void:
	if _held >= _handles.size() or _panel.index < 0:
		return
	var handle: Array = _handles[_held]
	var along := (_pull - Vector2(handle[0])).dot(handle[3])
	var speed := signf(along) * pow(absf(along) / 40.0, 2.4) * 12.0
	var change := Vector3.ZERO
	change[handle[1]] = handle[2] * speed * delta
	var k := _panel.index * 4
	vessel.set_burn(_panel.index, vessel.plan[k], Vector3(vessel.plan[k + 1], vessel.plan[k + 2], vessel.plan[k + 3]) + change)


func _move_burn(at: Vector2) -> void:
	var time := _time_at(at, 60.0)
	if time < vessel.core.get_time() + 5.0:
		return
	var k := _panel.index * 4
	# Only before the burns behind it, and after those in front of it.
	if _panel.index + 1 < vessel.get_burn_count() and time > vessel.plan[k + 4] or _panel.index > 0 and time < vessel.plan[k - 4]:
		return
	vessel.set_burn(_panel.index, time, Vector3(vessel.plan[k + 1], vessel.plan[k + 2], vessel.plan[k + 3]))


# --- Marks

func _draw_marks() -> void:
	_handles.clear()
	_used.clear()
	if _has_vessel():
		_draw_own_marks()
	for other in _get_others():
		var place := _view.get_place_of(other.core)
		if other.is_ship():
			var is_target := _has_vessel() and other == vessel.get_target()
			_mark(place, other.vessel_name, FlightHud.PINK if is_target else Color(0.75, 0.82, 0.9), 3)
		else:
			_mark(place, "", Color(0.6, 0.6, 0.6, 0.8), 6)
	var s := MenuLook.get_scale(get_viewport())
	for item in _pins:
		if item == active_destination:
			continue
		SurfaceNavigation.flag(_marks, _pins[item], s * 0.82, Color(0.54, 0.79, 0.82))
	if active_destination and _pins.has(active_destination):
		var pin := _pins[active_destination]
		SurfaceNavigation.flag(_marks, pin, s)
		_words(pin + Vector2.RIGHT * 9 * s, active_destination.title, SurfaceNavigation.CYAN, false)
	for item in _pins:
		if item != active_destination:
			_words(_pins[item] + Vector2.LEFT * 9 * s, item.title, Color(0.65, 0.89, 0.92), true)
	for def in world.system.bodies:
		if def.id != _get_focus():
			_mark(_view.get_body_position(def.id), def.display_name, FlightHud.DIM, 5)
	if not _chosen.is_empty():
		if _chosen.has("place"):
			if _pins.has(_chosen.place):
				_marks.draw_arc(_pins[_chosen.place], 17.0 * s, 0.0, TAU, 40, FlightHud.ORANGE, 2.0, true)
			return
		var at := _on_screen(_view.get_place_of(_chosen["ship"].core) if _chosen.has("ship") else _view.get_body_position(_chosen["body"]))
		if at != Vector2.INF and not (_chosen.has("body") and _is_middle(_chosen)):
			_marks.draw_arc(at, 17.0 * MenuLook.get_scale(get_viewport()), 0.0, TAU, 40, FlightHud.ORANGE, 2.0, true)


func _draw_own_marks() -> void:
	var points := _view.get_vessel_points()
	if points.is_empty():
		return
	var now := vessel.core.get_time()
	_mark(points["vessel"], vessel.vessel_name, Color.WHITE, 3)
	var marks := _view.get_path_marks() if vessel.state == Vessel.State.FLYING else []
	for mark: Dictionary in marks:
		if mark["kind"] == "burn":
			_draw_burn(mark, now)
	if _landing.get("lands", false):
		var at := _view.get_place_position(StringName(_landing["body"]), _landing["latitude"], _landing["longitude"])
		var light := "in the dark" if _landing["sun"] < -2.0 else "in daylight"
		_mark(at, "Lands here in %s\n%s" % [FlightHud.time(_landing["wait"]), light], Color(1.0, 0.45, 0.35), 2)
	for mark: Dictionary in marks:
		match mark["kind"]:
			"highest":
				_mark(mark["place"], "Highest point\n" + FlightHud.length(mark["height"]), Color(0.5, 0.8, 1.0), 0)
			"lowest":
				if mark["height"] > 0.0:
					_mark(mark["place"], "Lowest point\n" + FlightHud.length(mark["height"]), Color(1.0, 0.75, 0.4), 0)
			"hit":
				if _landing.is_empty() and mark["time"] - now < FlightHud.SOON:
					_mark(mark["place"], "Hits the ground", Color(1.0, 0.45, 0.35), 2)
			"body":
				_mark(mark["place"], "%s in %s" % [FlightGuide._name_of(vessel, mark["body"]), FlightHud.time(maxf(mark["time"] - now, 0.0))], Color(0.75, 0.75, 0.9), 4)


func _draw_burn(mark: Dictionary, now: float) -> void:
	var at := _on_screen(mark["place"])
	if at == Vector2.INF:
		return
	var index: int = mark["index"]
	var chosen := index == _panel.index
	var s := MenuLook.get_scale(get_viewport())
	var color := Color(0.35, 0.75, 1.0)
	_marks.draw_circle(at, 7.0 * s, Color(color, 0.9 if chosen else 0.35))
	_marks.draw_arc(at, 10.0 * s, 0.0, TAU, 28, color, 2.0 * s, true)
	if not chosen or core_is_burning():
		if index < vessel.get_burn_count():
			var k := index * 4
			var strong := Vector3(vessel.plan[k + 1], vessel.plan[k + 2], vessel.plan[k + 3]).length()
			_words(at, "Burn %s\nin %s" % [FlightHud.speed(strong), FlightHud.time(maxf(mark["time"] - now, 0.0))], color, false)
		return
	_find_handles(mark, at, s)
	for k in _handles.size():
		var place: Vector2 = _handles[k][0]
		var direction: Vector2 = _handles[k][3]
		var side: float = _handles[k][2]
		var tint := Color(HANDLE_COLORS[_handles[k][1]], 1.0 if side > 0.0 else 0.6)
		_marks.draw_line(at + direction * 11.0 * s, place, tint, 2.0 * s, true)
		var tip := direction * 9.0 * s
		var across := direction.orthogonal() * 7.0 * s
		if side > 0.0:
			_marks.draw_colored_polygon(PackedVector2Array([place + tip, place + across, place - across]), tint)
		else:
			_marks.draw_polyline(PackedVector2Array([place + tip, place + across, place - across, place + tip]), tint, 2.0 * s, true)
		if _held == k:
			_marks.draw_circle(place, 12.0 * s, Color(tint, 0.3))


## Three pairs. Those that point at the eye stay reachable.
func _find_handles(mark: Dictionary, at: Vector2, s: float) -> void:
	var ways := [mark["forward"], mark["sideways"], mark["outward"]]
	for which in 3:
		var way: Vector3 = _camera.basis.inverse() * Vector3(ways[which])
		var flat := Vector2(way.x, -way.y)
		if flat.length() < 0.2:
			flat = Vector2.from_angle(which * 2.1 + 0.6) * 0.2
		for side: float in [1.0, -1.0]:
			var direction := flat.normalized() * side
			_handles.append([at + direction * REACH * s * clampf(flat.length(), 0.55, 1.0), which, side, direction])


## Tests run without pictures.
func _draw_burn_handles_for_test() -> void:
	_handles.clear()
	for mark: Dictionary in _view.get_path_marks():
		if mark["kind"] == "burn":
			_find_handles(mark, _on_screen(mark["place"]), MenuLook.get_scale(get_viewport()))


func core_is_burning() -> bool:
	return vessel.core.is_burning()


## Kinds: 0 ring, 1 square, 2 cross, 3 arrow, 4 dashed ring, 5 only words, 6 dot.
func _mark(place: Vector3, words: String, color: Color, kind: int, words_left := false) -> void:
	place = _view.to_global(place)
	if _camera.is_position_behind(place) or _is_hidden(place):
		return
	var s := MenuLook.get_scale(get_viewport())
	var at := _camera.unproject_position(place)
	if not Rect2(Vector2.ZERO, size).grow(100.0).has_point(at):
		return # Far outside, numbers get too large to draw a small arrow.
	match kind:
		0:
			_marks.draw_arc(at, 6 * s, 0.0, TAU, 20, color, 2.5 * s, true)
		1:
			_marks.draw_rect(Rect2(at - Vector2.ONE * 5 * s, Vector2.ONE * 10 * s), color, false, 2.5 * s, true)
		2:
			for way: Vector2 in [Vector2(1, 1), Vector2(1, -1)]:
				_marks.draw_line(at - way * 7 * s, at + way * 7 * s, color, 3 * s, true)
		3:
			var arrow := PackedVector2Array([Vector2(0, -9), Vector2(7, 7), Vector2(0, 3), Vector2(-7, 7)])
			_marks.draw_colored_polygon(Transform2D(0.0, Vector2(s, s), 0.0, at) * arrow, color)
		4:
			for k in 8:
				_marks.draw_arc(at, 9 * s, TAU * k / 8.0, TAU * (k + 0.55) / 8.0, 4, color, 2.0 * s, true)
		6:
			_marks.draw_circle(at, 2.0 * s, color)
	if words == "":
		return
	_words(at, words, color, words_left)


func _words(at: Vector2, words: String, color: Color, words_left: bool) -> void:
	var font := get_theme_default_font()
	var s := MenuLook.get_scale(get_viewport())
	var points := maxi(int(15 * s), 1)
	var y := 4.0
	var wide := 0.0
	var lines := words.split("\n")
	for line in lines:
		wide = maxf(wide, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, points).x)
	var space := Rect2(at + Vector2(-13.0 * s - wide if words_left else 13.0 * s, -10.0 * s), Vector2(wide, lines.size() * 18.0 * s))
	for other in _used:
		if other.intersects(space):
			return
	_used.append(space)
	for line in lines:
		var where := at + Vector2(13, y) * s
		if words_left:
			where.x = at.x - 13 * s - font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, points).x
		_marks.draw_string_outline(font, where, line, HORIZONTAL_ALIGNMENT_LEFT, -1, points, 5, Color(0, 0, 0, 0.7))
		_marks.draw_string(font, where, line, HORIZONTAL_ALIGNMENT_LEFT, -1, points, color)
		y += 18.0


## Behind the body in the middle of the map?
func _is_hidden(place: Vector3) -> bool:
	var radius := 0.0
	for def in world.system.bodies:
		if def.id == _get_focus():
			radius = def.radius_km / _view.km_per_unit * 0.995
	var nearest := Geometry3D.get_closest_point_to_segment(Vector3.ZERO, _camera.global_position, place)
	return nearest.length() < radius
