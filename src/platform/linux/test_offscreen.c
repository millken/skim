/**
 * test_offscreen.c — Offscreen Cairo surface helpers for headless unit tests
 * (no X11/Wayland display required).
 */

#include "skim_linux_internal.h"

#include <stdlib.h>
#include <string.h>

typedef struct {
    cairo_surface_t* surface;
    cairo_t* cr;
    SkimDrawCtxImpl dc;
    int32_t width;
    int32_t height;
} SkimOffscreen;

void* skim_lin_test_offscreen_create_scaled(int32_t width, int32_t height, double scale) {
    if (width <= 0 || height <= 0) return NULL;
    double s = scale > 0.0 ? scale : 1.0;
    int32_t phys_w = (int32_t)(width * s + 0.5);
    int32_t phys_h = (int32_t)(height * s + 0.5);
    if (phys_w <= 0 || phys_h <= 0) return NULL;

    cairo_surface_t* surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, phys_w, phys_h);
    if (!surface || cairo_surface_status(surface) != CAIRO_STATUS_SUCCESS) {
        if (surface) cairo_surface_destroy(surface);
        return NULL;
    }
    cairo_surface_set_device_scale(surface, s, s);

    cairo_t* cr = cairo_create(surface);
    if (!cr || cairo_status(cr) != CAIRO_STATUS_SUCCESS) {
        if (cr) cairo_destroy(cr);
        cairo_surface_destroy(surface);
        return NULL;
    }

    SkimOffscreen* os = (SkimOffscreen*)calloc(1, sizeof(SkimOffscreen));
    if (!os) {
        cairo_destroy(cr);
        cairo_surface_destroy(surface);
        return NULL;
    }
    os->surface = surface;
    os->cr = cr;
    os->width = phys_w;
    os->height = phys_h;
    SkimRect dirty = {0.0f, 0.0f, (float)width, (float)height};
    skim_lin_dc_init(&os->dc, cr, (double)width, (double)height, dirty);
    return os;
}

void* skim_lin_test_offscreen_create(int32_t width, int32_t height) {
    return skim_lin_test_offscreen_create_scaled(width, height, 1.0);
}

SkimDrawCtx skim_lin_test_offscreen_dc(void* handle) {
    SkimOffscreen* os = (SkimOffscreen*)handle;
    if (!os) return NULL;
    return (SkimDrawCtx)&os->dc;
}

void skim_lin_test_offscreen_flush(void* handle) {
    SkimOffscreen* os = (SkimOffscreen*)handle;
    if (!os || !os->surface) return;
    cairo_surface_flush(os->surface);
}

bool skim_lin_test_offscreen_read_pixel(
    void* handle,
    int32_t x,
    int32_t y,
    uint8_t* out_r,
    uint8_t* out_g,
    uint8_t* out_b,
    uint8_t* out_a
) {
    SkimOffscreen* os = (SkimOffscreen*)handle;
    if (!os || !os->surface || x < 0 || y < 0 || x >= os->width || y >= os->height) {
        return false;
    }
    cairo_surface_flush(os->surface);
    const unsigned char* data = cairo_image_surface_get_data(os->surface);
    int stride = cairo_image_surface_get_stride(os->surface);
    const uint32_t* row = (const uint32_t*)(data + (size_t)y * (size_t)stride);
    uint32_t px = row[x];
    uint32_t a = (px >> 24) & 0xFFu;
    uint32_t r = (px >> 16) & 0xFFu;
    uint32_t g = (px >> 8) & 0xFFu;
    uint32_t b = px & 0xFFu;
    if (a > 0u && a < 255u) {
        r = (r * 255u + a / 2u) / a;
        g = (g * 255u + a / 2u) / a;
        b = (b * 255u + a / 2u) / a;
        if (r > 255u) r = 255u;
        if (g > 255u) g = 255u;
        if (b > 255u) b = 255u;
    }
    if (out_r) *out_r = (uint8_t)r;
    if (out_g) *out_g = (uint8_t)g;
    if (out_b) *out_b = (uint8_t)b;
    if (out_a) *out_a = (uint8_t)a;
    return true;
}

void skim_lin_test_offscreen_destroy(void* handle) {
    SkimOffscreen* os = (SkimOffscreen*)handle;
    if (!os) return;
    skim_lin_dc_invalidate(&os->dc);
    if (os->cr) cairo_destroy(os->cr);
    if (os->surface) cairo_surface_destroy(os->surface);
    free(os);
}
