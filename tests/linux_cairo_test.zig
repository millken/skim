//! Offscreen Cairo + PangoCairo tests for the Linux backend.
//! Runs without any X11/Wayland DISPLAY.

const std = @import("std");
const testing = std.testing;

const Rect = extern struct {
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 0,
    h: f32 = 0,
};

const TextMetrics = extern struct {
    width: f32 = 0,
    height: f32 = 0,
    ascent: f32 = 0,
    descent: f32 = 0,
};

const Capabilities = extern struct {
    per_pixel_alpha_supported: bool = false,
    exclude_from_capture_supported: bool = false,
    hit_test_callback_supported: bool = false,
    hit_regions_supported: bool = false,
    is_wayland: bool = false,
    _pad: [3]u8 = @splat(0),
};

const ScreenInfo = extern struct {
    frame: Rect = .{},
    work_area: Rect = .{},
    scale: f32 = 1.0,
    is_primary: bool = false,
    _pad: [3]u8 = @splat(0),
};

extern "c" fn skim_lin_test_offscreen_create(width: i32, height: i32) ?*anyopaque;
extern "c" fn skim_lin_test_offscreen_create_scaled(width: i32, height: i32, scale: f64) ?*anyopaque;
extern "c" fn skim_lin_test_offscreen_dc(handle: ?*anyopaque) ?*anyopaque;
extern "c" fn skim_lin_test_offscreen_flush(handle: ?*anyopaque) void;
extern "c" fn skim_lin_test_offscreen_read_pixel(
    handle: ?*anyopaque,
    x: i32,
    y: i32,
    out_r: *u8,
    out_g: *u8,
    out_b: *u8,
    out_a: *u8,
) bool;
extern "c" fn skim_lin_test_offscreen_destroy(handle: ?*anyopaque) void;

extern "c" fn skim_os_surface_create(logical_w: u32, logical_h: u32, scale: f32) ?*anyopaque;
extern "c" fn skim_os_surface_begin_draw(surface: ?*anyopaque) ?*anyopaque;
extern "c" fn skim_os_surface_end_draw(surface: ?*anyopaque) void;
extern "c" fn skim_os_surface_copy_rgba(surface: ?*anyopaque, dst: [*]u8, dst_stride: u32) bool;
extern "c" fn skim_os_surface_destroy(surface: ?*anyopaque) void;

