//! Zero-allocation immediate-mode geometry & layout helpers for skim.ui.
//! Pure math on `Rect`/`Size`/`Align` with no `DrawContext` or `Window` coupling.

const std = @import("std");
const types = @import("../types.zig");

const Rect = types.Rect;
const Align = types.Align;

pub const max_flex_tracks: usize = 64;

pub const Insets = struct {
    top: f32 = 0,
    right: f32 = 0,
    bottom: f32 = 0,
    left: f32 = 0,

    pub fn all(v: f32) Insets {
        return .{ .top = v, .right = v, .bottom = v, .left = v };
    }

    pub fn xy(horizontal: f32, vertical: f32) Insets {
        return .{ .top = vertical, .right = horizontal, .bottom = vertical, .left = horizontal };
    }

    pub fn apply(self: Insets, r: Rect) Rect {
        const l = @max(0.0, self.left);
        const t = @max(0.0, self.top);
        const ri = @max(0.0, self.right);
        const b = @max(0.0, self.bottom);
        return .{
            .x = r.x + l,
            .y = r.y + t,
            .w = @max(0.0, r.w - l - ri),
            .h = @max(0.0, r.h - t - b),
        };
    }
};

pub const Axis = enum {
    horizontal,
    vertical,
};

pub const MainAlign = enum {
    start,
    center,
    end,
    space_between,
};

pub const Track = union(enum) {
    fixed: f32,
    flex: f32,
    flex_clamped: struct {
        weight: f32 = 1.0,
        min: f32 = 0.0,
        max: f32 = std.math.inf(f32),
    },
};

pub fn px(size: f32) Track {
    return .{ .fixed = @max(0.0, size) };
}

pub fn flex(weight: f32) Track {
    return .{ .flex = @max(0.0, weight) };
}

pub fn flexClamped(weight: f32, min_size: f32, max_size: f32) Track {
    const lo = @max(0.0, min_size);
    return .{ .flex_clamped = .{
        .weight = @max(0.0, weight),
        .min = lo,
        .max = @max(lo, max_size),
    } };
}

pub const FlexOptions = struct {
    gap: f32 = 0,
    padding: Insets = .{},
    justify: MainAlign = .start,
};

pub const StackOptions = struct {
    gap: f32 = 0,
    padding: Insets = .{},
};

pub const BarOptions = struct {
    left_w: f32 = 0,
    center_w: f32 = 0,
    right_w: f32 = 0,
    gap: f32 = 8,
    padding: Insets = .{},
};

pub const ThreeSlot = struct {
    left: Rect = .{},
    center: Rect = .{},
    right: Rect = .{},
};

/// Solve a compile-time-length horizontal flex row on the stack.
/// `tracks` must be a tuple of `Track` (e.g. `.{ layout.px(40), layout.flex(1) }`) or `[N]Track`.
pub fn row(bounds: Rect, opts: FlexOptions, tracks: anytype) [trackLen(@TypeOf(tracks))]Rect {
    const arr = extractTracks(tracks);
    var out: [arr.len]Rect = undefined;
    _ = solveSlice(bounds, .horizontal, opts, &arr, &out);
    return out;
}

/// Solve a compile-time-length vertical flex column on the stack.
/// `tracks` must be a tuple of `Track` (e.g. `.{ layout.px(44), layout.flex(1) }`) or `[N]Track`.
pub fn col(bounds: Rect, opts: FlexOptions, tracks: anytype) [trackLen(@TypeOf(tracks))]Rect {
    const arr = extractTracks(tracks);
    var out: [arr.len]Rect = undefined;
    _ = solveSlice(bounds, .vertical, opts, &arr, &out);
    return out;
}

