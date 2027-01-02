#include <flutter/runtime_effect.glsl>

// EchoGlass v2 liquid glass.
//
// This is a faithful translation of the Morphe liquid-glass shader
// (MorpheApp/morphe-patches, extensions/.../patches/liquidglass/,
// GPL-3.0) from Android AGSL to Flutter GLSL: same SDF rounded-box
// geometry, same Snell refraction with Cauchy per-channel dispersion,
// same Schlick Fresnel, same parameter values (blur 0 by default,
// refraction shift 19dp, bevel band min(44% height, 30.8dp),
// dispersion 3.55dp, gloss 92%, vibrance 124%, dark tint #1A1C22 at
// 20% with contrast rise, selected bubble = white 0.07 fill + 7.2%
// zoom lens, droplet pull). Morphe cannot be pasted literally (it is
// Kotlin/AGSL over a recorded RenderNode); the logic and numbers are
// carried over 1:1 and credited here and in the README.
//
// Difference that matters: Morphe samples a recorded backdrop; we
// sample a captured image of the content behind the glass
// (RepaintBoundary.toImageSync of the pill region + margin). Regular
// fragment-shader painting works on every Android GPU/renderer,
// unlike ImageFilter.shader backdrop filters, which silently did not
// run on the target device in v1.x (pill rendered transparent).
//
// 1.0.13 — large-panel ("clarity") path reworked with mechanisms
// studied in LiquidDroid (NiladriHazra/LiquidDroid, Apache-2.0,
// library/glass/src/lens.wgsl + material.rs), translated, not
// copied: size-matched recipes (their Clear Large for broad panes
// vs Regular Small/Medium orbs), circular-sag rim rolloff with a
// capped peak displacement so bending concentrates at the lip and
// the interior stays calm, a wide 4-tap scatter sample mixed under
// the sharp sample, a narrow edge-gloss strip that strengthens at
// the sides, luminance/chroma-separated grading (gentle saturation,
// small white lift on dark scenes), and a press-contact light spot
// that brightens the transmitted colour and deepens refraction
// near the finger. Their live recorded backdrop (Compose layer
// recording, Android 15+) does not transfer to Flutter — the
// captured-backdrop route above stays. Clarity 0 (orbs, rail,
// chips) is the untouched 1.0.6 Morphe recipe.
//
// Uniform layout (floats in order):
//   u_size      widget size (logical px)
//   u_img_size  captured image size (logical px)
//   u_offset    widget origin inside captured image (logical px)
//   u_radius    corner radius
//   u_frost     frost radius px (0 = Morphe clear; ramps at high %)
//   u_sel_center/u_sel_size/u_sel_on  selected-tab zoom lens
//   u_tint      tint strength 0..1 (song-theme tint amount)
//   u_tint_rgb  song-theme tint colour
uniform vec2 u_size;
uniform vec2 u_img_size;
uniform vec2 u_offset;
uniform float u_radius;
uniform float u_frost;
uniform vec2 u_sel_center;
uniform vec2 u_sel_size;
uniform float u_sel_on;
uniform float u_tint;
uniform vec3 u_tint_rgb;
uniform float u_tint_strength;
uniform float u_clarity;
// Press contact: xy = centre in widget px, z = intensity 0..1
// (LiquidDroid contact spot). Zero when not pressed.
uniform vec3 u_contact;
uniform sampler2D u_texture;

out vec4 frag_color;

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

// Snell deviation tan(theta - theta'), per-channel IOR = dispersion.
float snellBend(float sinT, float cosT, float ior) {
  float sinT2 = sinT / ior;
  float cosT2 = sqrt(max(1.0 - sinT2 * sinT2, 0.0));
  return (sinT * cosT2 - cosT * sinT2) /
         max(cosT * cosT2 + sinT * sinT2, 0.001);
}

vec3 sampleAt(vec2 widgetP) {
  // Clamp in image pixels (LiquidDroid clamps to its clip rect so a
  // pane never samples a stale texel; our capture is the full
  // backdrop, so the image edge is the honest bound).
  vec2 px = clamp(widgetP + u_offset, vec2(0.5), u_img_size - 0.5);
  return texture(u_texture, px / u_img_size).rgb;
}

