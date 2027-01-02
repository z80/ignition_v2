class_name Village
extends Settlement
## One village: houses, a mill, lamps and gardens. Its plan comes from the same rule that has drawn the paths and
## fields on the ground, see core/src/village.cpp. Nothing here can be destroyed.
##
## X is the main street, the middle is the origin.

const HOUSES: Array[StringName] = [&"cottage", &"long", &"tall", &"corner", &"barn", &"shop", &"mill"]
const THINGS: Array[StringName] = [&"lamp", &"bench", &"well", &"sign", &"tree", &"fence", &"bale", &"cart", &"bush"]
const MILL := 6
const COLD := 47.0 ## Degrees from the equator. Beyond that everybody wears fur, and spruces grow.
const LAMPS := 10 ## So many of them really light their surroundings.
const NATURE := "res://world/nature/"
const TREES: Array[StringName] = [&"broad_tree_1", &"broad_tree_2"]
const SPRUCES: Array[StringName] = [&"spruce_1", &"spruce_2"] ## Where it is cold.
const BUSHES: Array[StringName] = [&"bush_1", &"bush_2"]
const HUB := Vector3(0.0, 10.3, 3.0) ## Of the sails.
const PROP_RADII := {&"tree": 2.3, &"fence": 1.05, &"bench": 0.95, &"cart": 1.6, &"lamp": 0.35}

## What a village may be called.
const NAMES: Array[String] = [
	"Lower Nozzle", "Upper Nozzle", "Little Gimbal", "Perigee Bottom", "New Ullage", "Hold Point", "Much Thrusting", "Old Scrub",
	"Slow Countdown", "Splashford", "Umbilical End", "Great Staging", "Coldgas Green", "Kerbside", "Delta Vale", "Hydrazine Hill",
	"Orbit's Rest", "Turbopump", "Great Payload", "Fairing Cross", "Retrograde", "Prograde", "Nether Boosting", "Long Burnham",
	"Windowsill", "Tank's Corner", "Strutton", "Cape Cabbage", "Reentry-on-Sea", "Weather Hold", "Ignition Row", "Quiet Pad",
	"Bolt Hole", "Coasting", "Apsis Magna", "Apsis Parva", "Node Hollow", "Telemetry", "Ascot Ascent", "Little Drift"]

static var _stone: StandardMaterial3D

const Kit := preload("res://world/villages/district_kit.gd")
var platforms: Array = []
var production_recipes := {}
var production := ""
var distribution := {}
var transfers: Array[Dictionary] = []
var transfer_shapes := 0
var distribution_terminals := 0
var post_bases := PackedVector3Array()
var _lane_index := {}
var _pairs: Array[Vector2i] = []
var _aprons: SurfaceTool
var _industrial_lamps: Array[StandardMaterial3D] = []
var supply := {}
var connected_terminals := 0
var _feed: Array[PackedVector2Array] = []
var district_modules: Array[Dictionary] = []
var footprint := PackedVector2Array()
var district_obstacles: Array[Dictionary] = []
var title := ""
var plan := {}
var built := 100.0 ## m. Radius of the part with houses.
var is_cold := false
var satellites: Array[Village] = [] ## Same logical settlement, in cluster order after the centre.

var _grow_lights: Array[StandardMaterial3D] = []
var _sails: Node3D
var _lamps: Array[OmniLight3D] = []
var _speed := 0.5


## `entry`: from [method IgnTerrainDef.get_villages].
func setup(new_world: IgnWorldView, new_body: StringName, entry: Dictionary, new_title: String) -> void:
	_begin(new_world, new_body, entry)
	visible_to = 14000.0
	title = new_title
	if entry.has("footprint"):
		footprint = entry.footprint
		platforms = entry.platforms
		production_recipes = Kit.factory_recipes(entry)
		production = entry.demand.production
		distribution = Kit.distribution(entry, production_recipes)
		if not production_recipes.is_empty():
			_pairs = Kit.transfer_pairs(entry, production_recipes)
		supply = entry.supply
		if not entry.utility_routes.is_empty():
			_index_lanes(entry.walking)
		for index in entry.utility_routes:
			_feed.append(entry.walking[index])
	if entry.has("clusters"):
		plan = entry.clusters[0].duplicate(true)
		for i in range(1, entry.clusters.size()):
			var part: Dictionary = entry.clusters[i]
			var satellite := Village.new()
			satellite._begin(new_world, new_body, {"latitude": part.latitude, "longitude": part.longitude, "heading": -part.turn_degrees})
			satellite.plan = part.duplicate(true)
			satellite.built = part.built
			satellite.is_cold = absf(latitude) > COLD
			satellite.visible_to = visible_to
			satellite.top_level = true
			add_child(satellite)
			satellites.append(satellite)
	else:
		plan = IgnTerrainDef.get_village_plan(entry["size"], entry["seed"])
	built = plan["built"]
	is_cold = absf(latitude) > COLD


