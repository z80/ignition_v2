@tool
extends "res://parts/rocket_part.gd"
## One indexed skin per part, including the recesses. UV is the original side elevation
## even after reflection; UV2 selects finishes without adding surfaces to the wind mesh.

enum Form { COCKPIT, FUSELAGE, TURBOJET, AFTERBURNER, STANDARD, FIXED, ADJUSTABLE, CLEAN, SIDE, HEAVY, RAMP, RECESSED }
enum Finish { SKIN, BORE, PETALS, SCOOP, DUCT }

const AIRFRAME := preload("res://parts/models/airframe.gd")
const PAINT := preload("res://parts/models/jet_airframe.gdshader")
## In both exhaust profiles station 4 is the outside edge of the flat exit lip.
const OUTER_LIP := 4
const DUCT_MOUTH := Vector2(0.50, 0.53) # Inner and outer radii of the rolled intake rim.
const STANDARD_MOUTH := Vector2(0.47, 0.54)

# Y, radius, additional canopy height. Leave the keel circular for the nose gear.
const NOSE := [
	Vector3(0, 0.6, 0), Vector3(0.12, 0.6, 0.024), Vector3(0.28, 0.6, 0.13),
	Vector3(0.45, 0.6, 0.26), Vector3(0.62, 0.6, 0.336), Vector3(0.80, 0.6, 0.36),
	Vector3(1.0, 0.6, 0.35), Vector3(1.20, 0.6, 0.308), Vector3(1.48, 0.594, 0.222),
	Vector3(1.82, 0.573, 0.115), Vector3(2.12, 0.537, 0.031), Vector3(2.32, 0.50, 0),
	Vector3(2.65, 0.425, 0), Vector3(3.04, 0.315, 0), Vector3(3.42, 0.18, 0),
	Vector3(3.85, 0, 0),
]

# From the turbine face out through the throat, then forward over the petals and jacket.
# Y, radius, radial relief between leaves. The extension seats on the circular exit lip.
const NOZZLE := [
	Vector3(0.36, 0.31, 0), Vector3(0.14, 0.355, 0), Vector3(0.018, 0.395, 0),
	Vector3(0, 0.41, 0), Vector3(0, 0.462, 0), Vector3(0.042, 0.478, 0.016),
	Vector3(0.31, 0.545, 0.023), Vector3(0.475, 0.565, 0.012),
	Vector3(0.49, 0.579, 0), Vector3(0.55, 0.579, 0), Vector3(0.58, 0.566, 0),
	Vector3(0.72, 0.594, 0), Vector3(0.88, 0.6, 0), Vector3(1.6, 0.6, 0),
]
const EXTENSION := [
	Vector3(0.31, 0.35, 0), Vector3(0.13, 0.38, 0), Vector3(0.018, 0.417, 0),
	Vector3(0, 0.43, 0), Vector3(0, 0.478, 0), Vector3(0.036, 0.493, 0.015),
	Vector3(0.24, 0.55, 0.022), Vector3(0.36, 0.57, 0.012),
	Vector3(0.38, 0.59, 0), Vector3(0.49, 0.59, 0), Vector3(0.54, 0.572, 0),
	Vector3(0.66, 0.465, 0), Vector3(0.7, 0.462, 0),
]

# Y, stand-off from the circular skin, half width, half height. Roll the leading
# edge into the duct; the rake makes the upper, inboard corner lead the lower one.
const SCOOP_SKIN_RADIUS := 0.6
const INTAKE := [
	Vector4(4.70, -0.055, 0.05, 0.14), Vector4(4.93, 0.015, 0.087, 0.20),
	Vector4(5.19, 0.095, 0.15, 0.262), Vector4(5.40, 0.13, 0.177, 0.28),
	Vector4(5.475, 0.135, 0.174, 0.275), Vector4(5.49, 0.143, 0.153, 0.249),
	Vector4(5.465, 0.15, 0.133, 0.23), Vector4(5.29, 0.134, 0.111, 0.195),
]

