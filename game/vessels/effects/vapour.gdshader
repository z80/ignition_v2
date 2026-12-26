shader_type spatial;
// Cloud that appears around a shoulder of a vessel near the speed of sound. Behind the edge the
// pressure falls, the air gets cold, and water condenses. At the shock it is gone at once.
// Local axes: +Y is where the vessel flies to. The shoulder is at y = 0.
render_mode unshaded, blend_mix, cull_front, depth_draw_never, depth_test_disabled, shadows_disabled, fog_disabled;

uniform sampler2D depth_buffer : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 box_low; // m
uniform vec3 box_high;
uniform float wide = 0.9; // Radius of the shoulder, m.
uniform float strength = 1.0;
uniform float moment = 0.0;
uniform vec3 light_color = vec3(1.0);

varying vec3 place;
varying flat vec3 eye;

void vertex() {
	vec3 metres = mix(box_low, box_high, VERTEX + 0.5);
	VERTEX = metres;
	place = metres;
	eye = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
}

void fragment() {
	vec3 ray = place - eye;
	float far = length(ray);
	ray /= far;
	vec3 a = (box_low - eye) / ray, b = (box_high - eye) / ray;
	vec3 low = min(a, b), high = max(a, b);
	float from = max(max(low.x, max(low.y, low.z)), 0.0), to = min(high.x, min(high.y, high.z));
	float depth = texture(depth_buffer, SCREEN_UV).r;
	if (depth > 0.0) {
		float ahead = depth > PROJECTION_MATRIX[2][2] ? PROJECTION_MATRIX[3][2] / (depth + PROJECTION_MATRIX[2][2]) : 0.5 * PROJECTION_MATRIX[3][2] / depth;
		to = min(to, far * ahead / max(-VERTEX.z, 1e-4));
	}
	if (to <= from) {
		discard;
	}
	const int STEPS = 32;
	float part = (to - from) / float(STEPS);
	float t = from + part * fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
	float thick = 0.0;
	float end = -box_low.y / wide * 0.92;
	for (int i = 0; i < STEPS; i++, t += part) {
		vec3 p = eye + ray * t;
		float r = length(p.xz) / wide;
		float down = -p.y / wide;
		if (down < 0.0) {
			continue;
		}
		float angle = atan(p.z, p.x);
		float uneven = 0.05 * sin(angle * 7.0 + moment * 3.0) + 0.04 * sin(angle * 13.0 - moment * 5.0);
		float cone = 1.02 + 1.15 * down * (1.0 - 0.18 * down) + uneven * down;
		float shell = smoothstep(cone + 0.05, cone - 0.05, r) * mix(1.0, smoothstep(cone - 0.95, cone, r), 0.7);
		float gone = smoothstep(end + uneven, end - 0.10 + uneven, down); // The sharp end.
		thick += shell * gone * smoothstep(0.0, 0.25, down) * part / wide;
	}
	ALBEDO = light_color;
	ALPHA = clamp(1.0 - exp(-thick * strength * 1.1), 0.0, 0.93);
}
