// Copyright (C) 2026 David Dalcu. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
//! Morph targets for every types.Channel, computed from the rest shape and the place of each vertex in the topology.
//! Everything hangs on the live geometry: the loops of lips and lids, the ears and the landmarks. Sizes and directions follow
//! pictures of his expressions.
const std = @import("std");
const types = @import("types.zig");
const fit = @import("fit.zig");
const base = @import("mesh_base.zig");
const skin = @import("mesh_skin.zig");
const V = base.V;
const splat = base.splat;
const step = base.step;
const bell = base.bell;
const mix = base.mix;
const float = base.float;
const pow = std.math.pow;
const marks = fit.landmarks;
const Channel = types.Channel;

/// Opening turns the jaw about a line 14 mm in front of the ear canals, while that line itself glides forward and down on the skull.
const hinge = V{ 0, -20, -79 };
const jaw_angle = 0.19;
const jaw_glide = V{ 0, -2, 7 };

/// How far a point that belongs to the jaw moves.
pub fn swingJaw(p: V, weight: f32) V {
    const c = @cos(jaw_angle * weight);
    const s = @sin(jaw_angle * weight);
    const q = p - hinge;
    return V{ q[0], q[1] * c - q[2] * s, q[2] * c + q[1] * s } - q + jaw_glide * splat(weight);
}

/// Position of a skin vertex relative to the features that move.
const Spot = struct {
    p: V,
    normal: V,
    /// Toward the surface without its folds.
    smooth: V,
    side: f32, // -1 left, 1 right
    x: f32, // distance from the middle of the face
    s: f32, // -1..1 from one mouth corner to the other
    v: f32, // mm above the line of the lips
    red: f32, // height of the red of this lip here
    dent: f32, // mm that the closed lips dip here below their smooth line: the upper lip presses into the lower one
    upper: bool,
    lower: bool,
    /// Behind the edge of the lips: 0 on it, 1 where the pocket ends.
    inside: f32,
    /// 0 at the ears, which stay with the skull.
    free: f32,
    /// 0 on the lid that slides under the fold, 1 from the hem of the fold up.
    brow: f32,

    /// How far the lips part at this place, 1 in the middle and 0 at the corners. The higher `taper`, the more pointed the corners.
    /// The lower lip hangs in a wide U.
    fn part(q: Spot, taper: f32, reach: f32) f32 {
        if (@abs(q.s) >= 1) return 0;
        return pow(f32, 1 - pow(f32, @abs(q.s), if (q.lower) 2.8 else 2), mix(taper, 2, step(0, 14, @abs(q.v)))) * step(reach, 0, @abs(q.v));
    }
    /// Pull on the mouth corner of one side (-1 or 1).
    fn corner(q: Spot, side: f32) f32 {
        const s = q.s * side;
        if (s <= 0) return 0;
        const along = if (s < 1) pow(f32, s, 1.6) else bell((s - 1) * 1.8);
        return along * bell(q.v / 17);
    }
    fn onSide(q: Spot, side: f32) f32 {
        return step(-9, 9, q.p[0] * side);
    }
    fn at(q: Spot, x: f32, y: f32, w: f32, h: f32) f32 {
        return bell((q.x - x) / w) * bell((q.p[1] - y) / h);
    }
};

