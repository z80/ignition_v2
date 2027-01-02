extends RefCounted
## Shared exterior assemblies. Metres, Y up, +Z towards the service lane.
## One cached prototype per recipe, not one mesh or node per piece of trim.

const HALF_LOT := 16.0
const CLEARANCE := 1.5
const DETAIL_RANGE := 520.0
# Selection belongs to the baked compound planner. These are asset keys only.
const TYPES := [&"workshop", &"high_bay", &"dispatch", &"process", &"gantry", &"exchange", &"array", &"glass", &"polar",
	&"nuclear", &"wind_heat", &"solar_heat"]
const STEEL := Color("465967")
const SEAM := Color("273742")
const LIGHT := Color("c0c8c5")
const WALL := Color("979d99")
const STONE := Color("858781")
const TILE := Color("a55439")
const TEAL := Color("217579")
const GLASS := Color("315669")
const GOLD := Color("efa633")
const BLUE := Color("376180")
const SILVER := Color("b5c1c3")

static var _library := {}
static var _primitives := {}
static var _paint: StandardMaterial3D

# Local module contracts survive batching. The assembly's access is a clear
# approach on the ground; part sockets can instead be wall/roof connections.
var parts: Array[Dictionary] = []
var obstacles: Array[Rect2] = []
var access := Vector3(0, 0, 13.8)
var datum := Vector3.ZERO
var bounds := AABB()
var clearance := Rect2()
var shell: ArrayMesh
var detail: ArrayMesh
var lamps: ArrayMesh
var _glazing: SurfaceTool
var _lights: SurfaceTool
var solid: ConcavePolygonShape3D
var _main := SurfaceTool.new()
var _trim := SurfaceTool.new()


# The baked use mask, not the old generic shell, identifies factory lots.
# Order the intake end towards the nearest actual growing district. Where
# there is no local farm the processing plant receives regional deliveries.
const PRODUCTION := {
	"electronics": [&"cleanroom", &"cleanroom", &"filter_bank"],
	"robotics": [&"robot_cell", &"filter_bank", &"robot_cell", &"cleanroom"],
	"heavy_machinery": [&"test_rig", &"heavy_bay", &"packing_depot", &"heavy_bay", &"assembly_line"],
	"metallurgy": [&"foundry", &"rolling_mill", &"rolling_mill", &"short_shop", &"rolling_mill"],
	"general": [&"northlight", &"short_shop", &"northlight", &"packing_depot"],
	"machinery": [&"equipment_yard", &"assembly_line", &"assembly_line", &"equipment_yard", &"short_shop"],
	"food_processing": [&"elevator", &"packing", &"cold_store", &"packing", &"cold_store"],
}


static func factory_recipes(entry: Dictionary) -> Dictionary:
	var product: String = entry.demand.production
	if not PRODUCTION.has(product):
		return {}
	var lots := {}
	var farms := PackedVector2Array()
	for i in entry.uses.size():
		if entry.uses[i] == 5:
			lots[entry.footprint[i]] = true
		elif entry.uses[i] == 4 and entry.demand.cultivation == "outdoor" and entry.planted_m2 > 0:
			farms.append(entry.footprint[i])
	var pads := []
	for pad: Dictionary in entry.platforms:
		if lots.has(pad.at):
			pads.append(pad)
		elif pad.kind in [&"glass", &"polar"]:
			farms.append(pad.at)
	var order := {}
	for pad: Dictionary in pads:
		var distance := INF
		if product == "food_processing":
			for farm in farms:
				distance = minf(distance, farm.distance_squared_to(pad.at))
		order[pad.cell] = distance if distance < INF else hash([entry.seed, pad.cell, product])
	pads.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if order[a.cell] == order[b.cell]:
			return a.cell < b.cell
		return order[a.cell] < order[b.cell])
	var recipes := {}
	var cycle: Array = PRODUCTION[product]
	for i in pads.size():
		var pad: Dictionary = pads[i]
		var chosen: StringName = cycle[i % cycle.size()]
		if i > 0 and product == "heavy_machinery" and pad.kind in [&"gantry", &"dispatch", &"high_bay"]:
			chosen = pad.kind
		elif i > 0 and product == "metallurgy" and pad.kind == &"gantry":
			chosen = &"gantry"
		recipes[pad.cell] = chosen
	return recipes


# Roof transfer ports (local horizontal offset, roof attachment height).
# Open yards and moving equipment have road access only. Transfer bridges
# stay inside a pair of face-adjacent cells and never cross a third lot.
const PORTS := {
	&"elevator": Vector3(0, 22, -1), &"packing": Vector3(0, 7.8, -1),
	&"cold_store": Vector3(0, 9.6, -1), &"northlight": Vector3(0, 7.4, -1),
	&"packing_depot": Vector3(0, 8.3, -1), &"short_shop": Vector3(0, 7.6, -1),
	&"assembly_line": Vector3(0, 13.4, -1), &"high_bay": Vector3(0, 15.1, -1),
	&"dispatch": Vector3(0, 8.2, -1), &"heavy_bay": Vector3(0, 19.3, -1),
	&"foundry": Vector3(-3.8, 19.0, -4.6), &"rolling_mill": Vector3(0, 10.7, -1),
	&"cleanroom": Vector3(0, 10.7, -1), &"filter_bank": Vector3(0, 9.1, -1),
}


static func transfer_pairs(entry: Dictionary, recipes: Dictionary) -> Array[Vector2i]:
	var cells := {}
	var pairs: Array[Vector2i] = []
	var degree := {}
	for pad: Dictionary in entry.platforms:
		if PORTS.has(recipes.get(pad.cell)):
			cells[pad.at] = pad
	for at: Vector2 in cells:
		var a: Dictionary = cells[at]
		for step: Vector2 in [Vector2.RIGHT * 32, Vector2.DOWN * 32]:
			if not cells.has(at + step):
				continue
			var b: Dictionary = cells[at + step]
			if absf(a.height - b.height) > 5.0 or recipes[a.cell] == recipes[b.cell]:
				continue
			if degree.get(a.cell, 0) >= 2 or degree.get(b.cell, 0) >= 2:
				continue
			# Do not take a belt across the pair of exhaust stacks.
			var skip := false
			for end: Dictionary in [a, b]:
				if recipes[end.cell] == &"foundry":
					var dir := step if end == a else -step
					skip = skip or dir.rotated(end.turn).x > 1.0
			if skip:
				continue
			degree[a.cell] = degree.get(a.cell, 0) + 1
			degree[b.cell] = degree.get(b.cell, 0) + 1
			pairs.append(Vector2i(a.cell, b.cell))
	return pairs


static func terminal(pad: Dictionary) -> Vector2i:
	var end: Vector2 = pad.at + Vector2.DOWN.rotated(-pad.turn) * 13.8
	return Vector2i((end * 100).round())


# The underground grid is implicit; keep only the truck access audit.
static func distribution(entry: Dictionary, recipes: Dictionary) -> Dictionary:
	var ends := {}
	for i in entry.walking.size():
		if entry.owners[i] >= 0:
			break
		var path: PackedVector2Array = entry.walking[i]
		ends[Vector2i((path[-1] * 100).round())] = true
	var access := 0
	for pad: Dictionary in entry.platforms:
		if recipes.has(pad.cell) and ends.has(terminal(pad)):
			access += 1
	return {"access": access}


# I16. A single envelope per rectangular terrace. Greenhouse units are
# productive bench sets, not copies of the small building or its roads.
static func large(site: Dictionary, product: String):
	var key := "large:%d:%d:%d:%s" % [site.kind, site.half.x, site.units, product if site.kind == 0 else "grow"]
	if not _library.has(key):
		var kit = new()
		kit._main.begin(Mesh.PRIMITIVE_TRIANGLES)
		kit._trim.begin(Mesh.PRIMITIVE_TRIANGLES)
		kit._lights = SurfaceTool.new()
		kit._lights.begin(Mesh.PRIMITIVE_TRIANGLES)
		if site.kind == 0:
			kit._large_factory(site.half, product)
		else:
			kit._growing_range(site.units, site.kind == 2)
		kit._finish()
		_library[key] = kit
	return _library[key]


