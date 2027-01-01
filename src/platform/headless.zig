//! Pure-memory headless backend implementing the exact skim backend contract.
//! Uses fixed static pools so tests run with zero backend heap allocations/leaks.

const std = @import("std");
const types = @import("../types.zig");
const events = @import("../events.zig");

pub const OsWindow = ?*anyopaque;
pub const OsDrawCtx = ?*anyopaque;
pub const OsImage = ?*anyopaque;
pub const OsTimer = ?*anyopaque;
pub const OsSurface = ?*anyopaque;

pub const TimerFn = ?*const fn (?*anyopaque) callconv(.c) void;
pub const DispatchFn = ?*const fn (?*anyopaque) callconv(.c) void;
pub const DrawFn = ?*const fn (?*anyopaque, OsDrawCtx) callconv(.c) void;
pub const MouseFn = ?*const fn (?*anyopaque, f32, f32, f32, f32, i32, i32, u32) callconv(.c) void;
pub const VoidFn = ?*const fn (?*anyopaque) callconv(.c) void;
pub const ScrollFn = ?*const fn (?*anyopaque, f32, f32) callconv(.c) void;
pub const KeyFn = ?*const fn (?*anyopaque, u16, u32, ?[*]const u8, i32) callconv(.c) void;
pub const FocusFn = ?*const fn (?*anyopaque, bool) callconv(.c) void;
pub const ResizeFn = ?*const fn (?*anyopaque, f32, f32) callconv(.c) void;
pub const MovedFn = ?*const fn (?*anyopaque, f32, f32) callconv(.c) void;
pub const CloseFn = ?*const fn (?*anyopaque) callconv(.c) bool;
pub const EditCommitFn = ?*const fn (?*anyopaque, ?[*:0]const u8) callconv(.c) void;
pub const HitTestFn = ?*const fn (?*anyopaque, f32, f32) callconv(.c) bool;
pub const DpiChangeFn = ?*const fn (?*anyopaque, f32) callconv(.c) void;
pub const TextInputFn = ?*const fn (?*anyopaque, ?[*:0]const u8) callconv(.c) void;
pub const ImePreeditFn = ?*const fn (?*anyopaque, ?[*:0]const u8, u32) callconv(.c) void;

pub const WindowCallbacks = extern struct {
    ctx: ?*anyopaque = null,
    on_draw: DrawFn = null,
    on_mouse_down: MouseFn = null,
    on_mouse_up: MouseFn = null,
    on_mouse_drag: MouseFn = null,
    on_mouse_move: MouseFn = null,
    on_mouse_enter: VoidFn = null,
    on_mouse_exit: VoidFn = null,
    on_scroll: ScrollFn = null,
    on_key_down: KeyFn = null,
    on_key_up: KeyFn = null,
    on_focus: FocusFn = null,
    on_resize: ResizeFn = null,
    on_moved: MovedFn = null,
    on_close: CloseFn = null,
    on_edit_commit: EditCommitFn = null,
    hit_test: HitTestFn = null,
    on_dpi_change: DpiChangeFn = null,
    on_text_input: TextInputFn = null,
    on_ime_preedit: ImePreeditFn = null,
};

pub const max_windows = 16;
pub const max_timers = 32;
pub const max_dispatch = 64;
pub const max_screens = 8;
pub const max_images = 64;
pub const max_hit_regions = 256;
pub const max_draw_ops = 1024;
pub const max_title = 256;
pub const max_text = 256;

pub const HitRegionMode = enum {
    full_intercept,
    regions,
    click_through,
};

pub const DrawOpKind = enum {
    auto_clear_dirty_rect,
    clear_rect,
    fill_color,
    fill_rect,
    fill_circle,
    fill_ellipse,
    fill_round_rect,
    shadow_round_rect,
    stroke_color,
    line_width,
    line_cap,
    line_join,
    line_dash,
    stroke_line,
    stroke_rect,
    stroke_circle,
    stroke_ellipse,
    stroke_round_rect,
    path_begin,
    path_move_to,
    path_line_to,
    path_curve_to,
    path_close,
    path_fill,
    path_stroke,
    path_fill_stroke,
    save,
    restore,
    translate,
    scale,
    rotate,
    clip_rect,
    clip_round_rect,
    fill_linear_gradient,
    font,
    text_color,
    text_align,
    text,
    image_filter,
    image,
    image_rect,
};

pub const DrawOp = struct {
    kind: DrawOpKind,
    rect: types.Rect = .{},
    src_rect: types.Rect = .{},
    color: types.Color = .{},
    a: f32 = 0,
    b: f32 = 0,
    c: f32 = 0,
    d: f32 = 0,
    e: f32 = 0,
    f: f32 = 0,
    image: OsImage = null,
    h_align: u8 = 0,
    v_align: u8 = 0,
    font_style: u8 = 0,
    image_filter: u8 = 0,
    stops_count: u8 = 0,
    text_buf: [max_text]u8 = @splat(0),
    text_len: u16 = 0,

    pub fn textSlice(self: *const DrawOp) []const u8 {
        return self.text_buf[0..self.text_len];
    }
};

const DrawStateSnapshot = struct {
    font_size: f32,
    font_style: types.FontStyle,
    image_filter: types.ImageFilter,
    line_cap: types.LineCap,
    line_join: types.LineJoin,
    dash_len: u8,
    dash_offset: f32,
    dash_buf: [16]f32,
    tx: f32 = 0,
    ty: f32 = 0,
};

const MockWindow = struct {
    in_use: bool = false,
    flags: types.WindowFlags = .{},
    frame: types.Rect = .{},
    has_pos: bool = false,
    visible: bool = false,
    title_buf: [max_title]u8 = @splat(0),
    title_len: usize = 0,
    dpi_scale: f32 = 2.0,
    opacity: f32 = 1.0,
    focused: bool = false,
    icon_width: u32 = 0,
    icon_height: u32 = 0,
    icon_set_count: u32 = 0,
    cursor: types.CursorShape = .arrow,
    cbs: WindowCallbacks = .{},

    pending_full_redraw: bool = false,
    pending_dirty_rect: ?types.Rect = null,
    current_dirty_rect: types.Rect = .{},
    in_draw: bool = false,

    font_size: f32 = 13.0,
    font_style: types.FontStyle = .{},
    image_filter: types.ImageFilter = .linear,
    line_cap: types.LineCap = .butt,
    line_join: types.LineJoin = .miter,
    dash_len: u8 = 0,
    dash_offset: f32 = 0,
    dash_buf: [16]f32 = @splat(0),
    state_stack: [16]DrawStateSnapshot = undefined,
    state_depth: usize = 0,
    ops: [max_draw_ops]DrawOp = undefined,
    ops_count: usize = 0,

    hit_region_mode: HitRegionMode = .full_intercept,
    hit_regions: [max_hit_regions]types.Rect = undefined,
    hit_regions_count: usize = 0,

    text_edit_active: bool = false,
    text_edit_rect: types.Rect = .{},
    text_edit_buf: [max_text]u8 = @splat(0),
    text_edit_len: usize = 0,

    ime_active: bool = false,
    ime_rect: types.Rect = .{},
};

const MockTimer = struct {
    in_use: bool = false,
    gen: u32 = 0,
    interval_ms: u32 = 0,
    next_fire_ms: u64 = 0,
    cb: TimerFn = null,
    ctx: ?*anyopaque = null,
};

const DispatchItem = struct {
    cb: DispatchFn = null,
    ctx: ?*anyopaque = null,
};

const MockImage = struct {
    in_use: bool = false,
    width: u32 = 0,
    height: u32 = 0,
    stride: u32 = 0,
    rgba: ?[]u8 = null,
};