# SI-4 stations: forward distance from the tail of the fairing, half-width,
# inboard and outboard offsets from the wall tangent. Return aft through the
# rolled lip to a recessed throat. +X is away from the host, +Z across it.
const CHIN := [
	Vector4(0.000, 0.105, -0.060, -0.006),
	Vector4(0.145, 0.180, -0.068, 0.024),
	Vector4(0.350, 0.261, -0.082, 0.100),
	Vector4(0.605, 0.340, -0.092, 0.244),
	Vector4(0.875, 0.392, -0.080, 0.367),
	Vector4(1.100, 0.422, -0.035, 0.435),
	Vector4(1.270, 0.436, 0.040, 0.465),
	Vector4(1.435, 0.440, 0.045, 0.477),
	Vector4(1.515, 0.439, 0.046, 0.476),
	Vector4(1.542, 0.432, 0.052, 0.470),
	Vector4(1.550, 0.419, 0.065, 0.458),
	Vector4(1.542, 0.406, 0.078, 0.445),
	Vector4(1.510, 0.397, 0.087, 0.435),
	Vector4(1.380, 0.385, 0.090, 0.422),
	Vector4(1.140, 0.355, 0.060, 0.374),
	Vector4(0.910, 0.303, 0.019, 0.284),
]
const CHIN_LIP := 10
const CHIN_THROAT := 12

# SI-3: axial station, saddle half-width, channel half-width, shoulder rise.
# The entry narrows towards the nose (+Y). The aft lip rolls over the throat.
const RECESS := [
	Vector4(0.000, 0.041, 0.018, 0.001),
	Vector4(0.060, 0.095, 0.055, 0.009),
	Vector4(0.160, 0.132, 0.092, 0.039),
	Vector4(0.260, 0.151, 0.110, 0.067),
	Vector4(0.300, 0.155, 0.113, 0.074),
	Vector4(0.316, 0.155, 0.113, 0.073),
	Vector4(0.325, 0.155, 0.113, 0.071),
	Vector4(0.332, 0.155, 0.113, 0.070),
	Vector4(0.344, 0.155, 0.113, 0.068),
	Vector4(0.385, 0.153, 0.111, 0.064),
	Vector4(0.470, 0.142, 0.099, 0.055),
	Vector4(0.570, 0.119, 0.078, 0.042),
	Vector4(0.680, 0.090, 0.052, 0.030),
	Vector4(0.770, 0.074, 0.037, 0.020),
	Vector4(0.840, 0.066, 0.030, 0.012),
	Vector4(0.900, 0.054, 0.026, 0.006),
	Vector4(0.940, 0.035, 0.015, 0.001),
]
const RECESS_LIP := 4
const RECESS_FLOOR := 8

# SI-2: axial station, inboard and outboard offsets from the wall, half-height.
# The narrow return after the rolled rim leads into the recessed diffuser.
const RAMP_SECTIONS := [
	Vector4(0.00, -0.055, -0.008, 0.135),
	Vector4(0.18, -0.058, 0.050, 0.173),
	Vector4(0.46, -0.055, 0.207, 0.225),
	Vector4(0.68, -0.036, 0.308, 0.249),
	Vector4(0.89, 0.008, 0.351, 0.255),
	Vector4(1.075, 0.017, 0.351, 0.255),
	Vector4(1.120, 0.021, 0.347, 0.251),
	Vector4(1.130, 0.030, 0.338, 0.242),
	Vector4(1.116, 0.044, 0.324, 0.228),
	Vector4(0.890, 0.041, 0.314, 0.226),
	Vector4(0.650, 0.024, 0.253, 0.208),
	Vector4(0.480, 0.006, 0.164, 0.180),
]
const RAMP_HINGE := Vector3(0.058, 1.010, 0.0) # From the host tangent.
const RAMP_ANGLE := 16.0
static var _plate: ArrayMesh

@export var form := Form.COCKPIT

