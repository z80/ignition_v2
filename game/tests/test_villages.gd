extends TestCase
## Villages: where they are, that nothing destroys them, and the people in them.

const MIDDLE := Vector2(7.10822, -177.27267) ## Of the one at the launch site.

var scene: Node
var world: IgnWorldView
var player: Walker
var villages: Villages
var people: Villagers


func before() -> void:
	scene = preload("res://world/first_flight.tscn").instantiate()
	world = scene.get_node("World")
	world.pixels_per_cell = 30.0
	player = scene.get_node("Player")
	villages = scene.villages
	people = scene.villagers
	tree.root.add_child(scene)
	seed(6)


func after() -> void:
	Engine.time_scale = 1.0
	if player.is_active():
		player.leave()
	scene.free()
	Actions.activate(Actions.Set.MAP)


func test_distant_village_lights() -> void:
	var radius := 200000.0
	for fov: float in [45.0, 60.0, 80.0]:
		var projection := 1.0 / tan(deg_to_rad(fov / 2.0))
		check_equal(Villages.disc_visibility(radius, 1.2 * radius, projection), 1.0, "unchanged in low orbit")
		var previous := 1.0
		for step in 50:
			var fade := Villages.disc_visibility(radius, radius * (1.2 + 0.25 * step), projection)
			check(fade >= 0.0 and fade <= previous, "no brightening while receding")
			previous = fade
		check_equal(previous, 0.0, "no cluster lights in deep space")
		var distance := radius * sqrt(1.0 + pow(projection / 0.66, 2))
		check_near(Villages.disc_visibility(radius, distance, projection), 0.5, 0.001, "same apparent disc, same fade")
	check_equal(Villages.disc_visibility(radius, radius, 1.0), 1.0, "surface view")


func _wait(condition: Callable, frames: int) -> void:
	for i in frames:
		if condition.call():
			return
		await tree.process_frame


## On foot in the village at the launch site, at a place of its plan.
func _visit(x: float, z: float) -> Village:
	scene.new_game()
	for i in 3:
		await tree.process_frame
	await _wait(func() -> bool: return villages.near.has(villages.get_home()), 200)
	var village: Village = villages.near[villages.get_home()]
	village.put_right()
	player.global_position = world.get_ground(village.to_global(Vector3(x, 0.0, z)))
	world.move_origin(player.global_position)
	player.global_position = world.get_ground(player.global_position) + world.get_vertical(player.global_position) * 0.1
	player.velocity = Vector3.ZERO
	await _wait(func() -> bool: return people.village == village and people.population_ready() and world.is_solid_near(player), 1800)
	return village


## V1 covers catalogue entries, not just the models already present in the scene.
func test_village_roster_catalogue() -> void:
	var catalogue := VillageRoster.Catalogue.RESIDENTS
	var styles := VillageRoster.Catalogue.HAIRSTYLES
	check_equal(styles.size(), 25, "original styles and H2-H9")
	for preview: String in Figure.HAIR_PREVIEWS:
		check(preview in styles, "included: " + preview)
	for fox in [false, true]:
		var existing := VillageRoster.build(42, false, fox, 1000)
		check_equal(existing.size(), 94 if fox else 125, "complete resident pools")
		for item in existing:
			check(ResourceLoader.exists(item.summer), item.id + ": summer")
			check((Figure.ANIMAL_PREVIEW.get(item.model) == "fox" or item.model.begins_with("fox_")) == fox, item.id + ": model in correct pool")
			for coat: String in catalogue[item.id].coats:
				var path := VillageRoster.outfit_path(item.id, true, coat)
				check(ResourceLoader.exists(path), item.id + ": winter " + coat)
				check_equal(path, Figure.get_villager_path(item.model, true, coat) if not fox else
					Figure.FOLDER + item.id + Figure._outfit_suffix(item.model, true, coat) + ".glb", "same winter model")
		var group := VillageRoster.build(42, false, fox, 1000, true)
		var counts := {}
		var men := 0
		for item in group:
			check(item.id.begins_with("fox/" if fox else "village/"), "correct pool " + item.id)
			check(item.ready and not item.summer.is_empty() and not item.winter.is_empty(), "both seasons available")
			if item.sex == "f":
				counts[item.hair] = counts.get(item.hair, 0) + 1
			else:
				men += 1
		check_equal(men, 19 if fox else 50, "male population target")
		for style: String in styles:
			check_equal(counts.get(style, 0), VillageRoster.Catalogue.WOMEN_PER_STYLE, "style coverage: " + style)
	check(VillageRoster.build(42, false, false, 0).is_empty(), "empty request")


func test_village_roster_names() -> void:
	for fox in [false, true]:
		for cold in [false, true]:
			var rules := VillageRoster.FOX if fox else (VillageRoster.COLD if cold else VillageRoster.TEMPERATE)
			var totals := {}
			for village_seed in 100:
				var full := VillageRoster.build(village_seed, cold, fox, 1000, true)
				var sample := VillageRoster.build(village_seed, cold, fox, 32, true)
				check_equal(sample, full.slice(0, 32), "same seed and stable prefix")
				var names := {}
				var ids := {}
				var valid := true
				for person in full:
					names[person.name.to_lower()] = true
					ids[person.id] = true
					valid = valid and person.region in rules and not person.name.is_empty()
				check(valid and full.size() == (94 if fox else 125), "only eligible regional names")
				check(names.size() == full.size() and ids.size() == full.size(), "no duplicate names or residents")
				for person in sample:
					totals[person.region] = totals.get(person.region, 0) + 1
			for region in rules:
				check_near(totals.get(region, 0) / 32.0, rules[region], 3.0, "regional mix: " + region)
		var warm := VillageRoster.build(17, false, fox, 32, true)
		var winter := VillageRoster.build(17, true, fox, 32, true)
		var other := VillageRoster.build(18, false, fox, 32, true)
		check(warm != other, "different seeds vary the roster")
		for i in warm.size():
			check(warm[i].id == winter[i].id and warm[i].coat == winter[i].coat, "names independent of model and coat")
		if fox:
			check_equal(warm, winter, "fox names do not depend on climate")


func test_settlement_survey() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var terrain := home.terrain
	var treatments := {}
	var wet := 0
	for site: Dictionary in villages.entries:
		var patch := terrain.survey_settlement(home.radius_km, site.latitude, site.longitude, 80.0)
		check(not patch.is_empty(), "survey returned a plane")
		if patch.is_empty():
			continue
		check_near(patch.grade, Vector2(patch.east_grade, patch.north_grade).length(), 0.000001, "slope magnitude")
		check(patch.dry_clearance_m <= patch.centre_m, "minimum includes centre")
		check(patch.rms_m <= maxf(patch.above_m, patch.below_m) + 0.000001, "residual bounds")
		if not site.settlement_fixed:
			check_near(patch.centre_m, site.height, 0.001, "unmodified procedural elevation")
		else:
			print("S2a fixed site ", site.seed, ": ", patch)
		treatments[patch.slope_treatment] = treatments.get(patch.slope_treatment, 0) + 1
		if patch.dry_clearance_m <= 0.0:
			wet += 1
	print("S2a 80 m surveys: ", treatments, ", wet: ", wet)
	var bare := IgnTerrainDef.new()
	bare.layers = terrain.layers.duplicate()
	var original := terrain.survey_settlement(home.radius_km, MIDDLE.x, MIDDLE.y, 80.0)
	check_equal(bare.survey_settlement(home.radius_km, MIDDLE.x, MIDDLE.y, 80.0), original, "independent of stamps and scatter")
	var raised := terrain.survey_settlement(home.radius_km, MIDDLE.x, MIDDLE.y, 80.0, 3.0)
	check_near(raised.dry_clearance_m, original.dry_clearance_m - 3.0, 0.000001, "adjustable water datum")
	check(terrain.survey_settlement(home.radius_km, 91.0, 0.0, 80.0).is_empty(), "invalid latitude")
	check(terrain.survey_settlement(home.radius_km, 0.0, 0.0, 0.0).is_empty(), "invalid radius")


func test_residential_clusters() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var terrain := home.terrain
	var km := home.radius_km
	var main := terrain.plan_cluster(km, MIDDLE.x, MIDDLE.y, 80.0, 28, true, 114)
	var satellite := terrain.plan_cluster(km, MIDDLE.x + 0.06, MIDDLE.y, 60.0, 12, false, 115, 35.0)
	var hamlet := terrain.plan_cluster(km, 6.45583, -176.5659, 40.0, 8, true, 16)
	check(not main.is_empty() and not satellite.is_empty() and not hamlet.is_empty(), "all requested plans fit")
	if main.is_empty() or satellite.is_empty() or hamlet.is_empty():
		return
	for cluster: Dictionary in [main, satellite, hamlet]:
		var survey := terrain.survey_settlement(km, cluster.latitude, cluster.longitude, cluster.built)
		check_equal(cluster.elevation_m, survey.elevation_m, "cluster uses its own local plane")
		var wells: Array = cluster.things.filter(func(item: Dictionary) -> bool: return item.kind == 2)
		check_equal(wells.size(), 1 if cluster.central else 0, "only central clusters have wells")
		check_equal(cluster.square > 0.0, cluster.central, "only central clusters have squares")
		var homes: Array = cluster.houses.filter(func(item: Dictionary) -> bool: return item.kind < 4)
		check_equal(homes.size(), cluster.homes, "shop excluded from housing target")
		check_equal(cluster.way_half_widths.size(), cluster.ways.size(), "one width per route")
		check_equal(cluster.ways.size() - cluster.street_count, cluster.houses.size(), "one path per door")
		for i in cluster.houses.size():
			var house: Dictionary = cluster.houses[i]
			var offset := Vector2(0, house.half.y)
			if house.kind == 2:
				offset.x = -1.2
			elif house.kind == 3:
				offset = Vector2(1.1, 2.2)
			var door: Vector2 = house.at + offset.rotated(-house.turn)
			var path: PackedVector2Array = cluster.ways[cluster.street_count + i]
			check(door.is_equal_approx(path[0]), "Godot door matches path start")
			check(house.peak_path_grade <= 0.150001, "walkable approach")
			check(house.cut_m <= 2.5 and house.fill_m <= 2.5, "bounded earthworks")
		var pads := 0
		var ramps := 0
		for house: Dictionary in cluster.houses:
			pads += int(house.pad)
			ramps += int(house.ramp)
		print("S2c: ", cluster.homes, " homes, buildings: ", cluster.houses.size(), ", pads: ", pads, ", graded paths: ", ramps)
	check_equal(main, terrain.plan_cluster(km, MIDDLE.x, MIDDLE.y, 80.0, 28, true, 114), "repeatable proposal")
	check_near(satellite.turn_degrees, 35.0, 0.00001, "explicit orientation")
	check(not is_equal_approx(main.elevation_m, satellite.elevation_m), "independent elevations")
	check(terrain.plan_cluster(km, MIDDLE.x, MIDDLE.y, 25.0, 28, true, 114).is_empty(), "no partial result for an undersized patch")


func _check_road_profile(road: Dictionary, radius: float) -> void:
	var samples: PackedFloat64Array = road.lat_lon_height
	check(samples.size() >= 6 and samples.size() % 3 == 0, "complete road samples")
	var peak := 0.0
	var length := 0.0
	for i in range(3, samples.size(), 3):
		var a := deg_to_rad(samples[i - 3])
		var b := deg_to_rad(samples[i])
		var lon := deg_to_rad(samples[i + 1] - samples[i - 2])
		var run := 2.0 * radius * sqrt(sin((b - a) / 2.0) ** 2 + cos(a) * cos(b) * sin(lon / 2.0) ** 2)
		check(run > 0.0 and run <= 1.001, "road sample interval")
		peak = maxf(peak, absf(samples[i + 2] - samples[i - 1]) / run)
		length += run
	check_near(peak, road.peak_grade, 0.000001, "grade calculated from exported samples")
	check_near(length, road.length_m, 0.0001, "road length")
	check(peak <= 0.150001 and not road.mountain, "ordinary road grade")


func _joins_street(cluster: Dictionary, point: PackedFloat64Array) -> bool:
	for street: Dictionary in cluster.street_profiles:
		var profile: PackedFloat64Array = street.lat_lon_height
		for i in [0, profile.size() - 3]:
			if absf(profile[i] - point[0]) < 1e-8 and absf(profile[i + 1] - point[1]) < 1e-8 and absf(profile[i + 2] - point[2]) < 0.0001:
				return true
	return false


func test_settlement_cluster_placement() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var layouts := home.terrain.plan_settlements(home.radius_km, 8)
	check_equal(layouts.size(), 8, "bounded candidate batch")
	var occupied := []
	var links := 0
	var bent := 0
	for layout: Dictionary in layouts:
		check_equal(layout.links.size(), maxi(layout.cluster_count - 1, 0), "one connection per satellite")
		for i in layout.links.size():
			var road: Dictionary = layout.links[i]
			check(road.to_cluster == i + 1 and road.from_cluster >= 0 and road.from_cluster <= i, "attached to the rooted network")
			_check_road_profile(road, home.radius_km * 1000.0)
			var points: PackedFloat64Array = road.lat_lon_height
			check(_joins_street(layout.clusters[road.from_cluster], points.slice(0, 3)), "parent street junction")
			check(_joins_street(layout.clusters[road.to_cluster], points.slice(points.size() - 3)), "satellite street junction")
			links += 1
			bent += int(road.bends > 0)
		var elevations := []
		var homes := 0
		var central := 0
		for cluster: Dictionary in layout.clusters:
			check_equal(cluster.street_profiles.size(), cluster.street_count, "every street has a fitted profile")
			for road: Dictionary in cluster.street_profiles:
				_check_road_profile(road, home.radius_km * 1000.0)
			elevations.append(snappedf(cluster.elevation_m, 0.01))
			central += int(cluster.central)
			homes += cluster.homes
			check(cluster.foundations_fitted, "only fitted plots")
			var centre := Villages._get_up(cluster) * home.radius_km * 1000.0
			var reach: float = cluster.built + cluster.blend_width_m
			for other: Array in occupied:
				check(centre.distance_to(other[0]) >= reach + other[1] + 5.9, "cluster and blend clearance")
			occupied.append([centre, reach])
		print("S3 ", layout.seed, " ", layout.requested_category, " -> ", layout.category, " homes ", layout.homes, " elevations ", elevations, " ", layout.attempts)
		check_equal(central, int(layout.placed), "one centre per complete layout")
		check_equal(homes, layout.homes, "no silent housing loss")
		if layout.settlement_fixed:
			check(layout.placed and layout.category == layout.requested_category, "authored category retained")
			check_near(layout.centre_shift_m, 0.0, 0.0001, "authored centre fixed")
	print("S4 inter-cluster links: ", links, ", bent: ", bent)
	check(links > 0, "sample includes satellite connections")
	check(layouts == home.terrain.plan_settlements(home.radius_km, 8), "repeatable placement and profiles")
	var flooded := home.terrain.plan_settlements(home.radius_km, 2, {"water_level_m": 5000.0})
	for site: Dictionary in flooded:
		check(not site.placed and site.clusters.is_empty(), "infeasible fixed sites fail without moving")


func test_settlement_fallback() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var options := {"cache": "require", "summary": true, "capacity_seed": 3090523990, "grow_streets": true}
	var reports: Array[Dictionary] = []
	for retry in [false, true, true]:
		options.fallback = retry
		for record: Dictionary in home.terrain.plan_settlements(home.radius_km, 100000, options):
			if record.has("capacity"):
				reports.append(record.capacity)
				break
	if reports.size() != 3:
		check(false, "hillside fallback fixture available")
		return
	var before := reports[0]
	var after := reports[1]
	check(after == reports[2], "repeatable fallback and decision trace")
	check(after.accepted and after.street_plan.complete, "final combined surface, roads and gates")
	check_equal(after.shift_m, 0.0, "anchor did not move")
	check_equal(after.street_plan.houses.size(), 101, "all homes kept")
	check(before.street_plan.houses == after.street_plan.houses, "same houses, seeds, elevation, paths and entrances")
	check(before.allocation.districts == after.allocation.districts, "same neighbourhoods")
	check_equal(before.allocation.missing_power_m2, 33540, "original solar shortfall")
	check_equal(after.allocation.missing_power_m2, 0, "solar land recovered")
	check_equal(after.allocation.missing_factory_m2, 0, "preserve factory land")
	check_equal(after.decisions.back().stage, "split_pads", "use local land before expanding")
	check_equal(after.surveys, 1, "no second survey")
	check(after.street_plan.gates.size() > before.street_plan.gates.size(), "extra service connections")


func test_settlement_street_geometry() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var options := {"cache": "require", "summary": true, "capacity_seed": 3090523990, "grow_streets": true}
	var reports := home.terrain.plan_settlements(home.radius_km, 100000, options)
	var survey: Dictionary = {}
	for record: Dictionary in reports:
		if record.has("capacity"):
			survey = record.capacity
			break
	if survey.is_empty():
		check(false, "hillside street preview")
		return
	var plan: Dictionary = survey.street_plan
	check(plan.complete and plan.connected and plan.valid_surface, "combined hillside surface and graph")
	check_equal(plan.houses.size(), survey.allocation.homes, "one house per allocated home")
	check(plan.through_lanes > 0 and not plan.gates.is_empty(), "joined frontages and service gates")
	# Rebuild a pedestrian graph from geometry rather than trusting cell parents.
	var edges := {}
	var heights := {}
	for road: Dictionary in plan.roads:
		var points: PackedVector2Array = road.points
		var levels: PackedFloat64Array = road.levels
		check(points.size() >= 2 and points.size() == levels.size(), "complete centreline")
		check(road.grade <= 0.150001, "grade budget")
		for i in points.size():
			var point := points[i]
			if heights.has(point):
				check(absf(heights[point] - levels[i]) < 0.002, "shared junction elevation")
			heights[point] = levels[i]
			if i > 0:
				edges.get_or_add(points[i - 1], []).append(point)
				edges.get_or_add(point, []).append(points[i - 1])
	var root: Vector2 = edges.keys().reduce(func(a: Vector2, b: Vector2) -> Vector2: return a if a.length_squared() < b.length_squared() else b)
	check(root.length() < 0.001, "network begins at plaza")
	var seen := {}
	var pending: Array[Vector2] = [root]
	while not pending.is_empty():
		var current: Vector2 = pending.pop_back()
		if seen.has(current):
			continue
		seen[current] = true
		pending.append_array(edges[current])
	check_equal(seen.size(), edges.size(), "all streets reachable")
	for h: Dictionary in plan.houses:
		check(seen.has(h.foot) and h.path_grade <= 0.150001, "connected door %d" % h.seed)
	for gate: Vector2 in plan.gates:
		check(seen.has(gate), "connected service gate")


func test_settlement_capacity() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var options := {"cache": "require", "summary": true}
	var baseline := home.terrain.plan_settlements(home.radius_km, 100000, options)
	options.capacity_seed = 3090523990
	var reports := home.terrain.plan_settlements(home.radius_km, 100000, options)
	var count := 0
	for record: Dictionary in reports:
		if not record.has("capacity"):
			continue
		count += 1
		var survey: Dictionary = record.capacity
		check_equal(record.seed, options.capacity_seed, "only the requested site")
		check_equal(survey.patches.size(), survey.side * survey.side, "bounded capacity grid")
		check(survey.anchor >= 0 and survey.plots >= record.requested_homes, "reachable hillside frontage")
		check(survey.pad_m2 > 0 and survey.farm_m2 > 0, "alternative district uses")
		for route: Dictionary in survey.links:
			check(route.grade <= 0.150001 and route.cost >= route.length_m, "graded survey link")
		var plan: Dictionary = survey.allocation
		check(plan.fits_housing and plan.homes == record.requested_homes, "control town fits all homes")
		check_equal(plan.districts.size(), 5, "five terrain-led neighbourhoods")
		var allocated := 0
		for district: Dictionary in plan.districts:
			allocated += district.homes
			check(district.frontage_m >= district.homes * 16, "sufficient frontage")
		check_equal(allocated, plan.homes, "district counts are unique")
		for i in plan.cells.size():
			var cell: Dictionary = plan.cells[i]
			if cell.use == "housing":
				check(cell.homes <= survey.patches[i].plots, "lot capacity")
				check(plan.cells[cell.access].use in ["plaza", "corridor"], "road frontage")
			if cell.use in ["factory", "power"]:
				check(survey.patches[i].pad_m2 > 0, "levelable production land")
		check_equal(plan.missing_power_m2, maxi(0, record.demand.energy_m2 - plan.power_m2), "power shortfall recorded")
		record.erase("capacity")
	check_equal(count, 1, "one capacity survey")
	check(baseline == reports, "survey leaves catalogue and demand unchanged")


func test_settlement_economic_briefs() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var briefs := home.terrain.plan_settlements(home.radius_km, 100000, {"cache": "require", "summary": true})
	check(not briefs.is_empty(), "bundled economic briefs")
	var roles := {}
	var products := {}
	var crops := {}
	var climates := {}
	var small_heavy := 0
	var homes := 0
	var overlap := 0
	var farms := 0
	for site: Dictionary in briefs:
		var d: Dictionary = site.demand
		check(d.primary in ["residential", "agricultural", "mixed", "energy", "industrial"], "recognized role")
		check((d.secondary.size() > 1) == (d.primary == "mixed"), "compatible subroles")
		check(d.production in ["none", "food_processing", "general", "machinery", "heavy_machinery",
			"metallurgy", "electronics", "robotics"], "civilian industry only")
		check((d.factory_m2 > 0) == (d.production != "none"), "factory area")
		check(site.industry_selected or (d.factory_m2 == 0 and d.energy_m2 == 0), "industrial selection preserved")
		if d.climate in ["cold", "snowy"]:
			check(not d.solar, "no cold solar request")
		if not site.placed:
			continue
		homes += site.homes
		roles[d.primary] = roles.get(d.primary, 0) + 1
		if d.factory_m2:
			products[d.production] = products.get(d.production, 0) + 1
			small_heavy += int(site.homes <= 24 and d.factory_m2 >= 175000)
		if d.productive_m2:
			farms += 1
			overlap += int(d.factory_m2 > 0)
			crops[d.cultivation] = crops.get(d.cultivation, 0) + 1
			climates[d.parcel_climate] = climates.get(d.parcel_climate, 0) + 1
			check(d.productive_m2 == d.parcel_length_m * d.parcel_width_m, "productive area excludes services")
			check(d.productive_m2 in [15000, 30000, 45000], "same demand tiers in all climates")
			if d.parcel_climate in ["cold", "snowy"]:
				check(d.cultivation in ["glasshouse", "insulated"] and d.lighting_required, "protected agriculture")
				check(d.electricity_kw > 0 and d.heat_kw > 0, "record both service loads")
			if d.parcel_climate == "snowy":
				check(d.cultivation == "insulated" and d.nuclear_required, "polar heat and electricity")
	check_equal(roles.size(), 5, "all economic roles represented")
	check_equal(products.size(), 7, "all civilian production types represented")
	check(farms > overlap and overlap > 0 and small_heavy > 0, "independent agriculture, housing and industry")
	print("S8b demand: homes ", homes, " roles ", roles, " products ", products, " small heavy ", small_heavy,
		" farms ", farms, " with factories ", overlap, " cultivation ", crops, " climate ", climates)


