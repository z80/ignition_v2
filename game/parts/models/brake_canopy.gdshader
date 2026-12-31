shader_type spatial;
render_mode cull_disabled;

// U counts panels. V runs from the suspension ring to the spill vent.
instance uniform float gathered = 0.0;

void vertex() {
	// Leave the seam anchors fixed when the fabric gathers lengthwise.
	float fold = sin(TAU * UV.x) * gathered * sin(PI * UV.y);
	VERTEX.y += 0.25 * fold;
	VERTEX.z += 0.08 * fold;
}

void fragment() {
	vec3 ivory = vec3(0.94, 0.89, 0.78);
	vec3 orange = vec3(0.95, 0.145, 0.012);
	vec3 webbing = vec3(0.039, 0.053, 0.075);
	vec3 cloth = mix(orange, ivory, step(1.0, mod(UV.x, 2.0)));
	float seam = abs(fract(UV.x + 0.5) - 0.5);
	float edge = min(UV.y, (1.0 - UV.y) * 0.64);
	float band = 1.0 - smoothstep(0.020, 0.025, edge);
	cloth = mix(cloth, orange, 1.0 - smoothstep(0.064, 0.068, edge));
	cloth = mix(cloth, ivory, 1.0 - smoothstep(0.003, 0.006, abs(edge - 0.042)));
	cloth *= 0.63 + 0.37 * smoothstep(0.012, 0.035, seam);
	ALBEDO = mix(cloth, webbing, band);
	ROUGHNESS = 0.92;
	EMISSION = ALBEDO * 0.12;
}