func _large_factory(half: Vector2, product: String) -> void:
	var heavy := product in ["heavy_machinery", "metallurgy"]
	var precision := product in ["electronics", "robotics"]
	var food := product == "food_processing"
	var w := minf(half.x - 9, 58)
	var d := half.y - 14
	var h := 23.0 if heavy else (13.0 if precision else 15.0)
	var accent := Color("457955") if food else (TEAL if precision else (GOLD if heavy else TILE))
	var roof := LIGHT if precision else (Color("844735") if product == "metallurgy" else BLUE)
	_part(&"main_plant", Vector3(0, 0, d))
	_block(0, 0, 2*w, 2*d, h, LIGHT if precision else WALL)
	_piece(Vector3(0,h-0.55,0), Vector3(2*w+0.4,1.1,2*d+0.4), accent)
	for side: int in [-1,1]:
		_piece(Vector3(side*w,h-2.6,0), Vector3(0.22,2.3,2*d), GLASS)
		_piece(Vector3(0,h-2.6,side*d), Vector3(2*w,2.3,0.22), GLASS)
		for j in range(-int(d)+2, int(d), 8):
			_line(Vector3(side*w,h/2,j), Vector3(0.55,h,0.35), STEEL)
		for x in range(-int(w)+2, int(w), 7):
			_fixture(Vector3(x,h-2.6,side*(d+0.14)), Vector3(5.4,1.12,0.09))
	var bays := maxi(2, roundi(w / (15.0 if heavy else 10.0)))
	var pitch := 2*w / bays
	for i in bays:
		var x := -w + (i+0.5)*pitch
		_roof(x,0,pitch,2*d+0.6,h,0.45 if precision else 3.6,roof)
		if precision:
			for z in range(-int(d)+6, int(d)-3, 10):
				_vent(x,h+0.45,z)
			_piece(Vector3(x+4,h+1.25,0),Vector3(3,1.8,2*d-4),TEAL)
		else:
			_piece(Vector3(x,h+3.8,0), Vector3(2.8,1.1,2*d-5), GLASS)
			_piece(Vector3(x,h+4.4,0), Vector3(3,0.22,2*d-4), SILVER)
		_door(x,d,true,accent)
		_dock(x,d,9)
	_door(0 if bays % 2 == 0 else pitch/2, d, false, accent)
	if heavy:
		for side: int in [-1,1]:
			var x := side*(w+4)
			if product == "metallurgy":
				_piece(Vector3(x,22,-d+8),Vector3(5,48,5),STEEL,&"drum")
				for j in 3:
					_piece(Vector3(x,44-j*4,-d+8),Vector3(5.12,1.8,5.12),TILE,&"drum")
			else:
				_piece(Vector3(x,9,0),Vector3(1.5,1.5,2*d),GOLD)
				for z in range(-int(d)+3,int(d),12):
					_piece(Vector3(x,3.9,z),Vector3(1.2,10.2,1.2),STEEL)
	elif food:
		for z in range(-int(d)+5,int(d)-2,9):
			_piece(Vector3(w+4,9,z), Vector3(6.7,22,6.7),SILVER,&"drum")
			_piece(Vector3(w+4,21,z), Vector3(7,2,7),accent,&"cone")
	elif product == "machinery":
		for side: int in [-1,1]:
			_piece(Vector3(side*(w+3),5,0), Vector3(3.5,0.65,2*d), GOLD)
			for z in range(-int(d)+3,int(d),10):
				_piece(Vector3(side*(w+3),1.7,z), Vector3(0.7,7,0.7),STEEL)
	if product == "robotics":
		for j: int in [-1,1]:
			_piece(Vector3(j*(w+3),4,0),Vector3(4.2,9,2*d-8),BLUE)
			_piece(Vector3(j*(w+3),8.6,0),Vector3(4.5,0.45,2*d-7),GOLD)


func _growing_range(units: int, polar: bool) -> void:
	var columns := 4 if units == 24 else 3
	var rows := int(units / columns)
	var w := 12.0 * columns
	var d := 11.0 * rows
	var height := 7.2 if polar else 5.5
	_part(&"range", Vector3(0,0,d))
	_block(0,0,2*w,2*d,height if polar else 0.15, LIGHT if polar else STONE)
	if not polar:
		_glazing = SurfaceTool.new()
		_glazing.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side: int in [-1,1]:
		var x := side*w
		if not polar:
			_panel(Vector3(x,0,-d),Vector3(x,0,d),Vector3(x,height,d),Vector3(x,height,-d),Vector3.RIGHT*side)
		_piece(Vector3(x,height,0),Vector3(0.26,0.34,2*d),TEAL)
		for j in range(-int(d),int(d)+1, 4):
			_line(Vector3(x,height/2,j),Vector3(0.22,height,0.16),STEEL)
			if polar and j < d-2:
				_fixture(Vector3(x+side*0.12,5.2,j+2),Vector3(0.12,1.1,3.45))
	for i in columns*3:
		var x := -w+4+i*8
		if polar:
			if i % 3 == 1:
				_roof(x,0,24,2*d+0.6,height,4.5,Color("d3e1ec"))
				_piece(Vector3(x,height+4.55,0), Vector3(2.6,0.86,2*d),BLUE)
				for z in range(-int(d)+8,int(d),18):
					_vent(x,height+4.98,z)
			for side: int in [-1,1]:
				_fixture(Vector3(x,5.4,side*(d+0.08)), Vector3(6.35,1.05,0.18))
				_line(Vector3(x-4,3.5,side*d), Vector3(0.22,7,0.3), STEEL)
			continue
		var peak := height + 2.2
		_piece(Vector3(x,peak,0),Vector3(0.22,0.23,2*d),LIGHT)
		_piece(Vector3(x-4,height,0),Vector3(0.32,0.27,2*d),TEAL)
		for side: int in [-1,1]:
			var z := side*d
			var a := Vector3(x-4,height,z)
			var b := Vector3(x+4,height,z)
			_panel(Vector3(x-4,0,z),Vector3(x+4,0,z),b,a,Vector3.BACK*side)
			_pane(a,b,Vector3(x,peak,z),Vector3.BACK*side)
			_piece(Vector3(x-4,height/2,z),Vector3(0.24,height,0.26),LIGHT)
			var slope := Basis(Vector3.BACK,-side*atan2(2.2,4))
			_panel(Vector3(x,peak,-d),Vector3(x+side*4,height,-d),Vector3(x+side*4,height,d),Vector3(x,peak,d),slope.y)
			for j in range(-int(d),int(d)+1,4):
				_line(Vector3(x+side*2,height+1.1,j),Vector3(4.62,0.15,0.15),LIGHT,slope)
			_fixture(Vector3(x+side*2,4.0,0), Vector3(0.14,0.14,2*d-2))
		for row in rows:
			for half: int in [-1,1]:
				var z := -d+11+row*22+half*4.95
				for bed in 4:
					var at := Vector3(x+(bed-1.5)*1.84,0.73,z)
					_line(at,Vector3(1.29,1.25,8.5),CROPS[(row+bed+i)%4])
	_door(0,d,true,TEAL)
	_door(6,d,false,TEAL)
	_piece(Vector3(0,4.6,d+1),Vector3(8,0.25,2.2),STEEL)


static func prototype(kind: StringName):
	if not _library.has(kind):
		var kit = new()
		kit._build(kind)
		_library[kind] = kit
	return _library[kind]


func _build(kind: StringName) -> void:
	_main.begin(Mesh.PRIMITIVE_TRIANGLES)
	_trim.begin(Mesh.PRIMITIVE_TRIANGLES)
	match kind:
		&"glass", &"polar":
			_lights = SurfaceTool.new()
			_lights.begin(Mesh.PRIMITIVE_TRIANGLES)
			if kind == &"glass":
				_glasshouse()
			else:
				_polar_hall()
		&"nuclear", &"wind_heat", &"solar_heat": _station(kind)
		&"elevator", &"packing", &"cold_store": _food(kind)
		&"northlight", &"assembly_line": _workshops(kind)
		&"equipment_yard": _equipment_yard()
		&"short_shop":
			_production_hall(7.5, WALL, STEEL, false)
			_roof(0, -1.5, 20.25, 17.3, 7.5, 0.36, STEEL)
			for x in [-5, 5]:
				_vent(x, 7.86, -4)
		&"packing_depot":
			_production_hall(8.2, WALL, TILE)
			_roof(0, -1.5, 20.25, 17.3, 8.2, 0.42, STEEL)
		&"heavy_bay": _heavy_bay()
		&"test_rig": _test_rig()
		&"foundry": _foundry()
		&"rolling_mill": _rolling_mill()
		&"cleanroom", &"filter_bank": _precision(kind)
		&"robot_cell": _robot_cell()
		&"array": _array_rows()
		&"gantry": _lifting_yard()
		&"process": _tank_battery()
		&"exchange", &"workshop", &"high_bay", &"dispatch": _hall(kind)
		_: assert(false, "Unknown district recipe")
	_finish()


