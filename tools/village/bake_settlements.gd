extends SceneTree
## S6a. Run with the project's editor binary, outside the normal game startup path.
## By default rebuild the shipped world. Pass -- verify for a read-only check.

func _initialize() -> void:
	var system: IgnSystemDef = load("res://bodies/home_system.tres")
	var home: IgnBodyDef = system.bodies.filter(func(b: IgnBodyDef) -> bool: return b.id == &"home")[0]
	var verify := "verify" in OS.get_cmdline_user_args()
	var options := {"cache": "require" if verify else "bake", "inspection": true, "summary": true}
	var start := Time.get_ticks_usec()
	var plans := home.terrain.plan_settlements(home.radius_km, 100000, options)
	var info := home.terrain.settlement_cache_info()
	var elapsed := (Time.get_ticks_usec() - start) * .001
	print("S6a ", info, " catalogue ms: ", elapsed)
	if plans.is_empty() or info.status != ("bundled" if verify else "baked"):
		push_error("No matching baked world. Check the settings, storage and generator revision.")
		quit(1)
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
