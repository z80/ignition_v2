shader_type spatial;
// The lights of a village from far away, at night: one square for each, which always faces the eye. INSTANCE_CUSTOM.x: half
// its size in m, .y: random, .z: number of lights. COLOR:
// its direction from the middle of the planet, 0.5 is 0.
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

#include "no_far_limit.gdshaderinc"

uniform vec3 to_sun = vec3(0.0, 1.0, 0.0); // In the axes of the planet.
uniform float light = 1.0;
uniform float disc_fade = 1.0; // Distant settlement clusters only, not individual lamps.
uniform vec2 begins = vec2(5000.0, 9000.0); // m. Closer, the houses themselves are there.
uniform float night = -1.0; // 0 to 1. Below 0: calculated for each place.
uniform bool is_lamp = false; // One lamp instead of a village.
uniform vec3 tint = vec3(1.0, 0.66, 0.32);
uniform bool blinks = false;

varying flat vec3 own;
varying flat float shown;
varying flat float small; // 1: only a point of light is left.

void vertex() {
	own = INSTANCE_CUSTOM.xyz;
	vec3 center = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float away = length(center);
	float pixel = away * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	float footprint = is_lamp ? 1.7 : mix(0.9, 3.4, disc_fade);
	float half_size = max(own.x, footprint * pixel);
	small = smoothstep(3.0, 9.0, half_size / pixel);
	small = is_lamp ? 1.0 : 1.0 - small;
	// The eye sees single lamps from far away, but not from everywhere.
	shown = smoothstep(begins.x, begins.y, away) * (night >= 0.0 ? night : smoothstep(0.03, -0.09, dot(COLOR.rgb * 2.0 - 1.0, to_sun)));
	shown *= clamp(pow(60000.0 / max(away, 60000.0), 1.2), 0.0, 1.0);
	if (!is_lamp) {
		shown *= disc_fade;
	}
	// A little closer to the eye, so that it does not sink into the ground.
	float nearer = 1.0 - min(2.0 * half_size / away, 0.5);
	vec3 place = (center + vec3(VERTEX.xy * half_size, 0.0)) * nearer;
	POSITION = no_far_limit(PROJECTION_MATRIX * vec4(place, 1.0), PROJECTION_MATRIX);
}

float chance(float n) {
	return fract(sin(n * 91.3458 + own.y * 47.853) * 7453.5453);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float point = exp(-dot(p, p) * 5.0);
	float many = 0.12 * exp(-dot(p, p) * 3.5);
	if (small < 1.0) {
		for (int i = 0; i < 16; i++) {
			vec2 at = vec2(chance(float(i)) * 1.5 - 0.75, (chance(float(i) + 0.5) * 1.5 - 0.75) * mix(0.25, 1.0, step(0.5, chance(float(i) + 0.7))));
			vec2 off = p - at;
			many += (0.5 + 0.5 * chance(float(i) + 0.3)) * exp(-dot(off, off) * 220.0);
		}
	}
	float bright = mix(many, point, small) * shown;
	if (blinks) {
		float when = fract(TIME * 0.55 + own.y);
		bright *= smoothstep(0.1, 0.3, when) * smoothstep(0.62, 0.42, when);
	}
	ALBEDO = tint * (bright * light * (0.5 + own.z / 30.0));
}
