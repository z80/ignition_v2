extends TestCase
## Places in real size: from the ground of a planet to its moon.

const HOME: IgnSystemDef = preload("res://bodies/home_system.tres")
const REAL: IgnSystemDef = preload("res://bodies/solar_system.tres")

var world: IgnWorldView


func before() -> void:
	world = IgnWorldView.new()
	world.system = HOME
	world.body = &"home"
	tree.root.add_child(world)


func after() -> void:
	world.free()


func test_place_and_axes() -> void:
	world.place(&"home", 13.5, 50.692, 1.7)
	check_near(world.get_current_latitude(), 13.5, 1.0e-9, "latitude")
	check_near(world.get_current_longitude(), 50.692, 1.0e-9, "longitude")
	check_near(world.get_height_above_ground(), 1.7, 1.0e-6, "height")
	check(world.get_up().is_equal_approx(Vector3.UP), "up is +Y")
	world.move(Vector3(0.0, 0.0, -1000.0))
	check(world.get_current_latitude() > 13.7, "-Z is north")
	check_near(world.get_current_longitude(), 50.692, 1.0e-6, "straight north")
	world.move(Vector3(1000.0, 0.0, 0.0))
	check(world.get_current_longitude() > 50.9, "+X is east")
	world.move(Vector3(0.0, -5000.0, 0.0), 1.7)
	check_near(world.get_height_above_ground(), 1.7, 1.0e-6, "not below the ground")


func test_one_step_on_the_real_earth() -> void:
	world.body = &"earth"
	world.system = REAL
	world.place(&"earth", 48.0, 11.0, 100.0)
	var before := world.get_height()
	for i in 1000:
		world.move(Vector3(0.0, 0.001, 0.0))
	check_near(world.get_height() - before, 1.0, 1.0e-4, "millimetres add up on a planet of 6371 km")


func test_cloud_layers_only_on_earth() -> void:
	for system: IgnSystemDef in [HOME, REAL]:
		for body: IgnBodyDef in system.bodies:
			if body.id == &"home" or body.id == &"earth":
				check(body.air.cloud_height_km > 0.0 and body.air.cloud_height_km < body.air.thickness_km, "layer inside Earth's air")
				check_near(body.air.cloud_thickness_km, 0.5, 0.0001, "500 m of local mist")
				check(body.air.cloud_height_km + 0.5 * body.air.cloud_thickness_km < body.air.thickness_km, "cloud top below space")
				check(body.air.cloud_bank_km > body.air.cloud_height_km + 0.61, "separate low and middle bands")
				check(body.air.cloud_cirrus_km > body.air.cloud_bank_km + 0.48, "cirrus above the banks")
				check(body.air.cloud_cirrus_km + 0.12 < body.air.thickness_km, "all layers inside atmosphere")
				check(body.air.cloud_bank_speed != body.air.cloud_speed and body.air.cloud_cirrus_speed != body.air.cloud_bank_speed, "independent drift")
				check(body.air.cloud_size_km > 0.0 and body.air.cloud_speed != 0.0, "moving formations")
			else:
				check(body.air == null or body.air.cloud_height_km == 0.0, "no clouds on " + String(body.id))


func test_cloud_heights_drift_and_bounds() -> void:
	for body in [&"home", &"earth"]:
		if body == &"earth":
			world.body = body
			world.system = REAL
		world.place(body, 7.215, -177.36, 0.0)
		world.time_days = 3060.2 / 86400.0
		var air := world.get_body_def().air
		var nominal := Vector3(air.cloud_height_km, air.cloud_bank_km, air.cloud_cirrus_km) * 1000.0
		var amplitudes := Vector3(120.0, 300.0, 200.0)
		var centre := world.get_cloud_heights(Vector3.ZERO)
		var span := Vector3.ZERO
		var extremes := Vector3.ZERO
		for i in range(-8, 9):
			for j in range(-8, 9):
				var sample := world.get_cloud_heights(Vector3(2500 * i, 0, 2500 * j))
				span = span.max((sample - centre).abs())
				extremes = extremes.max((sample - nominal).abs())
		for layer in 3:
			check(extremes[layer] <= amplitudes[layer] + 0.01, "bounded relief %s" % layer)
			check(span[layer] > 0.5 * amplitudes[layer], "each layer undulates")
		check_near(world.get_cloud_heights(Vector3.RIGHT).distance_to(centre), 0, 1.0, "continuous across one metre")
		check_near(world.get_cloud_heights(Vector3.UP * 10000).distance_to(centre), 0, 0.01, "independent of eye altitude")
		world.time_days += 600.0 / 86400.0
		check(world.get_cloud_heights(Vector3.ZERO).distance_to(centre) > 1.0, "drifts with world time")
		world.time_days = 3060.2 / 86400.0
		world.cloud_quality = 0
		var offset := Vector3(1600.0, 375.0, -650.0)
		world.move_origin(offset)
		world.set_turning_with_ground(false)
		check_near(world.get_cloud_heights(-offset).distance_to(centre), 0, 0.1, "same displaced layers after rebase")


func test_cloud_relief_controls() -> void:
	var system := HOME.duplicate(true)
	for body: IgnBodyDef in system.bodies:
		if body.id == &"home":
			body.air.cloud_relief_km = 0.0
			body.air.cloud_bank_relief_km = 0.0
			body.air.cloud_cirrus_relief_km = 0.0
	world.system = system
	world.place(&"home", 7.215, -177.36, 1.7)
	world.time_days = 3060.2 / 86400.0
	check_equal(world.get_cloud_heights(Vector3.ZERO), Vector3(1600, 3400, 7500), "zero relief restores flat layers")
	world.get_body_def().air.cloud_bank_relief_km = 0.15
	var changed := world.get_cloud_heights(Vector3.ZERO)
	check(changed.x == 1600 and changed.z == 7500, "independent relief controls")
	check(absf(changed.y - 3400.0) > 1.0 and absf(changed.y - 3400.0) <= 150.0, "bank alone moves")


func test_displaced_cloud_precipitation() -> void:
	world.place(&"home", 7.215, -177.36, 0.0)
	world.time_days = 20988.0 / 86400.0
	var top := world.get_cloud_heights(Vector3.ZERO).y
	check(top > 3500.0, "reference bank rises above the old sheet")
	var below := Vector3.UP * (3500.0 - world.get_height())
	check(world.get_weather(below).precipitation > 0.01, "rain still falls below the raised centre")
	var above := Vector3.UP * (top + 2.0 - world.get_height())
	check_equal(world.get_weather(above).precipitation, 0.0, "nothing falls above the local bank")
	world.place(&"moon", 0, 0, 1.7)
	check_equal(world.get_cloud_heights(Vector3.ZERO), Vector3.ZERO, "cloudless body")


