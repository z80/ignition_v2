class_name Vessel
extends RigidBody3D
## A rocket, or what is left of it. One rigid body, whatever number of parts.
##
## Its flight is calculated by an [IgnVessel]. Near the ground Godot's physics moves it and only asks
## for the forces; higher up, nothing can touch it, and the core does everything exactly.

signal state_changed
signal stage_activated(stage: int)
signal separated ## Something has fallen off.
signal crashed(speed: float)
signal thermal_failure(parts: PackedStringArray, injured: Array[String])
signal dropped(rest: Vessel, away: Vector3) ## The same, as a vessel of its own. `away`: where to, axes of the vessel.
signal undocked(rest: Vessel, away: Vector3) ## `away`: where to, axes of this vessel.
signal wakes ## Is about to start its engines after a rest.
signal landed ## Came to rest without the eyes of the player.

enum State {
	RESTING, ## Stands or lies on the ground. No physics at all.
	TOUCHING, ## Near the ground, moved by Godot.
	FLYING, ## Moved by the core.
	DESTROYED,
}

@export var vessel_name := "Vessel"
@export var world: IgnWorldView
## The world goes along with it. Only for the vessel of the player. All others move after the world.
@export var is_followed := false:
	set(value):
		is_followed = value
		process_priority = 0 if value else 45
		_path_age = INF
@export var crash_speed := 11.0 ## m/s
@export var water_speed_down := 15.0 ## m/s straight into the sea. More, and it breaks.
@export var water_speed_along := 50.0 ## m/s over the waves.
@export var destination := &"" ## Another body, or nothing: only to orbit and back.

const LEAVE_GROUND := 90.0 ## m. Higher than this, only the core flies.
const NEAR_GROUND := 60.0
const WARPS: PackedFloat64Array = [1.0, 2.0, 4.0, 10.0, 50.0, 100.0, 1000.0, 10000.0, 100000.0, 500000.0, 1000000.0]
const FAST_COAST := 100000.0 ## Above this, check the projected flight before taking a long step.
const FASTEST_WITH_FORCES := 4.0
const VISIBLE_TO := 40000.0 ## m. Farther away nothing of it is shown, and nothing can touch it.
const PHYSICS_TO := 2500.0 ## m. Farther away the core lands it, without Godot's physics.
const PUMP := 40.0 ## kg/s
const BREAKS_AT := 11.0 ## m/s, for whatever comes down without the eyes of the player.

var core := IgnVessel.new()
var state := State.RESTING
var warp_index := 0
var warp := 1.0 ## What really happens; less than chosen when something is near.
var instruments := {}
var ground_velocity := Vector3.ZERO
var air_density := 0.0
var heat_warning := ""
var heat_load := 0.0
## For the report at the end: "began" (s of the world), "highest" (m above Earth), "landed" and "visited" (names of bodies).
var story := {"began": -1.0, "highest": 0.0, "landed": [], "visited": []}
var home := Vector2(7.215, -177.36) ## Latitude and longitude of the place it returns to.
var legs_out := false
var plan := PackedFloat64Array() ## Burns: time, then change of speed forward, sideways, outward for each.
var path := [] ## See IgnVessel.get_legs().
var coast_path := [] ## Same epoch, free of the remaining burns. Empty without a plan.
var itinerary := {} ## Dates, destination and status, independent of the current pilot's task.
var burn_purpose := "Manual"
var next_event := INF ## Seconds until the pilot has something to do. Time warp ends before.
var is_resting: bool:
	get:
		return state == State.RESTING

## Permanent number, given by the [Fleet].
var id := 0
var design: VesselDesign ## From which it was built, with parts that may be gone by now.
var crew: Array[String] = []
## The ships that are docked here, by their numbers: "name", "crew", "destination", "pilot". Empty: only one.
var ships: Dictionary[int, Dictionary] = {}
var mother_id := 0 ## Number of the ship that waits for this lander.
var wish := PackedFloat64Array() ## The date for the flight to another planet that was chosen in the hangar: departure, arrival. Empty: none.
var pump_into := &"" ## Group of tanks that is being filled, see IgnVessel.get_tanks(); empty: none.
var fleet: Fleet
var own_port := &"" ## The docking port that shall be used. Empty: the best one.
var target_port := &"" ## The same of the target.
var captain := "" ## The person of the player, if he is on board: he goes along with the ship that he steers.
var companions := PackedInt32Array() ## Previously separated crewed pieces, for emergency handover.
var target_id := 0 ## Number of another ship to meet, or 0.
var surface_destination: SurfaceNavigation.Destination ## A landmark, independent of the flight plan and vessel target.
var is_captured := false ## The magnets of a docking port hold it. Nothing else should steer now.
var has_ports := false
var own_pilot: Pilot ## Stays on board while the player is elsewhere.
var most_warp := INF ## Other vessels need the time to run no faster than this.

var air_show := AirShow.new()
var lowest := Vector3.ZERO ## Lower end, in the axes of the vessel.

var has_control_surfaces := false
var aircraft := false
var jet_cockpit := false
var gear_up := false
var running_jets: Array[EngineModule] = []
var landing_gear: Array[RocketPart] = []
var running_propellers: Array[EngineModule] = []
const AirbrakeModule := preload("res://parts/modules/airbrake_module.gd")
var _airbrakes: Array[StringName] = []
## Wheels use the command immediately on contact. The core moves the panels
## over time, including while airborne and when the gear is stowed.
var brakes := false:
	set(value):
		brakes = value
		core.airbrakes = value and has_airbrakes()
var _brake_chutes: Dictionary[StringName, BrakeChuteModule] = {}
var wheels_down := 0
var _parts: Dictionary[StringName, RocketPart] = {}
var _seat_of: Dictionary[String, StringName] = {} ## In which part everybody sits.
var _shape_outdated := false
var _path_age := INF
var _path_body := &""
var _still := 0.0
var _waits := false ## Until the ground below is solid.
var _rested := 0 ## Physics steps since it stands here.
var _is_wet := false ## The lowest point is in the sea.
var _last_velocity := Vector3.ZERO
var _just_changed := 0
var world_moves := false ## The world goes along with a flying vessel: then Godot's physics cannot be used.
var radius := 5.0 ## Around its centre of mass, m.

var _is_near := true
var _has_neighbour := false
var _pumped_at := 0.0 ## s
var _age := 0.0 ## Since the last look at the instruments, s.
var _body_def: IgnBodyDef
var _below: Node3D ## On the ground under the vessel, so that it is solid before we arrive.


func _init() -> void:
	gravity_scale = 0.0
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	continuous_cd = true
	can_sleep = false
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	freeze = true
	air_show.vessel = self
	add_child(air_show)
	physics_material_override = PhysicsMaterial.new()
	physics_material_override.friction = 0.9
	physics_material_override.bounce = 0.0


func _ready() -> void:
	if _parts.is_empty():
		_find_parts()
		core.set_parts(_describe())
		_update_shape()
	_below = Node3D.new()
	_below.top_level = true
	add_child(_below)
	if world:
		world.origin_moved.connect(_on_origin_moved)


# --- Parts

func _find_parts() -> void:
	_parts.clear()
	for node in find_children("*", "RocketPart", true, false):
		_parts[StringName(node.name)] = node


func _place_of(part: RocketPart) -> Transform3D:
	var out := part.transform
	var above := part.get_parent()
	while above != self:
		out = (above as Node3D).transform * out
		above = above.get_parent()
	return out


## Every part hangs directly on the vessel. Docking and separating change who holds whom.
func _flatten() -> void:
	var places := {}
	for part in _parts.values():
		places[part] = _place_of(part)
	for part: RocketPart in places:
		if part.get_parent() != self:
			part.reparent(self, false)
		part.transform = places[part]


func _describe() -> Array:
	var list := []
	var numbers := {}
	for part_name in _parts:
		var part := _parts[part_name]
		var about := part.describe(_place_of(part))
		var above := part.get_parent() as RocketPart
		about["parent"] = numbers[above] if above else -1
		numbers[part] = list.size()
		list.append(about)
	return list


