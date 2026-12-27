// Copyright (C) 2026 David Dalcu. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
//! The outer head surface as one radius per direction from the head center, from the cleaned scan in
//! scan.bin. The same file holds the lip line and both ears.
const std = @import("std");
const base = @import("mesh_base.zig");
const V = base.V;
const deg = base.deg;

pub const center = V{ 0, 0, -80 };

const Window = struct { first: usize, a: f32, e: f32, step: f32, cols: usize, rows: usize };
const whole = Window{ .first = 0, .a = -180, .e = -78, .step = 2, .cols = 181, .rows = 85 };
const front = Window{ .first = whole.cols * whole.rows, .a = -60, .e = -77, .step = 0.5, .cols = 241, .rows = 207 };
/// The neck: `e` is a height in mm here, and the distances are horizontal, from the axis of neck().
const throat = Window{ .first = front.first + front.cols * front.rows, .a = -180, .e = -200, .step = 2, .cols = 181, .rows = 91 };
const lips = throat.first + throat.cols * throat.rows;
pub const ear_columns = 166;
pub const ear_rings = 28;
const ears = lips + front.cols;
const data: *align(2) const [(ears + 2 * ear_columns * ear_rings * 3) * 2]u8 = blk: {
    const bytes align(2) = @embedFile("scan.bin").*;
    break :blk &bytes;
};
fn value(i: usize) f32 {
    return base.float(std.mem.bytesAsSlice(i16, data)[i]);
}

pub fn direction(a: f32, e: f32) V {
    return .{ @cos(e) * @sin(a), @sin(e), @cos(e) * @cos(a) };
}
/// Azimuth and elevation of a point, the inverse of direction().
pub fn angles(p: V) [2]f32 {
    const q = p - center;
    return .{ std.math.atan2(q[0], q[2]), std.math.asin(q[1] / base.length(q)) };
}

fn sample(w: Window, a: f32, e: f32) f32 {
    const x = std.math.clamp((a - w.a) / w.step, 0, base.float(w.cols) - 1.001);
    const y = std.math.clamp((e - w.e) / w.step, 0, base.float(w.rows) - 1.001);
    const c: usize = @intFromFloat(x);
    const r: usize = @intFromFloat(y);
    var lines: [4]f32 = undefined;
    for (&lines, 0..) |*line, j| {
        const at = w.first + (std.math.clamp(r + j, 1, w.rows) - 1) * w.cols;
        line.* = base.catmull(f32, value(at + (c -| 1)), value(at + c), value(at + c + 1), value(at + @min(c + 2, w.cols - 1)), x - base.float(c));
    }
    return base.catmull(f32, lines[0], lines[1], lines[2], lines[3], y - base.float(r)) / 128;
}

/// The skin in the given direction from the head center.
pub fn point(a: f32, e: f32) V {
    const x = a / deg;
    const y = e / deg;
    const inside = base.step(60, 54, @abs(x)) * base.step(26, 21, y);
    const near = if (inside > 0) sample(front, x, y) else 0;
    const far = if (inside < 1) sample(whole, x, y) else 0;
    // Below eye level the file stores the distance from the vertical axis: the neck runs almost along the rays.
    const p = center + direction(a, e) * base.splat(base.mix(far, near, inside) / @cos(@min(e, 0)));
    const nape = base.step(100, 122, @abs(x)) * base.step(-20, -32, p[1]);
    return if (nape > 0) base.mix(p, neck(a, p[1]), nape) else p;
}
/// Elevation where the skin goes over from point() to neck(). It is higher at the back.
pub fn neckTop(a: f32) f32 {
    return (-62 + 18 * base.step(122, 165, @abs(a) / deg)) * deg;
}
/// The neck at a height in mm, by azimuth about an axis that leans back with it. Above the neck that is the axis of the head.
pub fn neck(a: f32, y: f32) V {
    const r = sample(throat, a / deg, y);
    return .{ @sin(a) * r, y, center[2] + lean(y) + @cos(a) * r };
}
fn lean(y: f32) f32 {
    const t = @max(0, -105 - y);
    return -0.5 * t * t / (t + 15);
}

/// The skin below or above the point center + q: along the ray on the head, at the same height on the neck, which leans away from the rays.
/// For everything that has to sit on the head; leaves out the ears and lids.
pub fn along(q: V) V {
    const at = angles(center + q);
    const top = neckTop(at[0]);
    const low = base.step(top + 10 * deg, top, at[1]);
    const head = point(at[0], at[1]);
    if (low == 0) return head;
    const y = @max(q[1], throat.e);
    return base.mix(head, neck(std.math.atan2(q[0], q[2] - lean(y)), y), low);
}

/// Elevation of the line where the closed lips meet.
pub fn lipLine(a: f32) f32 {
    const x = std.math.clamp((a / deg - front.a) / front.step, 0, base.float(front.cols) - 1.001);
    const c: usize = @intFromFloat(x);
    return base.mix(value(lips + c), value(lips + c + 1), x - base.float(c)) / 256 * deg;
}

/// A point of the left (0) or right (1) ear: columns run around it, rings from the canal to where it leaves the head.
pub fn earPoint(side: usize, column: usize, ring: usize) V {
    const at = ears + ((side * ear_columns + column) * ear_rings + ring) * 3;
    return V{ value(at), value(at + 1), value(at + 2) } / base.splat(128);
}
