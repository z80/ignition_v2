shader_type spatial;
// Birds, butterflies and dolphins, drawn in groups. Only the wings and the tail move, here and not in the mesh.
//
// UV.x: how much a point belongs to a wing. UV.y: how far back it is on a swimming body, 0 to 1.
// INSTANCE_CUSTOM: beat of the wings or the tail, rad; how strong it is; how far the wings are folded; free.
render_mode cull_disabled, specular_schlick_ggx;

uniform float elbow = 0.35; // m from the middle: from here on the wing follows later.
uniform float shine : hint_range(0.0, 1.0) = 0.1;

void vertex() {
	float beat = INSTANCE_CUSTOM.x, strong = INSTANCE_CUSTOM.y, folded = INSTANCE_CUSTOM.z;
	float reach = abs(VERTEX.x) * UV.x;
	float inner = min(reach, elbow), outer = reach - inner;
	float low = strong * sin(beat), high = strong * sin(beat - 0.8) * 1.15;
	VERTEX.y += inner * sin(low) + outer * sin(high);
	VERTEX.x -= sign(VERTEX.x) * (inner * (1.0 - cos(low)) + outer * (1.0 - cos(high)));
	// Folded, the wings lie along the body.
	VERTEX.x *= 1.0 - 0.86 * folded * UV.x;
	VERTEX.z += reach * 0.75 * folded;
	// A dolphin beats up and down, most at the end of its tail.
	VERTEX.y += UV.y * UV.y * strong * sin(beat);
}

void fragment() {
	ALBEDO = pow(COLOR.rgb, vec3(2.2));
	ROUGHNESS = 1.0 - 0.75 * shine;
	SPECULAR = 0.25 + 0.4 * shine;
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
}
