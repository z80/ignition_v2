// Integrate the visible segment of the unit box. Measure in nozzle radii;
// the front half-radius sits inside the dark bore. Shared by the spatial
// fallback and the post-atmosphere draw in flight.
vec3 jet_light(vec3 local_eye, vec3 ray, float start, float end_ray, float height,
		float strength, bool reheat, float moment, vec2 pixel) {
	vec3 size = vec3(3.2, height, 3.2);
	const int STEPS = 32;
	float stride = (end_ray - start) / float(STEPS);
	float t = start + stride * fract(52.9829189 * fract(dot(pixel, vec2(0.06711056, 0.00583715))));
	float flicker = 1.0 + 0.055 * sin(moment * 53.0) * sin(moment * 81.0);
	vec3 light = vec3(0.0);
	for (int i = 0; i < STEPS; i++, t += stride) {
		vec3 p = (local_eye + ray * t) * size;
		float down = 0.5 * height - p.y - 0.5;
		float u = max(down, 0.0) / (height - 0.5);
		float r = length(p.xz);
		float curl = sin(5.7 * down - moment * 39.0 + 4.0 * p.x) * sin(3.4 * down - moment * 27.0 + 5.0 * p.z);
		float width = (1.0 - 0.53 * u) * (1.0 + 0.16 * u * curl);
		float radial = r / width;
		float body = exp(-3.3 * radial * radial);
		float core = exp(-10.0 * radial * radial);
		// Opposing shock cones meet on the axis, with a slight breathing motion.
		float phase = down / (2.32 - 0.44 * u) + 0.018 * sin(moment * 17.0);
		float cell = abs(fract(phase) - 0.5) * 2.0;
		float diamond = max(0.0, 1.0 - cell - radial * 1.65);
		float shock = exp(-68.0 * pow(abs(radial - 0.52 * cell), 2.0)) * body;
		float fade = (1.0 - smoothstep(0.05, 1.0, u)) * smoothstep(-0.5, -0.15, down);
		vec3 gas = vec3(0.035, 0.24, 1.0) * body + vec3(0.18, 0.62, 1.0) * core;
		gas += vec3(0.54, 0.84, 1.0) * (diamond + 0.45 * shock) * (reheat ? 3.5 : 0.32);
		float ring = exp(-60.0 * (r - 0.79) * (r - 0.79) - 20.0 * down * down);
		gas += vec3(1.0, 0.31, 0.12) * ring * (reheat ? 3.2 : 1.65);
		light += gas * fade;
	}
	float energy = sqrt(strength) * flicker * (reheat ? 1.75 : 1.15);
	return min(vec3(18.0), light * length(ray * size) * stride * energy);
}
