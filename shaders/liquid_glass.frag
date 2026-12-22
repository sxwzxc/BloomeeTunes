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
uniform float uDispersion;   // 9: chromatic dispersion strength
uniform float uDpr;          // 10: device pixel ratio
uniform float uLightMode;    // 11: 0.0 dark, 1.0 light
uniform float uTintR;        // 12: glass tint red (0..1)
uniform float uTintG;        // 13: glass tint green (0..1)
uniform float uTintB;        // 14: glass tint blue (0..1)
uniform float uTintA;        // 15: glass tint alpha (0..1)
uniform float uBlurRadius;   // 16: soft micro-blur radius in physical pixels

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

vec2 toTexUv(vec2 uv) {
  vec2 clamped = clamp(uv, vec2(0.001), vec2(0.999));
#if defined(IMPELLER_TARGET_OPENGLES) && !defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)
  clamped.y = 1.0 - clamped.y;
#endif
  return clamped;
}

vec3 sampleSoft(vec2 uv, vec2 blurUv) {
  if (blurUv.x <= 1e-5 && blurUv.y <= 1e-5) {
    return texture(uTexture, toTexUv(uv)).rgb;
  }
  vec3 sum = texture(uTexture, toTexUv(uv)).rgb * 0.36;
  sum += texture(uTexture, toTexUv(uv + vec2( blurUv.x,  blurUv.y))).rgb * 0.16;
  sum += texture(uTexture, toTexUv(uv + vec2(-blurUv.x,  blurUv.y))).rgb * 0.16;
  sum += texture(uTexture, toTexUv(uv + vec2( blurUv.x, -blurUv.y))).rgb * 0.16;
  sum += texture(uTexture, toTexUv(uv + vec2(-blurUv.x, -blurUv.y))).rgb * 0.16;
  return sum;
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

  // Convex lens edge refraction + subtle interior magnification.
  vec2 refractPx = -normal * curve * bezel * 0.45 * uRefraction;
  vec2 centerZoomPx = (localUv - 0.5) * widgetSize * (-0.015 * (1.0 - t));
  vec2 baseUv = uv + (refractPx + centerZoomPx) / safeSize;

  // Keep curved rim crisp while softly frosting the center for readability.
  float effectiveBlurPx = max(uBlurRadius, 0.0) * mix(1.0, 0.42, curve);
  vec2 blurUv = vec2(effectiveBlurPx) / safeSize;

  // Prism chromatic dispersion along the refraction vector.
  vec2 dispUv = (refractPx * 0.16 * uDispersion) / safeSize;
  float rCol = sampleSoft(baseUv + dispUv, blurUv).r;
  float gCol = sampleSoft(baseUv, blurUv).g;
  float bCol = sampleSoft(baseUv - dispUv, blurUv).b;
  vec3 color = vec3(rCol, gCol, bCol);

  // Vibrancy lift to prevent muddy desaturation, followed by subtle glass tint.
  float luma = dot(color, vec3(0.299, 0.587, 0.114));
  float satBoost = mix(1.20, 1.12, uLightMode);
  color = clamp(mix(vec3(luma), color, satBoost), 0.0, 1.0);
  color = mix(color, vec3(uTintR, uTintG, uTintB), clamp(uTintA, 0.0, 1.0));

  // Asymmetric specular rim highlight (top-left key light, bottom-right bounce).
  float rimWidth = 2.4 * dpr;
  float rimMask = smoothstep(rimWidth, 0.0, edgeDist);
  float innerRim = smoothstep(bezel * 0.55, 0.0, edgeDist) * (1.0 - rimMask);
  float lightDir = dot(normal, normalize(vec2(-0.68, -0.73)));
  float keySpec = pow(max(0.0, lightDir), 1.35);
  float bounceSpec = max(0.0, -lightDir) * 0.30;
  float rimStrength = mix(0.84, 0.92, uLightMode);
  color += vec3(1.0) * rimMask * (keySpec * 0.78 + bounceSpec) * rimStrength;
  color += vec3(1.0) * innerRim * keySpec * mix(0.14, 0.22, uLightMode);

  // Gentle overhead environmental sheen across the upper half.
  float topSheen = smoothstep(0.52, 0.0, localUv.y) * mix(0.07, 0.13, uLightMode);
  color += vec3(1.0) * topSheen;

  fragColor = vec4(clamp(color, 0.0, 1.0), 1.0);
}