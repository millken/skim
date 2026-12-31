//! macOS backend bindings matching `src/platform/skim_abi.h`.
//! Stage 2 implements the `skim_os_*` ObjC++ functions under `src/platform/macos/`.

const std = @import("std");
const types = @import("../types.zig");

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

extern "c" fn skim_os_app_init(accessory: bool) void;
extern "c" fn skim_os_app_run() void;
extern "c" fn skim_os_app_quit() void;
extern "c" fn skim_os_app_dpi_scale() f32;
extern "c" fn skim_os_app_ui_scale() f32;
extern "c" fn skim_os_app_preferred_language() [*:0]const u8;
extern "c" fn skim_os_app_is_dark_mode() bool;
extern "c" fn skim_os_dispatch_main(cb: DispatchFn, ctx: ?*anyopaque) void;

extern "c" fn skim_os_timer_start(interval_ms: u32, cb: TimerFn, ctx: ?*anyopaque) OsTimer;
extern "c" fn skim_os_timer_stop(timer: OsTimer) void;

extern "c" fn skim_os_screen_count() u32;
extern "c" fn skim_os_screen_list(out: [*]types.ScreenInfo, cap: u32) u32;

extern "c" fn skim_os_capabilities() types.PlatformCapabilities;

extern "c" fn skim_os_window_create(title: [*:0]const u8, flags: u32, frame: types.Rect, has_pos: bool, cbs: *const WindowCallbacks) OsWindow;
extern "c" fn skim_os_window_destroy(win: OsWindow) void;
extern "c" fn skim_os_window_set_title(win: OsWindow, title: [*:0]const u8) void;
extern "c" fn skim_os_window_set_frame(win: OsWindow, frame: types.Rect) void;
extern "c" fn skim_os_window_get_frame(win: OsWindow) types.Rect;
extern "c" fn skim_os_window_get_client_size(win: OsWindow) types.Size;
extern "c" fn skim_os_window_show(win: OsWindow) void;
extern "c" fn skim_os_window_hide(win: OsWindow) void;
extern "c" fn skim_os_window_center(win: OsWindow) void;
extern "c" fn skim_os_window_dpi_scale(win: OsWindow) f32;
extern "c" fn skim_os_window_redraw(win: OsWindow) void;
extern "c" fn skim_os_window_redraw_rect(win: OsWindow, rect: types.Rect) void;
extern "c" fn skim_os_window_set_opacity(win: OsWindow, alpha: f32) void;
extern "c" fn skim_os_window_set_icon(win: OsWindow, width: u32, height: u32, rgba: [*]const u8) void;
extern "c" fn skim_os_window_focus(win: OsWindow) void;
extern "c" fn skim_os_window_set_cursor(win: OsWindow, shape: u8) void;
extern "c" fn skim_os_window_set_hit_regions(win: OsWindow, regions: ?[*]const types.Rect, count: i32) void;
extern "c" fn skim_os_window_begin_text_edit(win: OsWindow, rect: types.Rect, text: [*:0]const u8) void;
extern "c" fn skim_os_window_end_text_edit(win: OsWindow) void;
extern "c" fn skim_os_window_begin_ime(win: OsWindow, rect: types.Rect) void;
extern "c" fn skim_os_window_set_ime_rect(win: OsWindow, rect: types.Rect) void;
extern "c" fn skim_os_window_end_ime(win: OsWindow) void;
extern "c" fn skim_os_window_capabilities(win: OsWindow) types.PlatformCapabilities;

extern "c" fn skim_os_image_from_rgba(width: u32, height: u32, stride: u32, rgba: [*]const u8) OsImage;
extern "c" fn skim_os_image_destroy(img: OsImage) void;

extern "c" fn skim_os_surface_create(logical_w: u32, logical_h: u32, scale: f32) OsSurface;
extern "c" fn skim_os_surface_begin_draw(surface: OsSurface) OsDrawCtx;
extern "c" fn skim_os_surface_end_draw(surface: OsSurface) void;
extern "c" fn skim_os_surface_copy_rgba(surface: OsSurface, dst: [*]u8, dst_stride: u32) bool;
extern "c" fn skim_os_surface_destroy(surface: OsSurface) void;

