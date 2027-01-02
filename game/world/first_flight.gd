extends Node3D
## The game: the launch pad, the hangar, the vessel or the feet of the player, and everything else that
## goes on in the meantime. One world with one clock: whatever the player leaves, goes on without him.

const PAD := Vector2(7.215, -177.36) ## Latitude and longitude.
const TALK_REACH := 5.0 ## Metres from the walker, not the third-person camera.
const HOLDERS := 1.85 ## Height above the foot of the pad at which the rocket stands, m.
const LOWEST := 0.60 ## No nozzle comes closer to the pad, m.
const BASE := Vector3(8.0, 0.0, 62.0) ## Between the hall and the launch pad: here everybody comes home.
const NEAR := 500.0 ## m. Who stands so close to a ship that has landed, goes home with it.
const MORNING := Vector2(28.0, 60.0) ## Height of the sun, degrees.
const EARLY := Vector2(7.0, 11.0) ## Long shadows behind the main menu.

@export var world: IgnWorldView
@export var player: Walker
@export var tower: LaunchTower
@export var hangar: Hangar
@export var people: Spectators ## Who walks around the launch pad.
@export var monument: Monument
@export var wildlife: Wildlife ## Birds, butterflies, dolphins.
@export var villages: Villages
@export var villagers: Villagers ## Who lives there.
## Linear glow colour from 0 to 1000 °C. This only changes appearance, not failure limits.
@export var incandescence: Gradient
## Begin with the main menu. Otherwise start on foot, beside Sparrow if prebuilt vessels are enabled.
@export var shows_menu := false
## Freeze simulation while browsing and naming surface destinations.
@export var pause_on_navigation := true

@export_group("Prebuilt Vessels", "prebuilt_vessels_")
## Offer ready-made designs and start new games with Sparrow on the desk.
## The main menu always displays Sparrow on the launch pad.
@export var prebuilt_vessels_enabled := true

@export_group("Village discovery", "discovery_")
@export_range(1, 1000, 1, "suffix:m") var discovery_walking_radius := 170.0
@export_range(1, 5000, 1, "suffix:m") var discovery_flight_radius := 1000.0
@export_range(1, 5000, 1, "suffix:m") var discovery_max_height := 1000.0 ## Above local terrain.
@export_group("")

## The stone rocket. Not from the beginning: a mission of the story will bring it. Until then the man who will walk
## around it is one of the residents.
@export var shows_monument := false:
	set(value):
		shows_monument = value
		if is_node_ready():
			_show_monument()

var fleet := Fleet.new()
var agency := Agency.new()
var design := ReadyMade.get_design(&"Sparrow") ## The rocket that was on the pad last.
var drawing: VesselDesign ## What lies on the desk in the hangar; null: the same.
var vessel: Vessel ## The one in which the player sits, or the last one.
var pilot := Pilot.new()
var is_playing := false ## Not in the main menu.
var played := 0.0 ## s

var _camera := FlightCamera.new()
var _launch_view := LaunchCamera.new()
var _strip := preload("res://world/runway.gd").new()
var _hud := FlightHud.new()
var _navigation := SurfaceNavigation.new()
var _destinations := preload("res://menu/destinations.gd").new()
var _home_base: SurfaceNavigation.Destination
var _foot_destination: SurfaceNavigation.Destination
var _map := FlightMap.new()
var _screen := CanvasLayer.new() ## Everything of the flight that lies on the picture.
var _sound := VesselSound.new()
var _menu := GameMenu.new()
var _menu_view := MenuView.new()
var _saves := FlightSaves.new()
var _picture: Image ## What the screen showed before the menu covered it.
var _begin_days := 0.0
var _hint: Label
var _said := ""
var _said_left := 0.0
var _report_words := "" ## Shown as soon as the base can be seen.
var _report_in := 0.0
var _people_panel := preload("res://world/people_panel.gd").new()
var _is_wrecked := false ## The ship of the player is lost, and he still looks at the crater.
var _crash := "" ## Stays until the next flight.
var _smoke := GroundSmoke.new()
var blast := Blast.new()
var _trail := SmokeTrail.new()
var _question := Question.new()
var _person := "Lin" ## Who the player is at the moment.
var _talk_target: Spectator
var _talk_requested := false
var _warp_index := 0 ## Of the time on the ground, see [constant Vessel.WARPS].
var _waits_for_morning := false
var _quitting := false
var _village := -1 ## Where the player is on foot.
var _discovery_wait := 0.0
var _before_launch := {} ## The whole world at that moment, for one flight that shall never have happened.
var _original_save_folder := ""
const Arrival := preload("res://world/arrival.gd")
var _arrival: Arrival
var _startup_us := 0
var _startup_failed := false


## Prepare a private resource before World enters the tree. Never rebuild
## a missing catalogue synchronously, or change the shared home-system resource.
func prepare_clustered_world(terrain_first := true, trial_homes := 0) -> bool:
	if world.is_inside_tree():
		return false
	var system := world.system.duplicate() as IgnSystemDef
	var bodies := system.bodies.duplicate()
	var index := bodies.find_custom(func(body: IgnBodyDef) -> bool: return body.id == Villages.BODY)
	if index < 0:
		return false
	var home := bodies[index].duplicate() as IgnBodyDef
	var terrain := home.terrain.duplicate() as IgnTerrainDef
	var start := Time.get_ticks_usec()
	var options := {"cache": "require", "inspection": true, "summary": true, "terrain_first": terrain_first}
	# A local cache must not mask an incomplete standalone installation.
	options["bundle_only"] = OS.has_feature("template")
	if trial_homes != 0:
		if not terrain_first or trial_homes not in [150, 220, 350]:
			return false
		options.merge({"trial_seed": 2493519492, "trial_homes": trial_homes, "trial_span": 1100})
	var plans := terrain.plan_settlements(home.radius_km, 100000, options)
	if plans.is_empty():
		return false
	home.terrain = terrain
	bodies[index] = home
	system.bodies = bodies
	world.system = system
	var info := terrain.settlement_cache_info()
	_saves.settlement_key = info.key
	print("Catalogue: ", JSON.stringify({"source": info.status, "read_decode_ms": info.read_decode_us * 0.001,
		"total_ms": (Time.get_ticks_usec() - start) * 0.001}))
	return true


func _enter_tree() -> void:
	_startup_us = Time.get_ticks_usec()
	if get_tree().current_scene == self and "--legacy-settlements" not in OS.get_cmdline_user_args():
		var args := OS.get_cmdline_user_args()
		var trial := 0
		for arg in args:
			if arg.begins_with("--town-trial="):
				var size := arg.trim_prefix("--town-trial=")
				trial = size.to_int() if size in ["150", "220", "350"] else -1
		# Existing --terrain-first launches now use the default. S8 keeps its own save key.
		if not prepare_clustered_world("--s8-settlements" not in args, trial):
			_startup_failed = true
			push_error("Clustered world unavailable: missing, stale or damaged settlement catalogue. Restore the matching game package; saves are unchanged.")
			get_tree().quit(1)
			return
	if not _saves.settlement_key.is_empty():
		_original_save_folder = Saves.folder
		Saves.folder = Saves.folder.path_join("clustered").path_join(_saves.settlement_key)
		if DirAccess.make_dir_recursive_absolute(Saves.folder) != OK:
			_startup_failed = true
			push_error("Cannot prepare the separate clustered-world save folder.")
			get_tree().quit(1)
			return
		print("Clustered settlements active: ", _saves.settlement_key)


