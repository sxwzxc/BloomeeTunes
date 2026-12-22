#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform sampler2D uTexture;
uniform float uFadeStart;
uniform float uFadeEnd;

out vec4 fragColor;

vec4 backdrop(vec2 uv) {
  vec2 halfTexel = 0.5 / uSize;
  uv = clamp(uv, halfTexel, 1.0 - halfTexel);
#if defined(IMPELLER_TARGET_OPENGLES) && !defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv);
}

void main() {
  vec2 pixel = FlutterFragCoord();
  // The input is already blurred. Fade that registered image over the
  // original; never make translated copies of the sharp backdrop.
  float coverage = 1.0 - smoothstep(uFadeStart, uFadeEnd, pixel.y);
  fragColor = backdrop(pixel / uSize) * coverage;
}
