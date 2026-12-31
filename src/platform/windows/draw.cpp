#include "skim_win_internal.h"

#include <algorithm>
#include <cmath>
#include <vector>

namespace skim_win {

void SkimWinDrawCtx::begin(ID2D1RenderTarget* target, float w, float h, SkimRect dirty_rect) {
    if (rt != target) {
        safe_release(solid_brush);
        rt = target;
    }
    valid = (rt != nullptr);
    width = w;
    height = h;
    dirty = dirty_rect;

    fill_r = fill_g = fill_b = 0.0f;
    fill_a = 1.0f;
    stroke_r = stroke_g = stroke_b = 0.0f;
    stroke_a = 1.0f;
    line_width = 1.0f;
    line_cap = SKIM_LINE_CAP_BUTT;
    line_join = SKIM_LINE_JOIN_MITER;
    std::memset(dash_pattern, 0, sizeof(dash_pattern));
    dash_count = 0;
    dash_offset = 0.0f;
    stroke_style_dirty = true;

    font_family = L"Segoe UI";
    font_size = 13.0f;
    font_style = 0;
    image_filter = SKIM_IMAGE_FILTER_LINEAR;
    text_r = text_g = text_b = 0.0f;
    text_a = 1.0f;
    h_align = SKIM_ALIGN_LEFT;
    v_align = SKIM_ALIGN_TOP;

    pushed_clips.clear();
    save_stack.clear();
    path_cmds.clear();
    has_path_point = false;
    path_cur_x = 0.0f;
    path_cur_y = 0.0f;
}

void SkimWinDrawCtx::pop_one_clip() {
    if (!rt || pushed_clips.empty()) return;
    ClipKind k = pushed_clips.back();
    pushed_clips.pop_back();
    if (k == ClipKind::Layer) {
        rt->PopLayer();
    } else {
        rt->PopAxisAlignedClip();
    }
}

void SkimWinDrawCtx::end() {
    if (rt) {
        while (!pushed_clips.empty()) {
            pop_one_clip();
        }
    } else {
        pushed_clips.clear();
    }
    save_stack.clear();
    path_cmds.clear();
    valid = false;
}

void SkimWinDrawCtx::release_resources() {
    safe_release(solid_brush);
    safe_release(stroke_style);
    stroke_style_dirty = true;
    safe_release(text_format);
    format_family.clear();
    format_size = 0.0f;
    format_style = 0;
    rt = nullptr;
}

ID2D1StrokeStyle* SkimWinDrawCtx::get_stroke_style() {
    if (line_cap == SKIM_LINE_CAP_BUTT && line_join == SKIM_LINE_JOIN_MITER && dash_count == 0) {
        return nullptr;
    }
    if (!stroke_style_dirty && stroke_style) {
        return stroke_style;
    }
    safe_release(stroke_style);
    ID2D1Factory* factory = d2d_factory();
    if (!factory) return nullptr;

    D2D1_CAP_STYLE cap = D2D1_CAP_STYLE_FLAT;
    if (line_cap == SKIM_LINE_CAP_ROUND) cap = D2D1_CAP_STYLE_ROUND;
    else if (line_cap == SKIM_LINE_CAP_SQUARE) cap = D2D1_CAP_STYLE_SQUARE;

    D2D1_LINE_JOIN join = D2D1_LINE_JOIN_MITER;
    if (line_join == SKIM_LINE_JOIN_ROUND) join = D2D1_LINE_JOIN_ROUND;
    else if (line_join == SKIM_LINE_JOIN_BEVEL) join = D2D1_LINE_JOIN_BEVEL;

    // Direct2D multiplies custom dash lengths and offset by strokeWidth.
    float inv_w = 1.0f / std::max(0.001f, line_width);
    float scaled_dashes[16] = {};
    for (uint32_t i = 0; i < dash_count && i < 16; i++) {
        scaled_dashes[i] = dash_pattern[i] * inv_w;
    }

    D2D1_STROKE_STYLE_PROPERTIES props = D2D1::StrokeStyleProperties(
        cap,
        cap,
        cap,
        join,
        10.0f,
        dash_count > 0 ? D2D1_DASH_STYLE_CUSTOM : D2D1_DASH_STYLE_SOLID,
        dash_count > 0 ? (dash_offset * inv_w) : 0.0f
    );
    HRESULT hr = factory->CreateStrokeStyle(
        props,
        dash_count > 0 ? scaled_dashes : nullptr,
        dash_count,
        &stroke_style
    );
    if (FAILED(hr)) {
        stroke_style = nullptr;
    }
    stroke_style_dirty = false;
    return stroke_style;
}

ID2D1SolidColorBrush* SkimWinDrawCtx::get_brush(float r, float g, float b, float a) {
    if (!rt) return nullptr;
    D2D1_COLOR_F col = D2D1::ColorF(clamp01(r), clamp01(g), clamp01(b), clamp01(a));
    if (!solid_brush) {
        if (FAILED(rt->CreateSolidColorBrush(col, &solid_brush))) {
            solid_brush = nullptr;
            return nullptr;
        }
    } else {
        solid_brush->SetColor(col);
    }
    return solid_brush;
}

IDWriteTextFormat* SkimWinDrawCtx::get_text_format() {
    IDWriteFactory* dw = dwrite_factory();
    if (!dw) return nullptr;
    float sz = font_size > 1.0f ? font_size : 1.0f;
    const wchar_t* fam = font_family.empty() ? L"Segoe UI" : font_family.c_str();
    if (text_format && format_size == sz && format_style == font_style && format_family == fam) {
        return text_format;
    }
    safe_release(text_format);
    DWRITE_FONT_WEIGHT weight = (font_style & SKIM_FONT_STYLE_BOLD)
        ? DWRITE_FONT_WEIGHT_BOLD
        : DWRITE_FONT_WEIGHT_NORMAL;
    DWRITE_FONT_STYLE dstyle = (font_style & SKIM_FONT_STYLE_ITALIC)
        ? DWRITE_FONT_STYLE_ITALIC
        : DWRITE_FONT_STYLE_NORMAL;
    HRESULT hr = dw->CreateTextFormat(
        fam,
        nullptr,
        weight,
        dstyle,
        DWRITE_FONT_STRETCH_NORMAL,
        sz,
        L"",
        &text_format);
    if (FAILED(hr)) {
        hr = dw->CreateTextFormat(
            L"Segoe UI",
            nullptr,
            weight,
            dstyle,
            DWRITE_FONT_STRETCH_NORMAL,
            sz,
            L"",
            &text_format);
        if (FAILED(hr)) {
            text_format = nullptr;
            return nullptr;
        }
    }
    text_format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
    format_family = fam;
    format_size = sz;
    format_style = font_style;
    return text_format;
}

namespace {

constexpr float kRadToDeg = 57.295779513082320876f;

SkimWinDrawCtx* valid_dc(SkimDrawCtx dc) {
    auto* c = static_cast<SkimWinDrawCtx*>(dc);
    return (c && c->valid && c->rt) ? c : nullptr;
}

ID2D1PathGeometry* build_path_geometry(SkimWinDrawCtx* c) {
    if (c->path_cmds.empty()) return nullptr;
    ID2D1Factory* factory = d2d_factory();
    if (!factory) return nullptr;

    ID2D1PathGeometry* geom = nullptr;
    if (FAILED(factory->CreatePathGeometry(&geom)) || !geom) {
        return nullptr;
    }
    ID2D1GeometrySink* sink = nullptr;
    if (FAILED(geom->Open(&sink)) || !sink) {
        geom->Release();
        return nullptr;
    }

    bool figure_open = false;
    for (const PathCmd& cmd : c->path_cmds) {
        switch (cmd.kind) {
            case PathCmdKind::MoveTo:
                if (figure_open) {
                    sink->EndFigure(D2D1_FIGURE_END_OPEN);
                }
                sink->BeginFigure(D2D1::Point2F(cmd.x1, cmd.y1), D2D1_FIGURE_BEGIN_FILLED);
                figure_open = true;
                break;
            case PathCmdKind::LineTo:
                if (!figure_open) {
                    sink->BeginFigure(D2D1::Point2F(cmd.x1, cmd.y1), D2D1_FIGURE_BEGIN_FILLED);
                    figure_open = true;
                } else {
                    sink->AddLine(D2D1::Point2F(cmd.x1, cmd.y1));
                }
                break;
            case PathCmdKind::CurveTo:
                if (!figure_open) {
                    sink->BeginFigure(D2D1::Point2F(cmd.x1, cmd.y1), D2D1_FIGURE_BEGIN_FILLED);
                    figure_open = true;
                }
                sink->AddBezier(D2D1::BezierSegment(
                    D2D1::Point2F(cmd.x1, cmd.y1),
                    D2D1::Point2F(cmd.x2, cmd.y2),
                    D2D1::Point2F(cmd.x3, cmd.y3)));
                break;
            case PathCmdKind::Close:
                if (figure_open) {
                    sink->EndFigure(D2D1_FIGURE_END_CLOSED);
                    figure_open = false;
                }
                break;
        }
    }
    if (figure_open) {
        sink->EndFigure(D2D1_FIGURE_END_OPEN);
    }

    if (FAILED(sink->Close())) {
        sink->Release();
        geom->Release();
        return nullptr;
    }
    sink->Release();
    return geom;
}

IDWriteTextLayout* make_text_layout(SkimWinDrawCtx* c, const std::wstring& wide) {
    IDWriteFactory* dw = dwrite_factory();
    IDWriteTextFormat* fmt = c->get_text_format();
    if (!dw || !fmt) return nullptr;

    IDWriteTextLayout* layout = nullptr;
    HRESULT hr = dw->CreateTextLayout(
        wide.c_str(),
        static_cast<UINT32>(wide.size()),
        fmt,
        100000.0f,
        100000.0f,
        &layout);
    return SUCCEEDED(hr) ? layout : nullptr;
}

void prepend_transform(ID2D1RenderTarget* rt, const D2D1_MATRIX_3X2_F& m) {
    D2D1_MATRIX_3X2_F cur = D2D1::Matrix3x2F::Identity();
    rt->GetTransform(&cur);
    const auto* a = D2D1::Matrix3x2F::ReinterpretBaseType(&m);
    const auto* b = D2D1::Matrix3x2F::ReinterpretBaseType(&cur);
    rt->SetTransform((*a) * (*b));
}

} /* namespace */

} /* namespace skim_win */

