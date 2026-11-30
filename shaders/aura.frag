#version 460 core
// Lumen aura field: two layers of slow domain-warped noise, coloured by the
// current book. Rendered small and upscaled (see aura_field.dart).
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uTime;
uniform float uEnergy;   // 0 idle .. 1 narrating
uniform vec2 uTilt;      // -1..1 device tilt
uniform vec3 uRipple;    // x, y (0..1), age in seconds (>2 = none)
uniform vec3 uC1;
uniform vec3 uC2;
uniform vec3 uC3;

out vec4 fragColor;

float hash(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x),
             mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}

float fbm(vec2 p) {
  float v = 0.0;
  float a = 0.5;
  for (int i = 0; i < 4; i++) {
    v += a * noise(p);
    p = p * 2.03 + 11.7;
    a *= 0.5;
  }
  return v;
}

void main() {
  vec2 uv = FlutterFragCoord().xy / uSize;
  vec2 p = uv * vec2(uSize.x / uSize.y, 1.0) * 1.6 + uTilt * 0.08;
  float t = uTime * 0.035;

  // Domain warp: light through water.
  vec2 q = vec2(fbm(p + t), fbm(p + vec2(5.2, 1.3) - t));
  vec2 r = vec2(fbm(p + 3.0 * q + vec2(1.7, 9.2) + t * 0.7),
                fbm(p + 3.0 * q + vec2(8.3, 2.8) - t * 0.5));
  float n = fbm(p + 2.5 * r);

  // Ripple from the last touch.
  float age = uRipple.z;
  if (age < 2.0) {
    float d = distance(uv, uRipple.xy);
    float ring = exp(-pow((d - age * 0.35) * 14.0, 2.0)) * (1.0 - age / 2.0);
    n += ring * 0.25;
  }

  vec3 col = mix(uC3, uC1, smoothstep(0.25, 0.75, n));
  col = mix(col, uC2, smoothstep(0.55, 0.95, length(r)) * 0.6);

  // Light pools low on the screen and fades to black at the top.
  float pool = smoothstep(1.05, 0.15, uv.y) * 0.25 + smoothstep(0.0, 1.0, uv.y) * 0.75;
  float intensity = (0.16 + 0.12 * uEnergy) * pool * (0.55 + n);
  fragColor = vec4(col * intensity, 1.0);
}