## Collision shapes and the shape that the wind sees.
func _update_shape() -> void:
	air_show.reset_parts()
	for child in get_children():
		if child is CollisionShape3D:
			remove_child(child)
			child.queue_free()
	var faces := PackedVector3Array()
	var part_ends := {}
	var openings := core.get_open_nacelles()
	var heat := {}
	has_control_surfaces = false
	landing_gear.clear()
	wheels_down = 0
	jet_cockpit = _parts.values().any(func(part: RocketPart) -> bool: return part.scene_file_path == "res://parts/jet_cockpit.tscn")
	if not jet_cockpit:
		gear_up = false
	var cockpit := jet_cockpit
	for part_name in _parts:
		var part := _parts[part_name]
		var place := _place_of(part)
		if part.has_method(&"align_axle"):
			landing_gear.append(part)
			# Keep the gear's mass, not its exposed tyre drag or ground contacts.
			part.visible = not gear_up
			if gear_up:
				continue
		cockpit = cockpit or part.scene_file_path == "res://parts/cockpit.tscn"
		for shape: CollisionShape3D in part.get_own("CollisionShape3D"):
			var copy := CollisionShape3D.new()
			copy.shape = shape.shape
			copy.transform = place * part._relative(shape)
			copy.disabled = not _is_solid()
			add_child(copy)
			shape.disabled = true
		if part is WingPart:
			faces.append_array(place * part.wind_faces)
			has_control_surfaces = has_control_surfaces or part.flap != null
		var open := openings.has(part_name)
		var extra := part.thermal_faces(open)
		if not extra.is_empty():
			heat[part_name] = place * extra
		var models := part.get_own("MeshInstance3D")
		air_show.register_part(part, models)
		for model: MeshInstance3D in models:
			if not part is WingPart:
				faces.append_array(place * part._relative(model) * part.wind_faces_of(model, open))
			model.material_overlay = null
		part_ends[part_name] = faces.size()
	aircraft = cockpit and not landing_gear.is_empty()
	core.set_shape(faces, _parts.values().any(func(part: RocketPart) -> bool: return part is WingPart), part_ends, heat)
	air_show.set_shape(faces)
	lowest = Vector3(0.0, INF, 0.0)
	for corner in faces:
		lowest.y = minf(lowest.y, corner.y)
	if faces.is_empty():
		lowest.y = 0.0
	_update_mass()
	has_ports = false
	_airbrakes.clear()
	_brake_chutes.clear()
	for part in _parts.values():
		for module in part.get_modules():
			has_ports = has_ports or module is PortModule
			if module is AirbrakeModule:
				_airbrakes.append(part.name)
			elif module is BrakeChuteModule:
				_brake_chutes[part.name] = module
	radius = 0.5
	for corner in faces:
		radius = maxf(radius, corner.distance_to(center_of_mass))


func has_airbrakes() -> bool:
	return not _airbrakes.is_empty()


## No hardware returns -1. If joined segments differ, report the most open
## one so the HUD never says CLOSED while a panel is still out.
func airbrake_extension() -> float:
	var travel := -1.0
	for part_name in _airbrakes:
		travel = maxf(travel, core.get_part_state(part_name).get("airbrake_extension", -1.0))
	return travel


## Fitted packs share a command. When assemblies are joined, an extended
## pack takes priority over ready ones so a go-around always cancels drag.
func brake_chute_status() -> Dictionary:
	var status := {}
	for part_name in _brake_chutes:
		var pack := core.get_part_state(part_name)
		match pack.get("brake_chute_state"):
			BrakeChuteModule.State.OPENING, BrakeChuteModule.State.OPEN:
				return pack
			BrakeChuteModule.State.REPACKING:
				status = pack
			BrakeChuteModule.State.SPENT:
				if status.get("brake_chute_state") != BrakeChuteModule.State.REPACKING:
					status = pack
			BrakeChuteModule.State.READY:
				if status.is_empty():
					status = pack
	return status


## Use the current air-relative velocity, not ground speed or the pressure
## from the last force step (zero just after loading a flight).
func brake_chute_limit() -> String:
	if state != State.FLYING and state != State.TOUCHING:
		return "PARKED"
	if instruments.get("height", 0.0) < 0.0 and world.has_sea():
		return "UNDERWATER"
	var density: float = instruments.get("air_density", 0.0)
	if density < BrakeChuteModule.MIN_DENSITY:
		return "THIN AIR"
	var air: Vector3 = instruments.get("air_velocity", Vector3.ZERO)
	if air.length() < BrakeChuteModule.MIN_SPEED:
		return "TOO SLOW"
	if 0.5 * density * air.length_squared() > BrakeChuteModule.MAX_PRESSURE:
		return "TOO FAST"
	return ""


## Returns a temporary pilot message. Successful deployment speaks for itself
## on the dedicated instruments line.
func toggle_brake_chutes() -> String:
	var status := brake_chute_status()
	match status.get("brake_chute_state"):
		null:
			return "No brake chute fitted."
		BrakeChuteModule.State.OPENING, BrakeChuteModule.State.OPEN:
			core.set_brake_chutes(false)
			return "Brake chute retracted. Stop to repack."
		BrakeChuteModule.State.SPENT:
			return "Brake chute spent. Stop to repack."
		BrakeChuteModule.State.REPACKING:
			return "Brake chute is repacking."
	match brake_chute_limit():
		"PARKED", "TOO SLOW":
			return "Brake chute needs at least %.0f m/s of airspeed." % BrakeChuteModule.MIN_SPEED
		"UNDERWATER":
			return "Cannot deploy a brake chute underwater."
		"THIN AIR":
			return "Air too thin for the brake chute."
		"TOO FAST":
			return "Slow down first. Brake chute limit: %.1f kPa dynamic pressure." % (BrakeChuteModule.MAX_PRESSURE / 1000.0)
	stop_warp()
	core.set_brake_chutes(true)
	return ""


## Stow the gear only once clear of the ground; extension is always available.
func toggle_wheels() -> bool:
	if not jet_cockpit or landing_gear.is_empty():
		return false
	if not gear_up and (is_resting or wheels_down > 0 or instruments.get("ground_height", 0.0) < 4.0):
		return false
	gear_up = not gear_up
	shape_changed()
	return true


## After something has moved, for example landing legs.
func shape_changed() -> void:
	_shape_outdated = true


func _update_mass() -> void:
	mass = maxf(core.get_mass(), 0.1)
	center_of_mass = core.get_center_of_mass()
	inertia = core.get_inertia().max(Vector3.ONE)


func get_part(part_name: StringName) -> RocketPart:
	return _parts.get(part_name)


func has_part(part_name: StringName) -> bool:
	return _parts.has(part_name)


# --- States

## Stands at this place of the world.
func put(place: Transform3D) -> void:
	_change_state(State.RESTING)
	_rested = 0
	global_transform = place
	core.from_body(world, place, Vector3.ZERO, Vector3.ZERO)
	core.begin_rest(world)
	ground_velocity = Vector3.ZERO
	reset_physics_interpolation()
	_update_instruments()


func _change_state(new_state: State) -> void:
	if new_state == state:
		return
	state = new_state
	_still = 0.0
	_rested = 0
	_just_changed = 4
	freeze = state != State.TOUCHING
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_ON if state == State.TOUCHING else Node.PHYSICS_INTERPOLATION_MODE_OFF
	_update_solid()
	if state == State.RESTING:
		core.begin_rest(world)
	if world:
		world.keep_solid_near(self, 26.0 if state == State.TOUCHING else 0.0)
		if is_followed:
			world.time_warp = 0.0 if state == State.FLYING else 1.0
	if state == State.TOUCHING:
		warp_index = 0
		warp = 1.0
		linear_velocity = core.get_ground_velocity(world)
		angular_velocity = core.get_ground_spin(world)
		_last_velocity = linear_velocity
		_is_wet = core.get_sea_clearance(world) <= 0.0
		_update_mass()
	reset_physics_interpolation()
	state_changed.emit()


func wake() -> void:
	# The physics engine first has to know where it stands. After that, running engines wake it.
	if state == State.RESTING and _rested > 2:
		wakes.emit()
		_change_state(State.TOUCHING)


func _wants_to_move() -> bool:
	return (core.throttle > 0.0 and core.has_thrust()) or core.turn.length() > 0.1


## Boosters with solid fuel do not ask for the throttle.
func is_pushing() -> bool:
	return core.has_thrust() and (core.throttle > 0.0 or instruments.get("thrust", 0.0) > 0.0)


