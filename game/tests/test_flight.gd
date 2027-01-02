extends TestCase
## The rocket on the pad, its flight and the way home, in the scene of the game.

var scene: Node
var world: IgnWorldView
var player: Walker
var vessel: Vessel:
	get:
		return scene.vessel


func before() -> void:
	scene = preload("res://world/first_flight.tscn").instantiate()
	world = scene.get_node("World")
	world.pixels_per_cell = 30.0 # Coarse far away: faster tests.
	player = scene.get_node("Player")
	tree.root.add_child(scene)


func after() -> void:
	Engine.time_scale = 1.0
	if player.is_active():
		player.leave()
	scene.free()
	Actions.activate(Actions.Set.MAP)


func _wait_until(condition: Callable, frames: int, what: String) -> void:
	for i in frames:
		if condition.call():
			break
		await tree.physics_frame
	check(condition.call(), what)


func _is(state: Vessel.State) -> Callable:
	return func() -> bool: return vessel.state == state


## Flies with the pilot in fixed steps, much faster than in the game.
func _fly_until(condition: Callable, steps: int, what: String) -> void:
	for i in steps:
		if condition.call() or vessel.state != Vessel.State.FLYING:
			break
		scene.pilot._process(0.05)
		vessel._process(0.05)
	check(condition.call(), "%s (height %.0f m, %.0f m/s, %s)" % [what, vessel.instruments["height"], vessel.instruments["surface_speed"], scene.pilot.guide.text])


func _launch() -> void:
	scene.board()
	scene.pilot.autopilot = true
	Engine.time_scale = 4.0
	await _wait_until(_is(Vessel.State.FLYING), 1200, "leaves the pad")
	Engine.time_scale = 1.0
	vessel.set_process(false)
	scene.pilot.set_process(false)


func test_atmospheric_wind_loop() -> void:
	var sound: VesselSound = scene._sound
	var stream := sound._wind.stream as AudioStreamWAV
	check(stream != sound._engine.stream, "wind does not share engine rumble")
	check_equal(sound._wind.pitch_scale, 1.0, "native wind speed")
	check_equal(stream.loop_mode, AudioStreamWAV.LOOP_FORWARD, "continuous wind")
	check_near(stream.get_length(), 30.0, 0.001, "long wind recording")
	check_equal(stream.loop_end, stream.mix_rate * 30, "whole period, not a clipped tail")
	vessel.instruments.air_pressure = 9000.0
	sound._process(0.03)
	var rising := sound._wind.volume_db
	sound._process(0.03)
	check(sound._wind.playing and sound._wind.volume_db > rising, "pressure fades wind in")
	vessel.instruments.air_pressure = 0.0
	vessel.air_show.heat = 0.6
	sound._process(0.1)
	check(sound._wind.playing, "entry heating sustains the wind")
	vessel.air_show.heat = 0.0
	for frame in 40:
		sound._process(0.03)
	check(not sound._wind.playing, "wind fades to silence in vacuum")


func test_rocket_is_described_by_its_scene() -> void:
	check_equal(vessel.state, Vessel.State.RESTING, "stands on the pad")
	check_equal(vessel.core.get_part_names().size(), vessel.find_children("*", "RocketPart", true, false).size(), "every part of the scene")
	check_near(vessel.core.get_mass(), 6700.0, 700.0, "mass with fuel")
	var stages := vessel.core.get_stages()
	var speed := 0.0
	for stage: Dictionary in stages:
		speed += stage["speed_change"]
	check(speed > 3000.0, "enough for an orbit: %.0f m/s" % speed)
	var up := world.get_vertical(vessel.global_position)
	check(vessel.global_basis.y.dot(up) > 0.9999, "upright")
	check_near(vessel.core.get_instruments(world)["surface_speed"], 0.0, 1.0e-3, "at rest on the turning ground")


func test_boarding_and_leaving() -> void:
	check(player.is_active(), "begins on foot")
	scene.board()
	check(not player.is_active() and scene.pilot.active, "in the rocket")
	scene.get_out()
	check(player.is_active() and not scene.pilot.active, "on foot again")
	var up := world.get_vertical(vessel.global_position)
	var beside := player.global_position - vessel.global_position
	check((beside - up * beside.dot(up)).length() > 1.5, "beside the rocket, not in it")


func test_physics_hands_over_without_a_jump() -> void:
	scene.board()
	await _wait_until(func() -> bool: return world.is_solid_near(vessel) or vessel.state == Vessel.State.RESTING, 600, "solid ground")
	vessel.core.throttle = 1.0
	vessel.activate_stage()
	await _wait_until(func() -> bool: return vessel._height() > Vessel.LEAVE_GROUND - 12.0, 1200, "climbs")
	var place := vessel.core.get_instruments(world)
	var before_height: float = place["height"]
	var before_speed: float = place["surface_speed"]
	await _wait_until(_is(Vessel.State.FLYING), 300, "leaves Godot's physics")
	await tree.process_frame
	await tree.process_frame
	var after_: Dictionary = vessel.core.get_instruments(world)
	check(after_["surface_speed"] > before_speed and after_["surface_speed"] < before_speed + 12.0, "speed goes on")
	check(after_["height"] - before_height > 5.0 and after_["height"] - before_height < 40.0, "height goes on")
	check(vessel.global_position.length() < 20.0, "the world goes along")
	check(scene._smoke._smoke.local_coords and scene._smoke._smoke.global_position.distance_to(vessel.global_position) > 60.0, "the dust stays on the ground")


func test_a73b_capsule_heating_and_cooling() -> void:
	var design := VesselDesign.new()
	design.add(&"capsule", -1, Transform3D.IDENTITY)
	design.attach(&"heat_shield", &"Top", 0, &"Bottom")
	var capsule := design.parts[0].name
	var shield := design.parts[1].name
	var ship := design.build()
	tree.root.add_child(ship)
	var core := ship.core
	var start := core.write()
	start.reference = 1
	start.place = [0.0, 212000.0, 0.0]
	start.velocity = [0.0, -1550.0, 0.0]
	start.turn = [1.0, 0.0, 0.0, 0.0]
	core.read(start)
	ship._update_shape()
	await _wait_until(core.is_shape_ready, 600, "capsule wind table")
	var initial := core.get_part_state(capsule)
	var protection := core.get_part_state(shield)
	check(protection.failure_temperature > initial.failure_temperature and protection.emissivity > initial.emissivity, "shield material from editor")
	check(core.fly(world, 1.0), "shield first")
	var covered := core.get_part_state(capsule)
	var hot := core.get_part_state(shield)
	check(hot.temperature > protection.temperature + 1.0, "shield takes the heat")
	check(covered.temperature < initial.temperature + 0.5, "no heat through the shield")
	var saved := core.write()
	start.turn = [0.0, 1.0, 0.0, 0.0]
	core.read(start)
	ship._update_shape()
	await _wait_until(core.is_shape_ready, 600, "nose first wind table")
	check(core.fly(world, 1.0), "nose first")
	var exposed := core.get_part_state(capsule)
	check(exposed.temperature > covered.temperature + 1.0, "reversing exposes the capsule")
	core.read(JSON.parse_string(JSON.stringify(saved, "", false, true)))
	check_near(core.get_part_state(shield).temperature, hot.temperature, 0.001, "save restores current heat")
	saved.place = [260000.0, 0.0, 0.0]
	saved.velocity = [0.0, 0.0, -1228.5]
	saved.parts[0].temperature = initial.failure_temperature + 10.0
	saved.parts[0].failure_temperature = 1.0
	core.read(saved)
	check(core.get_part_state(capsule).overheated, "above threshold, intact")
	check_equal(core.get_part_state(capsule).failure_temperature, initial.failure_temperature, "save cannot override editor material")
	var quiet := core.copy()
	check(core.coast(world, 1200.0), "warped coast")
	check_equal(quiet.drift(world, quiet.get_time() + 1200.0, false), IgnVessel.FLIES, "unwatched orbit")
	for one: IgnVessel in [core, quiet]:
		var cooled := one.get_part_state(capsule)
		check(not cooled.overheated and cooled.temperature > 200.0, "radiates during warp without overshoot")
		check_equal(one.get_part_names().size(), 2, "no thermal destruction yet")
	ship.free()


func test_a73d_part_inspection() -> void:
	scene.board()
	scene._camera.make_current()
	var hud: FlightHud = scene._hud
	hud.only_words = false
	hud._process(0.0)
	var display := vessel.air_show
	var part := vessel.get_part(&"LowerTank")
	var center := part.to_global(Vector3.UP * part.height * 0.5)
	var across := part.global_basis.z * 4.0
	check_equal(display.pick(center + across, center - across), part, "visible mesh of tank")
	check(display.pick(center + across, center + across * 2.0) == null, "miss")
	var top := vessel.get_part(&"Capsule")
	var axis := top.global_basis.y
	var nose := top.to_global(Vector3(0.2, 4.0, 0.0))
	var hit := display.pick(nose, nose - axis * 20.0)
	check(hit and hit != part and hit != vessel.get_part(&"HeatShield"), "first visible skin hides lower parts")
	var camera: Camera3D = scene._camera
	camera.global_position = center + across
	camera.look_at(center, part.global_basis.y)
	var mouse := camera.unproject_position(center)
	Input.action_press(&"map_focus_next")
	hud._update_inspection(0.1, mouse)
	check(hud._part_info.is_empty(), "no flicker when crossing parts")
	hud._update_inspection(0.16, mouse)
	Input.action_release(&"map_focus_next")
	check_equal(display._inspected, part, "part highlighted")
	if hud._part_info.is_empty():
		return
	var state := vessel.core.get_part_state(part.name)
	check_near(hud._part_info.mass, part.dry_mass + state.fuel + state.gas, 0.01, "current wet mass")
	check_equal(hud._part_info.temperature, state.temperature, "actual temperature")
	check_equal(hud._part_info.failure_temperature, state.failure_temperature, "threshold")
	check(FlightHud._thermal_colour(0.1).g > FlightHud._thermal_colour(0.95).g, "risk colour")
	hud._update_inspection(0.0, mouse)
	check(display._inspected == null and hud._part_info.is_empty(), "released Tab clears highlight and tooltip")
	check(not display._skins[part].applied, "cold paint restored")
	hud.hides_target = true
	check(not hud._can_inspect(), "map keeps Tab")


func test_a73d_hot_stage_on_pad() -> void:
	_check_hot_stage(false)


func test_a73d_hot_stage_in_orbit() -> void:
	_check_hot_stage(true)


func _check_hot_stage(in_orbit: bool) -> void:
	scene.board()
	var part := vessel.get_part(&"LowerTank")
	var top := vessel.get_part(&"Capsule")
	var display := vessel.air_show
	var snapshot := vessel.write()
	if in_orbit:
		snapshot.state = "flying"
		snapshot.reference = 1
		snapshot.place = [260000.0, 0.0, 0.0]
		snapshot.velocity = [0.0, 0.0, -1228.5]
	for item: Dictionary in snapshot.parts:
		if item.name == "LowerTank":
			item.temperature = 500.0
	vessel.read(snapshot)
	vessel._process(0.0)
	check(display._skins[part].applied and not display._skins[top].applied, "one hot part, not a vessel-wide glow")
	var before := part.global_position
	display.inspect(part)
	vessel.activate_stage()
	vessel.activate_stage()
	check(not display._skins.has(part) and display._inspected == null, "selection cleared when stage drops")
	var stage: Vessel = scene.fleet.get_stages()[0]
	stage._process(0.0)
	check(part.global_position.distance_to(before) < 0.01, "no jump after separation")
	check(stage.air_show._skins[part].applied and not stage.air_show._skins[part].picked, "heat follows stage without highlight")


func test_a73d_shield_effects() -> void:
	for kind: StringName in [&"heat_shield", &"heat_shield_wide"]:
		var design := VesselDesign.new()
		design.add(&"capsule" if kind == &"heat_shield" else &"capsule_three", -1, Transform3D.IDENTITY)
		design.attach(kind, &"Top", 0, &"Bottom")
		scene.design = design
		scene.start_again()
		var shield := vessel.get_part(design.parts[1].name)
		var capsule := vessel.get_part(design.parts[0].name)
		var display := vessel.air_show
		var snapshot := vessel.write()
		snapshot.state = "flying"
		snapshot.reference = 1
		snapshot.place = [0.0, 212000.0, 0.0]
		snapshot.velocity = [0.0, -1550.0, 0.0]
		snapshot.turn = [1.0, 0.0, 0.0, 0.0]
		vessel.read(snapshot)
		await _wait_until(vessel.core.is_shape_ready, 600, "wind ready")
		var before := vessel.core.get_mass()
		vessel._process(0.25)
		var hot := vessel.core.get_part_state(shield.name)
		var skin := display._skins[shield]
		check(hot.scorch > 0.0 and hot.aero_flux > 3000.0, "direct exposure marks shield")
		check(skin.applied and skin.sparks and skin.sparks.emitting, "hot rim and particles")
		check(not display._skins[capsule].sparks, "no generic nose sparks")
		check_near(vessel.core.get_mass(), before, 0.001, "no ablator consumption")
		var saved: Dictionary = JSON.parse_string(JSON.stringify(vessel.write(), "", false, true))
		saved.place = [260000.0, 0.0, 0.0]
		saved.velocity = [0.0, 0.0, -1228.5]
		saved.parts[1].temperature = 520.0
		vessel.read(saved)
		vessel._process(0.02)
		skin = display._skins[shield]
		check(skin.applied and not skin.sparks, "vacuum glow without ablation")
		check(Vector3(skin.material.get_shader_parameter(&"stored_glow")).x > 0.1, "exaggerated heat ramp")
		check_equal(skin.material.get_shader_parameter(&"ablation"), 0.0, "no active rim in vacuum")
		display.inspect(shield)
		display.inspect(null)
		check(skin.applied, "dismissing tooltip preserves hot skin")
		check(vessel.core.coast(world, 10000.0), "long cooling coast")
		vessel._process(0.0)
		check_near(vessel.core.get_part_state(shield.name).scorch, hot.scorch, 0.00001, "char persists after reload and cooling")
		check(skin.applied and skin.material.get_shader_parameter(&"stored_glow") == Vector3.ZERO, "cooled char, no glow")