func test_cloud_shadow_on_local_light() -> void:
	world.place(&"home", 7.215, -177.36, 2.0)
	var sun: DirectionalLight3D
	for child in world.get_children(true):
		if child is DirectionalLight3D:
			sun = child
	check(sun != null, "directional light for nearby objects")
	if not sun:
		return
	# The elevated sheet shifts the shadow edge past this point at 1820 s.
	world.time_days = 1820.0 / 86400.0
	var uncovered := sun.light_energy
	world.cloud_shadows = true
	check_near(sun.light_energy / uncovered, 0.403, 0.015, "partial shade at the displaced edge")
	world.cloud_shadows = false
	world.time_days = 1900.0 / 86400.0
	var clear := sun.light_energy
	var sky := world.get_skylight()
	var exposure := world.get_current_exposure()
	world.cloud_shadows = true
	check_near(sun.light_energy / clear, 0.35, 0.01, "direct sunlight reduced in a bank")
	check_equal(world.get_skylight(), sky, "ambient sky unaffected")
	check_equal(world.get_current_exposure(), exposure, "exposure unchanged")
	world.clouds = false
	check_near(sun.light_energy, clear, 1e-5, "no shadow when the layer is hidden")
	world.clouds = true
	world.time_days = 3350.0 / 86400.0
	var gap := sun.light_energy
	world.cloud_shadows = false
	check_near(gap, sun.light_energy, 0.01, "gap passes sunlight")
	world.time_days = 1900.0 / 86400.0
	world.cloud_shadows = true
	check_near(sun.light_energy / clear, 0.35, 0.01, "same clock restores shade")
	world.move(world.get_up() * 2500.0)
	var above := sun.light_energy
	world.cloud_shadows = false
	check_near(above, sun.light_energy, 1e-5, "no shade above the layer")


func test_rain_weather_field() -> void:
	# A gap, drizzle and overlapping wet decks at the launch site.
	world.place(&"home", 7.215, -177.36, 1.7)
	world.time_days = 20988.0 / 86400.0
	var wet := world.get_weather(Vector3.ZERO)
	check(wet.rain > 0.65 and wet.rain <= 1.0, "heavy shower")
	check(wet.moisture > 0.5 and wet.temperature_c > 20.0, "warm humid coast")
	for level in 4:
		world.cloud_quality = level
		world.cloud_shadows = level % 2 == 0
		check_equal(world.get_weather(Vector3.ZERO), wet, "weather independent of displayed clouds")
	var aloft := world.get_weather(Vector3.UP * 1800.0)
	check(aloft.rain > 0.4 and aloft.rain < wet.rain, "only the middle deck rains here")
	check(aloft.temperature_c < wet.temperature_c, "cooler at height")
	var bank_top := world.get_cloud_heights(Vector3.ZERO).y
	check_equal(world.get_weather(Vector3.UP * bank_top).precipitation, 0.0, "no rain above middle bank")
	world.time_days = 3240.0 / 86400.0
	check_equal(world.get_weather(Vector3.ZERO).rain, 0.0, "clear gap")
	world.time_days = 3540.0 / 86400.0
	var light := world.get_weather(Vector3.ZERO)
	check(light.rain > 0.05 and light.rain < 0.25, "drizzle")
	world.time_days = 20988.0 / 86400.0
	check_equal(world.get_weather(Vector3.ZERO), wet, "same shower after clock jump")
	var shift := Vector3(520.5, 210.0, -321.0)
	world.move_origin(shift)
	check_near(world.get_weather(-shift).rain, wet.rain, 0.0001, "same column after changing origin")
	world.set_turning_with_ground(false)
	check_near(world.get_weather(-shift).rain, wet.rain, 0.0001, "same column in the inertial frame")


func test_rain_climate_and_bodies() -> void:
	world.place(&"home", 65.0, 2.0, 1.7)
	world.time_days = 11640.0 / 86400.0
	var cold := world.get_weather(Vector3.ZERO)
	check(cold.precipitation > 0.1 and cold.temperature_c < -1.0, "precipitation in the cold")
	check_equal(cold.rain, 0.0, "do not rain instead of snow")
	for body in [&"moon", &"rust"]:
		world.place(body, 0.0, 0.0, 1.7)
		check(world.get_weather(Vector3.ZERO).is_empty(), "no Earth weather on " + String(body))
	world.body = &"earth"
	world.system = REAL
	world.place(&"earth", 0.0, 12.0, 1.7)
	world.time_days = 160140.0 / 86400.0
	var real := world.get_weather(Vector3.ZERO)
	check(real.rain > 0.55, "real-size Earth shower")
	check_equal(world.get_weather(Vector3.UP * 5000.0).rain, 0.0, "rise above real Earth rain")
	world.time_days = 48840.0 / 86400.0
	check_equal(world.get_weather(Vector3.ZERO).rain, 0.0, "real-size Earth gap")


func test_snow_through_freezing_level() -> void:
	# Climb in a single precipitating column, still below the low deck. The
	# phase can change continuously here without any change in total water.
	world.place(&"home", 42.0, 2.0, 2.0)
	world.time_days = 24660.0 / 86400.0
	var surface := world.get_weather(Vector3.ZERO)
	check(surface.rain > 0.2 and surface.snow == 0.0, "liquid at the warm surface")
	var previous := 0.0
	for step in 13:
		var temperature := 2.0 - step * 0.25
		var rise: float = (surface.temperature_c - temperature) * 1000.0 / 6.5
		var sample := world.get_weather(Vector3.UP * rise)
		check_near(sample.precipitation, surface.precipitation, 0.0001, "same column")
		check_near(sample.rain + sample.snow, surface.precipitation, 0.0001, "one precipitation budget")
		check(sample.snow >= previous and sample.snow - previous < 0.13 * surface.precipitation, "gradual freezing")
		previous = sample.snow
		if step == 6:
			check_near(sample.snow, sample.rain, 0.0001, "equal shares at 0.5 C")
	check_near(previous, surface.precipitation, 0.0001, "all snow at -1 C")
	check_equal(world.get_weather(Vector3.UP * 4000.0).snow, 0.0, "cold clear air above both decks")


