/**
 * skim_abi.h — Canonical C ABI between skim's Zig core and native backends
 * (Linux, macOS, Windows).
 *
 * Every struct layout here must match src/types.zig byte-for-byte.
 * All coordinates and sizes are in logical points (top-left origin).
 */

#ifndef SKIM_ABI_H
#define SKIM_ABI_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* ============================================================================
 * Opaque handles
 * ========================================================================= */

typedef void* SkimWindow;
typedef void* SkimDrawCtx;
typedef void* SkimImage;
typedef void* SkimTimer;
typedef void* SkimSurface;

/* ============================================================================
 * Plain-data types (matching src/types.zig extern structs)
 * ========================================================================= */

typedef struct {
    float x;
    float y;
} SkimPoint;

typedef struct {
    float width;
    float height;
} SkimSize;

typedef struct {
    float x;
    float y;
    float w;
    float h;
} SkimRect;

typedef struct {
    float r;
    float g;
    float b;
    float a;
} SkimColor;

typedef struct {
    SkimRect frame;
    SkimRect work_area;
    float scale;
    bool is_primary;
    uint8_t _pad[3];
} SkimScreenInfo;

typedef struct {
    float width;
    float height;
    float ascent;
    float descent;
} SkimTextMetrics;

typedef struct {
    bool per_pixel_alpha_supported;
    bool exclude_from_capture_supported;
    bool hit_test_callback_supported;
    bool hit_regions_supported;
    bool is_wayland;
    uint8_t _pad[3];
} SkimCapabilities;

/* ============================================================================
 * Bitflags and enum values (matching src/types.zig)
 * ========================================================================= */

typedef uint32_t SkimWindowFlags;

enum {
    SKIM_WIN_BORDER               = 1u << 0,
    SKIM_WIN_TITLE                = 1u << 1,
    SKIM_WIN_MAXIMIZE             = 1u << 2,
    SKIM_WIN_MINIMIZE             = 1u << 3,
    SKIM_WIN_CLOSE                = 1u << 4,
    SKIM_WIN_RESIZABLE            = 1u << 5,
    SKIM_WIN_TRANSPARENT          = 1u << 6,
    SKIM_WIN_ALWAYS_ON_TOP        = 1u << 7,
    SKIM_WIN_EXCLUDE_FROM_CAPTURE = 1u << 8,
    SKIM_WIN_NO_SHADOW            = 1u << 9,
    SKIM_WIN_NON_ACTIVATING       = 1u << 10,
    SKIM_WIN_FULLSCREEN           = 1u << 11,
};

enum {
    SKIM_CURSOR_ARROW       = 0,
    SKIM_CURSOR_POINTER     = 1,
    SKIM_CURSOR_CROSSHAIR   = 2,
    SKIM_CURSOR_MOVE        = 3,
    SKIM_CURSOR_RESIZE_EW   = 4,
    SKIM_CURSOR_RESIZE_NS   = 5,
    SKIM_CURSOR_RESIZE_NWSE = 6,
    SKIM_CURSOR_RESIZE_NESW = 7,
    SKIM_CURSOR_IBEAM       = 8,
};

enum {
    SKIM_LINE_CAP_BUTT   = 0,
    SKIM_LINE_CAP_ROUND  = 1,
    SKIM_LINE_CAP_SQUARE = 2,
};

enum {
    SKIM_LINE_JOIN_MITER = 0,
    SKIM_LINE_JOIN_ROUND = 1,
    SKIM_LINE_JOIN_BEVEL = 2,
};

enum {
    SKIM_ALIGN_LEFT   = 0,
    SKIM_ALIGN_TOP    = 1,
    SKIM_ALIGN_CENTER = 2,
    SKIM_ALIGN_RIGHT  = 3,
    SKIM_ALIGN_BOTTOM = 4,
    SKIM_ALIGN_FILL   = 5,
};

