shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

#include "noise.gdshaderinc"
#include "wet_surface.gdshaderinc"

uniform vec4 paint : source_color = vec4(1.0);
uniform float dry_roughness = 0.95;
uniform bool markings = false;
varying vec3 local_place;
varying vec3 world_place;
varying float facing_up;

void vertex() {
	local_place = VERTEX;
	world_place = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	facing_up = NORMAL.y;
}

void fragment() {
	float distance_m = length(VERTEX);
	float open = wet_exposure(world_place, distance_m) * smoothstep(0.05, 0.85, facing_up);
	float film = rain_surface.x * open;
	float patches = noise(local_place * 0.53) * 0.65 + noise(local_place * 2.0) * 0.35;
	float gloss = film * smoothstep(0.10, 0.72, patches + 0.14 * film);
	vec3 dry = markings ? COLOR.rgb : paint.rgb;
	ALBEDO = dry * (1.0 - film * 0.35 - gloss * 0.21);
	ROUGHNESS = mix(dry_roughness, 0.13, clamp(0.42 * film + 0.70 * gloss, 0.0, 1.0));
	SPECULAR = 0.5 + 0.28 * gloss;
	float pixel = distance_m * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	vec4 splash = rain_hit(local_place.xz, rain_surface.y * open, pixel, distance_m, 4.0);
	vec3 ripple = mat3(VIEW_MATRIX) * mat3(MODEL_MATRIX) * vec3(splash.x, 0.0, splash.y);
	NORMAL = normalize(NORMAL + ripple * 0.38);
	ALBEDO += vec3(0.40, 0.46, 0.52) * (0.18 * splash.z + splash.w);
}
