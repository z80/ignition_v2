class_name Night
## Lamps switch themselves on where the sun does not shine.


## 0: bright day, 1: dark.
static func darkness(world: IgnWorldView) -> float:
	var light := world.get_sunlight() * maxf(sin(deg_to_rad(world.get_sun_elevation())), 0.0) + world.get_skylight()
	return smoothstep(0.12, 0.01, light.get_luminance())