fn offset(channel: Channel, q: Spot) V {
    const sign = q.side;
    const out = V{ sign, 0, 0 };
    const up = V{ 0, 1, 0 };
    const forward = V{ 0, 0, 1 };
    const far = @abs(q.s);
    return switch (channel) {
        .blink_l, .blink_r, .squint_l, .squint_r => splat(0), // see Eye
        .brow_up_l, .brow_up_r => {
            const side: f32 = if (channel == .brow_up_l) -1 else 1;
            // As in the picture with raised brows: the fold over the eye comes along, the skin between the brows and the temples stay.
            const w = step(3, 18, q.p[0] * side) * q.brow * step(60, 22, q.p[1]) * step(66, 48, q.x);
            return V{ 0, 8, -1.2 } * splat(w);
        },
        .brow_down => {
            const w = q.brow * step(50, 18, q.p[1]) * step(50, 2, q.x); // most in the middle, as in the picture with lowered brows
            const between = q.at(0, 12, 15, 13);
            return (up * splat(-4.6) + forward * splat(1.4)) * splat(w) - out * splat(1.9 * q.brow * q.at(28, 18, 16, 18)) + (up * splat(-0.8) + forward * splat(0.9)) * splat(between);
        },
        .smile_l, .smile_r => {
            const side: f32 = if (channel == .smile_l) -1 else 1;
            if (q.p[0] * side < 0) return splat(0);
            // Corner, fold and the skin around them slide up and out as one, as measured in the picture of a grin.
            const aside = step(2, 24, q.x) * step(54, 28, q.x) * bell((q.v - 3) / 25);
            const lift = step(if (q.v < 0) 12 else 7, 28, q.x) * step(63, 37, q.x) * bell((q.v + 4) / @as(f32, if (q.v > -4) 29 else 23));
            var d = V{ side * 3 * aside, 4.6 * lift, -2.2 * aside };
            // That pushes the cheek forward, which rounds it, more than up.
            d += q.normal * splat(1.2 * q.at(43, -36, 15, 17));
            d += V{ side * 0.4, 0.4, 0 } * splat(q.at(20, -42, 7, 9)); // nostril wing
            return d + q.smooth * splat(0.3 * step(0.85, 1.1, far) * bell(q.v / 20));
        },
        .frown => {
            // As in the picture of a frown: the skin below the corners sinks and takes the lips along, the middle of the chin goes up.
            const beside = step(5, 24, q.x) * step(54, 40, q.x) * bell((q.p[1] + 90) / 21);
            const lips = step(48, 10, q.x) * bell((q.p[1] + 60) / 13);
            const corner = (if (far < 1) far * far * far else bell((far - 1) * 4)) * bell(q.v / 7);
            return V{ sign * 0.6 * q.at(42, -86, 12, 16), -3.1 * beside - 0.6 * lips - 3 * corner, 0 } + V{ 0, 2, 0.7 } * splat(q.at(0, -94, 11, 12));
        },
        .cheek_raise => V{ sign * 0.6, 4.4, 1.5 } * splat(q.at(38, -24, 16, 13) * (1 - step(-6, 0, q.p[1]))),
        .nose_wrinkle => {
            const wing = marks.nose[6];
            // Skin bunches up on the bridge, in folds that rise toward the middle.
            const bridge = q.at(0, -9, 13, 9);
            const waves = 1.6 * @abs(@cos((q.p[1] + 9 + 0.35 * q.x) * std.math.pi / 5.2)) - 1; // round ridges, sharp valleys
            var d = q.normal * splat(bridge * (1.1 * waves + 0.4)) - up * splat(1.2 * q.at(0, 11, 13, 9));
            d += V{ sign * 0.9, 3.6, -0.5 } * splat(q.at(wing[0] - 1, wing[1] + 5, 8, 9)); // nostril wing
            d += V{ sign * 0.4, 2.8, 0.9 } * splat(q.at(wing[0] + 9, wing[1] + 12, 9, 12)); // cheek beside it
            if (!q.lower) d += V{ 0, 2.4, 0.4 } * splat(q.at(13, -60, 13, 9) * step(-2, 3, q.v));
            return d;
        },
        .jaw_open => {
            // How much skin goes along, as measured in the pictures: nothing at the cheekbone, all of it at the chin, nothing at
            // the throat (by the angle below the hinge) and little on the sides of the jaw. In between the cheeks grow longer and
            // the skin under the chin folds.
            const below = std.math.atan2(hinge[1] - q.p[1], q.p[2] - hinge[2]) / base.deg;
            const cheek = step(17, 46, below) * step(58, 24, q.x);
            const throat = step(80, 64, below);
            const open = q.part(0.5, 1e6);
            const w = if (q.lower) mix(cheek, 1, open) else if (q.upper) cheek * (1 - open) else cheek;
            var d = swingJaw(q.p, w * throat);
            // The upper lip barely tightens. The lower one is pulled off the teeth and shows more red.
            if (q.upper) d[1] += 0.7 * q.part(0.6, 14);
            if (q.lower) d[1] -= (1.5 + 2.8 * step(0, -q.red - 1, q.v)) * open * step(-30, -q.red - 1, q.v);
            // Corners and cheeks are drawn in, which pulls the folds beside them flat.
            d[0] -= sign * 4.5 * bell((far - 1) * 1.9) * bell(q.v / @as(f32, if (q.v > 0) 9 else 18));
            const stretched = cheek * (1 - cheek) * 4 * step(0.8, 1.3, far);
            if (q.lower) d[1] += 1.4 * q.dent * step(-q.red - 8, 0, q.v);
            d += q.smooth * splat(0.6 * stretched) - q.normal * splat(1.6 * stretched);
            // The skin between chin and throat has too much room now and sags.
            d[1] -= 3 * throat * (1 - throat) * 4 * step(60, 30, q.x) * step(0, -20, q.p[2]);
            return d;
        },
        .lips_pucker => {
            // The whole mouth region gathers toward the middle, so the pull fades out over the cheeks.
            const height = bell(q.v / @as(f32, if (q.v > 0) 17 else 24));
            const gather = if (far < 1) far else step(1.75, 1, far);
            const lips = bell(q.v / @as(f32, if (q.v > 0) 11 else 13));
            const push = 7.2 * (1 - 0.7 * q.inside) * (if (far < 1) 1 - 0.38 * far * far else 0.62 * step(2.1, 1, far));
            // Measured in the picture of an oo: the mouth sinks over the teeth, and the lips roll out until two to three times as
            // much red shows. Beside the middle they close what 0.3 of the jaw opens (as rig.zig pairs them), which leaves a small round hole.
            const high = @abs(q.v);
            const roll = step(0, q.red, high) * step(q.red + @as(f32, if (q.upper) 10 else 17), q.red, high) * @max(0, 1 - far * far);
            const edge = q.part(0.5, 8);
            const side = step(0.1, 0.5, far);
            const swell = if (q.upper) 4.2 * roll - 2.2 * side * edge else if (q.lower) -4.4 * roll + (0.8 + 3 * side) * edge else 0;
            const folds = q.smooth * splat(0.7 * step(0.9, 1.2, far) * step(2.35, 1.6, far) * bell(q.v / 30));
            return V{ -10.5 * sign * gather * height, swell - 2.3 * lips * step(2.1, 1, far), push * lips } + folds;
        },
        .lips_wide => (V{ sign * 6.0, 0.8, -3.6 } * splat(q.corner(sign))) - up * splat(0.14 * q.v * bell(q.v / 7) * step(1.9, 1.0, far)),
        .lips_press => {
            // The red rolls in until a narrow edge is left. The skin around follows and swells a little.
            const left = 1.5;
            const v = @abs(q.v);
            const t = if (q.red > 0.01) @min(1, v / q.red) else 1;
            const pull = @max(0, q.red - left) * t * step(q.red + 13, q.red, v);
            const roll = 3.2 * (1 - q.inside) * step(q.red + 1.5, 0, v) * @min(1, 0.35 + q.red / 3);
            const swollen = 0.7 * bell((v - q.red - 4) / 3.5);
            return V{ 0, if (q.v > 0) -pull else pull, swollen - roll } * splat(step(1.3, 0.85, far));
        },
        .upper_lip_up => if (q.lower) splat(0) else V{ 0, 5.2, 0.6 } * splat(q.part(1.3, 24) * step(-1, 0, q.v)),
        .lower_lip_down => if (q.upper) splat(0) else V{ 0, -5.6, -0.4 } * splat(q.part(1.3, 26) * step(1, 0, q.v)) + up * splat(0.8 * q.dent * step(-q.red - 8, 0, q.v)),
        .lower_lip_in => if (q.upper) splat(0) else V{ 0, 1.4, -6.0 } * splat(q.part(1.3, 15) * step(1, 0, q.v)),
    };
}

