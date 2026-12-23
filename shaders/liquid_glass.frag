#version 460 core
#include <flutter/runtime_effect.glsl>

// Auto-populated by Flutter Impeller ImageFilter.shader:
// float slots 0..1: backdrop texture size in physical pixels
// sampler 0: backdrop texture
uniform vec2 uSize;
uniform sampler2D uTexture;

// Custom scalar uniforms (starting at float index 2):
uniform float uRectX;        // 2: widget left in physical pixels
uniform float uRectY;        // 3: widget top in physical pixels
uniform float uRectW;        // 4: widget width in physical pixels
uniform float uRectH;        // 5: widget height in physical pixels
uniform float uCornerRadius; // 6: corner radius in physical pixels
uniform float uBezelWidth;   // 7: curved bezel width in physical pixels
uniform float uRefraction;   // 8: refraction strength
uniform float uDpr;          // 9: device pixel ratio
uniform float uLightMode;    // 10: 0.0 dark, 1.0 light
uniform float uTintR;        // 11: glass tint red (0..1)
uniform float uTintG;        // 12: glass tint green (0..1)
uniform float uTintB;        // 13: glass tint blue (0..1)
uniform float uTintA;        // 14: glass tint alpha (0..1)

out vec4 fragColor;

float sdRoundedBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

vec2 calcNormal(vec2 p, vec2 b, float r, float eps) {
  float dx = sdRoundedBox(p + vec2(eps, 0.0), b, r) -
             sdRoundedBox(p - vec2(eps, 0.0), b, r);
  float dy = sdRoundedBox(p + vec2(0.0, eps), b, r) -
             sdRoundedBox(p - vec2(0.0, eps), b, r);
  vec2 grad = vec2(dx, dy);
  float len = length(grad);
  return len > 1e-5 ? grad / len : vec2(0.0, -1.0);
}

vec4 backdrop(vec2 uv) {
  vec2 halfTexel = 0.5 / uSize;
  uv = clamp(uv, halfTexel, 1.0 - halfTexel);
#if defined(IMPELLER_TARGET_OPENGLES) && !defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv);
}

vec4 sampleLens(vec2 px) {
  // The implicit Impeller sampler is nearest. Interpolate only where the
  // lens shifts pixels; the undistorted glass center uses one texture read.
  vec2 cell = px - 0.5;
  vec2 blend = fract(cell);
  vec2 origin = (floor(cell) + 0.5) / uSize;
  vec2 texel = 1.0 / uSize;
  vec4 top = mix(backdrop(origin), backdrop(origin + vec2(texel.x, 0.0)), blend.x);
  vec4 bottom = mix(backdrop(origin + vec2(0.0, texel.y)),
                    backdrop(origin + texel), blend.x);
  return mix(top, bottom, blend.y);
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 uv = fragCoord / safeSize;

  // Map global render-pass coordinates to this widget's local SDF space.
  bool hasWidgetRect = uRectW > 1.0 && uRectH > 1.0;
  vec2 widgetOrigin = hasWidgetRect ? vec2(uRectX, uRectY) : vec2(0.0);
  vec2 widgetSize = hasWidgetRect ? vec2(uRectW, uRectH) : safeSize;
  vec2 localPos = fragCoord - widgetOrigin;
  vec2 halfSize = widgetSize * 0.5;
  vec2 p = localPos - halfSize;
  vec2 localUv = clamp(localPos / widgetSize, 0.0, 1.0);

  float r = min(uCornerRadius, min(halfSize.x, halfSize.y));
  float dist = sdRoundedBox(p, halfSize, r);
  float edgeDist = max(0.0, -dist);

  float bezel = max(uBezelWidth, 1.0);
  float t = clamp(1.0 - edgeDist / bezel, 0.0, 1.0);
  float curve = pow(t, 2.2);

  float dpr = max(uDpr, 1.0);
  vec2 normal = calcNormal(p, halfSize, r, dpr);

  // The input is already Gaussian blurred. Keep one full-color sample, with
  // a small inward bend at the rim and no displacement in the center.
  float bend = curve * min(bezel * 0.16 * uRefraction, 3.5 * dpr);
  vec4 scene = bend > 0.01
      ? sampleLens(fragCoord - normal * bend)
      : backdrop(uv);
  vec3 color = scene.rgb / max(scene.a, 1e-5);
  bool tinted = uTintA > 0.0;

  // Vibrancy lift to prevent muddy desaturation, followed by subtle glass tint.
  if (tinted) {
    float luma = dot(color, vec3(0.299, 0.587, 0.114));
    float satBoost = mix(1.20, 1.12, uLightMode);
    color = clamp(mix(vec3(luma), color, satBoost), 0.0, 1.0);
    color = mix(color, vec3(uTintR, uTintG, uTintB), clamp(uTintA, 0.0, 1.0));

    // Only tinted materials add a broad highlight over the face.
    float topSheen = (1.0 - smoothstep(0.0, 0.52, localUv.y)) * mix(0.07, 0.13, uLightMode);
    color += vec3(1.0) * topSheen;
  }

  // Asymmetric specular rim highlight (top-left key light, bottom-right bounce).
  float rimWidth = (tinted ? 2.4 : 1.5) * dpr;
  float rimMask = 1.0 - smoothstep(0.0, rimWidth, edgeDist);
  float lightDir = dot(normal, normalize(vec2(-0.68, -0.73)));
  float keySpec = pow(max(0.0, lightDir), 1.35);
  float bounceSpec = max(0.0, -lightDir) * 0.30;
  if (tinted) {
    float innerRim = (1.0 - smoothstep(0.0, bezel * 0.55, edgeDist)) * (1.0 - rimMask);
    float rimStrength = mix(0.62, 0.72, uLightMode);
    color += vec3(1.0) * rimMask * (keySpec * 0.78 + bounceSpec) * rimStrength;
    color += vec3(1.0) * innerRim * keySpec * mix(0.14, 0.22, uLightMode);
  } else {
    // Flat edges share a normal across their length. Reserve the more visible
    // reflection for the curves and limit it to the scene's headroom.
    float corner = 2.0 * abs(normal.x * normal.y);
    float reflection = rimMask * mix(0.035, 0.14, corner) * (keySpec + bounceSpec);
    color = mix(color, vec3(1.0), reflection);
  }

  fragColor = vec4(clamp(color, 0.0, 1.0) * scene.a, scene.a);
}