const MockSurface = struct {
    in_use: bool = false,
    logical_w: u32 = 0,
    logical_h: u32 = 0,
    phys_w: u32 = 0,
    phys_h: u32 = 0,
    scale: f32 = 1.0,
    rgba: ?[]u8 = null,
    dc_win: MockWindow = .{},
    fill_color: types.Color = .{},
    tx: f32 = 0,
    ty: f32 = 0,
};

var g_app_init: bool = false;
var g_app_accessory: bool = false;
var g_app_running: bool = false;
var g_app_quit: bool = false;
var g_app_dpi: f32 = 2.0;
var g_ui_scale: f32 = 1.0;
var g_dark_mode: bool = false;
var g_now_ms: u64 = 0;
var g_caps: types.PlatformCapabilities = .{
    .per_pixel_alpha_supported = true,
    .exclude_from_capture_supported = true,
    .hit_test_callback_supported = true,
    .hit_regions_supported = true,
    .is_wayland = false,
};

var g_screens: [max_screens]types.ScreenInfo = undefined;
var g_screen_count: usize = 0;
var g_screens_initialized: bool = false;

var g_windows: [max_windows]MockWindow = @splat(.{});
var g_timers: [max_timers]MockTimer = @splat(.{});
var g_images: [max_images]MockImage = @splat(.{});
pub const max_surfaces = 8;
var g_surfaces: [max_surfaces]MockSurface = @splat(.{});
var g_dispatch_queue: [max_dispatch]DispatchItem = @splat(.{});
var g_dispatch_head: usize = 0;
var g_dispatch_tail: usize = 0;
var g_dispatch_count: usize = 0;

fn ensureDefaultScreens() void {
    if (g_screens_initialized) return;
    g_screens_initialized = true;
    g_screen_count = 2;
    g_screens[0] = .{
        .frame = .{ .x = 0, .y = 0, .w = 1920, .h = 1080 },
        .work_area = .{ .x = 0, .y = 24, .w = 1920, .h = 1056 },
        .scale = 2.0,
        .is_primary = true,
    };
    g_screens[1] = .{
        .frame = .{ .x = 1920, .y = 0, .w = 2560, .h = 1440 },
        .work_area = .{ .x = 1920, .y = 0, .w = 2560, .h = 1440 },
        .scale = 1.0,
        .is_primary = false,
    };
}

fn winPtr(handle: OsWindow) ?*MockWindow {
    const raw = handle orelse return null;
    const w: *MockWindow = @ptrCast(@alignCast(raw));
    if (!w.in_use) return null;
    return w;
}

fn drawWin(dc: OsDrawCtx) ?*MockWindow {
    const w = winPtr(dc) orelse return null;
    if (!w.in_draw) return null;
    return w;
}

fn surfaceForDc(dc: OsDrawCtx) ?*MockSurface {
    const w = drawWin(dc) orelse return null;
    for (&g_surfaces) |*s| {
        if (s.in_use and &s.dc_win == w) return s;
    }
    return null;
}

fn calcPhysDim(logical: u32, scale: f32) u32 {
    const s = if (scale > 0) scale else 1.0;
    return @max(@as(u32, 1), @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(logical)) * s))));
}

fn pushOp(w: *MockWindow, op: DrawOp) void {
    if (w.ops_count >= max_draw_ops) return;
    w.ops[w.ops_count] = op;
    w.ops_count += 1;
}

fn copyCString(dst: []u8, src: ?[*:0]const u8) usize {
    const ptr = src orelse return 0;
    const slice = std.mem.span(ptr);
    const n = @min(slice.len, dst.len);
    @memcpy(dst[0..n], slice[0..n]);
    return n;
}

fn copySlice(dst: []u8, src: []const u8) usize {
    const n = @min(src.len, dst.len);
    @memcpy(dst[0..n], src[0..n]);
    return n;
}

fn unionRect(a: types.Rect, b: types.Rect) types.Rect {
    if (a.isEmpty()) return b;
    if (b.isEmpty()) return a;
    const x0 = @min(a.x, b.x);
    const y0 = @min(a.y, b.y);
    const x1 = @max(a.x + a.w, b.x + b.w);
    const y1 = @max(a.y + a.h, b.y + b.h);
    return .{ .x = x0, .y = y0, .w = x1 - x0, .h = y1 - y0 };
}

// ============================================================================
// Headless test control & inspection helpers
// ============================================================================

pub fn reset() void {
    g_app_init = false;
    g_app_accessory = false;
    g_app_running = false;
    g_app_quit = false;
    g_app_dpi = 2.0;
    g_ui_scale = 1.0;
    g_dark_mode = false;
    g_now_ms = 0;
    g_caps = .{
        .per_pixel_alpha_supported = true,
        .exclude_from_capture_supported = true,
        .hit_test_callback_supported = true,
        .hit_regions_supported = true,
        .is_wayland = false,
    };
    g_screens_initialized = false;
    ensureDefaultScreens();
    for (&g_windows) |*w| w.* = .{};
    for (&g_timers) |*t| t.* = .{};
    for (&g_images) |*im| {
        if (im.rgba) |buf| std.heap.page_allocator.free(buf);
        im.* = .{};
    }
    for (&g_surfaces) |*s| {
        if (s.rgba) |buf| std.heap.page_allocator.free(buf);
        s.* = .{};
    }
    g_dispatch_head = 0;
    g_dispatch_tail = 0;
    g_dispatch_count = 0;
}

pub fn setScreens(screens: []const types.ScreenInfo) void {
    const n = @min(screens.len, max_screens);
    for (screens[0..n], 0..) |s, i| g_screens[i] = s;
    g_screen_count = n;
    g_screens_initialized = true;
}

pub fn setCapabilities(caps: types.PlatformCapabilities) void {
    g_caps = caps;
}

pub fn isAppInitialized() bool {
    return g_app_init;
}

pub fn isAppAccessory() bool {
    return g_app_accessory;
}

pub fn isAppRunning() bool {
    return g_app_running;
}

pub fn wasAppQuit() bool {
    return g_app_quit;
}

pub fn currentTimeMs() u64 {
    return g_now_ms;
}

pub fn advanceTimeMs(ms: u32) void {
    const target = g_now_ms + ms;
    while (true) {
        var earliest_idx: ?usize = null;
        var earliest_time: u64 = target + 1;
        for (&g_timers, 0..) |*t, i| {
            if (t.in_use and t.next_fire_ms <= target and t.next_fire_ms < earliest_time) {
                earliest_time = t.next_fire_ms;
                earliest_idx = i;
            }
        }
        const idx = earliest_idx orelse break;
        g_now_ms = earliest_time;
        const timer = &g_timers[idx];
        const gen = timer.gen;
        const cb = timer.cb;
        const ctx = timer.ctx;
        const interval = @max(timer.interval_ms, 1);
        timer.next_fire_ms += interval;
        if (cb) |f| f(ctx);
        // Stop-inside-callback is safe; if timer was stopped, leave slot inactive.
        if (!timer.in_use or timer.gen != gen) continue;
    }
    g_now_ms = target;
}

pub fn flushMainQueue() void {
    while (g_dispatch_count > 0) {
        const item = g_dispatch_queue[g_dispatch_head];
        g_dispatch_head = (g_dispatch_head + 1) % max_dispatch;
        g_dispatch_count -= 1;
        if (item.cb) |f| f(item.ctx);
    }
}

pub fn pumpDraw(win: OsWindow) void {
    const w = winPtr(win) orelse return;
    const full: types.Rect = .{ .x = 0, .y = 0, .w = w.frame.w, .h = w.frame.h };
    const dirty = if (w.pending_full_redraw)
        full
    else if (w.pending_dirty_rect) |d|
        d
    else
        full;

    w.pending_full_redraw = false;
    w.pending_dirty_rect = null;
    w.current_dirty_rect = dirty;
    w.ops_count = 0;
    w.font_size = 13.0;
    w.font_style = .{};
    w.image_filter = .linear;
    w.line_cap = .butt;
    w.line_join = .miter;
    w.dash_len = 0;
    w.dash_offset = 0;
    w.state_depth = 0;
    w.in_draw = true;
    defer w.in_draw = false;

    if (w.flags.transparent) {
        pushOp(w, .{ .kind = .auto_clear_dirty_rect, .rect = dirty });
    }
    if (w.cbs.on_draw) |cb| cb(w.cbs.ctx, win);
}