func test_settlement_cache() -> void:
	# Use a tiny isolated world and never modify a cache belonging to another run.
	var terrain := IgnTerrainDef.new()
	var layer := IgnTerrainLayer.new()
	layer.shape = 3
	layer.height = 75.0
	terrain.layers = [layer]
	var rule := IgnTerrainScatter.new()
	rule.kind = 8
	rule.seed = int(Time.get_ticks_usec() % 1000000000)
	rule.smallest = 170.0
	rule.largest = 260.0
	rule.village_attempt_limit = 6
	rule.industry = 1.0
	terrain.scatters = [rule]
	var require := {"cache": "require"}
	check(terrain.plan_settlements(200.0, 100, require).is_empty(), "new key is absent")
	var initial := terrain.settlement_cache_info()
	if initial.status != "miss" or FileAccess.file_exists(initial.path):
		check(false, "expected an unused test key")
		return
	var plans := terrain.plan_settlements(200.0, 100, {"inspection": true})
	check_equal(terrain.settlement_cache_info().status, "generated", "local cache created")
	check_equal(plans.size(), 6, "complete candidate set")
	var works := terrain.get_works(200.0)
	check(not works.is_empty(), "industrial data included")
	check(terrain.plan_settlements(200.0, 100, require) == plans, "exact road, plot and facility round trip")
	check_equal(terrain.settlement_cache_info().status, "local", "native cache hit")
	check(terrain.plan_settlements(200.0, 100, {"cache": "require", "bundle_only": true}).is_empty(), "local cache cannot replace the release bundle")
	check(terrain.plan_settlements(200.0, 2, require).is_empty(), "partial batch cannot reuse whole-world reservations")
	check(terrain.plan_settlements(200.0, 100, {"cache": "require", "linear": true}).is_empty(), "layout settings affect key")
	check(terrain.plan_settlements(199.0, 100, require).is_empty(), "planet size affects key")
	rule.seed += 1
	check(terrain.plan_settlements(200.0, 100, require).is_empty(), "seed affects key")
	rule.seed -= 1
	layer.height += 1.0
	check(terrain.plan_settlements(200.0, 100, require).is_empty(), "layer change affects key")
	layer.height -= 1.0
	var path: String = initial.path
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() <= 76:
		check(false, "cache payload missing")
		return
	for offset in [4, 10, bytes.size() - 1]:
		var damaged := bytes.duplicate()
		damaged[offset] ^= 1
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_buffer(damaged)
		file.close()
		check(terrain.plan_settlements(200.0, 100, require).is_empty(), "bad version, key or payload rejected")
	var truncated := FileAccess.open(path, FileAccess.WRITE)
	truncated.store_buffer(bytes.slice(0, 20))
	truncated.close()
	check(terrain.plan_settlements(200.0, 100, {"inspection": true}) == plans, "regenerate after truncation")
	check_equal(terrain.settlement_cache_info().status, "generated", "replaced broken file")
	check(terrain.plan_settlements(200.0, 100, require) == plans, "replacement is usable")
	check(terrain.get_works(200.0) == works, "reconstructed industrial assets unchanged")
	check_equal(DirAccess.remove_absolute(path), OK, "clean up disposable test cache")


func test_settlement_industry_access() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var terrain := home.terrain.duplicate() as IgnTerrainDef
	var rules := terrain.scatters.duplicate()
	var index := rules.find_custom(func(rule: IgnTerrainScatter) -> bool: return rule.kind == 8)
	var rule := rules[index].duplicate() as IgnTerrainScatter
	rules[index] = rule
	terrain.scatters = rules
	rule.industry = 1.0
	var industrial := terrain.plan_settlements(home.radius_km, 12)
	rule.industry = 0.0
	var ordinary := terrain.plan_settlements(home.radius_km, 12)
	var served := 0
	for i in industrial.size():
		var site: Dictionary = industrial[i]
		check(site.clusters == ordinary[i].clusters and site.links == ordinary[i].links, "same housing regardless of industry")
		check(ordinary[i].industry.is_empty(), "industry can be disabled")
		print("S6 site ", i, " seed ", site.seed, " lat ", site.requested_latitude, " homes ", site.homes, " clusters ", site.cluster_count, " facilities ", site.industry.size())
		for facility: Dictionary in site.industry:
			served += 1
			var access: Dictionary = facility.access
			_check_road_profile(access, home.radius_km * 1000.0)
			var points: PackedFloat64Array = access.lat_lon_height
			check(_joins_street(site.clusters[access.from_cluster], points.slice(0, 3)), "road connects to residential street")
			if facility.kind != Works.Kind.WIND:
				check_near(points[-1], facility.elevation_m, 0.001, "access joins the industrial slab")
	check(served > 0, "sample includes accessible industry")


func test_settlement_density() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var terrain := home.terrain.duplicate() as IgnTerrainDef
	var rules := terrain.scatters.duplicate()
	var index := rules.find_custom(func(rule: IgnTerrainScatter) -> bool: return rule.kind == 8) # Village
	check(index >= 0, "home has a village rule")
	if index < 0:
		return
	var rule := rules[index].duplicate() as IgnTerrainScatter
	rules[index] = rule
	terrain.scatters = rules
	check_equal(IgnTerrainScatter.new().village_density_multiplier, 1.0, "unconfigured density")
	check_equal(rule.village_density_multiplier, 3.0, "home density")
	check_equal(rule.village_attempt_limit, 4500, "home budget per size")
	var expanded := terrain.get_villages(home.radius_km)
	check_equal(expanded, home.terrain.get_villages(home.radius_km), "repeatable placement")
	rule.village_attempt_limit = 1500
	var clipped := terrain.get_villages(home.radius_km)
	check(expanded.size() > clipped.size(), "home goes beyond the old ceiling")
	rule.village_attempt_limit = 4500
	rule.village_density_multiplier = 1.0
	var baseline := terrain.get_villages(home.radius_km)
	check_equal(baseline.size(), 238, "original home placement at 1x")
	check_equal(terrain.get_works(home.radius_km).size(), 302, "original industry at 1x")
	check(clipped.size() > baseline.size(), "old ceiling still permits additional sites")
	rule.village_attempt_limit = 1500
	check_equal(terrain.get_villages(home.radius_km), baseline, "larger budget alone does not change 1x")
	rule.village_density_multiplier = 0.0
	var manual := terrain.get_villages(home.radius_km)
	check_equal(manual.size(), 2, "zero density leaves only hand-placed villages")
	for site in manual:
		check(site in baseline and site in expanded, "manual site stays fixed")
	rule.village_density_multiplier = 3.0
	rule.village_attempt_limit = 0
	check_equal(terrain.get_villages(home.radius_km), manual, "zero budget also keeps manual villages")


func test_settlement_weights() -> void:
	var rule := IgnTerrainScatter.new()
	rule.kind = 8
	var categories := ["hamlet", "small_village", "standard_village", "large_village", "small_town"]
	var probabilities := rule.get_settlement_probabilities()
	for i in categories.size():
		check_near(probabilities[categories[i]], (8.0 - i) / 30.0, 0.000001, categories[i])
		rule.set(categories[i] + "_weight", 0.0)
	check(rule.get_settlement_probabilities().is_empty(), "all disabled is not a distribution")
	var system := IgnSystemDef.new()
	var body := IgnBodyDef.new()
	body.id = &"example"
	body.terrain = IgnTerrainDef.new()
	body.terrain.scatters = [rule]
	system.bodies = [body]
	check("settlement weights" in str(system.check()), "system checker reports invalid mix")
	check(body.terrain.get_villages(body.radius_km).is_empty(), "invalid rule produces no procedural villages")
	rule.small_town_weight = 0.5
	check_near(rule.get_settlement_probabilities().small_town, 1.0, 0.000001, "only small towns enabled")
	check(system.check().is_empty(), "one positive weight is valid")
	rule.hamlet_weight = -1.0
	check(rule.get_settlement_probabilities().is_empty(), "negative weight rejected")
	rule.kind = 5
	check(system.check().is_empty(), "caves ignore settlement weights")


func test_settlement_requests() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var terrain := home.terrain.duplicate() as IgnTerrainDef
	var rules := terrain.scatters.duplicate()
	var index := rules.find_custom(func(rule: IgnTerrainScatter) -> bool: return rule.kind == 8)
	var rule := rules[index].duplicate() as IgnTerrainScatter
	rules[index] = rule
	terrain.scatters = rules
	var placed := terrain.get_villages(home.radius_km)
	var counts := {}
	var industrial := {}
	var selected := 0
	check_near(rule.industry, 0.6, 0.000001, "shared industry probability")
	var manual := 0
	for site: Dictionary in placed:
		if site.settlement_fixed:
			manual += 1
			check(not site.has("industry_selected"), "manual works do not use the scatter draw")
			continue
		counts[site.requested_category] = counts.get(site.requested_category, 0) + 1
		if site.industry_selected:
			selected += 1
			industrial[site.requested_category] = industrial.get(site.requested_category, 0) + 1
		check(site.requested_homes > 0 and site.requested_clusters > 0 and site.requested_span_m > 0, "complete request")
	print("Settlement requests: ", counts, ", manual: ", manual)
	print("Industry selections: ", industrial, ", total: ", selected, ", facilities including manual: ", villages.works.size())
	check_equal(industrial.size(), 5, "all five categories can receive industry")
	check_equal(manual, 2, "manual sites excluded from random draws")
	check_equal(counts.size(), 5, "all five categories represented")
	people._choose_fox_villages()
	var fox_sites := people._fox_villages.duplicate()
	people.fox_enabled = not people.fox_enabled
	people.fox_seed = 83
	people._choose_fox_villages()
	check_equal(villages.entries, placed, "fox selection leaves requests unchanged")
	for category: String in rule.get_settlement_probabilities():
		rule.set(category + "_weight", 1.0 if category == "hamlet" else 0.0)
	var hamlets := terrain.get_villages(home.radius_km)
	check_equal(hamlets.size(), placed.size(), "weights do not move or remove sites")
	for i in mini(hamlets.size(), placed.size()):
		var site: Dictionary = hamlets[i]
		if placed[i].settlement_fixed:
			check_equal(site, placed[i], "manual site unchanged")
			continue
		check_equal(site.requested_category, "hamlet", "no disabled class selected")
		check_equal(site.industry_selected, placed[i].industry_selected, "same industry decision regardless of category")
		check(site.seed == placed[i].seed and site.latitude == placed[i].latitude and site.longitude == placed[i].longitude, "stable site")
	check_equal(terrain.get_works(home.radius_km), home.terrain.get_works(home.radius_km), "industry independent of category mix")
	people.fox_enabled = true
	people.fox_seed = 42
	var original_entries := villages.entries
	villages.entries = hamlets
	people._choose_fox_villages()
	villages.entries = original_entries
	check_equal(people._fox_villages, fox_sites, "same fox villages under a hamlet-only mix")


func test_settlement_manual_overrides() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var terrain := home.terrain.duplicate() as IgnTerrainDef
	var rules := terrain.scatters.duplicate()
	var index := rules.find_custom(func(rule: IgnTerrainScatter) -> bool: return rule.kind == 8)
	var rule := rules[index].duplicate() as IgnTerrainScatter
	rules[index] = rule
	terrain.scatters = rules
	var fixed := func(site: Dictionary) -> bool: return site.settlement_fixed
	var original := villages.entries.filter(fixed)
	check_equal(original.size(), 2, "two authored sites")
	var expected := {114: [MIDDLE, "standard_village"], 16: [Vector2(6.45583, -176.5659), "large_village"]}
	for site: Dictionary in original:
		print("Fixed settlement: ", site)
		check(expected.has(site.seed), "known stamp seed")
		if expected.has(site.seed):
			check_equal(Vector2(site.latitude, site.longitude), expected[site.seed][0], "authored centre")
			check_equal(site.requested_category, expected[site.seed][1], "authored category")
			expected.erase(site.seed)
	check(expected.is_empty(), "both sites present")
	for scatter_seed in [0, 83]:
		rule.seed = scatter_seed
		var changed := terrain.get_villages(home.radius_km)
		check(changed != villages.entries, "procedural generation changed")
		check_equal(changed.filter(fixed), original, "fixed sites and requests unchanged")
	rule.village_density_multiplier = 0.0
	check_equal(terrain.get_villages(home.radius_km), original, "manual overrides independent of density")
	var stamp := IgnTerrainStamp.new()
	stamp.kind = 8
	var isolated := IgnTerrainDef.new()
	isolated.stamps = [stamp]
	var categories := ["hamlet", "small_village", "standard_village", "large_village", "small_town"]
	for i in categories.size():
		stamp.settlement_category = i
		var site: Dictionary = isolated.get_villages(home.radius_km)[0]
		check(site.settlement_fixed and site.requested_category == categories[i], "editable category: " + categories[i])


func test_places() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var entries: Array = home.terrain.get_villages(home.radius_km)
	check(entries.size() > 80, "%d villages" % entries.size())
	check_equal(entries, home.terrain.get_villages(home.radius_km), "the same every time")
	var last: Dictionary = entries.filter(func(entry: Dictionary) -> bool: return Vector2(entry["latitude"], entry["longitude"]).distance_to(MIDDLE) < 0.001)[0]
	world.place(&"home", 7.215, -177.36, 0.0)
	var away := world.get_ground(Vector3.ZERO).distance_to(world.get_point(MIDDLE.x, MIDDLE.y))
	check(away > 350.0 and away < 600.0, "%.0f m from the pad" % away)
	# Its mill can be seen from the pad.
	var up := world.get_vertical(Vector3.ZERO)
	for house: Dictionary in IgnTerrainDef.get_village_plan(last["size"], last["seed"])["houses"]:
		if house["kind"] == Village.MILL:
			var frame := world.get_place_transform(last["latitude"], last["longitude"], 0.0, last["heading"])
			var foot := world.get_ground(frame * Vector3(house["at"].x, 0.0, house["at"].y))
			var eye := world.get_ground(Vector3.ZERO) + up * 1.5
			var way := foot + up * 5.0 - eye
			var hit := world.look_for_ground(eye, way.normalized())
			check(hit < 0.0 or hit > way.length(), "the mill is in sight")
	for entry: Dictionary in entries.slice(0, 40):
		world.place(&"home", entry["latitude"], entry["longitude"], 0.0)
		var here := world.get_height()
		check(here > 5.0 and here < 1200.0, "dry: %.0f m" % here)
		for k in 8:
			var beside := Vector3(sin(k * TAU / 8.0), 0.0, cos(k * TAU / 8.0)) * float(entry["size"]) * 0.6
			check(absf(world.get_height_of(world.get_ground(beside)) - here) < 9.0, "nearly level")


func test_plans() -> void:
	for number in range(1, 25):
		var plan: Dictionary = IgnTerrainDef.get_village_plan(170.0 + number * 4.0, number)
		var houses: Array = plan["houses"]
		check(houses.size() >= 14 and houses.size() < 60, "%d houses" % houses.size())
		check_equal(houses.filter(func(house: Dictionary) -> bool: return house["kind"] == Village.MILL).size(), 1, "one mill")
		for a: Dictionary in houses:
			for b: Dictionary in houses:
				if a != b:
					var way := ((b["at"] as Vector2) - (a["at"] as Vector2)).rotated(a["turn"]).abs() - (a["half"] as Vector2)
					check(way.x > 0.0 or way.y > 0.0, "no house in another one")
			# The door is reached by a path: nothing else stands in front of it.
			var door: Vector2 = a["at"] + Vector2(0.0, a["half"].y + 1.2).rotated(-float(a["turn"]))
			for b: Dictionary in houses:
				var inside := (door - (b["at"] as Vector2)).rotated(b["turn"]).abs() - (b["half"] as Vector2)
				check(inside.x > 0.0 or inside.y > 0.0, "room in front of the door")


func test_nothing_destroys_a_house() -> void:
	var village := await _visit(8.0, 8.0)
	var houses: Array = village.plan["houses"]
	for house: Dictionary in houses.slice(0, 6):
		var at: Vector2 = house["at"]
		var place := world.get_place(village.to_global(Vector3(at.x, 0.0, at.y)))
		check(not scene.blast.dig(&"home", place, 12.0, 4.0, 0.9), "no crater under it")
		# Beside it there may be a small one, that ends at the wall.
		var beside := at + Vector2(0.0, -(house["half"] as Vector2).y - 6.0).rotated(-float(house["turn"]))
		var there := world.get_place(village.to_global(Vector3(beside.x, 0.0, beside.y)))
		check(villages.get_free_radius(&"home", there) < 4.6, "the wall is near")
	check(villages.get_free_radius(&"home", Vector2(7.215, -177.36)) > 200.0, "the pad is far away")
	check(villages.get_free_radius(&"moon", MIDDLE) == INF, "not on the Moon")
	for i in 3:
		await tree.physics_frame
	# Solid: a ray from the front ends at the wall, not behind the house.
	var space := world.get_world_3d().direct_space_state
	for house: Dictionary in houses:
		var place: Transform3D = house["place"]
		var from := village.to_global(place * Vector3(0.9, 1.0, house["half"].y + 3.0))
		var to := village.to_global(place * Vector3(0.9, 1.0, 0.0))
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to))
		check(not hit.is_empty(), "house of kind %d is solid" % house["kind"])


func test_discovery_walking_boundary() -> void:
	scene.new_game()
	await _wait(func() -> bool: return villages.near.has(villages.get_home()), 240)
	var village: Village = villages.near[villages.get_home()]
	village.put_right()
	var nav: SurfaceNavigation = scene._navigation
	player.global_position = village.to_global(Vector3(171, 0, 0))
	scene._greet_village(0.2)
	check_equal(nav.places.size(), 1, "171 m away on foot")
	player.global_position = village.to_global(Vector3(169, 0, 0))
	scene._map.show()
	scene._greet_village(0.2)
	check_equal(nav.places.size(), 1, "map view is not a visit")
	scene._map.hide()
	scene._greet_village(0.2)
	check_equal(nav.places.size(), 2, "169 m away on foot")


func test_discover_on_foot() -> void:
	var village := await _visit(7.0, 7.0)
	var nav: SurfaceNavigation = scene._navigation
	await _wait(func() -> bool: return nav.places.size() > 1, 60)
	check_equal(nav.places.size(), 2, "only the base and the village just visited")
	var home := villages.get_home()
	var entry: Dictionary = villages.entries[home]
	var key := StringName("village_home_%d" % entry.seed)
	var found: SurfaceNavigation.Destination = nav.places.get(key)
	check(found != null, "village recorded by terrain seed")
	if not found:
		return
	check_equal(found.kind, &"discovered", "appears under Discovered")
	check_equal(found.title, village.title, "ordinary name")
	check_equal(found.place, Vector2(entry.latitude, entry.longitude), "village centre, not walker position")
	check(not scene._discover_village(home), "no second announcement")
	var panel = scene._destinations
	panel.open(null, true)
	var row := -1
	for i in panel._list.item_count:
		if panel._list.get_item_metadata(i) == key:
			row = i
	check(row >= 0, "in the list")
	if row < 0:
		panel.close()
		return
	panel._list.item_selected.emit(row)
	check(panel._rename.disabled and panel._delete.disabled, "discoveries are read-only")
	panel._select.pressed.emit()
	check(nav.destination == found and nav.visible, "can navigate back")
	check_equal(scene._saves.save("discovery", null), OK, "save the discovery")
	scene.new_game()
	check(not nav.places.has(key), "new game starts without discoveries")
	scene.load_game("discovery")
	check(nav.places.has(key) and scene._foot_destination == nav.places[key], "discovery and selection restored")
	check(not scene._discover_village(home), "no rediscovery after loading")
	Saves.delete("discovery")


func test_discovery_does_not_reveal_residents() -> void:
	people.fox_enabled = true
	people.fox_summer_count = villages.entries.size()
	var village := await _visit(7.0, 7.0)
	var nav: SurfaceNavigation = scene._navigation
	await _wait(func() -> bool: return people._wearing_foxes and nav.places.size() > 1, 60)
	check(people._wearing_foxes, "special population active")
	var saved: Array = nav.write().places
	check_equal(saved.size(), 1, "only the visited village is known")
	if not saved.is_empty():
		check_equal(saved[0].title, village.title, "same village name")
		check_equal(saved[0].kind, "discovered", "same destination group")
		check(not "fox" in JSON.stringify(saved).to_lower(), "no population hint")


func test_discover_from_low_flight() -> void:
	scene.new_game()
	scene.design = ReadyMade.get_design(&"Peregrine")
	scene.start_again()
	var nav: SurfaceNavigation = scene._navigation
	var aircraft: Vessel = scene.vessel
	var home := villages.get_home()
	var centre := world.get_place_transform(MIDDLE.x, MIDDLE.y, 0, 0)
	scene._select_destination(scene._home_base)
	scene._greet_village(0.2)
	check_equal(nav.places.size(), 1, "a parked plane cannot discover from the runway")
	# Altitude and horizontal range are separate, even when the slant distance exceeds 1 km.
	var high := centre * Vector3(0, 1100, 0)
	var far := centre * Vector3(1030, 800, 0)
	var close := centre * Vector3(950, 800, 0)
	check(home not in villages.below(far, 1000), "outside horizontal radius")
	check(home in villages.below(close, 1000), "inside horizontal radius")
	for point: Vector3 in [high, far, close]:
		aircraft.put(Transform3D(centre.basis, point))
		aircraft._change_state(Vessel.State.TOUCHING)
		if point == close:
			scene._map.show()
		scene._greet_village(0.2)
		check_equal(nav.places.size(), 1, "no discovery above the limit, out of range or with the map open")
	scene._map.hide()
	scene._greet_village(0.2)
	check_equal(nav.places.size(), 2, "a low flyover discovers the village")
	check("Discovered" in scene._said and Villages.HOME in scene._said, "named announcement")
	check(aircraft.surface_destination == scene._home_base, "no change to active guidance")
	var key := StringName("village_home_%d" % villages.entries[home].seed)
	if nav.places.has(key):
		scene._select_destination(nav.places[key])
		scene._greet_village(0.2)
		check_equal(nav.places.size(), 2, "passing again adds nothing")
	world.place(&"moon", MIDDLE.x, MIDDLE.y, 0.0)
	check(villages.below(Vector3.ZERO, 1000).is_empty(), "no Earth villages on the Moon")