func test_guide_flies_to_orbit_and_home() -> void:
	await _launch()
	var orbit := func() -> bool: return vessel.instruments["periapsis"] > vessel._top_of_air()
	_fly_until(orbit, 12000, "reaches an orbit")
	check(not vessel.has_part(&"MainEngine"), "the lower stage has fallen off")
	check(tree.get_nodes_in_group(&"debris").size() == 1, "and flies on by itself")

	# Saved and loaded here, everything is as before.
	var height: float = vessel.instruments["height"]
	var fuel: float = vessel.instruments["fuel"]
	var saved: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	scene.start_again()
	check_equal(vessel.core.get_part_names().size(), 13, "a new rocket")
	scene._read(saved)
	vessel.set_process(false)
	scene.pilot.set_process(false)
	vessel._process(0.0)
	check_equal(vessel.state, Vessel.State.FLYING, "in flight after loading")
	check_near(vessel.instruments["height"], height, 0.01, "same height")
	check_near(vessel.instruments["fuel"], fuel, 1.0e-6, "same fuel")
	check(orbit.call(), "same orbit")

	scene.pilot.autopilot = true
	scene.pilot.guide.return_home()
	_fly_until(func() -> bool: return vessel.core.get_part_names().size() == 3, 20000, "only the capsule is left")
	await _wait_until(vessel.core.is_shape_ready, 600, "new shape for the air")
	var expected: Dictionary = vessel.core.get_landing(world)
	check(expected["lands"], "comes down")
	# A second descent from the same position, speed and attitude, without a shield.
	var bare_design := VesselDesign.new()
	bare_design.add(&"capsule", -1, Transform3D.IDENTITY)
	bare_design.attach(&"chute", &"Bottom", 0, &"Top")
	var bare := bare_design.build()
	tree.root.add_child(bare)
	var entry := vessel.core.write()
	entry.parts = entry.parts.filter(func(p: Dictionary) -> bool: return p.name != "HeatShield")
	entry.parts[1].name = bare_design.parts[1].name
	bare.core.read(entry)
	bare._update_shape()
	await _wait_until(bare.core.is_shape_ready, 600, "unshielded wind table")
	var bare_peak := 0.0
	for tick in 1200:
		if not bare.core.fly(world, 0.5):
			break
		var t: float = bare.core.get_part_state(&"Capsule").temperature
		bare_peak = maxf(bare_peak, t)
		if t < bare_peak - 20.0 and bare_peak > 310.0:
			break
	check(bare_peak >= bare.core.get_part_state(&"Capsule").failure_temperature, "unprotected return overheats: %.1f K" % bare_peak)
	bare.free()
	var peaks := {"shield": 0.0, "capsule": 0.0}
	var returning := func() -> bool:
		peaks.shield = maxf(peaks.shield, vessel.core.get_part_state(&"HeatShield").temperature)
		peaks.capsule = maxf(peaks.capsule, vessel.core.get_part_state(&"Capsule").temperature)
		return vessel.state == Vessel.State.TOUCHING
	_fly_until(returning, 20000, "comes near the ground")
	check(peaks.shield > peaks.capsule and peaks.shield > 300.0, "heat shield gets hotter than capsule")
	check(peaks.shield < vessel.core.get_part_state(&"HeatShield").failure_temperature, "shield within rating")
	check(peaks.capsule < vessel.core.get_part_state(&"Capsule").failure_temperature, "protected on return")
	check(vessel.instruments["surface_speed"] < 9.0, "slowly, with the parachute")
	var here := world.get_place(vessel.global_position)
	check(here.distance_to(Vector2(expected["latitude"], expected["longitude"])) < 0.6, "where the map has shown it: %s, now %s" % [expected, here])
	check(here.distance_to(vessel.home) < 4.0, "near the launch pad")
	vessel.set_process(true)
	scene.pilot.set_process(true)
	Engine.time_scale = 4.0
	await _wait_until(_is(Vessel.State.RESTING), 2400, "comes to rest")
	scene.get_out()
	check(player.is_active(), "gets out")


## Somebody who only does what the sentences say, a little late, and never points exactly.
func test_guide_does_not_change_its_mind() -> void:
	await _launch()
	scene.pilot.autopilot = false
	var burns := 0
	var said := PackedStringArray()
	var reaction := 0.0
	for i in 16000:
		scene.pilot._process(0.05)
		var guide: FlightGuide = scene.pilot.guide
		var words := guide.text
		var gist := words.left(16)
		if said.is_empty() or said[-1] != gist:
			said.append(gist)
			reaction = 1.2 # s
		reaction -= 0.05
		if reaction <= 0.0:
			var push := vessel.core.throttle
			if "Engines off" in words or "Turn to" in words:
				push = 0.0
			elif "ull thrust" in words or "Lean" in words or "Keep going" in words:
				push = 1.0
			if "Press Space" in words:
				vessel.activate_stage()
			if push > 0.0 and vessel.core.throttle == 0.0:
				burns += 1
			vessel.core.throttle = push
		if guide.direction != Vector3.ZERO:
			vessel.core.hold = IgnVessel.HOLD_DIRECTION
			vessel.core.aim(world, guide.direction.rotated(vessel.instruments["east"], 0.10).rotated(vessel.instruments["north"], -0.10))
		vessel._process(0.05)
		if words.begins_with("You are in orbit"):
			break
	check(vessel.instruments["periapsis"] > vessel._top_of_air(), "in orbit: " + ", ".join(said))
	check(burns <= 2, "not again and again, but %d burns: %s" % [burns, ", ".join(said)])


func _in_orbit(kind: StringName) -> void:
	scene.design = ReadyMade.get_design(kind)
	scene.start_again()
	await _launch()
	_fly_until(func() -> bool: return scene.pilot.guide.goal != FlightGuide.Goal.ORBIT, 12000, "reaches an orbit")


func _lights() -> Array:
	return [0, 1, 2].map(scene._hud._lamps.get_light)


func _click_lamp(lamp: int) -> void:
	var lamps: ControlLamps = scene._hud._lamps
	lamps.place(Vector2.ZERO, 1.0)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = Vector2(20.0, lamp * (ControlLamps.HIGH + ControlLamps.GAP) + 10.0)
	lamps._gui_input(click)


func test_the_three_switches() -> void:
	const OFF := ControlLamps.Light.OFF
	const ON := ControlLamps.Light.ON
	const USED := ControlLamps.Light.USED
	await _in_orbit(&"Heron")
	var pilot: Pilot = scene.pilot
	check_equal(_lights(), [USED, USED, ON], "the autopilot uses the others")
	check_equal(scene._hud._lamps.get_target(), "RING", "and follows the ring")

	pilot.toggle_autopilot()
	check_equal(_lights(), [ON, OFF, OFF], "without it only the attitude is held")
	pilot._process(0.05)
	check_equal(vessel.core.hold, IgnVessel.HOLD_ATTITUDE, "the vessel does not follow the ring")

	vessel.core.throttle = 0.0
	vessel.set_plan(PackedFloat64Array())
	pilot.guide.set_goal(FlightGuide.Goal.STAY)
	vessel._process(0.05)
	pilot._go_on()
	check_equal(vessel.get_burn_count(), 1, "the next step is planned")
	check_equal(_lights(), [ON, OFF, OFF], "which touches no switch")

	pilot.toggle_aim(Pilot.Aim.BACKWARD)
	check_equal(_lights(), [ON, ON, OFF], "aims")
	check_equal(scene._hud._lamps.get_target(), "BACK", "backward")
	pilot._process(0.05)
	check_equal(vessel.core.hold, IgnVessel.HOLD_DIRECTION, "the vessel turns")

	Input.action_press(&"yaw_right")
	pilot._process(0.05)
	Input.action_release(&"yaw_right")
	pilot._process(0.05)
	check_equal(_lights(), [ON, OFF, OFF], "steering ends the aim, not the hold")
	check_equal(vessel.core.hold, IgnVessel.HOLD_ATTITUDE, "and nothing turns the nose back")

	_click_lamp(1)
	check_equal(scene._hud._lamps.get_target(), "BACK", "the lamp aims at the last target again")
	_click_lamp(0)
	check_equal(_lights(), [OFF, OFF, OFF], "no aim without attitude control")
	pilot._process(0.05)
	check_equal(vessel.core.hold, IgnVessel.HOLD_OFF, "turns freely")
	_click_lamp(1)
	check_equal(_lights(), [ON, ON, OFF], "an aim brings the attitude control along")
	_click_lamp(2)
	check_equal(_lights(), [USED, USED, ON], "autopilot on")
	_click_lamp(0)
	check_equal(_lights(), [ON, OFF, OFF], "taking over leaves the attitude held")

	pilot.toggle_autopilot()
	pilot._switch_itself_off()
	check(pilot.blinks > 1.0 and not pilot.autopilot, "blinks when it switches itself off")
	for i in 80:
		pilot._process(0.05)
	check_equal(_lights(), [ON, OFF, OFF], "and then stays dark")


## Burns on the map, with the mouse.
func test_burns_are_put_on_the_map_and_pulled() -> void:
	await _in_orbit(&"Sparrow")
	scene.pilot.autopilot = false
	vessel.core.throttle = 0.0
	vessel._process(0.05)
	var map: FlightMap = scene._map
	map.set_anchors_preset(Control.PRESET_TOP_LEFT)
	map.size = Vector2(1200, 800)
	map.toggle()
	map._process(0.05)
	await tree.process_frame
	var places := map._view.get_path_places()
	var times := map._view.get_path_times()
	check(places.size() > 60 and places.size() == times.size(), "a path of many points")
	var chosen := -1
	# On a stretch of the path that can be seen.
	var shown := func(k: int) -> bool: return not map._is_hidden(map._view.to_global(places[k])) and map._on_screen(places[k]) != Vector2.INF
	for k in range(5, places.size() - 1):
		if shown.call(k - 1) and shown.call(k) and shown.call(k + 1) and map._on_screen(places[k]).distance_to(map._on_screen(places[k - 1])) < 300.0:
			chosen = k
			break
	var at := map._on_screen(places[chosen])
	for pressed: bool in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		click.position = at
		map._gui_input(click)
	check_equal(vessel.get_burn_count(), 1, "a click adds a burn")
	check_near(vessel.plan[0], times[chosen], 25.0, "at this moment")
	check_equal(map._panel.index, 0, "and chooses it")
	map._process(0.05)
	map._draw_burn_handles_for_test()
	check_equal(map._handles.size(), 6, "with six handles")
	map._held = 0 # Forward.
	map._pull = Vector2(map._handles[0][0]) + Vector2(map._handles[0][3]) * 60.0
	for i in 30:
		map._pull_handle(0.05)
	map._held = -1
	check(vessel.plan[1] > 20.0 and vessel.plan[2] == 0.0, "pulling forward makes it faster")
	check(vessel.path[0]["highest"] > float(vessel.instruments["apoapsis"]) + 10000.0, "and the path rises")
	map._panel._remove()
	check_equal(vessel.get_burn_count(), 0, "removed again")
	map.toggle()


func test_to_the_moon_and_home_again() -> void:
	await _in_orbit(&"Heron")
	var guide: FlightGuide = scene.pilot.guide
	_fly_until(func() -> bool: return guide.goal == FlightGuide.Goal.TRAVEL and vessel.get_burn_count() == 0 and vessel.instruments["height"] > 1.0e6, 9000, "leaves for the Moon")
	check(vessel.path.size() > 1 and vessel.path[1]["body"] == "moon", "the path leads there")

	# Saved and loaded on the way.
	var saved: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	var height: float = vessel.instruments["height"]
	scene._read(saved)
	vessel.set_process(false)
	scene.pilot.set_process(false)
	vessel._process(0.0)
	check_near(vessel.instruments["height"], height, 1.0, "same place after loading")
	guide = scene.pilot.guide
	check_equal(guide.goal, FlightGuide.Goal.TRAVEL, "the guide still knows where to go")
	scene.pilot.autopilot = true
	vessel.warp_index = Vessel.WARPS.size() - 1 # After loading the player looks around first.

	_fly_until(func() -> bool: return guide.goal == FlightGuide.Goal.LAND, 9000, "stays in orbit around the Moon")
	check_equal(vessel.instruments["body"], "moon", "at the Moon")
	_fly_until(func() -> bool: return vessel.state == Vessel.State.TOUCHING, 9000, "comes close to the ground")
	check(vessel.instruments["surface_speed"] < 15.0, "slowly: %.1f m/s" % vessel.instruments["surface_speed"])
	check(vessel.legs_out, "on its legs")
	vessel.set_process(true)
	scene.pilot.set_process(true)
	Engine.time_scale = 4.0
	await _wait_until(_is(Vessel.State.RESTING), 4000, "stands")
	check(not scene.pilot.autopilot, "and waits for the player")
	check(scene.pilot.blinks > 0.0, "the lamp blinks")
	var up := world.get_vertical(vessel.global_position)
	check(vessel.global_basis.y.dot(up) > 0.9, "upright")
	scene.get_out()
	check(player.is_active() and world.get_reference() == &"moon", "a walk on the Moon")
	scene.board()

	scene.pilot.autopilot = true
	await _wait_until(_is(Vessel.State.FLYING), 2000, "starts again")
	Engine.time_scale = 1.0
	vessel.set_process(false)
	scene.pilot.set_process(false)
	guide = scene.pilot.guide
	_fly_until(func() -> bool: return guide.goal == FlightGuide.Goal.GO_HOME, 9000, "into orbit, with a plan")
	_fly_until(func() -> bool: return guide.goal == FlightGuide.Goal.RETURN, 20000, "to Earth")
	_fly_until(func() -> bool: return vessel.state == Vessel.State.TOUCHING, 20000, "through the air")
	check_equal(vessel.instruments["body"], "home", "at home")
	check(vessel.instruments["surface_speed"] < 9.0, "with the parachute")


## With the hand of the player: a new part to the point of another one.
func _put(desk: BuildDesk, id: StringName, parent: int, parent_point: StringName) -> void:
	desk.take_new(id)
	desk._targets.clear()
	if desk.design.is_empty():
		desk.find_targets(Vector2.ZERO)
	elif PartCatalogue.get_info(id).goes_on_walls:
		desk.put_on_wall(parent, PI / 4.0 if PartCatalogue.get_info(id).fins else 0.0, 0.15 if PartCatalogue.get_info(id).fins else 1.4, desk.design.parts[parent].get_info().radius)
	else:
		var theirs: Dictionary = desk.design.parts[parent].get_info().get_point(parent_point)
		var info := PartCatalogue.get_info(id)
		for mine in info.points:
			if desk._targets.is_empty() and desk._fits(desk.design.parts[parent].get_info(), theirs, info, mine):
				for twin in desk.design.get_twins(parent):
					desk._targets.append(desk._make_target(twin, theirs, info, mine))
	check_equal(desk.get_problem(), "", "%s has room" % id)
	check(desk.place(), "%s is put on" % id)


func _find(desk: BuildDesk, id: StringName) -> int:
	return desk.design.parts.find_custom(func(part: VesselDesign.Part) -> bool: return part.id == id)


