#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uPhase;
uniform float uEnergy;
uniform float uBeat;
uniform float uLight;
uniform float uGlow;
uniform vec3 uBase;
uniform vec3 uMid;
uniform vec3 uHigh;
uniform float uTransparentBackground;
out vec4 fragColor;

// Advect the coordinates as well as the pigment, so the contours bend back
// around each other instead of traversing the screen as parallel waves.
void main() {
  vec2 p = (FlutterFragCoord() - 0.5 * uSize) / min(uSize.x, uSize.y);
  float t = 0.56 * uPhase;
  vec2 q = p * 3.0;
  float bend = 0.46 + 0.32 * uEnergy;
  for (int i = 1; i <= 4; ++i) {
    float f = float(i);
    q += bend / f * sin(q.yx * (1.15 + f * 0.44) + vec2(t, -t) + f * 1.7);
    q = mat2(0.8, -0.6, 0.6, 0.8) * q;
  }
  float field = 0.53 * sin(q.x - t) + 0.31 * sin(q.y * 1.7 + t)
              + 0.16 * sin(3.0 * q.x + 2.0 * q.y + t);
  float ridge = abs(field - 0.08);
  float film = 1.0 / (1.0 + ridge * ridge * 38.0);
  float seam = 1.0 / (1.0 + ridge * ridge * 1700.0);
  float ripple = abs(fract(field * 6.0 + 0.5) - 0.5);
  float threads = 1.0 - smoothstep(0.0, 0.052, ripple);
  vec3 cloud = mix(uBase, uMid, smoothstep(-0.85, 0.65, field));
  vec3 edge = mix(uHigh, uMid, 0.5 + 0.5 * sin(q.y + t));
  vec3 color = cloud * (0.055 + 0.25 * (1.0 - abs(field)))
             + edge * (film * (0.22 + 0.38 * uGlow) + threads * 0.13)
             + mix(uHigh, vec3(1.0), 0.46) * seam * (0.54 + 0.8 * uBeat);
  float vignette = 1.0 / (1.0 + 0.48 * dot(p, p));
  vec3 light = color * uLight * vignette;
  if (uTransparentBackground > 0.5) {
    // Use the emitted light as premultiplied RGB; dark gaps reveal the page.
    float alpha = min(1.0, max(light.r, max(light.g, light.b)));
    fragColor = vec4(min(light, vec3(alpha)), alpha);
  } else {
    fragColor = vec4(vec3(0.012, 0.017, 0.045) + light, 1.0);
  }
}