func _physics_process(delta: float) -> void:
	if world == null:
		return
	if state == State.TOUCHING and core.overheated():
		_break_hot_parts()
		return
	if state == State.RESTING:
		_rested += 1
		if is_followed and _wants_to_move():
			wake()
		return
	if state != State.TOUCHING:
		return
	if not is_followed and global_position.length() > PHYSICS_TO:
		hand_over()
		return
	if not world.is_solid_near(self) and _height() < 25.0:
		# The ground is still being built.
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO
		_waits = true
		return
	if _waits:
		_waits = false
		linear_velocity = core.get_ground_velocity(world)
		angular_velocity = core.get_ground_spin(world)
		_last_velocity = linear_velocity
	core.from_body(world, global_transform, linear_velocity, angular_velocity)
	if _touches_water():
		return
	var push := core.get_push(world, delta)
	if core.overheated():
		_break_hot_parts()
		return # Never apply the old assembly's forces to a fragment.
	_update_mass()
	apply_central_force(push[0])
	apply_torque(push[1])
	wheels_down = 0
	var steering := core.turn.z
	if not gear_up and jet_cockpit and aircraft:
		# Keep the nosewheel's original high-speed limit independent of rudder travel.
		var pressure: float = instruments.get("air_pressure", 0.0)
		steering *= clampf(4200.0 / maxf(pressure, 1.0), 0.12, 1.0)
	for gear in landing_gear:
		if gear_up:
			break
		gear.roll(self, steering, brakes, delta)
		if gear.touching:
			wheels_down += 1
	ground_velocity = linear_velocity

	# A hit changes the speed much more than all forces can within one step.
	var jolt := (linear_velocity - _last_velocity).length()
	var fast := _last_velocity.length()
	_last_velocity = linear_velocity + push[0] / mass * delta
	if _just_changed > 0:
		_just_changed -= 1
	elif jolt > crash_speed:
		destroy(maxf(jolt, fast))
		return

	var moves := linear_velocity.length() > 0.15 or angular_velocity.length() > 0.06
	_still = 0.0 if moves or _wants_to_move() else _still + delta
	if _still > 1.5:
		_change_state(State.RESTING)
	elif _height() > LEAVE_GROUND:
		_change_state(State.FLYING)
	elif is_followed and global_position.length() > 1000.0:
		world.move_origin(global_position)


## Water is hard for whoever is fast. True: nothing is left of the vessel.
func _touches_water() -> bool:
	var above := core.get_sea_clearance(world)
	if above > 0.2:
		_is_wet = false
	if above > 0.0 or _is_wet:
		return false
	_is_wet = true
	if not _survives_water(linear_velocity):
		destroy(linear_velocity.length())
		return true
	var speed := linear_velocity.length()
	if speed > 1.5 and _is_near:
		_splash(speed)
	return false


func _survives_water(velocity: Vector3) -> bool:
	var up := world.get_vertical(global_position)
	var down := -velocity.dot(up)
	return down < water_speed_down and (velocity + up * down).length() < water_speed_along


## A column of water, as high as mass and speed make it.
func _splash(speed: float) -> void:
	var splash := Splash.new()
	splash.size = clampf(pow(mass * speed * speed / 40000.0, 1.0 / 3.0), 0.5, 7.0)
	var at := Transform3D(Basis(Quaternion(Vector3.UP, world.get_vertical(global_position))), world.get_ground(to_global(center_of_mass)))
	splash.transform = (get_parent() as Node3D).global_transform.affine_inverse() * at
	get_parent().add_child(splash)


## Near the ground, but not standing on anything.
func is_in_air() -> bool:
	return state == State.TOUCHING and not test_move(global_transform, -world.get_vertical(global_position) * 0.6)


func _on_origin_moved(offset: Vector3) -> void:
	if state != State.FLYING:
		global_position -= offset
		reset_physics_interpolation()


func _height() -> float:
	return core.get_instruments(world)["ground_height"]


## Flies as many seconds of the game as this picture lasts.
func _process(delta: float) -> void:
	if world == null or state == State.DESTROYED:
		return
	if core.overheated():
		_break_hot_parts()
		return
	if state == State.RESTING:
		_stay_on_ground()
		if core.overheated():
			_break_hot_parts()
			return
	elif state == State.FLYING and is_followed:
		warp = _possible_warp(delta)
		var time := delta * warp
		var alive := time <= 0.0 or (core.coast(world, time) if warp > FASTEST_WITH_FORCES else core.fly(world, time, true))
		world.follow(core)
		global_transform = core.get_transform(world)
		ground_velocity = core.get_ground_velocity(world)
		if core.overheated():
			_break_hot_parts()
			return
		if not alive:
			if is_finite(core.get_sea_clearance(world)) and _survives_water(ground_velocity):
				_change_state(State.TOUCHING) # Swims, for example after loading.
				return
			destroy(ground_velocity.length())
			return
	elif state == State.FLYING:
		_fly_unwatched()
		if state == State.DESTROYED:
			return
	_run_pump()
	_see_whether_near()
	_age += delta
	if not _is_near and _age < 1.0:
		return
	_age = 0.0
	_update_instruments()
	if state == State.FLYING:
		_update_mass()
		_approach_ground()
	if not _is_near:
		return
	running_propellers.clear()
	running_jets.clear()
	heat_warning = ""
	heat_load = 0.0
	for part_name in _parts:
		var about: Dictionary = core.get_part_state(part_name)
		air_show.show_part(_parts[part_name], about, instruments.surface_direction)
		if about.heat_load >= 0.7 and about.heat_load > heat_load:
			heat_load = about.heat_load
			heat_warning = "%s   %d%%   ·   %.0f / %.0f °C" % [String(part_name).capitalize(),
				roundi(100 * heat_load), about.temperature - 273.15, about.failure_temperature - 273.15]
		if _parts[part_name].has_meta(&"inlet_drag"):
			_parts[part_name].call(&"set_intake_mach", instruments.get("mach", 0.0))
		if about.has("deflection") and _parts[part_name] is WingPart:
			(_parts[part_name] as WingPart).set_deflection(about.deflection)
		for module in _parts[part_name].get_modules():
			module.show_state(about, self)
	if heat_load >= 0.95:
		stop_warp()
	if _shape_outdated:
		_shape_outdated = false
		_update_shape()
	_update_path(delta)


# --- Without the eyes of the player

## Somebody could steer it from here. Everything else is what is left of old stages.
func is_ship() -> bool:
	return get_seats() > 0


func get_seats() -> int:
	return _parts.values().reduce(func(sum: int, part: RocketPart) -> int: return sum + part.get_seats(), 0)


## Of all tanks and boosters, kg.
func get_fuel() -> float:
	var out := 0.0
	for part_name in _parts:
		out += core.get_part_state(part_name).get("fuel", 0.0)
	return out


## No parachute brakes, and none is about to.
func chute_is_closed() -> bool:
	for part_name in _parts:
		var about := core.get_part_state(part_name)
		if about.get("chute_open", 0.0) > 0.0 or about.get("chute_armed", false):
			return false
		if about.get("brake_chute_state") in [BrakeChuteModule.State.OPENING, BrakeChuteModule.State.OPEN]:
			return false
	return true


func has_legs() -> bool:
	return _parts.values().any(func(part: RocketPart) -> bool: return part.get_modules().any(func(module: PartModule) -> bool: return module is LegModule))


## The pilot who stays on board, or at least his notes.
func get_pilot() -> Pilot:
	if own_pilot == null:
		own_pilot = Pilot.new()
		own_pilot.vessel = self
		add_child(own_pilot)
	return own_pilot


func _fly_unwatched() -> void:
	warp = 1.0
	var now := world.get_time_seconds()
	if own_pilot and own_pilot.autopilot:
		own_pilot.fly_alone(now)
	elif own_pilot and own_pilot.carries_on():
		own_pilot.carry_on(now)
		if own_pilot.carries_on():
			return # What is left of the time follows in the next picture.
	elif own_pilot and air_density > 0.0:
		own_pilot.steer_unwatched(0.0)
	if state == State.FLYING and not (own_pilot and own_pilot.autopilot) and now > core.get_time():
		go_on(now - core.get_time(), true)
	if state == State.FLYING:
		global_transform = core.get_transform(world)


