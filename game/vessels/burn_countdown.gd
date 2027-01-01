class_name BurnCountdown
extends Control
## Rockets: the last moment to brake with full thrust. Aircraft: silent straight-line time to terrain.

const RESERVE := 2.0 ## m between the feet and the ground at the end.
const LOOK := 0.12 ## s between two calculations.
const FAR := 240.0 ## s before the ground. Earlier nobody wants to know.
const AIRCRAFT_HORIZON := 15.0 ## s ahead along the current ground track.
const AIRCRAFT_MIN_HEIGHT := 10.0 ## m above ground. Leave the flare and rollout clear.
const AIRCRAFT_ORANGE := 5.0
const AIRCRAFT_RED := 3.0
const RED := Color(1.0, 0.36, 0.28)
const GREEN := Color(0.5, 0.95, 0.5)

var pilot: Pilot
var burn := {} ## See IgnVessel.get_last_burn(). Empty: nothing to say.
var wait := 0.0 ## s, counted down between two calculations.

var _age := 0.0
var _aircraft: Vessel
var _ground_in := INF
var _beeped := 99
var _tick := AudioStreamPlayer.new()
var _now := AudioStreamPlayer.new()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func _ready() -> void:
	_tick.stream = preload("res://vessels/sounds/beep.wav")
	_now.stream = preload("res://vessels/sounds/beep_now.wav")
	for player: AudioStreamPlayer in [_tick, _now]:
		player.bus = Sound.INTERFACE
		player.volume_db = -9.0
		add_child(player)


func _exit_tree() -> void:
	_tick.stop()
	_now.stop()


func _process(delta: float) -> void:
	_age += delta
	var vessel: Vessel = pilot.vessel if pilot and pilot.active and is_instance_valid(pilot.vessel) else null
	var aircraft := vessel if vessel and vessel.aircraft else null
	if aircraft != _aircraft:
		_aircraft = aircraft
		_ground_in = INF
		_age = INF # Never carry a cue over from the previous vehicle.
		if aircraft:
			_tick.stop()
			_now.stop()
	if not _matters(vessel):
		burn = {}
		_ground_in = INF
		_beeped = 99
		queue_redraw()
		return
	if aircraft:
		_ground_in -= delta * vessel.warp
	else:
		wait -= delta * vessel.warp
	if _age > LOOK:
		_age = 0.0
		look(vessel)
	if not aircraft:
		_beep()
	queue_redraw()


## TOUCHING means near-ground physics, not necessarily actual wheel contact.
static func _matters(vessel: Vessel) -> bool:
	if vessel == null or vessel.instruments.is_empty() or not vessel.state in [Vessel.State.FLYING, Vessel.State.TOUCHING]:
		return false
	var i := vessel.instruments
	if vessel.aircraft:
		return vessel.wheels_down == 0 and i.ground_height > AIRCRAFT_MIN_HEIGHT
	var small := StringName(i.body) in FlightGuide.SMALL_MOONS
	var minimum := 1.5 if small else 9.0
	if i.vertical_speed > (-1.0 if small else -3.0) or i.surface_speed < minimum or not vessel.core.has_thrust() or i.periapsis > 9000.0:
		return false
	return vessel.chute_is_closed()


func look(vessel: Vessel) -> void:
	if vessel.aircraft:
		burn = {}
		_beeped = 99
		_ground_in = _aircraft_contact(vessel)
		return
	_ground_in = INF
	var feet: float = vessel.center_of_mass.y - vessel.lowest.y
	burn = vessel.core.get_last_burn(vessel.world, feet + RESERVE, FAR)
	if not burn.get("falls", false):
		burn = {}
		return
	burn["height"] = maxf(float(burn["height"]) - feet, 0.0)
	wait = burn["wait"]


## Follow velocity, not the nose. Even level flight can intersect rising terrain.
static func _aircraft_contact(vessel: Vessel) -> float:
	var velocity := vessel.ground_velocity
	var speed := velocity.length()
	if speed < 0.001:
		return INF
	var direction := velocity / speed
	var origin := vessel.to_global(vessel.center_of_mass)
	var distance := vessel.world.look_for_ground(origin, direction)
	if distance < 0.0:
		distance = INF
	# The terrain ray sees the seabed. Intersect the sea-level sphere as well.
	if vessel.world.has_sea():
		var height: float = vessel.instruments.height
		var radius := vessel.world.get_body_def().radius_km * 1000.0
		var approach := -direction.dot(vessel.instruments.up) * (radius + height)
		var discriminant := approach * approach - height * (2.0 * radius + height)
		if approach > 0.0 and discriminant >= 0.0:
			distance = minf(distance, approach - sqrt(discriminant))
	var seconds := distance / speed
	return seconds if seconds <= AIRCRAFT_HORIZON else INF