pub fn pendingRedrawRect(win: OsWindow) ?types.Rect {
    const w = winPtr(win) orelse return null;
    if (w.pending_full_redraw) return .{ .x = 0, .y = 0, .w = w.frame.w, .h = w.frame.h };
    return w.pending_dirty_rect;
}

pub fn recordedOps(win: OsWindow) []const DrawOp {
    const w = winPtr(win) orelse return &.{};
    return w.ops[0..w.ops_count];
}

pub fn clearRecordedOps(win: OsWindow) void {
    const w = winPtr(win) orelse return;
    w.ops_count = 0;
}

pub fn lastCursor(win: OsWindow) types.CursorShape {
    const w = winPtr(win) orelse return .arrow;
    return w.cursor;
}

pub fn lastOpacity(win: OsWindow) f32 {
    const w = winPtr(win) orelse return 1.0;
    return w.opacity;
}

pub fn isFocused(win: OsWindow) bool {
    const w = winPtr(win) orelse return false;
    return w.focused;
}

pub fn lastIconSize(win: OsWindow) struct { w: u32, h: u32 } {
    const w = winPtr(win) orelse return .{ .w = 0, .h = 0 };
    return .{ .w = w.icon_width, .h = w.icon_height };
}

pub fn isTextEditActive(win: OsWindow) bool {
    const w = winPtr(win) orelse return false;
    return w.text_edit_active;
}

pub fn lastTextEditRect(win: OsWindow) types.Rect {
    const w = winPtr(win) orelse return .{};
    return w.text_edit_rect;
}

pub fn lastTextEditSeed(win: OsWindow) []const u8 {
    const w = winPtr(win) orelse return "";
    return w.text_edit_buf[0..w.text_edit_len];
}

pub fn isImeActive(win: OsWindow) bool {
    const w = winPtr(win) orelse return false;
    return w.ime_active;
}

pub fn lastImeRect(win: OsWindow) types.Rect {
    const w = winPtr(win) orelse return .{};
    return w.ime_rect;
}

pub fn lastHitRegions(win: OsWindow) []const types.Rect {
    const w = winPtr(win) orelse return &.{};
    return w.hit_regions[0..w.hit_regions_count];
}

pub fn getHitRegionMode(win: OsWindow) HitRegionMode {
    const w = winPtr(win) orelse return .full_intercept;
    return w.hit_region_mode;
}

pub fn lastTitle(win: OsWindow) []const u8 {
    const w = winPtr(win) orelse return "";
    return w.title_buf[0..w.title_len];
}

pub fn isVisible(win: OsWindow) bool {
    const w = winPtr(win) orelse return false;
    return w.visible;
}

pub fn lastFlags(win: OsWindow) types.WindowFlags {
    const w = winPtr(win) orelse return .{};
    return w.flags;
}

pub fn hasPosition(win: OsWindow) bool {
    const w = winPtr(win) orelse return false;
    return w.has_pos;
}

pub fn setWindowDpiScale(win: OsWindow, scale: f32) void {
    const w = winPtr(win) orelse return;
    w.dpi_scale = scale;
}

pub fn simulateDpiChange(win: OsWindow, scale: f32) void {
    const w = winPtr(win) orelse return;
    const s = if (scale > 0) scale else 1.0;
    if (w.dpi_scale == s) return;
    w.dpi_scale = s;
    w.pending_full_redraw = true;
    w.pending_dirty_rect = null;
    if (w.cbs.on_dpi_change) |cb| cb(w.cbs.ctx, s);
}

pub fn hitTestPoint(win: OsWindow, x: f32, y: f32) bool {
    const w = winPtr(win) orelse return false;
    switch (w.hit_region_mode) {
        .click_through => return false,
        .regions => {
            var inside = false;
            for (w.hit_regions[0..w.hit_regions_count]) |r| {
                if (r.contains(x, y)) {
                    inside = true;
                    break;
                }
            }
            if (!inside) return false;
        },
        .full_intercept => {},
    }
    if (w.cbs.hit_test) |cb| return cb(w.cbs.ctx, x, y);
    return true;
}

pub fn simulateMouseDown(win: OsWindow, button: events.MouseButton, x: f32, y: f32, lx: f32, ly: f32, clicks: u16, mods: types.Modifiers) void {
    const w = winPtr(win) orelse return;
    if (w.cbs.on_mouse_down) |cb| cb(w.cbs.ctx, x, y, lx, ly, @backingInt(button), clicks, @backingInt(mods));
}

pub fn simulateMouseUp(win: OsWindow, button: events.MouseButton, x: f32, y: f32, lx: f32, ly: f32, clicks: u16, mods: types.Modifiers) void {
    const w = winPtr(win) orelse return;
    if (w.cbs.on_mouse_up) |cb| cb(w.cbs.ctx, x, y, lx, ly, @backingInt(button), clicks, @backingInt(mods));
}

pub fn simulateMouseDrag(win: OsWindow, button: events.MouseButton, x: f32, y: f32, lx: f32, ly: f32, clicks: u16, mods: types.Modifiers) void {
    const w = winPtr(win) orelse return;
    if (w.cbs.on_mouse_drag) |cb| cb(w.cbs.ctx, x, y, lx, ly, @backingInt(button), clicks, @backingInt(mods));
}

pub fn simulateMouseMove(win: OsWindow, x: f32, y: f32, lx: f32, ly: f32, mods: types.Modifiers) void {
    const w = winPtr(win) orelse return;
    if (w.cbs.on_mouse_move) |cb| cb(w.cbs.ctx, x, y, lx, ly, @backingInt(events.MouseButton.none), 1, @backingInt(mods));
}

pub fn simulateMouseEnter(win: OsWindow) void {
    const w = winPtr(win) orelse return;
    if (w.cbs.on_mouse_enter) |cb| cb(w.cbs.ctx);
}

pub fn simulateMouseExit(win: OsWindow) void {
    const w = winPtr(win) orelse return;
    if (w.cbs.on_mouse_exit) |cb| cb(w.cbs.ctx);
}

pub fn simulateScroll(win: OsWindow, dx: f32, dy: f32) void {
    const w = winPtr(win) orelse return;
    if (w.cbs.on_scroll) |cb| cb(w.cbs.ctx, dx, dy);
}

pub fn simulateKeyDown(win: OsWindow, key: types.Key, mods: types.Modifiers, text_utf8: []const u8) void {
    const w = winPtr(win) orelse return;
    const ptr: ?[*]const u8 = if (text_utf8.len > 0) text_utf8.ptr else null;
    if (w.cbs.on_key_down) |cb| cb(w.cbs.ctx, @backingInt(key), @backingInt(mods), ptr, @intCast(text_utf8.len));
}

pub fn simulateKeyUp(win: OsWindow, key: types.Key, mods: types.Modifiers, text_utf8: []const u8) void {
    const w = winPtr(win) orelse return;
    const ptr: ?[*]const u8 = if (text_utf8.len > 0) text_utf8.ptr else null;
    if (w.cbs.on_key_up) |cb| cb(w.cbs.ctx, @backingInt(key), @backingInt(mods), ptr, @intCast(text_utf8.len));
}

pub fn simulateFocus(win: OsWindow, has_focus: bool) void {
    const w = winPtr(win) orelse return;
    if (has_focus) {
        for (&g_windows) |*other| {
            if (other.in_use and other != w) other.focused = false;
        }
    }
    w.focused = has_focus;
    if (w.cbs.on_focus) |cb| cb(w.cbs.ctx, has_focus);
}