func _ready() -> void:
	if _startup_failed:
		process_mode = Node.PROCESS_MODE_DISABLED
		return
	# The vessel moves first, then the world, then everything that stands in it.
	world.process_priority = 40
	world.time_warp = 1.0
	add_child(pilot)
	fleet.world = world
	add_child(fleet)
	blast.world = world
	blast.fleet = fleet
	fleet.blast = blast
	add_child(blast)
	_strip.position = Vector3(80, 0.24, 0)
	tower.get_parent().add_child(_strip)
	$Rain.surfaces.bind_pavement($LaunchSite/Pad)
	$Rain.surfaces.bind_pavement($LaunchSite/Road)
	$Rain.surfaces.bind_pavement($LaunchSite/Hangar/Building)
	$Rain.surfaces.bind_pavement(_strip.skin)
	_protect_launch_site()
	agency.world = world
	agency.fleet = fleet
	fleet.agency = agency
	agency.get_walker = func() -> Array: return [_person, String(world.get_reference())] if is_playing and player.is_active() else []
	agency.exposed.connect(_on_exposed)
	agency.overexposed.connect(_on_overexposed)
	add_child(agency)
	fleet.news.connect(func(words: String) -> void: _say(words, 6.0))
	fleet.needs_player.connect(_ask_for_player)
	fleet.added.connect(_watch)
	hangar.agency = agency
	fleet.docking.joined.connect(_on_joined)
	people.setup(world, fleet, blast, agency)
	_show_monument()
	villages.setup(world)
	villagers.setup(villages, world, fleet, blast, agency)
	blast.get_shield = villages.get_free_radius
	wildlife.perches = [tower, hangar] as Array[Node3D]
	wildlife.setup(world, fleet, blast, player)
	$PropellerWash.fleet = fleet
	$PropellerWash.world = world
	blast.propeller_wind = $PropellerWash.get_wind
	player.storm = blast.wind_for_people
	blast.exploded.connect(player.feel_explosion)
	$PropellerWash.runway = _strip
	_smoke.world = world
	add_child(_smoke)
	add_child(_camera)
	tower.get_parent().add_child(_launch_view)
	add_child(_sound)
	add_child(_trail)
	var screen := _screen
	add_child(screen)
	_map.world = world
	_map.pilot = pilot
	_map.fleet = fleet
	_map.navigation = _navigation
	_map._choice.destination_wanted.connect(_select_destination)
	_map._choice.describe_ship = _describe_for_map
	_map._choice.journey_wanted.connect(func(other: Vessel) -> void: _go_to_mission({"vessel": other.id}))
	_map._choice.target_wanted.connect(func(other: Vessel) -> void: pilot.set_target(other))
	_hud.pilot = pilot
	_hud.ships.person_chosen.connect(_become)
	_hud.ships.place_chosen.connect(_sit_down)
	_hud.ships.undock_chosen.connect(_undock)
	agency.waiting.shared_phrases = people.shared_phrases
	agency.waiting.own_phrases = people.own_phrases
	agency.waiting.balloon_seconds = people.balloon_seconds
	for crowd: Crowd in [people, villagers, agency.waiting]:
		var balloons := preload("res://world/residents/balloons.gd").new()
		balloons.crowd = crowd
		screen.add_child(balloons) # Below everything else.
	screen.add_child(_map)
	screen.add_child(_hud)
	screen.add_child(_navigation)
	_people_panel.chosen.connect(_continue_as)
	screen.add_child(_people_panel)
	_hint = Label.new()
	_hint.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_hint.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_hint.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.8))
	screen.add_child(_hint)
	var front := CanvasLayer.new()
	front.layer = 10 # In front of the hangar too.
	add_child(front)
	_destinations.world = world
	_destinations.navigation = _navigation
	_destinations.observer = _navigation_position
	_destinations.chosen.connect(_select_destination)
	_destinations.show_on_map.connect(_show_destination_on_map)
	_destinations.removed.connect(_remove_destination)
	_destinations.changed.connect(func(): _saves.save_soon())
	front.add_child(_destinations)
	front.add_child(_menu)
	front.add_child(_question)
	_question.answered.connect(_catch_mouse)
	add_child(_menu_view)
	_saves.can_save = _why_not_save
	_saves.describe = _describe
	add_child(_saves)
	_connect_menu()
	hangar.launched.connect(func(new_design: VesselDesign) -> void:
		design = new_design
		drawing = null
		start_again()
		_saves.save_soon())
	hangar.left.connect(_leave_hangar)
	Saves.register(&"flight", 2, _write, _read, {1: _upgrade})
	Settings.changed.connect(_on_setting)
	Graphics.picture_taken.connect(func(path: String) -> void: _say("Picture saved: " + path, 3.0))
	# Keep scene-specific terrain detail when the player hasn't changed those settings.
	if Settings.get_value("graphics", "landscape") != 2 or Settings.get_value("graphics", "plants") != 2:
		Graphics.apply_to_world(world)
	else:
		Graphics.apply_to_world(world, "clouds")
	_begin_days = world.time_days
	if get_tree().current_scene == self:
		_enable_arrivals()
	if shows_menu:
		show_main_menu()
	elif prebuilt_vessels_enabled:
		start_again(false)
	else:
		new_game()
	if get_tree().current_scene == self:
		print("Flight scene setup ms (includes catalogue): ", (Time.get_ticks_usec() - _startup_us) * 0.001)
		get_tree().auto_accept_quit = false
		if DisplayServer.get_name() == "headless" and OS.get_cmdline_user_args().has("--check-startup"):
			_check_startup()


func _enable_arrivals() -> void:
	_arrival = Arrival.new()
	add_child(_arrival)


func _arrive(reason: String) -> void:
	if not _arrival or hangar.is_open():
		return
	var walking := player.is_active()
	var focus: Node3D = player if walking else vessel
	if not is_instance_valid(focus):
		return
	(tower.get_parent() as Placed).put_right()
	_arrival.begin(reason, world, villages, villagers, focus, walking or vessel.state == Vessel.State.TOUCHING)


## Exercise the real window-close path instead of tearing down a running audio server.
func _check_startup() -> void:
	while _arrival.visible:
		if _arrival._failed:
			get_tree().quit(1)
			return
		await get_tree().process_frame
	for frame in 30:
		await get_tree().process_frame
	get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)


func _exit_tree() -> void:
	if not _original_save_folder.is_empty():
		Saves.folder = _original_save_folder
	Saves.unregister(&"flight")
	Sound.play_music(&"")
	get_tree().paused = false


func _on_setting(section: String, key: String) -> void:
	if section == "graphics":
		Graphics.apply_to_world(world, key)


# --- Menus

func _connect_menu() -> void:
	_menu.can_save = _why_not_save
	_menu.get_suggestion = _suggest_name
	_menu.can_return_to_pad = func() -> bool: return hangar.is_open() and not design.is_empty()
	var show_prebuilt := func() -> bool: return prebuilt_vessels_enabled
	_menu.rockets.show_prebuilt = show_prebuilt
	hangar.screen.show_prebuilt = show_prebuilt
	_menu.at_base = func() -> bool: return player.is_active() and _is_at_home_base()
	_menu.can_undo = func() -> bool: return not _before_launch.is_empty()
	_menu.can_wait_for_morning = func() -> bool: return _is_at_home_base() and world.get_sun_elevation() < 5.0
	_menu.missions.get_lines = _get_mission_lines
	_menu.missions.removed.connect(func(line: Dictionary) -> void: _remove_mission(line["key"]))
	_menu.wants_mission.connect(func(line: Dictionary) -> void: _go_to_mission(line["key"]))
	_menu.can_finish = can_finish
	_menu.wants_finish.connect(finish_mission)
	_menu.missions.targeted.connect(func(line: Dictionary) -> void: pilot.set_target(fleet.find(line["key"]["vessel"])))
	_menu.missions.fetched.connect(func(line: Dictionary) -> void: _fetch(line["key"]))
	_menu.wants_undo.connect(undo_launch)
	_menu.wants_morning.connect(func() -> void: _waits_for_morning = true)
	_menu.wants_new_game.connect(new_game)
	_menu.wants_load.connect(load_game)
	_menu.wants_save.connect(func(save_name: String) -> void:
		_menu.say("Saved." if _saves.save(save_name, _picture) == OK else "The game could not be saved."))
	_menu.wants_rocket.connect(func(wanted: VesselDesign) -> void:
		_keep_drawing()
		if wanted:
			design = wanted
			drawing = null
		start_again()
		_saves.save_soon())
	_menu.wants_hangar.connect(enter_hangar)
	_menu.wants_base.connect(go_to_base)
	_menu.wants_main_menu.connect(func() -> void:
		_save_before_leaving()
		show_main_menu())
	_menu.wants_quit.connect(_quit)
	_menu.opened.connect(func() -> void:
		_screen.hide()
		hangar.screen.hide())
	_menu.closed.connect(func() -> void:
		_screen.show()
		hangar.screen.show()
		_catch_mouse())


func _catch_mouse() -> void:
	if player.is_active() and not _menu.visible and not _question.visible:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## The launch pad early in the morning, and in front of it the menu.
func show_main_menu(words := "") -> void:
	is_playing = false
	_empty_world()
	world.set_changes({})
	_go_to_pad()
	_wait_for_sun(EARLY)
	# Placed normally catches up next frame. The title camera needs the new origin now.
	var site := tower.get_parent() as Placed
	site.put_right()
	site.reset_physics_interpolation()
	# An aircraft stands on the runway, not the pad. Keep the title display independent
	# of the last craft and measure only the height above the pad in its local frame.
	_put_on_pad(ReadyMade.get_design(&"Sparrow"))
	var centre := site.to_local(vessel.to_global(vessel.center_of_mass))
	_menu_view.start(site, centre.y * 2.0)
	_menu_view.reset_physics_interpolation()
	_crash = ""
	_hint.text = ""
	Sound.play_music(&"title")
	_menu.open_main()
	_menu.say(words)
	_arrive("title")


## Everything from the beginning, on foot between the hangar and an empty launch pad.
func new_game() -> void:
	design = ReadyMade.get_design(&"Sparrow") if prebuilt_vessels_enabled else VesselDesign.new()
	drawing = null
	played = 0.0
	Progress.start_new(Progress.SANDBOX)
	_empty_world()
	world.set_changes({})
	world.time_days = _begin_days
	_go_to_pad()
	agency.read_hurt({})
	_wait_for_sun(MORNING)
	_go_to_base("Lin")


func load_game(save_name: String) -> void:
	var was_playing := is_playing
	var problem := _saves.load_save(save_name)
	if problem == "":
		_say("Loaded")
	elif was_playing:
		_say(problem, 4.0)
	else:
		show_main_menu(problem)


func pause() -> void:
	_picture = FlightSaves.take_picture(get_viewport())
	_menu.open_pause()


func _save_before_leaving() -> void:
	var is_lost := pilot.active and is_instance_valid(vessel) and vessel.state == Vessel.State.DESTROYED
	if is_playing and (_why_not_save() == "" or is_lost): # The other vessels are still there.
		_saves.save_automatically(_picture)


## Empty: it is possible.
func _why_not_save() -> String:
	if not is_playing:
		return "No game is running."
	if hangar.is_open() or player.is_active():
		return ""
	if vessel == null or vessel.state == Vessel.State.DESTROYED:
		return "The rocket is destroyed."
	if vessel.state == Vessel.State.TOUCHING and not vessel.is_in_air() and vessel.ground_velocity.length() > 0.5:
		return "Not while the rocket slides over the ground."
	return ""