/// Adds all channels to the skin and hands the motion of the lower lids to the tears.
pub fn build(gpa: base.Allocator, head: *skin.Skin, tears: *base.Mesh, lid: []const u32, mouth: *base.Mesh, jaw_weight: []const f32) !void {
    const arena = head.mesh.arena;
    const ears = [2]Ear{ .find(head, -1), .find(head, 1) };
    const spots = try locate(arena, head, &ears);
    const delta = try arena.alloc(V, spots.len);
    const film = try arena.alloc(V, lid.len);
    const eyes = [2]Eye{ .init(head, 0, delta), .init(head, 1, delta) };
    for (std.enums.values(Channel)) |channel| {
        for (delta, spots) |*d, spot| d.* = if (spot.free > 0) offset(channel, spot) * splat(spot.free) else splat(0);
        switch (channel) {
            .blink_l => eyes[0].blink(),
            .blink_r => eyes[1].blink(),
            .squint_l => eyes[0].squint(),
            .squint_r => eyes[1].squint(),
            .smile_l => eyes[0].raiseLower(0.8),
            .smile_r => eyes[1].raiseLower(0.8),
            else => {},
        }
        // Fields fade out slowly. Taking a hair off every offset ends them early, without an edge.
        for (delta) |*d| d.* *= splat(@max(0, 1 - 0.03 / @max(base.length(d.*), 1e-6)));
        try head.mesh.morph(gpa, channel, delta);
        for (film, lid) |*f, i| f.* = delta[i];
        try tears.morph(gpa, channel, film);
    }
    const swing = try arena.alloc(V, jaw_weight.len);
    for (swing, mouth.pos.items, jaw_weight) |*d, p, w| d.* = swingJaw(p, w);
    try mouth.morph(gpa, .jaw_open, swing);
}