/// Solve a runtime-length 1D flex layout into caller-provided `out` (`out.len >= tracks.len`).
/// Returns `out[0..tracks.len]`.
pub fn solveSlice(
    bounds: Rect,
    axis: Axis,
    opts: FlexOptions,
    tracks: []const Track,
    out: []Rect,
) []Rect {
    std.debug.assert(out.len >= tracks.len);
    const n = tracks.len;
    if (n == 0) return out[0..0];

    const inner = opts.padding.apply(bounds);
    const main_start = if (axis == .horizontal) inner.x else inner.y;
    const main_len = if (axis == .horizontal) inner.w else inner.h;
    const cross_start = if (axis == .horizontal) inner.y else inner.x;
    const cross_len = if (axis == .horizontal) inner.h else inner.w;

    const gap = @max(0.0, opts.gap);
    const total_gaps: f32 = if (n > 1) gap * @as(f32, @floatFromInt(n - 1)) else 0.0;
    const avail = @max(0.0, main_len - total_gaps);

    // Store resolved main-axis length temporarily in out[i].w.
    var frozen: [max_flex_tracks]bool = @splat(false);
    var fixed_sum: f32 = 0;
    var clamped_min_sum: f32 = 0;
    var any_unfrozen = false;

    for (tracks, 0..) |tr, i| {
        switch (tr) {
            .fixed => |v| {
                const sz = @max(0.0, v);
                out[i].w = sz;
                fixed_sum += sz;
                if (i < max_flex_tracks) frozen[i] = true;
            },
            .flex => |w| {
                if (w <= 0.0) {
                    out[i].w = 0;
                    if (i < max_flex_tracks) frozen[i] = true;
                } else {
                    out[i].w = 0;
                    any_unfrozen = true;
                }
            },
            .flex_clamped => |c| {
                const lo = @max(0.0, c.min);
                const hi = @max(lo, c.max);
                if (c.weight <= 0.0 or lo == hi) {
                    out[i].w = lo;
                    fixed_sum += lo;
                    if (i < max_flex_tracks) frozen[i] = true;
                } else {
                    out[i].w = lo;
                    clamped_min_sum += lo;
                    any_unfrozen = true;
                }
            },
        }
    }

    if (any_unfrozen) {
        if (fixed_sum + clamped_min_sum >= avail) {
            // Overflow / negative remaining space: fixed keeps declared size,
            // unconstrained flex gets 0, flex_clamped gets its min.
            for (tracks, 0..) |tr, i| {
                switch (tr) {
                    .fixed => {},
                    .flex => out[i].w = 0,
                    .flex_clamped => |c| out[i].w = @max(0.0, c.min),
                }
            }
        } else {
            var remaining = avail - fixed_sum;
            const freeze_cap = @min(n, max_flex_tracks);
            var iter: usize = 0;
            while (iter <= freeze_cap) : (iter += 1) {
                var weight_sum: f32 = 0;
                for (tracks, 0..) |tr, i| {
                    if (i < max_flex_tracks and frozen[i]) continue;
                    switch (tr) {
                        .fixed => {},
                        .flex => |w| if (w > 0) {
                            weight_sum += w;
                        },
                        .flex_clamped => |c| if (c.weight > 0) {
                            weight_sum += c.weight;
                        },
                    }
                }
                if (weight_sum <= 0.0) break;

                // CSS Flexbox §9.7 iterative freeze pass.
                var total_violation: f32 = 0;
                for (tracks, 0..) |tr, i| {
                    if (i < max_flex_tracks and frozen[i]) continue;
                    switch (tr) {
                        .fixed => {},
                        .flex => |w| if (w > 0) {
                            out[i].w = @max(0.0, remaining * (w / weight_sum));
                        },
                        .flex_clamped => |c| if (c.weight > 0) {
                            const lo = @max(0.0, c.min);
                            const hi = @max(lo, c.max);
                            const share = remaining * (c.weight / weight_sum);
                            const clamped = std.math.clamp(share, lo, hi);
                            total_violation += clamped - share;
                            out[i].w = clamped;
                        },
                    }
                }

                if (total_violation == 0.0) break;

                var froze_any = false;
                for (tracks[0..freeze_cap], 0..) |tr, i| {
                    if (frozen[i]) continue;
                    switch (tr) {
                        .flex_clamped => |c| if (c.weight > 0) {
                            const lo = @max(0.0, c.min);
                            const hi = @max(lo, c.max);
                            const share = remaining * (c.weight / weight_sum);
                            if (total_violation > 0.0 and share < lo) {
                                out[i].w = lo;
                                frozen[i] = true;
                                remaining = @max(0.0, remaining - lo);
                                froze_any = true;
                            } else if (total_violation < 0.0 and share > hi) {
                                out[i].w = hi;
                                frozen[i] = true;
                                remaining = @max(0.0, remaining - hi);
                                froze_any = true;
                            }
                        },
                        else => {},
                    }
                }
                if (!froze_any) break;
            }
        }
    }

    var used_items: f32 = 0;
    for (out[0..n]) |r| used_items += r.w;
    const used_total = used_items + total_gaps;
    const extra = @max(0.0, main_len - used_total);

    var cursor: f32 = main_start;
    var step_gap: f32 = gap;
    switch (opts.justify) {
        .start => {},
        .center => cursor = main_start + extra * 0.5,
        .end => cursor = main_start + extra,
        .space_between => {
            if (n > 1) {
                step_gap = gap + extra / @as(f32, @floatFromInt(n - 1));
            }
        },
    }

    for (out[0..n]) |*r| {
        const sz = r.w;
        if (axis == .horizontal) {
            r.* = .{ .x = cursor, .y = cross_start, .w = sz, .h = cross_len };
        } else {
            r.* = .{ .x = cross_start, .y = cursor, .w = cross_len, .h = sz };
        }
        cursor += sz + step_gap;
    }

    return out[0..n];
}

