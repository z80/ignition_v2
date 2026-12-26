shader_type spatial;
// Exhaust as a volume of glowing gas. The box around it is only the place where it is drawn.
render_mode unshaded, blend_add, cull_front, depth_draw_never, depth_test_disabled, shadows_disabled, fog_disabled;

uniform sampler2D depth_buffer : hint_depth_texture, filter_nearest, repeat_disable;
uniform float exit_radius = 0.6; // m
uniform float reach = 12.0; // m
uniform float spread = 0.0; // How fast it gets wide. 0: straight.
uniform float squeeze = 0.0; // Dense air presses it together.
uniform float strength = 1.0;
uniform float glow = 1.0; // Light of the gas.
uniform vec3 tint = vec3(1.0);
uniform float thin = 0.0; // 0: air at sea level, 1: space.

varying vec3 local_place;
varying flat vec3 local_eye;

void vertex() {
	mat4 back = inverse(MODEL_MATRIX);
	local_eye = (back * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
	local_place = VERTEX;
}

// Radius of the gas, `down` metres behind the nozzle.
float width(float down) {
	float s = down / exit_radius;
	// In space the gas turns outwards directly at the lip of the nozzle.
	return exit_radius * (1.0 - squeeze * (1.0 - exp(-s * 0.35)) + spread * pow(s, 0.78) + 0.035 * s * (1.0 - thin));
}

void fragment() {
	vec3 ray = local_place - local_eye;
	float far = length(ray);
	ray /= far;
	// The part of the ray inside the box from -0.5 to 0.5.
	vec3 scale = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	vec3 a = (vec3(-0.5) - local_eye) / ray, b = (vec3(0.5) - local_eye) / ray;
	vec3 low = min(a, b), high = max(a, b);
	float from = max(max(low.x, max(low.y, low.z)), 0.0), to = min(high.x, min(high.y, high.z));
	// Things in front of the flame hide it. See no_far_limit.gdshaderinc for the depth.
	float depth = texture(depth_buffer, SCREEN_UV).r;
	if (depth > 0.0) {
		float ahead = depth > PROJECTION_MATRIX[2][2] ? PROJECTION_MATRIX[3][2] / (depth + PROJECTION_MATRIX[2][2]) : 0.5 * PROJECTION_MATRIX[3][2] / depth;
		to = min(to, far * ahead / max(-VERTEX.z, 1e-4));
	}
	if (to <= from) {
		discard;
	}
	const int STEPS = 36;
	float part = (to - from) / float(STEPS);
	float metres = length(ray * scale) * part;
	float t = from + part * fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
	vec3 light = vec3(0.0);
	float flicker = 0.93 + 0.07 * sin(TIME * 83.0) * sin(TIME * 47.0);
	for (int i = 0; i < STEPS; i++, t += part) {
		vec3 p = (local_eye + ray * t) * scale;
		float down = 0.5 * scale.y - p.y;
		float r = length(p.xz);
		float wide = width(down);
		float across = r / wide;
		if (across > 1.6) {
			continue;
		}
		float s = down / exit_radius;
		// Whirls at the border, where the air is torn along.
		float angle = atan(p.z, p.x);
		float whirl = sin(angle * 3.0 + s * 0.9 - TIME * 31.0) * sin(angle * 5.0 - s * 1.7 + TIME * 43.0);
		across *= 1.0 + 0.16 * whirl * (1.0 - thin) * smoothstep(1.0, 9.0, s);
		float body = exp(-across * across * mix(3.2, 2.2, thin));
		float core = exp(-across * across * 9.0);
		// The same gas in a wider flame is thinner.
		float dense = pow(exit_radius / wide, 2.0);
		float fade = pow(clamp(1.0 - down / reach, 0.0, 1.0), 1.6) * smoothstep(0.0, 0.06, s);
		// Shock diamonds while the flame is narrow.
		float knots = 1.0 + 1.3 * pow(0.5 + 0.5 * cos(s * 2.7), 5.0) * exp(-s * 0.16) * exp(-spread * 9.0) * core;
		vec3 hot = mix(vec3(1.0, 0.82, 0.55), vec3(0.82, 0.86, 1.0), thin);
		vec3 cool = mix(vec3(1.0, 0.36, 0.08), vec3(0.42, 0.48, 0.85), thin);
		light += mix(cool, hot, core) * (body * 0.5 + core) * dense * fade * knots * metres;
	}
	ALBEDO = min(light * tint * glow * strength * flicker * mix(5.5, 7.5, thin) / max(exit_radius, 0.2), vec3(30.0));
}
