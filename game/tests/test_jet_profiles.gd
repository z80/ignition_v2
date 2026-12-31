extends TestCase
## A8.2e: compare the complete flight models under matching atmospheric conditions.
## This is a test pilot, not a new flight-control law. See A8.3 for manual handling.

const CRAFT := [&"Peregrine", &"Raven", &"Raven Mk II", &"Raven fixed", &"Peregrine wall"]
const HZ := 120
const SECONDS := 60
const START_SPEED := 238.0 # Mach 0.70 on the home planet, m/s.

var world: IgnWorldView


func before() -> void:
	world = IgnWorldView.new()
	world.system = load("res://bodies/home_system.tres")
	tree.root.add_child(world)


func after() -> void:
	world.free()


func test_jet_comparative_flights() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	var elevation := world.get_height_of(Vector3.ZERO)
	for title: StringName in CRAFT:
		var design := _design(title)
		var desk := Node3D.new()
		var facts := RocketFacts.new()
		facts.read(design, design.build_parts(desk))
		check(facts.is_ready() and facts.get_mistake().is_empty(), "%s: valid in hangar" % title)
		desk.free()
		var plane := design.build()
		plane.world = world
		tree.root.add_child(plane)
		plane.set_process(false)
		plane.set_physics_process(false)
		plane.gear_up = true
		plane._update_shape()
		while not plane.core.is_shape_ready():
			await tree.process_frame
		check(plane.aircraft and plane.gear_up, "%s: gear stowed" % title)
		for height: float in [1500.0, 3000.0, 5000.0]:
			world.place(&"home", Villages.PAD.x, Villages.PAD.y, height - elevation)
			var dry := _profile(title, plane.core.copy(), height, false)
			var wet := _profile(title, plane.core.copy(), height, true)
			var label := "%s at %d m" % [title, height]
			check(wet.final > dry.final and wet.used > dry.used, "%s: reheat gains speed and costs fuel" % label)
			if height <= 3000.0:
				check(wet.final > 1.0, "%s: boosted transonic acceleration" % label)
			if title in [&"Raven", &"Raven Mk II", &"Raven fixed"]:
				check(wet.final > 1.2, "%s: passes the onset of spike travel" % label)
				if height <= 3000.0:
					check(dry.final > 1.0, "%s: also crosses Mach 1 dry" % label)
			await tree.process_frame
		plane.free()


func _design(title: StringName) -> VesselDesign:
	var design: VesselDesign
	if title == &"Raven fixed":
		design = ReadyMade.get_design(&"Raven")
		for part in design.parts:
			if part.id == &"intake_adjustable":
				part.id = &"intake_fixed" # Same Bottom socket.
				part.name = part.name.replace("Adjustable", "Fixed")
	elif title == &"Peregrine wall":
		design = ReadyMade.get_design(&"Peregrine")
		design.put_around(&"intake_adjustable", 1, 1, PI / 2, 4.5)
	else:
		design = ReadyMade.get_design(title)
	design.order_stages()
	return VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(design.to_dictionary())))


func _forces(core: IgnVessel, speed: float, pitch: float, stick: float, radius: float) -> Vector3:
	var basis := Basis(Vector3.LEFT, Vector3.BACK, Vector3.UP) * Basis(Vector3.RIGHT, pitch)
	# Place the centre of mass at the requested height. Follow the curvature of the planet.
	var pose := Transform3D(basis, -(basis * core.get_center_of_mass()))
	core.from_body(world, pose, Vector3.BACK * speed, Vector3.RIGHT * speed / radius)
	core.turn = Vector3(stick, 0, 0)
	var push := core.get_push(world, 0.0)
	return Vector3(push[0].z, push[0].y + core.get_mass() * speed * speed / radius, -push[1].x)


func _trim(core: IgnVessel, speed: float, radius: float) -> Vector2:
	# Balance normal force and pitch moment. No time passes or fuel burns in these samples.
	var pitch := 0.0
	var stick := 0.0
	for iteration in 12:
		var base := _forces(core, speed, pitch, stick, radius)
		if absf(base.y) < 1.0 and absf(base.z) < 1.0:
			break
		var a := (_forces(core, speed, pitch + .0002, stick, radius) - base) / .0002
		var b := (_forces(core, speed, pitch, stick + .001, radius) - base) / .001
		var det := a.y*b.z - a.z*b.y
		if absf(det) < .0001:
			break
		pitch += clampf((base.z*b.y - base.y*b.z)/det, -.04, .04)
		stick += clampf((base.y*a.z - base.z*a.y)/det, -.2, .2)
	var residual := _forces(core, speed, pitch, stick, radius)
	check(absf(residual.y) < 5.0 and absf(residual.z) < 5.0, "trim converges at %.1f m/s" % speed)
	return Vector2(pitch, stick)