func test_snow_on_both_earths() -> void:
	world.place(&"home", 60.858674185, -160.62499294, 3.0)
	world.time_days = 21708.0 / 86400.0
	var village := world.get_weather(Vector3.ZERO)
	check(village.snow > 0.6 and village.rain == 0.0, "snow shower in the winter village")
	world.cloud_quality = 0
	world.time_days += 1.0
	world.time_days -= 1.0
	check_near(world.get_weather(Vector3.ZERO).snow, village.snow, 0.0001, "clock reset with clouds hidden")
	var shift := Vector3(120.0, 80.0, -64.0)
	world.move_origin(shift)
	world.set_turning_with_ground(false)
	check_near(world.get_weather(-shift).snow, village.snow, 0.0001, "snow follows the rotating ground")
	world.body = &"earth"
	world.system = REAL
	world.place(&"earth", 46.0, 12.0, 2.0)
	world.time_days = 151380.0 / 86400.0
	var mix := world.get_weather(Vector3.UP * 100.0)
	var cold := world.get_weather(Vector3.UP * 368.0)
	check(mix.rain > 0.1 and mix.snow > 0.1, "mixed precipitation on real Earth")
	check(cold.rain == 0.0 and cold.snow > 0.2, "snow after climbing")
	check_near(mix.rain + mix.snow, cold.snow, 0.0001, "snow replaces rain on real Earth")


func test_wet_surfaces_follow_rain_history() -> void:
	world.place(&"home", 7.215, -177.36, 0.0)
	world.time_days = 20988.0 / 86400.0
	var soaking := world.get_surface_weather(Vector3.ZERO)
	check(soaking.x > 0.9 and soaking.x <= 1.0, "wet ground under shower")
	check_near(soaking.y, world.get_weather(Vector3.ZERO).rain, 0.0001, "liquid drives impacts")
	var film := 1.0
	for t in [3240, 3270, 3300, 3360]:
		world.time_days = t / 86400.0
		var surface := world.get_surface_weather(Vector3.ZERO)
		check_equal(surface.y, 0.0, "no splashes between showers")
		check(surface.x >= 0.0 and surface.x < film, "drying in a gap")
		film = surface.x
	check_equal(film, 0.0, "dry after two minutes")
	world.cloud_quality = 0
	world.time_days = 20988.0 / 86400.0
	var shift := Vector3(214, 440, 77)
	world.move_origin(shift)
	check(world.get_surface_weather(-shift).is_equal_approx(soaking), "rewind and translate the origin")
	world.place(&"home", 60.858674185, -160.62499294, 3.0)
	world.time_days = 21708.0 / 86400.0
	check_equal(world.get_surface_weather(Vector3.ZERO), Vector2.ZERO, "no rain film under snow")
	world.place(&"rust", 0.0, 0.0, 0.0)
	check_equal(world.get_surface_weather(Vector3.ZERO), Vector2.ZERO, "no weather on Mars")
	world.body = &"earth"
	world.system = REAL
	world.place(&"earth", 0.0, 12.0, 1.7)
	world.time_days = 160140.0 / 86400.0
	check(world.get_surface_weather(Vector3.ZERO).x > 0.8, "rain film on real Earth")


func test_rain_shelter_columns() -> void:
	var surfaces := preload("res://world/surface_weather.gd").new()
	var material := ShaderMaterial.new()
	world.place(&"home", 7.215, -177.36, 0.0)
	world.time_days = 20988.0 / 86400.0
	var roof := StaticBody3D.new()
	var collision := CollisionShape3D.new()
	var slab := BoxShape3D.new()
	slab.size = Vector3(10.0, 0.4, 10.0)
	collision.shape = slab
	roof.add_child(collision)
	roof.position = Vector3.UP * 5.0
	world.add_child(roof)
	await tree.physics_frame
	await tree.physics_frame
	var eye := Vector3.UP * 1.8
	surfaces.update(world, null, eye, world.get_weather(eye), true, material)
	for i in 16:
		surfaces.physics(world, 1.0 / 60.0)
	surfaces.update(world, null, eye, world.get_weather(eye), true, material)
	check(surfaces.sheltered, "solid roof blocks rain")
	eye.x = 3.0
	surfaces.update(world, null, eye, world.get_weather(eye), true, material)
	check(surfaces.sheltered, "walking under the roof preserves the sampled cover")
	eye.x = 8.0
	surfaces.update(world, null, eye, world.get_weather(eye), true, material)
	check(not surfaces.sheltered, "rain outside the roof")
	# A clear flight volume must skip the grid, but not a high static roof.
	eye = Vector3.UP * 46.0
	for step in 4:
		eye.x = 4.0 * step
		surfaces.update(world, null, eye, world.get_weather(eye), true, material)
		surfaces.physics(world, 1.0 / 60.0)
		check(not surfaces._has_cover(), "clear flight bypasses the ray grid")
	roof.position.y = 52.0
	await tree.physics_frame
	await tree.physics_frame
	eye.x = 0.0
	surfaces.update(world, null, eye, world.get_weather(eye), true, material)
	for i in 16:
		surfaces.physics(world, 1.0 / 60.0)
	surfaces.update(world, null, eye, world.get_weather(eye), true, material)
	check(surfaces.sheltered and surfaces._has_cover(), "tall structure restores exact queries")
	world.time_days = 3360.0 / 86400.0
	surfaces.update(world, null, eye, world.get_weather(eye), true, material)
	check_equal(surfaces.response, Vector4.ZERO, "time jump invalidates the film cache")
	roof.free()
	world.place(&"home", 7.2432, -177.5265, 1.7)
	world.time_days = 20952.0 / 86400.0
	eye = Vector3.UP * (4.0 - world.get_height())
	check(world.get_cave_darkness(eye) < 0.01, "arch is open to daylight")
	surfaces.update(world, null, eye, world.get_weather(eye), true, material)
	check(surfaces.sheltered, "the rock arch still keeps out rain")
	surfaces.clear(world, null, material)
	check(not surfaces.sheltered and surfaces.response == Vector4.ZERO, "Off clears all effects")


