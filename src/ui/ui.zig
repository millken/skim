//! Zero-allocation immediate-mode micro-widget layer for skim.
//!
//! Usage inside a window handler:
//! - Forward mouse events to `feedMouseDown/Up/Move/Drag/Exit`.
//! - Inside `onDraw(self, win, g)`:
//!   1. `ui.beginFrame()`
//!   2. Call widgets (`button`, `toggle`, `slider`, `meter`, `resizeHandles`)
//!   3. `const res = ui.endFrame()`
//!   4. `win.setHitRegions(res.hit_regions); win.setCursor(res.cursor);`

const std = @import("std");
const types = @import("../types.zig");
const events = @import("../events.zig");
const DrawContext = @import("../draw.zig").DrawContext;
const Window = @import("../window.zig").Window;

const Rect = types.Rect;
const Size = types.Size;
const Color = types.Color;
const CursorShape = types.CursorShape;
const EvMouse = events.EvMouse;

pub const max_id_depth: usize = 16;
pub const max_hit_regions: usize = 64;

pub const Theme = struct {
    bg: Color = Color.rgba(0.11, 0.12, 0.15, 0.90),
    bg_hot: Color = Color.rgba(0.19, 0.21, 0.26, 0.95),
    bg_active: Color = Color.rgba(0.14, 0.15, 0.20, 0.98),
    accent: Color = Color.rgba(0.24, 0.54, 0.96, 1.0),
    text: Color = Color.rgba(0.95, 0.96, 0.98, 1.0),
    text_muted: Color = Color.rgba(0.65, 0.68, 0.74, 1.0),
    border: Color = Color.rgba(1.0, 1.0, 1.0, 0.18),
    meter_ok: Color = Color.rgba(0.22, 0.80, 0.44, 1.0),
    meter_warn: Color = Color.rgba(0.96, 0.72, 0.18, 1.0),
    meter_peak: Color = Color.rgba(0.94, 0.28, 0.28, 1.0),
    selection_border: Color = Color.rgba(0.32, 0.64, 1.0, 1.0),
    handle_fill: Color = Color.rgba(1.0, 1.0, 1.0, 1.0),
    font_size: f32 = 13.0,
    corner_radius: f32 = 6.0,
};

pub const Handle = enum {
    none,
    move,
    n,
    s,
    e,
    w,
    nw,
    ne,
    sw,
    se,
};

pub const ResizeResult = struct {
    changed: bool = false,
    active_handle: Handle = .none,
    cursor: CursorShape = .arrow,
};

pub const FrameResult = struct {
    cursor: CursorShape,
    hit_regions: []const Rect,
    needs_redraw: bool,
};

pub const SyncOptions = struct {
    apply_hit_regions: bool = true,
    fallback_cursor: ?CursorShape = null,
};

