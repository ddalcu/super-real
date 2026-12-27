// Copyright (C) 2026 David Dalcu. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
//! Eyeballs with their cornea, and what the lids carry with them: the shade they cast on the eye, the pink inner corner and
//! the tears.
const std = @import("std");
const types = @import("types.zig");
const base = @import("mesh_base.zig");
const skin = @import("mesh_skin.zig");
const camera = @import("camera.zig");
const V = base.V;
const splat = base.splat;
const float = base.float;
const Orb = skin.Orb;

const around = 40;
/// Ring angles from the gaze, denser where the cornea meets the white.
const ring_knots = [_][2]f32{ .{ 0, 0 }, .{ 8, 26 }, .{ 13, 33 }, .{ 20, 62 }, .{ ring_count, 112 } };
const ring_count = 25;

/// Both eyeballs in one part, looking along +z.
pub fn balls(arena: base.Allocator) !base.Mesh {
    var m = base.Mesh{ .arena = arena };
    for (types.eye_center) |center| {
        const pole = try m.vertex(@as(V, center) + V{ 0, 0, skin.eyeball(0) }, .{ 0, 0 }, 0);
        for (1..ring_count + 1) |r| {
            const off = base.curve(&ring_knots, float(r)) * base.deg;
            for (0..around) |i| {
                const turn = std.math.tau * float(i) / around;
                const d = V{ @sin(off) * @cos(turn), @sin(off) * @sin(turn), @cos(off) };
                _ = try m.vertex(@as(V, center) + d * splat(skin.eyeball(off)), .{ d[0], d[1] }, 0);
            }
        }
        for (0..around) |i| {
            const j = (i + 1) % around;
            const first = pole + 1;
            try m.triangle(pole, first + @as(u32, @intCast(i)), first + @as(u32, @intCast(j)));
            for (0..ring_count - 1) |r| {
                const a: u32 = @intCast(first + r * around);
                const b = a + around;
                const p: u32 = @intCast(i);
                const q: u32 = @intCast(j);
                try m.quad(a + p, b + p, b + q, a + q);
            }
        }
    }
    try m.computeNormals();
    return m;
}

/// What a vertex of the tear part belongs to, in Static.aux.
const Kind = enum(u32) { film, shade, flesh };
pub const Tears = struct {
    mesh: base.Mesh,
    /// The skin vertex that carries each vertex, so everything here follows the lids.
    lid: []const u32,
};
/// Drawn without depth writes, so the order counts: shade, then flesh, then tears.
pub fn tears(arena: base.Allocator, head: *const skin.Skin) !Tears {
    var b = Builder{ .mesh = .{ .arena = arena }, .at = head.mesh.pos.items };
    for (head.slits[1..], 0..) |slit, eye| {
        try b.shade(eye, slit.strips[1]);
        try b.rim(eye, &slit, head.id);
        try b.film(eye, slit.strips[0]);
        try b.corner(eye, slit.strips[0]);
    }
    try b.mesh.computeNormals();
    return .{ .mesh = b.mesh, .lid = b.lid.items };
}

