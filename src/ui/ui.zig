//! Zero-allocation immediate-mode UI layer for skim:
//! - Layout engine (`skim.ui.layout`)
//! - Headless interaction primitives (`buttonArea`, `buttonAreaWith`, `checkboxArea`,
//!   `segmentedArea`, `sliderArea`, `scrollArea`)
//! - Styled desktop & overlay widgets (`card`, `divider`, `badge`, `button`, `buttonStyled`,
//!   `iconButton`, `toggle`, `checkbox`, `segmentedControl`, `slider`, `meter`,
//!   `beginScroll`/`endScroll`, `resizeHandles`, `textTruncated`)
//!
//! Usage inside a window handler:
//! - Forward input events to `feedMouse*`, `feedScroll`, `feedKeyDown`.
//! - Inside `onDraw(self, win, g)`:
//!   1. `ui.beginFrame()`
//!   2. Call layout + headless/styled widgets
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
const Key = types.Key;
const Modifiers = types.Modifiers;
const EvMouse = events.EvMouse;
const EvKey = events.EvKey;
const EvScroll = events.EvScroll;

pub const max_id_depth: usize = 16;
pub const max_hit_regions: usize = 256;
pub const max_clip_depth: usize = 8;
pub const max_focusables: usize = 128;
pub const max_key_queue: usize = 8;
pub const max_scroll_candidates: usize = 16;

/// Platform default wheel scaling (points per scroll delta unit):
/// macOS reports points via `NSEvent.scrollingDeltaY`; Windows/headless report notch deltas (±1).
pub const default_wheel_scale: f32 = if (!platform.is_headless and builtin.target.os.tag == .macos) 1.0 else 36.0;

pub const IconDrawFn = *const fn (*DrawContext, Rect, Color) void;