extern "C" {

float skim_os_draw_get_width(SkimDrawCtx dc) {
    auto* c = skim_win::valid_dc(dc);
    return c ? c->width : 0.0f;
}

float skim_os_draw_get_height(SkimDrawCtx dc) {
    auto* c = skim_win::valid_dc(dc);
    return c ? c->height : 0.0f;
}

SkimRect skim_os_draw_dirty_rect(SkimDrawCtx dc) {
    auto* c = skim_win::valid_dc(dc);
    return c ? c->dirty : SkimRect{0, 0, 0, 0};
}

void skim_os_draw_clear_rect(SkimDrawCtx dc, float x, float y, float w, float h) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || w <= 0.0f || h <= 0.0f) return;
    c->rt->PushAxisAlignedClip(D2D1::RectF(x, y, x + w, y + h), D2D1_ANTIALIAS_MODE_ALIASED);
    c->rt->Clear(D2D1::ColorF(0.0f, 0.0f, 0.0f, 0.0f));
    c->rt->PopAxisAlignedClip();
}

/* Fill */

void skim_os_draw_fill_color(SkimDrawCtx dc, float r, float g, float b, float a) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    c->fill_r = r;
    c->fill_g = g;
    c->fill_b = b;
    c->fill_a = a;
}

void skim_os_draw_fill_rect(SkimDrawCtx dc, float x, float y, float w, float h) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || w <= 0.0f || h <= 0.0f) return;
    ID2D1SolidColorBrush* br = c->get_brush(c->fill_r, c->fill_g, c->fill_b, c->fill_a);
    if (!br) return;
    c->rt->FillRectangle(D2D1::RectF(x, y, x + w, y + h), br);
}

