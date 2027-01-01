shader_type spatial;
// A connected ribbon in world space. NORMAL is the local channel tangent and
// UV.x selects the edge. Always depth test; never light through a foreground hill.
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, skip_vertex_transform, fog_disabled;

uniform float pulse;
varying float power;

void vertex() {
	vec3 centre = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 axis = mat3(MODELVIEW_MATRIX) * NORMAL;
	vec3 side = cross(axis, centre);
	side /= max(length(side), 0.0001);
	float pixel = 2.0 * abs(centre.z) / (VIEWPORT_SIZE.y * abs(PROJECTION_MATRIX[1][1]));
	float half_width = max(4.0 * pixel, 10.0) * mix(0.45, 1.0, UV.y);
	VERTEX = centre + side * half_width * UV.x;
	power = UV.y;
}

void fragment() {
	float r = abs(UV.x);
	float core = 1.0 - smoothstep(0.01, 0.26, r);
	float veil = pow(max(0.0, 1.0 - r), 2.0);
	ALBEDO = vec3(4.7, 5.0, 5.8) * core + vec3(0.26, 0.40, 0.95) * veil;
	ALPHA = pulse * power;
}