func test_from_the_hangar_to_orbit() -> void:
	scene.enter_hangar()
	var hangar: Hangar = scene.hangar
	var desk := hangar.desk
	check(hangar.is_open() and not player.is_active(), "building begins")
	check_equal(desk.design.title, "Sparrow", "with the rocket of the pad")
	hangar.screen._new()
	check(desk.design.is_empty(), "an empty hall")
	desk.undo()
	check_equal(desk.design.parts.size(), 13, "undo brings it back")
	desk.redo()

	_put(desk, &"capsule", -1, &"")
	_put(desk, &"chute", 0, &"Top")
	_put(desk, &"heat_shield", 0, &"Bottom")
	_put(desk, &"decoupler", _find(desk, &"heat_shield"), &"Bottom")
	check("tank" in hangar.screen.facts.get_advice(), "the next step is explained")
	_put(desk, &"tank_medium", _find(desk, &"decoupler"), &"Bottom")
	_put(desk, &"engine_small", _find(desk, &"tank_medium"), &"Bottom")
	_put(desk, &"interstage", _find(desk, &"engine_small"), &"Skirt")
	_put(desk, &"tank_large", _find(desk, &"interstage"), &"Bottom")
	_put(desk, &"engine_large", _find(desk, &"tank_large"), &"Bottom")
	check(hangar.screen.facts.lift < 1.7, "heavy: %.2f" % hangar.screen.facts.lift)
	desk.symmetry = 2
	_put(desk, &"side_decoupler", _find(desk, &"tank_large"), &"")
	check_equal(desk.design.get_twins(_find(desk, &"side_decoupler")).size(), 2, "two at once")
	desk.symmetry = 1
	_put(desk, &"booster", _find(desk, &"side_decoupler"), &"Side")
	check_equal(desk.design.get_twins(_find(desk, &"booster")).size(), 2, "a booster on each of them")
	desk.symmetry = 4
	_put(desk, &"fin", _find(desk, &"tank_large"), &"")
	check(hangar.screen.facts.lift > 2.0, "the boosters help: %.2f" % hangar.screen.facts.lift)
	check(hangar.screen.facts.is_ready(), "ready")
	var facts := hangar.screen.facts
	await _wait_until(facts.core.is_shape_ready, 600, "the wind is known")
	check(facts.get_air_center() < facts.get_center_of_mass().y, "flies like an arrow")

	# Taken off and put back.
	var before := JSON.stringify(desk.design.to_dictionary())
	desk.pick(_find(desk, &"booster"))
	check(desk.held != null and _find(desk, &"booster") < 0, "both boosters are in the hand")
	desk.put_back()
	check_equal(JSON.stringify(desk.design.to_dictionary()), before, "nothing has changed")

	desk.design.title = "Test"
	hangar._on_launch()
	check(not hangar.is_open() and vessel != null and scene.pilot.active, "on the pad, on board")
	check_equal(vessel.vessel_name, "Test", "the new rocket")
	check(vessel.lowest.y + vessel.position.distance_to(world.get_point(vessel.home.x, vessel.home.y)) < 50.0, "at the pad")
	for i in 20:
		await tree.physics_frame
	check_equal(vessel.state, Vessel.State.RESTING, "stands")
	await _launch()
	_fly_until(func() -> bool: return tree.get_nodes_in_group(&"debris").size() == 2, 4000, "the boosters fall off")
	check(vessel.core.has_thrust(), "while the main engine goes on")
	_fly_until(func() -> bool: return scene.pilot.guide.goal == FlightGuide.Goal.STAY, 12000, "reaches an orbit")
	# It can be loaded, although no scene of it exists.
	var saved: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	var parts := vessel.core.get_part_names().size()
	scene.design = ReadyMade.get_design(&"Sparrow")
	scene.start_again()
	scene._read(saved)
	check_equal(vessel.core.get_part_names().size(), parts, "loaded with the parts that were left")
	check_equal(vessel.vessel_name, "Test", "and its name")
	# From space straight into the hall.
	scene.enter_hangar()
	check(hangar.is_open() and world.get_height() < 100.0, "back in the hangar")
	check_equal(desk.design.parts.size(), 17, "with the whole rocket")
	hangar.close()
	scene._leave_hangar()
	check(player.is_active() and scene.fleet.get_ships().filter(scene.fleet.is_on_pad).is_empty(), "on foot, the pad is empty")


func test_hits_the_ground_hard() -> void:
	scene.board()
	vessel.core.throttle = 1.0
	vessel.activate_stage()
	await _wait_until(func() -> bool: return vessel._height() > 40.0, 1200, "climbs")
	vessel.core.throttle = 0.0
	await _wait_until(_is(Vessel.State.DESTROYED), 1200, "breaks")
	scene.start_again()
	check_equal(vessel.state, Vessel.State.RESTING, "the next one is ready")


func test_places_stand_still() -> void:
	var pad: Node3D = scene.get_node("LaunchSite")
	await tree.process_frame
	var place := world.get_place(pad.global_position)
	check(place.distance_to(vessel.home) < 1.0e-4, "at its place")
	world.move_origin(Vector3(300.0, 20.0, -400.0))
	check(world.get_place(pad.global_position).distance_to(vessel.home) < 1.0e-4, "also after the origin has moved")


## A click chooses, a double click brings to the middle, and one key goes between the ship and its planet.
func test_the_middle_of_the_map() -> void:
	var map: FlightMap = scene._map
	map.set_anchors_preset(Control.PRESET_TOP_LEFT)
	map.size = Vector2(1200, 800)
	scene.board()
	map.toggle()
	map._process(0.05)
	await tree.process_frame
	map._process(0.05)
	check(map._ship == vessel, "at the launch the ship is in the middle")
	check(map._distance < 0.1, "from close by: %.0f km" % (map._distance * 1000.0))
	var middle := map._view.get_place_of(vessel.core)
	var picture := map._camera.get_viewport().get_visible_rect().size
	check_equal(picture, Vector2(1200, 800), "the map keeps its test viewport size")
	check(map._on_screen(middle).distance_to(picture * 0.5) < picture.y * 0.15, "%s of %s" % [map._on_screen(middle), picture])
	var above := map._on_screen(middle * 1.02)
	check(above.y < map._on_screen(middle).y - 20.0 and absf(above.x - map._on_screen(middle).x) < 5.0, "up is away from the ground: %s" % above)
	for i in 60:
		map._zoom(0.86)
	check(map._distance < 0.0011, "down to a kilometre")

	map._change_focus()
	for i in 20:
		map._process(0.05)
	check(map._ship == null and map._get_focus() == &"home", "the planet")
	map._change_focus()
	for i in 20:
		map._process(0.05)
	check(map._ship == vessel, "and the ship again")
	map._change_focus()
	for i in 20:
		map._process(0.05)
	for i in 100:
		map._zoom(0.86)
	map._process(0.05)
	check(map._distance > map._get_radius() and map._get_height() < 0.0025, "never into the ground: %.1f km" % (map._get_height() * 1000.0))
	for i in 100:
		map._zoom(1.0 / 0.86)
	map._distance = 60.0
	map._process(0.05)
	await tree.process_frame
	map._process(0.0)

	var moon := map._on_screen(map._view.get_body_position(&"moon"))
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = moon
	for pressed: bool in [true, false]:
		click.pressed = pressed
		map._gui_input(click)
	check_equal(map._chosen, {"body": &"moon"}, "a click chooses the Moon")
	map._process(0.05)
	check(map._choice.visible, "with a small box")
	check_equal(map._get_focus(), &"home", "and nothing moves yet")
	map._choice.centre_wanted.emit()
	for i in 20:
		map._process(0.05)
	check_equal(map._get_focus(), &"moon", "in the middle")
	map._distance = 60.0
	map._process(0.05)
	await tree.process_frame
	map._process(0.0)
	click.position = map._on_screen(map._view.get_body_position(&"home"))
	click.pressed = true
	click.double_click = true
	map._gui_input(click)
	click.pressed = false
	click.double_click = false
	map._gui_input(click)
	for i in 20:
		map._process(0.05)
	check_equal(map._get_focus(), &"home", "a double click does it at once")
	check_equal(vessel.get_burn_count(), 0, "and no burn has come into being")
	map.toggle()


## Aircraft have +Z above the cabin. The horizon and every directional marker share the frame.
func test_aircraft_navball() -> void:
	for craft: StringName in [&"Skylark", &"Peregrine", &"Raven", &"Raven Mk II"]:
		scene.design = ReadyMade.get_design(craft)
		scene.start_again()
		var i := vessel.instruments
		var frame := FlightHud.ball_frame(i.turn, vessel.aircraft)
		check(frame.y.dot(i.up) > 0.999, "%s: sky at the top on the runway" % craft)
		check(frame.x.dot(i.east) > 0.999, "%s: east to the right facing north" % craft)
		check(frame.z.dot(i.north) > 0.999, "%s: nose points north" % craft)
		var level := Basis(i.turn)
		var forward := level.y
		for pitch: float in [-15.0, 15.0]:
			var turn := level * Basis(Vector3.RIGHT, deg_to_rad(pitch))
			var tilted := FlightHud.ball_frame(Quaternion(turn), vessel.aircraft)
			var mark := FlightHud.ball_marker(tilted, forward)
			check_near(mark.y, sin(deg_to_rad(pitch)), 0.0001, "level marker drops when the nose rises")
			check_near(mark.z, cos(deg_to_rad(pitch)), 0.0001, "forward hemisphere")
			check(FlightHud.ball_marker(tilted, -forward).z < 0.0, "aft marker stays behind")
		for bank: float in [-35.0, 35.0, 180.0]:
			var turn := level * Basis(Vector3.UP, deg_to_rad(bank))
			var rolled := FlightHud.ball_frame(Quaternion(turn), vessel.aircraft)
			var east := FlightHud.ball_marker(rolled, level.x)
			check_near(east.y, -sin(deg_to_rad(bank)), 0.0001, "horizon rises on the lowered wing")
			check_near(rolled.y.dot(level.z), cos(deg_to_rad(bank)), 0.0001, "sky follows bank through inversion")
			check(FlightHud.ball_marker(rolled, forward).is_equal_approx(Vector3.BACK), "nose stays centred")
	# Compare with the original rocket projection at a nontrivial attitude.
	scene.design = ReadyMade.get_design(&"Sparrow")
	scene.start_again()
	var rotation := Quaternion.from_euler(Vector3(0.34, -0.81, 1.16))
	var rocket := FlightHud.ball_frame(rotation, vessel.aircraft)
	check(rocket.y.is_equal_approx(rotation * Vector3.FORWARD), "rocket still has -Z at the top")
	var direction := Vector3(0.2, 0.6, -0.3).normalized()
	var old := rotation.inverse() * direction
	check(FlightHud.ball_marker(rocket, direction).is_equal_approx(Vector3(old.x, old.z, old.y)), "rocket marks unchanged")


## Mount the long side towards the tower, so a clearance based on the root alone fails.
func test_wing_clearance_and_launch() -> void:
	scene.enter_hangar()
	var hall: Hangar = scene.hangar
	var desk := hall.desk
	var tank := _find(desk, &"tank_large")
	desk.symmetry = 2
	desk.take_new(&"wing_rectangular")
	hall.screen._wing_fields.span.value = 4.5
	desk.put_on_wall(tank, PI / 2, 2.5, 0.9)
	check_equal(desk.get_problem(), "", "room between the fins and interstage")
	check(desk.place(), "mount on Sparrow")
	var name := desk.design.parts[_find(desk, &"wing_rectangular")].name
	var expected := hall.screen.facts.mass
	hall._on_launch()
	check(scene.tower.position.z > 6.8, "tower moves beyond the tip")
	check_near(vessel.core.get_mass(), expected, 0.1, "the same mass on the pad")
	check(vessel.get_part(name) is WingPart, "mounted for launch")
	var saved: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	scene._read(saved)
	var wing := vessel.get_part(name) as WingPart
	check_near(wing.settings.span, 4.5, 0.001, "flight save restores the custom wing")
	await _launch()
	check(vessel.has_part(name), "wings leave the pad with the rocket")


func test_horizontal_build_launches_on_upright_pad() -> void:
	scene.enter_hangar()
	var hall: Hangar = scene.hangar
	var desk := hall.desk
	desk.toggle_layout()
	var tank := _find(desk, &"tank_large")
	desk.take_new(&"wing_tapered")
	hall.screen._wing_fields.span.value = 2.2
	hall.screen._wing_fields.dihedral.value = 4.0
	hall.screen._wing_tab(true)
	hall.screen._select_role(1)
	hall.screen._wing_fields.travel.value = 13
	desk.put_on_wall(tank, PI / 12.0, 2.7, 0.9)
	check(desk.place(), "fit mirrored high wings")
	var expected := hall.screen.facts.mass
	var name := desk.design.parts[_find(desk, &"wing_tapered")].name
	hall._on_launch()
	check(vessel.global_basis.y.dot(world.get_vertical(vessel.global_position)) > 0.9999, "display never rolls the launch vehicle")
	check_near(vessel.core.get_mass(), expected, 0.01, "both wing masses count once")
	check(vessel.has_part(name), "custom wing on pad")
	var saved: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	scene._read(saved)
	var wing := vessel.get_part(name) as WingPart
	check(vessel.has_control_surfaces and wing.settings.role == 1, "flight save restores aileron")
	await _launch()
	check(vessel.has_part(name), "mirrored wing still attached after liftoff")
	# Let the launch autopilot's last correction return to neutral first.
	scene.pilot.autopilot = false
	scene.pilot.holds = false
	scene.pilot._process(0.05)
	vessel._process(0.05)
	Input.action_press(&"roll_right")
	scene.pilot._process(0.05)
	check_near(vessel.core.turn.y, 1.0, 0.0001, "right roll in aircraft axes")
	# The A12 aileron takes 200 ms for a full throw. Check both the tap and
	# the held command, rather than expecting an instantaneous jump to 13°.
	check_near(vessel.core.get_part_state(name).deflection, 0.0, 0.0001, "neutral before the tap")
	vessel._process(0.05)
	var state := vessel.core.get_part_state(name)
	check_near(absf(state.deflection), deg_to_rad(13) * 0.25, 0.0001, "50 ms of travel")
	check(wing.flap.basis.is_equal_approx(Basis(wing.axis, state.deflection)), "partial deflection visible")
	for i in 4:
		scene.pilot._process(0.05)
		vessel._process(0.05)
	Input.action_release(&"roll_right")
	state = vessel.core.get_part_state(name)
	check_near(absf(state.deflection), deg_to_rad(13), 0.0001, "pilot drives aileron in flight")
	check(wing.flap.basis.is_equal_approx(Basis(wing.axis, state.deflection)), "rendered angle follows actual hinge")