func _beep() -> void:
	if burn.is_empty() or not burn["possible"] or pilot.autopilot or pilot.vessel.core.throttle > 0.5:
		_beeped = 99
		return
	var second := ceili(wait)
	if second < _beeped and second <= 3:
		if second <= 0:
			_now.play()
		else:
			_tick.play()
	_beeped = second


## [words, small words below, colour], or nothing.
func describe() -> Array:
	if _ground_in > 0.0 and _ground_in <= AIRCRAFT_HORIZON:
		var tint := RED if _ground_in < AIRCRAFT_RED else (FlightHud.ORANGE if _ground_in <= AIRCRAFT_ORANGE else FlightHud.PALE)
		return ["Ground in %.1f s" % _ground_in, "", tint]
	if burn.is_empty():
		return []
	var burns: bool = pilot.vessel.core.throttle > 0.5
	if burns and burn["speed"] <= 0.0:
		return ["Stops %d m above the ground" % roundi(burn["height"]), "with full thrust, in %.0f s" % burn["lasts"], GREEN]
	if burn["possible"] and wait > 0.15:
		var color := RED if wait < 3.0 else (FlightHud.ORANGE if wait < 10.0 else FlightHud.PALE)
		return ["Full thrust in " + ("%.1f s" % wait if wait < 60.0 else FlightHud.time(wait)), "at the latest, nose against the flight. Lasts %.0f s" % burn["lasts"], color]
	if burn["possible"]:
		return ["Full thrust now!", "%s" % Actions.label(&"throttle_full"), RED]
	if not burn["is_strong"]:
		return ["The engine is too weak to stop", "Ground in %.0f s" % burn["impact"], RED]
	if not burn["has_fuel"]:
		return ["Not enough fuel to stop", "Ground in %.0f s" % burn["impact"], RED]
	return ["Too late: hits the ground with %s" % FlightHud.speed(burn["speed"]), "Ground in %.0f s without thrust" % burn["impact"], RED]


func _draw() -> void:
	var words := describe()
	if words.is_empty():
		return
	var s := MenuLook.get_scale(get_viewport())
	var font := get_theme_default_font()
	var color: Color = words[2]
	var points := maxi(int(27 * s), 1)
	var wide := maxf(font.get_string_size(words[0], HORIZONTAL_ALIGNMENT_LEFT, -1, points).x, font.get_string_size(words[1], HORIZONTAL_ALIGNMENT_LEFT, -1, int(14 * s)).x) + 44.0 * s
	# Above the speed, in the middle.
	var panel_height := 46.0 if words[1].is_empty() else 70.0
	var place := Rect2((size.x - wide) * 0.5, size.y - (302.0 + panel_height) * s, wide, panel_height * s)
	var box := StyleBoxFlat.new()
	box.bg_color = FlightHud.PANEL
	box.set_corner_radius_all(int(8 * s))
	box.border_color = Color(color, 0.8)
	box.set_border_width_all(int(2 * s) if color == RED else 0)
	draw_style_box(box, place)
	draw_string(font, place.position + Vector2(0.0, 32.0 * s), words[0], HORIZONTAL_ALIGNMENT_CENTER, wide, points, color)
	if words[1].is_empty():
		return
	draw_string(font, place.position + Vector2(0.0, 54.0 * s), words[1], HORIZONTAL_ALIGNMENT_CENTER, wide, int(14 * s), FlightHud.DIM)
	# The last ten seconds as a bar that gets shorter from both sides.
	if burn["possible"] and pilot.vessel.core.throttle <= 0.5 and wait < 10.0:
		var part := clampf(wait / 10.0, 0.0, 1.0)
		draw_rect(Rect2(place.get_center().x - (wide * 0.5 - 14.0 * s) * part, place.end.y - 9.0 * s, (wide - 28.0 * s) * part, 4.0 * s), color)