const Builder = struct {
    mesh: base.Mesh,
    lid: std.ArrayList(u32) = .empty,
    at: []const V,

    fn add(b: *Builder, p: V, uv: [2]f32, kind: Kind, lid: u32) !void {
        _ = try b.mesh.vertex(p, uv, float(@backingInt(kind)));
        try b.lid.append(b.mesh.arena, lid);
    }
    /// Joins the last `rows` x `cols` vertices, facing the viewer when columns run to the right and rows upward.
    fn join(b: *Builder, rows: usize, cols: usize, flip: bool) !void {
        const first = b.mesh.pos.items.len - rows * cols;
        for (0..rows - 1) |r| for (0..cols - 1) |c| {
            const i: u32 = @intCast(first + r * cols + c);
            const n: u32 = @intCast(cols);
            if (flip) try b.mesh.quad(i, i + n, i + n + 1, i + 1) else try b.mesh.quad(i, i + 1, i + n + 1, i + n);
        };
    }

    /// A sheet hanging from the upper lid over the eyeball. The vertex shader lays it onto the eye as it turns.
    /// uv = 0 at the outer corner to 1 at the inner one, mm below the lid.
    fn shade(b: *Builder, eye: usize, strip: []const [8]u32) !void {
        const rows = 11;
        for (0..rows) |r| for (strip, 0..) |ids, i| {
            const below = -4.5 + 10 * float(r) / (rows - 1);
            var o = Orb.from(eye, seen(eye, b.at[ids[0]]));
            o.up -= below / types.eye_radius;
            o.far = skin.eyeball(skin.offGaze(o)) + 0.08;
            const along = float(i) / float(strip.len - 1);
            try b.add(o.point(eye), .{ if (eye == 0) along else 1 - along, below }, .shade, ids[0]);
        };
        try b.join(rows, strip.len, true);
    }

    /// The place on the eyeball right behind a lid edge, as the camera of the front photo sees it.
    fn seen(eye: usize, edge: V) V {
        const p = edge - @as(V, types.eye_center[eye]);
        const away = base.unit(edge - camera.restPosition());
        const along = base.dot(p, away);
        const inside = along * along - base.dot(p, p) + types.eye_radius * types.eye_radius;
        return edge - away * splat(along + @sqrt(@max(0, inside)));
    }

    /// The moist pink edge of the lower lid, lying over its skin. uv.y = how much it covers.
    fn rim(b: *Builder, eye: usize, slit: *const skin.Slit, id: [][skin.cols]u32) !void {
        const strip = slit.strips[0];
        const cover = [_]f32{ 1, 1, 0.8, 0.3, 0 };
        for (cover, 0..) |c, r| for (strip, 0..) |ids, i| {
            const v = if (r < 3) ids[2 - r] else id[slit.row + 2 - r][slit.first + i];
            const out = base.unit(b.at[v] - @as(V, types.eye_center[eye]));
            const along = float(i) / float(strip.len - 1);
            try b.add(b.at[v] + (out + V{ 0, 0.5, 0 }) * splat(0.05), .{ if (eye == 0) along else 1 - along, c }, .flesh, v);
        };
        try b.join(cover.len, strip.len, true);
    }

    /// The caruncle and the drops beside it, on the line where the lids meet.
    fn corner(b: *Builder, eye: usize, strip: []const [8]u32) !void {
        const Spot = struct { mm: f32, wide: f32, high: f32, kind: Kind };
        // From the inner corner toward the iris, read off the front photo.
        const spots = [2][3]Spot{
            .{ .{ .mm = 3.7, .wide = 1.5, .high = 0.62, .kind = .flesh }, .{ .mm = 3.6, .wide = 1.0, .high = 0.3, .kind = .film }, .{ .mm = 7.1, .wide = 0.36, .high = 0.36, .kind = .film } },
            .{ .{ .mm = 3.0, .wide = 1.5, .high = 0.62, .kind = .flesh }, .{ .mm = 2.9, .wide = 1.0, .high = 0.3, .kind = .film }, .{ .mm = 4.8, .wide = 0.36, .high = 0.36, .kind = .film } },
        };
        for (spots[eye]) |spot| {
            var left = spot.mm;
            var k: usize = 1;
            const at = while (true) : (k += 1) { // walk along the lid
                const from = b.at[inner(strip, eye, k - 1)];
                const to = b.at[inner(strip, eye, k)];
                const step = base.length(to - from);
                if (left < step or k + 1 == strip.len) break .{ .p = base.mix(from, to, left / step), .along = base.unit(to - from), .lid = inner(strip, eye, k) };
                left -= step;
            };
            const out = base.unit(camera.restPosition() - at.p);
            const up = base.unit(base.cross(out, at.along)) * splat(if (eye == 0) -1 else 1);
            try b.dome(at.p + up * splat(0.15) + out * splat(0.1), .{ at.along * splat(spot.wide), up * splat(spot.high), out * splat(@min(spot.high, 0.45)) }, spot.kind, at.lid);
        }
    }
    /// Lid vertices counted from the inner corner.
    fn inner(strip: []const [8]u32, eye: usize, k: usize) u32 {
        return strip[if (eye == 0) strip.len - 1 - k else k][0];
    }
    /// The front half of an ellipsoid. uv.y = 1 in the middle, 0 at the outline.
    fn dome(b: *Builder, center: V, axes: [3]V, kind: Kind, lid: u32) !void {
        const rings = 4;
        const cols = 13;
        const right_handed = base.dot(base.cross(axes[0], axes[1]), axes[2]) > 0;
        const top: u32 = @intCast(b.mesh.pos.items.len);
        try b.add(center + axes[2], .{ 1, 1 }, kind, lid);
        for (1..rings + 1) |r| for (0..cols) |c| {
            const off = std.math.pi / 2.0 * float(r) / rings;
            const turn = std.math.tau * float(c) / (cols - 1);
            const p = center + axes[0] * splat(@sin(off) * @cos(turn)) + axes[1] * splat(@sin(off) * @sin(turn)) + axes[2] * splat(@cos(off));
            try b.add(p, .{ 1, @cos(off) }, kind, lid);
        };
        try b.join(rings, cols, right_handed);
        for (1..cols) |c| {
            const i = top + @as(u32, @intCast(c));
            if (right_handed) try b.mesh.triangle(top, i, i + 1) else try b.mesh.triangle(top, i + 1, i);
        }
    }

    /// The bead of tears along the lower lid. uv.x = how much it shines, uv.y = 0 on the lid to 0.5 in its middle to 0 on the eye.
    fn film(b: *Builder, eye: usize, strip: []const [8]u32) !void {
        const across = 6;
        var along: f32 = 0;
        for (strip, 0..) |ids, i| {
            if (i > 0) along += base.length(b.at[ids[2]] - b.at[strip[i - 1][2]]);
            const edge = b.at[ids[2]];
            var o = Orb.from(eye, b.at[ids[2]]);
            const ball = skin.eyeball(skin.offGaze(o));
            // It ends where the lid leaves the eyeball.
            const ends = base.clamp01(float(@min(i, strip.len - 1 - i)) / 4.0) * base.step(1.2, 0.5, o.far - ball);
            o.up += 0.28 / 12.5 * ends;
            o.far = skin.eyeball(skin.offGaze(o)) + 0.04;
            for (0..across) |k| {
                const t = float(k) / (across - 1);
                const bulge = V{ 0, 0.4, 0.9 } * splat(0.1 * @sin(std.math.pi * t) * ends);
                try b.add(base.mix(edge, o.point(eye), t) + bulge, .{ 0.1, @min(t, 1 - t) * ends }, .film, ids[2]);
            }
        }
        try b.join(strip.len, across, true);
    }
};
