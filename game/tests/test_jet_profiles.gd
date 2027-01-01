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


## A12.0: open-loop keyboard response. Each manoeuvre and its hands-off
## reference start from the same full-fuel snapshot, not the last trial.
const CONTROL_KEYS := [[&"pitch_up", &"pitch_down"], [&"roll_right", &"roll_left"], [&"yaw_right", &"yaw_left"]]
const CONTROL_WINDOW := 3 * HZ


func test_aircraft_control_baseline() -> void:
	await _control_trials(false)


func test_surface_powered_cruise() -> void:
	await _control_trials(true)


## A12.5: paired with the existing full-fuel, ATT-off tests. Use a
## separate hands-off trajectory at each combination of fuel and ATT.
func test_matched_controls_full_att() -> void:
	await _control_trials(false, true)
	await _control_trials(true, true)


func test_matched_controls_light_manual() -> void:
	await _control_trials(false, false, 0.25)
	await _control_trials(true, false, 0.25)


func test_matched_controls_light_att() -> void:
	await _control_trials(false, true, 0.25)
	await _control_trials(true, true, 0.25)


func _control_trials(powered: bool, att := false, fuel := 1.0) -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	var elevation := world.get_height_of(Vector3.ZERO)
	for title: StringName in [&"Skylark", &"Peregrine", &"Peregrine Mk II", &"Raven", &"Raven Mk II"]:
		var plane := await _gear_up_plane(title)
		var pilot := Pilot.new()
		pilot.vessel = plane
		pilot.active = true
		pilot.holds = att
		var full_fuel := plane.get_fuel()
		if fuel < 1.0:
			var saved := plane.core.write()
			for part: Dictionary in saved.parts:
				part.fuel *= fuel
			plane.core.read(saved)
		var prop := title == &"Skylark"
		for approach in [false, true]:
			if powered and approach:
				continue
			var height := 300.0 if approach else 1500.0
			var speed := (30.0 if prop else 60.0) if approach else (36.0 if prop else START_SPEED)
			world.place(&"home", Villages.PAD.x, Villages.PAD.y, height - elevation)
			plane.gear_up = not approach and not prop
			plane._update_shape()
			while not plane.core.is_shape_ready():
				await tree.process_frame
			var initial := plane.core
			var seed := initial.copy()
			seed.activate_stage()
			seed.hold = IgnVessel.HOLD_ATTITUDE if att else IgnVessel.HOLD_OFF
			# A12.0 copied the vessel without the controls, so its CSV is idle at both speeds.
			seed.throttle = (0.70 if prop else 0.60) if powered else 0.0
			seed.afterburner = false
			var radius := world.get_body_def().radius_km * 1000.0 + height
			_forces(seed, speed, deg_to_rad(5.0 if approach else 0.0), 0.0, radius)
			var at := seed.get_instruments(world)
			check_near(at.total_fuel, full_fuel * fuel, 0.01, "matched entry fuel")
			check_near(at.height, height, 0.1, "matched entry height")
			check_near(at.surface_speed, speed, 0.1, "matched entry speed")
			var condition := "approach" if approach else ("powered" if powered else "cruise")
			var label := "%s,%s,%d" % [title, condition, speed]
			# Retain the A12.0 row format for the original comparison group.
			var prefix := "A12.0" if not att and fuel == 1.0 else "A12.5,%d,%d" % [int(att), int(fuel * 100)]
			print("Entry,", label, ",", at.total_fuel, ",", at.height, ",", seed.throttle)
			var neutral := _surface_angles(seed)
			var reference := _control_trace(pilot, seed, 0, 0, false, neutral)
			for axis in 3:
				for ticks in [6, 12, 30, 60, -30]:
					var reverse: bool = ticks < 0
					var duration := absi(ticks)
					var rates := _control_trace(pilot, seed, axis, duration, reverse, neutral)
					var release := duration * (2 if reverse else 1)
					var trial := "%s,%s,%s" % [label, ["pitch", "roll", "yaw"][axis], "reverse" if reverse else str(duration)]
					_measure_control(prefix + "," + trial, rates, reference, axis, release, reverse)
			plane.core = initial
			await tree.process_frame
		pilot.free()
		plane.free()


func _surface_angles(core: IgnVessel) -> PackedFloat64Array:
	var result := PackedFloat64Array()
	for name in core.get_part_names():
		var angles: Variant = core.get_part_state(name).get("deflection")
		if angles is PackedFloat64Array:
			result.append_array(angles)
		elif angles is float:
			result.append(angles)
	return result


func _control_trace(pilot: Pilot, seed: IgnVessel, axis: int, duration: int, reverse: bool,
		neutral: PackedFloat64Array) -> Dictionary:
	var plane := pilot.vessel
	var core := seed.copy()
	core.throttle = seed.throttle
	core.afterburner = false
	core.hold = seed.hold
	plane.core = core
	plane.instruments = core.get_instruments(world)
	var positive: StringName = CONTROL_KEYS[axis][0]
	var negative: StringName = CONTROL_KEYS[axis][1]
	var rates := PackedVector3Array()
	var travel := PackedFloat64Array()
	var release := duration * (2 if reverse else 1)
	if duration > 0:
		Input.action_press(positive)
	var alive := true
	for tick in CONTROL_WINDOW + HZ / 2:
		if tick == duration:
			Input.action_release(positive)
			if reverse:
				Input.action_press(negative)
		if reverse and tick == 2 * duration:
			Input.action_release(negative)
		if tick % 2 == 0:
			pilot._process(2.0 / HZ)
		alive = core.fly(world, 1.0 / HZ, true) and alive
		plane.instruments = core.get_instruments(world)
		var local := Basis(plane.instruments.turn).inverse() * core.get_ground_spin(world)
		rates.append(local * (180.0 / PI))
		if duration > 0 and tick in [0, release - 1, release]:
			travel.append(_largest_travel(core, neutral))
	Input.action_release(positive)
	Input.action_release(negative)
	check_near(core.throttle, seed.throttle, 0.00001, "matched throttle")
	check(alive and plane.instruments.ground_height > 0, "complete response window airborne")
	check(core.turn == Vector3.ZERO and core.hold == seed.hold, "neutral after release, ATT unchanged")
	return {"rates": rates, "travel": travel}


func _measure_control(label: String, trace: Dictionary, idle: Dictionary, axis: int, release: int, reverse: bool) -> void:
	var rates: PackedVector3Array = trace.rates
	var reference: PackedVector3Array = idle.rates
	var hinge: PackedFloat64Array = trace.travel
	check(hinge[1] > 0.0, label + ": surface moved")
	var peak := 0.0
	var rate_at_release := 0.0
	var last_outside := -1
	var crossing := -1
	var travel := 0.0
	var overshoot := 0.0
	var direction := 1.0 if rates[0][axis] >= reference[0][axis] else -1.0
	for i in release + CONTROL_WINDOW:
		var rate: float = (rates[i][axis] - reference[i][axis]) * direction
		if i < release:
			peak = maxf(peak, absf(rate))
			rate_at_release = rate
			if reverse and i >= release / 2 and crossing < 0 and rate < 0:
				crossing = i + 1 - release / 2
		else:
			# Extra rotation in the release direction, not an Euler angle.
			travel += rate * signf(rate_at_release) / HZ
			overshoot = maxf(overshoot, travel)
			if absf(rate) > maxf(1.0, peak * 0.05):
				last_outside = i - release
	var settled := last_outside + 1
	if settled > CONTROL_WINDOW - HZ / 4:
		settled = -1 # Require at least 250 ms of confirmed settling.
	check(peak > 0.01 and is_finite(overshoot), label + ": finite response")
	print(label, ",%.3f,%.3f,%.3f,%d,%d,%.3f,%.3f,%.3f" % [
		peak, rate_at_release, overshoot, settled, crossing, hinge[0], hinge[1], hinge[2]])


## A12.3: exercise the actual keyboard path at low pressure. Two 50 ms
## pulses separated by one 60 Hz frame should be distinct, not latched.
func test_surface_keyboard_modulation() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 300.0)
	for title: StringName in [&"Skylark", &"Peregrine", &"Peregrine Mk II", &"Raven", &"Raven Mk II"]:
		var pilot := await _manual_pilot(title)
		pilot.holds = false
		var plane := pilot.vessel
		var core := plane.core
		plane.put(Transform3D.IDENTITY)
		var neutral := _surface_angles(core)
		var first := 0.0
		for pulse in 2:
			Input.action_press(&"roll_right")
			pilot._process(1.0 / 60)
			core.get_push(world, 0.05)
			var peak := _largest_travel(core, neutral)
			check(peak > 0.0, "short press moves ailerons or elevons")
			if pulse == 0:
				first = peak
			else:
				check_near(peak, first, 0.001, "equal taps reach equal travel")
			Input.action_release(&"roll_right")
			pilot._process(1.0 / 60)
			core.get_push(world, 1.0 / 60)
			check_near(_largest_travel(core, neutral), 0.0, 0.001, "centred between taps")
		Input.action_press(&"roll_right", 0.5)
		pilot._process(1.0 / 60)
		core.get_push(world, 0.25)
		var half := _largest_travel(core, neutral)
		Input.action_press(&"roll_right", 1.0)
		pilot._process(1.0 / 60)
		core.get_push(world, 0.25)
		var full := _largest_travel(core, neutral)
		check_near(half, 0.5 * full, 0.001, "half input holds half travel")
		if title.begins_with("Raven"):
			Input.action_press(&"pitch_up")
			pilot._process(1.0 / 60)
			core.get_push(world, 0.25)
			var centred := 0
			var limited := 0
			for name in core.get_part_names():
				var wing := plane.get_part(name) as WingPart
				if wing and wing.settings.get("role", 0) == 4:
					var angle: Variant = core.get_part_state(name).deflection
					var values := angle as PackedFloat64Array if angle is PackedFloat64Array else PackedFloat64Array([angle])
					for value in values:
						centred += int(is_zero_approx(value))
						limited += int(is_equal_approx(absf(rad_to_deg(value)), 24.0))
			check(centred > 0 and centred == limited, "mixed elevons cancel on one wing and saturate on the other")
			Input.action_release(&"pitch_up")
		Input.action_release(&"roll_right")
		pilot._process(1.0 / 60)
		pilot.free()
		plane.free()


