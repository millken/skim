/**
 * draw.c — Cairo + PangoCairo DrawContext implementation.
 */

#include "skim_linux_internal.h"

#include <glib.h>
#include <math.h>
#include <pango/pangocairo.h>
#include <string.h>

#ifndef SKIM_PI
#define SKIM_PI 3.14159265358979323846
#endif

static inline SkimDrawCtxImpl* skim_dc(SkimDrawCtx handle) {
    SkimDrawCtxImpl* dc = (SkimDrawCtxImpl*)handle;
    if (!dc || !dc->valid || !dc->cr) return NULL;
    return dc;
}

static inline void use_fill(SkimDrawCtxImpl* dc) {
    cairo_set_source_rgba(dc->cr, dc->state.fill_r, dc->state.fill_g, dc->state.fill_b, dc->state.fill_a);
}

static inline void use_stroke(SkimDrawCtxImpl* dc) {
    cairo_set_source_rgba(dc->cr, dc->state.stroke_r, dc->state.stroke_g, dc->state.stroke_b, dc->state.stroke_a);
    cairo_set_line_width(dc->cr, dc->state.line_width);
}

void skim_lin_dc_init(SkimDrawCtxImpl* dc, cairo_t* cr, double width, double height, SkimRect dirty) {
    memset(dc, 0, sizeof(*dc));
    dc->cr = cr;
    dc->valid = (cr != NULL);
    dc->width = width;
    dc->height = height;
    dc->dirty = dirty;
    dc->state.fill_r = 0.0;
    dc->state.fill_g = 0.0;
    dc->state.fill_b = 0.0;
    dc->state.fill_a = 1.0;
    dc->state.stroke_r = 0.0;
    dc->state.stroke_g = 0.0;
    dc->state.stroke_b = 0.0;
    dc->state.stroke_a = 1.0;
    dc->state.line_width = 1.0;
    dc->state.font_family[0] = '\0';
    dc->state.font_size = 13.0;
    dc->state.text_r = 0.0;
    dc->state.text_g = 0.0;
    dc->state.text_b = 0.0;
    dc->state.text_a = 1.0;
    dc->state.h_align = SKIM_ALIGN_LEFT;
    dc->state.v_align = SKIM_ALIGN_TOP;
    dc->state_depth = 0;
}

void skim_lin_dc_invalidate(SkimDrawCtxImpl* dc) {
    if (!dc) return;
    while (dc->cr && dc->state_depth > 0) {
        dc->state_depth--;
        cairo_restore(dc->cr);
    }
    dc->valid = false;
    dc->cr = NULL;
}

float skim_os_draw_get_width(SkimDrawCtx dc) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    return c ? (float)c->width : 0.0f;
}

float skim_os_draw_get_height(SkimDrawCtx dc) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    return c ? (float)c->height : 0.0f;
}

SkimRect skim_os_draw_dirty_rect(SkimDrawCtx dc) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) {
        SkimRect empty = {0.0f, 0.0f, 0.0f, 0.0f};
        return empty;
    }
    return c->dirty;
}

void skim_os_draw_clear_rect(SkimDrawCtx dc, float x, float y, float w, float h) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c || w <= 0.0f || h <= 0.0f) return;
    cairo_save(c->cr);
    cairo_set_operator(c->cr, CAIRO_OPERATOR_CLEAR);
    cairo_new_path(c->cr);
    cairo_rectangle(c->cr, x, y, w, h);
    cairo_fill(c->cr);
    cairo_restore(c->cr);
}

/* ---- Fill --------------------------------------------------------------- */

void skim_os_draw_fill_color(SkimDrawCtx dc, float r, float g, float b, float a) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    c->state.fill_r = r;
    c->state.fill_g = g;
    c->state.fill_b = b;
    c->state.fill_a = a;
}

void skim_os_draw_fill_rect(SkimDrawCtx dc, float x, float y, float w, float h) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c || w <= 0.0f || h <= 0.0f) return;
    use_fill(c);
    cairo_new_path(c->cr);
    cairo_rectangle(c->cr, x, y, w, h);
    cairo_fill(c->cr);
}

void skim_os_draw_fill_circle(SkimDrawCtx dc, float cx, float cy, float radius) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c || radius <= 0.0f) return;
    use_fill(c);
    cairo_new_path(c->cr);
    cairo_arc(c->cr, cx, cy, radius, 0.0, 2.0 * SKIM_PI);
    cairo_fill(c->cr);
}