enum {
    SKIM_MOUSE_LEFT   = 0,
    SKIM_MOUSE_RIGHT  = 1,
    SKIM_MOUSE_MIDDLE = 2,
    SKIM_MOUSE_NONE   = 3,
};

enum {
    SKIM_MOD_SHIFT   = 1u << 0,
    SKIM_MOD_CTRL    = 1u << 1,
    SKIM_MOD_ALT     = 1u << 2,
    SKIM_MOD_COMMAND = 1u << 3,
};

enum {
    SKIM_IMAGE_FILTER_LINEAR  = 0,
    SKIM_IMAGE_FILTER_NEAREST = 1,
};

enum {
    SKIM_FONT_STYLE_BOLD   = 1u << 0,
    SKIM_FONT_STYLE_ITALIC = 1u << 1,
};

/* ============================================================================
 * Callback signatures
 * ========================================================================= */

typedef void (*SkimTimerFn)(void* ctx);
typedef void (*SkimDispatchFn)(void* ctx);

typedef void (*SkimDrawFn)(void* ctx, SkimDrawCtx dc);
typedef void (*SkimMouseFn)(
    void* ctx,
    float x,
    float y,
    float lx,
    float ly,
    int32_t button,
    int32_t clicks,
    uint32_t modifiers
);
typedef void (*SkimVoidFn)(void* ctx);
typedef void (*SkimScrollFn)(void* ctx, float dx, float dy);
typedef void (*SkimKeyFn)(
    void* ctx,
    uint16_t key,
    uint32_t modifiers,
    const char* text,
    int32_t text_len
);
typedef void (*SkimFocusFn)(void* ctx, bool has_focus);
typedef void (*SkimResizeFn)(void* ctx, float width, float height);
typedef void (*SkimMovedFn)(void* ctx, float x, float y);
typedef bool (*SkimCloseFn)(void* ctx);
typedef void (*SkimEditCommitFn)(void* ctx, const char* text);
typedef bool (*SkimHitTestFn)(void* ctx, float x, float y);
typedef void (*SkimDpiChangeFn)(void* ctx, float scale);
typedef void (*SkimTextInputFn)(void* ctx, const char* text);
typedef void (*SkimImePreeditFn)(void* ctx, const char* text, uint32_t cursor_pos);

typedef struct {
    void* ctx;
    SkimDrawFn on_draw;
    SkimMouseFn on_mouse_down;
    SkimMouseFn on_mouse_up;
    SkimMouseFn on_mouse_drag;
    SkimMouseFn on_mouse_move;
    SkimVoidFn on_mouse_enter;
    SkimVoidFn on_mouse_exit;
    SkimScrollFn on_scroll;
    SkimKeyFn on_key_down;
    SkimKeyFn on_key_up;
    SkimFocusFn on_focus;
    SkimResizeFn on_resize;
    SkimMovedFn on_moved;
    SkimCloseFn on_close;
    SkimEditCommitFn on_edit_commit;
    SkimHitTestFn on_hit_test;
    SkimDpiChangeFn on_dpi_change;
    SkimTextInputFn on_text_input;
    SkimImePreeditFn on_ime_preedit;
} SkimWindowCallbacks;

/* ============================================================================
 * App, Timer, Screen
 * ========================================================================= */

void skim_os_app_init(bool accessory);
void skim_os_app_run(void);
void skim_os_app_quit(void);
float skim_os_app_dpi_scale(void);
float skim_os_app_ui_scale(void);
const char* skim_os_app_preferred_language(void);
bool skim_os_app_is_dark_mode(void);
void skim_os_dispatch_main(SkimDispatchFn cb, void* ctx);

SkimTimer skim_os_timer_start(uint32_t interval_ms, SkimTimerFn cb, void* ctx);
void skim_os_timer_stop(SkimTimer timer);

uint32_t skim_os_screen_count(void);
uint32_t skim_os_screen_list(SkimScreenInfo* out, uint32_t cap);