func test_lightning_field() -> void:
	world.place(&"home", 7.215, -177.36, 2.0)
	var event := world.get_lightning(Vector3.ZERO, 539)
	check(not event.is_empty(), "storm across the valley")
	if event.is_empty():
		return
	world.time_days = event.time / 86400.0
	var point: Vector3 = world.get_planet_transform() * event.ground
	var target := world.get_weather(point)
	check_equal(world.get_weather(Vector3.ZERO).rain, 0.0, "dry observer")
	check(target.storm > 0.75 and target.rain > 0.45, "channel reaches an active rain column")
	check_near(event.height + world.get_height_of(point), world.get_cloud_heights(point).y, 0.2, "channel starts in the middle bank")
	var offset := Vector3(110, 60, 64)
	world.move_origin(offset)
	world.cloud_quality = 0
	world.set_turning_with_ground(false)
	check_equal(world.get_lightning(-offset, 539), event, "same strike after origin and frame changes")
	world.place(&"home", 60.858674185, -160.62499294, 3.0)
	world.time_days = 21708.0 / 86400.0
	check_equal(world.get_weather(Vector3.ZERO).storm, 0.0, "pure snow has no charge")
	for id in [&"moon", &"rust"]:
		world.place(id, 0.0, 0.0, 1.7)
		check(world.get_lightning(Vector3.ZERO, 539).is_empty(), "no terrestrial discharges on " + String(id))
	world.body = &"earth"
	world.system = REAL
	world.place(&"earth", 0.0, 12.0, 2.0)
	var real := world.get_lightning(Vector3.ZERO, 1457)
	check(not real.is_empty(), "real-size Earth storm")
	if not real.is_empty():
		world.time_days = real.time / 86400.0
		var foot: Vector3 = world.get_planet_transform() * real.ground
		check_near(world.get_height_of(foot) + real.height, world.get_cloud_heights(foot).y, 1.0, "real Earth cloud height")
	check(world.get_lightning(Vector3.UP * 60000.0, 1457).is_empty(), "no events in orbit")


func test_lightning_frequency() -> void:
	world.body = &"earth"
	world.system = REAL
	world.place(&"earth", 0.0, 12.0, 2.0)
	# Two minutes of active weather. Check actual scheduled events rather
	# than assuming that every window will have a suitable rain column.
	var first := floori(160140.0 / IgnWorldView.LIGHTNING_WINDOW)
	var previous := 0.0
	var strikes := 0
	for slot in range(first, first + floori(120.0 / IgnWorldView.LIGHTNING_WINDOW)):
		var event := world.get_lightning(Vector3.ZERO, slot)
		if event.is_empty():
			continue
		check(event.time - previous >= 3.0, "no rapid flashes")
		check_equal(floori(event.time / IgnWorldView.LIGHTNING_WINDOW), slot, "strike within its window")
		previous = event.time
		strikes += 1
	check(strikes >= 15 and strikes <= 20, "active storm: %d strikes over two minutes" % strikes)


func test_thunder_timing_and_warp() -> void:
	world.place(&"home", 7.215, -177.36, 2.0)
	var storm := preload("res://world/thunderstorm.gd").new()
	world.add_child(storm)
	storm._flashes = true # Exercise visuals even with a saved Off preference.
	var event := world.get_lightning(Vector3.ZERO, 441)
	check(not event.is_empty(), "nearby seeded discharge")
	if event.is_empty():
		return
	var ground: Vector3 = world.get_planet_transform() * event.ground
	var distance := ground.length()
	check(distance > 1500.0 and distance < 1800.0, "known strike range")
	for speed in [0.0, 100.0]:
		storm.stop()
		var delay: float = distance / (343.0 + speed)
		# Approach the strike in small steps; a jump of the clock is a reset.
		var elapsed := -0.10
		while elapsed < delay - 0.01:
			world.time_days = (event.time + elapsed) / 86400.0
			storm.update(ground.normalized() * maxf(elapsed, 0.0) * speed, 0.0, false)
			elapsed += 0.25
		check_equal(storm._pending.size(), 1, "sound has not arrived early")
		check(not storm._bolt.visible, "lightning faded before thunder")
		var listener: Vector3 = ground.normalized() * (delay + 0.01) * speed
		world.time_days = (event.time + delay + 0.01) / 86400.0
		storm.update(listener, 0.0, false)
		check(storm._pending.is_empty() and not storm._voices.is_empty(), "thunder reaches moving listener")
		storm.stop()
	for jump in ["rewind", "jump", "world warp", "flight warp"]:
		storm.stop()
		for t in [-0.05, 0.06]:
			world.time_days = (event.time + t) / 86400.0
			storm.update(Vector3.ZERO, 0.0, false)
		check(storm._bolt.visible and storm._pending.size() == 1, "strike before " + jump)
		storm.update(Vector3.ZERO, 0.0, false)
		check_equal(storm._pending.size(), 1, "paused clock doesn't duplicate an event")
		match jump:
			"rewind":
				world.time_days -= 2.0 / 86400.0
			"jump":
				world.time_days += 1.0
			"world warp":
				world.time_warp = 10.0
			"flight warp":
				storm.accelerated = true
		storm.update(Vector3.ZERO, 0.0, false)
		check(storm._pending.is_empty() and not storm._bolt.visible, "no stale event after " + jump)
		world.time_warp = 0.0
		storm.accelerated = false
	storm.stop()
	await tree.create_timer(0.3).timeout


func test_day_and_night() -> void:
	world.place(&"home", 0.0, 0.0, 1.7)
	var highest := -90.0
	var lowest := 90.0
	var day: float = 4.25228571 / 24.0
	for i in 100:
		world.time_days = day * i / 100.0
		var elevation := world.get_sun_elevation()
		var sunlight := world.get_sunlight()
		if elevation > 40.0:
			check(sunlight.b > 0.5 and sunlight.r > sunlight.b, "bright and a little warm")
			check(world.get_skylight().b > world.get_skylight().r, "the sky is blue")
		elif elevation < -20.0:
			check(sunlight.r < 1.0e-6, "no sunlight at night")
			check(world.get_current_exposure() > 2.0 * world.exposure, "the eye adapts")
		highest = maxf(highest, elevation)
		lowest = minf(lowest, elevation)
	check(highest > 65.0 and lowest < -65.0, "the sun rises and sets")


