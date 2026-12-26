shader_type spatial;
// Glowing air around a vessel that falls from space: a bright cap in front, and a long wake.
// Local axes: +Y is where the vessel flies to. The front of the vessel is at y = 0.
render_mode unshaded, blend_add, cull_front, depth_draw_never, depth_test_disabled, shadows_disabled, fog_disabled;

uniform sampler2D depth_buffer : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec3 box_low; // m
uniform vec3 box_high;
uniform float wide = 0.95; // Radius of the vessel, m.
uniform float body_length = 2.0;
uniform float heat = 1.0;
uniform float moment = 0.0; // s

varying vec3 place;
varying flat vec3 eye;

void vertex() {
	vec3 metres = mix(box_low, box_high, VERTEX + 0.5);
	VERTEX = metres;
	place = metres;
	eye = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float soft_noise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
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
	const int STEPS = 40;
	float part = (to - from) / float(STEPS);
	float t = from + part * fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
	float wake_length = -box_low.y;
	vec3 light = vec3(0.0);
	for (int i = 0; i < STEPS; i++, t += part) {
		vec3 p = eye + ray * t;
		float r = length(p.xz) / wide;
		float down = (0.22 * wide - p.y) / wide; // From the tip of the shock.
		if (down < 0.0) {
			continue;
		}
		// Shape of the shock: round in front, then slowly wider.
		float shock = 1.32 * sqrt(1.0 - exp(-1.5 * down)) + 0.10 * down;
		float edge = (r - shock) / (0.12 + 0.07 * down);
		if (edge > 2.2) {
			continue;
		}
		float angle = atan(p.z, p.x) / TAU * 16.0;
		float streak = 0.45 + 1.1 * soft_noise(vec2(angle + 20.0, down * 0.35 - moment * 9.0)) * soft_noise(vec2(angle * 2.3 + 60.0, down * 0.9 - moment * 21.0));
		streak = mix(1.0, streak, smoothstep(0.3, 2.0, down));
		float shell = exp(-edge * edge);
		float inside = edge < 0.0 ? 1.0 : exp(-edge * edge * 3.0);
		float cap = exp(-down * 2.4) * (0.35 * inside + shell) * 1.5;
		float along = clamp(1.0 - down * wide / wake_length, 0.0, 1.0);
		float wake = along * along * (0.36 * shell + 0.20 * inside * exp(-r * r / (0.25 + 0.5 * shock * shock))) * streak / (0.6 + 0.4 * shock * shock);
		vec3 white = vec3(1.0, 0.78, 0.52), orange = vec3(1.0, 0.34, 0.09), violet = vec3(0.75, 0.20, 0.07);
		vec3 trail = mix(orange, violet, smoothstep(0.0, 1.0, r / max(shock, 0.1)));
		light += (mix(orange, white, clamp(heat, 0.0, 1.0)) * cap * heat + trail * wake) * part;
	}
	ALBEDO = min(light * heat * 0.62 / wide, vec3(25.0));
}
