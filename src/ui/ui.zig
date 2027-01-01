//! Zero-allocation immediate-mode UI layer for skim:
//! - Layout engine (`skim.ui.layout`)
//! - Clip & coordinate offset stack (`pushClipOffset`, `popClipOffset`, `pointerIn`, `mouseLocal`)
//! - Headless interaction primitives (`buttonArea`, `buttonAreaWith`, `checkboxArea`,
//!   `segmentedArea`, `sliderArea`, `scrollArea`)
//! - Scroll viewport helper (`beginScroll`/`endScroll`), UTF-8 `textTruncated`,
//!   and existing micro-widgets (`iconButton`, `button`, `toggle`, `slider`, `meter`, `resizeHandles`)
//!
//! Usage inside a window handler:
//! - Forward input events to `feedMouseDown/Up/Move/Drag/Exit` and `feedScroll`.
//! - Inside `onDraw(self, win, g)`:
//!   1. `ui.beginFrame()`
//!   2. Call layout + headless/micro widgets
//!   3. `_ = ui.endFrameAndSync(win, .{ ... })`

const std = @import("std");
const builtin = @import("builtin");
const types = @import("../types.zig");
const events = @import("../events.zig");
const DrawContext = @import("../draw.zig").DrawContext;
const Window = @import("../window.zig").Window;
const platform = @import("../platform/platform.zig");

pub const layout = @import("layout.zig");

const Point = types.Point;
const Rect = types.Rect;
const Size = types.Size;
const Color = types.Color;
const Align = types.Align;
const CursorShape = types.CursorShape;
const FontStyle = types.FontStyle;
const EvMouse = events.EvMouse;
const EvScroll = events.EvScroll;

pub const max_id_depth: usize = 16;
pub const max_hit_regions: usize = 256;
pub const max_clip_depth: usize = 8;

/// Platform default wheel scaling (points per scroll delta unit):
/// macOS reports points via `NSEvent.scrollingDeltaY`; Windows/headless report notch deltas (±1).
pub const default_wheel_scale: f32 = if (!platform.is_headless and builtin.target.os.tag == .macos) 1.0 else 36.0;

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

pub const AreaOptions = struct {
    disabled: bool = false,
    cursor: CursorShape = .pointer,
};

pub const Interaction = struct {
    hot: bool,
    active: bool,
    clicked: bool,
    disabled: bool = false,
};

pub const ToggleInteraction = struct {
    hot: bool,
    active: bool,
    disabled: bool,
    checked: bool,
    changed: bool,
};

pub const SegmentAreaOptions = struct {
    disabled: bool = false,
    disabled_mask: u64 = 0,
};

pub const SegmentInteraction = struct {
    selected: usize,
    changed: bool,
    hot_index: ?usize,
    active_index: ?usize,
};

pub const SliderInteraction = struct {
    hot: bool,
    active: bool,
    disabled: bool,
    changed: bool,
    norm: f32,
};

pub const ScrollState = struct {
    offset_y: f32 = 0,
    content_height: f32 = 0,
    viewport_height: f32 = 0,
    dragging_thumb: bool = false,
    drag_start_mouse_y: f32 = 0,
    drag_start_offset_y: f32 = 0,

    pub fn maxOffsetY(self: ScrollState) f32 {
        return @max(0.0, self.content_height - self.viewport_height);
    }

    pub fn clamp(self: *ScrollState) void {
        self.offset_y = std.math.clamp(self.offset_y, 0.0, self.maxOffsetY());
    }
};

pub const ScrollOptions = struct {
    wheel_scale: f32 = default_wheel_scale,
    corner_radius: f32 = 0,
    scrollbar_width: f32 = 6.0,
    scrollbar_inset: f32 = 4.0,
    min_thumb_height: f32 = 24.0,
    thumb_color: ?Color = null,
};

pub const ScrollInteraction = struct {
    offset_y: f32,
    max_offset_y: f32,
    offset_changed: bool,
    show_scrollbar: bool,
    hovered: bool,
    track_rect: Rect,
    thumb_rect: Rect,
    thumb_hot: bool,
    thumb_active: bool,
};

pub const ScrollScope = struct {
    viewport: Rect,
    interaction: ScrollInteraction,
    expected_clip_depth: usize,
    pushed_clip: bool,
    scrollbar_radius: f32,
    thumb_color: ?Color,
};

pub const TextOptions = struct {
    font_family: [:0]const u8 = "",
    font_size: ?f32 = null,
    style: FontStyle = .{},
    color: ?Color = null,
    h_align: Align = .left,
    v_align: Align = .center,
};