## Flies for some seconds. `quiet`: without engines, then any length of time is possible.
func go_on(time: float, quiet: bool) -> void:
	if core.overheated():
		_break_hot_parts()
		return
	var fate := IgnVessel.FLIES
	if quiet:
		fate = core.drift(world, core.get_time() + time, not is_ship(), true) as IgnVessel.Fate
	elif not core.fly(world, time, true) or core.get_clearance(world) < 0.0:
		fate = IgnVessel.HITS
	if core.overheated():
		global_transform = core.get_transform(world)
		_break_hot_parts()
		return
	ground_velocity = core.get_ground_velocity(world)
	var is_sea := fate == IgnVessel.HITS and is_finite(core.get_sea_clearance(world))
	if fate == IgnVessel.HITS and (_survives_water(ground_velocity) if is_sea else ground_velocity.length() < BREAKS_AT):
		core.throttle = 0.0
		core.settle(world)
		_change_state(State.RESTING)
		landed.emit()
	elif fate != IgnVessel.FLIES:
		global_transform = core.get_transform(world)
		destroy(ground_velocity.length())


## For the pilot who flies alone: what the instruments show after a step of this length.
func look(step: float) -> void:
	_update_instruments()
	_update_path(step)


func _stay_on_ground() -> void:
	core.keep(world)
	var place := core.get_transform(world)
	if place.origin.distance_to(global_position) > 0.004 or not place.basis.is_equal_approx(global_basis):
		global_transform = place
		reset_physics_interpolation()


## Leaves Godot's physics, because the player goes away.
func hand_over() -> void:
	if state != State.TOUCHING:
		return
	core.from_body(world, global_transform, linear_velocity, angular_velocity)
	_change_state(State.FLYING)
	if not is_pushing() and core.get_clearance(world) < 0.6 and core.get_ground_velocity(world).length() < BREAKS_AT:
		core.settle(world)
		_change_state(State.RESTING)


func _see_whether_near() -> void:
	var near := is_followed or global_position.length() < VISIBLE_TO
	if near != _is_near:
		_is_near = near
		_update_solid()
	visible = near


func _is_solid() -> bool:
	return _is_near and (state == State.RESTING or state == State.TOUCHING or state == State.FLYING and _has_neighbour)


## Another vessel is so close that both could touch, see [Contacts].
func set_has_neighbour(value: bool) -> void:
	if value != _has_neighbour:
		_has_neighbour = value
		_update_solid()


func _update_solid() -> void:
	# In flight only other vessels can be touched, and Godot's own physics does not take part.
	collision_layer = Contacts.LAYER if state == State.FLYING else 1 | Contacts.LAYER
	collision_mask = 0 if state == State.FLYING else 1
	for child in get_children():
		if child is CollisionShape3D:
			child.disabled = not _is_solid()


# --- Contacts

func get_velocity_at(at: Vector3) -> Vector3:
	match state:
		State.FLYING:
			return core.get_velocity_at(world, at)
		State.TOUCHING:
			return linear_velocity + angular_velocity.cross(at - to_global(center_of_mass))
	return Vector3.ZERO


## Change of speed at this place for an impulse of 1 N s. 0: it does not move.
func get_yield(at: Vector3, direction: Vector3) -> float:
	return core.get_yield(world, at, direction) if state in [State.FLYING, State.TOUCHING] else 0.0


func push_at(at: Vector3, impulse: Vector3) -> void:
	if state == State.FLYING:
		core.hit(world, at, impulse)
		ground_velocity = core.get_ground_velocity(world)
		_path_age = INF
	elif state == State.TOUCHING:
		# Known at once, not only after the next step of the physics.
		linear_velocity += impulse / mass
		_last_velocity = linear_velocity
		apply_torque_impulse((at - to_global(center_of_mass)).cross(impulse))


func move_by(offset: Vector3) -> void:
	if state == State.FLYING:
		core.shift(world, offset)
		global_transform = core.get_transform(world)
	elif state == State.TOUCHING:
		global_position += offset


# --- Plan

func get_burn_count() -> int:
	@warning_ignore("integer_division")
	return plan.size() / 4


func set_plan(burns: PackedFloat64Array, purpose := "Manual") -> void:
	burn_purpose = purpose
	core.end_burn()
	plan = burns
	_path_age = INF
	_update_path(0.0)


## Puts a burn at its place in time. Returns its number.
func add_burn(time: float, change := Vector3.ZERO) -> int:
	var index := 0
	while index < get_burn_count() and plan[index * 4] < time:
		index += 1
	var burns := plan.duplicate()
	for k in 4:
		burns.insert(index * 4 + k, [time, change.x, change.y, change.z][k])
	set_plan(burns)
	return index


func set_burn(index: int, time: float, change: Vector3) -> void:
	var burns := plan.duplicate()
	for k in 4:
		burns[index * 4 + k] = [time, change.x, change.y, change.z][k]
	set_plan(burns)


func remove_burn(index: int) -> void:
	set_plan(plan.slice(0, index * 4) + plan.slice(index * 4 + 4), burn_purpose)


func _update_path(delta: float) -> void:
	var is_flown := is_followed or own_pilot != null and own_pilot.autopilot
	if not is_flown or instruments.is_empty():
		return
	if state != State.FLYING:
		if not path.is_empty():
			path = []
			coast_path = []
			core.predict(world, PackedFloat64Array())
		return
	_path_age += delta
	var body: StringName = instruments["body"]
	var pushes: bool = instruments["thrust"] > 0.0 or air_density > 0.0
	var over: bool = path.is_empty() or path[-1]["ends"] < core.get_time()
	if _path_age > ((0.2 if is_followed else 2.0) if pushes else 5.0) or body != _path_body or over:
		_path_age = 0.0
		_path_body = body
		# While a burn goes on, only the rest of it is ahead.
		var burns := plan
		if core.is_burning():
			burns = core.get_burn_left_as_plan() + plan.slice(4)
		core.predict(world, burns)
		path = core.get_legs(world)
		coast_path = core.get_coast_legs(world)


func _update_instruments() -> void:
	instruments = core.get_instruments(world)
	air_density = instruments["air_density"]


func _approach_ground() -> void:
	var height: float = instruments["ground_height"]
	if height > 1500.0 or not is_followed and (world_moves or global_position.length() > PHYSICS_TO):
		world.keep_solid_near(_below, 0.0)
		return
	# Where it will be when it arrives.
	var up: Vector3 = instruments["up"]
	var sinks := maxf(-float(instruments["vertical_speed"]), 1.0)
	var level := ground_velocity - up * ground_velocity.dot(up)
	_below.global_position = world.get_ground(global_position + level * minf(height / sinks, 6.0) * 0.5)
	world.keep_solid_near(_below, 30.0)
	if height < NEAR_GROUND and instruments["vertical_speed"] < 0.0:
		_change_state(State.TOUCHING)
		world.keep_solid_near(_below, 0.0)


# --- Commands

func activate_stage() -> void:
	var stage := core.get_stage()
	if stage < 0 or state == State.DESTROYED:
		return
	wake()
	_seat_everybody() # As long as everything is still in one piece.
	var fallen := core.activate_stage()
	for lower: IgnVessel in fallen:
		var root := _parts[StringName(lower.get_part_names()[0])]
		var away: Vector3 = root.describe(_place_of(root)).get("eject", Vector3.DOWN)
		dropped.emit(_drop(lower), away)
	if not fallen.is_empty():
		_find_parts()
		_update_shape()
		if state == State.RESTING and world:
			core.begin_rest(world) # The centre of mass anchoring the body has moved.
		if state == State.TOUCHING:
			linear_velocity = core.get_ground_velocity(world)
			_last_velocity = linear_velocity
		separated.emit()
	stage_activated.emit(stage)


## What falls off flies on as a vessel without command, or as a ship of its own if there are places for people.
func _drop(lower: IgnVessel) -> Vessel:
	var rest := _split_off(lower, lower.get_moved())
	rest.vessel_name = "Stage of " + vessel_name
	rest.global_transform = global_transform * lower.get_moved().affine_inverse()
	rest.crash_speed = 1.3 * BREAKS_AT
	if rest.is_ship():
		rest.vessel_name = _name_lower_part()
		rest.story = story.duplicate(true)
		_divide_people(rest)
		if not lower.get_members().is_empty():
			_share_ships(rest)
	else:
		rest.add_to_group(&"debris")
	rest._change_state(state)
	if state == State.RESTING and world:
		rest.core.begin_rest(world) # A newly created body is already RESTING: no transition runs.
	if rest.is_ship():
		rest._update_instruments() # Somebody may look at them at once.
	rest.add_collision_exception_with(self)
	for other: Vessel in get_tree().get_nodes_in_group(&"debris"):
		if other != rest:
			rest.add_collision_exception_with(other)
	return rest


