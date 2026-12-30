#include <flutter/runtime_effect.glsl>

// Liquid-glass lens filter (BackdropFilter shader, Impeller), v1.1.6.
//
// v1.1.6 ROOT-CAUSE FIX (Maximoff: text behind pill not visible on
// device, harness replica was clear): this shader used REVERSED
// smoothstep edges — smoothstep(1.0, -1.0, selD) for the selected
// oval mask, plus rim/dark terms. GLSL smoothstep is UNDEFINED when
// edge0 >= edge1; desktop/harness drivers evaluate the formula and
// reverse correctly, but some Android GPU drivers return a constant
// instead. If selMask comes back 1.0 everywhere, the selected oval's
// extra frost + desaturation applies to the WHOLE pill and melts all
// text behind it — exactly the blurred band in his screenshot. All
// reversed smoothsteps are now written 1.0 - smoothstep(lo, hi, x).
//
// DIAGNOSIS of the v1.1.3 "still reads as blur" verdict: the Dart side
// composed the filters as blur FIRST, shader SECOND, so the bevel was
// displacing an already sigma-8-blurred backdrop — displacement of a
// blur gradient is invisible, and a 0.42 dark veil painted over the
// result flattened what rim contrast remained. Uniform blur in,
// uniform blur out: frosted, not liquid.
//
// v1.1.5 model (Eclipse 2 mechanism, our own code): the shader now
// samples the SHARP saturated backdrop (Dart inner filter is only the
// 1.6 saturation matrix + a whisper of blur at low %) and does its
// own position-dependent frost:
//  * rim bevel: near-sharp sampling, strong Snell displacement along
//    the outward SDF normal + Eclipse-style minification toward the
//    centre, so content visibly bends/compresses at the edge
//  * interior: 13-tap frost (radius u_frost) melts background text
//    into saturated colour, sampling ~1:1, never zoomed
//  * chrome darkening lives in the shader BEFORE the highlights, so
//    the specular rim stays bright instead of being veiled over
//  * DISPERSION (Maximoff 2026-12-29, Instagram recording): white
//    content splits into spectral colours where it bends through the
//    bevel — a prism effect, not a painted rainbow rim. Each channel
//    refracts with its OWN index of refraction through Snell's law
//    (blue highest, bends furthest; red lowest), so the split is
//    exactly proportional to the local bending: strongest at the
//    rim, zero in the calm interior. Real crown glass disperses
//    dn ~ 0.008 (sub-pixel at pill scale), so dn is exaggerated to
//    0.08 total for a visible ~3px white split at the rim.
//  * Fresnel reflection via Schlick's approximation (F0 = 0.04 for
//    n = 1.5): reflection grows toward grazing angles at the bevel.
//  * adaptive luminance tone-map + specular highlights + caustic
uniform vec2 u_size;
uniform vec2 u_widget;
uniform float u_radius;
uniform float u_strength;
uniform float u_reflect;
uniform float u_frost;
// Selected-tab oval (nav pill, v1.1.5): a FROSTED liquid-glass oval
// inside the clear pill — never solid black (Maximoff: a black oval
// kills the glass over a big portion of the pill). Centre/size in
// widget px; strength 0 = no oval (every other lens surface).
uniform vec2 u_sel_center;
uniform vec2 u_sel_size;
uniform float u_sel_strength;
uniform sampler2D u_texture;

out vec4 frag_color;

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