static func footprint_distance(cells: PackedVector2Array, point: Vector2) -> float:
	var nearest := INF
	for centre in cells:
		var gap := ((point - centre).abs() - Vector2(16, 16)).max(Vector2.ZERO)
		nearest = minf(nearest, gap.length_squared())
	return sqrt(nearest)


func nearest_centre_distance(point: Vector3) -> float:
	if not footprint.is_empty():
		var local := to_local(point)
		var distance := footprint_distance(footprint, Vector2(local.x, local.z))
		return Vector2(distance, local.y).length()
	var nearest := global_position.distance_to(point)
	for satellite in satellites:
		nearest = minf(nearest, satellite.global_position.distance_to(point))
	return nearest


func _ready() -> void:
	super()
	_build_houses()
	_build_retaining_walls()
	if not footprint.is_empty():
		_build_districts()
		if not production_recipes.is_empty():
			_build_industry()
		if not _feed.is_empty():
			_build_feed()
	_steps = [_build_things, _build_lights]
	if is_cold and plan.square > 0.0:
		_steps.append(_build_winter)


func _process(delta: float) -> void:
	super(delta)
	if _sails and visible:
		_sails.rotate_object_local(Vector3.BACK, delta * _speed)


## `dark`: 0 by day, 1 at night.
func shine(dark: float, light: float) -> void:
	for glow in _industrial_lamps:
		glow.emission_energy_multiplier = 11.0 * smoothstep(0.02, 0.46, dark) * light
	for diffuser in _grow_lights:
		var powered: bool = supply.source >= 0 and connected_terminals == int(supply.halls) + 1
		diffuser.emission_energy_multiplier = lerpf(0.16, 5.0, smoothstep(0.05, 0.8, dark)) * light if powered else 0.0
	for lamp in _lamps:
		lamp.visible = dark > 0.12
		lamp.light_energy = 2.2 * smoothstep(0.1, 0.5, dark) * light


## S8b.I7: empty reservations and lane cells stay clear. A baked platform
## owns its assembly, heading, loading apron and service-tree root.
func _build_districts() -> void:
	var groups := {}
	for pad: Dictionary in platforms:
		var at: Vector2 = pad.at
		var kind: StringName = production_recipes.get(pad.cell, pad.kind)
		var module: Kit = Kit.prototype(kind)
		var turn: float = pad.turn
		var orientation := Basis(Vector3.UP, turn)
		var centre := Vector3(at.x, 0, at.y)
		var threshold := centre + orientation * module.datum
		centre.y = get_ground(threshold.x, threshold.z) + 0.06
		var place := Transform3D(orientation, centre)
		groups.get_or_add(kind, []).append(place)
		_add_shape(module.solid, place)
		district_modules.append({"kind": kind, "place": place, "access": place * module.access, "cell": pad.cell, "gate": pad.gate})
		for rect in module.obstacles:
			var half := rect.size * 0.5 + Vector2(0.4, 0.4)
			var offset := at + rect.get_center().rotated(-turn)
			district_obstacles.append({"at": offset, "turn": turn, "half": half, "reach": half.length()})
	for kind: StringName in groups:
		var module: Kit = Kit.prototype(kind)
		_batch(module.shell, groups[kind], 0.0)
		_batch(module.detail, groups[kind], Kit.DETAIL_RANGE + built + 550.0)
		if module.lamps:
			var diffuser := StandardMaterial3D.new()
			diffuser.albedo_color = Color("edc897")
			diffuser.emission_enabled = true
			diffuser.emission = Color("ffb674") if kind == &"polar" else Color("ffe8b3")
			_grow_lights.append(diffuser)
			var lamps := _batch(module.lamps, groups[kind], 0.0)
			lamps.material_override = diffuser
			lamps.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## Use the shared road samples from the verified tree, including the two
## halves of each gate. Separate the pipes vertically so elbows meet exactly.
const PIPE_HEIGHT := 6.3
const HOT := Color("c8602a")
const RETURN := Color("40889a")
const TRAY := Color("293b49")
const SUPPORT := Color("879296")


func _run(groups: Dictionary, a: Vector3, b: Vector3, width: float, color: Color) -> void:
	var axis := b - a
	if axis.length_squared() < 0.00001:
		return
	var up := Vector3.RIGHT if absf(axis.normalized().y) > 0.99 else Vector3.UP
	var basis_ := Basis.looking_at(axis, up) * Basis.from_scale(Vector3(width, width, axis.length() + 0.06))
	groups.get_or_add(color, []).append(Transform3D(basis_, (a + b) * 0.5))


