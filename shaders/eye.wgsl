// Copyright (C) 2026 David Dalcu. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
// Eyeballs, and what the lids carry over them: shade, the pink inner corner and tears. The mesh only supplies coverage: the
// cornea, iris and pupil are ray traced from frame.eye and frame.gaze. Colors come from eye_tex.
struct Varyings {
  @builtin(position) clip: vec4f,
  @location(0) pos: vec3f,
  @location(1) normal: vec3f,
  @location(2) uv: vec2f,
  @location(3) @interpolate(flat) side: u32,
  @location(4) @interpolate(flat) kind: u32,
}

// mm along the gaze from the eye center. The cornea is a tighter sphere set into the eyeball.
const EYE_RADIUS = 12.0;
const CORNEA_RADIUS = 7.8;
const CORNEA_CENTER = 5.35;
const LIMBUS = 10.45;  // depth where the two spheres meet
const IRIS = 10.0;     // depth of the iris plane
const F0 = 0.025;
// Layout of eye_tex.
const PUPIL = 1.2;
const IRIS_RADIUS = 5.8;
const IRIS_TILE = 6.5;
const WHITE_TILE = 1.04;
const MIRROR = vec2f(100.0, 60.0); // degrees
const GLARE = 80.0;

const SHADE = 1u;
const FLESH = 2u;
const WATERLINE = 3u;

@vertex fn vs(@location(0) pos: vec3f, @location(1) normal: vec3f, @location(2) uv: vec2f, @location(3) ao_aux: vec2f) -> Varyings {
  let side = u32(distance(pos, frame.eye[1].xyz) < distance(pos, frame.eye[0].xyz));
  let kind = u32(ao_aux.y + 0.5);
  var p = pos;
  if (kind == SHADE) { // lay the sheet onto the eye, wherever it looks
    let d = normalize(pos - frame.eye[side].xyz);
    let c = dot(d, frame.gaze[side].xyz);
    let q = CORNEA_RADIUS * CORNEA_RADIUS - CORNEA_CENTER * CORNEA_CENTER * (1.0 - c * c);
    p = frame.eye[side].xyz + d * (max(EYE_RADIUS, CORNEA_CENTER * c + sqrt(q)) + 0.08);
  }
  return Varyings(frame.view_proj * vec4f(p, 1.0), p, normal, uv, side, kind);
}

// `at` runs from -1 to 1 across a tile, y up. `size` = tile size in mm on the surface, which picks the mip level, `sharpen` levels finer.
fn tile(index: vec2f, at: vec2f, size: f32, sharpen: f32) -> vec3f {
  let uv = (index + clamp(at, vec2f(-0.98), vec2f(0.98)) * vec2f(0.5, -0.5) + 0.5) * 0.5;
  return textureSampleLevel(eye_tex, samp, uv, log2(512.0 / (size * frame.params.y)) - sharpen).rgb;
}
// What a wet surface mirrors. A tighter curve squeezes more of the surroundings into a millimetre.
fn mirrored(r: vec3f, radius: f32) -> vec3f {
  let at = vec2f(atan2(r.x, r.z), asin(clamp(r.y, -1.0, 1.0))) * 57.29578 / MIRROR;
  return GLARE * tile(vec2f(1.0), at, radius * 1.75, 1.4);
}
fn fresnel(nv: f32) -> f32 {
  return F0 + (1.0 - F0) * pow(1.0 - nv, 5.0);
}

@fragment fn fs(in: Varyings) -> SceneOut {
  let center = frame.eye[in.side].xyz;
  let gaze = frame.gaze[in.side].xyz;
  let pupil = frame.gaze[in.side].w * 0.75; // the cornea magnifies
  let v = normalize(frame.camera.xyz - in.pos);
  let l = frame.sun_dir.xyz;

  // Where the view ray enters the cornea sphere.
  let p = in.pos - center;
  let o = p - gaze * CORNEA_CENTER;
  let b = dot(o, v);
  let reach = b * b - dot(o, o) + CORNEA_RADIUS * CORNEA_RADIUS;
  let hit = o + v * (sqrt(max(reach, 0.0)) - b);
  let height = dot(hit, gaze) + CORNEA_CENTER;
  let clear = select(0.0, smoothstep(LIMBUS - 0.55, LIMBUS + 0.35, height), reach > 0.0);

  let n_white = normalize(p);
  let n = normalize(mix(n_white, hit / CORNEA_RADIUS, clear));
  let nv = saturate(dot(n, v));

  let right = normalize(cross(vec3f(0.0, 1.0, 0.0), gaze));
  let up = cross(gaze, right);
  let sunlit = sun_shadow(in.pos, n_white);

  let q = vec2f(dot(n_white, right) * (f32(in.side) * 2.0 - 1.0), dot(n_white, up));
  let white = tile(vec2f(0.0, 1.0), q / WHITE_TILE, 2.0 * WHITE_TILE * EYE_RADIUS, 0.6);
  let white_light = white * (ambient(n_white) + frame.sun_color.rgb * (sunlit * saturate(dot(n_white, l) * 0.7 + 0.3) * 0.8));

  // Iris, seen through the cornea. The pupil squeezes the baked pattern outward.
  let bent = refract(-v, hit / CORNEA_RADIUS, 1.0 / 1.336);
  let enter = hit + gaze * CORNEA_CENTER;
  let deep = enter + bent * ((IRIS - height) / min(dot(bent, gaze), -0.1));
  let at = vec2f(dot(deep, right), dot(deep, up));
  let r = length(at);
  let baked = max(PUPIL + (r - pupil) * (IRIS_RADIUS - PUPIL) / (IRIS_RADIUS - pupil), 0.0);
  let iris = tile(vec2f(f32(in.side), 0.0), at * (baked / max(r, 0.01) / IRIS_TILE), 2.0 * IRIS_TILE, 0.6) * smoothstep(pupil - 0.2, pupil + 0.15, r);
  // The cornea focuses the sun onto the far side of the iris.
  let across = vec2f(dot(l, right), dot(l, up));
  let caustic = smoothstep(-0.2, 1.0, dot(at, -across) / IRIS_RADIUS) * 2.5 * saturate(dot(gaze, l) + 0.35);
  let iris_light = iris * (ambient(gaze) + frame.sun_color.rgb * (sunlit * (0.25 * saturate(dot(gaze, l)) + caustic)));

  let body = mix(white_light, iris_light, smoothstep(IRIS_RADIUS + 0.5, IRIS_RADIUS - 0.5, r) * smoothstep(LIMBUS - 0.9, LIMBUS - 0.5, height) * f32(reach > 0.0));
  let f = fresnel(nv);
  let wet = mirrored(reflect(-v, n), mix(EYE_RADIUS, CORNEA_RADIUS, clear)) * f
    + min(frame.sun_color.rgb * sunlit * ggx(n, v, l, 0.12, vec3f(F0)), vec3f(12.0));
  return SceneOut(vec4f(body * (1.0 - f) + wet, 1.0), vec4f(0.0));
}

