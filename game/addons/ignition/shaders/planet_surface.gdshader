shader_type spatial;
// Surface of a planet as an exact sphere, from standing on it to a dot in the sky.
// Provisional: the pattern of land and sea will be replaced by real terrain.
render_mode cull_front, depth_draw_always, ambient_light_disabled, specular_disabled, fog_disabled;

#include "no_far_limit.gdshaderinc"
#include "air.gdshaderinc"

// The origin of the world as seen from the planet. Calculated in double precision.
uniform vec3 origin_up = vec3(0.0, 1.0, 0.0);
uniform float origin_height = 0.0; // m
uniform float radius = 200000.0; // m
uniform mat3 to_body;
uniform vec3 to_sun = vec3(0.0, 1.0, 0.0);
uniform vec3 strength = vec3(1.0); // Sunlight; 1 lights a white surface to 1.
uniform bool shines = false;

uniform vec3 color : source_color = vec3(0.5);
uniform vec3 sea_color : source_color = vec3(0.02, 0.07, 0.16);
uniform float sea_share : hint_range(0.0, 1.0) = 0.0;
uniform float seed = 0.0;

// Air. Without air, `air_thickness` is 0.
uniform float air_thickness = 0.0; // km
uniform sampler2D sunlight : filter_linear, repeat_disable;
uniform sampler2D skylight : filter_linear, repeat_disable;

varying flat float dot_light; // Above 0: only a dot on the screen, with this brightness.
varying vec3 sunlit;

const float SMALLEST = 0.9; // Pixels.
const float WAVES = 0.022; // How steep the waves of the sea are: mean square of the slope.

void vertex() {
	float size = length(MODEL_MATRIX[0].xyz);
	vec3 center = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float pixels = radius * abs(PROJECTION_MATRIX[1][1]) * 0.5 * VIEWPORT_SIZE.y / max(length(center), 1.0);
	dot_light = 0.0;
	if (pixels < SMALLEST) {
		VERTEX *= SMALLEST / pixels;
		// Fades with the size, but the planets stay visible as stars.
		dot_light = max(pow(pixels / SMALLEST, 0.7), 0.08);
	}
	POSITION = no_far_limit(PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)), PROJECTION_MATRIX);
}

// Integers, so that neighbouring cells agree exactly. (Jarzynski and Olano, 2020)
float random(vec3 p) {
	uvec3 v = uvec3(ivec3(p)) * 1664525u + 1013904223u;
	v.x += v.y * v.z;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	v ^= v >> 16u;
	v.x += v.y * v.z;
	return float(v.x >> 8u) / 16777216.0;
}