void skim_os_draw_fill_circle(SkimDrawCtx dc, float cx, float cy, float radius) {
    skim_os_draw_fill_ellipse(dc, cx, cy, radius, radius);
}

void skim_os_draw_fill_ellipse(SkimDrawCtx dc, float cx, float cy, float rx, float ry) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || rx <= 0.0f || ry <= 0.0f) return;
    ID2D1SolidColorBrush* br = c->get_brush(c->fill_r, c->fill_g, c->fill_b, c->fill_a);
    if (!br) return;
    c->rt->FillEllipse(D2D1::Ellipse(D2D1::Point2F(cx, cy), rx, ry), br);
}

void skim_os_draw_fill_round_rect(SkimDrawCtx dc, float x, float y, float w, float h, float radius) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || w <= 0.0f || h <= 0.0f) return;
    ID2D1SolidColorBrush* br = c->get_brush(c->fill_r, c->fill_g, c->fill_b, c->fill_a);
    if (!br) return;
    float r = std::max(0.0f, std::min(radius, std::min(w, h) * 0.5f));
    c->rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(x, y, x + w, y + h), r, r), br);
}

static float win_rounded_rect_sdf(float px, float py, float half_w, float half_h, float radius) {
    float qx = std::fabs(px) - (half_w - radius);
    float qy = std::fabs(py) - (half_h - radius);
    float ox = qx > 0.0f ? qx : 0.0f;
    float oy = qy > 0.0f ? qy : 0.0f;
    float outside = std::sqrt(ox * ox + oy * oy);
    float inside = std::min(std::max(qx, qy), 0.0f);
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
    auto* c = skim_win::valid_dc(dc);
    if (!c || w <= 0.0f || h <= 0.0f || a <= 0.0f) return;

    float rad = std::max(0.0f, std::min(radius, std::min(w, h) * 0.5f));
    float bl = std::max(0.0f, std::min(blur, 64.0f));
    float sx = x + offset_x;
    float sy = y + offset_y;

    if (bl <= 0.5f) {
        ID2D1SolidColorBrush* br = c->get_brush(r, g, b, a);
        if (!br) return;
        c->rt->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(sx, sy, sx + w, sy + h), rad, rad), br);
        return;
    }

    float dpi_x = 96.0f;
    float dpi_y = 96.0f;
    c->rt->GetDpi(&dpi_x, &dpi_y);
    float scale_x = std::max(1.0f, std::min(dpi_x / 96.0f, 4.0f));
    float scale_y = std::max(1.0f, std::min(dpi_y / 96.0f, 4.0f));

    float sigma = bl * 0.5f;
    float pad = std::ceil(sigma * 3.0f);
    float inv_sqrt2_sigma = 1.0f / (sigma * 1.41421356f);
    float cutoff = sigma * 3.0f;

    float logical_w = w + pad * 2.0f;
    float logical_h = h + pad * 2.0f;
    uint32_t bw = static_cast<uint32_t>(std::ceil(logical_w * scale_x));
    uint32_t bh = static_cast<uint32_t>(std::ceil(logical_h * scale_y));
    if (bw == 0 || bh == 0 || bw > 2048 || bh > 2048) return;

    float rc = skim_win::clamp01(r);
    float gc = skim_win::clamp01(g);
    float bc = skim_win::clamp01(b);
    float ac = skim_win::clamp01(a);

    std::vector<uint8_t> pixels(static_cast<size_t>(bw) * bh * 4u, 0);
    float half_w = w * 0.5f;
    float half_h = h * 0.5f;
    float cx = pad + half_w;
    float cy = pad + half_h;

    for (uint32_t py = 0; py < bh; py++) {
        uint8_t* row = pixels.data() + static_cast<size_t>(py) * bw * 4u;
        float dy = (static_cast<float>(py) + 0.5f) / scale_y - cy;
        for (uint32_t px = 0; px < bw; px++) {
            float dx = (static_cast<float>(px) + 0.5f) / scale_x - cx;
            float d = win_rounded_rect_sdf(dx, dy, half_w, half_h, rad);
            float cov = 0.0f;
            if (d <= -cutoff) {
                cov = 1.0f;
            } else if (d < cutoff) {
                cov = skim_win::clamp01(0.5f * std::erfc(d * inv_sqrt2_sigma));
            }
            if (cov <= 0.0f) continue;
            float pa = cov * ac;
            uint8_t* p = row + static_cast<size_t>(px) * 4u;
            p[0] = static_cast<uint8_t>(bc * pa * 255.0f + 0.5f);
            p[1] = static_cast<uint8_t>(gc * pa * 255.0f + 0.5f);
            p[2] = static_cast<uint8_t>(rc * pa * 255.0f + 0.5f);
            p[3] = static_cast<uint8_t>(pa * 255.0f + 0.5f);
        }
    }

    D2D1_BITMAP_PROPERTIES props = D2D1::BitmapProperties(
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
        scale_x * 96.0f,
        scale_y * 96.0f
    );
    ID2D1Bitmap* bmp = nullptr;
    if (SUCCEEDED(c->rt->CreateBitmap(D2D1::SizeU(bw, bh), pixels.data(), bw * 4u, props, &bmp)) && bmp) {
        D2D1_RECT_F dst = D2D1::RectF(sx - pad, sy - pad, sx - pad + static_cast<float>(bw) / scale_x, sy - pad + static_cast<float>(bh) / scale_y);
        c->rt->DrawBitmap(bmp, dst, 1.0f, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR);
        bmp->Release();
    }
}

