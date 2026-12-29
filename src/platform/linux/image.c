/**
 * image.c — RGBA -> premultiplied Cairo ARGB32 image surface resource.
 */

#include "skim_linux_internal.h"

#include <stdlib.h>

SkimImage skim_os_image_from_rgba(
    uint32_t width,
    uint32_t height,
    uint32_t stride,
    const uint8_t* rgba
) {
    if (width == 0 || height == 0 || !rgba) return NULL;
    if ((uint64_t)stride < (uint64_t)width * 4u) return NULL;

    cairo_surface_t* surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)width, (int)height);
    if (!surface || cairo_surface_status(surface) != CAIRO_STATUS_SUCCESS) {
        if (surface) cairo_surface_destroy(surface);
        return NULL;
    }

    cairo_surface_flush(surface);
    unsigned char* dst_data = cairo_image_surface_get_data(surface);
    int dst_stride = cairo_image_surface_get_stride(surface);

    for (uint32_t y = 0; y < height; ++y) {
        const uint8_t* src_row = rgba + (size_t)y * (size_t)stride;
        uint32_t* dst_row = (uint32_t*)(dst_data + (size_t)y * (size_t)dst_stride);
        for (uint32_t x = 0; x < width; ++x) {
            uint32_t r = src_row[x * 4u + 0u];
            uint32_t g = src_row[x * 4u + 1u];
            uint32_t b = src_row[x * 4u + 2u];
            uint32_t a = src_row[x * 4u + 3u];
            uint32_t pr = (r * a + 127u) / 255u;
            uint32_t pg = (g * a + 127u) / 255u;
            uint32_t pb = (b * a + 127u) / 255u;
            dst_row[x] = (a << 24) | (pr << 16) | (pg << 8) | pb;
        }
    }
    cairo_surface_mark_dirty(surface);

    SkimImageImpl* img = (SkimImageImpl*)malloc(sizeof(SkimImageImpl));
    if (!img) {
        cairo_surface_destroy(surface);
        return NULL;
    }
    img->surface = surface;
    img->width = width;
    img->height = height;
    return (SkimImage)img;
}

void skim_os_image_destroy(SkimImage img) {
    SkimImageImpl* im = (SkimImageImpl*)img;
    if (!im) return;
    if (im->surface) cairo_surface_destroy(im->surface);
    free(im);
}
