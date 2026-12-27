// Copyright (C) 2026 David Dalcu. Part of super-real, AGPL-3.0 with a credit clause, see NOTICE.
//! Topology and rest shape of the head skin.
//!
//! One grid of rows (elevation) and columns (azimuth) covers head and neck. Three slits run along grid rows: the lips and both
//! eyes. The vertices of a slit exist twice, and from each side a strip of extra rows continues inward: lid margin and lid
//! back, or lip and gum side. A rectangle of cells is left out on each side of the head, and the ear fills it.
const std = @import("std");
const fit = @import("fit.zig");
const types = @import("types.zig");
const base = @import("mesh_base.zig");
pub const face = @import("mesh_face.zig");
const ear = @import("mesh_ear.zig");
const V = base.V;
const splat = base.splat;
const step = base.step;
const bell = base.bell;
const mix = base.mix;
const curve = base.curve;
const deg = base.deg;
const float = base.float;

// --- grid ---
const half = 94;
pub const cols = 2 * half + 1; // the first and last column meet at the back of the head
const inner_eye = 20; // columns from the middle of the face
const mouth_corner = 31;
const outer_eye = 46;
/// Column to azimuth in degrees.
const col_knots = [_][2]f32{ .{ 0, 0 }, .{ inner_eye, 12.1 }, .{ mouth_corner, 19.6 }, .{ outer_eye, 29.75 }, .{ 57, 45 }, .{ 69, 72 }, .{ ear_cols[0], 82 }, .{ ear_cols[1], 108 }, .{ half, 180 } };
const neck_rows = 26;
pub const mouth_row = 64;
pub const eye_row = 120;
/// Row to elevation in degrees.
const row_knots = [_][2]f32{ .{ neck_rows, -62 }, .{ 38, -52 }, .{ 52, -41 }, .{ 59, -37 }, .{ mouth_row, -35.5 }, .{ 69, -34 }, .{ 84, -24.5 }, .{ 97, -16 }, .{ 110, -6 }, .{ eye_row, -0.6 }, .{ 138, 8.5 }, .{ 148, 18 }, .{ 159, 38 }, .{ rows - 1, 90 } };
/// Rows at the sides and the back: evenly past the ears, whose holes lie between ear_rows.
const side_knots = [_][2]f32{ .{ neck_rows, -62 }, .{ ear_rows[0], -50 }, .{ ear_rows[1], 21 }, .{ 159, 45 }, .{ rows - 1, 90 } };
pub const rows = 173;
/// The clothes hide the neck from here on, in mm.
const neck_end: f32 = -200;
// The hole for each ear.
const ear_cols = [2]usize{ 73, 84 };
const ear_rows = [2]usize{ 70, 142 };
const ring_len = 2 * (ear_cols[1] - ear_cols[0] + ear_rows[1] - ear_rows[0]);
comptime {
}

// --- lids ---
/// Rows from the upper lid margin to the crease under the fold, to the hanging edge of the fold, and to the brow.
pub const crease_row = 7;
const fold_row = 10;
pub const brow_row = 18;
pub const lower_rows = 9;
pub const strip_rows = 4;
const lip_rows = 6;

pub const Region = enum(u8) { face, lip, lid, ear };
/// Where a vertex sits in the topology. Masks and lids are built from this, so they survive a change of shape.
pub const Tag = struct {
    region: Region = .face,
    /// Above (1) or below (-1) the slit. Zero on grid vertices that belong to no slit row.
    side: i8 = 0,
    /// Rows inward from the slit, 0 on the slit itself. On the face: the darkness of the nostrils, up to dark_steps.
    depth: u8 = 0,
    row: u16 = 0,
    col: u16 = 0,
};

pub const none = std.math.maxInt(u32);
pub const Slit = struct {
    row: usize,
    first: usize,
    last: usize,
    region: Region,
    depth: usize,
    /// Vertices by [column - first][rows inward], for the lower and the upper side. Both sides share the two corner columns.
    strips: [2][][8]u32 = undefined,
    /// Eyes only: vertices of the upper lid by [column - first][rows up from its edge], with their place in the texture tile.
    lid: [][crease_row + 1]u32 = &.{},
};

pub const Skin = struct {
    mesh: base.Mesh,
    tags: std.ArrayList(Tag) = .empty,
    /// Grid vertex by [row][column]; on a slit row this is the lower side.
    id: [][cols]u32,
    slits: [3]Slit, // lips, left eye, right eye
    /// Smallest and largest ear vertex, both ears together.
    ears: [2]u32 = undefined,

    pub fn add(s: *Skin, p: V, uv: [2]f32, aux: f32, tag: Tag) !u32 {
        try s.tags.append(s.mesh.arena, tag);
        return s.mesh.vertex(p, uv, aux);
    }
    /// The same vertex with another place in the texture.
    fn twin(s: *Skin, i: u32, uv: [2]f32) !u32 {
        const copy = try s.add(s.mesh.pos.items[i], uv, s.mesh.aux.items[i], s.tags.items[i]);
        try s.mesh.welds.append(s.mesh.arena, .{ i, copy });
        return copy;
    }
};

pub fn headUv(p: V) [2]f32 {
    const at = face.angles(p);
    return paramUv(at[0], at[1]);
}
fn paramUv(a: f32, e: f32) [2]f32 {
    return .{ 0.5 + a / std.math.tau, 0.875 * (90 - e / deg) / 172 };
}