# Equivalent circular radii of each wall scoop's throat and outer lip.
static var _scoop_openings: Dictionary[int, Vector2] = {}
static var _spikes: Dictionary[int, ArrayMesh] = {}
static var _skins: Dictionary[int, ArrayMesh] = {}
static var _jackets: Dictionary[int, PackedVector3Array] = {}
static var _heat_skins: Dictionary[int, PackedVector3Array] = {}
static var _motor_front := PackedVector3Array()
static var _hulls: Dictionary[int, ConvexPolygonShape3D] = {}
static var _intakes: Dictionary[int, ConvexPolygonShape3D] = {}


func _is_axial_intake() -> bool:
	return form in [Form.STANDARD, Form.FIXED, Form.ADJUSTABLE]


func describe(place: Transform3D) -> Dictionary:
	var part := super.describe(place)
	if form == Form.AFTERBURNER:
		part["afterburner"] = true
	if form == Form.FUSELAGE:
		part["integral_intakes"] = true
	elif form in [Form.SIDE, Form.HEAVY, Form.RAMP, Form.RECESSED]:
		part["intake"] = form - Form.SIDE + 4 # Wall intake forms follow VesselPart::Side onward.
		part["mouth_radius"] = _scoop_openings[form].x
		part["lip_radius"] = _scoop_openings[form].y
	elif _is_axial_intake():
		part["intake"] = form - Form.STANDARD + 1
		var opening := STANDARD_MOUTH if form == Form.STANDARD else DUCT_MOUTH
		part["mouth_radius"] = opening.x
		part["lip_radius"] = opening.y
	elif form in [Form.TURBOJET, Form.AFTERBURNER]:
		var profile := NOZZLE if form == Form.TURBOJET else EXTENSION
		part["mouth_radius"] = profile[OUTER_LIP - 1].y
		part["lip_radius"] = profile[OUTER_LIP].y
	return part


func set_intake_mach(mach: float) -> void:
	if form == Form.ADJUSTABLE:
		$Spike.position.y = -0.56 * smoothstep(1.2, 3.2, mach)
	elif form == Form.RAMP:
		$Ramp.rotation.z = deg_to_rad(RAMP_ANGLE) * smoothstep(1.0, 2.2, mach)


func wind_faces_of(model: MeshInstance3D, open_joint := false) -> PackedVector3Array:
	if form in [Form.SIDE, Form.HEAVY, Form.RAMP, Form.RECESSED] or _is_axial_intake():
		# Active ducts already have analytical drag. A disconnected intake is a solid part.
		return PackedVector3Array() if open_joint else model.mesh.get_faces()
	if form == Form.AFTERBURNER and not open_joint:
		return model.mesh.get_faces()
	if model == $Model and _jackets.has(form):
		var jacket := _jackets[form]
		if form == Form.TURBOJET and not open_joint:
			# Shared air is not an axial opening. A fuselage ahead will shield this face.
			jacket = jacket.duplicate()
			jacket.append_array(_motor_front)
		# Pressure projection is two-sided. Mirror the points like the visual mesh.
		return Transform3D(FLIP, Vector3.ZERO) * jacket if reflected else jacket
	return super(model, open_joint)


func thermal_faces(open_joint: bool) -> PackedVector3Array:
	# A disconnected intake or extension already uses its full mesh. The core
	# filters out a motor's outlet if there is an extension downstream.
	if not _heat_skins.has(form) or (not open_joint and form != Form.TURBOJET):
		return PackedVector3Array()
	var skin := _heat_skins[form]
	return Transform3D(FLIP, Vector3.ZERO) * skin if reflected else skin


func _notification(what: int) -> void:
	if what != NOTIFICATION_SCENE_INSTANTIATED:
		return
	if _is_axial_intake() or form == Form.RAMP:
		set_meta(&"inlet_drag", true)
	if not _skins.has(form):
		_build_skin()
	$Model.mesh = _skins[form]
	if form in [Form.FIXED, Form.ADJUSTABLE]:
		$Spike.mesh = _spikes[form]
	elif form == Form.RAMP:
		$Ramp.mesh = _plate
		$Ramp.position = _ramp_pivot()
	if form == Form.FUSELAGE:
		$LeftIntake.shape = _intakes[-1]
		$RightIntake.shape = _intakes[1]
	elif form != Form.CLEAN:
		$Collision.shape = _hulls[form]