func test_discovery_shared_names() -> void:
	var nav: SurfaceNavigation = scene._navigation
	var personal := nav.mark("Starfield", &"home", Vector2.ONE)
	var a := nav.discover(&"home", 1, "Starfield", Vector2(2, 3))
	var b := nav.discover(&"home", 2, "Starfield", Vector2(4, 5))
	check(a.title != b.title and a.title != personal.title, "distinct names in the menu")
	check(nav.discover(&"home", 1, "Starfield", a.place) == null, "same seed is not a new village")
	var saved := nav.write()
	saved.places[0].erase("kind") # N2 format.
	nav.read(saved)
	check_equal(nav.places[personal.id].kind, &"personal", "older marks remain editable")
	check_equal(nav.places[b.id].kind, &"discovered", "discovered type retained")
	check_equal(nav.places[a.id].place, a.place, "not merged by title")


func test_people() -> void:
	var village := await _visit(7.0, 7.0)
	check_equal(village.title, Villages.HOME, "its name")
	var there := people.people.filter(func(one: Spectator) -> bool: return one.visible)
	check(there.size() >= people.people.size() * (1.0 - people.sleepers) - 1, "%d people are there" % there.size())
	Engine.time_scale = 6.0
	var began: Array = there.map(func(one: Spectator) -> Vector3: return one.position)
	for i in 700:
		await tree.process_frame
		for one: Spectator in there:
			if one.tumble == null and i % 20 == 0:
				var free := people.keep_out(one.position)
				check(Vector2(free.x - one.position.x, free.z - one.position.z).length() < 0.5, "%s is in no wall" % one.who)
	var walked := 0
	for k in there.size():
		walked += int((there[k] as Spectator).position.distance_to(began[k]) > 4.0)
		check((there[k] as Spectator).position.length() < village.built + 30.0, "still in the village")
		check_near((there[k] as Spectator).position.y, people.get_ground(there[k].position), 0.3, "on the ground")
	check(walked >= 4, "%d of them have gone for a walk" % walked)
	# They say other things than those at the launch site.
	var shared := scene.people.shared_phrases as Phrases
	for occasion: StringName in [&"waving", &"launch", &"crash", &"glowing", &"blown_away", &"landed"]:
		var words := people.get_next_words("Greta", occasion)
		check(words != "" and not words in shared.get_lines(occasion), "their own words: %s" % words)
	# An explosion throws them over, and they get up again.
	var victim: Spectator = there[0]
	people._on_exploded(people.to_global(victim.position + Vector3(6.0, 0.0, 0.0)), 1.0e9)
	check(victim.tumble != null, "he is blown away")
	await _wait(func() -> bool: return victim.tumble == null, 3000)
	check(victim.tumble == null and victim.basis.y.dot(Vector3.UP) > 0.8, "and gets up again")


func test_a_ship_in_the_village() -> void:
	scene.new_game()
	scene.design = ReadyMade.get_design(&"Robin")
	scene.start_again()
	for i in 3:
		await tree.physics_frame
	# The lander, put down in a field at the edge of the village.
	var vessel: Vessel = scene.vessel
	for k in 3:
		vessel.activate_stage()
	vessel.core.throttle = 0.0
	for stage: Vessel in scene.fleet.get_stages():
		scene.fleet.remove(stage)
	vessel._process(0.0)
	var place := MIDDLE + Vector2(0.028, 0.02)
	world.place(&"home", place.x, place.y, 0.0)
	vessel.put(world.get_place_transform(place.x, place.y, 0.3 - vessel.lowest.y, 0.0))
	scene.pilot.autopilot = false
	Engine.time_scale = 3.0
	await _wait(func() -> bool: return people.event == Crowd.Event.READY or vessel.state == Vessel.State.DESTROYED, 3000)
	check(vessel.state != Vessel.State.DESTROYED, "it stands: %s" % vessel.state)
	check_equal(people.event, Crowd.Event.READY, "they have seen it, %.0f m from the well" % people.watched.length())
	check(people.village != null, "in the village")
	await _wait(func() -> bool:
		return people.people.filter(func(one: Spectator) -> bool: return one.visible and Vector2(one.position.x - people.watched.x, one.position.z - people.watched.z).length() < 40.0).size() >= 5, 6000)
	var around := people.people.filter(func(one: Spectator) -> bool: return one.visible and Vector2(one.position.x - people.watched.x, one.position.z - people.watched.z).length() < 40.0)
	check(around.size() >= 5, "%d of them stand around it" % around.size())
	check_equal(people._get_occasion(around[0]), &"landed", "Is that thing yours?")


func test_works() -> void:
	var works: Array = villages.works
	var count := [0, 0, 0, 0]
	for entry: Dictionary in works:
		count[entry["kind"]] += 1
		check(entry["kind"] != Works.Kind.SOLAR or absf(entry["latitude"]) < 46.0, "solar towers only where the sun is high")
	for kind in 4:
		check(count[kind] >= 20, "%d of kind %d" % [count[kind], kind])
	# On level, dry ground, and not one in the other.
	for entry: Dictionary in works.slice(0, 60):
		world.place(&"home", entry["latitude"], entry["longitude"], 0.0)
		var here := world.get_height()
		check(here > 2.0, "dry")
		if entry["kind"] != Works.Kind.WIND:
			for k in 8:
				var beside := Vector3(sin(k * TAU / 8.0), 0.0, cos(k * TAU / 8.0)) * float(entry["size"]) * 0.75
				check(absf(world.get_height_of(world.get_ground(beside)) - here) < 0.6, "level")
		for other: Dictionary in works + villages.entries:
			if other == entry:
				continue
			var way := Vector2(entry["latitude"] - other["latitude"], wrapf(entry["longitude"] - other["longitude"], -180.0, 180.0) * cos(deg_to_rad(entry["latitude"])))
			if way.length() < 1.0:
				check(deg_to_rad(way.length()) * 200000.0 > (float(entry["size"]) + float(other["size"])) * 0.9, "room between them")


func test_works_are_solid_and_stay() -> void:
	scene.new_game()
	await _wait(func() -> bool: return villages.near_works.size() >= 5, 400)
	var kinds := {}
	for plant: Works in villages.near_works.values():
		await _wait(func() -> bool: return plant._steps.is_empty(), 200)
		kinds[plant.kind] = plant
		plant.put_right()
	check_equal(kinds.size(), 4, "one of each kind near the launch site")
	for i in 3:
		await tree.physics_frame
	var space := world.get_world_3d().direct_space_state
	# Approach across every side of the open works, away from equipment
	# and the former gate. Test at walking height, above the slab.
	for kind in [Works.Kind.FACTORY, Works.Kind.NUCLEAR]:
		var works_site: Works = kinds[kind]
		var apron: Rect2 = works_site._entry.slabs[0]
		for normal: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
			# The factory yard has a lamp at (8, 42), in the 16 m approach.
			var along := 26.0 if kind == Works.Kind.FACTORY else 16.0
			var offset := normal * apron.size * 0.5 + normal.orthogonal() * along
			var edge := apron.get_center() + offset
			var at := Vector3(edge.x, works_site._top + 1.25, edge.y)
			var across := Vector3(normal.x, 0.0, normal.y) * 2.5
			var approach := PhysicsRayQueryParameters3D.create(works_site.to_global(at + across), works_site.to_global(at - across))
			check(space.intersect_ray(approach).is_empty(), "open perimeter %d on %s" % [kind, normal])
	# From above on the hall, the solar tower, a cooling tower's wall, and on a nacelle.
	var mast: Vector2 = kinds[Works.Kind.WIND]._entry["masts"][0]
	for spot: Array in [[Works.Kind.FACTORY, Vector2(-34.0, -22.0), 8.0], [Works.Kind.SOLAR, Vector2(0.0, 0.0), 60.0], [Works.Kind.SOLAR, Vector2(-17.5, 11.0), 8.0],
			[Works.Kind.NUCLEAR, Vector2(-48.0, 14.0), 30.0], [Works.Kind.NUCLEAR, Vector2(-50.0 + 16.3, -80.7), 40.0], [Works.Kind.WIND, mast, 58.0]]:
		var plant: Works = kinds[spot[0]]
		var ground := plant.get_ground(spot[1].x, spot[1].y)
		var from := plant.to_global(Vector3(spot[1].x, ground + 130.0, spot[1].y))
		var to := plant.to_global(Vector3(spot[1].x, ground, spot[1].y))
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to))
		check(not hit.is_empty() and plant.to_local(hit["position"]).y - ground > spot[2], "kind %d is solid at %s" % [spot[0], spot[1]])
		check(not scene.blast.dig(&"home", world.get_place(to), 15.0, 5.0, 0.9), "no crater under it")


func test_talk_in_a_village() -> void:
	await _visit(7.0, 7.0)
	people.set_process(false)
	people.speech_chance_player = 0.0
	people.speech_chance_rocket = 0.0
	people.balloons.clear()
	for person in people.people:
		person.visible = false
	var listener := people.people[0]
	listener.show()
	listener.global_position = player.global_position + player.get_forward() * 2.0
	listener._greeted = 100.0
	player._pitch = -0.1
	scene._said_left = 0.0
	await tree.physics_frame
	await tree.process_frame
	await tree.process_frame
	check_equal(scene._talk_target, listener, "villager under the camera")
	check(listener.given_name in scene._hint.text, "talk hint uses local first name")
	var press := InputEventAction.new()
	press.action = &"talk"
	press.pressed = true
	tree.root.push_input(press)
	await tree.physics_frame
	await tree.process_frame
	check_equal(people.balloons.size(), 1, "requested village greeting")
	if not people.balloons.is_empty():
		check_equal(people.balloons[0]["who"], listener, "the selected villager answers")
		check(people.balloons[0]["words"] in people.shared_phrases.waving, "uses the village phrases")
	# Ask the same person again after switching the test village's climate.
	people.village.is_cold = true
	people.somebody_waves(listener, true)
	check_equal(people.balloons.size(), 1, "a direct reply replaces the previous greeting")
	if not people.balloons.is_empty():
		check(people.balloons[0].words in people.cold_phrases.waving, "asked greeting uses cold phrases")
	people.balloons.clear()
	people.event = Crowd.Event.WAITS
	people.speech_chance_rocket = 1.0
	people.speech_chance_player = 1.0
	people.somebody_waves(listener)
	check_equal(people.balloons.size(), 1, "spontaneous comment beside a landed ship")
	if not people.balloons.is_empty():
		check(people.balloons[0].words in people.cold_phrases.landed, "cold landing list beats cold greeting")


func test_cold_phrase_overrides() -> void:
	var village := await _visit(7.0, 7.0)
	people.set_process(false)
	people.winter_everywhere = true
	check_equal(people._get_phrases("Greta", &"waving"), people.shared_phrases, "coats alone do not change dialogue")
	village.is_cold = true
	var cold := Phrases.new()
	people.cold_phrases = cold
	cold.waving.append("cold greeting")
	for occasion: StringName in [&"launch", &"crash", &"glowing", &"blown_away", &"landed", &"waving"]:
		var lines: Array[String] = cold.get(occasion)
		lines.clear()
		check_equal(people._get_phrases("Greta", occasion), people.shared_phrases, "%s: empty cold list" % occasion)
		check(people.get_next_words("Greta", occasion) in people.shared_phrases.get_lines(occasion), "%s: matching regular list" % occasion)
		lines.append("cold " + String(occasion))
		check_equal(people.get_next_words("Greta", occasion), lines[0], "%s: one line is enough" % occasion)
	people.cold_phrases = null
	check_equal(people._get_phrases("Greta", &"landed"), people.shared_phrases, "missing resource uses normal selection")


func test_fox_village_selection() -> void:
	check(people.fox_enabled, "fox villages enabled in the playable scene")
	check_equal(people.fox_seed, 42, "independent fox seed")
	check_equal(people.fox_summer_count, 9, "temperate default")
	check_equal(people.fox_winter_count, 12, "winter default")
	people.fox_enabled = false
	people._choose_fox_villages()
	check(people._fox_villages.is_empty(), "off overrides both counts")
	people.fox_enabled = true
	people._choose_fox_villages()
	var original := people._fox_villages.duplicate()
	var cold := 0
	for index: int in original:
		if absf(villages.entries[index]["latitude"]) > Village.COLD:
			cold += 1
	check_equal(cold, 12, "twelve winter villages")
	check_equal(original.size() - cold, 9, "nine temperate villages")
	people.fox_seed = 83
	people._choose_fox_villages()
	check(people._fox_villages != original, "a different population seed changes the picks")
	people.fox_seed = 42
	people._choose_fox_villages()
	check_equal(people._fox_villages, original, "same seed restores the same villages")
	people.fox_summer_count = 0
	people._choose_fox_villages()
	check_equal(people._fox_villages.size(), 12, "winter only")
	for index: int in people._fox_villages:
		check(original.has(index) and absf(villages.entries[index]["latitude"]) > Village.COLD, "winter choices unchanged")
	people.fox_winter_count = 0
	people._choose_fox_villages()
	check(people._fox_villages.is_empty(), "both counts may be zero")
	people.fox_summer_count = 10000
	people._choose_fox_villages()
	var available := villages.entries.filter(func(entry: Dictionary) -> bool: return absf(entry["latitude"]) <= Village.COLD)
	check_equal(people._fox_villages.size(), available.size(), "no overflow into the other climate")


func _wait_for_cast() -> void:
	var mixed := false
	for tick in 1800:
		if people.population_ready():
			break
		for person in people._staged:
			mixed = mixed or person.is_visible_in_tree() or person in people.people
		for person in people.people:
			mixed = mixed or person.resident_id.begins_with("fox/") != people._wearing_foxes
		await tree.process_frame
	check(not mixed, "no mixed or partially staged cast exposed during a switch")
	check(people.population_ready(), "the selected crowd finished loading")


func _local_cast() -> Array:
	var cast := []
	for person in people.people:
		cast.append([person.resident_id, person.given_name, person._figure.scene_file_path])
	return cast


func _check_cast(fox: bool, winter: bool) -> void:
	var village_seed: int = villages.entries[people._village_number].seed
	var requested := people.daytime_count(villages.entries[people._village_number]["size"])
	var expected := VillageRoster.build(village_seed, people.village.is_cold, fox, requested)
	check_equal(people.people.size(), expected.size(), "requested population, capped by pool")
	var names := {}
	var ids := {}
	for i in mini(expected.size(), people.people.size()):
		var person := people.people[i]
		var entry := expected[i]
		ids[person.resident_id] = true
		names[person.given_name.to_lower()] = true
		check_equal(person.resident_id, entry.id, "resident ID")
		check_equal(person.given_name, entry.name, "regional first name")
		check_equal(person._figure.scene_file_path, entry.winter if winter else entry.summer, "correct model and outfit")
		check_equal(person._wears_winter, winter, "correct season from the first visible frame")
	check_equal(ids.size(), expected.size(), "no duplicate identities")
	check_equal(names.size(), expected.size(), "no duplicate names")


func _start_clustered(terrain_first := false, trial_homes := 0) -> int:
	scene.free()
	scene = preload("res://world/first_flight.tscn").instantiate()
	world = scene.get_node("World")
	world.pixels_per_cell = 30.0
	player = scene.get_node("Player")
	villages = scene.villages
	people = scene.villagers
	var original_folder := Saves.folder
	var loaded: bool = scene.prepare_clustered_world(terrain_first, trial_homes)
	tree.root.add_child(scene)
	check(loaded and Saves.folder.begins_with(original_folder + "/clustered/"), "isolated clustered save folder")
	check(DirAccess.dir_exists_absolute(Saves.folder), "folder available before first autosave")
	if not loaded:
		return -1
	scene.new_game()
	var fixture := 3090523990 if terrain_first else 416514628
	var town := villages.entries.find_custom(func(entry: Dictionary) -> bool: return entry.seed == fixture)
	check(town >= 0, "cached control town")
	return town


# Projected points are the exact Vector2 keys used by Villagers._street_node.
func _connected_routes(paths: Array) -> bool:
	var junctions := {}
	for i in paths.size():
		for point: Vector2 in paths[i]:
			junctions.get_or_add(point, []).append(i)
	var visited := {}
	var queue := [0]
	while not queue.is_empty():
		var i: int = queue.pop_back()
		if visited.has(i):
			continue
		visited[i] = true
		for point: Vector2 in paths[i]:
			if junctions.has(point):
				queue.append_array(junctions[point])
				junctions.erase(point)
	return visited.size() == paths.size()


func test_landmark_rollout() -> void:
	if _start_clustered(true) < 0:
		return
	var examples := {}
	var totals := {}
	var works_by_seed := {}
	var works_count := [0, 0, 0, 0]
	for i in villages.works.size():
		var plant: Dictionary = villages.works[i]
		works_by_seed[plant.seed] = i
		works_count[plant.kind] += 1
	var buffered := 0
	var homes := 0
	var trails := 0
	var plants := 0
	for number in villages.entries.size():
		var town: Dictionary = villages.entries[number]
		homes += town.homes
		if not town.has("footprint"):
			continue
		var housing := {}
		var uses := {}
		for i in town.uses.size():
			var point: Vector2 = town.footprint[i]
			uses[point] = town.uses[i]
			if town.uses[i] == 3:
				housing[point] = true
		buffered += town.buffered
		for pad: Dictionary in town.platforms:
			var heavy: bool = (uses[pad.at] == 5 and town.demand.factory_m2 >= 175000) or (uses[pad.at] == 6 and town.demand.nuclear)
			var limit := 3 if heavy else 1
			var clear := true
			for x in range(-limit, limit + 1):
				for y in range(-limit, limit + 1):
					if x*x + y*y < 16 and housing.has(pad.at + Vector2(x,y) * 32):
						clear = false
			check(clear, "full buffer for %s at %s" % [town.seed, pad.at])
		for item: Dictionary in town.landmarks:
			var kind: int = item.kind + (item.variant if item.kind == 4 else 0)
			totals[kind] = totals.get(kind, 0) + 1
			trails += int(item.trail > 1)
			if kind >= 4:
				check(works_by_seed.has(item.seed), "full-sized works registered")
				plants += 1
			elif kind == 3:
				check(item.trail > 1, "mill has a path")
			else:
				check(item.blend >= 30 and item.blend <= 120 and item.edit <= 30, "bounded broad terrace")
				var model: Village.Kit = Village.Kit.large(item, town.demand.production)
				check(Rect2(-item.half, 2*item.half).encloses(model.clearance), "large shell fits platform")
			var spot: Vector3 = world.get_planet_transform() * (item.up * (villages._radius + item.height + 300))
			check_equal(villages.below(spot, 10).count(number), 1, "satellite discovers its owner")
			var score: float = (200 if item.trail > 1 else 0) + minf(town.homes, 60) - absf(item.latitude) * 0.75
			if kind == 0 and town.demand.production == "heavy_machinery":
				score += 100
			if kind == 3 and town.planted_m2 > 0:
				score += 100
			if not examples.has(kind) or score > examples[kind].score:
				examples[kind] = {"number": number, "site": item, "score": score}
	print("I18 ", totals, " works ", works_count, " paths ", trails, " buffer ", buffered, " homes ", homes)
	check_equal(totals.size(), 8, "all landmark families")
	check_equal(homes, 32573, "residential baseline")
	check(plants > 0 and buffered > 0, "landmarks and setback applied")
	if DisplayServer.get_name() == "headless" or not OS.has_environment("IGN_CAPTURE_LANDMARKS"):
		return
	player.leave()
	people.count = 0
	scene._screen.hide()
	var sheet: Image
	var approach_sheet: Image
	var sequence := [3, 0, 1, 2, 4, 5, 6, 7]
	for index in sequence.size():
		var kind: int = sequence[index]
		var number: int = examples[kind].number
		var item: Dictionary = examples[kind].site
		var entry: Dictionary = villages.entries[number]
		scene._walk_at({"body": "home", "latitude": item.latitude, "longitude": item.longitude, "heading": 0.0})
		scene._wait_for_sun(Vector2(24, 52))
		var works_id: int = works_by_seed.get(item.seed, -1)
		await _wait(func() -> bool: return villages.near.has(number) and (kind < 4 or villages.near_works.has(works_id)), 3000)
		if not villages.near.has(number) or (kind >= 4 and not villages.near_works.has(works_id)):
			check(false, "satellite streamed")
			return
		var owner: Village = villages.near[number]
		var node: Settlement
		if kind >= 4:
			node = villages.near_works[works_id]
		else:
			for building: Village in owner.outlying:
				if building.detached.seed == item.seed:
					node = building
		if not node:
			check(false, "landmark loaded")
			return
		await _wait(func() -> bool: return node._steps.is_empty(), 600)
		node.put_right()
		player.leave()
		scene._screen.hide()
		var camera := Camera3D.new()
		camera.far = 100000.0
		scene.add_child(camera)
		camera.make_current()
		var eye: Vector3 = Vector3(0.98, 0.78, 1.65) * item.half.y
		var target := Vector3(0, 4, 0)
		match kind:
			3:
				eye = Vector3(15, 12, 25)
				target.y = 7
			4: eye = Vector3(124,72,132)
			5: eye = Vector3(205,142,223)
			6: eye = Vector3(146,116,194)
			7: eye = Vector3(238,145,375)
		camera.global_position = node.to_global(eye)
		camera.look_at(node.to_global(target),node.global_basis.y)
		world.keep_solid_near(camera, 0.0)
		var rotor: Node3D
		if kind == 3:
			rotor = (node as Village)._sails
		elif kind == 7:
			var wind := node as Works
			check_equal(wind._rotors.size(), 5, "five turbines")
			rotor = wind._rotors.front()
		var before := rotor.basis if rotor else Basis.IDENTITY
		for frame in 12:
			await tree.process_frame
		await _wait(func() -> bool: return world.is_terrain_ready(), 6800)
		check(world.is_terrain_ready() and node.visible, "visible landmark")
		if rotor:
			check(not rotor.basis.is_equal_approx(before) and rotor.get_child(0) is AnimatableBody3D, "moving blade collision")
		if kind < 3:
			check(absf(node.get_ground(item.half.x-2,item.half.y-2)) < 0.25, "level industrial corner")
		check(villages.get_free_radius(&"home", Vector2(item.latitude,item.longitude)) <= 0, "protected footprint")
		print("Landmark ", kind, " town ", entry.seed, " seed ", item.seed, " edit ", item.edit, " trail ", item.trail)
		await RenderingServer.frame_post_draw
		var shot := tree.root.get_texture().get_image()
		var size := shot.get_size()
		if not sheet:
			sheet = Image.create(size.x * 2, size.y * 4, false, shot.get_format())
		sheet.blit_rect(shot, Rect2i(Vector2i.ZERO, size), Vector2i(index % 2, index >> 1)*size)
		# Compare long approaches to the large original plants with low passes
		# over the thermal array and an evening view of the combined range.
		var panel := [6, 7, 5, 2].find(kind)
		if panel >= 0:
			var approach: Vector3 = [Vector3(0, 9000, 450), Vector3(80, 360, 3000),
				Vector3(55, 85, 155), Vector3(85, 52, 145)][panel]
			if panel == 3:
				scene._wait_for_sun(Vector2(-5, -2))
			camera.global_position = node.to_global(approach)
			camera.look_at(node.to_global(target), node.global_basis.y)
			for frame in 14:
				await tree.process_frame
			await _wait(func() -> bool: return world.is_terrain_ready(), 6800)
			check(is_instance_valid(node) and node.visible and world.is_terrain_ready(), "approach stays loaded")
			if panel == 3:
				check((node as Village)._grow_lights[0].emission_energy_multiplier > 0.5, "regional lighting at dusk")
			await RenderingServer.frame_post_draw
			var view := tree.root.get_texture().get_image()
			if not approach_sheet:
				approach_sheet = Image.create(size.x * 2, size.y * 2, false, shot.get_format())
			approach_sheet.blit_rect(view, Rect2i(Vector2i.ZERO, size), Vector2i(panel % 2, panel >> 1)*size)
		camera.free()
	var output := "user://test/" if OS.has_feature("template") else "res://../docs/images/"
	check_equal(approach_sheet.save_jpg(ProjectSettings.globalize_path(output + "settlement_s8b_approaches.jpg"), 0.96), OK, "approaches")
	check_equal(sheet.save_jpg(ProjectSettings.globalize_path(output + "settlement_s8b_i18.jpg"), 0.96), OK, "flight inspection")