func test_propeller_wash_cone() -> void:
	var wash := scene.get_node("PropellerWash")
	var point := Vector3(0, -4, 12)
	var down := Vector3(0, -4, 12).normalized()
	check(wash.strength(point, down, 1.08) > 0.0, "nose up reaches ground")
	check(wash.strength(point, Vector3.BACK, 1.08) == 0.0, "level wash misses the same ground")
	check(wash.strength(Vector3(0, -2, 12), Vector3.BACK, 1.08) > 0.0, "level cone expands")
	check(wash.strength(Vector3(0, -2, 12), down.bounce(Vector3.UP), 1.08) == 0.0, "nose down misses ground")
	check(wash.strength(Vector3.FORWARD, Vector3.BACK, 1.08) == 0.0, "nothing ahead of disk")
	check(wash.strength(Vector3.BACK * 36, Vector3.BACK, 1.08) == 0.0, "finite reach")
	wash.half_angle = 20.0
	check(wash.strength(point, Vector3.BACK, 1.08) > 0.0, "widening the cone changes contact")
	wash.half_angle = 12.0


func test_skylark_steering_and_brakes() -> void:
	scene.enter_hangar()
	var hall: Hangar = scene.hangar
	hall.desk.set_design(ReadyMade.get_design(&"Skylark"))
	check(hall.screen.facts.is_ready(), "crew, engine, controls and gear")
	check(hall.screen.facts.speed_change == 0, "no rocket delta-v")
	check(hall.screen._buttons[&"launch"].text.contains("runway"), "runway offered")
	hall._on_launch()
	var save: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	scene._read(save)
	check(vessel.aircraft and scene.fleet.is_on_pad(vessel), "save and reload at the airfield")
	check_near(vessel.instruments.total_fuel, 130.0, 0.01, "fuel visible before start")
	check(vessel.global_basis.z.dot(world.get_vertical(vessel.global_position)) > 0.999, "cockpit up")
	for i in 8:
		await tree.physics_frame
	var start := InputEventAction.new()
	start.action = &"stage"
	start.pressed = true
	scene.pilot._unhandled_input(start)
	await _wait_until(func() -> bool: return vessel.ground_velocity.length() > 7, 1600, "taxi")
	check(vessel.core.get_part_state(&"Propeller").burns, "running propeller")
	check(vessel.instruments.thrust > 0 and vessel.instruments.rocket_thrust == 0, "no rocket plume or blast")
	var wash := scene.get_node("PropellerWash")
	check(wash.visible and wash.multimesh.visible_instance_count > 0, "propeller lifts runway dust")
	check(not scene._smoke._smoke.emitting, "propeller does not start rocket smoke")
	var engine := vessel.running_propellers.front() as EngineModule
	var axis := -engine.global_basis.y.normalized()
	var near := engine.global_position + axis * 10.0
	var far := engine.global_position + axis * 27.0
	var close_wind: Vector3 = player.storm.call(near)
	var distant_wind: Vector3 = player.storm.call(far)
	check(close_wind.dot(axis) * Tumble.COMIC > Tumble.LIFTS_OFF, "strong wash pushes the player downstream")
	check(distant_wind.length() * Tumble.COMIC < Tumble.LIFTS_OFF, "distant wash is weaker")
	check(wash.get_wind(near + engine.global_basis.x * 8.0).is_zero_approx(), "no wind outside cone")
	check(wash.get_wind(engine.global_position - axis).is_zero_approx(), "no wind ahead of propeller")
	check(scene.blast.get_storm(near).is_zero_approx(), "no rocket blast or digging jet")
	var people: Spectators = scene.people
	var guest: Spectator = people.people.front()
	var saved := guest.transform
	guest.take_place(people.to_local(far) - Vector3.UP * 0.8)
	guest.basis = Basis.IDENTITY
	guest.live(0.35)
	check(guest.tumble == null and guest.global_basis.y.dot(axis) < -0.08, "leans into distant wash")
	guest.take_place(people.to_local(near) - Vector3.UP * 0.8)
	guest.live(0.016)
	check(guest.tumble != null, "close wash starts a tumble")
	if guest.tumble:
		check((people.global_basis * guest.tumble.velocity).dot(axis) > 1.0, "tumbles away from propeller")
	guest.take_place(saved.origin)
	guest.transform = saved
	check(vessel.wheels_down == 3, "all wheels loaded")
	Input.action_press(&"yaw_right")
	for i in 60:
		await tree.physics_frame
	Input.action_release(&"yaw_right")
	check(vessel.global_basis.y.dot(scene._strip.global_basis.x) > 0.01, "turn right with nose gear")
	vessel.core.throttle = 0.0
	Input.action_press(&"wheel_brake")
	await _wait_until(_is(Vessel.State.RESTING), 900, "brake to rest")
	Input.action_release(&"wheel_brake")
	check(vessel.is_resting and vessel.has_part(&"Propeller"), "stopped intact")
	wash._process(wash.lifetime + 0.1)
	check(not wash.visible, "last dust fades after shutdown")
	check(wash.get_wind(near).is_zero_approx(), "stopped propeller makes no wind")


## One fixed field stone under a loaded wheel. Isolate it from terrain slopes
## using the runway and the same convex mesh and friction as SurfaceView.
func test_skylark_small_rock() -> void:
	await _roll_over_stone(&"Skylark", 30.0, 0.18, 18.0, 0)


func test_skylark_nose_small_rock() -> void:
	await _roll_over_stone(&"Skylark", 30.0, 0.18, 18.0, 2)


func test_peregrine_small_rock() -> void:
	await _roll_over_stone(&"Peregrine", 50.0, 0.14, 27.0, 1)


func test_brake_chute_small_rock() -> void:
	await _roll_over_stone(&"Peregrine", 50.0, 0.14, 27.0, 1, true)


func test_chin_small_rock() -> void:
	await _roll_over_stone(&"Peregrine Mk II", 50.0, 0.14, 27.0, 2)


func test_chin_braked_rock() -> void:
	await _roll_over_stone(&"Peregrine Mk II", 50.0, 0.14, 27.0, 1, true)


func _place_test_stone(strip: Node3D, target: Vector3, height: float) -> StaticBody3D:
	var mesh: Mesh = preload("res://world/nature/stone_1.res")
	var hull := mesh.create_convex_shape(true, true)
	var top := Vector3.ZERO
	for point in hull.points:
		if point.y > top.y:
			top = point
	# Centre the highest vertex on the wheel track at the specified exposure.
	var scale := height / top.y
	hull.points = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * scale), Vector3.ZERO) * hull.points
	var stone := StaticBody3D.new()
	stone.physics_material_override = PhysicsMaterial.new()
	stone.physics_material_override.friction = 0.8
	var collision := CollisionShape3D.new()
	collision.shape = hull
	stone.add_child(collision)
	stone.position = target - top * scale
	strip.add_child(stone)
	return stone


func _roll_over_stone(craft: StringName, speed: float, height: float, distance: float, index: int, deploy := false) -> void:
	scene.design = ReadyMade.get_design(craft)
	scene.start_again()
	var strip: Node3D = scene._strip
	for i in 12:
		await tree.physics_frame
	vessel.core.is_shape_ready()
	scene.pilot.set_process(false)
	var wheel := vessel.landing_gear[index]
	check(wheel.nose == (index == 2), "expected nose or main wheel")
	var hub := strip.to_local(wheel.global_transform * Vector3(wheel.axle))
	var target := Vector3(hub.x, height, hub.z - distance)
	_place_test_stone(strip, target, height)

	var forward := -strip.global_basis.z
	vessel.core.from_body(world, vessel.global_transform, forward * speed, Vector3.ZERO)
	vessel._change_state(Vessel.State.TOUCHING)
	if deploy:
		vessel._update_instruments()
		_jet_key(&"brake_chute")
		check(not vessel.chute_is_closed(), "deploy before the A5 stone")
	var last := vessel.linear_velocity
	var peak := 0.0
	var loaded := false
	var initial_hub := 0.0
	var initial_center := 0.0
	var wheel_rise := 0.0
	var body_rise := 0.0
	var settled := 0
	for i in 450:
		await tree.physics_frame
		if vessel.state == Vessel.State.DESTROYED:
			break
		hub = strip.to_local(wheel.global_transform * Vector3(wheel.axle))
		var center := strip.to_local(vessel.to_global(vessel.center_of_mass))
		var passed := target.z - hub.z
		if passed < -2.0:
			loaded = vessel.wheels_down == 3 and vessel.linear_velocity.dot(forward) > speed * 0.95
			initial_hub = hub.y
			initial_center = center.y
		else:
			peak = maxf(peak, vessel.linear_velocity.distance_to(last))
			wheel_rise = maxf(wheel_rise, hub.y - initial_hub)
			body_rise = maxf(body_rise, center.y - initial_center)
		last = vessel.linear_velocity
		settled = settled + 1 if passed > 22.0 and vessel.wheels_down == 3 else 0
		if settled >= 12:
			break
	var report := "%s gear %d: peak %.2f m/s, hub rise %.2f m, centre rise %.2f m" % [
		craft, index, peak, wheel_rise, body_rise]
	print(report)
	check(loaded, "entered at speed on three wheels")
	check(vessel.state != Vessel.State.DESTROYED and settled >= 12, "rolled clear and settled: " + report)
	check(peak < 5.0 and body_rise < 0.35, "limited jolt and airframe bounce: " + report)
	check(wheel_rise > 0.02 and wheel_rise < (0.35 if craft == &"Skylark" and index == 0 else 1.0), "wheel clears rock: " + report)
	if deploy and vessel.state == Vessel.State.TOUCHING:
		check(vessel.brake_chute_status().brake_chute_state == BrakeChuteModule.State.OPEN, "fully open after the strike")
		vessel.brakes = true
		await _wait_until(_is(Vessel.State.RESTING), 1800, "stop after rolling over stone")
		check(vessel.wheels_down == 3, "park on all wheels after stone")


## A test pilot, not a flight mode. Use only normalised controls, throttle and brakes.
## Runway coordinates: positive X to the west, positive Z to the south. Left pattern
## over low ground, two 290 m turns connected by the downwind leg, final from south.
func test_skylark_runway_circuit() -> void:
	scene.design = ReadyMade.get_design(&"Skylark")
	scene.start_again()
	var strip: Node3D = scene._strip
	for i in 12:
		await tree.physics_frame
	vessel.core.is_shape_ready()
	check(vessel.aircraft and vessel.landing_gear.size() == 3, "tricycle gear")
	check(not scene.pilot.autopilot and not scene.pilot.holds, "no automatic control")
	check_equal(vessel.core.hold, IgnVessel.HOLD_OFF, "no attitude hold")
	var fuel := vessel.get_fuel()
	var rolled := false
	var cleared := false
	Engine.time_scale = 3.0
	vessel.core.throttle = 1
	vessel.activate_stage()
	scene.pilot.set_process(false)
	var phase := 0 # Roll, initial climb, first turn, downwind, second turn, final.
	var landed := false
	var r := 290.0
	for i in 15600:
		await tree.physics_frame
		if vessel.state == Vessel.State.DESTROYED:
			break
		var t: Transform3D = strip.global_transform.affine_inverse() * vessel.global_transform
		var pos := t.origin
		pos.x = -pos.x
		var speed := vessel.ground_velocity.length()
		var up := strip.global_basis.y
		var vy := vessel.ground_velocity.dot(up)
		var rates := vessel.global_basis.inverse() * vessel.angular_velocity
		var pitch := asin(t.basis.y.y)
		var bank := -atan2(-t.basis.x.y, t.basis.z.y)
		var track := -atan2(t.basis.y.x, -t.basis.y.z)
		rolled = rolled or vessel.wheels_down == 3 and speed > 10.0
		cleared = cleared or pos.y > 20 and pos.z > -250 and phase == 1
		if phase >= 2 and phase < 5 and vessel.wheels_down > 0:
			break
		if phase == 0:
			if pos.y < 7:
				continue
			phase = 1
		var heading := 0.0
		var turn := 0.0
		var height := 52.0
		if phase == 1 and pos.z < -180:
			phase = 2
		if phase == 2:
			var leg := Vector2(pos.x - r, pos.z + 180)
			heading = atan2(-leg.y, -leg.x) + atan((leg.length() - r) / 145.0)
			turn = 0.364
			if pos.x > r and pos.z > -200:
				phase = 3
		if phase == 3:
			heading = PI + atan((pos.x - 2 * r) / 145.0)
			if pos.z > 490:
				phase = 4
		if phase == 4:
			var leg := Vector2(pos.x - r, pos.z - 490)
			heading = atan2(-leg.y, -leg.x) + atan((leg.length() - r) / 145.0)
			turn = 0.364
			if pos.x < r and pos.z < 510:
				phase = 5
		var slope := 0.0
		if phase == 5:
			turn = 0.0
			heading = -atan(pos.x / 120.0)
			height = clampf((pos.z - 187) * 0.138 + 1.45, 1.40, 52)
			slope = -4.5 if height > 8 else -1.7
			if not landed and vessel.wheels_down > 0:
				check(absf(pos.x) < 10 and absf(pos.z) < 240, "touchdown on strip: %s" % pos)
				check(vy > -4.0 and absf(bank) < 0.1, "gentle touchdown with wings level")
				landed = true
		if landed:
			vessel.core.turn = Vector3(-0.15 if speed > 22 else 0, 0, 0)
			vessel.core.throttle = 0
			vessel.brakes = speed < 32
			if vessel.state == Vessel.State.RESTING:
				check(absf(pos.x) < 14 and absf(pos.z) < 245, "stopped on strip: %s" % pos)
				break
			continue
		# Follow the desired course, damping roll and pitch rates with stick inputs.
		var target_bank := clampf(1.80 * turn + wrapf(heading - track, -PI, PI) * 1.55 - 0.68 * bank - 0.28 * rates.z, -0.52, 0.52)
		var target_vy := clampf(slope + (height - pos.y) * 0.39, -6, 4.5)
		var target_pitch := 0.093 + target_vy / 36.0 + (target_vy - vy) * 0.028 + 0.16 * bank * bank
		var elevator := clampf((target_pitch - pitch) * 3.7 - rates.x * 0.8 + 0.18 * bank * bank, -0.85, 0.7)
		var aileron := clampf((target_bank - bank) * 2.3 + rates.y * 1.1, -1, 1)
		vessel.core.turn = Vector3(elevator, -aileron, 0.16 * bank + 0.6 * aileron - rates.z * 0.38)
		vessel.core.throttle = clampf(0.70 + (36 - speed) * 0.12 + target_vy * 0.06 + 0.4 * bank * bank, 0.0, 1.0)
	check(rolled and cleared, "roll on three wheels, climb before runway end")
	check(landed and vessel.is_resting, "complete circuit and brake to rest; phase %d" % phase)
	check(vessel.get_fuel() < fuel - 1.0, "propeller consumes fuel")


func _jet_key(action: StringName) -> void:
	var key := InputEventAction.new()
	key.action = action
	key.pressed = true
	scene.pilot._unhandled_input(key)