func _largest_travel(core: IgnVessel, neutral: PackedFloat64Array) -> float:
	var angles := _surface_angles(core)
	var largest := 0.0
	for i in angles.size():
		largest = maxf(largest, absf(rad_to_deg(angles[i] - neutral[i])))
	return largest


## Short ATT check before the full A12.4 stability sweep. Measure the last
## second after releasing the keys, not just the first brake on rotation.
func test_surface_hold_release() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	var elevation := world.get_height_of(Vector3.ZERO)
	var height := 1500.0
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, height - elevation)
	var radius := world.get_body_def().radius_km * 1000.0 + height
	for title: StringName in [&"Skylark", &"Peregrine", &"Peregrine Mk II", &"Raven", &"Raven Mk II"]:
		var pilot := await _manual_pilot(title)
		pilot.holds = true
		var plane := pilot.vessel
		var seed := plane.core
		for speed: float in ([36.0] if title == &"Skylark" else [238.0, 340.0]):
			var core := seed.copy()
			plane.core = core
			core.activate_stage()
			core.throttle = 0.7
			core.hold = IgnVessel.HOLD_OFF
			_forces(core, speed, 0.0, 0.0, radius)
			plane.instruments = core.get_instruments(world)
			var peak := 0.0
			var late := 0.0
			var alive := true
			Input.action_press(&"pitch_up")
			Input.action_press(&"roll_right")
			for tick in 4 * HZ:
				if tick == HZ / 4:
					Input.action_release(&"pitch_up")
					Input.action_release(&"roll_right")
				if tick % 2 == 0:
					pilot._process(2.0 / HZ)
				alive = core.fly(world, 1.0 / HZ, true) and alive
				plane.instruments = core.get_instruments(world)
				var rate := rad_to_deg(core.get_ground_spin(world).length())
				if tick < HZ:
					peak = maxf(peak, rate)
				if tick >= 3 * HZ:
					late = maxf(late, rate)
			print("A12.3 ATT %s %.0f m/s: peak %.2f, late %.2f deg/s" % [title, speed, peak, late])
			check(alive and core.hold == IgnVessel.HOLD_ATTITUDE and core.turn == Vector3.ZERO, "ATT resumes on release")
			check(peak > 1.0 and late < 0.25 * peak, "angular rate subsides after release")
		plane.core = seed
		pilot.free()
		plane.free()


## A12.4: establish ATT, command a turn, reverse, release, then make a
## smaller correction after the controller has had time to settle.
func test_surface_att_handoff() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	var elevation := world.get_height_of(Vector3.ZERO)
	for title: StringName in [&"Skylark", &"Peregrine", &"Peregrine Mk II", &"Raven", &"Raven Mk II"]:
		var pilot := await _manual_pilot(title)
		pilot.holds = true
		var plane := pilot.vessel
		var initial := plane.core
		var prop := title == &"Skylark"
		var cases := [Vector3(30, 300, 1), Vector3(36, 1500, 1)] if prop else [
			Vector3(60, 300, 1), Vector3(238, 1500, 1), Vector3(340, 1500, 1),
			Vector3(459, 1500, 0.25), Vector3(340, 5000, 0.25)]
		for entry: Vector3 in cases:
			world.place(&"home", Villages.PAD.x, Villages.PAD.y, entry.y - elevation)
			plane.core = initial.copy()
			plane.gear_up = not prop and entry.y > 300
			if entry.z < 1.0:
				var saved := plane.core.write()
				for part in saved.parts:
					part.fuel *= entry.z
				plane.core.read(saved)
			plane._update_shape()
			while not plane.core.is_shape_ready():
				await tree.process_frame
			var prepared := plane.core
			for hz in [60, 120]:
				plane.core = prepared.copy()
				_att_handoff(pilot, entry.x, entry.y, hz)
		plane.core = initial
		pilot.free()
		plane.free()


func _att_handoff(pilot: Pilot, speed: float, height: float, hz: int) -> void:
	var plane := pilot.vessel
	var core := plane.core
	var label := "%s %.0f m/s %.0f m %d Hz" % [plane.vessel_name, speed, height, hz]
	core.activate_stage()
	core.throttle = 0.7
	core.hold = IgnVessel.HOLD_ATTITUDE
	var radius := world.get_body_def().radius_km * 1000.0 + height
	_forces(core, speed, deg_to_rad(5.0 if height == 300 else 0.0), 0.0, radius)
	plane.instruments = core.get_instruments(world)
	var right := 0.0
	var left := 0.0
	var tap := 0.0
	var late := Vector3.ZERO
	var reference := Quaternion.IDENTITY
	var drift := 0.0
	var alive := true
	for tick in 10 * hz:
		if tick == hz:
			Input.action_press(&"roll_right")
			Input.action_press(&"pitch_up", 0.35)
		if tick == hz + hz / 2:
			Input.action_release(&"roll_right")
			Input.action_release(&"pitch_up")
			Input.action_press(&"roll_left")
		if tick == 2 * hz:
			Input.action_release(&"roll_left")
		if tick == 5 * hz:
			Input.action_press(&"roll_right", 0.5)
		if tick == 5 * hz + hz / 4:
			Input.action_release(&"roll_right")
		if tick % (hz / 60) == 0:
			pilot._process(1.0 / 60)
		alive = core.fly(world, 1.0 / hz, true) and alive
		plane.instruments = core.get_instruments(world)
		var rates := Basis(plane.instruments.turn).inverse() * core.get_ground_spin(world) * (180.0 / PI)
		if tick == hz + hz / 2 - 1:
			right = rates.y
		if tick == 2 * hz - 1:
			left = rates.y
		if tick == 5 * hz + hz / 4 - 1:
			tap = rates.y
		if tick == 8 * hz:
			reference = plane.instruments.turn
		if tick >= 8 * hz:
			late = late.max(rates.abs())
			drift = maxf(drift, rad_to_deg(reference.angle_to(plane.instruments.turn)))
	print("A12.4 %s: right %.2f left %.2f tap %.2f late %s drift %.3f" % [label, right, left, tap, late, drift])
	check(late.length() < 1.5 and drift < 2.0, label + ": settled without sustained rotation")
	check(alive and plane.instruments.ground_height > 0.0, label + ": airborne")
	check(right > 0 and left < 0 and tap > 0, label + ": manual commands take priority")
	check(core.turn == Vector3.ZERO and core.hold == IgnVessel.HOLD_ATTITUDE, label + ": released into ATT")


## A12.1: no extra travel from force sampling or end-of-flight instrumentation.
func test_surface_step_timing() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 300.0 - world.get_height_of(Vector3.ZERO))
	var plane := await _gear_up_plane(&"Peregrine")
	for airborne in [false, true]:
		for hz in [60, 120]:
			var core := plane.core.copy()
			core.hold = IgnVessel.HOLD_OFF
			var radius := world.get_body_def().radius_km * 1000.0 + 300.0
			_forces(core, 60.0, 0.0, 0.0, radius)
			core.set_jet_turn(Vector3.RIGHT)
			for i in int(hz / 20):
				if airborne:
					check(core.fly(world, 1.0 / hz, true), "in flight")
				else:
					core.get_push(world, 1.0 / hz)
			var angles := _surface_angles(core)
			var peak := 0.0
			for angle in angles:
				peak = maxf(peak, absf(rad_to_deg(angle)))
			check_near(peak, 5.2, 0.001, "50 ms moves a 26 degree elevator through 20%")
			core.set_jet_turn(Vector3.LEFT)
			core.get_push(world, 0.0)
			check_equal(_surface_angles(core), angles, "zero-time reversal does not move hinges")
	plane.free()


