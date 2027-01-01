// Shared by the atmospheric compositor and the surface shaders. Requires noise.gdshaderinc.
// Distances in km. Match the local light sample in world_view.cpp when changing the field.
// A 3D field sampled on a sphere has no seam at the date line or poles. Filter out
// fine detail when a pixel covers a large area, especially along the horizon.
vec3 cloud_bend(vec3 region) {
	return vec3(noise(region), noise(region.yzx + 8.0), noise(region.zxy - 2.0));
}

// Displace the centre of the sheet only. Keep all pattern lookups on the
// nominal sphere, including surface shadows. Match CloudLayer::offset_at.
float cloud_offset(vec3 point, float patch_km, float field_seed, vec2 relief, bool cirrus) {
	vec3 phase = random_way(ivec3(int(field_seed), 5, 11)) * 29.0;
	float broad = noise(point / relief.y + phase) - 0.5;
	vec3 p = point / patch_km + random_way(ivec3(int(field_seed), 3, 7)) * 41.0;
	if (cirrus) {
		p *= 0.53;
	} else {
		p += 4.0 * cloud_bend(p * 0.075);
		p.y *= 1.55;
	}
	float shape = 1.6 * broad + 0.65 * (noise(p) - 0.5);
	return relief.x * (2.0 * smoothstep(-0.68, 0.68, shape) - 1.0);
}

float cloud_field(vec3 point, float footprint, float patch_km, float field_seed) {
	vec3 p = point / patch_km + random_way(ivec3(int(field_seed), 3, 7)) * 41.0;
	vec3 region = p * 0.075;
	vec3 bend = cloud_bend(region);
	float field = 0.78 * (noise(region * 0.43 + bend) - 0.5);
	// Stretch patches along latitude bands, bending them into larger banks.
	p += 4.0 * bend;
	p.y *= 1.55;
	float weight = 0.69;
	float width = footprint / patch_km;
	for (int octave = 0; octave < 7; octave++) {
		if (width >= 1.2) {
			break;
		}
		field += weight * (1.0 - smoothstep(0.3, 1.2, width)) * (noise(p) - 0.5);
		p = p.yzx * 2.07 + vec3(2.7, 13.4, -3.1);
		width *= 2.07;
		weight *= 0.64;
	}
	return field;
}
