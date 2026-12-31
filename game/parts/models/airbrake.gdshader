shader_type spatial;

// Matches the brake chute housings. Each panel carries its own stencil.
const vec3 WHITE = vec3(0.80, 0.81, 0.78);
const vec3 INK = vec3(0.009, 0.014, 0.022);
const vec3 DARK = vec3(0.048, 0.066, 0.092);
const vec3 ORANGE = vec3(0.96, 0.235, 0.025);
const vec3 STEEL = vec3(0.39, 0.46, 0.52);
varying vec3 local;

void vertex() {
	local = VERTEX;
}

float line(float d, float width) {
	float w = max(fwidth(d) * 0.55, 0.0001);
	return 1.0 - smoothstep(width - w, width + w, abs(d));
}

void fragment() {
	int finish = int(UV2.x + 0.5);
	float x = abs(local.x);
	float y = local.y;
	float r = length(local.xz);
	float a = atan(local.x, local.z + 0.00001);
	vec3 paint = STEEL;
	float metal = 0.52;
	if (finish == 0) {
		paint = mix(WHITE, DARK, line(sin(6.0 * a), 0.016) * 0.62);
		float edge = min(y, 1.2 - y);
		paint = mix(paint, DARK, line(edge - 0.025, 0.025));
		paint = mix(paint, ORANGE, line(y - 0.082, 0.019));
		paint = mix(paint, DARK, line(y - 1.125, 0.004));
		paint = mix(paint, STEEL, line(length(vec2(sin(16.0 * a) * 0.0375, edge - 0.025)), 0.007));
		metal = 0.08;
	} else if (finish == 1) {
		float inset = min(0.293 - x, min(y - 0.146, 1.009 - y));
		paint = mix(WHITE, DARK, line(inset, 0.012));
		paint = mix(paint, STEEL, line(inset - 0.03, 0.002));
		paint = mix(paint, DARK, line(y - 0.224, 0.063));
		float diagonal = sin((local.x + y) * 53.0);
		paint = mix(paint, ORANGE, line(y - 0.224, 0.049) * smoothstep(-0.08, 0.08, diagonal));
		float bolt = length(vec2(x - 0.249, mod(y - 0.327 + 0.075, 0.15) - 0.075));
		paint = mix(paint, DARK, line(bolt, 0.008) * step(0.31, y));
		paint = mix(paint, STEEL, line(bolt, 0.004) * step(0.31, y));
		float badge = length(vec2(x, y - 0.62));
		paint = mix(paint, DARK, line(badge, 0.14));
		paint = mix(paint, ORANGE, line(badge - 0.127, 0.008));
		float arrows = max(line(y - 0.553 - x * 0.65, 0.018), line(y - 0.622 - x * 0.65, 0.018));
		paint = mix(paint, WHITE, arrows * line(x, 0.081));
		metal = 0.08;
	} else if (finish == 2) {
		paint = mix(vec3(0.13, 0.17, 0.21), DARK, line(x - 0.151, 0.003));
	} else if (finish == 3) {
		paint = mix(INK, DARK, line(x - 0.148, 0.091));
	} else if (finish == 5) {
		paint = ORANGE;
		metal = 0.08;
	} else if (finish == 6) {
		paint = DARK;
	} else if (finish == 7) {
		paint = vec3(0.72, 0.82, 0.91);
	} else if (finish == 8) {
		paint = mix(DARK, STEEL, line(r - 0.55, 0.018));
		paint = mix(paint, INK, line(r, 0.418));
		paint = mix(paint, STEEL, line(r - 0.421, 0.004));
		paint = mix(paint, STEEL, line(length(vec2(sin(12.0 * a) * 0.041, r - 0.491)), 0.018));
	}
	ALBEDO = paint;
	METALLIC = metal;
	ROUGHNESS = finish == 7 ? 0.2 : 0.48;
}
