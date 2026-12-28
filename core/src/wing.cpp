#include "ign/wing.hpp"

namespace ign {

namespace {

constexpr int steps = 12; // From leading to trailing edge on each side.
using Ring = std::array<int, 2 * steps>;

bool valid(const WingSection &s) {
	return std::isfinite(s.span) && std::isfinite(s.forward) && std::isfinite(s.chord) && s.chord >= 0 &&
			s.thickness > 0 && s.thickness < 1 && std::abs(s.incidence) < pi / 2 && std::abs(s.camber) < 0.5;
}

} // namespace

WingMesh build_wing(const std::vector<WingSection> &sections, double dihedral, bool port) {
	if (sections.size() < 2 || sections.front().span != 0 || !(std::abs(dihedral) <= pi / 2)) {
		return {};
	}
	WingMesh mesh;
	const Quat tilt = Quat::from_axis_angle({ 0, 1, 0 }, -dihedral);
	const auto place = [&](Vec3 p) {
		p = tilt * p;
		if (port) {
			p.x = -p.x;
		}
		return p;
	};
	const auto triangle = [&](int a, int b, int c) {
		if (a != b && b != c && a != c) { // One vertex at a pointed tip and at either end of the chord.
			mesh.triangles.push_back(port ? std::array<int, 3>{ a, c, b } : std::array<int, 3>{ a, b, c });
		}
	};
	Ring previous{};
	for (size_t i = 0; i < sections.size(); ++i) {
		const WingSection &s = sections[i];
		if (!valid(s) || (s.chord == 0 && i + 1 != sections.size()) || (i && s.span <= sections[i - 1].span)) {
			return {};
		}
		const Vec3 center(s.span, s.forward, 0);
		const Quat pitch = Quat::from_axis_angle({ 1, 0, 0 }, s.incidence);
		Ring ring;
		if (s.chord == 0) {
			ring.fill(static_cast<int>(mesh.points.size()));
			mesh.points.push_back(place(center));
		} else {
			// A rounded nose and a sharp tail. The thickness peaks a quarter chord
			// behind the nose; the mean line is a parabola through both ends.
			for (int k = 0; k < 2 * steps; ++k) {
				const double t = pi * k / steps, u = std::cos(t), h = std::sin(t);
				const double z = s.camber * h * h + s.thickness * 2 / (3 * std::sqrt(3.0)) * h * (1 + u);
				ring[k] = static_cast<int>(mesh.points.size());
				mesh.points.push_back(place(center + pitch * Vec3(0, 0.5 * u * s.chord, z * s.chord)));
			}
		}
		if (i == 0 || i + 1 == sections.size()) {
			// Close across the thickness, not a fan: cambered sections can be concave.
			const auto cap = [&](int a, int b, int c) {
				if (i == 0) {
					triangle(a, c, b);
				} else {
					triangle(a, b, c);
				}
			};
			for (int k = 0; k < steps; ++k) {
				const int lower = ring[(2 * steps - k) % (2 * steps)], next = ring[2 * steps - k - 1];
				cap(ring[k], ring[k + 1], next);
				cap(ring[k], next, lower);
			}
		}
		if (i > 0) {
			for (int k = 0; k < 2 * steps; ++k) {
				const int next = (k + 1) % (2 * steps);
				triangle(previous[k], previous[next], ring[next]);
				triangle(previous[k], ring[next], ring[k]);
			}
			const WingSection &a = sections[i - 1];
			const double total = a.chord + s.chord;
			const double fraction = (a.chord + 2 * s.chord) / (3 * total);
			const Vec3 start(a.span, a.forward, 0);
			const double angle = a.incidence + fraction * (s.incidence - a.incidence);
			const double area = 0.5 * total * (s.span - a.span);
			mesh.panels.push_back({ place(start + (center - start) * fraction), place({ 0, -std::sin(angle), std::cos(angle) }), area });
			mesh.area += area;
		}
		previous = ring;
	}
	return mesh;
}

} // namespace ign