func test_journey_to_the_moon() -> void:
	world.place(&"home", 10.0, 0.0, 1.7)
	check(world.is_turning_with_ground(), "stands on the ground")
	var before := world.get_distance(&"moon")
	var jumped := false
	for i in 100000:
		var distance := world.get_distance(&"moon")
		if world.get_reference() == &"moon" and world.get_height_above_ground() < 1.0:
			break
		var step := clampf(world.get_height_above_ground(), 100.0, 2.0e5) * 0.1
		world.move(world.get_direction(&"moon") * step)
		# Changes of the reference and of the axes must not be felt.
		var change := distance - world.get_distance(&"moon")
		if world.get_height_above_ground() > 10.0 and absf(change - step) > 1.0:
			jumped = true
	check_equal(world.get_reference(), &"moon", "arrived")
	check(before > 1.0e7 and world.get_distance(&"moon") < 6.0e4, "at its ground")
	check(not jumped, "without a jump")
	check(world.is_turning_with_ground(), "stands on the new ground")
	check_equal(world.get_skylight(), Color(0, 0, 0, world.get_skylight().a), "black sky")


func test_ground() -> void:
	for system: IgnSystemDef in [HOME, REAL]:
		world.body = &"moon"
		world.system = system
		world.place(&"moon", 20.0, 40.0, 50.0)
		var below := world.get_ground(Vector3.ZERO)
		check(below.is_equal_approx(Vector3(0.0, -50.0, 0.0)), "the ground lies below")
		check_near(world.look_for_ground(Vector3.ZERO, Vector3.DOWN), 50.0, 0.1, "seen from above")
		check_near(world.look_for_ground(Vector3.ZERO, Vector3.UP), -1.0, 0.0, "no ground in the sky")
		var place := world.get_place(Vector3(300.0, 0.0, 0.0))
		check(place.y > 40.0 and absf(place.x - 20.0) < 0.001, "east")
		check(world.get_point(place.x, place.y).distance_to(world.get_ground(Vector3(300.0, 0.0, 0.0))) < 0.5, "there and back")


func test_mars_moons_ground_map_and_collision() -> void:
	var map := IgnSpaceView.new()
	map.system = HOME
	map.km_per_unit = 1.0
	tree.root.add_child(map)
	var marker := Node3D.new()
	world.add_child(marker)
	world.keep_solid_near(marker, 9.0)
	for id: StringName in [&"phobos", &"deimos"]:
		map.focus = id
		var index := map.get_star_system().get_body_ids().find(id)
		var body := HOME.bodies[index]
		var tip := body.terrain.shape_longitude
		var bottom := INF
		var top := -INF
		var lowest := Vector2.ZERO
		var highest := Vector2.ZERO
		for lat in range(-90, 91, 10):
			for lon in range(-180, 180, 10):
				var altitude := (map.get_place_position(id, lat, lon).length() - body.radius_km) * 1000.0
				if altitude < bottom:
					bottom = altitude
					lowest = Vector2(lat, lon)
				if altitude > top:
					top = altitude
					highest = Vector2(lat, lon)
		check(bottom < -200.0 and top > 200.0, "relief on both sides of datum: " + String(id))
		var sites := [highest, lowest, Vector2(0, tip), Vector2(0, tip - 180), Vector2(0, tip + 90), Vector2(90, 0), Vector2(-90, 0)]
		if id == &"phobos":
			# Stickney bed, inner crater, west rim, north ramp, Rubble Sea and middle groove.
			sites.append_array([Vector2(-6, -52), Vector2(-8, -58), Vector2(-6, -78),
				Vector2(9, -52), Vector2(25, -52), Vector2(-9, 18)])
			sites.append_array([Vector2(8, 72), Vector2(8.12, 72.02), Vector2(8.28491, 72.504395)])
			# Monolith crown, both debris fields, collapsed bank and shelf top.
			sites.append_array([Vector2(29.2, -68.6), Vector2(-1.8, -61.6), Vector2(-12.18, -45.92),
				Vector2(-14.3, 30.79), Vector2(-2, -44)])
		else:
			# Plains, Swift bed and buried side, Voltaire bed and lip, overlook.
			sites.append_array([Vector2(30, 106), Vector2(9, 114), Vector2(21, 114),
				Vector2(-23, 82), Vector2(-23, 96), Vector2(27, 137)])
			sites.append_array([Vector2(5, 130), Vector2(5.2, 130.06), Vector2(5.578506, 131.018616)])
			# Sleeping Giant, largest island, Voltaire trail, buried floor and broken lip.
			sites.append_array([Vector2(29.6, 89.9), Vector2(24.1, 116.85), Vector2(-17.667, 78.1479),
				Vector2(-20, 5), Vector2(-17.9224, 8.7126)])
		for site: Vector2 in sites:
			world.place(id, site.x, site.y, 4.0)
			var label := "%s %s" % [id, site]
			var on_map := map.get_place_position(id, site.x, site.y).length() * 1000.0
			check_near(world.get_height() + body.radius_km * 1000.0, on_map + 4.0, 0.002, label + " map radius")
			check_near(world.get_height_above_ground(), 4.0, 0.001, label + " altitude")
			check_near(world.look_for_ground(Vector3.ZERO, Vector3.DOWN), 4.0, 0.002, label + " radial ray")
			await tree.process_frame
			for step in 400:
				await tree.physics_frame
				if world.is_solid_near(marker):
					break
			await tree.physics_frame
			var query := PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.DOWN * 8.0)
			var hit := world.get_world_3d().direct_space_state.intersect_ray(query)
			check(not hit.is_empty(), label + " solid terrain")
			if not hit.is_empty():
				check_near(hit.position.y, -4.0, 0.25, label + " collision surface")
	world.keep_solid_near(marker, 0.0)
	map.free()


func test_outcrop_placement_and_reserves() -> void:
	for body in HOME.bodies:
		if body.id not in [&"phobos", &"deimos"]:
			continue
		var terrain := body.terrain.duplicate(true) as IgnTerrainDef
		var rocks := terrain.stamps.filter(func(stamp): return stamp.kind == 15)
		var rock := rocks[0] as IgnTerrainStamp
		var placements := func() -> Array:
			return terrain.get_placed(body.radius_km).filter(func(item): return item.kind == 15)
		check_equal(placements.call().size(), rocks.size(), "no authored block silently rejected")
		for other in rocks.slice(1):
			other.enabled = false
		var before: Array = placements.call()
		check_equal(before.size(), 1, "one reference outcrop")
		rock.search_radius = 110.0
		var searched: Array = placements.call()
		check_equal(searched.size(), 1, "search found an eligible site")
		check_equal(placements.call(), searched, "repeatable site search")
		rock.search_radius = 0.0
		check_equal(placements.call(), before, "return to the hand-picked site")
		var sites := [Vector2(25, -52), Vector2(9, -52), Vector2(-6, -52)] if body.id == &"phobos" else [
			Vector2(30, 106), Vector2(41, 127), Vector2(41, 138), Vector2(27, 137)]
		for site: Vector2 in sites:
			rock.latitude = site.x
			rock.longitude = site.y
			check(placements.call().is_empty(), "kept clear: %s %s" % [body.id, site])