func _bundle(groups: Dictionary, a: Vector3, b: Vector3) -> void:
	_run(groups, a, b, 0.28, HOT)
	_run(groups, a + Vector3.UP * 0.39, b + Vector3.UP * 0.39, 0.25, RETURN)
	_run(groups, a + Vector3.UP * 0.87, b + Vector3.UP * 0.87, 0.14, TRAY)


## I9. Use the measured road and pad heights in this village frame. The
## separate factory ducts never draw on the greenhouse heat reservation.
const APRON := Color("71787a")
const MARK := Color("f0c25a")
const BELT := Color("344654")
const CLADDING := Color("aebfc4")
const DUCT := Color("49565c")
const WORK_LIGHT := Color("fff4d2")
const BEACON := Color("ff6432")
const ROAD_HEADROOM := 4.5


func _girder(groups: Dictionary, a: Vector3, b: Vector3, width: float, height: float, color: Color, solid := false) -> void:
	var axis := b - a
	var distance := axis.length()
	if distance < 0.001:
		return
	var basis_ := Basis.looking_at(axis, Vector3.RIGHT if absf(axis.normalized().y) > 0.99 else Vector3.UP)
	var middle := (a + b) / 2
	var size := Vector3(width, height, distance)
	groups.get_or_add(color, []).append(Transform3D(basis_ * Basis.from_scale(size), middle))
	if solid:
		_add_box(size, Transform3D(basis_, middle))
		transfer_shapes += 1


func _transfer(groups: Dictionary, a: Dictionary, b: Dictionary) -> void:
	var left: Vector3 = a.place * Kit.PORTS[a.kind]
	var right: Vector3 = b.place * Kit.PORTS[b.kind]
	var level := maxf(left.y, right.y) + 3.2
	var start := Vector3(left.x, level, left.z)
	var finish := Vector3(right.x, level, right.z)
	var clearance := INF
	for k in 17:
		var p := start.lerp(finish, k / 16.0)
		clearance = minf(clearance, level - 0.94 - get_ground(p.x, p.z))
	if clearance < ROAD_HEADROOM:
		return
	var side := (finish - start).normalized().cross(Vector3.UP)
	var band := Kit.TEAL if production in ["electronics", "robotics", "food_processing"] else Kit.GOLD
	for root: Vector3 in [left, right]:
		var top := Vector3(root.x, level + 1.05, root.z)
		_girder(groups, root - Vector3.UP * 0.45, top, 2.7, 2.7, BELT, true)
		_girder(groups, top, top + Vector3.UP * 0.32, 3.1, 3.1, band)
		_girder(groups, top + Vector3.UP * 0.35, top + Vector3.UP * 0.76, 0.31, 0.31, BEACON)
	_girder(groups, start, finish, 2.12, 1.86, BELT, true)
	_girder(groups, start + Vector3.UP, finish + Vector3.UP, 2.35, 0.17, CLADDING)
	for sign_: int in [-1, 1]:
		var offset := side * sign_ * 1.08
		for y: float in [-0.78, 0.78]:
			var d := offset + Vector3.UP * y
			_girder(groups, start + d, finish + d, 0.16, 0.17, band)
		for k in [2, 5, 8]:
			var marker := start.lerp(finish, k / 10.0) + offset * 1.09 - Vector3.UP * 0.61
			var along := (finish - start).normalized() * 1.25
			_girder(groups, marker - along, marker + along, 0.15, 0.21, WORK_LIGHT)
		for k in 10:
			var p := start.lerp(finish, k / 10.0) + offset
			var q := start.lerp(finish, (k + 1) / 10.0) + offset
			var rise := Vector3.UP * (0.76 if k % 2 else -0.76)
			_run(groups, p + rise, q - rise, 0.14, band)
	transfers.append({"a": a.cell, "b": b.cell, "mid": (start + finish) / 2, "clearance": clearance})