void skim_os_draw_fill_ellipse(SkimDrawCtx dc, float cx, float cy, float rx, float ry) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c || rx <= 0.0f || ry <= 0.0f) return;
    use_fill(c);
    cairo_save(c->cr);
    cairo_translate(c->cr, cx, cy);
    cairo_scale(c->cr, rx, ry);
    cairo_new_path(c->cr);
    cairo_arc(c->cr, 0.0, 0.0, 1.0, 0.0, 2.0 * SKIM_PI);
    cairo_restore(c->cr);
    cairo_fill(c->cr);
}

static void round_rect_path(cairo_t* cr, double x, double y, double w, double h, double r) {
    if (r < 0.0) r = 0.0;
    double max_r = (w < h ? w : h) * 0.5;
    if (r > max_r) r = max_r;
    cairo_new_sub_path(cr);
    cairo_arc(cr, x + w - r, y + r, r, -SKIM_PI * 0.5, 0.0);
    cairo_arc(cr, x + w - r, y + h - r, r, 0.0, SKIM_PI * 0.5);
    cairo_arc(cr, x + r, y + h - r, r, SKIM_PI * 0.5, SKIM_PI);
    cairo_arc(cr, x + r, y + r, r, SKIM_PI, 1.5 * SKIM_PI);
    cairo_close_path(cr);
}

void skim_os_draw_fill_round_rect(SkimDrawCtx dc, float x, float y, float w, float h, float radius) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c || w <= 0.0f || h <= 0.0f) return;
    use_fill(c);
    cairo_new_path(c->cr);
    round_rect_path(c->cr, x, y, w, h, radius);
    cairo_fill(c->cr);
}

/* ---- Stroke ------------------------------------------------------------- */

void skim_os_draw_stroke_color(SkimDrawCtx dc, float r, float g, float b, float a) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    c->state.stroke_r = r;
    c->state.stroke_g = g;
    c->state.stroke_b = b;
    c->state.stroke_a = a;
}

void skim_os_draw_line_width(SkimDrawCtx dc, float width) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    c->state.line_width = width;
}

void skim_os_draw_stroke_line(SkimDrawCtx dc, float x0, float y0, float x1, float y1) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    use_stroke(c);
    cairo_new_path(c->cr);
    cairo_move_to(c->cr, x0, y0);
    cairo_line_to(c->cr, x1, y1);
    cairo_stroke(c->cr);
}

void skim_os_draw_stroke_rect(SkimDrawCtx dc, float x, float y, float w, float h) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c || w <= 0.0f || h <= 0.0f) return;
    use_stroke(c);
    cairo_new_path(c->cr);
    cairo_rectangle(c->cr, x, y, w, h);
    cairo_stroke(c->cr);
}

void skim_os_draw_stroke_circle(SkimDrawCtx dc, float cx, float cy, float radius) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c || radius <= 0.0f) return;
    use_stroke(c);
    cairo_new_path(c->cr);
    cairo_arc(c->cr, cx, cy, radius, 0.0, 2.0 * SKIM_PI);
    cairo_stroke(c->cr);
}

void skim_os_draw_stroke_ellipse(SkimDrawCtx dc, float cx, float cy, float rx, float ry) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c || rx <= 0.0f || ry <= 0.0f) return;
    cairo_save(c->cr);
    cairo_translate(c->cr, cx, cy);
    cairo_scale(c->cr, rx, ry);
    cairo_new_path(c->cr);
    cairo_arc(c->cr, 0.0, 0.0, 1.0, 0.0, 2.0 * SKIM_PI);
    cairo_restore(c->cr);
    use_stroke(c);
    cairo_stroke(c->cr);
}

void skim_os_draw_stroke_round_rect(SkimDrawCtx dc, float x, float y, float w, float h, float radius) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c || w <= 0.0f || h <= 0.0f) return;
    use_stroke(c);
    cairo_new_path(c->cr);
    round_rect_path(c->cr, x, y, w, h, radius);
    cairo_stroke(c->cr);
}

/* ---- Path --------------------------------------------------------------- */

void skim_os_draw_path_begin(SkimDrawCtx dc) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    cairo_new_path(c->cr);
}

void skim_os_draw_path_move_to(SkimDrawCtx dc, float x, float y) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    cairo_move_to(c->cr, x, y);
}

