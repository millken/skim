//! Cross-platform base types for skim.
//! Extern struct layouts match `src/platform/skim_abi.h` byte-for-byte.

const std = @import("std");

pub const Point = extern struct {
    x: f32 = 0,
    y: f32 = 0,
};

pub const Size = extern struct {
    width: f32 = 0,
    height: f32 = 0,
};

pub const Rect = extern struct {
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 0,
    h: f32 = 0,

    pub fn isEmpty(self: Rect) bool {
        return self.w <= 0 or self.h <= 0;
    }

    pub fn contains(self: Rect, px: f32, py: f32) bool {
        if (self.isEmpty()) return false;
        return px >= self.x and px < self.x + self.w and py >= self.y and py < self.y + self.h;
    }

    pub fn intersects(self: Rect, other: Rect) bool {
        return !self.intersect(other).isEmpty();
    }

    pub fn intersect(self: Rect, other: Rect) Rect {
        const x0 = @max(self.x, other.x);
        const y0 = @max(self.y, other.y);
        const x1 = @min(self.x + self.w, other.x + other.w);
        const y1 = @min(self.y + self.h, other.y + other.h);
        if (x1 <= x0 or y1 <= y0) return .{};
        return .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
    }

    pub fn inset(self: Rect, dx: f32, dy: f32) Rect {
        const nw = @max(0, self.w - dx * 2);
        const nh = @max(0, self.h - dy * 2);
        return .{ .x = self.x + dx, .y = self.y + dy, .w = nw, .h = nh };
    }

    pub fn cutTop(self: *Rect, amount: f32) Rect {
        const a = @max(0, @min(amount, self.h));
        const res: Rect = .{ .x = self.x, .y = self.y, .w = self.w, .h = a };
        self.y += a;
        self.h -= a;
        return res;
    }

    pub fn cutBottom(self: *Rect, amount: f32) Rect {
        const a = @max(0, @min(amount, self.h));
        self.h -= a;
        return .{ .x = self.x, .y = self.y + self.h, .w = self.w, .h = a };
    }

    pub fn cutLeft(self: *Rect, amount: f32) Rect {
        const a = @max(0, @min(amount, self.w));
        const res: Rect = .{ .x = self.x, .y = self.y, .w = a, .h = self.h };
        self.x += a;
        self.w -= a;
        return res;
    }

    pub fn cutRight(self: *Rect, amount: f32) Rect {
        const a = @max(0, @min(amount, self.w));
        self.w -= a;
        return .{ .x = self.x + self.w, .y = self.y, .w = a, .h = self.h };
    }

    pub fn splitH(self: Rect, ratio: f32) struct { Rect, Rect } {
        const r = std.math.clamp(ratio, 0, 1);
        const left_w = self.w * r;
        return .{
            .{ .x = self.x, .y = self.y, .w = left_w, .h = self.h },
            .{ .x = self.x + left_w, .y = self.y, .w = self.w - left_w, .h = self.h },
        };
    }

    pub fn splitV(self: Rect, ratio: f32) struct { Rect, Rect } {
        const r = std.math.clamp(ratio, 0, 1);
        const top_h = self.h * r;
        return .{
            .{ .x = self.x, .y = self.y, .w = self.w, .h = top_h },
            .{ .x = self.x, .y = self.y + top_h, .w = self.w, .h = self.h - top_h },
        };
    }

    /// Convert logical points to rounded physical pixels (for exact screenshot crops).
    pub fn toPhysical(self: Rect, scale: f32) Rect {
        const s = if (scale > 0) scale else 1;
        const x0 = @round(self.x * s);
        const y0 = @round(self.y * s);
        const x1 = @round((self.x + self.w) * s);
        const y1 = @round((self.y + self.h) * s);
        return .{
            .x = x0,
            .y = y0,
            .w = @max(0, x1 - x0),
            .h = @max(0, y1 - y0),
        };
    }

    /// Convert physical pixels back to logical points.
    pub fn fromPhysical(self: Rect, scale: f32) Rect {
        const s = if (scale > 0) scale else 1;
        return .{
            .x = self.x / s,
            .y = self.y / s,
            .w = self.w / s,
            .h = self.h / s,
        };
    }

    /// Convert logical points to physical pixels floored to even integers (for video encoders).
    pub fn toPhysicalEven(self: Rect, scale: f32) Rect {
        const s = if (scale > 0) scale else 1;
        return .{
            .x = floorEven(self.x * s),
            .y = floorEven(self.y * s),
            .w = @max(0, floorEven(self.w * s)),
            .h = @max(0, floorEven(self.h * s)),
        };
    }

    fn floorEven(v: f32) f32 {
        return @floor(@floor(v) / 2.0) * 2.0;
    }
};