/// The neck runs almost along the rays from the head center. Below its top at `v0` it is unrolled by length along the skin instead.
fn neckUv(a: f32, k: usize, v0: f32) [2]f32 {
    return .{ 0.5 + a / std.math.tau, mix(v0, 0.8745, float(k) / neck_rows) };
}
/// Place in the texture tile of an upper lid: s from the outer corner to the inner one, t from the edge to the crease.
fn lidUv(eye: usize, s: f32, t: f32) [2]f32 {
    return .{ (1032 + 512 * float(eye) + 496 * s) / 4096, (1800 + 240 * t) / 2048 };
}
/// 0 at the outer corner of an eye, 1 at the inner one.
fn lidPlace(grid: []const Grid, slit: *const Slit, eye: usize, c: usize) f32 {
    const a = &grid[eye_row].a;
    const along = (a[c] - a[slit.first]) / (a[slit.last] - a[slit.first]);
    return if (eye == 0) along else 1 - along;
}

const Grid = struct { a: [cols]f32, e: [cols]f32, p: [cols]V, uv: [cols][2]f32, dark: [cols]f32 }; // dark: 1 inside a nostril

pub fn build(arena: base.Allocator) !Skin {
    const grid = try arena.alloc(Grid, rows);
    layout(grid);
    spread(grid);

    var s = Skin{
        .mesh = .{ .arena = arena },
        .id = try arena.alloc([cols]u32, rows),
        .slits = .{
            .{ .row = mouth_row, .first = half - mouth_corner, .last = half + mouth_corner, .region = .lip, .depth = lip_rows },
            .{ .row = eye_row, .first = half - outer_eye, .last = half - inner_eye, .region = .lid, .depth = strip_rows },
            .{ .row = eye_row, .first = half + inner_eye, .last = half + outer_eye, .region = .lid, .depth = strip_rows },
        },
    };
    var margins: [2][cols]V = undefined; // upper lid edges
    for (0..2) |eye| shapeLids(grid, &s.slits[1 + eye], eye, &margins[eye]);
    for (0..rows) |r| for (0..cols) |c| {
        grid[r].uv[c] = if (r == rows - 1 or c == 0 or c == cols - 1) paramUv(grid[r].a[c], grid[r].e[c]) else headUv(grid[r].p[c]);
        if (r < neck_rows) grid[r].uv[c] = neckUv(grid[r].a[c], neck_rows - r, paramUv(0, grid[neck_rows].e[c])[1]);
    };
    try nostrils(arena, grid);

    for (0..rows) |r| {
        for (0..cols) |c| {
            s.id[r][c] = none;
            if (inEar(r, c) or r == rows - 1 and c == cols - 1) continue;
            const p = grid[r].p[c];
            const dark = grid[r].dark[c];
            s.id[r][c] = try s.add(p, grid[r].uv[c], mix(thickness(p, r, c), 20, dark), .{ .row = @intCast(r), .col = @intCast(c), .depth = @trunc(dark * dark_steps) });
        }
        for (&s.slits, 0..) |*slit, k| if (slit.row == r) {
            try addStrips(&s, slit, grid, if (k > 0) &margins[k - 1] else null);
        };
    }
    for (s.slits[1..], 0..) |*slit, eye| {
        slit.lid = try arena.alloc([crease_row + 1]u32, slit.strips[1].len);
        for (slit.lid, slit.first..) |*lid, c| for (lid, 0..) |*v, k| {
            const uv = lidUv(eye, lidPlace(grid, slit, eye, c), float(k) / crease_row);
            const own = s.id[eye_row + k][c];
            const border = k == crease_row or c == slit.first or c == slit.last; // the skin beyond keeps the other place
            v.* = if (k == 0) slit.strips[1][c - slit.first][0] else if (border) try s.twin(own, uv) else own;
            s.mesh.uv.items[v.*] = uv;
        };
    }
    try triangulate(&s);
    s.ears[0] = @intCast(s.mesh.pos.items.len);
    for (0..2) |side| {
        var ring: [ring_len]u32 = undefined;
        var beyond: [ring_len]V = undefined;
        for (&ring, &beyond, 0..) |*v, *b, i| {
            const at = ringCell(i);
            const c = if (side == 0) cols - 1 - at.col else at.col;
            const outside = if (side == 0) cols - 1 - at.out_col else at.out_col;
            v.* = s.id[at.row][c];
            b.* = grid[at.out_row].p[outside];
        }
        try ear.build(&s, side, &ring, &beyond);
    }
    s.ears[1] = @intCast(s.mesh.pos.items.len);
    for (s.mesh.head_weight.items, s.mesh.pos.items) |*w, p| w.* = step(-190, -108, p[1] + 0.35 * (p[2] + 35));
    return s;
}

