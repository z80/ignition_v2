// Stars, planets and moons on fixed Kepler orbits.
#pragma once

#include <memory>
#include <string>
#include <vector>

#include "ign/kepler.hpp"

namespace ign {

class Terrain;

struct Body {
	std::string id; // Permanent name; saves refer to it.
	int parent = -1; // -1 for the central star.
	double mu = 0.0; // G*M of the body alone, m^3/s^2.
	double radius = 0.0; // m
	Elements orbit; // Around the parent, at time zero. Unused for the central star.
	double rotation_period = 0.0; // s; 0 = does not rotate, negative = backwards.
	Vec3 rotation_axis = Vec3(0, 1, 0);
	double rotation_at_epoch = 0.0; // rad
	// Optional rotating collision surface for non-spherical bodies. Does not change gravity.
	std::shared_ptr<const Terrain> surface;
};

// Positions of all bodies are known exactly for every time, in the past and in the future.
//
// Orbits describe the common centre of mass of a body *and its moons*, and each body is shifted
// from there by the pull of its moons, as in reality. That makes positions, velocities and
// accelerations agree with each other, so a vessel may use any body as its reference at any time
// without a jump.
class System {
public:
	// Bodies must be added after their parent. Returns the index, or -1 with a reason in error().
	int add(const Body &body);
	const std::string &error() const { return error_; }

	int size() const { return static_cast<int>(bodies_.size()); }
	const Body &body(int index) const { return bodies_.at(index); }
	int find(const std::string &id) const; // -1 if unknown.

	// Centre of a body relative to the centre of another one, without turning axes.
	Motion relative(int index, int origin, double time) const;
	// Orientation and spin of a body relative to the fixed axes.
	Quat orientation(int index, double time) const;
	Vec3 spin(int index) const;
	// Orbit of a body around its parent at a time, for drawing and for display.
	Elements orbit(int index, double time) const;
	double orbit_mu(int index) const; // G*(M + m) that belongs to this orbit.

	// Radius within which this body, and not its parent, is the best reference.
	double sphere_of_influence(int index) const;
	// Best reference for a point given relative to `origin`. `current` is kept until the point
	// is clearly outside, so that the result does not flicker at a border.
	int choose_reference(const Vec3 &position, int origin, double time, int current = -1) const;

	// Everything the propagator needs at one moment. Calculate it once and share it.
	struct Snapshot {
		double time = 0.0;
		std::vector<Vec3> position; // Relative to the centre of mass of the whole system.
		std::vector<Vec3> velocity;
		std::vector<Vec3> acceleration; // Of each body.
	};
	Snapshot snapshot(double time) const;

	// Pull of all bodies on a point near `reference`, minus the acceleration of the reference
	// itself. Without the reference's own pull if `own_pull` is false.
	Vec3 gravity(const Snapshot &snapshot, int reference, const Vec3 &position, bool own_pull = true) const;

private:
	Motion around_parent(int index, double time) const; // Centre of mass of the subsystem.
	Motion offset(int index, double time) const; // Body relative to that centre of mass.
	Motion up_to(int index, int ancestor, double time) const;

	std::vector<Body> bodies_;
	std::vector<std::vector<int>> children_;
	std::vector<double> total_mu_; // Body and everything below it.
	std::string error_;
};

} // namespace ign