func _profile(title: StringName, core: IgnVessel, height: float, boosted: bool) -> Dictionary:
	core.activate_stage()
	core.throttle = 1.0
	core.afterburner = boosted
	core.hold = IgnVessel.HOLD_OFF
	var radius := world.get_body_def().radius_km * 1000.0 + height
	var trim := _trim(core, START_SPEED, radius)
	var at := core.get_instruments(world)
	var initial: float = at.total_fuel
	var label := "%s at %d m, boost %s" % [title, height, boosted]
	check_near(at.mach, 0.70, 0.001, "matched airspeed")
	var deviation := 0.0
	var clearance := INF
	var crossing := -1.0
	var peak := 0.0
	var names := core.get_part_names()
	for step in range(1, HZ * SECONDS + 1):
		if step % 60 == 0: # Twice per second, trim a copy at the new speed and fuel load.
			var predictor := core.copy()
			predictor.throttle = 1.0
			predictor.afterburner = boosted
			predictor.hold = IgnVessel.HOLD_OFF
			trim = _trim(predictor, at.surface_speed, radius)
		var up: Vector3 = at.up
		var pitch := asin(clampf(at.nose.dot(up), -1.0, 1.0))
		var slope := asin(clampf(at.vertical_speed / maxf(at.surface_speed, 1), -1.0, 1.0))
		var desired := clampf((height - at.height) * 0.0006, -0.04, 0.04)
		# Fixed A8.2e reference envelope, not the manual jet stick. No control over position, velocity or yaw.
		var limit := clampf(4200.0 / maxf(at.air_pressure, 1), 0.12, 1.0)
		var elevator := trim.y + 3.0 * (desired + trim.x - pitch) + 1.5 * (desired - slope)
		var axes := Basis(at.turn)
		var bank := atan2(-axes.x.dot(up), axes.z.dot(up))
		core.turn = Vector3(clampf(elevator, -limit, limit), clampf(-bank * 0.35, -limit, limit), 0)
		var alive := core.fly(world, 1.0 / HZ, true)
		at = core.get_instruments(world)
		if not alive or core.overheated() or at.total_fuel <= 0.0:
			check(false, "%s: impact, overheating or fuel exhaustion at %.2f s" % [label, float(step) / HZ])
			break
		deviation = maxf(deviation, absf(at.height - height))
		clearance = minf(clearance, at.ground_height)
		if crossing < 0.0 and at.mach >= 1.0:
			crossing = float(step) / HZ
			check(absf(at.vertical_speed) < 2.0, "%s: not a dive at Mach 1" % label)
		if step % HZ == 0:
			for key in names:
				peak = maxf(peak, core.get_part_state(key).temperature)
	check(deviation < 5.0 and clearance > 1000.0, "%s: level and clear of terrain" % label)
	check(peak > 293.15 and at.reheat == boosted, "%s: thermal and engine models active" % label)
	check(at.mach > 0.7 and at.total_fuel < initial, "%s: accelerates on fuel" % label)
	return {"final": at.mach, "used": initial - at.total_fuel}