/* Stroke */

void skim_os_draw_stroke_color(SkimDrawCtx dc, float r, float g, float b, float a) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    c->stroke_r = r;
    c->stroke_g = g;
    c->stroke_b = b;
    c->stroke_a = a;
}

void skim_os_draw_line_width(SkimDrawCtx dc, float width) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    float nw = width > 0.0f ? width : 0.0f;
    if (c->dash_count > 0 && nw != c->line_width) {
        c->stroke_style_dirty = true;
    }
    c->line_width = nw;
}

void skim_os_draw_line_cap(SkimDrawCtx dc, uint8_t cap) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    if (c->line_cap != cap) {
        c->line_cap = cap;
        c->stroke_style_dirty = true;
    }
}

void skim_os_draw_line_join(SkimDrawCtx dc, uint8_t join) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    if (c->line_join != join) {
        c->line_join = join;
        c->stroke_style_dirty = true;
    }
}

void skim_os_draw_line_dash(SkimDrawCtx dc, const float* dashes, uint32_t count, float offset) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    if (!dashes || count == 0) {
        if (c->dash_count != 0 || c->dash_offset != 0.0f) {
            c->dash_count = 0;
            c->dash_offset = 0.0f;
            c->stroke_style_dirty = true;
        }
        return;
    }
    uint32_t n = std::min<uint32_t>(count, 16);
    for (uint32_t i = 0; i < n; i++) {
        c->dash_pattern[i] = dashes[i] > 0.0f ? dashes[i] : 0.0f;
    }
    c->dash_count = n;
    c->dash_offset = offset;
    c->stroke_style_dirty = true;
}

void skim_os_draw_stroke_line(SkimDrawCtx dc, float x0, float y0, float x1, float y1) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || c->line_width <= 0.0f) return;
    ID2D1SolidColorBrush* br = c->get_brush(c->stroke_r, c->stroke_g, c->stroke_b, c->stroke_a);
    if (!br) return;
    c->rt->DrawLine(D2D1::Point2F(x0, y0), D2D1::Point2F(x1, y1), br, c->line_width, c->get_stroke_style());
}

void skim_os_draw_stroke_rect(SkimDrawCtx dc, float x, float y, float w, float h) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || c->line_width <= 0.0f || w <= 0.0f || h <= 0.0f) return;
    ID2D1SolidColorBrush* br = c->get_brush(c->stroke_r, c->stroke_g, c->stroke_b, c->stroke_a);
    if (!br) return;
    c->rt->DrawRectangle(D2D1::RectF(x, y, x + w, y + h), br, c->line_width, c->get_stroke_style());
}

void skim_os_draw_stroke_circle(SkimDrawCtx dc, float cx, float cy, float radius) {
    skim_os_draw_stroke_ellipse(dc, cx, cy, radius, radius);
}

void skim_os_draw_stroke_ellipse(SkimDrawCtx dc, float cx, float cy, float rx, float ry) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || c->line_width <= 0.0f || rx <= 0.0f || ry <= 0.0f) return;
    ID2D1SolidColorBrush* br = c->get_brush(c->stroke_r, c->stroke_g, c->stroke_b, c->stroke_a);
    if (!br) return;
    c->rt->DrawEllipse(D2D1::Ellipse(D2D1::Point2F(cx, cy), rx, ry), br, c->line_width, c->get_stroke_style());
}