/// Sequential vertical stack cursor with automatic inter-item gaps.
pub const VStack = struct {
    bounds: Rect,
    gap: f32 = 0,
    has_start: bool = false,
    has_end: bool = false,

    pub fn init(bounds: Rect, opts: StackOptions) VStack {
        return .{
            .bounds = opts.padding.apply(bounds),
            .gap = @max(0.0, opts.gap),
        };
    }

    pub fn next(self: *VStack, height: f32) Rect {
        if (self.has_start and self.gap > 0) _ = self.bounds.cutTop(self.gap);
        self.has_start = true;
        return self.bounds.cutTop(@max(0.0, height));
    }

    pub fn nextEnd(self: *VStack, height: f32) Rect {
        if (self.has_end and self.gap > 0) _ = self.bounds.cutBottom(self.gap);
        self.has_end = true;
        return self.bounds.cutBottom(@max(0.0, height));
    }

    pub fn space(self: *VStack, amount: f32) void {
        _ = self.bounds.cutTop(@max(0.0, amount));
        self.has_start = false;
    }

    pub fn remaining(self: *const VStack) Rect {
        var r = self.bounds;
        if (self.has_start and self.gap > 0) _ = r.cutTop(self.gap);
        if (self.has_end and self.gap > 0) _ = r.cutBottom(self.gap);
        return r;
    }
};

/// Sequential horizontal stack cursor with automatic inter-item gaps.
pub const HStack = struct {
    bounds: Rect,
    gap: f32 = 0,
    has_start: bool = false,
    has_end: bool = false,

    pub fn init(bounds: Rect, opts: StackOptions) HStack {
        return .{
            .bounds = opts.padding.apply(bounds),
            .gap = @max(0.0, opts.gap),
        };
    }

    pub fn next(self: *HStack, width: f32) Rect {
        if (self.has_start and self.gap > 0) _ = self.bounds.cutLeft(self.gap);
        self.has_start = true;
        return self.bounds.cutLeft(@max(0.0, width));
    }

    pub fn nextEnd(self: *HStack, width: f32) Rect {
        if (self.has_end and self.gap > 0) _ = self.bounds.cutRight(self.gap);
        self.has_end = true;
        return self.bounds.cutRight(@max(0.0, width));
    }

    pub fn space(self: *HStack, amount: f32) void {
        _ = self.bounds.cutLeft(@max(0.0, amount));
        self.has_start = false;
    }

    pub fn remaining(self: *const HStack) Rect {
        var r = self.bounds;
        if (self.has_start and self.gap > 0) _ = r.cutLeft(self.gap);
        if (self.has_end and self.gap > 0) _ = r.cutRight(self.gap);
        return r;
    }
};