## A9.5 applies to new ready-made designs, not to the pilot's earlier aircraft.
func test_brake_chute_legacy_saves() -> void:
	for title: StringName in [&"Peregrine", &"Raven", &"Raven Mk II"]:
		scene.design = ReadyMade.get_design(title, false)
		scene.start_again()
		var saved: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
		scene._read(saved)
		check(FlightHud.brake_chute_line(vessel).is_empty(), title + ": old save has no packs")
		check(vessel.design.parts[2].id == (&"turbojet" if title == &"Peregrine" else &"tail_cone"), "original tail")
		# Very early flights recorded only a vessel name. Reconstruct the old
		# blueprint before matching the saved part names to the flight core.
		var old := {"vessel": {"name": String(title)}}
		var upgraded := VesselDesign.from_dictionary(scene._upgrade(old).design)
		check_equal(upgraded.to_dictionary(), scene.design.to_dictionary(), title + ": name-only save stays unchanged")
		check_equal(upgraded.parts[1].id, &"jet_fuselage", title + ": original integral body")
		var saved_jet := vessel.write()
		saved_jet.erase("design")
		scene._read(scene._upgrade({"vessel": saved_jet, "in_vessel": true, "time_days": saved.time_days}))
		check_equal(vessel.core.get_part_names().size(), upgraded.parts.size(), title + ": old flight retains its parts")
		check_equal(vessel.design.to_dictionary(), upgraded.to_dictionary(), title + ": old flight retains its blueprint")
		check(not vessel.has_airbrakes(), title + ": no retrofit on a pre-A9 save")
		scene.design = ReadyMade.get_design(title, true, false)
		scene.start_again()
		var chute_only: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
		scene._read(chute_only)
		check(not vessel.has_airbrakes() and not vessel.brake_chute_status().is_empty(), title + ": saved A9 design keeps chutes only")
		check(ReadyMade.get_design(title).parts.any(func(part: VesselDesign.Part) -> bool:
			return part.id in [&"brake_chute_pod", &"brake_chute_tail"]), "new stock design still equipped")


## A11.7: round-trip the game scene, not just a copy of the flight core.
## The saved vessel's surviving parts may differ from its launch blueprint.
func test_modular_intake_flight_reload() -> void:
	var fleet: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/a10_jets.json"))
	var legacy := VesselDesign.from_dictionary(fleet[0])
	legacy.title = "Custom integral jet"
	_start_intake_flight(legacy)
	_check_intake_reload("legacy", 1.0)
	check_equal(vessel.design.parts[1].id, &"jet_fuselage", "saved integral body, not new stock")
	var custom := ReadyMade.get_design(&"Raven Mk II")
	custom.title = "Mixed cones"
	var cone := custom.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.id == &"intake_adjustable")
	custom.parts[cone].id = &"intake_fixed"
	_start_intake_flight(VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(custom.to_dictionary()))))
	_check_intake_reload("mixed", 1.0)
	check_equal(vessel.design.parts[cone].id, &"intake_fixed", "custom cone retained")
	check_equal(vessel.design.title, custom.title, "custom title retained")
	_check_duct_loss_and_reload(ReadyMade.get_design(&"Peregrine"), &"intake_side", 2)


## A11.14: identical airframes, with no new stock designs. The mixed jet
## uses a dorsal ramp and a lower pair of quarter-unit ducts.
func _intake_peregrine(layout: String) -> VesselDesign:
	var design := ReadyMade.get_design(&"Peregrine Mk II" if layout == "SI-4" else &"Peregrine")
	if layout not in ["SI-1", "SI-4"]:
		var side := design.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.id == &"intake_side")
		design.remove(design.get_twins(side))
		if layout == "SI-2":
			ReadyMade._pair(design, 1, &"intake_ramp", deg_to_rad(30), 4.40, {})
		else:
			ReadyMade._pair(design, 1, &"intake_recessed", deg_to_rad(-30), 4.60, {})
			if layout == "SI-3":
				ReadyMade._pair(design, 1, &"intake_recessed", deg_to_rad(30), 4.60, {})
			else:
				design.put_around(&"intake_ramp", 1, 1, PI / 2, 4.40)
		design.order_stages()
	return VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(design.to_dictionary())))


func test_ramp_intake_flight_reload() -> void:
	_check_duct_loss_and_reload(_intake_peregrine("SI-2"), &"intake_ramp", 2)


func test_recessed_intake_flight_reload() -> void:
	_check_duct_loss_and_reload(_intake_peregrine("SI-3"), &"intake_recessed", 4)


func test_mixed_intake_flight_reload() -> void:
	var design := _intake_peregrine("mixed")
	_start_intake_flight(design)
	_check_intake_reload("mixed", 1.0)
	# Removing different kinds must debit their own capacity, not a part count.
	var lost := 0
	for part in design.parts:
		if part.id not in [&"intake_recessed", &"intake_ramp"]:
			continue
		var name := StringName(part.name)
		_fail_hot_duct(name)
		lost += 1
		_check_intake_reload("mixed loss %d" % lost, [0.75, 0.50, 0.0][lost - 1])
		check(not vessel.core.get_open_nacelles().has(name), "failed duct stays closed after reload")
	check_equal(lost, 3, "both recessed ducts and the ramp tested")


func _fail_hot_duct(name: StringName) -> void:
	var snapshot := vessel.core.write()
	for part: Dictionary in snapshot.parts:
		if part.name == String(name):
			part.temperature = vessel.core.get_part_state(name).failure_temperature + 1.0
	vessel.core.read(snapshot)
	vessel._break_hot_parts()


func _check_duct_loss_and_reload(design: VesselDesign, intake: StringName, count: int) -> void:
	_start_intake_flight(design)
	var names: Array[StringName] = []
	for part in vessel.design.parts:
		if part.id == intake:
			names.append(StringName(part.name))
	check_equal(names.size(), count, "all wall ducts installed")
	_check_intake_reload("all ducts", 1.0)
	for i in names.size():
		_fail_hot_duct(names[i])
		_check_intake_reload("lost %d" % (i + 1), float(count - i - 1) / count)
		for j in names.size():
			check_equal(vessel.core.get_part_names().has(String(names[j])), j > i, "only surviving scoops restored")
			check_equal(vessel.core.get_open_nacelles().has(names[j]), j > i, "only surviving ducts open")
		check_equal(scene.design.parts.filter(func(p: VesselDesign.Part) -> bool: return p.id == intake).size(), count,
			"damage does not rewrite the launch blueprint")


## A11.9: the only SI-4 fails through the standard thermal breakup path.
func test_heavy_scoop_loss_and_reload() -> void:
	var design := ReadyMade.get_design(&"Peregrine Mk II")
	var index := design.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.id == &"intake_heavy")
	var name := StringName(design.parts[index].name)
	_start_intake_flight(design)
	_check_intake_reload("SI-4", 1.0)
	var mass := vessel.core.get_mass()
	_fail_hot_duct(name)
	check_near(mass - vessel.core.get_mass(), 30.0, 0.01, "only the SI-4 lost")
	_check_intake_reload("lost SI-4", 0.0)
	check(not vessel.core.get_part_names().has(String(name)), "no scoop after reload")
	check(not vessel.core.get_open_nacelles().has(name), "no ghost duct")
	check_equal(FlightHud.intake_line(vessel.core.get_instruments(world)).status, "NO SUPPLY", "pilot warning")


## A12.2: round-trip the entire flight through the same JSON precision as Saves.
func test_surface_flight_reload() -> void:
	_start_intake_flight(ReadyMade.get_design(&"Raven Mk II"))
	var core := vessel.core
	core.hold = IgnVessel.HOLD_OFF
	core.set_jet_turn(Vector3(0.6, 0.9, 0.5))
	check(core.fly(world, 0.04, true), "mixed controls in flight")
	var poses := {}
	for name in core.get_part_names():
		var part := vessel.get_part(name) as WingPart
		if part and part.hinges.size() > 1:
			poses[name] = core.get_part_state(name).deflection
	check_equal(poses.size(), 2, "both cranked wings")
	check_equal(scene._why_not_save(), "", "flight can be saved")
	var stored: Dictionary = JSON.parse_string(JSON.stringify(scene._write(), "", false, true))
	scene._read(stored)
	check(vessel.state == Vessel.State.FLYING, "resumed in flight")
	check_equal(vessel.core.turn, Vector3.ZERO, "no latched input")
	for name in poses:
		var wing := vessel.get_part(name) as WingPart
		var angles: PackedFloat64Array = vessel.core.get_part_state(name).deflection
		for i in wing.hinges.size():
			var hinge := wing.hinges[i]
			check_near(angles[i], poses[name][i], 1e-9, "saved panel angle")
			check(absf(angles[i]) > 0.001, "partial elevon travel")
			check(hinge.mesh.basis.is_equal_approx(Basis(hinge.axis, angles[i])), "pose before first frame")
	vessel.core.hold = IgnVessel.HOLD_OFF
	check(vessel.core.fly(world, 0.005, true), "resume centring")
	for name in poses:
		var angles: PackedFloat64Array = vessel.core.get_part_state(name).deflection
		for i in angles.size():
			check(absf(angles[i]) < absf(poses[name][i]) and absf(angles[i]) > 0.0, "continuous return")


func _start_intake_flight(design: VesselDesign) -> void:
	scene._empty_world()
	scene.design = design
	scene.start_again()
	var pose := vessel.global_transform
	pose.origin += pose.basis.z * 1500.0
	vessel.core.from_body(world, pose, pose.basis.y * 238.0, Vector3.ZERO)
	vessel._change_state(Vessel.State.FLYING)
	vessel.core.activate_stage()
	vessel.core.throttle = 0.75
	vessel.gear_up = true
	vessel._update_shape()
	vessel._update_instruments()


func _check_intake_reload(label: String, supply: float) -> void:
	vessel.core.get_push(world, 0.0)
	var before := vessel.core.get_instruments(world)
	var names := vessel.core.get_part_names()
	check_near(before.air_supply, supply, 0.0001, label + ": supply before reload")
	_reload_chute_flight()
	check(vessel.state == Vessel.State.FLYING and vessel.gear_up, label + ": resumed in flight")
	check_equal(vessel.core.get_part_names(), names, label + ": saved part identities")
	vessel.core.get_push(world, 0.0)
	var restored := vessel.core.get_instruments(world)
	check_near(restored.air_supply, supply, 0.0001, label + ": supply after reload")
	check_near(restored.jet_thrust, before.jet_thrust, 0.1, label + ": thrust preserved")
	check_equal(restored.jet_thrust > 0, supply > 0, label + ": needs air to run")
	check_near(restored.total_fuel, before.total_fuel, 0.001, label + ": fuel preserved")
	check_equal(FlightHud.intake_line(restored), FlightHud.intake_line(before), label + ": warning restored")


func _start_airbrake_trial() -> void:
	scene.design = ReadyMade.get_design(&"Raven")
	scene.start_again()
	while not vessel.core.is_shape_ready():
		await tree.process_frame


func test_airbrake_wheel_release() -> void:
	await _start_airbrake_trial()
	var pose := vessel.global_transform
	vessel.core.from_body(world, pose, pose.basis.y * 30.0, Vector3.ZERO)
	vessel._change_state(Vessel.State.TOUCHING)
	vessel._update_instruments()
	Input.action_press(&"wheel_brake")
	scene.pilot._process(0.01)
	await _wait_until(func() -> bool: return vessel.wheels_down == 3 and vessel.airbrake_extension() >= 0.6, 1500, "rolling on all wheels with panels out")
	var at_release := vessel.airbrake_extension()
	check(vessel.brakes and vessel.ground_velocity.length() < 29.0, "brakes slow the roll")
	Input.action_release(&"wheel_brake")
	scene.pilot._process(0.01)
	check(not vessel.brakes and not vessel.core.airbrakes, "release wheels immediately")
	check_near(vessel.airbrake_extension(), at_release, 0.00001, "no panel snap")
	for tick in 12:
		await tree.physics_frame
	check(vessel.airbrake_extension() > 0.0 and vessel.airbrake_extension() < at_release, "panels still closing")


func test_airbrake_controls() -> void:
	scene.design = ReadyMade.get_design(&"Skylark")
	scene.start_again()
	check(FlightHud.airbrake_line(vessel).is_empty(), "no row without hardware")
	Input.action_press(&"wheel_brake")
	scene.pilot._process(0.01)
	Input.action_release(&"wheel_brake")
	check(vessel.brakes and not vessel.core.airbrakes, "ordinary wheel brakes remain available")
	await _start_airbrake_trial()
	var line := FlightHud.airbrake_line(vessel)
	check(line.status == "CLOSED" and line.color == FlightHud.PALE, "closed row")
	var previous := Actions.get_binding(&"wheel_brake", 0)
	Actions.bind(&"wheel_brake", 0, "key:I")
	check(FlightHud.airbrake_line(vessel).label == "I   Airbrakes", "row follows remap")
	Actions.bind(&"wheel_brake", 0, previous)
	var pose := vessel.global_transform
	pose.origin += pose.basis.z * 500.0
	vessel.core.from_body(world, pose, pose.basis.y * 60.0, Vector3.ZERO)
	vessel._change_state(Vessel.State.FLYING)
	vessel._update_instruments()
	_jet_key(&"legs")
	vessel.change_warp(1)
	Input.action_press(&"wheel_brake")
	scene.pilot._process(0.01)
	check(vessel.core.airbrakes and vessel.gear_up and vessel.warp_index == 0, "brake with wheels up at normal time")
	vessel.core.get_push(world, 0.2)
	line = FlightHud.airbrake_line(vessel)
	check(line.status == "20%" and line.color == FlightHud.ORANGE and vessel.chute_is_closed(), "short tap, no chute")
	Input.action_release(&"wheel_brake")
	scene.pilot._process(0.01)
	vessel.core.get_push(world, 0.15)
	check(not vessel.brakes and FlightHud.airbrake_line(vessel).status == "10%", "instant wheel release, gradual retraction")
	Input.action_press(&"wheel_brake")
	scene.pilot._process(0.01)
	vessel.core.get_push(world, 0.4)
	Input.action_release(&"wheel_brake")
	line = FlightHud.airbrake_line(vessel)
	check(line.status == "50%", "reverse without restarting")
	_reload_chute_flight()
	check_equal(FlightHud.airbrake_line(vessel), line, "flight save retains extension")
	check(not vessel.brakes and not vessel.core.airbrakes, "load does not latch either brake")
	_jet_key(&"legs")
	_jet_key(&"brake_chute")
	Input.action_press(&"wheel_brake")
	scene.pilot._process(0.01)
	vessel.core.get_push(world, 0.5)
	check(FlightHud.airbrake_line(vessel).status == "FULL" and not vessel.chute_is_closed(), "both devices active")
	_jet_key(&"brake_chute")
	check(vessel.core.airbrakes and vessel.brakes and vessel.chute_is_closed(), "C only retracts the chute")
	Input.action_release(&"wheel_brake")
	scene.pilot._process(0.01)
	vessel.core.get_push(world, 1.5)
	check(FlightHud.airbrake_line(vessel).status == "CLOSED", "fully retracted after release")