## A12.2: rendering reads the physical hinge angles. It must not interpolate
## them a second time or wait for a physics tick after a load.
func test_surface_animation_and_reload() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 300.0)
	for title: StringName in [&"Skylark", &"Peregrine", &"Peregrine Mk II", &"Raven", &"Raven Mk II"]:
		var design := _design(title)
		var plane := await _prepare_gear_up(design)
		plane.put(Transform3D.IDENTITY)
		var core := plane.core
		var neutral := _surface_angles(core)
		core.turn = Vector3(0.75, 0.5, 1.0)
		world.time_days += 0.075 / 86400.0
		plane._process(0.0)
		var partial := _surface_angles(core)
		check(partial != neutral, title + ": moves at rest")
		_check_surface_pose(plane)
		var saved_time := world.time_days
		var saved: Dictionary = JSON.parse_string(JSON.stringify(plane.write(), "", false, true))
		core.turn = -core.turn
		world.time_days += 0.15 / 86400.0
		plane._process(0.0)
		check(_surface_angles(core) != partial, title + ": reversal")
		_check_surface_pose(plane)
		core.read(saved)
		check_equal(core.turn, Vector3.ZERO, "in-place load clears the old input")
		plane.free()

		var fresh := await _prepare_gear_up(design)
		world.time_days = saved_time # Like FirstFlight._read, restore the simulation clock first.
		fresh.read(saved)
		var restored := _surface_angles(fresh.core)
		check_equal(restored.size(), partial.size(), title + ": all panels restored")
		for i in partial.size():
			check_near(restored[i], partial[i], 1e-9, title + ": intermediate angle")
		_check_surface_pose(fresh)
		fresh._process(0.0)
		check_equal(_surface_angles(fresh.core), restored, "render alone does not advance travel")
		world.time_days += 0.01 / 86400.0
		fresh._process(0.0)
		var returning := _surface_angles(fresh.core)
		check(returning != restored and returning != neutral, "continuous return, no snap")
		_check_surface_pose(fresh)
		world.time_days += 0.5 / 86400.0
		fresh._process(0.0)
		check_equal(_surface_angles(fresh.core), neutral, title + ": back at trim")
		_check_surface_pose(fresh)
		fresh.free()


## Equal deflections on a stock cranked wing would hide swapped panel order.
func test_surface_split_panel_order() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 300.0)
	var plane := await _gear_up_plane(&"Raven Mk II")
	plane.put(Transform3D.IDENTITY)
	var data := plane.core.write()
	var split := 0
	for part: Dictionary in data.parts:
		if part.get("hinge_angles", []).size() == 2:
			part.hinge_angles = [0.07, -0.13]
			split += 1
	check_equal(split, 2, "two independent panels on each wing")
	plane.core.read(data)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(plane.write(), "", false, true))
	plane.read(saved)
	for part: Dictionary in data.parts:
		if part.get("hinge_angles", []).size() == 2:
			var angles: PackedFloat64Array = plane.core.get_part_state(part.name).deflection
			check_near(angles[0], 0.07, 1e-9, "inboard angle")
			check_near(angles[1], -0.13, 1e-9, "outboard angle")
	_check_surface_pose(plane)
	plane.free()


func _check_surface_pose(plane: Vessel) -> void:
	var count := 0
	for name in plane.core.get_part_names():
		var wing := plane.get_part(name) as WingPart
		if not wing or wing.hinges.is_empty():
			continue
		var angles: Variant = plane.core.get_part_state(name).deflection
		for i in wing.hinges.size():
			var hinge := wing.hinges[i]
			var angle: float = angles[i] if angles is PackedFloat64Array else angles
			var pose: Transform3D = hinge.mesh.transform
			check(pose.basis.is_equal_approx(Basis(hinge.axis, angle)), "mesh follows the actual angle")
			check((pose * hinge.hinge).is_equal_approx(hinge.hinge), "hinge stays fixed")
			count += 1
	check(count > 0, "checked movable surfaces")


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
		var scoop := design.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.id == &"intake_side")
		design.remove(design.get_twins(scoop))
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
	core.set_surface_pose() # Steady trim setup, separate from the zero-time force probe.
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


func _level_stick(at: Dictionary, height: float, trim: Vector2) -> Vector3:
	var up: Vector3 = at.up
	var pitch := asin(clampf(at.nose.dot(up), -1.0, 1.0))
	var slope := asin(clampf(at.vertical_speed / maxf(at.surface_speed, 1), -1.0, 1.0))
	var desired := clampf((height - at.height) * 0.0006, -0.04, 0.04)
	# Fixed A8.2e reference envelope, not the manual jet stick. No control over position, velocity or yaw.
	var limit := clampf(4200.0 / maxf(at.air_pressure, 1), 0.12, 1.0)
	var elevator := trim.y + 3.0 * (desired + trim.x - pitch) + 1.5 * (desired - slope)
	var axes := Basis(at.turn)
	var bank := atan2(-axes.x.dot(up), axes.z.dot(up))
	return Vector3(clampf(elevator, -limit, limit), clampf(-bank * 0.35, -limit, limit), 0)


func _profile(title: StringName, core: IgnVessel, height: float, boosted: bool) -> Dictionary:
	core.activate_stage()
	core.throttle = 1.0
	core.afterburner = boosted
	core.hold = IgnVessel.HOLD_OFF
	var radius := world.get_body_def().radius_km * 1000.0 + height
	var trim := _trim(core, START_SPEED, radius)
	var entry := trim
	var accel := 0.0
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
		core.turn = _level_stick(at, height, trim)
		var alive := core.fly(world, 1.0 / HZ, true)
		at = core.get_instruments(world)
		if not alive or core.overheated() or at.total_fuel <= 0.0:
			check(false, "%s: impact, overheating or fuel exhaustion at %.2f s" % [label, float(step) / HZ])
			break
		deviation = maxf(deviation, absf(at.height - height))
		clearance = minf(clearance, at.ground_height)
		if step == 5 * HZ:
			accel = (at.surface_speed - START_SPEED) / 5.0
		if crossing < 0.0 and at.mach >= 1.0:
			crossing = float(step) / HZ
			check(absf(at.vertical_speed) < 2.0, "%s: not a dive at Mach 1" % label)
		if step % HZ == 0:
			for key in names:
				peak = maxf(peak, core.get_part_state(key).temperature)
	check(deviation < 5.0 and clearance > 1000.0, "%s: level and clear of terrain" % label)
	check(peak > 293.15 and at.reheat == boosted, "%s: thermal and engine models active" % label)
	check(at.mach > 0.7 and at.total_fuel < initial, "%s: accelerates on fuel" % label)
	return {"final": at.mach, "used": initial - at.total_fuel, "fuel": initial,
		"speed": at.surface_speed, "pitch": rad_to_deg(entry.x), "stick": entry.y,
		"accel": accel, "crossing": crossing, "deviation": deviation}


# A8.3a. Start in level trim rotated into a dive or bank. Hold the actual pitch
# action; no attitude reset, bank correction or further trimming after entry.
func test_jet_manual_pitch() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	var elevation := world.get_height_of(Vector3.ZERO)
	for title: StringName in [&"Peregrine", &"Peregrine Mk II", &"Raven", &"Raven Mk II"]:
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


func _gear_up_plane(title: StringName, panels := true) -> Vessel:
	var design := _design(title) if panels else ReadyMade.get_design(title, true, false)
	return await _prepare_gear_up(design)


func _prepare_gear_up(design: VesselDesign) -> Vessel:
	var plane := design.build()
	plane.world = world
	tree.root.add_child(plane)
	plane.set_process(false)
	plane.set_physics_process(false)
	plane.gear_up = true
	plane._update_shape()
	while not plane.core.is_shape_ready():
		await tree.process_frame
	return plane


func _manual_pilot(title: StringName) -> Pilot:
	var plane := await _gear_up_plane(title)
	var pilot := Pilot.new()
	pilot.vessel = plane
	pilot.active = true
	return pilot


# A8.3b. One second on the control, one second released. Measure track separately from heading.
func test_jet_manual_lateral() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	var elevation := world.get_height_of(Vector3.ZERO)
	for title: StringName in [&"Peregrine", &"Peregrine Mk II", &"Raven", &"Raven Mk II"]:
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
				print("%s %s: slip %.3f bank %.3f" % [label, side, yaw.slip, yaw.bank])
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