## For the list of save games.
func _describe() -> Dictionary:
	var title := vessel.vessel_name if pilot.active and is_instance_valid(vessel) else design.title
	return {"title": title, "place": _get_place_text(), "played": played}


func _get_place_text() -> String:
	if hangar.is_open():
		return "In the hangar"
	if player.is_active() or vessel == null:
		var body := world.get_body_def().display_name if world.get_body_def() else "space"
		return "On foot, %s" % body
	var out := fleet.describe(vessel)
	return out[0].to_upper() + out.substr(1)


func _suggest_name() -> String:
	var names := Saves.get_names()
	var number := 1
	while "%s %d" % [design.title, number] in names:
		number += 1
	return "%s %d" % [design.title, number]


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and is_node_ready() and get_tree().current_scene == self:
		_quit()


func _quit() -> void:
	if _quitting:
		return
	_quitting = true
	if is_playing and not (_arrival and _arrival.visible):
		if not _menu.visible:
			_picture = FlightSaves.take_picture(get_viewport())
		_save_before_leaving()
	Sound.silence()
	# Don't start another engine loop or bird call while the mixer drains.
	process_mode = Node.PROCESS_MODE_DISABLED
	await get_tree().create_timer(0.3, true, false, true).timeout
	get_tree().quit()


# --- One world: going from one place to another

## No vessels, nobody around, nothing going on.
func _empty_world() -> void:
	if not _saves.settlement_key.is_empty():
		villagers._move_to(null)
		villagers.clear_restore()
	_village = -1
	_discovery_wait = 0.0
	_destinations.close()
	_navigation.reset()
	_foot_destination = null
	if hangar.is_open():
		hangar.close()
	hangar.desk.read_bench([])
	if player.is_active():
		player.leave()
	pilot.active = false
	pilot.vessel = null
	_map.hide()
	_set_vessel(null)
	fleet.clear()
	agency.clear()
	_is_wrecked = false
	_before_launch = {}
	_crash = ""
	_report_words = ""
	_warp_index = 0
	_waits_for_morning = false


func _set_vessel(new_vessel: Vessel) -> void:
	vessel = new_vessel
	_camera.vessel = vessel
	_map.vessel = vessel
	_sound.vessel = vessel
	_smoke.vessel = vessel
	if _trail.vessel != vessel:
		_trail.clear()
		_trail.vessel = vessel


## Leaves everything as it is. It goes on without the player.
func _leave() -> void:
	_keep_drawing()
	if hangar.is_open():
		hangar.close()
	if player.is_active():
		if not _is_at_home_base():
			agency.leave_standing(_person, _get_foot_place())
		player.leave()
	if pilot.active:
		pilot.let_go()
	if is_instance_valid(vessel) and vessel.state == Vessel.State.DESTROYED:
		fleet.remove(vessel)
	_set_vessel(null)
	fleet.hand_over_all()
	_map.hide()
	_crash = ""
	_is_wrecked = false
	_warp_index = 0
	_waits_for_morning = false
	world.time_warp = 1.0
	fleet.set_world_moves(false)


func _get_foot_place() -> Dictionary:
	var place := world.get_place(player.global_position)
	return {"body": String(world.get_reference()), "latitude": place.x, "longitude": place.y, "heading": player.get_heading()}


## In the hangar, or on foot close to the launch pad, or in a rocket that stands on it.
func _is_at_home_base() -> bool:
	if hangar.is_open():
		return true
	if player.is_active():
		return world.get_reference() == &"home" and world.get_place(player.global_position).distance_to(PAD) < 0.6
	return is_instance_valid(vessel) and fleet.is_on_pad(vessel)


func _get_mission_lines() -> Array:
	var out := [_get_base_line()]
	for ship in fleet.get_ships():
		var here := pilot.active and ship == vessel
		var place := fleet.describe(ship)
		var can_target := pilot.active and not here and ship.state == Vessel.State.FLYING and vessel.state != Vessel.State.DESTROYED
		if can_target:
			var seen := vessel.core.get_relative(world, ship.core)
			var ports := ship.core.get_free_ports(world).size()
			place += ". %s%d free docking port%s" % [FlightHud.length(seen["distance"]) + " away, " if seen["same_body"] else "", ports, "" if ports == 1 else "s"]
		if ship.crew.is_empty():
			place += ". Nobody is on board"
		out.append({
			"title": fleet.get_title(ship) if ship.crew.is_empty() else "%s, with %s" % [fleet.get_title(ship), " and ".join(ship.crew)],
			"place": place[0].to_upper() + place.substr(1),
			"next": "" if here else fleet.describe_next(ship),
			"problem": "Nobody is on board." if ship.crew.is_empty() else "",
			"here": here,
			"can_remove": ship.crew.is_empty() and not here and not _can_be_fetched(ship),
			"can_fetch": _can_be_fetched(ship) and not here,
			"can_target": can_target,
			"is_target": can_target and vessel.target_id == ship.id,
			"key": {"vessel": ship.id},
		})
	for who in agency.get_standing():
		var body: String = agency.get_place(who)["body"]
		for def in world.system.bodies:
			if String(def.id) == body:
				out.append({"title": who, "place": "On foot, %s" % def.display_name, "problem": "", "can_fetch": body == "home", "key": {"person": who}})
	var stages := fleet.get_stages().size()
	if stages > 0:
		out.append({"title": "%d old stage%s" % [stages, "" if stages == 1 else "s"], "place": "They fly on until they burn up or hit the ground.", "can_remove": true, "key": {"stages": true}})
	return out


## Who is at home.
func _get_base_line() -> Dictionary:
	var free := Agency.PEOPLE.filter(agency.can_fly)
	var hurt := Agency.get_everybody().filter(func(who: String) -> bool: return agency.is_at_home(who) and agency.is_hurt(who))
	var words := "Only volunteers are at home" if free.is_empty() else "At home: %s" % ", ".join(free)
	if not hurt.is_empty():
		words += ". Hurt: %s" % ", ".join(hurt)
	return {"title": "Launch site", "place": words, "problem": "", "here": hangar.is_open() or player.is_active() and _is_at_home_base(), "key": {"base": true}}


func _remove_mission(key: Dictionary) -> void:
	if key.has("stages"):
		for stage in fleet.get_stages():
			fleet.remove(stage)
	elif fleet.find(key.get("vessel", -1)):
		fleet.remove(fleet.find(key["vessel"]))


# --- The end of a mission

## On the ground of Earth, but not on the launch pad.
func _can_be_fetched(ship: Vessel) -> bool:
	return ship.state == Vessel.State.RESTING and ship.is_ship() and ship.instruments.get("body", "") == "home" and not fleet.is_on_pad(ship)


## The ship with which the player has come down, or null.
func _get_landed_here() -> Vessel:
	if pilot.active:
		return vessel if is_instance_valid(vessel) and _can_be_fetched(vessel) else null
	var out: Vessel = null
	var nearest := NEAR
	for ship in fleet.get_ships():
		var away := player.global_position.distance_to(ship.global_position)
		if _can_be_fetched(ship) and away < nearest:
			nearest = away
			out = ship
	return out


func can_finish() -> bool:
	if not is_playing or hangar.is_open() or world.get_reference() != &"home":
		return false
	return _get_landed_here() != null or player.is_active() and not _is_at_home_base()


## Everybody who has come down here goes home, and the ship into the hall.
func finish_mission() -> void:
	if not can_finish():
		return
	var ship := _get_landed_here()
	var here := player.global_position if player.is_active() else vessel.global_position
	var people_: Array[String] = [_person]
	if ship:
		for who in ship.crew:
			if not who in people_:
				people_.append(who)
	for who in agency.get_standing():
		var place := agency.get_place(who)
		if place["body"] == "home" and world.get_point(place["latitude"], place["longitude"]).distance_to(here) < NEAR * 2.0:
			agency.pick_up(who)
			if not who in people_:
				people_.append(who)
	var words := _report(ship, people_)
	if ship:
		if pilot.active:
			pilot.let_go()
		_set_vessel(null)
		fleet.remove(ship)
	agency.end_mission()
	_go_to_base(_person)
	_saves.save_soon()
	_report_words = words
	_report_in = 0.8


func _report(ship: Vessel, who: Array[String]) -> String:
	var names := " and ".join(who) if who.size() < 3 else ", ".join(who.slice(0, -1)) + " and " + who[-1]
	if ship == null:
		return "%s %s home again." % [names, "is" if who.size() == 1 else "are"]
	var out := "%s: mission finished.\n%s %s home again." % [ship.vessel_name, names, "is" if who.size() == 1 else "are"]
	var story := ship.story
	if story["began"] >= 0.0:
		out += "\n\nDuration: %s" % FlightHud.time(world.get_time_seconds() - story["began"])
	var landed: Array = story["landed"].map(_name_of_body)
	var visited: Array = story["visited"].filter(func(body: String) -> bool: return not body in story["landed"]).map(_name_of_body)
	if landed.is_empty() and visited.is_empty():
		out += "\nHighest point: %s" % FlightHud.length(story["highest"])
	if not landed.is_empty():
		out += "\nLanded on: %s" % ", ".join(landed)
	if not visited.is_empty():
		out += "\nFlew around: %s" % ", ".join(visited)
	var dose := who.reduce(func(most: float, one: String) -> float: return maxf(most, agency.get_dose(one)), 0.0) as float
	if dose > 0.01:
		out += "\nRadiation: %d %% of the limit" % roundi(dose * 100.0)
	return out


