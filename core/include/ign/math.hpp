// Vectors, quaternions and matrices in double precision.
#pragma once

#include <array>
#include <cmath>

namespace ign {

constexpr double pi = 3.14159265358979323846;
constexpr double tau = 2.0 * pi;

struct Vec3 {
	double x = 0.0, y = 0.0, z = 0.0;

	constexpr Vec3() = default;
	constexpr Vec3(double x_, double y_, double z_) : x(x_), y(y_), z(z_) {}

	constexpr Vec3 operator+(const Vec3 &o) const { return { x + o.x, y + o.y, z + o.z }; }
	constexpr Vec3 operator-(const Vec3 &o) const { return { x - o.x, y - o.y, z - o.z }; }
	constexpr Vec3 operator-() const { return { -x, -y, -z }; }
	constexpr Vec3 operator*(double s) const { return { x * s, y * s, z * s }; }
	constexpr Vec3 operator/(double s) const { return { x / s, y / s, z / s }; }
	constexpr Vec3 &operator+=(const Vec3 &o) { return *this = *this + o; }
	constexpr Vec3 &operator-=(const Vec3 &o) { return *this = *this - o; }
	constexpr Vec3 &operator*=(double s) { return *this = *this * s; }

	constexpr double dot(const Vec3 &o) const { return x * o.x + y * o.y + z * o.z; }
	constexpr Vec3 cross(const Vec3 &o) const {
		return { y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x };
	}
	constexpr double length_squared() const { return dot(*this); }
	double length() const { return std::sqrt(length_squared()); }
	// Zero stays zero.
	Vec3 normalized() const {
		const double l = length();
		return l > 0.0 ? *this / l : Vec3();
	}
	// Any unit vector perpendicular to this one.
	Vec3 any_perpendicular() const {
		const Vec3 helper = std::abs(x) < 0.9 * length() ? Vec3(1, 0, 0) : Vec3(0, 1, 0);
		return cross(helper).normalized();
	}
};

constexpr Vec3 operator*(double s, const Vec3 &v) { return v * s; }

// Row-major 3x3 matrix.
struct Mat3 {
	std::array<Vec3, 3> row = { Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1) };

	static constexpr Mat3 zero() { return { { Vec3(), Vec3(), Vec3() } }; }
	static constexpr Mat3 diagonal(const Vec3 &d) { return { { Vec3(d.x, 0, 0), Vec3(0, d.y, 0), Vec3(0, 0, d.z) } }; }
	static constexpr Mat3 from_columns(const Vec3 &a, const Vec3 &b, const Vec3 &c) {
		return { { Vec3(a.x, b.x, c.x), Vec3(a.y, b.y, c.y), Vec3(a.z, b.z, c.z) } };
	}
	static constexpr Mat3 outer(const Vec3 &a, const Vec3 &b) { return { { b * a.x, b * a.y, b * a.z } }; }

	constexpr Vec3 column(int i) const {
		return i == 0 ? Vec3(row[0].x, row[1].x, row[2].x) : i == 1 ? Vec3(row[0].y, row[1].y, row[2].y) : Vec3(row[0].z, row[1].z, row[2].z);
	}
	constexpr Vec3 operator*(const Vec3 &v) const { return { row[0].dot(v), row[1].dot(v), row[2].dot(v) }; }
	constexpr Mat3 operator*(const Mat3 &o) const { return from_columns(*this * o.column(0), *this * o.column(1), *this * o.column(2)); }
	constexpr Mat3 operator+(const Mat3 &o) const { return { { row[0] + o.row[0], row[1] + o.row[1], row[2] + o.row[2] } }; }
	constexpr Mat3 operator-(const Mat3 &o) const { return { { row[0] - o.row[0], row[1] - o.row[1], row[2] - o.row[2] } }; }
	constexpr Mat3 operator*(double s) const { return { { row[0] * s, row[1] * s, row[2] * s } }; }
	constexpr Mat3 transposed() const { return from_columns(row[0], row[1], row[2]); }
	constexpr double determinant() const { return row[0].dot(row[1].cross(row[2])); }
	constexpr Mat3 inverse() const {
		const double d = 1.0 / determinant();
		return from_columns(row[1].cross(row[2]) * d, row[2].cross(row[0]) * d, row[0].cross(row[1]) * d);
	}
};

// Unit quaternion, scalar part first.
struct Quat {
	double w = 1.0, x = 0.0, y = 0.0, z = 0.0;

	constexpr Quat() = default;
	constexpr Quat(double w_, double x_, double y_, double z_) : w(w_), x(x_), y(y_), z(z_) {}

	static Quat from_axis_angle(const Vec3 &axis, double angle) {
		const Vec3 a = axis.normalized() * std::sin(angle * 0.5);
		return a.length_squared() > 0.0 ? Quat(std::cos(angle * 0.5), a.x, a.y, a.z) : Quat();
	}
	// Rotation by |v| radians around v. Exact, also for tiny rotations.
	static Quat from_rotation_vector(const Vec3 &v) {
		const double angle = v.length();
		const double s = angle > 1e-8 ? std::sin(angle * 0.5) / angle : 0.5;
		return Quat(std::cos(angle * 0.5), v.x * s, v.y * s, v.z * s).normalized();
	}
	static Quat from_matrix(const Mat3 &m);

	constexpr Vec3 vector() const { return { x, y, z }; }
	constexpr Quat conjugate() const { return { w, -x, -y, -z }; }
	constexpr Quat operator*(const Quat &o) const {
		return { w * o.w - x * o.x - y * o.y - z * o.z, w * o.x + x * o.w + y * o.z - z * o.y,
			w * o.y - x * o.z + y * o.w + z * o.x, w * o.z + x * o.y - y * o.x + z * o.w };
	}
	constexpr Vec3 operator*(const Vec3 &v) const {
		const Vec3 q = vector();
		const Vec3 t = 2.0 * q.cross(v);
		return v + w * t + q.cross(t);
	}
	Quat normalized() const {
		const double n = 1.0 / std::sqrt(w * w + x * x + y * y + z * z);
		return { w * n, x * n, y * n, z * n };
	}
	Mat3 matrix() const { return Mat3::from_columns(*this * Vec3(1, 0, 0), *this * Vec3(0, 1, 0), *this * Vec3(0, 0, 1)); }
	// Smallest rotation angle between two orientations.
	double angle_to(const Quat &o) const {
		const Quat d = conjugate() * o;
		return 2.0 * std::atan2(d.vector().length(), std::abs(d.w));
	}
};

// Eigenvalues and eigenvectors of a symmetric matrix.
struct Eigen3 {
	Vec3 values;
	Mat3 axes; // Columns, right-handed.
};
Eigen3 eigen_symmetric(const Mat3 &m);

} // namespace ign
