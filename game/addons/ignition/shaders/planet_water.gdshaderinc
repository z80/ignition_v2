// Look of the sea. Used by the exact sphere of water for near views, and by the ground for far views.
#include "planet_light.gdshaderinc"

uniform vec3 sea_color : source_color = vec3(0.02, 0.07, 0.16);

const float WAVES = 0.022; // How steep the waves are: mean square of the slope.

// `deep`: way of the light through the water, m. `rough`: slope of the waves that are too small to
// be seen. `cover`: how much of the ground is hidden.
void shade_water(vec3 normal, vec3 wave_normal, vec3 direction, float deep, float rough, float foam,
		out vec3 from_sun, out vec3 other, out float cover) {
	float sun_up = dot(normal, to_sun);
	float up_eye = clamp(-dot(normal, direction), 0.0, 1.0);
	vec3 arriving, from_sky;
	arriving_light(sun_up, 0.0, arriving, from_sky);

	// Cox and Munk (1954): how many waves mirror the sun towards the eye.
	vec3 half_way = normalize(to_sun - direction);
	float up_half = max(dot(wave_normal, half_way), 0.01);
	float tilt = (1.0 - up_half * up_half) / (up_half * up_half);
	float mirrors = exp(-tilt / rough) / (rough * up_half * up_half * up_half * up_half);
	float mirror_sun = 0.02 + 0.98 * pow(1.0 - clamp(-dot(half_way, direction), 0.0, 1.0), 5.0);
	vec3 glitter = arriving * strength * min(mirrors * mirror_sun / (4.0 * max(up_eye, 0.05)), 40.0) * smoothstep(0.0, 0.02, sun_up);
	float facing = clamp(-dot(wave_normal, direction), 0.0, 1.0);
	float mirror = 0.02 + 0.98 * pow(1.0 - facing, 5.0) / (1.0 + 20.0 * WAVES);

	// Shallow water is brighter and greener.
	vec3 water = mix(sea_color * 1.8 + vec3(0.0, 0.05, 0.05), sea_color, 1.0 - exp(-deep / 25.0));
	cover = max(max(1.0 - exp(-deep / 5.0), mirror * smoothstep(0.0, 0.1, deep)), foam);
	water = mix(water, vec3(0.8), foam);
	from_sun = water * arriving * strength * max(sun_up, 0.0) * (1.0 - mirror) + glitter * smoothstep(0.0, 0.3, deep) / max(cover, 0.05);
	other = mix(water * from_sky * strength, from_sky * strength, mirror * 0.8);
}