# A8.3a. Start in level trim rotated into a dive or bank. Hold the actual pitch
# action; no attitude reset, bank correction or further trimming after entry.
func test_jet_manual_pitch() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	var elevation := world.get_height_of(Vector3.ZERO)
	for title: StringName in [&"Peregrine", &"Raven", &"Raven Mk II"]:
		var pilot := await _manual_pilot(title)
		var plane := pilot.vessel
		var initial := plane.core
		world.place(&"home", Villages.PAD.x, Villages.PAD.y, 1500.0 - elevation)
		for att in [false, true]:
			pilot.holds = att
			var label := "%s, ATT %s" % [title, att]
			for speed: float in [238.0, 340.0]:
				plane.core = initial.copy()
				var dive := _pull(pilot, speed, 15, 0)
				check(dive.loss < 130 and dive.vertical >= 0, "%s: recover at %d m/s" % [label, speed])
			plane.core = initial.copy()
			var steep := _pull(pilot, 340, 30, 0)
			check(steep.loss < 500 and steep.vertical >= 0, "%s: steeper dive" % label)
			plane.core = initial.copy()
			var turn := _pull(pilot, 340, 0, 60)
			check(turn.heading > 11 and turn.loss < 0, "%s: bank and pull" % label)
			plane.core = initial.copy()
			var gentle := _pull(pilot, 340, 0, 60, 0.5)
			check(gentle.heading > 1 and gentle.heading < turn.heading, "%s: partial pitch" % label)
			plane.core = initial.copy()
			var data := plane.core.write()
			for part in data.parts:
				part.fuel *= 0.25
			plane.core.read(data)
			var fast := _pull(pilot, 459, 15, 0)
			check(fast.loss < 180 and fast.vertical >= 0, "%s: supersonic, light" % label)
		plane.core = initial
		pilot.free()
		plane.free()


func _pull(pilot: Pilot, speed: float, dive: int, bank: int, input := 1.0) -> Dictionary:
	var plane := pilot.vessel
	var core := plane.core
	core.activate_stage()
	core.throttle = 1.0
	core.afterburner = true
	core.hold = IgnVessel.HOLD_OFF
	var radius := world.get_body_def().radius_km * 1000.0 + 1500.0
	var trim := _trim(core, speed, radius)
	var path := Basis(Vector3.LEFT, Vector3.BACK, Vector3.UP) * Basis(Vector3.RIGHT, -deg_to_rad(dive))
	var axes := path * Basis(Vector3.UP, deg_to_rad(bank)) * Basis(Vector3.RIGHT, trim.x)
	core.from_body(world, Transform3D(axes, -(axes * core.get_center_of_mass())), path.y * speed, Vector3.RIGHT * speed / radius)
	core.get_push(world, 0.0)
	plane.instruments = core.get_instruments(world)
	var peak := 0.0
	var alive := true
	Input.action_press(&"pitch_up", input)
	for tick in (12 if dive > 0 else 2) * HZ:
		if tick % 2 == 0:
			pilot._process(2.0 / HZ)
		alive = core.fly(world, 1.0 / HZ, true)
		plane.instruments = core.get_instruments(world)
		peak = maxf(peak, plane.instruments.load)
		if not alive or plane.instruments.ground_height <= 0 or (dive > 0 and plane.instruments.vertical_speed >= 0):
			break
	Input.action_release(&"pitch_up")
	var at := plane.instruments
	var heading := rad_to_deg(atan2(at.surface_direction.dot(at.east), -at.surface_direction.dot(at.north)))
	check(alive and at.ground_height > 0 and peak < 10, "clear of terrain without excessive load")
	pilot._process(2.0 / HZ)
	check(core.turn == Vector3.ZERO, "release returns pitch to neutral")
	check(core.hold == (IgnVessel.HOLD_ATTITUDE if pilot.holds else IgnVessel.HOLD_OFF), "ATT switch retained")
	return {"loss": 1500.0 - at.height, "heading": absf(heading), "vertical": at.vertical_speed}


func _manual_pilot(title: StringName) -> Pilot:
	var plane := _design(title).build()
	plane.world = world
	tree.root.add_child(plane)
	plane.set_process(false)
	plane.set_physics_process(false)
	plane.gear_up = true
	plane._update_shape()
	while not plane.core.is_shape_ready():
		await tree.process_frame
	var pilot := Pilot.new()
	pilot.vessel = plane
	pilot.active = true
	return pilot