const ClipFrame = struct {
    clip_window: Rect = .{},
    offset_x: f32 = 0,
    offset_y: f32 = 0,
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
    scroll_dx: f32 = 0,
    scroll_dy: f32 = 0,
    scroll_consumed: bool = false,
    clip_stack: [max_clip_depth]ClipFrame = @splat(.{}),
    clip_depth: usize = 0,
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

    pub fn feedScroll(self: *Context, ev: *const EvScroll) void {
        self.scroll_dx += ev.dx;
        self.scroll_dy += ev.dy;
    }

    // ---- Frame lifecycle ----

    pub fn beginFrame(self: *Context) void {
        self.hit_len = 0;
        self.hot_id = 0;
        self.clip_depth = 0;
        self.scroll_consumed = false;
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
        self.scroll_dx = 0;
        self.scroll_dy = 0;
        self.scroll_consumed = false;
        self.clip_depth = 0;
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

    /// Register a local-space rect into `hit_buf` after translating to window space
    /// and intersecting with the active clip stack. Fully clipped-out rects consume 0 slots.
    pub fn addHitRegion(self: *Context, local_rect: Rect) void {
        if (local_rect.isEmpty()) return;
        const win_rect = self.clipToWindow(local_rect);
        if (win_rect.isEmpty()) return;
        if (self.hit_len >= self.hit_buf.len) return;
        self.hit_buf[self.hit_len] = win_rect;
        self.hit_len += 1;
    }

    // ---- Clip & coordinate offset stack ----

    /// Push a nested clip rectangle (in current local coordinates) and local->parent translation.
    /// `clip_window` is intersected with all ancestors; offsets accumulate to window space.
    /// Returns `false` when `max_clip_depth` is already reached (no frame pushed).
    pub fn pushClipOffset(self: *Context, clip_local: Rect, delta_x: f32, delta_y: f32) bool {
        if (self.clip_depth >= max_clip_depth) return false;
        const parent = self.currentClip();
        const raw_clip: Rect = .{
            .x = clip_local.x + parent.offset_x,
            .y = clip_local.y + parent.offset_y,
            .w = clip_local.w,
            .h = clip_local.h,
        };
        const clip_win = if (self.clip_depth > 0)
            raw_clip.intersect(parent.clip_window)
        else
            raw_clip;
        self.clip_stack[self.clip_depth] = .{
            .clip_window = clip_win,
            .offset_x = parent.offset_x + delta_x,
            .offset_y = parent.offset_y + delta_y,
        };
        self.clip_depth += 1;
        return true;
    }

    pub fn popClipOffset(self: *Context) void {
        if (self.clip_depth > 0) self.clip_depth -= 1;
    }

    pub fn localToWindow(self: *const Context, local_rect: Rect) Rect {
        if (self.clip_depth == 0) return local_rect;
        const top = self.clip_stack[self.clip_depth - 1];
        return .{
            .x = local_rect.x + top.offset_x,
            .y = local_rect.y + top.offset_y,
            .w = local_rect.w,
            .h = local_rect.h,
        };
    }

    pub fn mouseLocal(self: *const Context) Point {
        if (self.clip_depth == 0) return .{ .x = self.mouse_x, .y = self.mouse_y };
        const top = self.clip_stack[self.clip_depth - 1];
        return .{
            .x = self.mouse_x - top.offset_x,
            .y = self.mouse_y - top.offset_y,
        };
    }

    /// Clip- and scroll-aware pointer hit test for a local-space rectangle.
    pub fn pointerIn(self: *const Context, local_rect: Rect) bool {
        return self.clipToWindow(local_rect).contains(self.mouse_x, self.mouse_y);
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

    // ========================================================================
    // Headless UI interaction primitives (zero drawing, reusable everywhere)
    // ========================================================================

    /// Pure interaction primitive for custom-drawn buttons / toolbar items.
    /// Registers `rect` in `hitRegions`, sets `.pointer` cursor on hover/active,
    /// and returns `clicked = true` on left-button release while still hovering.
    pub fn buttonArea(self: *Context, key: []const u8, rect: Rect) Interaction {
        return self.buttonBehaviorWith(self.id(key), rect, .{});
    }

    pub fn buttonAreaWith(self: *Context, key: []const u8, rect: Rect, opts: AreaOptions) Interaction {
        return self.buttonBehaviorWith(self.id(key), rect, opts);
    }

    /// Headless boolean toggle / checkbox primitive.
    pub fn checkboxArea(
        self: *Context,
        key: []const u8,
        rect: Rect,
        checked: *bool,
        opts: AreaOptions,
    ) ToggleInteraction {
        const inter = self.buttonBehaviorWith(self.id(key), rect, opts);
        var changed = false;
        if (inter.clicked) {
            checked.* = !checked.*;
            changed = true;
            self.needs_redraw = true;
        }
        return .{
            .hot = inter.hot,
            .active = inter.active,
            .disabled = inter.disabled,
            .checked = checked.*,
            .changed = changed,
        };
    }

    /// Headless single-selection segmented control / radio group / tab bar primitive.
    pub fn segmentedArea(
        self: *Context,
        key: []const u8,
        item_rects: []const Rect,
        selected: *usize,
        opts: SegmentAreaOptions,
    ) SegmentInteraction {
        const group_id = self.id(key);
        if (item_rects.len == 0) {
            return .{ .selected = 0, .changed = false, .hot_index = null, .active_index = null };
        }

        for (item_rects) |r| self.addHitRegion(r);

        var hot_idx: ?usize = null;
        var active_idx: ?usize = null;
        var changed = false;

        if (!opts.disabled) {
            for (item_rects, 0..) |r, idx| {
                if (segmentDisabled(opts, idx)) continue;
                const seg_id = childId(group_id, idx);
                const hovered = self.pointerIn(r);
                if (hovered and (self.active_id == 0 or self.active_id == seg_id)) {
                    self.hot_id = seg_id;
                    hot_idx = idx;
                }
                if (self.active_id == 0 and self.hot_id == seg_id and self.mouse_pressed) {
                    self.active_id = seg_id;
                }
                const was_active = self.active_id == seg_id;
                if (was_active and self.mouse_released) {
                    if (hovered and selected.* != idx) {
                        selected.* = idx;
                        changed = true;
                        self.needs_redraw = true;
                    }
                    self.active_id = 0;
                }
                if (self.active_id == seg_id) active_idx = idx;
            }
            if (active_idx != null or (self.active_id == 0 and hot_idx != null)) {
                self.desired_cursor = .pointer;
            }
        }

        return .{
            .selected = selected.*,
            .changed = changed,
            .hot_index = hot_idx,
            .active_index = active_idx,
        };
    }

    /// Headless continuous range slider primitive (clip- and scroll-aware).
    pub fn sliderArea(
        self: *Context,
        key: []const u8,
        rect: Rect,
        track_x: f32,
        track_w: f32,
        value: *f32,
        min_val: f32,
        max_val: f32,
        opts: AreaOptions,
    ) SliderInteraction {
        const widget_id = self.id(key);
        self.addHitRegion(rect);

        const range = max_val - min_val;
        const safe_track_w = @max(1.0, track_w);

        if (opts.disabled) {
            const norm = if (range > 0) std.math.clamp((value.* - min_val) / range, 0.0, 1.0) else 0.0;
            return .{ .hot = false, .active = false, .disabled = true, .changed = false, .norm = norm };
        }

        const hovered = self.pointerIn(rect);
        if (hovered and (self.active_id == 0 or self.active_id == widget_id)) {
            self.hot_id = widget_id;
        }
        if (self.active_id == 0 and self.hot_id == widget_id and self.mouse_pressed) {
            self.active_id = widget_id;
        }

        var changed = false;
        if (self.active_id == widget_id) {
            self.desired_cursor = opts.cursor;
            if (range > 0) {
                const m = self.mouseLocal();
                const t = std.math.clamp((m.x - track_x) / safe_track_w, 0.0, 1.0);
                const next = std.math.clamp(min_val + t * range, min_val, max_val);
                if (next != value.*) {
                    value.* = next;
                    changed = true;
                    self.needs_redraw = true;
                }
            }
            if (self.mouse_released) self.active_id = 0;
        } else if (self.active_id == 0 and self.hot_id == widget_id) {
            self.desired_cursor = opts.cursor;
        }

        const norm = if (range > 0) std.math.clamp((value.* - min_val) / range, 0.0, 1.0) else 0.0;
        return .{
            .hot = self.hot_id == widget_id,
            .active = self.active_id == widget_id,
            .disabled = false,
            .changed = changed,
            .norm = norm,
        };
    }

    /// Headless scrollable viewport primitive.
    /// Syncs `state.viewport_height` / `state.content_height` before clamping, handles wheel
    /// scrolling immediately (0-frame lag; `dy > 0` scrolls toward top), scrollbar thumb dragging
    /// (captured even outside `viewport`), and track click jump.
    /// Wheel events are consumed in draw order by the first hovered scrollable that can move
    /// (when scroll areas are nested, the outermost hovered scroll area consumes the wheel).
    pub fn scrollArea(
        self: *Context,
        key: []const u8,
        viewport: Rect,
        content_height: f32,
        state: *ScrollState,
        opts: ScrollOptions,
    ) ScrollInteraction {
        const widget_id = self.id(key);
        const thumb_id = childId(widget_id, 0x5B01);

        state.viewport_height = @max(0.0, viewport.h);
        state.content_height = @max(0.0, content_height);
        const old_offset = state.offset_y;
        state.clamp();

        const max_off = state.maxOffsetY();
        self.addHitRegion(viewport);
        const hovered = self.pointerIn(viewport);

        const inset = @max(0.0, opts.scrollbar_inset);
        const sb_w = @max(2.0, opts.scrollbar_width);
        const min_thumb = @max(8.0, opts.min_thumb_height);
        const show_sb = max_off > 0.5 and
            viewport.w > sb_w + inset * 2.0 and
            viewport.h > min_thumb + inset * 2.0;

        const track_rect: Rect = if (show_sb) .{
            .x = viewport.x + viewport.w - inset - sb_w,
            .y = viewport.y + inset,
            .w = sb_w,
            .h = @max(0.0, viewport.h - inset * 2.0),
        } else .{};

        const thumb_h = if (show_sb)
            std.math.clamp(track_rect.h * (viewport.h / @max(viewport.h, content_height)), min_thumb, track_rect.h)
        else
            0.0;
        const thumb_travel = @max(0.0, track_rect.h - thumb_h);

        var thumb_rect: Rect = if (show_sb) .{
            .x = track_rect.x,
            .y = track_rect.y + (if (max_off > 0) (state.offset_y / max_off) * thumb_travel else 0.0),
            .w = track_rect.w,
            .h = thumb_h,
        } else .{};

        var thumb_hot = false;
        var thumb_active = false;

        if (show_sb) {
            const hit_w = @max(sb_w + inset * 2.0, 14.0);
            const hit_x = viewport.x + viewport.w - hit_w;
            const thumb_hit: Rect = .{ .x = hit_x, .y = thumb_rect.y, .w = hit_w, .h = thumb_rect.h };
            const track_hit: Rect = .{ .x = hit_x, .y = track_rect.y, .w = hit_w, .h = track_rect.h };

            const over_thumb = self.pointerIn(thumb_hit);
            const over_track = self.pointerIn(track_hit);

            if (self.active_id == 0 and self.mouse_pressed) {
                if (over_thumb) {
                    self.active_id = thumb_id;
                    state.dragging_thumb = true;
                    state.drag_start_mouse_y = self.mouse_y;
                    state.drag_start_offset_y = state.offset_y;
                } else if (over_track and thumb_travel > 0) {
                    const local_my = self.mouseLocal().y;
                    const desired_top = std.math.clamp(local_my - track_rect.y - thumb_h * 0.5, 0.0, thumb_travel);
                    state.offset_y = (desired_top / thumb_travel) * max_off;
                    self.active_id = thumb_id;
                    state.dragging_thumb = true;
                    state.drag_start_mouse_y = self.mouse_y;
                    state.drag_start_offset_y = state.offset_y;
                }
            }

            if (self.active_id == thumb_id) {
                thumb_active = true;
                self.desired_cursor = .pointer;
                if (thumb_travel > 0) {
                    const dy_px = self.mouse_y - state.drag_start_mouse_y;
                    state.offset_y = std.math.clamp(
                        state.drag_start_offset_y + (dy_px / thumb_travel) * max_off,
                        0.0,
                        max_off,
                    );
                }
                if (self.mouse_released) {
                    self.active_id = 0;
                    state.dragging_thumb = false;
                }
            } else if (self.active_id == 0 and (over_thumb or over_track)) {
                self.hot_id = thumb_id;
                thumb_hot = true;
                self.desired_cursor = .pointer;
            }
        } else if (self.active_id == thumb_id) {
            self.active_id = 0;
            state.dragging_thumb = false;
        }

        // Immediate wheel consumption (0-frame lag): dy > 0 scrolls toward top (offset_y decreases).
        if (hovered and !self.scroll_consumed and self.scroll_dy != 0 and max_off > 0.5) {
            const next_off = std.math.clamp(state.offset_y - self.scroll_dy * opts.wheel_scale, 0.0, max_off);
            if (next_off != state.offset_y) {
                state.offset_y = next_off;
                self.scroll_consumed = true;
            }
        }

        const offset_changed = state.offset_y != old_offset;
        if (offset_changed) {
            self.needs_redraw = true;
            if (show_sb) {
                thumb_rect.y = track_rect.y + (if (max_off > 0) (state.offset_y / max_off) * thumb_travel else 0.0);
            }
        }

        return .{
            .offset_y = state.offset_y,
            .max_offset_y = max_off,
            .offset_changed = offset_changed,
            .show_scrollbar = show_sb,
            .hovered = hovered,
            .track_rect = track_rect,
            .thumb_rect = thumb_rect,
            .thumb_hot = thumb_hot,
            .thumb_active = thumb_active,
        };
    }

    // ========================================================================
    // Scroll viewport helper & UTF-8 text truncation
    // ========================================================================

    /// Begin a clipped, translated scroll viewport.
    /// Content drawn before `endScroll` uses content-local coordinates starting at `(0, 0)`.
    /// Note: wheel consumption follows draw order (if nested, the outermost hovered scroll area consumes wheel input).
    pub fn beginScroll(
        self: *Context,
        g: *DrawContext,
        key: []const u8,
        viewport: Rect,
        content_height: f32,
        state: *ScrollState,
        opts: ScrollOptions,
    ) ScrollScope {
        const interaction = self.scrollArea(key, viewport, content_height, state, opts);
        g.save();
        if (opts.corner_radius > 0) {
            g.clipRoundRect(viewport.x, viewport.y, viewport.w, viewport.h, opts.corner_radius);
        } else {
            g.clipRect(viewport.x, viewport.y, viewport.w, viewport.h);
        }
        g.translate(viewport.x, viewport.y - state.offset_y);
        const pushed = self.pushClipOffset(viewport, viewport.x, viewport.y - state.offset_y);
        return .{
            .viewport = viewport,
            .interaction = interaction,
            .expected_clip_depth = self.clip_depth,
            .pushed_clip = pushed,
            .scrollbar_radius = opts.scrollbar_width * 0.5,
            .thumb_color = opts.thumb_color,
        };
    }

    /// End a scroll viewport, restoring clip/transform and drawing the overlay scrollbar thumb.
    pub fn endScroll(self: *Context, g: *DrawContext, scope: ScrollScope) void {
        std.debug.assert(self.clip_depth == scope.expected_clip_depth);
        if (scope.pushed_clip) self.popClipOffset();
        g.restore();

        const inter = scope.interaction;
        if (inter.show_scrollbar and !inter.thumb_rect.isEmpty()) {
            const base = scope.thumb_color orelse self.theme.text_muted;
            const alpha: f32 = if (inter.thumb_active)
                0.70
            else if (inter.thumb_hot or inter.hovered)
                0.48
            else
                0.28;
            g.fillColor(Color.rgba(base.r, base.g, base.b, base.a * alpha));
            g.fillRoundRect(
                inter.thumb_rect.x,
                inter.thumb_rect.y,
                inter.thumb_rect.w,
                inter.thumb_rect.h,
                scope.scrollbar_radius,
            );
        }
    }

    /// Draw single-line text clipped cleanly to `rect.w` with UTF-8-safe `"…"` ellipsis.
    /// Explicitly configures font on `g` before measuring and drawing.
    pub fn textTruncated(
        self: *const Context,
        g: *DrawContext,
        str: [:0]const u8,
        rect: Rect,
        opts: TextOptions,
    ) void {
        if (rect.isEmpty() or str.len == 0) return;

        const size = opts.font_size orelse self.theme.font_size;
        g.fontStyled(opts.font_family, size, opts.style);
        g.textColor(opts.color orelse self.theme.text);
        g.textAlign(opts.h_align, opts.v_align);

        const tx: f32 = switch (opts.h_align) {
            .right => rect.x + rect.w,
            .center => rect.x + rect.w * 0.5,
            else => rect.x,
        };
        const ty: f32 = switch (opts.v_align) {
            .bottom => rect.y + rect.h,
            .center => rect.y + rect.h * 0.5,
            else => rect.y,
        };

        const ellipsis = "\xe2\x80\xa6"; // U+2026 "…"
        var buf: [256]u8 = undefined;
        const max_payload: usize = buf.len - 1;
        const max_prefix: usize = max_payload - ellipsis.len;

        if (str.len <= max_payload and g.measureText(str).width <= rect.w) {
            g.text(str, tx, ty);
            return;
        }

        if (g.measureText(ellipsis).width > rect.w) return;

        const limit = @min(str.len, max_prefix);
        var boundaries: [253]u16 = undefined;
        boundaries[0] = 0;
        var b_len: usize = 1;

        var idx: usize = 0;
        while (idx < limit) {
            const seq_len = std.unicode.utf8ByteSequenceLength(str[idx]) catch 1;
            const next_idx = idx + seq_len;
            if (next_idx > limit) break;
            boundaries[b_len] = @intCast(next_idx);
            b_len += 1;
            idx = next_idx;
        }

        var lo: usize = 0;
        var hi: usize = b_len - 1;
        var best: usize = 0;
        while (lo <= hi) {
            const mid = lo + (hi - lo) / 2;
            const byte_len: usize = boundaries[mid];
            @memcpy(buf[0..byte_len], str[0..byte_len]);
            @memcpy(buf[byte_len .. byte_len + ellipsis.len], ellipsis);
            buf[byte_len + ellipsis.len] = 0;
            const cand: [:0]const u8 = buf[0 .. byte_len + ellipsis.len :0];
            if (g.measureText(cand).width <= rect.w) {
                best = mid;
                lo = mid + 1;
            } else {
                if (mid == 0) break;
                hi = mid - 1;
            }
        }

        const final_len: usize = boundaries[best];
        @memcpy(buf[0..final_len], str[0..final_len]);
        @memcpy(buf[final_len .. final_len + ellipsis.len], ellipsis);
        buf[final_len + ellipsis.len] = 0;
        g.text(buf[0 .. final_len + ellipsis.len :0], tx, ty);
    }

    // ========================================================================
    // Existing overlay micro-widgets
    // ========================================================================

    pub const IconButtonStyle = struct {
        selected: bool = false,
        disabled: bool = false,
        accent: ?Color = null,
        icon_color: ?Color = null,
        hover_bg: ?Color = null,
        selected_bg: ?Color = null,
        corner_radius: ?f32 = null,
    };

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
        const inter = self.checkboxArea(key, rect, state, .{});
        const on = inter.checked;
        const bg = if (on)
            self.theme.accent
        else if (inter.active)
            self.theme.bg_active
        else if (inter.hot)
            self.theme.bg_hot
        else
            self.theme.bg;

        const r = @min(self.theme.corner_radius, @min(rect.w, rect.h) * 0.5);
        g.fillColor(bg);
        g.fillRoundRect(rect.x, rect.y, rect.w, rect.h, r);
        g.strokeColor(if (on or inter.hot) self.theme.accent else self.theme.border);
        g.lineWidth(1.0);
        g.strokeRoundRect(rect.x, rect.y, rect.w, rect.h, r);

        if (label.len > 0) {
            g.font("", self.theme.font_size);
            g.textColor(if (on) self.theme.text else self.theme.text_muted);
            g.textAlign(.center, .center);
            g.text(label, rect.x + rect.w * 0.5, rect.y + rect.h * 0.5);
        }

        return inter.changed;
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
        const track_pad = @min(8.0, rect.w * 0.25);
        const track_x = rect.x + track_pad;
        const track_w = @max(1.0, rect.w - track_pad * 2.0);
        const inter = self.sliderArea(key, rect, track_x, track_w, value, min_val, max_val, .{});

        const cy = rect.y + rect.h * 0.5;
        const track_h: f32 = @min(6.0, @max(3.0, rect.h * 0.25));
        const track_y = cy - track_h * 0.5;

        g.fillColor(self.theme.bg_active);
        g.fillRoundRect(track_x, track_y, track_w, track_h, track_h * 0.5);
        g.strokeColor(self.theme.border);
        g.lineWidth(1.0);
        g.strokeRoundRect(track_x, track_y, track_w, track_h, track_h * 0.5);

        const fill_w = track_w * inter.norm;
        if (fill_w > 0.5) {
            g.fillColor(self.theme.accent);
            g.fillRoundRect(track_x, track_y, fill_w, track_h, track_h * 0.5);
        }

        const thumb_x = track_x + fill_w;
        const thumb_r = @min(7.0, @max(4.0, rect.h * 0.35));
        g.fillColor(self.theme.handle_fill);
        g.fillCircle(thumb_x, cy, thumb_r);
        g.strokeColor(if (inter.active or inter.hot) self.theme.accent else self.theme.border);
        g.lineWidth(1.5);
        g.strokeCircle(thumb_x, cy, thumb_r);

        return inter.changed;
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
            const px_pos = inner.x + @min(inner.w - 2.0, inner.w * pk);
            g.fillColor(if (pk >= 0.85) self.theme.meter_peak else self.theme.text);
            g.fillRect(px_pos, inner.y, 2.0, inner.h);
        }

        g.strokeColor(self.theme.border);
        g.lineWidth(1.0);
        g.strokeRoundRect(rect.x, rect.y, rect.w, rect.h, r);
    }

    /// Draw and interact with a hollow selection rectangle with 8 resize handles
    /// and 4 draggable perimeter border strips.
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

        const strips = [4]Rect{
            .{ .x = sel.x, .y = sel.y - border_half, .w = sel.w, .h = border_hit },
            .{ .x = sel.x, .y = sel.y + sel.h - border_half, .w = sel.w, .h = border_hit },
            .{ .x = sel.x - border_half, .y = sel.y, .w = border_hit, .h = sel.h },
            .{ .x = sel.x + sel.w - border_half, .y = sel.y, .w = border_hit, .h = sel.h },
        };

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

        var hovered: Handle = .none;
        for (handles) |hs| {
            if (self.pointerIn(hs.rect)) {
                hovered = hs.handle;
                break;
            }
        }
        if (hovered == .none) {
            for (strips) |s| {
                if (self.pointerIn(s)) {
                    hovered = .move;
                    break;
                }
            }
        }

        const local_m = self.mouseLocal();

        if (hovered != .none and (self.active_id == 0 or self.active_id == widget_id)) {
            self.hot_id = widget_id;
        }
        if (self.active_id == 0 and hovered != .none and self.mouse_pressed) {
            self.active_id = widget_id;
            self.active_handle = hovered;
            self.drag_origin_x = local_m.x;
            self.drag_origin_y = local_m.y;
            self.drag_start_rect = sel.*;
        }

        var result: ResizeResult = .{};
        if (self.active_id == widget_id and self.active_handle != .none) {
            const h = self.active_handle;
            const cursor = cursorForHandle(h);
            result.active_handle = h;
            result.cursor = cursor;
            self.desired_cursor = cursor;

            const dx = local_m.x - self.drag_origin_x;
            const dy = local_m.y - self.drag_origin_y;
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

        const final_strips = [4]Rect{
            .{ .x = sel.x, .y = sel.y - border_half, .w = sel.w, .h = border_hit },
            .{ .x = sel.x, .y = sel.y + sel.h - border_half, .w = sel.w, .h = border_hit },
            .{ .x = sel.x - border_half, .y = sel.y, .w = border_hit, .h = sel.h },
            .{ .x = sel.x + sel.w - border_half, .y = sel.y, .w = border_hit, .h = sel.h },
        };
        for (final_strips) |s| self.addHitRegion(s);

        g.strokeColor(self.theme.selection_border);
        g.lineWidth(2.0);
        g.strokeRect(sel.x, sel.y, sel.w, sel.h);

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

    fn currentClip(self: *const Context) ClipFrame {
        if (self.clip_depth == 0) return .{};
        return self.clip_stack[self.clip_depth - 1];
    }

    fn clipToWindow(self: *const Context, local_rect: Rect) Rect {
        const win_rect = self.localToWindow(local_rect);
        if (self.clip_depth == 0) return win_rect;
        return win_rect.intersect(self.clip_stack[self.clip_depth - 1].clip_window);
    }

    fn buttonBehaviorWith(self: *Context, widget_id: u32, rect: Rect, opts: AreaOptions) Interaction {
        self.addHitRegion(rect);
        if (opts.disabled) {
            return .{ .hot = false, .active = false, .clicked = false, .disabled = true };
        }

        const hovered = self.pointerIn(rect);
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
            self.desired_cursor = opts.cursor;
        }

        return .{
            .hot = is_hot,
            .active = is_active,
            .clicked = clicked,
            .disabled = false,
        };
    }

    fn childId(parent_id: u32, salt: usize) u32 {
        var h = parent_id ^ 0xA5;
        h *%= fnv_prime;
        h ^= @as(u32, @truncate(salt));
        h *%= fnv_prime;
        return if (h == 0) 1 else h;
    }

    fn segmentDisabled(opts: SegmentAreaOptions, idx: usize) bool {
        if (opts.disabled) return true;
        if (idx >= 64) return false;
        return (opts.disabled_mask & (@as(u64, 1) << @intCast(idx))) != 0;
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

    ui.popId();
    ui.popId();
    try std.testing.expectEqual(@as(usize, 0), ui.id_depth);

    for (0..max_id_depth + 4) |_| ui.pushId("x");
    try std.testing.expectEqual(max_id_depth, ui.id_depth);
}

test "Context addHitRegion bounds safety, overflow saturation, and clip intersection" {
    var ui = Context.init();
    ui.beginFrame();
    ui.addHitRegion(.{ .x = 0, .y = 0, .w = 0, .h = 10 });
    try std.testing.expectEqual(@as(usize, 0), ui.hitRegions().len);

    // Clipped partial intersection & fully clipped-out skip
    try std.testing.expect(ui.pushClipOffset(.{ .x = 20, .y = 20, .w = 100, .h = 100 }, 20, 10));
    ui.addHitRegion(.{ .x = 0, .y = 0, .w = 50, .h = 30 });
    ui.addHitRegion(.{ .x = 0, .y = 200, .w = 50, .h = 30 });
    try std.testing.expectEqual(@as(usize, 1), ui.hitRegions().len);
    try std.testing.expectEqual(Rect{ .x = 20, .y = 20, .w = 50, .h = 20 }, ui.hitRegions()[0]);
    ui.popClipOffset();
    ui.popClipOffset();

    // Overflow boundary at max_hit_regions = 256
    ui.beginFrame();
    for (0..max_hit_regions + 25) |i| {
        ui.addHitRegion(.{ .x = @floatFromInt(i), .y = 0, .w = 10, .h = 10 });
    }
    try std.testing.expectEqual(max_hit_regions, ui.hitRegions().len);
    try std.testing.expectEqual(@as(f32, 0), ui.hitRegions()[0].x);
    try std.testing.expectEqual(@as(f32, @floatFromInt(max_hit_regions - 1)), ui.hitRegions()[max_hit_regions - 1].x);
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

    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(usize, 15), h.last_frame.hit_regions.len);
    try std.testing.expectEqual(CursorShape.arrow, h.last_frame.cursor);

    h.ui.feedMouseDown(&.{ .button = .left, .x = 30, .y = 20 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 0), h.btn_clicks);
    try std.testing.expectEqual(CursorShape.pointer, h.last_frame.cursor);

    h.ui.feedMouseUp(&.{ .button = .left, .x = 35, .y = 25 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), h.btn_clicks);

    h.ui.feedMouseDown(&.{ .button = .left, .x = 30, .y = 20 });
    headless.pumpDraw(win.os_win);
    h.ui.feedMouseUp(&.{ .button = .left, .x = 500, .y = 500 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), h.btn_clicks);

    h.ui.feedMouseDown(&.{ .button = .left, .x = 120, .y = 20 });
    headless.pumpDraw(win.os_win);
    h.ui.feedMouseUp(&.{ .button = .left, .x = 120, .y = 20 });
    headless.pumpDraw(win.os_win);
    try std.testing.expect(h.toggle_state);
    try std.testing.expectEqual(@as(u32, 1), h.toggle_changes);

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

    h.ui.feedMouseDown(&.{ .button = .left, .x = 300, .y = 250 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(CursorShape.resize_nwse, h.last_frame.cursor);
    h.ui.feedMouseDrag(&.{ .button = .left, .x = 120, .y = 120 });
    headless.pumpDraw(win.os_win);
    try std.testing.expect(h.last_resize.changed);
    try std.testing.expectEqual(@as(f32, 100.0), h.sel.w);
    try std.testing.expectEqual(@as(f32, 80.0), h.sel.h);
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

    h.ui.feedMouseDown(&.{ .button = .left, .x = 76, .y = 26 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(CursorShape.pointer, h.last_frame.cursor);
    h.ui.feedMouseUp(&.{ .button = .left, .x = 76, .y = 26 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), h.icon_clicks);
    try std.testing.expect(h.selected);

    h.ui.feedMouseMove(&.{ .button = .none, .x = 250, .y = 100 });
    headless.pumpDraw(win.os_win);
    h.ui.feedMouseDown(&.{ .button = .left, .x = 116, .y = 26 });
    headless.pumpDraw(win.os_win);
    h.ui.feedMouseUp(&.{ .button = .left, .x = 116, .y = 26 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 0), h.disabled_clicks);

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

    headless.pumpDraw(win.os_win);
    try std.testing.expect(!h.last_res.needs_redraw);
    try std.testing.expect(headless.pendingRedrawRect(win.os_win) == null);

    h.ui.feedMouseMove(&.{ .button = .none, .x = 40, .y = 35 });
    headless.pumpDraw(win.os_win);
    try std.testing.expect(h.last_res.needs_redraw);
    try std.testing.expect(headless.pendingRedrawRect(win.os_win) != null);

    headless.pumpDraw(win.os_win);
    try std.testing.expect(!h.last_res.needs_redraw);
    try std.testing.expect(headless.pendingRedrawRect(win.os_win) == null);

    h.ui.feedMouseDown(&.{ .button = .left, .x = 40, .y = 35 });
    headless.pumpDraw(win.os_win);
    try std.testing.expect(h.last_res.needs_redraw);

    h.ui.feedMouseUp(&.{ .button = .left, .x = 40, .y = 35 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), h.clicks);
    try std.testing.expect(h.last_res.needs_redraw);
    try std.testing.expect(headless.pendingRedrawRect(win.os_win) != null);

    headless.pumpDraw(win.os_win);
    try std.testing.expect(!h.last_res.needs_redraw);
    try std.testing.expect(headless.pendingRedrawRect(win.os_win) == null);
}