func _name_lower_part() -> String:
	var out := "Lower part of " + vessel_name
	return fleet.get_free_name(out) if fleet else out


## After a separation: everybody stays in the part in which he sits. Both halves may have places of the same ship;
## then the lower one gets a number of its own.
func _divide_people(rest: Vessel) -> void:
	var gone := _seat_of.keys().filter(func(who: String) -> bool: return rest._parts.has(_seat_of[who]))
	if ships.is_empty():
		for who: String in gone:
			crew.erase(who)
			rest.crew.append(who)
	else:
		for number in rest.core.get_members():
			if not number in core.get_members():
				continue
			var fresh := fleet.get_next_id()
			rest.core.renumber(number, fresh)
			var theirs: Array = ships[number]["crew"].filter(func(who: String) -> bool: return who in gone)
			ships[number]["crew"] = ships[number]["crew"].filter(func(who: String) -> bool: return not who in gone)
			ships[fresh] = {"name": rest.vessel_name, "crew": theirs, "destination": "", "pilot": {}}
			fleet.note_numbers(self)
	for who: String in gone:
		rest._seat_of[who] = _seat_of[who]
		_seat_of.erase(who)


## A new vessel for these parts. `moved`: the axes of this one in those of the new one.
func _split_off(lower: IgnVessel, moved: Transform3D) -> Vessel:
	_flatten()
	var names := lower.get_part_names()
	var rest := Vessel.new()
	rest.name = vessel_name.validate_node_name() + "Part"
	rest.world = world
	rest.core = lower
	rest.is_followed = false
	rest.home = home
	rest.world_moves = world_moves
	if design:
		rest.design = design.only(names)
		rest.design.move(moved)
		design = design.only(core.get_part_names())
	for part_name in names:
		rest._parts[StringName(part_name)] = _parts[StringName(part_name)]
		_parts.erase(StringName(part_name))
	get_parent().add_child(rest)
	for part: RocketPart in rest._parts.values():
		var place := moved * part.transform
		part.reparent(rest, false)
		part.transform = place
	rest._update_shape()
	return rest


# --- Docking

func get_target() -> Vessel:
	var out := fleet.find(target_id) if fleet and target_id > 0 else null
	return out if out != self else null


## Fuel through the docking ports, as long as there is some and room for it.
func _run_pump() -> void:
	var now := core.get_time()
	var time := clampf(now - _pumped_at, 0.0, 30.0)
	_pumped_at = now
	if pump_into != &"" and time > 0.0 and core.pump(pump_into, PUMP * time) <= 0.0:
		pump_into = &""


## The number of the ship on which this part was launched; 0 if it is alone.
func _remember_ship() -> void:
	if not ships.is_empty():
		ships[id].destination = String(destination)
		ships[id].wish = Array(wish)
		ships[id].itinerary = itinerary.duplicate(true)
		if own_pilot:
			ships[id]["pilot"] = own_pilot.write()
		return
	ships[id] = {"name": vessel_name, "crew": crew.duplicate(), "destination": String(destination), "wish": Array(wish), "itinerary": itinerary.duplicate(true), "pilot": own_pilot.write() if own_pilot else {}}


## Becomes one with another vessel, which disappears. This one is steered.
func dock(other: Vessel, port: StringName, other_port: StringName) -> void:
	_seat_everybody()
	other._seat_everybody()
	_remember_ship()
	other._remember_ship()
	_flatten()
	other._flatten()
	for part_name: StringName in other._parts.keys():
		var free := part_name
		var number := 2
		while _parts.has(free) or free != part_name and other._parts.has(free):
			free = StringName("%s_%d" % [part_name, number])
			number += 1
		if free != part_name:
			other._rename(part_name, free)
			if part_name == other_port:
				other_port = free
	var their_design := other.design.only(other.core.get_part_names())
	var lies := core.join(other.core, port, other_port, id, other.id)
	design = design.only(core.get_part_names())
	design.join(their_design, lies, port)
	for part_name: StringName in other._parts:
		var part := other._parts[part_name]
		var place := lies * part.transform
		part.reparent(self, false)
		part.transform = place
		_parts[part_name] = part
	other._parts.clear()
	ships.merge(other.ships)
	crew.append_array(other.crew)
	_seat_of.merge(other._seat_of)
	if other.story["began"] >= 0.0:
		story["began"] = other.story["began"] if story["began"] < 0.0 else minf(story["began"], other.story["began"])
	story["highest"] = maxf(story["highest"], other.story["highest"])
	for kind: String in ["landed", "visited"]:
		for body: String in other.story[kind]:
			if not body in story[kind]:
				story[kind].append(body)
	target_id = 0
	forget_ports()
	_refresh_after_docking()


func _rename(part_name: StringName, new_name: StringName) -> void:
	var part := _parts[part_name]
	_parts.erase(part_name)
	_parts[new_name] = part
	part.name = new_name
	core.rename(part_name, new_name)
	for who in _seat_of:
		if _seat_of[who] == part_name:
			_seat_of[who] = new_name
	for one in design.parts:
		if one.name == part_name:
			one.name = new_name


func _refresh_after_docking() -> void:
	is_captured = false
	pump_into = &""
	_update_shape()
	set_plan(PackedFloat64Array())
	if state == State.FLYING:
		global_transform = core.get_transform(world)
		ground_velocity = core.get_ground_velocity(world)
	reset_physics_interpolation()
	_update_instruments()


## Separates at a port. Returns the part that leaves; this one is steered as before.
func undock(port: StringName) -> Vessel:
	_seat_everybody()
	var names := _parts.keys()
	var away := Vector3.UP
	for module in _parts[port].get_modules():
		if module is PortModule:
			away = (_place_of(_parts[port]) * _parts[port]._relative(module)).basis.y
	var left := core.undock(port)
	if left.is_empty():
		return null
	var rest := _split_off(left["vessel"], left["moved"])
	if rest._parts.has(port):
		away = -away
	rest.vessel_name = "Part of " + vessel_name
	rest.story = story.duplicate(true)
	_divide_people(rest)
	_share_ships(rest)
	rest.legs_out = legs_out
	rest.global_transform = global_transform * (left["moved"] as Transform3D).affine_inverse()
	rest._change_state(state)
	forget_ports()
	rest._refresh_after_docking()
	_refresh_after_docking()
	assert(names.size() == _parts.size() + rest._parts.size())
	undocked.emit(rest, away)
	return rest


## Everybody goes along with his ship.
func _share_ships(rest: Vessel) -> void:
	var gone := rest.core.get_members()
	for ship_id in gone:
		rest.ships[ship_id] = ships.get(ship_id, {"name": rest.vessel_name, "crew": [], "destination": "", "pilot": {}})
		ships.erase(ship_id)
	_count_crew()
	rest._count_crew()
	id = core.get_active() if not ships.is_empty() else id
	rest.id = rest.core.get_active() if not gone.is_empty() else 0
	if rest.id > 0:
		var about := rest.ships[rest.id]
		rest.vessel_name = about["name"]
		rest.destination = StringName(about["destination"])
		rest.wish = PackedFloat64Array(about.get("wish", []))
		rest.itinerary = about.get("itinerary", {}).duplicate(true)
		if about["pilot"]:
			rest.get_pilot().read(about["pilot"])
			rest.own_pilot.autopilot = false
	for one: Vessel in [self, rest]:
		if one.ships.size() == 1:
			one.ships.clear()


## All together.
func _count_crew() -> void:
	if ships.is_empty():
		return
	crew.clear()
	for ship in ships.values():
		crew.append_array(ship["crew"])


## Ships that were docked to this one in the hangar get names and numbers.
func name_ships() -> void:
	if not ships.is_empty() or fleet == null:
		return
	var found := core.name_ships(id, fleet.get_next_id())
	if found.is_empty():
		return
	_remember_ship()
	for one: Dictionary in found:
		var wish := _parts[StringName(one["seat"])].ship_name
		ships[one["id"]] = {"name": fleet.get_free_name(wish if wish != "" else "Lander of " + vessel_name), "crew": [], "destination": "", "pilot": {}}
	fleet.note_numbers(self)