# A8.3b. One second on the control, one second released. Measure track separately from heading.
func test_jet_manual_lateral() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	var elevation := world.get_height_of(Vector3.ZERO)
	for title: StringName in [&"Peregrine", &"Raven", &"Raven Mk II"]:
		var pilot := await _manual_pilot(title)
		var plane := pilot.vessel
		var initial := plane.core
		for att in [false, true]:
			pilot.holds = att
			var label := "%s, ATT %s" % [title, att]
			world.place(&"home", Villages.PAD.x, Villages.PAD.y, 1500.0 - elevation)
			for side in ["left", "right"]:
				var sign_of_turn := 1.0 if side == "right" else -1.0
				plane.core = initial.copy()
				var roll := _lateral(pilot, 1500, 340, "roll_" + side, 1.0)
				check(sign_of_turn * roll.bank > 45 and absf(roll.bank) < 120, "%s: roll %s" % [label, side])
				check(absf(roll.rate) < 10, "%s: roll subsides after release" % label)
				plane.core = initial.copy()
				var yaw := _lateral(pilot, 1500, 340, "yaw_" + side, 1.0)
				check(sign_of_turn * yaw.track > 0.45 and sign_of_turn * yaw.nose > 0.8, "%s: yaw %s" % [label, side])
				check(yaw.slip < 4 and absf(yaw.bank) < 15, "%s: bounded rudder coupling" % label)
				plane.core = initial.copy()
				var gentle := _lateral(pilot, 1500, 340, "roll_" + side, 0.5)
				check(sign_of_turn * gentle.bank > 5 and absf(gentle.bank) < absf(roll.bank), "%s: partial roll" % label)
			world.place(&"home", Villages.PAD.x, Villages.PAD.y, 5000.0 - elevation)
			plane.core = initial.copy()
			var data := plane.core.write()
			for part in data.parts:
				part.fuel *= 0.25
			plane.core.read(data)
			var high := _lateral(pilot, 5000, 238, &"roll_right", 1.0)
			check(high.bank > 30 and high.rollrate < 150, "%s: thin-air roll" % label)
		plane.core = initial
		pilot.free()
		plane.free()


func _lateral(pilot: Pilot, height: float, speed: float, action: StringName, amount: float) -> Dictionary:
	var plane := pilot.vessel
	var core := plane.core
	core.activate_stage()
	core.throttle = 1.0
	core.afterburner = true
	core.hold = IgnVessel.HOLD_OFF
	var radius := world.get_body_def().radius_km * 1000.0 + height
	_trim(core, speed, radius)
	plane.instruments = core.get_instruments(world)
	var result := {}
	var peak_slip := 0.0
	var peak_rate := 0.0
	Input.action_press(action, amount)
	for tick in 2 * HZ:
		if tick == HZ:
			Input.action_release(action)
		if tick % 2 == 0:
			pilot._process(2.0 / HZ)
		var alive := core.fly(world, 1.0 / HZ, true)
		plane.instruments = core.get_instruments(world)
		var at := plane.instruments
		var basis := Basis(at.turn)
		var spin := basis.inverse() * core.get_ground_spin(world)
		peak_rate = maxf(peak_rate, absf(rad_to_deg(spin.y)))
		peak_slip = maxf(peak_slip, absf(rad_to_deg(asin(at.air_velocity.normalized().x))))
		if not alive:
			check(false, "impact")
			break
		if tick == HZ - 1:
			result.bank = rad_to_deg(atan2(-basis.x.dot(at.up), basis.z.dot(at.up)))
			result.nose = rad_to_deg(atan2(at.nose.dot(Vector3.LEFT), at.nose.dot(Vector3.BACK)))
			result.track = rad_to_deg(atan2(at.surface_direction.dot(Vector3.LEFT), at.surface_direction.dot(Vector3.BACK)))
		if tick == 2 * HZ - 1:
			result.rate = rad_to_deg(spin.y)
	Input.action_release(action)
	result.slip = peak_slip
	check(core.turn == Vector3.ZERO, "lateral release returns to neutral")
	result.rollrate = peak_rate
	return result