float noise(vec3 p) {
	vec3 i = floor(p), f = fract(p);
	f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	return mix(mix(mix(random(i), random(i + vec3(1, 0, 0)), f.x), mix(random(i + vec3(0, 1, 0)), random(i + vec3(1, 1, 0)), f.x), f.y),
			mix(mix(random(i + vec3(0, 0, 1)), random(i + vec3(1, 0, 1)), f.x), mix(random(i + vec3(0, 1, 1)), random(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

// Sum of ever finer noise, down to the size of a pixel. `finest` is that size on a unit sphere.
float relief(vec3 p, float finest) {
	float sum = 0.0, weight = 0.5, wave = 1.6;
	for (int i = 0; i < 15; i++) {
		float visible = clamp(0.7 - wave * finest * 1.4, 0.0, 0.5) * 2.0;
		if (visible <= 0.0) {
			sum += weight; // Average of all finer noise.
			break;
		}
		sum += weight * mix(0.5, noise(p * wave + seed + float(i) * 7.31), visible);
		weight *= 0.52;
		wave *= 2.03;
	}
	return sum / 1.02;
}

void fragment() {
	// Line of sight.
	vec2 ndc = SCREEN_UV * 2.0 - 1.0;
	vec3 ray = vec3((ndc.x + PROJECTION_MATRIX[2][0]) / PROJECTION_MATRIX[0][0], (1.0 - 2.0 * SCREEN_UV.y) / abs(PROJECTION_MATRIX[1][1]), -1.0);
	float ray_length = length(ray);
	vec3 direction = mat3(INV_VIEW_MATRIX) * (ray / ray_length);

	// Height and vertical of the camera, without loss of digits.
	vec3 eye = CAMERA_POSITION_WORLD;
	float r0 = radius + origin_height;
	float change = origin_height * (2.0 * radius + origin_height) + 2.0 * r0 * dot(origin_up, eye) + dot(eye, eye);
	vec3 up = normalize(origin_up * r0 + eye);
	float r = sqrt(radius * radius + change);
	float height = change / (r + radius);

	if (dot_light > 0.0) {
		DEPTH = no_far_limit_depth(height / ray_length, PROJECTION_MATRIX);
		vec3 lit = shines ? color * 300.0 : max(color, vec3(0.15)) * strength * (0.5 + 0.5 * dot(up, to_sun));
		ALBEDO = vec3(0.0);
		EMISSION = lit * dot_light;
	} else {
		float b = r * dot(up, direction);
		float d = b * b - height * (2.0 * radius + height);
		if (b >= 0.0 || d < 0.0) {
			discard;
		}
		float t = height * (2.0 * radius + height) / (sqrt(d) - b);
		DEPTH = no_far_limit_depth(t / ray_length, PROJECTION_MATRIX);
		vec3 normal = normalize(up * r + direction * t);
		LIGHT_VERTEX = ray / ray_length * t; // Where shadows fall.
		NORMAL = mat3(VIEW_MATRIX) * normal;

		if (shines) {
			float edge = clamp(-dot(normal, direction), 0.0, 1.0);
			ALBEDO = vec3(0.0);
			EMISSION = color * 300.0 * (0.4 + 0.6 * sqrt(edge));
		} else {
			vec3 p = to_body * normal;
			float facing = max(-dot(normal, direction), 0.02);
			float pixel = t * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y) / radius;
			float finest = pixel / sqrt(facing);
			float value = relief(p, finest);
			float level = mix(0.18, 0.80, sea_share);
			bool sea = sea_share > 0.0 && value < level;
			float land = clamp((value - level) / 0.25, 0.0, 1.0);

			// Rock and dust are darker and greyer than the colour on the map.
			vec3 surface = mix(vec3(dot(color, vec3(0.3, 0.6, 0.1))), color, 0.65) * 0.4 * mix(0.6, 1.3, smoothstep(0.3, 0.75, value));
			vec3 slope_normal = normal;
			if (!sea) {
				// Relief: compare the height with places beside it.
				float reach = max(finest * 1.5, 2e-5);
				vec3 east = normalize(cross(vec3(0.0, 1.0, 0.001), p)), north = cross(p, east);
				float de = (relief(normalize(p + east * reach), finest) - value) / reach;
				float dn = (relief(normalize(p + north * reach), finest) - value) / reach;
				vec3 tilt = (east * de + north * dn) * 0.028;
				slope_normal = normalize(normal - tilt * to_body / (1.0 + 0.35 * length(tilt)));
			}
			if (sea_share > 0.0) {
				float dry = relief(p * 1.7 + 11.0, finest);
				float cold = smoothstep(0.80, 0.93, abs(p.y) + (value - 0.5) * 0.35);
				vec3 grass = mix(vec3(0.05, 0.13, 0.015), vec3(0.15, 0.19, 0.04), dry);
				vec3 sand = vec3(0.35, 0.27, 0.15);
				surface = mix(grass, sand, smoothstep(0.50, 0.62, dry));
				surface = mix(sand, surface, smoothstep(0.0, 0.05, land));
				surface = mix(surface, vec3(0.22, 0.19, 0.16), smoothstep(0.35, 0.6, land));
				surface = mix(surface, vec3(0.80, 0.83, 0.87), max(cold, smoothstep(0.72, 0.85, land)));
				if (sea) {
					surface = mix(sea_color, sea_color * 2.2 + vec3(0.0, 0.03, 0.03), smoothstep(0.06, 0.0, level - value));
					surface = mix(surface, vec3(0.70, 0.76, 0.82), cold);
				}
			}

			float sun_up = dot(normal, to_sun);
			vec3 arriving = vec3(smoothstep(-0.003, 0.003, sun_up));
			vec3 from_sky = vec3(0.0);
			if (air_thickness > 0.0) {
				Air air;
				air.radius = radius * 0.001;
				air.thickness = air_thickness;
				arriving = air_sunlight(air, sunlight, 0.0, sun_up);
				from_sky = textureLod(skylight, vec2(sun_up * 0.5 + 0.5, 0.5), 0.0).rgb;
			}
			float lambert = max(dot(slope_normal, to_sun), 0.0);
			sunlit = surface * arriving * lambert * strength;
			vec3 ambient = surface * from_sky * strength;
			if (sea) {
				// Mirror of the sun on the waves (Cox and Munk, 1954), and of the sky at a low angle.
				vec3 half_way = normalize(to_sun - direction);
				float up_half = max(dot(normal, half_way), 0.01);
				float up_eye = clamp(-dot(normal, direction), 0.0, 1.0);
				float slope = (1.0 - up_half * up_half) / (up_half * up_half);
				float waves = exp(-slope / WAVES) / (WAVES * up_half * up_half * up_half * up_half);
				float mirror_sun = 0.02 + 0.98 * pow(1.0 - clamp(-dot(half_way, direction), 0.0, 1.0), 5.0);
				sunlit += arriving * strength * min(waves * mirror_sun / (4.0 * max(up_eye, 0.05)), 40.0) * smoothstep(0.0, 0.02, sun_up);
				float mirror = 0.02 + 0.98 * pow(1.0 - up_eye, 5.0) / (1.0 + 20.0 * WAVES);
				ambient = mix(ambient, from_sky * strength, mirror * 0.8);
			}
			ALBEDO = vec3(1.0);
			EMISSION = ambient;
		}
	}
}

void light() {
	// Only the shadows are taken from Godot; strength and colour differ from place to place.
	if (LIGHT_IS_DIRECTIONAL) {
		DIFFUSE_LIGHT += sunlit * ATTENUATION;
	}
}