pub const Color = extern struct {
    r: f32 = 0,
    g: f32 = 0,
    b: f32 = 0,
    a: f32 = 1,

    pub fn rgb(r: f32, g: f32, b: f32) Color {
        return .{ .r = r, .g = g, .b = b, .a = 1.0 };
    }

    pub fn rgba(r: f32, g: f32, b: f32, a: f32) Color {
        return .{ .r = r, .g = g, .b = b, .a = a };
    }

    /// Parse a 24-bit 0xRRGGBB color with alpha = 1.0.
    pub fn hex(value: u32) Color {
        const r: f32 = @floatFromInt((value >> 16) & 0xFF);
        const g: f32 = @floatFromInt((value >> 8) & 0xFF);
        const b: f32 = @floatFromInt(value & 0xFF);
        return .{ .r = r / 255.0, .g = g / 255.0, .b = b / 255.0, .a = 1.0 };
    }
};

pub const WindowFlags = packed struct(u32) {
    border: bool = false,
    title: bool = true,
    maximize: bool = true,
    minimize: bool = true,
    close: bool = true,
    resizable: bool = true,
    transparent: bool = false,
    always_on_top: bool = false,
    exclude_from_capture: bool = false,
    no_shadow: bool = false,
    non_activating: bool = false,
    fullscreen: bool = false,
    _: u20 = 0,
};

pub const CursorShape = enum(u8) {
    arrow = 0,
    pointer,
    crosshair,
    move,
    resize_ew,
    resize_ns,
    resize_nwse,
    resize_nesw,
    ibeam,
};

pub const Align = enum(u8) {
    left,
    top,
    center,
    right,
    bottom,
    fill,
};

pub const LineCap = enum(u8) {
    butt = 0,
    round = 1,
    square = 2,
};

pub const LineJoin = enum(u8) {
    miter = 0,
    round = 1,
    bevel = 2,
};

pub const ImageFilter = enum(u8) {
    linear = 0,
    nearest = 1,
};

pub const FontStyle = packed struct(u8) {
    bold: bool = false,
    italic: bool = false,
    _: u6 = 0,
};

pub const Key = enum(u16) {
    undefined = 0,
    a = 1,
    b = 2,
    c = 3,
    d = 4,
    e = 5,
    f = 6,
    g = 7,
    h = 8,
    i = 9,
    j = 10,
    k = 11,
    l = 12,
    m = 13,
    n = 14,
    o = 15,
    p = 16,
    q = 17,
    r = 18,
    s = 19,
    t = 20,
    u = 21,
    v = 22,
    w = 23,
    x = 24,
    y = 25,
    z = 26,
    n0 = 27,
    n1 = 28,
    n2 = 29,
    n3 = 30,
    n4 = 31,
    n5 = 32,
    n6 = 33,
    n7 = 34,
    n8 = 35,
    n9 = 36,
    return_key = 37,
    tab = 38,
    space = 39,
    backspace = 40,
    escape = 41,
    delete = 42,
    home = 43,
    end = 44,
    page_up = 45,
    page_down = 46,
    left = 47,
    right = 48,
    up = 49,
    down = 50,
    f1 = 51,
    f2 = 52,
    f3 = 53,
    f4 = 54,
    f5 = 55,
    f6 = 56,
    f7 = 57,
    f8 = 58,
    f9 = 59,
    f10 = 60,
    f11 = 61,
    f12 = 62,
    shift_l = 63,
    shift_r = 64,
    ctrl_l = 65,
    ctrl_r = 66,
    alt_l = 67,
    alt_r = 68,
    command = 69,
    _,
};

pub const Modifiers = packed struct(u8) {
    shift: bool = false,
    ctrl: bool = false,
    alt: bool = false,
    command: bool = false,
    _: u4 = 0,
};

pub const ScreenInfo = extern struct {
    frame: Rect = .{},
    work_area: Rect = .{},
    scale: f32 = 1.0,
    is_primary: bool = false,
    _pad: [3]u8 = @splat(0),
};

pub const TextMetrics = extern struct {
    width: f32 = 0,
    height: f32 = 0,
    ascent: f32 = 0,
    descent: f32 = 0,
};

pub const PlatformCapabilities = extern struct {
    per_pixel_alpha_supported: bool = false,
    exclude_from_capture_supported: bool = false,
    hit_test_callback_supported: bool = false,
    hit_regions_supported: bool = false,
    is_wayland: bool = false,
    _pad: [3]u8 = @splat(0),
};

pub const AppOptions = struct {
    accessory: bool = false,
};

pub const WindowOptions = struct {
    title: [:0]const u8 = "",
    flags: WindowFlags = .{},
    frame: ?Rect = null,
    width: f32 = 800,
    height: f32 = 600,
};

