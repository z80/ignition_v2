shader_type spatial;
// Ground of a planet, built by IgnWorldView.
render_mode cull_back, depth_draw_always, ambient_light_disabled, specular_disabled, fog_disabled;

#include "planet_water.gdshaderinc"
#include "ground_materials.gdshaderinc"
#include "snow_crystals.gdshaderinc"
#include "wet_surface.gdshaderinc"
#include "regolith.gdshaderinc"

uniform vec3 ground_color : source_color = vec3(0.5);
uniform vec3 dry_color : source_color = vec3(0.5);
uniform vec3 rock_color : source_color = vec3(0.4);
uniform vec3 shore_color : source_color = vec3(0.6);
uniform vec3 snow_color : source_color = vec3(0.9);
// Which pictures: ground, dry, rock, shore; snow, scree. Numbers in ground_materials.gdshaderinc.
uniform vec4 pictures = vec4(0.0, 1.0, 6.0, 2.0);
uniform vec2 more_pictures = vec2(9.0, 8.0);
uniform bool sea = false;
uniform bool shaped = false;
// From high above, the water is drawn by this shader: the ground below it is raised to the surface.
uniform bool draws_water = false;
uniform float rock_height = 100000.0;
uniform float snow_height = 100000.0;
uniform vec2 ice_latitude = vec2(90.0); // North, south: degrees from the equator. 90 disables a cap.

// Broad cloud shadows vary slowly enough to interpolate over the terrain mesh.
varying float cloud_transmission;
varying float ground_height;
varying vec3 pattern; // Position that repeats every 4096 m.
varying vec3 place;
varying vec2 cave; // Exposed rock, shelter from daylight.
varying float burnt; // Black from an engine or an explosion, 0 to 1.
varying float lava; // Dark rock of a volcano, 0 to 1.
varying float field; // Near a village: a garden up to 0.2, a field above.
varying vec3 crops; // Coverage, continuous local row phase, coverage-weighted tone.
varying float path_or_tone; // Trodden earth, 0 to 1. In a field: 0 ripe grain, 0.5 green, 1 ploughed.

void vertex() {
	ground_height = UV.x;
	cave = CUSTOM0.xy;
	crops = CUSTOM1.xyz;
	burnt = 1.0 - COLOR.r;
	lava = 1.0 - COLOR.g;
	path_or_tone = 1.0 - COLOR.b;
	field = 1.0 - COLOR.a;
	pattern = VERTEX + vec3(UV.y, UV2.x, UV2.y);
	if (draws_water && ground_height < 0.0) {
		vec3 center = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz + origin_up * (radius + origin_height);
		VERTEX -= normalize(center) * mat3(MODEL_MATRIX) * ground_height;
	}
	place = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	cloud_transmission = 1.0;
	if (shadow_layer.x > 0.0) {
		vec3 radial = normalize(origin_up * (radius + origin_height) + place);
		float altitude = draws_water ? max(ground_height, 0.0) : ground_height;
		float span = 2.0 * length(place - CAMERA_POSITION_WORLD) / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
		cloud_transmission = cloud_light(radial, altitude, span);
	}
	POSITION = no_far_limit(PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)), PROJECTION_MATRIX);
}