pub fn simulateResize(win: OsWindow, width: f32, height: f32) void {
    const w = winPtr(win) orelse return;
    w.frame.w = width;
    w.frame.h = height;
    if (w.cbs.on_resize) |cb| cb(w.cbs.ctx, width, height);
}

pub fn simulateMove(win: OsWindow, x: f32, y: f32) void {
    const w = winPtr(win) orelse return;
    w.frame.x = x;
    w.frame.y = y;
    if (w.cbs.on_moved) |cb| cb(w.cbs.ctx, x, y);
}

pub fn simulateClose(win: OsWindow) bool {
    const w = winPtr(win) orelse return true;
    if (w.cbs.on_close) |cb| {
        if (!cb(w.cbs.ctx)) return false;
    }
    w.visible = false;
    if (!g_app_accessory) {
        var any_visible = false;
        for (&g_windows) |*other| {
            if (other.in_use and other.visible) {
                any_visible = true;
                break;
            }
        }
        if (!any_visible) {
            g_app_running = false;
            g_app_quit = true;
        }
    }
    return true;
}

pub fn simulateCommitTextEdit(win: OsWindow, text: [:0]const u8) void {
    const w = winPtr(win) orelse return;
    w.text_edit_active = false;
    if (w.cbs.on_edit_commit) |cb| cb(w.cbs.ctx, text.ptr);
}

pub fn simulateTextInput(win: OsWindow, text: [:0]const u8) void {
    const w = winPtr(win) orelse return;
    if (w.cbs.on_text_input) |cb| cb(w.cbs.ctx, text.ptr);
}

pub fn simulateImePreedit(win: OsWindow, text: [:0]const u8, cursor_pos: u32) void {
    const w = winPtr(win) orelse return;
    if (w.cbs.on_ime_preedit) |cb| cb(w.cbs.ctx, text.ptr, cursor_pos);
}

// ============================================================================
// Standard Backend Contract
// ============================================================================

pub fn appInit(accessory: bool) void {
    ensureDefaultScreens();
    g_app_init = true;
    g_app_accessory = accessory;
    g_app_quit = false;
}

pub fn appRun() void {
    g_app_running = true;
}

pub fn appQuit() void {
    g_app_running = false;
    g_app_quit = true;
}

pub fn setUiScale(scale: f32) void {
    g_ui_scale = if (scale > 0) scale else 1.0;
}

pub fn appDpiScale() f32 {
    ensureDefaultScreens();
    return if (g_screen_count > 0) g_screens[0].scale else g_app_dpi;
}

pub fn appUiScale() f32 {
    return g_ui_scale;
}

pub fn appPreferredLanguage() [:0]const u8 {
    return "en-US";
}

pub fn setDarkMode(dark: bool) void {
    g_dark_mode = dark;
}

pub fn appIsDarkMode() bool {
    return g_dark_mode;
}

pub fn dispatchMain(cb: DispatchFn, ctx: ?*anyopaque) void {
    if (g_dispatch_count >= max_dispatch) return;
    g_dispatch_queue[g_dispatch_tail] = .{ .cb = cb, .ctx = ctx };
    g_dispatch_tail = (g_dispatch_tail + 1) % max_dispatch;
    g_dispatch_count += 1;
}

pub fn timerStart(interval_ms: u32, cb: TimerFn, ctx: ?*anyopaque) OsTimer {
    for (&g_timers) |*t| {
        if (!t.in_use) {
            const gen = t.gen +% 1;
            const iv = @max(interval_ms, 1);
            t.* = .{
                .in_use = true,
                .gen = gen,
                .interval_ms = iv,
                .next_fire_ms = g_now_ms + iv,
                .cb = cb,
                .ctx = ctx,
            };
            return t;
        }
    }
    return null;
}

pub fn timerStop(timer: OsTimer) void {
    const raw = timer orelse return;
    const t: *MockTimer = @ptrCast(@alignCast(raw));
    t.in_use = false;
    t.cb = null;
    t.ctx = null;
}

pub fn screenCount() u32 {
    ensureDefaultScreens();
    return @intCast(g_screen_count);
}

pub fn screenList(out: [*]types.ScreenInfo, cap: u32) u32 {
    ensureDefaultScreens();
    const n = @min(@as(usize, cap), g_screen_count);
    for (0..n) |i| out[i] = g_screens[i];
    return @intCast(n);
}

pub fn capabilities() types.PlatformCapabilities {
    return g_caps;
}

pub fn windowCreate(
    title: [*:0]const u8,
    flags: u32,
    frame: types.Rect,
    has_pos: bool,
    cbs: *const WindowCallbacks,
) OsWindow {
    ensureDefaultScreens();
    for (&g_windows) |*w| {
        if (!w.in_use) {
            w.* = .{
                .in_use = true,
                .flags = @fromBackingInt(flags),
                .frame = frame,
                .has_pos = has_pos,
                .dpi_scale = if (g_screen_count > 0) g_screens[0].scale else 1.0,
                .cbs = cbs.*,
            };
            w.title_len = copyCString(&w.title_buf, title);
            return w;
        }
    }
    return null;
}

pub fn windowDestroy(win: OsWindow) void {
    const w = winPtr(win) orelse return;
    w.* = .{};
}

pub fn windowSetTitle(win: OsWindow, title: [*:0]const u8) void {
    const w = winPtr(win) orelse return;
    w.title_len = copyCString(&w.title_buf, title);
}

pub fn windowSetFrame(win: OsWindow, frame: types.Rect) void {
    const w = winPtr(win) orelse return;
    w.frame = frame;
    w.has_pos = true;
}

pub fn windowGetFrame(win: OsWindow) types.Rect {
    const w = winPtr(win) orelse return .{};
    return w.frame;
}

pub fn windowGetClientSize(win: OsWindow) types.Size {
    const w = winPtr(win) orelse return .{};
    return .{ .width = w.frame.w, .height = w.frame.h };
}

pub fn windowShow(win: OsWindow) void {
    const w = winPtr(win) orelse return;
    w.visible = true;
}

pub fn windowHide(win: OsWindow) void {
    const w = winPtr(win) orelse return;
    w.visible = false;
}

pub fn windowCenter(win: OsWindow) void {
    ensureDefaultScreens();
    const w = winPtr(win) orelse return;
    if (g_screen_count == 0) return;
    const primary = g_screens[0].work_area;
    w.frame.x = primary.x + (primary.w - w.frame.w) * 0.5;
    w.frame.y = primary.y + (primary.h - w.frame.h) * 0.5;
    w.has_pos = true;
}

pub fn windowDpiScale(win: OsWindow) f32 {
    const w = winPtr(win) orelse return 1.0;
    return w.dpi_scale;
}

pub fn windowRedraw(win: OsWindow) void {
    const w = winPtr(win) orelse return;
    w.pending_full_redraw = true;
    w.pending_dirty_rect = null;
}

pub fn windowRedrawRect(win: OsWindow, rect: types.Rect) void {
    const w = winPtr(win) orelse return;
    if (w.pending_full_redraw) return;
    if (w.pending_dirty_rect) |prev| {
        w.pending_dirty_rect = unionRect(prev, rect);
    } else {
        w.pending_dirty_rect = rect;
    }
}

pub fn windowSetOpacity(win: OsWindow, alpha: f32) void {
    const w = winPtr(win) orelse return;
    w.opacity = if (std.math.isNan(alpha)) 1.0 else std.math.clamp(alpha, 0.0, 1.0);
}

pub fn windowSetIcon(win: OsWindow, width: u32, height: u32, rgba: [*]const u8) void {
    _ = rgba;
    const w = winPtr(win) orelse return;
    if (width == 0 or height == 0) return;
    w.icon_width = width;
    w.icon_height = height;
    w.icon_set_count += 1;
}