## S8b.11: only this site's housing changes. The four worlds have distinct
## save roots and share the exact same point of view, clock and crowd rules.
func test_larger_towns() -> void:
	var capture := DisplayServer.get_name() != "headless" and OS.has_environment("IGN_CAPTURE_LARGE_TOWNS")
	var sheet: Image
	var folders := {}
	var control_span := 0.0
	var sizes := [0, 150, 220, 350]
	for index in sizes.size():
		var requested: int = sizes[index]
		if _start_clustered(true, requested) < 0:
			return
		check(not folders.has(Saves.folder), "trial saves isolated")
		folders[Saves.folder] = true
		var number := villages.entries.find_custom(func(e: Dictionary) -> bool: return e.seed == 2493519492)
		if number < 0:
			check(false, "town fixture present")
			return
		var entry: Dictionary = villages.entries[number]
		check_equal(entry.homes, maxi(150, requested), "no count downgrade")
		check_equal(entry.clusters.size(), 7, "same neighbourhood count")
		check(_connected_routes(entry.walking), "every approach connected")
		if index == 0:
			control_span = entry.span_m
		else:
			check(entry.span_m > control_span, "larger span")
		scene._enable_arrivals()
		player.leave()
		scene._walk_at({"body": "home", "latitude": entry.latitude, "longitude": entry.longitude, "heading": 0.0})
		scene._wait_for_sun(Vector2(25, 55))
		await _check_arrival("relocate")
		await _wait(func() -> bool: return people._village_number == number and people.population_ready(), 2400)
		if not villages.near.has(number) or people._village_number != number:
			check(false, "town was not populated")
			return
		var centre: Village = villages.near[number]
		var identities := {}
		var districts := {}
		for person in people.people:
			identities[person.resident_id] = true
			districts[person.home_cluster] = true
		var demand := people.population_request(entry)
		var expected := VillageRoster.build(entry.seed, centre.is_cold, people._wearing_foxes, demand)
		check_equal(identities.size(), expected.size(), "distinct roster cap unchanged")
		check_equal(people.people.size(), identities.size(), "no duplicate residents")
		check_equal(districts.size(), 7, "residents in each neighbourhood")
		var homes := 0
		var worst := 0.0
		for part: Village in [centre] + centre.satellites:
			homes += part.plan.houses.size()
			check(part._body.get_shape_owners().size() >= part.plan.houses.size(), "physical houses present")
			for i in part.plan.houses.size():
				var house: Dictionary = part.plan.houses[i]
				var door: Vector2 = part.plan.ways[part.plan.street_count + i][0]
				var p: Vector3 = Vector3(door.x, house.place.origin.y, door.y) + house.place.basis.z * 1.37
				worst = maxf(worst, absf(part.get_ground(p.x, p.z) - p.y))
		check_equal(homes, entry.homes, "all residences streamed")
		check(worst < 0.01, "grounded doorways")
		print("S8b.11 trial ", requested, " span ", entry.span_m, " cells ", entry.footprint.size(), " paths ", entry.walking.size(),
			" residents ", identities.size(), "/", demand, " tread error ", worst, " nodes ", people._streets.get_point_count())
		if requested == 350:
			var slot := "s8b11_town_restore"
			check_equal(scene._saves.save(slot, null), OK, "save at trial town")
			scene.new_game()
			await _check_arrival("base")
			scene.load_game(slot)
			Saves.delete(slot)
			await _check_arrival("restore")
			check(villages.near.has(number), "restored trial town streamed")
			check_equal(villages.entries[number].homes, 350, "restore keeps overlay")
			check(world.get_place(player.global_position).distance_to(Vector2(entry.latitude, entry.longitude)) < 0.001, "restored at town centre")
			centre = villages.near[number]
		if capture:
			player.leave()
			scene._screen.hide()
			var camera := Camera3D.new()
			camera.far = 100000.0
			scene.add_child(camera)
			camera.make_current()
			camera.global_position = centre.to_global(Vector3(0, 835, 290))
			camera.look_at(centre.global_position, centre.global_basis.y)
			world.keep_solid_near(camera, 0.0)
			for frame in 12:
				await tree.process_frame
			await _wait(func() -> bool: return world.is_terrain_ready(), 6000)
			check(world.is_terrain_ready(), "flight terrain loaded")
			await RenderingServer.frame_post_draw
			var shot := tree.root.get_texture().get_image()
			var size := shot.get_size()
			if not sheet:
				sheet = Image.create(size.x * 2, size.y * 2, false, shot.get_format())
			sheet.blit_rect(shot, Rect2i(Vector2i.ZERO, size), Vector2i(index % 2, index >> 1) * size)
			camera.free()
		elif player.is_active():
			player.leave()
	if capture:
		var path := "res://../docs/images/settlement_s8b11.jpg"
		check_equal(sheet.save_jpg(ProjectSettings.globalize_path(path), 0.97), OK, "save comparison")


# S8b.12. Sample the installed seed-21 candidate, without forcing any
# settlement's roster or climate. The three-seed geometry audit runs offline.
func test_acceptance_hemispheres() -> void:
	if _start_clustered(true) < 0:
		return
	people._choose_fox_villages()
	var capture := DisplayServer.get_name() != "headless" and OS.has_environment("IGN_CAPTURE_ACCEPTANCE")
	var sheet: Image
	for row in 4:
		var north := row < 2
		var fox := row % 2 == 1
		var chosen := -1
		var best := -INF
		for i in villages.entries.size():
			var e: Dictionary = villages.entries[i]
			if not e.has("footprint") or (e.latitude > 0) != north or people._fox_villages.has(i) != fox:
				continue
			var score := minf(70, e.homes) - absf(absf(e.latitude) - (51 if north else 24))
			if score > best:
				chosen = i
				best = score
		if chosen < 0:
			check(false, "missing hemisphere and roster combination")
			return
		var entry: Dictionary = villages.entries[chosen]
		if player.is_active():
			player.leave()
		scene._walk_at({"body": "home", "latitude": entry.latitude, "longitude": entry.longitude, "heading": 0.0})
		scene._wait_for_sun(Vector2(16, 52))
		await _wait(func() -> bool: return villages.near.has(chosen) and people._village_number == chosen and people.population_ready() and world.is_solid_near(player), 4000)
		if not villages.near.has(chosen) or people._village_number != chosen or not people.population_ready():
			check(false, "population failed to stream at %d" % entry.seed)
			return
		var town: Village = villages.near[chosen]
		check(people._wearing_foxes == fox and people.people.size() > 0, "natural roster in hemisphere")
		check(world.is_solid_near(player), "walkable ground")
		check_equal(villages.below(town.to_global(Vector3(0, 450, 0)), 20).count(chosen), 1, "one aerial identity")
		var ids := {}
		for person in people.people:
			ids[person.resident_id] = true
			check(String(person.resident_id).begins_with("fox/") == fox, "regional character model")
			check(person._wears_winter == town.is_cold, "seasonal outfit")
		check_equal(ids.size(), people.people.size(), "unique residents")
		print("HEMISPHERE ", entry.seed, " latitude ", entry.latitude, " fox ", fox, " residents ", ids.size())
		if not capture:
			continue
		player.leave()
		scene._screen.hide()
		var camera := Camera3D.new()
		camera.far = 100000.0
		scene.add_child(camera)
		camera.make_current()
		var closest := Transform3D.IDENTITY
		var distance := INF
		for house: Dictionary in town.plan.houses:
			var place: Transform3D = house.place
			if place.origin.length() < distance:
				distance = place.origin.length()
				closest = place
		for col in 2:
			var eye := closest * Vector3(6, 0, 15) if col == 0 else Vector3(60, 215, 218)
			var target := closest * Vector3(0, 1.6, 2) if col == 0 else Vector3.ZERO
			if col == 0:
				eye.y = town.get_ground(eye.x, eye.z) + 1.75
			camera.global_position = town.to_global(eye)
			camera.look_at(town.to_global(target), town.global_basis.y)
			world.keep_solid_near(camera, 12.0 if col == 0 else 0.0)
			for frame in 10:
				await tree.process_frame
			await _wait(func() -> bool: return world.is_terrain_ready(), 6500)
			check(world.is_terrain_ready() and town.visible, "terrain and settlement visible")
			await RenderingServer.frame_post_draw
			var shot := tree.root.get_texture().get_image()
			var size := shot.get_size()
			if not sheet:
				sheet = Image.create(size.x * 2, size.y * 4, false, shot.get_format())
			sheet.blit_rect(shot, Rect2i(Vector2i.ZERO, size), Vector2i(col, row) * size)
		camera.free()
	if capture:
		var path := "user://test/settlement_s8b12.jpg" if OS.has_feature("template") else "res://../docs/images/settlement_s8b12.jpg"
		check_equal(sheet.save_jpg(ProjectSettings.globalize_path(path), 0.96), OK, "acceptance views")


## S9: verify the real packaged world, not a development or regenerated cache.
func test_release_catalogues() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(x: IgnBodyDef) -> bool: return x.id == &"home")[0]
	for adaptive in [false, true]:
		var terrain := home.terrain.duplicate() as IgnTerrainDef
		var opts := {"cache": "require", "terrain_first": adaptive, "summary": true, "metrics": true}
		var plans := terrain.plan_settlements(home.radius_km, 100000, opts)
		var info := terrain.settlement_cache_info()
		check_equal(info.status, "bundled", "no local cache fallback")
		var placed := 0
		var homes := 0
		for p: Dictionary in plans:
			if p.placed:
				placed += 1
				homes += p.homes
		check_equal(plans.size(), 924, "seed 21 candidates")
		check_equal(placed, 857 if adaptive else 851, "placed towns")
		check_equal(homes, 32573 if adaptive else 32068, "placed homes")
		check_equal(hash(plans), 742164172 if adaptive else 3205717785, "approved metrics fingerprint")
		print("S9 catalogue ", info.status, " ", placed, " towns, ", homes, " houses, fingerprint ", hash(plans))


## Launch twice with IGN_S9_RESTART=write then read. Only test-profile saves.
func _release_restart() -> void:
	var mode := OS.get_environment("IGN_S9_RESTART")
	if mode not in ["write", "read"]:
		check(false, "unknown restart phase")
		return
	var adaptive := OS.get_environment("IGN_S9_WORLD") == "terrain-first"
	var number := _start_clustered(adaptive)
	if number < 0:
		return
	var entry: Dictionary = villages.entries[number]
	var outer: Dictionary = entry.clusters.back()
	var slot := "s9_restart"
	var key := StringName("village_home_%d" % entry.seed)
	scene._enable_arrivals()
	if mode == "write":
		player.leave()
		scene._walk_at({"body": "home", "latitude": outer.latitude, "longitude": outer.longitude, "heading": 0.0})
		scene._wait_for_sun(Vector2(30, 65))
		await _check_arrival("relocate")
		scene._discover_village(number)
		scene._select_destination(scene._navigation.places[key])
	else:
		if Saves.read_file(slot).is_empty():
			check(false, "missing prior process save")
			return
		scene.load_game(slot)
		await _check_arrival("restore")
	await _wait(func() -> bool: return people._village_number == number and people.population_ready(), 3000)
	check(people._village_number == number and people.population_ready(), "loaded residents")
	check(scene._navigation.places.has(key) and scene._foot_destination == scene._navigation.places[key], "persisted navigation")
	check(world.get_place(player.global_position).distance_to(Vector2(outer.latitude, outer.longitude)) < 0.001, "persisted position")
	if mode == "write":
		check_equal(scene._saves.save(slot, null), OK, "save for next process")
	var stored: Dictionary = Saves.read_file(slot).sections.flight.data
	check_equal(stored.settlement_key, scene._saves.settlement_key, "save belongs to this world")
	check_equal(stored.residents.seed, entry.seed, "resident town seed")
	check_equal(people.people.size(), stored.residents.positions.size(), "same population")
	for person in people.people:
		check(stored.residents.positions.has(person.resident_id), "persistent identity")
	print("S9 restart ", mode, " ", entry.seed, " residents ", people.people.size(), " cast ", hash(_local_cast()))


func test_terrain_first_routes() -> void:
	if _start_clustered(true) < 0:
		return
	var adapted := 0
	var broken := []
	var routes := 0
	for town: Dictionary in villages.entries:
		if not town.has("walking"):
			continue
		adapted += 1
		var wanted: int = town.demand.productive_m2
		check(town.farm_passes <= 16 and town.initial_crop_m2 <= town.planted_m2, "bounded farm improvement")
		check(town.planted_m2 <= 1.2 * wanted, "no surplus beyond tolerance")
		check(is_equal_approx(town.crop_shortfall_m2, maxf(0, wanted - town.planted_m2)), "net farm shortfall")
		var beds := 0
		for landmark: Dictionary in town.landmarks:
			beds += landmark.units * 24
		var occupied := {}
		var fits := true
		for pad: Dictionary in town.platforms:
			if pad.kind in [&"glass", &"polar"]:
				beds += 24
			var module: Village.Kit = Village.Kit.prototype(pad.kind)
			var half: Vector2 = pad.half
			var bench := Rect2(-half, half * 2)
			var footprint := module.clearance.grow(-Village.Kit.CLEARANCE)
			if not bench.encloses(footprint) or occupied.has(pad.cell):
				fits = false
			occupied[pad.cell] = true
		for pad: Dictionary in town.platforms:
			if occupied.has(pad.lane) or occupied.has(pad.gate):
				fits = false
		if town.demand.cultivation != "outdoor":
			check(is_equal_approx(town.planted_m2, beds * 1.29 * 8.5), "only fitted crop beds credited")
		check(fits, "separate lanes and supported kit for %d" % town.seed)
		routes += town.walking.size()
		if not _connected_routes(town.walking):
			broken.append(town.seed)
	print("Terrain-first towns ", adapted, ", routes ", routes, ", disconnected ", broken.size(), " ", broken.slice(0, 6))
	check(adapted > 0 and broken.is_empty(), "each adaptive town has a single walking network")


func test_outdoor_parcels() -> void:
	if _start_clustered(true) < 0:
		return
	var eligible := 0
	var remnants := 0
	var fixture := -1
	var outdoor := 0
	var served := 0
	for index in villages.entries.size():
		var town: Dictionary = villages.entries[index]
		if not town.has("footprint") or town.demand.cultivation != "outdoor":
			continue
		outdoor += 1
		var prior := eligible
		check(not town.demand.parcel_climate in ["cold", "snowy"], "no outdoor cold brief")
		var cells := {}
		for i in town.uses.size():
			if town.uses[i] == 4:
				cells[town.footprint[i]] = true
		if town.seed == 4067578864:
			fixture = index
			check(cells.size() > 44, "extends the hillside reservation")
			check(absf(town.planted_m2 - 45000) <= 9000, "net outdoor target")
		while not cells.is_empty():
			var stack := [cells.keys()[0]]
			var size := 0
			while not stack.is_empty():
				var p: Vector2 = stack.pop_back()
				if not cells.erase(p):
					continue
				size += 1
				for side: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
					stack.append(p + side * 32)
			if size >= 12:
				eligible += 1
			else:
				remnants += 1
		served += int(eligible > prior)
	print("Outdoor requests ", outdoor, ", sites with eligible land ", served, ", large contiguous blocks ", eligible, ", grass remnants ", remnants)
	check(fixture >= 0 and eligible > 0, "outdoor control site")
	if fixture < 0:
		return
	var entry: Dictionary = villages.entries[fixture]
	player.leave()
	scene._walk_at({"body": "home", "latitude": entry.latitude, "longitude": entry.longitude, "heading": 0.0})
	scene._wait_for_sun(Vector2(32, 57))
	await _wait(func() -> bool: return villages.near.has(fixture), 1600)
	if not villages.near.has(fixture):
		check(false, "farm streamed")
		return
	var site: Village = villages.near[fixture]
	var low := INF
	var high := -INF
	for i in entry.uses.size():
		if entry.uses[i] == 4:
			var p: Vector2 = entry.footprint[i]
			var level := site.get_ground(p.x, p.y)
			low = minf(low, level)
			high = maxf(high, level)
	print("S8b.6b reservation relief m ", high - low)
	check(high - low > 2.0, "sloping farm")
	if DisplayServer.get_name() == "headless" or not OS.has_environment("IGN_CAPTURE_FARM"):
		return
	player.leave()
	people.count = 0
	scene._screen.hide()
	var camera := Camera3D.new()
	camera.far = 100000.0
	scene.add_child(camera)
	camera.make_current()
	var sheet: Image
	var views := [
		[Vector3(130, 300, 90), Vector3(120, 0, 0)],
		[Vector3(343, 89, 140), Vector3(155, 0, 0)],
		[Vector3(134, 8, 5), Vector3(187, 1, 0)],
		[Vector3(207, 2, 61), Vector3(154, 0, 93)]]
	for i in views.size():
		var eye: Vector3 = views[i][0]
		var target: Vector3 = views[i][1]
		eye.y += site.get_ground(eye.x, eye.z)
		target.y += site.get_ground(target.x, target.z)
		camera.global_position = site.to_global(eye)
		camera.look_at(site.to_global(target), site.global_basis.y)
		world.keep_solid_near(camera, 14.0 if i >= 2 else 0.0)
		for frame in 8:
			await tree.process_frame
		await _wait(func() -> bool: return world.is_terrain_ready(), 5000)
		check(world.is_terrain_ready(), "field view %d" % i)
		await RenderingServer.frame_post_draw
		var shot := tree.root.get_texture().get_image()
		var size := shot.get_size()
		if i == 0:
			sheet = Image.create(size.x * 2, size.y * 2, false, shot.get_format())
		sheet.blit_rect(shot, Rect2i(Vector2i.ZERO, size), Vector2i(i % 2, i >> 1) * size)
	var path := "res://../docs/images/settlement_s8b6e_fields.jpg"
	check_equal(sheet.save_jpg(ProjectSettings.globalize_path(path), 0.97), OK, "save field review")


