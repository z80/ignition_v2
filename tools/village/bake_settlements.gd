extends SceneTree
## S6a. Run with the project's editor binary, outside the normal game startup path.
## By default rebuild the shipped world. Pass -- verify for a read-only check.

var _first := {}


func _initialize() -> void:
	var system: IgnSystemDef = load("res://bodies/home_system.tres")
	var home: IgnBodyDef = system.bodies.filter(func(b: IgnBodyDef) -> bool: return b.id == &"home")[0]
	var verify := "verify" in OS.get_cmdline_user_args()
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] in ["acceptance", "audit"]:
		quit(_acceptance(home, args[1].to_int(), args[0] == "audit"))
		return
	if args.size() >= 4 and args[0] == "town":
		var town_seed := args[1].to_int()
		var homes := args[2].to_int()
		var span := args[3].to_int()
		var opts := {"cache": "require", "summary": true, "terrain_first": true, "metrics": true, "town_metrics": town_seed}
		if homes > 0:
			opts.merge({"trial_seed": town_seed, "trial_homes": homes, "trial_span": span, "trial_build": not verify})
		var towns := home.terrain.plan_settlements(home.radius_km, 100000, opts)
		var id := towns.find_custom(func(town: Dictionary) -> bool: return town.seed == town_seed)
		print("Town experiment ", home.terrain.settlement_cache_info())
		if id < 0:
			quit(1)
			return
		var record := {}
		for field in ["seed", "latitude", "longitude", "homes", "span_m", "occupied_m2", "cluster_count", "frontages", "road_m", "road_sections", "road_grade", "cut_m", "fill_m"]:
			record[field] = towns[id][field]
		print("Town metrics ", JSON.stringify(record))
		quit(0)
		return
	var comparison := "terrain-first" in OS.get_cmdline_user_args()
	var options := {"cache": "require" if verify else "bake", "inspection": not comparison, "summary": true, "terrain_first": comparison, "metrics": comparison}
	var start := Time.get_ticks_usec()
	var plans := home.terrain.plan_settlements(home.radius_km, 100000, options)
	var info := home.terrain.settlement_cache_info()
	var elapsed := (Time.get_ticks_usec() - start) * .001
	print("S6a ", info, " catalogue ms: ", elapsed)
	if plans.is_empty() or info.status != ("bundled" if verify else "baked"):
		push_error("No matching baked world. Check the settings, storage and generator revision.")
		quit(1)
		return
	if comparison:
		var control := home.terrain.plan_settlements(home.radius_km, 100000, {"cache": "require", "summary": true, "metrics": true})
		if control.size() != plans.size() or plans.any(func(p: Dictionary) -> bool: return p.settlement_fixed and not p.placed):
			push_error("Comparison control missing or fixed site rejected")
			quit(1)
			return
		if not verify:
			options.cache = "require"
			if plans != home.terrain.plan_settlements(home.radius_km, 100000, options):
				push_error("Comparison catalogue round trip failed")
				quit(1)
				return
		_report("S8", control)
		_report("Terrain-first", plans)
		quit(0)
		return
	var sites := home.terrain.get_villages(home.radius_km)
	var works := home.terrain.get_works(home.radius_km)
	var clusters := 0
	for plan: Dictionary in plans:
		clusters += plan.cluster_count
		if plan.settlement_fixed and not plan.placed:
			push_error("A hand-placed settlement failed to fit")
			quit(1)
			return
	print("S6a sites: ", sites.size(), " clusters: ", clusters, " works: ", works.size(),
		" fingerprints: ", hash(plans), " / ", hash(sites), " / ", hash(works))
	if not verify:
		options.cache = "require"
		var again := home.terrain.plan_settlements(home.radius_km, 100000, options)
		if home.terrain.settlement_cache_info().status != "bundled" or again != plans or sites != home.terrain.get_villages(home.radius_km) or works != home.terrain.get_works(home.radius_km):
			push_error("Baked settlement round trip failed")
			quit(1)
			return
		print("S6a fresh and cached plans, catalogue and works match")
	quit(0)


