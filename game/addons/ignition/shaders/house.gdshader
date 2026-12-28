shader_type spatial;
// Houses of a village. COLOR: fixed colour. UV: m on the wall. UV2.x: kind of surface, as in tools/village/make_village.gd;
// UV2.y: random number of a window. INSTANCE_CUSTOM: which wall, which roof, which accent, random; each 0 to 1.
render_mode cull_back, diffuse_lambert;

#include "noise.gdshaderinc"

uniform float dark = 0.0; // 0: day, 1: night. Then there is light in the windows.
uniform float light = 1.0; // Of the lamps. Less at night, when the eye is used to the dark.

varying vec4 own;
varying vec3 fixed_color;
varying flat int paint;
varying flat float number;

float chance(vec3 cell) {
	return 0.5 + 0.5 * random_way(ivec3(cell)).x;
}

vec3 to_linear(vec3 v) {
	return mix(v / 12.92, pow((v + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), v));
}

const vec3 WALLS[8] = { vec3(0.93, 0.90, 0.82), vec3(0.95, 0.93, 0.89), vec3(0.91, 0.78, 0.56), vec3(0.88, 0.68, 0.58),
	vec3(0.72, 0.82, 0.86), vec3(0.80, 0.86, 0.72), vec3(0.92, 0.86, 0.66), vec3(0.86, 0.80, 0.78) };
const vec3 ROOFS[5] = { vec3(0.66, 0.29, 0.19), vec3(0.58, 0.24, 0.18), vec3(0.72, 0.38, 0.22), vec3(0.34, 0.35, 0.40), vec3(0.46, 0.27, 0.20) };
const vec3 ACCENTS[6] = { vec3(0.18, 0.42, 0.36), vec3(0.16, 0.32, 0.55), vec3(0.60, 0.16, 0.16), vec3(0.42, 0.29, 0.18), vec3(0.82, 0.58, 0.18), vec3(0.32, 0.45, 0.24) };

void vertex() {
	own = INSTANCE_CUSTOM;
	fixed_color = to_linear(COLOR.rgb);
	paint = int(UV2.x + 0.5);
	number = UV2.y;
}

void fragment() {
	float pixel = length(fwidth(UV));
	float close = smoothstep(0.12, 0.02, pixel);
	vec3 color = fixed_color;
	float rough = 0.85, shine = 0.3;
	vec3 glows = vec3(0.0);
	float spots = noise(vec3(UV * 0.7, own.w * 50.0)); // 0 to 1, weathered.
	float fine = mix(0.5, noise(vec3(UV * 9.0, own.w * 50.0 + 7.0)), close);
	if (paint == 1) {
		color = to_linear(WALLS[int(own.x * 7.99)]);
		color *= (0.90 + 0.16 * spots) * (0.93 + 0.14 * fine);
		color *= mix(0.72, 1.0, smoothstep(0.1, 0.9, UV.y + 0.4 * spots)); // Splashed at the foot.
	} else if (paint == 2) {
		color = to_linear(ROOFS[int(own.y * 4.99)]);
		vec2 tile = vec2(UV.x / 0.24, UV.y / 0.32);
		tile.x += 0.5 * mod(floor(tile.y), 2.0);
		vec2 part = fract(tile) - vec2(0.5, 0.0);
		float each = chance(vec3(floor(tile), 3.0));
		float gap = smoothstep(0.0, 0.16, part.y - 0.28 * part.x * part.x * 4.0 * 0.4) * smoothstep(0.5, 0.42, abs(part.x));
		color *= mix(1.0, (0.55 + 0.45 * gap) * (0.82 + 0.36 * each), close) * (0.85 + 0.3 * spots);
	} else if (paint == 3) {
		float plank = UV.x / 0.19;
		float gap = smoothstep(0.0, 0.10, 0.5 - abs(fract(plank) - 0.5));
		float fibre = noise(vec3(UV.x * 40.0, UV.y * 2.5, floor(plank)));
		color *= mix(1.0, (0.5 + 0.5 * gap) * (0.75 + 0.5 * fibre) * (0.88 + 0.24 * chance(vec3(floor(plank), 1.0, 2.0))), close) * (0.9 + 0.2 * spots);
	} else if (paint == 4) {
		// Every window decides for itself when it gets light, and one third stays dark.
		float when = fract(number * 7.13 + own.w * 13.7);
		float on = smoothstep(0.15 + 0.6 * when, 0.25 + 0.6 * when, dark) * step(when, 0.68);
		vec3 warm = mix(vec3(1.0, 0.55, 0.20), vec3(1.0, 0.78, 0.45), fract(when * 5.0));
		float curtain = 0.65 + 0.35 * smoothstep(0.10, 0.30, abs(UV.x)) + 0.25 * noise(vec3(UV * vec2(14.0, 1.0), when * 9.0));
		glows = warm * curtain * on * light;
		color = vec3(0.02, 0.028, 0.035);
		rough = 0.08;
		shine = 0.7;
	} else if (paint == 5) {
		vec2 stone = vec2(UV.x / 0.42, UV.y / 0.21);
		stone.x += 0.5 * mod(floor(stone.y), 2.0);
		vec2 part = 0.5 - abs(fract(stone) - 0.5);
		float gap = smoothstep(0.02, 0.09, part.x) * smoothstep(0.03, 0.15, part.y);
		color *= mix(1.0, (0.62 + 0.38 * gap) * (0.78 + 0.44 * chance(vec3(floor(stone), 5.0))), close) * (0.85 + 0.3 * spots);
	} else if (paint == 6) {
		color = vec3(0.75, 0.70, 0.55);
		glows = vec3(1.0, 0.72, 0.38) * 1.6 * smoothstep(0.1, 0.5, dark) * light;
		rough = 0.2;
	} else if (paint == 7) {
		color = to_linear(ACCENTS[int(own.z * 5.99)]);
		color *= mix(1.0, 0.72 + 0.28 * smoothstep(0.0, 0.12, 0.5 - abs(fract(UV.x / 0.15) - 0.5)), close) * (0.9 + 0.2 * spots);
		rough = 0.6;
	} else if (paint == 8) {
		color *= mix(1.0, 0.6 + 0.8 * noise(vec3(UV * vec2(28.0, 5.0), 3.0)), close);
	} else if (paint == 9) {
		vec3 accent = to_linear(ACCENTS[int(own.z * 5.99)]);
		color = mix(accent, color, step(0.5, fract(UV.x / 0.5)));
	}
	ALBEDO = color;
	ROUGHNESS = rough;
	SPECULAR = shine;
	EMISSION = glows;
}