## The air and ground paths must agree on the pack's clock, including aborts.
func test_brake_chute_in_flight() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 1000.0)
	var design := ReadyMade.get_design(&"Raven")
	design.remove([2])
	var tail := design.attach(&"brake_chute_tail", &"Top", 1, &"Bottom")
	var part := design.parts[tail].name
	var plane := design.build()
	plane.world = world
	world.add_child(plane)
	plane.set_process(false)
	plane.set_physics_process(false)
	while not plane.core.is_shape_ready():
		await tree.process_frame
	var axes := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
	var pose := Transform3D(axes, Vector3.ZERO)
	var core := plane.core
	core.hold = IgnVessel.HOLD_OFF
	core.from_body(world, pose, Vector3.FORWARD * 60.0, Vector3.ZERO)
	core.activate_stage()
	core.throttle = 0.0
	check(plane.chute_is_closed(), "staging does not open the brake chute")
	var plain := core.copy()
	check(core.set_brake_chutes(true) and not plane.chute_is_closed(), "explicit airborne deployment")
	check(core.fly(world, 0.2), "extract bag")
	check_near(core.get_part_state(part).brake_chute_open, 0.0, 0.0001, "no initial drag area")
	check(core.fly(world, 0.4), "inflate in free flight")
	var saved := core.write()
	check_near(core.get_part_state(part).brake_chute_open, 0.5, 0.0001, "half radius after 0.6 s")
	check(core.set_brake_chutes(false) and plane.chute_is_closed(), "go-around removes drag")
	check(not core.set_brake_chutes(true), "no midair reuse")
	var spent := core.write()
	core.read(saved)
	check_near(core.get_part_state(part).brake_chute_open, 0.5, 0.0001, "partial inflation restored")
	check(core.fly(world, 0.4) and plain.fly(world, 1.0), "matched one-second glide")
	var state := core.get_part_state(part)
	check(state.brake_chute_state == BrakeChuteModule.State.OPEN and state.brake_chute_open == 1.0, "fully open")
	check(not state.chute_armed and state.chute_open == 0.0, "no recovery chute state")
	check(core.get_ground_velocity(world).length() < plain.get_ground_velocity(world).length() - 0.5, "slower than stowed")
	core.read(spent)
	check(not core.set_brake_chutes(true), "restoring a spent pack does not refill it")
	plane.free()


## Hold the aircraft over the strip. Step the real pack timers without moving
## the camera, including frames skipped between deployment and repacking.
func test_brake_chute_visuals() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.24)
	for title: StringName in [&"Peregrine", &"Raven", &"Raven Mk II"]:
		var design := ReadyMade.get_design(title)
		if title == &"Peregrine":
			var right := design.put_around(&"brake_chute_pod", 1, 1, deg_to_rad(60), 0.25)[0]
			_mirror_pod(design, right)
		else:
			design.remove([2])
			design.attach(&"brake_chute_tail", &"Top", 1, &"Bottom")
		design.order_stages()
		var plane := design.build()
		plane.world = world
		world.add_child(plane)
		plane.set_process(false)
		plane.set_physics_process(false)
		while not plane.core.is_shape_ready():
			await tree.process_frame
		var pose := Transform3D(Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP), Vector3.UP * 1.47)
		plane.put(pose)
		var core := plane.core
		core.from_body(world, pose, Vector3.FORWARD * 50.0, Vector3.ZERO)
		var packs := plane.find_children("*", "BrakeChuteModule", true, false)
		var pack := packs[0] as BrakeChuteModule
		var housing := pack.get_parent() as RocketPart
		var door := housing.get_node("Hatch") as MeshInstance3D
		var closed := door.transform
		var skin := housing.wind_faces_of(housing.get_node("Model"))
		check(not pack._rig and core.set_brake_chutes(true), title + ": deploy from stowed")
		for step in range(1, 21):
			core.get_push(world, 0.05)
			plane.instruments = core.get_instruments(world)
			for chute: BrakeChuteModule in packs:
				chute.show_state(core.get_part_state(chute.get_parent().name), plane)
			if step == 1:
				check(not door.transform.is_equal_approx(closed) and not pack._rig.visible, "lid first")
			if step < 3:
				continue
			var cloth := pack._rig.cloth
			var width := cloth.global_basis.x.length()
			check(cloth.visible and cloth.global_position.y > cloth.global_basis.y.length(), title + ": skirt above strip")
			if packs.size() == 2:
				var other: MeshInstance3D = packs[1]._rig.cloth
				check(cloth.mesh == other.mesh and absf(cloth.global_position.x - other.global_position.x) > 2.0 * width, "separate mirrored skirts")
			if step == 4:
				check(width < 0.10, "extracted but still folded")
			if step == 12:
				check_near(width / pack.canopy_radius, 0.5, 0.02, "radius follows half inflation")
		var full := pack._rig.cloth.global_transform
		check_near(full.basis.x.length(), pack.canopy_radius, 0.001, "full radius")
		check(housing.get_own("MeshInstance3D").size() == 2 and skin == housing.wind_faces_of(housing.get_node("Model")), "wind skin unchanged")
		plane.instruments.air_velocity = Vector3(18, 50, 0)
		pack.show_state(core.get_part_state(housing.name), plane)
		check(pack._rig.cloth.global_basis.z.normalized().x < -0.3, "trails the relative wind")
		plane.instruments.air_velocity = Vector3.ZERO
		pack.show_state(core.get_part_state(housing.name), plane)
		var low := pack._rig.cloth.global_transform
		check(low.origin.y < full.origin.y and low.basis.y.length() < full.basis.y.length() * 0.2, "sag before parking")
		core.begin_rest(world)
		core.get_push(world, 0.6)
		pack.show_state(core.get_part_state(housing.name), plane)
		check(pack._rig.cloth.global_position.z < low.origin.z and pack._rig.visible, "reeling in")
		core.get_push(world, 0.4)
		pack.show_state(core.get_part_state(housing.name), plane)
		check(not pack._rig and door.transform.is_equal_approx(closed), "closed after one second")
		check(core.set_brake_chutes(true), "second cycle")
		core.get_push(world, 0.4)
		pack.show_state(core.get_part_state(housing.name), plane)
		check(pack._rig.visible and core.set_brake_chutes(false), "abort during inflation")
		pack.show_state(core.get_part_state(housing.name), plane)
		core.begin_rest(world)
		pack.show_state(core.get_part_state(housing.name), plane)
		check(not pack._rig and door.transform.is_equal_approx(closed), "spent canopy stays hidden on parking")
		plane.free()


