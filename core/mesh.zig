// Copyright (C) 2026 David Dalcu. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
//! All head geometry in rest pose. Parts: 0 skin, 1 both eyeballs, 2 both tear beads, 3 mouth.
const std = @import("std");
pub const types = @import("types.zig");
pub const fit = @import("fit.zig");
const base = @import("mesh_base.zig");
pub const skin = @import("mesh_skin.zig");
const eye = @import("mesh_eye.zig");
const mouth = @import("mesh_mouth.zig");
const morph = @import("mesh_morph.zig");

pub fn build(gpa: std.mem.Allocator) ![]types.Part {
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    const arena = scratch.allocator();

    var head = try skin.build(arena);
    try head.mesh.computeNormals();
    head.mesh.ao = try skin.occlusion(arena, &head);
    var balls = try eye.balls(arena);
    var tears = try eye.tears(arena, &head);
    var inside = try mouth.build(arena);
    const lips = skin.face.point(0, skin.face.lipLine(0)) - base.V{ 0, -72.8, 22.3 }; // mesh_mouth.zig is drawn for lips that meet there
    for (inside.mesh.pos.items) |*p| p.* += lips;
    try morph.build(gpa, &head, &tears.mesh, tears.lid, &inside.mesh, inside.jaw);
    const parts = try gpa.alloc(types.Part, 4);
    parts[0] = try head.mesh.finish(gpa, .skin);
    parts[1] = try balls.finish(gpa, .eyeball);
    parts[2] = try tears.mesh.finish(gpa, .tear);
    parts[3] = try inside.mesh.finish(gpa, .mouth);
    return parts;
}

test "the mesh is sound and no lid cuts into an eyeball during a blink" {
    const t = std.testing;
    var arena: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena.deinit();
    const parts = try build(arena.allocator());
    for (parts) |part| {
        for (part.indices) |i| try t.expect(i < part.vertices.len);
        for (part.vertices, part.statics) |v, s| {
            for (v.pos) |x| try t.expect(@abs(x) < 300); // also false for NaN
            try t.expectApproxEqAbs(1, base.length(v.normal), 1e-3);
            if (part.material == .skin) for (s.uv) |x| try t.expect(x >= 0 and x <= 1);
            try t.expect(s.ao >= 0 and s.ao <= 1);
        }
        for (part.morphs, 0..) |a, i| for (part.morphs[i + 1 ..]) |b| try t.expect(a.channel != b.channel); // deform.zig needs one each
    }
    const head = parts[0];
    const surface = try skin.build(arena.allocator());
    const tags = surface.tags.items;
    try t.expectEqual(@typeInfo(types.Channel).@"enum".field_names.len, head.morphs.len);
    for (head.morphs) |m| if (m.channel == .blink_l or m.channel == .blink_r) {
        const eye_index: usize = if (m.channel == .blink_l) 0 else 1;
        for (0..11) |k| for (m.delta, m.first..) |d, i| {
            if (tags[i].region == .lid and tags[i].depth >= 3) continue; // the end of the pocket is tucked into the eyeball
            const p = @as(base.V, head.vertices[i].pos) + @as(base.V, d) * base.splat(base.float(k) / 10);
            const o = skin.Orb.from(eye_index, p);
            if (base.length(d) > 0 and o.far - skin.eyeball(skin.offGaze(o)) < -0.15) {
                std.debug.print("{t} at {d:.1}: vertex {d} is {d:.2} mm inside the eyeball at {any}\n", .{ m.channel, base.float(k) / 10, i, skin.eyeball(skin.offGaze(o)) - o.far, p });
                return error.LidInsideEyeball;
            }
        };
        // Closed lids meet: the upper edge stops on the lower one, neither short of it nor over it, and the inside stays behind them.
        const slit = surface.slits[1 + eye_index];
        for (slit.strips[0], slit.strips[1]) |low, up| {
            var edge: [2]base.V = undefined;
            for (&edge, [2]u32{ low[0], up[0] }) |*e, v| e.* = @as(base.V, head.vertices[v].pos) + @as(base.V, m.delta[v - m.first]);
            try t.expect(base.length(edge[1] - edge[0]) < 0.4 and edge[1][1] >= edge[0][1]);
            for ([2][]const u32{ low[1 .. slit.depth + 1], up[1 .. slit.depth + 1] }) |inside| for (inside) |v| {
                const p = @as(base.V, head.vertices[v].pos) + @as(base.V, m.delta[v - m.first]);
                try t.expect(skin.Orb.from(eye_index, p).far < skin.Orb.from(eye_index, edge[0]).far + 0.1);
            };
        }
    };
}