## A10.2. Measure each real segment against itself closed. Keep the pressure
## centre in the vessel frame, independently of the world orientation.
func test_airbrake_physics() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 300.0 - world.get_height_of(Vector3.ZERO))
	for count in [1, 2, 4]:
		var design := VesselDesign.new()
		var id := StringName("airbrake_%d" % count)
		design.add(id, -1, Transform3D.IDENTITY)
		var plane := design.build()
		plane.world = world
		tree.root.add_child(plane)
		plane.set_process(false)
		plane.set_physics_process(false)
		while not plane.core.is_shape_ready():
			await tree.process_frame
		var core := plane.core
		var part := design.parts[0].name
		var axes := Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP)
		core.hold = IgnVessel.HOLD_OFF
		core.from_body(world, Transform3D(axes, -(axes * core.get_center_of_mass())), Vector3.FORWARD * 100.0, Vector3.ZERO)
		# from_body adds planet spin even for zero ground-relative rates.
		# Isolate geometric symmetry from the resulting tiny rate damping.
		var sample := core.write()
		sample.momentum = [0.0, 0.0, 0.0]
		core.read(sample)
		var closed := core.get_push(world, 0.0)
		var pressure: float = core.get_instruments(world).air_pressure
		core.airbrakes = true
		core.get_push(world, 0.5)
		var half := core.get_push(world, 0.0)
		check_near(core.get_part_state(part).airbrake_extension, 0.5, 0.00001, "half travel")
		var halfway := core.write()
		core.get_push(world, 0.5)
		var full := core.get_push(world, 0.0)
		var drag := (full[0] - closed[0]).z
		var moment := axes.inverse() * (full[1] - closed[1])
		print("A10.2 AB-%d at 100 m/s: %.1f N half, %.1f N full, torque %s Nm" % [count, (half[0] - closed[0]).z, drag, moment])
		check_near(drag / pressure, count * 0.506 * 1.2 * sin(deg_to_rad(65.0)), 0.005, "projected area")
		check_near((half[0] - closed[0]).z / drag, sin(deg_to_rad(32.5)) / sin(deg_to_rad(65.0)), 0.0001, "partial drag")
		if count == 1:
			check(moment.x > 0.9 * drag and absf(moment.z) < 0.01, "dorsal panel pitches nose up")
		else:
			check(moment.length() < 0.01, "opposing moments cancel")
		core.read(halfway)
		check(not core.airbrakes, "do not latch a held command on load")
		check_near(core.get_part_state(part).airbrake_extension, 0.5, 0.00001, "saved position")
		check(core.fly(world, 0.15, true), "release in free flight")
		check_near(core.get_part_state(part).airbrake_extension, 0.4, 0.00001, "same clock in flight")
		core.begin_rest(world)
		world.time_days += 1.0 / 86400.0
		core.keep(world)
		check_equal(core.get_part_state(part).airbrake_extension, 0.0, "retract at rest")
		plane.free()


## A10.3: exercise the vessel's render pass, not the model's pose helper.
func test_airbrake_visuals() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 300.0)
	for count in [1, 2, 4]:
		var design := VesselDesign.new()
		var id := StringName("airbrake_%d" % count)
		design.add(id, -1, Transform3D(Basis(Vector3.UP, PI / 4), Vector3.ZERO))
		var plane := design.build()
		plane.world = world
		tree.root.add_child(plane)
		plane.set_process(false)
		plane.set_physics_process(false)
		while not plane.core.is_shape_ready():
			await tree.process_frame
		plane.put(Transform3D.IDENTITY)
		var part := plane.get_part(design.parts[0].name)
		var core := plane.core
		var halfway := {}
		# Hold, reverse twice, reach both stops. Skip renders between steps.
		for sample: Vector3 in [Vector3(1, 0.5, 0.5), Vector3(0, 0.3, 0.3), Vector3(1, 0.7, 1), Vector3(0, 1.5, 0)]:
			core.airbrakes = sample.x > 0.0
			core.get_push(world, sample.y)
			plane._process(0.0)
			_check_airbrake_pose(part, sample.z)
			if sample.z == 0.5:
				halfway = core.write()
		core.read(halfway)
		plane._process(0.0)
		_check_airbrake_pose(part, 0.5)
		plane.free()


func _check_airbrake_pose(part: RocketPart, extension: float) -> void:
	for bay: Node3D in part.bays:
		var panel: Node3D = bay.get_node("Panel")
		var barrel: Node3D = bay.get_node("Barrel")
		var rod: Node3D = bay.get_node("Rod")
		check_near(-rad_to_deg(panel.rotation.x), 65.0 * extension, 0.001, "angle follows core travel")
		check((panel.transform * part.HINGE).is_equal_approx(part.HINGE), "hinge stays fixed")
		check(rod.position.is_equal_approx(panel.transform * part.EYE), "rod follows moving pin")
		var direction := (rod.position - barrel.position).normalized()
		check(barrel.position.is_equal_approx(part.BASE) and barrel.basis.y.is_equal_approx(direction), "barrel follows pin")
		check(rod.basis.is_equal_approx(barrel.basis), "rod slides along barrel")


## A11.2: use the actual part catalogue, staged preview and flight engine.
## Restore progressively damaged saves onto a fresh, fully equipped airframe.
func test_modular_intake_supply() -> void:
	const HEIGHT := 300.0 # Above the terrain and the underwater cutoff.
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, HEIGHT - world.get_height_of(Vector3.ZERO))
	var fleet: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/a10_jets.json"))
	var design := VesselDesign.from_dictionary(fleet[0])
	design.parts[1].id = &"jet_fuselage_clean"
	var scoops := design.put_around(&"intake_side", 1, 2, 0, 4.70)
	var plane := await _prepare_gear_up(design)
	var powered := plane.core.copy()
	powered.activate_stage()
	powered.throttle = 1.0
	powered.afterburner = false
	var state := powered.write()
	for count in [2, 1, 0]:
		var label := "%d SI-1" % count
		var share: float = count * 0.5
		var desk := Node3D.new()
		var facts := RocketFacts.new()
		var copy := VesselDesign.from_dictionary(JSON.parse_string(JSON.stringify(design.to_dictionary())))
		facts.read(copy, copy.build_parts(desk))
		var stages := facts.core.get_stages().filter(func(s: Dictionary) -> bool: return s.jet_count > 0)
		check_equal(stages.size(), 1, label + ": one jet stage")
		var stage: Dictionary = stages[0]
		check_near(stage.air_supply, share, 0.0001, label + ": hangar capacity")
		check_near(stage.thrust_ground, 40000 * share, 0.01, label + ": dry static thrust")
		check_near(stage.ground_flow, 1.25 * share, 0.0001, label + ": static fuel flow")
		var preview: Dictionary = facts.core.get_stages(0.0, HEIGHT).filter(func(s: Dictionary) -> bool: return s.jet_count > 0)[0]
		desk.free()
		var restored := plane.core.copy()
		restored.read(JSON.parse_string(JSON.stringify(state)))
		_forces(restored, 0.0, 0.0, 0.0, world.get_body_def().radius_km * 1000.0 + HEIGHT)
		var at := restored.get_instruments(world)
		check_near(at.jet_thrust, preview.thrust_ground, 1.0, label + ": restored flight matches preview")
		var fuel: float = at.total_fuel
		restored.get_push(world, 1.0)
		check_near(fuel - restored.get_instruments(world).total_fuel, preview.ground_flow, 0.001, label + ": actual fuel drain")
		if count > 0:
			var lost: int = scoops[count - 1]
			var lost_name := design.parts[lost].name
			state.parts = state.parts.filter(func(p: Dictionary) -> bool: return p.name != lost_name)
			design.remove([lost])
	plane.free()