pub fn windowFocus(win: OsWindow) void {
    const w = winPtr(win) orelse return;
    for (&g_windows) |*other| {
        if (other.in_use and other != w and other.focused) {
            other.focused = false;
            if (other.cbs.on_focus) |cb| cb(other.cbs.ctx, false);
        }
    }
    if (!w.focused) {
        w.focused = true;
        if (w.cbs.on_focus) |cb| cb(w.cbs.ctx, true);
    }
}

pub fn windowSetCursor(win: OsWindow, shape: u8) void {
    const w = winPtr(win) orelse return;
    if (shape <= @backingInt(types.CursorShape.ibeam)) {
        w.cursor = @fromBackingInt(shape);
    }
}

pub fn windowSetHitRegions(win: OsWindow, regions: ?[*]const types.Rect, count: i32) void {
    const w = winPtr(win) orelse return;
    if (count < 0) {
        w.hit_region_mode = .full_intercept;
        w.hit_regions_count = 0;
        return;
    }
    if (count == 0) {
        w.hit_region_mode = .click_through;
        w.hit_regions_count = 0;
        return;
    }
    const ptr = regions orelse {
        w.hit_region_mode = .click_through;
        w.hit_regions_count = 0;
        return;
    };
    const n = @min(@as(usize, @intCast(count)), max_hit_regions);
    for (0..n) |i| w.hit_regions[i] = ptr[i];
    w.hit_regions_count = n;
    w.hit_region_mode = .regions;
}

pub fn windowBeginTextEdit(win: OsWindow, rect: types.Rect, text: [*:0]const u8) void {
    const w = winPtr(win) orelse return;
    w.text_edit_active = true;
    w.text_edit_rect = rect;
    w.text_edit_len = copyCString(&w.text_edit_buf, text);
}

pub fn windowEndTextEdit(win: OsWindow) void {
    const w = winPtr(win) orelse return;
    w.text_edit_active = false;
}

pub fn windowBeginIme(win: OsWindow, rect: types.Rect) void {
    const w = winPtr(win) orelse return;
    w.text_edit_active = false;
    w.ime_active = true;
    w.ime_rect = rect;
}

pub fn windowSetImeRect(win: OsWindow, rect: types.Rect) void {
    const w = winPtr(win) orelse return;
    w.ime_rect = rect;
}

pub fn windowEndIme(win: OsWindow) void {
    const w = winPtr(win) orelse return;
    w.ime_active = false;
}

pub fn windowCapabilities(win: OsWindow) types.PlatformCapabilities {
    _ = win;
    return g_caps;
}

pub fn imageFromRGBA(width: u32, height: u32, stride: u32, rgba: [*]const u8) OsImage {
    const row_bytes: usize = @as(usize, width) * 4;
    if (width == 0 or height == 0 or stride < row_bytes) return null;
    for (&g_images) |*im| {
        if (!im.in_use) {
            const total: usize = row_bytes * @as(usize, height);
            const copy = std.heap.page_allocator.alloc(u8, total) catch return null;
            for (0..height) |y| {
                const src_off = y * @as(usize, stride);
                const dst_off = y * row_bytes;
                @memcpy(copy[dst_off .. dst_off + row_bytes], rgba[src_off .. src_off + row_bytes]);
            }
            im.* = .{ .in_use = true, .width = width, .height = height, .stride = @intCast(row_bytes), .rgba = copy };
            return im;
        }
    }
    return null;
}

pub fn imageDestroy(img: OsImage) void {
    const raw = img orelse return;
    const im: *MockImage = @ptrCast(@alignCast(raw));
    if (im.rgba) |buf| std.heap.page_allocator.free(buf);
    im.* = .{};
}

pub fn surfaceCreate(logical_w: u32, logical_h: u32, scale: f32) OsSurface {
    if (logical_w == 0 or logical_h == 0) return null;
    const s = if (scale > 0) scale else 1.0;
    const phys_w = calcPhysDim(logical_w, s);
    const phys_h = calcPhysDim(logical_h, s);
    const total: usize = @as(usize, phys_w) * @as(usize, phys_h) * 4;
    for (&g_surfaces) |*surf| {
        if (!surf.in_use) {
            const buf = std.heap.page_allocator.alloc(u8, total) catch return null;
            @memset(buf, 0);
            surf.* = .{
                .in_use = true,
                .logical_w = logical_w,
                .logical_h = logical_h,
                .phys_w = phys_w,
                .phys_h = phys_h,
                .scale = s,
                .rgba = buf,
                .dc_win = .{
                    .in_use = true,
                    .frame = .{ .x = 0, .y = 0, .w = @floatFromInt(logical_w), .h = @floatFromInt(logical_h) },
                    .dpi_scale = s,
                },
            };
            return surf;
        }
    }
    return null;
}

pub fn surfaceBeginDraw(surface: OsSurface) OsDrawCtx {
    const raw = surface orelse return null;
    const surf: *MockSurface = @ptrCast(@alignCast(raw));
    if (!surf.in_use) return null;
    surf.dc_win.in_draw = true;
    surf.dc_win.ops_count = 0;
    surf.dc_win.font_size = 13.0;
    surf.dc_win.font_style = .{};
    surf.dc_win.image_filter = .linear;
    surf.dc_win.state_depth = 0;
    surf.dc_win.current_dirty_rect = .{ .x = 0, .y = 0, .w = @floatFromInt(surf.logical_w), .h = @floatFromInt(surf.logical_h) };
    surf.tx = 0;
    surf.ty = 0;
    return &surf.dc_win;
}

pub fn surfaceEndDraw(surface: OsSurface) void {
    const raw = surface orelse return;
    const surf: *MockSurface = @ptrCast(@alignCast(raw));
    if (!surf.in_use) return;
    surf.dc_win.in_draw = false;
}

pub fn surfaceCopyRGBA(surface: OsSurface, dst: [*]u8, dst_stride: u32) bool {
    const raw = surface orelse return false;
    const surf: *MockSurface = @ptrCast(@alignCast(raw));
    const buf = surf.rgba orelse return false;
    const row_bytes: usize = @as(usize, surf.phys_w) * 4;
    if (dst_stride < row_bytes) return false;
    for (0..surf.phys_h) |y| {
        const src_off = y * row_bytes;
        const dst_off = y * @as(usize, dst_stride);
        @memcpy(dst[dst_off .. dst_off + row_bytes], buf[src_off .. src_off + row_bytes]);
    }
    return true;
}

pub fn surfaceDestroy(surface: OsSurface) void {
    const raw = surface orelse return;
    const surf: *MockSurface = @ptrCast(@alignCast(raw));
    if (surf.rgba) |buf| std.heap.page_allocator.free(buf);
    surf.* = .{};
}

pub fn surfaceRecordedOps(surface: OsSurface) []const DrawOp {
    const raw = surface orelse return &.{};
    const surf: *MockSurface = @ptrCast(@alignCast(raw));
    return surf.dc_win.ops[0..surf.dc_win.ops_count];
}

// ============================================================================
// DrawContext backend functions
// ============================================================================

pub fn drawGetWidth(dc: OsDrawCtx) f32 {
    const w = drawWin(dc) orelse return 0;
    return w.frame.w;
}

pub fn drawGetHeight(dc: OsDrawCtx) f32 {
    const w = drawWin(dc) orelse return 0;
    return w.frame.h;
}

pub fn drawDirtyRect(dc: OsDrawCtx) types.Rect {
    const w = drawWin(dc) orelse return .{};
    return w.current_dirty_rect;
}

pub fn drawClearRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .clear_rect, .rect = .{ .x = x, .y = y, .w = w, .h = h } });
}