void skim_os_draw_stroke_round_rect(SkimDrawCtx dc, float x, float y, float w, float h, float radius) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || c->line_width <= 0.0f || w <= 0.0f || h <= 0.0f) return;
    ID2D1SolidColorBrush* br = c->get_brush(c->stroke_r, c->stroke_g, c->stroke_b, c->stroke_a);
    if (!br) return;
    float r = std::max(0.0f, std::min(radius, std::min(w, h) * 0.5f));
    c->rt->DrawRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(x, y, x + w, y + h), r, r), br, c->line_width, c->get_stroke_style());
}

/* Path */

void skim_os_draw_path_begin(SkimDrawCtx dc) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    c->path_cmds.clear();
    c->has_path_point = false;
}

void skim_os_draw_path_move_to(SkimDrawCtx dc, float x, float y) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    c->path_cmds.push_back({skim_win::PathCmdKind::MoveTo, x, y, 0, 0, 0, 0});
    c->has_path_point = true;
    c->path_cur_x = x;
    c->path_cur_y = y;
}

void skim_os_draw_path_line_to(SkimDrawCtx dc, float x, float y) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    c->path_cmds.push_back({skim_win::PathCmdKind::LineTo, x, y, 0, 0, 0, 0});
    c->has_path_point = true;
    c->path_cur_x = x;
    c->path_cur_y = y;
}

void skim_os_draw_path_curve_to(
    SkimDrawCtx dc,
    float cx1,
    float cy1,
    float cx2,
    float cy2,
    float x,
    float y
) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    c->path_cmds.push_back({skim_win::PathCmdKind::CurveTo, cx1, cy1, cx2, cy2, x, y});
    c->has_path_point = true;
    c->path_cur_x = x;
    c->path_cur_y = y;
}

void skim_os_draw_path_close(SkimDrawCtx dc) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    c->path_cmds.push_back({skim_win::PathCmdKind::Close, 0, 0, 0, 0, 0, 0});
}

void skim_os_draw_path_fill(SkimDrawCtx dc) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    ID2D1PathGeometry* geom = skim_win::build_path_geometry(c);
    if (!geom) return;
    ID2D1SolidColorBrush* br = c->get_brush(c->fill_r, c->fill_g, c->fill_b, c->fill_a);
    if (br) {
        c->rt->FillGeometry(geom, br);
    }
    geom->Release();
}

void skim_os_draw_path_stroke(SkimDrawCtx dc) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || c->line_width <= 0.0f) return;
    ID2D1PathGeometry* geom = skim_win::build_path_geometry(c);
    if (!geom) return;
    ID2D1SolidColorBrush* br = c->get_brush(c->stroke_r, c->stroke_g, c->stroke_b, c->stroke_a);
    if (br) {
        c->rt->DrawGeometry(geom, br, c->line_width, c->get_stroke_style());
    }
    geom->Release();
}

void skim_os_draw_path_fill_stroke(SkimDrawCtx dc) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    ID2D1PathGeometry* geom = skim_win::build_path_geometry(c);
    if (!geom) return;
    ID2D1SolidColorBrush* fill_br = c->get_brush(c->fill_r, c->fill_g, c->fill_b, c->fill_a);
    if (fill_br) {
        c->rt->FillGeometry(geom, fill_br);
    }
    if (c->line_width > 0.0f) {
        ID2D1SolidColorBrush* stroke_br = c->get_brush(c->stroke_r, c->stroke_g, c->stroke_b, c->stroke_a);
        if (stroke_br) {
            c->rt->DrawGeometry(geom, stroke_br, c->line_width, c->get_stroke_style());
        }
    }
    geom->Release();
}

/* State / transforms / clip */

void skim_os_draw_save(SkimDrawCtx dc) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    skim_win::DrawState st;
    c->rt->GetTransform(&st.transform);
    st.clip_count = c->pushed_clips.size();
    st.fill_r = c->fill_r; st.fill_g = c->fill_g; st.fill_b = c->fill_b; st.fill_a = c->fill_a;
    st.stroke_r = c->stroke_r; st.stroke_g = c->stroke_g; st.stroke_b = c->stroke_b; st.stroke_a = c->stroke_a;
    st.line_width = c->line_width;
    st.line_cap = c->line_cap;
    st.line_join = c->line_join;
    std::memcpy(st.dash_pattern, c->dash_pattern, sizeof(st.dash_pattern));
    st.dash_count = c->dash_count;
    st.dash_offset = c->dash_offset;
    st.text_r = c->text_r; st.text_g = c->text_g; st.text_b = c->text_b; st.text_a = c->text_a;
    st.h_align = c->h_align;
    st.v_align = c->v_align;
    st.font_family = c->font_family;
    st.font_size = c->font_size;
    st.font_style = c->font_style;
    st.image_filter = c->image_filter;
    c->save_stack.push_back(std::move(st));
}

