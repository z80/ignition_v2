// Depth without a far limit. A star system does not fit between the near and far limit of any
// camera, neither in the game nor in the editor. Everything that is drawn on the map uses this,
// so that nearer things still cover farther ones at every distance.
vec4 no_far_limit(vec4 clip, mat4 projection) {
	if (projection[3][3] > 0.5) {
		clip.z = max(clip.z, 0.0); // Orthographic view of the editor.
	} else {
		// Godot stores near / distance as depth. Without a far limit this is exact.
		clip.z = projection[3][2] / (1.0 + projection[2][2]);
	}
	return clip;
}
