// Copyright (C) 2026 David Dalcu. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
//! How much of the sky and ground each skin vertex sees past the rest of him, computed once from the rest pose.
//! Darkens under the chin, behind the ears, in the eye sockets and inside the collar.
const std = @import("std");
const types = @import("types.zig");

const V = @Vector(3, f32);
const directions = 64;
const size = 256;

/// Multiplies the occlusion of `skin`, which describes the first vertices, by the open share of the sky around each one.
pub fn apply(scratch: std.mem.Allocator, vertices: []const types.Vertex, skin: []types.Static, triangles: []const u32) !void {
    const points = try scratch.alloc(Point, vertices.len);
    const heights = try scratch.create([size * size]f32);
    const seen = try scratch.alloc([2]f32, skin.len);
    @memset(seen, .{ 0, 1e-6 });

    var lo: V = @splat(std.math.inf(f32));
    var hi: V = @splat(-std.math.inf(f32));
    for (vertices[0..skin.len]) |v| {
        lo = @min(lo, @as(V, v.pos));
        hi = @max(hi, @as(V, v.pos));
    }
    const center = (lo + hi) * @as(V, @splat(0.5));
    const cell = @sqrt(dot(hi - lo, hi - lo)) / (size - 4);

    for (0..directions) |i| look(i, center, cell, points, vertices, triangles, heights, seen);
    for (skin, seen, vertices[0..skin.len]) |*s, share, v| {
        // The upper rows of a lid are tucked away behind the fold. They must not bring the darkness of the crease along when he
        // blinks, while the rows that show at rest keep it. In the lid tile v runs from the lash edge to the crease.
        const lid = s.uv[1] > 0.875 and s.uv[0] > 0.25 and s.uv[0] < 0.5;
        const up = (s.uv[1] * 2048 - 1800) / 240;
        // At rest the lips are shut and their lining sees nothing, but it shows when they open. The first row behind the
        // edge keeps its darkness, or the line between shut lips would glow.
        const lining = s.ao < 0.4 and v.pos[1] < -50;
        const floor: f32 = if (lid) 0.15 + 0.55 * least(most(2 * up - 1, 0), 1) else if (lining) 0.6 else 0;
        // In the photos the collar stands off further and light still reaches the sides and the hollow of the neck.
        const open = share[0] / share[1];
        const neck = least(most((-118 - v.pos[1]) / 12, 0), 1);
        s.ao *= most(open + 0.8 * neck * (0.62 - open), floor);
    }
}
const Point = struct { x: f32, y: f32, z: f32 };

/// Adds the light from direction i. Not inlined: a browser swaps in its optimized code only when a function is called again.
noinline fn look(i: usize, center: V, cell: f32, points: []Point, vertices: []const types.Vertex, triangles: []const u32, heights: *[size * size]f32, seen: [][2]f32) void {
    // Evenly spread over the sphere.
    const up = 1 - (2 * @as(f32, @floatFromInt(i)) + 1) / directions;
    const angle = @as(f32, @floatFromInt(i)) * 2.399963;
    const ring = @sqrt(1 - up * up);
    const d = V{ ring * @cos(angle), up, ring * @sin(angle) };
    const side = V{ -@sin(angle), 0, @cos(angle) };
    const other = V{ d[1] * side[2], d[2] * side[0] - d[0] * side[2], -d[1] * side[0] };

    for (points, vertices) |*p, v| {
        const q = @as(V, v.pos) - center;
        p.* = .{ .x = dot(q, side) / cell + size / 2, .y = dot(q, other) / cell + size / 2, .z = dot(q, d) };
    }
    @memset(heights, -std.math.inf(f32));
    var t: usize = 0;
    while (t < triangles.len) : (t += 3) raster(heights, points[triangles[t]], points[triangles[t + 1]], points[triangles[t + 2]]);

    for (points[0..seen.len], vertices[0..seen.len], seen) |p, v, *s| {
        const facing = dot(v.normal, d);
        if (facing <= 0) continue;
        s[1] += facing;
        // Look from 1.5 mm above the skin, so it does not shade itself.
        const x = p.x + 1.5 * dot(v.normal, side) / cell - 0.5;
        const y = p.y + 1.5 * dot(v.normal, other) / cell - 0.5;
        const z = p.z + 1.5 * facing + 1;
        const at = @as(usize, @trunc(y)) * size + @as(usize, @trunc(x));
        const fx = x - @trunc(x);
        const fy = y - @trunc(y);
        const share = @Vector(4, f32){ (1 - fx) * (1 - fy), fx * (1 - fy), (1 - fx) * fy, fx * fy };
        const around = @Vector(4, f32){ heights[at], heights[at + 1], heights[at + size], heights[at + size + 1] };
        s[0] += facing * @reduce(.Add, @select(f32, around <= @as(@Vector(4, f32), @splat(z)), share, @as(@Vector(4, f32), @splat(0))));
    }
}

fn dot(a: V, b: V) f32 {
    return @reduce(.Add, a * b);
}

/// @min and @max of single numbers are library calls in WASM.
fn least(a: f32, b: f32) f32 {
    return if (a < b) a else b;
}
fn most(a: f32, b: f32) f32 {
    return if (a > b) a else b;
}

/// Keeps the highest point over each cell the triangle covers.
fn raster(heights: *[size * size]f32, a: anytype, b: @TypeOf(a), c: @TypeOf(a)) void {
    const x0 = most(@ceil(least(least(a.x, b.x), c.x) - 0.5), 0);
    const x1 = least(@floor(most(most(a.x, b.x), c.x) - 0.5), size - 1);
    const y0 = most(@ceil(least(least(a.y, b.y), c.y) - 0.5), 0);
    const y1 = least(@floor(most(most(a.y, b.y), c.y) - 0.5), size - 1);
    if (x0 > x1 or y0 > y1) return;
    const area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    if (@abs(area) < 1e-9) return;
    const sx = (c.y - a.y) / area;
    const sy = -(c.x - a.x) / area;
    const tx = -(b.y - a.y) / area;
    const ty = (b.x - a.x) / area;
    var y = y0;
    while (y <= y1) : (y += 1) {
        const row = @as(usize, @trunc(y)) * size;
        var x = x0;
        while (x <= x1) : (x += 1) {
            const px = x + 0.5 - a.x;
            const py = y + 0.5 - a.y;
            const s = px * sx + py * sy;
            const t = px * tx + py * ty;
            if (s < 0 or t < 0 or s + t > 1) continue;
            const h = &heights[row + @as(usize, @trunc(x))];
            h.* = most(h.*, a.z + s * (b.z - a.z) + t * (c.z - a.z));
        }
    }
}

test "a floor under a roof sees less than one in the open" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const at = struct {
        fn f(x: f32, y: f32, z: f32) types.Vertex {
            return .{ .pos = .{ x, y, z }, .normal = .{ 0, 1, 0 } };
        }
    }.f;
    // Two floor points at x = -100 and 100, and a roof 20 mm above the second.
    const v = [_]types.Vertex{ at(-100, 0, 0), at(100, 0, 0), at(60, 20, -40), at(140, 20, -40), at(140, 20, 40), at(60, 20, 40) };
    var skin: [2]types.Static = @splat(.{ .uv = .{ 0, 0 }, .ao = 1, .aux = 0 });
    try apply(arena.allocator(), &v, &skin, &.{ 2, 3, 4, 2, 4, 5 });
    try std.testing.expectApproxEqAbs(1, skin[0].ao, 0.05);
    try std.testing.expect(skin[1].ao < 0.35);
}