/// Align a child box of `(width, height)` inside `container`.
/// Oversized dimensions are clamped to `container` before aligning.
pub fn alignRect(container: Rect, width: f32, height: f32, h: Align, v: Align) Rect {
    if (container.isEmpty()) return .{};
    const w = if (h == .fill) container.w else @min(@max(0.0, width), container.w);
    const ht = if (v == .fill) container.h else @min(@max(0.0, height), container.h);

    const x: f32 = switch (h) {
        .right => container.x + (container.w - w),
        .center => container.x + (container.w - w) * 0.5,
        else => container.x,
    };
    const y: f32 = switch (v) {
        .bottom => container.y + (container.h - ht),
        .center => container.y + (container.h - ht) * 0.5,
        else => container.y,
    };
    return .{ .x = x, .y = y, .w = w, .h = ht };
}

/// Compute a single uniform grid cell `(col, row)` inside `bounds`.
/// Returns an empty `Rect` for zero dimensions or out-of-bounds indices.
pub fn gridCell(
    bounds: Rect,
    cols: usize,
    rows: usize,
    col_idx: usize,
    row_idx: usize,
    gap_x: f32,
    gap_y: f32,
) Rect {
    if (bounds.isEmpty() or cols == 0 or rows == 0 or col_idx >= cols or row_idx >= rows) {
        return .{};
    }
    const gx = @max(0.0, gap_x);
    const gy = @max(0.0, gap_y);
    const total_gx = if (cols > 1) gx * @as(f32, @floatFromInt(cols - 1)) else 0.0;
    const total_gy = if (rows > 1) gy * @as(f32, @floatFromInt(rows - 1)) else 0.0;
    const cell_w = @max(0.0, (bounds.w - total_gx) / @as(f32, @floatFromInt(cols)));
    const cell_h = @max(0.0, (bounds.h - total_gy) / @as(f32, @floatFromInt(rows)));
    return .{
        .x = bounds.x + @as(f32, @floatFromInt(col_idx)) * (cell_w + gx),
        .y = bounds.y + @as(f32, @floatFromInt(row_idx)) * (cell_h + gy),
        .w = cell_w,
        .h = cell_h,
    };
}

/// Three-slot horizontal bar (`left`, true-centered `center`, `right`).
/// Keeps `center` truly centered in the padded inner bounds when space allows;
/// clamps/compresses `center` between `left + gap` and `right - gap` when narrow,
/// and hides `center` (empty rect) if no space remains while keeping `left`/`right` anchored.
pub fn threeSlotBar(bounds: Rect, opts: BarOptions) ThreeSlot {
    const inner = opts.padding.apply(bounds);
    if (inner.isEmpty()) return .{};

    const gap = @max(0.0, opts.gap);
    const lw = @min(@max(0.0, opts.left_w), inner.w);
    const rw = @min(@max(0.0, opts.right_w), @max(0.0, inner.w - lw));

    const left_rect: Rect = if (lw > 0)
        .{ .x = inner.x, .y = inner.y, .w = lw, .h = inner.h }
    else
        .{};
    const right_x = inner.x + inner.w - rw;
    const right_rect: Rect = if (rw > 0)
        .{ .x = right_x, .y = inner.y, .w = rw, .h = inner.h }
    else
        .{};

    const req_cw = @max(0.0, opts.center_w);
    if (req_cw <= 0) {
        return .{ .left = left_rect, .center = .{}, .right = right_rect };
    }

    const min_x = inner.x + lw + (if (lw > 0) gap else 0.0);
    const max_x = right_x - (if (rw > 0) gap else 0.0);
    const max_cw = max_x - min_x;
    if (max_cw <= 0) {
        return .{ .left = left_rect, .center = .{}, .right = right_rect };
    }

    const cw = @min(req_cw, max_cw);
    const ideal_x = inner.x + (inner.w - cw) * 0.5;
    const cx = std.math.clamp(ideal_x, min_x, max_x - cw);

    return .{
        .left = left_rect,
        .center = .{ .x = cx, .y = inner.y, .w = cw, .h = inner.h },
        .right = right_rect,
    };
}

