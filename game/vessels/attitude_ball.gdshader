shader_type canvas_item;
// The ball in the cockpit: the middle is where the nose points.

uniform sampler2D picture : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
// Right, top and centre of the ball, each as east, up, north.
uniform vec3 right = vec3(1.0, 0.0, 0.0);
uniform vec3 ball_up = vec3(0.0, 1.0, 0.0);
uniform vec3 nose = vec3(0.0, 0.0, 1.0);

void fragment() {
	vec2 p = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y * 2.0);
	float r = length(p);
	if (r > 1.0) {
		discard;
	}
	float z = sqrt(max(1.0 - r * r, 0.0));
	vec3 d = right * p.x + ball_up * p.y + nose * z;
	float heading = atan(d.x, d.z) / TAU;
	float height = asin(clamp(d.y, -1.0, 1.0)) / PI;
	vec3 color = textureLod(picture, vec2(heading, 0.5 - height), 0.6).rgb;
	color *= 0.55 + 0.45 * z + 0.18 * pow(max(dot(normalize(vec3(p, z)), normalize(vec3(-0.4, 0.6, 0.7))), 0.0), 18.0);
	float edge = smoothstep(1.0, 0.97, r);
	color = mix(vec3(0.03), color, smoothstep(0.99, 0.955, r));
	COLOR = vec4(color, edge);
}