func _report(label: String, plans: Array) -> void:
	var total := {"requests": 0, "homes": 0, "placed": 0, "adaptive": 0, "rejected": 0, "moved": 0, "routes": 0, "ha": 0.0}
	var mix := {}
	var crops := {}
	var counts := {}
	var trails := 0
	var buffered := 0
	var peak_edit := 0.0
	var compounds := {"platforms": 0, "lanes": 0, "unfitted": 0, "peak_grade": 0.0}
	for site: Dictionary in plans:
		total.requests += site.requested_homes
		if not site.placed:
			total.rejected += 1
			continue
		total.placed += 1
		total.homes += site.homes
		total.adaptive += int(site.get("terrain_first", false))
		total.moved += int(site.centre_shift_m > 0.01)
		if site.get("terrain_first", false):
			buffered += site.buffered
			for item: Dictionary in site.landmarks:
				var kind: String = ["hall", "glass", "polar", "mill", "original"][item.kind]
				if item.kind == 4:
					kind = ["factory", "thermal", "nuclear", "wind"][item.variant]
				counts[kind] = counts.get(kind, 0) + 1
				trails += int(item.trail > 1)
				peak_edit = maxf(peak_edit, item.edit)
			if site.demand.productive_m2 > 0:
				var row: Dictionary = crops.get_or_add(site.demand.cultivation, {
					"sites": 0, "within": 0, "empty": 0, "stopped": {}, "before": 0.0, "after": 0.0,
					"requested": 0, "missing": 0.0, "improved": 0, "prior_within": 0})
				var wanted: int = site.demand.productive_m2
				row.sites += 1
				row.within += int(absf(site.planted_m2 - wanted) <= wanted * 0.2)
				row.prior_within += int(absf(site.initial_crop_m2 - wanted) <= wanted * 0.2)
				row.improved += int(site.planted_m2 > site.initial_crop_m2)
				row.empty += int(site.planted_m2 == 0)
				if site.planted_m2 < wanted * 0.8:
					row.stopped[site.farm_passes] = row.stopped.get(site.farm_passes, 0) + 1
				row.requested += wanted
				row.before += site.initial_crop_m2
				row.after += site.planted_m2
				row.missing += site.crop_shortfall_m2
				if site.seed in [4067578864, 4061729609, 1576312142]:
					print("Farm ", site.seed, ": ", site.initial_crop_m2, " -> ", site.planted_m2, " / ", wanted, " m2 in ", site.farm_passes, " passes")
			compounds.platforms += site.pad_count
			compounds.lanes += site.service_count - site.pad_count
			compounds.unfitted += site.unused_pads
			compounds.peak_grade = maxf(compounds.peak_grade, site.service_grade)
		total.routes += site.routes
		total.ha += site.occupied_m2 / 10000.0
		mix[site.category] = mix.get(site.category, 0) + 1
	if total.adaptive:
		print("Compounds: ", compounds)
		print("Landmarks: ", counts, " trails ", trails, " buffered ", buffered, " peak edit m ", peak_edit)
		for type in crops:
			print(type, " m2 ", crops[type])
	print(label, " ", total, " mix ", mix, " fingerprint ", hash(plans))


