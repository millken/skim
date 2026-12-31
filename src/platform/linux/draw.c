/**
 * draw.c — Cairo + PangoCairo DrawContext implementation.
 */

#include "skim_linux_internal.h"

#include <glib.h>
#include <math.h>
#include <pango/pangocairo.h>
#include <stdlib.h>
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

static inline cairo_line_cap_t to_cairo_cap(uint8_t cap) {
    switch (cap) {
        case SKIM_LINE_CAP_ROUND:  return CAIRO_LINE_CAP_ROUND;
        case SKIM_LINE_CAP_SQUARE: return CAIRO_LINE_CAP_SQUARE;
        default:                   return CAIRO_LINE_CAP_BUTT;
    }
}

static inline cairo_line_join_t to_cairo_join(uint8_t join) {
    switch (join) {
        case SKIM_LINE_JOIN_ROUND: return CAIRO_LINE_JOIN_ROUND;
        case SKIM_LINE_JOIN_BEVEL: return CAIRO_LINE_JOIN_BEVEL;
        default:                   return CAIRO_LINE_JOIN_MITER;
    }
}

static inline void use_stroke(SkimDrawCtxImpl* dc) {
    cairo_set_source_rgba(dc->cr, dc->state.stroke_r, dc->state.stroke_g, dc->state.stroke_b, dc->state.stroke_a);
    cairo_set_line_width(dc->cr, dc->state.line_width);
    cairo_set_line_cap(dc->cr, to_cairo_cap(dc->state.line_cap));
    cairo_set_line_join(dc->cr, to_cairo_join(dc->state.line_join));
    if (dc->state.dash_count > 0) {
        cairo_set_dash(dc->cr, dc->state.dash_pattern, (int)dc->state.dash_count, dc->state.dash_offset);
    } else {
        cairo_set_dash(dc->cr, NULL, 0, 0.0);
    }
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
    dc->state.line_cap = SKIM_LINE_CAP_BUTT;
    dc->state.line_join = SKIM_LINE_JOIN_MITER;
    dc->state.dash_count = 0;
    dc->state.dash_offset = 0.0;
    dc->state.font_family[0] = '\0';
    dc->state.font_size = 13.0;
    dc->state.font_style = 0;
    dc->state.image_filter = SKIM_IMAGE_FILTER_LINEAR;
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

static float rounded_rect_sdf(float px, float py, float half_w, float half_h, float radius) {
    float qx = fabsf(px) - (half_w - radius);
    float qy = fabsf(py) - (half_h - radius);
    float ox = qx > 0.0f ? qx : 0.0f;
    float oy = qy > 0.0f ? qy : 0.0f;
    float outside = sqrtf(ox * ox + oy * oy);
    float inside = fminf(fmaxf(qx, qy), 0.0f);
    return outside + inside - radius;
}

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
) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c || w <= 0.0f || h <= 0.0f || a <= 0.0f) return;

    float max_r = (w < h ? w : h) * 0.5f;
    float rad = radius;
    if (rad < 0.0f) rad = 0.0f;
    if (rad > max_r) rad = max_r;

    float bl = blur;
    if (bl < 0.0f) bl = 0.0f;
    if (bl > 64.0f) bl = 64.0f;

    float sx = x + offset_x;
    float sy = y + offset_y;
    if (bl <= 0.5f) {
        cairo_save(c->cr);
        cairo_set_source_rgba(c->cr, r, g, b, a);
        cairo_new_path(c->cr);
        round_rect_path(c->cr, sx, sy, w, h, rad);
        cairo_fill(c->cr);
        cairo_restore(c->cr);
        return;
    }

    double dsx = 1.0, dsy = 1.0;
    cairo_surface_t* target = cairo_get_target(c->cr);
    if (target) {
        cairo_surface_get_device_scale(target, &dsx, &dsy);
    }
    if (dsx < 1.0) dsx = 1.0;
    if (dsy < 1.0) dsy = 1.0;
    if (dsx > 4.0) dsx = 4.0;
    if (dsy > 4.0) dsy = 4.0;

    float sigma = bl * 0.5f;
    float pad = ceilf(sigma * 3.0f);
    float inv_sqrt2_sigma = 1.0f / (sigma * 1.41421356f);
    float cutoff = sigma * 3.0f;

    float logical_w = w + pad * 2.0f;
    float logical_h = h + pad * 2.0f;
    int surf_w = (int)ceil((double)logical_w * dsx);
    int surf_h = (int)ceil((double)logical_h * dsy);
    if (surf_w <= 0 || surf_h <= 0 || surf_w > 2048 || surf_h > 2048) return;

    cairo_surface_t* surf = cairo_image_surface_create(CAIRO_FORMAT_A8, surf_w, surf_h);
    if (cairo_surface_status(surf) != CAIRO_STATUS_SUCCESS) {
        cairo_surface_destroy(surf);
        return;
    }
    cairo_surface_set_device_scale(surf, dsx, dsy);

    unsigned char* data = cairo_image_surface_get_data(surf);
    int stride = cairo_image_surface_get_stride(surf);
    float half_w = w * 0.5f;
    float half_h = h * 0.5f;
    float cx = pad + half_w;
    float cy = pad + half_h;

    for (int py = 0; py < surf_h; py++) {
        unsigned char* row = data + py * stride;
        float dy = (float)(((double)py + 0.5) / dsy) - cy;
        for (int px = 0; px < surf_w; px++) {
            float dx = (float)(((double)px + 0.5) / dsx) - cx;
            float d = rounded_rect_sdf(dx, dy, half_w, half_h, rad);
            if (d <= -cutoff) {
                row[px] = 255;
            } else if (d >= cutoff) {
                row[px] = 0;
            } else {
                float cov = 0.5f * erfcf(d * inv_sqrt2_sigma);
                if (cov < 0.0f) cov = 0.0f;
                if (cov > 1.0f) cov = 1.0f;
                row[px] = (unsigned char)(cov * 255.0f + 0.5f);
            }
        }
    }

    cairo_surface_mark_dirty(surf);
    cairo_save(c->cr);
    cairo_set_source_rgba(c->cr, r, g, b, a);
    cairo_mask_surface(c->cr, surf, sx - pad, sy - pad);
    cairo_restore(c->cr);
    cairo_surface_destroy(surf);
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