func _loading(groups: Dictionary, module: Dictionary) -> void:
	var kit: Kit = Kit.prototype(module.kind)
	var place: Transform3D = module.place
	var front := 10.4
	var dock := false
	var half := 4.5
	var x := 0.0
	for part in kit.parts:
		if part.kind == &"dock":
			dock = true
			front = part.socket.z - 0.56
			half = part.footprint.size.x * 0.48
			x = part.socket.x
			break
		if part.kind == &"door" and part.footprint.size.x > 3.0:
			front = maxf(7.2, part.socket.z)
			x = part.socket.x
			half = 2.8
	if module.kind in [&"test_rig", &"equipment_yard", &"robot_cell", &"gantry", &"assembly_line", &"rolling_mill"]:
		front = 11.0
		x = 0
		half = 3.6
	var end := 13.8
	# The apron tapers down to the four-metre driveway. Conform the mesh
	# directly to the ground rather than bridging the sloped shoulder.
	var prev := PackedVector3Array()
	for j in 5:
		var t := j / 4.0
		var line := PackedVector3Array()
		for i in 9:
			var u := i / 4.0 - 1.0
			var p := place * Vector3(lerpf(x + half * u, 1.95 * u, t), 0, lerpf(front, end, t))
			p.y = get_ground(p.x, p.z) + 0.045
			line.append(p)
			if i > 0 and j > 0:
				for v: Vector3 in [prev[i-1], prev[i], p, prev[i-1], p, line[i-1]]:
					_aprons.set_normal(Vector3.UP)
					_aprons.add_vertex(v)
		if j > 0:
			for side in [0, 8]:
				_run(groups, prev[side] + Vector3.UP * 0.03, line[side] + Vector3.UP * 0.03, 0.095, MARK)
		prev = line
	var lamp_y := 4.74 if dock else 1.0
	if lamp_y > 1.0:
		var lamp := place * Vector3(x, lamp_y, front + (0.51 if dock else 0.04))
		_girder(groups, lamp - place.basis.x * 1.35, lamp + place.basis.x * 1.35, 0.25, 0.21, WORK_LIGHT)
	else:
		for edge in [0, 8]:
			var base := prev[edge]
			_run(groups, base, base + Vector3.UP * 0.08, 0.27, WORK_LIGHT)


func _build_industry() -> void:
	var groups := {}
	var modules := {}
	_aprons = SurfaceTool.new()
	_aprons.begin(Mesh.PRIMITIVE_TRIANGLES)
	for item in district_modules:
		if production_recipes.has(item.cell):
			modules[item.cell] = item
			_loading(groups, item)
	var concrete := StandardMaterial3D.new()
	concrete.albedo_color = APRON
	var paving := MeshInstance3D.new()
	paving.mesh = _aprons.commit()
	paving.material_override = concrete
	paving.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	paving.visibility_range_end = 1650.0
	add_child(paving)
	_aprons = null
	for pair in _pairs:
		_transfer(groups, modules[pair.x], modules[pair.y])
	# Flush armoured cable covers over buried feeders. Shared stretches are
	# drawn once. Do not put posts down the middle of service lanes.
	var covers := {}
	var ends := {}
	for route: PackedVector2Array in distribution.roads:
		var prev := Vector3.ZERO
		for j in route.size():
			var p := route[j]
			if not covers.has(p):
				covers[p] = Vector3(p.x, get_ground(p.x, p.y) + 0.044, p.y)
			var here: Vector3 = covers[p]
			if j == route.size() - 1:
				ends[Vector2i((p * 100).round())] = here
			if j > 0:
				_girder(groups, prev, here, 0.43, 0.065, DUCT)
			if j == 0 or j == route.size() - 1:
				_run(groups, here, here + Vector3.UP * 0.035, 0.60, MARK)
			prev = here
	# A short buried branch continues under each apron to the building.
	# Keep the inspection lid level with the terrain and outside the doorway.
	for asset: Dictionary in district_modules:
		if not modules.has(asset.cell) and not distribution.sources.has(asset.cell):
			continue
		var point: Vector3 = asset.access
		var key := Vector2i((Vector2(point.x, point.z) * 100).round())
		if not ends.has(key):
			continue
		var place: Transform3D = asset.place
		var at: Vector3 = ends[key]
		var box := place * Vector3(1.25, 0, 12.45)
		box.y = get_ground(box.x, box.z) + 0.08
		_girder(groups, at, box, 0.37, 0.05, DUCT)
		_girder(groups, box - place.basis.x * 0.4, box + place.basis.x * 0.4, 0.66, 0.05, DUCT)
		_girder(groups, box + Vector3.UP * 0.038 - place.basis.x * 0.26,
			box + Vector3.UP * 0.038 + place.basis.x * 0.26, 0.09, 0.025, MARK)
		distribution_terminals += 1
	for color: Color in groups:
		var shape := BoxMesh.new()
		var paint := StandardMaterial3D.new()
		paint.albedo_color = color
		var glow := color in [WORK_LIGHT, BEACON]
		if glow:
			paint.emission_enabled = true
			paint.emission = color
			_industrial_lamps.append(paint)
		shape.material = paint
		var batch := _batch(shape, groups[color], 0.0 if color in [BELT, CLADDING] or glow else 1650.0)
		if glow:
			batch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


