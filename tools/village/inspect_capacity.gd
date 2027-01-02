extends SceneTree
## Read-only S8b.8 inspection. Pass an optional catalogue seed after --.
## The world is not installed, regenerated or written. Only the PNG is saved.

const CONTROL := 3090523990
const SIZE := Vector2i(1680, 824)
const CELL := 15
const INK := Color("ecf4f3")
const MUTED := Color("aec2cb")
const DARK := Color("102332")
const ISOLATED := Color("394857")
const WATER := Color("2776aa")
const BLOCK := Color("b45a50")
const LIMIT := Color("926f59")
const ROAD := Color("e8dcaa")
const FARM := Color("dfb65a")
const PAD := Color("a9d8f3")
const PLOT := Color("58b299")
const CHEAP := Color("157f85")
const COSTLY := Color("f2bd60")
var canvas := Node2D.new()
var font := ThemeDB.fallback_font
var report: Dictionary
var data: Dictionary
var side: int
var allocation_view := false
var street_view := false
var fallback_view := false
var lowest := INF
var highest := -INF
var peak := 0.0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var key := CONTROL if args.is_empty() else int(args[0])
	fallback_view = "fallback" in args
	street_view = "streets" in args
	allocation_view = "allocation" in args or street_view or fallback_view
	var system: IgnSystemDef = load("res://bodies/home_system.tres")
	var home: IgnBodyDef = system.bodies.filter(func(b: IgnBodyDef) -> bool: return b.id == &"home")[0]
	var options := {"cache": "require", "summary": true, "capacity_seed": key, "grow_streets": street_view, "fallback": fallback_view}
	var sites := home.terrain.plan_settlements(home.radius_km, 100000, options)
	for site: Dictionary in sites:
		if site.has("capacity"):
			report = site
			data = report.capacity
			break
	if data.is_empty():
		push_error("No matching bundled survey site: %d" % key)
		quit(1)
		return
	side = data.side
	var reached := 0
	for p: Dictionary in data.patches:
		lowest = minf(lowest, p.height_m)
		highest = maxf(highest, p.height_m)
		peak = maxf(peak, p.cost)
		reached += int(p.cost >= 0)
	print("S8b.8 ", key, " samples ", data.samples, " refined ", data.refined, " reached ", reached,
		" links ", data.links.size(), " components ", data.components, " frontage ", data.frontage_m,
		" plots ", data.plots, " farm ", data.farm_m2, " pads ", data.pad_m2, " anchor ", data.anchor)
	if fallback_view:
		print("Fallback ", data.category, " shift ", data.shift_m, " surveys ", data.surveys, " ", data.decisions)
	if street_view or fallback_view:
		var result_plan: Dictionary = data.street_plan
		print("Street preview: ", result_plan.homes, " homes, ", result_plan.roads.size(), " streets, ", result_plan.gates.size(),
			" gates; through lanes ", result_plan.through_lanes, "; grade ", result_plan.peak_grade, " connected ", result_plan.connected, " valid ", result_plan.valid_surface,
			" failed ", result_plan.failed)
		print("Failures (lot / lane / branch): ", result_plan.foundation_failures, " / ", result_plan.street_failures, " / ", result_plan.link_failures)
		for cell in result_plan.failed:
			var slot: Dictionary = data.allocation.cells[cell]
			print(cell, " ", slot, " ", data.patches[cell], " source ", data.patches[slot.access].height_m)
		if "check" in args:
			canvas.free()
			quit()
			return
	var view := SubViewport.new()
	view.size = Vector2i(1320, 902) if allocation_view else SIZE
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	view.add_child(canvas)
	canvas.draw.connect(_draw)
	canvas.queue_redraw()
	await process_frame
	await RenderingServer.frame_post_draw
	var output := "res://../docs/images/settlement_capacity_%d.png" % key
	if allocation_view:
		output = "res://../docs/images/settlement_allocation_%d.png" % key
	if street_view:
		output = "res://../docs/images/settlement_streets_%d.png" % key
	if fallback_view:
		output = "res://../docs/images/settlement_fallback_%d.png" % key
	var result := view.get_texture().get_image().save_png(ProjectSettings.globalize_path(output))
	quit(0 if result == OK else 1)