func test_phobos_rock_and_collapse() -> void:
	var sites := [Vector2(29.2, -68.6), Vector2(-12.95, 29.5), Vector2(-11, 29.5),
		Vector2(-14.3, 30.85), Vector2(-9, 18)]
	var sample := func() -> PackedFloat64Array:
		world.place(&"phobos", 25, -52, 4.0)
		var result := PackedFloat64Array()
		for site: Vector2 in sites:
			result.append(world.get_height_of(world.get_point(site.x, site.y)))
		return result
	var finished: PackedFloat64Array = sample.call()
	# Compare against the original Claw Mark and the widened trench before the slide.
	var bare := func(widened: bool) -> PackedFloat64Array:
		var system := HOME.duplicate(true) as IgnSystemDef
		for body in system.bodies:
			if body.id != &"phobos":
				continue
			for stamp in body.terrain.stamps:
				if stamp.kind == 15:
					stamp.enabled = false
			for path in body.terrain.paths:
				if path.resource_name.begins_with("The Chasm"):
					path.enabled = widened and path.profile != 2 # Deposit
		world.system = system
		return sample.call()
	var before: PackedFloat64Array = bare.call(false)
	var open: PackedFloat64Array = bare.call(true)
	var rise := finished[0] - before[0]
	check(rise > 50 and rise < 80, "Monolith exposure %.1f m" % rise)
	check(before[1] - finished[1] > 50, "deeper trench")
	check(before[2] - finished[2] > 40, "wider north bank")
	check(finished[3] > open[3] + 25 and finished[3] < before[3], "slide fills only part of the cut")
	check_near(finished[4], before[4], 0.002, "earlier middle groove unchanged")


func test_phobos_landmarks() -> void:
	world.place(&"phobos", 25.0, -52.0, 4.0)
	var landing := world.get_height() - 4.0
	for lat in range(24, 27):
		for lon in range(-53, -50):
			check_near(world.get_height_of(world.get_point(lat, lon)), landing, 0.002, "level inside Rubble Sea")
	var last := landing
	var steepest := 0.0
	for i in range(1, 311):
		var h := world.get_height_of(world.get_point(25.0 - 0.1 * i, -52.0))
		var run := deg_to_rad(0.1) * (4500.0 + h)
		steepest = maxf(steepest, rad_to_deg(atan2(absf(h - last), run)))
		last = h
	check(steepest < 35.0, "north descent, maximum grade %.1f degrees" % steepest)
	check(landing - last > 500.0, "the breach reaches the crater floor")
	check(world.get_height_of(world.get_point(-8, -58)) < last - 75.0, "inner crater")
	var west := world.get_height_of(world.get_point(-6, -78)) - last
	check(west > 500.0 and west < 800.0, "deep bowl without a towering west rim: %.1f m" % west)
	var cuts := PackedFloat64Array()
	var latitudes := [10, 4, -3, -10, -16]
	for lat in latitudes:
		cuts.append(world.get_height_of(world.get_point(lat, 0)))
	var uncut := HOME.duplicate(true) as IgnSystemDef
	for body in uncut.bodies:
		if body.id == &"phobos":
			body.terrain.paths = []
	world.system = uncut
	world.place(&"phobos", 25.0, -52.0, 4.0)
	for i in latitudes.size():
		var depth := world.get_height_of(world.get_point(latitudes[i], 0)) - cuts[i]
		check(depth > 50.0 and depth < 130.0, "claw %d depth %.1f m" % [i, depth])


func test_deimos_burial() -> void:
	world.place(&"deimos", 29.6, 89.9, 0)
	var sites := [Vector2(29.6, 89.9), Vector2(24.1, 116.85), Vector2(-17.667, 78.1479),
		Vector2(-20, 5), Vector2(30, 106), Vector2(9, 114), Vector2(-23, 82)]
	# Check actual exposure, not the size of the mass including buried rock.
	var first_profile := sites.size()
	var axis := Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(78))
	for metres in range(-140, 141, 5):
		sites.append(world.get_place(axis * metres))
	var first_rim := sites.size()
	for i in 36:
		var angle := TAU * i / 36.0
		var span := rad_to_deg(178.0 / 2500.0)
		sites.append(Vector2(-20 + span * sin(angle), 5 + span * cos(angle) / cos(deg_to_rad(20))))
	var measure := func() -> PackedFloat64Array:
		var heights := PackedFloat64Array()
		for site: Vector2 in sites:
			heights.append(world.get_height_of(world.get_point(site.x, site.y)))
		return heights
	var relief: PackedFloat64Array = measure.call()
	var bare := HOME.duplicate(true) as IgnSystemDef
	for body in bare.bodies:
		if body.id == &"deimos":
			for stamp in body.terrain.stamps:
				if stamp.kind == 15 or stamp.resource_name == "The Buried Crater":
					stamp.enabled = false
	world.system = bare
	world.place(&"deimos", 29.6, 89.9, 0)
	var host: PackedFloat64Array = measure.call()
	for i in sites.size():
		relief[i] -= host[i]
	var length := 0
	for i in range(first_profile, first_rim):
		if relief[i] > 1.0:
			length += 5
	check(length >= 150 and length <= 250, "elongated exposed ridge %d m" % length)
	check(relief[0] > 20 and relief[0] < 40, "only the Giant's crown emerges")
	check(relief[1] > 10 and relief[1] < 25, "island above dust")
	check(relief[2] > 2 and relief[2] < 9, "small fragment on Voltaire")
	check(relief[3] < -5 and relief[3] > -15, "shallow buried floor")
	for i in [4, 5, 6]:
		check_near(relief[i], 0.0, 0.002, "landing and both old crater centres unchanged")
	var exposed := 0
	for i in range(first_rim, sites.size()):
		if relief[i] > 1.5:
			exposed += 1
	check(exposed >= 2 and exposed < 12, "only scattered pieces of lip: %d/36" % exposed)