func _name_of_body(id: String) -> String:
	for def in world.system.bodies:
		if String(def.id) == id:
			return def.display_name
	return id


## Brings home whoever was left somewhere on Earth.
func _fetch(key: Dictionary) -> void:
	if key.has("person"):
		agency.pick_up(key["person"])
	elif fleet.find(key["vessel"]):
		fleet.remove(fleet.find(key["vessel"]))
		agency.end_mission()


## On foot between the hall and the launch pad, whatever stands on it.
func _go_to_base(who: String) -> void:
	_leave_quietly()
	is_playing = true
	_person = who
	_go_to_pad()
	var on_pad := fleet.get_ships().filter(fleet.is_on_pad)
	_set_vessel(on_pad[0] if not on_pad.is_empty() else null)
	if on_pad.is_empty():
		tower.set_height(0.0)
	player.who = _person
	player.is_hurt = agency.is_hurt(_person)
	player.glows = agency.is_glowing(_person)
	player.enter(BASE, -BASE.normalized())
	_arrive("base")


## Like [method _leave], but nobody is left behind.
func _leave_quietly() -> void:
	if player.is_active():
		player.leave()
	_leave()


## After a crash.
func _limp_home() -> void:
	fleet.remove(vessel)
	pilot.let_go()
	_set_vessel(null)
	_go_to_base(_person)
	_saves.save_soon()


## Everybody at the base as whom the player can go on, in a fixed order: six who can fly, the hurt ones, and himself.
func _get_people_at_base() -> Array[String]:
	var here := agency.get_candidates(BuildScreen.LISTED)
	for who in Agency.get_everybody():
		if agency.is_at_home(who) and agency.is_hurt(who):
			here.append(who)
	if not _person in here:
		here.append(_person)
	var order := Agency.get_everybody()
	var places := {}
	for who in here:
		places[who] = order.find(who) if who in order else 1000 + here.find(who)
	here.sort_custom(func(a: String, b: String) -> bool: return places[a] < places[b])
	return here


## The same person goes on living in the crowd, and the player is somebody else.
func _continue_as(who: String) -> void:
	if who == _person or not player.is_active():
		return
	if not agency.get_place(who).is_empty():
		walk_as(who) # Left standing somewhere out there.
		return
	if not _is_at_home_base() or not agency.is_at_home(who):
		return
	var place := player.global_position
	var heading := player.get_heading()
	var other := people.find(who)
	var me := people.find(_person)
	if other and other.visible:
		player.global_position = other.global_position
	if me:
		me.take_place(people.to_local(place))
	_person = who
	player.who = who
	player.is_hurt = agency.is_hurt(who)
	player.glows = agency.is_glowing(who)
	player.enter(player.global_position, Vector3.FORWARD)
	player.set_heading(heading)
	_say("%s%s" % [who, ": has to skip a flight" if player.is_hurt else ""], 2.5)


## The next face in the list on the left: on board, or at the base. Other ships: mission control.
func _next_face(step: int) -> void:
	if hangar.is_open() or _is_wrecked:
		return
	var is_flying := pilot.active and is_instance_valid(vessel)
	var all: Array[String] = []
	if is_flying:
		all = vessel.get_people()
	elif player.is_active() and _is_at_home_base():
		all = _get_people_at_base()
	if all.size() < 2:
		_say("Nobody else is %s. Other ships: %s, or %s, Mission control." % ["on board" if is_flying else "here", Actions.label(&"other_ship"), Actions.label(&"menu")], 3.5)
		return
	var who := all[posmod(all.find(_person) + step, all.size())]
	if is_flying:
		_become(who)
	else:
		_continue_as(who)


## Somebody right in front of the player, as whom he can go on. Empty: nobody.
func _find_person_ahead() -> String:
	const CLOSE := 2.6
	var out := ""
	var nearest := CLOSE
	var spots := {}
	if _is_at_home_base():
		var allowed := Agency.get_everybody()
		for one in people.people:
			if one.visible and one.who in allowed:
				spots[one.who] = one.global_position
	for who in agency.get_standing():
		var place := agency.get_place(who)
		if StringName(place["body"]) == world.get_reference():
			spots[who] = world.get_point(place["latitude"], place["longitude"])
	# When two crew stand together, both hints should refer to the one under the camera.
	if is_instance_valid(_talk_target) and spots.has(_talk_target.who) and _talk_target.global_position.distance_to(player.global_position) < CLOSE:
		return _talk_target.who
	for who: String in spots:
		var way: Vector3 = spots[who] - player.global_position
		if way.length() < nearest and way.length() > 0.01 and way.normalized().dot(player.get_forward()) > 0.45:
			nearest = way.length()
			out = who
	return out


func _go_to_mission(key: Dictionary) -> void:
	if key.has("base"):
		go_to_base()
	elif key.has("person"):
		walk_as(key["person"])
	elif fleet.find(key["vessel"]):
		take_over(fleet.find(key["vessel"]))


## The next ship with somebody on board, wherever it is. What the player leaves goes on as it is.
func _next_crew() -> void:
	var ships := fleet.get_ships().filter(func(ship: Vessel) -> bool: return not ship.crew.is_empty())
	ships.sort_custom(func(a: Vessel, b: Vessel) -> bool: return a.id < b.id)
	var at := ships.find(vessel) if pilot.active else -1
	if ships.is_empty() or ships.size() == 1 and at == 0:
		_say("No other ship has a crew.")
		return
	var next: Vessel = ships[(at + 1) % ships.size()]
	take_over(next)
	_say("%s, with %s" % [next.vessel_name, " and ".join(next.crew)], 3.0)


## The player becomes the pilot of another vessel.
func take_over(other: Vessel, who := "") -> void:
	if pilot.active and other == vessel or other.crew.is_empty():
		return
	_leave()
	is_playing = true
	if fleet.is_on_pad(other):
		_go_to_pad()
	else:
		if other.state == Vessel.State.FLYING:
			world.time_warp = 0.0
		world.follow(other.core)
	other.global_transform = other.core.get_transform(world)
	other.reset_physics_interpolation()
	board(other, who)
	other._see_whether_near()
	_arrive("vessel")


## The player becomes somebody who was left standing somewhere.
func walk_as(who: String) -> void:
	var place := agency.get_place(who)
	if place.is_empty():
		return
	_leave()
	is_playing = true
	agency.pick_up(who)
	_person = who
	_walk_at(place)


func _walk_at(place: Dictionary) -> void:
	player.is_hurt = agency.is_hurt(_person)
	player.glows = agency.is_glowing(_person)
	world.place(StringName(place["body"]), place["latitude"], place["longitude"], 0.0)
	player.who = _person
	player.enter(Vector3.ZERO, Vector3.FORWARD)
	player.set_heading(place["heading"])
	_arrive("relocate")


func _ask_for_player(other: Vessel, words: String) -> void:
	_ask_to_go({"vessel": other.id}, words)


func _ask_to_go(key: Dictionary, words: String) -> void:
	if not is_playing or _question.visible:
		return
	_stop_warp()
	_question.ask(words, [
		["Go there", _go_to_mission.bind(key), ""],
		["Let it happen", func() -> void: pass, ""],
	])


## For the map: what it is, and whether the player can go there.
func _describe_for_map(other: Vessel) -> Dictionary:
	var about := fleet.describe(other)
	if fleet.describe_next(other) != "":
		about += "\n" + fleet.describe_next(other)
	return {
		"about": about[0].to_upper() + about.substr(1),
		"problem": "Nobody is on board." if other.crew.is_empty() else "",
		"can_target": pilot.active and other.state == Vessel.State.FLYING and vessel.target_id != other.id,
	}


# --- Docked ships

func _on_joined(which: Vessel, other_name: String) -> void:
	if which != vessel or not pilot.active:
		return
	pilot.finish_docking(other_name)
	_sound.dock()
	_saves.save_soon(1.0)


## What to do with the ships that are one now.
func _ask_docked() -> void:
	if vessel.core.get_docked_ports().is_empty():
		_say("Nothing is docked here.")
		return
	var answers := []
	var known := {}
	var stuck := "" if vessel.state == Vessel.State.FLYING else "Only in flight."
	for number in vessel.ships:
		var name: String = vessel.ships[number]["name"]
		if number == vessel.id:
			continue
		var port := vessel.get_port_of(number)
		if port != &"":
			known[port] = true
			answers.append(["Undock " + name, _undock.bind(port), stuck])
		answers.append(["Steer " + name, _sit_in.bind(number), "" if vessel.crew.size() > 0 else "Nobody is on board."])
	for port in vessel.core.get_docked_ports():
		if not known.has(StringName(port)):
			answers.append(["Undock at %s" % port, _undock.bind(StringName(port)), stuck])
	for number in vessel.ships:
		var others: int = vessel.crew.size() - vessel.ships[number]["crew"].size()
		if others > 0 and vessel.get_seats_of(number) >= vessel.crew.size():
			answers.append(["Everybody into " + vessel.ships[number]["name"], _gather_in.bind(number), ""])
	answers.append(["Leave it as it is", func() -> void: pass, ""])
	var who := PackedStringArray()
	for number in vessel.ships:
		var people: Array = vessel.ships[number]["crew"]
		who.append("%s: %s" % [vessel.ships[number]["name"], " and ".join(people) if not people.is_empty() else "nobody"])
	_question.ask("%s.\n%s\nAll of it is one ship now. Only the engines of the one in which you sit work." % [fleet.get_title(vessel), "   ".join(who)], answers)