func _finish() -> void:
	for part in parts:
		var box: AABB = part.bounds
		part.footprint = Rect2(box.position.x, box.position.z, box.size.x, box.size.z)
		part.clearance = part.footprint.grow(CLEARANCE)
		bounds = bounds.merge(box)
	clearance = Rect2(bounds.position.x, bounds.position.z, bounds.size.x, bounds.size.z).grow(CLEARANCE)
	if not _paint:
		_paint = StandardMaterial3D.new()
		_paint.vertex_color_use_as_albedo = true
		_paint.vertex_color_is_srgb = true
		_paint.roughness = 0.72
	_main.set_material(_paint)
	_trim.set_material(_paint)
	shell = _main.commit()
	if _glazing:
		var glass := StandardMaterial3D.new()
		glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		glass.albedo_color = Color(0.43, 0.79, 0.82, 0.29)
		glass.roughness = 0.19
		glass.metallic_specular = 0.62
		_glazing.set_material(glass)
		_glazing.commit(shell)
		_glazing = null
	if _lights:
		lamps = _lights.commit()
		_lights = null
	detail = _trim.commit()
	solid = ConcavePolygonShape3D.new()
	solid.set_faces(shell.get_faces())
	_main = null
	_trim = null


func _part(kind: StringName, socket: Vector3) -> void:
	parts.append({"kind": kind, "socket": socket, "triangles": 0})


# Keep details out of the physics mesh. Visible structural pieces and their
# collision triangles always share one transform, including pitched roofs.
func _piece(at: Vector3, size: Vector3, paint: Color, shape := &"box", rotation := Basis.IDENTITY, trim := false) -> void:
	if not _primitives.has(shape):
		var primitive: PrimitiveMesh
		match shape:
			&"drum", &"cone":
				var drum := CylinderMesh.new()
				drum.radial_segments = 16
				drum.rings = 0
				drum.height = 1.0
				drum.bottom_radius = 0.5
				drum.top_radius = 0.05 if shape == &"cone" else 0.5
				primitive = drum
			&"gable":
				var prism := PrismMesh.new()
				prism.size = Vector3.ONE
				primitive = prism
			_: primitive = BoxMesh.new()
		_primitives[shape] = primitive.get_mesh_arrays()
	var arrays: Array = _primitives[shape]
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var surface := _trim if trim else _main
	var part: Dictionary = parts.back()
	var box: AABB = part.get("bounds", AABB(at, Vector3.ZERO))
	for j in indices:
		var point := at + rotation * (vertices[j] * size)
		box = box.expand(point)
		surface.set_normal(rotation * (normals[j] / size).normalized())
		surface.set_color(paint)
		surface.add_vertex(point)
	part.bounds = box
	if not trim:
		part.triangles += indices.size() / 3


func _line(at: Vector3, size: Vector3, paint: Color, rotation := Basis.IDENTITY) -> void:
	_piece(at, size, paint, &"box", rotation, true)


func _block(x: float, z: float, width: float, depth: float, height: float, color: Color) -> void:
	# Deep skirts until district grading. Keep entrances at the front datum.
	_piece(Vector3(x, (height - 6) / 2, z), Vector3(width, height + 6, depth), color)
	obstacles.append(Rect2(x - width / 2, z - depth / 2, width, depth))


func _roof(x: float, z: float, width: float, depth: float, y: float, rise: float, color: Color) -> void:
	_part(&"roof", Vector3(x, y, z))
	_piece(Vector3(x, y + rise / 2, z), Vector3(width, rise, depth), color, &"gable" if rise > 0.5 else &"box")
	_piece(Vector3(x, y, z), Vector3(width + 0.24, 0.24, depth + 0.24), STEEL)
	if rise > 0.5:
		_line(Vector3(x, y + rise, z), Vector3(0.22, 0.13, depth + 0.16), LIGHT)


func _door(x: float, z: float, wide: bool, band: Color) -> void:
	var w := 4.4 if wide else 1.55
	var h := 4.1 if wide else 2.45
	# Loading doors can be above a dock. Only a personnel door replaces
	# the ground reference; for a single roll-up use its own sill.
	if not wide or datum == Vector3.ZERO:
		datum = Vector3(x, 0, z + (0.45 if wide else 1.06))
	_part(&"door", Vector3(x, 0, z + 0.45))
	_piece(Vector3(x, h / 2, z + 0.065), Vector3(w + 0.36, h + 0.2, 0.16), SEAM)
	_line(Vector3(x, h / 2, z + 0.16), Vector3(w, h, 0.06), SILVER if wide else band)
	_line(Vector3(x, h + 0.23, z + 0.28), Vector3(w + 0.65, 0.16, 0.65), band)
	if wide:
		for col in 3:
			_line(Vector3(x + (col - 1) * 1.25, 2.75, z + 0.22), Vector3(1.0, 0.36, 0.05), GLASS)
		for k in 7:
			_line(Vector3(x, 0.5 + k * 0.5, z + 0.2), Vector3(w, 0.04, 0.04), STEEL)
	else:
		_line(Vector3(x, 1.65, z + 0.21), Vector3(1.05, 0.68, 0.04), GLASS)
		_line(Vector3(x + 0.48, 1.03, z + 0.25), Vector3(0.35, 0.075, 0.08), SEAM)
		_piece(Vector3(x, -1.49, z + 0.53), Vector3(w + 0.52, 3.01, 1.06), STONE)


func _vent(x: float, y: float, z: float) -> void:
	_part(&"vent", Vector3(x, y, z))
	_piece(Vector3(x, y + 0.62, z), Vector3(2.4, 1.35, 3.2), SILVER)
	_piece(Vector3(x, y + 1.48, z), Vector3(1.9, 0.45, 1.9), STEEL, &"drum")
	for j in 4:
		_line(Vector3(x, y + 0.25 + j * 0.23, z + 1.62), Vector3(1.9, 0.09, 0.08), SEAM)


func _dock(x: float, z: float, width: float) -> void:
	_part(&"dock", Vector3(x, 0, z + 3.8))
	_block(x, z + 1.6, width, 3.2, 0.85, STONE)
	_piece(Vector3(x, 4.95, z + 1.85), Vector3(width, 0.28, 3.8), STEEL)
	for side: int in [-1, 1]:
		var post := x + side * (width / 2 - 0.24)
		_piece(Vector3(post, 2.85, z + 2.85), Vector3(0.24, 4.25, 0.24), GOLD)
	for k in int(width):
		_line(Vector3(x - width / 2 + k + 0.5, 0.71, z + 3.23), Vector3(1, 0.24, 0.09), GOLD if k % 2 else SEAM)