# Index short stretches of every walk, including driveways and side roads.
# Never put a physical post across a junction just because its own road is clear.
func _index_lanes(paths: Array) -> void:
	for path: PackedVector2Array in paths:
		for j in range(1, path.size()):
			var a := path[j - 1]
			var b := path[j]
			var lo := Vector2i(((a.min(b) - Vector2.ONE * 3.1) / 16).floor())
			var hi := Vector2i(((a.max(b) + Vector2.ONE * 3.1) / 16).floor())
			var segment := Vector4(a.x, a.y, b.x, b.y)
			for x in range(lo.x, hi.x + 1):
				for y in range(lo.y, hi.y + 1):
					_lane_index.get_or_add(Vector2i(x, y), []).append(segment)


func _post_clear(foot: Vector2) -> bool:
	for line: Vector4 in _lane_index.get(Vector2i((foot / 16).floor()), []):
		var other := Geometry2D.get_closest_point_to_segment(foot, Vector2(line.x, line.y), Vector2(line.z, line.w))
		if foot.distance_squared_to(other) < 3.1 * 3.1:
			return false
	for wall in district_obstacles:
		var delta: Vector2 = foot - wall.at
		if delta.length_squared() > (wall.reach + 0.4) * (wall.reach + 0.4):
			continue
		var gap: Vector2 = delta.rotated(wall.turn).abs() - wall.half
		if gap.x < 0.4 and gap.y < 0.4:
			return false
	return true


func _support(groups: Dictionary, route: PackedVector2Array, joints: Dictionary) -> void:
	# Try the middle, then both adjoining quarters, on either verge.
	for fraction: float in [0.5, 0.35, 0.65]:
		var t := fraction * (route.size() - 1)
		var j := mini(floori(t), route.size() - 2)
		var a := route[j]
		var b := route[j + 1]
		var p := a.lerp(b, t - j)
		var top: Vector3 = joints[a].lerp(joints[b], t - j)
		var side := (b - a).normalized().orthogonal()
		for offset: float in [3.55, -3.55, 4.2, -4.2]:
			var foot := p + side * offset
			if not _post_clear(foot):
				continue
			var seat := top - Vector3.UP * 0.23
			var arm := Vector3(foot.x, seat.y, foot.y)
			var base := Vector3(foot.x, get_ground(foot.x, foot.y) - 0.45, foot.y)
			var height := arm.y - base.y
			if height < 2.0:
				continue
			_run(groups, base, arm, 0.27, SUPPORT)
			_run(groups, arm, seat, 0.26, SUPPORT)
			_run(groups, arm - Vector3.UP * 0.95, arm.lerp(seat, 0.46), 0.13, SUPPORT)
			_run(groups, seat, top + Vector3.UP * 0.94, 0.13, SUPPORT)
			_add_box(Vector3(0.27, height, 0.27), Transform3D(Basis.IDENTITY, (base + arm) / 2))
			district_obstacles.append({"at": foot, "turn": 0.0, "half": Vector2(0.52, 0.52), "reach": 0.75})
			post_bases.append(base)
			return


func _build_feed() -> void:
	var groups := {}
	var joints := {}
	var endpoints := {}
	for route: PackedVector2Array in _feed:
		var prior := Vector3.ZERO
		for j in route.size():
			var p := route[j]
			if not joints.has(p):
				joints[p] = Vector3(p.x, get_ground(p.x, p.y) + PIPE_HEIGHT, p.y)
			var here: Vector3 = joints[p]
			if j == route.size() - 1:
				endpoints[Vector2i((p * 100).round())] = here
			if j > 0:
				_bundle(groups, prior, here)
			prior = here
		_support(groups, route, joints)
	_lane_index.clear()
	for module: Dictionary in district_modules:
		if module.kind not in [&"glass", &"polar"] and module.cell != supply.source:
			continue
		var access: Vector3 = module.access
		var key := Vector2i((Vector2(access.x, access.z) * 100).round())
		if not endpoints.has(key):
			continue
		var port: Vector3 = endpoints[key]
		var facade := 10.96 if module.kind in [&"glass", &"polar"] else 8.76
		var socket: Vector3 = module.place * Vector3(3.5, 3.15, facade)
		var elbow: Vector3 = Vector3(socket.x, port.y, socket.z) + module.place.basis.z * 1.05
		_bundle(groups, port, elbow)
		for offset in [0.0, 0.39, 0.87]:
			var color := HOT if offset == 0.0 else (RETURN if offset < 0.5 else TRAY)
			var width := 0.14 if color == TRAY else 0.26
			var upper: Vector3 = elbow + Vector3.UP * offset
			var lower: Vector3 = socket + module.place.basis.z * (1.05 + offset)
			var corner: Vector3 = Vector3(lower.x, upper.y, lower.z)
			_run(groups, upper, corner, width, color)
			_run(groups, corner, lower, width, color)
			_run(groups, lower, socket + Vector3.UP * offset, width, color)
		connected_terminals += 1
	for color: Color in groups:
		var shape: PrimitiveMesh
		if color == HOT or color == RETURN:
			var drum := CylinderMesh.new()
			drum.radial_segments = 8
			drum.rings = 0
			drum.height = 1.0
			shape = drum
			for i in groups[color].size():
				var transform_: Transform3D = groups[color][i]
				transform_.basis = transform_.basis * Basis(Vector3.RIGHT, PI / 2)
				groups[color][i] = transform_
		else:
			shape = BoxMesh.new()
		var paint := StandardMaterial3D.new()
		paint.albedo_color = color
		shape.material = paint
		_batch(shape, groups[color], 2100.0)