func _gather_in(number: int) -> void:
	for other in vessel.ships:
		if other != number:
			vessel.change_seats(other, number)
	_say("Everybody is in %s." % vessel.ships[number]["name"])


func _undock(port: StringName) -> void:
	var rest := vessel.undock(port)
	if rest == null:
		return
	pilot.autopilot = false
	pilot.guide.set_goal(FlightGuide.Goal.STAY)
	pilot.message = ""
	_sound.separate()
	_say("Undocked. %s flies by itself now." % rest.vessel_name, 3.0)


## The player is always one person. The ship in which this person sits is the one that he steers.
func _become(who: String) -> void:
	if not pilot.active or who == _person or not who in vessel.crew:
		return
	_person = who
	vessel.captain = who
	var number := vessel.get_ship_of(who)
	if number != vessel.id:
		_steer(number)
	else:
		_say("You are %s." % who, 2.0)


## The person of the player walks into another docked ship.
func _move_over(number: int) -> void:
	if pilot.active and vessel.move_person(_person, number) and number != vessel.id:
		_steer(number)


## To a free place on board. Whoever steers takes the controls along into a docked ship.
func _sit_down(who: String, part: StringName) -> void:
	if not pilot.active or not vessel.move_to(who, part):
		return
	var number := vessel.get_ship_of(_person)
	if who == _person and number != vessel.id:
		_steer(number)


## The ship has come apart, and the player sits in the other half.
func _go_along() -> void:
	if not pilot.active or not is_instance_valid(vessel) or _person in vessel.crew:
		return
	var other := fleet.find_crew(_person)
	if other == null or other == vessel:
		return
	var before := vessel.vessel_name
	var goes_on := pilot.autopilot
	take_over(other, _person)
	_say("You are in %s now. %s %s." % [vessel.vessel_name, before, "flies on with its autopilot" if goes_on else "goes its own way"], 5.0)


## In another docked ship: as somebody who is there, or by walking over.
func _sit_in(number: int) -> void:
	var there: Array = vessel.ships[number]["crew"]
	if there.is_empty():
		_move_over(number)
	else:
		_become(there[0])


## If the ship that is steered has changed by itself, for example because the autopilot lands with the lander.
func _see_who_i_am() -> void:
	if not pilot.active or not is_instance_valid(vessel) or vessel.crew.is_empty():
		return
	var here: Array = vessel.ships[vessel.id]["crew"] if vessel.ships.has(vessel.id) else vessel.crew
	if not here.is_empty() and not _person in here:
		_person = here[0]
	vessel.captain = _person


func _steer(number: int) -> void:
	vessel.captain = _person
	vessel.control(number)
	_see_who_i_am()
	pilot.autopilot = false
	pilot.guide.set_goal(FlightGuide.Goal.STAY)
	pilot.message = ""
	_say("You are %s, and steer %s." % [_person, vessel.vessel_name], 3.0)


## As if the last launch had never happened.
func undo_launch() -> void:
	if _before_launch.is_empty():
		return
	var before := _before_launch
	_read(bytes_to_var(var_to_bytes(before)))
	_before_launch = before
	if is_instance_valid(vessel):
		vessel.core.throttle = 0.0
	(tower.get_parent() as Placed).put_right()
	people.gather(true)
	_say("Nothing of it has happened.")


func _on_wakes(which: Vessel) -> void:
	if which == vessel and pilot.active and fleet.is_on_pad(which):
		_before_launch = {}
		_before_launch = bytes_to_var(var_to_bytes(_write()))
	if fleet.is_on_pad(which):
		agency.lift_off()


# --- Time

## One clock for everything. In flight the vessel moves it, on the ground the player may hurry it.
func _update_clock() -> void:
	var fastest := fleet.get_fastest()
	var index := _warp_index
	if pilot.active and is_instance_valid(vessel):
		vessel.most_warp = fastest
		if vessel.state == Vessel.State.FLYING:
			return
		if vessel.state != Vessel.State.RESTING:
			world.time_warp = 1.0
			return
		index = vessel.warp_index
		if index > 0 and is_finite(pilot.guide.waits):
			fastest = minf(fastest, maxf((pilot.guide.waits - 4.0) / 2.0, 1.0)) # Until the moment of the launch.
	elif player.is_active() and Input.get_vector(&"walk_left", &"walk_right", &"walk_forward", &"walk_back") != Vector2.ZERO:
		_warp_index = 0
		_waits_for_morning = false
		index = 0
	if _waits_for_morning:
		index = 6
		_waits_for_morning = world.get_sun_elevation() < 12.0 or world.get_direction(world.system.bodies[0].id).x < 0.0
	world.time_warp = clampf(minf(Vessel.WARPS[index], 1000.0), 1.0, fastest)
	if pilot.active and is_instance_valid(vessel):
		vessel.warp = world.time_warp


func _stop_warp() -> void:
	_warp_index = 0
	_waits_for_morning = false
	if is_instance_valid(vessel):
		vessel.stop_warp()


# --- The launch pad

## A new rocket on the pad. Everything else goes on.
func start_again(in_vessel := true) -> void:
	_leave()
	is_playing = true
	_go_to_pad()
	var places := design.get_crew()
	design.clear_people() # For this launch only.
	_put_on_pad(design)
	design.wish.clear()
	if in_vessel:
		for part_name: StringName in places:
			places[part_name].assign(places[part_name].filter(agency.can_fly))
		vessel.place_crew(places)
	if not _person in vessel.crew:
		_person = vessel.get_people()[0] if not vessel.crew.is_empty() else agency.get_free(_person)
	if in_vessel:
		board()
	else:
		var foot := Vector3(17.0, 0.0, 30.0)
		player.who = _person
		player.is_hurt = false
		player.glows = false
		player.enter(foot, (Vector3(0.0, 0.0, 0.0) - foot).normalized())
	_arrive("pad")


func _go_to_pad() -> void:
	world.time_warp = 1.0
	world.place(&"home", PAD.x, PAD.y, 0.0)
	if not _home_base:
		# BASE is in the local frame of the pad, between the tower and the hall.
		var centre := world.get_place_transform(PAD.x, PAD.y, 0.0, 0.0) * BASE
		_home_base = SurfaceNavigation.Destination.new(&"base", "Home base", &"home", world.get_place(centre))
		_navigation.places[_home_base.id] = _home_base


## Whatever stood there is rolled back into the hall.
func _put_on_pad(what: VesselDesign) -> void:
	for other in fleet.vessels.duplicate():
		if fleet.is_on_pad(other):
			fleet.remove(other)
	var made := _spawn(what)
	made.vessel_name = fleet.get_free_name(what.title)
	made.wish = what.wish.duplicate()
	fleet.add(made)
	made.name_ships()
	if made.aircraft:
		(tower.get_parent() as Placed).put_right()
		tower.set_height(0.0)
		var start := _strip.global_transform * _strip.START
		var clearance := 0.0
		for gear in made.landing_gear:
			var hub: Vector3 = made._place_of(gear) * gear.axle
			clearance = maxf(clearance, gear.TYRE - hub.z)
		made.home = world.get_place(start)
		var axes := _strip.global_basis * Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
		made.put(Transform3D(axes, start + axes.z * (clearance + 0.005)))
	else:
		made.put(world.get_place_transform(PAD.x, PAD.y, _get_height_on_pad(made, what), 0.0))
	_set_vessel(made)
	people.gather.call_deferred()
	_camera.distance = maxf(23.0, made.radius * 3.3) # All of it in the picture.


## The lowest ring lies on the holders; the engine hangs between them.
func _get_height_on_pad(new_vessel: Vessel, what: VesselDesign) -> float:
	var ring := INF
	var lowest := INF
	var crew := 0.0
	for part in what.parts:
		var info := part.get_info()
		lowest = minf(lowest, part.at.origin.y - (0.35 if info.fins else 0.0))
		if not info.goes_on_walls and info.thrust <= 0.0:
			ring = minf(ring, part.at.origin.y)
		if info.is_command and crew == 0.0: # Of a docked lander nobody uses the hatch here.
			crew = part.at.origin.y
	var out := maxf(HOLDERS - ring if is_finite(ring) else 0.0, LOWEST - minf(lowest, new_vessel.lowest.y))
	# Nothing at the side of the rocket may touch the tower.
	var wide := 0.0
	for part in what.parts:
		var info := part.get_info()
		wide = maxf(wide, part.at.origin.z + (info.radius if not info.goes_on_walls else 0.0))
		for point in info.wing_points:
			wide = maxf(wide, (part.at * point).z)
	tower.position.z = maxf(4.05, wide + 1.5)
	tower.set_height(out + crew + 0.42 - tower.position.y)
	return out


# --- Hangar

func enter_hangar() -> void:
	_leave()
	is_playing = true
	_go_to_pad()
	var state := hangar.desk.library_state if drawing else {}
	hangar.open((drawing if drawing else design).duplicate(), agency.get_free(_person), world, state)


## On foot again. What was built stays on the desk, and the rocket on the pad is still the old one.
func _leave_hangar() -> void:
	drawing = hangar.desk.design.duplicate()
	_stand_at_the_door()


## From anywhere, on foot: as the same person if he is at home, otherwise as the next one who can fly.
func go_to_base() -> void:
	_leave()
	is_playing = true
	_person = agency.get_free(_person)
	_go_to_pad()
	_stand_at_the_door()
	_say("You are %s." % _person, 3.0)