/// Chooses a direction for every grid vertex, so that grid rows follow the lips and lids and the ear hole is round.
fn layout(grid: []Grid) void {
    var lip_shift: [cols]f32 = undefined;
    var eye_shift: [cols]f32 = undefined;
    var azimuth: [cols]f32 = undefined;
    const lip_e = curve(&row_knots, mouth_row) * deg;
    const eye_e = curve(&row_knots, eye_row) * deg;
    for (&azimuth, &lip_shift, &eye_shift, 0..) |*a, *lip, *eye, c| {
        const x = float(c) - half;
        a.* = std.math.sign(x) * curve(&col_knots, @abs(x)) * deg;
        lip.* = (face.lipLine(a.*) - lip_e) * step(56, 30, @abs(a.*) / deg);
        var line: [2]f32 = undefined;
        for (&line, [_][6][3]f32{ fit.landmarks.eyeL, fit.landmarks.eyeR }) |*l, marks| {
            const outer = face.angles(marks[0]);
            const inner = face.angles(marks[3]);
            l.* = mix(outer[1], inner[1], (@abs(a.*) - @abs(outer[0])) / (@abs(inner[0]) - @abs(outer[0])));
        }
        eye.* = (mix(line[0], line[1], step(-12, 12, a.* / deg)) - eye_e) * step(62, 34, @abs(a.*) / deg);
    }
    for (grid, 0..) |*row, r| {
        const y = float(r);
        const near_lips = if (r < mouth_row) step(neck_rows, 56, y) else step(104, 71, y);
        const near_eyes = if (r < eye_row) step(98, 113, y) else step(148, 129, y);
        for (0..cols) |c| {
            row.a[c] = azimuth[c];
            const side = step(48, 76, @abs(azimuth[c]) / deg);
            const e = mix(curve(&row_knots, y), curve(&side_knots, y), side) * deg;
            const jaw = mix(@as(f32, -41), -10, side) * deg; // from here down the rows close up toward the top of the neck
            row.e[c] = (if (e < jaw) jaw + (e - jaw) * (face.neckTop(azimuth[c]) - jaw) / (face.neckTop(0) - jaw) else e) + lip_shift[c] * near_lips + eye_shift[c] * near_eyes;
        }
    }
    roundEars(grid);
}

fn inEar(r: usize, c: usize) bool {
    const x = @max(c, cols - 1 - c) - half;
    return r > ear_rows[0] and r < ear_rows[1] and x > ear_cols[0] and x < ear_cols[1];
}
/// Vertices around the right ear hole, counter-clockwise seen from outside, starting at the lower front corner.
fn ringCell(i: usize) struct { row: usize, col: usize, out_row: usize, out_col: usize } {
    const w = ear_cols[1] - ear_cols[0];
    const h = ear_rows[1] - ear_rows[0];
    const c0 = half + ear_cols[0];
    const c1 = half + ear_cols[1];
    if (i < w) return .{ .row = ear_rows[0], .col = c0 + i, .out_row = ear_rows[0] - 1, .out_col = if (i == 0) c0 - 1 else c0 + i };
    if (i < w + h) return .{ .row = ear_rows[0] + i - w, .col = c1, .out_row = if (i == w) ear_rows[0] - 1 else ear_rows[0] + i - w, .out_col = c1 + 1 };
    if (i < 2 * w + h) return .{ .row = ear_rows[1], .col = c1 - (i - w - h), .out_row = ear_rows[1] + 1, .out_col = if (i == w + h) c1 + 1 else c1 - (i - w - h) };
    return .{ .row = ear_rows[1] - (i - 2 * w - h), .col = c0, .out_row = if (i == 2 * w + h) ear_rows[1] + 1 else ear_rows[1] - (i - 2 * w - h), .out_col = c0 - 1 };
}
/// Fits the edge of each hole around the foot of its ear and spreads that shift smoothly over the cells around.
fn roundEars(grid: []Grid) void {
    const c_first = 58;
    const c_last = half;
    const r_first = 34;
    const r_last = 164;
    for (0..2) |side| {
        const sign: f32 = if (side == 0) -1 else 1;
        var foot: [ring_len][2]f32 = undefined;
        var middle = [2]f32{ 0, 0 };
        for (&foot, 0..) |*f, i| {
            f.* = face.angles(ear.foot(side, i));
            f[0] *= sign;
            for (&middle, f) |*m, x| m.* += x / ring_len;
        }
        var shift: [r_last - r_first + 1][c_last - c_first + 1][2]f32 = @splat(@splat(.{ 0, 0 }));
        var fixed: [r_last - r_first + 1][c_last - c_first + 1]bool = @splat(@splat(false));
        for (foot, 0..) |f, i| {
            const at = ringCell(i);
            const row = &grid[at.row];
            const c = if (side == 0) cols - 1 - at.col else at.col;
            const x = f[0] - middle[0];
            const y = f[1] - middle[1];
            const out = 1 + 2.0 * deg / @sqrt(x * x + y * y); // a cell further out
            shift[at.row - r_first][at.col - half - c_first] = .{ middle[0] + x * out - sign * row.a[c], middle[1] + y * out - row.e[c] };
            fixed[at.row - r_first][at.col - half - c_first] = true;
        }
        for (0..400) |_| for (1..shift.len - 1) |r| for (1..shift[0].len - 1) |c| {
            if (fixed[r][c]) continue;
            for (0..2) |k| shift[r][c][k] = 0.25 * (shift[r - 1][c][k] + shift[r + 1][c][k] + shift[r][c - 1][k] + shift[r][c + 1][k]);
        };
        for (shift, r_first..) |line, r| for (line, c_first..) |d, c| {
            const at = if (side == 0) half - c else half + c;
            grid[r].a[at] += sign * d[0];
            grid[r].e[at] += d[1];
        };
    }
}