func test_deimos_landmarks() -> void:
	world.place(&"deimos", 30.0, 106.0, 1.7)
	check(world.get_body_def().terrain.paths.is_empty(), "no grooves on the plains")
	for centre in [Vector2(30, 106), Vector2(9, 114)]:
		var bed := world.get_height_of(world.get_point(centre.x, centre.y))
		for lat in range(-2, 3):
			for lon in range(-2, 3):
				var level := world.get_height_of(world.get_point(centre.x + lat, centre.y + lon))
				check_near(level, bed, 0.002, "level dust at %s" % centre)
	var swift := world.get_height_of(world.get_point(9, 114))
	var voltaire := world.get_height_of(world.get_point(-23, 82))
	check(absf(world.get_height_of(world.get_point(21, 114)) - swift) < 45.0, "Swift buried into the plains")
	check(world.get_height_of(world.get_point(-23, 96)) - voltaire > 200.0, "Voltaire has a high, sharp eastern lip")
	var route := [Vector2(30, 106), Vector2(41, 127), Vector2(41, 138), Vector2(27, 137)]
	var start := world.get_point(30, 106)
	var last := start
	var steepest := 0.0
	for k in range(1, route.size()):
		var a: Vector2 = route[k - 1]
		var b: Vector2 = route[k]
		var count := ceili(a.distance_to(b) * 10.0)
		for i in range(1, count + 1):
			var site := a.lerp(b, float(i) / count)
			var point := world.get_point(site.x, site.y)
			var rise := world.get_height_of(point) - world.get_height_of(last)
			steepest = maxf(steepest, rad_to_deg(asin(absf(rise) / point.distance_to(last))))
			last = point
	check(steepest < 30.0, "northern climb grade %.1f°" % steepest)
	check(world.get_height_of(last) - world.get_height_of(start) > 400.0, "overlook stands clear of the plains")


func test_objects_change_the_ground_where_they_are() -> void:
	world.system = HOME.duplicate(true)
	world.place(&"home", 0.0, -170.0, 0.0)
	var before := world.get_height()
	var terrain: IgnTerrainDef = world.get_body_def().terrain
	var hill := IgnTerrainStamp.new()
	hill.latitude = 0.0
	hill.longitude = -170.0
	hill.size = 200.0
	hill.height = 80.0
	hill.roughness = 0.0
	terrain.stamps = terrain.stamps + [hill]
	world.place(&"home", 0.0, -170.0, 0.0)
	check_near(world.get_height() - before, 80.0, 0.01, "a hill")
	hill.height = 30.0
	world.place(&"home", 0.0, -170.0, 0.0)
	check_near(world.get_height() - before, 30.0, 0.01, "changed in the inspector")
	hill.enabled = false
	world.place(&"home", 0.0, -170.0, 0.0)
	check_near(world.get_height(), before, 1.0e-6, "switched off")


func test_volcanoes_and_canyons() -> void:
	world.place(&"home", 6.1, -174.85, 0.0)
	var crater := world.get_height()
	var rim := 0.0
	for k in 12:
		var way := Vector3(sin(k * TAU / 12.0), 0.0, cos(k * TAU / 12.0))
		rim = maxf(rim, world.get_height_of(world.get_ground(way * 390.0)))
		check(world.get_height_of(world.get_ground(way * 3000.0)) < crater - 200.0, "high above the land around it")
	check(rim > crater + 100.0, "a crater, %.0f m deep" % (rim - crater))
	var home: IgnBodyDef = world.get_body_def()
	var placed: Array = home.terrain.get_placed(home.radius_km)
	var kinds := {}
	for one: Dictionary in placed:
		kinds[one["kind"]] = kinds.get(one["kind"], 0) + 1
	check(kinds.get(7, 0) > 40 and kinds.get(4, 0) > 20, "spread over the planet: %s" % kinds)
	check_equal(placed, home.terrain.get_placed(home.radius_km), "the same every time")


func test_olympus_mons() -> void:
	world.place(&"rust", 18.0, 34.0, 0.0)
	var cones := 0
	for stamp: IgnTerrainStamp in world.get_body_def().terrain.stamps:
		if stamp.enabled and stamp.latitude == 18.0 and stamp.longitude == 34.0:
			cones += 1
			check_equal(stamp.kind, 7, "regular volcano, one crater")
			check_equal(stamp.size, 20000.0, "radius")
			check_equal(stamp.height, 7000.0, "height above the underlying terrain")
	check_equal(cones, 1, "one Olympus Mons")
	var floor_height := world.get_height()
	for i in 16:
		var direction := Vector3.FORWARD.rotated(Vector3.UP, i * TAU / 16.0)
		var rim := world.get_height_of(world.get_ground(direction * 2700.0))
		var flank := world.get_height_of(world.get_ground(direction * 9500.0))
		check(rim > floor_height + 1400.0, "rim above the floor in direction %d" % i)
		check(rim > flank + 3000.0, "cone slopes away from the rim in direction %d" % i)


func test_mars_regions() -> void:
	world.place(&"rust", 0.0, 0.0, 0.0)
	var mars := world.get_body_def()
	var terrain := mars.terrain
	check(not terrain.sea, "the ice caps do not need a sea")
	check(terrain.north_ice_latitude < terrain.south_ice_latitude and terrain.south_ice_latitude < 90.0, "two caps, larger in the north")
	var shields := 0
	for stamp: IgnTerrainStamp in terrain.stamps:
		if stamp.enabled and stamp.kind == 11:
			shields += 1
			check(stamp.protected_site and stamp.height < 4000.0, "smaller protected shields")
			var summit := world.get_height_of(world.get_point(stamp.latitude, stamp.longitude))
			check(summit > 1800.0, "%s summit %.0f m" % [stamp.resource_name, summit])
	check_equal(shields, 3, "Tharsis chain")
	var relief := [0.0, 0.0]
	var elevation := [0.0, 0.0]
	for side in 2:
		for latitude in range(48, 64, 3):
			var lat := float(latitude if side == 0 else -latitude)
			for lon in range(-180, 180, 6):
				var h := world.get_height_of(world.get_point(lat, lon))
				elevation[side] += h
				relief[side] += absf(h - world.get_height_of(world.get_point(lat, lon + 1.0)))
	check(elevation[1] - elevation[0] > 360.0 * 1000.0, "southern highlands average at least 1 km higher")
	check(relief[1] > 2.0 * relief[0], "plains smoother than highlands")


