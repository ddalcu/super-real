// Copyright (C) 2026 David Dalcu. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
//! Both ears from ear.bin, fitted to the photos. Each is a patch of skin that fills the hole in the head grid.
const std = @import("std");
const base = @import("mesh_base.zig");
const skin = @import("mesh_skin.zig");
const V = base.V;
const float = base.float;

/// Vertices on the edge of the patch; they come first and lie on the ring of head vertices.
const columns = 166;
const data: *align(2) const [@embedFile("ear.bin").len]u8 = blk: {
    const bytes align(2) = @embedFile("ear.bin").*;
    break :blk &bytes;
};
const count = std.mem.readInt(u16, data[0..2], .little);
const triangles = std.mem.readInt(u16, data[2..4], .little);
fn part(comptime T: type, comptime first: usize, comptime n: usize) *const [n]T {
    return @ptrCast(@alignCast(data[first..][0 .. n * @sizeOf(T)]));
}
const positions = part([count][3]i16, 4, 2);
const uvs = part([2]u16, 4 + 12 * count, count); // 0..65535 over the tile
const flesh = part([count]u8, 4 + 16 * count, 2); // 1/16 mm to the far side
const nearest = part(u8, 4 + 18 * count, count); // edge vertex that a vertex follows
const follow = part(u8, 4 + 19 * count, count); // how much
const corners = part([3]u16, 4 + 20 * count, triangles);

fn point(side: usize, i: usize) V {
    const p: V = @floatFromInt(@as(@Vector(3, i16), positions[side][i]));
    return p / base.splat(128);
}
/// Where the edge of the ear at x < 0 (0) or x > 0 (1) meets the head, counter-clockwise from its lower front corner.
pub fn foot(side: usize, column: usize) V {
    return point(side, column);
}

/// `ring` lists the head vertices around the hole. The skin near the edge moves with them, so the seam always closes.
pub fn build(s: *skin.Skin, side: usize, ring: []const u32, beyond: []const V) !void {
    _ = beyond;
    std.debug.assert(ring.len == columns);
    const first: u32 = @intCast(s.mesh.pos.items.len);
    for (0..count) |i| {
        const c = nearest[i];
        const gap = s.mesh.pos.items[ring[c]] - point(side, c);
        const p = point(side, i) + gap * base.splat(float(follow[i]) / 255);
        _ = try s.add(p, uv(side, uvs[i]), float(flesh[side][i]) / 16, .{ .region = .ear });
    }
    for (ring, 0..) |v, i| try s.mesh.welds.append(s.mesh.arena, .{ v, first + @as(u32, @intCast(i)) });
    for (corners) |t| {
        const a = first + t[0];
        const b = first + t[1];
        const c = first + t[2];
        if (side == 1) try s.mesh.triangle(a, b, c) else try s.mesh.triangle(a, c, b);
    }
}

/// Tiles of 1024 x 256 texels in the lower right of the skin texture, 8 texels free around each.
fn uv(side: usize, at: [2]u16) [2]f32 {
    return .{
        (2048 + 1024 * float(side) + 8.5 + 1007 * float(at[0]) / 65535) / 4096,
        (1792 + 8.5 + 239 * float(at[1]) / 65535) / 2048,
    };
}