SkimCapabilities skim_os_capabilities(void);

/* ============================================================================
 * Window
 * ========================================================================= */

SkimWindow skim_os_window_create(
    const char* title,
    SkimWindowFlags flags,
    SkimRect frame,
    bool has_pos,
    const SkimWindowCallbacks* cbs
);
void skim_os_window_destroy(SkimWindow win);
void skim_os_window_set_title(SkimWindow win, const char* title);
void skim_os_window_set_frame(SkimWindow win, SkimRect frame);
SkimRect skim_os_window_get_frame(SkimWindow win);
SkimSize skim_os_window_get_client_size(SkimWindow win);
void skim_os_window_show(SkimWindow win);
void skim_os_window_hide(SkimWindow win);
void skim_os_window_center(SkimWindow win);
float skim_os_window_dpi_scale(SkimWindow win);
void skim_os_window_redraw(SkimWindow win);
void skim_os_window_redraw_rect(SkimWindow win, SkimRect rect);
void skim_os_window_set_opacity(SkimWindow win, float alpha);
void skim_os_window_set_icon(SkimWindow win, uint32_t width, uint32_t height, const uint8_t* rgba);
void skim_os_window_focus(SkimWindow win);
void skim_os_window_set_cursor(SkimWindow win, uint8_t shape);

/**
 * Configure input hit-testing regions (logical coordinates).
 * - count < 0:  clear regions, restore full-window interception (default).
 * - count == 0: full click-through (no regions intercept pointer input).
 * - count > 0:  intercept pointer input only inside `regions[0..count)`.
 */
void skim_os_window_set_hit_regions(SkimWindow win, const SkimRect* regions, int32_t count);

void skim_os_window_begin_text_edit(SkimWindow win, SkimRect rect, const char* text);
void skim_os_window_end_text_edit(SkimWindow win);
void skim_os_window_begin_ime(SkimWindow win, SkimRect rect);
void skim_os_window_set_ime_rect(SkimWindow win, SkimRect rect);
void skim_os_window_end_ime(SkimWindow win);
SkimCapabilities skim_os_window_capabilities(SkimWindow win);

/* ============================================================================
 * Image
 * ========================================================================= */

SkimImage skim_os_image_from_rgba(
    uint32_t width,
    uint32_t height,
    uint32_t stride,
    const uint8_t* rgba
);
void skim_os_image_destroy(SkimImage img);

/* ============================================================================
 * Offscreen Surface (unpremultiplied RGBA8 pixel readback)
 * ========================================================================= */

SkimSurface skim_os_surface_create(uint32_t logical_w, uint32_t logical_h, float scale);
SkimDrawCtx skim_os_surface_begin_draw(SkimSurface surface);
void skim_os_surface_end_draw(SkimSurface surface);
bool skim_os_surface_copy_rgba(SkimSurface surface, uint8_t* dst, uint32_t dst_stride);
void skim_os_surface_destroy(SkimSurface surface);

/* ============================================================================
 * DrawContext (valid only during on_draw callback)
 * ========================================================================= */

float skim_os_draw_get_width(SkimDrawCtx dc);
float skim_os_draw_get_height(SkimDrawCtx dc);
SkimRect skim_os_draw_dirty_rect(SkimDrawCtx dc);
void skim_os_draw_clear_rect(SkimDrawCtx dc, float x, float y, float w, float h);

/* Fill */
void skim_os_draw_fill_color(SkimDrawCtx dc, float r, float g, float b, float a);
void skim_os_draw_fill_rect(SkimDrawCtx dc, float x, float y, float w, float h);
void skim_os_draw_fill_circle(SkimDrawCtx dc, float cx, float cy, float radius);
void skim_os_draw_fill_ellipse(SkimDrawCtx dc, float cx, float cy, float rx, float ry);
void skim_os_draw_fill_round_rect(SkimDrawCtx dc, float x, float y, float w, float h, float radius);
void skim_os_draw_shadow_round_rect(
    SkimDrawCtx dc,
    float x,
    float y,
    float w,
    float h,
    float radius,
    float blur,
    float offset_x,
    float offset_y,
    float r,
    float g,
    float b,
    float a
);

