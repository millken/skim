/**
 * image.mm - macOS CoreGraphics RGBA image backend.
 *
 * Copies caller-provided RGBA pixels into an owned premultiplied RGBA
 * CGBitmapContext so the caller's slice may be freed immediately.
 */

#include "skim_macos_internal.h"

#include <new>

extern "C" {

SkimImage skim_os_image_from_rgba(
    uint32_t width,
    uint32_t height,
    uint32_t stride,
    const uint8_t* rgba
) {
    if (width == 0 || height == 0 || !rgba) return NULL;
    size_t rowBytes = (size_t)width * 4;
    if ((size_t)stride < rowBytes) return NULL;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (!cs) return NULL;

    CGBitmapInfo bitmapInfo =
        static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast) |
        static_cast<CGBitmapInfo>(kCGBitmapByteOrder32Big);

    CGContextRef bctx = CGBitmapContextCreate(
        NULL,
        width,
        height,
        8,
        rowBytes,
        cs,
        bitmapInfo
    );
    CGColorSpaceRelease(cs);
    if (!bctx) return NULL;

    uint8_t* dst = static_cast<uint8_t*>(CGBitmapContextGetData(bctx));
    size_t dstStride = CGBitmapContextGetBytesPerRow(bctx);
    if (!dst || dstStride < rowBytes) {
        CGContextRelease(bctx);
        return NULL;
    }

    // Convert straight RGBA input to premultiplied RGBA required by kCGImageAlphaPremultipliedLast.
    for (uint32_t y = 0; y < height; ++y) {
        const uint8_t* srcRow = rgba + (size_t)y * stride;
        uint8_t* dstRow = dst + (size_t)y * dstStride;
        for (uint32_t x = 0; x < width; ++x) {
            const uint8_t* s = srcRow + (size_t)x * 4;
            uint8_t* d = dstRow + (size_t)x * 4;
            uint8_t a = s[3];
            if (a == 255) {
                d[0] = s[0];
                d[1] = s[1];
                d[2] = s[2];
                d[3] = 255;
            } else if (a == 0) {
                d[0] = 0;
                d[1] = 0;
                d[2] = 0;
                d[3] = 0;
            } else {
                d[0] = (uint8_t)(((uint32_t)s[0] * a + 127u) / 255u);
                d[1] = (uint8_t)(((uint32_t)s[1] * a + 127u) / 255u);
                d[2] = (uint8_t)(((uint32_t)s[2] * a + 127u) / 255u);
                d[3] = a;
            }
        }
    }

    CGImageRef cgImage = CGBitmapContextCreateImage(bctx);
    CGContextRelease(bctx);
    if (!cgImage) return NULL;

    SkimImageImpl* impl = new (std::nothrow) SkimImageImpl();
    if (!impl) {
        CGImageRelease(cgImage);
        return NULL;
    }
    impl->cgImage = cgImage;
    impl->width = width;
    impl->height = height;
    return impl;
}

void skim_os_image_destroy(SkimImage img) {
    SkimImageImpl* impl = skim_image_unwrap(img);
    if (!impl) return;
    if (impl->cgImage) {
        CGImageRelease(impl->cgImage);
        impl->cgImage = NULL;
    }
    delete impl;
}

} /* extern "C" */