/// Places the vertices, then slides those around the nose toward long edges so its steep sides get enough of them.
fn spread(grid: []Grid) void {
    for (grid[neck_rows..]) |*row| for (0..cols) |c| {
        row.p[c] = face.point(row.a[c], row.e[c]);
    };
    for (0..cols) |c| { // down the neck, rows at even distances along the skin
        const a = grid[neck_rows].a[c];
        const top = grid[neck_rows].p[c];
        const jump = top - face.neck(a, top[1]);
        const parts = 96;
        var line: [parts + 1]V = undefined;
        var way: [parts + 1]f32 = undefined;
        for (&line, &way, 0..) |*p, *w, i| {
            const s = float(i) / parts;
            p.* = face.neck(a, mix(top[1], neck_end, s)) + jump * splat(step(0.25, 0, s));
            w.* = if (i == 0) 0 else way[i - 1] + base.length(p.* - line[i - 1]);
        }
        var i: usize = 1;
        for (1..neck_rows + 1) |k| {
            const row = &grid[neck_rows - k];
            const w = way[parts] * float(k) / neck_rows;
            while (i < parts and way[i] < w) i += 1;
            row.p[c] = mix(line[i - 1], line[i], base.clamp01((w - way[i - 1]) / (way[i] - way[i - 1])));
            row.e[c] = face.angles(row.p[c])[1];
        }
    }
    const reach = 26;
    for (0..14) |_| for (mouth_row + 7..eye_row - 6) |r| for (half - reach..half + reach + 1) |c| {
        const around = [4][2]usize{ .{ r - 1, c }, .{ r + 1, c }, .{ r, c - 1 }, .{ r, c + 1 } };
        var sum: f32 = 0;
        var a: f32 = 0;
        var e: f32 = 0;
        for (around) |n| {
            const w = base.length(grid[n[0]].p[n[1]] - grid[r].p[c]);
            sum += w;
            a += w * grid[n[0]].a[n[1]];
            e += w * grid[n[0]].e[n[1]];
        }
        const x = @abs(float(c) - half) / reach;
        const y = float(r);
        const k = step(1, 0.75, x) * step(mouth_row + 6, mouth_row + 14, y) * step(eye_row - 6, eye_row - 18, y);
        if (c != half) grid[r].a[c] = mix(grid[r].a[c], a / sum, k);
        grid[r].e[c] = mix(grid[r].e[c], e / sum, k);
        grid[r].p[c] = face.point(grid[r].a[c], grid[r].e[c]);
    };
}

// --- eyes ---
/// Position about the center of an eye: angle to the side, angle up, distance.
pub const Orb = struct {
    side: f32,
    up: f32,
    far: f32,
    pub fn from(eye: usize, p: V) Orb {
        const q = p - @as(V, types.eye_center[eye]);
        const far = base.length(q);
        return .{ .side = std.math.atan2(q[0], q[2]), .up = std.math.asin(q[1] / far), .far = far };
    }
    pub fn point(o: Orb, eye: usize) V {
        return @as(V, types.eye_center[eye]) + V{ @sin(o.side) * @cos(o.up), @sin(o.up), @cos(o.side) * @cos(o.up) } * splat(o.far);
    }
};
/// Distance from the eye center to the eyeball surface, `off` radians from the gaze. The cornea is the smaller sphere in front.
pub fn eyeball(off: f32) f32 {
    const cornea = struct {
        const radius = 7.8;
        const at = 5.35;
    };
    const s = cornea.at * @sin(off);
    if (@cos(off) <= 0 or s >= cornea.radius) return types.eye_radius;
    return @max(types.eye_radius, cornea.at * @cos(off) + @sqrt(cornea.radius * cornea.radius - s * s));
}
pub fn offGaze(o: Orb) f32 {
    return std.math.acos(@cos(o.side) * @cos(o.up));
}