func _stand_at_the_door() -> void:
	var on_pad := fleet.get_ships().filter(fleet.is_on_pad)
	_set_vessel(on_pad[0] if not on_pad.is_empty() else null)
	if on_pad.is_empty():
		tower.set_height(0.0)
	(tower.get_parent() as Placed).put_right() # The world has just jumped.
	var door := hangar.global_transform * Vector3(4.0, 0.0, -17.0)
	if not agency.is_at_home(_person):
		_person = agency.get_free()
	player.who = _person
	player.is_hurt = agency.is_hurt(_person)
	player.glows = agency.is_glowing(_person)
	player.enter(door, -hangar.global_basis.z)
	_arrive("hangar exit")


## Only while nothing else is going on: the clock jumps.
func _wait_for_sun(sun: Vector2) -> void:
	for step in 4000:
		var now := world.get_sun_elevation()
		if now > sun.x and now < sun.y and world.get_direction(world.system.bodies[0].id).x > 0.0:
			return
		world.time_days += 0.0003


func _keep_drawing() -> void:
	if hangar.is_open():
		hangar.desk.put_back()
		drawing = hangar.desk.design.duplicate()


func _spawn(what: VesselDesign) -> Vessel:
	var made := what.build()
	made.world = world
	made.design = what.duplicate()
	add_child(made)
	_watch(made)
	return made


## Also a part that has become a ship of its own.
func _watch(made: Vessel) -> void:
	if made.has_meta(&"watched"):
		return
	made.set_meta(&"watched", true)
	made.air_show.incandescence = incandescence
	made.crashed.connect(_on_crashed.bind(made))
	made.thermal_failure.connect(_on_thermal_failure.bind(made))
	made.state_changed.connect(_on_state_changed.bind(made))
	made.wakes.connect(_on_wakes.bind(made))
	made.separated.connect(func() -> void:
		if made == vessel:
			_sound.separate())


## Without a name: the vessel on the pad. `who`: somebody who is on board already.
func board(which: Vessel = null, who := "") -> void:
	if world.air_effect:
		world.air_effect.reset_cloud_history()
	if which == null:
		which = vessel
	if player.is_active():
		player.leave()
	if which.crew.is_empty():
		which.take_in(_person)
	if not _person in which.crew:
		_person = which.get_people()[0]
	if who != "":
		_person = who
		if which.get_ship_of(who) != which.id:
			which.control(which.get_ship_of(who))
	which.captain = _person
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	pilot.take(which)
	_set_vessel(which)
	fleet.set_world_moves(which.state == Vessel.State.FLYING)
	_warp_index = 0
	_camera.make_current()
	_camera.free_orbit = false
	if which.aircraft:
		_camera.yaw = 0.0
		_camera.pitch = -0.19
	elif fleet.is_on_pad(which) and which.design:
		_get_height_on_pad(which, which.design) # The bridge of the tower back to the hatch.
	if not which.aircraft and fleet.is_on_pad(which) and Settings.get_value("game", "launch_view") == 0:
		_look_from_the_crowd()
	_hint.text = ""


func get_out() -> void:
	if vessel.state != Vessel.State.RESTING:
		_say("Only when standing still on the ground.", 3.0)
		return
	pilot.autopilot = false
	pilot.let_go()
	vessel.stop_warp()
	vessel.crew.erase(_person)
	for ship in vessel.ships.values():
		ship["crew"].erase(_person)
	_map.hide()
	var up := world.get_vertical(vessel.global_position)
	var side := vessel.global_basis.z
	side = (side - up * side.dot(up)).normalized() if absf(side.dot(up)) < 0.95 else vessel.global_basis.x
	if fleet.is_on_pad(vessel):
		side = -tower.global_basis.z.rotated(up, 0.6) # Away from the tower.
	var far := 3.2 if vessel.core.has_engines() else 2.0
	player.who = _person
	player.is_hurt = false
	player.glows = false
	player.enter(vessel.to_global(vessel.center_of_mass) + side * far, -side)


func _look_from_the_crowd() -> void:
	(tower.get_parent() as Placed).put_right() # After a jump of the world it would still be where it was.
	_launch_view.start(vessel, people.get_ground)


func _switch_camera() -> void:
	if _launch_view.current:
		_camera.make_current()
	elif not _camera.free_orbit:
		_camera.set_free_orbit(true)
		_say("Free camera · right drag to turn · middle drag to frame")
	else:
		_camera.set_free_orbit(false)
		(tower.get_parent() as Placed).put_right() # The world can move before the crowd's next frame.
		if world.get_reference() == &"home" and vessel.global_position.distance_to(people.global_position) < 5000.0:
			_look_from_the_crowd()
		else:
			_say("Surface camera")


func _show_monument() -> void:
	monument.visible = shows_monument
	monument.process_mode = Node.PROCESS_MODE_INHERIT if shows_monument else Node.PROCESS_MODE_DISABLED # Also not solid.
	people.set_monument(shows_monument)


## Pad, road and hangar stay as they are, whatever happens around them.
func _protect_launch_site() -> void:
	const METRES := 200000.0 * PI / 180.0 # In one degree.
	var at := func(x: float, z: float) -> Vector2: return PAD + Vector2(-z, x / cos(deg_to_rad(PAD.x))) / METRES # -Z is north.
	blast.protect(&"home", PAD, 21.0)
	blast.protect(&"home", at.call(0.0, 100.0), 27.0)
	blast.protect(&"home", at.call(Spectators.MONUMENT.x, Spectators.MONUMENT.z), 4.0)
	for z in range(24, 90, 6):
		blast.protect(&"home", at.call(0.0, float(z)), 7.0)


## Nobody dies. But whoever was on board has had enough for a while.
func _on_thermal_failure(parts: PackedStringArray, injured: Array[String], which: Vessel) -> void:
	for who in injured:
		agency.hurt(who)
	var words := "Thermal failure: %s destroyed." % parts[0].capitalize()
	if parts.size() > 1:
		words = "Thermal failure: %s and %d more destroyed." % [parts[0].capitalize(), parts.size() - 1]
	if which != vessel or not pilot.active:
		if not injured.is_empty() or not which.crew.is_empty():
			_say("%s: %s" % [which.vessel_name, words], 5.0)
		return
	_stop_warp()
	pilot.autopilot = false
	pilot.guide.set_goal(FlightGuide.Goal.STAY)
	pilot.message = ""
	if _person in which.crew:
		_say(words, 5.0)
		return
	# The primary fragment was chosen by surviving seat, not by mass or old root.
	if not which.crew.is_empty():
		_become(which.captain)
		_say("%s Now flying as %s." % [words, _person], 6.0)
		return
	for number in which.companions:
		var other := fleet.find(number)
		if other and other != which and other.state != Vessel.State.DESTROYED and not other.crew.is_empty():
			take_over(other, other.crew[0])
			_say("%s Now flying as %s on %s." % [words, _person, other.vessel_name], 6.0)
			return
	agency.end_mission()
	_go_to_base(_person)
	_say("%s No surviving crew. Back at base." % words, 7.0)


func _on_crashed(speed: float, which: Vessel) -> void:
	if not which.crew.is_empty():
		agency.end_mission()
		for who in which.crew:
			agency.hurt(who)
	if which == vessel and pilot.active:
		_is_wrecked = true
		_crash = "Crashed with %s. %s is hurt, but will be fine. %s: home. %s: back to before the launch." % [
			FlightHud.speed(speed), _person, Actions.label(&"leave_vessel"), Actions.label(&"menu")]


## Time to think about the way home.
func _on_exposed(who: String, ship: Vessel, level: float) -> void:
	if not is_playing:
		return
	var is_here := pilot.active and ship == vessel or player.is_active() and who == _person
	var words := "%s has had %d %% of the radiation that a person can stand." % [who, roundi(level * 100.0)]
	if is_here:
		_stop_warp()
		_say(words, 8.0)
	elif level < Agency.WARNINGS[-1]:
		_say(words, 6.0)
	else:
		_ask_to_go({"vessel": ship.id} if ship else {"person": who}, "%s\n%s" % [words, ship.vessel_name if ship else "On foot"])


## They are at the launch pad already. If the player is one of them, he goes on as somebody who is still on board, or at home.
func _on_overexposed(victims: Array[String], ship: Vessel) -> void:
	if not is_playing:
		return
	var words := "Too much radiation for %s: back at the launch pad, glowing blue, and one flight to skip." % " and ".join(victims)
	if ship and ship.crew.is_empty():
		words += " %s flies on without anybody." % ship.vessel_name if ship.state == Vessel.State.FLYING else " %s stays where it is." % ship.vessel_name
	if not _person in victims:
		_say(words, 8.0)
		return
	_stop_warp()
	if pilot.active and is_instance_valid(vessel) and not vessel.crew.is_empty():
		var here: Array = vessel.ships[vessel.id]["crew"] if vessel.ships.has(vessel.id) else vessel.crew
		_become(here[0] if not here.is_empty() else vessel.crew[0])
		_say("%s You are %s now." % [words, _person], 8.0)
		return
	pilot.autopilot = false
	_go_to_base(_person)
	_saves.save_soon()
	_said_left = 0.0
	_report_words = words
	_report_in = 0.8


## Every landing is worth a save game.
func _on_state_changed(changed: Vessel) -> void:
	if changed != vessel:
		return
	tower.release()
	fleet.set_world_moves(vessel.is_followed and vessel.state == Vessel.State.FLYING)
	if is_playing and changed.state == Vessel.State.RESTING:
		_saves.save_soon(0.5)