pub const Theme = struct {
    // Existing overlay defaults (preserved identically for backwards compatibility; Theme.dark() == Theme{})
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

    // Desktop semantic surface & status tokens
    window_bg: Color = Color.hex(0x161922),
    surface: Color = Color.hex(0x1F2430),
    surface_hot: Color = Color.hex(0x282E3D),
    surface_active: Color = Color.hex(0x1A1F2B),
    surface_subtle: Color = Color.hex(0x262B38),
    surface_shadow: Color = Color.rgba(0.0, 0.0, 0.0, 0.35),
    accent_hot: Color = Color.hex(0x3B82F6),
    accent_active: Color = Color.hex(0x1D63D6),
    accent_text: Color = Color.hex(0xFFFFFF),
    accent_subtle: Color = Color.rgba(0.24, 0.54, 0.96, 0.18),
    success: Color = Color.hex(0x22C55E),
    success_bg: Color = Color.rgba(0.13, 0.77, 0.37, 0.16),
    divider: Color = Color.rgba(1.0, 1.0, 1.0, 0.09),
    focus_ring: Color = Color.rgba(0.35, 0.65, 1.0, 0.55),
    footer_bg: Color = Color.hex(0x1A1E29),
    scrollbar: Color = Color.rgba(1.0, 1.0, 1.0, 0.22),
    scrollbar_hot: Color = Color.rgba(1.0, 1.0, 1.0, 0.38),
    scrollbar_active: Color = Color.rgba(1.0, 1.0, 1.0, 0.55),

    pub fn dark() Theme {
        return .{};
    }

    pub fn light() Theme {
        return .{
            .bg = Color.hex(0xFFFFFF),
            .bg_hot = Color.hex(0xF3F4F6),
            .bg_active = Color.hex(0xE5E7EB),
            .accent = Color.hex(0x2B7FFF),
            .text = Color.hex(0x181C24),
            .text_muted = Color.hex(0x6B7280),
            .border = Color.rgba(0.0, 0.0, 0.0, 0.11),
            .meter_ok = Color.hex(0x1D9A52),
            .meter_warn = Color.hex(0xE59312),
            .meter_peak = Color.hex(0xDC2626),
            .selection_border = Color.hex(0x2B7FFF),
            .handle_fill = Color.hex(0xFFFFFF),
            .font_size = 13.0,
            .corner_radius = 8.0,

            .window_bg = Color.hex(0xF5F6F8),
            .surface = Color.hex(0xFFFFFF),
            .surface_hot = Color.hex(0xF3F4F6),
            .surface_active = Color.hex(0xE5E7EB),
            .surface_subtle = Color.hex(0xEAECEF),
            .surface_shadow = Color.rgba(0.0, 0.0, 0.0, 0.08),
            .accent_hot = Color.hex(0x1E70F0),
            .accent_active = Color.hex(0x165ED6),
            .accent_text = Color.hex(0xFFFFFF),
            .accent_subtle = Color.hex(0xEAF2FF),
            .success = Color.hex(0x1D9A52),
            .success_bg = Color.hex(0xE6F6EC),
            .divider = Color.rgba(0.0, 0.0, 0.0, 0.07),
            .focus_ring = Color.rgba(0.17, 0.50, 1.0, 0.45),
            .footer_bg = Color.hex(0xFAFBFC),
            .scrollbar = Color.rgba(0.0, 0.0, 0.0, 0.18),
            .scrollbar_hot = Color.rgba(0.0, 0.0, 0.0, 0.34),
            .scrollbar_active = Color.rgba(0.0, 0.0, 0.0, 0.52),
        };
    }

    pub fn forMode(is_dark: bool) Theme {
        return if (is_dark) dark() else light();
    }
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

pub const KeyPress = struct {
    key: Key,
    modifiers: Modifiers = .{},
};

pub const AreaOptions = struct {
    disabled: bool = false,
    focusable: bool = true,
    cursor: CursorShape = .pointer,
};

pub const Interaction = struct {
    hot: bool,
    active: bool,
    clicked: bool,
    focused: bool = false,
    disabled: bool = false,
};

pub const ToggleInteraction = struct {
    hot: bool,
    active: bool,
    focused: bool,
    disabled: bool,
    checked: bool,
    changed: bool,
};

pub const SegmentAreaOptions = struct {
    disabled: bool = false,
    disabled_mask: u64 = 0,
    focusable: bool = true,
    orientation: layout.Axis = .horizontal,
};

pub const SegmentInteraction = struct {
    selected: usize,
    changed: bool,
    hot_index: ?usize,
    active_index: ?usize,
    focused: bool,
};

pub const SliderAreaOptions = struct {
    disabled: bool = false,
    focusable: bool = true,
    step: f32 = 0, // 0 => 5% of range
};

pub const SliderInteraction = struct {
    hot: bool,
    active: bool,
    focused: bool,
    disabled: bool,
    changed: bool,
    norm: f32,
};

pub const ScrollState = struct {
    offset_y: f32 = 0,
    prev_offset_y: f32 = 0,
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
};

pub const CardStyle = struct {
    fill: ?Color = null,
    border: ?Color = null,
    corner_radius: f32 = 12.0,
    border_width: f32 = 1.0,
    shadow: bool = true,
    shadow_blur: f32 = 12.0,
    shadow_offset_y: f32 = 2.0,
    shadow_color: ?Color = null,
};

pub const BadgeStyle = struct {
    bg: ?Color = null,
    text_color: ?Color = null,
    dot_color: ?Color = null,
    font_family: [:0]const u8 = "",
    font_size: f32 = 12.5,
    bold: bool = true,
    pad_x: f32 = 12.0,
    height: f32 = 28.0,
    dot_radius: f32 = 3.5,
    dot_gap: f32 = 7.0,
};

pub const ButtonVariant = enum {
    primary,
    secondary,
    ghost,
};

pub const ButtonStyle = struct {
    variant: ButtonVariant = .secondary,
    disabled: bool = false,
    focusable: bool = true,
    font_family: [:0]const u8 = "",
    font_size: ?f32 = null,
    bold: bool = true,
    corner_radius: f32 = 9.0,
    shadow: bool = false,
    shadow_blur: f32 = 12.0,
    shadow_offset_y: f32 = 3.0,
    shadow_color: ?Color = null,
    leading_icon: ?IconDrawFn = null,
    trailing_icon: ?IconDrawFn = null,
    icon_size: f32 = 15.0,
    icon_gap: f32 = 7.0,
};

pub const CheckboxStyle = struct {
    disabled: bool = false,
    focusable: bool = true,
    box_size: f32 = 16.0,
    corner_radius: f32 = 4.0,
    gap: f32 = 8.0,
    font_family: [:0]const u8 = "",
    font_size: ?f32 = null,
    text_color: ?Color = null,
};

pub const SegmentItem = struct {
    label: [:0]const u8,
    dot_color: ?Color = null,
    disabled: bool = false,
};

pub const SegmentedStyle = struct {
    disabled: bool = false,
    focusable: bool = true,
    font_family: [:0]const u8 = "",
    font_size: f32 = 12.5,
    height: f32 = 32.0,
    pad: f32 = 3.0,
    item_pad_x: f32 = 12.0,
    dot_radius: f32 = 3.0,
    dot_gap: f32 = 6.0,
    corner_radius: f32 = 9.0,
    equal_width: bool = false,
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

const ScrollCandidate = struct {
    state: *ScrollState,
    wheel_scale: f32,
};

pub const Context = struct {
    hot_id: u32 = 0,
    active_id: u32 = 0,
    focus_id: u32 = 0,
    prev_hot_id: u32 = 0,
    prev_active_id: u32 = 0,
    prev_focus_id: u32 = 0,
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
    scroll_candidates: [max_scroll_candidates]ScrollCandidate = undefined,
    scroll_candidate_len: usize = 0,
    key_queue: [max_key_queue]KeyPress = undefined,
    key_len: usize = 0,
    focus_list: [max_focusables]u32 = @splat(0),
    focus_len: usize = 0,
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

    pub fn initWithTheme(theme: Theme) Context {
        return .{ .theme = theme };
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

    /// Enqueue a key press for keyboard focus navigation and widget activation.
    /// Callers using inline text editing (`Window.beginTextEdit` / `beginIme`)
    /// should skip forwarding keys to `Context` while an editor is active.
    pub fn feedKeyDown(self: *Context, ev: *const EvKey) void {
        if (ev.key == .undefined) return;
        const kp: KeyPress = .{ .key = ev.key, .modifiers = ev.modifiers };
        if (self.key_len < max_key_queue) {
            self.key_queue[self.key_len] = kp;
            self.key_len += 1;
        } else {
            // Keep the most recent max_key_queue keystrokes.
            for (0..max_key_queue - 1) |i| {
                self.key_queue[i] = self.key_queue[i + 1];
            }
            self.key_queue[max_key_queue - 1] = kp;
        }
    }

    pub fn clearFocus(self: *Context) void {
        if (self.focus_id != 0) {
            self.focus_id = 0;
            self.needs_redraw = true;
        }
    }

    pub fn hasFocus(self: *const Context, widget_id: u32) bool {
        return widget_id != 0 and self.focus_id == widget_id;
    }

    pub fn hasAnyFocus(self: *const Context) bool {
        return self.focus_id != 0;
    }

    // ---- Frame lifecycle ----

    pub fn beginFrame(self: *Context) void {
        self.hit_len = 0;
        self.hot_id = 0;
        self.focus_len = 0;
        self.clip_depth = 0;
        self.scroll_candidate_len = 0;
        self.desired_cursor = .arrow;
        self.needs_redraw = false;
    }

    pub fn requestRedraw(self: *Context) void {
        self.needs_redraw = true;
    }

    pub fn endFrame(self: *Context) FrameResult {
        // Phase 2 focus resolution against complete current-frame focus_list:
        // 1. Stale focus policy: immediately clear focus if focused widget was not rendered/enabled.
        if (self.focus_id != 0 and !self.focusListContains(self.focus_id)) {
            self.focus_id = 0;
        }

        // 2. Discard pre-navigation action keys (already offered to focus_id during frame),
        //    then process leading Tab / Shift+Tab / Escape keys in arrival order.
        const pre_nav = self.preNavKeyCount();
        var i = pre_nav;
        while (i < self.key_len) {
            const kp = self.key_queue[i];
            if (kp.key == .tab) {
                self.advanceFocus(kp.modifiers.shift);
                i += 1;
            } else if (kp.key == .escape) {
                self.focus_id = 0;
                i += 1;
            } else {
                break;
            }
        }

        // 3. Preserve trailing action keys after a Tab so they run on the newly focused widget
        //    in the automatic follow-up frame (e.g. [Tab, Space] burst).
        if (i < self.key_len and self.focus_id != 0) {
            const rem = self.key_len - i;
            for (0..rem) |k| {
                self.key_queue[k] = self.key_queue[i + k];
            }
            self.key_len = rem;
            self.needs_redraw = true;
        } else {
            self.key_len = 0;
        }

        // Resolve pending scroll wheel innermost -> outermost, handing off across clamp boundaries.
        if (self.scroll_dy != 0 and self.scroll_candidate_len > 0) {
            var ci: usize = self.scroll_candidate_len;
            while (ci > 0) {
                ci -= 1;
                const cand = self.scroll_candidates[ci];
                const max_off = cand.state.maxOffsetY();
                if (max_off <= 0.5) continue;
                const next_off = std.math.clamp(
                    cand.state.offset_y - self.scroll_dy * cand.wheel_scale,
                    0.0,
                    max_off,
                );
                if (next_off != cand.state.offset_y) {
                    cand.state.offset_y = next_off;
                    self.needs_redraw = true;
                    break;
                }
            }
        }
        self.scroll_candidate_len = 0;

        const next_active = if (self.mouse_down) self.active_id else 0;
        if (self.hot_id != self.prev_hot_id or
            next_active != self.prev_active_id or
            self.focus_id != self.prev_focus_id)
        {
            self.needs_redraw = true;
        }
        self.prev_hot_id = self.hot_id;
        self.prev_active_id = next_active;
        self.prev_focus_id = self.focus_id;

        self.mouse_pressed = false;
        self.mouse_released = false;
        self.scroll_dx = 0;
        self.scroll_dy = 0;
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
    /// follow-up redraw (only when hover/active/focus/widget state changed).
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
        const visible = self.clipToWindow(local_rect);
        return visible.contains(self.mouse_x, self.mouse_y);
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
    /// supports keyboard `Enter`/`Space` when focused, and returns `clicked = true`
    /// on left-button release while still hovering.
    pub fn buttonArea(self: *Context, key: []const u8, rect: Rect) Interaction {
        return self.buttonBehaviorWith(self.id(key), rect, .{});
    }

    pub fn buttonAreaWith(self: *Context, key: []const u8, rect: Rect, opts: AreaOptions) Interaction {
        return self.buttonBehaviorWith(self.id(key), rect, opts);
    }

    /// Headless boolean toggle / checkbox primitive.
    /// Flips `checked.*` on pointer click or focused `Space`/`Enter`.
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
            .focused = inter.focused,
            .disabled = inter.disabled,
            .checked = checked.*,
            .changed = changed,
        };
    }

    /// Headless single-selection segmented control / radio group / tab bar primitive.
    /// Single Tab-stop for the group; Left/Right (or Up/Down) skips disabled segments
    /// and clamps at ends; Home/End jumps to first/last enabled segment.
    pub fn segmentedArea(
        self: *Context,
        key: []const u8,
        item_rects: []const Rect,
        selected: *usize,
        opts: SegmentAreaOptions,
    ) SegmentInteraction {
        const group_id = self.id(key);
        const n = item_rects.len;
        if (n == 0) {
            return .{
                .selected = 0,
                .changed = false,
                .hot_index = null,
                .active_index = null,
                .focused = false,
            };
        }

        // Register visible hit regions per segment (each clipped; off-screen skipped).
        for (item_rects) |r| self.addHitRegion(r);

        var any_enabled = false;
        var any_visible = false;
        if (!opts.disabled) {
            for (item_rects, 0..) |r, idx| {
                if (!segmentDisabled(opts, idx)) {
                    any_enabled = true;
                    if (!self.clipToWindow(r).isEmpty()) any_visible = true;
                }
            }
        }
        const effective_disabled = opts.disabled or !any_enabled;
        if (!effective_disabled and opts.focusable and any_visible) {
            self.registerFocusable(group_id);
        }

        const is_focused = !effective_disabled and any_visible and self.focus_id == group_id;
        var hot_idx: ?usize = null;
        var active_idx: ?usize = null;
        var changed = false;

        if (!effective_disabled) {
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
                    if (opts.focusable) self.focus_id = group_id;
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
                if (self.active_id == seg_id) {
                    active_idx = idx;
                }
            }

            if (active_idx != null or (self.active_id == 0 and hot_idx != null)) {
                self.desired_cursor = .pointer;
            }

            // Keyboard roving navigation (processes bursts like [Right, Right] in order).
            if (is_focused) {
                const pre_nav = self.preNavKeyCount();
                const prev_key: Key = if (opts.orientation == .horizontal) .left else .up;
                const next_key: Key = if (opts.orientation == .horizontal) .right else .down;
                for (self.key_queue[0..pre_nav]) |kp| {
                    var target: ?usize = null;
                    if (kp.key == prev_key) {
                        target = findAdjacentEnabled(n, selected.*, -1, opts);
                    } else if (kp.key == next_key) {
                        target = findAdjacentEnabled(n, selected.*, 1, opts);
                    } else if (kp.key == .home) {
                        target = findFirstEnabled(n, opts);
                    } else if (kp.key == .end) {
                        target = findLastEnabled(n, opts);
                    }
                    if (target) |t| {
                        if (t != selected.*) {
                            selected.* = t;
                            changed = true;
                            self.needs_redraw = true;
                        }
                    }
                }
            }
        }

        return .{
            .selected = selected.*,
            .changed = changed,
            .hot_index = hot_idx,
            .active_index = active_idx,
            .focused = !effective_disabled and self.focus_id == group_id,
        };
    }

    /// Headless continuous range slider primitive.
    /// Handles clip-aware pointer drag/click scrubbing and focused keyboard stepping.
    pub fn sliderArea(
        self: *Context,
        key: []const u8,
        rect: Rect,
        track_x: f32,
        track_w: f32,
        value: *f32,
        min_val: f32,
        max_val: f32,
        opts: SliderAreaOptions,
    ) SliderInteraction {
        const widget_id = self.id(key);
        self.addHitRegion(rect);

        const range = max_val - min_val;
        const safe_track_w = @max(1.0, track_w);

        if (opts.disabled) {
            const norm = if (range > 0) std.math.clamp((value.* - min_val) / range, 0.0, 1.0) else 0.0;
            return .{
                .hot = false,
                .active = false,
                .focused = false,
                .disabled = true,
                .changed = false,
                .norm = norm,
            };
        }

        const visible = !self.clipToWindow(rect).isEmpty();
        if (opts.focusable and visible) {
            self.registerFocusable(widget_id);
        }

        const hovered = self.pointerIn(rect);
        if (hovered and (self.active_id == 0 or self.active_id == widget_id)) {
            self.hot_id = widget_id;
        }
        if (self.active_id == 0 and self.hot_id == widget_id and self.mouse_pressed) {
            self.active_id = widget_id;
            if (opts.focusable) self.focus_id = widget_id;
        }

        var changed = false;
        if (self.active_id == widget_id) {
            self.desired_cursor = .pointer;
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
            if (self.mouse_released) {
                self.active_id = 0;
            }
        } else if (self.active_id == 0 and self.hot_id == widget_id) {
            self.desired_cursor = .pointer;
        }

        // Keyboard stepping when focused and visible.
        if (visible and self.focus_id == widget_id and range > 0) {
            const step = if (opts.step > 0) opts.step else range * 0.05;
            const pre_nav = self.preNavKeyCount();
            for (self.key_queue[0..pre_nav]) |kp| {
                const next: ?f32 = switch (kp.key) {
                    .left, .down => std.math.clamp(value.* - step, min_val, max_val),
                    .right, .up => std.math.clamp(value.* + step, min_val, max_val),
                    .home => min_val,
                    .end => max_val,
                    else => null,
                };
                if (next) |v| {
                    if (v != value.*) {
                        value.* = v;
                        changed = true;
                        self.needs_redraw = true;
                    }
                }
            }
        }

        const norm = if (range > 0) std.math.clamp((value.* - min_val) / range, 0.0, 1.0) else 0.0;
        return .{
            .hot = self.hot_id == widget_id,
            .active = self.active_id == widget_id,
            .focused = self.focus_id == widget_id,
            .disabled = false,
            .changed = changed,
            .norm = norm,
        };
    }

    /// Headless scrollable viewport primitive.
    /// Writes `state.viewport_height` and `state.content_height` before clamping,
    /// handles wheel scrolling (innermost-wins, dy > 0 scrolls toward top),
    /// scrollbar thumb dragging (captured across pointer leaving viewport), and track clicks.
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

        // Always sync dimensions before clamping so externally initialized ScrollState stays valid.
        state.viewport_height = @max(0.0, viewport.h);
        state.content_height = @max(0.0, content_height);
        const before_area = state.offset_y;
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

        // Defer wheel resolution to endFrame() so nested viewports resolve innermost -> outermost
        // on the very first frame and hand off cleanly across clamp boundaries.
        if (hovered and self.scroll_dy != 0 and max_off > 0.5 and self.scroll_candidate_len < max_scroll_candidates) {
            self.scroll_candidates[self.scroll_candidate_len] = .{
                .state = state,
                .wheel_scale = opts.wheel_scale,
            };
            self.scroll_candidate_len += 1;
        }

        const mutated_now = state.offset_y != before_area;
        const offset_changed = state.offset_y != state.prev_offset_y;
        state.prev_offset_y = state.offset_y;
        if (mutated_now) {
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
    // Styled Widgets (overlay & desktop)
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

        if (interaction.focused) {
            self.drawFocusRing(g, rect, radius);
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
        g.strokeColor(if (state.hot or state.active or state.focused) self.theme.accent else self.theme.border);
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

    /// Styled desktop button supporting `.primary`, `.secondary`, `.ghost` variants,
    /// optional leading/trailing vector icon callbacks, soft drop shadow, and focus ring.
    pub fn buttonStyled(
        self: *Context,
        g: *DrawContext,
        key: []const u8,
        rect: Rect,
        label: [:0]const u8,
        opts: ButtonStyle,
    ) bool {
        const inter = self.buttonAreaWith(key, rect, .{
            .disabled = opts.disabled,
            .focusable = opts.focusable,
        });
        const r = @min(opts.corner_radius, @min(rect.w, rect.h) * 0.5);
        const font_size = opts.font_size orelse self.theme.font_size;

        if (opts.shadow and !opts.disabled and opts.variant != .ghost) {
            const sc = opts.shadow_color orelse switch (opts.variant) {
                .primary => Color.rgba(self.theme.accent.r, self.theme.accent.g, self.theme.accent.b, 0.36),
                else => self.theme.surface_shadow,
            };
            g.shadowRoundRect(rect, r, opts.shadow_blur, 0, opts.shadow_offset_y, sc);
        }

        const fill_col: ?Color = switch (opts.variant) {
            .primary => if (opts.disabled)
                Color.rgba(self.theme.accent.r, self.theme.accent.g, self.theme.accent.b, 0.45)
            else if (inter.active)
                self.theme.accent_active
            else if (inter.hot)
                self.theme.accent_hot
            else
                self.theme.accent,
            .secondary => if (opts.disabled)
                self.theme.surface_subtle
            else if (inter.active)
                self.theme.surface_active
            else if (inter.hot)
                self.theme.surface_hot
            else
                self.theme.surface,
            .ghost => if (opts.disabled)
                null
            else if (inter.active)
                self.theme.surface_active
            else if (inter.hot)
                self.theme.surface_hot
            else
                null,
        };

        if (fill_col) |bg| {
            g.fillColor(bg);
            g.fillRoundRect(rect.x, rect.y, rect.w, rect.h, r);
        }

        if (opts.variant == .secondary) {
            g.strokeColor(if (inter.hot or inter.active) self.theme.border else self.theme.border);
            g.lineWidth(1.0);
            g.strokeRoundRect(rect.x, rect.y, rect.w, rect.h, r);
        }

        if (inter.focused) {
            self.drawFocusRing(g, rect, r);
        }

        const fg: Color = switch (opts.variant) {
            .primary => if (opts.disabled)
                Color.rgba(self.theme.accent_text.r, self.theme.accent_text.g, self.theme.accent_text.b, 0.7)
            else
                self.theme.accent_text,
            .secondary, .ghost => if (opts.disabled)
                Color.rgba(self.theme.text_muted.r, self.theme.text_muted.g, self.theme.text_muted.b, 0.6)
            else
                self.theme.text,
        };

        g.fontStyled(opts.font_family, font_size, .{ .bold = opts.bold });
        const text_w: f32 = if (label.len > 0) g.measureText(label).width else 0;
        const has_lead = opts.leading_icon != null;
        const has_trail = opts.trailing_icon != null;
        const ic = opts.icon_size;
        const total_w = text_w +
            (if (has_lead) ic + (if (text_w > 0) opts.icon_gap else 0.0) else 0.0) +
            (if (has_trail) ic + (if (text_w > 0 or has_lead) opts.icon_gap else 0.0) else 0.0);

        var cx = rect.x + (rect.w - total_w) * 0.5;
        const cy = rect.y + rect.h * 0.5;

        if (opts.leading_icon) |draw_fn| {
            draw_fn(g, .{ .x = cx, .y = cy - ic * 0.5, .w = ic, .h = ic }, fg);
            cx += ic + (if (text_w > 0) opts.icon_gap else 0.0);
        }
        if (label.len > 0) {
            g.fontStyled(opts.font_family, font_size, .{ .bold = opts.bold });
            g.textColor(fg);
            g.textAlign(.left, .center);
            g.text(label, cx, cy);
            cx += text_w + (if (has_trail) opts.icon_gap else 0.0);
        }
        if (opts.trailing_icon) |draw_fn| {
            draw_fn(g, .{ .x = cx, .y = cy - ic * 0.5, .w = ic, .h = ic }, fg);
        }

        return inter.clicked;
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
        g.strokeColor(if (on or inter.hot or inter.focused) self.theme.accent else self.theme.border);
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

    /// Measure intrinsic size of a `checkbox` (explicitly configures font before measuring).
    pub fn measureCheckbox(self: *const Context, g: *DrawContext, label: [:0]const u8, opts: CheckboxStyle) Size {
        const font_size = opts.font_size orelse self.theme.font_size;
        g.fontStyled(opts.font_family, font_size, .{});
        const tm = if (label.len > 0) g.measureText(label) else types.TextMetrics{};
        const w = opts.box_size + (if (label.len > 0) opts.gap + tm.width else 0.0);
        const h = @max(opts.box_size, tm.height + 4.0);
        return .{ .width = w, .height = h };
    }

    /// Desktop checkbox widget (`[✓] Label`) built on `checkboxArea`.
    pub fn checkbox(
        self: *Context,
        g: *DrawContext,
        key: []const u8,
        rect: Rect,
        label: [:0]const u8,
        checked: *bool,
        opts: CheckboxStyle,
    ) bool {
        const inter = self.checkboxArea(key, rect, checked, .{
            .disabled = opts.disabled,
            .focusable = opts.focusable,
        });

        const box_sz = @min(opts.box_size, @min(rect.w, rect.h));
        const box_rect: Rect = .{
            .x = rect.x,
            .y = rect.y + (rect.h - box_sz) * 0.5,
            .w = box_sz,
            .h = box_sz,
        };
        const r = @min(opts.corner_radius, box_sz * 0.5);

        if (inter.checked) {
            const fill = if (opts.disabled)
                Color.rgba(self.theme.accent.r, self.theme.accent.g, self.theme.accent.b, 0.45)
            else if (inter.active)
                self.theme.accent_active
            else if (inter.hot)
                self.theme.accent_hot
            else
                self.theme.accent;
            g.fillColor(fill);
            g.fillRoundRect(box_rect.x, box_rect.y, box_rect.w, box_rect.h, r);

            // Crisp vector checkmark
            g.strokeColor(self.theme.accent_text);
            g.lineWidth(@max(1.5, box_sz * 0.125));
            g.lineCap(.round);
            g.lineJoin(.round);
            g.pathBegin();
            g.pathMoveTo(box_rect.x + box_sz * 0.23, box_rect.y + box_sz * 0.52);
            g.pathLineTo(box_rect.x + box_sz * 0.43, box_rect.y + box_sz * 0.72);
            g.pathLineTo(box_rect.x + box_sz * 0.78, box_rect.y + box_sz * 0.30);
            g.pathStroke();
        } else {
            g.fillColor(if (inter.hot) self.theme.surface_hot else self.theme.surface);
            g.fillRoundRect(box_rect.x, box_rect.y, box_rect.w, box_rect.h, r);
            g.strokeColor(if (inter.hot or inter.active) self.theme.accent else self.theme.border);
            g.lineWidth(1.2);
            g.strokeRoundRect(box_rect.x, box_rect.y, box_rect.w, box_rect.h, r);
        }

        if (inter.focused) {
            self.drawFocusRing(g, box_rect, r);
        }

        if (label.len > 0) {
            const font_size = opts.font_size orelse self.theme.font_size;
            const base_col = opts.text_color orelse self.theme.text_muted;
            const fg = if (opts.disabled)
                Color.rgba(base_col.r, base_col.g, base_col.b, base_col.a * 0.5)
            else
                base_col;
            g.fontStyled(opts.font_family, font_size, .{});
            g.textColor(fg);
            g.textAlign(.left, .center);
            g.text(label, box_rect.x + box_sz + opts.gap, rect.y + rect.h * 0.5);
        }

        return inter.changed;
    }

    /// Measure intrinsic size of a `segmentedControl` (sets font explicitly before measuring).
    pub fn measureSegmented(
        self: *const Context,
        g: *DrawContext,
        items: []const SegmentItem,
        opts: SegmentedStyle,
    ) Size {
        _ = self;
        if (items.len == 0) return .{ .width = 0, .height = opts.height };
        g.fontStyled(opts.font_family, opts.font_size, .{ .bold = true });

        var total: f32 = opts.pad * 2.0;
        var max_item: f32 = 0;
        for (items) |item| {
            const tm = g.measureText(item.label);
            const dot_w: f32 = if (item.dot_color != null) opts.dot_radius * 2.0 + opts.dot_gap else 0.0;
            const iw = opts.item_pad_x * 2.0 + dot_w + tm.width;
            max_item = @max(max_item, iw);
            total += iw;
        }
        if (opts.equal_width) {
            total = opts.pad * 2.0 + max_item * @as(f32, @floatFromInt(items.len));
        }
        return .{ .width = total, .height = opts.height };
    }

    /// Desktop segmented control (`• Tailscale | • LAN / VPN`) built on `segmentedArea`.
    /// Supports up to 16 segments with zero heap allocation.
    pub fn segmentedControl(
        self: *Context,
        g: *DrawContext,
        key: []const u8,
        rect: Rect,
        items: []const SegmentItem,
        selected: *usize,
        opts: SegmentedStyle,
    ) bool {
        if (items.len == 0) return false;
        const max_segs = 16;
        const n = @min(items.len, max_segs);

        const inner = rect.inset(opts.pad, opts.pad);
        var tracks: [max_segs]layout.Track = undefined;
        var item_rects: [max_segs]Rect = undefined;
        var disabled_mask: u64 = 0;

        g.fontStyled(opts.font_family, opts.font_size, .{ .bold = true });
        for (items[0..n], 0..) |item, i| {
            if (item.disabled) disabled_mask |= (@as(u64, 1) << @intCast(i));
            if (opts.equal_width) {
                tracks[i] = layout.flex(1.0);
            } else {
                const tm = g.measureText(item.label);
                const dot_w: f32 = if (item.dot_color != null) opts.dot_radius * 2.0 + opts.dot_gap else 0.0;
                tracks[i] = layout.flex(@max(1.0, opts.item_pad_x * 2.0 + dot_w + tm.width));
            }
        }
        const rects = layout.solveSlice(inner, .horizontal, .{}, tracks[0..n], item_rects[0..n]);

        const inter = self.segmentedArea(key, rects, selected, .{
            .disabled = opts.disabled,
            .disabled_mask = disabled_mask,
            .focusable = opts.focusable,
            .orientation = .horizontal,
        });

        // Outer track
        const outer_r = @min(opts.corner_radius, @min(rect.w, rect.h) * 0.5);
        g.fillColor(self.theme.surface_subtle);
        g.fillRoundRect(rect.x, rect.y, rect.w, rect.h, outer_r);

        if (inter.focused) {
            self.drawFocusRing(g, rect, outer_r);
        }

        const pill_r = @max(2.0, outer_r - opts.pad * 0.5);
        for (items[0..n], 0..) |item, i| {
            const ir = rects[i];
            const is_sel = (inter.selected == i);
            const is_hot = (inter.hot_index != null and inter.hot_index.? == i);

            if (is_sel) {
                g.shadowRoundRect(ir, pill_r, 6.0, 0, 1.0, self.theme.surface_shadow);
                g.fillColor(self.theme.surface);
                g.fillRoundRect(ir.x, ir.y, ir.w, ir.h, pill_r);
            } else if (is_hot and !item.disabled and !opts.disabled) {
                g.fillColor(Color.rgba(self.theme.text.r, self.theme.text.g, self.theme.text.b, 0.05));
                g.fillRoundRect(ir.x, ir.y, ir.w, ir.h, pill_r);
            }

            g.fontStyled(opts.font_family, opts.font_size, .{ .bold = is_sel });
            const tm = g.measureText(item.label);
            const dot_w: f32 = if (item.dot_color != null) opts.dot_radius * 2.0 + opts.dot_gap else 0.0;
            const content_w = dot_w + tm.width;
            var cx = ir.x + (ir.w - content_w) * 0.5;
            const cy = ir.y + ir.h * 0.5;

            if (item.dot_color) |dc| {
                const col = if (item.disabled or opts.disabled)
                    Color.rgba(dc.r, dc.g, dc.b, dc.a * 0.4)
                else if (is_sel)
                    dc
                else
                    Color.rgba(dc.r, dc.g, dc.b, dc.a * 0.75);
                g.fillColor(col);
                g.fillCircle(cx + opts.dot_radius, cy, opts.dot_radius);
                cx += dot_w;
            }

            const fg = if (item.disabled or opts.disabled)
                Color.rgba(self.theme.text_muted.r, self.theme.text_muted.g, self.theme.text_muted.b, 0.45)
            else if (is_sel)
                self.theme.text
            else
                self.theme.text_muted;
            g.textColor(fg);
            g.textAlign(.left, .center);
            g.text(item.label, cx, cy);
        }

        return inter.changed;
    }

    /// Elevated rounded card container with optional soft shadow and 1px border.
    pub fn card(self: *const Context, g: *DrawContext, rect: Rect, opts: CardStyle) void {
        if (rect.isEmpty()) return;
        const r = @min(opts.corner_radius, @min(rect.w, rect.h) * 0.5);
        if (opts.shadow) {
            g.shadowRoundRect(
                rect,
                r,
                opts.shadow_blur,
                0,
                opts.shadow_offset_y,
                opts.shadow_color orelse self.theme.surface_shadow,
            );
        }
        g.fillColor(opts.fill orelse self.theme.surface);
        g.fillRoundRect(rect.x, rect.y, rect.w, rect.h, r);
        if (opts.border_width > 0) {
            g.strokeColor(opts.border orelse self.theme.border);
            g.lineWidth(opts.border_width);
            g.strokeRoundRect(rect.x, rect.y, rect.w, rect.h, r);
        }
    }

    /// Crisp 1px horizontal or vertical separator hairline.
    pub fn divider(self: *const Context, g: *DrawContext, rect: Rect) void {
        if (rect.w <= 0 and rect.h <= 0) return;
        g.fillColor(self.theme.divider);
        if (rect.w >= rect.h) {
            g.fillRect(rect.x, rect.y + rect.h * 0.5, rect.w, 1.0);
        } else {
            g.fillRect(rect.x + rect.w * 0.5, rect.y, 1.0, rect.h);
        }
    }

    /// Measure intrinsic size of a `badge` (explicitly sets font before measuring).
    pub fn measureBadge(self: *const Context, g: *DrawContext, label: [:0]const u8, opts: BadgeStyle) Size {
        _ = self;
        g.fontStyled(opts.font_family, opts.font_size, .{ .bold = opts.bold });
        const tm = if (label.len > 0) g.measureText(label) else types.TextMetrics{};
        const dot_w: f32 = if (opts.dot_color != null) opts.dot_radius * 2.0 + opts.dot_gap else 0.0;
        return .{
            .width = opts.pad_x * 2.0 + dot_w + tm.width,
            .height = opts.height,
        };
    }

    /// Status pill / badge (`• Ready`) with optional leading status dot.
    pub fn badge(self: *const Context, g: *DrawContext, rect: Rect, label: [:0]const u8, opts: BadgeStyle) void {
        if (rect.isEmpty()) return;
        const r = @min(rect.w, rect.h) * 0.5;
        g.fillColor(opts.bg orelse self.theme.success_bg);
        g.fillRoundRect(rect.x, rect.y, rect.w, rect.h, r);

        g.fontStyled(opts.font_family, opts.font_size, .{ .bold = opts.bold });
        const tm = if (label.len > 0) g.measureText(label) else types.TextMetrics{};
        const dot_w: f32 = if (opts.dot_color != null) opts.dot_radius * 2.0 + opts.dot_gap else 0.0;
        var cx = rect.x + (rect.w - (dot_w + tm.width)) * 0.5;
        const cy = rect.y + rect.h * 0.5;

        if (opts.dot_color) |dc| {
            g.fillColor(dc);
            g.fillCircle(cx + opts.dot_radius, cy, opts.dot_radius);
            cx += dot_w;
        }
        if (label.len > 0) {
            g.textColor(opts.text_color orelse self.theme.success);
            g.textAlign(.left, .center);
            g.text(label, cx, cy);
        }
    }

    /// Begin a clipped, translated scroll viewport.
    /// Content drawn before `endScroll` uses content-local coordinates starting at `(0, 0)`.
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
        };
    }

    /// End a scroll viewport, restoring clip/transform and drawing the overlay scrollbar thumb.
    pub fn endScroll(self: *Context, g: *DrawContext, scope: ScrollScope) void {
        std.debug.assert(self.clip_depth == scope.expected_clip_depth);
        if (scope.pushed_clip) {
            self.popClipOffset();
        }
        g.restore();

        const inter = scope.interaction;
        if (inter.show_scrollbar and !inter.thumb_rect.isEmpty()) {
            const col = if (inter.thumb_active)
                self.theme.scrollbar_active
            else if (inter.thumb_hot or inter.hovered)
                self.theme.scrollbar_hot
            else
                self.theme.scrollbar;
            g.fillColor(col);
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

        // Track background
        g.fillColor(self.theme.bg_active);
        g.fillRoundRect(track_x, track_y, track_w, track_h, track_h * 0.5);
        g.strokeColor(self.theme.border);
        g.lineWidth(1.0);
        g.strokeRoundRect(track_x, track_y, track_w, track_h, track_h * 0.5);

        // Filled portion
        const fill_w = track_w * inter.norm;
        if (fill_w > 0.5) {
            g.fillColor(self.theme.accent);
            g.fillRoundRect(track_x, track_y, fill_w, track_h, track_h * 0.5);
        }

        // Thumb
        const thumb_x = track_x + fill_w;
        const thumb_r = @min(7.0, @max(4.0, rect.h * 0.35));
        g.fillColor(self.theme.handle_fill);
        g.fillCircle(thumb_x, cy, thumb_r);
        g.strokeColor(if (inter.active or inter.hot or inter.focused)
            self.theme.accent
        else
            self.theme.border);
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

        // Register hit regions AFTER sel.* = next so dragged geometry has zero 1-frame lag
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

    fn drawFocusRing(self: *const Context, g: *DrawContext, rect: Rect, radius: f32) void {
        const ring: Rect = .{
            .x = rect.x - 2.0,
            .y = rect.y - 2.0,
            .w = rect.w + 4.0,
            .h = rect.h + 4.0,
        };
        g.strokeColor(self.theme.focus_ring);
        g.lineWidth(2.0);
        g.strokeRoundRect(ring.x, ring.y, ring.w, ring.h, radius + 2.0);
    }

    fn registerFocusable(self: *Context, widget_id: u32) void {
        if (widget_id == 0 or self.focus_len >= max_focusables) return;
        for (self.focus_list[0..self.focus_len]) |existing| {
            if (existing == widget_id) return;
        }
        self.focus_list[self.focus_len] = widget_id;
        self.focus_len += 1;
    }

    fn focusListContains(self: *const Context, widget_id: u32) bool {
        for (self.focus_list[0..self.focus_len]) |existing| {
            if (existing == widget_id) return true;
        }
        return false;
    }

    fn preNavKeyCount(self: *const Context) usize {
        for (self.key_queue[0..self.key_len], 0..) |kp, i| {
            if (kp.key == .tab or kp.key == .escape) return i;
        }
        return self.key_len;
    }

    fn advanceFocus(self: *Context, reverse: bool) void {
        if (self.focus_len == 0) {
            self.focus_id = 0;
            return;
        }
        var cur_idx: ?usize = null;
        for (self.focus_list[0..self.focus_len], 0..) |wid, i| {
            if (wid == self.focus_id) {
                cur_idx = i;
                break;
            }
        }
        if (cur_idx) |idx| {
            const next_idx = if (reverse)
                (if (idx == 0) self.focus_len - 1 else idx - 1)
            else
                (idx + 1) % self.focus_len;
            self.focus_id = self.focus_list[next_idx];
        } else {
            self.focus_id = if (reverse) self.focus_list[self.focus_len - 1] else self.focus_list[0];
        }
    }

    fn buttonBehaviorWith(self: *Context, widget_id: u32, rect: Rect, opts: AreaOptions) Interaction {
        self.addHitRegion(rect);
        if (opts.disabled) {
            return .{
                .hot = false,
                .active = false,
                .clicked = false,
                .focused = false,
                .disabled = true,
            };
        }

        const visible = !self.clipToWindow(rect).isEmpty();
        if (opts.focusable and visible) {
            self.registerFocusable(widget_id);
        }

        const hovered = self.pointerIn(rect);
        if (hovered and (self.active_id == 0 or self.active_id == widget_id)) {
            self.hot_id = widget_id;
        }
        if (self.active_id == 0 and self.hot_id == widget_id and self.mouse_pressed) {
            self.active_id = widget_id;
            if (opts.focusable) self.focus_id = widget_id;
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

        const is_focused = visible and self.focus_id == widget_id;
        if (is_focused) {
            const pre_nav = self.preNavKeyCount();
            for (self.key_queue[0..pre_nav]) |kp| {
                if (kp.key == .space or kp.key == .return_key) {
                    clicked = true;
                    self.needs_redraw = true;
                }
            }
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
            .focused = is_focused,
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

    fn findFirstEnabled(n: usize, opts: SegmentAreaOptions) ?usize {
        for (0..n) |i| {
            if (!segmentDisabled(opts, i)) return i;
        }
        return null;
    }

    fn findLastEnabled(n: usize, opts: SegmentAreaOptions) ?usize {
        var i: usize = n;
        while (i > 0) {
            i -= 1;
            if (!segmentDisabled(opts, i)) return i;
        }
        return null;
    }

    fn findAdjacentEnabled(n: usize, current: usize, dir: i2, opts: SegmentAreaOptions) ?usize {
        if (current >= n or segmentDisabled(opts, current)) {
            return if (dir > 0) findFirstEnabled(n, opts) else findLastEnabled(n, opts);
        }
        if (dir > 0) {
            var i = current + 1;
            while (i < n) : (i += 1) {
                if (!segmentDisabled(opts, i)) return i;
            }
            return current; // clamp at end
        } else {
            var i = current;
            while (i > 0) {
                i -= 1;
                if (!segmentDisabled(opts, i)) return i;
            }
            return current; // clamp at start
        }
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

    // Popping empty stack is safe
    ui.popId();
    ui.popId();
    try std.testing.expectEqual(@as(usize, 0), ui.id_depth);

    // Pushing past capacity is safely bounded
    for (0..max_id_depth + 4) |_| ui.pushId("x");
    try std.testing.expectEqual(max_id_depth, ui.id_depth);
}

test "Context addHitRegion bounds safety, overflow saturation, and clip intersection" {
    var ui = Context.init();
    ui.beginFrame();
    ui.addHitRegion(.{ .x = 0, .y = 0, .w = 0, .h = 10 }); // empty ignored
    try std.testing.expectEqual(@as(usize, 0), ui.hitRegions().len);

    // Clipped partial intersection & fully clipped-out skip
    try std.testing.expect(ui.pushClipOffset(.{ .x = 20, .y = 20, .w = 100, .h = 100 }, 20, 10));
    ui.addHitRegion(.{ .x = 0, .y = 0, .w = 50, .h = 30 }); // window=(20,10,50,30) ∩ (20,20,100,100) = (20,20,50,20)
    ui.addHitRegion(.{ .x = 0, .y = 200, .w = 50, .h = 30 }); // completely outside clip -> skipped
    try std.testing.expectEqual(@as(usize, 1), ui.hitRegions().len);
    try std.testing.expectEqual(Rect{ .x = 20, .y = 20, .w = 50, .h = 20 }, ui.hitRegions()[0]);
    ui.popClipOffset();
    ui.popClipOffset(); // underflow safe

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

test "Theme dark equals default and forMode switches cleanly" {
    try std.testing.expectEqual(Theme{}, Theme.dark());
    try std.testing.expectEqual(Theme.dark(), Theme.forMode(true));
    try std.testing.expectEqual(Theme.light(), Theme.forMode(false));
    try std.testing.expect(Theme.light().window_bg.r > 0.9);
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