// Light left on the eye `mm` below the upper lid, `along` from the outer to the inner corner. The colors in eye_tex are divided by the same.
fn shade(mm: f32, along: f32) -> f32 {
  return pow(saturate(mm / 5.0), 1.5) * (0.5 + 0.5 * smoothstep(0.0, 0.28, along));
}

// The tear meniscus curves along the eyeball and much more sharply across the lid.
// Use the strip coordinate across the lid to resolve highlights finer than the mesh normals.
fn waterline(in: Varyings, half_sky: vec3f, footprint: f32) -> vec3f {
  let right = normalize(frame.eye[1].xyz - frame.eye[0].xyz);
  let along = dot(in.pos - frame.eye[in.side].xyz, right); // mm from the eye center
  let phase = select(-1.0, 1.0, in.side == 1u);
  let ripple = sin(along * vec3f(0.83, 1.79, 4.63) + phase * vec3f(-0.51, 0.44, 1.2));
  let slope = along / EYE_RADIUS + dot(ripple.yz, vec2f(0.047, 0.023));
  let dx = slope - dot(half_sky, right);
  let dy = in.uv.x - 0.56 + dot(ripple.xy, vec2f(0.042, 0.018)) - 0.14 * half_sky.y;

  // Widen a subpixel highlight by the pixel footprint and conserve its integrated brightness.
  let width = 0.14;
  let variance = width * width + footprint * footprint / 6.0;
  let rim = width * inverseSqrt(variance) * exp(-dy * dy / variance);
  // A soft streak with a sharper glint. Small ripples interrupt both as the viewpoint changes.
  let sky = 0.13 + 1.8 * exp(-12.0 * dx * dx) + 3.2 * exp(-510.0 * dx * dx);
  let broken = saturate(0.53 + dot(ripple, vec3f(0.29, 0.30, 0.38)));
  return frame.sh[0].rgb * (rim * sky * broken);
}

// Premultiplied, on both targets: whatever covers the eye also covers the skin light behind it.
@fragment fn fs_tear(in: Varyings) -> SceneOut {
  let footprint = fwidth(in.uv.x); // Take derivatives before branching on the mesh kind.
  if (in.kind == SHADE) {
    let dark = 1.0 - shade(in.uv.y, in.uv.x);
    let bounce = vec3f(0.0035, 0.0018, 0.0008) * smoothstep(0.0, 1.0, in.uv.y); // from the skin around
    return SceneOut(vec4f(bounce * dark, dark), vec4f(vec3f(0.0), dark));
  }
  let open = 1.0 - frame.sh[in.side].w; // closed lids hide the wet edge, and only the lashes show
  let v = normalize(frame.camera.xyz - in.pos);
  let n = normalize(in.normal);
  // The bright sky he faces, as one soft spot: the curves are too small for a picture of it.
  let half_sky = normalize(v + vec3f(0.24, 0.34, 0.9));
  let facing = saturate(dot(n, half_sky));
  let gloss = frame.sh[0].rgb * (1.5 * exp((facing - 1.0) * 9.0)) + min(frame.sun_color.rgb * (sun_shadow(in.pos, n) * ggx(n, v, frame.sun_dir.xyz, 0.2, vec3f(F0))), vec3f(8.0));
  if (in.kind == FLESH) {
    let cover = 0.85 * open * smoothstep(0.0, 0.9, in.uv.y);
    let color = vec3f(0.36, 0.26, 0.27) * ambient(n) * (0.4 + 0.6 * smoothstep(0.0, 0.3, in.uv.x)) + gloss * 0.05;
    return SceneOut(vec4f(color * cover, cover), vec4f(vec3f(0.0), cover));
  }
  let film = open * smoothstep(0.0, 0.3, in.uv.y);
  var reflection = gloss;
  if (in.kind == WATERLINE) {
    reflection = gloss * 0.1 + waterline(in, half_sky, footprint);
  } else {
    // The small drops at the inner corner already have curved normals.
    reflection += frame.sh[0].rgb * (2.8 * exp((facing - 1.0) * 90.0));
  }
  return SceneOut(vec4f(reflection * film, 0.12 * film), vec4f(vec3f(0.0), 0.12 * film));
}