func _process(delta: float) -> void:
	$Rain.active = is_playing and not _map.visible and not hangar.is_open()
	$Rain.storms.accelerated = pilot.active and is_instance_valid(vessel) and vessel.is_followed and vessel.warp > 1.0
	if is_playing:
		played += delta
		_update_clock()
	_said_left -= delta
	_go_along()
	_see_who_i_am()
	if _report_words != "" and not _menu.visible:
		_report_in -= delta
		if _report_in < 0.0:
			_question.ask(_report_words, [["Go on", func() -> void: pass, ""]])
			_report_words = ""
	if _launch_view.current and pilot.active and (_launch_view.has_seen_enough() or world.get_reference() != &"home" or _launch_view.global_position.length() > 6000.0):
		_camera.make_current()
	_update_words()
	if player.is_active() and _is_at_home_base() and is_playing and not _map.visible:
		_people_panel.show_people(_get_people_at_base(), _person, agency)
	else:
		_people_panel.hide()
	_update_music()
	_hud.hides_target = _map.visible
	_hud.is_covered = _map.is_planning()
	_update_navigation()
	var dark := Night.darkness(world) if world.get_reference() == &"home" else 0.0
	world.lamplight = 0.35 if hangar.is_open() else 0.0
	preload("res://world/residents/glow.gd").darkness = dark
	hangar.dim(0.0 if hangar.is_open() else dark)
	if tower.is_visible_in_tree():
		tower.shine(dark)
	for crowd: Crowd in [people, villagers]:
		crowd.has_player = player.is_active() and world.get_reference() == &"home"
		crowd.away = _person if player.is_active() else ""
		if crowd.has_player:
			crowd.player_place = crowd.to_local(player.global_position)
	_greet_village(delta)


## Only the active player discovers villages. The map camera and unattended ships do not.
func _greet_village(delta: float) -> void:
	if not is_playing or _map.visible or _menu.visible or hangar.is_open() or world.get_reference() != Villages.BODY:
		return
	if player.is_active():
		var near := villages.find_near(player.global_position, discovery_walking_radius)
		if near:
			var number: int = villages.near.find_key(near)
			if number != _village:
				_village = number
				if not _discover_village(number):
					_say(near.title, 4.0) # Keep the usual welcome on a return visit.
		elif _village >= 0 and not villages.find_near(player.global_position, discovery_walking_radius + 60.0):
			_village = -1
		return
	_village = -1
	if not pilot.active or not is_instance_valid(vessel) or _is_wrecked or vessel.is_resting:
		return
	var height: float = vessel.instruments.get("ground_height", INF)
	if height < 0.0 or height >= discovery_max_height:
		return
	_discovery_wait -= delta
	if _discovery_wait > 0.0:
		return
	_discovery_wait = 0.1
	# Low flight uses Godot physics (TOUCHING) even when well clear of the ground.
	if vessel.state != Vessel.State.FLYING and (vessel.wheels_down > 0 or not vessel.is_in_air()):
		return
	for number in villages.below(_navigation_position(), discovery_flight_radius):
		_discover_village(number)


func _discover_village(number: int) -> bool:
	var entry: Dictionary = villages.entries[number]
	var centre := Vector2(entry["latitude"], entry["longitude"])
	var found := _navigation.discover(Villages.BODY, entry["seed"], villages.get_title(number), centre)
	if not found:
		return false
	_destinations.refresh_discoveries()
	_say("Discovered: %s  ·  %s: Destinations" % [found.title, Actions.label(&"destinations")], 4.0)
	_saves.save_soon()
	return true


func _navigation_position() -> Vector3:
	return player.global_position if player.is_active() else vessel.to_global(vessel.center_of_mass)


func _current_destination() -> SurfaceNavigation.Destination:
	if player.is_active():
		return _foot_destination
	return vessel.surface_destination if pilot.active and is_instance_valid(vessel) and not _is_wrecked else null


func _select_destination(selected: SurfaceNavigation.Destination) -> void:
	if player.is_active():
		_foot_destination = selected
	elif pilot.active and is_instance_valid(vessel) and not _is_wrecked:
		vessel.surface_destination = selected
	else:
		return
	if not selected:
		_say("Destination cleared")
	elif selected.body != world.get_reference():
		for body in world.system.bodies:
			if body.id == selected.body:
				_say("%s selected. Surface guidance resumes at %s." % [selected.title, body.display_name])
				break
	_update_navigation()
	_saves.save_soon()


func _remove_destination(item: SurfaceNavigation.Destination) -> void:
	_map.forget_place(item)
	if _foot_destination == item:
		_foot_destination = null
	for ship in fleet.vessels:
		if ship.surface_destination == item:
			ship.surface_destination = null
	_update_navigation()


func _show_destination_on_map(item: SurfaceNavigation.Destination) -> void:
	if not _map.visible:
		_toggle_map()
	_map.show_place(item)


func _update_navigation() -> void:
	var selected: SurfaceNavigation.Destination
	if is_playing and not (_menu.visible or hangar.is_open() or _is_wrecked):
		selected = _current_destination()
	_map.can_navigate = is_playing and not _is_wrecked and (player.is_active() or pilot.active)
	_map.active_destination = selected
	if _map.visible:
		selected = null
	if _destinations.visible and (_is_wrecked or _question.visible or _menu.visible or Actions.active_set != Actions.Set.NAVIGATION):
		_destinations.close()
	_navigation.guide(world, _navigation_position() if selected else Vector3.ZERO, selected)
	_hud.surface_direction = _navigation.direction


func _can_talk() -> bool:
	return is_playing and player.is_active() and not player.is_tumbling() and player.camera.current \
		and not (_map.visible or _menu.visible or _question.visible or hangar.is_open())


## Ray tests belong in the physics step. Recheck the view on every press.
func _physics_process(_delta: float) -> void:
	_talk_target = _find_listener() if _can_talk() else null
	if _talk_requested and _talk_target:
		_talk_target.crowd.away = _person
		_talk_target.talk_to(player)
	_talk_requested = false


func _find_listener() -> Spectator:
	var camera := player.camera
	var eye := camera.global_position
	var forward := -camera.global_basis.z
	var feet := player.global_position
	var face := feet + player.up_direction * player.eye_height
	var aim_end := eye + forward * (eye.distance_to(feet) + TALK_REACH + 2.0)
	var space := player.get_world_3d().direct_space_state
	var best: Spectator
	var best_angle := INF
	for crowd: Crowd in [people, villagers, agency.waiting]:
		if not crowd.is_visible_in_tree():
			continue
		for person in crowd.people:
			if person.who == _person or not person.visible:
				continue
			var at := person.global_position
			if feet.distance_squared_to(at) > TALK_REACH * TALK_REACH or forward.dot(at - feet) <= 0.0 or not person.can_talk():
				continue
			# Aim anywhere from the torso to the head. At equal aim prefer the nearer person.
			var up := person.global_basis.y
			var pair := Geometry3D.get_closest_points_between_segments(eye, aim_end, at + up * 0.45, at + up * 1.35)
			var distance := eye.distance_to(pair[1])
			var miss := pair[0].distance_to(pair[1])
			if miss > 0.32 + distance * 0.025:
				continue
			var angle := miss / maxf(distance, 0.01) + distance * 0.0001
			if angle >= best_angle:
				continue
			var ray := PhysicsRayQueryParameters3D.create(eye, pair[1], 0xFFFFFFFF, [player.get_rid()])
			if not space.intersect_ray(ray).is_empty():
				continue
			ray.from = face
			if not space.intersect_ray(ray).is_empty():
				continue
			best = person
			best_angle = angle
	return best


func _update_words() -> void:
	var s := MenuLook.get_scale(get_viewport())
	_hint.add_theme_font_size_override("font_size", int(22.0 * s))
	_hint.offset_top = -90.0 * s
	_hint.offset_bottom = -58.0 * s
	_hud.message = _said if _said_left > 0.0 else _crash
	if _hud.message == "" and pilot.active and can_finish():
		_hud.message = "Back on Earth! %s: finish the mission. %s: get out." % [Actions.label(&"finish_mission"), Actions.label(&"leave_vessel")]
	_hint.text = ""
	_hud.only_words = _launch_view.current and pilot.active
	if is_playing and _hud.only_words and not _map.visible and not _is_wrecked:
		_hint.text = "%s: look at the rocket   %s: autopilot" % [Actions.label(&"switch_camera"), Actions.label(&"autopilot")]
	if not is_playing or pilot.active:
		return
	if _said_left > 0.0:
		_hint.text = _said
	elif world.time_warp > 1.0:
		_hint.text = "Waiting for morning ..." if _waits_for_morning else "Time x%d" % roundi(world.time_warp)
	elif player.is_active():
		var ship := _find_boardable()
		var ahead := _find_person_ahead()
		if ahead != "":
			_hint.text = "%s: continue as %s" % [Actions.label(&"use"), ahead]
		elif hangar.is_near(player.global_position):
			_hint.text = "%s: build a rocket" % Actions.label(&"use")
		elif ship and agency.is_hurt(_person):
			_hint.text = "%s has to skip a flight. %s: continue as somebody else" % [_person, Actions.label(&"next_ship")]
		elif ship and ship.crew.size() >= ship.get_seats():
			_hint.text = "%s is on board" % " and ".join(ship.crew)
		elif ship:
			_hint.text = "%s: get in" % Actions.label(&"use")
		if _hint.text == "" and people.has_player:
			_hint.text = people.get_name_near(people.player_place)
		if _hint.text == "" and world.get_reference() in FlightGuide.SMALL_MOONS:
			_hint.text = "%s: hop   Run + %s: long leap" % [Actions.label(&"jump"), Actions.label(&"jump")]
		if can_finish():
			_hint.text += ("   " if _hint.text != "" else "") + "%s: finish the mission" % Actions.label(&"finish_mission")
	if _can_talk() and is_instance_valid(_talk_target) and _talk_target.can_talk():
		_hint.text += ("   " if _hint.text != "" else "") + "%s: Talk" % Actions.label(&"talk")
		if not _talk_target.given_name.is_empty():
			_hint.text += " to " + _talk_target.given_name