// Circular sag from the inside of the boundary (LiquidDroid
// rolloff): 1 at the lip, easing to 0 at bevel depth with a
// lens-like profile — steep only right at the rim.
float sagRolloff(float inside, float bevel) {
  float v = 1.0 - clamp(inside / max(bevel, 0.0001), 0.0, 1.0);
  return v * v / (1.0 + sqrt(max(0.0, 1.0 - v * v)));
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 center = u_size * 0.5;
  float r = min(u_radius, min(center.x, center.y));
  float d = sdRoundBox(p - center, center, r);
  float inside = max(-d, 0.0);

  // Morphe BAR band: min(44% of height, 30.8dp).
  // Clarity (LiquidDroid Clear Large): bevel min(half-short, 20dp)
  // — a narrow lip on a broad pane, so bending concentrates at the
  // rim instead of lensing the whole panel (1.0.12's 52dp band).
  float halfShort = min(center.x, center.y);
  float bevelOrb = clamp(min(u_size.y * 0.44, 30.8), 6.0, 30.8);
  float bevelClear = clamp(min(halfShort * 0.5, 20.0), 6.0, 20.0);
  float bevel = mix(bevelOrb, bevelClear, u_clarity);
  float e = clamp(inside / bevel, 0.0, 1.0); // 0 rim, 1 interior

  // Press-contact spot (LiquidDroid): a soft gaussian disk at the
  // finger; `front` weights the rim facing the contact, where
  // reflected light and refraction deepen together.
  float spot = 0.0;
  float front = 0.0;
  vec2 contactDelta = u_contact.xy - p;
  float contactReach = max(0.5, min(1.5 * halfShort, 80.0));
  if (u_contact.z > 0.001) {
    float d2 = dot(contactDelta, contactDelta) /
               (contactReach * contactReach);
    spot = u_contact.z * exp2(-0.564 * d2) *
           (1.0 - smoothstep(3.5, 5.0, d2));
  }

  float eps = 2.0;
  vec2 grad = vec2(
      sdRoundBox(p + vec2(eps, 0.0) - center, center, r) -
          sdRoundBox(p - vec2(eps, 0.0) - center, center, r),
      sdRoundBox(p + vec2(0.0, eps) - center, center, r) -
          sdRoundBox(p - vec2(0.0, eps) - center, center, r));
  vec2 n = grad / max(length(grad), 0.001);
  front = spot * clamp(0.5 - dot(n, contactDelta) / contactReach, 0.0, 1.0);

  // Superellipse bevel profile -> slope -> Snell (Morphe/Apple model).
  float pp = 3.0;
  float h = pow(max(1.0 - pow(1.0 - e, pp), 0.0001), 1.0 / pp);
  float slope = pow(1.0 - e, pp - 1.0) / max(pow(h, pp - 1.0), 0.02);
  slope *= 1.35;
  float sinT = slope / sqrt(1.0 + slope * slope);
  float cosT = 1.0 / sqrt(1.0 + slope * slope);
  float bendR = snellBend(sinT, cosT, 1.475);
  float bendG = snellBend(sinT, cosT, 1.515);
  float bendB = snellBend(sinT, cosT, 1.555);

  // Physics: displacement = tan(theta - theta') * glass thickness.
  // Morphe peak shift 19dp at rim; peak Snell bend ~1.14 at grazing
  // incidence, so effective glass thickness = 19 / 1.14 = 16.7dp.
  float thickness = 20.0;
  float shift = thickness;
  vec2 dispG = n * bendG * shift;
  vec2 dispR = n * bendR * shift;
  vec2 dispB = n * bendB * shift;

  // Clarity displacement (LiquidDroid Clear Large): circular-sag
  // profile, peak capped by pane size (their min(60, half-short),
  // scaled to our captured backdrop), per-channel spread keeps
  // real dispersion at the lip. Press deepens it near the finger.
  float sag = sagRolloff(inside, bevel);
  float peak = clamp(halfShort * 0.6, 20.0, 36.0) * (1.0 + front * 0.17);
  dispG = mix(dispG, n * peak * sag, u_clarity);
  dispR = mix(dispR, n * peak * sag * 0.955, u_clarity);
  dispB = mix(dispB, n * peak * sag * 1.045, u_clarity);

  // Droplet pull (Morphe pullY ~0.055): slight interior magnification.
  float pullY = 0.055;
  float pullX = pullY * min(1.0, (center.y * 1.45) / max(center.x, 1.0));
  vec2 pull = (p - center) * vec2(pullX, pullY);

  // Selected bubble: white translucent zoom lens (7.2%), own bevel.
  vec2 selHalf = max(u_sel_size * 0.5, vec2(1.0));
  float selR = min(selHalf.x, selHalf.y);
  float selD = sdRoundBox(p - u_sel_center, selHalf, selR);
  float selMask = u_sel_on * (1.0 - smoothstep(-1.0, 1.0, selD));
  float selBevel = clamp(u_sel_size.y * 0.30, 8.0, 20.0);
  float selE = clamp(max(-selD, 0.0) / selBevel, 0.0, 1.0);
  vec2 selGrad = vec2(
      sdRoundBox(p + vec2(eps, 0.0) - u_sel_center, selHalf, selR) -
          sdRoundBox(p - vec2(eps, 0.0) - u_sel_center, selHalf, selR),
      sdRoundBox(p + vec2(0.0, eps) - u_sel_center, selHalf, selR) -
          sdRoundBox(p - vec2(0.0, eps) - u_sel_center, selHalf, selR));
  vec2 selN = selGrad / max(length(selGrad), 0.001);
  float selH = pow(max(1.0 - pow(1.0 - selE, pp), 0.0001), 1.0 / pp);
  float selSlope =
      pow(1.0 - selE, pp - 1.0) / max(pow(selH, pp - 1.0), 0.02) * 0.9;
  float selSin = selSlope / sqrt(1.0 + selSlope * selSlope);
  float selCos = 1.0 / sqrt(1.0 + selSlope * selSlope);
  float selShift = 9.0 / 1.14;
  vec2 selDispG = selN * snellBend(selSin, selCos, 1.515) * selShift * selMask;
  vec2 selDispR = selN * snellBend(selSin, selCos, 1.475) * selShift * selMask;
  vec2 selDispB = selN * snellBend(selSin, selCos, 1.555) * selShift * selMask;

  vec2 base = p - pull;
  vec2 zoomed = u_sel_center + (base - u_sel_center) * 0.928;
  base = mix(base, zoomed, selMask);

  vec2 pG = base + dispG + selDispG;
  vec2 pR = base + dispR + selDispR;
  vec2 pB = base + dispB + selDispB;

  // Frost (only at high glass %; Morphe default blur = 0).
  // Frost taps (1.0.4): dense gaussian rings over a downscaled
  // capture. Sparse rings stamped repeated ghost copies of text;
  // many small weighted taps + pre-blurred capture = clean frost.
  float frostPx = u_frost * pow(e, 0.8) * 0.55;
  vec3 col;
  if (frostPx > 0.05) {
    col = sampleAt(pG) * 0.20;
    for (int k = 0; k < 8; k++) {
      float a = float(k) * 0.7853982;
      vec2 dir = vec2(cos(a), sin(a));
      col += sampleAt(pG + dir * frostPx * 0.45) * 0.055;
      col += sampleAt(pG + dir * frostPx) * 0.030;
    }
    for (int k = 0; k < 8; k++) {
      float a = float(k) * 0.7853982 + 0.3926991;
      vec2 dir = vec2(cos(a), sin(a));
      col += sampleAt(pG + dir * frostPx * 0.72) * 0.015;
    }
  } else {
    // Dispersion: each channel at its own refracted position.
    col = vec3(sampleAt(pR).r, sampleAt(pG).g, sampleAt(pB).b);
    // Wide scatter sample (LiquidDroid Clear): four diagonal taps
    // mixed under the sharp sample keep low frequencies soft
    // without blurring fine detail. Large panes only.
    if (u_clarity > 0.5 && halfShort > 28.0) {
      vec2 delta = vec2(4.1, 1.9);
      vec2 diag = vec2(delta.y, -delta.x);
      vec3 wide = 0.25 * (sampleAt(pG + delta) + sampleAt(pG - delta) +
                          sampleAt(pG + diag) + sampleAt(pG - diag));
      col = mix(col, wide, 0.27 * u_clarity);
    }
  }

  // Vibrance 124% (Morphe orbs). Clarity grades gentler
  // (LiquidDroid Clear saturation ~1.06-1.18, luminance/chroma
  // separated) so large panes keep the scene's colour honest.
  float lum = dot(col, vec3(0.299, 0.587, 0.114));
  col = mix(vec3(lum), col, mix(1.24, 1.18, u_clarity));

  // Dark tint #1A1C22 at 20%, contrast rise where backdrop is bright
  // (Morphe contrastTint 0.55), blended toward the song-theme tint.
  float tintA = mix(0.20, 0.38, smoothstep(0.35, 0.9, lum));
  // Surfaces that must hold a colour (deep-navy capsule/play,
  // 1.0.6) raise the tint floor; 0 = Morphe recipe unchanged.
  tintA *= mix(1.0, 0.16, u_clarity);
  tintA = max(tintA, u_tint_strength * mix(1.0, 0.55, u_clarity));
  vec3 tintCol = mix(vec3(0.102, 0.110, 0.133), u_tint_rgb, u_tint);
  col = mix(col, tintCol, tintA);

  // Clarity white lift (LiquidDroid Clear veil): a whisper toward
  // white, strongest over dark scenes, so a broad pane reads as
  // glass over the backdrop instead of a dark slab. Never ash:
  // capped at 5% and only on the clarity path.
  col = mix(col, vec3(1.0), u_clarity * 0.05 * (1.0 - lum));

  // Edge gloss (LiquidDroid): a narrow specular strip straddling
  // the silhouette, stronger at the sides, over a diffuse return
  // on the light-facing shoulder. Brightens the transmitted
  // colour rather than painting an opaque perimeter.
  float glossStrip = (1.0 - smoothstep(0.0, 1.5, inside)) *
                     max(0.667, (abs(n.x) + 0.5) * 0.667);
  float glossDiffuse = (1.0 - smoothstep(0.0, 8.0, inside)) *
                       clamp((abs(n.y) - 0.616) / 0.384, 0.0, 1.0);
  float edgeGloss = min(1.0, glossStrip + glossDiffuse * 0.35);
  vec3 exposed = col * 1.267 + vec3(0.20);
  col = mix(col, exposed, edgeGloss * u_clarity * 0.35);

  // Press-contact light (LiquidDroid): the spot dodges the
  // transmitted colour up; the rim facing the finger glints.
  float rimBand = pow(1.0 - e, 2.0);
  float lit = clamp(spot * 0.14 +
                    front * (0.29 * rimBand * rimBand + 0.23 * edgeGloss),
                    0.0, 1.0);
  if (lit > 0.0) {
    col = mix(col, clamp(col * 1.35 + vec3(0.08), vec3(0.0), vec3(1.2)),
              lit);
  }

  // Selected bubble white fill 0.07 + dome gloss.
  col = mix(col, vec3(0.96, 0.97, 0.99), selMask * 0.07);
  float selRelY = clamp((p.y - (u_sel_center.y - selHalf.y)) /
                            max(u_sel_size.y, 1.0), 0.0, 1.0);
  float selDome = 1.0 - smoothstep(0.0, 0.38, selRelY);
  col = mix(col, vec3(1.0), selMask * selDome * selDome * 0.16);

  // Schlick Fresnel + directional rim (gloss 92%).
  float fresnel = 0.04 + 0.96 * pow(1.0 - cosT, 5.0);
  float band = pow(1.0 - e, 2.0);
  vec2 lightDir = normalize(vec2(-0.7, -0.7));
  float facing = clamp(dot(n, lightDir), 0.0, 1.0);
  float facing2 = clamp(dot(n, -lightDir), 0.0, 1.0);
  col += band * pow(facing, 1.6) * (0.30 + 0.80 * fresnel) * mix(0.92, 1.35, u_clarity);
  col += band * pow(facing2, 2.4) * (0.10 + 0.28 * fresnel) * mix(0.92, 1.30, u_clarity);

  // Specular glint on tilted bevel normal.
  vec3 n3 = normalize(vec3(n * slope, 1.0));
  vec3 halfVec = normalize(normalize(vec3(lightDir, 1.4)) + vec3(0, 0, 1));
  float spec = pow(clamp(dot(n3, halfVec), 0.0, 1.0), 48.0);
  col += band * spec * fresnel * 1.5 * 0.92;

  // Bright rim line + selected oval rim.
  float rim = 1.0 - smoothstep(0.4, 2.4, abs(d + 0.7));
  col += rim * (0.16 + 0.45 * fresnel) * (0.55 + 0.45 * facing) * mix(1.0, 1.7, u_clarity);
  float selFacing = clamp(dot(selN, lightDir), 0.0, 1.0);
  float selRim = (1.0 - smoothstep(0.3, 2.0, abs(selD + 0.5))) * u_sel_on;
  col += selRim * (0.10 + 0.26 * selFacing);

  // Top-dome gloss + bottom bounce (Morphe, in-shader).
  float relY = clamp(p.y / max(u_size.y, 1.0), 0.0, 1.0);
  float topDome = 1.0 - smoothstep(0.0, 0.40, relY);
  col = mix(col, vec3(1.0), topDome * topDome * mix(0.07, 0.09, u_clarity) * 0.92);
  float botT = smoothstep(0.70, 1.0, relY);
  col += vec3(0.92, 0.94, 0.98) * botT * botT * 0.06 * 0.92;

  frag_color = vec4(col, 1.0);
}
