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
				const double half = s.biconvex ? 0.5 * h * std::abs(h) : 2 / (3 * std::sqrt(3.0)) * h * (1 + u);
				const double z = s.camber * h * h + s.thickness * half;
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

WingCut cut_wing(const WingMesh &wing, double start, double end, double depth, bool port) {
	WingCut out;
	if (wing.panels.size() != 1 || (wing.points.size() != 4 * steps && wing.points.size() != 2 * steps + 1) ||
			!(start > 0 && start < end && end < 1 && depth > 0 && depth < 1)) {
		return out;
	}
	// Reuse the generator's actual section vertices. Insert the hinge into the
	// upper and lower polylines; a delta's outer ring collapses to a single tip.
	const auto section = [&](double span, int k) {
		const int tip = wing.points.size() == 2 * steps + 1 ? 2 * steps : 2 * steps + k;
		return wing.points[k] * (1 - span) + wing.points[tip] * span;
	};
	const auto chord = [&](double span) { return section(span, 0) - section(span, steps); };
	const auto hinge = [&](double span) { return section(span, steps) + chord(span) * depth; };
	out.hinge = hinge(start);
	out.axis = (hinge(end) - out.hinge).normalized();
	if (out.axis.cross(chord(start)).dot(wing.panels[0].normal) < 0) {
		out.axis = -out.axis;
	}
	const double a = chord(start).length(), b = chord(end).length();
	const double mid = start + (end - start) * (a + 2 * b) / (3 * (a + b));
	out.center = section(mid, steps) + chord(mid) * (depth * 0.5);
	out.area = wing.area * (end - start) * depth * (a + b) / (chord(0).length() + chord(1).length());

	// Chord stations run nose to tail. The same hinge station belongs to both skins.
	std::vector<double> stations;
	const auto fraction = [](int k) { return 0.5 * (1 + std::cos(pi * k / steps)); };
	int seam = 0;
	for (int k = 0; k <= steps; ++k) {
		if (!seam && fraction(k) <= depth + 1e-9 && k > 0) {
			seam = static_cast<int>(stations.size());
			// Linear interpolation along the sampled skin, not the analytic profile.
			if (fraction(k) < depth - 1e-9) {
				stations.push_back(k - (depth - fraction(k)) / (fraction(k - 1) - fraction(k)));
			}
		}
		stations.push_back(k);
	}
	const int last = static_cast<int>(stations.size()) - 1;
	struct Pair { int top, bottom; };
	using Row = std::vector<Pair>;
	const auto row = [&](WingMesh &mesh, double span, int first = 0) {
		const auto add = [&](Vec3 point) {
			mesh.points.push_back(point);
			return static_cast<int>(mesh.points.size()) - 1;
		};
		const auto point = [&](double station, int side) {
			const int k = std::min(steps - 1, static_cast<int>(station));
			const int i = (2 * steps + side * k) % (2 * steps), j = (2 * steps + side * (k + 1)) % (2 * steps);
			return section(span, i) * (k + 1 - station) + section(span, j) * (station - k);
		};
		Row result(first);
		for (int k = first; k <= last; ++k) {
			const double station = stations[k];
			if (k > first && chord(span).length_squared() < 1e-16) {
				result.push_back(result.front());
				continue;
			}
			const int top = add(point(station, 1));
			result.push_back({ top, station == 0 || station == steps ? top : add(point(station, -1)) });
		}
		return result;
	};
	const auto quad = [&](WingMesh &mesh, int i, int j, int k, int l) {
		const auto face = [&](int x, int y, int z) {
			if (x != y && y != z && x != z) {
				mesh.triangles.push_back({ x, port ? z : y, port ? y : z });
			}
		};
		face(i, j, k);
		face(i, k, l);
	};
	const auto strip = [&](WingMesh &mesh, const Row &in, const Row &outer, int first, int stop) {
		for (int k = first; k < stop; ++k) {
			quad(mesh, in[k].top, in[k + 1].top, outer[k + 1].top, outer[k].top);
			quad(mesh, in[k].bottom, outer[k].bottom, outer[k + 1].bottom, in[k + 1].bottom);
		}
	};
	const auto cap = [&](WingMesh &mesh, const Row &r, int first, bool root) {
		for (int k = first; k < last; ++k) {
			const Pair p = r[k], q = r[k + 1];
			if (root) {
				quad(mesh, p.top, p.bottom, q.bottom, q.top);
			} else {
				quad(mesh, p.top, q.top, q.bottom, p.bottom);
			}
		}
	};
	WingMesh &fixed = out.fixed, &moving = out.moving;
	const Row root = row(fixed, 0), inner = row(fixed, start), outer = row(fixed, end), tip = row(fixed, 1);
	strip(fixed, root, inner, 0, last);
	strip(fixed, inner, outer, 0, seam);
	strip(fixed, outer, tip, 0, last);
	cap(fixed, root, 0, true);
	cap(fixed, inner, seam, false);
	cap(fixed, outer, seam, true);
	cap(fixed, tip, 0, false);
	quad(fixed, inner[seam].top, inner[seam].bottom, outer[seam].bottom, outer[seam].top);

	// Narrow spanwise clearance so the end caps do not share a depth buffer.
	const double gap = (end - start) * 0.002;
	const Row left = row(moving, start + gap, seam), right = row(moving, end - gap, seam);
	strip(moving, left, right, seam, last);
	cap(moving, left, seam, true);
	cap(moving, right, seam, false);
	quad(moving, left[seam].top, right[seam].top, right[seam].bottom, left[seam].bottom);
	fixed.area = wing.area - out.area;
	moving.area = out.area;
	return out;
}

} // namespace ign
