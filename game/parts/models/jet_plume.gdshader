shader_type spatial;
// A short additive volume, clipped against the same extended depth range as Flame.
render_mode unshaded, blend_add, cull_front, depth_draw_never, depth_test_disabled, shadows_disabled, fog_disabled;

uniform sampler2D depth_buffer : hint_depth_texture, filter_nearest, repeat_disable;
uniform float strength = 1.0;
uniform bool reheat = false;
varying vec3 local_place;
varying flat vec3 local_eye;

void vertex() {
	local_eye = (inverse(MODELVIEW_MATRIX) * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	local_place = VERTEX;
}

void fragment() {
	vec3 ray = local_place - local_eye;
	float far = length(ray);
	ray /= far;
	vec3 a = (vec3(-0.5) - local_eye) / ray;
	vec3 b = (vec3(0.5) - local_eye) / ray;
	vec3 low = min(a, b);
	float start = max(0.0, max(low.x, max(low.y, low.z)));
	float end_ray = far;
	float depth = texture(depth_buffer, SCREEN_UV).r;
	if (depth > 0.0) {
		float ahead = depth > PROJECTION_MATRIX[2][2] ? PROJECTION_MATRIX[3][2] / (depth + PROJECTION_MATRIX[2][2]) : 0.5 * PROJECTION_MATRIX[3][2] / depth;
		end_ray = min(far, far * ahead / max(-VERTEX.z, 0.0001));
	}
	if (end_ray <= start) {
		discard;
	}

	// Measure in nozzle radii. The front half-radius sits inside the dark bore.
	float height = 3.2 * length(MODEL_MATRIX[1].xyz) / length(MODEL_MATRIX[0].xyz);
	vec3 size = vec3(3.2, height, 3.2);
	const int STEPS = 32;
	float stride = (end_ray - start) / float(STEPS);
	float t = start + stride * fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
	float flicker = 1.0 + 0.055 * sin(TIME * 53.0) * sin(TIME * 81.0);
	vec3 light = vec3(0.0);
	for (int i = 0; i < STEPS; i++, t += stride) {
		vec3 p = (local_eye + ray * t) * size;
		float down = 0.5 * height - p.y - 0.5;
		float u = max(down, 0.0) / (height - 0.5);
		float r = length(p.xz);
		float curl = sin(5.7 * down - TIME * 39.0 + 4.0 * p.x) * sin(3.4 * down - TIME * 27.0 + 5.0 * p.z);
		float width = (1.0 - 0.53 * u) * (1.0 + 0.16 * u * curl);
		float radial = r / width;
		float body = exp(-3.3 * radial * radial);
		float core = exp(-10.0 * radial * radial);
		// Opposing shock cones meet on the axis, with a slight breathing motion.
		float phase = down / (2.32 - 0.44 * u) + 0.018 * sin(TIME * 17.0);
		float cell = abs(fract(phase) - 0.5) * 2.0;
		float diamond = max(0.0, 1.0 - cell - radial * 1.65);
		float shock = exp(-68.0 * pow(abs(radial - 0.52 * cell), 2.0)) * body;
		float fade = (1.0 - smoothstep(0.05, 1.0, u)) * smoothstep(-0.5, -0.15, down);
		vec3 gas = vec3(0.035, 0.24, 1.0) * body + vec3(0.18, 0.62, 1.0) * core;
		gas += vec3(0.54, 0.84, 1.0) * (diamond + 0.45 * shock) * (reheat ? 3.5 : 0.32);
		float ring = exp(-60.0 * (r - 0.79) * (r - 0.79) - 20.0 * down * down);
		gas += vec3(1.0, 0.31, 0.12) * ring * (reheat ? 3.2 : 1.65);
		light += gas * fade;
	}
	float energy = sqrt(strength) * flicker * (reheat ? 1.75 : 1.15);
	ALBEDO = min(vec3(18.0), light * length(ray * size) * stride * energy);
}