## Editor-only, isolated cache. Always build S8 before the matching comparison.
func _acceptance(home: IgnBodyDef, scatter_seed: int, audit: bool) -> int:
	if scatter_seed not in [21, 42, 83]:
		return 1
	var terrain := home.terrain.duplicate() as IgnTerrainDef
	var rules := terrain.scatters.duplicate()
	var index := rules.find_custom(func(rule: IgnTerrainScatter) -> bool: return rule.kind == 8)
	var village := rules[index].duplicate() as IgnTerrainScatter
	village.seed = scatter_seed
	if village.village_density_multiplier != 3.0:
		return 1
	rules[index] = village
	terrain.scatters = rules
	if audit:
		var passed := true
		for adaptive in [false, true]:
			var report := _audit_world(terrain, home.radius_km, scatter_seed, adaptive)
			if report.is_empty():
				return 1
			print("AUDIT ", JSON.stringify(report))
			passed = passed and report.failures.is_empty()
		return 0 if passed else 2
	for pass_id in 2:
		for adaptive in [false, true]:
			var opts := {"acceptance": true, "cache": "bake", "summary": true, "metrics": true, "terrain_first": adaptive}
			var start := Time.get_ticks_usec()
			var plans := terrain.plan_settlements(home.radius_km, 100000, opts)
			var elapsed := Time.get_ticks_usec() - start
			var info := terrain.settlement_cache_info()
			if plans.is_empty() or info.status != "baked":
				push_error("Acceptance bake unavailable: " + str(info))
				return 1
			var checksum := FileAccess.get_sha256(info.path)
			opts.cache = "require"
			start = Time.get_ticks_usec()
			var readback := terrain.plan_settlements(home.radius_km, 100000, opts)
			var load_us := Time.get_ticks_usec() - start
			var key := "terrain_first" if adaptive else "s8"
			var record := {"seed": scatter_seed, "world": key, "pass": pass_id + 1, "bake_us": elapsed,
				"load_us": load_us, "sha256": checksum, "key": info.key, "summary_match": readback == plans,
				"bytes": FileAccess.open(info.path, FileAccess.READ).get_length(), "sites": plans.size()}
			print("ACCEPT ", JSON.stringify(record))
			if checksum.is_empty() or readback != plans or terrain.settlement_cache_info().path != info.path:
				return 1
			if pass_id == 0:
				_first[key] = checksum
			elif checksum != _first[key]:
				push_error("Non-deterministic " + key + " bake")
				return 1
	return 0


func _increment(counts: Dictionary, key: String, n := 1) -> void:
	counts[key] = counts.get(key, 0) + n


func _connected(paths: Array) -> bool:
	if paths.is_empty():
		return false
	var junctions := {}
	for i in paths.size():
		for point: Vector2 in paths[i]:
			junctions.get_or_add(point, []).append(i)
	var seen := {}
	var queue := [0]
	while not queue.is_empty():
		var i: int = queue.pop_back()
		if seen.has(i):
			continue
		seen[i] = true
		for point: Vector2 in paths[i]:
			if junctions.has(point):
				queue.append_array(junctions[point])
				junctions.erase(point)
	return seen.size() == paths.size()