## Who sits in the ship that is steered.
func set_crew(people: Array[String]) -> void:
	if ships.is_empty():
		crew = people
	else:
		ships[id]["crew"] = people.duplicate()
		_count_crew()


## Everybody as he was placed in the hangar. `places`: name of the part and the people in it.
func place_crew(places: Dictionary) -> void:
	for part_name: StringName in places:
		if not _parts.has(part_name):
			continue
		for who: String in places[part_name]:
			_seat_of[who] = part_name
			if ships.is_empty():
				crew.append(who)
			else:
				ships[core.get_member_of(part_name)]["crew"].append(who)
	_count_crew()


# --- Places

## All parts with places, those of the steered ship first: "part", "title", "seats", "sheltered", "ship" (its
## number), "people".
func get_places() -> Array[Dictionary]:
	_seat_everybody()
	var out: Array[Dictionary] = []
	for part_name in _parts:
		var part := _parts[part_name]
		if part.get_seats() > 0:
			var number := core.get_member_of(part_name) if not ships.is_empty() else id
			out.append({
				"part": part_name, "title": part.title, "seats": part.get_seats(), "sheltered": part.is_sheltered, "ship": number,
				"people": crew.filter(func(who: String) -> bool: return _seat_of.get(who, &"") == part_name),
			})
	var numbers := ships.keys()
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["ship"] != b["ship"]:
			return a["ship"] == id or b["ship"] != id and numbers.find(a["ship"]) < numbers.find(b["ship"])
		return String(a["part"]) < String(b["part"]))
	return out


## Everybody on board, in the order in which the places are shown.
func get_people() -> Array[String]:
	var out: Array[String] = []
	for place in get_places():
		out.append_array(place["people"])
	return out


## The part in which somebody sits.
func get_seat_of(who: String) -> StringName:
	_seat_everybody()
	return _seat_of.get(who, &"")


func is_sheltered(who: String) -> bool:
	var part_name := get_seat_of(who)
	return _parts.has(part_name) and _parts[part_name].is_sheltered


## Goes to another place, also in a docked ship. False: nothing is free there.
func move_to(who: String, part_name: StringName) -> bool:
	if not who in crew or not _parts.has(part_name) or get_seat_of(who) == part_name or _count_free(part_name) < 1:
		return false
	if not ships.is_empty():
		ships[get_ship_of(who)]["crew"].erase(who)
		ships[core.get_member_of(part_name)]["crew"].append(who)
	_seat_of[who] = part_name
	_count_crew()
	return true


func _count_free(part_name: StringName) -> int:
	return _parts[part_name].get_seats() - crew.filter(func(who: String) -> bool: return _seat_of.get(who, &"") == part_name).size()


## A free place in this ship, behind thick walls if possible. Empty: none.
func _find_place(ship_id: int) -> StringName:
	var out := &""
	for part_name in _parts:
		if _parts[part_name].get_seats() > 0 and (ships.is_empty() or core.get_member_of(part_name) == ship_id) and _count_free(part_name) > 0:
			if out == &"" or _parts[part_name].is_sheltered and not _parts[out].is_sheltered:
				out = part_name
	return out


## Whoever has no place yet, or has changed the ship, takes the best free one.
func _seat_everybody() -> void:
	for who: String in _seat_of.keys():
		var part_name := _seat_of[who]
		if not who in crew or not _parts.has(part_name) or not ships.is_empty() and core.get_member_of(part_name) != get_ship_of(who):
			_seat_of.erase(who)
	for who in crew:
		if not _seat_of.has(who):
			var place_ := _find_place(get_ship_of(who))
			if place_ != &"":
				_seat_of[who] = place_


## The people who are in what falls off, for each stage that has not been used yet.
func get_people_of_stages() -> Dictionary:
	var out := {}
	var places := get_places()
	if places.size() < 2 or places.all(func(place: Dictionary) -> bool: return place["people"].is_empty()):
		return out
	var later := core.copy()
	while later.get_stage() >= 0:
		var stage := later.get_stage()
		for lower: IgnVessel in later.activate_stage():
			var names := lower.get_part_names()
			for place in places:
				if String(place["part"]) in names and not place["people"].is_empty():
					out[stage] = out.get(stage, []) + place["people"]
		if later.get_stage() == stage:
			break
	return out


func get_seats_of(ship_id: int) -> int:
	var out := 0
	for part_name in _parts:
		if core.get_member_of(part_name) == ship_id:
			out += _parts[part_name].get_seats()
	return out


## A docked ship that can land and take off again; 0: none.
func get_lander() -> int:
	for ship_id in ships:
		if ship_id == id:
			continue
		var has_legs := false
		var has_engine := false
		for part_name in _parts:
			if core.get_member_of(part_name) == ship_id:
				for module in _parts[part_name].get_modules():
					has_legs = has_legs or module is LegModule
					has_engine = has_engine or module is EngineModule
		if has_legs and has_engine:
			return ship_id
	return 0


## People go from one docked ship to another, as many as there are seats. `count`: at most.
func forget_ports() -> void:
	own_port = &""
	target_port = &""


## In which of the docked ships somebody sits.
func get_ship_of(who: String) -> int:
	for number in ships:
		if who in ships[number]["crew"]:
			return number
	return id


## One person walks through the ports. False: no free seat there.
func move_person(who: String, to: int) -> bool:
	var from := get_ship_of(who)
	if not ships.has(to) or from == to or not who in crew or ships[to]["crew"].size() >= get_seats_of(to):
		return false
	ships[from]["crew"].erase(who)
	ships[to]["crew"].append(who)
	_count_crew()
	return true


## Somebody is suddenly not on board any more.
func lose(who: String) -> void:
	crew.erase(who)
	for ship in ships.values():
		ship["crew"].erase(who)
	if captain == who:
		captain = ""
	_seat_of.erase(who)


## Somebody gets in from outside, where a seat is free. False: there is none.
func take_in(who: String) -> bool:
	if ships.is_empty():
		if crew.size() >= get_seats():
			return false
		crew.append(who)
		return true
	var numbers := ships.keys()
	numbers.sort_custom(func(a: int, _b: int) -> bool: return a == id) # First where one can steer now.
	for number: int in numbers:
		if ships[number]["crew"].size() < get_seats_of(number):
			ships[number]["crew"].append(who)
			_count_crew()
			return true
	return false


## All free docking ports: "name", "title" for the player, "member" (number of the ship), "at" and "axis" in the world.
func get_ports() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var here := core.get_transform(world)
	var count := {}
	for port: Dictionary in core.get_free_ports(world):
		var axis: Vector3 = port["own_axis"]
		var member := core.get_member_of(port["name"])
		var kind := "Nose" if axis.y > 0.7 else ("Tail" if axis.y < -0.7 else "Side")
		var key := "%d %s" % [member, kind]
		count[key] = count.get(key, 0) + 1
		out.append({"name": StringName(port["name"]), "kind": kind, "number": count[key], "member": member,
			"at": here * Vector3(port["own_at"]), "axis": (here.basis * axis).normalized(), "own_axis": axis})
	for port in out:
		var title: String = port["kind"]
		if count["%d %s" % [port["member"], title]] > 1:
			title += " %d" % port["number"]
		if ships.size() > 1 and ships.has(port["member"]):
			title = "%s, %s" % [ships[port["member"]]["name"], title.to_lower()]
		port["title"] = title
	return out


func change_seats(from: int, to: int, count := 99) -> void:
	var here: Array = ships[from]["crew"]
	var there: Array = ships[to]["crew"]
	while count > 0 and not here.is_empty() and there.size() < get_seats_of(to):
		var who: String = captain if captain in here else here[-1]
		here.erase(who)
		there.append(who)
		count -= 1
	_count_crew()


## The port behind which this docked ship begins. Empty: it cannot leave alone.
func get_port_of(ship_id: int) -> StringName:
	for port in core.get_docked_ports():
		var alone := core.copy()
		var left := alone.undock(StringName(port))
		for one: IgnVessel in [alone, left["vessel"]]:
			var members := one.get_members()
			if members.size() == 1 and members[0] == ship_id:
				return StringName(port)
	return &""