pub fn drawFillColor(dc: OsDrawCtx, r: f32, g: f32, b: f32, a: f32) void {
    const win = drawWin(dc) orelse return;
    if (surfaceForDc(dc)) |s| s.fill_color = .{ .r = r, .g = g, .b = b, .a = a };
    pushOp(win, .{ .kind = .fill_color, .color = .{ .r = r, .g = g, .b = b, .a = a } });
}

pub fn drawFillRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32) void {
    const win = drawWin(dc) orelse return;
    if (surfaceForDc(dc)) |s| {
        if (s.rgba) |buf| {
            const x0_i: i32 = @intFromFloat(@floor((x + s.tx) * s.scale));
            const y0_i: i32 = @intFromFloat(@floor((y + s.ty) * s.scale));
            const x1_i: i32 = @intFromFloat(@ceil((x + w + s.tx) * s.scale));
            const y1_i: i32 = @intFromFloat(@ceil((y + h + s.ty) * s.scale));
            const cx0: usize = @intCast(@max(0, @min(@as(i32, @intCast(s.phys_w)), x0_i)));
            const cy0: usize = @intCast(@max(0, @min(@as(i32, @intCast(s.phys_h)), y0_i)));
            const cx1: usize = @intCast(@max(0, @min(@as(i32, @intCast(s.phys_w)), x1_i)));
            const cy1: usize = @intCast(@max(0, @min(@as(i32, @intCast(s.phys_h)), y1_i)));
            const src_a = std.math.clamp(s.fill_color.a, 0.0, 1.0);
            const inv_a = 1.0 - src_a;
            const sr = std.math.clamp(s.fill_color.r, 0.0, 1.0) * 255.0;
            const sg = std.math.clamp(s.fill_color.g, 0.0, 1.0) * 255.0;
            const sb = std.math.clamp(s.fill_color.b, 0.0, 1.0) * 255.0;
            for (cy0..cy1) |py| {
                for (cx0..cx1) |px| {
                    const off = (py * @as(usize, s.phys_w) + px) * 4;
                    buf[off + 0] = @intFromFloat(@round(sr * src_a + @as(f32, @floatFromInt(buf[off + 0])) * inv_a));
                    buf[off + 1] = @intFromFloat(@round(sg * src_a + @as(f32, @floatFromInt(buf[off + 1])) * inv_a));
                    buf[off + 2] = @intFromFloat(@round(sb * src_a + @as(f32, @floatFromInt(buf[off + 2])) * inv_a));
                    buf[off + 3] = @intFromFloat(@round((src_a + (@as(f32, @floatFromInt(buf[off + 3])) / 255.0) * inv_a) * 255.0));
                }
            }
        }
    }
    pushOp(win, .{ .kind = .fill_rect, .rect = .{ .x = x, .y = y, .w = w, .h = h } });
}

pub fn drawFillCircle(dc: OsDrawCtx, cx: f32, cy: f32, radius: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .fill_circle, .a = cx, .b = cy, .c = radius });
}

pub fn drawFillEllipse(dc: OsDrawCtx, cx: f32, cy: f32, rx: f32, ry: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .fill_ellipse, .a = cx, .b = cy, .c = rx, .d = ry });
}

pub fn drawFillRoundRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32, radius: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .fill_round_rect, .rect = .{ .x = x, .y = y, .w = w, .h = h }, .a = radius });
}

pub fn drawShadowRoundRect(
    dc: OsDrawCtx,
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
) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{
        .kind = .shadow_round_rect,
        .rect = .{ .x = x, .y = y, .w = w, .h = h },
        .color = .{ .r = r, .g = g, .b = b, .a = a },
        .a = radius,
        .b = blur,
        .c = offset_x,
        .d = offset_y,
    });
}

pub fn drawStrokeColor(dc: OsDrawCtx, r: f32, g: f32, b: f32, a: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .stroke_color, .color = .{ .r = r, .g = g, .b = b, .a = a } });
}

pub fn drawLineWidth(dc: OsDrawCtx, width: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .line_width, .a = width });
}

pub fn drawLineCap(dc: OsDrawCtx, cap: u8) void {
    const win = drawWin(dc) orelse return;
    if (cap <= @backingInt(types.LineCap.square)) {
        win.line_cap = @fromBackingInt(cap);
    }
    pushOp(win, .{ .kind = .line_cap, .h_align = cap });
}

pub fn drawLineJoin(dc: OsDrawCtx, join: u8) void {
    const win = drawWin(dc) orelse return;
    if (join <= @backingInt(types.LineJoin.bevel)) {
        win.line_join = @fromBackingInt(join);
    }
    pushOp(win, .{ .kind = .line_join, .h_align = join });
}

pub fn drawLineDash(dc: OsDrawCtx, dashes: ?[*]const f32, count: u32, offset: f32) void {
    const win = drawWin(dc) orelse return;
    if (count == 0 or dashes == null) {
        win.dash_len = 0;
        win.dash_offset = 0;
        pushOp(win, .{ .kind = .line_dash, .stops_count = 0, .a = 0 });
        return;
    }
    const n: usize = @min(count, 16);
    for (0..n) |i| win.dash_buf[i] = dashes.?[i];
    win.dash_len = @intCast(n);
    win.dash_offset = offset;
    pushOp(win, .{ .kind = .line_dash, .stops_count = @intCast(n), .a = offset, .b = dashes.?[0] });
}

pub fn drawStrokeLine(dc: OsDrawCtx, x0: f32, y0: f32, x1: f32, y1: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .stroke_line, .a = x0, .b = y0, .c = x1, .d = y1 });
}

pub fn drawStrokeRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .stroke_rect, .rect = .{ .x = x, .y = y, .w = w, .h = h } });
}

pub fn drawStrokeCircle(dc: OsDrawCtx, cx: f32, cy: f32, radius: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .stroke_circle, .a = cx, .b = cy, .c = radius });
}

pub fn drawStrokeEllipse(dc: OsDrawCtx, cx: f32, cy: f32, rx: f32, ry: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .stroke_ellipse, .a = cx, .b = cy, .c = rx, .d = ry });
}

pub fn drawStrokeRoundRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32, radius: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .stroke_round_rect, .rect = .{ .x = x, .y = y, .w = w, .h = h }, .a = radius });
}

pub fn drawPathBegin(dc: OsDrawCtx) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .path_begin });
}

pub fn drawPathMoveTo(dc: OsDrawCtx, x: f32, y: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .path_move_to, .a = x, .b = y });
}

pub fn drawPathLineTo(dc: OsDrawCtx, x: f32, y: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .path_line_to, .a = x, .b = y });
}

pub fn drawPathCurveTo(dc: OsDrawCtx, cx1: f32, cy1: f32, cx2: f32, cy2: f32, x: f32, y: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .path_curve_to, .a = cx1, .b = cy1, .c = cx2, .d = cy2, .e = x, .f = y });
}

pub fn drawPathClose(dc: OsDrawCtx) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .path_close });
}

pub fn drawPathFill(dc: OsDrawCtx) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .path_fill });
}

pub fn drawPathStroke(dc: OsDrawCtx) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .path_stroke });
}

pub fn drawPathFillStroke(dc: OsDrawCtx) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .path_fill_stroke });
}

pub fn drawSave(dc: OsDrawCtx) void {
    const win = drawWin(dc) orelse return;
    if (win.state_depth < win.state_stack.len) {
        const surf = surfaceForDc(dc);
        win.state_stack[win.state_depth] = .{
            .font_size = win.font_size,
            .font_style = win.font_style,
            .image_filter = win.image_filter,
            .line_cap = win.line_cap,
            .line_join = win.line_join,
            .dash_len = win.dash_len,
            .dash_offset = win.dash_offset,
            .dash_buf = win.dash_buf,
            .tx = if (surf) |s| s.tx else 0,
            .ty = if (surf) |s| s.ty else 0,
        };
    }
    win.state_depth += 1;
    pushOp(win, .{ .kind = .save });
}

