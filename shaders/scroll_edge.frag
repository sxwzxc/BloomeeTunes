#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform sampler2D uTexture;
uniform float uFadeStart;
uniform float uFadeEnd;
uniform float uRadius;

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
  vec2 uv = pixel / uSize;
  float coverage = 1.0 - smoothstep(uFadeStart, uFadeEnd, pixel.y);
  vec2 r = uRadius * coverage / uSize;
  vec2 axis = r * 0.45;
  vec2 corner = r * 0.62;
  fragColor = backdrop(uv) * 0.2
      + 0.12 * (backdrop(uv + vec2(axis.x, 0.0))
              + backdrop(uv - vec2(axis.x, 0.0))
              + backdrop(uv + vec2(0.0, axis.y))
              + backdrop(uv - vec2(0.0, axis.y)))
      + 0.08 * (backdrop(uv + corner) + backdrop(uv - corner)
              + backdrop(uv + vec2(corner.x, -corner.y))
              + backdrop(uv + vec2(-corner.x, corner.y)));
}