void fragment() {
	vec3 up = normalize(origin_up * (radius + origin_height) + place);
	vec3 normal = normalize(mat3(INV_VIEW_MATRIX) * NORMAL);
	vec3 p = to_body * up;
	float steep = 1.0 - dot(normal, up);
	float distance_here = length(VERTEX);
	float pixel = distance_here * 2.0 / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);

	// Small forms that the mesh does not show, from 32 to 2 m; finer ones are in the pictures.
	vec3 bumps = vec3(0.0);
	float grain = 0.0, wavelength = 32.0, tall = 1.0;
	for (int i = 0; i < 5; i++) {
		float visible = clamp(0.35 * wavelength / pixel - 0.7, 0.0, 1.0);
		if (visible <= 0.0) {
			break;
		}
		vec4 n = noise_slope(pattern / wavelength, int(4096.0 / wavelength) - 1);
		bumps += visible * tall * n.yzw;
		grain += visible * tall * (n.x - 0.5);
		tall *= 0.8;
		wavelength *= 0.5;
	}
	grain /= 3.0;

	// Wide patches.
	float km = radius * 0.001;
	float wide = noise(p * km / 23.0 + seed) * 0.5 + noise(p * km / 6.1 + seed) * 0.3 +
			mix(0.5, noise(p * km / 1.3 + seed), clamp(500.0 / pixel - 0.7, 0.0, 1.0)) * 0.2;
	float close = 0.6 * mix(0.5, noise_slope(pattern / 256.0, 15).x, clamp(100.0 / pixel - 0.7, 0.0, 1.0)) +
			0.4 * mix(0.5, noise_slope(pattern / 64.0, 63).x, clamp(25.0 / pixel - 0.7, 0.0, 1.0));

	// How much of each material belongs here.
	float dry = smoothstep(0.36, 0.66, wide + 0.35 * (close - 0.5) + 0.4 * grain);
	float shore = sea ? 1.0 - smoothstep(6.0, 30.0, ground_height + 25.0 * (close - 0.5) + 10.0 * grain) : 0.0;
	float rock = smoothstep(0.16, 0.30, steep + 0.25 * grain + 0.1 * (close - 0.5));
	rock = max(rock, smoothstep(0.85, 1.1, (ground_height + 500.0 * (wide - 0.5) + 150.0 * (close - 0.5)) / rock_height));
	float flow = lava > 0.0 ? smoothstep(0.32, 0.68, lava + 0.30 * grain + 0.25 * (close - 0.5)) : 0.0;
	rock = max(rock, flow);
	// Small spots of one material reach into the other.
	float spots = (noise_slope(pattern / 0.5, 8191).x + 0.7 * noise_slope(pattern / 2.0, 2047).x - 0.85) * smoothstep(0.1, 0.02, pixel);
	float scree = 0.8 * smoothstep(0.06, 0.18, steep + 0.2 * grain + 0.1 * (close - 0.5) + 0.12 * spots);
	// What people have made of it.
	float path = path_or_tone * (1.0 - smoothstep(0.24, 0.4, field));
	float garden = smoothstep(0.02, 0.17, field + 0.06 * (close - 0.5));
	path = smoothstep(0.25, 0.75, path + 0.35 * grain + 0.15 * spots);
	float tilled = smoothstep(0.35, 0.65, field + 0.2 * grain + 0.1 * spots);
	float crop_tone = path_or_tone;
	if (crops.x > 0.0 && ground_height > 0.25) {
		crop_tone = crops.z / max(crops.x, 0.001);
		tilled = smoothstep(0.35, 0.65, crops.x + 0.10 * grain + 0.06 * spots) * (1.0 - path);
	}
	float earth = tilled * smoothstep(0.7, 0.8, crop_tone);
	float grain_field = tilled * smoothstep(0.3, 0.2, crop_tone);
	float green_field = max(tilled - earth - grain_field, 0.0);
	rock *= 1.0 - max(path, tilled);
	scree *= 1.0 - max(path, tilled);
	dry = mix(dry, grain_field > green_field ? 1.0 : 0.0, tilled);
	shore = max(shore * (1.0 - garden), max(path, earth));
	dry *= 1.0 - 0.45 * garden * (1.0 - tilled);
	float snow = smoothstep(0.9, 1.05, (ground_height + 900.0 * (wide - 0.5) + 200.0 * (close - 0.5)) / snow_height);
	float cap = p.y >= 0.0 ? ice_latitude.x : ice_latitude.y;
	if (cap < 90.0) {
		float margin = abs(p.y) + 0.09 * (wide - 0.5);
		snow = max(snow, smoothstep(sin(radians(cap - 2.0)), sin(radians(min(90.0, cap + 2.0))), margin));
	}
	if (sea) {
		snow = max(snow, smoothstep(0.80, 0.93, abs(p.y) + (wide - 0.5) * 0.3 * (1.0 - 0.9 * garden)) * smoothstep(-2.0, 2.0, ground_height));
	}
	snow *= smoothstep(0.42, 0.25, steep + 0.2 * grain);
	snow *= 1.0 - 0.8 * path * smoothstep(0.02, 0.15, field + path);

	rock = mix(rock, 1.0, cave.x);
	snow *= 1.0 - cave.x;
	float share[6];
	float rest = 1.0;
	share[4] = snow;
	rest -= snow;
	share[2] = rest * rock;
	rest *= 1.0 - rock;
	share[5] = rest * scree;
	rest *= 1.0 - scree;
	share[3] = rest * shore;
	rest *= 1.0 - shore;
	share[1] = rest * dry;
	share[0] = rest * (1.0 - dry);

	// The two strongest are drawn. Without the share of the third, nothing jumps when they change.
	int first = 0, second = 1;
	float third = 0.0;
	if (share[1] > share[0]) {
		first = 1;
		second = 0;
	}
	for (int i = 2; i < 6; i++) {
		if (share[i] > share[first]) {
			third = share[second];
			second = first;
			first = i;
		} else if (share[i] > share[second]) {
			third = share[second];
			second = i;
		} else {
			third = max(third, share[i]);
		}
	}
	float mixing = (share[second] - third) / max(share[first] + share[second] - 2.0 * third, 1e-4);

	vec3 trodden = mix(shore_color, mix(vec3(0.19, 0.125, 0.072), vec3(0.10, 0.06, 0.036), earth), max(path * 0.85, earth));
	vec3 colors[6] = { mix(ground_color, vec3(0.17, 0.30, 0.08), 0.8 * green_field), mix(dry_color, vec3(0.62, 0.45, 0.16), 0.85 * grain_field), rock_color * (0.8 + 0.4 * noise_slope(vec3(0.0, ground_height / 9.0, 0.0) + pattern / 128.0, 31).x),
		trodden, snow_color, rock_color };
	float layers[6] = { pictures.x, pictures.y, pictures.z, pictures.w, more_pictures.x, more_pictures.y };
	vec3 dx = dFdx(pattern), dy = dFdy(pattern), planet_normal = to_body * normal;
	Material m = read_material(layers[first], pattern, dx, dy, planet_normal, pixel);
	vec3 surface = colors[first] * m.color;
	float snow_visible = first == 4 ? 1.0 : 0.0;
	if (mixing > 0.17) {
		// The higher one covers the other: grass grows between the stones.
		Material other_one = read_material(layers[second], pattern, dx, dy, planet_normal, pixel);
		float soft = mix(0.5, 2.0, smoothstep(0.02, 0.5, pixel));
		float ha = m.height + 2.0 * (1.0 - mixing), hb = other_one.height + 2.0 * mixing;
		float border = max(ha, hb) - soft;
		float wa = max(ha - border, 0.0), wb = max(hb - border, 0.0);
		float t = wb / (wa + wb);
		t *= smoothstep(0.17, 0.25, mixing);
		surface = mix(surface, colors[second] * other_one.color, t);
		snow_visible = mix(snow_visible, second == 4 ? 1.0 : 0.0, t);
		m.height = mix(m.height, other_one.height, t);
		m.slope = mix(m.slope, other_one.slope, t);
	}
	surface *= (0.85 + 0.3 * close) * (1.0 + 0.4 * grain);
	surface = dust_surface(surface, p, steep, grain, cave.x);
	if (tilled > 0.0) {
		// Field-local coordinates keep furrows continuous across mesh tiles.
		float phase = crops.x > 0.0 ? crops.y : dot(pattern, vec3(1229.0, 614.0, 1638.0) / 4096.0);
		float rows = sin(TAU * phase) * smoothstep(0.9, 0.2, pixel);
		if (crops.x > 0.0) {
			float tramline = smoothstep(0.46, 0.495, abs(fract(phase / 9.0) - 0.5));
			surface *= 1.0 - 0.17 * tramline * tilled * smoothstep(2.0, 0.4, pixel);
		}
		surface *= 1.0 + rows * (0.30 * earth + 0.13 * grain_field + 0.18 * green_field);
	}
	// Basalt: nearly black, a little rusty in places.
	surface = mix(surface, dot(surface, vec3(0.3, 0.6, 0.1)) * mix(vec3(0.34, 0.33, 0.34), vec3(0.52, 0.36, 0.28), smoothstep(0.62, 0.85, wide + 0.4 * grain)), 0.92 * flow * (1.0 - snow));
	// Soot lies on top, thinner on the stones that stick out.
	surface = mix(surface, vec3(dot(surface, vec3(0.3, 0.6, 0.1))) * vec3(0.16, 0.145, 0.13), clamp(burnt * (1.25 - 0.5 * m.height) + 0.25 * burnt * grain, 0.0, 0.93));
	if (sea) {
		surface = mix(surface * vec3(0.45, 0.5, 0.5), surface, smoothstep(-0.5, 0.7, ground_height + grain)); // Wet.
	}
	float open = mix(0.6, 1.0, smoothstep(0.0, 0.6, m.height)); // Light that reaches the gaps.

	vec3 slope = (0.055 * bumps + m.slope) * to_body;
	slope -= normal * dot(slope, normal);
	vec3 slope_normal = normalize(normal - slope);

	// Water collects in the small depressions first. Keep snow, sheltered
	// cave surfaces and submerged sand out of the rain film.
	float gloss = 0.0;
	float splash = 0.0;
	if (rain_surface.x > 0.0 && distance_here < 650.0 && (!sea || ground_height >= 0.0)) {
		float exposed = wet_exposure(place, distance_here) * (1.0 - cave.y) * (1.0 - snow_visible);
		float film = rain_surface.x * exposed * smoothstep(0.08, 0.8, 1.0 - steep);
		float pool = 1.0 - smoothstep(0.1, 0.85, m.height + 0.3 * grain);
		gloss = film * (0.06 + 0.19 * pool + 0.58 * rock);
		surface *= 1.0 - film * (0.31 + 0.16 * shore + 0.08 * pool);
		slope_normal = normalize(mix(slope_normal, normal, 0.38 * gloss));
		vec4 hit = rain_hit(rain_plane(pattern, p), rain_surface.y * exposed, pixel, distance_here, 4.0);
		splash = (hit.w + 0.18 * hit.z) * (1.0 - steep);
	}
	float sun_up = dot(up, to_sun);
	vec3 arriving, from_sky;
	arriving_light(sun_up, ground_height, arriving, from_sky);
	// The reference sphere is not a horizon on an asteroid. Its artificial dip line
	// cuts straight through sunny facets. Use their actual normals and local shadows.
	if (shaped && air_thickness == 0.0) {
		arriving = vec3(1.0);
	}
	sunlit = surface * mix(1.0, open, 0.4) * arriving * strength * max(dot(slope_normal, to_sun), 0.0) * smoothstep(-0.05, 0.05, dot(normal, to_sun));
	// Add to direct light only: shadows, shelter and the setting sun mask the crystals too.
	if (snow_visible > 0.0 && pixel < 0.007 && sun_up > 0.0 && ground_height > 0.0) {
		float footprint = max(length(dx), length(dy));
		if (footprint < 0.007) {
			vec3 eye = mat3(INV_VIEW_MATRIX) * VIEW;
			vec3 halfway = to_body * normalize(to_sun + eye);
			float glint = snow_glint(pattern, halfway, footprint);
			float clean = snow_visible * (1.0 - path) * (1.0 - burnt);
			sunlit += arriving * strength * (6.0 * glint * clean * max(dot(normal, to_sun), 0.0));
		}
	}
	// Away from the ground by some centimetres, so it casts no stripes of shadow on itself.
	LIGHT_VERTEX = VERTEX + NORMAL * (0.02 + 0.004 * distance_here);
	vec3 other = surface * open * from_sky * strength * (0.55 + 0.45 * dot(slope_normal, up));
	if (gloss > 0.0 || splash > 0.0) {
		vec3 eye = mat3(INV_VIEW_MATRIX) * VIEW;
		float facing = clamp(dot(eye, slope_normal), 0.0, 1.0);
		float fresnel = 0.035 + 0.60 * pow(1.0 - facing, 5.0);
		float glint = pow(max(dot(normalize(to_sun + eye), slope_normal), 0.0), 90.0);
		sunlit += arriving * strength * max(sun_up, 0.0) * (gloss * glint * 1.75 + splash * 0.40);
		other += from_sky * strength * (gloss * fresnel + splash * 0.45);
	}
	if (draws_water && ground_height < 0.0) {
		vec3 direction = mat3(INV_VIEW_MATRIX) * normalize(VERTEX);
		float deep = -ground_height / mix(1.0, clamp(-dot(up, direction), 0.05, 1.0), 0.3);
		vec3 water_sun, water_other;
		float cover;
		shade_water(up, up, direction, deep, WAVES, 0.0, water_sun, water_other, cover);
		sunlit = mix(sunlit, water_sun, cover);
		other = mix(other, water_other, cover);
	}
	// A roof also blocks diffuse skylight (emission), not just the shadow map.
	sunlit *= cloud_transmission * (1.0 - smoothstep(0.55, 1.0, cave.y));
	other *= 1.0 - 0.998 * cave.y;
	under_lamps = surface;
	ALBEDO = vec3(1.0);
	float distant = distant_sunlight();
	EMISSION = other + distant * sunlit;
	sunlit *= 1.0 - distant;
}
