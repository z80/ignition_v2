shader_type spatial;
// One layer of fur. Many of them lie over each other, see fur.gd; each shows only the hairs that are long enough to reach it.
// UV, UV2.x: place on the figure while it stands, m. COLOR.a: length of the hair in parts of 0.2 m.
render_mode cull_back, diffuse_lambert_wrap, specular_disabled, alpha_to_coverage;

#include "noise.gdshaderinc"

uniform float layer = 0.5; // 0: skin, 1: tips.

varying vec3 place;
varying float locks; // 0 to 1: how long the hair is around here.

vec3 lean(vec3 p) {
	return vec3(sin(41.0 * p.y + 2.0 * sin(23.0 * p.x)), 0.4 * sin(37.0 * p.x + 29.0 * p.z), sin(43.0 * p.x + 2.0 * sin(31.0 * p.y)));
}

void vertex() {
	place = vec3(UV, UV2.x);
	locks = noise(place * 34.0);
	float far = COLOR.a * 0.2 * layer;
	// Hanging, in locks, and a little in the wind.
	vec3 bent = vec3(0.0, -0.55, 0.0) + 0.42 * lean(place) + 0.10 * vec3(sin(TIME * 2.1 + place.y * 19.0), 0.0, sin(TIME * 1.7 + place.x * 23.0));
	VERTEX += (NORMAL + bent * layer) * far;
}

void fragment() {
	float reach = 0.52 + 0.75 * locks; // How long this lock is.
	float size = 0.0068;
	vec3 p = place / size;
	vec3 cell = floor(p);
	vec3 random = random_way(ivec3(cell) + ivec3(500));
	vec3 beside = fract(p) - 0.5 - 0.22 * random;
	float along = clamp(layer / max(reach * (0.75 + 0.25 * random.x), 0.05), 0.0, 1.5);
	float thick = 0.74 * (1.0 - pow(along, 1.6));
	float hair = smoothstep(0.10, -0.10, length(beside) - thick);
	// From farther away single hairs are smaller than a point of the screen: then only the locks are left.
	float pixel = length(fwidth(place)) / size;
	float cover = mix(hair, smoothstep(1.02, 0.72, along), smoothstep(0.35, 1.1, pixel));
	ALPHA = cover;
	ALPHA_SCISSOR_THRESHOLD = 0.35;
	ALPHA_ANTIALIASING_EDGE = 0.3;
	ALPHA_TEXTURE_COORDINATE = UV * 400.0;
	// Dark between the hairs, bright at the tips.
	vec3 color = COLOR.rgb * mix(0.62, 1.18, pow(layer, 0.8)) * (0.92 + 0.10 * random.y) * (0.90 + 0.2 * locks);
	ALBEDO = color;
	ROUGHNESS = 1.0;
	BACKLIGHT = color * 0.30 * layer;
	NORMAL = normalize(NORMAL + 0.30 * layer * (VIEW_MATRIX * vec4(random * 0.5 + lean(place) * 0.5, 0.0)).xyz);
}