## A11.3: isolate the connected pair from the rest of the airframe, then
## exercise the real thermal breakup path, not just removal in the editor.
func test_modular_intake_damage() -> void:
	const HEIGHT := 1500.0
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, HEIGHT - world.get_height_of(Vector3.ZERO))
	var fleet: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/a10_jets.json"))
	var design := VesselDesign.from_dictionary(fleet[0])
	design.parts[1].id = &"jet_fuselage_clean"
	ReadyMade._pair(design, 1, &"intake_side", 0.0, 4.70, {})
	var right := StringName(design.parts[-2].name)
	var left := StringName(design.parts[-1].name)
	var plane := await _prepare_gear_up(design)
	var core := plane.core
	var scoop := plane.get_part(right)
	var spec := scoop.describe(plane._place_of(scoop))
	var throat: float = PI * spec.mouth_radius * spec.mouth_radius
	var lip: float = PI * spec.lip_radius * spec.lip_radius
	check(throat > 0.09 and throat < lip and lip < 0.20, "SI-1 projected throat and lip")
	var openings := core.get_open_nacelles()
	check(openings.has(left) and openings.has(right), "connected pair opens without throttle")
	var hangar := Node3D.new()
	var facts := RocketFacts.new()
	facts.read(design, design.build_parts(hangar))
	while not facts.core.is_shape_ready():
		await tree.process_frame
	# The hangar includes wheels. Match the whole geometry before comparing
	# exposure: changing gear alters the bounds of the projection grid.
	plane.gear_up = false
	plane._update_shape()
	while not core.is_shape_ready():
		await tree.process_frame
	var preview := facts.core.get_exposed_areas(Vector3.DOWN)
	var deployed := core.get_exposed_areas(Vector3.DOWN)
	check_near(deployed[right], preview[right], 0.005, "hangar and flight exposure")
	hangar.free()
	plane.gear_up = true
	plane._update_shape()
	while not core.is_shape_ready():
		await tree.process_frame
	var front := core.get_exposed_areas(Vector3.DOWN)
	check(front[right] > 0.05, "open intake still intercepts heat")
	check_near(front[right], front[left], 0.002, "mirrored frontal exposure")
	var radius := world.get_body_def().radius_km * 1000.0 + HEIGHT
	core.activate_stage()
	core.throttle = 0.0
	core.hold = IgnVessel.HOLD_OFF
	_forces(core, 340.0, 0.0, 0.0, radius)
	core.get_push(world, 0.1)
	var warm := core.get_part_state(right)
	check(warm.temperature > 293.15 and warm.aero_flux > 0.0, "recess receives aerodynamic heating")
	check_near(warm.aero_flux, core.get_part_state(left).aero_flux, 2.0, "mirrored heat flux")
	for flow: Vector3 in [Vector3.LEFT, Vector3.RIGHT]:
		var side := core.get_exposed_areas(flow)
		check((side[left] - side[right]) * flow.x > 0, "windward scoop shields the opposite side")
	var drag := PackedFloat64Array()
	var thrust := PackedFloat64Array()
	var mass := core.get_mass()
	var removed := 0
	for lost: StringName in [right, left, &""]:
		while not core.is_shape_ready():
			await tree.process_frame
		core.throttle = 0.0
		drag.append(-_forces(core, START_SPEED, 0.0, 0.0, radius).x)
		core.throttle = 1.0
		_forces(core, START_SPEED, 0.0, 0.0, radius)
		var instruments := core.get_instruments(world)
		thrust.append(instruments.jet_thrust)
		var line := FlightHud.intake_line(instruments)
		check_equal(line.get("status", ""), ["", "LOW  50%", "NO SUPPLY"][removed], "HUD follows real intake losses")
		core.throttle = 0.0
		check(FlightHud.intake_line(core.get_instruments(world)).is_empty(), "no warning while coasting")
		if lost == &"":
			break
		var snapshot := core.write()
		for part: Dictionary in snapshot.parts:
			if part.name == String(lost):
				part.temperature = core.get_part_state(lost).failure_temperature + 1.0
		core.read(snapshot)
		check(core.overheated(), "test fault reaches thermal failure threshold")
		plane._break_hot_parts()
		removed += 1
		check(plane.is_ship() and not core.overheated(), "surviving cockpit retained")
		check(not core.get_part_names().has(String(lost)), "failed scoop removed")
		check_near(core.get_mass(), mass - 15.0 * removed, 0.01, "only the failed intake lost")
	check(thrust[0] > 0.0, "full air supply before breakup")
	check_near(thrust[1], 0.5 * thrust[0], 0.1, "half thrust on surviving scoop")
	check_near(thrust[2], 0.0, 0.01, "no thrust after second loss")
	var pressure: float = core.get_instruments(world).air_pressure
	var expected := pressure * (0.035 * throat + 0.08 * (lip - throat))
	print("A11.3 SI-1 throat %.5f lip %.5f exposure %.5f m² flux %.1f W/m², drag %s N, thrust %s N" % [
		throat, lip, front[right], warm.aero_flux, drag, thrust])
	for i in 2:
		check_near(drag[i] - drag[i + 1], expected, 1.0, "one analytical inlet loss, no extra solid drag")
	plane.free()


## A11.9: bench assembly, not a new ready-made aircraft. Measure resistance
## with the same unpowered motor and pitch before and after fitting the scoop.
func test_heavy_scoop_engine_and_heat() -> void:
	const HEIGHT := 1500.0
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, HEIGHT - world.get_height_of(Vector3.ZERO))
	var design := VesselDesign.new()
	design.add(&"jet_cockpit", -1, Transform3D.IDENTITY)
	var body := design.attach(&"jet_fuselage_clean", &"Top", 0, &"Bottom")
	var jet := design.attach(&"turbojet", &"Top", body, &"Bottom")
	design.attach(&"afterburner", &"Top", jet, &"Bottom")
	design.order_stages()
	var bare := await _prepare_gear_up(design.duplicate())
	var index := design.put_around(&"intake_heavy", body, 1, -PI / 2, 3.95)[0]
	var name := StringName(design.parts[index].name)
	var plane := await _prepare_gear_up(design)
	var root := Node3D.new()
	var facts := RocketFacts.new()
	facts.read(design, design.build_parts(root))
	while not facts.core.is_shape_ready():
		await tree.process_frame
	var stage: Dictionary = facts.stages[0]
	check(stage.intake_capacity == 1 and stage.air_supply == 1 and not stage.integral_intakes, "full wall supply")
	check_near(stage.thrust_ground, 40000, 0.1, "dry preview")
	check_near(stage.boosted.thrust_ground, 62000, 0.1, "boost preview")
	var core := plane.core
	var openings := core.get_open_nacelles()
	check(openings.has(name) and not openings.has(StringName(design.parts[jet].name)), "only wall duct opens")
	var scoop := plane.get_part(name)
	var spec := scoop.describe(plane._place_of(scoop))
	var throat: float = PI * spec.mouth_radius * spec.mouth_radius
	var lip: float = PI * spec.lip_radius * spec.lip_radius
	check(throat > 0.20 and throat < lip and lip < 0.4, "D-shaped projected areas")
	var drag := 1000.0 * (_axial_drag_kn(core, START_SPEED, HEIGHT) - _axial_drag_kn(bare.core, START_SPEED, HEIGHT))
	var pressure: float = core.get_instruments(world).air_pressure
	check_near(drag, pressure * (0.035 * throat + 0.08 * (lip - throat)), 1.0, "one inlet charge, no blocked face")
	var front: float = core.get_exposed_areas(Vector3.DOWN)[name]
	check_near(front, facts.core.get_exposed_areas(Vector3.DOWN)[name], 0.001, "same thermal exposure in hangar and flight")
	check(front > 0.1, "open scoop still intercepts air for heating")
	var underside: float = core.get_exposed_areas(Vector3.BACK)[name]
	check(underside > core.get_exposed_areas(Vector3.FORWARD)[name], "fuselage shields the belly scoop from above")
	var radius := world.get_body_def().radius_km * 1000.0 + HEIGHT
	core.throttle = 1.0
	_forces(core, 340.0, 0.0, 0.0, radius)
	var preview: Dictionary = facts.core.get_stages(1.0, HEIGHT).filter(func(s: Dictionary) -> bool: return s.jet_count > 0)[0]
	var before := core.get_instruments(world)
	check_near(before.jet_thrust, preview.thrust_ground, 1.0, "Mach 1 dry thrust matches hangar")
	core.get_push(world, 0.1)
	var warm := core.get_part_state(name)
	check(warm.temperature > 293.15 and warm.aero_flux > 0.0, "working duct warms")
	check_near(before.total_fuel - core.get_instruments(world).total_fuel, preview.ground_flow * 0.1, 0.001, "fuel matches preview")
	print("A11.9 SI-4 throat %.5f lip %.5f m², drag %.2f N, front %.5f m², flux %.1f W/m²" % [
		throat, lip, drag, front, warm.aero_flux])
	_forces(core, 750.0, 0.0, 0.0, radius)
	var cutoff := core.get_instruments(world)
	check(cutoff.jet_thrust == 0 and cutoff.air_supply == 1, "speed cutoff is not missing hardware")
	root.free()
	bare.free()
	plane.free()


## A wall scoop without a turbojet reverts to its solid exterior for both
## pressure and heat. Compare the same tank with and without the scoop.
func test_modular_intake_disconnected() -> void:
	const HEIGHT := 1500.0
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, HEIGHT - world.get_height_of(Vector3.ZERO))
	var design := VesselDesign.new()
	design.add(&"jet_cockpit", -1, Transform3D.IDENTITY)
	var body := design.attach(&"jet_fuselage_clean", &"Top", 0, &"Bottom")
	var bare := await _prepare_gear_up(design.duplicate())
	var index := design.put_around(&"intake_side", body, 1, 0, 4.70)[0]
	var fitted := await _prepare_gear_up(design)
	var name := StringName(design.parts[index].name)
	check(not fitted.core.get_open_nacelles().has(name), "no motor to supply")
	check(fitted.core.get_exposed_areas(Vector3.DOWN)[name] > 0.05, "solid scoop still exposed to heat")
	var extra := _axial_drag_kn(fitted.core, START_SPEED, HEIGHT) - _axial_drag_kn(bare.core, START_SPEED, HEIGHT)
	print("A11.3 disconnected scoop adds %.3f kN on the unpowered tank" % extra)
	check(extra > 0.0, "solid scoop contributes pressure drag")
	bare.free()
	fitted.free()