## Quietly in space. In the air the engines and the wind are enough.
func _update_music() -> void:
	if is_playing:
		var in_space: bool = pilot.active and is_instance_valid(vessel) and vessel.state == Vessel.State.FLYING \
				and vessel.instruments["height"] > vessel._top_of_air() and vessel.instruments["ground_height"] > 5000.0
		Sound.play_music(&"space" if in_space else &"")


## Reachable from the ground below.
func _door(ship: Vessel) -> Vector3:
	var middle := ship.to_global(ship.center_of_mass)
	var up := world.get_vertical(middle)
	return middle + up * (player.global_position - middle).dot(up)


func _unhandled_input(event: InputEvent) -> void:
	if not is_playing or _destinations.visible:
		return
	if event.is_action_pressed(&"menu"):
		get_viewport().set_input_as_handled()
		pause()
	elif event.is_action_pressed(&"quick_save"):
		var problem := _why_not_save()
		if problem == "" and _saves.save(FlightSaves.QUICK, FlightSaves.take_picture(get_viewport())) != OK:
			problem = "The game could not be saved."
		_say("Saved" if problem == "" else problem)
	elif event.is_action_pressed(&"quick_load"):
		load_game(FlightSaves.QUICK)
	elif event.is_action_pressed(&"time_faster") and not pilot.active:
		_warp_index = mini(_warp_index + 1, 6)
	elif event.is_action_pressed(&"time_slower") and not pilot.active:
		_warp_index = maxi(_warp_index - 1, 0)
	elif event.is_action_pressed(&"map"):
		_toggle_map()
	elif hangar.is_open():
		return
	elif event.is_action_pressed(&"destinations") and not (_map.is_planning() or _menu.visible or _question.visible or _is_wrecked):
		if player.is_active() or (pilot.active and is_instance_valid(vessel)):
			_destinations.open(_current_destination(), pause_on_navigation)
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"home_base") and not _map.visible and not _menu.visible:
		_select_destination(null if _current_destination() == _home_base else _home_base)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"talk") and _can_talk():
		_talk_requested = true
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"use") and player.is_active():
		var ship := _find_boardable()
		var ahead := _find_person_ahead()
		if ahead != "":
			_continue_as(ahead)
		elif hangar.is_near(player.global_position):
			enter_hangar()
		elif ship and agency.is_hurt(_person):
			_say("%s has to skip a flight." % _person)
		elif ship and ship.crew.is_empty():
			board(ship)
			_saves.save_soon()
		elif ship and ship.take_in(_person):
			board(ship, _person)
			_saves.save_soon()
	elif event.is_action_pressed(&"switch_camera") and pilot.active and not _map.visible:
		_switch_camera()
	elif event.is_action_pressed(&"finish_mission") and can_finish():
		finish_mission()
	elif event.is_action_pressed(&"other_ship"):
		_next_crew()
	elif event.is_action_pressed(&"next_ship"):
		_next_face(1)
	elif event.is_action_pressed(&"last_ship"):
		_next_face(-1)
	elif event.is_action_pressed(&"leave_vessel") and pilot.active:
		if _is_wrecked:
			_limp_home()
		else:
			get_out()
	elif event.is_action_pressed(&"undock") and pilot.active:
		_ask_docked()


func _toggle_map() -> void:
	_map.toggle()
	if player.is_active():
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if _map.visible else Input.MOUSE_MODE_CAPTURED
	if hangar.is_open():
		hangar.screen.visible = not _map.visible


## A vessel that stands beside the astronaut.
func _find_boardable() -> Vessel:
	var out: Vessel = null
	var nearest := 12.0
	for ship in fleet.get_ships():
		if ship.state == Vessel.State.RESTING:
			var away := player.global_position.distance_to(_door(ship))
			if away < nearest:
				nearest = away
				out = ship
	return out


## An answer to a key, for a moment.
func _say(text: String, seconds := 2.0) -> void:
	_said = text
	_said_left = seconds


# --- Saving

func _write() -> Dictionary:
	var is_lost := pilot.active and (not is_instance_valid(vessel) or vessel.state == Vessel.State.DESTROYED)
	var out := {
		"mode": "foot" if player.is_active() else ("hangar" if hangar.is_open() else ("base" if is_lost else "vessel")),
		"person": _person,
		"standing": agency.write(),
		"radiation": agency.write_doses(),
		"hurt": agency.write_hurt(),
		"vessels": fleet.write(),
		"navigation": _navigation.write(),
		"foot_destination": String(_foot_destination.id) if _foot_destination else "",
		"changes": world.get_changes(),
		"design": design.to_dictionary(),
		"time_days": world.time_days,
		"played": played,
	}
	if not _saves.settlement_key.is_empty():
		out["settlement_key"] = _saves.settlement_key
		out["residents"] = villagers.write_residents()
	if pilot.active and not is_lost:
		out["current"] = vessel.id
		for saved: Dictionary in out["vessels"]:
			if saved["id"] == vessel.id:
				saved["pilot"] = pilot.write()
	var parked := hangar.desk.bench
	if hangar.is_open():
		var workspace := hangar.desk.workspace()
		out["drawing"] = workspace.design
		parked = workspace.bench
	elif drawing:
		out["drawing"] = drawing.to_dictionary()
	if out.has("drawing"):
		out["library_state"] = hangar.desk.library_state.duplicate()
	if not parked.is_empty():
		out["workbench"] = parked.duplicate()
	if player.is_active():
		out["player"] = _get_foot_place()
	if not _before_launch.is_empty():
		out["before_launch"] = _before_launch
	return out


func _read(data: Dictionary) -> void:
	if data.is_empty():
		return
	if world.air_effect:
		world.air_effect.reset_cloud_history()
	is_playing = true
	_empty_world()
	if not _saves.settlement_key.is_empty():
		villagers.read_residents(data.get("residents", {}))
	_navigation.read(data.get("navigation", {}))
	_foot_destination = _navigation.places.get(StringName(data.get("foot_destination", "")))
	played = data.get("played", 0.0)
	world.time_warp = 1.0
	world.time_days = data["time_days"]
	world.set_changes(data.get("changes", {}))
	if data.get("workbench") is Array:
		hangar.desk.read_bench(data.workbench)
	hangar.desk.library_state = data.library_state.duplicate() if data.get("library_state") is Dictionary else {}
	drawing = VesselDesign.from_dictionary(data["drawing"]) if data.has("drawing") else null
	var saved_design := VesselDesign.from_dictionary(data["design"])
	if saved_design:
		design = saved_design
	agency.read(data.get("standing", {}))
	agency.read_doses(data.get("radiation", {}))
	agency.read_hurt(data.get("hurt", {}))
	_person = data.get("person", "Lin")
	for saved: Dictionary in data["vessels"]:
		var blueprint := VesselDesign.from_dictionary(saved["design"])
		if blueprint:
			var made := _spawn(blueprint)
			made.read(saved)
			made.surface_destination = _navigation.places.get(StringName(saved.get("surface_destination", "")))
			fleet.add(made)
	_before_launch = data.get("before_launch", {})
	var current := fleet.find(int(data.get("current", -1)))
	match data["mode"]:
		"foot":
			_walk_at(data["player"])
			var close := _find_boardable()
			if close:
				_set_vessel(close)
		"vessel" when current != null:
			var is_new := current.crew.is_empty()
			current.crew = [_person] if is_new else current.crew
			take_over(current)
		"base":
			_go_to_base(_person)
		_:
			enter_hangar()
	if _arrival and _arrival.visible:
		_arrival.timings.reason = "restore"


## Before there was more than one vessel.
func _upgrade(old: Dictionary) -> Dictionary:
	var out := old.duplicate(true)
	out["mode"] = "hangar" if old.get("in_hangar", false) else ("vessel" if old.get("in_vessel", false) else "foot")
	if out["mode"] == "foot" and not old.has("player"):
		out["mode"] = "hangar"
	out["person"] = "Lin"
	out["vessels"] = []
	if old.has("vessel"):
		var saved: Dictionary = out["vessel"]
		if not old.has("design"):
			# A name-only save predates the stock brake chutes.
			var known := ReadyMade.get_design(StringName(saved["name"]), false)
			out["design"] = (known if known else ReadyMade.get_design(&"Sparrow")).to_dictionary()
		saved["design"] = out["design"]
		saved["id"] = 1
		saved["crew"] = ["Lin"] if out["mode"] == "vessel" else []
		saved["pilot"] = {"guide": old.get("guide", {})}
		out["vessels"].append(saved)
		out["current"] = 1
	elif not old.has("design"):
		out["design"] = ReadyMade.get_design(&"Sparrow").to_dictionary()
	return out