func _hall(kind: StringName) -> void:
	var high := kind == &"high_bay"
	var low := kind == &"exchange"
	var dispatch := kind == &"dispatch"
	var h := 12.0 if high else (6.2 if low else 8.0)
	var accent := TEAL if low else (GOLD if high else TILE)
	var width := 24.0 if dispatch else 19.0
	var half := width / 2
	_part(&"hall", Vector3(0, 0, 7))
	_block(0, -2.5, width, 19, h, LIGHT if low else WALL)
	for side: int in [-1, 1]:
		var sign_x := side * (half + 0.06)
		_line(Vector3(sign_x, h - 1.53, -2.5), Vector3(0.14, 1.74, 18.9), GLASS)
		_line(Vector3(sign_x, h - 2.48, -2.5), Vector3(0.19, 0.16, 19.0), accent)
		for j in 9:
			_line(Vector3(sign_x, h / 2, -11.82 + j * 2.33), Vector3(0.24, h, 0.13), STEEL)
	for j in 5:
		var x := (j - 2.0) * width / 4.1
		if absf(x - (half - 1.8)) > 1.0 and absf(x + 3.0) > 2.6 and (not dispatch or absf(x - 3.0) > 2.6):
			_line(Vector3(x, h / 2, 7.09), Vector3(0.17, h, 0.23), STEEL)
	for j in 6:
		_line(Vector3((j - 2.5) * width / 6, h - 1.27, 7.06), Vector3(width / 6 - 0.25, 1.18, 0.14), GLASS)
	_piece(Vector3(0, h - 0.27, 7.15), Vector3(width, 0.36, 0.36), accent)
	if high:
		_roof(0, -2.5, width, 19.3, h, 2.65, STEEL)
		_piece(Vector3(0, h + 2.65, -2.5), Vector3(3.5, 1.4, 15), GLASS)
		_piece(Vector3(0, h + 3.4, -2.5), Vector3(3.9, 0.22, 15.4), SILVER)
	else:
		_roof(0, -2.5, width, 19.3, h, 0.38, BLUE if low else STEEL)
		for x in [-5.0, 5.0]:
			_vent(x, h + 0.38, -6)
			if low:
				_vent(x, h + 0.38, 1)
		for x in [-2.6, 2.6]:
			_piece(Vector3(x, h + 0.55, -2.5), Vector3(1.3, 0.43, 13), SILVER)
	_door(-3.0, 7, true, accent)
	_door(half - 1.8, 7, false, accent)
	if dispatch:
		_door(3.0, 7, true, accent)
		_dock(0, 7, 13)
	elif not low:
		_dock(-3, 7, 7)
	if high or low:
		_pipe(half + 1.4, -10, 4, 4.2)


# The cultivation platform is common to both climates. Use full-height
# transparent planes only on the outside, never between adjacent bays.
const LANES := [-8.0, 0.0, 8.0]
const EAVES := 4.4
const RIDGE := 6.6
const END := 11.0
const HALF_BAY := 4.0
const HALF_HOUSE := 12.0
const CROPS := [Color("579234"), Color("80ae37"), Color("407a42"), Color("789630")]


func _pane(a: Vector3, b: Vector3, c: Vector3, normal: Vector3) -> void:
	# Clockwise when looking in from outside. Glass belongs to the solid
	# envelope too; a ray cannot pass through a pane to the crops.
	var vertices := [a, b, c] if (b - a).cross(c - a).dot(normal) < 0 else [a, c, b]
	for p: Vector3 in vertices:
		_glazing.set_normal(normal)
		_glazing.add_vertex(p)


func _panel(a: Vector3, b: Vector3, c: Vector3, d: Vector3, normal: Vector3) -> void:
	_pane(a, b, c, normal)
	_pane(a, c, d, normal)


func _fixture(at: Vector3, size: Vector3) -> void:
	# One light mesh per assembly, instanced across a district. No per-bay
	# shadow lights or new physics objects for the glowing diffuser strips.
	var saved := _trim
	_trim = _lights
	_line(at, size, Color.WHITE)
	_trim = saved


func _planting(lane: float) -> void:
	for row in 4:
		var x := lane + (row - 1.5) * 1.84
		var index := (row + int(lane / 8) + 4) % CROPS.size()
		var foliage: Color = CROPS[index]
		var top := 0.92 + index * 0.13
		# Two benches, with a cross aisle and a clear entrance at the front.
		for side: int in [-1, 1]:
			var z := side * 4.95 - 0.45
			_line(Vector3(x, 0.39, z), Vector3(1.43, 0.62, 8.6), STEEL)
			_line(Vector3(x, 0.70, z), Vector3(1.48, 0.13, 8.64), SILVER)
			_line(Vector3(x, (top + 0.76) / 2, z), Vector3(1.29, top - 0.76, 8.5), foliage.darkened(0.21))
			for plant in 10:
				var stem := z + (plant - 4.5) * 0.84
				var tilt := 0.17 if (plant + row) % 2 else -0.17
				_line(Vector3(x, top, stem), Vector3(1.22, 0.47, 0.74), foliage, Basis(Vector3.BACK, tilt))
				_line(Vector3(x, top + 0.23, stem), Vector3(0.85, 0.27, 0.65), foliage.lightened(0.09), Basis(Vector3.RIGHT, tilt))


func _glasshouse() -> void:
	_glazing = SurfaceTool.new()
	_glazing.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pitch := atan2(RIDGE - EAVES, HALF_BAY)
	var rafter := Vector2(HALF_BAY, RIDGE - EAVES).length()
	for lane: float in LANES:
		_part(&"bay", Vector3(lane, 0, END))
		_block(lane, 0, 8, 22, 0.12, STONE)
		_planting(lane)
		for s: int in [-1, 1]:
			var z := s * END
			var a := Vector3(lane - HALF_BAY, EAVES, z)
			var b := Vector3(lane + HALF_BAY, EAVES, z)
			_panel(Vector3(a.x, 0.12, z), Vector3(b.x, 0.12, z), b, a, Vector3.BACK * s)
			_pane(a, b, Vector3(lane, RIDGE, z), Vector3.BACK * s)
			_piece(Vector3(lane, 0.29, z), Vector3(8, 0.39, 0.16), STEEL)
			_piece(Vector3(lane, EAVES, z), Vector3(8, 0.15, 0.2), LIGHT)
			for k in range(-1, 2):
				var height := RIDGE - absf(k) * (RIDGE - EAVES) / 2
				_line(Vector3(lane + 2 * k, height / 2, z), Vector3(0.09, height, 0.13), LIGHT)
			_line(Vector3(lane, 2.85, z), Vector3(8, 0.085, 0.13), LIGHT)
		_part(&"roof", Vector3(lane, EAVES, 0))
		_piece(Vector3(lane, RIDGE, 0), Vector3(0.20, 0.17, 22.3), LIGHT)
		for s: int in [-1, 1]:
			var x := lane + s * HALF_BAY
			var slope := Basis(Vector3.BACK, -s * pitch)
			_panel(Vector3(lane, RIDGE, -END), Vector3(x, EAVES, -END),
				Vector3(x, EAVES, END), Vector3(lane, RIDGE, END), slope.y)
			for k in 11:
				_line(Vector3(lane + s * 2, (RIDGE + EAVES) / 2, k * 2.2 - END),
					Vector3(rafter, 0.115, 0.11), LIGHT, slope)
			_line(Vector3(lane + s * 2, (RIDGE + EAVES) / 2, 0), Vector3(0.085, 0.1, 22), LIGHT, slope)
			_fixture(Vector3(lane + s * 1.95, 3.5, 0), Vector3(0.12, 0.085, 19.8))
	for x: float in [-12.0, -4.0, 4.0, 12.0]:
		_piece(Vector3(x, EAVES, 0), Vector3(0.24, 0.22, 22.35), TEAL)
		for k in 6:
			_piece(Vector3(x, EAVES / 2, k * 4.4 - END), Vector3(0.14, EAVES, 0.14), LIGHT)
		if absf(x) == HALF_HOUSE:
			_panel(Vector3(x, 0.12, -END), Vector3(x, 0.12, END), Vector3(x, EAVES, END),
				Vector3(x, EAVES, -END), Vector3.RIGHT * signf(x))
			_piece(Vector3(x, 0.29, 0), Vector3(0.16, 0.39, 22), STEEL)
			_line(Vector3(x, 2.85, 0), Vector3(0.12, 0.085, 22), LIGHT)
			for k in 5:
				_line(Vector3(x, EAVES / 2, k * 4.4 - 8.8), Vector3(0.095, EAVES, 0.095), LIGHT)
	_door(0, END, false, TEAL)
	_piece(Vector3(0, 2.91, 11.62), Vector3(3.3, 0.16, 1.5), TEAL)


