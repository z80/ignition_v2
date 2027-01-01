shader_type spatial;
// A short additive volume, clipped against the same extended depth range as Flame.
render_mode unshaded, blend_add, cull_front, depth_draw_never, depth_test_disabled, shadows_disabled, fog_disabled;

#include "jet_plume.gdshaderinc"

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

	float height = 3.2 * length(MODEL_MATRIX[1].xyz) / length(MODEL_MATRIX[0].xyz);
	ALBEDO = jet_light(local_eye, ray, start, end_ray, height, strength, reheat, TIME, FRAGCOORD.xy);
}
