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

    font_family = L"Segoe UI";
    font_size = 13.0f;
    text_r = text_g = text_b = 0.0f;
    text_a = 1.0f;
    h_align = SKIM_ALIGN_LEFT;
    v_align = SKIM_ALIGN_TOP;

    pushed_clips = 0;
    save_stack.clear();
    path_cmds.clear();
    has_path_point = false;
    path_cur_x = 0.0f;
    path_cur_y = 0.0f;
}

void SkimWinDrawCtx::end() {
    if (rt) {
        while (pushed_clips > 0) {
            rt->PopAxisAlignedClip();
            pushed_clips--;
        }
    }
    save_stack.clear();
    path_cmds.clear();
    valid = false;
}

void SkimWinDrawCtx::release_resources() {
    safe_release(solid_brush);
    safe_release(text_format);
    format_family.clear();
    format_size = 0.0f;
    rt = nullptr;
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
    if (text_format && format_size == sz && format_family == fam) {
        return text_format;
    }
    safe_release(text_format);
    HRESULT hr = dw->CreateTextFormat(
        fam,
        nullptr,
        DWRITE_FONT_WEIGHT_NORMAL,
        DWRITE_FONT_STYLE_NORMAL,
        DWRITE_FONT_STRETCH_NORMAL,
        sz,
        L"",
        &text_format);
    if (FAILED(hr)) {
        hr = dw->CreateTextFormat(
            L"Segoe UI",
            nullptr,
            DWRITE_FONT_WEIGHT_NORMAL,
            DWRITE_FONT_STYLE_NORMAL,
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
    c->line_width = width > 0.0f ? width : 0.0f;
}

void skim_os_draw_stroke_line(SkimDrawCtx dc, float x0, float y0, float x1, float y1) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || c->line_width <= 0.0f) return;
    ID2D1SolidColorBrush* br = c->get_brush(c->stroke_r, c->stroke_g, c->stroke_b, c->stroke_a);
    if (!br) return;
    c->rt->DrawLine(D2D1::Point2F(x0, y0), D2D1::Point2F(x1, y1), br, c->line_width);
}

void skim_os_draw_stroke_rect(SkimDrawCtx dc, float x, float y, float w, float h) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || c->line_width <= 0.0f || w <= 0.0f || h <= 0.0f) return;
    ID2D1SolidColorBrush* br = c->get_brush(c->stroke_r, c->stroke_g, c->stroke_b, c->stroke_a);
    if (!br) return;
    c->rt->DrawRectangle(D2D1::RectF(x, y, x + w, y + h), br, c->line_width);
}

void skim_os_draw_stroke_circle(SkimDrawCtx dc, float cx, float cy, float radius) {
    skim_os_draw_stroke_ellipse(dc, cx, cy, radius, radius);
}

void skim_os_draw_stroke_ellipse(SkimDrawCtx dc, float cx, float cy, float rx, float ry) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || c->line_width <= 0.0f || rx <= 0.0f || ry <= 0.0f) return;
    ID2D1SolidColorBrush* br = c->get_brush(c->stroke_r, c->stroke_g, c->stroke_b, c->stroke_a);
    if (!br) return;
    c->rt->DrawEllipse(D2D1::Ellipse(D2D1::Point2F(cx, cy), rx, ry), br, c->line_width);
}

void skim_os_draw_stroke_round_rect(SkimDrawCtx dc, float x, float y, float w, float h, float radius) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || c->line_width <= 0.0f || w <= 0.0f || h <= 0.0f) return;
    ID2D1SolidColorBrush* br = c->get_brush(c->stroke_r, c->stroke_g, c->stroke_b, c->stroke_a);
    if (!br) return;
    float r = std::max(0.0f, std::min(radius, std::min(w, h) * 0.5f));
    c->rt->DrawRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(x, y, x + w, y + h), r, r), br, c->line_width);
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
        c->rt->DrawGeometry(geom, br, c->line_width);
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
            c->rt->DrawGeometry(geom, stroke_br, c->line_width);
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
    st.clip_count = c->pushed_clips;
    st.fill_r = c->fill_r; st.fill_g = c->fill_g; st.fill_b = c->fill_b; st.fill_a = c->fill_a;
    st.stroke_r = c->stroke_r; st.stroke_g = c->stroke_g; st.stroke_b = c->stroke_b; st.stroke_a = c->stroke_a;
    st.line_width = c->line_width;
    st.text_r = c->text_r; st.text_g = c->text_g; st.text_b = c->text_b; st.text_a = c->text_a;
    st.h_align = c->h_align;
    st.v_align = c->v_align;
    st.font_family = c->font_family;
    st.font_size = c->font_size;
    c->save_stack.push_back(std::move(st));
}

void skim_os_draw_restore(SkimDrawCtx dc) {
    auto* c = skim_win::valid_dc(dc);
    if (!c || c->save_stack.empty()) return;
    skim_win::DrawState st = std::move(c->save_stack.back());
    c->save_stack.pop_back();

    while (c->pushed_clips > st.clip_count) {
        c->rt->PopAxisAlignedClip();
        c->pushed_clips--;
    }
    c->rt->SetTransform(st.transform);
    c->fill_r = st.fill_r; c->fill_g = st.fill_g; c->fill_b = st.fill_b; c->fill_a = st.fill_a;
    c->stroke_r = st.stroke_r; c->stroke_g = st.stroke_g; c->stroke_b = st.stroke_b; c->stroke_a = st.stroke_a;
    c->line_width = st.line_width;
    c->text_r = st.text_r; c->text_g = st.text_g; c->text_b = st.text_b; c->text_a = st.text_a;
    c->h_align = st.h_align;
    c->v_align = st.v_align;
    c->font_family = std::move(st.font_family);
    c->font_size = st.font_size;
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
    c->pushed_clips++;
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
        D2D1_RECT_F fill_rc = D2D1::RectF(
            c->dirty.x, c->dirty.y,
            c->dirty.x + c->dirty.w, c->dirty.y + c->dirty.h);
        if (fill_rc.right <= fill_rc.left || fill_rc.bottom <= fill_rc.top) {
            fill_rc = D2D1::RectF(0.0f, 0.0f, c->width, c->height);
        }
        c->rt->FillRectangle(fill_rc, brush);
        brush->Release();
    }
    stop_coll->Release();
}

/* Text */

void skim_os_draw_font(SkimDrawCtx dc, const char* family, float size) {
    auto* c = skim_win::valid_dc(dc);
    if (!c) return;
    if (family && family[0] != '\0') {
        c->font_family = skim_win::utf8_to_wide(family);
    } else {
        c->font_family = L"Segoe UI";
    }
    c->font_size = size > 1.0f ? size : 1.0f;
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

} /* extern "C" */