## From the ship that waits into its lander, and off. This vessel is the lander afterwards.
func start_lander(lander: int) -> bool:
	var port := get_port_of(lander)
	if port == &"":
		return false
	var before := id
	control(lander)
	if ships[lander]["crew"].is_empty():
		change_seats(before, lander, 1)
	var rest := undock(port)
	mother_id = rest.id
	target_id = rest.id
	return true


## Everybody back into the ship that has waited, which goes on without the lander.
func leave_lander() -> void:
	var lander := id
	var mother := mother_id
	control(mother)
	change_seats(lander, mother)
	mother_id = 0
	target_id = 0
	if ships[lander]["crew"].is_empty():
		undock(get_port_of(lander))


## Steers another one of the ships that are docked here. If nobody sits there, somebody goes over.
func control(ship_id: int) -> void:
	if ship_id == id or not ships.has(ship_id):
		return
	if ships[ship_id]["crew"].is_empty():
		change_seats(id, ship_id, 1)
	_flatten()
	_remember_ship()
	var moved := core.control(ship_id)
	for part in _parts.values():
		part.transform = moved * part.transform
	design = design.only(core.get_part_names())
	design.move(moved)
	id = ship_id
	vessel_name = ships[id]["name"]
	destination = StringName(ships[id]["destination"])
	wish = PackedFloat64Array(ships[id].get("wish", []))
	itinerary = ships[id].get("itinerary", {}).duplicate(true)
	_refresh_after_docking()


func change_warp(step: int) -> void:
	warp_index = clampi(warp_index + step, 0, WARPS.size() - 1)


func stop_warp() -> void:
	warp_index = 0


## Slower when forces act, and before something happens.
func _possible_warp(delta: float) -> float:
	if heat_load >= 0.95:
		stop_warp()
		return 1.0
	var wanted := WARPS[warp_index]
	if wanted <= 1.0 or instruments.is_empty():
		return 1.0
	var allowed := wanted
	# A fast flyby can cross a small moon's whole reference frame in one
	# high-warp frame. Leave room to brake even with the guide switched off.
	if StringName(instruments.body) in FlightGuide.SMALL_MOONS:
		var radial_time := (get_body_def().radius_km * 1000.0 + float(instruments.height)) / maxf(instruments.orbit_speed, 1.0)
		allowed = minf(allowed, maxf(FASTEST_WITH_FORCES, 0.25 * radial_time))
	elif path.size() > 1 and StringName(path[1].body) in FlightGuide.SMALL_MOONS:
		# Prediction samples the encounter just inside the boundary, not at first contact.
		var to_entry := float(path[1].begins) - core.get_time() - FlightGuide.ENTRY_LEAD
		allowed = minf(allowed, maxf(FASTEST_WITH_FORCES, 0.5 * to_entry))
	if (core.throttle > 0.0 and core.has_thrust()) or air_density > 0.0:
		allowed = minf(allowed, FASTEST_WITH_FORCES)
	else:
		# At least two seconds of the player before air or ground begins.
		if instruments["periapsis"] < _top_of_air() - 400.0:
			var above: float = instruments["height"] - _top_of_air()
			if instruments["vertical_speed"] < 0.0:
				allowed = minf(allowed, maxf(above / maxf(-float(instruments["vertical_speed"]), 1.0) / 2.0, FASTEST_WITH_FORCES))
			elif is_finite(instruments["time_to_apoapsis"]):
				# Still rising: the air comes after the highest point.
				allowed = minf(allowed, maxf(float(instruments["time_to_apoapsis"]) / 2.0, 10.0))
		allowed = minf(allowed, maxf(next_event / 2.0, 1.0))
		if wanted > FAST_COAST:
			allowed = minf(allowed, _coast_limit())
	allowed = minf(allowed, most_warp)
	if allowed < wanted and warp_index > 0 and allowed <= FASTEST_WITH_FORCES:
		while warp_index > 0 and WARPS[warp_index] > maxf(allowed, 1.0):
			warp_index -= 1
	# The event limits assume at most one second of player time per frame.
	# A stall should shorten this step, not permanently lower the selected speed.
	if delta > 1.0:
		allowed = maxf(1.0, allowed / delta)
	return lerpf(warp, allowed, minf(delta * 6.0, 1.0)) if allowed > warp else allowed


func _coast_limit() -> float:
	if path.is_empty() or StringName(path[0].body) != StringName(instruments.body):
		return 10.0 # Wait for a new prediction without cancelling the selected warp.
	var now := core.get_time()
	var limit := INF
	if path.size() > 1:
		# Approach a change of reference in smaller steps, but let the ship cross it.
		limit = maxf(50.0, (float(path[1].begins) - now) * 0.5)
	var danger := core.get_danger(world)
	if not danger.is_empty():
		limit = minf(limit, maxf(FASTEST_WITH_FORCES, (float(danger.time) - now) * 0.5))
	return limit


func _top_of_air() -> float:
	var def := get_body_def()
	if def and def.id in FlightGuide.SMALL_MOONS:
		return FlightGuide.SMALL_MOONS[def.id].floor
	return def.air.thickness_km * 1000.0 + 500.0 if def and def.air else 3000.0


## The body in whose neighbourhood it is.
func get_body_def() -> IgnBodyDef:
	var body: String = instruments.get("body", "home")
	if _body_def == null or String(_body_def.id) != body:
		for def in world.system.bodies:
			if String(def.id) == body:
				_body_def = def
	return _body_def


func get_up_vector() -> Vector3:
	return instruments.get("up", Vector3.UP)


# --- Thermal breakup

## Keep the player's vessel node around the surviving seat, even if the old root is gone.
func _break_hot_parts() -> void:
	_seat_everybody()
	var lost := PackedStringArray()
	var bursts: Array[Dictionary] = []
	for key in _parts:
		var info := core.get_part_state(key)
		if info.overheated:
			var part := _parts[key]
			var at: Vector3 = part.describe(_place_of(part)).center
			lost.append(String(key))
			bursts.append({"at": at, "fuel": info.fuel, "radius": part.radius})
	if lost.is_empty():
		return
	var people := crew.duplicate()
	var seats := _seat_of.duplicate()
	var injured: Array[String] = []
	var preferred := &""
	for who in people:
		var seat: StringName = seats.get(who, &"")
		if String(seat) in lost:
			injured.append(who)
		elif preferred == &"" or who == captain:
			preferred = seat
	var original_design := design
	var original_ships := ships.duplicate(true)
	var original_name := vessel_name
	var pose := global_transform
	var old_state := state
	var pieces := core.fracture(lost, preferred)
	stop_warp()
	warp = 1.0
	heat_load = 0.0
	heat_warning = ""
	running_jets.clear()
	running_propellers.clear()
	if own_pilot:
		own_pilot.autopilot = false
	_flatten() # Removing a parent node must never delete its surviving children.
	for key in lost:
		var dead := _parts[StringName(key)]
		_parts.erase(StringName(key))
		remove_child(dead)
		dead.queue_free()
	var fragments: Array[Vessel] = []
	if pieces.is_empty():
		crew.clear()
		ships.clear()
		_seat_of.clear()
		_change_state(State.DESTROYED)
		hide()
	else:
		# Split all nodes before filtering the design, so siblings keep their own parts.
		design = null
		fragments.append(self)
		for i in range(1, pieces.size()):
			var lower: IgnVessel = pieces[i]
			var rest := _split_off(lower, lower.get_moved())
			rest.story = story.duplicate(true)
			rest.legs_out = legs_out
			rest.gear_up = gear_up
			rest.vessel_name = "Fragment %d of %s" % [i, original_name]
			fragments.append(rest)
		var moved := core.get_moved()
		for part in _parts.values():
			part.transform = moved * part.transform
		var used := {}
		for one in fragments:
			var change := one.core.get_moved()
			one.global_transform = pose * change.affine_inverse()
			if original_design:
				one.design = original_design.only(one.core.get_part_names())
				one.design.move(change)
			one._restore_fragment_crew(people, seats, original_ships, used)
			one._rebuild_fragment(old_state)
			if one != self and fleet:
				fleet.add(one)
			if not one.is_ship():
				one.add_to_group(&"debris")
		for i in fragments.size():
			for j in range(i):
				var a := fragments[i]
				var b := fragments[j]
				a.add_collision_exception_with(b)
				if fleet:
					fleet.contacts.separated(a, b, Vector3.ZERO) # No decoupler rails.
					fleet.docking.released(a, b)
					a.remember_companion(b)
		separated.emit()
	# Impulse is applied only after all masses, transforms and wind tables have changed.
	for burst in bursts:
		if fleet and fleet.blast:
			var local: Vector3 = core.get_moved() * Vector3(burst.at) if not pieces.is_empty() else burst.at
			var offset := global_basis * (local - core.get_center_of_mass())
			fleet.blast.part_failed(self, offset, burst.fuel, burst.radius)
	thermal_failure.emit(lost, injured)
	if pieces.is_empty() and not is_followed:
		if fleet:
			fleet.remove(self)
		else:
			queue_free()