pub fn drawRestore(dc: OsDrawCtx) void {
    const win = drawWin(dc) orelse return;
    if (win.state_depth > 0) {
        win.state_depth -= 1;
        if (win.state_depth < win.state_stack.len) {
            const snap = win.state_stack[win.state_depth];
            win.font_size = snap.font_size;
            win.font_style = snap.font_style;
            win.image_filter = snap.image_filter;
            win.line_cap = snap.line_cap;
            win.line_join = snap.line_join;
            win.dash_len = snap.dash_len;
            win.dash_offset = snap.dash_offset;
            win.dash_buf = snap.dash_buf;
            if (surfaceForDc(dc)) |s| {
                s.tx = snap.tx;
                s.ty = snap.ty;
            }
        }
    }
    pushOp(win, .{ .kind = .restore });
}

pub fn drawTranslate(dc: OsDrawCtx, tx: f32, ty: f32) void {
    const win = drawWin(dc) orelse return;
    if (surfaceForDc(dc)) |s| {
        s.tx += tx;
        s.ty += ty;
    }
    pushOp(win, .{ .kind = .translate, .a = tx, .b = ty });
}

pub fn drawScale(dc: OsDrawCtx, sx: f32, sy: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .scale, .a = sx, .b = sy });
}

pub fn drawRotate(dc: OsDrawCtx, radians: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .rotate, .a = radians });
}

pub fn drawClipRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .clip_rect, .rect = .{ .x = x, .y = y, .w = w, .h = h } });
}

pub fn drawClipRoundRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32, radius: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .clip_round_rect, .rect = .{ .x = x, .y = y, .w = w, .h = h }, .a = radius });
}

pub fn drawFillLinearGradient(
    dc: OsDrawCtx,
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
    comps: [*]const f32,
    stops: ?[*]const f32,
    n: u32,
) void {
    _ = comps;
    _ = stops;
    const win = drawWin(dc) orelse return;
    pushOp(win, .{
        .kind = .fill_linear_gradient,
        .a = x0,
        .b = y0,
        .c = x1,
        .d = y1,
        .stops_count = @intCast(@min(n, 16)),
    });
}

pub fn drawFont(dc: OsDrawCtx, family: [*:0]const u8, size: f32) void {
    drawFontStyled(dc, family, size, 0);
}

pub fn drawFontStyled(dc: OsDrawCtx, family: [*:0]const u8, size: f32, style_flags: u8) void {
    const win = drawWin(dc) orelse return;
    win.font_size = if (size > 0) size else 13.0;
    win.font_style = @fromBackingInt(style_flags);
    var op: DrawOp = .{ .kind = .font, .a = win.font_size, .font_style = style_flags };
    op.text_len = @intCast(copyCString(&op.text_buf, family));
    pushOp(win, op);
}

pub fn drawTextColor(dc: OsDrawCtx, r: f32, g: f32, b: f32, a: f32) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .text_color, .color = .{ .r = r, .g = g, .b = b, .a = a } });
}

pub fn drawTextAlign(dc: OsDrawCtx, h_align: u8, v_align: u8) void {
    const win = drawWin(dc) orelse return;
    pushOp(win, .{ .kind = .text_align, .h_align = h_align, .v_align = v_align });
}

pub fn drawText(dc: OsDrawCtx, str: [*:0]const u8, x: f32, y: f32) void {
    const win = drawWin(dc) orelse return;
    var op: DrawOp = .{ .kind = .text, .a = x, .b = y };
    op.text_len = @intCast(copyCString(&op.text_buf, str));
    pushOp(win, op);
}

pub fn drawMeasureText(dc: OsDrawCtx, str: [*:0]const u8) types.TextMetrics {
    const font_size = if (drawWin(dc)) |w| w.font_size else 13.0;
    const slice = std.mem.span(str);
    const cp_count = std.unicode.utf8CountCodepoints(slice) catch slice.len;
    return .{
        .width = @as(f32, @floatFromInt(cp_count)) * font_size * 0.6,
        .height = font_size,
        .ascent = font_size * 0.8,
        .descent = font_size * 0.2,
    };
}

pub fn drawImageFilter(dc: OsDrawCtx, filter: u8) void {
    const win = drawWin(dc) orelse return;
    win.image_filter = if (filter == @backingInt(types.ImageFilter.nearest)) .nearest else .linear;
    pushOp(win, .{ .kind = .image_filter, .image_filter = @backingInt(win.image_filter) });
}

pub fn drawImage(dc: OsDrawCtx, img: OsImage, x: f32, y: f32) void {
    const win = drawWin(dc) orelse return;
    if (surfaceForDc(dc)) |s| {
        if (img) |raw| {
            const im: *MockImage = @ptrCast(@alignCast(raw));
            if (im.in_use) {
                blitImageRectToSurface(s, im, .{ .x = 0, .y = 0, .w = @floatFromInt(im.width), .h = @floatFromInt(im.height) }, .{ .x = x + s.tx, .y = y + s.ty, .w = @floatFromInt(im.width), .h = @floatFromInt(im.height) });
            }
        }
    }
    pushOp(win, .{ .kind = .image, .image = img, .a = x, .b = y });
}

pub fn drawImageRect(dc: OsDrawCtx, img: OsImage, src: types.Rect, dst: types.Rect) void {
    const win = drawWin(dc) orelse return;
    if (surfaceForDc(dc)) |s| {
        if (img) |raw| {
            const im: *MockImage = @ptrCast(@alignCast(raw));
            if (im.in_use) {
                blitImageRectToSurface(s, im, src, .{ .x = dst.x + s.tx, .y = dst.y + s.ty, .w = dst.w, .h = dst.h });
            }
        }
    }
    pushOp(win, .{ .kind = .image_rect, .image = img, .src_rect = src, .rect = dst });
}

fn blitImageRectToSurface(s: *MockSurface, im: *const MockImage, src: types.Rect, dst: types.Rect) void {
    const dst_buf = s.rgba orelse return;
    const src_buf = im.rgba orelse return;
    if (src.w <= 0 or src.h <= 0 or dst.w <= 0 or dst.h <= 0) return;

    const dx0_i: i32 = @intFromFloat(@floor(dst.x * s.scale));
    const dy0_i: i32 = @intFromFloat(@floor(dst.y * s.scale));
    const dx1_i: i32 = @intFromFloat(@ceil((dst.x + dst.w) * s.scale));
    const dy1_i: i32 = @intFromFloat(@ceil((dst.y + dst.h) * s.scale));
    const cx0: usize = @intCast(@max(0, @min(@as(i32, @intCast(s.phys_w)), dx0_i)));
    const cy0: usize = @intCast(@max(0, @min(@as(i32, @intCast(s.phys_h)), dy0_i)));
    const cx1: usize = @intCast(@max(0, @min(@as(i32, @intCast(s.phys_w)), dx1_i)));
    const cy1: usize = @intCast(@max(0, @min(@as(i32, @intCast(s.phys_h)), dy1_i)));
    const out_w = dst.w * s.scale;
    const out_h = dst.h * s.scale;

    for (cy0..cy1) |py| {
        const v = (@as(f32, @floatFromInt(py)) + 0.5 - dst.y * s.scale) / out_h;
        const sy_f = std.math.clamp(src.y + v * src.h, 0.0, @as(f32, @floatFromInt(im.height - 1)));
        const sy: usize = @intFromFloat(@floor(sy_f));
        for (cx0..cx1) |px| {
            const u = (@as(f32, @floatFromInt(px)) + 0.5 - dst.x * s.scale) / out_w;
            const sx_f = std.math.clamp(src.x + u * src.w, 0.0, @as(f32, @floatFromInt(im.width - 1)));
            const sx: usize = @intFromFloat(@floor(sx_f));
            const s_off = (sy * @as(usize, im.width) + sx) * 4;
            const d_off = (py * @as(usize, s.phys_w) + px) * 4;
            @memcpy(dst_buf[d_off .. d_off + 4], src_buf[s_off .. s_off + 4]);
        }
    }
}

