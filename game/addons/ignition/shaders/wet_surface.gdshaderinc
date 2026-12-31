#include "rain_cover.gdshaderinc"

// Film from recent rain, liquid intensity, seconds modulo 32, High detail.
uniform vec4 rain_surface = vec4(0.0);

// Interpolate exposure, not height: averaging a high roof with open sky
// would pull its shadow across the ground. A little tolerance avoids slopes
// sheltering themselves on the metre grid.
float wet_exposure(vec3 place, float distance_m) {
	float fade = 1.0 - smoothstep(180.0, 650.0, distance_m);
	if (!has_roof_map) {
		return fade;
	}
	vec3 local = (to_roof * vec4(place, 1.0)).xyz;
	float edge = max(abs(local.x), abs(local.z));
	if (edge >= 16.0) {
		return fade;
	}
	vec2 grid = local.xz + 16.0;
	ivec2 i = ivec2(floor(grid));
	vec2 f = fract(grid);
	vec4 heights = vec4(texelFetch(roof_map, i, 0).r, texelFetch(roof_map, i + ivec2(1, 0), 0).r,
			texelFetch(roof_map, i + ivec2(0, 1), 0).r, texelFetch(roof_map, i + ivec2(1, 1), 0).r);
	vec4 blocked = smoothstep(vec4(0.65), vec4(1.05), heights - local.y);
	float shelter = mix(mix(blocked.x, blocked.y, f.x), mix(blocked.z, blocked.w, f.x), f.y);
	return fade * (1.0 - shelter * (1.0 - smoothstep(14.0, 16.0, edge)));
}

// Project onto a tangent-like plane. The incoming coordinate repeats every
// 4096 m in planet axes (local metres for pavement); every impact stays put.
vec2 rain_plane(vec3 p, vec3 up) {
	vec3 a = abs(up);
	return a.y >= max(a.x, a.z) ? p.xz : (a.x > a.z ? p.yz : p.xy);
}

// One independently timed impact per cell. Keep each ring inside its cell.
// xy: signed radial slope, z: fading wave crest, w: short splash crown.
vec4 rain_hit(vec2 plane, float rain, float pixel, float distance_m, float scale) {
	if (rain <= 0.002 || rain_surface.w < 0.5 || pixel >= 0.045 || distance_m >= 32.0) {
		return vec4(0.0);
	}
	vec2 grid = plane * scale;
	ivec2 cell = ivec2(floor(grid)) & ivec2(int(4096.0 * scale) - 1);
	float offset = random_way(ivec3(cell, 19)).z * 0.5 + 0.5;
	float tick = rain_surface.z * 1.5 + offset;
	vec3 hit = random_way(ivec3(cell, int(floor(tick)) % 48)) * 0.5 + 0.5;
	float age = fract(tick);
	float amount = (1.0 - smoothstep(rain * 0.85, rain * 0.85 + 0.12, hit.z)) * smoothstep(0.0, 0.12, rain);
	amount *= (1.0 - smoothstep(0.012, 0.045, pixel)) * (1.0 - smoothstep(14.0, 32.0, distance_m));
	vec2 delta = fract(grid) - (0.32 + hit.xy * 0.36);
	float d = length(delta);
	float ring_radius = 0.03 + 0.27 * age;
	float width = 0.016 + 0.5 * pixel * scale;
	float across = (d - ring_radius) / width;
	float rim = exp(-across * across) * (1.0 - age) * amount;
	float crown = (1.0 - smoothstep(0.08, 0.30, age)) * (1.0 - smoothstep(0.02, 0.075, d)) * amount;
	return vec4(delta / max(d, 0.001) * across * rim, rim, crown);
}
