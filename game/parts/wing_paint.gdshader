shader_type spatial;

uniform bool control_surface = false;

// Span fraction and metres behind the leading edge, on both sides of the skin.
void fragment() {
	float x = UV.x;
	float w = max(fwidth(x), 0.0001);
	float nose = 1.0 - smoothstep(0.045, 0.06, UV.y);
	float root = 1.0 - smoothstep(0.023 - w, 0.023 + w, x);
	float band = smoothstep(0.81 - w, 0.81 + w, x) - smoothstep(0.837 - w, 0.837 + w, x);
	float tip = smoothstep(0.865 - w, 0.865 + w, x);
	vec3 ivory = vec3(0.80, 0.81, 0.78);
	vec3 graphite = vec3(0.048, 0.066, 0.092);
	vec3 orange = vec3(0.96, 0.235, 0.025);
	vec3 skin = control_surface ? vec3(0.046, 0.28, 0.40) : ivory;
	vec3 paint = mix(skin, graphite, max(root, band));
	paint = mix(paint, orange, control_surface ? 0.0 : tip);
	ALBEDO = mix(paint, graphite, nose * 0.90);
	ROUGHNESS = 0.48;
	METALLIC = 0.08 + 0.35 * nose;
}