func _polar_hall() -> void:
	# One weather envelope: no ice-catching valleys between adjacent bays.
	var eave := 6.4
	var rise := 4.8
	var roof_angle := atan2(rise, HALF_HOUSE)
	var run := Vector2(HALF_HOUSE, rise).length()
	_part(&"bay", Vector3(0, 0, END))
	_block(0, 0, HALF_HOUSE * 2, END * 2, eave, Color("a4b5ba"))
	_piece(Vector3(0, 0.58, 0), Vector3(24.18, 1.3, 22.18), STEEL)
	_piece(Vector3(0, 5.9, 0), Vector3(24.16, 0.55, 22.16), TEAL)
	for side: int in [-1, 1]:
		var x := side * HALF_HOUSE
		var z := side * END
		for k in 11:
			_line(Vector3(x, 3.4, -10 + k * 2), Vector3(0.15, 5.8, 0.08), STEEL)
		for k in 9:
			_line(Vector3(-12 + k * 3, 3.4, z), Vector3(0.13, 5.8, 0.18), STEEL)
		# Insulated strips of grow-room light, not a transparent roof.
		for k in 5:
			var at := Vector3(x, 4.64, k * 4.0 - 8)
			_line(at, Vector3(0.21, 1.29, 3.58), SEAM)
			_fixture(at + Vector3.RIGHT * side * 0.12, Vector3(0.06, 0.9, 3.12))
			_line(at + Vector3.RIGHT * side * 0.16, Vector3(0.07, 1.03, 0.09), STEEL)
		for k in [-1, 1]:
			var at := Vector3(k * 8, 4.6, z)
			_line(at, Vector3(5.55, 1.3, 0.22), SEAM)
			_fixture(at + Vector3.BACK * side * 0.13, Vector3(5.1, 0.87, 0.06))
			for bar in [-1, 1]:
				_line(at + Vector3(bar * 0.85, 0, side * 0.18), Vector3(0.08, 1.0, 0.09), STEEL)
	_roof(0, 0, 24, 22.2, eave, rise, BLUE)
	for side: int in [-1, 1]:
		var slope := Basis(Vector3.BACK, -side * roof_angle)
		var mid := Vector3(side * 6, eave + rise / 2 + 0.06, 0)
		_piece(mid, Vector3(run + 0.78, 0.24, 22.86), Color("e2edf1"), &"box", slope)
		for k in 12:
			_line(mid + Vector3(0, 0.14, k * 2 - 11), Vector3(run + 0.72, 0.11, 0.095), SILVER, slope)
		_piece(Vector3(side * 12.36, eave - 0.13, 0), Vector3(0.24, 0.46, 22.92), TEAL)
	# Raised ridge plinth and louvred extraction fans stand clear of snow.
	_piece(Vector3(0, 11.1, 0), Vector3(3.2, 1.3, 18), STEEL)
	for z in [-6.0, 0.0, 6.0]:
		_vent(0, 11.75, z)
	_pipe(13, -10, 9, 2.8)
	_door(0, END, true, GOLD)
	_door(-5.4, END, false, TEAL)
	_piece(Vector3(0, 4.73, 11.8), Vector3(6.3, 0.31, 1.88), STEEL)
	_fixture(Vector3(0, 4.52, 12.32), Vector3(4.2, 0.12, 0.17))
	for side: int in [-1, 1]:
		_piece(Vector3(side * 2.61, 2.3, 11.28), Vector3(0.39, 4.6, 0.6), GOLD)
		for k in 3:
			_line(Vector3(side * 2.61, 0.4 + k * 0.55, 11.59), Vector3(0.4, 0.21, 0.05), SEAM)


func _pipe(x: float, start: float, stop: float, y: float) -> void:
	_part(&"pipe", Vector3(x, y, start))
	_piece(Vector3(x, y, (start + stop) / 2), Vector3(0.62, stop - start, 0.62), SILVER, &"drum", Basis(Vector3.RIGHT, PI / 2))
	for z in [start, stop]:
		_piece(Vector3(x, (y - 6) / 2, z), Vector3(0.64, y + 6, 0.64), SILVER, &"drum")
		_piece(Vector3(x, y, z), Vector3(0.79, 0.79, 0.79), TEAL)
		obstacles.append(Rect2(x - 0.36, z - 0.36, 0.72, 0.72))
		_line(Vector3(x, y - 0.84, z), Vector3(0.77, 0.23, 0.77), GOLD)


func _tank_battery() -> void:
	for x in [-7.8, 0, 7.8]:
		var h := 12.6 if x == 0 else 9.4
		_part(&"tank", Vector3(x, 1, 1.2))
		_piece(Vector3(x, (h - 6) / 2, -3), Vector3(6.8, h + 6, 6.8), SILVER, &"drum")
		obstacles.append(Rect2(x - 3.4, -6.4, 6.8, 6.8))
		_piece(Vector3(x, h - 1.7, -3), Vector3(6.94, 1.02, 6.94), TEAL, &"drum")
		_piece(Vector3(x, h, -3), Vector3(7.03, 0.28, 7.03), LIGHT, &"drum")
		_piece(Vector3(x, h + 0.44, -3), Vector3(1.6, 0.7, 1.6), STEEL, &"drum")
		for j in 12:
			_line(Vector3(x, 1.0 + j * 0.71, 0.58), Vector3(0.86, 0.08, 0.16), GOLD)
		for side: int in [-1, 1]:
			_line(Vector3(x + side * 0.4, h / 2, 0.55), Vector3(0.09, h, 0.13), STEEL)
	_pipe(-10, 1.6, 10, 3.1)
	_pipe(10, 1.6, 10, 3.1)
	_part(&"storage", Vector3(0, 0, 10))
	_block(0, 7, 12, 6, 4, WALL)
	_roof(0, 7, 12, 6.1, 4, 0.38, TEAL)
	_door(0, 10, false, TEAL)


func _lifting_yard() -> void:
	_part(&"crane", Vector3(0, 0, 8))
	for side: int in [-1, 1]:
		var x := side * 10.6
		_block(x, -1, 1.4, 19, 0.45, STEEL)
		for z in [-5, 2]:
			_piece(Vector3(x, 6.5, z), Vector3(0.95, 12.5, 0.95), GOLD)
			_piece(Vector3(x, 1.1, z), Vector3(1.2, 1.6, 2.0), STEEL)
		_piece(Vector3(x, 12.4, -1.5), Vector3(1.5, 1.0, 10.3), GOLD)
		_piece(Vector3(0, 13.5, side * 1.4 - 1.5), Vector3(25, 1.45, 1.05), GOLD)
		for z in [-5, 2]:
			_line(Vector3(x, 7, (z - 1.5) / 2), Vector3(0.19, 11.6, 0.22), STEEL, Basis(Vector3.RIGHT, -signf(z + 1.5) * 0.311))
	_piece(Vector3(-3, 14.7, -1.5), Vector3(4, 1.3, 4.8), STEEL)
	_piece(Vector3(-3, 13.55, 1.6), Vector3(2.1, 2.7, 1.8), GOLD)
	_line(Vector3(-3, 13.7, 2.52), Vector3(1.9, 1.4, 0.1), GLASS)
	for x in [-4, -2]:
		_piece(Vector3(x, 10.7, -1.5), Vector3(0.1, 6.8, 0.1), SEAM)
	_piece(Vector3(-3, 7.3, -1.5), Vector3(3.8, 0.68, 1.4), GOLD)
	for row in 2:
		var z := -9.0 + row * 13.5
		for col in 2:
			var x := -4.5 + col * 8.6
			_part(&"storage", Vector3(x, 0, z + 2.2))
			_block(x, z, 7.5, 3, 0.24, STONE)
			for layer in 1 + ((row + col) % 2):
				var y := 1.57 + layer * 2.68
				_piece(Vector3(x, y, z), Vector3(7.2, 2.64, 2.8), [BLUE, TILE, TEAL][(row + col + layer) % 3])
				for rib in 10:
					_line(Vector3(x - 3.25 + rib * 0.72, y, z + 1.42), Vector3(0.1, 2.54, 0.09), STEEL)


