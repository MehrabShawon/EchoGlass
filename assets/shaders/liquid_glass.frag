#include <flutter/runtime_effect.glsl>

// Liquid-glass lens filter (BackdropFilter shader, Impeller), v1.1.3.
//
// Optical model (research in SERIES-PLAN.md build-4 note): Apple /
// Eclipse 2 liquid glass is DISPLACEMENT FIRST, BLUR SECOND. A bevel
// around the rim bends a fairly sharp backdrop; the flat interior
// stays clear saturated colour. Eclipse 2 (BackdropBlurLayout) does
// it with two minified-redraw rim bands + saturation 1.6 + chrome
// tint + specular rim; Apple with an SDF + Snell refraction shader,
// dual directional edge highlights and adaptive luminance tint.
// This shader implements that model in our own code:
//  * SDF geometry, gradient normal (wide epsilon, correct at corners)
//  * superellipse bevel height field -> slope -> exact Snell deviation
//    (n = 1.5), sample displaced along the OUTWARD normal so the rim
//    shows a compressed image of what lies just outside the element
//  * dispersion at the edge only, blue bending furthest
//  * adaptive luminance tone-map: darken bright backdrop, lift dark,
//    so white text/icons stay readable over any content
//  * dual Fresnel highlights (top-left light + weaker far-side return)
//    and a faint warm caustic; rim line coincident with the outline
uniform vec2 u_size;
uniform vec2 u_widget;
uniform float u_radius;
uniform float u_strength;
uniform float u_reflect;
uniform sampler2D u_texture;

out vec4 frag_color;

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  float scale = u_size.x / max(u_widget.x, 1.0);
  vec2 p = frag / scale;
  vec2 uv = frag / u_size;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif

  vec2 center = u_widget * 0.5;
  float r = min(u_radius, min(center.x, center.y));
  float d = sdRoundBox(p - center, center, r); // <0 inside
  float inside = max(-d, 0.0); // px inward from the rim

  // Bevel band: where the surface curves away. Wider on big surfaces,
  // never more than ~62% of the half-height (pill/circle stay lensy).
  float bevel = clamp(min(center.x, center.y) * 0.62, 8.0, 26.0);
  float e = clamp(inside / bevel, 0.0, 1.0); // 0 rim, 1 flat interior

  // Normal from SDF gradient at a wide epsilon (band-relative), so it
  // stays smooth through corners instead of popping per-edge.
  float eps = clamp(bevel * 0.3, 1.0, 8.0);
  vec2 grad = vec2(
      sdRoundBox(p + vec2(eps, 0.0) - center, center, r) -
          sdRoundBox(p - vec2(eps, 0.0) - center, center, r),
      sdRoundBox(p + vec2(0.0, eps) - center, center, r) -
          sdRoundBox(p - vec2(0.0, eps) - center, center, r));
  vec2 n = grad / max(length(grad), 0.001);

  // Superellipse bevel profile (p = 3): height h(e), slope dh/ds.
  // Slope is 0 in the flat interior and steepens to vertical at rim.
  float pp = 3.0;
  float h = pow(max(1.0 - pow(1.0 - e, pp), 0.0001), 1.0 / pp);
  float slope = pow(1.0 - e, pp - 1.0) / max(pow(h, pp - 1.0), 0.02);
  slope *= 0.85; // bevel thickness vs width

  // Exact Snell deviation tan(theta - theta'), n = 1.5, self-bounding.
  float sinT = slope / sqrt(1.0 + slope * slope);
  float cosT = 1.0 / sqrt(1.0 + slope * slope);
  float sinT2 = sinT / 1.5;
  float cosT2 = sqrt(max(1.0 - sinT2 * sinT2, 0.0));
  float bend = (sinT * cosT2 - cosT * sinT2) /
               max(cosT * cosT2 + sinT * sinT2, 0.001);
  float dispPx = bend * bevel * 0.72 * u_strength;
  vec2 offset = n * dispPx / u_widget;

  // Dispersion at the edge only; blue (higher index) bends furthest.
  float disp = 0.10 * clamp(bend, 0.0, 1.0);
  vec3 col;
  col.r = texture(u_texture, uv + offset * (1.0 - disp)).r;
  col.g = texture(u_texture, uv + offset).g;
  col.b = texture(u_texture, uv + offset * (1.0 + disp)).b;

  // Vibrancy + adaptive luminance tone-map (Apple adaptive tint):
  // saturated colour through the lens, bright backdrop pulled down,
  // near-black lifted a touch — text contrast survives any content.
  float lum = dot(col, vec3(0.299, 0.587, 0.114));
  col = mix(vec3(lum), col, 1.16);
  float bright = smoothstep(0.55, 0.95, lum);
  col *= 1.0 - 0.38 * bright;
  float dark = smoothstep(0.16, 0.0, lum);
  col += dark * 0.035;

  // Dual directional Fresnel highlights: key light top-left, weaker
  // return from bottom-right (Apple's two edge-highlight layers).
  float band = pow(1.0 - e, 2.0);
  vec2 lightDir = normalize(vec2(-0.7, -0.7));
  float facing = clamp(dot(n, lightDir), 0.0, 1.0);
  float facing2 = clamp(dot(n, -lightDir), 0.0, 1.0);
  col += band * pow(facing, 1.6) * 0.80 * u_reflect;
  col += band * pow(facing2, 2.4) * 0.28 * u_reflect;

  // Rim line on the edge, lit side strongest; coincident with the
  // single uniform Dart outline.
  float rim = smoothstep(2.6, 0.4, abs(d + 0.7));
  col += rim * (0.18 + 0.24 * facing) * u_reflect;

  // Warm caustic where light exits the far side.
  col += band * pow(facing2, 3.0) * vec3(0.16, 0.11, 0.04) * u_reflect;

  frag_color = vec4(col, 1.0);
}
