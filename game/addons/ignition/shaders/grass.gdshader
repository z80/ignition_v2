shader_type spatial;
// Grass and flowers. Grass takes its colour from the ground below it and does not grow on sand,
// rock and snow. UV.x: height within the plant, 0 to 1. UV.y: 1 for grass, 0 for own colours.
render_mode cull_disabled, diffuse_lambert, specular_disabled;

#include "noise.gdshaderinc"
#include "thing.gdshaderinc"

uniform vec3 ground_color : source_color = vec3(0.3, 0.35, 0.2);
uniform vec3 dry_color : source_color = vec3(0.47, 0.46, 0.24);
uniform float seed = 0.0;
uniform float rock_height = 100000.0;
uniform float snow_height = 100000.0;
uniform float brightness = 1.25;

varying vec3 tint;

void vertex() {
	vec3 place = MODEL_MATRIX[3].xyz;
	vec3 above = origin_up * (radius + origin_height) + place;
	vec3 up = normalize(above);
	float height = length(above) - radius;
	vec3 p = to_body * up;
	vec3 pattern = origin_pattern + to_body * place;

	// The same choice as in terrain_surface.gdshader, only without the finest forms.
	float grain = 0.0, wavelength = 32.0, tall = 1.0;
	for (int i = 0; i < 3; i++) {
		grain += tall * (noise_slope(pattern / wavelength, int(4096.0 / wavelength) - 1).x - 0.5);
		tall *= 0.8;
		wavelength *= 0.5;
	}
	grain /= 3.0;
	float km = radius * 0.001;
	float wide = noise(p * km / 23.0 + seed) * 0.5 + noise(p * km / 6.1 + seed) * 0.3 + noise(p * km / 1.3 + seed) * 0.2;
	float close = 0.6 * noise_slope(pattern / 256.0, 15).x + 0.4 * noise_slope(pattern / 64.0, 63).x;
	float dry = smoothstep(0.36, 0.66, wide + 0.35 * (close - 0.5) + 0.4 * grain);
	float shore = 1.0 - smoothstep(6.0, 30.0, height + 25.0 * (close - 0.5) + 10.0 * grain);
	float steep = 1.0 - dot(normalize(MODEL_MATRIX[1].xyz), up);
	float scree = smoothstep(0.06, 0.18, steep + 0.2 * grain + 0.1 * (close - 0.5));
	float snow = smoothstep(0.88, 0.98, (height + 900.0 * (wide - 0.5) + 200.0 * (close - 0.5)) / snow_height);
	float rock = smoothstep(0.85, 1.0, (height + 500.0 * (wide - 0.5) + 150.0 * (close - 0.5)) / rock_height);

	float room = (1.0 - smoothstep(0.35, 0.6, shore)) * (1.0 - smoothstep(0.25, 0.6, scree)) * (1.0 - snow) * (1.0 - rock);
	float size = grown(MODEL_MATRIX, CAMERA_POSITION_WORLD, INSTANCE_CUSTOM.w, INSTANCE_CUSTOM.y);
	size *= smoothstep(0.15 + 0.5 * INSTANCE_CUSTOM.y, 0.3 + 0.5 * INSTANCE_CUSTOM.y, room);
	size *= UV.y > 0.5 ? mix(1.0, 0.65, dry) * (0.75 + 0.5 * close) : 1.0;

	tint = mix(ground_color, dry_color, dry) * (0.85 + 0.3 * close) * (1.0 + 0.4 * grain) * mix(0.55, brightness, UV.x) * (0.9 + 0.2 * INSTANCE_CUSTOM.y);
	if (UV.y < 0.5) {
		tint = COLOR.rgb;
	}
	VERTEX *= size;
	vec3 moved = wind(place, 0.16 * UV.x * UV.x * size, INSTANCE_CUSTOM.y, TIME);
	VERTEX += moved * mat3(MODEL_MATRIX) / max(dot(MODEL_MATRIX[1].xyz, MODEL_MATRIX[1].xyz), 1e-6);
	NORMAL = mix(vec3(0.0, 1.0, 0.0), NORMAL, 0.25);
}

void fragment() {
	ALBEDO = tint;
	NORMAL = FRONT_FACING ? NORMAL : -NORMAL;
	// Lit like the ground, whatever side of a blade is seen.
	vec3 up = normalize((VIEW_MATRIX * vec4(origin_up, 0.0)).xyz);
	NORMAL = normalize(mix(NORMAL, up, 0.85));
	BACKLIGHT = tint * 0.35;
}
