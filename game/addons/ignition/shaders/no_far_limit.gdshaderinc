// Depth without a far limit. A star system does not fit between the near and far limit of any
// camera, neither in the game nor in the editor.
//
// Up to half the far limit, the depth is exactly the one of Godot's own materials, so both can be
// mixed. Beyond that it falls with 1 / distance and never reaches zero, the depth of the sky.
// Nearer things cover farther ones at every distance, from millimetres to Neptune.
vec4 no_far_limit(vec4 clip, mat4 projection) {
	if (projection[3][3] > 0.5) {
		clip.z = max(clip.z, 0.0); // Orthographic view of the editor.
	} else {
		clip.z = max(clip.z, 0.5 * projection[3][2]);
	}
	return clip;
}

// The same for shaders that write DEPTH. `ahead` is the distance along the view axis.
float no_far_limit_depth(float ahead, mat4 projection) {
	if (projection[3][3] > 0.5) {
		return max(projection[3][2] - projection[2][2] * ahead, 0.0);
	}
	return max(projection[3][2] - projection[2][2] * ahead, 0.5 * projection[3][2]) / ahead;
}