## Same agricultural brief and fitted count; use the real comparison world.
func test_greenhouse_climates() -> void:
	if _start_clustered(true) < 0:
		return
	var totals := {&"glass": 0, &"polar": 0}
	var fixtures := [4061729609, 1576312142]
	for town: Dictionary in villages.entries:
		if not town.has("platforms"):
			continue
		check(town.regional_grid and not town.has("utility_routes"), "implicit underground grid")
		for item: Dictionary in town.landmarks:
			if item.units:
				check_equal(item.kind, 2 if town.demand.cultivation == "insulated" else 1, "climate appropriate range")
				totals[&"glass" if item.kind == 1 else &"polar"] += item.units
		for pad: Dictionary in town.platforms:
			if not totals.has(pad.kind):
				continue
			var polar: bool = pad.kind == &"polar"
			check_equal(town.demand.cultivation, "insulated" if polar else "glasshouse", "climate selects covered type")
			check(town.demand.lighting_required, "covered growing has a lighting demand")
			if town.demand.parcel_climate == "snowy":
				check(polar and town.demand.nuclear_required, "snowy briefs need insulation and nuclear heat")
			totals[pad.kind] += 1
	print("S8b.6c/d covered modules ", totals)
	var capture := DisplayServer.get_name() != "headless" and OS.has_environment("IGN_CAPTURE_GREENHOUSES")
	var sheet: Image
	for column in fixtures.size():
		var kind := &"glass" if column == 0 else &"polar"
		var kit: Village.Kit = Village.Kit.prototype(kind)
		var number := villages.entries.find_custom(func(e: Dictionary) -> bool: return e.seed == fixtures[column])
		if number < 0:
			check(false, "comparison site present")
			return
		var entry: Dictionary = villages.entries[number]
		check_equal(entry.demand.productive_m2, 15000, "matched growing demand")
		check_equal(entry.demand.parcel_climate, "warm" if column == 0 else "snowy", "climate fixture")
		check_equal(kit.shell.get_surface_count(), 2 if column == 0 else 1, "glass only on commercial exterior")
		check(kit.lamps != null and not kit.lamps.get_faces().is_empty(), "light fixtures")
		if column == 0:
			var glass: StandardMaterial3D = kit.shell.surface_get_material(1)
			check(glass.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA and glass.albedo_color.a < 0.5, "transparent panels")
		else:
			check(kit.bounds.end.y > 12, "extraction fans above snow roof")
		player.leave()
		scene._walk_at({"body": "home", "latitude": entry.latitude, "longitude": entry.longitude, "heading": 0.0})
		scene._wait_for_sun(Vector2(16, 43))
		await _wait(func() -> bool: return villages.near.has(number), 1800)
		if not villages.near.has(number):
			check(false, "covered farm streamed")
			return
		var site: Village = villages.near[number]
		var consolidated := 0
		for landmark: Dictionary in entry.landmarks:
			consolidated += landmark.units
		check(site.regional_grid, "served by shared grid")
		var farms: Array[Transform3D] = []
		var middle := Vector3.ZERO
		for asset: Dictionary in site.district_modules:
			if asset.kind == kind:
				farms.append(asset.place)
				middle += asset.place.origin
		check_equal(farms.size() + consolidated, 57, "equal fitted growing capacity")
		check(absf(entry.planted_m2 - 15000) < 1.0, "matched productive bed area")
		if farms.is_empty() or site._grow_lights.is_empty():
			check(false, "lit greenhouse district")
			return
		middle /= farms.size()
		var focus := farms.front() as Transform3D
		for place in farms:
			if place.origin.distance_to(middle) < focus.origin.distance_to(middle):
				focus = place
		site.shine(0, 1)
		var day := site._grow_lights[0].emission_energy_multiplier
		site.shine(1, 0.16)
		check(site._grow_lights[0].emission_energy_multiplier > day, "stronger lighting after sunset")
		await tree.physics_frame
		var space := site.get_world_3d().direct_space_state
		for place in farms:
			var frame := site.global_transform * place
			var landing := place * kit.datum
			check(absf(landing.y - site.get_ground(landing.x, landing.z) - 0.06) < 0.01, "entry at grade")
			for ray in [[Vector3(5, 2, 14), Vector3(5, 2, 8)], [Vector3(6, 16, 1), Vector3(6, 2, 1)]]:
				var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(frame * ray[0], frame * ray[1]))
				check(hit.get("collider") == site._body, "wall and roof collision " + kind)
		print("Greenhouse ", kind, " seed ", entry.seed, " sun ", world.get_sun_elevation(), " centre ", middle, " focus ", focus)
		if not capture:
			continue
		player.leave()
		people.count = 0
		scene._screen.hide()
		var camera := Camera3D.new()
		camera.far = 100000.0
		scene.add_child(camera)
		camera.make_current()
		var views := [
			[middle + Vector3(70, 220, 130), middle],
			[focus * Vector3(12, 2, 25), focus * Vector3(0, 3.5, 8)],
			[focus * Vector3(-16, 10, 25), focus * Vector3(0, 3, 2)]]
		for row in views.size():
			if row == 2:
				scene._wait_for_sun(Vector2(-6, -2))
			var eye: Vector3 = views[row][0]
			if row == 1:
				eye.y = site.get_ground(eye.x, eye.z) + 1.8
			camera.global_position = site.to_global(eye)
			camera.look_at(site.to_global(views[row][1]), site.global_basis.y)
			world.keep_solid_near(camera, 12.0 if row == 1 else 0.0)
			for frame in 12:
				await tree.process_frame
			await _wait(func() -> bool: return world.is_terrain_ready(), 5200)
			check(world.is_terrain_ready(), "greenhouse terrain streamed")
			print(kind, " view ", row, " sun ", world.get_sun_elevation(), " illumination ", site._grow_lights[0].emission_energy_multiplier)
			await RenderingServer.frame_post_draw
			var shot := tree.root.get_texture().get_image()
			var size := shot.get_size()
			if not sheet:
				sheet = Image.create(size.x * 2, size.y * 3, false, shot.get_format())
			sheet.blit_rect(shot, Rect2i(Vector2i.ZERO, size), Vector2i(column, row) * size)
		camera.free()
	if capture:
		var path := "res://../docs/images/settlement_s8bi8.jpg"
		check_equal(sheet.save_jpg(ProjectSettings.globalize_path(path), 0.97), OK, "save greenhouse review")


# Each control uses the existing terrain-first catalogue. Capture at two
# flight heights without overlays. Run the stages individually or together.
const PRODUCTION_SITES := {
	"i3": [4137691550],
	"i4": [3160894376, 3194915444],
	"i5": [3090523990, 2915115862],
	"i6": [260016671, 2450809224],
}


func test_integrated_districts() -> void:
	if _start_clustered(true) < 0:
		return
	var total := 0
	var access := 0
	var regional := 0
	var suppliers := []
	var processors := []
	var candidates := 0
	var no_lots := 0
	for town: Dictionary in villages.entries:
		if not town.has("platforms"):
			continue
		if town.planted_m2 > 0:
			suppliers.append(Villages._get_up(town))
		var recipes := Village.Kit.factory_recipes(town)
		if recipes.is_empty():
			no_lots += int(town.demand.production != "none")
			continue
		if town.demand.production == "food_processing":
			processors.append(Villages._get_up(town))
		var net := Village.Kit.distribution(town, recipes)
		check_equal(net.access, recipes.size(), "access to every factory loading end")
		check(town.regional_grid, "industrial service on shared grid")
		access += net.access
		regional += 1
		total += recipes.size()
		candidates += Village.Kit.transfer_pairs(town, recipes).size()
	var within := 0
	for p: Vector3 in processors:
		for f: Vector3 in suppliers:
			if p.distance_to(f) * villages._radius <= 30000:
				within += 1
				break
	print("I9 access ", access, "/", total, " grid districts ", regional, " bridge candidates ", candidates,
		" farms within 30 km ", within, "/", processors.size(), " unbuilt ", no_lots)
	var capture := DisplayServer.get_name() != "headless" and OS.has_environment("IGN_CAPTURE_INTEGRATION")
	var sheet: Image
	var fixtures := [4137691550, 1576312142, 1064240350]
	people.count = 0
	for row in fixtures.size():
		var number := villages.entries.find_custom(func(e: Dictionary) -> bool: return e.seed == fixtures[row])
		if number < 0:
			check(false, "district fixture present")
			return
		var entry: Dictionary = villages.entries[number]
		player.leave()
		scene._walk_at({"body": "home", "latitude": entry.latitude, "longitude": entry.longitude, "heading": 0.0})
		scene._wait_for_sun(Vector2(16, 48))
		await _wait(func() -> bool: return villages.near.has(number), 1800)
		if not villages.near.has(number):
			check(false, "district streamed")
			return
		var site: Village = villages.near[number]
		var focus := Vector3.ZERO
		var source := Transform3D.IDENTITY
		var first := Transform3D.IDENTITY
		var low := INF
		var high := -INF
		var count := 0
		var dock_error := 0.0
		var index := {}
		var roadside := Transform3D.IDENTITY
		var near_dock := INF
		for asset: Dictionary in site.district_modules:
			var place: Transform3D = asset.place
			index[asset.cell] = asset
			if asset.kind == &"nuclear":
				source = place
			if not (asset.kind == &"polar" if row == 1 else site.production_recipes.has(asset.cell)):
				continue
			if asset.kind in [&"elevator", &"test_rig", &"polar"]:
				first = place
			focus += place.origin
			count += 1
			low = minf(low, place.origin.y)
			high = maxf(high, place.origin.y)
			var kit: Village.Kit = Village.Kit.prototype(asset.kind)
			for part in kit.parts:
				if part.kind == &"dock":
					for x in [-0.5, 0.0, 0.5]:
						var p: Vector3 = place * (part.socket + Vector3.RIGHT * x * part.footprint.size.x)
						dock_error = maxf(dock_error, absf(site.get_ground(p.x, p.z) - p.y + 0.06))
		check(count > 0, "review district contains the intended buildings")
		focus /= maxi(1, count)
		check(dock_error < 0.1, "dock edge at platform grade")
		check_equal(site.distribution.access, site.production_recipes.size(), "loading lane access")
		if row == 0:
			check(entry.planted_m2 > 0 and entry.demand.parcel_climate == "warm" and entry.demand.production == "food_processing", "warm processing district")
		if row == 2:
			check(entry.homes <= 24 and high - low > 40 and count > 50, "small town, multi-elevation heavy works")
		if row == 1:
			check(site.regional_grid and entry.demand.nuclear_required and count > 0, "regional nuclear-backed heating")
		await tree.physics_frame
		var space := site.get_world_3d().direct_space_state
		var hero := first.origin
		var best := INF
		if row != 1:
			check(not site.transfers.is_empty(), "at least one roof transfer")
		for span in site.transfers:
			var p: Vector3 = span.mid
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(site.to_global(p + Vector3.UP * 2), site.to_global(p)))
			check(hit.get("collider") == site._body and span.clearance >= Village.ROAD_HEADROOM, "solid overhead transfer")
			var score := p.distance_to(focus)
			if row == 0 and (index[span.a].kind == &"elevator" or index[span.b].kind == &"elevator"):
				score -= 1000
			if score < best:
				best = score
				hero = p
				first = index[span.a].place
		for item: Dictionary in site.district_modules:
			if not (item.kind in [&"packing", &"cold_store", &"dispatch", &"high_bay"] if row != 1 else item.kind == &"polar"):
				continue
			var separation: float = item.place.origin.distance_to(hero)
			if separation < near_dock:
				near_dock = separation
				roadside = item.place
		check(near_dock < INF, "loading entrance available")
		print("I10 ", entry.seed, " homes ", entry.homes, " buildings ", count, " spread ", high-low,
			" transfers ", site.transfers.size(), " dock error ", dock_error, " focus ", focus, " hero ", hero)
		if not capture:
			continue
		player.leave()
		scene._screen.hide()
		var camera := Camera3D.new()
		camera.far = 100000.0
		scene.add_child(camera)
		camera.make_current()
		var far_offset: Vector3 = [Vector3(128, 210, 170), Vector3(85, 330, 180), Vector3(120, 325, 245)][row]
		var views := [[focus + far_offset, focus], [hero + Vector3(20, 14, 33), hero - Vector3.UP * 4],
			[hero + Vector3(27, 19, 45), hero - Vector3.UP * 4]]
		if row == 1:
			views[1] = [source * Vector3(19, 15, 27), source * Vector3(0, 6, 0)]
			views[2] = [first * Vector3(18, 9, 24), first * Vector3(0, 4, 3)]
		var street_eye := roadside * Vector3(4, 0, 23)
		street_eye.y = site.get_ground(street_eye.x, street_eye.z) + 1.75
		views.insert(2, [street_eye, roadside * Vector3(0, 4, 7)])
		for col in views.size():
			if col == 3:
				scene._wait_for_sun(Vector2(-5, -2))
			camera.global_position = site.to_global(views[col][0])
			camera.look_at(site.to_global(views[col][1]), site.global_basis.y)
			world.keep_solid_near(camera, 14.0 if col == 2 else 0.0)
			for frame in 10:
				await tree.process_frame
			await _wait(func() -> bool: return world.is_terrain_ready(), 5200)
			check(world.is_terrain_ready() and site.visible, "streamed district visible")
			if col == 3 and row != 1:
				check(not site._industrial_lamps.is_empty() and site._industrial_lamps[0].emission_energy_multiplier > 0.5, "lit conveyors and loading aprons")
			await RenderingServer.frame_post_draw
			var shot := tree.root.get_texture().get_image()
			var size := shot.get_size()
			if not sheet:
				sheet = Image.create(size.x * 4, size.y * 3, false, shot.get_format())
			sheet.blit_rect(shot, Rect2i(Vector2i.ZERO, size), Vector2i(col, row) * size)
		camera.free()
	if capture:
		var path := "res://../docs/images/settlement_s8b_i9_i10.jpg"
		check_equal(sheet.save_jpg(ProjectSettings.globalize_path(path), 0.97), OK, "district review")


func test_production_districts() -> void:
	if _start_clustered(true) < 0:
		return
	var installed := {}
	var waiting := {}
	var built := 0
	var grower := 0
	for town: Dictionary in villages.entries:
		if not town.has("platforms") or not Village.Kit.PRODUCTION.has(town.demand.production):
			continue
		var product: String = town.demand.production
		var recipes := Village.Kit.factory_recipes(town)
		check_equal(recipes, Village.Kit.factory_recipes(town), "deterministic factory choices")
		if recipes.is_empty():
			waiting[product] = waiting.get(product, 0) + 1
			continue
		installed[product] = installed.get(product, 0) + 1
		if product == "food_processing" and town.planted_m2 > 0:
			grower += 1
		var lots := {}
		for i in town.uses.size():
			lots[town.footprint[i]] = town.uses[i]
		for pad: Dictionary in town.platforms:
			if lots[pad.at] != 5:
				check(not recipes.has(pad.cell), "preserve non-factory uses")
				continue
			var kind: StringName = recipes[pad.cell]
			var retained: bool = kind == pad.kind and product in ["heavy_machinery", "metallurgy"]
			check(kind in Village.Kit.PRODUCTION[product] or retained, "factory type belongs to its sector")
			var prototype: Village.Kit = Village.Kit.prototype(kind)
			var footprint := prototype.clearance.grow(-Village.Kit.CLEARANCE)
			var half: Vector2 = pad.half
			check(Rect2(-half, 2 * half).encloses(footprint), "supported equipment: " + kind)
			built += 1
	print("Production sites ", installed, " unbuilt ", waiting, " factory lots ", built, " onsite farming ", grower)
	check_equal(installed.size(), Village.Kit.PRODUCTION.size(), "every sector has fitted sites")
	var capture := OS.get_environment("IGN_CAPTURE_PRODUCTION")
	if DisplayServer.get_name() == "headless" or capture.is_empty():
		return
	player.leave()
	people.count = 0
	scene._screen.hide()
	for stage: String in PRODUCTION_SITES:
		if capture != "all" and stage != capture:
			continue
		var fixtures: Array = PRODUCTION_SITES[stage]
		var sheet: Image
		for row in fixtures.size():
			var number := villages.entries.find_custom(func(e: Dictionary) -> bool: return e.seed == fixtures[row])
			check(number >= 0, "production fixture present")
			if number < 0:
				return
			var entry: Dictionary = villages.entries[number]
			scene._walk_at({"body": "home", "latitude": entry.latitude, "longitude": entry.longitude, "heading": 0.0})
			scene._wait_for_sun(Vector2(32, 58))
			await _wait(func() -> bool: return villages.near.has(number), 1800)
			if not villages.near.has(number):
				check(false, "production site streamed")
				return
			var site: Village = villages.near[number]
			player.leave()
			scene._screen.hide()
			var first: StringName = Village.Kit.PRODUCTION[entry.demand.production][0]
			var focus := Transform3D.IDENTITY
			var middle := Vector3.ZERO
			var count := 0
			var best := INF
			for item: Dictionary in site.district_modules:
				if not site.production_recipes.has(item.cell):
					continue
				var place: Transform3D = item.place
				middle += place.origin
				count += 1
				var kit: Village.Kit = Village.Kit.prototype(item.kind)
				var door := place * kit.datum
				check(absf(door.y - site.get_ground(door.x, door.z) - 0.06) < 0.01, "grounded production entrance")
			check_equal(count, site.production_recipes.size(), "all factory platforms streamed")
			middle /= count
			for item: Dictionary in site.district_modules:
				if item.kind == first and item.place.origin.distance_to(middle) < best:
					best = item.place.origin.distance_to(middle)
					focus = item.place
			check(best < INF, "signature assembly present")
			var camera := Camera3D.new()
			camera.far = 100000.0
			scene.add_child(camera)
			camera.make_current()
			print(stage, " ", entry.demand.production, " ", entry.seed, " platforms ", count, " focus ", focus.origin)
			var views := [[focus * Vector3(39, 62, 63), focus * Vector3(0, 4, 0)],
				[focus * Vector3(17, 16, 26), focus * Vector3(0, 5, 0)]]
			if first == &"foundry":
				views[1] = [focus * Vector3(23, 24, 36), focus * Vector3(0, 12, 0)]
			for col in views.size():
				camera.global_position = site.to_global(views[col][0])
				camera.look_at(site.to_global(views[col][1]), site.global_basis.y)
				world.keep_solid_near(camera, 0.0)
				for frame in 10:
					await tree.process_frame
				await _wait(func() -> bool: return world.is_terrain_ready(), 5200)
				check(world.is_terrain_ready(), "production terrain ready")
				await RenderingServer.frame_post_draw
				var shot := tree.root.get_texture().get_image()
				var size := shot.get_size()
				if not sheet:
					sheet = Image.create(size.x * 2, size.y * fixtures.size(), false, shot.get_format())
				sheet.blit_rect(shot, Rect2i(Vector2i.ZERO, size), Vector2i(col, row) * size)
			camera.free()
		var path := "res://../docs/images/settlement_s8b_%s.jpg" % stage
		check_equal(sheet.save_jpg(ProjectSettings.globalize_path(path), 0.97), OK, "save industrial review")


func test_district_kit() -> void:
	var lot := Rect2(-16, -16, 32, 32)
	var kinds := Village.Kit.TYPES.duplicate()
	for cycle: Array in Village.Kit.PRODUCTION.values():
		for kind in cycle:
			if not kinds.has(kind):
				kinds.append(kind)
	check(kinds.size() > 12, "production and utility assemblies")
	var parts := {}
	for kind: StringName in kinds:
		var kit: Village.Kit = Village.Kit.prototype(kind)
		check(lot.encloses(kit.clearance), "%s fits including setback" % kind)
		check(kit.shell.get_faces() == kit.solid.get_faces(), "%s collision matches structural silhouette" % kind)
		check(kit.detail.get_faces().size() > 0, "%s near detail" % kind)
		for rect in kit.obstacles:
			check(not rect.grow(0.45).has_point(Vector2(kit.access.x, kit.access.z)), "%s clear service point" % kind)
		for part in kit.parts:
			parts[part.kind] = true
			check(part.triangles > 0 and part.footprint.has_area(), "solid %s" % part.kind)
			check(lot.encloses(part.clearance) and lot.has_point(Vector2(part.socket.x, part.socket.z)), "in-lot %s" % part.kind)
	print("S8b.I2 recipes ", kinds, " parts ", parts.keys())
	for expected in [&"hall", &"bay", &"roof", &"door", &"dock", &"tank", &"crane", &"vent", &"pipe", &"storage"]:
		check(parts.has(expected), "shared part " + expected)