## A11.0: saved A10.5 blueprints, independent of future ReadyMade changes.
func test_modular_intake_baseline() -> void:
	const HEIGHT := 1500.0
	# Static: mass (kg), Mach 0.70 and 1.20 drag (kN).
	# Flights: entry pitch (deg), 5 s mean acceleration (m/s²), 60 s speed (m/s) and fuel used (kg).
	const REFERENCE := {
		&"Peregrine": {
			"airframe": Vector3(2443.489, 12.0086, 71.1034),
			"dry": Vector4(-0.2247, 6.2920, 315.4444, 58.804),
			"boost": Vector4(-0.2264, 11.9984, 356.6734, 150.798)},
		&"Raven": {
			"airframe": Vector3(3386.509, 17.6058, 99.0380),
			"dry": Vector4(-1.1124, 10.2749, 348.7690, 118.537),
			"boost": Vector4(-1.0930, 17.8068, 466.9062, 324.127)},
		&"Raven Mk II": {
			"airframe": Vector3(3386.255, 17.6062, 99.0440),
			"dry": Vector4(-1.0780, 10.3773, 352.8181, 119.263),
			"boost": Vector4(-1.0627, 17.9786, 478.1892, 325.378)},
	}
	var designs: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/a10_jets.json"))
	check_equal(designs.size(), 3, "A10 reference fleet")
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, HEIGHT - world.get_height_of(Vector3.ZERO))
	for index in designs.size():
		var design := VesselDesign.from_dictionary(designs[index])
		check(design != null, "A10 blueprint loads")
		if design == null:
			continue
		var title: StringName = design.title
		check_equal(title, CRAFT[index], "A10 reference aircraft")
		var reference: Dictionary = REFERENCE[title]
		var plane := await _prepare_gear_up(design)
		check(plane.gear_up and not plane.brakes, title + ": gear stowed and brakes released")
		check_equal(plane.airbrake_extension(), 0.0, title + ": panels closed")
		check_equal(plane.brake_chute_status().brake_chute_state, BrakeChuteModule.State.READY, title + ": packed")
		var mass := plane.core.get_mass()
		var low := _axial_drag_kn(plane.core.copy(), START_SPEED, HEIGHT)
		var high := _axial_drag_kn(plane.core.copy(), 408.0, HEIGHT)
		var airframe: Vector3 = reference.airframe
		check_near(mass, airframe.x, 0.05, title + ": full mass")
		check_near(low, airframe.y, airframe.y * 0.01, title + ": Mach 0.70 drag")
		check_near(high, airframe.z, airframe.z * 0.01, title + ": Mach 1.20 drag")
		print("A11.0 %s mass %.3f kg, drag %.4f / %.4f kN" % [title, mass, low, high])
		for boosted in [false, true]:
			var run := _profile(title, plane.core.copy(), HEIGHT, boosted)
			check_near(run.fuel, 650.0, 0.01, title + ": full tank")
			var expected: Vector4 = reference.boost if boosted else reference.dry
			var label := "%s %s" % [title, "boost" if boosted else "dry"]
			check_near(run.pitch, expected.x, 0.03, label + ": trim pitch")
			check_near(run.accel, expected.y, expected.y * 0.01, label + ": acceleration")
			check_near(run.speed, expected.z, expected.z * 0.01, label + ": speed")
			check_near(run.used, expected.w, expected.w * 0.01, label + ": fuel used")
			var crossing := "%.3f s" % run.crossing if run.crossing >= 0.0 else "not reached"
			print("A11.0 %s: pitch %.4f deg, stick %.5f, first 5 s %.4f m/s², Mach 1 %s, " % [
				label, run.pitch, run.stick, run.accel, crossing],
				"final %.4f m/s M%.5f, used %.3f kg, height error %.3f m" % [
				run.speed, run.final, run.used, run.deviation])
		plane.free()


## A11.6: run the saved and current fleets in the same atmosphere. The two
## intermediate Peregrines isolate the inlets from the wing and tail edits.
func test_modular_intake_comparison() -> void:
	const HEIGHT := 1500.0
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, HEIGHT - world.get_height_of(Vector3.ZERO))
	var fleet: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/a10_jets.json"))
	for blueprint: Dictionary in fleet:
		var old := VesselDesign.from_dictionary(blueprint)
		var title := StringName(old.title)
		var current := _design(title)
		var reference := await _intake_trial(old, "reference", HEIGHT)
		var stock := await _intake_trial(current, "stock", HEIGHT)
		check(stock.low < reference.low and stock.high < reference.high, title + ": lower axial drag at both speeds")
		for mode in ["dry", "boost"]:
			var run: Dictionary = stock[mode]
			var prior: Dictionary = reference[mode]
			check(run.accel > prior.accel and run.speed > prior.speed, title + ": faster " + mode)
			check(run.crossing > 0 and (prior.crossing < 0 or run.crossing < prior.crossing), title + ": earlier Mach 1 " + mode)
			check(run.used < 1.15 * prior.used, title + ": bounded fuel cost at full throttle")
		check_near(reference.mass - stock.mass, 0.0 if title == &"Peregrine" else 30.0, 0.05, title + ": mass delta")
		if title == &"Peregrine":
			var only := old.duplicate()
			only.parts[1].id = &"jet_fuselage_clean"
			ReadyMade._pair(only, 1, &"intake_side", 0.0, 4.70, {})
			var scoops := await _intake_trial(only, "inlets only", HEIGHT)
			var forward_tail := only.duplicate()
			for part in forward_tail.parts:
				if part.get_info().wing.get("role", 0) in [1, 2]:
					var match_index := current.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.name == part.name)
					part.variant = current.parts[match_index].get_info()
			var wings := await _intake_trial(forward_tail, "inlets and wings", HEIGHT)
			check_near(scoops.mass, reference.mass, 0.05, "SI-1 pair preserves total mass")
			check(scoops.low < reference.low and scoops.high < reference.high, "intake benefit without wing or tail changes")
			check_near(wings.mass, stock.mass, 0.05, "tail relocation preserves total mass")


## A11.13: same tank and airframe, two mirror groups instead of the SI-1 pair.
func test_recessed_intake_drag() -> void:
	const HEIGHT := 1500.0
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, HEIGHT - world.get_height_of(Vector3.ZERO))
	var design := _design(&"Peregrine")
	var side := design.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.id == &"intake_side")
	design.remove(design.get_twins(side))
	var bare := await _prepare_gear_up(design)
	var pair := await _prepare_gear_up(_design(&"Peregrine"))
	var first := design.parts.size()
	for angle in [30, -30]:
		ReadyMade._pair(design, 1, &"intake_recessed", deg_to_rad(angle), 4.60, {})
	design.order_stages()
	var plane := await _prepare_gear_up(design)
	var core := plane.core
	check_near(core.get_mass() - bare.core.get_mass(), 32.0, 0.01, "four 8 kg ducts")
	for speed: float in [START_SPEED, 408.0]:
		var clean := _axial_drag_kn(bare.core.copy(), speed, HEIGHT)
		var stock := _axial_drag_kn(pair.core.copy(), speed, HEIGHT)
		var ducts := _axial_drag_kn(core.copy(), speed, HEIGHT)
		print("A11.13 %.0f m/s drag kN: clean %.5f SI-1 %.5f SI-3 %.5f" % [speed, clean, stock, ducts])
		check(ducts > clean and ducts < stock, "lower axial loss than SI-1, not free")
	bare.free()
	pair.free()
	var root := Node3D.new()
	var facts := RocketFacts.new()
	facts.read(design, design.build_parts(root))
	var radius := world.get_body_def().radius_km * 1000.0 + HEIGHT
	core.activate_stage()
	core.hold = IgnVessel.HOLD_OFF
	core.throttle = 1.0
	core.afterburner = false
	for mach: float in [0.0, 0.7, 1.0, 1.3, 1.6]:
		_forces(core, mach * 340.0, 0.0, 0.0, radius)
		var at := core.get_instruments(world)
		var stage: Dictionary = facts.core.get_stages(mach, HEIGHT).filter(func(s: Dictionary) -> bool: return s.jet_count > 0)[0]
		check_equal(stage.intake_capacity, 1.0, "four quarter ducts supply one jet")
		check_near(at.jet_thrust, stage.thrust_ground, 1.0, "SI-3 preview matches flight")
		check_equal(at.jet_thrust > 1.0, mach < 1.6, "SI-3 cutoff")
	root.free()
	var front := core.get_exposed_areas(Vector3.DOWN)
	_forces(core, 340.0, 0.0, 0.0, radius)
	core.get_push(world, 0.1)
	for i in range(first, first + 4):
		var name := StringName(design.parts[i].name)
		var scoop := plane.get_part(name)
		var spec := scoop.describe(plane._place_of(scoop))
		var throat: float = PI * spec.mouth_radius * spec.mouth_radius
		var lip: float = PI * spec.lip_radius * spec.lip_radius
		check(throat > 0.010 and throat < lip and lip < 0.025, "SI-3 inlet projection")
		var warm := core.get_part_state(name)
		print("A11.13 %s throat %.5f lip %.5f exposure %.5f flux %.1f" % [name, throat, lip, front[name], warm.aero_flux])
		check(front[name] > 0.001 and warm.aero_flux > 0.0, "shallow duct still exposed to heat")
		if (i - first) % 2 == 1:
			check_near(front[name], front[design.parts[i - 1].name], 0.002, "mirrored thermal exposure")
	plane.free()