/// Edges of one eye in the front photo, in pixels, y by x. The fold is the lower edge of the skin that hangs over the upper lid
/// and hides the lid edge from the outer corner to past the iris.
const EyeLines = struct { outer: [2]f32, inner: [2]f32, lower: []const [2]f32, upper: []const [2]f32, fold: []const [2]f32 };
const eye_lines = [2]EyeLines{ .{
    .outer = .{ 412.2, 432.6 },
    .inner = .{ 503.3, 444 },
    .lower = &.{ .{ 412.2, 432.6 }, .{ 414.7, 433.7 }, .{ 420, 436 }, .{ 425.3, 438 }, .{ 432, 439.5 }, .{ 440, 440.5 }, .{ 448.7, 440.7 }, .{ 456, 439.7 }, .{ 462.7, 438.2 }, .{ 472, 436.3 }, .{ 478.7, 435.6 }, .{ 485.3, 437 }, .{ 490.7, 439.3 }, .{ 496.7, 441.4 }, .{ 503.3, 444 } },
    .upper = &.{ .{ 412.2, 432.6 }, .{ 414.7, 430 }, .{ 418.7, 426.5 }, .{ 422.7, 422.5 }, .{ 430, 419.6 }, .{ 440, 418.2 }, .{ 452, 417.8 }, .{ 460, 418.6 }, .{ 465.3, 421 }, .{ 468.7, 423.7 }, .{ 474, 426.9 }, .{ 478, 430.7 }, .{ 481, 433.7 }, .{ 485.3, 435.7 }, .{ 490.7, 437.5 }, .{ 496, 439.9 }, .{ 503.3, 444 } },
    .fold = &.{ .{ 394, 439.3 }, .{ 397.3, 433.3 }, .{ 402, 429.3 }, .{ 408, 425.3 }, .{ 414, 423.3 }, .{ 422, 422 }, .{ 432, 420.3 }, .{ 445.3, 419.5 }, .{ 462, 419.2 }, .{ 472, 419.7 }, .{ 478.7, 421.3 }, .{ 485.3, 424.7 }, .{ 492, 428 }, .{ 502, 432.7 }, .{ 508.7, 435 }, .{ 514, 436.7 } },
}, .{
    .outer = .{ 702.3, 440.6 },
    .inner = .{ 615.3, 447.2 },
    .lower = &.{ .{ 615.3, 447.2 }, .{ 620, 445.3 }, .{ 625.3, 444.3 }, .{ 631.3, 443 }, .{ 638.7, 443.3 }, .{ 645.3, 444 }, .{ 652, 445 }, .{ 660, 446.5 }, .{ 669.3, 447.5 }, .{ 677.3, 446.7 }, .{ 683.3, 445.7 }, .{ 690.7, 444.4 }, .{ 697.3, 442.6 }, .{ 702.3, 440.6 } },
    .upper = &.{ .{ 615.3, 447.2 }, .{ 620.7, 443 }, .{ 629.3, 440.5 }, .{ 633.3, 438.7 }, .{ 637.3, 435.3 }, .{ 642.7, 432.3 }, .{ 648, 429.2 }, .{ 652, 426.8 }, .{ 662, 425 }, .{ 672, 425.4 }, .{ 682, 427.4 }, .{ 688, 430.6 }, .{ 693.3, 434 }, .{ 698.7, 437 }, .{ 702.3, 440.6 } },
    .fold = &.{ .{ 603.3, 440.7 }, .{ 605.3, 438.6 }, .{ 612, 437.3 }, .{ 618.7, 435.7 }, .{ 625.3, 433.7 }, .{ 632, 431 }, .{ 638.7, 428.3 }, .{ 644, 426.8 }, .{ 652, 426.6 }, .{ 662, 426.5 }, .{ 672, 427.2 }, .{ 682, 429 }, .{ 692, 430.7 }, .{ 700, 432.3 }, .{ 706.7, 434.3 }, .{ 712, 437 }, .{ 717.3, 441.3 }, .{ 721.7, 446.7 } },
} };