/* Stroke */
void skim_os_draw_stroke_color(SkimDrawCtx dc, float r, float g, float b, float a);
void skim_os_draw_line_width(SkimDrawCtx dc, float width);
void skim_os_draw_line_cap(SkimDrawCtx dc, uint8_t cap);
void skim_os_draw_line_join(SkimDrawCtx dc, uint8_t join);
void skim_os_draw_line_dash(SkimDrawCtx dc, const float* dashes, uint32_t count, float offset);
void skim_os_draw_stroke_line(SkimDrawCtx dc, float x0, float y0, float x1, float y1);
void skim_os_draw_stroke_rect(SkimDrawCtx dc, float x, float y, float w, float h);
void skim_os_draw_stroke_circle(SkimDrawCtx dc, float cx, float cy, float radius);
void skim_os_draw_stroke_ellipse(SkimDrawCtx dc, float cx, float cy, float rx, float ry);
void skim_os_draw_stroke_round_rect(SkimDrawCtx dc, float x, float y, float w, float h, float radius);

/* Path */
void skim_os_draw_path_begin(SkimDrawCtx dc);
void skim_os_draw_path_move_to(SkimDrawCtx dc, float x, float y);
void skim_os_draw_path_line_to(SkimDrawCtx dc, float x, float y);
void skim_os_draw_path_curve_to(SkimDrawCtx dc, float cx1, float cy1, float cx2, float cy2, float x, float y);
void skim_os_draw_path_close(SkimDrawCtx dc);
void skim_os_draw_path_fill(SkimDrawCtx dc);
void skim_os_draw_path_stroke(SkimDrawCtx dc);
void skim_os_draw_path_fill_stroke(SkimDrawCtx dc);

/* Graphics state / transforms / clip */
void skim_os_draw_save(SkimDrawCtx dc);
void skim_os_draw_restore(SkimDrawCtx dc);
void skim_os_draw_translate(SkimDrawCtx dc, float tx, float ty);
void skim_os_draw_scale(SkimDrawCtx dc, float sx, float sy);
void skim_os_draw_rotate(SkimDrawCtx dc, float radians);
void skim_os_draw_clip_rect(SkimDrawCtx dc, float x, float y, float w, float h);
void skim_os_draw_clip_round_rect(SkimDrawCtx dc, float x, float y, float w, float h, float radius);

/* Linear gradient (up to 16 stops; comps = n * 4 RGBA floats, stops may be NULL) */
void skim_os_draw_fill_linear_gradient(
    SkimDrawCtx dc,
    float x0,
    float y0,
    float x1,
    float y1,
    const float* comps,
    const float* stops,
    uint32_t n
);

/* Text */
void skim_os_draw_font(SkimDrawCtx dc, const char* family, float size);
void skim_os_draw_font_styled(SkimDrawCtx dc, const char* family, float size, uint8_t style_flags);
void skim_os_draw_text_color(SkimDrawCtx dc, float r, float g, float b, float a);
void skim_os_draw_text_align(SkimDrawCtx dc, uint8_t h_align, uint8_t v_align);
void skim_os_draw_text(SkimDrawCtx dc, const char* str, float x, float y);
SkimTextMetrics skim_os_draw_measure_text(SkimDrawCtx dc, const char* str);

/* Image */
void skim_os_draw_image_filter(SkimDrawCtx dc, uint8_t filter);
void skim_os_draw_image(SkimDrawCtx dc, SkimImage img, float x, float y);
void skim_os_draw_image_rect(SkimDrawCtx dc, SkimImage img, SkimRect src, SkimRect dst);

#ifdef __cplusplus
}
#endif

#endif /* SKIM_ABI_H */