func test_terrain_first_playable() -> void:
	var number := _start_clustered(true)
	if number < 0:
		return
	var entry: Dictionary = villages.entries[number]
	check(entry.has("footprint") and entry.homes == 101, "terrain-first control town")
	if not entry.has("footprint"):
		return
	player.leave()
	scene._walk_at({"body": "home", "latitude": entry.latitude, "longitude": entry.longitude, "heading": 0.0})
	scene._wait_for_sun(Vector2(30, 65))
	await _wait(func() -> bool: return villages.near.has(number) and people._village_number == number and people.population_ready(), 3000)
	check(people._village_number == number and people.population_ready(), "residents stream into town")
	if not villages.near.has(number):
		check(false, "town streamed")
		return
	var centre: Village = villages.near[number]
	check_equal(centre.satellites.size(), 4, "all neighbourhoods loaded")
	var outer := Vector2.ZERO
	for at: Vector2 in centre.footprint:
		if at.length_squared() > outer.length_squared():
			outer = at
	var edge := centre.to_global(Vector3(outer.x, centre.get_ground(outer.x, outer.y), outer.y))
	check_equal(villages.below(edge, 1.0).count(number), 1, "outer parcel discovers one town")
	check(villages.get_free_radius(&"home", world.get_place(edge)) <= 0.0, "outer parcel protected")
	check(centre.district_obstacles.size() > 0, "productive land has obstacles")
	check_equal(centre._body.get_shape_owners().size(), centre.plan.houses.size() + centre.district_modules.size() + centre.transfer_shapes, "solid houses, factories and transfer spans")
	var homes := 0
	var peak := 0.0
	for node: Village in [centre] + centre.satellites:
		var original := hash(node.plan.houses)
		node.set_rain_film(1.0)
		check_equal(hash(node.plan.houses), original, "appearance does not alter lots or placement")
		node.set_rain_film(0.0)
		for i in node.plan.houses.size():
			var house: Dictionary = node.plan.houses[i]
			var door: Vector2 = node.plan.ways[node.plan.street_count + i][0]
			var landing := Transform3D(house.place.basis, Vector3(door.x, house.place.origin.y, door.y))
			for side in [-1.5, 0.0, 1.5]:
				var p := landing * Vector3(side, 0.0, 1.37)
				peak = maxf(peak, absf(node.get_ground(p.x, p.z) - p.y))
			homes += 1
	check_equal(homes, entry.homes, "all homes built")
	check(peak < 0.01, "level door treads")
	var graph := people._streets
	var reached := {}
	var queue := [0]
	while not queue.is_empty():
		var id: int = queue.pop_back()
		if reached.has(id):
			continue
		reached[id] = true
		for neighbour in graph.get_point_connections(id):
			queue.append(neighbour)
	print("S8b.9d: ", homes, " homes, tread error m ", peak, ", ", centre.district_modules.size(),
		" solid assemblies, connected nodes ", reached.size(), "/", graph.get_point_count(), ", outer lot m ", outer.length())
	check_equal(reached.size(), graph.get_point_count(), "all roads, approaches and gates connected")
	check_equal(people._local_nodes.size(), 5, "resident districts")
	var equipment := {}
	var elevations := {}
	var widest := 0.0
	var dock_error := 0.0
	var dock_samples := 0
	check_equal(centre.district_modules.size(), entry.pad_count, "only supported pads built")
	check(entry.service_grade <= 0.150001, "service road grade")
	for pad: Dictionary in entry.platforms:
		var band: Vector2 = elevations.get(pad.gate, Vector2(pad.height, pad.height))
		band = Vector2(minf(band.x, pad.height), maxf(band.y, pad.height))
		elevations[pad.gate] = band
		widest = maxf(widest, band.y - band.x)
	check(widest > 3.0, "a single compound spans multiple elevations")
	for asset: Dictionary in centre.district_modules:
		var at: Vector3 = asset.place.origin
		var assembly: Village.Kit = Village.Kit.prototype(asset.kind)
		for part: Dictionary in assembly.parts:
			if part.kind == &"dock":
				for side in [-1.0, 0.0, 1.0]:
					var probe: Vector3 = asset.place * (part.socket + Vector3.RIGHT * side * part.footprint.size.x * 0.5)
					dock_error = maxf(dock_error, absf(centre.get_ground(probe.x, probe.z) - probe.y + 0.06))
					dock_samples += 1
		if assembly.datum != Vector3.ZERO:
			var landing: Vector3 = asset.place * assembly.datum
			var error := landing.y - centre.get_ground(landing.x, landing.z) - 0.06
			check(absf(error) < 0.01, "grounded entrance " + asset.kind)
		if not equipment.has(asset.kind) or at.length() < equipment[asset.kind].origin.length():
			equipment[asset.kind] = asset.place
	print("S8b.I7: ", elevations.size(), " groups, widest height span m ", widest, ", service sections ", entry.service_count,
		", unfitted ", entry.unused_pads, ", dock samples ", dock_samples, ", peak error m ", dock_error)
	check(dock_samples > 0 and dock_error < 0.1, "docks level across full loading width")
	check(equipment.has(&"high_bay") and equipment.has(&"gantry") and equipment.has(&"test_rig"), "varied production equipment")
	await tree.physics_frame
	var space := centre.get_world_3d().direct_space_state
	for kind in equipment:
		var offset := Vector3.ZERO
		if kind == &"gantry":
			offset.z = -2.9
		elif kind in [&"solar_heat", &"wind_heat", &"nuclear"]:
			offset.z = 4.8
		elif kind in [&"process", &"array"]:
			offset.z = -3.0
		var place: Transform3D = centre.global_transform * equipment[kind]
		var ray := PhysicsRayQueryParameters3D.create(place * (offset + Vector3.UP * 25), place * offset)
		var hit := space.intersect_ray(ray)
		check(hit.get("collider") == centre._body, "physical hit on " + kind)
	if DisplayServer.get_name() == "headless" or not OS.has_environment("IGN_CAPTURE_ADAPTIVE"):
		return
	player.leave()
	scene._screen.hide()
	var camera := Camera3D.new()
	camera.far = 100000.0
	scene.add_child(camera)
	camera.make_current()
	var sheet: Image
	people.count = 0
	var views := [
		[Transform3D.IDENTITY, Vector3(0, 455, 195), Vector3.ZERO],
		[equipment[&"test_rig"], Vector3(37, 32, 42), Vector3(0, 4, 0)],
		[equipment[&"gantry"], Vector3(-15, 11, 19), Vector3(0, 7, -2)],
		[equipment[&"dispatch"], Vector3(11, 1.8, 18), Vector3(0, 4, 7)]]
	for i in views.size():
		var start := Time.get_ticks_msec()
		var view: Array = views[i]
		var eye: Vector3 = view[0] * view[1]
		if i == 3:
			world.pixels_per_cell = 6.0
			eye.y = centre.get_ground(eye.x, eye.z) + 1.8
			var threshold: Vector3 = view[0] * Vector3(10.2, 0.015, 8.06)
			var rise := threshold.y - centre.get_ground(threshold.x, threshold.z)
			print("S8b.I7 dispatch step at front edge, m: ", rise)
			check(rise >= -0.05 and rise < 0.28, "dispatch threshold at grade")
		camera.global_position = centre.to_global(eye)
		world.keep_solid_near(camera, 18.0 if i == 3 else 0.0)
		camera.look_at(centre.to_global(view[0] * view[2]), centre.global_basis.y)
		for frame in 8:
			await tree.process_frame
		await _wait(func() -> bool: return world.is_terrain_ready(), 4200)
		print("S8b.I7 flight ", i, " ready ", world.is_terrain_ready(), " ms ", Time.get_ticks_msec() - start)
		check(world.is_terrain_ready(), "terrain for capture %d" % i)
		await RenderingServer.frame_post_draw
		var shot := tree.root.get_texture().get_image()
		var size := shot.get_size()
		if i == 0:
			sheet = Image.create(size.x * 2, size.y * 2, false, shot.get_format())
		sheet.blit_rect(shot, Rect2i(Vector2i.ZERO, size), Vector2i(i % 2, i >> 1) * size)
	var path := "res://../docs/images/settlement_s8b_i7.jpg"
	check_equal(sheet.save_jpg(ProjectSettings.globalize_path(path), 0.96), OK, "save town comparison")


func _check_arrival(reason: String) -> void:
	var initial := player.global_position
	var clock := world.time_days
	var held: bool = tree.paused and scene._arrival.visible
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		var covered := tree.root.get_texture().get_image()
		var background := Color("101925")
		for x in [1, covered.get_width() - 2]:
			for y in [1, covered.get_height() - 2]:
				var pixel := covered.get_pixel(x, y)
				check(absf(pixel.r - background.r) < 0.02 and absf(pixel.b - background.b) < 0.02, "opaque arrival cover")
	for frame in 3800:
		if not scene._arrival.visible or scene._arrival._failed:
			break
		held = held and tree.paused and player.global_position == initial and world.time_days == clock
		await tree.process_frame
	check(held, "covered, no physics or clock advance during " + reason)
	check(not tree.paused and not scene._arrival.visible, "uncovered after " + reason)
	var timing: Dictionary = scene._arrival.timings
	check_equal(timing.reason, reason, "arrival reason")
	check(timing.has("collision_ms") and timing.has("ground_ms") and world.is_solid_near(player), "local contact and visible ground")
	check(timing.get("playable_ms", -1) >= timing.get("ground_ms", INF), "no actors before ground")
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		var view := tree.root.get_texture().get_image()
		view.resize(400, 225)
		var land := 0
		for y in range(125, 220, 4):
			for x in range(0, 400, 4):
				var pixel := view.get_pixel(x, y)
				if pixel.g > pixel.b and pixel.r > pixel.b:
					land += 1
		# Both test sites are on dry land in daylight. A blue ocean-only frame
		# or the dark loading screen cannot satisfy this coarse smoke check.
		check(land > 600, "first uncovered frame shows land at " + reason)


func test_arrival_new_game_and_town_restore() -> void:
	if OS.has_environment("IGN_S9_RESTART"):
		await _release_restart()
		return
	await _arrival_cycle(false)


func test_terrain_first_arrival_cycle() -> void:
	await _arrival_cycle(true)


func _arrival_cycle(terrain_first: bool) -> void:
	var number := _start_clustered(terrain_first)
	if number < 0:
		return
	scene._enable_arrivals()
	scene.new_game()
	await _check_arrival("base")
	var town: Dictionary = villages.entries[number].clusters.back()
	player.leave()
	scene._walk_at({"body": "home", "latitude": town.latitude, "longitude": town.longitude, "heading": 0.0})
	if terrain_first:
		# This longitude is on the night side at the base's start time.
		scene._wait_for_sun(Vector2(30, 65))
	await _check_arrival("relocate")
	check(villages.near.has(number), "local buildings ready on arrival")
	var slot := "s8b_arrival_test"
	check_equal(scene._saves.save(slot, null), OK, "save at satellite")
	scene.new_game()
	await _check_arrival("base")
	scene.load_game(slot)
	Saves.delete(slot)
	await _check_arrival("restore")
	check(world.get_place(player.global_position).distance_to(Vector2(town.latitude, town.longitude)) < 0.001, "restored at satellite")
	await _wait(func() -> bool: return people._village_number == number and people.population_ready(), 1800)
	check(people._village_number == number and people.population_ready(), "residents resume after arrival")
	scene.new_game()
	await _check_arrival("base")
	check_equal(scene._saves.save(slot, null), OK, "save at base")
	scene.load_game(slot)
	Saves.delete(slot)
	await _check_arrival("restore")
	check(scene._is_at_home_base(), "warm base restore")


func _district_with_house(house_seed: int) -> Dictionary:
	for site: Dictionary in villages.entries:
		for district: Dictionary in site.clusters:
			for house: Dictionary in district.houses:
				if house.seed == house_seed:
					return district
	return {}


func _visit_district(fixture: Dictionary) -> Village:
	player.leave()
	scene._walk_at({"body": "home", "latitude": fixture.latitude, "longitude": fixture.longitude, "heading": 0.0})
	scene._wait_for_sun(Vector2(30, 65))
	await _wait(func() -> bool: return villages.find_near(Vector3.ZERO, 30) != null, 500)
	var village := villages.find_near(Vector3.ZERO, 30)
	if not village:
		check(false, "yard neighbourhood streamed")
		return null
	for satellite in village.satellites:
		if satellite.global_position.length() < 30:
			village = satellite
	player.leave()
	people.count = 0
	scene._screen.hide()
	return village


## S8b.7: use the same streamed neighbourhoods after each terrain revision.
## Set IGN_CAPTURE_TOWN for a graphical review. Headless runs still check access.
func test_streamed_hillside_review() -> void:
	if _start_clustered() < 0:
		return
	var anchor := _district_with_house(1663016605)
	var town: Dictionary = {}
	for entry: Dictionary in villages.entries:
		if entry.clusters.has(anchor):
			town = entry
			break
	if town.is_empty() or town.clusters.size() != 5:
		check(false, "five-district review town")
		return
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	# The compact gameplay entries omit street samples. Consult the same
	# bundled plans without installing a second terrain or generating layouts.
	var full := home.terrain.plan_settlements(home.radius_km, 100000, {"cache": "require"})
	var index_in_report := full.find_custom(func(item: Dictionary) -> bool: return item.seed == town.seed)
	if index_in_report < 0:
		check(false, "matching street profiles in bundled world")
		return
	var profiles: Array = full[index_in_report].clusters
	full.clear()
	var streets := 0
	var houses := 0
	var street_peak := 0.0
	var link_peak := 0.0
	var approach_peak := 0.0
	check_equal(town.links.size(), 4, "five connected neighbourhoods")
	for link: Dictionary in town.links:
		_check_road_profile(link, home.radius_km * 1000.0)
		link_peak = maxf(link_peak, link.peak_grade)
	for part: Dictionary in profiles:
		for street: Dictionary in part.street_profiles:
			_check_road_profile(street, home.radius_km * 1000.0)
			streets += 1
			street_peak = maxf(street_peak, street.peak_grade)
		for house: Dictionary in part.houses:
			houses += 1
			approach_peak = maxf(approach_peak, house.peak_path_grade)
			check(house.peak_path_grade <= 0.150001, "house approach %d" % house.seed)
	print("S8b.7 town ", town.seed, ": ", houses, " approaches peak ", approach_peak,
		", ", streets, " streets peak ", street_peak, ", links peak ", link_peak)
	var district := await _visit_district(anchor)
	if not district:
		return
	var centre := villages.find_near(Vector3.ZERO, 30)
	if not centre or centre.satellites.size() != 4:
		check(false, "five neighbourhoods streamed together")
		return
	var door_district: Village
	var peak := 0.0
	var tread_peak := 0.0
	var plan_peak := 0.0
	var edge_outliers := 0
	var checked := 0
	var radius := home.radius_km * 1000.0
	for node: Village in [centre] + centre.satellites:
		# Cluster plan coordinates lie on a tangent plane at planet radius.
		# The house mesh instead uses distances at the elevated village origin.
		var origin_height := world.get_height_of(node.global_position)
		for i in node.plan.houses.size():
			var h: Dictionary = node.plan.houses[i]
			if h.seed == 3064905196:
				door_district = node
			var door: Vector2 = node.plan.ways[node.plan.street_count + i][0]
			var landing := Transform3D(h.place.basis, Vector3(door.x, h.place.origin.y, door.y))
			for side in [-1.5, 0.0, 1.5]:
				for depth in [0.0, 0.95, 1.37, 2.0]:
					var p := landing * Vector3(side, 0.0, depth)
					var error := absf(node.get_ground(p.x, p.z) - p.y)
					peak = maxf(peak, error)
					checked += 1
					if depth < 2.0:
						tread_peak = maxf(tread_peak, error)
						check(error < 0.005, "tread %d at %.2f, %.2f" % [h.seed, side, depth])
					elif error >= 0.005:
						edge_outliers += 1
					# At the driveway transition, distinguish a real grading error
					# from sampling beyond the plan edge at higher elevation.
					var offset := Vector2(p.x, p.z)
					var projected := offset * (1.0 + origin_height / radius)
					var point := node.to_global(Vector3(projected.x, 0, projected.y))
					var radial := world.get_height_of(world.get_ground(point))
					var plan_error := absf(radial - h.base_m)
					plan_peak = maxf(plan_peak, plan_error)
					check(plan_error < 0.002, "planned landing %d at %.2f, %.2f" % [h.seed, side, depth])
	check_equal(checked, houses * 12, "checked each approach")
	check(peak < 0.01, "including the driveway transition, stay within the 1 cm doorway tolerance")
	print("S8b.7 landing samples ", checked, ", max error m ", peak, ", tread peak ", tread_peak,
		", edge samples >= 5 mm ", edge_outliers, ", plan peak ", plan_peak)
	if DisplayServer.get_name() == "headless" or not OS.has_environment("IGN_CAPTURE_TOWN"):
		return
	if not door_district or district.plan.walls.is_empty():
		check(false, "review fixtures available")
		return
	var camera := Camera3D.new()
	camera.far = 100000.0
	scene.add_child(camera)
	camera.make_current()
	var wall: Dictionary = district.plan.walls[0]
	var z: float = wall.a.y
	var shots := [
		[district, Vector3(-7.5, 1.65, z + 2.0), Vector3(-16, 1.15, z + 1.1)],
		[district, Vector3(-22, 1.65, z - 2.0), Vector3(-14, 0.65, z - 1.8)],
		[district, Vector3(23.5, 1.65, -54), Vector3(13, 1.25, -51.5)],
		[door_district, Vector3(6.0, 1.65, -36), Vector3(19, 1.3, -35)],
		[door_district, Vector3(39, 23, -62), Vector3(0, 0, -34)],
		[district, Vector3(-44, 24, -45), Vector3(-7, 0, -17)],
		[centre, Vector3(80, 90, 125), Vector3(0, 0, 0)],
		[centre, Vector3(0, 455, 195), Vector3(0, 0, 0)]]
	var sheet: Image
	for index in shots.size():
		var view: Array = shots[index]
		var neighbourhood: Village = view[0]
		var eye: Vector3 = view[1]
		var target: Vector3 = view[2]
		eye.y += neighbourhood.get_ground(eye.x, eye.z)
		target.y += neighbourhood.get_ground(target.x, target.z)
		camera.global_position = neighbourhood.to_global(eye)
		camera.look_at(neighbourhood.to_global(target), neighbourhood.global_basis.y)
		world.keep_solid_near(camera, 18.0 if index < 4 else 0.0)
		for frame in 5:
			await tree.process_frame
		await _wait(func() -> bool: return world.is_terrain_ready() and (index >= 4 or world.is_solid_near(camera)), 4200)
		check(world.is_terrain_ready() and (index >= 4 or world.is_solid_near(camera)), "review terrain %d" % index)
		await RenderingServer.frame_post_draw
		var shot := tree.root.get_texture().get_image()
		var size := shot.get_size()
		if index % 4 == 0:
			sheet = Image.create(size.x * 2, size.y * 2, false, shot.get_format())
		sheet.blit_rect(shot, Rect2i(Vector2i.ZERO, size), Vector2i(index % 2, (index % 4) >> 1) * size)
		if index % 4 == 3:
			var pass_name := "foot" if index == 3 else "flight"
			var path := "res://../docs/images/settlement_s8b7_%s.jpg" % pass_name
			check_equal(sheet.save_jpg(ProjectSettings.globalize_path(path), 0.97), OK, "save " + pass_name)
			print("S8b.7 captured ", pass_name)
	world.keep_solid_near(camera, 0.0)


func test_streamed_retaining_wall() -> void:
	if _start_clustered() < 0:
		return
	var fixture := _district_with_house(1663016605)
	if fixture.is_empty() or fixture.walls.is_empty():
		check(false, "steep back-to-back houses with a retained bank")
		return
	var village := await _visit_district(fixture)
	if not village:
		return
	var face := village.get_node_or_null("RetainingStone") as MeshInstance3D
	if not face:
		check(false, "retaining mesh built")
		return
	var triangles := face.mesh.get_faces()
	var matched := false
	for owner_id in village._body.get_shape_owners():
		var shape := village._body.shape_owner_get_shape(owner_id, 0) as ConcavePolygonShape3D
		if shape and shape.get_faces() == triangles:
			matched = true
			break
	check(matched, "retaining collision matches rendered triangles")
	var wall: Dictionary = fixture.walls[0]
	var at: Vector2 = (wall.a + wall.b) * 0.5
	var direction: float = wall.uphill_z
	var toe := village.get_ground(at.x, at.y - direction * wall.half_width)
	var crest := village.get_ground(at.x, at.y + direction * wall.half_width)
	check(crest - toe > 0.65 and crest - toe < 2.56, "capped bank between yards")
	for end: Vector2 in [wall.a, wall.b]:
		var foot := village.get_ground(end.x, end.y - direction * wall.half_width)
		var highest := -INF
		for p in triangles:
			if absf(p.x - end.x) < 0.001 and absf(p.z - end.y) <= wall.half_width + 0.001:
				highest = maxf(highest, p.y)
		check(is_finite(highest) and highest < foot, "wall returns below ground")
	var camera := Camera3D.new()
	camera.far = 100000.0
	scene.add_child(camera)
	camera.make_current()
	camera.global_position = village.to_global(Vector3(at.x + 8.0, toe + 4.6, at.y - direction * 3.4))
	camera.look_at(village.to_global(Vector3(at.x, toe + 1.45, at.y)), village.global_basis.y)
	world.keep_solid_near(camera, 24.0)
	await tree.process_frame
	await tree.process_frame
	await _wait(func() -> bool: return world.is_solid_near(camera) and world.is_terrain_ready(), 4200)
	check(world.is_terrain_ready(), "retained terrain streamed")
	print("Retaining wall: ", fixture.latitude, ", ", fixture.longitude, " rise: ", crest - toe)
	if DisplayServer.get_name() != "headless" and OS.has_environment("IGN_CAPTURE_WALL"):
		await RenderingServer.frame_post_draw
		var picture := tree.root.get_texture().get_image()
		picture.save_jpg(ProjectSettings.globalize_path("res://../docs/images/settlement_s8b5.jpg"), 0.96)
	world.keep_solid_near(camera, 0.0)


func test_streamed_yard() -> void:
	if _start_clustered() < 0:
		return
	var fixture := _district_with_house(2895913701)
	if fixture.is_empty():
		check(false, "steep corner house fixture")
		return
	var village := await _visit_district(fixture)
	if not village:
		return
	var camera := Camera3D.new()
	camera.far = 100000.0
	scene.add_child(camera)
	camera.make_current()
	var house: Dictionary = village.plan.houses.filter(func(h: Dictionary) -> bool: return h.seed == 2895913701)[0]
	var rear: Transform3D = village.global_transform * house.place.translated_local(Vector3(0, 0, -house.half.y))
	camera.global_position = rear * Vector3(10, 8, -8)
	camera.look_at(rear * Vector3(-3, 1.0, -1.0), rear.basis.y)
	world.keep_solid_near(camera, 24.0)
	await tree.process_frame
	await tree.process_frame
	await _wait(func() -> bool: return world.is_solid_near(camera) and world.is_terrain_ready(), 4200)
	check(world.is_terrain_ready(), "streamed yard terrain")
	var profile := PackedFloat64Array()
	for i in 41:
		var point := rear * Vector3(0, 0, -0.25 * i)
		profile.append(snappedf((world.get_ground(point) - point).dot(rear.basis.y), 0.001))
	for i in range(1, 21):
		check(absf(profile[i]) < 0.35 and absf(profile[i] - profile[i - 1]) < 0.05,
			"gentle rear yard at %.2f m from house" % (i * 0.25))
	print("Yard ", fixture.latitude, ", ", fixture.longitude, " cut: ", house.cut_m, " fill: ", house.fill_m, " heights: ", profile)
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		var picture := tree.root.get_texture().get_image()
		picture.save_jpg(ProjectSettings.globalize_path("res://../build/yard_2895913701.jpg"), 0.96)
	world.keep_solid_near(camera, 0.0)


func test_streamed_entrances() -> void:
	if _start_clustered() < 0:
		return
	var fixture := _district_with_house(3064905196)
	if fixture.is_empty():
		check(false, "entrance district fixture")
		return
	var location := Vector2(fixture.latitude, fixture.longitude)
	player.leave()
	scene._walk_at({"body": "home", "latitude": location.x, "longitude": location.y, "heading": 0.0})
	scene._wait_for_sun(Vector2(30, 65))
	await _wait(func() -> bool: return villages.find_near(Vector3.ZERO, 30) != null, 500)
	var village := villages.find_near(Vector3.ZERO, 30)
	if not village:
		check(false, "five-cluster hillside fixture")
		return
	for satellite in village.satellites:
		if satellite.global_position.length() < 30:
			village = satellite
	var camera := Camera3D.new()
	camera.far = 100000.0
	scene.add_child(camera)
	camera.make_current()
	people.count = 0
	scene._screen.hide()
	player.leave()
	world.keep_solid_near(camera, 14.0)
	var checked := 0
	for i in village.plan.houses.size():
		var house: Dictionary = village.plan.houses[i]
		var entrance: Vector2 = village.plan.ways[village.plan.street_count + i][0]
		var door := Transform3D(house.place.basis, Vector3(entrance.x, house.place.origin.y, entrance.y))
		var local := village.global_transform * door
		for x in [-1.5, 0.0, 1.5]:
			for z in [0.0, 0.95, 1.37, 2.0]:
				var point := local * Vector3(x, 0, z)
				check(absf((world.get_ground(point) - point).dot(local.basis.y)) < 0.005, "level landing %d" % house.seed)
		var height_error := (world.get_ground(local.origin) - local.origin).dot(local.basis.y)
		check(absf(height_error) < 0.01, "threshold %d error %.3f m" % [house.seed, height_error])
		if house.seed not in [3064905196, 4033002108]:
			continue
		checked += 1
		camera.global_position = local * Vector3(1.5, 1.6, 6.0)
		camera.look_at(local * Vector3(0, 0.7, 0), local.basis.y)
		for detail in [30.0, 6.0]:
			world.pixels_per_cell = detail
			await tree.process_frame
			await tree.process_frame
			await _wait(func() -> bool: return world.is_solid_near(camera) and world.is_terrain_ready(), 3600)
			check(world.is_terrain_ready(), "terrain loaded at %s pixels per cell" % detail)
			await tree.physics_frame
			var space := world.get_world_3d().direct_space_state
			var peak := 0.0
			for x in [-1.0, 0.0, 1.0]:
				for z in [0.2, 0.95, 1.37, 1.6]:
					var point := local * Vector3(x, 0, z)
					var ray := PhysicsRayQueryParameters3D.create(point + local.basis.y, point - local.basis.y)
					ray.exclude = [village._body.get_rid()]
					var hit := space.intersect_ray(ray)
					check(not hit.is_empty(), "terrain contact under tread")
					if not hit.is_empty():
						peak = maxf(peak, absf((hit.position - point).dot(local.basis.y)))
			print("Door ", house.seed, " threshold error m: ", height_error, " contact error m: ", peak, " detail: ", detail)
			check(peak < 0.02, "ground stays under stone steps")
		if DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
			var picture := tree.root.get_texture().get_image()
			picture.save_jpg(ProjectSettings.globalize_path("res://../build/entrance_%d.jpg" % house.seed), 0.96)
	world.keep_solid_near(camera, 0.0)
	check_equal(checked, 2, "cut and fill fixtures")


