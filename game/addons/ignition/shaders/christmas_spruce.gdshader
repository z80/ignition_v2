shader_type spatial;
// Static sprays: the ornaments and the tips should stay together.
render_mode cull_disabled, diffuse_lambert, specular_disabled, alpha_to_coverage;

#include "noise.gdshaderinc"

uniform sampler2D leaves : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
instance uniform float snow = 0.0;

varying vec3 branch;
varying vec3 direction;

void vertex() {
	branch = VERTEX;
	direction = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec2 tile = (vec2(1.0, 0.0) + clamp(UV, 0.004, 0.996)) * 0.5;
	vec4 twig = texture(leaves, tile);
	ALPHA = twig.a;
	ALPHA_SCISSOR_THRESHOLD = 0.4;
	ALPHA_ANTIALIASING_EDGE = 0.3;
	ALPHA_TEXTURE_COORDINATE = UV * 512.0;
	vec3 green = twig.rgb * COLOR.rgb * vec3(0.57, 1.06, 0.84);
	// Only a few outer sprays catch snow, even at the poles.
	float dust = smoothstep(0.69, 0.87, noise(branch * 2.3)) * smoothstep(0.38, 0.9, UV.x);
	ALBEDO = mix(green, vec3(0.79, 0.85, 0.88), 0.52 * snow * dust);
	NORMAL = normalize((VIEW_MATRIX * vec4(direction, 0.0)).xyz);
	BACKLIGHT = green * 0.38;
}
