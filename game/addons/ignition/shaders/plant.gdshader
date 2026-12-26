shader_type spatial;
// Trees and bushes. COLOR.r: how far the wind moves it (m), COLOR.g: random, COLOR.b: light that
// reaches it, COLOR.a: 1 leaf, 0 bark. UV2.x: number of the leaf picture.
render_mode cull_disabled, diffuse_lambert, specular_disabled, alpha_to_coverage;

#include "noise.gdshaderinc"
#include "thing.gdshaderinc"

uniform sampler2D leaves : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray ground_colors : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 bark_color : source_color = vec3(0.36, 0.29, 0.22);
uniform vec3 leaf_tint : source_color = vec3(1.0);
uniform float variety = 0.25; // Between single plants.
uniform float brightness = 1.0;
uniform int bake = 0; // Only for the pictures for far views: 1 colour, 2 direction.

varying vec4 part;
varying flat vec2 which;
varying vec3 direction;

vec3 to_linear(vec3 v) {
	return mix(v / 12.92, pow((v + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), v));
}

void vertex() {
	part = COLOR;
	which = vec2(UV2.x, INSTANCE_CUSTOM.y);
	direction = NORMAL;
	if (bake == 0) {
		direction = normalize(MODEL_NORMAL_MATRIX * NORMAL);
		VERTEX *= grown(MODEL_MATRIX, CAMERA_POSITION_WORLD, INSTANCE_CUSTOM.w, INSTANCE_CUSTOM.y);
		vec3 moved = wind(MODEL_MATRIX[3].xyz + VERTEX * 0.3, COLOR.r, COLOR.g, TIME);
		VERTEX += moved * mat3(MODEL_MATRIX) / max(dot(MODEL_MATRIX[1].xyz, MODEL_MATRIX[1].xyz), 1e-6);
	}
}

void fragment() {
	vec3 color;
	float cover = 1.0;
	if (part.a > 0.5) {
		vec2 tile = vec2(mod(which.x, 2.0), floor(which.x / 2.0));
		vec4 leaf = texture(leaves, (tile + clamp(UV, 0.004, 0.996)) * 0.5);
		cover = leaf.a;
		vec3 own = 1.0 + variety * vec3(which.y - 0.5, 0.35 * (fract(which.y * 7.3) - 0.5), -0.4 * (which.y - 0.5));
		color = leaf.rgb * leaf_tint * own * brightness;
	} else {
		vec3 bark = texture(ground_colors, vec3(UV, 6.0)).rgb * 4.0;
		color = bark_color * mix(vec3(1.0), bark, 0.8);
	}
	color *= mix(0.45, 1.0, part.b);
	ALPHA = cover;
	ALPHA_SCISSOR_THRESHOLD = 0.4;
	ALPHA_ANTIALIASING_EDGE = 0.3;
	ALPHA_TEXTURE_COORDINATE = UV * vec2(512.0);
	if (bake == 0) {
		ALBEDO = color;
		// Leaves are lit by their place in the crown, not by the side that is seen.
		NORMAL = normalize((VIEW_MATRIX * vec4(direction, 0.0)).xyz);
		BACKLIGHT = part.a > 0.5 ? color * 0.45 : vec3(0.0);
		AO = part.b;
	} else {
		ALBEDO = vec3(0.0);
		EMISSION = bake == 1 ? color : to_linear(normalize(direction) * 0.5 + 0.5);
	}
}