func _build_skin() -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	if form == Form.RECESSED:
		_build_recessed(surface)
		return
	if form == Form.RAMP:
		_build_ramp(surface)
		return
	if form == Form.HEAVY:
		_build_chin(surface)
		return
	if form == Form.SIDE:
		# The SI-1 uses the same loft and paint as the integral right scoop.
		# Move it into wall-local coordinates before mirroring or caching it.
		var origin := Vector3(SCOOP_SKIN_RADIUS + wall_distance, INTAKE[0].x, 0)
		_scoop_openings[form] = Vector2.ZERO
		_hulls[form] = _build_intake(surface, 1, origin)
		_finish_skin(surface, origin)
		_heat_skins[form] = _skins[form].get_faces()
		return
	var stations := NOSE
	match form:
		Form.FUSELAGE, Form.CLEAN:
			stations = [Vector3(0, radius, 0), Vector3(height, radius, 0)]
		Form.TURBOJET:
			stations = NOZZLE
		Form.AFTERBURNER:
			stations = EXTENSION
		Form.STANDARD, Form.FIXED, Form.ADJUSTABLE:
			# Lip rolls back to a dark recessed compressor face. Cone translates independently.
			var lip := 0.98 if form == Form.STANDARD else 1.08
			stations = [Vector3(0, radius, 0), Vector3(0.48, radius, 0), Vector3(lip - 0.11, 0.56, 0),
				Vector3(lip, DUCT_MOUTH.y, 0), Vector3(lip - 0.02, DUCT_MOUTH.x, 0), Vector3(0.13, 0.46, 0)]
			if form == Form.STANDARD:
				stations[3] = Vector3(lip - 0.02, STANDARD_MOUTH.y, 0)
				stations.insert(4, Vector3(lip, 0.51, 0))
				stations[5] = Vector3(lip - 0.04, STANDARD_MOUTH.x, 0)
			else:
				if form == Form.ADJUSTABLE:
					# Fixed guide overlaps the moving collar throughout its 0.56 m stroke.
					stations.append(Vector3(0.13, 0.195, 0))
					stations.append(Vector3(0.73, 0.195, 0))
				_build_spike()
	var exhaust := form == Form.TURBOJET or form == Form.AFTERBURNER
	var thermal := SurfaceTool.new() if exhaust or _is_axial_intake() else null
	if thermal:
		thermal.begin(Mesh.PRIMITIVE_TRIANGLES)
	var jacket := SurfaceTool.new() if exhaust else null
	if jacket:
		jacket.begin(Mesh.PRIMITIVE_TRIANGLES)
	var contacts := PackedVector3Array()
	var previous := PackedVector3Array()
	for k in stations.size():
		var station: Vector3 = stations[k]
		var ring := PackedVector3Array()
		for i in AIRFRAME.SIDES:
			var angle := TAU * i / AIRFRAME.SIDES - PI
			var r := station.y
			if exhaust and i % 3 == 0:
				r -= station.z
			var p := Vector3(r * sin(angle), station.x, r * cos(angle))
			if form == Form.COCKPIT and absf(angle) < PI / 3.0:
				p.x += station.z * 0.12 * sin(3.0 * angle)
				p.z += station.z * cos(1.5 * angle)
			ring.append(p)
			if i % 3 == 0 and (r > 0.0 or i == 0):
				contacts.append(Vector3(station.y * sin(angle), p.y, station.y * cos(angle)) if exhaust else p)
		var finish := Finish.SKIN
		if _is_axial_intake() and k >= (6 if form == Form.STANDARD else 5):
			finish = Finish.BORE
		if exhaust:
			if k <= 3:
				finish = Finish.BORE
			elif k <= 7:
				finish = Finish.PETALS
		surface.set_uv2(Vector2(finish, 0))
		if previous.is_empty():
			AIRFRAME._cap(surface, ring, Vector3.UP * station.x, true)
			if exhaust:
				# Reverse flow meets the recessed exhaust disk, not the intake through the motor.
				AIRFRAME._cap(thermal, ring, Vector3.UP * station.x, true)
		else:
			surface.set_smooth_group(2 + finish)
			AIRFRAME._join(surface, previous, ring)
			# Reuse the exterior rings, including the relief between the petals.
			# Neither disk, the bore nor the flat annulus belongs in the wind mesh.
			if jacket and k > OUTER_LIP:
				AIRFRAME._join(jacket, previous, ring)
			# For heat only, trace the real recesses to their end faces. A ray
			# through the duct must not heat a second part behind the compressor.
			if (exhaust and k <= OUTER_LIP) or _is_axial_intake():
				AIRFRAME._join(thermal, previous, ring)
		previous = ring
	if thermal:
		if _is_axial_intake():
			AIRFRAME._cap(thermal, previous, Vector3.UP * previous[0].y, false)
		var heat_faces := thermal.commit().get_faces()
		if form in [Form.FIXED, Form.ADJUSTABLE]:
			# Use the extended spike for this cached envelope, independent of preview Mach.
			heat_faces.append_array(_spikes[form].get_faces())
		_heat_skins[form] = heat_faces
	if jacket:
		_jackets[form] = jacket.commit().get_faces()
	if form == Form.TURBOJET:
		var front := SurfaceTool.new()
		front.begin(Mesh.PRIMITIVE_TRIANGLES)
		AIRFRAME._cap(front, previous, Vector3.UP * previous[0].y, false)
		_motor_front = front.commit().get_faces()
	AIRFRAME._cap(surface, previous, Vector3.UP * previous[0].y, false)
	if form in [Form.FIXED, Form.ADJUSTABLE]:
		contacts.append(Vector3.UP * height)
	if form == Form.FUSELAGE:
		_intakes[-1] = _build_intake(surface, -1)
		_intakes[1] = _build_intake(surface, 1)
	elif form != Form.CLEAN:
		_hulls[form] = _hull(contacts)
	_finish_skin(surface)


