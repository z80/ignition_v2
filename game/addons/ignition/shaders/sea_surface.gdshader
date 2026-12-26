shader_type spatial;
// Water of a planet with terrain: an exact sphere that lets the ground shine through.
render_mode blend_mix, cull_front, depth_draw_always, ambient_light_disabled, specular_disabled, fog_disabled;

#include "planet_water.gdshaderinc"

uniform sampler2D depth_buffer : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec3 origin_pattern; // Origin of the world in the axes of the planet, repeats every 4096 m.
uniform float moment = 0.0; // For the waves, s.

void vertex() {
	POSITION = no_far_limit(PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)), PROJECTION_MATRIX);
}

void fragment() {
	vec2 ndc = SCREEN_UV * 2.0 - 1.0;
	vec3 ray = vec3((ndc.x + PROJECTION_MATRIX[2][0]) / PROJECTION_MATRIX[0][0], (1.0 - 2.0 * SCREEN_UV.y) / abs(PROJECTION_MATRIX[1][1]), -1.0);
	float ray_length = length(ray);
	vec3 direction = mat3(INV_VIEW_MATRIX) * (ray / ray_length);
	vec3 eye = CAMERA_POSITION_WORLD;
	float r0 = radius + origin_height;
	float change = origin_height * (2.0 * radius + origin_height) + 2.0 * r0 * dot(origin_up, eye) + dot(eye, eye);
	vec3 up = normalize(origin_up * r0 + eye);
	float r = sqrt(radius * radius + change);
	float height = change / (r + radius);
	float b = r * dot(up, direction);
	float d = b * b - height * (2.0 * radius + height);
	if (b >= 0.0 || d < 0.0) {
		discard;
	}
	float t = height * (2.0 * radius + height) / (sqrt(d) - b);
	DEPTH = no_far_limit_depth(t / ray_length, PROJECTION_MATRIX);
	LIGHT_VERTEX = ray / ray_length * t;
	vec3 normal = normalize(up * r + direction * t);
	NORMAL = mat3(VIEW_MATRIX) * normal;

	// Way of the light through the water to the ground.
	float depth = textureLod(depth_buffer, SCREEN_UV, 0.0).r;
	float a = PROJECTION_MATRIX[2][2], c = PROJECTION_MATRIX[3][2];
	float ground = depth <= 0.0 ? 1e30 : (depth > a ? c / (depth + a) : 0.5 * c / depth) * ray_length;
	float way = max(ground - t, 0.0);
	float up_eye = clamp(-dot(normal, direction), 0.0, 1.0);
	float deep = way * mix(1.0, up_eye, 0.7);

	// Waves close to the eye; far away they are only a property of the reflection.
	float pixel = t * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y) / max(up_eye, 0.05);
	vec3 where = origin_pattern + to_body * (eye + direction * t);
	vec3 slope = vec3(0.0);
	float wavelength = 16.0, tall = 0.16, hidden = 0.0;
	for (int i = 0; i < 6; i++) {
		float visible = clamp(0.35 * wavelength / pixel - 0.5, 0.0, 1.0);
		if (visible > 0.0) {
			vec3 drift = vec3(0.7, 0.4, 0.6) * moment * (0.5 + 0.07 * wavelength) * (i % 2 == 0 ? 1.0 : -1.0);
			slope += visible * tall * noise_slope((where + drift) / wavelength, int(4096.0 / wavelength) - 1).yzw;
		}
		hidden += (1.0 - visible) / 6.0;
		tall *= 0.93;
		wavelength *= 0.5;
	}
	slope = slope * to_body;
	slope -= normal * dot(slope, normal);
	slope *= smoothstep(0.0, 1.5, deep);
	vec3 wave_normal = normalize(normal - slope);
	float rough = mix(0.004, WAVES, hidden);

	float foam_line = sin(deep * 5.0 + moment * 1.3 + 6.0 * noise_slope(where / 8.0, 511).x);
	float foam = smoothstep(1.1, 0.1, deep) * smoothstep(0.2, 0.9, foam_line * 0.5 + noise_slope(where / 0.5, 8191).x) * smoothstep(0.6, 0.05, pixel);

	vec3 from_sun, other;
	float cover;
	shade_water(normal, wave_normal, direction, deep, rough, max(foam, 0.0), from_sun, other, cover);
	sunlit = from_sun;
	under_lamps = vec3(0.02, 0.03, 0.04);
	ALBEDO = vec3(1.0);
	ALPHA = max(cover, 0.001);
	EMISSION = other;
}