void skim_os_draw_line_cap(SkimDrawCtx dc, uint8_t cap) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    c->state.line_cap = cap;
}

void skim_os_draw_line_join(SkimDrawCtx dc, uint8_t join) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    c->state.line_join = join;
}

void skim_os_draw_line_dash(SkimDrawCtx dc, const float* dashes, uint32_t count, float offset) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    if (!dashes || count == 0) {
        c->state.dash_count = 0;
        c->state.dash_offset = 0.0;
        return;
    }
    uint32_t n = count > 16 ? 16 : count;
    for (uint32_t i = 0; i < n; i++) {
        c->state.dash_pattern[i] = dashes[i] > 0.0f ? (double)dashes[i] : 0.0;
    }
    c->state.dash_count = n;
    c->state.dash_offset = (double)offset;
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

void skim_os_draw_clip_round_rect(SkimDrawCtx dc, float x, float y, float w, float h, float radius) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    cairo_new_path(c->cr);
    if (w <= 0.0f || h <= 0.0f) {
        cairo_rectangle(c->cr, x, y, 0.0, 0.0);
    } else {
        round_rect_path(c->cr, x, y, w, h, radius);
    }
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
    if (c->state.font_style & SKIM_FONT_STYLE_BOLD) {
        pango_font_description_set_weight(fd, PANGO_WEIGHT_BOLD);
    }
    if (c->state.font_style & SKIM_FONT_STYLE_ITALIC) {
        pango_font_description_set_style(fd, PANGO_STYLE_ITALIC);
    }
    return fd;
}

void skim_os_draw_font(SkimDrawCtx dc, const char* family, float size) {
    skim_os_draw_font_styled(dc, family, size, 0);
}

