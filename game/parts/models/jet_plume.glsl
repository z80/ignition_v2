#[compute]
#version 450
// Add nearby jet light after the atmosphere. The resolved scene depth now
// includes water: it can clip the gas, but cannot put it behind a cloud.
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0, rgba16f) uniform restrict image2D picture;
layout(set = 0, binding = 1) uniform sampler2D depth_buffer;
layout(push_constant, std430) uniform Jet {
	vec4 x, y, z; // Rows of the view-to-box transform, including the eye.
	vec4 projection;
	vec4 rect; // First pixel, exclusive end.
	vec4 depth; // Extended depth A, B, near plane, unused.
	vec4 gas; // Height in radii, strength, afterburner, animation time.
} jet;

#include "jet_plume.gdshaderinc"

void main() {
	ivec2 pixel = ivec2(jet.rect.xy) + ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, ivec2(jet.rect.zw)))) {
		return;
	}
	vec2 centre = vec2(pixel) + 0.5;
	vec2 ndc = centre / vec2(imageSize(picture)) * vec2(2.0, -2.0) + vec2(-1.0, 1.0);
	vec3 view = vec3((ndc + jet.projection.zw) / jet.projection.xy, -1.0);
	vec3 eye = vec3(jet.x.w, jet.y.w, jet.z.w);
	// Ray parameter is forward distance in metres, not radial distance.
	vec3 ray = vec3(dot(jet.x.xyz, view), dot(jet.y.xyz, view), dot(jet.z.xyz, view));
	vec3 safe = mix(ray, vec3(1e-12), lessThan(abs(ray), vec3(1e-12)));
	vec3 a = (vec3(-0.5) - eye) / safe;
	vec3 b = (vec3(0.5) - eye) / safe;
	vec3 low = min(a, b), high = max(a, b);
	float start = max(jet.depth.z, max(low.x, max(low.y, low.z)));
	float stop = min(high.x, min(high.y, high.z));
	float d = texelFetch(depth_buffer, pixel, 0).r;
	if (d > 0.0) {
		stop = min(stop, d > jet.depth.x ? jet.depth.y / (d + jet.depth.x) : 0.5 * jet.depth.y / d);
	}
	if (stop <= start) {
		return;
	}
	vec3 light = jet_light(eye, ray, start, stop, jet.gas.x, jet.gas.y, jet.gas.z > 0.0, jet.gas.w, centre);
	vec4 color = imageLoad(picture, pixel);
	color.rgb = min(color.rgb + light, vec3(40.0));
	imageStore(picture, pixel, color);
}