pub const Context = struct {
    hot_id: u32 = 0,
    active_id: u32 = 0,
    prev_hot_id: u32 = 0,
    prev_active_id: u32 = 0,
    needs_redraw: bool = false,
    mouse_x: f32 = -1,
    mouse_y: f32 = -1,
    mouse_lx: f32 = 0,
    mouse_ly: f32 = 0,
    mouse_down: bool = false,
    mouse_pressed: bool = false,
    mouse_released: bool = false,
    id_stack: [max_id_depth]u32 = @splat(0),
    id_depth: usize = 0,
    hit_buf: [max_hit_regions]Rect = @splat(.{}),
    hit_len: usize = 0,
    desired_cursor: CursorShape = .arrow,
    drag_origin_x: f32 = 0,
    drag_origin_y: f32 = 0,
    drag_start_rect: Rect = .{},
    active_handle: Handle = .none,
    theme: Theme = .{},

    pub fn init() Context {
        return .{};
    }

    // ---- Input feeding ----

    pub fn feedMouseDown(self: *Context, ev: *const EvMouse) void {
        self.mouse_x = ev.x;
        self.mouse_y = ev.y;
        self.mouse_lx = ev.lx;
        self.mouse_ly = ev.ly;
        if (ev.button == .left) {
            self.mouse_down = true;
            self.mouse_pressed = true;
            self.drag_origin_x = ev.x;
            self.drag_origin_y = ev.y;
        }
    }

    pub fn feedMouseUp(self: *Context, ev: *const EvMouse) void {
        self.mouse_x = ev.x;
        self.mouse_y = ev.y;
        self.mouse_lx = ev.lx;
        self.mouse_ly = ev.ly;
        if (ev.button == .left) {
            self.mouse_down = false;
            self.mouse_released = true;
        }
    }

    pub fn feedMouseMove(self: *Context, ev: *const EvMouse) void {
        self.mouse_x = ev.x;
        self.mouse_y = ev.y;
        self.mouse_lx = ev.lx;
        self.mouse_ly = ev.ly;
    }

    pub fn feedMouseDrag(self: *Context, ev: *const EvMouse) void {
        self.mouse_x = ev.x;
        self.mouse_y = ev.y;
        self.mouse_lx = ev.lx;
        self.mouse_ly = ev.ly;
    }

    pub fn feedMouseExit(self: *Context) void {
        self.hot_id = 0;
        if (!self.mouse_down) {
            self.mouse_x = -1;
            self.mouse_y = -1;
        }
    }

    // ---- Frame lifecycle ----

    pub fn beginFrame(self: *Context) void {
        self.hit_len = 0;
        self.hot_id = 0;
        self.desired_cursor = .arrow;
        self.needs_redraw = false;
    }

    pub fn requestRedraw(self: *Context) void {
        self.needs_redraw = true;
    }

    pub fn endFrame(self: *Context) FrameResult {
        const next_active = if (self.mouse_down) self.active_id else 0;
        if (self.hot_id != self.prev_hot_id or next_active != self.prev_active_id) {
            self.needs_redraw = true;
        }
        self.prev_hot_id = self.hot_id;
        self.prev_active_id = next_active;

        self.mouse_pressed = false;
        self.mouse_released = false;
        if (!self.mouse_down) {
            self.active_id = 0;
            self.active_handle = .none;
        }
        return .{
            .cursor = self.desired_cursor,
            .hit_regions = self.hitRegions(),
            .needs_redraw = self.needs_redraw,
        };
    }

    /// Finish the UI pass and push hit regions, cursor shape, and a single
    /// follow-up redraw (only when hover/active/widget state changed).
    pub fn endFrameAndSync(self: *Context, win: *Window, opts: SyncOptions) FrameResult {
        const res = self.endFrame();
        if (opts.apply_hit_regions) {
            win.setHitRegions(res.hit_regions);
        }
        const cursor = if (res.cursor != .arrow)
            res.cursor
        else
            (opts.fallback_cursor orelse .arrow);
        win.setCursor(cursor);
        if (res.needs_redraw) {
            win.redraw();
        }
        return res;
    }

    pub fn hitRegions(self: *const Context) []const Rect {
        return self.hit_buf[0..self.hit_len];
    }

    pub fn addHitRegion(self: *Context, r: Rect) void {
        if (r.isEmpty()) return;
        if (self.hit_len >= self.hit_buf.len) return;
        self.hit_buf[self.hit_len] = r;
        self.hit_len += 1;
    }

    // ---- ID stack (FNV-1a 32-bit, never returns 0) ----

    const fnv_offset_basis: u32 = 2166136261;
    const fnv_prime: u32 = 16777619;

    pub fn pushId(self: *Context, key: []const u8) void {
        if (self.id_depth >= self.id_stack.len) return;
        self.id_stack[self.id_depth] = self.id(key);
        self.id_depth += 1;
    }

    pub fn popId(self: *Context) void {
        if (self.id_depth > 0) self.id_depth -= 1;
    }

    pub fn id(self: *const Context, key: []const u8) u32 {
        var h: u32 = if (self.id_depth > 0)
            self.id_stack[self.id_depth - 1]
        else
            fnv_offset_basis;
        if (self.id_depth > 0) {
            h ^= 0xFF;
            h *%= fnv_prime;
        }
        for (key) |b| {
            h ^= b;
            h *%= fnv_prime;
        }
        return if (h == 0) 1 else h;
    }

    // ---- Widgets ----

    pub const Interaction = struct {
        hot: bool,
        active: bool,
        clicked: bool,
    };

    pub const IconButtonStyle = struct {
        selected: bool = false,
        disabled: bool = false,
        accent: ?Color = null,
        icon_color: ?Color = null,
        hover_bg: ?Color = null,
        selected_bg: ?Color = null,
        corner_radius: ?f32 = null,
    };

    /// Pure interaction primitive for custom-drawn buttons / toolbar items.
    /// Registers `rect` in `hitRegions`, sets `.pointer` cursor on hover/active,
    /// and returns `clicked = true` on left-button release while still hovering.
    pub fn buttonArea(self: *Context, key: []const u8, rect: Rect) Interaction {
        return self.buttonBehavior(self.id(key), rect);
    }

    /// Flat icon-only button suitable for floating screenshot/overlay toolbars.
    /// Draws a rounded pill highlight only when hovered, pressed, or selected,
    /// then invokes `draw_icon(g, inner_rect, resolved_icon_color)`.
    pub fn iconButton(
        self: *Context,
        g: *DrawContext,
        key: []const u8,
        rect: Rect,
        style: IconButtonStyle,
        comptime draw_icon: fn (*DrawContext, Rect, Color) void,
    ) bool {
        const pad = @round(@min(rect.w, rect.h) * 0.17);
        const inner = rect.inset(pad, pad);

        if (style.disabled) {
            self.addHitRegion(rect);
            const base = style.icon_color orelse self.theme.text_muted;
            draw_icon(g, inner, Color.rgba(base.r, base.g, base.b, base.a * 0.35));
            return false;
        }

        const interaction = self.buttonArea(key, rect);
        const radius = @min(style.corner_radius orelse self.theme.corner_radius, @min(rect.w, rect.h) * 0.5);
        const accent = style.accent orelse self.theme.accent;

        if (interaction.active) {
            const bg = style.hover_bg orelse self.theme.bg_active;
            g.fillColor(bg);
            g.fillRoundRect(rect.x, rect.y, rect.w, rect.h, radius);
        } else if (style.selected) {
            const bg = style.selected_bg orelse Color.rgba(accent.r, accent.g, accent.b, 0.16);
            g.fillColor(bg);
            g.fillRoundRect(rect.x, rect.y, rect.w, rect.h, radius);
        } else if (interaction.hot) {
            const bg = style.hover_bg orelse self.theme.bg_hot;
            g.fillColor(bg);
            g.fillRoundRect(rect.x, rect.y, rect.w, rect.h, radius);
        }

        const ic = if (style.selected)
            accent
        else if (style.icon_color) |c|
            c
        else
            self.theme.text;

        draw_icon(g, inner, ic);
        return interaction.clicked;
    }

    pub fn button(
        self: *Context,
        g: *DrawContext,
        key: []const u8,
        rect: Rect,
        label: [:0]const u8,
    ) bool {
        const state = self.buttonArea(key, rect);

        const bg = if (state.active)
            self.theme.bg_active
        else if (state.hot)
            self.theme.bg_hot
        else
            self.theme.bg;

        const r = @min(self.theme.corner_radius, @min(rect.w, rect.h) * 0.5);
        g.fillColor(bg);
        g.fillRoundRect(rect.x, rect.y, rect.w, rect.h, r);
        g.strokeColor(if (state.hot or state.active) self.theme.accent else self.theme.border);
        g.lineWidth(1.0);
        g.strokeRoundRect(rect.x, rect.y, rect.w, rect.h, r);

        if (label.len > 0) {
            g.font("", self.theme.font_size);
            g.textColor(self.theme.text);
            g.textAlign(.center, .center);
            g.text(label, rect.x + rect.w * 0.5, rect.y + rect.h * 0.5);
        }

        return state.clicked;
    }

    pub fn toggle(
        self: *Context,
        g: *DrawContext,
        key: []const u8,
        rect: Rect,
        label: [:0]const u8,
        state: *bool,
    ) bool {
        const widget_id = self.id(key);
        const interaction = self.buttonBehavior(widget_id, rect);
        var changed = false;
        if (interaction.clicked) {
            state.* = !state.*;
            changed = true;
            self.needs_redraw = true;
        }

        const on = state.*;
        const bg = if (on)
            self.theme.accent
        else if (interaction.active)
            self.theme.bg_active
        else if (interaction.hot)
            self.theme.bg_hot
        else
            self.theme.bg;

        const r = @min(self.theme.corner_radius, @min(rect.w, rect.h) * 0.5);
        g.fillColor(bg);
        g.fillRoundRect(rect.x, rect.y, rect.w, rect.h, r);
        g.strokeColor(if (on or interaction.hot) self.theme.accent else self.theme.border);
        g.lineWidth(1.0);
        g.strokeRoundRect(rect.x, rect.y, rect.w, rect.h, r);

        if (label.len > 0) {
            g.font("", self.theme.font_size);
            g.textColor(if (on) self.theme.text else self.theme.text_muted);
            g.textAlign(.center, .center);
            g.text(label, rect.x + rect.w * 0.5, rect.y + rect.h * 0.5);
        }

        return changed;
    }

    pub fn slider(
        self: *Context,
        g: *DrawContext,
        key: []const u8,
        rect: Rect,
        value: *f32,
        min_val: f32,
        max_val: f32,
    ) bool {
        const widget_id = self.id(key);
        self.addHitRegion(rect);

        const hovered = rect.contains(self.mouse_x, self.mouse_y);
        if (hovered and (self.active_id == 0 or self.active_id == widget_id)) {
            self.hot_id = widget_id;
        }
        if (self.active_id == 0 and self.hot_id == widget_id and self.mouse_pressed) {
            self.active_id = widget_id;
        }

        const track_pad = @min(8.0, rect.w * 0.25);
        const track_x = rect.x + track_pad;
        const track_w = @max(1.0, rect.w - track_pad * 2.0);
        const range = max_val - min_val;

        var changed = false;
        if (self.active_id == widget_id) {
            self.desired_cursor = .pointer;
            if (range > 0) {
                const t = std.math.clamp((self.mouse_x - track_x) / track_w, 0.0, 1.0);
                const next = std.math.clamp(min_val + t * range, min_val, max_val);
                if (next != value.*) {
                    value.* = next;
                    changed = true;
                    self.needs_redraw = true;
                }
            }
            if (self.mouse_released) {
                self.active_id = 0;
            }
        } else if (self.active_id == 0 and self.hot_id == widget_id) {
            self.desired_cursor = .pointer;
        }

        const norm = if (range > 0)
            std.math.clamp((value.* - min_val) / range, 0.0, 1.0)
        else
            0.0;

        const cy = rect.y + rect.h * 0.5;
        const track_h: f32 = @min(6.0, @max(3.0, rect.h * 0.25));
        const track_y = cy - track_h * 0.5;

        // Track background
        g.fillColor(self.theme.bg_active);
        g.fillRoundRect(track_x, track_y, track_w, track_h, track_h * 0.5);
        g.strokeColor(self.theme.border);
        g.lineWidth(1.0);
        g.strokeRoundRect(track_x, track_y, track_w, track_h, track_h * 0.5);

        // Filled portion
        const fill_w = track_w * norm;
        if (fill_w > 0.5) {
            g.fillColor(self.theme.accent);
            g.fillRoundRect(track_x, track_y, fill_w, track_h, track_h * 0.5);
        }

        // Thumb
        const thumb_x = track_x + fill_w;
        const thumb_r = @min(7.0, @max(4.0, rect.h * 0.35));
        g.fillColor(self.theme.handle_fill);
        g.fillCircle(thumb_x, cy, thumb_r);
        g.strokeColor(if (self.active_id == widget_id or self.hot_id == widget_id)
            self.theme.accent
        else
            self.theme.border);
        g.lineWidth(1.5);
        g.strokeCircle(thumb_x, cy, thumb_r);

        return changed;
    }

    /// Audio level bar with green/amber/red bands and a peak hold marker.
    /// Purely visual: registers no hit region and does not affect hover/active state.
    pub fn meter(self: *Context, g: *DrawContext, rect: Rect, level: f32, peak: f32) void {
        if (rect.isEmpty()) return;

        const lvl = std.math.clamp(level, 0.0, 1.0);
        const pk = std.math.clamp(peak, 0.0, 1.0);
        const r = @min(3.0, @min(rect.w, rect.h) * 0.5);

        g.fillColor(self.theme.bg_active);
        g.fillRoundRect(rect.x, rect.y, rect.w, rect.h, r);

        const inner = rect.inset(2.0, 2.0);
        if (!inner.isEmpty() and lvl > 0.0) {
            const ok_end: f32 = 0.65;
            const warn_end: f32 = 0.85;

            const ok_frac = @min(lvl, ok_end);
            if (ok_frac > 0.0) {
                g.fillColor(self.theme.meter_ok);
                g.fillRect(inner.x, inner.y, inner.w * ok_frac, inner.h);
            }
            if (lvl > ok_end) {
                const warn_frac = @min(lvl, warn_end) - ok_end;
                g.fillColor(self.theme.meter_warn);
                g.fillRect(inner.x + inner.w * ok_end, inner.y, inner.w * warn_frac, inner.h);
            }
            if (lvl > warn_end) {
                const peak_frac = lvl - warn_end;
                g.fillColor(self.theme.meter_peak);
                g.fillRect(inner.x + inner.w * warn_end, inner.y, inner.w * peak_frac, inner.h);
            }
        }

        if (!inner.isEmpty() and pk > 0.01) {
            const px = inner.x + @min(inner.w - 2.0, inner.w * pk);
            g.fillColor(if (pk >= 0.85) self.theme.meter_peak else self.theme.text);
            g.fillRect(px, inner.y, 2.0, inner.h);
        }

        g.strokeColor(self.theme.border);
        g.lineWidth(1.0);
        g.strokeRoundRect(rect.x, rect.y, rect.w, rect.h, r);
    }

    /// Draw and interact with a hollow selection rectangle with 8 resize handles
    /// and 4 draggable perimeter border strips.
    ///
    /// Registers ONLY the 4 border strips and 8 handle squares into `hitRegions`
    /// so pointer events inside the cutout pass through to underlying windows.
    pub fn resizeHandles(
        self: *Context,
        g: *DrawContext,
        key: []const u8,
        sel: *Rect,
        bounds: Rect,
        min_size: Size,
    ) ResizeResult {
        const widget_id = self.id(key);
        const border_hit: f32 = 8.0;
        const border_half: f32 = border_hit * 0.5;
        const handle_size: f32 = 10.0;
        const handle_half: f32 = handle_size * 0.5;

        // 4 perimeter border strips (centered on the selection edges)
        const strips = [4]Rect{
            .{ .x = sel.x, .y = sel.y - border_half, .w = sel.w, .h = border_hit },
            .{ .x = sel.x, .y = sel.y + sel.h - border_half, .w = sel.w, .h = border_hit },
            .{ .x = sel.x - border_half, .y = sel.y, .w = border_hit, .h = sel.h },
            .{ .x = sel.x + sel.w - border_half, .y = sel.y, .w = border_hit, .h = sel.h },
        };

        // 8 handle squares (corners first for priority hit-testing)
        const cx = sel.x + sel.w * 0.5;
        const cy = sel.y + sel.h * 0.5;
        const rx = sel.x + sel.w;
        const by = sel.y + sel.h;

        const HandleSpec = struct { handle: Handle, rect: Rect };
        const handles = [8]HandleSpec{
            .{ .handle = .nw, .rect = .{ .x = sel.x - handle_half, .y = sel.y - handle_half, .w = handle_size, .h = handle_size } },
            .{ .handle = .ne, .rect = .{ .x = rx - handle_half, .y = sel.y - handle_half, .w = handle_size, .h = handle_size } },
            .{ .handle = .sw, .rect = .{ .x = sel.x - handle_half, .y = by - handle_half, .w = handle_size, .h = handle_size } },
            .{ .handle = .se, .rect = .{ .x = rx - handle_half, .y = by - handle_half, .w = handle_size, .h = handle_size } },
            .{ .handle = .n, .rect = .{ .x = cx - handle_half, .y = sel.y - handle_half, .w = handle_size, .h = handle_size } },
            .{ .handle = .s, .rect = .{ .x = cx - handle_half, .y = by - handle_half, .w = handle_size, .h = handle_size } },
            .{ .handle = .w, .rect = .{ .x = sel.x - handle_half, .y = cy - handle_half, .w = handle_size, .h = handle_size } },
            .{ .handle = .e, .rect = .{ .x = rx - handle_half, .y = cy - handle_half, .w = handle_size, .h = handle_size } },
        };

        // Determine hovered handle (corners > edge handles > border strips -> move)
        var hovered: Handle = .none;
        for (handles) |hs| {
            if (hs.rect.contains(self.mouse_x, self.mouse_y)) {
                hovered = hs.handle;
                break;
            }
        }
        if (hovered == .none) {
            for (strips) |s| {
                if (s.contains(self.mouse_x, self.mouse_y)) {
                    hovered = .move;
                    break;
                }
            }
        }

        if (hovered != .none and (self.active_id == 0 or self.active_id == widget_id)) {
            self.hot_id = widget_id;
        }
        if (self.active_id == 0 and hovered != .none and self.mouse_pressed) {
            self.active_id = widget_id;
            self.active_handle = hovered;
            self.drag_origin_x = self.mouse_x;
            self.drag_origin_y = self.mouse_y;
            self.drag_start_rect = sel.*;
        }

        var result: ResizeResult = .{};
        if (self.active_id == widget_id and self.active_handle != .none) {
            const h = self.active_handle;
            const cursor = cursorForHandle(h);
            result.active_handle = h;
            result.cursor = cursor;
            self.desired_cursor = cursor;

            const dx = self.mouse_x - self.drag_origin_x;
            const dy = self.mouse_y - self.drag_origin_y;
            const next = applyResize(self.drag_start_rect, h, dx, dy, bounds, min_size);
            if (!rectsEqual(next, sel.*)) {
                sel.* = next;
                result.changed = true;
                self.needs_redraw = true;
            }

            if (self.mouse_released) {
                self.active_id = 0;
                self.active_handle = .none;
            }
        } else if (self.active_id == 0 and hovered != .none) {
            const cursor = cursorForHandle(hovered);
            result.cursor = cursor;
            self.desired_cursor = cursor;
        }

        // Register hit regions AFTER sel.* = next so dragged geometry has zero 1-frame lag
        const final_strips = [4]Rect{
            .{ .x = sel.x, .y = sel.y - border_half, .w = sel.w, .h = border_hit },
            .{ .x = sel.x, .y = sel.y + sel.h - border_half, .w = sel.w, .h = border_hit },
            .{ .x = sel.x - border_half, .y = sel.y, .w = border_hit, .h = sel.h },
            .{ .x = sel.x + sel.w - border_half, .y = sel.y, .w = border_hit, .h = sel.h },
        };
        for (final_strips) |s| self.addHitRegion(s);

        // Draw selection border
        g.strokeColor(self.theme.selection_border);
        g.lineWidth(2.0);
        g.strokeRect(sel.x, sel.y, sel.w, sel.h);

        // Register and draw 8 handle squares reflecting the current (possibly updated) selection rect
        const draw_cx = sel.x + sel.w * 0.5;
        const draw_cy = sel.y + sel.h * 0.5;
        const draw_rx = sel.x + sel.w;
        const draw_by = sel.y + sel.h;
        const draw_pts = [8][2]f32{
            .{ sel.x, sel.y },
            .{ draw_rx, sel.y },
            .{ sel.x, draw_by },
            .{ draw_rx, draw_by },
            .{ draw_cx, sel.y },
            .{ draw_cx, draw_by },
            .{ sel.x, draw_cy },
            .{ draw_rx, draw_cy },
        };
        g.lineWidth(1.5);
        for (draw_pts) |pt| {
            const hr: Rect = .{
                .x = pt[0] - handle_half,
                .y = pt[1] - handle_half,
                .w = handle_size,
                .h = handle_size,
            };
            self.addHitRegion(hr);
            g.fillColor(self.theme.handle_fill);
            g.fillRect(hr.x, hr.y, hr.w, hr.h);
            g.strokeColor(self.theme.selection_border);
            g.strokeRect(hr.x, hr.y, hr.w, hr.h);
        }

        return result;
    }

    // ---- Internal helpers ----

    fn buttonBehavior(self: *Context, widget_id: u32, rect: Rect) Interaction {
        self.addHitRegion(rect);
        const hovered = rect.contains(self.mouse_x, self.mouse_y);

        if (hovered and (self.active_id == 0 or self.active_id == widget_id)) {
            self.hot_id = widget_id;
        }
        if (self.active_id == 0 and self.hot_id == widget_id and self.mouse_pressed) {
            self.active_id = widget_id;
        }

        var clicked = false;
        const was_active = self.active_id == widget_id;
        if (was_active and self.mouse_released) {
            if (hovered) {
                clicked = true;
                self.needs_redraw = true;
            }
            self.active_id = 0;
        }

        const is_hot = self.hot_id == widget_id;
        const is_active = self.active_id == widget_id;
        if (is_active or (self.active_id == 0 and is_hot)) {
            self.desired_cursor = .pointer;
        }

        return .{
            .hot = is_hot,
            .active = is_active,
            .clicked = clicked,
        };
    }

    fn cursorForHandle(handle: Handle) CursorShape {
        return switch (handle) {
            .none => .arrow,
            .move => .move,
            .e, .w => .resize_ew,
            .n, .s => .resize_ns,
            .nw, .se => .resize_nwse,
            .ne, .sw => .resize_nesw,
        };
    }

    fn applyResize(start: Rect, handle: Handle, dx: f32, dy: f32, bounds: Rect, min_size: Size) Rect {
        if (bounds.isEmpty()) return start;
        const min_w = @max(1.0, @min(min_size.width, bounds.w));
        const min_h = @max(1.0, @min(min_size.height, bounds.h));
        const max_x = bounds.x + bounds.w;
        const max_y = bounds.y + bounds.h;

        var x = start.x;
        var y = start.y;
        var w = start.w;
        var h = start.h;

        if (handle == .move) {
            w = std.math.clamp(w, min_w, bounds.w);
            h = std.math.clamp(h, min_h, bounds.h);
            x = std.math.clamp(start.x + dx, bounds.x, max_x - w);
            y = std.math.clamp(start.y + dy, bounds.y, max_y - h);
            return .{ .x = x, .y = y, .w = w, .h = h };
        }

        const right = start.x + start.w;
        const bottom = start.y + start.h;

        switch (handle) {
            .w, .nw, .sw => {
                const nl = std.math.clamp(start.x + dx, bounds.x, @max(bounds.x, right - min_w));
                x = nl;
                w = right - nl;
            },
            .e, .ne, .se => {
                const nr = std.math.clamp(right + dx, @min(max_x, start.x + min_w), max_x);
                w = nr - start.x;
            },
            else => {},
        }

        switch (handle) {
            .n, .nw, .ne => {
                const nt = std.math.clamp(start.y + dy, bounds.y, @max(bounds.y, bottom - min_h));
                y = nt;
                h = bottom - nt;
            },
            .s, .sw, .se => {
                const nb = std.math.clamp(bottom + dy, @min(max_y, start.y + min_h), max_y);
                h = nb - start.y;
            },
            else => {},
        }

        return .{ .x = x, .y = y, .w = w, .h = h };
    }

    fn rectsEqual(a: Rect, b: Rect) bool {
        return a.x == b.x and a.y == b.y and a.w == b.w and a.h == b.h;
    }
};