func test_mars_rift() -> void:
	world.place(&"rust", -10.1, 113.0, 2.0)
	var mars := world.get_body_def()
	var paths := mars.terrain.paths
	check(paths.size() >= 10, "parallel valleys and western fractures")
	if paths.is_empty():
		return
	var length := 0.0
	var worst_step := 0.0
	var points := paths[0].points
	var last := world.get_height_of(world.get_point(points[0].x, points[0].y))
	for k in range(1, points.size()):
		var a := points[k - 1]
		var b := points[k]
		var start := Vector3.RIGHT.rotated(Vector3.BACK, deg_to_rad(a.x)).rotated(Vector3.UP, deg_to_rad(a.y))
		var end := Vector3.RIGHT.rotated(Vector3.BACK, deg_to_rad(b.x)).rotated(Vector3.UP, deg_to_rad(b.y))
		var metres := start.angle_to(end) * mars.radius_km * 1000.0
		length += metres
		var steps := ceili(metres / 100.0)
		for i in range(1, steps + 1):
			var up := start.slerp(end, float(i) / steps)
			var ground := world.get_point(rad_to_deg(asin(up.y)), rad_to_deg(atan2(-up.z, up.x)))
			var h := world.get_height_of(ground)
			worst_step = maxf(worst_step, absf(h - last))
			last = h
	check(length > 120000.0 and length < 150000.0, "main route %.0f m" % length)
	check(worst_step < 100.0, "no abrupt steps along the floor: %.1f m per 100 m" % worst_step)
	var floor_height := world.get_height() - 2.0
	var rim := world.get_height_of(world.get_point(-13.0, 113.0))
	check(rim > floor_height + 1000.0, "deep central walls: %.0f m" % (rim - floor_height))


func test_cave_settings() -> void:
	var stamp := IgnTerrainStamp.new()
	var scatter := IgnTerrainScatter.new()
	stamp.kind = 5
	scatter.kind = 5
	var recipe := IgnCaveSettings.new()
	stamp.cave_settings = recipe
	scatter.cave_settings = recipe
	var changes := [0, 0]
	stamp.changed.connect(func(): changes[0] += 1)
	scatter.changed.connect(func(): changes[1] += 1)
	recipe.complexity = 0.95
	check_equal(changes, [1, 1], "both owners observe shared settings")
	stamp.cave_settings = null
	recipe.chamber_count = 0
	check_equal(changes, [2, 2], "only current owners observe edits")
	for file in DirAccess.get_files_at("res://bodies/caves"):
		if file.ends_with(".tres"):
			var preset := load("res://bodies/caves/" + file) as IgnCaveSettings
			check(preset != null, "load cave preset: " + file)


func test_cave_inspector_edits() -> void:
	# A flat host with one straight passage isolates the nested property edit.
	var terrain := IgnTerrainDef.new()
	var stamp := IgnTerrainStamp.new()
	stamp.kind = 5
	stamp.size = 110.0
	stamp.height = 12.0
	stamp.roughness = 0.0
	var recipe := IgnCaveSettings.new()
	recipe.complexity = 0.0
	recipe.winding = 0.0
	recipe.chamber_count = 0
	stamp.cave_settings = recipe
	terrain.stamps = [stamp]
	var system := HOME.duplicate(true)
	for body: IgnBodyDef in system.bodies:
		if body.id == &"home":
			body.terrain = terrain
	world.system = system
	world.place(&"home", 0.0, 0.0, 1.7)
	var eye := Vector3(80.0, -12.0, 0.0)
	var before := world.look_for_ground(eye, Vector3.UP)
	check(before > 1.0, "inside a covered passage, not in rock")
	recipe.passage_height = 7.0
	world.place(&"home", 0.0, 0.0, 1.7)
	var after := world.look_for_ground(eye, Vector3.UP)
	check_near(after - before, 3.0, 0.01, "nested edit raises the roof")
	recipe.passage_height = 4.0
	world.place(&"home", 0.0, 0.0, 1.7)
	check_near(world.look_for_ground(eye, Vector3.UP), before, 0.001, "restoring height restores the roof")


func test_walking_caves() -> void:
	for body: StringName in [&"home", &"rust"]:
		world.place(body, 0.0, 0.0, 1.7)
		var planet := world.get_body_def()
		var count := 0
		for landmark: Dictionary in planet.terrain.get_placed(planet.radius_km):
			if landmark.kind == 5:
				count += 1
		print("Caves on %s: %d scattered" % [body, count])
		check(count > 0, "scattered caves on " + String(body))
		var found := false
		for stamp: IgnTerrainStamp in planet.terrain.stamps:
			if stamp.kind != 5:
				continue
			found = true
			world.place(body, stamp.latitude, stamp.longitude, 1.7)
			check(world.get_cave_darkness(Vector3.ZERO) < 0.01, "daylight at entrance")
			var inward := Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(stamp.turn))
			var deep := false
			for across in range(-12, 13):
				var eye := inward * (0.86 * stamp.size) + inward.cross(Vector3.UP) * across + Vector3.DOWN * stamp.height
				if world.get_cave_darkness(eye) < 0.95:
					continue
				var floor_below := world.look_for_ground(eye, Vector3.DOWN)
				var roof := world.look_for_ground(eye, Vector3.UP)
				if floor_below > 1.4 and floor_below < 2.0 and roof > 2.5:
					deep = true
					check(world.get_cave_darkness(world.get_ground(eye)) < 0.01, "daylight above the chamber")
					break
			check(deep, "dark chamber with headroom and a floor on " + String(body))
		check(found, "manual cave on " + String(body))


func test_nobody_stands_in_the_sea() -> void:
	var wet := 0
	for i in 72:
		world.place(&"home", 10.0, i * 5.0, 0.0)
		wet += 1 if is_zero_approx(snappedf(world.get_height(), 0.001)) else 0
		check(world.get_height() > -0.001, "not below the sea")
	check(wet > 10 and wet < 62, "sea and land")


func test_scene_starts() -> void:
	var scene: Node = preload("res://world/first_planet.tscn").instantiate()
	tree.root.add_child(scene)
	var explorer := scene.get_node("Explorer")
	var view: IgnWorldView = scene.get_node("World")
	for place: Dictionary in explorer.PLACES:
		explorer.go_to(place)
		check_equal(view.get_reference(), StringName(place["body"]), place["name"])
		check_near(view.get_height_above_ground(), place["height"], 0.001, "height of " + place["name"])
		check_near(view.get_sun_elevation(), place["sun"], 1.0, "sun of " + place["name"])
	scene.free()
	Actions.activate(Actions.Set.MAP)
