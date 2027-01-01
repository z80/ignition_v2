// Same camera, drifting layer transforms and sample positions in the two passes.
// Map a current view-space sample into the view that last evaluated its parity.
struct PhasePose {
	vec4 x;
	vec4 y;
	vec4 z;
	vec4 up_height;
	vec4 projection;
	vec4 info; // Local eye offset, identical pose flag, reserved, reserved.
};
struct Cloud {
	vec4 x; // View to drifting pattern, row 0; height in km (0: off).
	vec4 y; // Row 1; characteristic size in km.
	vec4 z; // Row 2; pattern seed.
	vec4 weather; // Coverage bias, volume half height, signed local eye offset, reach (km).
	vec4 relief; // Amplitude, broad wavelength, displacement at the eye (km), unused.
};

layout(set = 0, binding = 4, std140) uniform Values {
	vec4 up_height; // View axes; km.
	vec4 to_sun; // View axes.
	vec4 light; // Strength of the sunlight; number of steps.
	vec4 projection; // [0][0], [1][1], [2][0], [2][1]
	vec4 depth_size; // Depth terms A and B; size of the picture.
	vec4 lengths; // Radius, thickness, gas height, haze height; km.
	vec4 gas_forward; // Per km.
	vec4 haze_layer_height;
	vec4 absorption_layer_width;
	vec4 layer_glare; // How much a bright sky hides the stars behind it.
	Cloud layers[3];
	vec4 mist; // Half-thickness, signed eye offset (km), mist layer index, layer count.
	vec4 precipitation; // Local rain, snow, enable distant showers, local storm strength.
	vec4 flash; // Discharge in view space (km) and instantaneous pulse.
	vec4 impact; // Ground end of the channel, same frame.
	vec4 moisture[3]; // View to rotating moisture frame; w: source half heights.
	vec4 schedule; // x: fresh phase 0..3, or -1 on a full rebuild.
	PhasePose history[8]; // Four original capture poses per deck.
} v;

vec3 view_ray(vec2 pixel) {
	vec2 ndc = pixel / v.depth_size.zw * vec2(2.0, -2.0) + vec2(-1.0, 1.0);
	return vec3((ndc + v.projection.zw) / v.projection.xy, -1.0);
}

// Match IgnAirEffect's allocation and dispatch. One extra row and column
// cover the far corners, including the last partial interpolation cell.
const int GRID_PITCH = 4;
const int VOLUME_STEPS = 24;

ivec2 parity(int phase) {
	return ivec2(phase & 1, phase >> 1);
}

ivec2 grid_size() {
	return (ivec2(v.depth_size.zw) + (GRID_PITCH - 1)) / GRID_PITCH + 1;
}

// Slot zero always holds the first active deck. If the low deck is out of
// reach, the middle deck alone can use a one-deck buffer.
int first_deck() {
	return v.layers[0].weather.w > 0.0 ? 0 : 1;
}

int grid_address(ivec2 node, int plane) {
	ivec2 size = grid_size();
	return (plane * size.y + node.y) * size.x + node.x;
}

float slice_distance(vec2 span, float step_index) {
	float f = step_index / float(VOLUME_STEPS);
	return mix(span.x, span.y, f * (0.55 + 0.45 * f));
}

// Bound the curved band by a chord and its maximum sag. At 4.8 km the sag is
// under 15 m on home Earth. Actual density uses the spherical altitude below.
vec2 volume_interval_at(vec4 w, vec4 up_height, vec3 ray) {
	float slope = dot(up_height.xyz, ray);
	float r = v.lengths.x + up_height.w;
	float bend = (1.0 - slope * slope) * w.w / (2.0 * r);
	float gradient = slope + bend;
	float low = -w.y - w.z;
	float high = w.y - w.z + 0.26 * bend * w.w;
	if (min(0.0, gradient * w.w) > high || max(0.0, gradient * w.w) < low) {
		return vec2(0.0);
	}
	// At grazing angles the exact hit distance changes by kilometres across
	// a tile. Keep slices at common distances there, not on the moving chord.
	vec2 full = vec2(0.0, w.w);
	if (abs(gradient) < 0.11) {
		return full;
	}
	vec2 hits = vec2(low, high) / gradient;
	vec2 clipped = clamp(vec2(min(hits.x, hits.y), max(hits.x, hits.y)), 0.0, w.w);
	return mix(full, clipped, smoothstep(0.11, 0.35, abs(gradient)));
}

vec2 volume_interval(int index, vec3 ray) {
	return volume_interval_at(v.layers[index].weather, v.up_height, ray);
}