comptime {
    std.debug.assert(@sizeOf(Point) == 8);
    std.debug.assert(@sizeOf(Size) == 8);
    std.debug.assert(@sizeOf(Rect) == 16);
    std.debug.assert(@sizeOf(Color) == 16);
    std.debug.assert(@sizeOf(ScreenInfo) == 40);
    std.debug.assert(@sizeOf(TextMetrics) == 16);
    std.debug.assert(@sizeOf(PlatformCapabilities) == 8);
    std.debug.assert(@sizeOf(WindowFlags) == 4);
    std.debug.assert(@sizeOf(Modifiers) == 1);
}

test "Rect geometry helpers" {
    const r: Rect = .{ .x = 10, .y = 20, .w = 100, .h = 50 };
    try std.testing.expect(!r.isEmpty());
    try std.testing.expect(r.contains(10, 20));
    try std.testing.expect(r.contains(109.9, 69.9));
    try std.testing.expect(!r.contains(110, 20));
    try std.testing.expect(!r.contains(10, 70));

    const b: Rect = .{ .x = 50, .y = 40, .w = 100, .h = 50 };
    try std.testing.expect(r.intersects(b));
    try std.testing.expectEqual(Rect{ .x = 50, .y = 40, .w = 60, .h = 30 }, r.intersect(b));
    try std.testing.expect(r.intersect(.{ .x = 200, .y = 200, .w = 10, .h = 10 }).isEmpty());

    try std.testing.expectEqual(Rect{ .x = 15, .y = 24, .w = 90, .h = 42 }, r.inset(5, 4));
    try std.testing.expect(r.inset(60, 10).isEmpty());
}

test "Rect cuts and splits" {
    var r: Rect = .{ .x = 0, .y = 0, .w = 200, .h = 100 };
    const top = r.cutTop(20);
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 200, .h = 20 }, top);
    const bot = r.cutBottom(10);
    try std.testing.expectEqual(Rect{ .x = 0, .y = 90, .w = 200, .h = 10 }, bot);
    const left = r.cutLeft(50);
    try std.testing.expectEqual(Rect{ .x = 0, .y = 20, .w = 50, .h = 70 }, left);
    const right = r.cutRight(30);
    try std.testing.expectEqual(Rect{ .x = 170, .y = 20, .w = 30, .h = 70 }, right);
    try std.testing.expectEqual(Rect{ .x = 50, .y = 20, .w = 120, .h = 70 }, r);

    const h = r.splitH(0.25);
    try std.testing.expectEqual(Rect{ .x = 50, .y = 20, .w = 30, .h = 70 }, h[0]);
    try std.testing.expectEqual(Rect{ .x = 80, .y = 20, .w = 90, .h = 70 }, h[1]);

    const v = r.splitV(0.5);
    try std.testing.expectEqual(Rect{ .x = 50, .y = 20, .w = 120, .h = 35 }, v[0]);
    try std.testing.expectEqual(Rect{ .x = 50, .y = 55, .w = 120, .h = 35 }, v[1]);
}

test "Rect toPhysical, fromPhysical, and toPhysicalEven" {
    const r: Rect = .{ .x = 10.4, .y = 21.1, .w = 100.9, .h = 51.4 };
    try std.testing.expectEqual(Rect{ .x = 20, .y = 42, .w = 200, .h = 102 }, r.toPhysicalEven(2.0));
    try std.testing.expectEqual(Rect{ .x = 10, .y = 20, .w = 100, .h = 50 }, r.toPhysicalEven(1.0));

    const exact: Rect = .{ .x = 10, .y = 20, .w = 101, .h = 51 };
    try std.testing.expectEqual(Rect{ .x = 10, .y = 20, .w = 101, .h = 51 }, exact.toPhysical(1.0));
    try std.testing.expectEqual(Rect{ .x = 13, .y = 25, .w = 126, .h = 64 }, exact.toPhysical(1.25));
    try std.testing.expectEqual(Rect{ .x = 15, .y = 30, .w = 152, .h = 77 }, exact.toPhysical(1.5));
    try std.testing.expectEqual(Rect{ .x = 20, .y = 40, .w = 202, .h = 102 }, exact.toPhysical(2.0));

    const phys: Rect = .{ .x = 20, .y = 40, .w = 202, .h = 102 };
    try std.testing.expectEqual(exact, phys.fromPhysical(2.0));
}

test "Color hex and WindowFlags bit layout" {
    const c = Color.hex(0xFF8000);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), c.r, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 128.0 / 255.0), c.g, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), c.b, 0.001);
    try std.testing.expectEqual(@as(f32, 1.0), c.a);

    const flags: WindowFlags = .{
        .title = false,
        .maximize = false,
        .minimize = false,
        .close = false,
        .resizable = false,
        .transparent = true,
        .always_on_top = true,
        .exclude_from_capture = true,
        .no_shadow = true,
        .non_activating = true,
    };
    const bits: u32 = @backingInt(flags);
    try std.testing.expectEqual(@as(u32, (1 << 6) | (1 << 7) | (1 << 8) | (1 << 9) | (1 << 10)), bits);
}