void skim_os_draw_path_line_to(SkimDrawCtx dc, float x, float y) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    cairo_line_to(c->cr, x, y);
}

void skim_os_draw_path_curve_to(SkimDrawCtx dc, float cx1, float cy1, float cx2, float cy2, float x, float y) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    cairo_curve_to(c->cr, cx1, cy1, cx2, cy2, x, y);
}

void skim_os_draw_path_close(SkimDrawCtx dc) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    cairo_close_path(c->cr);
}

void skim_os_draw_path_fill(SkimDrawCtx dc) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    use_fill(c);
    cairo_fill(c->cr);
}

void skim_os_draw_path_stroke(SkimDrawCtx dc) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    use_stroke(c);
    cairo_stroke(c->cr);
}

void skim_os_draw_path_fill_stroke(SkimDrawCtx dc) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    use_fill(c);
    cairo_fill_preserve(c->cr);
    use_stroke(c);
    cairo_stroke(c->cr);
}

/* ---- State / transforms / clip ------------------------------------------ */

void skim_os_draw_save(SkimDrawCtx dc) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    cairo_save(c->cr);
    if (c->state_depth < SKIM_DRAW_STATE_MAX) {
        c->state_stack[c->state_depth] = c->state;
    }
    c->state_depth++;
}

void skim_os_draw_restore(SkimDrawCtx dc) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c || c->state_depth <= 0) return;
    c->state_depth--;
    if (c->state_depth < SKIM_DRAW_STATE_MAX) {
        c->state = c->state_stack[c->state_depth];
    }
    cairo_restore(c->cr);
}

void skim_os_draw_translate(SkimDrawCtx dc, float tx, float ty) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    cairo_translate(c->cr, tx, ty);
}

void skim_os_draw_scale(SkimDrawCtx dc, float sx, float sy) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    cairo_scale(c->cr, sx, sy);
}

void skim_os_draw_rotate(SkimDrawCtx dc, float radians) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    cairo_rotate(c->cr, radians);
}

void skim_os_draw_clip_rect(SkimDrawCtx dc, float x, float y, float w, float h) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    cairo_new_path(c->cr);
    cairo_rectangle(c->cr, x, y, w, h);
    cairo_clip(c->cr);
}

/* ---- Gradient ----------------------------------------------------------- */

void skim_os_draw_fill_linear_gradient(
    SkimDrawCtx dc,
    float x0,
    float y0,
    float x1,
    float y1,
    const float* comps,
    const float* stops,
    uint32_t n
) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c || !comps || n == 0) return;
    if (n > 16) n = 16;

    cairo_pattern_t* pat = cairo_pattern_create_linear(x0, y0, x1, y1);
    if (!pat) return;

    for (uint32_t i = 0; i < n; ++i) {
        double off = stops ? (double)stops[i] : (n > 1 ? (double)i / (double)(n - 1) : 0.0);
        cairo_pattern_add_color_stop_rgba(
            pat,
            off,
            comps[i * 4 + 0],
            comps[i * 4 + 1],
            comps[i * 4 + 2],
            comps[i * 4 + 3]
        );
    }

    cairo_save(c->cr);
    cairo_set_source(c->cr, pat);
    cairo_paint(c->cr);
    cairo_restore(c->cr);
    cairo_pattern_destroy(pat);
}

/* ---- Text --------------------------------------------------------------- */

static PangoFontDescription* make_font_desc(const SkimDrawCtxImpl* c) {
    PangoFontDescription* fd = pango_font_description_new();
    if (c->state.font_family[0] != '\0') {
        pango_font_description_set_family(fd, c->state.font_family);
    }
    double size = c->state.font_size > 0.0 ? c->state.font_size : 13.0;
    pango_font_description_set_absolute_size(fd, size * PANGO_SCALE);
    return fd;
}

void skim_os_draw_font(SkimDrawCtx dc, const char* family, float size) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    if (family && family[0] != '\0') {
        g_strlcpy(c->state.font_family, family, sizeof(c->state.font_family));
    } else {
        c->state.font_family[0] = '\0';
    }
    c->state.font_size = size > 0.0f ? (double)size : 13.0;
}

void skim_os_draw_text_color(SkimDrawCtx dc, float r, float g, float b, float a) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    c->state.text_r = r;
    c->state.text_g = g;
    c->state.text_b = b;
    c->state.text_a = a;
}

