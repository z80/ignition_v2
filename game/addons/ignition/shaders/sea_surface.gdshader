shader_type spatial;
// Water of a planet with terrain: an exact sphere that lets the ground shine through.
render_mode blend_mix, cull_front, depth_draw_always, ambient_light_disabled, specular_disabled, fog_disabled;

#include "planet_water.gdshaderinc"
#include "wet_surface.gdshaderinc"

uniform sampler2D depth_buffer : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec3 origin_pattern; // Origin of the world in the axes of the planet, repeats every 4096 m.
uniform float moment = 0.0; // For the waves, s.

// From below: blue water everywhere, darker with every metre, and above the bright window through which the sky is seen.
void look_from_below(float under, vec3 up, vec3 direction, vec3 eye, float t, float ground, out vec3 color, out float cover) {
	vec3 arriving, from_sky;
	arriving_light(dot(up, to_sun), 0.0, arriving, from_sky);
	arriving *= cloud_light(up, 0.0, 0.0);
	float up_ray = dot(up, direction);
	vec3 light = (arriving * max(dot(up, to_sun), 0.0) + from_sky) * strength;
	vec3 water = (sea_color * 1.5 + vec3(0.0, 0.035, 0.045)) * light * exp(-under / 45.0) * (0.75 + 0.5 * up_ray);
	float end = min(ground, t);
	float fog = 1.0 - exp(-end / 26.0);
	color = water;
	cover = fog;
	if (t < ground) {
		// Total reflection beyond 48.6 degrees; the waves blur the edge.
		vec3 where = origin_pattern + to_body * (eye + direction * t);
		vec3 slope = noise_slope((where + vec3(0.7, 0.4, 0.6) * moment * 1.4) / 4.0, 1023).yzw * to_body * 0.22;
		slope += noise_slope((where - vec3(0.5, 0.8, 0.3) * moment) / 1.0, 4095).yzw * to_body * 0.16;
		float window = smoothstep(0.60, 0.72, dot(normalize(up + slope), direction));
		float sun = pow(max(dot(normalize(direction + slope * 0.5), to_sun), 0.0), 160.0) * 6.0;
		vec3 above = from_sky * strength * 1.1 + arriving * strength * sun;
		color = mix(mix(water * 1.25, above, window), water, fog);
		cover = 1.0;
	}
}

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
	if (height < 0.0) {
		float c = -height * (2.0 * radius + height);
		float t = b > 0.0 ? c / (b + sqrt(d)) : sqrt(d) - b;
		float depth = textureLod(depth_buffer, SCREEN_UV, 0.0).r;
		float a = PROJECTION_MATRIX[2][2], e = PROJECTION_MATRIX[3][2];
		float ground = depth <= 0.0 ? 1e30 : (depth > a ? e / (depth + a) : 0.5 * e / depth) * ray_length;
		vec3 color;
		float cover;
		look_from_below(-height, up, direction, eye, t, ground, color, cover);
		// Not farther than one can see, so that the air behind it adds nothing.
		float at = min(min(t, ground * 0.998), 160.0);
		DEPTH = no_far_limit_depth(at / ray_length, PROJECTION_MATRIX);
		LIGHT_VERTEX = ray / ray_length * at;
		NORMAL = mat3(VIEW_MATRIX) * -direction;
		sunlit = vec3(0.0);
		under_lamps = vec3(0.0);
		ALBEDO = vec3(1.0);
		ALPHA = max(cover, 0.001);
		EMISSION = color;
	} else {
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
	float rough = mix(0.004, WAVES, hidden);
	float splash = 0.0;
	if (rain_surface.y > 0.0 && t < 650.0) {
		float rain = rain_surface.y * wet_exposure(eye + direction * t, t);
		// Fine impacts broaden highlights even when individual rings are subpixel.
		rough += 0.018 * rain;
		vec3 pole = to_body * normal;
		vec4 ring = rain_hit(rain_plane(where, pole), rain, pixel, t, 2.0);
		vec3 axis = abs(pole);
		vec3 ripple = axis.y >= max(axis.x, axis.z) ? vec3(ring.x, 0.0, ring.y) :
				(axis.x > axis.z ? vec3(0.0, ring.xy) : vec3(ring.xy, 0.0));
		ripple = ripple * to_body;
		slope += 0.45 * (ripple - normal * dot(ripple, normal));
		splash = 0.19 * ring.z + 0.60 * ring.w;
	}
	vec3 wave_normal = normalize(normal - slope);

	float foam_line = sin(deep * 5.0 + moment * 1.3 + 6.0 * noise_slope(where / 8.0, 511).x);
	float foam = smoothstep(1.1, 0.1, deep) * smoothstep(0.2, 0.9, foam_line * 0.5 + noise_slope(where / 0.5, 8191).x) * smoothstep(0.6, 0.05, pixel);

	vec3 from_sun, other;
	float cover;
	shade_water(normal, wave_normal, direction, deep, rough, max(foam, splash), from_sun, other, cover);
	// Writing DEPTH defers the hardware depth test. Skip the expensive cloud
	// projection where opaque land already hides the sea. Leave a margin at
	// the shoreline and let the usual per-sample depth test handle the edge.
	sunlit = from_sun;
	if (shadow_layer.x > 0.0 && t <= ground + max(0.25, 2.0 * pixel)) {
		sunlit *= cloud_light(normal, 0.0, pixel);
	}
	under_lamps = vec3(0.02, 0.03, 0.04);
	ALBEDO = vec3(1.0);
	ALPHA = max(cover, 0.001);
	EMISSION = other;
	}
}