func test_brake_chute_controls() -> void:
	scene.design = ReadyMade.get_design(&"Skylark")
	scene.start_again()
	check(FlightHud.brake_chute_line(vessel).is_empty(), "no row without hardware")
	_jet_key(&"brake_chute")
	check("No brake chute" in scene.pilot.message, "unfitted command explained")
	var design := ReadyMade.get_design(&"Peregrine")
	var pods := design.parts.filter(func(part: VesselDesign.Part) -> bool: return part.id == &"brake_chute_pod")
	check_equal(pods.size(), 2, "stock pair")
	scene.design = design
	scene.start_again()
	while not vessel.core.is_shape_ready():
		await tree.process_frame
	var line := FlightHud.brake_chute_line(vessel)
	check(line.status == "READY" and line.label.begins_with(Actions.label(&"brake_chute")), "ready row and current binding")
	_jet_key(&"brake_chute")
	check(vessel.chute_is_closed() and "airspeed" in scene.pilot.message, "parked")
	var pose := vessel.global_transform
	pose.origin += pose.basis.z * 500.0
	vessel.core.from_body(world, pose, pose.basis.y * 60.0, Vector3.ZERO)
	vessel._change_state(Vessel.State.FLYING)
	vessel._update_instruments()
	for sample in [[1.2, 2.0, "TOO SLOW"], [0.0, 60.0, "THIN AIR"], [1.2, 110.0, "TOO FAST"]]:
		vessel.instruments.air_density = sample[0]
		vessel.instruments.air_velocity = Vector3.UP * sample[1]
		_jet_key(&"brake_chute")
		check(FlightHud.brake_chute_line(vessel).status == sample[2] and not scene.pilot.message.is_empty(), sample[2])
		check(vessel.chute_is_closed(), "rejected command leaves both packed")
	vessel.instruments.air_density = 0.4
	check(vessel.brake_chute_limit() == "", "same speed allowed at lower dynamic pressure")
	vessel._update_instruments()
	vessel.change_warp(1)
	_jet_key(&"brake_chute")
	check(not vessel.brakes and vessel.warp_index == 0 and scene.pilot.message == "", "deploy independently at normal time")
	vessel.core.get_push(world, 0.6)
	for pod: VesselDesign.Part in pods:
		check_near(vessel.core.get_part_state(pod.name).brake_chute_open, 0.5, 0.001, "both opening")
	line = FlightHud.brake_chute_line(vessel)
	check(line.status == "OPENING 60%" and "Retract" in line.label, "opening time and abort hint")
	var opening := _reload_chute_flight()
	check_equal(FlightHud.brake_chute_line(vessel), line, "same row after flight reload")
	check_near(vessel.brake_chute_status().brake_chute_open, 0.5, 0.001, "restore actual canopy fraction")
	vessel.instruments.air_velocity = Vector3.UP * 200.0
	_jet_key(&"brake_chute")
	check(vessel.chute_is_closed(), "can always abort, even over deployment limit")
	_reload_chute_flight()
	_jet_key(&"brake_chute")
	check(FlightHud.brake_chute_line(vessel).status == "SPENT" and "Stop" in scene.pilot.message, "no reload exploit")
	scene._read(opening)
	vessel.core.get_push(world, 0.4)
	check(FlightHud.brake_chute_line(vessel).status == "OPEN", "full deployment")
	_reload_chute_flight()
	check(FlightHud.brake_chute_line(vessel).status == "OPEN", "open on reload")
	_jet_key(&"brake_chute")
	check(vessel.chute_is_closed(), "retract both fully open chutes")


func _reload_chute_flight() -> Dictionary:
	check(scene._why_not_save() == "", "game allows save")
	var saved: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	scene._read(saved)
	return saved


func test_brake_chute_rollout_controls() -> void:
	scene.design = ReadyMade.get_design(&"Raven")
	scene.start_again()
	while not vessel.core.is_shape_ready():
		await tree.process_frame
	var pose := vessel.global_transform
	vessel.core.from_body(world, pose, pose.basis.y * 50.0, Vector3.ZERO)
	vessel._change_state(Vessel.State.TOUCHING)
	vessel._update_instruments()
	Input.action_press(&"wheel_brake")
	scene.pilot._process(0.01)
	_jet_key(&"brake_chute")
	Input.action_release(&"wheel_brake")
	check(vessel.brakes and not vessel.chute_is_closed(), "B and C work together on rollout")
	vessel.wheels_down = 3
	scene.pilot.guide.update(vessel)
	check("repack" in scene.pilot.guide.text, "no takeoff guidance while braking with the chute")
	vessel.core.get_push(world, 1.0)
	var pack := vessel.find_children("*", "BrakeChuteModule", true, false)[0] as BrakeChuteModule
	pack.show_state(vessel.brake_chute_status(), vessel)
	check(pack.has_rig(), "visible during rollout")
	vessel.put(pose)
	world.time_days += 0.5 / 86400.0
	vessel.core.keep(world)
	var status: String = FlightHud.brake_chute_line(vessel).status
	check(status.begins_with("REPACK"), "stop starts repack")
	_reload_chute_flight()
	check_equal(FlightHud.brake_chute_line(vessel).status, status, "parked timer restored")
	pack = vessel.find_children("*", "BrakeChuteModule", true, false)[0]
	pack.show_state(vessel.brake_chute_status(), vessel)
	check(pack.has_rig() and pack._rig.visible, "retraction resumes after loading")
	_jet_key(&"brake_chute")
	check("repacking" in scene.pilot.message, "repack cannot be interrupted")
	world.time_days += 0.51 / 86400.0
	vessel.core.keep(world)
	check(FlightHud.brake_chute_line(vessel).status == "READY", "reusable after the remaining half second")
	pack.show_state(vessel.brake_chute_status(), vessel)
	pose = vessel.global_transform
	vessel.core.from_body(world, pose, pose.basis.y * 50.0, Vector3.ZERO)
	vessel._change_state(Vessel.State.TOUCHING)
	vessel._update_instruments()
	_jet_key(&"brake_chute")
	check(not vessel.chute_is_closed(), "same chute redeploys after parking")
	_jet_key(&"brake_chute")
	vessel.put(pose)
	_reload_chute_flight()
	pack = vessel.find_children("*", "BrakeChuteModule", true, false)[0]
	pack.show_state(vessel.brake_chute_status(), vessel)
	check(not pack.has_rig(), "a retracted chute does not reappear on reload during repacking")


## Only stick inputs, throttle and switches. Climb over the hills north of the field,
## then level out before testing the speed of sound (not a dive).
func test_jet_peregrine() -> void:
	await _fly_peregrine(&"Peregrine")


func test_jet_peregrine_mk_ii() -> void:
	await _fly_peregrine(&"Peregrine Mk II")


func _fly_peregrine(title: StringName) -> void:
	scene.enter_hangar()
	var hall: Hangar = scene.hangar
	var design := ReadyMade.get_design(title)
	var loaded := VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(design.to_dictionary())))
	hall.desk.set_design(loaded)
	check(hall.screen.facts.is_ready(), "assembled jet can launch")
	check(loaded.uses_runway() and loaded.horizontal, "jet uses the airfield")
	check(hall.screen.facts.speed_change == 0, "no vacuum delta-v")
	var wing := design.parts.filter(func(p: VesselDesign.Part) -> bool: return p.id == &"wing_swept")[0] as VesselDesign.Part
	check_equal(loaded.parts[design.parts.find(wing)].get_info().wing, wing.get_info().wing, "swept settings preserved")
	hall._on_launch()
	var strip: Node3D = scene._strip
	for i in 12:
		await tree.physics_frame
	vessel.core.is_shape_ready()
	check(vessel.jet_cockpit and vessel.aircraft and vessel.instruments.has_reheat, "jet systems installed")
	_jet_key(&"legs")
	check(not vessel.gear_up, "cannot retract on runway")
	_jet_key(&"stage")
	await _wait_until(func() -> bool: return vessel.ground_velocity.length() > 5, 1800, "taxi dry")
	check_near(vessel.instruments.jet_thrust, 40000.0, 600.0, "dry static thrust")
	_jet_key(&"afterburner")
	scene.pilot.set_process(false)
	var cleared := false
	var fast := false
	Engine.time_scale = 2.0
	for i in 7000:
		await tree.physics_frame
		if vessel.state == Vessel.State.DESTROYED:
			break
		var t: Transform3D = strip.global_transform.affine_inverse() * vessel.global_transform
		var pos := t.origin
		var speed := vessel.ground_velocity.length()
		var pitch := asin(t.basis.y.y)
		var bank := atan2(-t.basis.x.y, t.basis.z.y)
		vessel.core.turn = Vector3(0.55, 0, 0) if speed > 54 and pos.y < 4 else Vector3.ZERO
		if pos.y > 5:
			var target := deg_to_rad(clampf((2900.0 - pos.y) * 0.045, -5.0, 26.0))
			vessel.core.turn.x = clampf((target - pitch) * 2.0, -0.4, 0.4)
		if pos.y > 20:
			vessel.core.turn.y = clampf(-bank * 0.35, -0.1, 0.1)
		if pos.y > 12 and not cleared:
			print("%s at 12 m: %.1f m/s, %.1f m remaining" % [title, speed, strip.HALF_LENGTH + pos.z])
			cleared = true
			check(pos.z > -250 and not vessel.wheels_down, "lifted off before end of runway")
			check(vessel.instruments.reheat and vessel.instruments.rocket_thrust == 0, "boost but no rocket plume")
			_jet_key(&"legs")
			check(vessel.gear_up, "wheels retract after takeoff")
		if vessel.instruments.mach > 1.02 and absf(pitch) < 0.05:
			fast = true
			break
	check(cleared and fast, "supersonic after climbing above the hills")
	if not fast:
		return
	var cockpit := loaded.parts[0].name
	var skin := vessel.core.get_part_state(cockpit)
	check(skin.temperature > 293.15 and not skin.overheated, "cockpit heats in supersonic flight: %.1f K" % skin.temperature)
	var save: Dictionary = bytes_to_var(var_to_bytes(scene._write()))
	scene._read(save)
	check_equal(vessel.core.get_part_state(cockpit).temperature, skin.temperature, "aircraft keeps its temperature on reload")
	check(vessel.core.afterburner and vessel.gear_up, "armed and retracted on reload")
	check(vessel.landing_gear.all(func(gear: Node3D) -> bool: return not gear.visible), "wheels stowed")
	_jet_key(&"throttle_cut")
	_jet_key(&"legs")
	check(not vessel.core.afterburner and not vessel.gear_up, "cut disarms, gear extends")


## Start each aircraft with an empty strip and climb path. Subsequent passes
## reuse that aircraft, not a fresh copy of the design.
func _start_chute_trials(title: StringName) -> void:
	scene._empty_world()
	scene.design = ReadyMade.get_design(title)
	scene.start_again()
	scene.pilot.set_process(false)


## Compare the same touchdown deployment after a powered flight reload.
func test_intake_variant_landings() -> void:
	var rate := Engine.physics_ticks_per_second
	Engine.physics_ticks_per_second = rate * 4
	Engine.time_scale = 4.0
	for layout: String in ["SI-1", "SI-2", "SI-3", "SI-4", "mixed"]:
		var design := _intake_peregrine(layout)
		var root := Node3D.new()
		var facts := RocketFacts.new()
		facts.read(design, design.build_parts(root))
		check(facts.is_ready() and design.find_conflicts().is_empty(), layout + ": hangar ready")
		var stage: Dictionary = facts.stages[0]
		var static_power: float = {"SI-2": 37600.0, "mixed": 38800.0}.get(layout, 40000.0)
		check_equal(stage.intake_capacity, 1.0, layout + ": no excess")
		check_near(stage.thrust_ground, static_power, 0.01, layout + ": dry thrust")
		check_near(stage.boosted.thrust_ground, static_power * 1.55, 0.01, layout + ": boosted thrust")
		root.free()
		_start_intake_flight(design)
		_check_intake_reload(layout, 1.0)
		scene.pilot.set_process(false)
		vessel.core.throttle = 0.0
		vessel.gear_up = false
		vessel._update_shape()
		await _chute_final("A11.14 " + layout, false)
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = rate


## A9.6: each pass starts on the same short final; only the approach setup
## places the aircraft. From there to parking, use flight and wheel physics.
func test_brake_chute_approaches() -> void:
	var rate := Engine.physics_ticks_per_second
	Engine.physics_ticks_per_second = rate * 4
	Engine.time_scale = 4.0
	for title: StringName in [&"Peregrine", &"Raven", &"Raven Mk II"]:
		_start_chute_trials(title)
		if not await _chute_final("airborne", true):
			continue
		var same := vessel
		if not await _chute_final("touchdown", false):
			continue
		check(same == vessel, "two landings without replacing the aircraft")
		scene.get_out()
		check(player.is_active(), "leave after landing")
		scene.board(same)
		check(vessel == same and scene.pilot.active, "reboard the same aircraft")
		if not await _chute_final("reboarded", true):
			continue
		_reload_chute_flight()
		await _chute_final("reloaded", false)
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = rate


## A strip-width to the side: actual airfield terrain instead of the runway
## collider. This is level soil, not a claim about arbitrary slopes or boulders.
func test_brake_chute_field() -> void:
	var rate := Engine.physics_ticks_per_second
	Engine.physics_ticks_per_second = rate * 4
	Engine.time_scale = 4.0
	for title: StringName in [&"Peregrine", &"Raven", &"Raven Mk II"]:
		_start_chute_trials(title)
		await _chute_final("field", true, 34.0)
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = rate


## A11.11: land both aircraft on the same soil lane, with a stone in the
## nose-wheel track after touchdown. Probe the terrain rather than assuming
## that the field is at the height of the runway slab.
func test_chin_field_landing() -> void:
	var rate := Engine.physics_ticks_per_second
	Engine.physics_ticks_per_second = rate * 4
	Engine.time_scale = 4.0
	for title: StringName in [&"Peregrine", &"Peregrine Mk II"]:
		_start_chute_trials(title)
		await _chute_final("field stone", true, 34.0, true)
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = rate


# Drift on soil varies. Once the nose wheel is down, place one fixed stone
# six metres ahead on its projected track. Do not move the aircraft or stone.
func _field_stone(strip: Node3D, hub: Vector3) -> StaticBody3D:
	var velocity := strip.global_basis.inverse() * vessel.ground_velocity
	if velocity.z >= -5.0:
		return null
	var target := hub + velocity * (6.0 / -velocity.z)
	var site := strip.to_global(target)
	var vertical := 5.0 * strip.global_basis.y
	var ray := PhysicsRayQueryParameters3D.create(site + vertical, site - vertical, 1, [vessel.get_rid()])
	var hit := strip.get_world_3d().direct_space_state.intersect_ray(ray)
	if hit.is_empty():
		return null
	target.y = strip.to_local(hit.position).y + 0.14
	return _place_test_stone(strip, target, 0.14)


