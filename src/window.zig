//! Unified Window + immediate-mode drawing surface.

const std = @import("std");
const types = @import("types.zig");
const events = @import("events.zig");
const DrawContext = @import("draw.zig").DrawContext;
const platform = @import("platform/platform.zig");

pub const Window = struct {
    const Self = @This();

    os_win: platform.backend.OsWindow,
    gpa: std.mem.Allocator,
    handler_ptr: ?*anyopaque,

    /// Create a window bound to a typed handler pointer (`*T` or `*const T`).
    /// Any matching `pub fn` callback declared on `T` is wired at comptime:
    /// - `onDraw(self, win: *Window, g: *DrawContext) void`
    /// - `onMouseDown/Up/Drag/Move(self, win: *Window, ev: events.EvMouse) void`
    /// - `onMouseEnter/Exit(self, win: *Window) void`
    /// - `onScroll(self, win: *Window, ev: events.EvScroll) void`
    /// - `onKeyDown/Up(self, win: *Window, ev: events.EvKey) void`
    /// - `onFocus(self, win: *Window, has_focus: bool) void`
    /// - `onResize(self, win: *Window, size: types.Size) void`
    /// - `onMoved(self, win: *Window, pos: types.Point) void`
    /// - `onClose(self, win: *Window) bool`
    /// - `onEditCommit(self, win: *Window, text: []const u8) void`
    /// - `onTextInput(self, win: *Window, text: []const u8) void`
    /// - `onImePreedit(self, win: *Window, text: []const u8, cursor_pos: u32) void`
    /// - `hitTest(self, win: *Window, x: f32, y: f32) bool`
    pub fn create(gpa: std.mem.Allocator, opts: types.WindowOptions, handler: anytype) !*Self {
        const HandlerPtr = @TypeOf(handler);
        const info = @typeInfo(HandlerPtr);
        if (info != .pointer or info.pointer.size != .one) {
            @compileError("Window.create: handler must be a single-item pointer (*T or *const T)");
        }
        const Handler = info.pointer.child;

        const self = try gpa.create(Self);
        errdefer gpa.destroy(self);

        self.* = .{
            .os_win = null,
            .gpa = gpa,
            .handler_ptr = @ptrCast(@constCast(handler)),
        };

        const cbs = buildCallbacks(Handler, HandlerPtr, self);
        const has_pos = opts.frame != null;
        const frame: types.Rect = opts.frame orelse .{ .w = opts.width, .h = opts.height };
        const os_win = platform.backend.windowCreate(
            opts.title.ptr,
            @backingInt(opts.flags),
            frame,
            has_pos,
            &cbs,
        ) orelse return error.WindowCreateFailed;
        self.os_win = os_win;
        return self;
    }

    pub fn destroy(self: *Self) void {
        if (self.os_win != null) {
            platform.backend.windowDestroy(self.os_win);
            self.os_win = null;
        }
        self.gpa.destroy(self);
    }

    pub fn setTitle(self: *Self, title: [:0]const u8) void {
        platform.backend.windowSetTitle(self.os_win, title.ptr);
    }

    pub fn setFrame(self: *Self, r: types.Rect) void {
        platform.backend.windowSetFrame(self.os_win, r);
    }

    pub fn getFrame(self: *const Self) types.Rect {
        return platform.backend.windowGetFrame(self.os_win);
    }

    pub fn getClientSize(self: *const Self) types.Size {
        return platform.backend.windowGetClientSize(self.os_win);
    }

    pub fn show(self: *Self) void {
        platform.backend.windowShow(self.os_win);
    }

    pub fn hide(self: *Self) void {
        platform.backend.windowHide(self.os_win);
    }

    pub fn center(self: *Self) void {
        platform.backend.windowCenter(self.os_win);
    }

    pub fn dpiScale(self: *const Self) f32 {
        return platform.backend.windowDpiScale(self.os_win);
    }

    pub fn redraw(self: *Self) void {
        platform.backend.windowRedraw(self.os_win);
    }

    pub fn redrawRect(self: *Self, r: types.Rect) void {
        platform.backend.windowRedrawRect(self.os_win, r);
    }

    pub fn setOpacity(self: *Self, alpha: f32) void {
        const clamped: f32 = if (std.math.isNan(alpha)) 1.0 else std.math.clamp(alpha, 0.0, 1.0);
        platform.backend.windowSetOpacity(self.os_win, clamped);
    }

    pub fn setIcon(self: *Self, rgba: []const u8, width: u32, height: u32) void {
        if (width == 0 or height == 0) return;
        const pixels = std.math.mul(usize, width, height) catch return;
        const needed = std.math.mul(usize, pixels, 4) catch return;
        if (rgba.len < needed) return;
        platform.backend.windowSetIcon(self.os_win, width, height, rgba.ptr);
    }

    pub fn focus(self: *Self) void {
        platform.backend.windowFocus(self.os_win);
    }

    pub fn setCursor(self: *Self, shape: types.CursorShape) void {
        platform.backend.windowSetCursor(self.os_win, @backingInt(shape));
    }

    /// Set input hit-testing regions in logical coordinates.
    /// An empty slice enables full click-through. Call `clearHitRegions` to restore full interception.
    pub fn setHitRegions(self: *Self, regions: []const types.Rect) void {
        const ptr: ?[*]const types.Rect = if (regions.len > 0) regions.ptr else null;
        platform.backend.windowSetHitRegions(self.os_win, ptr, @intCast(regions.len));
    }

    /// Clear hit regions and restore full-window pointer interception.
    pub fn clearHitRegions(self: *Self) void {
        platform.backend.windowSetHitRegions(self.os_win, null, -1);
    }

    pub fn beginTextEdit(self: *Self, rect: types.Rect, text: [:0]const u8) void {
        platform.backend.windowBeginTextEdit(self.os_win, rect, text.ptr);
    }

    pub fn endTextEdit(self: *Self) void {
        platform.backend.windowEndTextEdit(self.os_win);
    }

    pub fn beginIme(self: *Self, rect: types.Rect) void {
        platform.backend.windowBeginIme(self.os_win, rect);
    }

    pub fn setImeRect(self: *Self, rect: types.Rect) void {
        platform.backend.windowSetImeRect(self.os_win, rect);
    }

    pub fn endIme(self: *Self) void {
        platform.backend.windowEndIme(self.os_win);
    }

    pub fn capabilities(self: *const Self) types.PlatformCapabilities {
        return platform.backend.windowCapabilities(self.os_win);
    }

    fn buildCallbacks(comptime Handler: type, comptime HandlerPtr: type, self: *Self) platform.backend.WindowCallbacks {
        const T = struct {
            inline fn unwrap(ctx: ?*anyopaque) struct { win: *Self, h: HandlerPtr } {
                const w: *Self = @ptrCast(@alignCast(ctx.?));
                return .{ .win = w, .h = @ptrCast(@alignCast(w.handler_ptr.?)) };
            }

            fn onDraw(ctx: ?*anyopaque, dc: platform.backend.OsDrawCtx) callconv(.c) void {
                const u = unwrap(ctx);
                const g: *DrawContext = @ptrCast(dc.?);
                u.h.onDraw(u.win, g);
            }

            fn mouseThunk(comptime name: []const u8) platform.backend.MouseFn {
                return struct {
                    fn invoke(
                        ctx: ?*anyopaque,
                        x: f32,
                        y: f32,
                        lx: f32,
                        ly: f32,
                        button: i32,
                        clicks: i32,
                        modifiers: u32,
                    ) callconv(.c) void {
                        const u = unwrap(ctx);
                        const btn_u8: u8 = @intCast(std.math.clamp(button, 0, 3));
                        const ev: events.EvMouse = .{
                            .button = @fromBackingInt(btn_u8),
                            .x = x,
                            .y = y,
                            .lx = lx,
                            .ly = ly,
                            .modifiers = @fromBackingInt(@as(u8, @truncate(modifiers))),
                            .clicks = @intCast(@max(1, clicks)),
                        };
                        @field(Handler, name)(u.h, u.win, ev);
                    }
                }.invoke;
            }

            fn voidThunk(comptime name: []const u8) platform.backend.VoidFn {
                return struct {
                    fn invoke(ctx: ?*anyopaque) callconv(.c) void {
                        const u = unwrap(ctx);
                        @field(Handler, name)(u.h, u.win);
                    }
                }.invoke;
            }

            fn onScroll(ctx: ?*anyopaque, dx: f32, dy: f32) callconv(.c) void {
                const u = unwrap(ctx);
                u.h.onScroll(u.win, .{ .dx = dx, .dy = dy });
            }

            fn keyThunk(comptime name: []const u8) platform.backend.KeyFn {
                return struct {
                    fn invoke(
                        ctx: ?*anyopaque,
                        key: u16,
                        modifiers: u32,
                        text: ?[*]const u8,
                        text_len: i32,
                    ) callconv(.c) void {
                        const u = unwrap(ctx);
                        var buf: [4]u8 = @splat(0);
                        var len: u8 = 0;
                        if (text) |t| {
                            const clamped: usize = @intCast(std.math.clamp(text_len, 0, 4));
                            @memcpy(buf[0..clamped], t[0..clamped]);
                            len = @intCast(clamped);
                        }
                        const ev: events.EvKey = .{
                            .key = @fromBackingInt(key),
                            .modifiers = @fromBackingInt(@as(u8, @truncate(modifiers))),
                            .text = buf,
                            .text_len = len,
                        };
                        @field(Handler, name)(u.h, u.win, ev);
                    }
                }.invoke;
            }

            fn onFocus(ctx: ?*anyopaque, has_focus: bool) callconv(.c) void {
                const u = unwrap(ctx);
                u.h.onFocus(u.win, has_focus);
            }

            fn onResize(ctx: ?*anyopaque, w: f32, h: f32) callconv(.c) void {
                const u = unwrap(ctx);
                u.h.onResize(u.win, .{ .width = w, .height = h });
            }

            fn onMoved(ctx: ?*anyopaque, x: f32, y: f32) callconv(.c) void {
                const u = unwrap(ctx);
                u.h.onMoved(u.win, .{ .x = x, .y = y });
            }

            fn onClose(ctx: ?*anyopaque) callconv(.c) bool {
                const u = unwrap(ctx);
                return u.h.onClose(u.win);
            }

            fn onEditCommit(ctx: ?*anyopaque, text: ?[*:0]const u8) callconv(.c) void {
                const u = unwrap(ctx);
                const slice: []const u8 = if (text) |t| std.mem.span(t) else "";
                u.h.onEditCommit(u.win, slice);
            }

            fn hitTest(ctx: ?*anyopaque, x: f32, y: f32) callconv(.c) bool {
                const u = unwrap(ctx);
                return u.h.hitTest(u.win, x, y);
            }

            fn onDpiChange(ctx: ?*anyopaque, scale: f32) callconv(.c) void {
                const u = unwrap(ctx);
                u.h.onDpiChange(u.win, scale);
            }

            fn onTextInput(ctx: ?*anyopaque, text: ?[*:0]const u8) callconv(.c) void {
                const u = unwrap(ctx);
                const slice: []const u8 = if (text) |t| std.mem.span(t) else "";
                u.h.onTextInput(u.win, slice);
            }

            fn onImePreedit(ctx: ?*anyopaque, text: ?[*:0]const u8, cursor_pos: u32) callconv(.c) void {
                const u = unwrap(ctx);
                const slice: []const u8 = if (text) |t| std.mem.span(t) else "";
                u.h.onImePreedit(u.win, slice, cursor_pos);
            }
        };

        return .{
            .ctx = self,
            .on_draw = if (@hasDecl(Handler, "onDraw")) T.onDraw else null,
            .on_mouse_down = if (@hasDecl(Handler, "onMouseDown")) T.mouseThunk("onMouseDown") else null,
            .on_mouse_up = if (@hasDecl(Handler, "onMouseUp")) T.mouseThunk("onMouseUp") else null,
            .on_mouse_drag = if (@hasDecl(Handler, "onMouseDrag")) T.mouseThunk("onMouseDrag") else null,
            .on_mouse_move = if (@hasDecl(Handler, "onMouseMove")) T.mouseThunk("onMouseMove") else null,
            .on_mouse_enter = if (@hasDecl(Handler, "onMouseEnter")) T.voidThunk("onMouseEnter") else null,
            .on_mouse_exit = if (@hasDecl(Handler, "onMouseExit")) T.voidThunk("onMouseExit") else null,
            .on_scroll = if (@hasDecl(Handler, "onScroll")) T.onScroll else null,
            .on_key_down = if (@hasDecl(Handler, "onKeyDown")) T.keyThunk("onKeyDown") else null,
            .on_key_up = if (@hasDecl(Handler, "onKeyUp")) T.keyThunk("onKeyUp") else null,
            .on_focus = if (@hasDecl(Handler, "onFocus")) T.onFocus else null,
            .on_resize = if (@hasDecl(Handler, "onResize")) T.onResize else null,
            .on_moved = if (@hasDecl(Handler, "onMoved")) T.onMoved else null,
            .on_close = if (@hasDecl(Handler, "onClose")) T.onClose else null,
            .on_edit_commit = if (@hasDecl(Handler, "onEditCommit")) T.onEditCommit else null,
            .hit_test = if (@hasDecl(Handler, "hitTest")) T.hitTest else null,
            .on_dpi_change = if (@hasDecl(Handler, "onDpiChange")) T.onDpiChange else null,
            .on_text_input = if (@hasDecl(Handler, "onTextInput")) T.onTextInput else null,
            .on_ime_preedit = if (@hasDecl(Handler, "onImePreedit")) T.onImePreedit else null,
        };
    }
};
