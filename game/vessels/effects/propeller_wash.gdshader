shader_type spatial;
// Each puff stays in the ground frame. Instance axes point downstream, up and across.
render_mode blend_mix, cull_disabled, depth_draw_never, diffuse_lambert_wrap, specular_disabled;

uniform sampler2D clouds : source_color, filter_linear_mipmap;
uniform vec4 tint : source_color;
uniform float now;
uniform float lifetime;
uniform float turbulence;
uniform float drag = 0.7;
uniform float lift_speed;
uniform float puff_size;

varying float cover;
varying flat vec2 corner;

void vertex() {
	float age = max(0.0, now - INSTANCE_CUSTOM.x);
	float t = clamp(age / lifetime, 0.0, 1.0);
	float speed = INSTANCE_CUSTOM.y;
	float seed = INSTANCE_CUSTOM.z;
	float phase = TAU * seed;
	float roll = phase + (seed - 0.5) * age * (0.25 + turbulence);
	float size = puff_size * (0.7 + 0.6 * seed) * (0.3 + 1.25 * sqrt(t));
	// Integrate forward speed with exponential drag in the fixed ground frame.
	float travel = speed * (1.0 - exp(-drag * age)) / drag;
	float swirl = turbulence * (1.0 - exp(-2.0 * age));
	vec3 offset = vec3(travel, age * lift_speed * (0.45 + seed), 0.0);
	offset.y += swirl * (0.5 + 0.5 * sin(phase + age * 4.0));
	offset.z += swirl * (sin(phase + age * 3.0) + 0.18 * travel * cos(phase));
	vec3 center = (MODELVIEW_MATRIX * vec4(offset, 1.0)).xyz;
	mat2 turn = mat2(vec2(cos(roll), sin(roll)), vec2(-sin(roll), cos(roll)));
	VERTEX = center + vec3(turn * VERTEX.xy * size, 0.0);
	POSITION = PROJECTION_MATRIX * vec4(VERTEX, 1.0);
	corner = floor(vec2(seed, fract(seed * 7.0)) * 1.999) * 0.5;
	cover = INSTANCE_CUSTOM.w * smoothstep(0.0, 0.08, t) * (1.0 - smoothstep(0.08, 1.0, t));
	cover *= smoothstep(0.4 * size, 1.8 * size, -center.z);
}

void fragment() {
	vec4 puff = texture(clouds, corner + UV * 0.5);
	ALBEDO = tint.rgb * puff.rgb;
	ALPHA = tint.a * puff.a * cover;
	NORMAL = normalize(vec3(UV - 0.5, 0.75));
	BACKLIGHT = ALBEDO * 0.55;
}