extern "c" fn skim_os_draw_get_width(dc: ?*anyopaque) f32;
extern "c" fn skim_os_draw_get_height(dc: ?*anyopaque) f32;
extern "c" fn skim_os_draw_dirty_rect(dc: ?*anyopaque) Rect;
extern "c" fn skim_os_draw_clear_rect(dc: ?*anyopaque, x: f32, y: f32, w: f32, h: f32) void;
extern "c" fn skim_os_draw_fill_color(dc: ?*anyopaque, r: f32, g: f32, b: f32, a: f32) void;
extern "c" fn skim_os_draw_fill_rect(dc: ?*anyopaque, x: f32, y: f32, w: f32, h: f32) void;
extern "c" fn skim_os_draw_fill_round_rect(dc: ?*anyopaque, x: f32, y: f32, w: f32, h: f32, radius: f32) void;
extern "c" fn skim_os_draw_shadow_round_rect(
    dc: ?*anyopaque,
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    radius: f32,
    blur: f32,
    offset_x: f32,
    offset_y: f32,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
) void;
extern "c" fn skim_os_draw_stroke_color(dc: ?*anyopaque, r: f32, g: f32, b: f32, a: f32) void;
extern "c" fn skim_os_draw_line_width(dc: ?*anyopaque, width: f32) void;
extern "c" fn skim_os_draw_line_cap(dc: ?*anyopaque, cap: u8) void;
extern "c" fn skim_os_draw_line_join(dc: ?*anyopaque, join: u8) void;
extern "c" fn skim_os_draw_line_dash(dc: ?*anyopaque, dashes: ?[*]const f32, count: u32, offset: f32) void;
extern "c" fn skim_os_draw_stroke_line(dc: ?*anyopaque, x0: f32, y0: f32, x1: f32, y1: f32) void;
extern "c" fn skim_os_draw_stroke_round_rect(dc: ?*anyopaque, x: f32, y: f32, w: f32, h: f32, radius: f32) void;
extern "c" fn skim_os_draw_path_begin(dc: ?*anyopaque) void;
extern "c" fn skim_os_draw_path_move_to(dc: ?*anyopaque, x: f32, y: f32) void;
extern "c" fn skim_os_draw_path_line_to(dc: ?*anyopaque, x: f32, y: f32) void;
extern "c" fn skim_os_draw_path_curve_to(dc: ?*anyopaque, cx1: f32, cy1: f32, cx2: f32, cy2: f32, x: f32, y: f32) void;
extern "c" fn skim_os_draw_path_close(dc: ?*anyopaque) void;
extern "c" fn skim_os_draw_path_fill_stroke(dc: ?*anyopaque) void;
extern "c" fn skim_os_draw_save(dc: ?*anyopaque) void;
extern "c" fn skim_os_draw_restore(dc: ?*anyopaque) void;
extern "c" fn skim_os_draw_translate(dc: ?*anyopaque, tx: f32, ty: f32) void;
extern "c" fn skim_os_draw_scale(dc: ?*anyopaque, sx: f32, sy: f32) void;
extern "c" fn skim_os_draw_rotate(dc: ?*anyopaque, radians: f32) void;
extern "c" fn skim_os_draw_clip_rect(dc: ?*anyopaque, x: f32, y: f32, w: f32, h: f32) void;
extern "c" fn skim_os_draw_clip_round_rect(dc: ?*anyopaque, x: f32, y: f32, w: f32, h: f32, radius: f32) void;
extern "c" fn skim_os_draw_fill_linear_gradient(
    dc: ?*anyopaque,
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
    comps: [*]const f32,
    stops: ?[*]const f32,
    n: u32,
) void;
extern "c" fn skim_os_draw_font(dc: ?*anyopaque, family: [*:0]const u8, size: f32) void;
extern "c" fn skim_os_draw_font_styled(dc: ?*anyopaque, family: [*:0]const u8, size: f32, style_flags: u8) void;
extern "c" fn skim_os_draw_text_color(dc: ?*anyopaque, r: f32, g: f32, b: f32, a: f32) void;
extern "c" fn skim_os_draw_text_align(dc: ?*anyopaque, h_align: u8, v_align: u8) void;
extern "c" fn skim_os_draw_text(dc: ?*anyopaque, str: [*:0]const u8, x: f32, y: f32) void;
extern "c" fn skim_os_draw_measure_text(dc: ?*anyopaque, str: [*:0]const u8) TextMetrics;
extern "c" fn skim_os_image_from_rgba(width: u32, height: u32, stride: u32, rgba: [*]const u8) ?*anyopaque;
extern "c" fn skim_os_image_destroy(img: ?*anyopaque) void;
extern "c" fn skim_os_draw_image_filter(dc: ?*anyopaque, filter: u8) void;
extern "c" fn skim_os_draw_image_rect(dc: ?*anyopaque, img: ?*anyopaque, src: Rect, dst: Rect) void;

extern "c" fn skim_os_app_is_dark_mode() bool;
extern "c" fn skim_os_capabilities() Capabilities;
extern "c" fn skim_os_window_capabilities(win: ?*anyopaque) Capabilities;
extern "c" fn skim_os_screen_count() u32;
extern "c" fn skim_os_screen_list(out: [*]ScreenInfo, cap: u32) u32;

const Pixel = struct { r: u8, g: u8, b: u8, a: u8 };

fn readPixel(os: ?*anyopaque, x: i32, y: i32) !Pixel {
    var p: Pixel = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    try testing.expect(skim_lin_test_offscreen_read_pixel(os, x, y, &p.r, &p.g, &p.b, &p.a));
    return p;
}

