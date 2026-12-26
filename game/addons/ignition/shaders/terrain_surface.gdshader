shader_type spatial;
// Ground of a planet, built by IgnWorldView. Colours only, until there are textures.
render_mode cull_back, depth_draw_always, ambient_light_disabled, specular_disabled, fog_disabled;

#include "planet_water.gdshaderinc"

uniform vec3 ground_color : source_color = vec3(0.5);
uniform vec3 dry_color : source_color = vec3(0.5);
uniform vec3 rock_color : source_color = vec3(0.4);
uniform vec3 shore_color : source_color = vec3(0.6);
uniform vec3 snow_color : source_color = vec3(0.9);
uniform bool sea = false;
// From high above, the water is drawn by this shader: the ground below it is raised to the surface.
uniform bool draws_water = false;
uniform float rock_height = 100000.0;
uniform float snow_height = 100000.0;

varying float ground_height;
varying vec3 pattern; // Position that repeats every 4096 m.
varying vec3 place;

void vertex() {
	ground_height = UV.x;
	pattern = VERTEX + vec3(UV.y, UV2.x, UV2.y);
	if (draws_water && ground_height < 0.0) {
		vec3 center = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz + origin_up * (radius + origin_height);
		VERTEX -= normalize(center) * mat3(MODEL_MATRIX) * ground_height;
	}
	place = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	POSITION = no_far_limit(PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)), PROJECTION_MATRIX);
}

void fragment() {
	vec3 up = normalize(origin_up * (radius + origin_height) + place);
	vec3 normal = normalize(mat3(INV_VIEW_MATRIX) * NORMAL);
	vec3 p = to_body * up;
	float steep = 1.0 - dot(normal, up);
	float distance_here = length(VERTEX);
	float pixel = distance_here * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);

	// Small forms that the mesh does not show, from 32 m down to 6 cm, and patches of colour.
	vec3 bumps = vec3(0.0);
	float grain = 0.0, wavelength = 32.0, tall = 1.0;
	for (int i = 0; i < 10; i++) {
		float visible = clamp(0.35 * wavelength / pixel - 0.7, 0.0, 1.0);
		if (visible <= 0.0) {
			break;
		}
		vec4 n = noise_slope(pattern / wavelength, int(4096.0 / wavelength) - 1);
		bumps += visible * tall * n.yzw;
		grain += visible * tall * (n.x - 0.5);
		tall *= 0.8;
		wavelength *= 0.5;
	}
	grain /= 4.0;
	vec3 slope = bumps * to_body;
	slope -= normal * dot(slope, normal);
	vec3 slope_normal = normalize(normal - 0.055 * slope);

	// Wide patches.
	float km = radius * 0.001;
	float wide = noise(p * km / 23.0 + seed) * 0.5 + noise(p * km / 6.1 + seed) * 0.3 +
			mix(0.5, noise(p * km / 1.3 + seed), clamp(500.0 / pixel - 0.7, 0.0, 1.0)) * 0.2;
	float close = 0.6 * mix(0.5, noise_slope(pattern / 256.0, 15).x, clamp(100.0 / pixel - 0.7, 0.0, 1.0)) +
			0.4 * mix(0.5, noise_slope(pattern / 64.0, 63).x, clamp(25.0 / pixel - 0.7, 0.0, 1.0));

	float dry = smoothstep(0.40, 0.64, wide + 0.35 * (close - 0.5) + 0.5 * grain);
	vec3 surface = mix(ground_color, dry_color, dry);
	surface *= 0.85 + 0.3 * close;
	float cold = smoothstep(0.80, 0.93, abs(p.y) + (wide - 0.5) * 0.3);
	if (sea) {
		surface = mix(shore_color, surface, smoothstep(6.0, 30.0, ground_height + 25.0 * (close - 0.5) + 10.0 * grain));
		surface = mix(surface * vec3(0.45, 0.5, 0.5), surface, smoothstep(-0.5, 0.7, ground_height + grain)); // Wet.
	}
	float rock = smoothstep(0.16, 0.30, steep + 0.25 * grain + 0.1 * (close - 0.5));
	rock = max(rock, smoothstep(0.85, 1.1, (ground_height + 500.0 * (wide - 0.5) + 150.0 * (close - 0.5)) / rock_height));
	surface = mix(surface, rock_color * (0.8 + 0.4 * noise_slope(vec3(0.0, ground_height / 9.0, 0.0) + pattern / 128.0, 31).x), rock);
	float snow = smoothstep(0.9, 1.05, (ground_height + 900.0 * (wide - 0.5) + 200.0 * (close - 0.5)) / snow_height);
	if (sea) {
		snow = max(snow, cold * smoothstep(-2.0, 2.0, ground_height));
	}
	surface = mix(surface, snow_color, snow * smoothstep(0.42, 0.25, steep + 0.2 * grain));
	surface *= 1.0 + 0.5 * grain;

	float sun_up = dot(up, to_sun);
	vec3 arriving, from_sky;
	arriving_light(sun_up, ground_height, arriving, from_sky);
	sunlit = surface * arriving * strength * max(dot(slope_normal, to_sun), 0.0) * smoothstep(-0.05, 0.05, dot(normal, to_sun));
	// Away from the ground by some centimetres, so it casts no stripes of shadow on itself.
	LIGHT_VERTEX = VERTEX + NORMAL * (0.02 + 0.004 * distance_here);
	vec3 other = surface * from_sky * strength * (0.55 + 0.45 * dot(slope_normal, up));
	if (draws_water && ground_height < 0.0) {
		vec3 direction = mat3(INV_VIEW_MATRIX) * normalize(VERTEX);
		float deep = -ground_height / mix(1.0, clamp(-dot(up, direction), 0.05, 1.0), 0.3);
		vec3 water_sun, water_other;
		float cover;
		shade_water(up, up, direction, deep, WAVES, 0.0, water_sun, water_other, cover);
		sunlit = mix(sunlit, water_sun, cover);
		other = mix(other, water_other, cover);
	}
	ALBEDO = vec3(1.0);
	EMISSION = other;
}