func _restore_fragment_crew(people: Array[String], seats: Dictionary, original: Dictionary, used: Dictionary) -> void:
	crew = []
	_seat_of.clear()
	ships.clear()
	for who in people:
		var seat: StringName = seats.get(who, &"")
		if _parts.has(seat):
			crew.append(who)
			_seat_of[who] = seat
	if captain not in crew:
		captain = crew[0] if not crew.is_empty() else ""
	for old in core.get_members():
		var number := old
		if used.has(number) and fleet:
			number = fleet.get_next_id()
			core.renumber(old, number)
		used[number] = true
		var data: Dictionary = original.get(old, {"name": vessel_name, "destination": "", "pilot": {}}).duplicate(true)
		data.crew = crew.filter(func(who: String) -> bool: return core.get_member_of(_seat_of[who]) == number)
		data.pilot = {}
		ships[number] = data
	if not ships.is_empty():
		id = core.get_active()
		vessel_name = ships[id].name
		destination = StringName(ships[id].destination)
		wish = PackedFloat64Array(ships[id].get("wish", []))
		itinerary = ships[id].get("itinerary", {}).duplicate(true)
		if ships.size() == 1:
			ships.clear()


func _rebuild_fragment(old_state: State) -> void:
	forget_ports()
	is_captured = false
	pump_into = &""
	target_id = 0
	plan.clear()
	path.clear()
	_path_age = INF
	_shape_outdated = false
	_update_shape()
	if not is_ship() or crew.is_empty():
		core.throttle = 0.0
		core.turn = Vector3.ZERO
		core.hold = IgnVessel.HOLD_OFF
	if old_state == State.RESTING:
		core.begin_rest(world)
	else:
		_change_state(old_state)
	ground_velocity = core.get_ground_velocity(world)
	if old_state == State.TOUCHING:
		linear_velocity = ground_velocity
		angular_velocity = core.get_ground_spin(world)
		_last_velocity = linear_velocity
	_update_instruments()
	reset_physics_interpolation()


func remember_companion(other: Vessel) -> void:
	if not crew.is_empty() and not other.crew.is_empty():
		if other.id not in companions:
			companions.append(other.id)
		if id not in other.companions:
			other.companions.append(id)


func destroy(speed: float) -> void:
	if state == State.DESTROYED:
		return
	_change_state(State.DESTROYED)
	hide()
	var in_water := core.get_sea_clearance(world) < 5.0
	if _is_near and in_water:
		_splash(speed)
	if _is_near and (not in_water or get_fuel() > 1.0):
		var boom := Explosion.new()
		boom.player_impact = is_followed
		boom.size = clampf(Blast.get_crater_size(Blast.get_energy(mass, speed, get_fuel())) * (0.22 if in_water else 0.75), 1.2, 8.0)
		boom.position = transform * center_of_mass
		get_parent().add_child(boom)
	crashed.emit(speed)
	if not is_followed:
		queue_free()


# --- Saving

func write() -> Dictionary:
	var out := core.write()
	# State and timer live in the core. Only a repack needs an extra visual bit.
	for part_name in _brake_chutes:
		if _brake_chutes[part_name].has_rig() and core.get_part_state(part_name).brake_chute_state == BrakeChuteModule.State.REPACKING:
			if not out.has("reeling_in"):
				out["reeling_in"] = []
			out.reeling_in.append(String(part_name))
	if not companions.is_empty():
		out["companions"] = Array(companions)
	if gear_up:
		out["gear_up"] = true
	if aircraft:
		out["airfield"] = [home.x, home.y]
	out["name"] = vessel_name
	out["id"] = id
	out["crew"] = crew
	_seat_everybody()
	out["seats"] = _seat_of.duplicate()
	out["wish"] = wish
	out["destination"] = String(destination)
	out["itinerary"] = itinerary.duplicate(true)
	out["burn_purpose"] = burn_purpose
	out["target"] = target_id
	if surface_destination:
		out["surface_destination"] = String(surface_destination.id)
	out["ports"] = [String(own_port), String(target_port)]
	out["mother"] = mother_id
	out["story"] = story.duplicate(true)
	if not ships.is_empty():
		out["ships"] = {}
		for number in ships:
			out["ships"][str(number)] = ships[number]
	if design:
		out["design"] = design.to_dictionary()
	if own_pilot:
		out["pilot"] = own_pilot.write()
	out["state"] = "flying" if state == State.FLYING or is_in_air() else "resting"
	out["legs_out"] = legs_out
	out["plan"] = core.get_burn_left_as_plan() + plan.slice(4) if core.is_burning() else plan
	return out


## For a fresh vessel of the same kind.
func read(data: Dictionary) -> void:
	core.read(data)
	companions = PackedInt32Array(data.get("companions", []))
	if data.has("airfield"):
		home = Vector2(data.airfield[0], data.airfield[1])
	var names := core.get_part_names()
	_flatten()
	for part_name: StringName in _parts.keys():
		if not String(part_name) in names:
			_parts[part_name].free()
			_parts.erase(part_name)
	gear_up = data.get("gear_up", false)
	legs_out = data.get("legs_out", false)
	for part in _parts.values():
		# Apply the saved pose before the first visible frame, even when parked.
		if part is WingPart and not part.hinges.is_empty():
			part.set_deflection(core.get_part_state(part.name).deflection)
		for module in part.get_modules():
			if module is LegModule:
				module.put(legs_out)
	_update_shape()
	vessel_name = data.get("name", vessel_name)
	id = int(data.get("id", 0))
	crew.assign(data.get("crew", []))
	if data.has("pilot"):
		get_pilot().read(data["pilot"])
	target_id = int(data.get("target", 0))
	own_port = StringName(data.get("ports", ["", ""])[0])
	target_port = StringName(data.get("ports", ["", ""])[1])
	mother_id = int(data.get("mother", 0))
	story.merge(data.get("story", {}), true)
	ships.clear()
	for number: String in data.get("ships", {}):
		ships[number.to_int()] = data["ships"][number]
	wish = PackedFloat64Array(data.get("wish", []))
	destination = StringName(data.get("destination", ships.get(id, {}).get("destination", destination)))
	itinerary = data.get("itinerary", {}).duplicate(true)
	if not data.has("destination") and own_pilot:
		# Older saves sometimes held the planet and arrival only on the guide.
		var guide := own_pilot.guide
		if guide.goal == FlightGuide.Goal.GO_HOME:
			destination = &"home"
		elif guide.goal == FlightGuide.Goal.TRAVEL and guide.target != &"":
			destination = guide.target
		if guide.arrives > 0.0:
			itinerary = {"to": String(destination), "departure": guide.departs, "arrival": guide.arrives,
				"explicit": not wish.is_empty(), "started": guide.departs <= 0.0}
	_seat_of.clear()
	for who: String in data.get("seats", {}):
		_seat_of[who] = StringName(data["seats"][who])
	if is_followed:
		world.follow(core)
	global_transform = core.get_transform(world)
	if data["state"] == "flying":
		_change_state(State.FLYING)
	else:
		core.begin_rest(world)
		reset_physics_interpolation()
	_update_instruments()
	for part_name in data.get("reeling_in", []):
		if _brake_chutes.has(part_name) and core.get_part_state(part_name).brake_chute_state == BrakeChuteModule.State.REPACKING:
			_brake_chutes[part_name].prepare_rig(self)
	set_plan(PackedFloat64Array(data.get("plan", [])), data.get("burn_purpose", "Manual"))