## Compact utility stations, front towards the booked access lane. All fit
## the smallest existing power bench, including the agricultural fallback.
func _station(kind: StringName) -> void:
	var nuclear := kind == &"nuclear"
	var accent := GOLD if nuclear else TEAL
	_part(&"exchange", Vector3(0, 0, 9))
	_block(0, 4.8, 18, 8, 6.4, LIGHT)
	_roof(0, 4.8, 18.2, 8.3, 6.4, 0.38, STEEL)
	_piece(Vector3(0, 5.6, 8.91), Vector3(18, 0.48, 0.3), accent)
	for k in 4:
		_line(Vector3(3.4 + k * 1.42, 3.35, 8.87), Vector3(1.28, 1.82, 0.18), GLASS)
	for x in [-6.0, 6.0]:
		_vent(x, 6.78, 4.8)
	_door(-4, 8.8, true, accent)
	_door(0, 8.8, false, TEAL)
	_pipe(10.1, -6, 8, 3.9)
	_part(&"accumulator", Vector3(-9, 0, -1))
	for x in [-8.0, -4.0]:
		_piece(Vector3(x, 3.5, -5), Vector3(3.6, 11, 3.6), SILVER, &"drum")
		_piece(Vector3(x, 8.1, -5), Vector3(3.72, 0.68, 3.72), accent, &"drum")
		_piece(Vector3(x, 9.15, -5), Vector3(3.74, 0.28, 3.74), STEEL, &"drum")
		obstacles.append(Rect2(x - 1.8, -6.8, 3.6, 3.6))
	_part(kind, Vector3(4, 0, 0))
	if nuclear:
		# Game landmark: cylindrical powerhouse with a white segmented crown.
		_piece(Vector3(4, 5, -5), Vector3(10, 14, 10), LIGHT, &"drum")
		obstacles.append(Rect2(-1, -10, 10, 10))
		for k in 5:
			var width := 10.0 - 0.31 * k * k
			_piece(Vector3(4, 12.3 + 0.62 * k, -5), Vector3(width, 0.65, width), SILVER, &"drum")
		for y in [2.7, 10.9]:
			_piece(Vector3(4, y, -5), Vector3(10.18, 0.8, 10.18), GOLD, &"drum")
		_piece(Vector3(4, 11.65, -5), Vector3(10.22, 0.32, 10.22), STEEL, &"drum")
	elif kind == &"wind_heat":
		_piece(Vector3(1, 12, -6), Vector3(1.35, 27, 1.35), LIGHT, &"drum")
		obstacles.append(Rect2(0.25, -6.75, 1.5, 1.5))
		_piece(Vector3(1, 25, -5.3), Vector3(2, 2, 4), STEEL)
		for k in 3:
			var turn := Basis(Vector3.BACK, TAU * k / 3)
			var hub := Vector3(1, 25, -3.1)
			_piece(hub + turn.y * 5.2, Vector3(0.76, 10.4, 0.36), LIGHT, &"box", turn)
			_piece(hub + turn.y * 9.6, Vector3(0.8, 0.82, 0.4), TILE, &"box", turn)
	else:
		for z in [-8.0, -4.0]:
			_block(4, z, 8.8, 2, 1.4, STEEL)
			_piece(Vector3(4, 2, z), Vector3(10, 0.24, 3.8), Color("213d64"), &"box", Basis(Vector3.RIGHT, 0.32))
			for j in 5:
				_line(Vector3(j * 2, 2.14, z), Vector3(0.06, 0.06, 3.8), SILVER, Basis(Vector3.RIGHT, 0.32))


# I3-I6 share the minimum factory platform envelope, including the dock.
# Front is +Z. The service socket is outside the apron, not inside a door.
func _production_hall(h: float, wall: Color, fascia: Color, loading := true) -> void:
	_part(&"hall", Vector3(0, 0, 7))
	_block(0, -1.5, 20, 17, h, wall)
	_piece(Vector3(0, h - 0.45, -1.5), Vector3(20.22, 0.7, 17.24), fascia)
	for side: int in [-1, 1]:
		for k in 7:
			_line(Vector3(side * 10.05, h / 2, -9.85 + k * 2.77), Vector3(0.15, h, 0.14), STEEL)
		_line(Vector3(side * 10.06, h - 1.65, -1.5), Vector3(0.09, 1.05, 16.8), GLASS)
	for k in 5:
		_line(Vector3(-8 + k * 4, h - 1.6, 7.05), Vector3(3.66, 1, 0.11), GLASS)
	_door(-4, 7, true, fascia)
	_door(7.6, 7, false, fascia)
	if loading:
		_door(2, 7, true, fascia)
		_dock(-1, 7, 12)


func _beam(a: Vector3, b: Vector3, width: float, depth: float, paint: Color) -> void:
	var axis := b - a
	var up := Vector3.RIGHT if absf(axis.normalized().y) > 0.99 else Vector3.UP
	_piece((a + b) / 2, Vector3(width, depth, axis.length()), paint, &"box", Basis.looking_at(axis, up))


func _food(kind: StringName) -> void:
	var sage := Color("447b50")
	if kind != &"elevator":
		var cold := kind == &"cold_store"
		var h := 9.5 if cold else 7.8
		_production_hall(h, Color("cedbdc") if cold else Color("efe1be"), BLUE if cold else sage)
		if cold:
			_roof(0, -1.5, 20.25, 17.4, h, 0.32, Color("dce6ea"))
			for x in [-6, 0, 6]:
				_vent(x, h + 0.32, -4)
				_vent(x, h + 0.32, 1)
		else:
			for x in [-5, 5]:
				_roof(x, -1.5, 10, 17.4, h, 2.2, sage)
				_piece(Vector3(x, h + 2.2, -1.5), Vector3(1.65, 0.4, 13.8), LIGHT)
		return
	_part(&"silos", Vector3(0, 0, 1))
	for x in [-6.4, 0.0, 6.4]:
		var h := 18.0 if x == 0 else 15.2
		var base := Vector3(x, h, -5)
		_piece(Vector3(x, (h - 3) / 2, -5), Vector3(5.9, h + 3, 5.9), Color("d1cab0"), &"drum")
		obstacles.append(Rect2(x - 3, -8, 6, 6))
		_piece(base - Vector3.UP, Vector3(6.05, 1.05, 6.05), sage, &"drum")
		_piece(base + Vector3.UP * 0.9, Vector3(6.2, 1.8, 6.2), SILVER, &"cone")
		for j in 5:
			_line(Vector3(x, 2.2 + 2.45 * j, -1.99), Vector3(1.1, 0.13, 0.12), STEEL)
		_piece(Vector3(x, (21 + h) / 2, -5), Vector3(0.72, 21 - h, 0.72), STEEL)
	_part(&"conveyor", Vector3(0, 6.6, 4))
	_piece(Vector3(0, 21, -5), Vector3(15, 1.15, 1.6), sage)
	_piece(Vector3(0, 21.65, -5), Vector3(15.2, 0.2, 1.85), LIGHT)
	_block(0, -0.4, 2.7, 2.65, 22.1, STEEL)
	_piece(Vector3(0, 21.5, -2.8), Vector3(3.4, 2.3, 6.8), sage)
	_beam(Vector3(0, 15, 0.7), Vector3(0, 5, 6), 1.7, 1.4, GOLD)
	_block(0, 5, 17, 6, 5.4, LIGHT)
	_roof(0, 5, 17.3, 6.3, 5.4, 0.35, sage)
	_door(-4, 8, true, sage)
	_door(5, 8, false, sage)


func _workshops(kind: StringName) -> void:
	var line := kind == &"assembly_line"
	var h := 10.6 if line else 7.4
	_production_hall(h, Color("adb5ac"), GOLD if line else TILE, not line)
	if line:
		_roof(0, -1.5, 20.3, 17.3, h, 2.4, Color("37634c"))
		_piece(Vector3(0, h + 2.4, -1.5), Vector3(3.2, 1.2, 14), GLASS)
		_piece(Vector3(0, h + 3.1, -1.5), Vector3(3.5, 0.23, 14.3), SILVER)
		_part(&"rollers", Vector3(-4, 0, 11))
		_block(-4, 9, 4, 4, 0.43, STEEL)
		for j in 8:
			_piece(Vector3(-4, 0.61, 7.42 + j * 0.47), Vector3(0.38, 3.7, 0.38), SILVER, &"drum", Basis(Vector3.BACK, PI / 2))
		for x in [-6, -2]:
			_piece(Vector3(x, 0.68, 9), Vector3(0.19, 0.58, 4.12), GOLD)
	else:
		_part(&"north_lights", Vector3(0, h, 0))
		for j in 4:
			var x := -7.5 + 5 * j
			_piece(Vector3(x, h + 1.0, -1.5), Vector3(5.42, 0.24, 17.48), TILE,
				&"box", Basis(Vector3.BACK, atan2(2, 5)))
			_piece(Vector3(x + 2.4, h + 0.98, -1.5), Vector3(0.18, 1.96, 17.4), GLASS)
			_piece(Vector3(x + 2.4, h + 2.07, -1.5), Vector3(0.32, 0.18, 17.48), LIGHT)
			for z in [-10.0, 7.0]:
				for k in 5:
					var height := 0.25 + k * 0.4
					_line(Vector3(x - 2 + k, h + height / 2, z), Vector3(1.02, height, 0.16), STEEL)