const Ear = struct {
    center: V,
    size: V,
    fn find(head: *const skin.Skin, side: f32) Ear {
        var low: V = splat(1e9);
        var high: V = splat(-1e9);
        for (head.mesh.pos.items[head.ears[0]..head.ears[1]]) |p| if (p[0] * side > 0) {
            low = @min(low, p);
            high = @max(high, p);
        };
        return .{ .center = (low + high) * splat(0.5), .size = (high - low) * splat(0.5) };
    }
};

fn locate(arena: base.Allocator, head: *const skin.Skin, ears: *const [2]Ear) ![]Spot {
    const rest = head.mesh.pos.items;
    const lips = &head.slits[0];
    const line = lips.strips[0];
    const left = rest[line[0][0]];
    const right = rest[line[line.len - 1][0]];
    // Outline of the red from the left corner to the right one.
    var top: [9][2]f32 = undefined;
    var bottom: [7][2]f32 = undefined;
    for (&top, [_]usize{ 13, 0, 1, 2, 3, 4, 5, 6, 7 }) |*o, i| o.* = marks.lipsOuter[i][0..2].*;
    for (&bottom, [_]usize{ 13, 12, 11, 10, 9, 8, 7 }) |*o, i| o.* = marks.lipsOuter[i][0..2].*;
    const smooth = try unfold(arena, head);
    const spots = try arena.alloc(Spot, rest.len);
    for (spots, head.tags.items, 0..) |*q, tag, vertex| {
        // The inside of the lips moves with their edge.
        const like = if (tag.region == .lip) lips.strips[if (tag.side > 0) 1 else 0][tag.col - lips.first][0] else vertex;
        const p = rest[like];
        var i: usize = 1;
        while (i < line.len - 1 and rest[line[i][0]][0] < p[0]) i += 1;
        const a = rest[line[i - 1][0]];
        const b = rest[line[i][0]];
        const y = mix(a[1], b[1], base.clamp01((p[0] - a[0]) / (b[0] - a[0])));
        const v = if (tag.region == .lip) 0 else p[1] - y;
        const ear = &ears[if (p[0] > 0) 1 else 0];
        const from_ear = @sqrt(pow(f32, (p[1] - ear.center[1]) / ear.size[1], 2) + pow(f32, (p[2] - ear.center[2]) / ear.size[2], 2));
        const s = 2 * (p[0] - left[0]) / (right[0] - left[0]) - 1;
        var smooth_line = [2]f32{ 0, 0 };
        for (line) |l| {
            const w = bell((rest[l[0]][0] - p[0]) / 12);
            smooth_line = .{ smooth_line[0] + w * rest[l[0]][1], smooth_line[1] + w };
        }
        const above = if (tag.region == .lip) tag.side > 0 else tag.row > skin.mouth_row;
        q.* = .{
            .p = p,
            .normal = head.mesh.normal[like],
            .smooth = smooth[like],
            .side = if (p[0] < 0) -1 else 1,
            .x = @abs(p[0]),
            .s = s,
            .v = v,
            .red = @max(0, if (above) base.curve(&top, p[0]) - y else y - base.curve(&bottom, p[0])),
            .dent = if (@abs(s) < 1) (smooth_line[0] / smooth_line[1] - y) * step(1, 0.6, @abs(s)) else 0,
            .upper = @abs(s) < 1 and above,
            .lower = @abs(s) < 1 and !above,
            .inside = if (tag.region == .lip) float(tag.depth) / float(lips.depth) else 0,
            .free = if (tag.region == .ear or p[2] < ear.center[2]) 0 else step(1.12, 1.9, from_ear),
            .brow = step(-3, 6, p[1]) * browMask(head, tag),
        };
    }
    return spots;
}
fn browMask(head: *const skin.Skin, tag: skin.Tag) f32 {
    if (tag.region == .lid) return 0;
    for (head.slits[1..]) |slit| if (tag.col + Eye.beside > slit.first and tag.col < slit.last + Eye.beside and tag.row >= skin.eye_row) {
        const near = step(Eye.beside, 0, float(@max(slit.first -| tag.col, tag.col -| slit.last)));
        return 1 - near * step(skin.crease_row + 3, skin.crease_row - 1, float(tag.row - skin.eye_row));
    };
    return 1;
}