// Snell deviation tan(theta - theta') for incidence sin/cos and a
// given index of refraction. Called once per colour channel with a
// wavelength-dependent IOR — that difference IS dispersion.
float snellBend(float sinT, float cosT, float ior) {
  float sinT2 = sinT / ior;
  float cosT2 = sqrt(max(1.0 - sinT2 * sinT2, 0.0));
  return (sinT * cosT2 - cosT * sinT2) /
         max(cosT * cosT2 + sinT * sinT2, 0.001);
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

  // Bevel band: wider than v1.1.3 (0.62 -> 0.85 of half-height) so
  // the bending zone is a large, unmistakable part of the pill.
  float bevel = clamp(min(center.x, center.y) * 0.88, 10.0, 34.0); // Morphe BAR band = 44% of height
  float e = clamp(inside / bevel, 0.0, 1.0); // 0 rim, 1 flat interior

  float eps = clamp(bevel * 0.3, 1.0, 8.0);
  vec2 grad = vec2(
      sdRoundBox(p + vec2(eps, 0.0) - center, center, r) -
          sdRoundBox(p - vec2(eps, 0.0) - center, center, r),
      sdRoundBox(p + vec2(0.0, eps) - center, center, r) -
          sdRoundBox(p - vec2(0.0, eps) - center, center, r));
  vec2 n = grad / max(length(grad), 0.001);

  // Superellipse bevel profile (p = 3) -> slope -> exact Snell
  // deviation tan(theta - theta'), n = 1.5, self-bounding.
  float pp = 3.0;
  float h = pow(max(1.0 - pow(1.0 - e, pp), 0.0001), 1.0 / pp);
  float slope = pow(1.0 - e, pp - 1.0) / max(pow(h, pp - 1.0), 0.02);
  slope *= 0.85;
  float sinT = slope / sqrt(1.0 + slope * slope);
  float cosT = 1.0 / sqrt(1.0 + slope * slope);
  // Per-channel IOR: blue refracts most, red least (normal
  // dispersion). Green is the reference ray for the frost sampler.
  float bendR = snellBend(sinT, cosT, 1.475);
  float bend = snellBend(sinT, cosT, 1.515);
  float bendB = snellBend(sinT, cosT, 1.555);

  // --- Selected oval geometry: its own SDF bevel inside the pill ---
  vec2 selHalf = max(u_sel_size * 0.5, vec2(1.0));
  float selR = min(selHalf.x, selHalf.y);
  float selD = sdRoundBox(p - u_sel_center, selHalf, selR);
  float selBevel = clamp(u_sel_size.y * 0.28, 8.0, 18.0);
  float selE = clamp(max(-selD, 0.0) / selBevel, 0.0, 1.0);
  vec2 selGrad = vec2(
      sdRoundBox(p + vec2(2.0, 0.0) - u_sel_center, selHalf, selR) -
          sdRoundBox(p - vec2(2.0, 0.0) - u_sel_center, selHalf, selR),
      sdRoundBox(p + vec2(0.0, 2.0) - u_sel_center, selHalf, selR) -
          sdRoundBox(p - vec2(0.0, 2.0) - u_sel_center, selHalf, selR));
  vec2 selN = selGrad / max(length(selGrad), 0.001);
  float selH = pow(max(1.0 - pow(1.0 - selE, pp), 0.0001), 1.0 / pp);
  float selSlope =
      pow(1.0 - selE, pp - 1.0) / max(pow(selH, pp - 1.0), 0.02) * 0.85;
  float selSin = selSlope / sqrt(1.0 + selSlope * selSlope);
  float selCos = 1.0 / sqrt(1.0 + selSlope * selSlope);
  float selBendR = snellBend(selSin, selCos, 1.475);
  float selBend = snellBend(selSin, selCos, 1.515);
  float selBendB = snellBend(selSin, selCos, 1.555);
  // 1 inside the oval, feathered across its edge; 0 when disabled.
  float selMask = u_sel_strength * (1.0 - smoothstep(-1.0, 1.0, selD));

  float band = pow(1.0 - e, 2.5);
  // Displacement gain 1.45: rim samples well outside the element.
  // Plus Eclipse-style minification: rim band also pulls the sample
  // toward the centre, compressing content into the edge. The
  // minification is geometric (same for all channels); only the
  // Snell term disperses.
  float dispPx = bend * bevel * 1.45 * u_strength;
  vec2 minify = (p - center) * 0.20 * band * u_strength;
  // The oval refracts too: its bevel displaces the sample per channel
  // (dispersion at the oval edge), only inside the oval so the clear
  // pill around it is undisturbed.
  vec2 selDisp = selN * selBend * selBevel * 0.80 * selMask;
  vec2 selDispR = selN * selBendR * selBevel * 0.80 * selMask;
  vec2 selDispB = selN * selBendB * selBevel * 0.80 * selMask;
  // Morphe droplet pull: interior samples slightly toward centre
  // (lens magnification), isotropic-capped on wide capsules.
  float pullY = 0.055 * u_strength;
  float pullX = pullY * min(1.0, (center.y * 1.45) / max(center.x, 1.0));
  vec2 pull = (p - center) * vec2(pullX, pullY);
  vec2 sampleP = p + n * dispPx - minify - pull + selDisp;
  // Selected bubble zoom (Morphe indZoom 7.2%): content inside the
  // oval is magnified like a droplet lens, still sharp.
  vec2 zoomP = u_sel_center + (sampleP - u_sel_center) * 0.928;
  sampleP = mix(sampleP, zoomP, selMask);
  vec2 sampleUv = uv + (sampleP - p) / u_widget;
  vec2 sampleUvR = uv + (sampleP - p +
      n * (bendR - bend) * bevel * 1.45 * u_strength +
      (selDispR - selDisp)) / u_widget;
  vec2 sampleUvB = uv + (sampleP - p +
      n * (bendB - bend) * bevel * 1.45 * u_strength +
      (selDispB - selDisp)) / u_widget;

  // Position-dependent frost: full radius in the interior, tapering
  // to near-sharp at the rim so the bent edge stays crisp against
  // the melted interior — that contrast IS the liquid read.
  // Frosted differentiation: the selected oval frosts MORE than the
  // clear pill interior (+5.5px, tapering to its own sharp rim), so
  // background shapes stay visible through it but softened.
  float frostPx =
      u_frost * pow(e, 0.8); // Morphe bubble: zero extra frost, sharp zoom
  vec2 frostUv = vec2(frostPx) / u_widget;

  // 13-tap frost: centre + 6 @ 0.55r + 6 @ r (rotated 30 degrees).
  vec3 col = texture(u_texture, sampleUv).rgb * 0.14;
  for (int k = 0; k < 6; k++) {
    float a = float(k) * 1.0471976;
    vec2 dir1 = vec2(cos(a), sin(a));
    vec2 dir2 = vec2(cos(a + 0.5235988), sin(a + 0.5235988));
    col += texture(u_texture, sampleUv + dir1 * frostUv * 0.55).rgb * 0.08;
    col += texture(u_texture, sampleUv + dir2 * frostUv).rgb * 0.0633;
  }

  // Dispersion: recombine the three refracted rays. Each channel is
  // sampled at its own Snell-displaced position, so white text/shapes
  // passing through the bevel split into red/green/blue ghosts whose
  // separation is (bendB - bendR) * bevel — proportional to the local
  // bending, ~3px at the rim, sub-pixel by mid-bevel, exactly zero in
  // the flat interior. Blend weight also follows the bend (the old
  // constant 0.60 mix painted fringe even where nothing bent), and
  // the sharp rays replace the frosted sample only where bending is
  // real, which is also where frost has already tapered to ~0.
  float disperseW = max(smoothstep(0.02, 0.35, bend),
                        smoothstep(0.02, 0.35, selBend) * selMask);
  vec3 rays = vec3(texture(u_texture, sampleUvR).r,
                   texture(u_texture, sampleUv).g,
                   texture(u_texture, sampleUvB).b);
  col = mix(col, rays, disperseW);

  // Vibrancy + adaptive luminance tone-map + chrome darkening
  // (interior darker, rim bright), all BEFORE highlights.
  float lum = dot(col, vec3(0.299, 0.587, 0.114));
  // Dart already applied Eclipse's 1.6 saturation matrix to the
  // backdrop; only a whisper more here (was 1.16 — double saturation
  // pushed colours neon and fought the clear Instagram interior).
  col = mix(vec3(lum), col, 1.0); // vibrance 1.24 already in Dart matrix
  // Morphe tint: dark tintColor at ~0.16 alpha, rising toward 0.42
  // only where backdrop is as bright as the white text on the glass
  // (contrastTint). Sharp text, readable icons, no frost needed.
  float adaptiveTint =
      max(0.16, mix(0.16, 0.42, smoothstep(0.35, 0.90, lum)));
  col = mix(col, vec3(0.102, 0.110, 0.133), adaptiveTint);
  // Selected bubble (Morphe): crystal-clear white translucent fill
  // 0.07 over the zoomed sharp backdrop — NOT frosted, NOT darkened,
  // NOT desaturated. Top dome gloss sells the droplet.
  col = mix(col, vec3(0.96, 0.97, 0.99), selMask * 0.07);
  float selRelY = clamp((p.y - (u_sel_center.y - selHalf.y)) /
                            max(u_sel_size.y, 1.0), 0.0, 1.0);
  float selDome = 1.0 - smoothstep(0.0, 0.38, selRelY);
  col = mix(col, vec3(1.0), selMask * selDome * selDome * 0.14 * u_reflect);

  // Fresnel reflection, Schlick: F = F0 + (1-F0)(1-cosI)^5 with
  // F0 = ((1.5-1)/(1.5+1))^2 = 0.04. Near-normal interior reflects
  // ~4%; the grazing bevel reflects toward 100%. Reflection itself
  // does not disperse (angle is wavelength-independent), so the
  // highlight stays white — only transmitted light splits.
  float fresnel = 0.04 + 0.96 * pow(1.0 - cosT, 5.0);
  vec2 lightDir = normalize(vec2(-0.7, -0.7));
  float facing = clamp(dot(n, lightDir), 0.0, 1.0);
  float facing2 = clamp(dot(n, -lightDir), 0.0, 1.0);
  col += band * pow(facing, 1.6) * (0.35 + 0.85 * fresnel) * u_reflect;
  col += band * pow(facing2, 2.4) * (0.12 + 0.30 * fresnel) * u_reflect;

  // Tight specular glint: half-vector against the tilted bevel
  // normal (normal leans outward by the bevel slope).
  vec3 n3 = normalize(vec3(n * slope, 1.0));
  vec3 halfVec = normalize(normalize(vec3(lightDir, 1.4)) + vec3(0, 0, 1));
  float spec = pow(clamp(dot(n3, halfVec), 0.0, 1.0), 48.0);
  col += band * spec * fresnel * 1.6 * u_reflect;

  // Rim line on the edge, lit side strongest, Fresnel-scaled.
  float rim = 1.0 - smoothstep(0.4, 2.6, abs(d + 0.7));
  col += rim * (0.18 + 0.50 * fresnel) * (0.55 + 0.45 * facing) * u_reflect;

  // Selected oval rim: its own specular edge line, lit side strongest.
  float selFacing =
      clamp(dot(selN, normalize(vec2(-0.7, -0.7))), 0.0, 1.0);
  float selRim = (1.0 - smoothstep(0.3, 2.2, abs(selD + 0.5))) * u_sel_strength;
  col += selRim * (0.10 + 0.28 * selFacing) * u_reflect;

  // Morphe unified gloss: soft top dome reflection + bottom bounce,
  // in-shader (Dart no longer paints a streak over lens surfaces).
  float relY = clamp(p.y / max(u_widget.y, 1.0), 0.0, 1.0);
  float topDome = 1.0 - smoothstep(0.0, 0.40, relY);
  col = mix(col, vec3(1.0), topDome * topDome * 0.13 * u_reflect);
  float botT = smoothstep(0.70, 1.0, relY);
  col += vec3(0.92, 0.94, 0.98) * botT * botT * 0.07 * u_reflect;

  // Warm caustic where light exits the far side.
  col += band * pow(facing2, 3.0) * vec3(0.16, 0.11, 0.04) * u_reflect;

  frag_color = vec4(col, 1.0);
}