func _finish_skin(surface: SurfaceTool, origin := Vector3.ZERO) -> void:
	var paint := ShaderMaterial.new()
	paint.shader = PAINT
	paint.set_shader_parameter("form", Form.FUSELAGE if form in [Form.CLEAN, Form.SIDE] else form)
	if form == Form.SIDE:
		paint.set_shader_parameter("scoop_origin", Vector2(origin.x, origin.y))
	surface.set_material(paint)
	surface.generate_normals()
	surface.index()
	_skins[form] = surface.commit()


# One closed loft. The underside follows the tank; the channel is recessed
# into the removable fairing, not through the host's collision or fuel skin.
func _build_recessed(surface: SurfaceTool) -> void:
	var origin := Vector3(SCOOP_SKIN_RADIUS + wall_distance, 0, 0)
	var contacts := PackedVector3Array()
	var previous := PackedVector3Array()
	var opening := Vector2.ZERO
	var throat := PackedVector3Array()
	var floor_edge := PackedVector3Array()
	for k in RECESS.size():
		var section: Vector4 = RECESS[k]
		var width := section.y
		var channel := section.z
		var rise := section.w
		var floor_height := rise
		var setback := 0.0
		if k == RECESS_LIP + 2:
			floor_height = 0.062
		elif k == RECESS_LIP + 3:
			floor_height = 0.014
			setback = 0.049
		elif k >= RECESS_FLOOR:
			floor_height = lerpf(0.006, rise, smoothstep(0.43, 0.88, section.x))
		var half := [Vector2(width, -0.010), Vector2(width, 0.0),
			Vector2(lerpf(width, channel, 0.42), rise * 0.78),
			Vector2(channel + 0.006, rise), Vector2(channel, maxf(0.001, rise - 0.002)),
			Vector2(channel - 0.009, floor_height), Vector2(channel * 0.5, floor_height)]
		var ring := PackedVector3Array()
		for i in range(-half.size(), half.size() + 1):
			var sample: Vector2 = half[half.size() - absi(i)] if i else Vector2(0.0, floor_height)
			var z := -signi(i) * sample.x
			var skin := sqrt(SCOOP_SKIN_RADIUS * SCOOP_SKIN_RADIUS - z * z) - origin.x
			var y := section.x - (setback if absi(i) <= 2 else 0.0)
			var point := Vector3(skin + sample.y, y, z)
			ring.append(point)
			if k == RECESS_LIP + 2 and absi(i) <= 2:
				throat.append(point)
			elif k == RECESS_FLOOR and absi(i) <= 2:
				floor_edge.append(point)
		# Return under the skin so the two edges seat on the curved wall.
		for step in range(-3, 4):
			var z := width * step / 4.0
			var x := sqrt(SCOOP_SKIN_RADIUS * SCOOP_SKIN_RADIUS - z * z) - origin.x
			ring.append(Vector3(x - 0.010, section.x, z))
		contacts.append_array(ring)
		if k == RECESS_LIP:
			opening.y = _scoop_radius(ring, origin)
		elif k == RECESS_FLOOR:
			floor_edge.reverse()
			throat.append_array(floor_edge)
			opening.x = _scoop_radius(throat, origin)
		surface.set_uv2(Vector2(Finish.SKIN, 0))
		if k == 0 or k == RECESS.size() - 1:
			AIRFRAME._cap(surface, ring, Vector3(-wall_distance - 0.006, section.x, 0), k == 0)
		if not previous.is_empty():
			for i in ring.size():
				var j := (i + 1) % ring.size()
				var finish := Finish.SKIN
				if i >= 4 and i < 10 and k >= RECESS_LIP + 2 and k <= 14:
					finish = Finish.SCOOP if k == RECESS_LIP + 2 else Finish.DUCT
				surface.set_uv2(Vector2(finish, 0))
				surface.set_smooth_group(2 + finish)
				for point: Vector3 in [previous[i], ring[i], previous[j], previous[j], ring[i], ring[j]]:
					AIRFRAME._vertex(surface, point)
		previous = ring
	_scoop_openings[form] = opening
	_hulls[form] = _hull(contacts)
	_finish_skin(surface)
	_heat_skins[form] = _skins[form].get_faces()