// ============================================================================
// Unit tests (only run when compiled with headless backend)
// ============================================================================

const platform = @import("../platform/platform.zig");

test "Context FNV-1a id stack collision freedom and non-zero guarantee" {
    var ui = Context.init();
    const root_a = ui.id("ok");
    const root_b = ui.id("cancel");
    try std.testing.expect(root_a != 0);
    try std.testing.expect(root_b != 0);
    try std.testing.expect(root_a != root_b);
    try std.testing.expect(ui.id("") != 0);

    ui.pushId("panel_a");
    const a_ok = ui.id("ok");
    ui.popId();

    ui.pushId("panel_b");
    const b_ok = ui.id("ok");
    ui.popId();

    try std.testing.expect(a_ok != 0);
    try std.testing.expect(b_ok != 0);
    try std.testing.expect(a_ok != b_ok);
    try std.testing.expect(a_ok != root_a);
    try std.testing.expectEqual(root_a, ui.id("ok"));

    // Popping empty stack is safe
    ui.popId();
    ui.popId();
    try std.testing.expectEqual(@as(usize, 0), ui.id_depth);

    // Pushing past capacity is safely bounded
    for (0..max_id_depth + 4) |_| ui.pushId("x");
    try std.testing.expectEqual(max_id_depth, ui.id_depth);
}