func test_rollout_discovery_and_restore() -> void:
	var number := _start_clustered()
	if number < 0:
		return
	var entry: Dictionary = villages.entries[number]
	var nav: SurfaceNavigation = scene._navigation
	var key := StringName("village_home_%d" % entry.seed)
	var seen := {}
	var examined := 0
	for i in villages.entries.size():
		var site: Dictionary = villages.entries[i]
		check(not seen.has(site.seed), "unique discovery id")
		seen[site.seed] = true
		for part: Dictionary in site.clusters:
			var point: Vector3 = world.get_planet_transform() * (Villages._get_up(part) * (villages._radius + part.elevation_m + 500.0))
			check(villages.below(point, 1.0).count(i) == 1, "air approach finds this district")
			examined += 1
	check_equal(villages._lights.multimesh.instance_count, examined, "night light per district")
	print("S8: ", seen.size(), " distinct IDs, ", examined, " aerial approaches")
	var part: Dictionary = entry.clusters.back()
	player.leave()
	scene._walk_at({"body": "home", "latitude": part.latitude, "longitude": part.longitude, "heading": 0.0})
	await _wait(func() -> bool: return villages.near.has(number) and people._village_number == number and people.population_ready(), 1800)
	check(people._village_number == number and people.population_ready(), "arrived from satellite")
	if not villages.near.has(number):
		check(false, "satellite streamed")
		return
	var town: Village = villages.near[number]
	var districts: Array[Village] = [town]
	districts.append_array(town.satellites)
	check_equal(districts.size(), 7, "all districts loaded")
	for district in districts:
		district.put_right()
		player.global_position = district.to_global(Vector3(4, 0, 0))
		scene._village = -1
		scene._greet_village(0.2)
		check_equal(scene._village, number, "walk-in from any district")
		check(villages.get_free_radius(&"home", Vector2(district.latitude, district.longitude)) <= 0.0, "district protected")
	check_equal(nav.places.size(), 2, "base plus one discovery")
	if not nav.places.has(key):
		check(false, "missing discovery")
		return
	check_equal(nav.places[key].place, Vector2(entry.latitude, entry.longitude), "destination is the centre")
	scene._select_destination(nav.places[key])
	var cast := _local_cast()
	var residents := people.write_residents()
	var slot := "rollout_walk"
	check_equal(scene._saves.save(slot, null), OK, "save at satellite")
	var layout_key: String = scene._saves.settlement_key
	scene._saves.settlement_key = "wrong-layout"
	check(not scene._saves.load_save(slot).is_empty(), "reject mismatched world before loading")
	scene._saves.settlement_key = layout_key
	scene.new_game()
	scene.load_game(slot)
	Saves.delete(slot)
	check(nav.places.has(key) and scene._foot_destination == nav.places[key], "restore navigation")
	check(not scene._discover_village(number), "no repeat discovery on load")
	await _wait(func() -> bool: return people._village_number == number and people.population_ready(), 1800)
	check(_local_cast() == cast, "stable roster after load")
	var restored := people.write_residents()
	check_equal(restored.get("seed", -1), entry.seed, "restore the same settlement")
	for id in residents.positions:
		var before: Array = residents.positions[id]
		var current: Array = restored.get("positions", {}).get(id, [])
		check(current.size() == 3 and current[2] == before[2] and Vector2(current[0], current[1]).distance_to(Vector2(before[0], before[1])) < 1.0, "restored resident " + id)


func test_rollout_air_and_landing() -> void:
	await _rollout_air_and_landing(false)


func test_terrain_first_air_and_landing() -> void:
	await _rollout_air_and_landing(true)


func _rollout_air_and_landing(terrain_first: bool) -> void:
	var number := _start_clustered(terrain_first)
	if number < 0:
		return
	var entry: Dictionary = villages.entries[number]
	var outer: Dictionary = entry.clusters.back()
	var key := StringName("village_home_%d" % entry.seed)
	scene.design = ReadyMade.get_design(&"Robin")
	scene.start_again()
	for i in 3:
		await tree.physics_frame
	var vessel: Vessel = scene.vessel
	for k in 3:
		vessel.activate_stage()
	vessel.core.throttle = 0.0
	for stage: Vessel in scene.fleet.get_stages():
		scene.fleet.remove(stage)
	vessel._process(0.0)
	world.place(&"home", outer.latitude, outer.longitude, 0.0)
	scene.pilot.autopilot = false
	for district: Dictionary in entry.clusters:
		vessel.put(world.get_place_transform(district.latitude, district.longitude, 450.0, 0.0))
		vessel._change_state(Vessel.State.TOUCHING)
		scene._greet_village(0.2)
		check(scene._navigation.places.has(key), "active low flight discovers the settlement")
		check_equal(villages.below(scene._navigation_position(), 1000.0).count(number), 1, "one result in overlapping districts")
	var pad := world.get_place_transform(outer.latitude, outer.longitude, 0.3 - vessel.lowest.y, 0.0)
	vessel.put(pad)
	Engine.time_scale = 3.0
	await _wait(func() -> bool: return people.event == Crowd.Event.READY or vessel.state == Vessel.State.DESTROYED, 3000)
	check(vessel.is_resting and people._village_number == number and people.event == Crowd.Event.READY, "satellite landing draws a crowd")
	if not vessel.is_resting or not scene._navigation.places.has(key):
		print("S8 landing: state ", vessel.state, " event ", people.event, " town ", people._village_number)
		return
	var around := func() -> bool:
		var visitors := 0
		for person in people.people:
			if person.visible and person.position.distance_to(people.watched) < 40.0:
				visitors += 1
		return visitors >= 5
	await _wait(around, 3600)
	check(around.call(), "at least five villagers gathered at the outer landing")
	Engine.time_scale = 1.0
	scene._select_destination(scene._navigation.places[key])
	var ship_id := vessel.id
	var location := world.get_place(vessel.global_position)
	var slot := "rollout_land"
	check_equal(scene._saves.save(slot, null), OK, "save landed craft")
	scene.new_game()
	scene.load_game(slot)
	Saves.delete(slot)
	var loaded: Vessel = scene.fleet.find(ship_id)
	check(is_instance_valid(loaded) and loaded.is_resting, "restored landed craft")
	if is_instance_valid(loaded):
		check(loaded.surface_destination == scene._navigation.places.get(key), "restored vessel destination")
		check(world.get_place(loaded.global_position).distance_to(location) < 0.0003, "landed position within about one metre")


func test_cluster_population() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	# Isolate the inspection catalogue from all the normal game tests.
	var terrain := home.terrain.duplicate() as IgnTerrainDef
	var plans := terrain.plan_settlements(home.radius_km, 100000, {"cache": "require", "inspection": true, "summary": true})
	check(not plans.is_empty(), "bundled settlement catalogue loaded")
	if plans.is_empty():
		return
	var entries := terrain.get_villages(home.radius_km)
	var smallest := 10000
	var largest := 0
	for site: Dictionary in entries:
		var demand := people.population_request(site)
		smallest = mini(smallest, demand)
		largest = maxi(largest, demand)
		var assignments := Villagers.home_assignments(site.clusters, mini(94, demand))
		for i in site.cluster_count:
			check(assignments.has(i), "every neighbourhood has homes assigned")
	check_equal(smallest, 32, "smallest hamlet")
	print("S7: ", entries.size(), " settlements, requested range ", smallest, " to ", largest)
	var town: Dictionary = entries.filter(func(site: Dictionary) -> bool: return site.seed == 416514628)[0]
	check_equal(town.cluster_count, 7, "seven clusters")
	check_equal(people.population_request(town), 85, "88 homes, excluding industry and gaps")
	var assignments := Villagers.home_assignments(town.clusters, 85)
	check_equal(assignments.slice(0, 32), Villagers.home_assignments(town.clusters, 32), "stable home prefix")
	people.scale_by_size = false
	check_equal(people.population_request(town), 32, "fixed count")
	people.scale_by_size = true
	people.count = 0
	check_equal(people.population_request(town), 0, "no residents")
	people.count = 32
	# Use an isolated scene resource so the terrain, placements and roster match.
	var system := world.system.duplicate() as IgnSystemDef
	var bodies := system.bodies.duplicate()
	var body := home.duplicate() as IgnBodyDef
	body.terrain = terrain
	bodies[bodies.find(home)] = body
	system.bodies = bodies
	world.system = system
	scene.new_game()
	scene.player.leave()
	scene.set_process(false)
	villages.set_process(false)
	people.set_process(false)
	people.fox_enabled = false
	world.place(&"home", town.latitude, town.longitude, 5.0)
	scene._wait_for_sun(Vector2(12, 85))
	world.time_warp = 0.0
	var camera := Camera3D.new()
	scene.add_child(camera)
	camera.make_current()
	var number := entries.find(town)
	villages.entries = entries
	villages.near.clear()
	villages.dark = 0.0
	var village := Village.new()
	village.setup(world, &"home", town, "S7")
	villages.near[number] = village
	villages.add_child(village)
	people._move_to(village)
	for frame in 1800:
		people._process(1.0 / 60.0)
		if people.population_ready():
			break
		await tree.process_frame
	check(people.population_ready(), "town loaded")
	check_equal(people.people.size(), 85, "population exceeds detail budget")
	var visible := 0
	for i in people.people.size():
		var resident := people.people[i]
		check_equal(resident.home_cluster, assignments[i], "stable home")
		visible += int(resident.visible)
	check_equal(visible, 64, "nearby full-detail budget")
	var represented := {}
	for resident in people.people:
		if resident.visible:
			represented[resident.home_cluster] = true
	check_equal(represented.size(), town.cluster_count, "every neighbourhood has visible walkers")
	for nodes in people._local_nodes:
		check(not nodes.is_empty(), "cluster has street nodes")
		check(not people._streets.get_id_path(people._local_nodes[0][0], nodes[0]).is_empty(), "linked neighbourhood")
	var outer := village.satellites.back() as Village
	camera.global_position = outer.global_position + Vector3.UP * 4.0
	people._detail_timer = 0.0
	people._process(1.0 / 60.0)
	var nearby := people.people.filter(func(person: Spectator) -> bool: return person.home_cluster == 6 and person.visible)
	check(not nearby.is_empty(), "outer residents visible on approach")
	var at := people.to_local(outer.global_position)
	check(people._near_residences(Vector2(at.x, at.z)), "vessel by satellite is in range")
	var traveller := people.people[0]
	var target := people._strolls[people._local_nodes[6][0]]
	var goal_position := Vector3(target.x, 0.0, target.y)
	traveller._route = people.find_route(traveller.position, goal_position)
	traveller._is_going = not traveller._route.is_empty()
	check(traveller._is_going, "route from centre to outskirts")
	var ticks := 0
	while traveller._is_going and ticks < 5000:
		traveller.travel_distant(0.4)
		ticks += 1
	check(Vector2(traveller.position.x, traveller.position.z).distance_to(target) < 1.0, "distant resident completes a cross-town walk")
	check(ticks > 150, "trip lasts longer than the original one-minute limit")
	# Observe bedtime changes from above the close-range visibility guard.
	camera.global_position = outer.global_position + Vector3.UP * 200.0
	for dark in [1.0, 0.0]:
		villages.dark = dark
		people._detail_timer = 0.0
		people._process(1.0 / 60.0)
		var active := people.people.filter(func(person: Spectator) -> bool: return person.visible)
		check_equal(active.size(), 42 if dark > 0 else 64, "sleepers and distant walkers are separate")
	people._gather_around(at)
	for i in people.people.size():
		check_equal(people.people[i].home_cluster, assignments[i], "gathering preserves homes")
	var rng := RandomNumberGenerator.new()
	rng.seed = 124
	var local := 0
	for sample in 1000:
		var goal := people.neighbourhood_goal(6, at, rng)
		local += int(Vector2(goal.x - at.x, goal.z - at.z).length() < 100.0)
	check_near(local, 800, 45, "local outing share")
	print("S7: active ", visible, ", outer active ", nearby.size(), ", local goals ", local, "/1000")


func test_population_by_size() -> void:
	var sizes: Array[float] = []
	for entry: Dictionary in villages.entries:
		sizes.append(entry["size"])
	sizes.sort()
	var smallest := sizes[0]
	check(people.scale_by_size and smallest > 0, "size scaling enabled by default")
	check_equal(people.daytime_count(smallest), 32, "smallest village gets the base count")
	check_equal(people.daytime_count(smallest * 1.5), 48, "population follows residential diameter")
	var previous := 32
	for size in sizes:
		var request := people.daytime_count(size)
		check(request >= previous, "a larger village never requests fewer residents")
		previous = request
	check(previous > 32, "the generated villages vary in population")
	print("Village population: %d sites, 32 to %d by day, %d at home" % [sizes.size(), previous,
		people.daytime_count(villages.entries[villages.get_home()]["size"])])
	people.count = 0
	check_equal(people.daytime_count(sizes.back()), 0, "zero disables even the largest village")


func test_village_population() -> void:
	people.fox_enabled = false
	var village := await _visit(7.0, 7.0)
	check_equal(people.count, 32, "default daytime baseline")
	_check_cast(false, false)
	var first := _local_cast()
	people.scale_by_size = false
	await _wait_for_cast()
	check_equal(_local_cast(), first.slice(0, 32), "fixed population keeps the same roster prefix")
	people.count = 12
	await _wait_for_cast()
	check_equal(_local_cast(), first.slice(0, 12), "smaller population keeps the same prefix")
	people.scale_by_size = true
	people.count = 32
	people.population_seed = 107
	await _wait_for_cast()
	check(_local_cast() != first, "another population seed changes the cast")
	people.population_seed = 0
	people._move_to(null)
	check(people.people.is_empty() and not people.visible, "leave the old population behind")
	people._move_to(village)
	await _wait_for_cast()
	check_equal(_local_cast(), first, "same residents on return")
	people.count = 0
	await _wait_for_cast()
	check(people.people.is_empty() and not people.visible, "zero disables residents")
	people.count = 150
	await _wait_for_cast()
	check_equal(people.people.size(), 125, "ordinary population cap")
	_check_cast(false, false)


## V9: load after dark, rather than waiting for walkers to leave the camera's view.
func test_village_night_population() -> void:
	people.fox_enabled = false
	await _visit(7.0, 7.0)
	var daytime := _local_cast()
	people.set_process(false)
	villages.set_process(false)
	people.sleepers = 0.5
	for dark in [1.0, 0.0]:
		villages.dark = dark
		people.winter_everywhere = dark > 0.5
		for tick in 1200:
			people._process(1.0 / 60.0)
			if people.population_ready():
				break
			await tree.process_frame
		check(people.population_ready(), "seasonal roster finished")
		var awake := 0
		for i in people.people.size():
			var person := people.people[i]
			check_equal(person.resident_id, daytime[i][0], "sleep does not change identity")
			check_equal(person.given_name, daytime[i][1], "sleep does not change name")
			check_equal(person.is_processing() or person.can_process(), person.visible, "sleepers are not simulated")
			awake += int(person.visible)
		var expected := daytime.size() - roundi(daytime.size() * people.sleepers * dark)
		check_equal(awake, expected, "outdoors at darkness %s" % dark)
	check_equal(_local_cast(), daytime, "same roster and clothes after dawn")


func test_fox_village_appearance() -> void:
	people.fox_enabled = false
	var village := await _visit(7.0, 7.0)
	var original := _local_cast()
	people.fox_summer_count = villages.entries.size()
	people.fox_winter_count = 0
	people.fox_enabled = true
	await _wait_for_cast()
	check(people._wearing_foxes, "fox village selected")
	_check_cast(true, false)
	var summer := _local_cast()
	people.winter_everywhere = true
	await _wait_for_cast()
	_check_cast(true, true)
	var cuts := {}
	for i in people.people.size():
		var person := people.people[i]
		check_equal(person.resident_id, summer[i][0], "same fox in winter clothes")
		check_equal(person.given_name, summer[i][1], "no renaming with clothes")
		if not person._coat.is_empty():
			cuts[person._coat] = cuts.get(person._coat, 0) + 1
	check_equal(cuts.size(), 3, "all three winter cuts")
	check(cuts.values().max() - cuts.values().min() <= 1, "balanced cuts regardless of population")
	check_equal(people._get_phrases("Greta", &"waving"), people.shared_phrases, "temperate fox village in winter clothes")
	village.is_cold = true
	check_equal(people._get_phrases("Greta", &"landed"), people.cold_phrases, "cold fox village uses cold landing lines")
	village.is_cold = false
	people.winter_everywhere = false
	people.count = 125
	await _wait_for_cast()
	check_equal(people.people.size(), 94, "no repeated foxes at maximum population")
	_check_cast(true, false)
	# Supersede a loading winter roster before it can appear.
	people.winter_everywhere = true
	await tree.process_frame
	await tree.process_frame
	people.winter_everywhere = false
	people.count = 32
	people.fox_enabled = false
	await _wait_for_cast()
	check(people.village == village and not people._wearing_foxes, "disable without reloading the village")
	check_equal(_local_cast(), original, "ordinary identities and outfits restored")


func _choose(menu: OptionButton, value: String) -> void:
	for index in menu.item_count:
		if menu.get_item_metadata(index) == value:
			menu.select(index)
			menu.item_selected.emit(index)
			return
	check(false, "missing option: " + value)


func _population(preview: Node, index: int) -> void:
	var menu := preview.get_node("HUD/Filters/Population") as OptionButton
	menu.select(index)
	menu.item_selected.emit(index)


func test_parade_inspection() -> void:
	var parade := preload("res://world/residents/parade.tscn").instantiate()
	tree.root.add_child(parade)
	var plaza := parade.get_node("Plaza") as MeshInstance3D
	var size := plaza.get_aabb().size * plaza.scale
	check_near(size.x * size.z, 26.0 * 18.0 * 8.0, 0.01, "eight times the paved area")
	var boundary: Vector3 = parade.keep_out(Vector3(300, 0, 300))
	check(boundary.x > 34 and boundary.z > 23, "walking bounds scale with the plaza")
	var camera := parade.get_node("Camera3D") as Camera3D
	await tree.process_frame
	var viewport := camera.get_viewport().get_visible_rect()
	for x in [-1, 1]:
		for z in [-1, 1]:
			var corner := boundary * Vector3(x, 0, z)
			var pixel := camera.unproject_position(corner)
			check(not camera.is_position_behind(corner) and viewport.has_point(pixel), "corner on screen: %s" % pixel)
	var covered := {}
	for row in parade._entries:
		covered[row.path] = true
	_choose(parade._season, "Suit")
	check_equal(parade.people.size(), 18, "flight suits only")
	_population(parade, 1)
	for row in parade._entries:
		covered[row.path] = true
	_choose(parade._sex, "f")
	_choose(parade._hair, "half_waves_long")
	check_equal(parade.people.size(), 3, "one hairstyle, no other models")
	parade._select(0)
	var selected: Spectator = parade.people[0]
	var other: Spectator = parade.people[1]
	var before := selected._figure.scene_file_path
	var unchanged := other._figure
	var angle: float = parade._yaw
	parade._pause()
	parade._other_outfit()
	check(selected._figure.scene_file_path != before and selected._wears_winter, "switch only the person followed")
	check(other._figure == unchanged and parade._yaw == angle and parade._paused, "keep bystander, camera and pause")
	parade._cycle(1)
	check_equal(selected._figure.scene_file_path, before, "restore the filtered outfit when leaving the person")
	parade._pause()
	parade._select(-1)
	selected.position = -boundary
	parade._pick(camera.unproject_position(selected.global_position + Vector3.UP))
	check_equal(parade._selected, 0, "pick a person at the back of the larger plaza")
	_population(parade, 2)
	for row in parade._entries:
		covered[row.path] = true
	check_equal(parade.people.size(), 94, "fox summer pool, one per identity")
	_choose(parade._sex, "f")
	_choose(parade._season, "Winter")
	_choose(parade._hair, "twins_low")
	_choose(parade._outfit, "Short fur front")
	check_equal(parade.people.size(), 3, "foxes, women, winter, low tails and trimmed coats")
	for row in parade._shown:
		check(row.coat == "trimmed" and row.hair == "twins_low", "intersection of all five filters")
	var animals := preload("res://world/residents/fox_preview.tscn").instantiate()
	tree.root.add_child(animals)
	animals._foxes_only.button_pressed = false
	for row in animals._entries:
		covered[row.path] = true
	for path in VillageRoster.Catalogue.OUTFITS:
		check(covered.has(Figure.FOLDER + path), "reachable: " + path)
	check_equal(covered.size(), VillageRoster.Catalogue.OUTFITS.size(), "no unlisted models")
	animals.free()
	parade.free()


