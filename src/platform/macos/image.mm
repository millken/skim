/**
 * image.mm - macOS CoreGraphics RGBA image backend.
 *
 * Copies caller-provided RGBA pixels into an owned premultiplied RGBA
 * CGBitmapContext so the caller's slice may be freed immediately.
 */

#include "skim_macos_internal.h"

#include <cstring>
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

    for (uint32_t y = 0; y < height; ++y) {
        std::memcpy(dst + (size_t)y * dstStride, rgba + (size_t)y * stride, rowBytes);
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
