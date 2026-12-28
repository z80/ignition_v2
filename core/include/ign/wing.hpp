// Geometry shared by the wing patterns. Local +Y is forward, +Z up, +X starboard.
#pragma once

#include <array>
#include <vector>

#include "ign/math.hpp"

namespace ign {

struct WingSection {
	double span = 0.0; // Distance out along the untilted wing, m. First section at zero.
	double forward = 0.0; // Mid-chord along Y, m. Negative for sweep back.
	double chord = 1.0; // m. Only the last section can be a point.
	double thickness = 0.1; // Maximum thickness as a fraction of chord.
	double incidence = 0.0; // rad, leading edge up. Vary along the span for twist.
	double camber = 0.0; // Rise of the mean line at mid-chord, as a fraction of chord.
	bool biconvex = false; // Thin symmetric lens with a sharp leading edge.
};

struct WingPanel {
	Vec3 center, normal; // Planform centroid and mean chord normal, not the centre of pressure.
	double area = 0.0; // m² in the wing plane, before projecting onto the horizontal.
};

struct WingMesh {
	std::vector<Vec3> points;
	std::vector<std::array<int, 3>> triangles; // Counter-clockwise from outside.
	std::vector<WingPanel> panels; // One for each consecutive pair of sections.
	double area = 0.0;
};

// One closed wing, rooted at the origin. Positive dihedral raises either tip.
// Empty for invalid sections. Mirroring preserves outward winding and positive incidence.
WingMesh build_wing(const std::vector<WingSection> &sections, double dihedral = 0.0, bool port = false);

struct WingCut {
	WingMesh fixed, moving;
	Vec3 hinge, axis; // Positive rotation moves the trailing edge away from the panel normal.
	Vec3 center;
	double area = 0.0;
};

// One straight hinged surface on a two-station wing. Start/end are span
// fractions; depth is measured from the trailing edge as a chord fraction.
WingCut cut_wing(const WingMesh &wing, double start, double end, double depth, bool port);

} // namespace ign
