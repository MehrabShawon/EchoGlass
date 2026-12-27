#include <flutter/runtime_effect.glsl>

// Liquid-glass lens filter (BackdropFilter shader, Impeller).
// u_size is set by the engine to the bound texture size; u_widget is the
// logical size of the glass surface, u_radius its corner radius (logical
// px), u_strength 0..1 refraction amount. The first sampler is the
// backdrop, bound by the engine.
uniform vec2 u_size;
uniform vec2 u_widget;
uniform float u_radius;
uniform float u_strength;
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
  float edge = clamp(-d / 22.0, 0.0, 1.0);     // 0 at rim, 1 deep inside
  float bend = pow(1.0 - edge, 2.0) * u_strength;

  // Refraction: near the rim, sample pulled toward the centre, like a
  // thick lens edge. Slight chromatic split sells the glass.
  vec2 dir = (center - p) / max(u_widget, vec2(1.0));
  vec2 offset = dir * bend * 0.055;
  vec3 col;
  col.r = texture(u_texture, uv + offset * 1.06).r;
  col.g = texture(u_texture, uv + offset).g;
  col.b = texture(u_texture, uv + offset * 0.94).b;

  // Vibrancy lift so colour through the lens looks richer.
  float lum = dot(col, vec3(0.299, 0.587, 0.114));
  col = mix(vec3(lum), col, 1.12) * 0.72; // darken: dark glass, no ash lift

  // Specular rim: bright where the SDF gradient faces top-left light.
  float rim = smoothstep(2.2, 0.6, abs(d + 1.0));
  vec2 n = normalize(p - center + vec2(0.001));
  float facing = clamp(dot(n, normalize(vec2(-0.7, -0.7))) * 0.5 + 0.5, 0.0, 1.0);
  col += rim * (0.04 + 0.30 * facing) * u_strength;

  frag_color = vec4(col, 1.0);
}