/// From each cheek vertex to where it would lie if the skin were pulled tight.
fn unfold(arena: base.Allocator, head: *const skin.Skin) ![]V {
    const rest = head.mesh.pos.items;
    var now = try arena.dupe(V, rest);
    var next = try arena.dupe(V, rest);
    const lips = &head.slits[0];
    for (0..30) |_| {
        for (skin.mouth_row - 34..skin.mouth_row + 30) |r| for (0..2) |side| for (0..28) |k| {
            const c = if (side == 0) lips.first - 1 - k else lips.last + 1 + k;
            next[head.id[r][c]] = (now[head.id[r - 1][c]] + now[head.id[r + 1][c]] + now[head.id[r][c - 1]] + now[head.id[r][c + 1]]) * splat(0.25);
        };
        std.mem.swap([]V, &now, &next);
    }
    for (now, rest) |*n, p| n.* -= p;
    return now;
}

const Orb = skin.Orb;
/// mm along the eyeball, as an angle.
const mm = 1.0 / 14.0;

/// The skin around one eye, by column of the grid and rows up or down from the slit between the lids.
const Eye = struct {
    head: *const skin.Skin,
    rest: []const V,
    slit: *const skin.Slit,
    index: usize,
    delta: []V,
    /// The row where the heavy fold over the eye hangs lowest.
    hem: usize,

    const beside = 8; // columns past each corner that still move
    const below = 16;
    /// Rows from the hem up that a closing lid pulls along. The skin above has to stay, for the brow hairs hold on to it (hair.zig).
    const pulled = 5;

    fn init(head: *const skin.Skin, index: usize, delta: []V) Eye {
        var e = Eye{ .head = head, .rest = head.mesh.pos.items, .slit = &head.slits[1 + index], .index = index, .delta = delta, .hem = skin.crease_row };
        const middle = (e.slit.first + e.slit.last) / 2;
        for (skin.crease_row..skin.brow_row) |k| {
            if (e.rest[e.vertex(middle, true, k)][1] < e.rest[e.vertex(middle, true, e.hem)][1]) e.hem = k;
        }
        return e;
    }
    fn inSlit(e: Eye, c: usize) bool {
        return c >= e.slit.first and c <= e.slit.last;
    }
    fn vertex(e: Eye, c: usize, up: bool, k: usize) u32 {
        if (k == 0 and e.inSlit(c)) return e.slit.strips[@intFromBool(up)][c - e.slit.first][0];
        return e.head.id[if (up) skin.eye_row + k else skin.eye_row - k][c];
    }
    fn at(e: Eye, c: usize, up: bool, k: usize) Orb {
        return .from(e.index, e.rest[e.vertex(c, up, k)]);
    }
    /// 0 at the corners and past them, 1 where the eye is wide open.
    fn opening(e: Eye, c: usize) f32 {
        return if (e.inSlit(c)) step(0, 0.26, e.at(c, true, 0).up - e.at(c, false, 0).up) else 0;
    }
    /// Returns where the vertex ends up, which is a bit further out if it would touch the eye.
    fn move(e: Eye, c: usize, up: bool, k: usize, wanted: Orb) Orb {
        const v = e.vertex(c, up, k);
        const to = clear(e.index, e.rest[v], wanted);
        e.delta[v] += to.point(e.index) - e.rest[v];
        return to;
    }
    /// Moves the edge of a lid and the inside along with it. Away from the eyeball the front of the inside goes a bit further, to
    /// clear the cornea on the way, and its root stays. The lower lid needs less: a wide open eye runs the blink backward, which
    /// must not sink it. `tuck` below 1 folds the inside flat.
    fn moveEdge(e: Eye, c: usize, up: bool, wanted: Orb, tuck: f32) void {
        const from = e.at(c, up, 0);
        const to = e.move(c, up, 0, wanted);
        const follows: [skin.strip_rows]f32 = if (up) .{ 1, 1.7, 0.6, 0 } else .{ 0.6, 1, 0.6, 0 };
        for (e.slit.strips[@intFromBool(up)][c - e.slit.first][1 .. e.slit.depth + 1], follows) |w, follow| {
            const o = Orb.from(e.index, e.rest[w]);
            var goal = Orb{ .side = to.side + o.side - from.side, .up = to.up + tuck * (o.up - from.up), .far = o.far + follow * (to.far - from.far) };
            if (follow >= 1) goal = clear(e.index, e.rest[w], goal);
            goal.far = @min(goal.far, to.far); // or it would show through the slit
            e.delta[w] += goal.point(e.index) - e.rest[w];
        }
    }

    /// Lower lid and the bag under it, pushed up over the eyeball by `lift` mm.
    fn raiseLower(e: Eye, lift: f32) void {
        for (e.slit.first + 1..e.slit.last) |c| for (0..below) |k| {
            var o = e.at(c, false, k);
            o.up += lift * mm * e.opening(c) * step(below, 1, float(k));
            if (k == 0) e.moveEdge(c, false, o, 1) else _ = e.move(c, false, k, o);
        };
    }

    /// The lower lid and its bag go up, the upper lid and its fold come down as one: at 0.6 as in the picture of a squint, and at
    /// 1 far enough to shut the eye together with half a blink, which is the rig's quick blink.
    fn squint(e: Eye) void {
        e.raiseLower(1.5);
        for (e.slit.first + 1..e.slit.last) |c| for (0..e.hem + pulled) |k| {
            var o = e.at(c, true, k);
            o.up -= 2.4 * mm * e.opening(c) * step(float(e.hem + pulled), float(e.hem), float(k));
            if (k == 0) e.moveEdge(c, true, o, 1) else _ = e.move(c, true, k, o);
        };
    }

    /// Depth of the skin of the lower lid at height y.
    fn depth(e: Eye, c: usize, y: f32) f32 {
        var above_y = e.rest[e.vertex(c, false, 0)];
        for (1..below + 4) |k| {
            const p = e.rest[e.vertex(c, false, k)];
            if (p[1] < y) return mix(p[2], above_y[2], base.clamp01((y - p[1]) / (above_y[1] - p[1])));
            above_y = p;
        }
        return above_y[2];
    }

    /// Eyes closed as in the picture with closed eyes. Both edges meet, without overlap, on the line of the picture. He squints
    /// a little at rest, so the lower lid has to slide down over its bag for that, and the skin tucked under the fold is pulled
    /// out over the eyeball. A thin rim of the lower edge stays in view.
    fn blink(e: Eye) void {
        const seam = 0.5; // mm the edges sink into the skin where they meet
        const rim = 0.25; // mm between the outer edges
        const last = e.hem + pulled;
        var line: [2][closed_lines[0].len][2]f32 = undefined; // height and depth by x
        for (closed_lines[e.index], 0..) |px, i| {
            const p: [3]f32 = skin.throughPixel(px);
            for (&line, 1..) |*l, axis| l[i] = .{ p[0], p[axis] };
        }
        for (e.slit.first - beside..e.slit.last + beside + 1) |c| {
            const across = (float(c) - float(e.slit.first)) / float(e.slit.last - e.slit.first);
            const along = if (e.index == 0) across else 1 - across;
            const near = step(beside, 0, float(@max(e.slit.first -| c, c -| e.slit.last)));
            const start = e.rest[e.vertex(std.math.clamp(c, e.slit.first, e.slit.last), false, 0)];
            var meet = V{ start[0], base.curve(&line[0], start[0]), base.curve(&line[1], start[0]) - seam };
            if (e.inSlit(c)) { // both edges go out where the upper one has to, to clear the cornea on its way
                const upper = Orb.from(e.index, meet + V{ 0, rim, 0 });
                meet = (Orb{ .side = upper.side, .up = upper.up, .far = clear(e.index, e.rest[e.vertex(c, true, 0)], upper).far }).point(e.index) - V{ 0, rim, 0 };
            }
            const sink = (start[1] - meet[1]) * near;

            const top = e.rest[e.vertex(c, false, 0)][1];
            const floor = e.rest[e.vertex(c, false, below)][1];
            for (0..below) |k| {
                const p = e.rest[e.vertex(c, false, k)];
                const y = p[1] - sink * pow(f32, base.clamp01((p[1] - floor) / (top - floor)), 1.5);
                const slid = Orb.from(e.index, .{ p[0], y, mix(p[2], e.depth(c, y) - seam * step(3, 0, float(k)), near) });
                if (k == 0 and e.inSlit(c)) e.moveEdge(c, false, .from(e.index, meet), 1) else _ = e.move(c, false, k, slid);
            }

            const edge = Orb.from(e.index, meet + V{ 0, rim, 0 });
            const corner = Orb.from(e.index, start);
            const end = e.at(c, true, last);
            var length: [skin.brow_row + 4]f32 = undefined;
            length[0] = 0;
            const crease = 0.24 * step(0, 0.25, along) * step(1.05, 0.7, along) + 0.06; // of the way from the edge to the last row
            for (1..last + 1) |k| length[k] = length[k - 1] + base.length(e.rest[e.vertex(c, true, k)] - e.rest[e.vertex(c, true, k - 1)]);
            for (1..last) |k| {
                var to = e.at(c, true, k);
                // At and beside the corners the skin follows the edge, and the fold comes down to it.
                const t = near * (1 - pow(f32, float(k) / float(last), 6));
                to = .{ .side = to.side + t * (edge.side - corner.side), .up = to.up + t * (edge.up - corner.up), .far = to.far + t * (edge.far - corner.far) };
                if (e.inSlit(c)) {
                    // Up from the edge, over the curve of the eyeball, and out to the fold. The skin from the hem of the fold up hangs
                    // over the crease, and what lies dark inside the fold at rest stays pleated behind it.
                    const fold = k >= e.hem;
                    const s = if (fold)
                        mix(crease - 0.03, 1, (length[k] - length[e.hem]) / (length[last] - length[e.hem]))
                    else if (k > skin.crease_row) crease else crease * float(k) / skin.crease_row;
                    const wide = step(0, 0.16, along) * step(1, 0.88, along);
                    var o = Orb{ .side = mix(edge.side, end.side, s), .up = mix(edge.up, end.up, s), .far = 0 };
                    const ball = mix(edge.far, @max(14.3, skin.eyeball(skin.offGaze(o)) + 1.3), step(0, 0.8, s));
                    o.far = mix(ball, @max(ball, end.far), step(0.5, 1, s)) + if (fold) 0.9 * step(1, 0.5, s) else 0;
                    to = blend(to, o, wide);
                }
                _ = e.move(c, true, k, to);
            }
            if (c > e.slit.first and c < e.slit.last) e.moveEdge(c, true, edge, 0.4); // the corners belong to the lower lid
        }
    }
};
/// Where the lids meet in the picture with closed eyes, in pixels from left to right.
const closed_lines = [2][11][2]f32{
    .{ .{ 402, 446 }, .{ 412, 449.7 }, .{ 422, 451.2 }, .{ 432, 451.9 }, .{ 442, 451.9 }, .{ 452, 451.5 }, .{ 463, 450.3 }, .{ 473, 447.9 }, .{ 483, 445.7 }, .{ 493, 444 }, .{ 503, 443.6 } },
    .{ .{ 615, 446.2 }, .{ 625, 447.1 }, .{ 635, 450 }, .{ 644, 452.6 }, .{ 654, 455 }, .{ 664, 456.6 }, .{ 674, 457.4 }, .{ 684, 457.5 }, .{ 693, 456.7 }, .{ 703, 454.5 }, .{ 713, 451 } },
};
fn blend(a: Orb, b: Orb, t: f32) Orb {
    return .{ .side = mix(a.side, b.side, t), .up = mix(a.up, b.up, t), .far = mix(a.far, b.far, t) };
}

/// Lid surface kept in front of the eyeball. Morphs move in straight lines, so the end point also has to stand off far enough
/// for the way there to clear the cornea.
const lid_gap = 0.45;
fn clear(eye: usize, from: V, to: Orb) Orb {
    var out = to;
    for (0..10) |_| {
        var short: f32 = 0;
        for (1..9) |j| {
            const o = Orb.from(eye, mix(from, out.point(eye), float(j) / 8));
            short = @max(short, (skin.eyeball(skin.offGaze(o)) + lid_gap - o.far) * 8 / float(j));
        }
        if (short <= 0.001) break;
        out.far += 0.7 * short;
    }
    return out;
}
