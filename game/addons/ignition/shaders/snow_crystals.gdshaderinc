// A small reflecting facet in a jittered cell. Use surface coordinates, not screen
// coordinates or time, so the same grains catch the sun when the eye returns.
// Requires random_way from noise.gdshaderinc. The terrain pattern repeats at 4096 m.
float snow_glint(vec3 location, vec3 half_direction, float pixel) {
	vec3 grid = location * 128.0;
	ivec3 cell = ivec3(floor(grid)) & ivec3(524287);
	vec3 offset = fract(grid) - 0.5 - 0.20 * random_way(cell);
	vec3 facet = normalize(random_way(cell + ivec3(17, 73, 151)));
	float alignment = abs(dot(facet, half_direction));
	float flash = smoothstep(0.927, 0.998, alignment);
	// Soften the footprint as it approaches one pixel, then fade it out.
	float width = max(0.21, 128.0 * pixel);
	float spot = 1.0 - smoothstep(0.0, width * width, dot(offset, offset));
	return spot * flash * (0.21 / width) * (1.0 - smoothstep(0.003, 0.007, pixel));
}
