#include "doctest.h"

#include <algorithm>
#include <map>

#include "ign/wing.hpp"

using namespace ign;

namespace {

void check_closed(const WingMesh &wing) {
	std::map<std::pair<int, int>, int> edges;
	double volume = 0.0;
	for (const auto &face : wing.triangles) {
		for (int i = 0; i < 3; ++i) {
			REQUIRE(face[i] >= 0);
			REQUIRE(static_cast<size_t>(face[i]) < wing.points.size());
			++edges[{ face[i], face[(i + 1) % 3] }];
		}
		const Vec3 a = wing.points[face[0]], b = wing.points[face[1]], c = wing.points[face[2]];
		CHECK((b - a).cross(c - a).length() > 1e-10);
		volume += a.dot(b.cross(c)) / 6.0;
	}
	for (const auto &edge : edges) {
		CHECK(edge.second == 1);
		CHECK(edges.count({ edge.first.second, edge.first.first }) == 1);
	}
	CHECK(volume > 0.0);
}

TEST_CASE("aircraft: closed rectangular, tapered and pointed wings from the same sections") {
	for (double tip : { 2., 1., 0. }) {
		CAPTURE(tip);
		const double back = (tip - 2) / 2; // Straight trailing edge.
		const WingMesh wing = build_wing({ { 0, 0, 2 }, { 6, back, tip } });
		REQUIRE(wing.panels.size() == 1);
		const WingPanel &p = wing.panels.front();
		CHECK(p.area == doctest::Approx(3 * (2 + tip)));
		CHECK(wing.area == p.area);
		CHECK(p.center.x == doctest::Approx(4 * (1 + tip) / (2 + tip)));
		CHECK(p.center.y == doctest::Approx(back * p.center.x / 6));
		CHECK(p.normal.z == doctest::Approx(1.0));
		check_closed(wing);
	}
}

TEST_CASE("aircraft: mirror a swept, twisted and cambered wing with a break") {
	const std::vector<WingSection> sections = { { 0, 0, 2, 0.14, 0.08, 0.03 }, { 2, -1, 1.4, 0.10, 0.05, 0.02 }, { 5, -1.2, 0.8, 0.08, 0.01 } };
	const WingMesh right = build_wing(sections, 0.13), left = build_wing(sections, 0.13, true);
	check_closed(right);
	check_closed(left);
	REQUIRE(right.points.size() == left.points.size());
	REQUIRE(right.panels.size() == 2);
	REQUIRE(left.panels.size() == 2);
	CHECK(right.area == doctest::Approx(6.7));
	for (size_t i = 0; i < right.points.size(); ++i) {
		const Vec3 a = right.points[i], b = left.points[i];
		CHECK((b - Vec3(-a.x, a.y, a.z)).length() < 1e-10);
	}
	for (size_t i = 0; i < right.panels.size(); ++i) {
		const WingPanel &a = right.panels[i], &b = left.panels[i];
		CHECK(a.center.z > 0);
		CHECK(b.center.z == a.center.z);
		CHECK(a.normal.x < 0);
		CHECK(b.normal.x == -a.normal.x);
		CHECK(a.normal.y < 0);
		CHECK(b.normal.y == a.normal.y);
		CHECK(a.normal.length() == doctest::Approx(1));
	}
}

TEST_CASE("aircraft: section dimensions and invalid edits") {
	const WingMesh wing = build_wing({ { 0, 0, 2, 0.12 }, { 4, 0, 2, 0.12 } });
	double peak = 0;
	for (const Vec3 &p : wing.points) {
		peak = std::max(peak, p.z);
	}
	CHECK(peak == doctest::Approx(0.12));
	CHECK(build_wing({}).points.empty());
	CHECK(build_wing({ { 0, 0, 1 }, { 0, 0, 1 } }).points.empty());
	CHECK(build_wing({ { 0, 0, 1 }, { 1, 0, 0 }, { 2, 0, 1 } }).points.empty());
	CHECK(build_wing({ { 0, 0, 1 }, { 1, 0, -1 } }).points.empty());
	CHECK(build_wing({ { 0, 0, 1 }, { 1, 0, 1, 0 } }).points.empty());
	CHECK(build_wing({ { 0, 0, 1 }, { 1, NAN, 1 } }).points.empty());
}

TEST_CASE("aircraft: closed hinged skins, including mirrored delta tips") {
	for (double tip : { 2., 1., 0. }) {
		for (bool port : { false, true }) {
			const auto wing = build_wing({ { 0, 0, 2 }, { 4, -1, tip } }, 0.12, port);
			for (double depth : { 0.10, 0.25, 0.37, 0.45 }) {
				CAPTURE(tip);
				CAPTURE(port);
				CAPTURE(depth);
				const auto cut = cut_wing(wing, 0.2, 0.8, depth, port);
				check_closed(cut.fixed);
				check_closed(cut.moving);
				CHECK(cut.area == doctest::Approx(wing.area * 0.6 * depth));
				CHECK(cut.axis.length() == doctest::Approx(1));
				CHECK(cut.axis.cross(cut.center - cut.hinge).dot(wing.panels[0].normal) < 0);
			}
			CHECK(cut_wing(wing, 0.9, 0.7, 0.2, port).area == 0);
		}
	}
}

TEST_CASE("aircraft: thin swept profile keeps full thickness at mid chord and closes around a hinge") {
	const auto skin = build_wing({ { 0, 0, 3, 0.06, 0, 0, true }, { 4, -2.5, 1, 0.06, 0, 0, true } });
	check_closed(skin);
	CHECK(skin.points[6].z == doctest::Approx(0.09));
	CHECK(skin.points[3].z == doctest::Approx(skin.points[9].z));
	const auto cut = cut_wing(skin, 0.25, 0.94, 0.28, false);
	check_closed(cut.fixed);
	check_closed(cut.moving);
}

} // namespace
