// Noise. Integers, so that neighbouring cells agree exactly. (Jarzynski and Olano, 2020)
vec3 random_way(ivec3 p) {
	uvec3 v = uvec3(p) * 1664525u + 1013904223u;
	v.x += v.y * v.z;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	v ^= v >> 16u;
	v.x += v.y * v.z;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	return vec3(v >> 8u) / 8388608.0 - 1.0;
}

// Value from 0 to 1 and its slope. `last`: repeats after this many cells, a power of two, minus 1.
// Gradient noise with derivative after Inigo Quilez.
vec4 noise_slope(vec3 p, int last) {
	ivec3 i = ivec3(floor(p));
	vec3 f = p - vec3(i);
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0), du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
	ivec3 a = i & ivec3(last), b = (i + ivec3(1)) & ivec3(last);
	vec3 ga = random_way(a), gb = random_way(ivec3(b.x, a.yz)), gc = random_way(ivec3(a.x, b.y, a.z)), gd = random_way(ivec3(b.xy, a.z));
	vec3 ge = random_way(ivec3(a.xy, b.z)), gf = random_way(ivec3(b.x, a.y, b.z)), gg = random_way(ivec3(a.x, b.yz)), gh = random_way(b);
	float va = dot(ga, f), vb = dot(gb, f - vec3(1, 0, 0)), vc = dot(gc, f - vec3(0, 1, 0)), vd = dot(gd, f - vec3(1, 1, 0));
	float ve = dot(ge, f - vec3(0, 0, 1)), vf = dot(gf, f - vec3(1, 0, 1)), vg = dot(gg, f - vec3(0, 1, 1)), vh = dot(gh, f - vec3(1, 1, 1));
	float k4 = va - vb - vc + vd, k5 = va - vc - ve + vg, k6 = va - vb - ve + vf, k7 = -va + vb + vc - vd + ve - vf - vg + vh;
	float value = va + u.x * (vb - va) + u.y * (vc - va) + u.z * (ve - va) + u.x * u.y * k4 + u.y * u.z * k5 + u.z * u.x * k6 + u.x * u.y * u.z * k7;
	vec3 slope = ga + u.x * (gb - ga) + u.y * (gc - ga) + u.z * (ge - ga) + u.x * u.y * (ga - gb - gc + gd) + u.y * u.z * (ga - gc - ge + gg) +
			u.z * u.x * (ga - gb - ge + gf) + u.x * u.y * u.z * (-ga + gb + gc - gd + ge - gf - gg + gh) +
			du * (vec3(vb, vc, ve) - va + u.yzx * vec3(k4, k5, k6) + u.zxy * vec3(k6, k4, k5) + u.yzx * u.zxy * k7);
	return vec4(clamp(0.5 + 0.8 * value, 0.0, 1.0), 0.8 * slope);
}

float noise(vec3 p) {
	return noise_slope(p, -1).x;
}
