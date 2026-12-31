shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, skip_vertex_transform, fog_disabled;

// Local 32 m cell in planet axes. Recycling takes place beyond the visible
// sphere, not in front of the camera. Do not use TIME: pausing freezes both phases.
#include "rain_cover.gdshaderinc"

uniform vec3 offset_m;
uniform vec3 streak_m;
uniform float daylight;
uniform float strength;
uniform int flake_count;
uniform int spray_count;
uniform vec3 snow_offset_m;
uniform vec3 up_body;
uniform float phase;
varying float opacity;
varying flat float flake;

vec3 distribution(uint index) {
	uvec3 n = index * uvec3(1597334677u, 3812015801u, 2798796415u) + uvec3(37u, 151u, 223u);
	n ^= n >> 16u;
	n *= 2246822519u;
	n ^= n >> 13u;
	return vec3(n >> 8u) / 16777216.0;
}

void vertex() {
	vec3 seed = distribution(uint(INSTANCE_ID));
	mat3 view = mat3(VIEW_MATRIX) * mat3(MODEL_MATRIX);
	float pixel_scale = 2.0 / (VIEWPORT_SIZE.y * abs(PROJECTION_MATRIX[1][1]));
	vec3 centre;
	// Consecutive IDs keep the two shapes in one budget without making every
	// group of vertices evaluate both. Only the boundary moves as snow melts.
	if (INSTANCE_ID < flake_count) {
		flake = 1.0;
		// Size and sway must not depend on which side of the cell a flake occupies.
		vec3 variation = distribution(uint(INSTANCE_ID) + 24901u);
		vec3 angles = variation * TAU + phase * vec3(5.0, 7.0, 9.0);
		vec3 sway = sin(angles) * 0.27 + cos(angles.yzx * 2.0) * 0.055;
		// Suppress vertical turbulence. Gravity and mean drift are in the offset.
		sway -= up_body * (0.78 * dot(up_body, sway));
		centre = view * (mod(seed * 32.0 + snow_offset_m + sway, vec3(32.0)) - 16.0);
		float spin = angles.z + 0.6 * sin(angles.x);
		float c = cos(spin), s = sin(spin);
		float size = mix(0.018, 0.065, variation.y * variation.y);
		float width = max(size, 3.0 * pixel_scale * abs(centre.z));
		vec2 face = VERTEX.xy * vec2(1.0, 0.72 + 0.24 * cos(angles.y));
		VERTEX = centre + vec3(mat2(vec2(c, s), vec2(-s, c)) * face * width, 0.0);
		opacity = (0.54 + 0.38 * variation.z) * min(1.0, size / width);
	} else if (INSTANCE_ID < flake_count + spray_count && has_roof_map) {
		// Three short ballistic arcs per impact. The topmost surface catches
		// the drops, so a roof cannot create splashes on the floor beneath it.
		flake = 2.0;
		uint group_id = uint(INSTANCE_ID - flake_count) / 3u;
		float clock = phase * (48.0 / TAU) + distribution(group_id).z;
		float age = fract(clock) * 2.5;
		vec3 scatter = distribution(group_id + 317u * (uint(floor(clock)) % 48u));
		vec2 xz = (scatter.xy - 0.5) * 16.0;
		float floor_y = textureLod(roof_map, xz / 33.0 + 0.5, 0.0).r;
		vec3 eye = (to_roof * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
		float arc = 4.0 * age * max(0.0, 1.0 - age);
		vec3 bead = vec3(xz.x, floor_y + 0.012 + arc * (0.035 + 0.09 * seed.y), xz.y);
		bead.xz += (seed.xz - 0.5) * age * 0.25;
		centre = mat3(VIEW_MATRIX) * transpose(mat3(to_roof)) * (bead - eye);
		float width = max(0.008, 2.5 * pixel_scale * abs(centre.z));
		VERTEX = centre + vec3(VERTEX.xy * width, 0.0);
		opacity = 0.60 * arc * min(1.0, 0.015 / width) * (1.0 - smoothstep(6.0, 8.0, length(xz)));
	} else {
		flake = 0.0;
		centre = view * (mod(seed * 32.0 + offset_m, vec3(32.0)) - 16.0);
		vec3 line = view * streak_m * (0.65 + seed.x * 0.7);
		vec3 across = cross(centre, line);
		across /= max(length(across), 0.0001);
		float width = max(0.003, 2.25 * pixel_scale * abs(centre.z));
		VERTEX = centre + VERTEX.y * line + VERTEX.x * width * across;
		opacity = (0.14 + seed.y * 0.15) * min(1.0, 0.020 / width);
	}
	float distance_m = length(centre);
	// Use the particle position, not the eye. Rain remains visible beyond a doorway.
	if (flake < 1.5) {
		opacity *= rain_exposure(CAMERA_POSITION_WORLD + mat3(INV_VIEW_MATRIX) * centre, 0.0);
	}
	opacity *= strength * smoothstep(0.65, 1.7, distance_m) * (1.0 - smoothstep(9.0, 15.0, distance_m));
}

void fragment() {
	// MSAA can shade just outside a narrow quad. Never subtract light there.
	vec2 p = clamp(UV * 2.0 - 1.0, vec2(-1.0), vec2(1.0));
	if (flake > 0.5) {
		// Soft, faceted specks with a bright core rather than miniature icons.
		vec2 q = abs(p);
		float r = max(q.y, dot(q, vec2(0.866, 0.5)));
		ALBEDO = vec3(0.92, 0.96, 1.0) * mix(0.0002, 1.1, daylight);
		ALPHA = opacity * (1.0 - smoothstep(0.14, 0.96, r));
	} else {
		ALBEDO = vec3(0.76, 0.87, 1.0) * mix(0.00015, 0.72, daylight);
		ALPHA = opacity * (1.0 - p.y * p.y) * (1.0 - abs(p.x));
	}
}