void skim_os_draw_font_styled(SkimDrawCtx dc, const char* family, float size, uint8_t style_flags) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    if (family && family[0] != '\0') {
        g_strlcpy(c->state.font_family, family, sizeof(c->state.font_family));
    } else {
        c->state.font_family[0] = '\0';
    }
    c->state.font_size = size > 0.0f ? (double)size : 13.0;
    c->state.font_style = style_flags;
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

    double ux = tx;
    double uy = ty;
    cairo_user_to_device(c->cr, &ux, &uy);
    ux = floor(ux + 0.5);
    uy = floor(uy + 0.5);
    cairo_device_to_user(c->cr, &ux, &uy);

    cairo_save(c->cr);
    cairo_set_source_rgba(c->cr, c->state.text_r, c->state.text_g, c->state.text_b, c->state.text_a);
    cairo_move_to(c->cr, ux, uy);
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

static inline cairo_filter_t to_cairo_filter(uint8_t filter) {
    return (filter == SKIM_IMAGE_FILTER_NEAREST) ? CAIRO_FILTER_NEAREST : CAIRO_FILTER_BILINEAR;
}

void skim_os_draw_image_filter(SkimDrawCtx dc, uint8_t filter) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    if (!c) return;
    c->state.image_filter = (filter == SKIM_IMAGE_FILTER_NEAREST)
        ? SKIM_IMAGE_FILTER_NEAREST
        : SKIM_IMAGE_FILTER_LINEAR;
}

void skim_os_draw_image(SkimDrawCtx dc, SkimImage img, float x, float y) {
    SkimDrawCtxImpl* c = skim_dc(dc);
    SkimImageImpl* im = (SkimImageImpl*)img;
    if (!c || !im || !im->surface) return;

    cairo_save(c->cr);
    cairo_set_source_surface(c->cr, im->surface, x, y);
    cairo_pattern_t* pat = cairo_get_source(c->cr);
    if (pat) {
        cairo_pattern_set_filter(pat, to_cairo_filter(c->state.image_filter));
    }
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

    cairo_surface_t* sub = NULL;
    bool in_bounds = (src.x >= 0.0f && src.y >= 0.0f &&
                      src.x + src.w <= (float)im->width &&
                      src.y + src.h <= (float)im->height);
    bool is_aligned = (floorf(src.x) == src.x && floorf(src.y) == src.y &&
                       floorf(src.w) == src.w && floorf(src.h) == src.h);
    bool is_sub = in_bounds && is_aligned &&
                  (src.x > 0.0f || src.y > 0.0f ||
                   src.w < (float)im->width || src.h < (float)im->height);
    if (is_sub) {
        sub = cairo_surface_create_for_rectangle(im->surface, src.x, src.y, src.w, src.h);
    }
    if (sub && cairo_surface_status(sub) == CAIRO_STATUS_SUCCESS) {
        cairo_set_source_surface(c->cr, sub, 0.0, 0.0);
    } else {
        cairo_set_source_surface(c->cr, im->surface, -src.x, -src.y);
    }
    cairo_pattern_t* pat = cairo_get_source(c->cr);
    if (pat) {
        cairo_pattern_set_filter(pat, to_cairo_filter(c->state.image_filter));
        cairo_pattern_set_extend(pat, CAIRO_EXTEND_PAD);
    }
    cairo_paint(c->cr);
    cairo_restore(c->cr);
    if (sub) {
        cairo_surface_destroy(sub);
    }
}

/* ============================================================================
 * Offscreen Surface (Cairo ImageSurface -> unpremultiplied RGBA8)
 * ========================================================================= */

typedef struct {
    cairo_surface_t* surface;
    cairo_t* cr;
    SkimDrawCtxImpl dc;
    uint32_t logical_w;
    uint32_t logical_h;
    uint32_t phys_w;
    uint32_t phys_h;
    float scale;
} SkimSurfaceImpl;

static uint32_t skim_lin_calc_phys(uint32_t logical, float scale) {
    float v = (float)logical * scale;
    int32_t p = (int32_t)lroundf(v);
    return p > 0 ? (uint32_t)p : 1u;
}