fn trackLen(comptime T: type) usize {
    return switch (@typeInfo(T)) {
        .array => |arr| blk: {
            if (arr.child != Track) {
                @compileError("layout.row/col expects [N]layout.Track or a tuple of layout.Track");
            }
            break :blk arr.len;
        },
        .@"struct" => |st| blk: {
            if (!st.is_tuple) {
                @compileError("layout.row/col expects [N]layout.Track or a tuple of layout.Track");
            }
            for (st.field_types) |ft| {
                if (ft != Track) {
                    @compileError("every element in layout.row/col tracks must be layout.Track (use layout.px/flex/flexClamped)");
                }
            }
            break :blk st.field_types.len;
        },
        else => @compileError("layout.row/col expects [N]layout.Track or a tuple of layout.Track"),
    };
}

fn extractTracks(tracks: anytype) [trackLen(@TypeOf(tracks))]Track {
    const T = @TypeOf(tracks);
    return switch (@typeInfo(T)) {
        .array => tracks,
        .@"struct" => |st| blk: {
            var arr: [st.field_types.len]Track = undefined;
            inline for (0..st.field_types.len) |i| {
                arr[i] = tracks[i];
            }
            break :blk arr;
        },
        else => unreachable,
    };
}

// ============================================================================
// Unit tests
// ============================================================================

test "Insets apply and clamping" {
    const r: Rect = .{ .x = 10, .y = 20, .w = 100, .h = 50 };
    try std.testing.expectEqual(Rect{ .x = 18, .y = 28, .w = 84, .h = 34 }, Insets.all(8).apply(r));
    try std.testing.expectEqual(Rect{ .x = 22, .y = 26, .w = 76, .h = 38 }, Insets.xy(12, 6).apply(r));
    try std.testing.expectEqual(Rect{ .x = 70, .y = 50, .w = 0, .h = 0 }, Insets.xy(60, 30).apply(r));
}

test "row and col fixed, flex, and flex_clamped multi-round freeze" {
    const bounds: Rect = .{ .x = 0, .y = 0, .w = 300, .h = 40 };

    // Basic fixed + flex + gap
    const cols = row(bounds, .{ .gap = 10 }, .{ px(40), flex(1), px(100) });
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 40, .h = 40 }, cols[0]);
    try std.testing.expectEqual(Rect{ .x = 50, .y = 0, .w = 140, .h = 40 }, cols[1]);
    try std.testing.expectEqual(Rect{ .x = 200, .y = 0, .w = 100, .h = 40 }, cols[2]);

    // flex_clamped multi-round freeze:
    // avail = 300. Track 0 wants 1/3=100 but max=60 -> freezes at 60.
    // Remaining 240 split 1:1 between Track 1 (min 150) and Track 2 (unconstrained):
    // Track 1 gets 120 < min 150 -> freezes at 150. Track 2 gets remaining 90.
    const clamped = row(bounds, .{}, .{
        flexClamped(1, 0, 60),
        flexClamped(1, 150, 300),
        flex(1),
    });
    try std.testing.expectApproxEqAbs(@as(f32, 60), clamped[0].w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 150), clamped[1].w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 90), clamped[2].w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 210), clamped[2].x, 0.01);

    // Vertical column
    const rows = col(.{ .x = 5, .y = 10, .w = 100, .h = 200 }, .{ .gap = 10, .padding = Insets.all(10) }, .{
        px(30),
        flex(1),
        px(40),
    });
    try std.testing.expectEqual(Rect{ .x = 15, .y = 20, .w = 80, .h = 30 }, rows[0]);
    try std.testing.expectEqual(Rect{ .x = 15, .y = 60, .w = 80, .h = 90 }, rows[1]);
    try std.testing.expectEqual(Rect{ .x = 15, .y = 160, .w = 80, .h = 40 }, rows[2]);
}