void skim_os_draw_restore(SkimDrawCtx dc) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || c->save_stack.empty()) return;
    skim_win::DrawState st = std::move(c->save_stack.back());
    c->save_stack.pop_back();

    while (c->pushed_clips.size() > st.clip_count) {
        c->pop_one_clip();
    }
    c->rt->SetTransform(st.transform);
    c->fill_r = st.fill_r; c->fill_g = st.fill_g; c->fill_b = st.fill_b; c->fill_a = st.fill_a;
    c->stroke_r = st.stroke_r; c->stroke_g = st.stroke_g; c->stroke_b = st.stroke_b; c->stroke_a = st.stroke_a;
    c->line_width = st.line_width;
    c->line_cap = st.line_cap;
    c->line_join = st.line_join;
    std::memcpy(c->dash_pattern, st.dash_pattern, sizeof(c->dash_pattern));
    c->dash_count = st.dash_count;
    c->dash_offset = st.dash_offset;
    c->stroke_style_dirty = true;
    c->text_r = st.text_r; c->text_g = st.text_g; c->text_b = st.text_b; c->text_a = st.text_a;
    c->h_align = st.h_align;
    c->v_align = st.v_align;
    c->font_family = std::move(st.font_family);
    c->font_size = st.font_size;
    c->font_style = st.font_style;
    c->image_filter = st.image_filter;
}

void skim_os_draw_translate(SkimDrawCtx dc, float tx, float ty) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    skim_win::prepend_transform(c->rt, D2D1::Matrix3x2F::Translation(tx, ty));
}

void skim_os_draw_scale(SkimDrawCtx dc, float sx, float sy) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    skim_win::prepend_transform(c->rt, D2D1::Matrix3x2F::Scale(sx, sy));
}

void skim_os_draw_rotate(SkimDrawCtx dc, float radians) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    skim_win::prepend_transform(c->rt, D2D1::Matrix3x2F::Rotation(radians * skim_win::kRadToDeg));
}

void skim_os_draw_clip_rect(SkimDrawCtx dc, float x, float y, float w, float h) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    float x1 = w > 0.0f ? x + w : x;
    float y1 = h > 0.0f ? y + h : y;
    c->rt->PushAxisAlignedClip(D2D1::RectF(x, y, x1, y1), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
    c->pushed_clips.push_back(skim_win::ClipKind::AxisAligned);
}

void skim_os_draw_clip_round_rect(SkimDrawCtx dc, float x, float y, float w, float h, float radius) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    if (w <= 0.0f || h <= 0.0f || radius <= 0.0f) {
        skim_os_draw_clip_rect(dc, x, y, w, h);
        return;
    }
    ID2D1Factory* factory = skim_win::d2d_factory();
    if (!factory) {
        skim_os_draw_clip_rect(dc, x, y, w, h);
        return;
    }
    float r = std::max(0.0f, std::min(radius, std::min(w, h) * 0.5f));
    D2D1_RECT_F bounds = D2D1::RectF(x, y, x + w, y + h);
    ID2D1RoundedRectangleGeometry* geom = nullptr;
    if (FAILED(factory->CreateRoundedRectangleGeometry(D2D1::RoundedRect(bounds, r, r), &geom)) || !geom) {
        skim_os_draw_clip_rect(dc, x, y, w, h);
        return;
    }
    ID2D1Layer* layer = nullptr;
    if (FAILED(c->rt->CreateLayer(nullptr, &layer)) || !layer) {
        geom->Release();
        skim_os_draw_clip_rect(dc, x, y, w, h);
        return;
    }
    c->rt->PushLayer(
        D2D1::LayerParameters(bounds, geom, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE),
        layer);
    layer->Release();
    geom->Release();
    c->pushed_clips.push_back(skim_win::ClipKind::Layer);
}

/* Linear gradient */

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
    auto* c = skim_win::valid_dc(dc);
    if (!c || !comps || n == 0) return;

    uint32_t count = std::min<uint32_t>(n, 16);
    D2D1_GRADIENT_STOP d2d_stops[16];
    for (uint32_t i = 0; i < count; ++i) {
        float pos = stops
            ? skim_win::clamp01(stops[i])
            : (count > 1 ? static_cast<float>(i) / static_cast<float>(count - 1) : 0.0f);
        d2d_stops[i].position = pos;
        d2d_stops[i].color = D2D1::ColorF(
            skim_win::clamp01(comps[i * 4 + 0]),
            skim_win::clamp01(comps[i * 4 + 1]),
            skim_win::clamp01(comps[i * 4 + 2]),
            skim_win::clamp01(comps[i * 4 + 3]));
    }

    ID2D1GradientStopCollection* stop_coll = nullptr;
    if (FAILED(c->rt->CreateGradientStopCollection(
            d2d_stops, count, D2D1_GAMMA_2_2, D2D1_EXTEND_MODE_CLAMP, &stop_coll)) ||
        !stop_coll) {
        return;
    }

    ID2D1LinearGradientBrush* brush = nullptr;
    D2D1_LINEAR_GRADIENT_BRUSH_PROPERTIES props = D2D1::LinearGradientBrushProperties(
        D2D1::Point2F(x0, y0),
        D2D1::Point2F(x1, y1));
    if (SUCCEEDED(c->rt->CreateLinearGradientBrush(props, stop_coll, &brush)) && brush) {
        /* Target is already clipped to dirty rect and any active user clips,
         * so filling a large rect stays correct under arbitrary transforms. */
        c->rt->FillRectangle(D2D1::RectF(-1.0e6f, -1.0e6f, 1.0e6f, 1.0e6f), brush);
        brush->Release();
    }
    stop_coll->Release();
}