SkimSurface skim_os_surface_create(uint32_t logical_w, uint32_t logical_h, float scale) {
    if (logical_w == 0 || logical_h == 0) return NULL;
    float s = scale > 0.0f ? scale : 1.0f;
    uint32_t phys_w = skim_lin_calc_phys(logical_w, s);
    uint32_t phys_h = skim_lin_calc_phys(logical_h, s);

    cairo_surface_t* surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)phys_w, (int)phys_h);
    if (!surface || cairo_surface_status(surface) != CAIRO_STATUS_SUCCESS) {
        if (surface) cairo_surface_destroy(surface);
        return NULL;
    }
    cairo_surface_set_device_scale(surface, (double)s, (double)s);

    cairo_t* cr = cairo_create(surface);
    if (!cr || cairo_status(cr) != CAIRO_STATUS_SUCCESS) {
        if (cr) cairo_destroy(cr);
        cairo_surface_destroy(surface);
        return NULL;
    }

    SkimSurfaceImpl* impl = (SkimSurfaceImpl*)calloc(1, sizeof(SkimSurfaceImpl));
    if (!impl) {
        cairo_destroy(cr);
        cairo_surface_destroy(surface);
        return NULL;
    }
    impl->surface = surface;
    impl->cr = cr;
    impl->logical_w = logical_w;
    impl->logical_h = logical_h;
    impl->phys_w = phys_w;
    impl->phys_h = phys_h;
    impl->scale = s;
    return impl;
}

SkimDrawCtx skim_os_surface_begin_draw(SkimSurface surface) {
    SkimSurfaceImpl* impl = (SkimSurfaceImpl*)surface;
    if (!impl || !impl->cr) return NULL;
    SkimRect dirty = {0.0f, 0.0f, (float)impl->logical_w, (float)impl->logical_h};
    skim_lin_dc_init(&impl->dc, impl->cr, (double)impl->logical_w, (double)impl->logical_h, dirty);
    return (SkimDrawCtx)&impl->dc;
}

void skim_os_surface_end_draw(SkimSurface surface) {
    SkimSurfaceImpl* impl = (SkimSurfaceImpl*)surface;
    if (!impl) return;
    skim_lin_dc_invalidate(&impl->dc);
    if (impl->surface) {
        cairo_surface_flush(impl->surface);
    }
}

bool skim_os_surface_copy_rgba(SkimSurface surface, uint8_t* dst, uint32_t dst_stride) {
    SkimSurfaceImpl* impl = (SkimSurfaceImpl*)surface;
    if (!impl || !impl->surface || !dst) return false;
    uint32_t row_bytes = impl->phys_w * 4u;
    if (dst_stride < row_bytes) return false;

    cairo_surface_flush(impl->surface);
    const unsigned char* data = cairo_image_surface_get_data(impl->surface);
    int src_stride = cairo_image_surface_get_stride(impl->surface);
    if (!data || src_stride <= 0) return false;

    for (uint32_t y = 0; y < impl->phys_h; ++y) {
        const uint32_t* srow = (const uint32_t*)(data + (size_t)y * (size_t)src_stride);
        uint8_t* drow = dst + (size_t)y * (size_t)dst_stride;
        for (uint32_t x = 0; x < impl->phys_w; ++x) {
            uint32_t px = srow[x];
            uint32_t a = (px >> 24) & 0xFFu;
            uint32_t r = (px >> 16) & 0xFFu;
            uint32_t g = (px >> 8) & 0xFFu;
            uint32_t b = px & 0xFFu;
            if (a == 0u) {
                r = 0u;
                g = 0u;
                b = 0u;
            } else if (a < 255u) {
                r = (r * 255u + a / 2u) / a;
                g = (g * 255u + a / 2u) / a;
                b = (b * 255u + a / 2u) / a;
                if (r > 255u) r = 255u;
                if (g > 255u) g = 255u;
                if (b > 255u) b = 255u;
            }
            uint8_t* d = drow + (size_t)x * 4u;
            d[0] = (uint8_t)r;
            d[1] = (uint8_t)g;
            d[2] = (uint8_t)b;
            d[3] = (uint8_t)a;
        }
    }
    return true;
}

void skim_os_surface_destroy(SkimSurface surface) {
    SkimSurfaceImpl* impl = (SkimSurfaceImpl*)surface;
    if (!impl) return;
    skim_lin_dc_invalidate(&impl->dc);
    if (impl->cr) cairo_destroy(impl->cr);
    if (impl->surface) cairo_surface_destroy(impl->surface);
    free(impl);
}