func _equipment_yard() -> void:
	_part(&"tool_shed", Vector3(0, 0, -4))
	_block(0, -7, 19, 6, 5.5, WALL)
	_roof(0, -7, 19.3, 6.2, 5.5, 1.7, Color("37634c"))
	_door(-5, -4, true, GOLD)
	_door(5, -4, true, GOLD)
	_door(0, -4, false, TEAL)
	_part(&"test_apron", Vector3(0, 0, 10.5))
	_piece(Vector3(0, -0.18, 3.2), Vector3(20, 0.36, 14.4), STONE)
	for stripe in [-9, -3, 3, 9]:
		_line(Vector3(stripe, 0.013, 4), Vector3(0.14, 0.025, 11), LIGHT)
	for x: float in [-6.0, 0.0, 6.0]:
		_part(&"tractor", Vector3(x, 0, 9.6))
		var finish := Color("588333") if x != 0 else Color("ba492b")
		obstacles.append(Rect2(x - 1.8, 0.1, 3.6, 6.3))
		_piece(Vector3(x, 1.18, 3.1), Vector3(2.2, 1.12, 5.5), finish)
		_piece(Vector3(x, 2.54, 1.96), Vector3(2.27, 1.8, 2.4), GLASS)
		_piece(Vector3(x, 3.53, 1.96), Vector3(2.69, 0.23, 2.82), finish)
		_piece(Vector3(x, 1.35, 5.9), Vector3(1.9, 0.94, 0.26), SEAM)
		for side: int in [-1, 1]:
			for z in [0.8, 3.12]:
				_line(Vector3(x + side * 1.1, 2.55, z), Vector3(0.13, 1.8, 0.14), STEEL)
			for axle in 2:
				var r := 1.17 if axle == 0 else 0.82
				var wheel := Vector3(x + side * 1.36, r, 1.75 + axle * 3.15)
				var turn := Basis(Vector3.BACK, PI / 2)
				_piece(wheel, Vector3(2 * r, 0.82, 2 * r), SEAM, &"drum", turn)
				_piece(wheel + Vector3.RIGHT * side * 0.43, Vector3(r, 0.11, r), GOLD, &"drum", turn)
		_part(&"cultivator", Vector3(x, 0, 9.6))
		_block(x, 8, 4.8, 1.55, 0.52, GOLD)
		for j in 7:
			_line(Vector3(x - 2.1 + j * 0.7, 0.61, 8), Vector3(0.18, 0.23, 2.25), SEAM)


func _heavy_bay() -> void:
	_production_hall(16.5, BLUE, GOLD, false)
	_roof(0, -1.5, 20.4, 17.45, 16.5, 2.3, STEEL)
	_piece(Vector3(0, 18.85, -1.5), Vector3(4.8, 1.7, 14), GLASS)
	_piece(Vector3(0, 19.8, -1.5), Vector3(5.1, 0.3, 14.4), GOLD)
	_part(&"heavy_portal", Vector3(-2, 0, 8.5))
	_piece(Vector3(-2, 6.35, 7.4), Vector3(11.2, 12.7, 0.36), SEAM)
	for side: int in [-1, 1]:
		_piece(Vector3(-2 + side * 5.42, 6.55, 7.65), Vector3(0.46, 13.1, 0.55), GOLD)
		for j in 5:
			_line(Vector3(-2 + side * 2.55, 1.25 + j * 2.46, 7.61), Vector3(4.98, 2.31, 0.09), SILVER)
		for j in 4:
			var z := -9 + j * 4.8
			_piece(Vector3(side * 10.25, 8.3, z), Vector3(0.55, 16.6, 0.68), STEEL)
	_piece(Vector3(-2, 13.22, 7.9), Vector3(11.65, 0.55, 1.9), GOLD)
	obstacles.append(Rect2(-7.7, 7, 11.4, 0.95))


func _test_rig() -> void:
	_part(&"test_stand", Vector3(0, 0, 10.5))
	_piece(Vector3(0, -0.2, 0), Vector3(20.8, 0.4, 21.6), STONE)
	for side: int in [-1, 1]:
		_block(side * 6.7, 0, 1.5, 16, 1.15, SEAM)
		_piece(Vector3(side * 6.7, 1.2, 0), Vector3(1.7, 0.24, 16.2), GOLD)
		for z in [-6, 6]:
			_piece(Vector3(side * 6.7, 5.4, z), Vector3(1.1, 9, 1.1), GOLD)
			if side > 0:
				_piece(Vector3(0, 10, z), Vector3(15.3, 1.5, 1.55), GOLD)
			_beam(Vector3(side * 6.7, 7, z), Vector3(side * 3.7, 9.7, z), 0.52, 0.52, STEEL)
		_piece(Vector3(side * 1.8, 10.75, 0), Vector3(0.65, 0.65, 14), STEEL)
	_block(0, 0, 9.4, 8.4, 0.75, STEEL)
	for side: int in [-1, 1]:
		for j in 8:
			_piece(Vector3(side * 3.42, 1.9, -3.45 + j * 0.98), Vector3(2.1, 2.4, 0.87), SEAM)
	_piece(Vector3(0, 3.18, 0), Vector3(6.8, 1.85, 6.5), GOLD)
	_piece(Vector3(-1.9, 5.15, 1.4), Vector3(2.35, 2.4, 2.65), GLASS)
	_piece(Vector3(-1.9, 6.45, 1.4), Vector3(2.6, 0.23, 2.9), GOLD)
	for j in 7:
		_line(Vector3(1.2 + j * 0.27, 3.27, 3.29), Vector3(0.12, 1.12, 0.08), STEEL)
		_line(Vector3(1.5 + j * 0.27, 4.14, 0), Vector3(0.15, 0.09, 4.2), STEEL)


func _foundry() -> void:
	_part(&"furnace", Vector3(0, 0, 0))
	var iron := Color("643e35")
	_piece(Vector3(-3.8, 7, -4.6), Vector3(9.4, 18, 9.4), iron, &"drum")
	obstacles.append(Rect2(-8.5, -9.3, 9.4, 9.4))
	_piece(Vector3(-3.8, 18.1, -4.6), Vector3(9.4, 4.3, 9.4), TILE, &"cone")
	for y in [3, 8, 13, 16]:
		_piece(Vector3(-3.8, y, -4.6), Vector3(10.2, 0.47, 10.2), STEEL, &"drum")
		_line(Vector3(-3.8, y + 0.34, 0.4), Vector3(3.6, 0.36, 0.16), GOLD)
	for j in 2:
		var x := 3.8 + 4.1 * j
		var h := 25.0 + j * 4
		_piece(Vector3(x, h / 2 - 1, -5), Vector3(2.64, h + 2, 2.64), STEEL, &"drum")
		obstacles.append(Rect2(x - 1.35, -6.35, 2.7, 2.7))
		for k in 3:
			_piece(Vector3(x, h - 1 - k * 3, -5), Vector3(2.73, 1.35, 2.73), TILE, &"drum")
		_piece(Vector3(x, h, -5), Vector3(2.83, 0.31, 2.83), SEAM, &"drum")
		_beam(Vector3(x, 11, -5), Vector3(x, 11, 3), 1.38, 1.38, SILVER)
		_beam(Vector3(x, 11, 3), Vector3(x, 5, 3), 1.38, 1.38, SILVER)
	_part(&"ore_feed", Vector3(-5, 0, 10))
	_block(0, 5.7, 19, 7.2, 6.3, iron)
	_roof(0, 5.7, 19.1, 7.4, 6.3, 0.36, STEEL)
	_door(3, 9.3, true, TILE)
	_door(7.3, 9.3, false, GOLD)
	_beam(Vector3(-3.8, 20.2, -4.6), Vector3(-6, 6.5, 7.5), 2.8, 1.2, SEAM)
	for side: int in [-1, 1]:
		_beam(Vector3(-3.8 + side * 1.4, 20.85, -4.6), Vector3(-6 + side * 1.4, 7.15, 7.5), 0.24, 0.31, GOLD)


