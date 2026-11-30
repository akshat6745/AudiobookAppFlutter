#version 460 core
// Lumen Voice Orb: a sphere of light. Noise turbulence follows narration
// loudness; a fresnel rim gives it a glass edge.
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uTime;
uniform float uLevel;    // loudness 0..1
uniform float uActive;   // 0 paused (cool, still) .. 1 playing
uniform float uLoading;  // 0..1 gathering light
uniform vec3 uC1;
uniform vec3 uC2;

out vec4 fragColor;

float hash(vec3 p) {
  p = fract(p * 0.3183099 + 0.1);
  p *= 17.0;
  return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(vec3 x) {
  vec3 i = floor(x);
  vec3 f = fract(x);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x),
                 mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
             mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x),
                 mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void main() {
  vec2 uv = (FlutterFragCoord().xy - 0.5 * uSize) / (0.5 * min(uSize.x, uSize.y));
  float r = length(uv);
  float radius = 0.72 + 0.06 * uLevel * uActive;

  float t = uTime * (0.25 + 0.9 * uActive);
  float turb = noise(vec3(uv * 2.4, t)) * 0.6 + noise(vec3(uv * 5.1, t * 1.7)) * 0.4;
  float edge = radius + (turb - 0.5) * (0.05 + 0.16 * uLevel * uActive);

  // Body: brighter core, fresnel rim.
  float inside = smoothstep(edge, edge - 0.025, r);
  float z = sqrt(max(0.0, 1.0 - pow(r / max(edge, 0.001), 2.0)));
  float fresnel = pow(1.0 - z, 2.5);
  vec3 body = mix(uC2, uC1, z * 0.7 + turb * 0.3);
  body *= 0.35 + 0.45 * uActive + 0.5 * uLevel * uActive;
  body += vec3(1.0) * fresnel * (0.35 + 0.3 * uActive);

  // Loading: light gathers from the edges toward the centre.
  float gather = uLoading * (0.5 + 0.5 * sin(r * 18.0 - uTime * 6.0)) * smoothstep(1.0, 0.4, r);

  // Halo outside the sphere.
  float halo = exp(-pow(max(r - edge, 0.0) * 5.5, 1.4)) * (1.0 - inside);
  vec3 col = body * inside + uC1 * halo * (0.25 + 0.55 * uLevel * uActive) + uC1 * gather * 0.4;
  float a = clamp(inside + halo * 0.9 + gather * 0.3, 0.0, 1.0);
  fragColor = vec4(col * a, a);
}