func _mirror_pod(design: VesselDesign, right: int) -> void:
	var left := design.add(&"brake_chute_pod", 1, VesselDesign.mirror_at(design.parts[right].at))
	design.parts[left].reflected = true
	design.link_mirror(right, left, 1)


## A9.0: measure unpowered rollout at the home airfield. The game runway is
## too short for a coast. Repeat its centre 400 m and widen only the test slab
## so the aircraft can drift without steering or running onto the grass.
func test_jet_rollout() -> void:
	await _compare_rollouts(false)


func test_brake_chute_rollout() -> void:
	await _compare_rollouts(true)


func _compare_rollouts(fitted: bool) -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.24)
	var strip := preload("res://world/runway.gd").new()
	strip.position.x = 80.0
	world.add_child(strip)
	for child in strip.get_children():
		if child is CollisionShape3D:
			child.shape.size.x = 100.0
	# Preload the full track. A pause to stream ground would look like an
	# instantaneous stop to the accelerometer, especially across a wrap.
	var markers: Array[Node3D] = []
	for z in range(-208, 240, 32):
		var marker := Node3D.new()
		marker.position = Vector3(strip.position.x, 1, z)
		world.add_child(marker)
		world.keep_solid_near(marker, 40.0)
		markers.append(marker)
	while not markers.all(world.is_solid_near):
		await tree.process_frame

	# Accelerate wall time without lengthening Jolt or flight-core steps.
	var old_rate := Engine.physics_ticks_per_second
	var old_scale := Engine.time_scale
	Engine.physics_ticks_per_second = HZ * 16
	Engine.time_scale = 16.0
	for title: StringName in [&"Peregrine", &"Raven", &"Raven Mk II"]:
		var design := ReadyMade.get_design(title)
		var start: Vector3 = strip.position + strip.START
		if fitted:
			# A9.1 fit fixtures, not changes to the stock aircraft.
			if title == &"Peregrine":
				# Test one shoulder first, then cancel its yaw with a mirrored pair.
				var right := design.put_around(&"brake_chute_pod", 1, 1, deg_to_rad(60), 0.25)[0]
				design.order_stages()
				var single := await _rollout(design, start, true)
				var pulled := await _rollout(design, start, true, true)
				check(pulled > 0.0 and pulled < single, "single pod shortens the roll")
				_mirror_pod(design, right)
				check(design.find_conflicts().is_empty(), "paired pods fit beside the fin")
			else:
				design.remove([2])
				design.attach(&"brake_chute_tail", &"Top", 1, &"Bottom")
			design.order_stages()
		var braked := await _rollout(design, start, true)
		if fitted:
			var both := await _rollout(design, start, true, true)
			check(both > 0.0 and both < braked, "%s: deploying the chute shortens the roll" % title)
		else:
			var coast := await _rollout(design, start, false)
			check(coast > braked and braked > 0.0, "%s: wheel brakes shorten the roll" % title)
	Engine.physics_ticks_per_second = old_rate
	Engine.time_scale = old_scale


