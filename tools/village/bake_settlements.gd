extends SceneTree
## S6a. Run with the project's editor binary, outside the normal game startup path.
## By default rebuild the shipped world. Pass -- verify for a read-only check.

func _initialize() -> void:
	var system: IgnSystemDef = load("res://bodies/home_system.tres")
	var home: IgnBodyDef = system.bodies.filter(func(b: IgnBodyDef) -> bool: return b.id == &"home")[0]
	var verify := "verify" in OS.get_cmdline_user_args()
	var args := OS.get_cmdline_user_args()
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