func _audit_world(terrain: IgnTerrainDef, radius_km: float, scatter_seed: int, adaptive: bool) -> Dictionary:
	var opts := {"acceptance": true, "cache": "require", "summary": true, "inspection": true,
		"metrics": true, "terrain_first": adaptive, "audit": true}
	var plans := terrain.plan_settlements(radius_km, 100000, opts)
	var info := terrain.settlement_cache_info()
	if plans.is_empty() or info.status != "bundled":
		push_error("Missing acceptance cache for seed %d" % scatter_seed)
		return {}
	var result := {"seed": scatter_seed, "world": "terrain_first" if adaptive else "s8", "key": info.key,
		"sha256": FileAccess.get_sha256(info.path), "candidates": plans.size(), "placed": 0, "adaptive": 0,
		"homes": 0, "requested_homes": 0, "categories": {}, "requested_categories": {}, "clusters": {},
		"hemispheres": {}, "rejected": [], "industry_draws": 0, "industry_fitted": 0, "factory_requests": 0,
		"factory_sites": 0, "factory_unmet": [], "farms": {}, "unmeasured_farms": {},
		"diagnostics": [], "fixed": 0, "rejected_industry": 0, "accepted_industry": [], "landmarks": {}, "trails": {}, "original_works": {},
		"failures": {}, "walk_paths": 0, "climate_landmarks": {}, "rejection_categories": {}, "services": 0}
	for site: Dictionary in plans:
		result.requested_homes += site.requested_homes
		_increment(result.requested_categories, site.requested_category)
		result.industry_draws += int(site.industry_selected)
		result.factory_requests += int(site.demand.factory_m2 > 0)
		if site.demand.productive_m2 > 0 and not site.get("terrain_first", false):
			_increment(result.unmeasured_farms, "legacy" if site.placed else "rejected")
		if not site.placed:
			result.rejected.append(site.seed)
			result.rejected_industry += int(site.industry_selected)
			_increment(result.rejection_categories, site.requested_category)
			if site.settlement_fixed:
				result.failures.get_or_add("fixed", []).append(site.seed)
			continue
		result.placed += 1
		result.homes += site.homes
		_increment(result.categories, site.category)
		_increment(result.clusters, str(site.cluster_count))
		_increment(result.hemispheres, "north" if site.latitude >= 0 else "south")
		result.fixed += int(site.settlement_fixed)
		var a: Dictionary = site.audit
		if a.approach or site.seed == 3381006907:
			result.diagnostics.append([site.seed, site.latitude, site.longitude, site.homes, a.get("failed_check", "pass"), a.get("isolated_ok", true)])
		if site.industry_selected and (a.factories or a.power):
			result.accepted_industry.append(site.seed)
		for key in ["approach", "service", "climate", "buffers", "protected", "crop_area"]:
			if a[key] != 0:
				result.failures.get_or_add(key, []).append([site.seed, a[key]])
		if site.demand.production not in ["none", "food_processing", "general", "machinery", "heavy_machinery", "metallurgy", "electronics", "robotics"]:
			result.failures.get_or_add("production", []).append(site.seed)
		result.industry_fitted += int(site.industry_selected and (a.factories > 0 or a.power > 0))
		result.factory_sites += int(a.factories > 0)
		if site.demand.factory_m2 > 0 and a.factories == 0:
			result.factory_unmet.append(site.seed)
		if not site.get("terrain_first", false):
			continue
		result.adaptive += 1
		result.services += site.service_count
		for p: Dictionary in site.landmarks:
			var name: String = ["hall", "glass", "polar", "mill", "factory", "thermal", "nuclear", "wind"][p.kind + (p.variant if p.kind == 4 else 0)]
			_increment(result.landmarks, name)
			_increment(result.climate_landmarks.get_or_add(site.demand.climate, {}), name)
			_increment(result.trails, name, int(p.trail > 1))
			if name == "mill" and p.trail < 2:
				result.failures.get_or_add("mill_access", []).append(site.seed)
		if site.demand.productive_m2:
			var farm: Dictionary = result.farms.get_or_add(site.demand.parcel_climate, {
				"requests": 0, "within": 0, "requested_m2": 0, "planted_m2": 0.0, "shortfall_m2": 0.0, "below": []})
			farm.requests += 1
			farm.requested_m2 += site.demand.productive_m2
			farm.planted_m2 += site.planted_m2
			farm.shortfall_m2 += site.crop_shortfall_m2
			if absf(site.demand.productive_m2 - site.planted_m2) <= 0.2 * site.demand.productive_m2:
				farm.within += 1
			else:
				farm.below.append(site.seed)
			if site.demand.parcel_climate == "snowy" and (not site.regional_grid or not site.demand.lighting_required or site.demand.cultivation != "insulated" or site.planted_m2 <= 0):
				result.failures.get_or_add("polar_grid", []).append(site.seed)
	for town: Dictionary in terrain.get_villages(radius_km):
		if town.has("walking"):
			result.walk_paths += town.walking.size()
			if not _connected(town.walking):
				result.failures.get_or_add("walking", []).append(town.seed)
	for item: Dictionary in terrain.get_works(radius_km):
		_increment(result.original_works, ["factory", "thermal", "nuclear", "wind"][item.kind])
	return result