func _rollout(design: VesselDesign, origin: Vector3, brake: bool, deploy := false) -> float:
	var label := "%s %s" % [design.title, "brakes" if brake else "coast"]
	if deploy:
		label += " + chute"
	var plane := design.build()
	plane.world = world
	world.add_child(plane)
	var packs := plane.find_children("*", "BrakeChuteModule", true, false)
	if not packs.is_empty():
		label += " (%d fitted)" % packs.size()
	plane.set_process(false)
	while not plane.core.is_shape_ready():
		await tree.process_frame
	var clearance := 0.0
	for gear in plane.landing_gear:
		var hub: Vector3 = plane._place_of(gear) * gear.axle
		clearance = maxf(clearance, gear.TYRE - hub.z)
	var axes := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
	var pose := Transform3D(axes, origin + Vector3.UP * (clearance + 0.005))
	plane.put(pose)
	plane.core.hold = IgnVessel.HOLD_OFF
	plane.core.throttle = 0.0
	plane.core.from_body(world, pose, Vector3.FORWARD * 51.5, Vector3.ZERO)
	plane._change_state(Vessel.State.TOUCHING)
	# The wind table and terrain are ready. No need to stream new tiles for a
	# stationary strip. The vessel's normal physics callback stays enabled.
	world.set_process(false)
	for tick in 6 * HZ:
		await tree.physics_frame
		if -plane.linear_velocity.z <= 50.0:
			break
	var speed := -plane.linear_velocity.z
	var start := plane.to_global(plane.center_of_mass)
	check_near(speed, 50.0, 0.01, label + ": entry speed after suspension settles")
	check(plane.wheels_down == 3, label + ": all wheels loaded at entry")
	plane.brakes = brake
	if deploy:
		check(plane.core.set_brake_chutes(true), label + ": deploy at measurement gate")

	# Report a single-tick peak and a rolling quarter-second peak separately.
	const WINDOW := HZ / 4
	var history := PackedFloat64Array()
	history.resize(WINDOW)
	history.fill(speed)
	var peak := 0.0
	var sustained := 0.0
	var drift := 0.0
	var distance := 0.0
	var offset := 0.0
	var elapsed := 0.0
	var grounded := true
	for tick in 300 * HZ:
		await tree.physics_frame
		elapsed = float(tick + 1) / HZ
		var center := plane.to_global(plane.center_of_mass)
		distance = offset + start.z - center.z
		drift = maxf(drift, absf(center.x - start.x))
		if plane.state != Vessel.State.TOUCHING or plane._waits or drift > 45.0:
			break
		grounded = grounded and plane.wheels_down > 0
		var now := -plane.linear_velocity.z
		peak = maxf(peak, (speed - now) * HZ)
		sustained = maxf(sustained, (history[tick % WINDOW] - now) * HZ / WINDOW)
		history[tick % WINDOW] = now
		speed = now
		if center.z < -200.0:
			# Translate only along the strip; retain lateral drift, pose and velocities.
			plane.global_position.z += 400.0
			offset += 400.0
	print("Rollout %s: %.2f m, RESTING %.2f s, peak %.2f m/s², 250 ms %.2f m/s², lateral %.3f m" % [
		label, distance, elapsed, peak, sustained, drift])
	check(not plane._waits and grounded, label + ": uninterrupted ground roll")
	check(plane.is_resting and plane.wheels_down == 3, label + ": parked on all wheels")
	if brake:
		if deploy and packs.size() == 1 and packs[0].get_parent().goes_on_walls:
			# Diagnostic, not a stock fit: an unopposed off-axis pull should turn the jet.
			check(offset == 0.0 and drift > 1.0 and drift < 10.0, label + ": asymmetric yaw on strip")
		else:
			check(offset == 0.0 and drift < 1.0, label + ": stable tracking within original strip")
	if deploy and plane.is_resting:
		for pack in packs:
			var state := plane.core.get_part_state(pack.get_parent().name)
			check(state.brake_chute_state == BrakeChuteModule.State.REPACKING, label + ": stop starts repack")
		check(not plane.core.set_brake_chutes(true), label + ": cannot interrupt repack")
		# The track clock is frozen during the benchmark. Advance parked time explicitly.
		world.time_days += 1.1 / 86400.0
		plane.core.keep(world)
		check(plane.core.set_brake_chutes(true), label + ": same pack available again")
	plane.free()
	return distance