# Clockwise in the X-Z plane when viewed from the nose, as for the round ducts.
static func _ramp_ring(section: Vector4, bevel: float) -> PackedVector3Array:
	var a := section.y
	var b := section.z
	var h := section.w
	var ring := PackedVector3Array()
	for corner: Vector2 in [Vector2(a + bevel, h), Vector2(b - bevel, h),
			Vector2(b, h - bevel), Vector2(b, -h + bevel), Vector2(b - bevel, -h),
			Vector2(a + bevel, -h), Vector2(a, -h + bevel), Vector2(a, h - bevel)]:
		ring.append(Vector3(corner.x, section.x, corner.y))
	return ring


func _build_ramp(surface: SurfaceTool) -> void:
	var origin := Vector3(SCOOP_SKIN_RADIUS + wall_distance, 0, 0)
	var contacts := PackedVector3Array()
	var previous := PackedVector3Array()
	var opening := Vector2.ZERO
	for k in RAMP_SECTIONS.size():
		var section: Vector4 = RAMP_SECTIONS[k]
		var ring := _ramp_ring(section, minf(0.034, (section.z - section.y) * 0.30))
		for i in ring.size():
			var p := ring[i]
			var curve := sqrt(SCOOP_SKIN_RADIUS * SCOOP_SKIN_RADIUS - p.z * p.z) - SCOOP_SKIN_RADIUS
			p.y += (0.15 * p.z - 0.44 * p.x) * smoothstep(0.61, 1.05, section.x)
			p.x += curve * (1.0 - smoothstep(0.12, 0.89, section.x)) - wall_distance
			ring[i] = p
		if k <= 7:
			contacts.append_array(ring)
		if k == 5:
			opening.y = _scoop_radius(ring, origin)
		elif k == 8:
			opening.x = _scoop_radius(ring, origin)
		var finish := Finish.DUCT if k > 8 else (Finish.SCOOP if k >= 6 else Finish.SKIN)
		surface.set_uv2(Vector2(finish, 0))
		if k == 0 or k == RAMP_SECTIONS.size() - 1:
			AIRFRAME._cap(surface, ring, (ring[0] + ring[4]) * 0.5, k == 0)
		if not previous.is_empty():
			surface.set_smooth_group(2 + finish)
			AIRFRAME._join(surface, previous, ring)
		previous = ring
	_scoop_openings[form] = opening
	_hulls[form] = _hull(contacts)
	_finish_skin(surface)
	# Hinge along local Z. Positive rotation swings the trailing edge out
	# into the flow on either wall, without reflecting the actuator angle.
	var plate := SurfaceTool.new()
	plate.begin(Mesh.PRIMITIVE_TRIANGLES)
	plate.set_uv2(Vector2(Finish.PETALS, 0))
	var aft := _ramp_ring(Vector4(-0.350, -0.008, 0.008, 0.182), 0.004)
	var front := _ramp_ring(Vector4(0.0, -0.008, 0.008, 0.182), 0.004)
	AIRFRAME._cap(plate, aft, Vector3.DOWN * 0.350, true)
	AIRFRAME._join(plate, aft, front)
	AIRFRAME._cap(plate, front, Vector3.ZERO, false)
	plate.set_material(_skins[form].surface_get_material(0))
	plate.generate_normals()
	plate.index()
	_plate = plate.commit()
	# Freeze the thermal envelope at the retracted pose. No table rebuilds
	# while the ramp moves, and no extra pressure surface inside the duct.
	var heat := _skins[form].get_faces()
	heat.append_array(Transform3D(Basis.IDENTITY, _ramp_pivot()) * _plate.get_faces())
	_heat_skins[form] = heat