/* Text */

void skim_os_draw_font(SkimDrawCtx dc, const char* family, float size) {
    skim_os_draw_font_styled(dc, family, size, 0);
}

void skim_os_draw_font_styled(SkimDrawCtx dc, const char* family, float size, uint8_t style_flags) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    if (family && family[0] != '\0') {
        c->font_family = skim_win::utf8_to_wide(family);
    } else {
        c->font_family = L"Segoe UI";
    }
    c->font_size = size > 1.0f ? size : 1.0f;
    c->font_style = style_flags;
}

void skim_os_draw_text_color(SkimDrawCtx dc, float r, float g, float b, float a) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    c->text_r = r;
    c->text_g = g;
    c->text_b = b;
    c->text_a = a;
}

void skim_os_draw_text_align(SkimDrawCtx dc, uint8_t h_align, uint8_t v_align) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    c->h_align = h_align;
    c->v_align = v_align;
}

void skim_os_draw_text(SkimDrawCtx dc, const char* str, float x, float y) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || !str || str[0] == '\0') return;
    std::wstring wide = skim_win::utf8_to_wide(str);
    if (wide.empty()) return;

    IDWriteTextLayout* layout = skim_win::make_text_layout(c, wide);
    if (!layout) return;

    DWRITE_TEXT_METRICS tm = {};
    float ox = x;
    float oy = y;
    if (SUCCEEDED(layout->GetMetrics(&tm))) {
        if (c->h_align == SKIM_ALIGN_CENTER) {
            ox -= tm.width * 0.5f;
        } else if (c->h_align == SKIM_ALIGN_RIGHT) {
            ox -= tm.width;
        }
        if (c->v_align == SKIM_ALIGN_CENTER) {
            oy -= tm.height * 0.5f;
        } else if (c->v_align == SKIM_ALIGN_BOTTOM) {
            oy -= tm.height;
        }
    }

    float dpi_x = 96.0f;
    float dpi_y = 96.0f;
    c->rt->GetDpi(&dpi_x, &dpi_y);
    float sx = dpi_x > 0.0f ? dpi_x / 96.0f : 1.0f;
    float sy = dpi_y > 0.0f ? dpi_y / 96.0f : 1.0f;
    ox = std::floor(ox * sx + 0.5f) / sx;
    oy = std::floor(oy * sy + 0.5f) / sy;

    ID2D1SolidColorBrush* br = c->get_brush(c->text_r, c->text_g, c->text_b, c->text_a);
    if (br) {
        c->rt->DrawTextLayout(D2D1::Point2F(ox, oy), layout, br, D2D1_DRAW_TEXT_OPTIONS_NONE);
    }
    layout->Release();
}

SkimTextMetrics skim_os_draw_measure_text(SkimDrawCtx dc, const char* str) {
    SkimTextMetrics out = {0, 0, 0, 0};
    auto* c = skim_win::valid_dc(dc);
    if (!c || !str) return out;
    std::wstring wide = skim_win::utf8_to_wide(str);

    IDWriteTextLayout* layout = skim_win::make_text_layout(c, wide);
    if (!layout) return out;

    DWRITE_TEXT_METRICS tm = {};
    if (SUCCEEDED(layout->GetMetrics(&tm))) {
        out.width = tm.widthIncludingTrailingWhitespace;
        out.height = tm.height;
    }

    DWRITE_LINE_METRICS lm = {};
    UINT32 line_count = 0;
    if (SUCCEEDED(layout->GetLineMetrics(&lm, 1, &line_count)) && line_count > 0) {
        out.ascent = lm.baseline;
        out.descent = lm.height > lm.baseline ? lm.height - lm.baseline : 0.0f;
    } else if (out.height > 0.0f) {
        out.ascent = out.height * 0.8f;
        out.descent = out.height * 0.2f;
    }

    layout->Release();
    return out;
}

/* ============================================================================
 * Offscreen Surface (top-down DIBSection + D2D DCRenderTarget -> RGBA8)
 * ========================================================================= */

struct SkimWinSurface {
    HDC mem_dc = nullptr;
    HBITMAP dib = nullptr;
    HGDIOBJ old_bmp = nullptr;
    void* bits = nullptr;
    ID2D1DCRenderTarget* rt = nullptr;
    skim_win::SkimWinDrawCtx dc;
    uint32_t logical_w = 0;
    uint32_t logical_h = 0;
    uint32_t phys_w = 0;
    uint32_t phys_h = 0;
    float scale = 1.0f;
};

static uint32_t skim_win_calc_phys(uint32_t logical, float scale) {
    int32_t p = static_cast<int32_t>(std::lround(static_cast<double>(logical) * static_cast<double>(scale)));
    return p > 0 ? static_cast<uint32_t>(p) : 1u;
}