func test_brake_chute_go_around() -> void:
	for title: StringName in [&"Peregrine", &"Raven", &"Raven Mk II"]:
		_start_chute_trials(title)
		await _wait_until(vessel.core.is_shape_ready, 600, "wind table ready")
		var strip: Node3D = scene._strip
		_start_final(deg_to_rad(8), 20.0)
		_jet_key(&"stage")
		_jet_key(&"throttle_cut")
		_jet_key(&"brake_chute")
		var lowest := INF
		var cut := false
		var climbed := false
		var flown := 0
		for tick in 3000:
			await tree.physics_frame
			if vessel.state == Vessel.State.DESTROYED or vessel.wheels_down > 0:
				break
			if vessel._waits:
				continue
			var t := strip.global_transform.affine_inverse() * vessel.global_transform
			flown += 1
			if flown > 1200:
				break
			lowest = minf(lowest, t.origin.y)
			if not cut and vessel.brake_chute_status().brake_chute_state == BrakeChuteModule.State.OPEN:
				_jet_key(&"brake_chute")
				_jet_key(&"throttle_full")
				_jet_key(&"afterburner")
				_jet_key(&"brake_chute")
				cut = vessel.brake_chute_status().brake_chute_state == BrakeChuteModule.State.SPENT
			var pitch := asin(t.basis.y.y)
			var target := deg_to_rad(18 if cut else 8)
			vessel.core.turn.x = clampf(0.55 + 3.0 * (target - pitch), -0.6, 1.0)
			if cut and t.origin.y > 35.0 and vessel.ground_velocity.dot(strip.global_basis.y) > 2.0:
				climbed = true
				break
		print("Go-around %s: minimum %.2f m, climb %s in %.2f s, speed %.1f m/s" % [
			title, lowest, climbed, flown * Engine.time_scale / Engine.physics_ticks_per_second, vessel.ground_velocity.length()])
		check(cut and climbed and lowest > 2.0, title + ": powered go-around after full inflation, no wheel contact")


func _start_final(pitch: float, height: float, lane := 0.0, along := 227.0, speed := 60.0) -> void:
	var strip: Node3D = scene._strip
	# Loading a save recentres the world. Refresh the runway's frame before
	# using its local coordinates, not after the next render.
	(strip.get_parent() as Placed).put_right()
	var axes := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP) * Basis(Vector3.RIGHT, pitch)
	var pose := strip.global_transform * Transform3D(axes, Vector3(lane, height, along))
	vessel.brakes = false
	vessel.core.hold = IgnVessel.HOLD_OFF
	vessel.global_transform = pose
	vessel.core.from_body(world, pose, strip.global_basis * Vector3(0, -1.7, -speed), Vector3.ZERO)
	vessel._change_state(Vessel.State.TOUCHING)
	vessel._update_instruments()


func _chute_final(pass_name: String, airborne: bool, lane := 0.0, rocky := false) -> bool:
	var strip: Node3D = scene._strip
	var label := "%s %s" % [vessel.vessel_name, pass_name]
	await _wait_until(vessel.core.is_shape_ready, 600, label + ": wind table ready")
	check(vessel.brake_chute_status().brake_chute_state == BrakeChuteModule.State.READY, label + ": ready before approach")
	# The test pilot needs more back stick on the twin jets' elevons than
	# on Peregrine's conventional elevators. The initial glide is identical.
	var target := deg_to_rad(5.0)
	var flare := 0.58 if vessel.design.title.begins_with("Peregrine") else 0.95
	_start_final(target, 5.0, lane)
	var touched := false
	var contact := Vector3.ZERO
	var sink := 0.0
	var speed := 0.0
	var pos := Vector3.ZERO
	var drift := 0.0
	var deployed := false
	var stone: StaticBody3D
	var crossed := false
	var stone_speed := 0.0
	var nose: RocketPart
	if rocky:
		nose = vessel.landing_gear.filter(func(g: RocketPart) -> bool: return g.nose)[0]
	for tick in 3000:
		await tree.physics_frame
		if vessel.state == Vessel.State.DESTROYED:
			break
		if vessel._waits:
			continue
		var t := strip.global_transform.affine_inverse() * vessel.global_transform
		pos = t.origin
		if rocky and touched:
			var axle := nose.global_transform * Vector3(nose.axle)
			var hub := strip.to_local(axle)
			if not stone and hub.z < 110.0 and nose.touching and vessel.ground_velocity.length() > 10:
				stone = _field_stone(strip, hub)
			elif stone and not crossed:
				# Same ray as the tyre, including the aircraft exclusion.
				var up := vessel.global_basis.z
				var ray := PhysicsRayQueryParameters3D.create(axle + up * 0.32, axle - up * nose.TYRE)
				ray.exclude = [vessel.get_rid()]
				var hit := vessel.get_world_3d().direct_space_state.intersect_ray(ray)
				if hit.get("collider") == stone:
					crossed = true
					stone_speed = vessel.ground_velocity.length()
		drift = maxf(drift, absf(pos.x - lane))
		var vy := vessel.ground_velocity.dot(strip.global_basis.y)
		if not touched and vessel.wheels_down > 0:
			touched = true
			contact = pos
			sink = -vy
			speed = -vessel.ground_velocity.dot(strip.global_basis.z)
			if airborne:
				check(deployed and vessel.brake_chute_status().brake_chute_open > 0.0, label + ": inflated before touchdown")
		if not deployed and (touched or airborne and pos.y < 4.5):
			_jet_key(&"brake_chute")
			deployed = not vessel.chute_is_closed()
			check(deployed, label + ": " + scene.pilot.message)
		if touched:
			vessel.core.turn = Vector3.ZERO
			vessel.brakes = true
			if vessel.is_resting:
				break
		else:
			var pitch := asin(t.basis.y.y)
			vessel.core.turn.x = clampf(flare + (target - pitch) * 3 - (vy + 1.7) * 0.08, -1, 1)
	print("Final %s: %.2f m/s, sink %.2f m/s, rollout %.2f m, lateral %.2f m, state %s" % [
		label, speed, sink, contact.z - pos.z, drift, vessel.state])
	# The runway survives _empty_world(). Never let the ground ray for the
	# next aircraft place its stone on top of this one.
	var cleared_stone := crossed and pos.z < stone.position.z - 8.0
	if stone:
		stone.free()
	var parked := touched and vessel.is_resting and vessel.wheels_down == 3
	check(parked and deployed, label + ": parked on three wheels")
	if not parked:
		return false
	check(absf(contact.z) < 240 and sink < 5.0, label + ": controlled touchdown")
	check(absf(pos.z) < 245 and drift < 14, label + ": stopped within the chosen lane")
	if rocky:
		print(label, ": nose tyre hit ", crossed, " at ", stone_speed, " m/s")
		check(cleared_stone, label + ": crossed stone on rollout")
	if lane != 0.0:
		check(absf(lane) - drift > 17.0 + 5.0, label + ": all wheels outside the runway")
	check(vessel.brake_chute_status().brake_chute_state == BrakeChuteModule.State.REPACKING, label + ": auto-repack")
	await _wait_until(func() -> bool: return vessel.brake_chute_status().brake_chute_state == BrakeChuteModule.State.READY, 360, label + ": ready again")
	return true


## A9.7: two landings and a powered hop on the original 500 m runway.
## After placing the first approach, use only flight controls. No repositioning,
## restored state, fuel refill or manual reset between the two stops.
func test_brake_chute_stop_and_go() -> void:
	var rate := Engine.physics_ticks_per_second
	Engine.physics_ticks_per_second = rate * 4
	Engine.time_scale = 4.0
	for title: StringName in [&"Peregrine", &"Raven", &"Raven Mk II"]:
		await _stop_and_go(title)
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = rate


enum ChutePass { APPROACH, ROLLOUT, TAKEOFF, HOP }


func _stop_and_go(title: StringName) -> void:
	_start_chute_trials(title)
	var strip: Node3D = scene._strip
	var jet := vessel
	var packs := jet.find_children("*", "BrakeChuteModule", true, false)
	await _wait_until(jet.core.is_shape_ready, 600, "wind table ready")
	# These are test-pilot inputs for a short hop, not general approach speeds.
	var single := title == &"Peregrine"
	var flare := 0.58 if single else 0.95
	var cutoff := 70.0 if single else 76.0
	var start := Vector3(0, 3.0, 255) if single else Vector3(0, 3.2, 258)
	_start_final(deg_to_rad(5.0), start.y, 0.0, start.z, 34.0 if single else 46.0)
	_jet_key(&"stage")
	_jet_key(&"throttle_cut")
	_jet_key(&"brake_chute")
	var phase := ChutePass.APPROACH
	var fuel := jet.get_fuel()
	var stops := 0
	var reeling := false
	var cut := false
	var redeployed := false
	var peak := 0.0
	var contact := 0.0
	var drift := 0.0
	var airborne_ticks := 0
	var inflated := false
	var stop_limit: float = strip.HALF_LENGTH - 5.0
	for tick in 6000:
		await tree.physics_frame
		if jet.state == Vessel.State.DESTROYED:
			break
		if jet._waits:
			continue
		var t := strip.global_transform.affine_inverse() * jet.global_transform
		var pos := t.origin
		drift = maxf(drift, absf(pos.x))
		var pitch := asin(t.basis.y.y)
		var speed := -jet.ground_velocity.dot(strip.global_basis.z)
		var vy := jet.ground_velocity.dot(strip.global_basis.y)
		var status := jet.brake_chute_status()
		if status.brake_chute_state == BrakeChuteModule.State.OPEN:
			inflated = true
		var stick := 0.0
		if phase == ChutePass.TAKEOFF:
			if speed > (36.0 if single else 46.0):
				stick = 0.95 if single else 0.85
			if jet.wheels_down == 0 and pos.y > 1.9:
				phase = ChutePass.HOP
				print("%s: airborne at %.2f m/s, %.2f m of strip remaining" % [title, speed, strip.HALF_LENGTH + pos.z])
		if phase in [ChutePass.TAKEOFF, ChutePass.HOP] and not cut and speed >= cutoff:
			_jet_key(&"throttle_cut")
			cut = true
		if phase == ChutePass.HOP:
			peak = maxf(peak, pos.y)
			if jet.wheels_down == 0:
				airborne_ticks += 1
			if not redeployed and cut and pos.y > (2.15 if single else 2.45):
				_jet_key(&"brake_chute")
				redeployed = true
		if phase in [ChutePass.APPROACH, ChutePass.HOP]:
			stick = clampf(flare + (deg_to_rad(5.0) - pitch) * 3 - (vy + 1.7) * 0.08, -1, 1)
			if phase == ChutePass.HOP and not single and vy > 0.0:
				# Ease off after liftoff to keep the heavier twins' hop low.
				stick -= 0.18
			if phase == ChutePass.HOP and single:
				# Ease off as the two shoulder tethers pitch the nose up.
				stick = clampf(stick - 0.12 - 0.50 * status.brake_chute_open, -1, 1)
			if jet.wheels_down > 0:
				contact = pos.z
				print("%s contact %d: %.2f m/s, sink %.2f m/s" % [title, stops + 1, speed, -vy])
				check(not jet.chute_is_closed(), title + ": chute commanded before touchdown")
				check(vy > -5.0 and absf(contact) < stop_limit, title + ": controlled touchdown on strip")
				phase = ChutePass.ROLLOUT
				stick = 0.0
				jet.brakes = true
		jet.core.set_jet_turn(Vector3(stick, 0, 0))
		if phase != ChutePass.ROLLOUT or not jet.is_resting:
			continue
		if status.brake_chute_state == BrakeChuteModule.State.REPACKING:
			reeling = true
		if status.brake_chute_state != BrakeChuteModule.State.READY:
			continue
		stops += 1
		print("%s stop %d: %.2f m roll, %.2f m remaining, %.2f m peak height, %.2f m lateral" % [
			title, stops, contact - pos.z, strip.HALF_LENGTH + pos.z, peak, drift])
		check(inflated and reeling and jet.wheels_down == 3, title + ": fully opened and repacked on three wheels")
		check(absf(pos.z) < stop_limit and drift < 14, title + ": stopped on strip")
		if stops == 2:
			break
		phase = ChutePass.TAKEOFF
		inflated = false
		reeling = false
		jet.brakes = false
		_jet_key(&"stage")
		_jet_key(&"afterburner")
	check(stops == 2 and redeployed and jet.get_fuel() < fuel, title + ": two stops with powered takeoff")
	check(peak > 3.0 and airborne_ticks * Engine.time_scale >= Engine.physics_ticks_per_second, title + ": sustained flight, not a bounce")
	check(jet == vessel and not packs.is_empty() and packs == jet.find_children("*", "BrakeChuteModule", true, false), title + ": same aircraft and packs")


## Board from beside the cockpit, directly in the path of one main wheel.
func test_jet_restart_after_reboarding() -> void:
	var rate := Engine.physics_ticks_per_second
	Engine.physics_ticks_per_second = rate * 4
	Engine.time_scale = 4.0
	for title: StringName in [&"Peregrine", &"Raven", &"Raven Mk II"]:
		_start_chute_trials(title)
		_jet_key(&"stage")
		_jet_key(&"throttle_cut")
		if await _chute_final("restart", true):
			await _restart_after_boarding(title)
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = rate


func _restart_after_boarding(title: StringName) -> void:
	var jet := vessel
	scene.get_out()
	for tick in 120:
		await tree.physics_frame
	var main: RocketPart = jet.landing_gear.filter(func(gear: RocketPart) -> bool: return not gear.nose)[0]
	var hub: Vector3 = main.to_global(main.axle)
	var up := jet.global_basis.z
	var ahead := hub + jet.global_basis.y * 3.5
	var query := PhysicsRayQueryParameters3D.create(ahead + up * 2.0, ahead - up, 1, [jet.get_rid(), player.get_rid()])
	var space := jet.get_world_3d().direct_space_state
	var surface := space.intersect_ray(query)
	check(not surface.is_empty(), title + ": runway beneath boarding point")
	if surface.is_empty():
		return
	player.global_position = surface.position
	await tree.physics_frame
	query.exclude = [jet.get_rid()]
	check(space.intersect_ray(query).get("collider") == player, title + ": pilot on foot in wheel path")
	scene.board(jet)
	await tree.physics_frame
	check(space.intersect_ray(query).get("rid") == surface.rid, title + ": boarding clears the wheel path")
	scene.pilot.set_process(true)
	await tree.process_frame
	var start := jet.global_transform
	_jet_key(&"stage")
	var yaw := 0.0
	var drift := 0.0
	var roll := 0.0
	for tick in 600:
		await tree.physics_frame
		if jet.state == Vessel.State.DESTROYED:
			break
		var rel := start.affine_inverse() * jet.global_transform
		yaw = maxf(yaw, absf(rad_to_deg(atan2(rel.basis.y.x, rel.basis.y.y))))
		drift = maxf(drift, absf(rel.origin.x))
		roll = rel.origin.y
		if roll >= 50.0:
			break
	print("Restart %s: travel %.2f m, peak heading change %.2f deg, lateral %.2f m" % [title, roll, yaw, drift])
	check(roll >= 50.0 and yaw < 1.0 and drift < 1.0, title + ": straight takeoff roll after reboarding")