test "headless backend smoke test" {
    const App = @import("../app.zig").App;
    const Timer = @import("../app.zig").Timer;
    const Screen = @import("../app.zig").Screen;
    const Window = @import("../window.zig").Window;
    const DrawContext = @import("../draw.zig").DrawContext;
    const Image = @import("../image.zig").Image;

    reset();
    defer reset();

    App.init(.{ .accessory = true });
    try std.testing.expect(isAppInitialized());
    try std.testing.expect(isAppAccessory());
    try std.testing.expectEqual(@as(u32, 2), Screen.count());
    const screens = try Screen.list(std.testing.allocator);
    defer std.testing.allocator.free(screens);
    try std.testing.expectEqual(@as(usize, 2), screens.len);
    try std.testing.expect(screens[0].is_primary);
    try std.testing.expectEqual(@as(f32, 2.0), screens[0].scale);

    const State = struct {
        draws: u32 = 0,
        ticks: u32 = 0,
        dispatched: bool = false,
        clicks: u32 = 0,
        committed: [32]u8 = @splat(0),
        committed_len: usize = 0,
        close_allowed: bool = false,
        measured_w: f32 = 0,

        pub fn onDraw(self: *@This(), _: *Window, g: *DrawContext) void {
            self.draws += 1;
            g.font("", 10.0);
            self.measured_w = g.measureText("abcd").width;
            g.clearRect(10, 10, 20, 20);
            g.fillColor(.hex(0x112233));
            g.fillRect(0, 0, g.getWidth(), g.getHeight());
            g.text("hi", 5, 5);
        }

        pub fn onMouseDown(self: *@This(), _: *Window, ev: events.EvMouse) void {
            if (ev.button == .left) self.clicks += 1;
        }

        pub fn onClose(self: *@This(), _: *Window) bool {
            return self.close_allowed;
        }

        pub fn onEditCommit(self: *@This(), _: *Window, text: []const u8) void {
            const n = @min(text.len, self.committed.len);
            @memcpy(self.committed[0..n], text[0..n]);
            self.committed_len = n;
        }

        pub fn onTextInput(self: *@This(), _: *Window, text: []const u8) void {
            const n = @min(text.len, self.committed.len);
            @memcpy(self.committed[0..n], text[0..n]);
            self.committed_len = n;
        }

        pub fn onImePreedit(self: *@This(), _: *Window, text: []const u8, cursor_pos: u32) void {
            _ = cursor_pos;
            const n = @min(text.len, self.committed.len);
            @memcpy(self.committed[0..n], text[0..n]);
            self.committed_len = n;
        }

        pub fn hitTest(_: *@This(), _: *Window, x: f32, y: f32) bool {
            return x < 100 and y < 100;
        }

        fn onTick(self: *@This()) void {
            self.ticks += 1;
        }

        fn onDispatch(self: *@This()) void {
            self.dispatched = true;
        }
    };

    var st: State = .{};
    const win = try Window.create(std.testing.allocator, .{
        .title = "overlay",
        .flags = .{ .title = false, .transparent = true, .exclude_from_capture = true },
        .frame = .{ .x = 0, .y = 0, .w = 400, .h = 300 },
    }, &st);
    defer win.destroy();

    win.show();
    try std.testing.expect(isVisible(win.os_win));
    try std.testing.expectEqualStrings("overlay", lastTitle(win.os_win));
    try std.testing.expect(lastFlags(win.os_win).transparent);
    try std.testing.expect(lastFlags(win.os_win).exclude_from_capture);

    win.redrawRect(.{ .x = 10, .y = 20, .w = 50, .h = 60 });
    try std.testing.expectEqual(types.Rect{ .x = 10, .y = 20, .w = 50, .h = 60 }, pendingRedrawRect(win.os_win).?);
    pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), st.draws);
    try std.testing.expectApproxEqAbs(@as(f32, 24.0), st.measured_w, 0.001);
    const ops = recordedOps(win.os_win);
    try std.testing.expectEqual(DrawOpKind.auto_clear_dirty_rect, ops[0].kind);
    try std.testing.expectEqual(DrawOpKind.text, ops[ops.len - 1].kind);
    try std.testing.expectEqualStrings("hi", ops[ops.len - 1].textSlice());

    // Hit testing & regions
    try std.testing.expect(hitTestPoint(win.os_win, 50, 50));
    try std.testing.expect(!hitTestPoint(win.os_win, 150, 150));
    win.setHitRegions(&.{});
    try std.testing.expectEqual(HitRegionMode.click_through, getHitRegionMode(win.os_win));
    try std.testing.expect(!hitTestPoint(win.os_win, 10, 10));
    win.setHitRegions(&.{.{ .x = 0, .y = 0, .w = 200, .h = 200 }});
    try std.testing.expectEqual(HitRegionMode.regions, getHitRegionMode(win.os_win));
    try std.testing.expect(hitTestPoint(win.os_win, 50, 50));
    try std.testing.expect(!hitTestPoint(win.os_win, 150, 150));
    win.clearHitRegions();
    try std.testing.expectEqual(HitRegionMode.full_intercept, getHitRegionMode(win.os_win));

    // Events, close veto, inline edit
    simulateMouseDown(win.os_win, .left, 10, 10, 0, 0, 1, .{});
    try std.testing.expectEqual(@as(u32, 1), st.clicks);
    try std.testing.expect(!simulateClose(win.os_win));
    st.close_allowed = true;
    try std.testing.expect(simulateClose(win.os_win));
    win.beginTextEdit(.{ .x = 1, .y = 2, .w = 100, .h = 24 }, "seed");
    try std.testing.expect(isTextEditActive(win.os_win));
    simulateCommitTextEdit(win.os_win, "hello");
    try std.testing.expect(!isTextEditActive(win.os_win));
    try std.testing.expectEqualStrings("hello", st.committed[0..st.committed_len]);

    // Canvas IME
    win.beginIme(.{ .x = 10, .y = 20, .w = 2, .h = 18 });
    try std.testing.expect(isImeActive(win.os_win));
    try std.testing.expectEqual(types.Rect{ .x = 10, .y = 20, .w = 2, .h = 18 }, lastImeRect(win.os_win));
    win.setImeRect(.{ .x = 30, .y = 40, .w = 2, .h = 22 });
    try std.testing.expectEqual(types.Rect{ .x = 30, .y = 40, .w = 2, .h = 22 }, lastImeRect(win.os_win));
    simulateImePreedit(win.os_win, "ni", 2);
    try std.testing.expectEqualStrings("ni", st.committed[0..st.committed_len]);
    simulateTextInput(win.os_win, "你好");
    try std.testing.expectEqualStrings("你好", st.committed[0..st.committed_len]);
    win.endIme();
    try std.testing.expect(!isImeActive(win.os_win));

    // Timer & main dispatch
    const timer = Timer.start(50, &st, State.onTick);
    defer timer.stop();
    advanceTimeMs(160);
    try std.testing.expectEqual(@as(u32, 3), st.ticks);
    App.dispatchMain(&st, State.onDispatch);
    try std.testing.expect(!st.dispatched);
    flushMainQueue();
    try std.testing.expect(st.dispatched);

    // Image
    const pixels: [16]u8 = @splat(255);
    const img = try Image.fromRGBA(std.testing.allocator, 2, 2, &pixels);
    defer img.destroy();
    try std.testing.expectEqual(types.Size{ .width = 2, .height = 2 }, img.getSize());
}
