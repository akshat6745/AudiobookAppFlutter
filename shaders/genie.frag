#version 460 core
// Genie: the full player pours into the dock. Used as an ImageFilter on the
// player layer, so the engine binds uSize and uTex (the player's pixels).
// uP = 0 open .. 1 inside the dock. Phase 1 pinches the bottom edge toward
// the dock with curved sides; phase 2 slides and squeezes everything in.
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uP;
uniform vec4 uDockN; // left, top, right, bottom as fractions of the layer
uniform sampler2D uTex;

out vec4 fragColor;

void main() {
  vec2 pos = FlutterFragCoord().xy;
  vec4 uDock = uDockN * vec4(uSize, uSize);
  float a = clamp(uP * 1.8, 0.0, 1.0);
  float b = clamp((uP - 0.3) / 0.7, 0.0, 1.0);
  b = b * b * (3.0 - 2.0 * b);

  float top = mix(0.0, uDock.y, b);
  float bottom = mix(uSize.y, uDock.w, b);
  float v = (pos.y - top) / max(bottom - top, 1.0);

  float ny = clamp(pos.y / uSize.y, 0.0, 1.0);
  float neck = smoothstep(0.05, 1.0, ny);
  float k = mix(neck * a, 1.0, b);
  float left = mix(0.0, uDock.x, k);
  float right = mix(uSize.x, uDock.z, k);
  float u = (pos.x - left) / max(right - left, 1.0);

  if (u < 0.0 || u > 1.0 || v < 0.0 || v > 1.0) {
    fragColor = vec4(0.0);
    return;
  }
  vec2 uv = vec2(u, v);
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  // Soften the edges a little as it narrows.
  float edge = min(min(u, 1.0 - u) * (right - left), 6.0) / 6.0;
  fragColor = texture(uTex, uv) * edge;
}
