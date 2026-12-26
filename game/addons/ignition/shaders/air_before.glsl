#[compute]
#version 450
// Keeps the picture and its depth from before flames, smoke and water are drawn. See air_effect.glsl.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D picture;
layout(set = 0, binding = 1) uniform sampler2D depth_buffer;
layout(set = 0, binding = 2, rgba16f) uniform restrict writeonly image2D before;
layout(set = 0, binding = 3, r32f) uniform restrict writeonly image2D before_depth;

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(pixel, imageSize(before)))) {
		return;
	}
	imageStore(before, pixel, texelFetch(picture, pixel, 0));
	imageStore(before_depth, pixel, vec4(texelFetch(depth_buffer, pixel, 0).r));
}
