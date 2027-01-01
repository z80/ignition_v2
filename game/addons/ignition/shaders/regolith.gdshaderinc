// Body-fixed stamp locations shared by the flight, distant and map meshes.
// xyz: unit direction. w: chord radius in body radii (+ deposit, - impact).
uniform vec4 dust_marks[8];

vec3 dust_surface(vec3 base, vec3 p, float steep, float grain, float exposed) {
	if (dust_marks[0].w == 0.0) {
		return base;
	}
	float patch = noise(p * 9.0) + 0.35 * (noise(p * 31.0) - 0.5);
	float dark = smoothstep(0.09, 0.22, steep) * smoothstep(0.56, 0.79, patch + grain * 0.2);
	vec3 result = base * (1.0 - 0.48 * dark);
	for (int i = 0; i < 8; ++i) {
		vec4 mark = dust_marks[i];
		if (mark.w == 0.0) {
			break;
		}
		vec3 offset = (p - mark.xyz) / abs(mark.w);
		float u = length(offset);
		if (u > 1.6) {
			continue;
		}
		if (mark.w > 0.0) {
			// An irregular edge of drifted fines, not a painted circular boundary.
			float cover = 1.0 - smoothstep(0.37, 1.18, u + 0.45 * (patch - 0.5) + 0.09 * grain);
			// Fines collect at the foot and on level shoulders. Broken faces show through.
			float face = smoothstep(0.02, 0.21, steep + 0.13 * grain + 0.13 * (patch - 0.5));
			float bare = exposed * (0.55 + 0.45 * face);
			cover *= 1.0 - bare;
			result *= 1.0 - 0.64 * bare * (1.0 - smoothstep(1.15, 1.6, u));
			result = mix(result, vec3(0.57, 0.48, 0.365) * (0.91 + 0.18 * patch + 0.15 * grain), 0.68 * cover);
		} else {
			// Correlate the slides along the fall line from rim to bed. Vary their
			// lengths and break the crown instead of outlining the whole crater.
			vec3 tangent = offset - mark.xyz * dot(offset, mark.xyz);
			vec3 across = tangent / max(length(tangent), 0.01);
			across += 0.075 * (noise(offset * 4.7) - 0.5);
			float fan = noise(across * 3.8 + offset * 0.95);
			float strands = noise(across * 17.0 + offset * 2.8);
			float slides = smoothstep(0.46, 0.78, 0.53 * fan + 0.47 * strands + 0.16 * grain);
			float toe = 0.79 - 0.40 * fan + 0.13 * (patch - 0.5);
			float band = smoothstep(toe - 0.16, toe + 0.09, u) * (1.0 - smoothstep(0.85, 1.08, u));
			float rim = smoothstep(0.76, 0.99, u) * (1.0 - smoothstep(1.0, 1.38, u));
			float fresh = band * (0.07 + 0.84 * slides) + rim * smoothstep(0.37, 0.77, patch) * 0.51;
			result = mix(result, vec3(0.73, 0.645, 0.515) * (0.9 + 0.18 * strands + 0.19 * grain), min(fresh, 0.94));
		}
	}
	return result;
}