## A11.12: same airframe and fuel, shoulder-mounted SI-2s instead of SI-1s.
func test_ramp_intake_comparison() -> void:
	const HEIGHT := 1500.0
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, HEIGHT - world.get_height_of(Vector3.ZERO))
	var stock := _design(&"Peregrine")
	var ramps := _design(&"Peregrine")
	var side := ramps.parts.find_custom(func(p: VesselDesign.Part) -> bool: return p.id == &"intake_side")
	ramps.remove(ramps.get_twins(side))
	ReadyMade._pair(ramps, 1, &"intake_ramp", deg_to_rad(30), 4.40, {})
	ramps.order_stages()
	var pair := await _intake_trial(stock, "SI-1", HEIGHT)
	var ramp := await _intake_trial(ramps, "SI-2", HEIGHT)
	check_near(ramp.mass - pair.mass, 14.0, 0.01, "SI-2 mass premium")
	for mode in ["dry", "boost"]:
		check(ramp[mode].accel < pair[mode].accel, mode + ": slower initial acceleration")
		check(ramp[mode].crossing > 0.0, mode + ": still breaks Mach 1")
	var radius := world.get_body_def().radius_km * 1000.0 + HEIGHT
	var baseline := {}
	for design: VesselDesign in [stock, ramps]:
		var plane := await _prepare_gear_up(design)
		var core := plane.core
		core.activate_stage()
		core.hold = IgnVessel.HOLD_OFF
		core.throttle = 1.0
		core.afterburner = false
		var root := Node3D.new()
		var facts := RocketFacts.new()
		facts.read(design, design.build_parts(root))
		for mach: float in [0.0, 1.0, 1.2, 1.3, 1.6, 2.2, 2.6, 3.0]:
			_forces(core, mach * 340.0, 0.0, 0.0, radius)
			var at := core.get_instruments(world)
			var preview: Dictionary = facts.core.get_stages(mach, HEIGHT).filter(func(s: Dictionary) -> bool: return s.jet_count > 0)[0]
			check_near(at.jet_thrust, preview.thrust_ground, 1.0, "Mach %.1f: flight and preview agree" % mach)
			if design == stock:
				baseline[mach] = at.jet_thrust
			elif mach <= 1.2:
				check(at.jet_thrust < baseline[mach], "SI-1 leads at low speed")
			elif mach < 3.0:
				check(at.jet_thrust > baseline[mach], "SI-2 wins at high Mach")
			else:
				check_near(at.jet_thrust, 0.0, 1.0, "Mach 3 cutoff")
		root.free()
		plane.free()


func _intake_trial(design: VesselDesign, variant: String, height: float) -> Dictionary:
	var label := "%s %s" % [design.title, variant]
	var plane := await _prepare_gear_up(design)
	check(plane.gear_up and not plane.brakes and plane.airbrake_extension() == 0.0, label + ": clean flight")
	check(plane.brake_chute_status().brake_chute_state == BrakeChuteModule.State.READY, label + ": packed")
	var result := {"mass": plane.core.get_mass(),
		"low": _axial_drag_kn(plane.core.copy(), START_SPEED, height),
		"high": _axial_drag_kn(plane.core.copy(), 408.0, height)}
	for boosted in [false, true]:
		var run := _profile(label, plane.core.copy(), height, boosted)
		check_near(run.fuel, 650.0, 0.01, label + ": matched fuel")
		result["boost" if boosted else "dry"] = run
	print("A11.6 ", label, " ", JSON.stringify(result))
	plane.free()
	return result


## A11.6: start in powered level trim, then fail one scoop without resetting
## attitude, velocity or fuel. No attitude hold or rudder correction.
func test_modular_intake_handling() -> void:
	const HEIGHT := 1500.0
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, HEIGHT - world.get_height_of(Vector3.ZERO))
	for speed: float in [120.0, START_SPEED, 340.0]:
		for side in [0, -1, 1]:
			await _scoop_loss_run(HEIGHT, speed, side)


## A11.11: compare like-for-like. Equal supply is not a promise of lower drag.
func test_chin_comparison() -> void:
	const HEIGHT := 1500.0
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, HEIGHT - world.get_height_of(Vector3.ZERO))
	var pair := await _intake_trial(_design(&"Peregrine"), "paired", HEIGHT)
	var chin := await _intake_trial(_design(&"Peregrine Mk II"), "chin", HEIGHT)
	check_near(chin.mass, pair.mass, 0.01, "matched mass")
	for field in ["low", "high"]:
		check_near(chin[field], pair[field], 0.03 * pair[field], field + ": comparable head-on resistance")
	for mode in ["dry", "boost"]:
		var a: Dictionary = pair[mode]
		var b: Dictionary = chin[mode]
		check_near(b.pitch, a.pitch, 0.2, mode + ": similar powered trim")
		check_near(b.stick, a.stick, 0.05, mode + ": trim authority")
		check_near(b.accel, a.accel, 0.05 * a.accel, mode + ": acceleration")
		check_near(b.speed, a.speed, 0.05 * a.speed, mode + ": timed speed")
		check_near(b.used, a.used, 0.05 * a.used, mode + ": fuel cost")
		check(b.crossing > 0.0 and b.final > 1.0, mode + ": still supersonic")
	for speed: float in [120.0, START_SPEED, 340.0]:
		await _scoop_loss_run(HEIGHT, speed, 0, true)


func _scoop_loss_run(height: float, speed: float, side: int, chin := false) -> void:
	var design := _design(&"Peregrine Mk II" if chin else &"Peregrine")
	var plane := await _prepare_gear_up(design)
	plane.design = design
	plane._change_state(Vessel.State.FLYING)
	var core := plane.core
	core.activate_stage()
	core.hold = IgnVessel.HOLD_OFF
	core.throttle = 1.0
	core.afterburner = false
	var radius := world.get_body_def().radius_km * 1000.0 + height
	var trim := _trim(core, speed, radius)
	var entry := core.get_instruments(world)
	var label := "Peregrine %.0f m/s, lost %s" % [speed, {0: "none", -1: "left", 1: "right"}[side]]
	if chin:
		label = "Mk II %.0f m/s, lost SI-4" % speed
	if chin or side != 0:
		var snapshot := core.write()
		for part in plane.design.parts:
			if part.id == &"intake_heavy" or (part.id == &"intake_side" and signf(part.at.origin.x) == side):
				for saved: Dictionary in snapshot.parts:
					if saved.name == part.name:
						saved.temperature = core.get_part_state(part.name).failure_temperature + 1.0
		core.read(snapshot)
		plane._break_hot_parts()
		while not core.is_shape_ready():
			await tree.process_frame
		# An uncrewed fixture cuts power during breakup. Restore the pilot's command only.
		core.throttle = 1.0
		core.hold = IgnVessel.HOLD_OFF
	core.get_push(world, 0.0)
	var at := core.get_instruments(world)
	var fraction := 0.0 if chin else (1.0 if side == 0 else 0.5)
	check_near(at.jet_thrust, fraction * entry.jet_thrust, 1.0, label + ": immediate thrust")
	check_near(at.surface_speed, speed, 0.01, label + ": continuous speed")
	check_near(at.mass, entry.mass - 30.0 * (1.0 - fraction), 0.01, label + ": mass")
	var bank := 0.0
	var slip := 0.0
	var deviation := 0.0
	var track := 0.0
	for step in 20 * HZ:
		# Keep the intact trim for the first second. Then let the same level
		# controller as the matched profiles correct pitch and bank only.
		if step >= HZ and step % 60 == 0:
			var predictor := core.copy()
			predictor.throttle = 1.0
			predictor.hold = IgnVessel.HOLD_OFF
			trim = _trim(predictor, at.surface_speed, radius)
		core.turn = Vector3(trim.y, 0, 0) if step < HZ else _level_stick(at, height, trim)
		if not core.fly(world, 1.0 / HZ, true) or core.overheated():
			check(false, label + ": failed in flight")
			break
		at = core.get_instruments(world)
		var axes := Basis(at.turn)
		bank = maxf(bank, absf(rad_to_deg(atan2(-axes.x.dot(at.up), axes.z.dot(at.up)))))
		slip = maxf(slip, absf(rad_to_deg(asin(at.air_velocity.normalized().x))))
		track = maxf(track, absf(rad_to_deg(atan2(at.surface_direction.dot(Vector3.LEFT), at.surface_direction.dot(Vector3.BACK)))))
		deviation = maxf(deviation, absf(at.height - height))
	print("A11.6 %s: 20 s speed %.2f, peak bank %.3f slip %.3f track %.3f height error %.3f" % [
		label, at.surface_speed, bank, slip, track, deviation])
	check(bank < 10.0 and slip < 4.0, label + ": bounded bank and slip")
	check(deviation < 5.0 and at.ground_height > 1000.0, label + ": maintains altitude")
	check(track < 2.0, label + ": limited uncommanded track change")
	if chin:
		check(at.jet_thrust == 0 and not at.reheat, label + ": flameout persists")
		check_near(at.total_fuel, entry.total_fuel, 0.001, label + ": no fuel burn after loss")
		check(at.surface_speed < speed, label + ": losing speed in unpowered flight")
	if speed == 340.0:
		# Separate matched manual inputs on the surviving airframe, starting
		# in Mach 1 trim rather than at different end speeds of the loss runs.
		var pilot := Pilot.new()
		pilot.vessel = plane
		pilot.active = true
		pilot.holds = false
		for direction in ["left", "right"]:
			plane.core = core.copy()
			var yaw := _lateral(pilot, height, speed, "yaw_" + direction, 1.0)
			var sign_of_turn := 1.0 if direction == "right" else -1.0
			print(label, " rudder ", direction, " track ", yaw.track, " bank ", yaw.bank, " slip ", yaw.slip)
			check(sign_of_turn * yaw.track > 0 and sign_of_turn * yaw.nose > 0, label + ": rudder " + direction)
			check(yaw.slip < 4 and absf(yaw.bank) < 15, label + ": bounded rudder coupling")
		plane.core = core
		pilot.free()
	plane.free()


