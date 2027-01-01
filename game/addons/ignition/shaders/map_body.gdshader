shader_type spatial;
// Star, planet or moon on the map. Never gets smaller on the screen than a few pixels.
render_mode unshaded, shadows_disabled, fog_disabled;

#include "no_far_limit.gdshaderinc"
#include "noise.gdshaderinc"
#include "regolith.gdshaderinc"

uniform vec3 color : source_color = vec3(0.7);
uniform bool shines = false;
uniform vec3 light_position;
uniform float smallest_radius = 3.0; // Pixels.
// Irregular bodies share an actual displaced mesh with the distant flight view.
uniform bool shaped = false;
uniform bool in_sky = false;
uniform vec3 to_sun = vec3(1.0, 0.0, 0.0);
uniform vec3 strength = vec3(1.0);

// Ground, painted by the same rules as terrain_surface.gdshader, but simpler.
uniform bool has_heights = false;
uniform sampler2D heights : filter_linear_mipmap, repeat_enable; // m, longitude and latitude.
uniform bool has_air = false;
uniform bool sea = false;
uniform float radius = 200000.0; // m
uniform float seed = 0.0;
uniform float rock_height = 100000.0;
uniform float snow_height = 100000.0;
uniform vec2 ice_latitude = vec2(90.0); // North, south: degrees from the equator. 90 disables a cap.
uniform vec3 sea_color : source_color = vec3(0.13, 0.27, 0.42);
uniform vec3 ground_color : source_color = vec3(0.5);
uniform vec3 dry_color : source_color = vec3(0.5);
uniform vec3 rock_color : source_color = vec3(0.4);
uniform vec3 shore_color : source_color = vec3(0.6);
uniform vec3 snow_color : source_color = vec3(0.9);

varying vec3 to_light;
varying vec3 outward;
varying vec3 on_body; // Direction in the axes of the body.
varying mat3 body_axes;
varying float enlarged; // 1: only a dot, day and night make no sense.

void vertex() {
	float drawn_radius = length(MODEL_MATRIX[0].xyz);
	vec3 center = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	// abs: the vertical axis of the projection is flipped with Vulkan.
	float pixels = drawn_radius * abs(PROJECTION_MATRIX[1][1]) * 0.5 * VIEWPORT_SIZE.y;
	if (PROJECTION_MATRIX[3][3] < 0.5) {
		pixels /= max(-center.z, 1e-6); // Not in the orthographic view of the editor.
	}
	VERTEX *= max(1.0, smallest_radius / max(pixels, 1e-6));
	enlarged = smoothstep(0.5, 1.0, smallest_radius / max(pixels, 1e-6));
	POSITION = no_far_limit(PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)), PROJECTION_MATRIX);
	on_body = shaped ? normalize(VERTEX) : NORMAL;
	body_axes = mat3(normalize(MODEL_MATRIX[0].xyz), normalize(MODEL_MATRIX[1].xyz), normalize(MODEL_MATRIX[2].xyz));
	outward = normalize(mat3(MODEL_MATRIX) * NORMAL);
	to_light = in_sky ? to_sun : light_position - MODEL_MATRIX[3].xyz;
}

float height_at(vec3 p, float lod) {
	return textureLod(heights, vec2(atan(-p.z, p.x) / TAU + 0.5, 0.5 - asin(clamp(p.y, -1.0, 1.0)) / PI), lod).r;
}

void fragment() {
	vec3 up = normalize(outward), sun = normalize(to_light);
	vec3 surface = color, normal = up;
	if (shaped) {
		float slope = 1.0 - dot(up, body_axes * normalize(on_body));
		surface = mix(ground_color, rock_color, smoothstep(0.06, 0.35, slope));
		surface = dust_surface(surface, normalize(on_body), slope, 0.0, 0.0);
		if (in_sky) {
			surface *= strength;
		}
	} else if (has_heights) {
		vec3 p = normalize(on_body);
		float wide_pixel = length(fwidth(p));
		float lod = log2(max(wide_pixel * 1024.0 / TAU, 1.0));
		float height = height_at(p, lod);
		float km = radius * 0.001;
		float wide = noise(p * km / 23.0 + seed) * 0.5 + noise(p * km / 6.1 + seed) * 0.3 + 0.1;
		float fine = noise(p * km / 1.3 + seed) - 0.5;
		// Slopes, much steeper than in reality, so that mountains are visible.
		vec3 east = normalize(cross(vec3(0.0, 1.0, 0.0), p) + vec3(1e-6)), north = cross(p, east);
		float step_ = max(TAU / 1024.0, wide_pixel);
		float to_east = height_at(normalize(p + east * step_), lod) - height_at(normalize(p - east * step_), lod);
		float to_north = height_at(normalize(p + north * step_), lod) - height_at(normalize(p - north * step_), lod);
		vec2 slope = vec2(to_east, to_north) / (2.0 * step_ * radius);
		surface = mix(ground_color, dry_color, smoothstep(0.36, 0.66, wide + 0.2 * fine));
		surface = mix(surface, rock_color, max(smoothstep(0.85, 1.1, (height + 500.0 * (wide - 0.5)) / rock_height), smoothstep(0.12, 0.3, length(slope))));
		float snow = smoothstep(0.9, 1.05, (height + 900.0 * (wide - 0.5)) / snow_height);
		float cap = p.y >= 0.0 ? ice_latitude.x : ice_latitude.y;
		if (cap < 90.0) {
			float margin = abs(p.y) + 0.09 * (wide - 0.5);
			snow = max(snow, smoothstep(sin(radians(cap - 2.0)), sin(radians(min(90.0, cap + 2.0))), margin));
		}
		if (sea) {
			surface = mix(shore_color, surface, smoothstep(10.0, 60.0, height + 60.0 * fine));
			snow = max(snow, smoothstep(0.80, 0.93, abs(p.y) + (wide - 0.5) * 0.3));
		}
		surface = mix(surface, snow_color, snow);
		if (sea && height < 0.0) {
			surface = mix(sea_color * 1.5, sea_color * 0.55, smoothstep(0.0, 900.0, -height));
			slope = vec2(0.0);
		}
		surface *= 1.0 + 0.25 * fine;
		normal = normalize(up - 5.0 * (body_axes * (east * slope.x + north * slope.y)));
	}
	float light = shines ? 1.0 : 0.05 + 0.95 * clamp(dot(normal, sun), 0.0, 1.0) * smoothstep(-0.05, 0.1, dot(up, sun));
	surface *= mix(light, 1.0, enlarged);
	if (has_air) {
		float edge = pow(1.0 - clamp(dot(normalize(mat3(VIEW_MATRIX) * up), VIEW), 0.0, 1.0), 3.0);
		surface = mix(surface, vec3(0.32, 0.55, 0.95) * light, 0.75 * edge * (1.0 - enlarged));
	}
	ALBEDO = surface;
}