test "fill opaque rect and clearRect cutout" {
    const os = skim_lin_test_offscreen_create(64, 64) orelse return error.OutOfMemory;
    defer skim_lin_test_offscreen_destroy(os);
    const dc = skim_lin_test_offscreen_dc(os);

    try testing.expectEqual(@as(f32, 64), skim_os_draw_get_width(dc));
    try testing.expectEqual(@as(f32, 64), skim_os_draw_get_height(dc));
    const dirty = skim_os_draw_dirty_rect(dc);
    try testing.expectEqual(@as(f32, 64), dirty.w);
    try testing.expectEqual(@as(f32, 64), dirty.h);

    skim_os_draw_fill_color(dc, 1.0, 0.25, 0.0, 1.0);
    skim_os_draw_fill_rect(dc, 4, 4, 56, 56);

    const before_clear = try readPixel(os, 32, 32);
    try testing.expectEqual(@as(u8, 255), before_clear.a);
    try testing.expectEqual(@as(u8, 255), before_clear.r);
    try testing.expect(before_clear.g > 55 and before_clear.g < 75);
    try testing.expectEqual(@as(u8, 0), before_clear.b);

    // Punch a transparent hole inside the opaque rect.
    skim_os_draw_clear_rect(dc, 20, 20, 24, 24);
    skim_lin_test_offscreen_flush(os);

    const inner = try readPixel(os, 32, 32);
    try testing.expectEqual(@as(u8, 0), inner.a);

    const outer = try readPixel(os, 10, 10);
    try testing.expectEqual(@as(u8, 255), outer.a);
    try testing.expectEqual(@as(u8, 255), outer.r);

    const outside = try readPixel(os, 1, 1);
    try testing.expectEqual(@as(u8, 0), outside.a);
}

test "measureText and drawText return valid metrics" {
    const os = skim_lin_test_offscreen_create(200, 80) orelse return error.OutOfMemory;
    defer skim_lin_test_offscreen_destroy(os);
    const dc = skim_lin_test_offscreen_dc(os);

    skim_os_draw_font(dc, "sans-serif", 16.0);
    const m = skim_os_draw_measure_text(dc, "Hello skim");
    try testing.expect(m.width > 0.0);
    try testing.expect(m.height > 0.0);
    try testing.expect(m.ascent > 0.0);

    skim_os_draw_text_color(dc, 1.0, 1.0, 1.0, 1.0);
    skim_os_draw_text_align(dc, 2, 2);
    skim_os_draw_text(dc, "Hello skim", 100.0, 40.0);
    skim_lin_test_offscreen_flush(os);
}

test "imageFromRGBA and drawImageRect crop and scale" {
    const os = skim_lin_test_offscreen_create(64, 64) orelse return error.OutOfMemory;
    defer skim_lin_test_offscreen_destroy(os);
    const dc = skim_lin_test_offscreen_dc(os);

    // 2x2 image: TL=red, TR=green, BL=blue, BR=white.
    const rgba = [_]u8{
        255, 0, 0,   255, 0,   255, 0,   255,
        0,   0, 255, 255, 255, 255, 255, 255,
    };
    const img = skim_os_image_from_rgba(2, 2, 8, &rgba) orelse return error.ImageCreateFailed;
    defer skim_os_image_destroy(img);

    // Crop bottom-left blue pixel (0,1,1,1) and scale into (10,10,20,20).
    skim_os_draw_image_rect(
        dc,
        img,
        .{ .x = 0, .y = 1, .w = 1, .h = 1 },
        .{ .x = 10, .y = 10, .w = 20, .h = 20 },
    );
    // Crop top-right green pixel (1,0,1,1) and scale into (34,10,20,20).
    skim_os_draw_image_rect(
        dc,
        img,
        .{ .x = 1, .y = 0, .w = 1, .h = 1 },
        .{ .x = 34, .y = 10, .w = 20, .h = 20 },
    );
    skim_lin_test_offscreen_flush(os);

    const blue = try readPixel(os, 20, 20);
    try testing.expectEqual(Pixel{ .r = 0, .g = 0, .b = 255, .a = 255 }, blue);

    const green = try readPixel(os, 44, 20);
    try testing.expectEqual(Pixel{ .r = 0, .g = 255, .b = 0, .a = 255 }, green);

    const gap = try readPixel(os, 32, 20);
    try testing.expectEqual(@as(u8, 0), gap.a);
}

