#include "ign/math.hpp"

#include <utility>

namespace ign {

Quat Quat::from_matrix(const Mat3 &m) {
	const double xx = m.row[0].x, yy = m.row[1].y, zz = m.row[2].z;
	Quat q;
	if (xx + yy + zz > 0.0) {
		const double s = 2.0 * std::sqrt(1.0 + xx + yy + zz);
		q = { 0.25 * s, (m.row[2].y - m.row[1].z) / s, (m.row[0].z - m.row[2].x) / s, (m.row[1].x - m.row[0].y) / s };
	} else if (xx > yy && xx > zz) {
		const double s = 2.0 * std::sqrt(1.0 + xx - yy - zz);
		q = { (m.row[2].y - m.row[1].z) / s, 0.25 * s, (m.row[0].y + m.row[1].x) / s, (m.row[0].z + m.row[2].x) / s };
	} else if (yy > zz) {
		const double s = 2.0 * std::sqrt(1.0 + yy - xx - zz);
		q = { (m.row[0].z - m.row[2].x) / s, (m.row[0].y + m.row[1].x) / s, 0.25 * s, (m.row[1].z + m.row[2].y) / s };
	} else {
		const double s = 2.0 * std::sqrt(1.0 + zz - xx - yy);
		q = { (m.row[1].x - m.row[0].y) / s, (m.row[0].z + m.row[2].x) / s, (m.row[1].z + m.row[2].y) / s, 0.25 * s };
	}
	return q.normalized();
}

Eigen3 eigen_symmetric(const Mat3 &m) {
	// Jacobi rotations.
	double a[3][3] = { { m.row[0].x, m.row[0].y, m.row[0].z }, { m.row[1].x, m.row[1].y, m.row[1].z }, { m.row[2].x, m.row[2].y, m.row[2].z } };
	double v[3][3] = { { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 } };
	for (int sweep = 0; sweep < 50; ++sweep) {
		const double off = a[0][1] * a[0][1] + a[0][2] * a[0][2] + a[1][2] * a[1][2];
		const double diagonal = a[0][0] * a[0][0] + a[1][1] * a[1][1] + a[2][2] * a[2][2];
		if (off <= 1e-30 * diagonal) {
			break;
		}
		for (const auto &[p, q] : { std::pair(0, 1), std::pair(0, 2), std::pair(1, 2) }) {
			if (a[p][q] == 0.0) {
				continue;
			}
			const double theta = (a[q][q] - a[p][p]) / (2.0 * a[p][q]);
			const double t = (theta >= 0.0 ? 1.0 : -1.0) / (std::abs(theta) + std::sqrt(theta * theta + 1.0));
			const double c = 1.0 / std::sqrt(t * t + 1.0), s = t * c;
			for (int k = 0; k < 3; ++k) {
				const double akp = a[k][p], akq = a[k][q];
				a[k][p] = c * akp - s * akq;
				a[k][q] = s * akp + c * akq;
			}
			for (int k = 0; k < 3; ++k) {
				const double apk = a[p][k], aqk = a[q][k];
				a[p][k] = c * apk - s * aqk;
				a[q][k] = s * apk + c * aqk;
			}
			for (int k = 0; k < 3; ++k) {
				const double vkp = v[k][p], vkq = v[k][q];
				v[k][p] = c * vkp - s * vkq;
				v[k][q] = s * vkp + c * vkq;
			}
		}
	}
	const Vec3 e0(v[0][0], v[1][0], v[2][0]), e1(v[0][1], v[1][1], v[2][1]);
	return { { a[0][0], a[1][1], a[2][2] }, Mat3::from_columns(e0, e1, e0.cross(e1)) };
}

} // namespace ign
