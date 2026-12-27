// Copyright (C) 2026 David Dalcu. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
// Final image: scene + scattered skin light, filmic curve, grain, sRGB encoding.
@group(1) @binding(0) var scene: texture_2d<f32>;
@group(1) @binding(1) var skin: texture_2d<f32>;

@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
  return vec4f(f32(i & 1u) * 4.0 - 1.0, f32(i & 2u) * 2.0 - 1.0, 0.0, 1.0);
}

// Identity up to KNEE, so colors taken from the photos keep their contrast, then a film-like shoulder per channel that turns
// strong orange light golden. photo_to_scene in lighting.wgsl is the inverse.
const KNEE = 0.35;
fn tonemap(x: vec3f) -> vec3f {
  return min(x, 1.0 - (1.0 - KNEE) * exp((KNEE - max(x, vec3f(KNEE))) / (1.0 - KNEE)));
}

fn srgb(c: vec3f) -> vec3f {
  return select(1.055 * pow(c, vec3f(1.0 / 2.4)) - 0.055, 12.92 * c, c <= vec3f(0.0031308));
}

fn hash(p: vec2f) -> f32 {
  let q = fract(p * vec2f(0.1031, 0.1030));
  let r = q + dot(q, q.yx + 33.33);
  return fract((r.x + r.y) * r.x);
}

fn light_at(at: vec2i) -> vec4f {
  let s = textureLoad(skin, at, 0);
  return vec4f(textureLoad(scene, at, 0).rgb + s.rgb, s.a);
}

@fragment fn fs(@builtin(position) p: vec4f) -> @location(0) vec4f {
  let at = vec2i(p.xy);
  // A lens never cuts a head out of the background: soften where the depth of the skin jumps, and nowhere else.
  let center = light_at(at);
  let a = light_at(at - vec2i(1, 0));
  let b = light_at(at + vec2i(1, 0));
  let d = light_at(at - vec2i(0, 1));
  let e = light_at(at + vec2i(0, 1));
  let jump = max(max(max(a.a, b.a), max(d.a, e.a)), center.a) - min(min(min(a.a, b.a), min(d.a, e.a)), center.a);
  let light = select(center.rgb, (2.0 * center.rgb + a.rgb + b.rgb + d.rgb + e.rgb) / 6.0, jump > 15.0);
  let c = srgb(tonemap(light * frame.params.x));
  // Triangular noise, strongest in the midtones; also hides 8 bit banding in the sky.
  let shift = fract(frame.camera.w * 7.13) * 512.0;
  let grain = hash(p.xy + shift) + hash(p.yx + shift + 91.7) - 1.0;
  return vec4f(c + grain * (0.0025 + 0.012 * c * (1.0 - c)), 1.0);
}
