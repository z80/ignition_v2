shader_type spatial;
render_mode unshaded, blend_mix, shadows_disabled;
// Over the skin of somebody who has had too much radiation, see glow.gd.

uniform vec3 color : source_color = vec3(0.05, 0.42, 1.0);
uniform float light = 1.0; // Less at night, when the eye is used to the dark.

void fragment() {
	float edge = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 1.7);
	float pulse = 0.88 + 0.12 * sin(TIME * 2.7);
	ALBEDO = color * (0.8 + 1.6 * edge) * light;
	ALPHA = (0.12 + 0.72 * edge) * pulse;
}