## A12.6: independent idle finals with the same entry for landing and go-around.
## The test pilot changes controls, never the flight path after placement.
func test_progressive_runway_finals() -> void:
	var rate := Engine.physics_ticks_per_second
	Engine.physics_ticks_per_second = rate * 4
	Engine.time_scale = 4.0
	for title: StringName in [&"Skylark", &"Peregrine", &"Peregrine Mk II", &"Raven", &"Raven Mk II"]:
		for fuel: float in [1.0, 0.25]:
			for abort in [false, true]:
				await _progressive_final(title, fuel, abort)
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = rate


func _progressive_final(title: StringName, fuel: float, abort: bool) -> void:
	_start_chute_trials(title)
	var label := "%s %d%% %s" % [title, roundi(100 * fuel), "go" if abort else "land"]
	var strip: Node3D = scene._strip
	var prop := title == &"Skylark"
	var twin := title.begins_with("Raven")
	var full := vessel.get_fuel()
	if fuel < 1.0:
		var saved := vessel.core.write()
		for part: Dictionary in saved.parts:
			part.fuel *= fuel
		vessel.core.read(saved)
		vessel._update_shape()
	check_near(vessel.get_fuel(), full * fuel, 0.01, label + ": entry fuel")
	await _wait_until(vessel.core.is_shape_ready, 600, label + ": wind ready")
	var target := deg_to_rad(8.0 if twin else 5.0)
	# The heavy twins need more entry speed than the singles to arrest sink.
	var speed := 36.0 if prop else 60.0
	if twin:
		speed = 63.0 + 9.0 * fuel
	_start_final(target, 7.0, 0.0, 227.0, speed)
	vessel.activate_stage()
	vessel.core.throttle = 0.0
	var lowest := INF
	var drift := 0.0
	var entry_sink := 0.0
	var response := false
	var success := false
	var elapsed := 0.0
	var sink := 0.0
	var contact_pitch := 0.0
	var contact := 0.0
	var roll := 0.0
	var touchdown_speed := 0.0
	var touched := false
	for tick in 3600:
		await tree.physics_frame
		if vessel.state == Vessel.State.DESTROYED:
			break
		if vessel._waits:
			continue
		var pose := strip.global_transform.affine_inverse() * vessel.global_transform
		var pos := pose.origin
		var vy := vessel.ground_velocity.dot(strip.global_basis.y)
		var pitch := asin(pose.basis.y.y)
		lowest = minf(lowest, pos.y)
		drift = maxf(drift, absf(pos.x))
		if not touched and vessel.wheels_down > 0:
			touched = true
			sink = -vy
			contact = pos.z
			touchdown_speed = -vessel.ground_velocity.dot(strip.global_basis.z)
			contact_pitch = rad_to_deg(pitch)
			if abort:
				break
			if not prop:
				_jet_key(&"brake_chute")
			vessel.brakes = true
			vessel.core.turn = Vector3.ZERO
		if touched:
			if vessel.is_resting:
				roll = contact - pos.z
				success = vessel.wheels_down == 3 and absf(pos.z) < strip.HALF_LENGTH
				break
			continue
		if not response and pos.y <= 5.5:
			response = true
			entry_sink = -vy
			if abort:
				vessel.core.throttle = 1.0
				vessel.core.afterburner = not prop
		if response:
			elapsed += Engine.time_scale / Engine.physics_ticks_per_second
			if abort and pos.y > 20.0 and vy > 2.0:
				success = true
				break
		var goal := target
		if response:
			goal = deg_to_rad(14.0 if abort else (11.0 if twin else 8.0))
		var bias := 0.28 if prop else (0.95 if twin else 0.58)
		if not twin and not prop:
			# Avoid a long float on a light single-engine jet.
			bias -= 0.40 * (1.0 - fuel)
		var stick := bias + 4.0 * (goal - pitch) - 0.5 * vessel.angular_velocity.dot(vessel.global_basis.x)
		if response and abort and prop:
			stick = maxf(stick, 0.5 if pitch < deg_to_rad(8.0) else 0.0)
		if not (response and abort):
			stick += ((-0.7 if response else -2.5) - vy) * 0.08
		vessel.core.turn = Vector3(clampf(stick, -1.0, 1.0), 0, 0)
	print("A12.6 %s: entry %.2f sink %.2f pitch %.2f z %.2f min %.2f drift %.2f dt %.2f touchdown %.2f rollout %.2f ok %s" % [
		label, entry_sink, sink, contact_pitch, contact, lowest, drift, elapsed, touchdown_speed, roll, success])
	check(response and success and drift < 10.0, label + ": completed inside lane")
	if abort:
		check(not touched and lowest > 1.0, label + ": positive climb without contact")
	else:
		check(touched and absf(contact) < 240.0 and sink < 4.0, label + ": controlled touchdown")
		check(contact_pitch > 0 and roll > 0.0, label + ": nose up, then positive rollout")


## Start on short final, then glide, touch down and brake without moving the craft by hand.
func test_jet_landing() -> void:
	scene.design = ReadyMade.get_design(&"Peregrine")
	scene.start_again()
	var strip: Node3D = scene._strip
	for i in 12:
		await tree.physics_frame
	vessel.core.is_shape_ready()
	scene.pilot.set_process(false)
	var base := vessel.global_transform
	base.origin = strip.to_global(Vector3(0, 5, 227))
	base.basis *= Basis(Vector3.RIGHT, deg_to_rad(5.0))
	vessel.put(base)
	vessel.core.from_body(world, base, strip.global_basis * Vector3(0, -1.7, -60), Vector3.ZERO)
	vessel._change_state(Vessel.State.TOUCHING)
	var landed := false
	for i in 3000:
		await tree.physics_frame
		if vessel.state == Vessel.State.DESTROYED:
			break
		var t: Transform3D = strip.global_transform.affine_inverse() * vessel.global_transform
		var pos := t.origin
		var pitch := asin(t.basis.y.y)
		var vy := vessel.ground_velocity.dot(strip.global_basis.y)
		if not landed and vessel.wheels_down > 0:
			check(absf(pos.z) < 240 and absf(pos.x) < 10, "touchdown inside the strip")
			check(vy > -5.0, "controlled sink rate: %.2f m/s" % -vy)
			landed = true
		if landed:
			vessel.core.turn = Vector3.ZERO
			vessel.brakes = true
			if vessel.is_resting:
				check(absf(pos.z) < 245 and absf(pos.x) < 14, "stopped on strip")
				break
		else:
			vessel.core.turn.x = clampf(0.58 + (deg_to_rad(5.0) - pitch) * 3 - (vy + 1.7) * 0.08, -1, 1)
	check(landed and vessel.is_resting, "stopped")


## Sample the actual flight wind table, without flying the craft or consuming fuel.
func test_nacelle_axial_resistance() -> void:
	world.place(&"home", scene.PAD.x, scene.PAD.y, 1500.0 - world.get_height_of(Vector3.ZERO))
	var pose := Transform3D(Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP), Vector3.ZERO)
	for craft: StringName in [&"Peregrine", &"Raven", &"Raven Mk II"]:
		var plane := ReadyMade.get_design(craft).build()
		plane.world = world
		tree.root.add_child(plane)
		plane.set_process(false)
		plane.set_physics_process(false)
		plane.gear_up = true
		plane._update_shape()
		while not plane.core.is_shape_ready():
			await tree.process_frame
		plane.core.activate_stage()
		plane.core.throttle = 1.0
		plane.core.afterburner = true
		plane.core.hold = IgnVessel.HOLD_OFF
		plane.core.from_body(world, pose, Vector3.FORWARD * 238.0, Vector3.ZERO)
		var force := plane.core.get_push(world, 0.0)[0]
		var data := plane.core.get_instruments(world)
		var resistance: float = data.jet_thrust - force.dot(Vector3.FORWARD)
		check(data.reheat and data.jet_thrust > 40000, "%s has powered jets" % craft)
		# Broad bounds catch either a blocked bore or a missing exterior, not a speed target.
		var area: float = resistance / data.air_pressure
		check(area > 0.4 and area < 1.25, "%s: %.3f m² effective axial area" % [craft, area])
		var side_forces: Array[float] = []
		for side: float in [-1.0, 1.0]:
			var flow := Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(10.0 * side))
			plane.core.from_body(world, pose, flow * 238.0, Vector3.ZERO)
			var lateral := plane.core.get_push(world, 0.0)[0].x
			check(lateral * flow.x < 0.0, "resists sideslip")
			side_forces.append(lateral)
		check_near(side_forces[0], -side_forces[1], 0.02 * absf(side_forces[0]), "symmetric response")
		plane.free()


func test_nacelle_heating_in_flight() -> void:
	scene.design = ReadyMade.get_design(&"Raven")
	scene.start_again()
	var pose := Transform3D(Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP), Vector3.UP * 1500.0)
	vessel.gear_up = true
	vessel._update_shape()
	while not vessel.core.is_shape_ready():
		await tree.process_frame
	var ducts := vessel.design.parts.filter(func(p: VesselDesign.Part) -> bool: return p.id == &"intake_adjustable")
	var left: StringName = ducts[0].name
	var right: StringName = ducts[1].name
	var motor: StringName = vessel.design.parts[ducts[0].parent].name
	var initial: float = vessel.core.get_part_state(left).temperature
	vessel.core.from_body(world, pose, Vector3.FORWARD * 340.0, Vector3.ZERO)
	vessel.core.get_push(world, 0.1)
	var exposed := vessel.core.get_part_state(left)
	check(exposed.temperature > initial and exposed.aero_flux > 0, "airflow heats the duct skin")
	check_near(exposed.aero_flux, vessel.core.get_part_state(right).aero_flux, 1.0, "equal heat on mirrored inlets")
	check_near(vessel.core.get_part_state(motor).aero_flux, 0.0, 0.1, "no heating through the compressor")
	for side: float in [-1.0, 1.0]:
		vessel.core.from_body(world, pose, Vector3.RIGHT * side * 340.0, Vector3.ZERO)
		vessel.core.get_push(world, 0.05)
		var a: float = vessel.core.get_part_state(left).aero_flux
		var b: float = vessel.core.get_part_state(right).aero_flux
		check((a - b) * side > 0, "windward inlet receives more heat")
		if side > 0:
			check(vessel.core.get_part_state(motor).aero_flux > 0, "side exposure heats the casing")
	vessel.core.from_body(world, pose, Vector3.BACK * 340.0, Vector3.ZERO)
	vessel.core.get_push(world, 0.05)
	check_near(vessel.core.get_part_state(left).aero_flux, 0.0, 0.1, "reverse flow is blocked at the exhaust")


func test_raven_takeoff() -> void:
	await _takeoff_raven(ReadyMade.get_design(&"Raven"))


func test_raven_mk_ii_takeoff() -> void:
	check(&"Raven Mk II" in ReadyMade.get_titles(), "listed under Ready-made")
	var original := ReadyMade.get_design(&"Raven Mk II")
	var design := VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(original.to_dictionary())))
	var mains := design.parts.filter(func(p: VesselDesign.Part) -> bool: return p.id == &"wing_cranked")
	check_equal(mains.size(), 2, "two cranked main wings after reload")
	for part: VesselDesign.Part in mains:
		var info := part.get_info()
		check(part.mirror_pair and info.wing.sweep > info.wing.outer, "mirrored arrow with reduced outer sweep")
		var wing := PartCatalogue.make(part.id) as WingPart
		wing.configure(info.wing)
		var tip := part.at * wing.span_point(1.0)
		wing.free()
		check_near(tip.z - part.at.origin.z, 4.15 * sin(deg_to_rad(8.0)), 0.001, "tip rises above its mount")
	await _takeoff_raven(design)


func test_a71_cranked_takeoff() -> void:
	var design := ReadyMade.get_design(&"Raven")
	for part in design.parts:
		if part.id == &"wing_swept" and part.get_info().wing.get("role") == 4:
			var dims := part.get_info().wing.duplicate()
			dims.merge({"profile": 1, "inner_angle": 8, "outer_angle": 3, "outer": 39, "knee": 68})
			dims.sweep = 51
			part.id = &"wing_cranked"
			part.variant = PartCatalogue.get_info(part.id).resized(dims).on_mount(part.at)
	await _takeoff_raven(design)


func _takeoff_raven(design: VesselDesign) -> void:
	scene.enter_hangar()
	var hall: Hangar = scene.hangar
	hall.desk.set_design(design)
	var facts := hall.screen.facts
	check(facts.is_ready() and facts.get_mistake().is_empty(), "editable runway design")
	check_equal(facts.stages[0].jet_count, 2, "paired nacelles")
	check_near(facts.stages[0].boosted.thrust_ground, 111600, 1, "both cones and afterburners fitted")
	hall._on_launch()
	var strip: Node3D = scene._strip
	for i in 20:
		await tree.physics_frame
	vessel.core.is_shape_ready()
	_jet_key(&"stage")
	_jet_key(&"afterburner")
	scene.pilot.set_process(false)
	Engine.time_scale = 2.0
	var cleared := false
	for i in 1600:
		await tree.physics_frame
		if vessel.state == Vessel.State.DESTROYED:
			break
		var pose := strip.global_transform.affine_inverse() * vessel.global_transform
		var h := pose.origin.y
		var speed := vessel.ground_velocity.length()
		var pitch := asin(pose.basis.y.y)
		vessel.core.turn = Vector3(0.6, 0, 0) if speed > 56 and h < 4 else Vector3.ZERO
		if h > 5:
			vessel.core.turn.x = clampf((deg_to_rad(18.0) - pitch) * 2.0, -0.4, 0.5)
		if h > 12 and not cleared:
			print("%s at 12 m: %.1f m/s, %.1f m remaining" % [design.title, speed, strip.HALF_LENGTH + pose.origin.z])
			cleared = true
			check(pose.origin.z > -250, "lifted off before the end of the runway")
			_jet_key(&"legs")
		if h > 240:
			check(cleared and vessel.gear_up and vessel.instruments.reheat, "climbed with gear up and boost active")
			return
	check(false, "failed to climb above 240 m")