# Fixed attitude, neutral surfaces and no thrust. Do not infer inlet resistance
# from the acceleration of two aircraft with potentially different masses.
func _axial_drag_kn(core: IgnVessel, speed: float, height: float) -> float:
	core.activate_stage()
	core.hold = IgnVessel.HOLD_OFF
	core.throttle = 0.0
	core.afterburner = false
	var radius := world.get_body_def().radius_km * 1000.0 + height
	var drag := -_forces(core, speed, 0.0, 0.0, radius).x
	var at := core.get_instruments(world)
	check_near(at.height, height, 0.1, "matched altitude")
	check_near(at.mach, speed / 340.0, 0.001, "matched Mach")
	check_near(at.jet_thrust, 0.0, 0.01, "unpowered drag sample")
	return drag / 1000.0


## A10.5: trim the new stock aircraft at three tank levels.
func test_stock_airbrake_trim() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	var elevation := world.get_height_of(Vector3.ZERO)
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 300.0 - elevation)
	for title: StringName in [&"Peregrine", &"Peregrine Mk II", &"Raven", &"Raven Mk II"]:
		var plane := await _gear_up_plane(title)
		var mains := plane.landing_gear.filter(func(leg: RocketPart) -> bool: return not leg.nose)
		var main_y: float = (plane._place_of(mains[0]) * mains[0].axle).y
		for fuel: float in [1.0, 0.25, 0.0]:
			var core := plane.core.copy()
			var data := core.write()
			for part in data.parts:
				part.fuel *= fuel
			core.read(data)
			core.throttle = 0.0
			core.hold = IgnVessel.HOLD_OFF
			var trim := _trim(core, 120.0, world.get_body_def().radius_km * 1000.0 + 300.0)
			print("%s fuel %.2f CG %.3f pitch %.2f stick %.3f" % [title, fuel, core.get_center_of_mass().y, rad_to_deg(trim.x), trim.y])
			check(core.get_center_of_mass().y > main_y, title + ": CG ahead of main axle")
			check(absf(trim.y) < 1.0, title + ": power-off trim with authority left")
		plane.free()


## A10.0: stock jets before adding airbrake segments. Measure an unpowered,
## gear-up slowdown, not a descent or the A9 braking roll on the runway.
func test_airbrake_baseline() -> void:
	const HEIGHT := 300.0
	# Time (s) and distance (m) for the original A9 airframes, not targets
	# for a fitted segment. Allow 1% for numerical differences.
	const REFERENCE := {
		&"Peregrine": Vector2(24.233, 2258.90),
		&"Raven": Vector2(19.026, 1813.15),
		&"Raven Mk II": Vector2(18.268, 1748.11),
	}
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 0.0)
	var elevation := world.get_height_of(Vector3.ZERO)
	for title: StringName in REFERENCE:
		var plane := await _gear_up_plane(title, false)
		world.place(&"home", Villages.PAD.x, Villages.PAD.y, HEIGHT - elevation)
		check(plane.aircraft and plane.gear_up, title + ": gear stowed")
		check(plane.brake_chute_status().brake_chute_state == BrakeChuteModule.State.READY, title + ": packed")
		var result := _power_off_run(title, plane.core, HEIGHT)
		var expected: Vector2 = REFERENCE[title]
		check_near(result.x, expected.x, expected.x * 0.01, title + ": slowdown time")
		check_near(result.y, expected.y, expected.y * 0.01, title + ": horizontal distance")
		check(plane.chute_is_closed(), title + ": no chute deployment")
		plane.free()


func _power_off_run(label: String, core: IgnVessel, height: float) -> Vector2:
	const ENTRY := 120.0
	const EXIT := 70.0
	var data := core.write()
	for part in data.parts:
		part.fuel *= 0.25
	core.read(data)
	core.activate_stage()
	core.throttle = 0.0
	core.afterburner = false
	core.hold = IgnVessel.HOLD_OFF
	var radius := world.get_body_def().radius_km * 1000.0 + height
	var trim := _trim(core, ENTRY, radius)
	var at := core.get_instruments(world)
	var fuel: float = at.total_fuel
	var speed: float = at.air_velocity.length()
	var horizontal := _horizontal_speed(at)
	check_near(speed, ENTRY, 0.001, label + ": starting airspeed")
	check_near(at.height, height, 0.01, label + ": starting height")
	check(fuel > 0.0 and fuel == 0.25 * at.total_capacity, label + ": quarter tanks")
	var distance := 0.0
	var deviation := 0.0
	var clearance := INF
	var elapsed := 0.0
	for tick in HZ * SECONDS:
		if tick > 0 and tick % 30 == 0:
			# Re-trim a copy only. The measured aircraft flies continuously.
			var predictor := core.copy()
			predictor.throttle = 0.0
			predictor.hold = IgnVessel.HOLD_OFF
			trim = _trim(predictor, speed, radius)
		core.turn = _level_stick(at, height, trim)
		if not core.fly(world, 1.0 / HZ, true) or core.overheated():
			check(false, label + ": impact or overheating")
			return Vector2.ZERO
		at = core.get_instruments(world)
		var next: float = at.air_velocity.length()
		if at.thrust != 0.0 or next >= speed:
			check(false, label + ": expected a continuous unpowered slowdown")
			return Vector2.ZERO
		deviation = maxf(deviation, absf(at.height - height))
		clearance = minf(clearance, at.ground_height)
		# Interpolate the last tick to the exact exit airspeed.
		var fraction := inverse_lerp(speed, next, EXIT) if next <= EXIT else 1.0
		var final_horizontal := _horizontal_speed(at)
		distance += 0.5 * (horizontal + lerpf(horizontal, final_horizontal, fraction)) * fraction / HZ
		elapsed = (tick + fraction) / HZ
		speed = next
		horizontal = final_horizontal
		if speed <= EXIT:
			break
	check(speed <= EXIT, label + ": reached 70 m/s")
	check(deviation < 5.0 and clearance > 100.0, label + ": level and clear of terrain")
	check_near(at.total_fuel, fuel, 0.001, label + ": no fuel burned")
	print("A10.0 %s: %.2f kg, %.1f kg fuel, %.3f s, %.2f m, mean %.3f m/s², max height error %.3f m, clearance %.1f m" % [
		label, at.mass, fuel, elapsed, distance, (ENTRY - EXIT) / elapsed, deviation, clearance])
	return Vector2(elapsed, distance)


func _horizontal_speed(at: Dictionary) -> float:
	return sqrt(maxf(0.0, at.surface_speed * at.surface_speed - at.vertical_speed * at.vertical_speed))


## The air and ground paths must agree on the pack's clock, including aborts.
func test_brake_chute_in_flight() -> void:
	world.place(&"home", Villages.PAD.x, Villages.PAD.y, 1000.0)
	var design := ReadyMade.get_design(&"Raven")
	var cones := design.parts.filter(func(p: VesselDesign.Part) -> bool: return p.id == &"brake_chute_tail")
	check_equal(cones.size(), 1, "stock Raven carries a centreline chute")
	var part: StringName = cones[0].name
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
		# A9.0 retains the original airframes. A9.6 compares identical stock fits.
		var design := ReadyMade.get_design(title, fitted, false)
		var start: Vector3 = strip.position + strip.START
		if fitted and title == &"Peregrine":
			# Keep the asymmetric yaw check separate from the balanced stock design.
			var shoulder := ReadyMade.get_design(title, false)
			shoulder.put_around(&"brake_chute_pod", 1, 1, deg_to_rad(60), 0.25)
			shoulder.order_stages()
			var single := await _rollout(shoulder, start, true)
			var pulled := await _rollout(shoulder, start, true, true)
			check(pulled > 0.0 and pulled < single, "single pod shortens the roll")
		var braked := await _rollout(design, start, true)
		var coast := await _rollout(design, start, false)
		check(coast > braked and braked > 0.0, "%s: wheel brakes shorten the roll" % title)
		if fitted:
			var chute := await _rollout(design, start, false, true)
			var both := await _rollout(design, start, true, true)
			check(chute < coast and both < chute, title + ": chute alone slows the aircraft; wheels still help")
			check(both >= 100.0 and both <= 150.0, title + ": 100–150 m including deployment")
			check(both <= 0.65 * braked, title + ": at least 35% shorter than wheels on the same aircraft")
	Engine.physics_ticks_per_second = old_rate
	Engine.time_scale = old_scale


func _rollout(design: VesselDesign, origin: Vector3, brake: bool, deploy := false) -> float:
	var mode := "wheels" if brake else "coast"
	if deploy:
		mode = "wheels + chute" if brake else "chute"
	var label := "%s %s" % [design.title, mode]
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
		plane._update_instruments()
		check(plane.toggle_brake_chutes() == "" and not plane.chute_is_closed(), label + ": deploy at measurement gate")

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
	elif deploy:
		check(drift < 2.0, label + ": chute-only roll tracks straight without steering")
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