func _ramp_pivot() -> Vector3:
	return RAMP_HINGE - Vector3.RIGHT * wall_distance


func _build_chin(surface: SurfaceTool) -> void:
	var origin := Vector3(SCOOP_SKIN_RADIUS + wall_distance, 0, 0)
	var opening := Vector2.ZERO
	var previous := PackedVector3Array()
	var contacts := PackedVector3Array()
	for k in CHIN.size():
		var section: Vector4 = CHIN[k]
		var ring := PackedVector3Array()
		for i in 48:
			var angle := TAU * i / 48.0
			var v := sin(angle)
			# Flat roof with radiused corners above a deep elliptical chin.
			var depth := 0.24 + 0.76 * v if v >= 0 else 0.24 * pow(1.0 + v, 3.0)
			var z := section.y * cos(angle)
			var x := lerpf(section.z, section.w, depth)
			# Conform the rear saddle to the tank. The front stands clear.
			var curve := sqrt(SCOOP_SKIN_RADIUS * SCOOP_SKIN_RADIUS - z * z) - SCOOP_SKIN_RADIUS
			x += curve * (1.0 - smoothstep(0.55, 1.27, section.x)) * (1.0 - depth)
			var y := section.x - 0.10 * depth * smoothstep(0.90, 1.42, section.x)
			var p := Vector3(x - wall_distance, y, z)
			ring.append(p)
			if k <= CHIN_LIP and i % 3 == 0:
				contacts.append(p)
		# The rolled front edge is narrower than its outer shoulder. Use the
		# largest projected outer ring, not the very tip or catalogue radius.
		if k <= CHIN_LIP:
			opening.y = maxf(opening.y, _scoop_radius(ring, origin))
		elif k == CHIN_THROAT:
			opening.x = _scoop_radius(ring, origin)
		var finish := Finish.SKIN
		if k >= CHIN_THROAT:
			finish = Finish.DUCT
		elif k >= CHIN_LIP - 1:
			finish = Finish.SCOOP
		surface.set_uv2(Vector2(finish, 0))
		if k == 0 or k == CHIN.size() - 1:
			var center := (ring[12] + ring[36]) * 0.5
			AIRFRAME._cap(surface, ring, center, k == 0)
		if not previous.is_empty():
			surface.set_smooth_group(2 + finish)
			AIRFRAME._join(surface, previous, ring)
		previous = ring
	_hulls[form] = _hull(contacts)
	_scoop_openings[form] = opening
	_finish_skin(surface)
	_heat_skins[form] = _skins[form].get_faces()