/// Opens the eye along the lines of the photo. Upward from the lid edge the rows follow the lid to the crease, come back down
/// behind the fold to its hanging edge, and then climb the fold to the brow.
fn shapeLids(grid: []Grid, slit: *const Slit, eye: usize, upper: *[cols]V) void {
    const lines = &eye_lines[eye];
    const inward = std.math.sign(lines.inner[0] - lines.outer[0]);
    const at_outer = std.math.clamp(Orb.from(eye, throughPixel(lines.outer)).far, 13.4, 15);
    const at_inner = std.math.clamp(Orb.from(eye, throughPixel(lines.inner)).far, 14.5, 21);
    var ends: [2][brow_row + lower_rows - 1]V = undefined; // how far the corner columns moved, by row
    for (slit.first..slit.last + 1) |c| {
        const t = lidPlace(grid, slit, eye, c);
        const x = mix(lines.outer[0], lines.inner[0], t);
        const middle = step(0, 0.2, t) * step(1, 0.7, t);
        const lid = curve(&.{ .{ 0, at_outer }, .{ 0.25, 14.3 }, .{ 0.7, 14.3 }, .{ 1, at_inner } }, t);
        const low = Front.reach(.{ x, curve(lines.lower, x) }, eye, lid - 0.2 * middle);
        const top = Front.reach(.{ x, curve(lines.upper, x) }, eye, lid + 0.2 * middle);
        upper[c] = top;

        // The fold reaches past both corners.
        const fold_x = x + inward * (9 * step(0.7, 1, t) - 8 * step(0.3, 0, t));
        const fold_y = curve(lines.fold, fold_x);
        const front = std.math.clamp(Orb.from(eye, throughPixel(.{ fold_x, fold_y - 4 })).far, lid + 1.2, lid + 5);
        const hidden = mix(@as(f32, 4), 13, middle); // px of lid above the edge of the fold
        const crease = Front.reach(.{ fold_x, fold_y - hidden }, eye, lid + 0.1);
        const back = Front.reach(.{ fold_x, fold_y - 0.55 * hidden }, eye, mix(lid, front, 0.4));
        const under = Front.reach(.{ fold_x, fold_y - 0.8 }, eye, mix(lid, front, 0.72));
        const edge = Front.reach(.{ fold_x, fold_y }, eye, front - 0.1);

        const at = if (c == slit.first) &ends[0] else &ends[1];
        const lower_edge = grid[eye_row].p[c];
        for (0..fold_row + lower_rows) |i| {
            const row = eye_row + 1 - lower_rows + i;
            const p = &grid[row].p[c];
            const from = p.*;
            if (row < eye_row) { // the lower lid rolls over its edge and meets the scan
                const k = float(eye_row - row);
                const open = from + (low - lower_edge) * splat(step(lower_rows, 0, k));
                var rolled = Orb.from(eye, low);
                rolled.up -= k * 0.85 / 14.0;
                rolled.far += 0.6 * step(0, 2, k); // wide open eyes pull this skin in toward the cornea
                p.* = mix(open, rolled.point(eye), middle * step(5, 0, k));
            } else p.* = switch (row - eye_row) {
                0 => low,
                crease_row => crease,
                crease_row + 1 => back,
                crease_row + 2 => under,
                fold_row => edge,
                else => |k| blk: {
                    const s = float(k) / crease_row;
                    const o = Orb.from(eye, mix(top, crease, s));
                    break :blk Orb.point(.{ .side = o.side, .up = o.up, .far = mix(Orb.from(eye, top).far, lid + 0.1, s) }, eye);
                },
            };
            at[i] = p.* - from;
        }
        // Up the fold: the scan itself, sampled from its edge to the brow.
        const brow = Front.pixel(grid[eye_row + brow_row].p[c]);
        for (fold_row + 1..brow_row) |k| {
            const s = float(k - fold_row) / float(brow_row - fold_row);
            const p = throughPixel(.{ mix(fold_x, brow[0], s), mix(fold_y, brow[1], s) });
            const o = Orb.from(eye, p);
            const from = grid[eye_row + k].p[c];
            grid[eye_row + k].p[c] = Orb.point(.{ .side = o.side, .up = o.up, .far = mix(@max(o.far, front + 0.5), o.far, step(0.1, 0.6, s)) }, eye);
            at[k + lower_rows - 1] = grid[eye_row + k].p[c] - from;
        }
        if (c == slit.first) ends[1] = ends[0];
    }
    // Past the corners the lids melt into the skin around, which stays on the scan above the fold.
    const reach = 8;
    for (1..reach) |j| for ([2]usize{ slit.first - j, slit.last + j }, ends) |c, moved| for (moved, 0..) |d, i| {
        const p = &grid[eye_row + 1 - lower_rows + i].p[c];
        p.* += d * splat(step(reach, 0, float(j)));
        const at = face.angles(p.*);
        p.* = mix(p.*, face.point(at[0], at[1]), step(lower_rows + crease_row, lower_rows + fold_row + 2, float(i)));
    };
    // Nothing may touch the eyeball.
    for (eye_row - lower_rows - 14..eye_row + fold_row) |r| for (slit.first - reach..slit.last + reach) |c| {
        var o = Orb.from(eye, grid[r].p[c]);
        o.far = @max(o.far, 13.3);
        grid[r].p[c] = o.point(eye);
    };
}
/// The camera of the front photo, which the mesh has to match to the pixel.
const Front = struct {
    /// Turns a direction from camera space into head space.
    fn turn(v: V) V {
        const view = fit.views[0];
        const x1 = v[0] * @cos(view[2]) + v[1] * @sin(view[2]);
        const y2 = v[1] * @cos(view[2]) - v[0] * @sin(view[2]);
        const y = y2 * @cos(view[1]) + v[2] * @sin(view[1]);
        const z1 = v[2] * @cos(view[1]) - y2 * @sin(view[1]);
        return .{ x1 * @cos(view[0]) - z1 * @sin(view[0]), y, x1 * @sin(view[0]) + z1 * @cos(view[0]) };
    }
    fn place() V {
        const view = fit.views[0];
        return turn(.{ -view[3], -view[4], -view[5] });
    }
    fn pixel(p: V) [2]f32 {
        const q = p - place();
        const scale = -fit.focal / base.dot(q, turn(.{ 0, 0, 1 }));
        return .{ fit.image_size[0] / 2 + scale * base.dot(q, turn(.{ 1, 0, 0 })), fit.image_size[1] / 2 - scale * base.dot(q, turn(.{ 0, 1, 0 })) };
    }
    fn ray(px: [2]f32) V {
        return base.unit(turn(.{ (px[0] - fit.image_size[0] / 2) / fit.focal, (fit.image_size[1] / 2 - px[1]) / fit.focal, -1 }));
    }
    /// Where the line of sight through a pixel of the photo comes within `far` mm of an eye center.
    fn reach(px: [2]f32, eye: usize, far: f32) V {
        const dir = ray(px);
        const q = place() - @as(V, types.eye_center[eye]);
        const b = base.dot(q, dir);
        return place() + dir * splat(-b - @sqrt(@max(0, b * b - base.dot(q, q) + far * far)));
    }
};
/// The skin of the scan behind a pixel of the front photo.
pub fn throughPixel(px: [2]f32) V {
    const from = Front.place();
    const dir = Front.ray(px);
    var far = base.length(from) - 45;
    while (height(from + dir * splat(far)) > 0) far += 3;
    var near = far - 3;
    for (0..12) |_| {
        const middle = 0.5 * (near + far);
        if (height(from + dir * splat(middle)) > 0) near = middle else far = middle;
    }
    return from + dir * splat(far);
}
fn height(p: V) f32 {
    const at = face.angles(p);
    return base.length(p - face.center) - base.length(face.point(at[0], at[1]) - face.center);
}