test "rounded rect, gradient, transform, clip, and path primitives" {
    const os = skim_lin_test_offscreen_create(100, 100) orelse return error.OutOfMemory;
    defer skim_lin_test_offscreen_destroy(os);
    const dc = skim_lin_test_offscreen_dc(os);

    skim_os_draw_save(dc);
    skim_os_draw_clip_rect(dc, 0, 0, 50, 50);
    const comps = [_]f32{
        1.0, 0.0, 0.0, 1.0,
        0.0, 0.0, 1.0, 1.0,
    };
    skim_os_draw_fill_linear_gradient(dc, 0, 0, 50, 0, &comps, null, 2);
    skim_os_draw_restore(dc);

    const grad_l = try readPixel(os, 2, 25);
    const grad_r = try readPixel(os, 48, 25);
    try testing.expect(grad_l.r > grad_l.b);
    try testing.expect(grad_r.b > grad_r.r);
    const outside_clip = try readPixel(os, 75, 25);
    try testing.expectEqual(@as(u8, 0), outside_clip.a);

    skim_os_draw_save(dc);
    skim_os_draw_translate(dc, 60, 60);
    skim_os_draw_rotate(dc, 0.1);
    skim_os_draw_scale(dc, 1.0, 1.0);
    skim_os_draw_fill_color(dc, 0.0, 1.0, 0.0, 1.0);
    skim_os_draw_stroke_color(dc, 1.0, 1.0, 1.0, 1.0);
    skim_os_draw_line_width(dc, 2.0);
    skim_os_draw_fill_round_rect(dc, -15, -15, 30, 30, 6);
    skim_os_draw_stroke_round_rect(dc, -15, -15, 30, 30, 6);
    skim_os_draw_restore(dc);

    skim_os_draw_path_begin(dc);
    skim_os_draw_path_move_to(dc, 10, 70);
    skim_os_draw_path_line_to(dc, 40, 70);
    skim_os_draw_path_curve_to(dc, 45, 80, 35, 90, 25, 90);
    skim_os_draw_path_close(dc);
    skim_os_draw_path_fill_stroke(dc);
    skim_lin_test_offscreen_flush(os);

    const rr_center = try readPixel(os, 60, 60);
    try testing.expectEqual(@as(u8, 255), rr_center.a);
    try testing.expect(rr_center.g > 200);
}

test "save and restore preserve fill, stroke, line width, font, and align state" {
    const os = skim_lin_test_offscreen_create(128, 64) orelse return error.OutOfMemory;
    defer skim_lin_test_offscreen_destroy(os);
    const dc = skim_lin_test_offscreen_dc(os);

    skim_os_draw_fill_color(dc, 1.0, 0.0, 0.0, 1.0); // red
    skim_os_draw_stroke_color(dc, 0.0, 1.0, 0.0, 1.0); // green
    skim_os_draw_line_width(dc, 2.0);
    skim_os_draw_font(dc, "sans-serif", 12.0);
    skim_os_draw_text_color(dc, 1.0, 1.0, 0.0, 1.0);
    skim_os_draw_text_align(dc, 3, 4); // right, bottom
    const m_before = skim_os_draw_measure_text(dc, "State");

    skim_os_draw_save(dc);
    skim_os_draw_fill_color(dc, 0.0, 0.0, 1.0, 1.0); // blue
    skim_os_draw_stroke_color(dc, 1.0, 1.0, 1.0, 1.0); // white
    skim_os_draw_line_width(dc, 10.0);
    skim_os_draw_font(dc, "sans-serif", 32.0);
    skim_os_draw_text_color(dc, 0.0, 0.0, 0.0, 1.0);
    skim_os_draw_text_align(dc, 0, 1); // left, top
    const m_inner = skim_os_draw_measure_text(dc, "State");
    try testing.expect(m_inner.height > m_before.height * 1.5);
    skim_os_draw_restore(dc);

    // Fill color must be back to red.
    skim_os_draw_fill_rect(dc, 4, 4, 20, 20);
    // Stroke color and line width (2px, not 10px) must be back to green.
    skim_os_draw_stroke_line(dc, 40, 20, 80, 20);
    // Font size must be back to 12.0.
    const m_after = skim_os_draw_measure_text(dc, "State");
    try testing.expectApproxEqAbs(m_before.width, m_after.width, 0.5);
    try testing.expectApproxEqAbs(m_before.height, m_after.height, 0.5);
    skim_lin_test_offscreen_flush(os);

    const fill_px = try readPixel(os, 14, 14);
    try testing.expectEqual(Pixel{ .r = 255, .g = 0, .b = 0, .a = 255 }, fill_px);

    const stroke_center = try readPixel(os, 60, 20);
    try testing.expectEqual(Pixel{ .r = 0, .g = 255, .b = 0, .a = 255 }, stroke_center);

    // With 2px stroke centered on y=20, y=24 must be untouched (unlike a 10px stroke).
    const stroke_far = try readPixel(os, 60, 24);
    try testing.expectEqual(@as(u8, 0), stroke_far.a);

    // Text alignment restored: draw at (120, 50) with right/bottom align leaves x=122 untouched.
    skim_os_draw_text(dc, "State", 120.0, 50.0);
    skim_lin_test_offscreen_flush(os);
    const right_of_anchor = try readPixel(os, 124, 46);
    try testing.expectEqual(@as(u8, 0), right_of_anchor.a);
}