test "row overflow and negative remaining space contract" {
    const tight: Rect = .{ .x = 0, .y = 0, .w = 100, .h = 30 };
    // Fixed(80) + Fixed(50) + gap(20) exceeds 100: fixed stays intact, flex=0, clamped=min
    const res = row(tight, .{ .gap = 10 }, .{
        px(80),
        flex(1),
        flexClamped(1, 25, 100),
        px(50),
    });
    try std.testing.expectEqual(@as(f32, 80), res[0].w);
    try std.testing.expectEqual(@as(f32, 0), res[1].w);
    try std.testing.expectEqual(@as(f32, 25), res[2].w);
    try std.testing.expectEqual(@as(f32, 50), res[3].w);
}

test "MainAlign start, center, end, space_between (0, 1, N items)" {
    const bounds: Rect = .{ .x = 0, .y = 0, .w = 200, .h = 20 };

    const c = row(bounds, .{ .gap = 10, .justify = .center }, .{ px(40), px(50) });
    // used = 40+50+10 = 100 -> start at 50
    try std.testing.expectApproxEqAbs(@as(f32, 50), c[0].x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), c[1].x, 0.01);

    const e = row(bounds, .{ .gap = 10, .justify = .end }, .{ px(40), px(50) });
    try std.testing.expectApproxEqAbs(@as(f32, 100), e[0].x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 150), e[1].x, 0.01);

    // space_between: 3 items of 40px, gap=10 -> used=140, extra=60 -> step_gap=10+30=40
    const sb = row(bounds, .{ .gap = 10, .justify = .space_between }, .{ px(40), px(40), px(40) });
    try std.testing.expectApproxEqAbs(@as(f32, 0), sb[0].x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 80), sb[1].x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 160), sb[2].x, 0.01);

    // space_between with 1 item acts as .start
    const sb1 = row(bounds, .{ .gap = 10, .justify = .space_between }, .{px(40)});
    try std.testing.expectApproxEqAbs(@as(f32, 0), sb1[0].x, 0.01);

    // solveSlice with 0 items
    var empty_out: [2]Rect = undefined;
    const sb0 = solveSlice(bounds, .horizontal, .{ .justify = .space_between }, &.{}, &empty_out);
    try std.testing.expectEqual(@as(usize, 0), sb0.len);
}

test "solveSlice runtime tracks" {
    const tracks = [_]Track{ px(30), flex(1), flex(3) };
    var out: [4]Rect = undefined;
    const slice = solveSlice(.{ .x = 10, .y = 0, .w = 250, .h = 24 }, .horizontal, .{ .gap = 10 }, &tracks, &out);
    try std.testing.expectEqual(@as(usize, 3), slice.len);
    // avail = 250 - 20 = 230; remaining = 200 -> 50 and 150
    try std.testing.expectApproxEqAbs(@as(f32, 30), slice[0].w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 50), slice[1].w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 150), slice[2].w, 0.01);
}

test "VStack and HStack next, nextEnd, space, remaining" {
    var v = VStack.init(.{ .x = 0, .y = 0, .w = 400, .h = 300 }, .{ .gap = 10, .padding = Insets.all(10) });
    const header = v.next(40);
    const footer = v.nextEnd(30);
    const sec = v.next(20);
    const body = v.remaining();

    try std.testing.expectEqual(Rect{ .x = 10, .y = 10, .w = 380, .h = 40 }, header);
    try std.testing.expectEqual(Rect{ .x = 10, .y = 260, .w = 380, .h = 30 }, footer);
    try std.testing.expectEqual(Rect{ .x = 10, .y = 60, .w = 380, .h = 20 }, sec);
    // Remaining starts after sec + 10 gap (y=90) and ends before footer - 10 gap (y=250 -> h=160)
    try std.testing.expectEqual(Rect{ .x = 10, .y = 90, .w = 380, .h = 160 }, body);

    var h = HStack.init(.{ .x = 0, .y = 0, .w = 200, .h = 40 }, .{ .gap = 8 });
    const l = h.next(40);
    const r = h.nextEnd(50);
    const mid = h.remaining();
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 40, .h = 40 }, l);
    try std.testing.expectEqual(Rect{ .x = 150, .y = 0, .w = 50, .h = 40 }, r);
    try std.testing.expectEqual(Rect{ .x = 48, .y = 0, .w = 94, .h = 40 }, mid);
}

