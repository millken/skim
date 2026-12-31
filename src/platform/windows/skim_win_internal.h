#ifndef SKIM_WIN_INTERNAL_H
#define SKIM_WIN_INTERNAL_H

#include "skim_abi.h"

#include <windows.h>
#include <windowsx.h>
#include <d2d1.h>
#include <d2d1helper.h>
#include <dwrite.h>
#include <dwmapi.h>
#include <shellscalingapi.h>
#include <objbase.h>

#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

/* MinGW / older _WIN32_WINNT compatibility guards */
#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

#ifndef DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2
#define DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 ((HANDLE)(intptr_t)-4)
#endif

#ifndef DWMWA_NCRENDERING_POLICY
#define DWMWA_NCRENDERING_POLICY 2
#endif

#ifndef DWMNCRP_DISABLED
#define DWMNCRP_DISABLED 1
#endif

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif

#ifndef WM_DPICHANGED
#define WM_DPICHANGED 0x02E0
#endif

#ifndef WM_MOUSEHWHEEL
#define WM_MOUSEHWHEEL 0x020E
#endif

#ifndef SKIM_WM_DISPATCH
#define SKIM_WM_DISPATCH (WM_APP + 0x101)
#endif

#ifndef SKIM_WM_LAYERED_PAINT
#define SKIM_WM_LAYERED_PAINT (WM_APP + 0x102)
#endif

#ifndef SKIM_WM_TIMER
#define SKIM_WM_TIMER (WM_APP + 0x103)
#endif

namespace skim_win {

template <typename T>
inline void safe_release(T*& p) {
    if (p) {
        p->Release();
        p = nullptr;
    }
}

inline std::wstring utf8_to_wide(const char* s, int len = -1) {
    if (!s || (len == 0) || (len < 0 && s[0] == '\0')) {
        return {};
    }
    int needed = MultiByteToWideChar(CP_UTF8, 0, s, len, nullptr, 0);
    if (needed <= 0) {
        return {};
    }
    std::wstring out;
    if (len < 0) {
        /* needed includes trailing NUL */
        out.resize(static_cast<size_t>(needed));
        MultiByteToWideChar(CP_UTF8, 0, s, -1, out.data(), needed);
        if (!out.empty() && out.back() == L'\0') {
            out.pop_back();
        }
    } else {
        out.resize(static_cast<size_t>(needed));
        MultiByteToWideChar(CP_UTF8, 0, s, len, out.data(), needed);
    }
    return out;
}

inline std::string wide_to_utf8(const wchar_t* s, int len = -1) {
    if (!s || (len == 0) || (len < 0 && s[0] == L'\0')) {
        return {};
    }
    int needed = WideCharToMultiByte(CP_UTF8, 0, s, len, nullptr, 0, nullptr, nullptr);
    if (needed <= 0) {
        return {};
    }
    std::string out;
    if (len < 0) {
        out.resize(static_cast<size_t>(needed));
        WideCharToMultiByte(CP_UTF8, 0, s, -1, out.data(), needed, nullptr, nullptr);
        if (!out.empty() && out.back() == '\0') {
            out.pop_back();
        }
    } else {
        out.resize(static_cast<size_t>(needed));
        WideCharToMultiByte(CP_UTF8, 0, s, len, out.data(), needed, nullptr, nullptr);
    }
    return out;
}

inline float clamp01(float v) {
    if (v < 0.0f) return 0.0f;
    if (v > 1.0f) return 1.0f;
    return v;
}

/* Shared factories and dispatch window (owned by app.cpp) */
HINSTANCE app_hinstance();
bool app_is_accessory();
ID2D1Factory* d2d_factory();
IDWriteFactory* dwrite_factory();
HWND dispatch_hwnd();
float monitor_dpi_scale(HMONITOR mon);
float window_effective_dpi_scale(HWND hwnd);
SkimCapabilities win_capabilities();

/* Image representation (owned by image.cpp) */
struct SkimWinImage {
    uint32_t width = 0;
    uint32_t height = 0;
    std::vector<uint8_t> bgra; /* premultiplied BGRA8, tightly packed */
};

/* Path command recording for repeatable fill / stroke / fill_stroke */
enum class PathCmdKind : uint8_t {
    MoveTo,
    LineTo,
    CurveTo,
    Close,
};

struct PathCmd {
    PathCmdKind kind;
    float x1, y1, x2, y2, x3, y3;
};

enum class ClipKind : uint8_t {
    AxisAligned,
    Layer,
};

struct DrawState {
    D2D1_MATRIX_3X2_F transform;
    size_t clip_count;
    float fill_r, fill_g, fill_b, fill_a;
    float stroke_r, stroke_g, stroke_b, stroke_a;
    float line_width;
    uint8_t line_cap;
    uint8_t line_join;
    float dash_pattern[16];
    uint32_t dash_count;
    float dash_offset;
    float text_r, text_g, text_b, text_a;
    uint8_t h_align;
    uint8_t v_align;
    std::wstring font_family;
    float font_size;
    uint8_t font_style = 0;
    uint8_t image_filter = SKIM_IMAGE_FILTER_LINEAR;
};

/* Transient per-paint DrawContext (owned by draw.cpp) */
struct SkimWinDrawCtx {
    ID2D1RenderTarget* rt = nullptr;
    ID2D1SolidColorBrush* solid_brush = nullptr;
    ID2D1StrokeStyle* stroke_style = nullptr;
    bool stroke_style_dirty = true;
    IDWriteTextFormat* text_format = nullptr;
    std::wstring format_family;
    float format_size = 0.0f;
    uint8_t format_style = 0;

    bool valid = false;
    float width = 0.0f;
    float height = 0.0f;
    SkimRect dirty = {0, 0, 0, 0};

    float fill_r = 0.0f, fill_g = 0.0f, fill_b = 0.0f, fill_a = 1.0f;
    float stroke_r = 0.0f, stroke_g = 0.0f, stroke_b = 0.0f, stroke_a = 1.0f;
    float line_width = 1.0f;
    uint8_t line_cap = SKIM_LINE_CAP_BUTT;
    uint8_t line_join = SKIM_LINE_JOIN_MITER;
    float dash_pattern[16] = {};
    uint32_t dash_count = 0;
    float dash_offset = 0.0f;

    std::wstring font_family = L"Segoe UI";
    float font_size = 13.0f;
    uint8_t font_style = 0;
    uint8_t image_filter = SKIM_IMAGE_FILTER_LINEAR;
    float text_r = 0.0f, text_g = 0.0f, text_b = 0.0f, text_a = 1.0f;
    uint8_t h_align = SKIM_ALIGN_LEFT;
    uint8_t v_align = SKIM_ALIGN_TOP;

    std::vector<ClipKind> pushed_clips;
    std::vector<DrawState> save_stack;
    std::vector<PathCmd> path_cmds;
    bool has_path_point = false;
    float path_cur_x = 0.0f;
    float path_cur_y = 0.0f;

    void begin(ID2D1RenderTarget* target, float w, float h, SkimRect dirty_rect);
    void end();
    void pop_one_clip();
    ID2D1SolidColorBrush* get_brush(float r, float g, float b, float a);
    ID2D1StrokeStyle* get_stroke_style();
    IDWriteTextFormat* get_text_format();
    void release_resources();
};

} /* namespace skim_win */

#endif /* SKIM_WIN_INTERNAL_H */