/// Rows behind a lip or lid edge. Upper and lower strips meet in the corner columns, which closes the pocket.
fn addStrips(s: *Skin, slit: *Slit, grid: []const Grid, margin: ?*const [cols]V) !void {
    const count = slit.last - slit.first + 1;
    for (&slit.strips) |*strip| strip.* = try s.mesh.arena.alloc([8]u32, count);
    for (0..2) |up| for (0..count) |i| {
        const c = slit.first + i;
        const corner = i == 0 or i == count - 1;
        const tag = Tag{ .region = slit.region, .side = if (up == 1) 1 else -1, .row = @intCast(slit.row), .col = @intCast(c) };
        const low = grid[slit.row].p[c];
        const edge = if (margin != null and up == 1) margin.?[c] else low;
        const ids = &slit.strips[up][i];
        const eye: usize = if (c < half) 0 else 1;
        const uv = if (slit.region == .lid and up == 1) lidUv(eye, lidPlace(grid, slit, eye, c), 0) else if (margin == null) grid[slit.row].uv[c] else headUv(edge);
        if (corner and up == 1) {
            ids.* = slit.strips[0][i];
            if (slit.region == .lid) for (ids[0 .. slit.depth + 1]) |*id| {
                id.* = try s.twin(id.*, uv);
            };
            continue;
        }
        if (up == 0) {
            ids[0] = s.id[slit.row][c];
            s.tags.items[ids[0]] = tag;
            if (corner) s.tags.items[ids[0]].side = 0;
        } else {
            // The lips touch but must not share positions exactly: deform.zig would merge their normals.
            ids[0] = try s.add(edge + V{ 0, 0.02, 0 }, uv, s.mesh.aux.items[ids_of(slit, i)], tag);
        }
        for (1..slit.depth + 1) |k| {
            var t = tag;
            t.depth = @intCast(k);
            if (corner) t.side = 0;
            const sign: f32 = if (up == 1) 1 else -1;
            const wide = @abs(float(2 * i) / float(count - 1) - 1);
            const bulge = @sqrt(@max(0, 1 - wide * wide));
            if (slit.region == .lip) {
                // Behind the lips in the middle, along the inside of the cheeks at the corners, where the pocket closes to a point.
                const inward = [_]f32{ 0, 1.2, 3.2, 5.6, 7.6, 8.8, 9.4 };
                const lift = [_]f32{ 0, 0.03, 0.15, 1.2, 3.6, 7, 11 };
                const to = base.unit(V{ edge[0] * mix(@as(f32, -0.03), 0.007, step(0.3, 0.9, wide)), 0, -1 });
                const p = edge + to * splat(inward[k] * mix(@as(f32, 1), 2.6, wide * wide)) + V{ 0, sign * lift[k] * bulge, 0 };
                // Colored like the red of the lips, which ends before the corners.
                const like = half + (float(c) - half) * mix(@as(f32, 0.9), 0.6, wide);
                const outside = if (up == 1) slit.row + @min(k, 2) else slit.row - @min(k, 2);
                ids[k] = try s.add(p, grid[outside].uv[@intFromFloat(@round(like))], 20, t);
            } else {
                var o = Orb.from(eye, edge);
                const room = eyeball(o.side) + if (up == 1) @as(f32, 0.45) else 0.25; // for the cornea at any gaze; a blink takes the upper lid straight across it
                const back = @max(room, @min(o.far - 1, @max(room, o.far - 2)));
                switch (k) {
                    1 => o = .{ .side = o.side, .up = o.up - sign * 0.2 / 14.0 * bulge, .far = mix(back, o.far, 0.5) },
                    2 => o.far = back,
                    3 => o = .{ .side = o.side, .up = o.up + sign * 2.4 / 13.0 * bulge, .far = @max(types.eye_radius + 0.15, back - 1.2) },
                    else => o = .{ .side = o.side, .up = o.up + sign * 6.0 / 13.0 * bulge, .far = types.eye_radius - 0.1 },
                }
                // Behind the tear duct the two sides meet right behind the edges and run back to the eyeball together.
                const other = if (up == 1) low else margin.?[c];
                const back_way = @as(V, types.eye_center[eye]) - edge;
                const shut = mix(edge, other, 0.5) + base.unit(back_way) * splat((base.length(back_way) - types.eye_radius + 0.1) * float(k) / float(slit.depth)) + V{ 0, sign * 0.02 * float(k), 0 };
                const duct = if (k < 2) 0 else step(14.8, 15.8, base.length(back_way));
                ids[k] = try s.add(mix(o.point(eye), shut, duct), uv, 3, t);
            }
        }
    };
}
fn ids_of(slit: *const Slit, i: usize) u32 {
    return slit.strips[0][i][0];
}