extern "c" fn skim_os_draw_get_width(dc: OsDrawCtx) f32;
extern "c" fn skim_os_draw_get_height(dc: OsDrawCtx) f32;
extern "c" fn skim_os_draw_dirty_rect(dc: OsDrawCtx) types.Rect;
extern "c" fn skim_os_draw_clear_rect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32) void;
extern "c" fn skim_os_draw_fill_color(dc: OsDrawCtx, r: f32, g: f32, b: f32, a: f32) void;
extern "c" fn skim_os_draw_fill_rect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32) void;
extern "c" fn skim_os_draw_fill_circle(dc: OsDrawCtx, cx: f32, cy: f32, radius: f32) void;
extern "c" fn skim_os_draw_fill_ellipse(dc: OsDrawCtx, cx: f32, cy: f32, rx: f32, ry: f32) void;
extern "c" fn skim_os_draw_fill_round_rect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32, radius: f32) void;
extern "c" fn skim_os_draw_shadow_round_rect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32, radius: f32, blur: f32, offset_x: f32, offset_y: f32, r: f32, g: f32, b: f32, a: f32) void;
extern "c" fn skim_os_draw_stroke_color(dc: OsDrawCtx, r: f32, g: f32, b: f32, a: f32) void;
extern "c" fn skim_os_draw_line_width(dc: OsDrawCtx, width: f32) void;
extern "c" fn skim_os_draw_line_cap(dc: OsDrawCtx, cap: u8) void;
extern "c" fn skim_os_draw_line_join(dc: OsDrawCtx, join: u8) void;
extern "c" fn skim_os_draw_line_dash(dc: OsDrawCtx, dashes: ?[*]const f32, count: u32, offset: f32) void;
extern "c" fn skim_os_draw_stroke_line(dc: OsDrawCtx, x0: f32, y0: f32, x1: f32, y1: f32) void;
extern "c" fn skim_os_draw_stroke_rect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32) void;
extern "c" fn skim_os_draw_stroke_circle(dc: OsDrawCtx, cx: f32, cy: f32, radius: f32) void;
extern "c" fn skim_os_draw_stroke_ellipse(dc: OsDrawCtx, cx: f32, cy: f32, rx: f32, ry: f32) void;
extern "c" fn skim_os_draw_stroke_round_rect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32, radius: f32) void;
extern "c" fn skim_os_draw_path_begin(dc: OsDrawCtx) void;
extern "c" fn skim_os_draw_path_move_to(dc: OsDrawCtx, x: f32, y: f32) void;
extern "c" fn skim_os_draw_path_line_to(dc: OsDrawCtx, x: f32, y: f32) void;
extern "c" fn skim_os_draw_path_curve_to(dc: OsDrawCtx, cx1: f32, cy1: f32, cx2: f32, cy2: f32, x: f32, y: f32) void;
extern "c" fn skim_os_draw_path_close(dc: OsDrawCtx) void;
extern "c" fn skim_os_draw_path_fill(dc: OsDrawCtx) void;
extern "c" fn skim_os_draw_path_stroke(dc: OsDrawCtx) void;
extern "c" fn skim_os_draw_path_fill_stroke(dc: OsDrawCtx) void;
extern "c" fn skim_os_draw_save(dc: OsDrawCtx) void;
extern "c" fn skim_os_draw_restore(dc: OsDrawCtx) void;
extern "c" fn skim_os_draw_translate(dc: OsDrawCtx, tx: f32, ty: f32) void;
extern "c" fn skim_os_draw_scale(dc: OsDrawCtx, sx: f32, sy: f32) void;
extern "c" fn skim_os_draw_rotate(dc: OsDrawCtx, radians: f32) void;
extern "c" fn skim_os_draw_clip_rect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32) void;
extern "c" fn skim_os_draw_clip_round_rect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32, radius: f32) void;
extern "c" fn skim_os_draw_fill_linear_gradient(dc: OsDrawCtx, x0: f32, y0: f32, x1: f32, y1: f32, comps: [*]const f32, stops: ?[*]const f32, n: u32) void;
extern "c" fn skim_os_draw_font(dc: OsDrawCtx, family: [*:0]const u8, size: f32) void;
extern "c" fn skim_os_draw_font_styled(dc: OsDrawCtx, family: [*:0]const u8, size: f32, style_flags: u8) void;
extern "c" fn skim_os_draw_text_color(dc: OsDrawCtx, r: f32, g: f32, b: f32, a: f32) void;
extern "c" fn skim_os_draw_text_align(dc: OsDrawCtx, h_align: u8, v_align: u8) void;
extern "c" fn skim_os_draw_text(dc: OsDrawCtx, str: [*:0]const u8, x: f32, y: f32) void;
extern "c" fn skim_os_draw_measure_text(dc: OsDrawCtx, str: [*:0]const u8) types.TextMetrics;
extern "c" fn skim_os_draw_image_filter(dc: OsDrawCtx, filter: u8) void;
extern "c" fn skim_os_draw_image(dc: OsDrawCtx, img: OsImage, x: f32, y: f32) void;
extern "c" fn skim_os_draw_image_rect(dc: OsDrawCtx, img: OsImage, src: types.Rect, dst: types.Rect) void;