func _build_spike() -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var shoulder := 0.89 if form == Form.ADJUSTABLE else 0.62
	var previous := PackedVector3Array()
	var base := 0.70 if form == Form.ADJUSTABLE else 0.125
	for station: Vector2 in [Vector2(base, 0.21), Vector2(shoulder - 0.08, 0.21),
			Vector2(shoulder, 0.295), Vector2(shoulder + 0.06, 0.295), Vector2(height, 0.0)]:
		var ring := PackedVector3Array()
		for i in AIRFRAME.SIDES:
			var angle := TAU * i / AIRFRAME.SIDES
			ring.append(Vector3(station.y * sin(angle), station.x, station.y * cos(angle)))
		if not previous.is_empty():
			AIRFRAME._join(surface, previous, ring)
		previous = ring
	var paint := ShaderMaterial.new()
	paint.shader = PAINT
	paint.set_shader_parameter("form", 7)
	surface.set_material(paint)
	surface.generate_normals()
	surface.index()
	_spikes[form] = surface.commit()


# Project the rounded rectangle along the duct axis. Clip the inboard
# points to the host cylinder so buried lip material adds no frontal area.
static func _scoop_radius(ring: PackedVector3Array, origin: Vector3) -> float:
	var outline := PackedVector2Array()
	for point in ring:
		var skin := sqrt(SCOOP_SKIN_RADIUS * SCOOP_SKIN_RADIUS - point.z * point.z)
		outline.append(Vector2(maxf(point.x + origin.x, skin), point.z))
	var twice_area := 0.0
	for i in outline.size():
		twice_area += outline[i - 1].cross(outline[i])
	return sqrt(absf(twice_area) / TAU)


func _build_intake(surface: SurfaceTool, side: int, origin := Vector3.ZERO) -> ConvexPolygonShape3D:
	var skin_radius := SCOOP_SKIN_RADIUS if form == Form.SIDE else radius
	var contacts := PackedVector3Array()
	var previous := PackedVector3Array()
	for k in INTAKE.size():
		var station: Vector4 = INTAKE[k]
		var ring := PackedVector3Array()
		for i in 16:
			var angle := TAU * i / 16.0
			# Rounded rectangle wrapped around the flank. Reverse the left loop too.
			var u := side * signf(sin(angle)) * pow(absf(sin(angle)), 0.68)
			var v := signf(cos(angle)) * pow(absf(cos(angle)), 0.68)
			var z := -0.105 + v * station.w
			var x := sqrt(skin_radius * skin_radius - z * z) + station.y + u * station.z
			var y := station.x + (0.064 * v - 0.05 * u) * smoothstep(4.7, 5.4, station.x)
			var p := Vector3(side * x, y, z) - origin
			ring.append(p)
			if k <= 5 and i % 2 == 0:
				contacts.append(p)
		if form == Form.SIDE:
			if k == 3: # Widest part of the rolled lip.
				_scoop_openings[form].y = _scoop_radius(ring, origin)
			elif k == 6: # First ring inside the duct.
				_scoop_openings[form].x = _scoop_radius(ring, origin)
		var finish := Finish.SCOOP if k <= 5 else Finish.DUCT
		surface.set_uv2(Vector2(finish, 0))
		if form == Form.SIDE and k == 0:
			# Close the aft seam even when the scoop is viewed off the aircraft.
			AIRFRAME._cap(surface, ring, Vector3(skin_radius + station.y, station.x, -0.105) - origin, true)
		surface.set_smooth_group(2 + finish)
		if not previous.is_empty():
			AIRFRAME._join(surface, previous, ring)
		previous = ring
	AIRFRAME._cap(surface, previous, Vector3(side * 0.72, 5.29, -0.105) - origin, false)
	return _hull(contacts)


static func _hull(points: PackedVector3Array) -> ConvexPolygonShape3D:
	var hull := ConvexPolygonShape3D.new()
	hull.points = points
	return hull