/// The dark openings under the nose in the front photo: middle and half size in px, and how much their inner end hangs down.
const openings = [2]struct { at: [2]f32, half: [2]f32, slope: f32 }{
    .{ .at = .{ 526, 579 }, .half = .{ 12.5, 5.2 }, .slope = 0.18 },
    .{ .at = .{ 610.5, 580 }, .half = .{ 8.5, 4.2 }, .slope = -0.2 },
};
const dark_steps = 50;
/// Pushes the skin that the front photo shows in the openings back into the nose, along the line of sight, so that one looks
/// into the dark, and lifts the roof of the shallow pocket that the scan has at x > 0, for the profile.
fn nostrils(arena: base.Allocator, grid: []Grid) !void {
    const px_per_mm = 3.25;
    const into = base.unit(V{ 0, 0.3, -1 });
    const lift = V{ 0, 13, -5 };
    for (grid) |*row| row.dark = @splat(0);
    const before = try arena.dupe(Grid, grid);
    for (mouth_row + 8..eye_row - 12) |r| for (half - 26..half + 27) |c| {
        const p = before[r].p[c];
        const px = Front.pixel(p);
        const hole = openings[if (p[0] < 0) 0 else 1];
        const normal = base.unit(base.cross(before[r].p[c + 1] - before[r].p[c - 1], before[r + 1].p[c] - before[r - 1].p[c]));

        const from = V{ p[0] - 12, 0, p[2] - 17.5 }; // the pocket runs from beside the tip out to the end of the wing
        const pocket = base.length(V{ base.dot(from, .{ 0.9, 0, 0.43 }) / 3.4, base.dot(from, .{ -0.43, 0, 0.9 }) / 8.5, 0 });
        const roof = step(-42, -43, p[1]);
        const up = step(1, 0.7, pocket) * step(-46.5, -45.2, p[1]) * roof;

        const x = (px[0] - hole.at[0]) / hole.half[0];
        const y = (px[1] - hole.at[1] - hole.slope * (px[0] - hole.at[0])) / hole.half[1];
        const under = step(-0.5, -0.9, normal[1]) * step(-1.5, -0.8, y);
        const d = @sqrt(x * x + y * y * (1 - under));
        var back: f32 = 0;
        var slide: V = @splat(0);
        grid[r].dark[c] = step(1.35, 1, pocket) * step(-49.3, -47, p[1]) * roof;
        if (d < 2.2 and @abs(y) < 2.2) {
            // Vertices near the rim move onto it, so that the edge is crisp and follows the outline.
            const onto = curve(&.{ .{ 0, 0 }, .{ 0.5, 0.6 }, .{ 0.75, 0.96 }, .{ 1.25, 1.04 }, .{ 1.6, 1.6 }, .{ 9, 9 } }, d) / @max(d, 0.01) - 1;
            slide = Front.turn(.{ x * hole.half[0], -(y * (1 - under) * hole.half[1] + hole.slope * x * hole.half[0]), 0 }) * splat(onto / px_per_mm);
            const at = d * (1 + onto);
            back = step(1.03, 0.6, at);
            // The floor lies in shadow before its edge, the wing and the tip above stay lit up to theirs.
            grid[r].dark[c] = @max(grid[r].dark[c], step(1.02, 0.85, at), 0.8 * step(2.1, 0.95, at) * step(-0.2, 0.5, y) * (1 - under));
        }
        grid[r].p[c] = p + slide + into * splat(18 * back) + lift * splat(up * (1 - back));
    };
}

/// Depth of flesh behind the skin, for light shining through. 20 stands for too thick.
fn thickness(p: V, r: usize, c: usize) f32 {
    var mm: f32 = 20;
    const x = @abs(p[0]);
    mm = mix(mm, 4, bell(base.length((V{ x, p[1], p[2] } - V{ 18, -42, 16 }) / V{ 8, 9, 13 })));
    const from_eye = @abs(@abs(float(c) - half) - 33) / 15.0;
    const above = float(r) - eye_row;
    return mix(mm, 3, step(1.1, 0.8, from_eye) * (if (above >= 0) step(9, 6, above) else step(-4, -1, above)));
}

/// How much of the sky each vertex sees.
pub fn occlusion(arena: base.Allocator, s: *const Skin) ![]f32 {
    const ao = try arena.alloc(f32, s.tags.items.len);
    for (ao, s.tags.items) |*a, tag| {
        const deep = float(tag.depth);
        a.* = switch (tag.region) {
            .lip => curve(&.{ .{ 0, 0.8 }, .{ 1, 0.5 }, .{ 2, 0.28 }, .{ lip_rows, 0.04 } }, deep),
            .lid => curve(&.{ .{ 0, 1 }, .{ 1, 0.8 }, .{ strip_rows, 0.1 } }, deep),
            .face => mix(@as(f32, 1), 0.02, deep / dark_steps),
            else => 1,
        };
    }
    return ao;
}

fn triangulate(s: *Skin) !void {
    for (0..rows - 1) |r| for (0..cols - 1) |c| {
        const x = @max(c, cols - 2 - c) - half;
        if (r >= ear_rows[0] and r < ear_rows[1] and x >= ear_cols[0] and x < ear_cols[1]) continue;
        var low = [2]u32{ s.id[r][c], s.id[r][c + 1] };
        var high = [2]u32{ s.id[r + 1][c], s.id[r + 1][c + 1] };
        for (s.slits) |slit| if (r >= slit.row and c >= slit.first and c < slit.last) {
            const i = c - slit.first;
            const k = r - slit.row;
            if (k == 0) low = .{ slit.strips[1][i][0], slit.strips[1][i + 1][0] }; // the row above a slit hangs on its upper side
            if (slit.region == .lid and k < crease_row) {
                low = .{ slit.lid[i][k], slit.lid[i + 1][k] };
                high = .{ slit.lid[i][k + 1], slit.lid[i + 1][k + 1] };
            }
        };
        if (r == rows - 2) try s.mesh.triangle(low[0], low[1], high[0]) else try s.mesh.quad(low[0], low[1], high[1], high[0]);
    };
    for (s.slits) |slit| for (slit.strips, 0..) |strip, up| for (strip[0 .. strip.len - 1], strip[1..]) |a, b| for (0..slit.depth) |k| {
        if (up == 1) try s.mesh.quad(a[k + 1], b[k + 1], b[k], a[k]) else try s.mesh.quad(a[k], b[k], b[k + 1], a[k + 1]);
    };
    for (0..rows - 1) |r| try s.mesh.welds.append(s.mesh.arena, .{ s.id[r][0], s.id[r][cols - 1] });
}