func _rolling_mill() -> void:
	_production_hall(9, Color("85665d"), TILE, false)
	_roof(0, -1.5, 20.15, 17.3, 9, 1.96, Color("683b34"))
	for x in [-6.0, 6.0]:
		for z in [-6.0, 1.0]:
			_piece(Vector3(x, 10.65, z), Vector3(3.1, 2.15, 3.1), STEEL, &"drum")
			_piece(Vector3(x, 11.8, z), Vector3(3.48, 0.32, 3.48), SILVER, &"drum")
	_part(&"steel_coils", Vector3(4, 0, 11))
	_block(2.2, 9.2, 8.6, 3.1, 0.27, STEEL)
	for j in 3:
		var x := -0.5 + j * 2.65
		_piece(Vector3(x, 1.72, 9.28), Vector3(2.9, 2.2, 2.9), SILVER, &"drum", Basis(Vector3.BACK, PI / 2))
		_line(Vector3(x, 3.18, 9.28), Vector3(0.17, 0.12, 1.1), GOLD)


# Clean production groups use continuous ribbon glazing, sealed roofs and
# service galleries rather than the open cranes of the heavy industries.
func _precision(kind: StringName) -> void:
	var filtered := kind == &"cleanroom"
	var h := 8.5 if filtered else 6.8
	var accent := Color("238e9f") if filtered else BLUE
	_production_hall(h, Color("d9e1df"), accent, not filtered)
	_roof(0, -1.5, 20.3, 17.3, h, 0.38, LIGHT)
	_piece(Vector3(0, h - 1.6, 7.14), Vector3(19.96, 1.21, 0.15), GLASS)
	for k in 12:
		_line(Vector3(-9.35 + k * 1.7, h - 1.6, 7.23), Vector3(0.066, 1.2, 0.07), SILVER)
	_part(&"air_gallery", Vector3(0, h + 0.38, 0))
	_piece(Vector3(0, h + 1.35, -1.5), Vector3(2.8, 2.1, 15.2), accent)
	_piece(Vector3(0, h + 2.46, -1.5), Vector3(3.1, 0.19, 15.5), LIGHT)
	for side: int in [-1, 1]:
		for k in 3:
			var z := -6.7 + 5.15 * k
			_piece(Vector3(side * 3.1, h + 1.21, z), Vector3(3.6, 0.94, 1.25), SILVER)
			if filtered:
				_vent(side * 5.9, h + 0.38, z)
			else:
				_piece(Vector3(side * 6.1, h + 0.79, z), Vector3(4, 0.84, 2.8), BLUE)
				for j in 5:
					_line(Vector3(side * 6.1, h + 1.26, z - 1 + j * 0.5), Vector3(3.62, 0.12, 0.23), SILVER)
	if filtered:
		_part(&"airlock", Vector3(3, 0, 10.8))
		_block(3, 8.5, 4.5, 3, 3.55, accent)
		_piece(Vector3(3, 3.65, 8.52), Vector3(4.86, 0.22, 3.4), LIGHT)
		_piece(Vector3(3, 1.34, 10.06), Vector3(2.7, 2.75, 0.15), GLASS)
		_line(Vector3(3, 1.38, 10.16), Vector3(0.11, 2.77, 0.07), LIGHT)


func _robot_arm(side: int, z: float) -> void:
	var orange := Color("f27a22")
	var base := Vector3(side * 5.7, 0, z)
	var shoulder := base + Vector3.UP * 2.55
	var elbow := Vector3(side * 7.55, 8.8 if side == 1 else 7.65, z)
	var wrist := Vector3(side * 0.55, 5.35 if side == 1 else 4.55, z)
	_part(&"manipulator", base + Vector3.BACK * 2.3)
	_piece(base + Vector3.UP * 0.61, Vector3(3.68, 1.28, 3.68), STEEL, &"drum")
	_piece(base + Vector3.UP * 1.65, Vector3(2.95, 0.98, 2.95), orange, &"drum")
	_beam(shoulder, elbow, 1.48, 1.67, orange)
	_beam(elbow, wrist, 1.21, 1.4, orange)
	for joint: Vector3 in [shoulder, elbow, wrist]:
		var diameter := 1.52 if joint == wrist else 2.24
		var axle := Basis(Vector3.RIGHT, PI / 2)
		_piece(joint, Vector3(diameter, 1.88, diameter), SEAM, &"drum", axle)
		_piece(joint + Vector3.BACK * 0.96, Vector3(diameter * 0.68, 0.16, diameter * 0.68), SILVER, &"drum", axle)
		_line(joint + Vector3.BACK * 1.06, Vector3(0.4, 0.4, 0.06), orange)
	var tool := Vector3(wrist.x, 3.27, z)
	_beam(wrist, tool, 0.62, 0.62, STEEL)
	_piece(tool, Vector3(2.4, 0.41, 1.2), orange)
	for finger in [-1, 1]:
		_piece(tool + Vector3(finger * 1.07, -0.62, 0), Vector3(0.22, 1.12, 1.12), SEAM)


func _robot_cell() -> void:
	_part(&"transfer_cell", Vector3(0, 0, 10.9))
	_block(0, -7.5, 19.8, 5.4, 6.4, Color("cbd5de"))
	_roof(0, -7.5, 20, 5.6, 6.4, 0.38, BLUE)
	_piece(Vector3(0, 2.3, -4.73), Vector3(5.5, 4.7, 0.2), SEAM)
	_piece(Vector3(0, 4.85, -4.68), Vector3(5.9, 0.33, 0.37), GOLD)
	_door(-7.8, -4.8, false, BLUE)
	_piece(Vector3(0, -0.22, 2.8), Vector3(20, 0.44, 15.2), STONE)
	_part(&"pallet_line", Vector3(0, 0, 11))
	_block(0, 2.64, 3.24, 14.85, 1.07, STEEL)
	for j in 22:
		_piece(Vector3(0, 1.18, -4.26 + j * 0.66), Vector3(0.37, 3.12, 0.37), SILVER, &"drum", Basis(Vector3.BACK, PI / 2))
	for j in 3:
		_piece(Vector3(0, 1.78, -1.45 + j * 4.8), Vector3(1.86, 0.82, 1.96), BLUE)
		_line(Vector3(0, 2.2, -1.45 + j * 4.8), Vector3(1.68, 0.07, 1.77), LIGHT)
	for side: int in [-1, 1]:
		_robot_arm(side, 2.2 + 2.4 * side)
		# A fenced equipment zone keeps the pedestrian route outside the arms.
		obstacles.append(Rect2(1.6 if side > 0 else -9.3, -2.65, 7.7, 11.85))
		for x in [2.0, 5.6, 9.2]:
			_piece(Vector3(side * x, 0.87, 9), Vector3(0.17, 1.83, 0.19), GOLD)
		for h in [0.64, 1.63]:
			_piece(Vector3(side * 5.6, h, 9), Vector3(7.38, 0.15, 0.16), GOLD)
			_piece(Vector3(side * 9.2, h, 3.2), Vector3(0.17, 0.15, 11.6), GOLD)
		for z in [-2.6, 1.3, 5.2]:
			_piece(Vector3(side * 9.2, 0.87, z), Vector3(0.17, 1.83, 0.19), GOLD)


func _array_rows() -> void:
	for z in [-9, -3, 3, 9]:
		_part(&"solar_rack", Vector3(0, 0, z + 2.8))
		var tilt := Basis(Vector3.RIGHT, 0.32)
		_piece(Vector3(0, 2.45, z), Vector3(23, 0.3, 4.7), Color("234263"), &"box", tilt)
		for side: int in [-1, 1]:
			_block(side * 8, z, 0.34, 0.4, 2.4, STEEL)
		for x in 11:
			_line(Vector3(x * 2.26 - 11.3, 2.64, z), Vector3(0.065, 0.075, 4.7), SILVER, tilt)
		_line(Vector3(0, 2.63, z), Vector3(23, 0.08, 0.08), SILVER, tilt)