func label(x: float, y: float, words: String, size := 18, color := INK) -> void:
	canvas.draw_string(font, Vector2(x, y), words, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


func pos(i: int, panel: int) -> Vector2:
	return Vector2(44 + panel * 548, 150) + Vector2(i % side, side - 1 - floori(float(i) / side)) * CELL


func _draw() -> void:
	if street_view:
		_draw_streets()
		return
	if allocation_view:
		_draw_allocation()
		return
	canvas.draw_rect(Rect2(Vector2.ZERO, SIZE), DARK)
	label(44, 49, "Settlement capacity   /   %d" % report.seed, 32)
	label(44, 83, "Requested anchor   %.5f°, %.5f°      •      North up      •      %d m cells      •      %d m across" % [
		report.requested_latitude, report.requested_longitude, data.pitch_m, side * data.pitch_m], 19, MUTED)
	label(44, 130, "01    Natural terrain", 23)
	label(592, 130, "02    Alternative land uses", 23)
	label(1140, 130, "03    Access cost", 23)
	for i in data.patches.size():
		var p: Dictionary = data.patches[i]
		var altitude := (float(p.height_m) - lowest) / maxf(1, highest - lowest)
		var ground := Color("276758").lerp(Color("dfd3a3"), altitude)
		if p.climate == 3:
			ground = ground.lerp(Color.WHITE, 0.65)
		var use := PLOT if p.plots == 2 else Color("357064") if p.plots else ISOLATED
		var travel := CHEAP.lerp(COSTLY, p.cost / maxf(peak, 1)) if p.cost >= 0 else ISOLATED
		var obstacle := Color.TRANSPARENT
		if p.mask & 1:
			obstacle = WATER
		elif p.mask & 6:
			obstacle = BLOCK
		elif p.mask & 8:
			obstacle = ROAD
		elif p.mask & 48:
			obstacle = LIMIT
		for panel in 3:
			var color: Color = [ground, use, travel][panel]
			if obstacle.a and (panel != 0 or p.mask & 15):
				color = obstacle
			canvas.draw_rect(Rect2(pos(i, panel), Vector2.ONE * CELL), color)
		var at := pos(i, 1)
		if p.farm_m2:
			canvas.draw_circle(at + Vector2(4, 7), 2, FARM)
		if p.pad_m2:
			canvas.draw_rect(Rect2(at + Vector2(8, 5), Vector2(4, 4)), PAD)
	# Draw after all fills so neighbouring cells cannot obscure the contours.
	for i in data.patches.size():
		# Contours at ten-metre intervals, interpolated on two triangles per cell.
		if i % side < side - 1 and i + side + 1 < data.patches.size():
			_contour([i, i + 1, i + side])
			_contour([i + 1, i + side + 1, i + side])
	var half := Vector2.ONE * (CELL * 0.5)
	for i in data.patches.size():
		var parent: int = data.patches[i].parent
		if parent >= 0:
			canvas.draw_line(pos(i, 2) + half, pos(parent, 2) + half, Color(0.03, 0.13, 0.2, 0.55), 1.2, true)
	for panel in 3:
		var centre := pos(data.patches.size() >> 1, panel) + half
		canvas.draw_circle(centre, 9, DARK)
		canvas.draw_circle(centre, 6, INK)
		canvas.draw_circle(centre, 3, DARK)
	label(44, 677, "%.0f – %.0f m    /    10 m contours" % [lowest, highest])
	label(44, 707, "Water", 17, WATER.lightened(0.3))
	label(116, 707, "Protected / reserved", 17, BLOCK.lightened(0.4))
	label(314, 707, "Existing road", 17, ROAD)
	label(592, 677, "Housing: light green 2 lots, dark green 1", 18)
	label(592, 707, "●  Farm", 17, FARM)
	label(710, 707, "■  Levelable pad", 17, PAD)
	label(901, 707, "Steep / rough", 17, LIMIT.lightened(0.5))
	label(1140, 677, "Lower to higher cost   /   0 – %.0f weighted m" % peak)
	label(1140, 707, "Teal → gold     •     Grey: disconnected", 17, MUTED)
	canvas.draw_line(Vector2(44, 731), Vector2(1635, 731), Color("405362"))
	label(44, 765, "Reachable potential     /     %d m frontage     •     %d plot slots     •     %.1f ha farm     •     %.1f ha pads" % [
		data.frontage_m, data.plots, data.farm_m2 / 10000.0, data.pad_m2 / 10000.0], 21)
	label(44, 799, "Uses overlap. These are survey estimates, not simultaneous allocations. Lines show least-cost paths, not built roads.", 17, MUTED)


func _contour(ids: Array) -> void:
	var values := [data.patches[ids[0]].height_m, data.patches[ids[1]].height_m, data.patches[ids[2]].height_m]
	for level in range(ceili(values.min() / 10.0) * 10, ceili(values.max()), 10):
		var hits := PackedVector2Array()
		for k in 3:
			var j := (k + 1) % 3
			if (values[k] <= level) != (values[j] <= level):
				var t := inverse_lerp(values[k], values[j], level)
				hits.append(pos(ids[k], 0).lerp(pos(ids[j], 0), t) + Vector2.ONE * (CELL * 0.5))
		if hits.size() == 2:
			canvas.draw_line(hits[0], hits[1], Color(0.05, 0.12, 0.14, 0.55), 1.1, true)


func _draw_allocation() -> void:
	var plan: Dictionary = data.allocation
	var palette := [Color("f1c968"), Color("79c7fa"), Color("70ddbb"), Color("f69885"), Color("cbb1ff"), Color("e598bf"), Color("b6de64")]
	var uses := {"farm": Color("8eb954"), "factory": Color("cc7756"), "power": Color("5d92c8")}
	canvas.draw_rect(Rect2(0, 0, 1320, 902), DARK)
	label(40, 54, "Local fallback   /   land reservations" if fallback_view else "Neighbourhood reservations", 33)
	label(40, 91, "Site %d    /    North up    /    %d m grid    /    Planning view only" % [report.seed, data.pitch_m], 19, MUTED)
	var unit := floori(726.0 / side)
	var origin := Vector2(42, 126)
	var points := PackedVector2Array()
	for i in data.patches.size():
		var p: Dictionary = data.patches[i]
		var at := origin + Vector2(i % side, side - 1 - floori(float(i) / side)) * unit
		points.append(at + Vector2.ONE * (unit * 0.5))
		var color := Color("244951").lerp(Color("546b64"), (float(p.height_m) - lowest) / maxf(highest - lowest, 1.0))
		if p.cost < 0:
			color = WATER if p.mask & 1 else ISOLATED
		canvas.draw_rect(Rect2(at, Vector2.ONE * (unit - 1)), color)
	for i in plan.cells.size():
		var c: Dictionary = plan.cells[i]
		var pt := points[i]
		if c.use == "housing":
			canvas.draw_rect(Rect2(pt - Vector2.ONE * (unit * 0.42), Vector2.ONE * (unit * 0.84)), palette[c.district])
			label(pt.x - 4, pt.y + 5, str(c.homes), 13, DARK)
		elif uses.has(c.use):
			canvas.draw_rect(Rect2(pt - Vector2.ONE * (unit * 0.47), Vector2.ONE * (unit * 0.94)), uses[c.use])
		elif c.use == "corridor" and c.access >= 0:
			canvas.draw_line(pt, points[c.access], INK, 6, true)
			canvas.draw_circle(pt, 3, INK)
	label(818, 152, "%d of %d homes" % [plan.homes, report.requested_homes], 29)
	label(818, 191, "Residential span   %.0f m   /   target %d m" % [plan.span_m, report.requested_span_m], 18, MUTED)
	label(818, 227, "District", 17, MUTED)
	label(1035, 227, "Homes", 17, MUTED)
	label(1144, 227, "Frontage", 17, MUTED)
	for i in plan.districts.size():
		var d: Dictionary = plan.districts[i]
		var point := points[d.centre]
		canvas.draw_circle(point, 13, DARK)
		canvas.draw_circle(point, 10, palette[i])
		label(point.x - 5, point.y + 5, str(i + 1), 15, DARK)
		var y: int = 266 + i * 39
		label(818, y, "%d   %s" % [i + 1, "Town centre" if i == 0 else "Neighbourhood"], 18, palette[i])
		label(1051, y, str(d.homes))
		label(1144, y, "%d m" % d.frontage_m)
	label(818, 558, "District land   /   hectares", 24)
	label(818, 600, "Use", 17, MUTED)
	label(965, 600, "Requested", 17, MUTED)
	label(1090, 600, "Held", 17, MUTED)
	label(1180, 600, "Shortfall", 17, MUTED)
	var k := 0
	for use: String in uses:
		var y := 641 + k * 40
		var key := use + "_m2"
		var demand_key := {"farm":"productive_m2", "factory":"factory_m2", "power":"energy_m2"}
		label(818, y, use.capitalize(), 19, uses[use].lightened(0.16))
		label(965, y, "%.2f" % (report.demand[demand_key[use]] / 10000.0))
		label(1090, y, "%.2f" % (plan[key] / 10000.0))
		label(1180, y, "%.2f" % (plan["missing_" + key] / 10000.0))
		k += 1
	if fallback_view:
		var status := "Accepted" if data.accepted else "Rejected"
		label(818, 760, "%s    /    %.0f m centre shift" % [status, data.shift_m], 18, INK)
	label(818, 793, "White lines: reserved road corridors", 18)
	label(818, 826, "Square labels: homes per frontage cell", 18, MUTED)
	print("Allocation ", plan.fits_housing, " ", plan.districts, " demand ", report.demand)


func _draw_streets() -> void:
	var streets: Dictionary = data.street_plan
	var plan: Dictionary = data.allocation
	var palette := [Color("f1c968"), Color("79c7fa"), Color("70ddbb"), Color("f69885"), Color("cbb1ff"), Color("e598bf"), Color("b6de64")]
	var centre := Vector2(442, 461)
	var scale := 760.0 / maxf(600.0, plan.span_m + 60.0)
	var unit: float = data.pitch_m * scale
	canvas.draw_rect(Rect2(0, 0, 1320, 902), DARK)
	label(34, 46, "Street and lot plan   /   %d" % report.seed, 30)
	for i in plan.cells.size():
		var p: Dictionary = data.patches[i]
		var cell: Dictionary = plan.cells[i]
		var at := centre + Vector2(i % side - (side >> 1), (side >> 1) - floori(float(i) / side)) * unit
		var color := Color("203d42").lerp(Color("435e54"), (float(p.height_m) - lowest) / maxf(highest - lowest, 1.0))
		if p.cost < 0:
			color = WATER if p.mask & 1 else ISOLATED
		if cell.use in ["farm", "factory", "power"]:
			color = {"farm": Color("627e44"), "factory":Color("805445"), "power":Color("345979")}[cell.use]
		if i in streets.failed:
			color = BLOCK
		canvas.draw_rect(Rect2(at - Vector2.ONE * unit * 0.5, Vector2.ONE * (unit + 0.5)), color)
	for road: Dictionary in streets.roads:
		var points := PackedVector2Array()
		for pt in road.points:
			points.append(centre + pt * scale)
		canvas.draw_polyline(points, ROAD, road.width * scale, true)
	for h: Dictionary in streets.houses:
		var color: Color = palette[plan.cells[h.cell].district]
		canvas.draw_line(centre + h.foot * scale, centre + h.door * scale, INK, 1.5, true)
		canvas.draw_set_transform(centre + h.at * scale, h.angle)
		canvas.draw_rect(Rect2(-h.half * scale, h.half * scale * 2.0), color)
		canvas.draw_set_transform(Vector2.ZERO)
	for gate in streets.gates:
		canvas.draw_circle(centre + gate * scale, 5, INK)
		canvas.draw_circle(centre + gate * scale, 3, DARK)
	canvas.draw_circle(centre, 9, palette[0])
	canvas.draw_circle(centre, 5, DARK)
	canvas.draw_rect(Rect2(0, 0, 1320, 66), DARK)
	canvas.draw_rect(Rect2(0, 858, 1320, 44), DARK)
	canvas.draw_rect(Rect2(0, 0, 25, 902), DARK)
	canvas.draw_rect(Rect2(860, 0, 460, 902), DARK)
	label(34, 45, "Street and lot plan   /   %d" % report.seed, 30)
	label(885, 111, "%d / %d homes" % [streets.homes, report.requested_homes], 31)
	label(885, 153, "Inspection only   •   North up", 18, MUTED)
	label(885, 210, "Street network", 23)
	label(885, 254, "%d through lanes" % streets.through_lanes, 20, ROAD)
	label(885, 292, "%d service gates" % streets.gates.size(), 20)
	label(885, 330, "%.1f%% maximum road grade" % (100 * streets.peak_grade), 20)
	label(885, 368, "Connected" if streets.connected else "Disconnected", 20, PLOT if streets.connected else BLOCK)
	label(885, 406, "Surface checks passed" if streets.valid_surface else "Surface checks failed", 20, PLOT if streets.valid_surface else BLOCK)
	label(885, 472, "Residential districts", 23)
	for i in plan.districts.size():
		var n := 0
		for home: Dictionary in streets.houses:
			n += int(plan.cells[home.cell].district == i)
		label(885, 516 + 35 * i, "%s    /    %d homes" % ["Centre" if not i else "District %d" % (i + 1), n], 19, palette[i])
	label(885, 798, "Land reserved, not constructed", 18, MUTED)
	label(885, 832, "Factory", 18, Color("edab8b"))
	label(994, 832, "Power", 18, Color("90bff2"))
	label(1102, 832, "Farm", 18, Color("bcda97"))
	canvas.draw_line(Vector2(35, 880), Vector2(35 + 100 * scale, 880), INK, 3)
	label(52 + 100 * scale, 886, "100 m", 16)
	label(302, 886, "Gold: streets    •    White: door paths    •    Rings: service gates", 16, MUTED)
