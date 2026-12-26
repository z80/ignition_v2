#include "ign/noise.hpp"

#if defined(_M_X64) || defined(__SSE4_1__)
#define IGN_SSE
#include <smmintrin.h>
#endif

namespace ign {

namespace {

inline float gradient(uint32_t h, float x, float y, float z) {
	// The twelve directions to the edges of a cube.
	const uint32_t k = (h >> 8) & 15u;
	const float u = k < 8 ? x : y;
	const float v = k < 4 ? y : (k == 12 || k == 14 ? x : z);
	return ((k & 1) ? -u : u) + ((k & 2) ? -v : v);
}

inline float fade(float t) { return t * t * t * (t * (t * 6.0f - 15.0f) + 10.0f); }
inline float mix(float a, float b, float t) { return a + (b - a) * t; }

} // namespace

double noise(const Vec3 &p, uint32_t seed) {
	const double fx = std::floor(p.x), fy = std::floor(p.y), fz = std::floor(p.z);
	const int32_t ix = static_cast<int32_t>(fx), iy = static_cast<int32_t>(fy), iz = static_cast<int32_t>(fz);
	const float x = static_cast<float>(p.x - fx), y = static_cast<float>(p.y - fy), z = static_cast<float>(p.z - fz);
	const float u = fade(x), v = fade(y), w = fade(z);
	const auto corner = [&](int dx, int dy, int dz) {
		return gradient(hash3(ix + dx, iy + dy, iz + dz, seed), x - dx, y - dy, z - dz);
	};
	const float low = mix(mix(corner(0, 0, 0), corner(0, 0, 1), w), mix(corner(0, 1, 0), corner(0, 1, 1), w), v);
	const float high = mix(mix(corner(1, 0, 0), corner(1, 0, 1), w), mix(corner(1, 1, 0), corner(1, 1, 1), w), v);
	return mix(low, high, u);
}

#ifdef IGN_SSE
namespace {

inline __m128i hash_step(__m128i h, __m128i value, int shift, uint32_t factor) {
	if (shift > 0) {
		h = _mm_xor_si128(h, _mm_srli_epi32(h, shift));
	}
	return _mm_mullo_epi32(_mm_xor_si128(h, value), _mm_set1_epi32(static_cast<int>(factor)));
}

inline __m128 gradient4(__m128i h, __m128 x, __m128 y, __m128 z) {
	const __m128i k = _mm_and_si128(_mm_srli_epi32(h, 8), _mm_set1_epi32(15));
	const __m128 below8 = _mm_castsi128_ps(_mm_cmplt_epi32(k, _mm_set1_epi32(8)));
	const __m128 below4 = _mm_castsi128_ps(_mm_cmplt_epi32(k, _mm_set1_epi32(4)));
	const __m128 is12or14 = _mm_castsi128_ps(_mm_cmpeq_epi32(_mm_and_si128(k, _mm_set1_epi32(13)), _mm_set1_epi32(12)));
	const __m128 u = _mm_blendv_ps(y, x, below8);
	const __m128 v = _mm_blendv_ps(_mm_blendv_ps(z, x, is12or14), y, below4);
	const __m128 su = _mm_castsi128_ps(_mm_slli_epi32(k, 31));
	const __m128 sv = _mm_castsi128_ps(_mm_slli_epi32(_mm_srli_epi32(k, 1), 31));
	return _mm_add_ps(_mm_xor_ps(u, su), _mm_xor_ps(v, sv));
}

inline __m128 fade4(__m128 t) {
	const __m128 inner = _mm_add_ps(_mm_mul_ps(t, _mm_sub_ps(_mm_mul_ps(t, _mm_set1_ps(6.0f)), _mm_set1_ps(15.0f))), _mm_set1_ps(10.0f));
	return _mm_mul_ps(_mm_mul_ps(_mm_mul_ps(t, t), t), inner);
}
inline __m128 mix4(__m128 a, __m128 b, __m128 t) { return _mm_add_ps(a, _mm_mul_ps(_mm_sub_ps(b, a), t)); }

inline int32_t split(double v, float &rest) {
	int32_t i = static_cast<int32_t>(v);
	i -= v < i;
	rest = static_cast<float>(v - i);
	return i;
}

} // namespace

void noise4(const Vec3 *p, const uint32_t *seed, float *out) {
	alignas(16) int32_t cx[4], cy[4], cz[4];
	alignas(16) float rx[4], ry[4], rz[4];
	for (int i = 0; i < 4; ++i) {
		cx[i] = split(p[i].x, rx[i]);
		cy[i] = split(p[i].y, ry[i]);
		cz[i] = split(p[i].z, rz[i]);
	}
	const __m128i one = _mm_set1_epi32(1);
	const __m128i s = _mm_add_epi32(_mm_loadu_si128(reinterpret_cast<const __m128i *>(seed)), _mm_set1_epi32(static_cast<int>(0x9e3779b9u)));
	const __m128i iy = _mm_load_si128(reinterpret_cast<const __m128i *>(cy)), iz = _mm_load_si128(reinterpret_cast<const __m128i *>(cz));
	__m128i ix = _mm_load_si128(reinterpret_cast<const __m128i *>(cx));
	const __m128 x = _mm_load_ps(rx), y = _mm_load_ps(ry), z = _mm_load_ps(rz), minus = _mm_set1_ps(-1.0f);
	const __m128 u = fade4(x), v = fade4(y), w = fade4(z);
	__m128 side[2];
	for (int dx = 0; dx < 2; ++dx) {
		const __m128 px = dx ? _mm_add_ps(x, minus) : x;
		const __m128i hx = hash_step(s, dx ? _mm_add_epi32(ix, one) : ix, 0, 0x85ebca6bu);
		__m128 row[2];
		for (int dy = 0; dy < 2; ++dy) {
			const __m128 py = dy ? _mm_add_ps(y, minus) : y;
			const __m128i hy = hash_step(hx, dy ? _mm_add_epi32(iy, one) : iy, 15, 0xc2b2ae35u);
			__m128 end[2];
			for (int dz = 0; dz < 2; ++dz) {
				__m128i h = hash_step(hy, dz ? _mm_add_epi32(iz, one) : iz, 14, 0x27d4eb2fu);
				h = _mm_xor_si128(h, _mm_srli_epi32(h, 15));
				h = _mm_mullo_epi32(h, _mm_set1_epi32(0x2c1b3c6d));
				h = _mm_xor_si128(h, _mm_srli_epi32(h, 13));
				end[dz] = gradient4(h, px, py, dz ? _mm_add_ps(z, minus) : z);
			}
			row[dy] = mix4(end[0], end[1], w);
		}
		side[dx] = mix4(row[0], row[1], v);
	}
	_mm_storeu_ps(out, mix4(side[0], side[1], u));
}
#else
void noise4(const Vec3 *p, const uint32_t *seed, float *out) {
	for (int i = 0; i < 4; ++i) {
		out[i] = static_cast<float>(noise(p[i], seed[i]));
	}
}
#endif

} // namespace ign