pub fn appInit(accessory: bool) void {
    skim_os_app_init(accessory);
}
pub fn appRun() void {
    skim_os_app_run();
}
pub fn appQuit() void {
    skim_os_app_quit();
}
pub fn appDpiScale() f32 {
    return skim_os_app_dpi_scale();
}
pub fn appUiScale() f32 {
    return skim_os_app_ui_scale();
}
pub fn appPreferredLanguage() [:0]const u8 {
    return std.mem.span(skim_os_app_preferred_language());
}
pub fn appIsDarkMode() bool {
    return skim_os_app_is_dark_mode();
}
pub fn dispatchMain(cb: DispatchFn, ctx: ?*anyopaque) void {
    skim_os_dispatch_main(cb, ctx);
}
pub fn timerStart(interval_ms: u32, cb: TimerFn, ctx: ?*anyopaque) OsTimer {
    return skim_os_timer_start(interval_ms, cb, ctx);
}
pub fn timerStop(timer: OsTimer) void {
    skim_os_timer_stop(timer);
}
pub fn screenCount() u32 {
    return skim_os_screen_count();
}
pub fn screenList(out: [*]types.ScreenInfo, cap: u32) u32 {
    return skim_os_screen_list(out, cap);
}
pub fn capabilities() types.PlatformCapabilities {
    return skim_os_capabilities();
}
pub fn windowCreate(title: [*:0]const u8, flags: u32, frame: types.Rect, has_pos: bool, cbs: *const WindowCallbacks) OsWindow {
    return skim_os_window_create(title, flags, frame, has_pos, cbs);
}
pub fn windowDestroy(win: OsWindow) void {
    skim_os_window_destroy(win);
}
pub fn windowSetTitle(win: OsWindow, title: [*:0]const u8) void {
    skim_os_window_set_title(win, title);
}
pub fn windowSetFrame(win: OsWindow, frame: types.Rect) void {
    skim_os_window_set_frame(win, frame);
}
pub fn windowGetFrame(win: OsWindow) types.Rect {
    return skim_os_window_get_frame(win);
}
pub fn windowGetClientSize(win: OsWindow) types.Size {
    return skim_os_window_get_client_size(win);
}
pub fn windowShow(win: OsWindow) void {
    skim_os_window_show(win);
}
pub fn windowHide(win: OsWindow) void {
    skim_os_window_hide(win);
}
pub fn windowCenter(win: OsWindow) void {
    skim_os_window_center(win);
}
pub fn windowDpiScale(win: OsWindow) f32 {
    return skim_os_window_dpi_scale(win);
}
pub fn windowRedraw(win: OsWindow) void {
    skim_os_window_redraw(win);
}
pub fn windowRedrawRect(win: OsWindow, rect: types.Rect) void {
    skim_os_window_redraw_rect(win, rect);
}
pub fn windowSetOpacity(win: OsWindow, alpha: f32) void {
    skim_os_window_set_opacity(win, alpha);
}
pub fn windowSetIcon(win: OsWindow, width: u32, height: u32, rgba: [*]const u8) void {
    skim_os_window_set_icon(win, width, height, rgba);
}
pub fn windowFocus(win: OsWindow) void {
    skim_os_window_focus(win);
}
pub fn windowSetCursor(win: OsWindow, shape: u8) void {
    skim_os_window_set_cursor(win, shape);
}
pub fn windowSetHitRegions(win: OsWindow, regions: ?[*]const types.Rect, count: i32) void {
    skim_os_window_set_hit_regions(win, regions, count);
}
pub fn windowBeginTextEdit(win: OsWindow, rect: types.Rect, text: [*:0]const u8) void {
    skim_os_window_begin_text_edit(win, rect, text);
}
pub fn windowEndTextEdit(win: OsWindow) void {
    skim_os_window_end_text_edit(win);
}
pub fn windowBeginIme(win: OsWindow, rect: types.Rect) void {
    skim_os_window_begin_ime(win, rect);
}
pub fn windowSetImeRect(win: OsWindow, rect: types.Rect) void {
    skim_os_window_set_ime_rect(win, rect);
}
pub fn windowEndIme(win: OsWindow) void {
    skim_os_window_end_ime(win);
}
pub fn windowCapabilities(win: OsWindow) types.PlatformCapabilities {
    return skim_os_window_capabilities(win);
}
pub fn imageFromRGBA(width: u32, height: u32, stride: u32, rgba: [*]const u8) OsImage {
    return skim_os_image_from_rgba(width, height, stride, rgba);
}
pub fn imageDestroy(img: OsImage) void {
    skim_os_image_destroy(img);
}
pub fn drawGetWidth(dc: OsDrawCtx) f32 {
    return skim_os_draw_get_width(dc);
}
pub fn drawGetHeight(dc: OsDrawCtx) f32 {
    return skim_os_draw_get_height(dc);
}
pub fn drawDirtyRect(dc: OsDrawCtx) types.Rect {
    return skim_os_draw_dirty_rect(dc);
}
pub fn drawClearRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32) void {
    skim_os_draw_clear_rect(dc, x, y, w, h);
}
pub fn drawFillColor(dc: OsDrawCtx, r: f32, g: f32, b: f32, a: f32) void {
    skim_os_draw_fill_color(dc, r, g, b, a);
}
pub fn drawFillRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32) void {
    skim_os_draw_fill_rect(dc, x, y, w, h);
}
pub fn drawFillCircle(dc: OsDrawCtx, cx: f32, cy: f32, radius: f32) void {
    skim_os_draw_fill_circle(dc, cx, cy, radius);
}
pub fn drawFillEllipse(dc: OsDrawCtx, cx: f32, cy: f32, rx: f32, ry: f32) void {
    skim_os_draw_fill_ellipse(dc, cx, cy, rx, ry);
}
pub fn drawFillRoundRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32, radius: f32) void {
    skim_os_draw_fill_round_rect(dc, x, y, w, h, radius);
}
pub fn drawShadowRoundRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32, radius: f32, blur: f32, offset_x: f32, offset_y: f32, r: f32, g: f32, b: f32, a: f32) void {
    skim_os_draw_shadow_round_rect(dc, x, y, w, h, radius, blur, offset_x, offset_y, r, g, b, a);
}
pub fn drawStrokeColor(dc: OsDrawCtx, r: f32, g: f32, b: f32, a: f32) void {
    skim_os_draw_stroke_color(dc, r, g, b, a);
}
pub fn drawLineWidth(dc: OsDrawCtx, width: f32) void {
    skim_os_draw_line_width(dc, width);
}
pub fn drawLineCap(dc: OsDrawCtx, cap: u8) void {
    skim_os_draw_line_cap(dc, cap);
}
pub fn drawLineJoin(dc: OsDrawCtx, join: u8) void {
    skim_os_draw_line_join(dc, join);
}
pub fn drawLineDash(dc: OsDrawCtx, dashes: ?[*]const f32, count: u32, offset: f32) void {
    skim_os_draw_line_dash(dc, dashes, count, offset);
}
pub fn drawStrokeLine(dc: OsDrawCtx, x0: f32, y0: f32, x1: f32, y1: f32) void {
    skim_os_draw_stroke_line(dc, x0, y0, x1, y1);
}
pub fn drawStrokeRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32) void {
    skim_os_draw_stroke_rect(dc, x, y, w, h);
}
pub fn drawStrokeCircle(dc: OsDrawCtx, cx: f32, cy: f32, radius: f32) void {
    skim_os_draw_stroke_circle(dc, cx, cy, radius);
}
pub fn drawStrokeEllipse(dc: OsDrawCtx, cx: f32, cy: f32, rx: f32, ry: f32) void {
    skim_os_draw_stroke_ellipse(dc, cx, cy, rx, ry);
}
pub fn drawStrokeRoundRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32, radius: f32) void {
    skim_os_draw_stroke_round_rect(dc, x, y, w, h, radius);
}
pub fn drawPathBegin(dc: OsDrawCtx) void {
    skim_os_draw_path_begin(dc);
}
pub fn drawPathMoveTo(dc: OsDrawCtx, x: f32, y: f32) void {
    skim_os_draw_path_move_to(dc, x, y);
}
pub fn drawPathLineTo(dc: OsDrawCtx, x: f32, y: f32) void {
    skim_os_draw_path_line_to(dc, x, y);
}
pub fn drawPathCurveTo(dc: OsDrawCtx, cx1: f32, cy1: f32, cx2: f32, cy2: f32, x: f32, y: f32) void {
    skim_os_draw_path_curve_to(dc, cx1, cy1, cx2, cy2, x, y);
}
pub fn drawPathClose(dc: OsDrawCtx) void {
    skim_os_draw_path_close(dc);
}
pub fn drawPathFill(dc: OsDrawCtx) void {
    skim_os_draw_path_fill(dc);
}
pub fn drawPathStroke(dc: OsDrawCtx) void {
    skim_os_draw_path_stroke(dc);
}
pub fn drawPathFillStroke(dc: OsDrawCtx) void {
    skim_os_draw_path_fill_stroke(dc);
}
pub fn drawSave(dc: OsDrawCtx) void {
    skim_os_draw_save(dc);
}
pub fn drawRestore(dc: OsDrawCtx) void {
    skim_os_draw_restore(dc);
}
pub fn drawTranslate(dc: OsDrawCtx, tx: f32, ty: f32) void {
    skim_os_draw_translate(dc, tx, ty);
}
pub fn drawScale(dc: OsDrawCtx, sx: f32, sy: f32) void {
    skim_os_draw_scale(dc, sx, sy);
}
pub fn drawRotate(dc: OsDrawCtx, radians: f32) void {
    skim_os_draw_rotate(dc, radians);
}
pub fn drawClipRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32) void {
    skim_os_draw_clip_rect(dc, x, y, w, h);
}
pub fn drawClipRoundRect(dc: OsDrawCtx, x: f32, y: f32, w: f32, h: f32, radius: f32) void {
    skim_os_draw_clip_round_rect(dc, x, y, w, h, radius);
}
pub fn drawFillLinearGradient(dc: OsDrawCtx, x0: f32, y0: f32, x1: f32, y1: f32, comps: [*]const f32, stops: ?[*]const f32, n: u32) void {
    skim_os_draw_fill_linear_gradient(dc, x0, y0, x1, y1, comps, stops, n);
}
pub fn drawFont(dc: OsDrawCtx, family: [*:0]const u8, size: f32) void {
    skim_os_draw_font(dc, family, size);
}
pub fn drawFontStyled(dc: OsDrawCtx, family: [*:0]const u8, size: f32, style_flags: u8) void {
    skim_os_draw_font_styled(dc, family, size, style_flags);
}
pub fn drawTextColor(dc: OsDrawCtx, r: f32, g: f32, b: f32, a: f32) void {
    skim_os_draw_text_color(dc, r, g, b, a);
}
pub fn drawTextAlign(dc: OsDrawCtx, h_align: u8, v_align: u8) void {
    skim_os_draw_text_align(dc, h_align, v_align);
}
pub fn drawText(dc: OsDrawCtx, str: [*:0]const u8, x: f32, y: f32) void {
    skim_os_draw_text(dc, str, x, y);
}
pub fn drawMeasureText(dc: OsDrawCtx, str: [*:0]const u8) types.TextMetrics {
    return skim_os_draw_measure_text(dc, str);
}
pub fn drawImageFilter(dc: OsDrawCtx, filter: u8) void {
    skim_os_draw_image_filter(dc, filter);
}
pub fn drawImage(dc: OsDrawCtx, img: OsImage, x: f32, y: f32) void {
    skim_os_draw_image(dc, img, x, y);
}
pub fn drawImageRect(dc: OsDrawCtx, img: OsImage, src: types.Rect, dst: types.Rect) void {
    skim_os_draw_image_rect(dc, img, src, dst);
}

pub fn surfaceCreate(logical_w: u32, logical_h: u32, scale: f32) OsSurface {
    return skim_os_surface_create(logical_w, logical_h, scale);
}
pub fn surfaceBeginDraw(surface: OsSurface) OsDrawCtx {
    return skim_os_surface_begin_draw(surface);
}
pub fn surfaceEndDraw(surface: OsSurface) void {
    skim_os_surface_end_draw(surface);
}
pub fn surfaceCopyRGBA(surface: OsSurface, dst: [*]u8, dst_stride: u32) bool {
    return skim_os_surface_copy_rgba(surface, dst, dst_stride);
}
pub fn surfaceDestroy(surface: OsSurface) void {
    skim_os_surface_destroy(surface);
}
