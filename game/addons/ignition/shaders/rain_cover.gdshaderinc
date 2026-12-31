// The roof texture holds the highest solid surface in each local vertical
// column. Heights are in a small tangent frame, not absolute planet coordinates.
uniform sampler2D roof_map : filter_nearest, repeat_disable;
uniform mat4 to_roof;
uniform bool has_roof_map = false;

float rain_exposure(vec3 world_point, float allowance) {
	if (!has_roof_map) {
		return 1.0;
	}
	vec3 local = (to_roof * vec4(world_point, 1.0)).xyz;
	vec2 uv = local.xz / 33.0 + 0.5;
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThanEqual(uv, vec2(1.0)))) {
		return 1.0;
	}
	float above = textureLod(roof_map, uv, 0.0).r - local.y;
	return 1.0 - smoothstep(allowance, allowance + 0.16, above);
}
