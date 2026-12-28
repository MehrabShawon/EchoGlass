#include <flutter/runtime_effect.glsl>

// Liquid-glass lens filter (BackdropFilter shader, Impeller), v1.0.9.
// u_size is set by the engine to the bound texture size; u_widget is the
// logical size of the glass surface, u_radius its corner radius (logical
// px), u_strength 0..1 refraction amount, u_reflect Fresnel reflection
// strength (base-led from Dart: strong at 5% clear AND 100% frosted).
// The first sampler is the backdrop, bound by the engine.
//
// Physics faked, Eclipse-2 / Apple style: a lens profile (flat middle,
// steep rim) that bends the backdrop at the edge, chromatic dispersion
// at the rim, a Fresnel specular concentrated where the surface normal
// faces the top-left light (reflections strengthen at grazing angles),
// and a faint warm caustic on the far (bottom-right) side. The backdrop
// colour is NOT darkened — vivid colour through the lens is the point;
// v1.0.8 multiplied by 0.72 and read dull/grey.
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
  // Texture may be at device-pixel scale; work in logical pixels.
  float scale = u_size.x / max(u_widget.x, 1.0);
  vec2 p = frag / scale;
  vec2 uv = frag / u_size;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif

  vec2 center = u_widget * 0.5;
  float r = min(u_radius, min(center.x, center.y));
  float d = sdRoundBox(p - center, center, r); // <0 inside
  // Rim bevel only (v1.1.0 frosted-interior correction): bending lives
  // in the outer ~12px. Deep inside, edge==1, offset==0, sampling is
  // 1:1 — the interior is the frosted backdrop itself, never a zoomed
  // or warped copy. Text under the pill melts in the blur (Dart side),
  // colours flare where they cross the bevel.
  float edge = clamp(-d / 12.0, 0.0, 1.0);     // 0 at rim, 1 deep inside
  float bend = pow(1.0 - edge, 3.0) * u_strength;

  // Surface normal from the SDF gradient (numeric), so the specular
  // follows the actual pill/circle shape, corners included.
  float e = 1.5;
  vec2 grad = vec2(
      sdRoundBox(p + vec2(e, 0.0) - center, center, r) -
          sdRoundBox(p - vec2(e, 0.0) - center, center, r),
      sdRoundBox(p + vec2(0.0, e) - center, center, r) -
          sdRoundBox(p - vec2(0.0, e) - center, center, r));
  vec2 n = grad / max(length(grad), 0.001);

  // Refraction: near the rim, sample pulled toward the centre, like a
  // thick lens edge. Chromatic split (dispersion) sells the glass.
  vec2 dir = (center - p) / max(u_widget, vec2(1.0));
  vec2 offset = dir * bend * 0.045;
  vec3 col;
  col.r = texture(u_texture, uv + offset * 1.10).r;
  col.g = texture(u_texture, uv + offset).g;
  col.b = texture(u_texture, uv + offset * 0.90).b;

  // Vibrancy lift so colour through the lens looks richer. No darkening.
  float lum = dot(col, vec3(0.299, 0.587, 0.114));
  col = mix(vec3(lum), col, 1.18) * 1.03;

  // Fresnel specular: concentrated in the rim band where the normal
  // faces the top-left light. Grazing-angle boost (pow on 1-edge) is
  // what makes the surface visibly reflect instead of just tinting.
  vec2 lightDir = normalize(vec2(-0.7, -0.7));
  float facing = clamp(dot(n, lightDir), 0.0, 1.0);
  float rimBand = pow(1.0 - edge, 2.0);
  float fresnel = rimBand * pow(facing, 2.0);
  col += fresnel * 0.55 * u_reflect;

  // Bright edge line exactly on the rim, lit side strongest — this is
  // part of the single outline, coincident with the Dart outline rect.
  float rim = smoothstep(2.4, 0.5, abs(d + 0.7));
  col += rim * (0.16 + 0.16 * facing) * u_reflect; // near-uniform edge

  // Faint warm caustic where light exits the far side (bottom-right).
  float caustic = rimBand * pow(clamp(dot(n, -lightDir), 0.0, 1.0), 3.0);
  col += caustic * vec3(0.16, 0.12, 0.05) * u_reflect;

  frag_color = vec4(col, 1.0);
}