func _batch(mesh: Mesh, places: Array, distance: float) -> MultiMeshInstance3D:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = mesh
	batch.instance_count = places.size()
	for i in places.size():
		batch.set_instance_transform(i, places[i])
	var assembly := MultiMeshInstance3D.new()
	assembly.multimesh = batch
	assembly.visibility_range_end = distance
	if distance > 0:
		assembly.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(assembly)
	return assembly


func _build_houses() -> void:
	var by_kind: Dictionary[int, Array] = {}
	for i in plan.houses.size():
		var house: Dictionary = plan.houses[i]
		var at: Vector2 = house["at"]
		var turn := Basis(Vector3.UP, house["turn"])
		# Placed follows actual ground, not the fitted reference plane. Sample the
		# baked path origin in that same frame, including the planet's curvature.
		var door: Vector2
		if house.has("base_m"):
			door = plan.ways[plan.street_count + i][0]
		else:
			var front := turn * Vector3(0.0, 0.0, house["half"].y)
			door = at + Vector2(front.x, front.z)
		var level := get_ground(door.x, door.y)
		var place := Transform3D(turn, Vector3(at.x, level, at.y))
		house["place"] = place
		var chance := RandomNumberGenerator.new()
		chance.seed = house["seed"]
		by_kind.get_or_add(house["kind"], []).append([place, get_colors(chance)])
		var mesh := _model(HOUSES[house["kind"]])
		_add_shape(_solid(mesh), place)
		if house["kind"] == MILL:
			_sails = MeshInstance3D.new()
			_sails.mesh = _model(&"sails")
			_sails.position = place * HUB
			_sails.basis = turn
			_sails.rotate_object_local(Vector3.BACK, chance.randf() * TAU)
			_speed = chance.randf_range(0.35, 0.6)
			add_child(_sails)
	for kind: int in by_kind:
		_add_group(_model(HOUSES[kind]), by_kind[kind], LOOK)


## One repeating, staggered ashlar pattern for all districts. No gameplay RNG.
static func _masonry() -> StandardMaterial3D:
	if _stone:
		return _stone
	var tile := Image.create(256, 256, true, Image.FORMAT_RGB8)
	tile.fill(Color("585750"))
	var tones := [Color("998f7e"), Color("a69d8c"), Color("928d83"), Color("a19988"), Color("aca18e")]
	for row in 8:
		for col in 5:
			var x := col * 64 - 32 * (row % 2)
			var tone: Color = tones[(row * 3 + (col % 4) * 2 + floori(row / 3.0)) % tones.size()]
			var block := Rect2i(x + 1, row * 32 + 1, 62, 30)
			tile.fill_rect(block, tone.darkened(0.18))
			tile.fill_rect(block.grow(-1), tone)
	tile.generate_mipmaps()
	_stone = StandardMaterial3D.new()
	_stone.albedo_texture = ImageTexture.create_from_image(tile)
	_stone.roughness = 1.0
	_stone.vertex_color_use_as_albedo = true
	return _stone


static func _stone_quad(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, cap := false) -> void:
	var normal := (b - a).cross(c - a).normalized()
	surface.set_color(Color.WHITE if cap else Color(0.82, 0.82, 0.82))
	for p: Vector3 in [a, b, c, a, c, d]:
		var uv := Vector2(p.z if absf(normal.x) > 0.9 else p.x, p.y)
		if absf(normal.y) > 0.6:
			uv = Vector2(p.x, p.z)
		surface.set_uv(uv / 2.4)
		surface.add_vertex(p)