test "Context addHitRegion bounds safety" {
    var ui = Context.init();
    ui.beginFrame();
    ui.addHitRegion(.{ .x = 0, .y = 0, .w = 0, .h = 10 }); // empty ignored
    try std.testing.expectEqual(@as(usize, 0), ui.hitRegions().len);

    for (0..max_hit_regions + 10) |i| {
        ui.addHitRegion(.{ .x = @floatFromInt(i), .y = 0, .w = 10, .h = 10 });
    }
    try std.testing.expectEqual(max_hit_regions, ui.hitRegions().len);
    const res = ui.endFrame();
    try std.testing.expectEqual(max_hit_regions, res.hit_regions.len);
}

test "Context widgets zero-alloc state machines (button, toggle, slider, resizeHandles)" {
    if (!platform.is_headless) return;
    const headless = platform.backend;

    headless.reset();
    defer headless.reset();

    const Harness = struct {
        ui: Context = Context.init(),
        btn_clicks: u32 = 0,
        toggle_state: bool = false,
        toggle_changes: u32 = 0,
        slider_val: f32 = 0.5,
        slider_changes: u32 = 0,
        sel: Rect = .{ .x = 100, .y = 100, .w = 200, .h = 150 },
        bounds: Rect = .{ .x = 0, .y = 0, .w = 800, .h = 600 },
        last_resize: ResizeResult = .{},
        last_frame: FrameResult = .{ .cursor = .arrow, .hit_regions = &.{}, .needs_redraw = false },

        pub fn onDraw(self: *@This(), _: *Window, g: *DrawContext) void {
            self.ui.beginFrame();
            if (self.ui.button(g, "btn", .{ .x = 10, .y = 10, .w = 80, .h = 30 }, "OK")) {
                self.btn_clicks += 1;
            }
            if (self.ui.toggle(g, "tog", .{ .x = 100, .y = 10, .w = 80, .h = 30 }, "Mic", &self.toggle_state)) {
                self.toggle_changes += 1;
            }
            if (self.ui.slider(g, "sld", .{ .x = 200, .y = 10, .w = 120, .h = 24 }, &self.slider_val, 0.0, 100.0)) {
                self.slider_changes += 1;
            }
            self.ui.meter(g, .{ .x = 340, .y = 12, .w = 100, .h = 16 }, 0.92, 0.96);
            self.last_resize = self.ui.resizeHandles(g, "sel", &self.sel, self.bounds, .{ .width = 100, .height = 80 });
            self.last_frame = self.ui.endFrame();
        }
    };

    var h: Harness = .{};
    const win = try Window.create(std.testing.allocator, .{
        .title = "ui-test",
        .frame = .{ .x = 0, .y = 0, .w = 800, .h = 600 },
    }, &h);
    defer win.destroy();

    // Initial draw registers 3 widgets (meter is visual-only) + 4 strips + 8 handles = 15
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(usize, 15), h.last_frame.hit_regions.len);
    try std.testing.expectEqual(CursorShape.arrow, h.last_frame.cursor);

    // Button press + release inside fires once
    h.ui.feedMouseDown(&.{ .button = .left, .x = 30, .y = 20 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 0), h.btn_clicks);
    try std.testing.expectEqual(CursorShape.pointer, h.last_frame.cursor);

    h.ui.feedMouseUp(&.{ .button = .left, .x = 35, .y = 25 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), h.btn_clicks);

    // Button press inside + release outside cancels
    h.ui.feedMouseDown(&.{ .button = .left, .x = 30, .y = 20 });
    headless.pumpDraw(win.os_win);
    h.ui.feedMouseUp(&.{ .button = .left, .x = 500, .y = 500 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), h.btn_clicks);

    // Toggle flips state
    h.ui.feedMouseDown(&.{ .button = .left, .x = 120, .y = 20 });
    headless.pumpDraw(win.os_win);
    h.ui.feedMouseUp(&.{ .button = .left, .x = 120, .y = 20 });
    headless.pumpDraw(win.os_win);
    try std.testing.expect(h.toggle_state);
    try std.testing.expectEqual(@as(u32, 1), h.toggle_changes);

    // Slider clamps at max on drag past right edge
    h.ui.feedMouseDown(&.{ .button = .left, .x = 260, .y = 20 });
    headless.pumpDraw(win.os_win);
    h.ui.feedMouseDrag(&.{ .button = .left, .x = 500, .y = 20 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectApproxEqAbs(@as(f32, 100.0), h.slider_val, 0.001);
    h.ui.feedMouseDrag(&.{ .button = .left, .x = 100, .y = 20 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), h.slider_val, 0.001);
    h.ui.feedMouseUp(&.{ .button = .left, .x = 100, .y = 20 });
    headless.pumpDraw(win.os_win);

    // SE handle resize respects min_size
    h.ui.feedMouseDown(&.{ .button = .left, .x = 300, .y = 250 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(CursorShape.resize_nwse, h.last_frame.cursor);
    h.ui.feedMouseDrag(&.{ .button = .left, .x = 120, .y = 120 });
    headless.pumpDraw(win.os_win);
    try std.testing.expect(h.last_resize.changed);
    try std.testing.expectEqual(@as(f32, 100.0), h.sel.w);
    try std.testing.expectEqual(@as(f32, 80.0), h.sel.h);
    // Same-frame hit regions reflect updated SE handle (200, 180), not stale (300, 250)
    var hit_new_se = false;
    var hit_old_se = false;
    for (h.last_frame.hit_regions) |r| {
        if (r.contains(200, 180)) hit_new_se = true;
        if (r.contains(300, 250)) hit_old_se = true;
    }
    try std.testing.expect(hit_new_se);
    try std.testing.expect(!hit_old_se);
    h.ui.feedMouseUp(&.{ .button = .left, .x = 120, .y = 120 });
    headless.pumpDraw(win.os_win);

    // Interior of sel is NOT in hit_regions
    for (h.last_frame.hit_regions) |r| {
        try std.testing.expect(!r.contains(150, 140));
    }
}

test "Context buttonArea and iconButton behavior (normal, cancel, disabled, selected)" {
    if (!platform.is_headless) return;
    const headless = platform.backend;

    headless.reset();
    defer headless.reset();

    const IconDraw = struct {
        var draws: u32 = 0;
        var last_color: Color = .{};
        fn draw(g: *DrawContext, r: Rect, col: Color) void {
            draws += 1;
            last_color = col;
            g.strokeColor(col);
            g.strokeRect(r.x, r.y, r.w, r.h);
        }
    };
    IconDraw.draws = 0;

    const Harness = struct {
        ui: Context = Context.init(),
        area_clicks: u32 = 0,
        icon_clicks: u32 = 0,
        disabled_clicks: u32 = 0,
        selected: bool = false,
        last_frame: FrameResult = .{ .cursor = .arrow, .hit_regions = &.{}, .needs_redraw = false },

        pub fn onDraw(self: *@This(), _: *Window, g: *DrawContext) void {
            self.ui.beginFrame();
            if (self.ui.buttonArea("area", .{ .x = 10, .y = 10, .w = 40, .h = 40 }).clicked) {
                self.area_clicks += 1;
            }
            if (self.ui.iconButton(g, "ic", .{ .x = 60, .y = 10, .w = 32, .h = 32 }, .{
                .selected = self.selected,
                .accent = Color.hex(0x07C160),
            }, IconDraw.draw)) {
                self.icon_clicks += 1;
                self.selected = !self.selected;
            }
            if (self.ui.iconButton(g, "dis", .{ .x = 100, .y = 10, .w = 32, .h = 32 }, .{
                .disabled = true,
            }, IconDraw.draw)) {
                self.disabled_clicks += 1;
            }
            self.last_frame = self.ui.endFrame();
        }
    };

    var h: Harness = .{};
    const win = try Window.create(std.testing.allocator, .{
        .title = "icon-btn-test",
        .frame = .{ .x = 0, .y = 0, .w = 300, .h = 120 },
    }, &h);
    defer win.destroy();

    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(usize, 3), h.last_frame.hit_regions.len);
    try std.testing.expectEqual(@as(u32, 2), IconDraw.draws);

    // Click icon button -> fires and toggles selected
    h.ui.feedMouseDown(&.{ .button = .left, .x = 76, .y = 26 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(CursorShape.pointer, h.last_frame.cursor);
    h.ui.feedMouseUp(&.{ .button = .left, .x = 76, .y = 26 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), h.icon_clicks);
    try std.testing.expect(h.selected);

    // Selected state renders accent color
    h.ui.feedMouseMove(&.{ .button = .none, .x = 250, .y = 100 });
    headless.pumpDraw(win.os_win);
    // Disabled button runs last, so verify via separate check on buttonArea cancel-outside
    h.ui.feedMouseDown(&.{ .button = .left, .x = 116, .y = 26 });
    headless.pumpDraw(win.os_win);
    h.ui.feedMouseUp(&.{ .button = .left, .x = 116, .y = 26 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 0), h.disabled_clicks);

    // buttonArea click inside fires; release outside cancels
    h.ui.feedMouseDown(&.{ .button = .left, .x = 20, .y = 20 });
    headless.pumpDraw(win.os_win);
    h.ui.feedMouseUp(&.{ .button = .left, .x = 25, .y = 25 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), h.area_clicks);

    h.ui.feedMouseDown(&.{ .button = .left, .x = 20, .y = 20 });
    headless.pumpDraw(win.os_win);
    h.ui.feedMouseUp(&.{ .button = .left, .x = 200, .y = 90 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), h.area_clicks);
}

test "Context endFrameAndSync schedules single follow-up redraw without spinning" {
    if (!platform.is_headless) return;
    const headless = platform.backend;

    headless.reset();
    defer headless.reset();

    const Harness = struct {
        ui: Context = Context.init(),
        clicks: u32 = 0,
        last_res: FrameResult = .{ .cursor = .arrow, .hit_regions = &.{}, .needs_redraw = false },

        pub fn onDraw(self: *@This(), win: *Window, g: *DrawContext) void {
            self.ui.beginFrame();
            if (self.ui.button(g, "ok", .{ .x = 20, .y = 20, .w = 80, .h = 30 }, "OK")) {
                self.clicks += 1;
            }
            self.last_res = self.ui.endFrameAndSync(win, .{});
        }
    };

    var h: Harness = .{};
    const win = try Window.create(std.testing.allocator, .{
        .title = "sync-test",
        .frame = .{ .x = 0, .y = 0, .w = 300, .h = 120 },
    }, &h);
    defer win.destroy();

    // Baseline idle frame: no hover change, no redraw scheduled
    headless.pumpDraw(win.os_win);
    try std.testing.expect(!h.last_res.needs_redraw);
    try std.testing.expect(headless.pendingRedrawRect(win.os_win) == null);

    // Move onto button: hover changed -> requests exactly 1 follow-up redraw
    h.ui.feedMouseMove(&.{ .button = .none, .x = 40, .y = 35 });
    headless.pumpDraw(win.os_win);
    try std.testing.expect(h.last_res.needs_redraw);
    try std.testing.expect(headless.pendingRedrawRect(win.os_win) != null);

    // Follow-up frame settles immediately (0% idle CPU guarantee)
    headless.pumpDraw(win.os_win);
    try std.testing.expect(!h.last_res.needs_redraw);
    try std.testing.expect(headless.pendingRedrawRect(win.os_win) == null);

    // Press & release click -> fires click AND schedules 1 follow-up redraw
    h.ui.feedMouseDown(&.{ .button = .left, .x = 40, .y = 35 });
    headless.pumpDraw(win.os_win);
    try std.testing.expect(h.last_res.needs_redraw);

    h.ui.feedMouseUp(&.{ .button = .left, .x = 40, .y = 35 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), h.clicks);
    try std.testing.expect(h.last_res.needs_redraw);
    try std.testing.expect(headless.pendingRedrawRect(win.os_win) != null);

    // Settled frame after click does NOT spin
    headless.pumpDraw(win.os_win);
    try std.testing.expect(!h.last_res.needs_redraw);
    try std.testing.expect(headless.pendingRedrawRect(win.os_win) == null);
}