test "lineCap, lineJoin, lineDash and save/restore semantics" {
    const os = skim_lin_test_offscreen_create(160, 100);
    try testing.expect(os != null);
    defer skim_lin_test_offscreen_destroy(os);
    const dc = skim_lin_test_offscreen_dc(os);
    try testing.expect(dc != null);

    skim_os_draw_stroke_color(dc, 0.0, 1.0, 0.0, 1.0);
    skim_os_draw_line_width(dc, 4.0);

    // Dashed stroke inside save/restore: dash=10, gap=10
    const dashes = [_]f32{ 10.0, 10.0 };
    skim_os_draw_save(dc);
    skim_os_draw_line_cap(dc, 1); // round
    skim_os_draw_line_join(dc, 1); // round
    skim_os_draw_line_dash(dc, &dashes, dashes.len, 0.0);
    skim_os_draw_stroke_line(dc, 10.0, 20.0, 70.0, 20.0);
    skim_os_draw_restore(dc);

    // Solid stroke after restore must paint across the gap coordinate
    skim_os_draw_stroke_line(dc, 10.0, 50.0, 70.0, 50.0);
    skim_lin_test_offscreen_flush(os);

    const dash_on = try readPixel(os, 15, 20);
    try testing.expectEqual(@as(u8, 255), dash_on.a);
    // With round caps (radius 2px), middle of gap [22, 28] at x=25 is empty
    const dash_gap = try readPixel(os, 25, 20);
    try testing.expectEqual(@as(u8, 0), dash_gap.a);

    const solid_after = try readPixel(os, 25, 50);
    try testing.expectEqual(@as(u8, 255), solid_after.a);
}

test "shadowRoundRect produces smooth Gaussian alpha falloff" {
    const os = skim_lin_test_offscreen_create(200, 160);
    try testing.expect(os != null);
    defer skim_lin_test_offscreen_destroy(os);
    const dc = skim_lin_test_offscreen_dc(os);
    try testing.expect(dc != null);

    skim_os_draw_shadow_round_rect(dc, 60.0, 50.0, 80.0, 50.0, 8.0, 14.0, 0.0, 4.0, 0.0, 0.0, 0.0, 0.5);
    skim_lin_test_offscreen_flush(os);

    const inside = try readPixel(os, 100, 78);
    const near_below = try readPixel(os, 100, 105);
    const mid_below = try readPixel(os, 100, 112);
    const far_outside = try readPixel(os, 100, 155);

    try testing.expect(inside.a > 100);
    try testing.expect(near_below.a > mid_below.a);
    try testing.expect(mid_below.a > 0);
    try testing.expectEqual(@as(u8, 0), far_outside.a);
}

test "HiDPI 2x surface renders crisp physical-resolution shadow and clearRect" {
    // 100x80 logical points at 2.0x -> 200x160 physical pixels
    const os = skim_lin_test_offscreen_create_scaled(100, 80, 2.0);
    try testing.expect(os != null);
    defer skim_lin_test_offscreen_destroy(os);
    const dc = skim_lin_test_offscreen_dc(os);
    try testing.expect(dc != null);

    // Logical dimensions remain 100x80
    try testing.expectApproxEqAbs(@as(f32, 100.0), skim_os_draw_get_width(dc), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 80.0), skim_os_draw_get_height(dc), 0.01);

    // Shadow in logical coords (30, 20, 40, 25) -> physical (60, 40, 80, 50)
    skim_os_draw_shadow_round_rect(dc, 30.0, 20.0, 40.0, 25.0, 4.0, 12.0, 0.0, 2.0, 0.0, 0.0, 0.0, 0.6);
    // Cut out a logical hole (35, 25, 10, 10) -> physical (70, 50, 20, 20)
    skim_os_draw_clear_rect(dc, 35.0, 25.0, 10.0, 10.0);
    skim_lin_test_offscreen_flush(os);

    // Inside physical hole -> alpha 0
    const hole_px = try readPixel(os, 80, 60);
    try testing.expectEqual(@as(u8, 0), hole_px.a);

    // Just outside physical hole at x=91 (logical 45.5) -> shadow intact
    const beside_hole = try readPixel(os, 91, 60);
    try testing.expect(beside_hole.a > 120);

    // Adjacent physical pixels below shadow bottom edge (y=94 vs y=95..100) show smooth 2x falloff
    const p1 = try readPixel(os, 100, 96);
    const p2 = try readPixel(os, 100, 100);
    const p3 = try readPixel(os, 100, 106);
    try testing.expect(p1.a > p2.a);
    try testing.expect(p2.a > p3.a);
    try testing.expect(p3.a > 0);
}