func test_fox_roster_outfits() -> void:
	var preview := preload("res://world/residents/fox_preview.tscn").instantiate()
	tree.root.add_child(preview)
	_population(preview, 2)
	var names := {}
	var models := {}
	var ordinary := {}
	for person in VillageRoster.build(42, false, false, 125):
		ordinary[person.model] = true
	for sex in ["f", "m"]:
		var roster := VillageRoster.preview_group(sex, 42, true)
		check_equal(roster.size(), 75 if sex == "f" else 19, "fox population")
		var outfits := ["summer", "quilted", "buttoned", "trimmed"] if sex == "f" else ["summer", ""]
		_choose(preview._season, "Summer")
		_choose(preview._sex, sex)
		preview._select(0)
		for cut in outfits:
			if cut != "summer":
				if preview._value(preview._season) != "Winter":
					_choose(preview._season, "Winter")
				if sex == "f":
					_choose(preview._outfit, {"quilted": "Full fur", "buttoned": "Short buttoned", "trimmed": "Short fur front"}[cut])
			check_equal(preview._selected, 0, "follow the same resident")
			check_equal(preview.people.size(), roster.size(), "one outfit per fox")
			for i in roster.size():
				var entry := roster[i]
				var figure: Node3D = preview.people[i]._figure
				var path: String = entry.summer if cut == "summer" else VillageRoster.outfit_path(entry.id, true, cut)
				check_equal(figure.scene_file_path, path, entry.model + ": correct seasonal model")
				models[path] = true
				if cut == "summer":
					names[entry.name.to_lower()] = true
					check_equal(entry.region, "Japanese", "fox name source")
					check(not ordinary.has(entry.model) and entry.model not in Agency.PEOPLE + Figure.CROWD, "fox only")
				var skeleton: Skeleton3D = figure.find_child("Skeleton3D")
				check(figure.find_child("Blink", true, false) != null, "eye fit for " + entry.model)
				check(figure.find_child("Fur", true, false) != null, "fur for " + entry.model)
				if sex == "f":
					check(figure.find_child("Hair", true, false) != null, "long hair for " + entry.model)
				var walk := Figure.get_player(figure).get_animation(&"walk")
				var animated := {}
				for track in walk.get_track_count():
					animated[walk.track_get_path(track).get_concatenated_subnames()] = true
				for bone in ["earL", "earR", "tail0", "tail4"]:
					check(skeleton.find_bone(bone) >= 0, entry.model + ": " + bone)
					check(animated.has(StringName(bone)), "walk moves " + bone)
	check_equal(names.size(), 94, "unique fox names")
	check_equal(models.size(), 338, "all fox models reachable")
	preview.free()


func test_animal_preview_is_separate() -> void:
	var preview := preload("res://world/residents/fox_preview.tscn").instantiate()
	tree.root.add_child(preview)
	check_equal(preview.people.size(), 52, "fourteen fox residents with all available coats")
	for person: Spectator in preview.people:
		check_equal(Figure.ANIMAL_PREVIEW[person.who], "fox", "only foxes at first")
	var toggle := preview.get_node("HUD/Bar/FoxesOnly") as CheckButton
	toggle.button_pressed = false
	var paths := {}
	for person: Spectator in preview.people:
		check(person.who in Figure.ANIMAL_PREVIEW, "only preview residents")
		check(person.who not in Figure.VILLAGERS + Figure.CROWD + Agency.PEOPLE, "not in ordinary populations")
		paths[person._figure.scene_file_path] = true
		var skeleton: Skeleton3D = person._figure.find_child("Skeleton3D")
		var walk := Figure.get_player(person._figure).get_animation(&"walk")
		for bone in ["earL", "earR", "tail0", "tail4"]:
			check(skeleton.find_bone(bone) >= 0, "has " + bone)
			var animated := false
			for track in walk.get_track_count():
				if walk.track_get_path(track).get_concatenated_subnames() == bone:
					animated = true
			check(animated, "walk animates " + bone)
	check_equal(paths.size(), 60, "all fox, cat and wolf residents in both seasons")
	toggle.button_pressed = true
	check_equal(preview.people.size(), 52, "return to foxes alone")
	preview.free()


func test_villager_hair_and_hats() -> void:
	var women := ["Greta", "Lotte", "Wilma", "Anouk", "Freya", "Imani", "Carmen"] + Figure.FOX_ORIGINAL.keys()
	for who: String in women:
		for outfit: String in ["summer"] + Figure.winter_options(who):
			var cold := outfit != "summer"
			var figure := Figure.make(who, false, false, cold, outfit if cold else "")
			var label := "%s %s" % [who, outfit]
			var skeleton: Skeleton3D = figure.find_child("Skeleton3D")
			var last := 0
			while skeleton.find_bone("hair%d" % (last + 1)) >= 0:
				last += 1
			check(last >= 3 and figure.find_child("Hair", true, false) != null, label + ": long hair")
			if last >= 3:
				var a := skeleton.get_bone_global_rest(skeleton.find_bone("hair%d" % (last - 1))).origin
				var b := skeleton.get_bone_global_rest(skeleton.find_bone("hair%d" % last)).origin
				check(2 * b.y - a.y < 0.60, label + ": hair extends below the waist")
			var knit := who == "Freya" or outfit == "short" or who in Figure.FOX_ORIGINAL
			if cold:
				var fur: MeshInstance3D = figure.find_child("Fur", true, false)
				# Check the coat itself, not fur on the cuffs, boots, tail or hat.
				var coat_fur := false
				if fur:
					var surface := fur.mesh.surface_get_arrays(0)
					var points: PackedVector3Array = surface[Mesh.ARRAY_VERTEX]
					for index in surface[Mesh.ARRAY_INDEX]:
						var p := points[index]
						if absf(p.x) < 0.09 and p.z > 0.11 and p.y > 0.08 and p.y < 0.63:
							coat_fur = true
							break
				check(coat_fur, label + ": full fur or fur-trimmed coat")
				if knit and not (who == "Sakura" and outfit == "quilted"):
					check(fur != null and fur.mesh.get_aabb().end.y > 1.90, label + ": full-size pompom")
			figure.free()


func test_village_outfit_pairs() -> void:
	var parade := preload("res://world/residents/parade.tscn").instantiate()
	tree.root.add_child(parade)
	_population(parade, 1)
	var names := {}
	for sex: String in ["f", "m"]:
		var roster := VillageRoster.preview_group(sex)
		var women := sex == "f"
		check_equal(roster.size(), 75 if women else 50, "complete ordinary group")
		var groups := {}
		var retained := 0
		for entry in roster:
			groups[entry.hair] = groups.get(entry.hair, 0) + 1
			names[entry.name] = true
			if entry.model in Figure.VILLAGERS:
				retained += 1
		check_equal(retained, 7, "originals remain in each pool")
		if women:
			for hair: String in VillageRoster.Catalogue.HAIRSTYLES:
				check_equal(groups.get(hair, 0), VillageRoster.Catalogue.WOMEN_PER_STYLE, hair)
		else:
			for hair: String in groups:
				check(hair in ["tousled", "sidepart", "curls", "crop", "swept"], "existing men's styles only")
		_choose(parade._sex, sex)
		for cold in [false, true]:
			_choose(parade._season, "Winter" if cold else "Summer")
			check_equal(parade.people.size(), roster.size(), "one model per identity")
			for i in roster.size():
				var entry := roster[i]
				var model: Node3D = parade.people[i]._figure
				var key: String = entry.model
				check_equal(model.scene_file_path, entry.winter if cold else entry.summer, key + ": correct model")
				check(model.find_child("Blink", true, false) != null, key + ": fitted eyes")
				if women:
					check(model.find_child("Hair", true, false) != null, key + ": long hair")
				if cold:
					check(model.find_child("Fur", true, false) != null, key + ": winter outfit")
				var player := Figure.get_player(model)
				for clip in Figure.CLIPS + ([&"get_up"] as Array[StringName]):
					check(player.has_animation(clip), key + ": " + clip)
	check_equal(names.size(), 125, "one sample village, no duplicate names")
	_population(parade, 0)
	check_equal(parade.people.size(), 90 + Figure.HAIR_PREVIEWS.size(), "ordinary parade restored")
	parade.free()


func test_parade_coats() -> void:
	var parade := preload("res://world/residents/parade.tscn").instantiate()
	tree.root.add_child(parade)
	var paths := {}
	for person in parade.people:
		paths[person._figure.scene_file_path] = true
	check_equal(paths.size(), 90 + Figure.HAIR_PREVIEWS.size(), "every parade outfit has its own model")
	for style: String in ["twins_high", "twins_low"]:
		check(paths.has(Figure.FOLDER + "crowd/olga_%s.glb" % style), "parade includes " + style)
	check(paths.has(Figure.FOLDER + "ada_rear_braids.glb"), "parade includes Ada with twin rear braids")
	check(paths.has(Figure.FOLDER + "ada_front_braids.glb"), "parade includes Ada with twin front braids")
	check(paths.has(Figure.FOLDER + "ada_front_braids_long.glb"), "parade includes Ada with long front braids")
	for side: String in ["left", "right"]:
		check(paths.has(Figure.FOLDER + "ada_braid_%s.glb" % side), "Ada side braid: " + side)
		check(paths.has(Figure.FOLDER + "ada_braid_%s_long.glb" % side), "Ada long side braid: " + side)
	check(paths.has(Figure.FOLDER + "lin_half_waves_long.glb"), "Lin half-up with matching lengths")
	for cut: String in ["straight", "waves"]:
		check(paths.has(Figure.FOLDER + "lin_half_%s.glb" % cut), "Lin half-up: " + cut)
		check(paths.has(Figure.FOLDER + "lin_buns_%s.glb" % cut), "Lin twin buns: " + cut)
		check(paths.has(Figure.FOLDER + "lin_drape_%s.glb" % cut), "Lin over both shoulders: " + cut)
		for side: String in ["left", "right"]:
			check(paths.has(Figure.FOLDER + "lin_sweep_%s_%s.glb" % [cut, side]), "Lin side sweep: " + cut + side)
	for who: String in ["Lotte", "Anouk"]:
		check(paths.has(Figure.get_villager_path(who, true, "short")), "short coat for " + who)
		check(paths.has(Figure.get_villager_path(who, true)), "original coat kept for " + who)
	var everyday: int = parade.people.find(parade.find("Imani"))
	parade._select(everyday)
	for path: String in ["imani_winter.glb", "imani_winter_fur.glb", "imani.glb"]:
		parade._other_outfit()
		var wearer: Spectator = parade.people[parade._selected]
		check_equal(wearer._figure.scene_file_path.get_file(), path, "cycle through Imani's outfits")
	parade.free()


## Walking along a street: a nearby snowman in the horizontal field of view, not behind a house.
func _sees_snowman(layout: Dictionary, items: Array[Dictionary], eye: Vector2, forward: Vector2) -> bool:
	var half_fov := atan(tan(deg_to_rad(65.0) / 2.0) * 16.0 / 9.0)
	for item in items:
		var offset: Vector2 = item["at"] - eye
		if item["kind"] == &"christmas_tree" or offset.length() > 35.0 or absf(forward.angle_to(offset)) > half_fov:
			continue
		var clear := true
		for house: Dictionary in layout["houses"]:
			var half: Vector2 = house["half"]
			var start := (eye - (house["at"] as Vector2)).rotated(house["turn"])
			var finish := start + offset.rotated(house["turn"])
			var extent := Vector3(half.x, 1.0, half.y)
			var bounds := AABB(-extent, 2.0 * extent)
			if bounds.intersects_segment(Vector3(start.x, 0, start.y), Vector3(finish.x, 0, finish.y)) != null:
				clear = false
				break
		if clear:
			return true
	return false


func test_adaptive_winter_scenery() -> void:
	if _start_clustered(true) < 0:
		return
	var cold := 0
	var snowy := 0
	var total := 0
	var example := -1
	for number in villages.entries.size():
		var entry: Dictionary = villages.entries[number]
		if not entry.has("walking") or absf(entry.latitude) <= Village.COLD:
			continue
		cold += 1
		var cover := Settlement.get_snow(entry.latitude)
		var items := Village._adaptive_winter(entry, cover)
		var trees := items.filter(func(item: Dictionary) -> bool: return item.kind == &"christmas_tree")
		check_equal(trees.size(), 1, "one S8b tree at %d" % entry.seed)
		check_equal(items, Village._adaptive_winter(entry, cover), "repeatable winter scene")
		if cover >= 0.3:
			snowy += 1
			total += items.size() - trees.size()
			check(items.any(func(item: Dictionary) -> bool: return item.at.length() > 16.0), "snowmen on residential streets %d" % entry.seed)
			if example < 0 and cover > 0.95 and absf(entry.latitude) < 68 and entry.homes > 24:
				example = number
		else:
			check_equal(items.size(), 1, "no snowmen below threshold")
		for item in items:
			var radius := 2.2 if item.kind == &"christmas_tree" else 0.95
			var clear := true
			for path: PackedVector2Array in entry.walking:
				for j in path.size() - 1:
					var closest := Geometry2D.get_closest_point_to_segment(item.at, path[j], path[j+1])
					if closest.distance_to(item.at) < radius + 1.35:
						clear = false
			check(clear, "path clearance at %d" % entry.seed)
	print("S8b winter: ", cold, " cold, ", snowy, " snowy, ", total, " snowmen")
	check(cold > snowy and snowy > 0 and example >= 0, "both winter climates")
	if example < 0:
		return
	var site: Dictionary = villages.entries[example]
	player.leave()
	scene._walk_at({"body": "home", "latitude": site.latitude, "longitude": site.longitude, "heading": 0.0})
	scene._wait_for_sun(Vector2(12, 50))
	await _wait(func() -> bool: return villages.near.has(example) and villages.near[example]._steps.is_empty(), 2500)
	if not villages.near.has(example):
		check(false, "snowy village streamed")
		return
	var town: Village = villages.near[example]
	var counts := {"christmas_tree": 0, "snowman": 0, "snowman_cap": 0}
	var tree_at := Vector3.ZERO
	var snowman_at := Vector3.ZERO
	for district: Village in [town] + town.satellites:
		for child in district.get_children():
			if child is MultiMeshInstance3D:
				var kind: String = child.multimesh.mesh.resource_name
				if counts.has(kind):
					counts[kind] += child.multimesh.instance_count
					if kind == "christmas_tree":
						tree_at = child.multimesh.get_instance_transform(0).origin
					else:
						for i in child.multimesh.instance_count:
							var pos: Vector3 = child.multimesh.get_instance_transform(i).origin
							if pos.length() > 16 and (snowman_at == Vector3.ZERO or pos.length() < snowman_at.length()):
								snowman_at = pos
	check_equal(counts.christmas_tree, 1, "one streamed tree across all districts")
	check_equal(counts.snowman + counts.snowman_cap, Village._adaptive_winter(site, town.snow).size() - 1, "streamed snowmen")
	print("Winter fixture ", site.seed, " ", counts)
	if DisplayServer.get_name() == "headless" or not OS.has_environment("IGN_CAPTURE_WINTER"):
		return
	player.leave()
	scene._screen.hide()
	var camera := Camera3D.new()
	scene.add_child(camera)
	camera.make_current()
	var sheet: Image
	for panel in 3:
		if panel == 2:
			scene._wait_for_sun(Vector2(-5, -2))
		var eye := tree_at.normalized() * (-5.0 if panel == 0 else -1.0)
		var target := tree_at + Vector3.UP * 3.6
		if panel == 1:
			eye = snowman_at.move_toward(Vector3.ZERO, 4.2)
			target = snowman_at + Vector3.UP * 1.1
		eye.y = town.get_ground(eye.x, eye.z) + 1.8
		camera.global_position = town.to_global(eye)
		camera.look_at(town.to_global(target), town.global_basis.y)
		world.keep_solid_near(camera, 12.0)
		for frame in 15:
			await tree.process_frame
		await _wait(func() -> bool: return world.is_terrain_ready(), 6500)
		await RenderingServer.frame_post_draw
		var shot := tree.root.get_texture().get_image()
		var size := shot.get_size()
		if not sheet:
			sheet = Image.create(size.x, size.y * 3, false, shot.get_format())
		sheet.blit_rect(shot, Rect2i(Vector2i.ZERO, size), Vector2i(0, panel * size.y))
	camera.free()
	check_equal(sheet.save_jpg(ProjectSettings.globalize_path("user://test/winter.jpg"), 0.96), OK, "winter views")


func test_winter_scenery() -> void:
	var home: IgnBodyDef = world.system.bodies.filter(func(body: IgnBodyDef) -> bool: return body.id == &"home")[0]
	var tested := 0
	var views := 0
	var seen := 0
	var counts: Array[int] = []
	for entry: Dictionary in home.terrain.get_villages(home.radius_km):
		if absf(entry["latitude"]) <= Village.COLD:
			continue
		var layout := IgnTerrainDef.get_village_plan(entry["size"], entry["seed"])
		var original := layout.duplicate(true)
		var snow := Settlement.get_snow(entry["latitude"])
		var items := Village._winter_places(layout, snow)
		var trees := items.filter(func(item: Dictionary) -> bool: return item["kind"] == &"christmas_tree")
		check_equal(trees.size(), 1, "tree for seed %d" % entry["seed"])
		var count := items.size() - trees.size()
		if snow >= 0.3:
			counts.append(count)
			for way: PackedVector2Array in layout["ways"]:
				if way.size() <= 2:
					continue
				for k in way.size() - 1:
					var eye := way[k].lerp(way[k + 1], 0.5)
					if eye.length() > layout["built"]:
						continue
					for end: Vector2 in [way[k], way[k + 1]]:
						views += 1
						seen += int(_sees_snowman(layout, items, eye, eye.direction_to(end)))
		else:
			check_equal(count, 0, "no snowmen without snow")
		check_equal(items, Village._winter_places(layout, snow), "same scenery on return")
		check_equal(layout, original, "villagers still see the original plan")
		tested += 1
	check(tested > 0, "checked cold villages")
	print("Snowmen: %s to %s across %d villages; %d of %d street views" % [counts.min(), counts.max(), counts.size(), seen, views])
	check(views > 0 and seen >= 0.9 * views, "most views along streets include a snowman")


func test_winter_clothes() -> void:
	for who in Figure.VILLAGERS:
		for is_cold: bool in [false, true]:
			check(ResourceLoader.exists(Figure.get_villager_path(who, is_cold)), "clothes for %s" % who)
	people.fox_enabled = false
	var village := await _visit(7.0, 7.0)
	var home_cast := _local_cast()
	check(not village.is_cold and village.snow == 0.0, "warm at the launch site")
	await _wait(func() -> bool: return people.population_ready(), 60)
	check(people.people.all(func(one: Spectator) -> bool: return not one._wears_winter), "no coats here")
	# A village far in the north or south.
	player.leave()
	var number := -1
	for k in villages.entries.size():
		if absf(villages.entries[k]["latitude"]) > 60.0:
			number = k
	check(number >= 0, "there are some")
	world.place(&"home", villages.entries[number]["latitude"], villages.entries[number]["longitude"], 3.0)
	var camera := Camera3D.new()
	scene.add_child(camera)
	camera.make_current()
	await _wait(func() -> bool: return people.village != null and people.village.is_cold and people.population_ready(), 1200)
	check(people.village != null and people.village.is_cold and people.village.snow > 0.3, "cold and snowy")
	await _wait(func() -> bool: return people.village._steps.is_empty(), 10)
	var trees := 0
	var snowmen := 0
	for child in people.village.get_children():
		if child is MultiMeshInstance3D:
			match child.multimesh.mesh.resource_name:
				"christmas_tree": trees += child.multimesh.instance_count
				"snowman", "snowman_cap": snowmen += child.multimesh.instance_count
	check_equal(trees, 1, "one decorated tree in the square")
	check(snowmen >= 12, "snowmen throughout the village")
	check(people.people.all(func(one: Spectator) -> bool: return one._wears_winter), "everybody has put on a coat")
	_check_cast(people._wearing_foxes, true)
	for occasion: StringName in [&"waving", &"landed"]:
		var cold: Array[String] = people.cold_phrases.get(occasion)
		check(not cold.is_empty(), "%s: cold dialogue available" % occasion)
		for cycle in 2:
			var remaining := cold.duplicate()
			for k in cold.size():
				remaining.erase(people.get_next_words("Greta", occasion))
			check(remaining.is_empty(), "%s: all cold lines once per cycle" % occasion)
	# Use the same cold village and camera, with the real climate rather than a clothing override.
	people.fox_winter_count = villages.entries.size()
	people.fox_summer_count = 0
	people.fox_enabled = true
	await _wait_for_cast()
	_check_cast(true, true)
	world.place(&"home", MIDDLE.x, MIDDLE.y, 3.0)
	await _wait(func() -> bool: return people.population_ready() and people._village_number == villages.get_home(), 1800)
	check_equal(_local_cast(), home_cast, "returning from a winter fox village restores the ordinary summer cast")


func test_nobody_walks_against_a_wall() -> void:
	await _visit(7.0, 7.0)
	people.sleepers = 0.0
	# From every place to every other one there is a way that leads through no wall.
	var chance := RandomNumberGenerator.new()
	chance.seed = 3
	var found := 0
	for k in 40:
		var from := people.keep_out(Vector3(chance.randf_range(-90.0, 90.0), 0.0, chance.randf_range(-90.0, 90.0)))
		var spot := people._strolls[chance.randi() % people._strolls.size()]
		var to := people.keep_out(Vector3(spot.x, 0.0, spot.y))
		var route := people.find_route(from, to)
		if route.is_empty():
			continue
		found += 1
		check(Vector2(route[-1].x - to.x, route[-1].z - to.z).length() < 0.1, "it ends where he wants to go")
		var before := from
		for corner in route:
			check(people._is_open(before, corner), "nothing in the way")
			before = corner
	check(found >= 34, "%d of 40 ways" % found)
	# Nobody trembles in front of a house: whoever walks for some seconds gets somewhere.
	Engine.time_scale = 4.0
	var stuck := 0
	for round_of in 14:
		var began := {}
		var always := {}
		for one in people.people:
			began[one] = one.position
			always[one] = one.visible
		for i in 60:
			await tree.process_frame
			for one in people.people:
				always[one] = always[one] and one._clips.current_animation in [&"walk", &"run"]
		for one in people.people:
			stuck += int(always[one] and one.position.distance_to(began[one]) < 0.3)
	check_equal(stuck, 0, "times that somebody walked without getting anywhere")


func test_fur() -> void:
	for who in Figure.VILLAGERS:
		var figure := Figure.make(who, false, false, true)
		var fur: MeshInstance3D = figure.find_child("Fur", true, false)
		check(fur != null, "%s wears some fur" % who)
		for part: Array in [["Fur", Fur.LAYERS], ["FurFar", Fur.FAR_LAYERS]]:
			var layers := 0
			var look: Material = (figure.find_child(part[0], true, false) as MeshInstance3D).material_override
			while look:
				layers += 1
				look = look.next_pass
			check_equal(layers, part[1], "layers of %s" % part[0])
		check(fur.skin != null and fur.get_node_or_null(fur.skeleton) is Skeleton3D, "it moves with the body")
		check(figure.find_children("*", "MeshInstance3D", true, false)[0].name != &"Fur", "the body comes first")
		figure.free()
		figure = Figure.make(who, false)
		check(figure.find_child("Fur", true, false) == null, "none in summer")
		figure.free()
