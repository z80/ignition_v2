shader_type spatial;
// Clouds of a condensation trail. INSTANCE_CUSTOM: birth, first size, random value, strength.
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform sampler2D clouds : source_color, filter_linear_mipmap; // Four of them.
uniform float now = 0.0;
uniform float lasts = 60.0;
uniform vec3 light_color = vec3(1.0);
uniform vec3 shade_color = vec3(0.4);
uniform vec3 to_sun = vec3(0.0, 1.0, 0.0);

varying float cover;
varying flat vec2 corner;

void vertex() {
	float age = max(now - INSTANCE_CUSTOM.x, 0.0), random = INSTANCE_CUSTOM.z;
	float size = INSTANCE_CUSTOM.y + 1.7 * pow(age, 0.75) * (0.7 + 0.6 * random);
	vec3 middle = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float a = random * TAU + age * 0.03 * (random - 0.5);
	vec2 at = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a))) * VERTEX.xy * size;
	POSITION = PROJECTION_MATRIX * vec4(middle + vec3(at, 0.0), 1.0);
	corner = vec2(floor(random * 1.999), floor(fract(random * 7.0) * 1.999)) * 0.5;
	float left = clamp(1.0 - age / lasts, 0.0, 1.0);
	cover = INSTANCE_CUSTOM.w * left * left * smoothstep(0.0, 0.25, age) * pow(INSTANCE_CUSTOM.y / size, 0.6);
	// Not directly in the face of the camera.
	cover *= smoothstep(0.7 * size, 2.6 * size, -middle.z);
	if (cover < 0.004) {
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	}
	NORMAL = vec3(at / max(size, 0.01), 0.0);
}

void fragment() {
	vec4 cloud = texture(clouds, corner + UV * 0.5);
	vec3 round_ = normalize(vec3(NORMAL.xy * 2.0, 0.6));
	float lit = 0.5 + 0.5 * dot(round_, normalize(mat3(VIEW_MATRIX) * to_sun));
	ALBEDO = mix(shade_color, light_color, lit) * cloud.rgb;
	ALPHA = cloud.a * cover;
}