void skim_os_draw_text_align(SkimDrawCtx dc, uint8_t h_align, uint8_t v_align) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    c->state.h_align = h_align;
    c->state.v_align = v_align;
}

void skim_os_draw_text(SkimDrawCtx dc, const char* str, float x, float y) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c || !str) return;

    PangoLayout* layout = pango_cairo_create_layout(c->cr);
    pango_layout_set_text(layout, str, -1);

    PangoFontDescription* fd = make_font_desc(c);
    pango_layout_set_font_description(layout, fd);
    pango_font_description_free(fd);

    int pw = 0, ph = 0;
    pango_layout_get_pixel_size(layout, &pw, &ph);

    double tx = x;
    double ty = y;
    if (c->state.h_align == SKIM_ALIGN_CENTER) {
        tx -= pw * 0.5;
    } else if (c->state.h_align == SKIM_ALIGN_RIGHT) {
        tx -= pw;
    }
    if (c->state.v_align == SKIM_ALIGN_CENTER) {
        ty -= ph * 0.5;
    } else if (c->state.v_align == SKIM_ALIGN_BOTTOM) {
        ty -= ph;
    }

    cairo_save(c->cr);
    cairo_set_source_rgba(c->cr, c->state.text_r, c->state.text_g, c->state.text_b, c->state.text_a);
    cairo_move_to(c->cr, tx, ty);
    pango_cairo_show_layout(c->cr, layout);
    cairo_restore(c->cr);

    g_object_unref(layout);
}

SkimTextMetrics skim_os_draw_measure_text(SkimDrawCtx dc, const char* str) {
    SkimTextMetrics m = {0.0f, 0.0f, 0.0f, 0.0f};
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c || !str) return m;

    PangoLayout* layout = pango_cairo_create_layout(c->cr);
    pango_layout_set_text(layout, str, -1);

    PangoFontDescription* fd = make_font_desc(c);
    pango_layout_set_font_description(layout, fd);

    PangoRectangle logical = {0, 0, 0, 0};
    pango_layout_get_pixel_extents(layout, NULL, &logical);
    m.width = (float)logical.width;
    m.height = (float)logical.height;

    PangoContext* pctx = pango_layout_get_context(layout);
    PangoFontMetrics* fm = pango_context_get_metrics(pctx, fd, NULL);
    if (fm) {
        m.ascent = (float)pango_font_metrics_get_ascent(fm) / (float)PANGO_SCALE;
        m.descent = (float)pango_font_metrics_get_descent(fm) / (float)PANGO_SCALE;
        pango_font_metrics_unref(fm);
    }

    pango_font_description_free(fd);
    g_object_unref(layout);
    return m;
}

/* ---- Image -------------------------------------------------------------- */

void skim_os_draw_image(SkimDrawCtx dc, SkimImage img, float x, float y) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    SkimImageImpl* im = (SkimImageImpl*)img;
    if (!c || !im || !im->surface) return;

    cairo_save(c->cr);
    cairo_set_source_surface(c->cr, im->surface, x, y);
    cairo_paint(c->cr);
    cairo_restore(c->cr);
}

void skim_os_draw_image_rect(SkimDrawCtx dc, SkimImage img, SkimRect src, SkimRect dst) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    SkimImageImpl* im = (SkimImageImpl*)img;
    if (!c || !im || !im->surface) return;
    if (src.w <= 0.0f || src.h <= 0.0f || dst.w <= 0.0f || dst.h <= 0.0f) return;

    cairo_save(c->cr);
    cairo_new_path(c->cr);
    cairo_rectangle(c->cr, dst.x, dst.y, dst.w, dst.h);
    cairo_clip(c->cr);

    double sx = (double)dst.w / (double)src.w;
    double sy = (double)dst.h / (double)src.h;
    cairo_translate(c->cr, dst.x, dst.y);
    cairo_scale(c->cr, sx, sy);
    cairo_set_source_surface(c->cr, im->surface, -src.x, -src.y);
    cairo_pattern_t* pat = cairo_get_source(c->cr);
    if (pat) {
        cairo_pattern_set_filter(pat, CAIRO_FILTER_NEAREST);
        cairo_pattern_set_extend(pat, CAIRO_EXTEND_PAD);
    }
    cairo_paint(c->cr);
    cairo_restore(c->cr);
}
