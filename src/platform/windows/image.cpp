#include "skim_win_internal.h"

#include <algorithm>

namespace skim_win {

namespace {

ID2D1Bitmap* create_d2d_bitmap(ID2D1RenderTarget* rt, const SkimWinImage* img) {
    if (!rt || !img || img->width == 0 || img->height == 0 || img->bgra.empty()) {
        return nullptr;
    }
    D2D1_BITMAP_PROPERTIES props = D2D1::BitmapProperties(
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
        96.0f,
        96.0f);
    ID2D1Bitmap* bmp = nullptr;
    HRESULT hr = rt->CreateBitmap(
        D2D1::SizeU(img->width, img->height),
        img->bgra.data(),
        img->width * 4u,
        props,
        &bmp);
    return SUCCEEDED(hr) ? bmp : nullptr;
}

} /* namespace */

} /* namespace skim_win */

extern "C" {

SkimImage skim_os_image_from_rgba(
    uint32_t width,
    uint32_t height,
    uint32_t stride,
    const uint8_t* rgba
) {
    if (width == 0 || height == 0 || !rgba) return nullptr;
    uint32_t min_stride = width * 4u;
    if (stride < min_stride) stride = min_stride;

    auto* img = new skim_win::SkimWinImage();
    img->width = width;
    img->height = height;
    img->bgra.resize(static_cast<size_t>(width) * static_cast<size_t>(height) * 4u);

    for (uint32_t y = 0; y < height; ++y) {
        const uint8_t* src = rgba + static_cast<size_t>(y) * stride;
        uint8_t* dst = img->bgra.data() + static_cast<size_t>(y) * min_stride;
        for (uint32_t x = 0; x < width; ++x) {
            uint32_t r = src[0];
            uint32_t g = src[1];
            uint32_t b = src[2];
            uint32_t a = src[3];
            /* Straight RGBA -> premultiplied BGRA */
            dst[0] = static_cast<uint8_t>((b * a + 127u) / 255u);
            dst[1] = static_cast<uint8_t>((g * a + 127u) / 255u);
            dst[2] = static_cast<uint8_t>((r * a + 127u) / 255u);
            dst[3] = static_cast<uint8_t>(a);
            src += 4;
            dst += 4;
        }
    }

    return img;
}

void skim_os_image_destroy(SkimImage img) {
    delete static_cast<skim_win::SkimWinImage*>(img);
}

void skim_os_draw_image_filter(SkimDrawCtx dc, uint8_t filter) {
    auto* c = static_cast<skim_win::SkimWinDrawCtx*>(dc);
    if (!c || !c->valid) return;
    c->image_filter = (filter == SKIM_IMAGE_FILTER_NEAREST)
        ? SKIM_IMAGE_FILTER_NEAREST
        : SKIM_IMAGE_FILTER_LINEAR;
}

void skim_os_draw_image(SkimDrawCtx dc, SkimImage img, float x, float y) {
    auto* c = static_cast<skim_win::SkimWinDrawCtx*>(dc);
    auto* im = static_cast<const skim_win::SkimWinImage*>(img);
    if (!c || !c->valid || !c->rt || !im) return;

    ID2D1Bitmap* bmp = skim_win::create_d2d_bitmap(c->rt, im);
    if (!bmp) return;
    D2D1_RECT_F dst = D2D1::RectF(
        x, y,
        x + static_cast<float>(im->width),
        y + static_cast<float>(im->height));
    D2D1_BITMAP_INTERPOLATION_MODE mode = (c->image_filter == SKIM_IMAGE_FILTER_NEAREST)
        ? D2D1_BITMAP_INTERPOLATION_MODE_NEAREST_NEIGHBOR
        : D2D1_BITMAP_INTERPOLATION_MODE_LINEAR;
    c->rt->DrawBitmap(bmp, dst, 1.0f, mode, nullptr);
    bmp->Release();
}

void skim_os_draw_image_rect(SkimDrawCtx dc, SkimImage img, SkimRect src, SkimRect dst) {
    auto* c = static_cast<skim_win::SkimWinDrawCtx*>(dc);
    auto* im = static_cast<const skim_win::SkimWinImage*>(img);
    if (!c || !c->valid || !c->rt || !im) return;
    if (src.w <= 0.0f || src.h <= 0.0f || dst.w <= 0.0f || dst.h <= 0.0f) return;

    ID2D1Bitmap* bmp = skim_win::create_d2d_bitmap(c->rt, im);
    if (!bmp) return;
    D2D1_RECT_F src_rc = D2D1::RectF(src.x, src.y, src.x + src.w, src.y + src.h);
    D2D1_RECT_F dst_rc = D2D1::RectF(dst.x, dst.y, dst.x + dst.w, dst.y + dst.h);
    D2D1_BITMAP_INTERPOLATION_MODE mode = (c->image_filter == SKIM_IMAGE_FILTER_NEAREST)
        ? D2D1_BITMAP_INTERPOLATION_MODE_NEAREST_NEIGHBOR
        : D2D1_BITMAP_INTERPOLATION_MODE_LINEAR;
    c->rt->DrawBitmap(bmp, dst_rc, 1.0f, mode, &src_rc);
    bmp->Release();
}

} /* extern "C" */