## Sample both sides in the actual placed frame, not the inclined reference plane.
## Each end dies into the bank. One closed mesh per district is also its collision.
func _build_retaining_walls() -> void:
	if plan.get("walls", []).is_empty():
		return
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_smooth_group(-1)
	for wall: Dictionary in plan.walls:
		var a: Vector2 = wall.a
		var b: Vector2 = wall.b
		var width: float = wall.half_width
		var sections := ceili((b.x - a.x) / 0.35)
		var previous := PackedVector3Array()
		for k in range(sections + 1):
			var x := lerpf(a.x, b.x, float(k) / sections)
			var left := get_ground(x, a.y - width)
			var right := get_ground(x, a.y + width)
			var bottom := minf(left, right) - 0.45
			var taper := smoothstep(0.0, 1.5, minf(x - a.x, b.x - x))
			var top := lerpf(bottom + 0.24, maxf(left, right) + 0.09, taper)
			var section := PackedVector3Array([
				Vector3(x, bottom, a.y - width), Vector3(x, top - 0.15, a.y - width),
				Vector3(x, top, a.y - width + 0.05), Vector3(x, top, a.y + width - 0.05),
				Vector3(x, top - 0.15, a.y + width), Vector3(x, bottom, a.y + width)])
			if k == 0:
				_stone_quad(surface, section[0], section[1], section[4], section[5])
				_stone_quad(surface, section[1], section[2], section[3], section[4], true)
			else:
				for i in 6:
					var j := (i + 1) % 6
					_stone_quad(surface, previous[i], section[i], section[j], previous[j], i in [1, 2, 3])
			if k == sections:
				_stone_quad(surface, section[5], section[4], section[1], section[0])
				_stone_quad(surface, section[4], section[3], section[2], section[1], true)
			previous = section
	surface.generate_normals()
	var face := MeshInstance3D.new()
	face.name = "RetainingStone"
	face.mesh = surface.commit()
	face.material_override = _masonry()
	_add_shape(face.mesh.create_trimesh_shape(), Transform3D.IDENTITY)
	add_child(face)


func _build_things() -> void:
	var groups: Dictionary[StringName, Array] = {}
	for thing: Dictionary in plan["things"]:
		var at: Vector2 = thing["at"]
		var kind: StringName = THINGS[thing["kind"]]
		var chance := RandomNumberGenerator.new()
		chance.seed = thing["seed"]
		var place := Transform3D(Basis(Vector3.UP, thing["turn"]), Vector3(at.x, get_ground(at.x, at.y), at.y))
		var custom := get_colors(chance)
		match kind:
			&"tree", &"bush":
				var size := chance.randf_range(0.55, 0.85) * (0.8 if is_cold else 1.0) if kind == &"tree" else chance.randf_range(0.42, 0.62)
				place.basis = place.basis.scaled(Vector3.ONE * size)
				var number := chance.randi() % 2
				custom = Color(number, chance.randf(), size, 4000.0)
				groups.get_or_add(((SPRUCES if is_cold else TREES) if kind == &"tree" else BUSHES)[number], []).append([place, custom])
				if kind == &"tree":
					var trunk := CylinderShape3D.new()
					trunk.radius = 0.25 * size
					trunk.height = 4.0
					_add_shape(trunk, place.orthonormalized().translated_local(Vector3.UP * 1.5))
				continue
			&"sign":
				var post := Signpost.new()
				post.words = title
				post.transform = place
				add_child(post)
			&"lamp":
				if _lamps.size() < LAMPS:
					var lamp := OmniLight3D.new()
					lamp.position = place * Vector3(0.0, 2.85, 0.0)
					lamp.light_color = Color(1.0, 0.78, 0.5)
					lamp.omni_range = 13.0
					lamp.omni_attenuation = 1.3
					lamp.distance_fade_enabled = true
					lamp.distance_fade_begin = 220.0
					lamp.distance_fade_length = 60.0
					lamp.hide()
					add_child(lamp)
					_lamps.append(lamp)
		if kind != &"sign":
			groups.get_or_add(kind, []).append([place, custom])
		if kind != &"lamp":
			var room := _model(kind).get_aabb()
			var block := BoxShape3D.new()
			block.size = room.size
			_add_shape(block, place.translated_local(room.get_center()))
	for kind: StringName in groups:
		if kind in TREES or kind in SPRUCES or kind in BUSHES:
			var look := "broad_tree" if kind in TREES else ("spruce" if kind in SPRUCES else "bush")
			_add_group(load(NATURE + kind + ".res"), groups[kind], load(NATURE + look + ".tres"))
		else:
			_add_group(_model(kind), groups[kind], LOOK)