SkimSurface skim_os_surface_create(uint32_t logical_w, uint32_t logical_h, float scale) {
    if (logical_w == 0 || logical_h == 0) return nullptr;
    ID2D1Factory* factory = skim_win::d2d_factory();
    if (!factory) return nullptr;

    float s = scale > 0.0f ? scale : 1.0f;
    uint32_t phys_w = skim_win_calc_phys(logical_w, s);
    uint32_t phys_h = skim_win_calc_phys(logical_h, s);

    HDC screen_dc = GetDC(nullptr);
    HDC mem_dc = CreateCompatibleDC(screen_dc);
    ReleaseDC(nullptr, screen_dc);
    if (!mem_dc) return nullptr;

    BITMAPINFO bmi = {};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = static_cast<LONG>(phys_w);
    bmi.bmiHeader.biHeight = -static_cast<LONG>(phys_h); /* top-down */
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* bits = nullptr;
    HBITMAP dib = CreateDIBSection(mem_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!dib || !bits) {
        if (dib) DeleteObject(dib);
        DeleteDC(mem_dc);
        return nullptr;
    }
    HGDIOBJ old_bmp = SelectObject(mem_dc, dib);

    D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
        96.0f * s,
        96.0f * s,
        D2D1_RENDER_TARGET_USAGE_NONE,
        D2D1_FEATURE_LEVEL_DEFAULT);

    ID2D1DCRenderTarget* rt = nullptr;
    if (FAILED(factory->CreateDCRenderTarget(&props, &rt)) || !rt) {
        SelectObject(mem_dc, old_bmp);
        DeleteObject(dib);
        DeleteDC(mem_dc);
        return nullptr;
    }

    auto* impl = new (std::nothrow) SkimWinSurface();
    if (!impl) {
        rt->Release();
        SelectObject(mem_dc, old_bmp);
        DeleteObject(dib);
        DeleteDC(mem_dc);
        return nullptr;
    }
    impl->mem_dc = mem_dc;
    impl->dib = dib;
    impl->old_bmp = old_bmp;
    impl->bits = bits;
    impl->rt = rt;
    impl->logical_w = logical_w;
    impl->logical_h = logical_h;
    impl->phys_w = phys_w;
    impl->phys_h = phys_h;
    impl->scale = s;
    std::memset(bits, 0, static_cast<size_t>(phys_w) * static_cast<size_t>(phys_h) * 4u);
    return impl;
}

SkimDrawCtx skim_os_surface_begin_draw(SkimSurface surface) {
    auto* impl = static_cast<SkimWinSurface*>(surface);
    if (!impl || !impl->rt || !impl->mem_dc) return nullptr;

    RECT rc = {0, 0, static_cast<LONG>(impl->phys_w), static_cast<LONG>(impl->phys_h)};
    if (FAILED(impl->rt->BindDC(impl->mem_dc, &rc))) return nullptr;

    impl->rt->BeginDraw();
    impl->rt->SetTransform(D2D1::Matrix3x2F::Identity());
    SkimRect dirty = {0.0f, 0.0f, static_cast<float>(impl->logical_w), static_cast<float>(impl->logical_h)};
    impl->dc.begin(impl->rt, static_cast<float>(impl->logical_w), static_cast<float>(impl->logical_h), dirty);
    return &impl->dc;
}

void skim_os_surface_end_draw(SkimSurface surface) {
    auto* impl = static_cast<SkimWinSurface*>(surface);
    if (!impl || !impl->rt) return;
    impl->dc.end();
    impl->rt->EndDraw();
    GdiFlush();
}

bool skim_os_surface_copy_rgba(SkimSurface surface, uint8_t* dst, uint32_t dst_stride) {
    auto* impl = static_cast<SkimWinSurface*>(surface);
    if (!impl || !impl->bits || !dst) return false;
    uint32_t row_bytes = impl->phys_w * 4u;
    if (dst_stride < row_bytes) return false;

    GdiFlush();
    const uint8_t* src = static_cast<const uint8_t*>(impl->bits);
    for (uint32_t y = 0; y < impl->phys_h; ++y) {
        const uint8_t* srow = src + static_cast<size_t>(y) * static_cast<size_t>(row_bytes);
        uint8_t* drow = dst + static_cast<size_t>(y) * static_cast<size_t>(dst_stride);
        for (uint32_t x = 0; x < impl->phys_w; ++x) {
            const uint8_t* s = srow + static_cast<size_t>(x) * 4u;
            uint8_t* d = drow + static_cast<size_t>(x) * 4u;
            uint32_t b = s[0], g = s[1], r = s[2], a = s[3];
            if (a == 0u) {
                r = 0u; g = 0u; b = 0u;
            } else if (a < 255u) {
                r = std::min<uint32_t>(255u, (r * 255u + a / 2u) / a);
                g = std::min<uint32_t>(255u, (g * 255u + a / 2u) / a);
                b = std::min<uint32_t>(255u, (b * 255u + a / 2u) / a);
            }
            d[0] = static_cast<uint8_t>(r);
            d[1] = static_cast<uint8_t>(g);
            d[2] = static_cast<uint8_t>(b);
            d[3] = static_cast<uint8_t>(a);
        }
    }
    return true;
}

void skim_os_surface_destroy(SkimSurface surface) {
    auto* impl = static_cast<SkimWinSurface*>(surface);
    if (!impl) return;
    impl->dc.release_resources();
    skim_win::safe_release(impl->rt);
    if (impl->mem_dc && impl->old_bmp) {
        SelectObject(impl->mem_dc, impl->old_bmp);
    }
    if (impl->dib) DeleteObject(impl->dib);
    if (impl->mem_dc) DeleteDC(impl->mem_dc);
    delete impl;
}

} /* extern "C" */