test "alignRect normal and oversized clamping" {
    const c: Rect = .{ .x = 10, .y = 20, .w = 100, .h = 60 };
    try std.testing.expectEqual(Rect{ .x = 40, .y = 40, .w = 40, .h = 20 }, alignRect(c, 40, 20, .center, .center));
    try std.testing.expectEqual(Rect{ .x = 70, .y = 60, .w = 40, .h = 20 }, alignRect(c, 40, 20, .right, .bottom));
    // Oversized child clamps to container bounds
    try std.testing.expectEqual(c, alignRect(c, 300, 200, .center, .center));
}

test "gridCell valid and out-of-bounds" {
    const bounds: Rect = .{ .x = 0, .y = 0, .w = 110, .h = 65 };
    // 2 cols, gap_x=10 -> cell_w=50; 2 rows, gap_y=5 -> cell_h=30
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 50, .h = 30 }, gridCell(bounds, 2, 2, 0, 0, 10, 5));
    try std.testing.expectEqual(Rect{ .x = 60, .y = 35, .w = 50, .h = 30 }, gridCell(bounds, 2, 2, 1, 1, 10, 5));
    try std.testing.expect(gridCell(bounds, 2, 2, 2, 0, 10, 5).isEmpty());
    try std.testing.expect(gridCell(bounds, 2, 2, 0, 2, 10, 5).isEmpty());
    try std.testing.expect(gridCell(bounds, 0, 2, 0, 0, 10, 5).isEmpty());
}

test "threeSlotBar true centering, narrow compression, and center hide" {
    // Plenty of room: center stays truly centered at (400 - 140)/2 = 130
    const wide = threeSlotBar(.{ .x = 0, .y = 0, .w = 400, .h = 44 }, .{
        .left_w = 60,
        .center_w = 140,
        .right_w = 80,
        .gap = 8,
    });
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 60, .h = 44 }, wide.left);
    try std.testing.expectEqual(Rect{ .x = 130, .y = 0, .w = 140, .h = 44 }, wide.center);
    try std.testing.expectEqual(Rect{ .x = 320, .y = 0, .w = 80, .h = 44 }, wide.right);

    // Narrow: left=60, right=80, gap=8 each side -> min_x=68, max_x=112 -> center compresses to 44
    const narrow = threeSlotBar(.{ .x = 0, .y = 0, .w = 200, .h = 44 }, .{
        .left_w = 60,
        .center_w = 140,
        .right_w = 80,
        .gap = 8,
    });
    try std.testing.expectEqual(Rect{ .x = 68, .y = 0, .w = 44, .h = 44 }, narrow.center);
    try std.testing.expectEqual(Rect{ .x = 120, .y = 0, .w = 80, .h = 44 }, narrow.right);

    // Ultra-narrow: no space between left+gap and right-gap -> center becomes empty
    const tiny = threeSlotBar(.{ .x = 0, .y = 0, .w = 150, .h = 44 }, .{
        .left_w = 60,
        .center_w = 140,
        .right_w = 80,
        .gap = 8,
    });
    try std.testing.expect(tiny.center.isEmpty());
    try std.testing.expectEqual(@as(f32, 60), tiny.left.w);
    try std.testing.expectEqual(@as(f32, 80), tiny.right.w);
}