## Scenery only. Keep the shared plan, the villagers' routes and the physics world unchanged.
func _build_winter() -> void:
	var groups: Dictionary[StringName, Array] = {}
	for item: Dictionary in _winter_places(plan, snow):
		var at: Vector2 = item["at"]
		var place := Transform3D(item["basis"], Vector3(at.x, get_ground(at.x, at.y), at.y))
		groups.get_or_add(item["kind"], []).append([place, item["colors"]])
	for kind: StringName in groups:
		var group := _add_group(_model(kind), groups[kind], LOOK)
		# Keep the baked second material for the spruce needles or packed snow.
		group.material_override = null
		group.visibility_range_end = 900.0 if kind == &"christmas_tree" else 250.0


static func _winter_places(layout: Dictionary, cover: float) -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	var chance := RandomNumberGenerator.new()
	chance.seed = layout["things"][0]["seed"] # The well.
	# Between benches, outside the 3 m walking ring around the well.
	var first := chance.randf() * TAU
	for k in 48:
		var at := Vector2.from_angle(first + TAU * k / 48.0) * (float(layout["square"]) - 2.1)
		if _room_for(layout, at, 2.05):
			var turn := Basis(Vector3.UP, chance.randf_range(-0.45, 0.45))
			items.append({"kind": &"christmas_tree", "at": at, "basis": turn, "colors": get_colors(chance)})
			break
	if cover < 0.3:
		return items
	# A few on the rim of the square, away from the benches and the walking ring.
	for k in 12:
		var out := Vector2.from_angle(first + TAU * k / 12.0)
		_try_snowman(layout, items, chance, out * float(layout["square"]), -out)
	# Follow the streets, not the two-point paths to individual doors. Stagger
	# the two verges and retry nearby when a gate, lamp or crossing is in the way.
	for way: PackedVector2Array in layout["ways"]:
		if way.size() <= 2:
			continue
		for side: float in [-1.0, 1.0]:
			var distance := chance.randf_range(2.0, 11.0)
			for k in way.size() - 1:
				var length := way[k].distance_to(way[k + 1])
				var along := way[k].direction_to(way[k + 1])
				var across := along.orthogonal() * side
				while distance < length:
					var spot := way[k] + along * distance
					distance += chance.randf_range(11.0, 16.0)
					if spot.length() > layout["built"] or spot.length() < layout["square"]:
						continue
					for shift: float in [0.0, 2.7, -2.7]:
						var at := spot + along * shift + across * chance.randf_range(3.2, 5.1)
						if _try_snowman(layout, items, chance, at, -across):
							break
				distance -= length
	return items


static func _try_snowman(layout: Dictionary, items: Array[Dictionary], chance: RandomNumberGenerator, at: Vector2, facing: Vector2) -> bool:
	if at.length() < float(layout["square"]) - 0.1:
		return false
	for other in items:
		if at.distance_to(other["at"]) < 6.0:
			return false
	if not _room_for(layout, at, 0.95):
		return false
	var turn := Basis(Vector3.UP, atan2(facing.x, facing.y) + chance.randf_range(-0.65, 0.65))
	var size := chance.randf_range(0.76, 1.05)
	var kind := &"snowman" if chance.randf() < 0.5 else &"snowman_cap"
	items.append({"kind": kind, "at": at, "basis": turn.scaled(Vector3.ONE * size), "colors": get_colors(chance)})
	return true


static func _room_for(layout: Dictionary, at: Vector2, radius: float) -> bool:
	for thing: Dictionary in layout["things"]:
		var room: float = PROP_RADII.get(THINGS[thing["kind"]], 0.8)
		if at.distance_to(thing["at"]) < radius + room:
			return false
	for house: Dictionary in layout["houses"]:
		var gap := (at - (house["at"] as Vector2)).rotated(house["turn"]).abs() - (house["half"] as Vector2)
		if gap.max(Vector2.ZERO).length() < radius + 0.5:
			return false
	# The main street is 1.9 m each side of its centre, lanes 1.4 m, paths narrower.
	for index in layout["ways"].size():
		var way: PackedVector2Array = layout["ways"][index]
		var width := 1.9 if index == 0 else 1.4
		for k in way.size() - 1:
			if at.distance_to(Geometry2D.get_closest_point_to_segment(at, way[k], way[k + 1])) < width + radius:
				return false
	return true


## From farther away a lamp or a window is smaller than a point of the screen. Each gets a point of light then.
func _build_lights() -> void:
	var places: Array[Vector3] = []
	for thing: Dictionary in plan["things"]:
		if THINGS[thing["kind"]] == &"lamp":
			places.append(Vector3(thing["at"].x, get_ground(thing["at"].x, thing["at"].y) + 2.85, thing["at"].y))
	for house: Dictionary in plan["houses"]:
		for side: float in [-1.0, 1.0]:
			places.append(house["place"] * Vector3(side * 1.7, 2.0, house["half"].y + 0.3))
	_add_lights(places)