test "capabilities and screen queries are safe without DISPLAY" {
    const caps = skim_os_capabilities();
    try testing.expect(caps.hit_regions_supported);
    try testing.expect(!caps.exclude_from_capture_supported);
    try testing.expect(!caps.hit_test_callback_supported);

    const wcaps = skim_os_window_capabilities(null);
    try testing.expectEqual(caps, wcaps);

    const n = skim_os_screen_count();
    var buf: [4]ScreenInfo = @splat(.{});
    const written = skim_os_screen_list(&buf, buf.len);
    if (n == 0) {
        try testing.expectEqual(@as(u32, 0), written);
    } else {
        try testing.expect(written >= 1 and written <= buf.len);
    }
}

test "skim_os_surface HiDPI offscreen render, image blit, and unpremultiplied RGBA copy" {
    const surf = skim_os_surface_create(100, 60, 2.0);
    try testing.expect(surf != null);
    defer skim_os_surface_destroy(surf);

    const src_rgba = [_]u8{
        20, 40,  200, 255, 200, 30,  30,  255,
        30, 200, 40,  255, 240, 240, 240, 255,
    };
    const img = skim_os_image_from_rgba(2, 2, 8, &src_rgba);
    try testing.expect(img != null);
    defer skim_os_image_destroy(img);

    const dc = skim_os_surface_begin_draw(surf);
    try testing.expect(dc != null);
    try testing.expectApproxEqAbs(@as(f32, 100.0), skim_os_draw_get_width(dc), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 60.0), skim_os_draw_get_height(dc), 0.01);

    // Draw background image stretched to fill surface, then semi-transparent green overlay
    skim_os_draw_image_rect(dc, img, .{ .x = 0, .y = 0, .w = 2, .h = 2 }, .{ .x = 0, .y = 0, .w = 100, .h = 60 });
    skim_os_draw_fill_color(dc, 0.0, 1.0, 0.0, 0.5);
    skim_os_draw_fill_rect(dc, 40.0, 20.0, 20.0, 20.0);
    skim_os_surface_end_draw(surf);

    const phys_w: usize = 200;
    const phys_h: usize = 120;
    const buf = try testing.allocator.alloc(u8, phys_w * phys_h * 4);
    defer testing.allocator.free(buf);
    try testing.expect(skim_os_surface_copy_rgba(surf, buf.ptr, @intCast(phys_w * 4)));

    // Top-left physical pixel (10,10) -> blue image quadrant (20, 40, 200, 255)
    const tl = (10 * phys_w + 10) * 4;
    try testing.expectEqual(@as(u8, 20), buf[tl + 0]);
    try testing.expectEqual(@as(u8, 40), buf[tl + 1]);
    try testing.expectEqual(@as(u8, 200), buf[tl + 2]);
    try testing.expectEqual(@as(u8, 255), buf[tl + 3]);

    // Inside green 50% overlay at (logical 45,25 -> physical 90,50, over blue bg)
    const ov = (50 * phys_w + 90) * 4;
    try testing.expect(buf[ov + 1] > buf[ov + 0]);
    try testing.expect(buf[ov + 1] > 130);
    try testing.expectEqual(@as(u8, 255), buf[ov + 3]);
}

