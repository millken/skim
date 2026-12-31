/**
 * skim_linux_internal.h — Internal structs and helpers shared across
 * src/platform/linux C sources. Never included from Zig directly.
 */

#ifndef SKIM_LINUX_INTERNAL_H
#define SKIM_LINUX_INTERNAL_H

#include <cairo.h>
#include <stdbool.h>
#include <stdint.h>

#include "skim_abi.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    cairo_surface_t* surface;
    uint32_t width;
    uint32_t height;
} SkimImageImpl;

#define SKIM_DRAW_STATE_MAX 32

typedef struct {
    /* Separate fill/stroke colors (Cairo shares one source). */
    double fill_r, fill_g, fill_b, fill_a;
    double stroke_r, stroke_g, stroke_b, stroke_a;
    double line_width;
    uint8_t line_cap;
    uint8_t line_join;
    double dash_pattern[16];
    uint32_t dash_count;
    double dash_offset;

    /* Text state, reset at the start of every draw pass. */
    char font_family[128];
    double font_size;
    uint8_t font_style;
    uint8_t image_filter;
    double text_r, text_g, text_b, text_a;
    uint8_t h_align;
    uint8_t v_align;
} SkimDrawState;

typedef struct {
    cairo_t* cr;
    bool valid;
    double width;
    double height;
    SkimRect dirty;

    SkimDrawState state;
    SkimDrawState state_stack[SKIM_DRAW_STATE_MAX];
    int32_t state_depth;
} SkimDrawCtxImpl;

void skim_lin_dc_init(SkimDrawCtxImpl* dc, cairo_t* cr, double width, double height, SkimRect dirty);
void skim_lin_dc_invalidate(SkimDrawCtxImpl* dc);
bool skim_lin_is_accessory(void);

#ifdef __cplusplus
}
#endif

#endif /* SKIM_LINUX_INTERNAL_H */