test "clipRoundRect masks sharp corners and respects save/restore" {
    const os = skim_lin_test_offscreen_create(60, 60) orelse return error.OutOfMemory;
    defer skim_lin_test_offscreen_destroy(os);
    const dc = skim_lin_test_offscreen_dc(os);

    skim_os_draw_save(dc);
    skim_os_draw_clip_round_rect(dc, 10, 10, 40, 40, 12);
    skim_os_draw_fill_color(dc, 1.0, 0.0, 0.0, 1.0);
    skim_os_draw_fill_rect(dc, 0, 0, 60, 60);
    skim_os_draw_restore(dc);

    skim_os_draw_fill_color(dc, 0.0, 0.0, 1.0, 1.0);
    skim_os_draw_fill_rect(dc, 0, 52, 8, 8);
    skim_lin_test_offscreen_flush(os);

    const center = try readPixel(os, 30, 30);
    try testing.expectEqual(Pixel{ .r = 255, .g = 0, .b = 0, .a = 255 }, center);

    const sharp_corner = try readPixel(os, 11, 11);
    try testing.expectEqual(@as(u8, 0), sharp_corner.a);

    const outside = try readPixel(os, 5, 5);
    try testing.expectEqual(@as(u8, 0), outside.a);

    const after_restore = try readPixel(os, 4, 56);
    try testing.expectEqual(Pixel{ .r = 0, .g = 0, .b = 255, .a = 255 }, after_restore);
}

test "imageFilter switches nearest vs linear and respects save/restore" {
    const os = skim_lin_test_offscreen_create(20, 30) orelse return error.OutOfMemory;
    defer skim_lin_test_offscreen_destroy(os);
    const dc = skim_lin_test_offscreen_dc(os);

    // 2x1 image: left=red, right=blue
    const rgba = [_]u8{
        255, 0, 0,   255,
        0,   0, 255, 255,
    };
    const img = skim_os_image_from_rgba(2, 1, 8, &rgba) orelse return error.ImageCreateFailed;
    defer skim_os_image_destroy(img);

    // Default linear (y=0..10)
    skim_os_draw_image_rect(dc, img, .{ .x = 0, .y = 0, .w = 2, .h = 1 }, .{ .x = 0, .y = 0, .w = 20, .h = 10 });

    // Nearest inside save/restore (y=10..20)
    skim_os_draw_save(dc);
    skim_os_draw_image_filter(dc, 1);
    skim_os_draw_image_rect(dc, img, .{ .x = 0, .y = 0, .w = 2, .h = 1 }, .{ .x = 0, .y = 10, .w = 20, .h = 10 });
    skim_os_draw_restore(dc);

    // Restored linear (y=20..30)
    skim_os_draw_image_rect(dc, img, .{ .x = 0, .y = 0, .w = 2, .h = 1 }, .{ .x = 0, .y = 20, .w = 20, .h = 10 });
    skim_lin_test_offscreen_flush(os);

    const lin_mid = try readPixel(os, 9, 5);
    try testing.expect(lin_mid.r > 10 and lin_mid.b > 10);

    const near_l = try readPixel(os, 9, 15);
    const near_r = try readPixel(os, 10, 15);
    try testing.expectEqual(Pixel{ .r = 255, .g = 0, .b = 0, .a = 255 }, near_l);
    try testing.expectEqual(Pixel{ .r = 0, .g = 0, .b = 255, .a = 255 }, near_r);

    const restored_mid = try readPixel(os, 9, 25);
    try testing.expect(restored_mid.r > 10 and restored_mid.b > 10);
}

test "fontStyled and app isDarkMode work offscreen" {
    const os = skim_lin_test_offscreen_create(200, 80) orelse return error.OutOfMemory;
    defer skim_lin_test_offscreen_destroy(os);
    const dc = skim_lin_test_offscreen_dc(os);

    skim_os_draw_font(dc, "sans-serif", 16.0);
    const m_reg = skim_os_draw_measure_text(dc, "Skim Bold Test");

    skim_os_draw_font_styled(dc, "sans-serif", 16.0, 3); // bold | italic
    const m_bi = skim_os_draw_measure_text(dc, "Skim Bold Test");
    try testing.expect(m_bi.width > 0.0);
    try testing.expect(m_bi.height > 0.0);
    try testing.expect(m_reg.width > 0.0);

    skim_os_draw_text_color(dc, 1.0, 1.0, 1.0, 1.0);
    skim_os_draw_text(dc, "Skim Bold Test", 10.0, 20.0);
    skim_lin_test_offscreen_flush(os);

    _ = skim_os_app_is_dark_mode();
}
