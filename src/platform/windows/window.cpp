#include "skim_win_internal.h"

#include <algorithm>
#include <cmath>
#include <imm.h>
#include <vector>

namespace skim_win {

namespace {

constexpr const wchar_t* kWindowClass = L"SkimWinWindow";
constexpr const wchar_t* kEditProp = L"SkimEditOwner";

struct SkimWinWindow {
    HWND hwnd = nullptr;
    SkimWindowFlags flags = 0;
    SkimWindowCallbacks cbs = {};
    float scale = 1.0f;
    float opacity = 1.0f;
    HICON custom_icon = nullptr;

    /* Unified Direct2D DC render target */
    ID2D1DCRenderTarget* rt = nullptr;
    SkimWinDrawCtx draw_ctx = {};

    /* Layered (transparent) 32-bit top-down premultiplied DIB backing */
    HDC mem_dc = nullptr;
    HBITMAP dib = nullptr;
    HBITMAP old_bmp = nullptr;
    void* dib_bits = nullptr;
    int dib_w = 0;
    int dib_h = 0;
    bool paint_queued = false;
    bool has_dirty = false;
    SkimRect dirty_rect = {0, 0, 0, 0}; /* logical points */

    /* Input state */
    uint8_t cursor_shape = SKIM_CURSOR_ARROW;
    bool tracking_mouse = false;
    bool mouse_down = false;
    bool has_last_mouse = false;
    float last_mouse_x = 0.0f;
    float last_mouse_y = 0.0f;
    int32_t drag_button = SKIM_MOUSE_NONE;
    int32_t hit_mode = -1; /* <0 full, ==0 click-through, >0 regions */
    std::vector<SkimRect> hit_regions;

    /* Inline IME child EDIT */
    HWND edit_hwnd = nullptr;
    WNDPROC edit_orig_proc = nullptr;
    bool edit_closing = false;
    SkimRect edit_rect = {0, 0, 0, 0};

    /* Canvas IME state (live WYSIWYG text editing) */
    bool ime_active = false;
    SkimRect ime_rect = {0, 0, 0, 0};
    wchar_t high_surrogate = 0;

    void apply_ime_rect() {
        if (!hwnd || !IsWindow(hwnd)) return;
        HIMC himc = ImmGetContext(hwnd);
        if (!himc) return;
        float s = scale > 0.0f ? scale : 1.0f;
        LONG x = static_cast<LONG>(std::lround(ime_rect.x * s));
        LONG y = static_cast<LONG>(std::lround(ime_rect.y * s));
        LONG w = std::max<LONG>(1, static_cast<LONG>(std::lround(ime_rect.w * s)));
        LONG h = std::max<LONG>(1, static_cast<LONG>(std::lround(ime_rect.h * s)));
        COMPOSITIONFORM cf = {};
        cf.dwStyle = CFS_POINT;
        cf.ptCurrentPos = {x, y};
        ImmSetCompositionWindow(himc, &cf);
        CANDIDATEFORM cand = {};
        cand.dwIndex = 0;
        cand.dwStyle = CFS_EXCLUDE;
        cand.ptCurrentPos = {x, y + h};
        cand.rcArea = {x, y, x + w, y + h};
        ImmSetCandidateWindow(himc, &cand);
        ImmReleaseContext(hwnd, himc);
    }

    bool is_transparent() const { return (flags & SKIM_WIN_TRANSPARENT) != 0; }
    bool is_non_activating() const { return (flags & SKIM_WIN_NON_ACTIVATING) != 0; }
    bool is_always_on_top() const { return (flags & SKIM_WIN_ALWAYS_ON_TOP) != 0; }
    bool is_exclude_capture() const { return (flags & SKIM_WIN_EXCLUDE_FROM_CAPTURE) != 0; }
    bool is_no_shadow() const { return (flags & SKIM_WIN_NO_SHADOW) != 0; }

    void release_dib() {
        if (mem_dc && old_bmp) {
            SelectObject(mem_dc, old_bmp);
            old_bmp = nullptr;
        }
        if (dib) {
            DeleteObject(dib);
            dib = nullptr;
        }
        if (mem_dc) {
            DeleteDC(mem_dc);
            mem_dc = nullptr;
        }
        dib_bits = nullptr;
        dib_w = 0;
        dib_h = 0;
    }

    bool ensure_dib(int phys_w, int phys_h) {
        if (phys_w < 1) phys_w = 1;
        if (phys_h < 1) phys_h = 1;
        if (mem_dc && dib && dib_w == phys_w && dib_h == phys_h) {
            return true;
        }
        release_dib();

        HDC screen_dc = GetDC(nullptr);
        mem_dc = CreateCompatibleDC(screen_dc);
        ReleaseDC(nullptr, screen_dc);
        if (!mem_dc) return false;

        BITMAPINFO bmi = {};
        bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        bmi.bmiHeader.biWidth = phys_w;
        bmi.bmiHeader.biHeight = -phys_h; /* top-down */
        bmi.bmiHeader.biPlanes = 1;
        bmi.bmiHeader.biBitCount = 32;
        bmi.bmiHeader.biCompression = BI_RGB;

        dib = CreateDIBSection(mem_dc, &bmi, DIB_RGB_COLORS, &dib_bits, nullptr, 0);
        if (!dib || !dib_bits) {
            release_dib();
            return false;
        }
        old_bmp = static_cast<HBITMAP>(SelectObject(mem_dc, dib));
        std::memset(dib_bits, 0, static_cast<size_t>(phys_w) * static_cast<size_t>(phys_h) * 4);
        dib_w = phys_w;
        dib_h = phys_h;
        return true;
    }

    bool ensure_render_target() {
        if (rt) return true;
        ID2D1Factory* factory = d2d_factory();
        if (!factory) return false;

        float dpi = 96.0f * (scale > 0.0f ? scale : 1.0f);
        D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
            D2D1_RENDER_TARGET_TYPE_DEFAULT,
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
            dpi,
            dpi,
            D2D1_RENDER_TARGET_USAGE_NONE,
            D2D1_FEATURE_LEVEL_DEFAULT);

        if (FAILED(factory->CreateDCRenderTarget(&props, &rt))) {
            rt = nullptr;
            return false;
        }
        return true;
    }

    void reset_render_target() {
        draw_ctx.release_resources();
        safe_release(rt);
    }

    void queue_layered_paint(SkimRect logical_dirty, bool full) {
        RECT cr = {};
        GetClientRect(hwnd, &cr);
        float lw = static_cast<float>(cr.right - cr.left) / (scale > 0.0f ? scale : 1.0f);
        float lh = static_cast<float>(cr.bottom - cr.top) / (scale > 0.0f ? scale : 1.0f);
        SkimRect r = full ? SkimRect{0.0f, 0.0f, lw, lh} : logical_dirty;

        if (!has_dirty) {
            dirty_rect = r;
            has_dirty = true;
        } else {
            float x0 = std::min(dirty_rect.x, r.x);
            float y0 = std::min(dirty_rect.y, r.y);
            float x1 = std::max(dirty_rect.x + dirty_rect.w, r.x + r.w);
            float y1 = std::max(dirty_rect.y + dirty_rect.h, r.y + r.h);
            dirty_rect = {x0, y0, x1 - x0, y1 - y0};
        }

        if (!paint_queued && hwnd) {
            paint_queued = true;
            PostMessageW(hwnd, SKIM_WM_LAYERED_PAINT, 0, 0);
        }
    }

    void render_layered(bool force_full) {
        if (!hwnd || !IsWindow(hwnd)) return;
        RECT cr = {};
        if (!GetClientRect(hwnd, &cr)) return;
        int phys_w = cr.right - cr.left;
        int phys_h = cr.bottom - cr.top;
        if (phys_w <= 0 || phys_h <= 0) return;

        float s = scale > 0.0f ? scale : 1.0f;
        float lw = static_cast<float>(phys_w) / s;
        float lh = static_cast<float>(phys_h) / s;

        SkimRect dirty = {0.0f, 0.0f, lw, lh};
        if (!force_full && has_dirty) {
            float x0 = std::max(0.0f, dirty_rect.x);
            float y0 = std::max(0.0f, dirty_rect.y);
            float x1 = std::min(lw, dirty_rect.x + dirty_rect.w);
            float y1 = std::min(lh, dirty_rect.y + dirty_rect.h);
            if (x1 > x0 && y1 > y0) {
                dirty = {x0, y0, x1 - x0, y1 - y0};
            }
        }
        has_dirty = false;

        if (!ensure_dib(phys_w, phys_h)) return;
        if (!ensure_render_target()) return;

        RECT full_rc = {0, 0, phys_w, phys_h};
        if (FAILED(rt->BindDC(mem_dc, &full_rc))) {
            reset_render_target();
            return;
        }
        rt->SetDpi(96.0f * s, 96.0f * s);
        rt->SetTransform(D2D1::Matrix3x2F::Identity());
        rt->BeginDraw();

        D2D1_RECT_F clip = D2D1::RectF(dirty.x, dirty.y, dirty.x + dirty.w, dirty.y + dirty.h);
        rt->PushAxisAlignedClip(clip, D2D1_ANTIALIAS_MODE_ALIASED);
        rt->Clear(D2D1::ColorF(0.0f, 0.0f, 0.0f, 0.0f));

        draw_ctx.begin(rt, lw, lh, dirty);
        if (cbs.on_draw) {
            cbs.on_draw(cbs.ctx, &draw_ctx);
        }
        draw_ctx.end();

        rt->PopAxisAlignedClip();
        HRESULT hr = rt->EndDraw();
        if (hr == D2DERR_RECREATE_TARGET) {
            reset_render_target();
            queue_layered_paint(dirty, force_full);
            return;
        }

        RECT wr = {};
        GetWindowRect(hwnd, &wr);
        POINT dst_pt = {wr.left, wr.top};
        POINT src_pt = {0, 0};
        SIZE sz = {phys_w, phys_h};
        BLENDFUNCTION blend = {};
        blend.BlendOp = AC_SRC_OVER;
        blend.BlendFlags = 0;
        blend.SourceConstantAlpha = static_cast<BYTE>(std::lround(clamp01(opacity) * 255.0f));
        blend.AlphaFormat = AC_SRC_ALPHA;

        HDC screen_dc = GetDC(nullptr);
        UpdateLayeredWindow(hwnd, screen_dc, &dst_pt, &sz, mem_dc, &src_pt, 0, &blend, ULW_ALPHA);
        ReleaseDC(nullptr, screen_dc);
    }

    void render_opaque(HDC hdc, const RECT& paint_rc) {
        if (!hwnd || !IsWindow(hwnd)) return;
        RECT cr = {};
        if (!GetClientRect(hwnd, &cr)) return;
        int phys_w = cr.right - cr.left;
        int phys_h = cr.bottom - cr.top;
        if (phys_w <= 0 || phys_h <= 0) return;

        float s = scale > 0.0f ? scale : 1.0f;
        float lw = static_cast<float>(phys_w) / s;
        float lh = static_cast<float>(phys_h) / s;

        SkimRect dirty = {
            static_cast<float>(paint_rc.left) / s,
            static_cast<float>(paint_rc.top) / s,
            static_cast<float>(paint_rc.right - paint_rc.left) / s,
            static_cast<float>(paint_rc.bottom - paint_rc.top) / s,
        };
        if (dirty.w <= 0.0f || dirty.h <= 0.0f) {
            dirty = {0.0f, 0.0f, lw, lh};
        }

        if (!ensure_render_target()) return;

        RECT full_rc = {0, 0, phys_w, phys_h};
        if (FAILED(rt->BindDC(hdc, &full_rc))) {
            reset_render_target();
            return;
        }
        rt->SetDpi(96.0f * s, 96.0f * s);
        rt->SetTransform(D2D1::Matrix3x2F::Identity());
        rt->BeginDraw();

        D2D1_RECT_F clip = D2D1::RectF(dirty.x, dirty.y, dirty.x + dirty.w, dirty.y + dirty.h);
        rt->PushAxisAlignedClip(clip, D2D1_ANTIALIAS_MODE_ALIASED);

        draw_ctx.begin(rt, lw, lh, dirty);
        if (cbs.on_draw) {
            cbs.on_draw(cbs.ctx, &draw_ctx);
        }
        draw_ctx.end();

        rt->PopAxisAlignedClip();
        HRESULT hr = rt->EndDraw();
        if (hr == D2DERR_RECREATE_TARGET) {
            reset_render_target();
            InvalidateRect(hwnd, &paint_rc, FALSE);
        }
    }

    void close_text_edit(bool commit) {
        if (!edit_hwnd || edit_closing) return;
        edit_closing = true;
        HWND edit = edit_hwnd;
        edit_hwnd = nullptr;

        std::string utf8;
        if (commit && IsWindow(edit)) {
            int len = GetWindowTextLengthW(edit);
            std::wstring wide(static_cast<size_t>(std::max(0, len)) + 1, L'\0');
            GetWindowTextW(edit, wide.data(), static_cast<int>(wide.size()));
            utf8 = wide_to_utf8(wide.c_str());
        }

        if (edit_orig_proc && IsWindow(edit)) {
            SetWindowLongPtrW(edit, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(edit_orig_proc));
        }
        edit_orig_proc = nullptr;
        RemovePropW(edit, kEditProp);
        if (IsWindow(edit)) {
            DestroyWindow(edit);
        }
        edit_closing = false;

        if (commit && cbs.on_edit_commit) {
            cbs.on_edit_commit(cbs.ctx, utf8.c_str());
        }
    }
};

uint32_t current_modifiers() {
    uint32_t mods = 0;
    if (GetKeyState(VK_SHIFT) & 0x8000) mods |= SKIM_MOD_SHIFT;
    if (GetKeyState(VK_CONTROL) & 0x8000) mods |= SKIM_MOD_CTRL;
    if (GetKeyState(VK_MENU) & 0x8000) mods |= SKIM_MOD_ALT;
    if ((GetKeyState(VK_LWIN) & 0x8000) || (GetKeyState(VK_RWIN) & 0x8000)) {
        mods |= SKIM_MOD_COMMAND;
    }
    return mods;
}

uint16_t translate_vk(WPARAM vk, LPARAM lp) {
    if (vk >= 'A' && vk <= 'Z') {
        return static_cast<uint16_t>(1 + (vk - 'A'));
    }
    if (vk >= '0' && vk <= '9') {
        return static_cast<uint16_t>(27 + (vk - '0'));
    }
    if (vk >= VK_F1 && vk <= VK_F12) {
        return static_cast<uint16_t>(51 + (vk - VK_F1));
    }
    bool extended = (lp & (1L << 24)) != 0;
    switch (vk) {
        case VK_RETURN: return 37;
        case VK_TAB:    return 38;
        case VK_SPACE:  return 39;
        case VK_BACK:   return 40;
        case VK_ESCAPE: return 41;
        case VK_DELETE: return 42;
        case VK_HOME:   return 43;
        case VK_END:    return 44;
        case VK_PRIOR:  return 45;
        case VK_NEXT:   return 46;
        case VK_LEFT:   return 47;
        case VK_RIGHT:  return 48;
        case VK_UP:     return 49;
        case VK_DOWN:   return 50;
        case VK_LSHIFT: return 63;
        case VK_RSHIFT: return 64;
        case VK_SHIFT: {
            UINT scan = (static_cast<UINT>(lp) >> 16) & 0xFF;
            return (MapVirtualKeyW(scan, MAPVK_VSC_TO_VK_EX) == VK_RSHIFT) ? 64 : 63;
        }
        case VK_LCONTROL: return 65;
        case VK_RCONTROL: return 66;
        case VK_CONTROL:  return extended ? 66 : 65;
        case VK_LMENU:    return 67;
        case VK_RMENU:    return 68;
        case VK_MENU:     return extended ? 68 : 67;
        case VK_LWIN:
        case VK_RWIN:     return 69;
        default:          return 0;
    }
}

int translate_vk_text(WPARAM vk, LPARAM lp, char out[16]) {
    BYTE kb[256] = {};
    if (!GetKeyboardState(kb)) return 0;
    UINT scan = (static_cast<UINT>(lp) >> 16) & 0xFF;
    wchar_t wbuf[8] = {};
    int rc = ToUnicode(static_cast<UINT>(vk), scan, kb, wbuf, 8, 0);
    if (rc <= 0) return 0;
    if (rc == 1 && (wbuf[0] < 0x20 || wbuf[0] == 0x7F)) return 0;
    int len = WideCharToMultiByte(CP_UTF8, 0, wbuf, rc, out, 16, nullptr, nullptr);
    return len > 0 ? len : 0;
}

LPCWSTR cursor_id_for_shape(uint8_t shape) {
    switch (shape) {
        case SKIM_CURSOR_POINTER:     return IDC_HAND;
        case SKIM_CURSOR_CROSSHAIR:   return IDC_CROSS;
        case SKIM_CURSOR_MOVE:        return IDC_SIZEALL;
        case SKIM_CURSOR_RESIZE_EW:   return IDC_SIZEWE;
        case SKIM_CURSOR_RESIZE_NS:   return IDC_SIZENS;
        case SKIM_CURSOR_RESIZE_NWSE: return IDC_SIZENWSE;
        case SKIM_CURSOR_RESIZE_NESW: return IDC_SIZENESW;
        case SKIM_CURSOR_IBEAM:       return IDC_IBEAM;
        case SKIM_CURSOR_ARROW:
        default:                      return IDC_ARROW;
    }
}

void compute_styles(SkimWindowFlags flags, DWORD& style, DWORD& ex_style) {
    style = 0;
    ex_style = 0;

    bool border = (flags & SKIM_WIN_BORDER) != 0;
    bool title = (flags & SKIM_WIN_TITLE) != 0;
    bool maximize = (flags & SKIM_WIN_MAXIMIZE) != 0;
    bool minimize = (flags & SKIM_WIN_MINIMIZE) != 0;
    bool close = (flags & SKIM_WIN_CLOSE) != 0;
    bool resizable = (flags & SKIM_WIN_RESIZABLE) != 0;
    bool transparent = (flags & SKIM_WIN_TRANSPARENT) != 0;
    bool always_on_top = (flags & SKIM_WIN_ALWAYS_ON_TOP) != 0;
    bool non_activating = (flags & SKIM_WIN_NON_ACTIVATING) != 0;
    bool fullscreen = (flags & SKIM_WIN_FULLSCREEN) != 0;

    if (fullscreen) {
        style = WS_POPUP;
        ex_style |= WS_EX_TOPMOST | WS_EX_TOOLWINDOW;
    } else if (transparent) {
        style = WS_POPUP;
        ex_style |= WS_EX_LAYERED;
        if (always_on_top || non_activating) {
            ex_style |= WS_EX_TOOLWINDOW;
        }
    } else if (!title) {
        style = WS_POPUP;
        if (border) {
            style |= WS_BORDER;
        }
        if (resizable) {
            style |= WS_THICKFRAME;
        }
    } else {
        style = WS_OVERLAPPED | WS_CAPTION;
        if (close) style |= WS_SYSMENU;
        if (minimize) style |= WS_MINIMIZEBOX;
        if (maximize) style |= WS_MAXIMIZEBOX;
        if (resizable) style |= WS_THICKFRAME;
    }

    if (always_on_top) ex_style |= WS_EX_TOPMOST;
    if (non_activating) ex_style |= WS_EX_NOACTIVATE;
}

void emit_mouse(
    SkimWinWindow* w,
    SkimMouseFn cb,
    LPARAM lp,
    int32_t button,
    int32_t clicks
) {
    if (!w) return;
    float s = w->scale > 0.0f ? w->scale : 1.0f;
    POINT pt = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
    float lx = static_cast<float>(pt.x) / s;
    float ly = static_cast<float>(pt.y) / s;
    float prev_x = w->has_last_mouse ? w->last_mouse_x : lx;
    float prev_y = w->has_last_mouse ? w->last_mouse_y : ly;
    w->last_mouse_x = lx;
    w->last_mouse_y = ly;
    w->has_last_mouse = true;
    if (cb) {
        cb(w->cbs.ctx, lx, ly, prev_x, prev_y, button, clicks, current_modifiers());
    }
}

BOOL CALLBACK count_visible_cb(HWND h, LPARAM lp) {
    if (IsWindowVisible(h)) {
        wchar_t cls[32] = {};
        if (GetClassNameW(h, cls, 32) > 0 && lstrcmpW(cls, kWindowClass) == 0) {
            *reinterpret_cast<int*>(lp) += 1;
        }
    }
    return TRUE;
}

int visible_skim_windows() {
    int count = 0;
    EnumThreadWindows(GetCurrentThreadId(), count_visible_cb, reinterpret_cast<LPARAM>(&count));
    return count;
}

struct MonitorMatchCtx {
    float lx;
    float ly;
    HMONITOR matched;
    float scale;
};

BOOL CALLBACK find_logical_monitor_cb(HMONITOR mon, HDC, LPRECT, LPARAM lp) {
    auto* ctx = reinterpret_cast<MonitorMatchCtx*>(lp);
    MONITORINFO mi = {};
    mi.cbSize = sizeof(mi);
    if (!GetMonitorInfoW(mon, &mi)) return TRUE;
    float s = monitor_dpi_scale(mon);
    if (s <= 0.0f) s = 1.0f;
    float left = static_cast<float>(mi.rcMonitor.left) / s;
    float top = static_cast<float>(mi.rcMonitor.top) / s;
    float right = static_cast<float>(mi.rcMonitor.right) / s;
    float bottom = static_cast<float>(mi.rcMonitor.bottom) / s;
    if (ctx->lx >= left && ctx->lx < right && ctx->ly >= top && ctx->ly < bottom) {
        ctx->matched = mon;
        ctx->scale = s;
        return FALSE;
    }
    return TRUE;
}

void adjust_window_rect_for_dpi(RECT* rc, DWORD style, DWORD ex_style, float scale) {
    using AdjustForDpiFn = BOOL(WINAPI*)(LPRECT, DWORD, BOOL, DWORD, UINT);
    static AdjustForDpiFn s_fn = nullptr;
    static bool s_looked = false;
    if (!s_looked) {
        s_looked = true;
        HMODULE u32 = GetModuleHandleW(L"user32.dll");
        if (u32) {
            s_fn = reinterpret_cast<AdjustForDpiFn>(
                reinterpret_cast<void*>(GetProcAddress(u32, "AdjustWindowRectExForDpi")));
        }
    }
    UINT dpi = static_cast<UINT>(std::lround(96.0f * (scale > 0.0f ? scale : 1.0f)));
    if (dpi == 0) dpi = 96;
    if (s_fn && s_fn(rc, style, FALSE, ex_style, dpi)) {
        return;
    }
    AdjustWindowRectEx(rc, style, FALSE, ex_style);
}

LRESULT CALLBACK edit_subclass_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    auto* w = static_cast<SkimWinWindow*>(GetPropW(hwnd, kEditProp));
    WNDPROC orig = w ? w->edit_orig_proc : nullptr;

    if (w) {
        if (msg == WM_KEYDOWN) {
            if (wp == VK_RETURN) {
                w->close_text_edit(true);
                return 0;
            }
            if (wp == VK_ESCAPE) {
                w->close_text_edit(false);
                return 0;
            }
        } else if (msg == WM_CHAR) {
            if (wp == '\r' || wp == '\n' || wp == 0x1B) {
                return 0;
            }
        } else if (msg == WM_KILLFOCUS) {
            w->close_text_edit(true);
            return 0;
        }
    }

    return orig ? CallWindowProcW(orig, hwnd, msg, wp, lp) : DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT CALLBACK window_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    auto* w = reinterpret_cast<SkimWinWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));

    if (msg == WM_NCCREATE) {
        auto* cs = reinterpret_cast<CREATESTRUCTW*>(lp);
        w = static_cast<SkimWinWindow*>(cs->lpCreateParams);
        if (w) {
            w->hwnd = hwnd;
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(w));
        }
        return DefWindowProcW(hwnd, msg, wp, lp);
    }

    if (!w) {
        return DefWindowProcW(hwnd, msg, wp, lp);
    }

    switch (msg) {
        case SKIM_WM_LAYERED_PAINT: {
            w->paint_queued = false;
            if (w->is_transparent()) {
                w->render_layered(false);
            }
            return 0;
        }

        case WM_ERASEBKGND:
            return 1;

        case WM_PAINT: {
            if (w->is_transparent()) {
                ValidateRect(hwnd, nullptr);
                if (!w->paint_queued) {
                    w->render_layered(true);
                }
                return 0;
            }
            PAINTSTRUCT ps = {};
            HDC hdc = BeginPaint(hwnd, &ps);
            if (hdc) {
                w->render_opaque(hdc, ps.rcPaint);
            }
            EndPaint(hwnd, &ps);
            return 0;
        }

        case WM_NCHITTEST: {
            LRESULT def = DefWindowProcW(hwnd, msg, wp, lp);
            if (def != HTCLIENT) {
                return def;
            }
            if (w->hit_mode == 0) {
                return HTTRANSPARENT;
            }
            POINT pt = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
            ScreenToClient(hwnd, &pt);
            float s = w->scale > 0.0f ? w->scale : 1.0f;
            float lx = static_cast<float>(pt.x) / s;
            float ly = static_cast<float>(pt.y) / s;

            if (w->hit_mode > 0) {
                bool inside = false;
                for (const SkimRect& r : w->hit_regions) {
                    if (r.w > 0.0f && r.h > 0.0f &&
                        lx >= r.x && lx < r.x + r.w &&
                        ly >= r.y && ly < r.y + r.h) {
                        inside = true;
                        break;
                    }
                }
                return inside ? HTCLIENT : HTTRANSPARENT;
            }
            if (w->cbs.on_hit_test) {
                return w->cbs.on_hit_test(w->cbs.ctx, lx, ly) ? HTCLIENT : HTTRANSPARENT;
            }
            return HTCLIENT;
        }

        case WM_MOUSEACTIVATE:
            if (w->is_non_activating()) {
                return MA_NOACTIVATE;
            }
            break;

        case WM_SETCURSOR:
            if (LOWORD(lp) == HTCLIENT) {
                SetCursor(LoadCursorW(nullptr, cursor_id_for_shape(w->cursor_shape)));
                return TRUE;
            }
            break;

        case WM_DPICHANGED: {
            UINT new_dpi = HIWORD(wp);
            if (new_dpi > 0) {
                w->scale = static_cast<float>(new_dpi) / 96.0f;
            }
            const RECT* suggested = reinterpret_cast<const RECT*>(lp);
            if (suggested) {
                SetWindowPos(
                    hwnd, nullptr,
                    suggested->left, suggested->top,
                    suggested->right - suggested->left,
                    suggested->bottom - suggested->top,
                    SWP_NOZORDER | SWP_NOACTIVATE);
            }
            if (w->rt) {
                w->rt->SetDpi(96.0f * w->scale, 96.0f * w->scale);
            }
            if (w->edit_hwnd) {
                float s = w->scale > 0.0f ? w->scale : 1.0f;
                int ex = static_cast<int>(std::lround(w->edit_rect.x * s));
                int ey = static_cast<int>(std::lround(w->edit_rect.y * s));
                int ew = std::max(16, static_cast<int>(std::lround(w->edit_rect.w * s)));
                int eh = std::max(16, static_cast<int>(std::lround(w->edit_rect.h * s)));
                if (w->is_transparent() || w->is_non_activating()) {
                    POINT scr = {ex, ey};
                    ClientToScreen(hwnd, &scr);
                    SetWindowPos(w->edit_hwnd, nullptr, scr.x, scr.y, ew, eh, SWP_NOZORDER | SWP_NOACTIVATE);
                } else {
                    MoveWindow(w->edit_hwnd, ex, ey, ew, eh, TRUE);
                }
            }
            if (w->is_transparent()) {
                w->release_dib();
                w->queue_layered_paint({0, 0, 0, 0}, true);
            } else {
                InvalidateRect(hwnd, nullptr, FALSE);
            }
            if (w->cbs.on_dpi_change) {
                w->cbs.on_dpi_change(w->cbs.ctx, w->scale);
            }
            return 0;
        }

        case WM_SIZE:
            if (wp != SIZE_MINIMIZED) {
                float s = w->scale > 0.0f ? w->scale : 1.0f;
                float lw = static_cast<float>(LOWORD(lp)) / s;
                float lh = static_cast<float>(HIWORD(lp)) / s;
                if (w->cbs.on_resize) {
                    w->cbs.on_resize(w->cbs.ctx, lw, lh);
                }
                if (w->is_transparent()) {
                    w->queue_layered_paint({0, 0, 0, 0}, true);
                } else {
                    InvalidateRect(hwnd, nullptr, FALSE);
                }
            }
            return 0;

        case WM_MOVE:
            if (w->cbs.on_moved) {
                RECT wr = {};
                if (GetWindowRect(hwnd, &wr)) {
                    float s = w->scale > 0.0f ? w->scale : 1.0f;
                    w->cbs.on_moved(
                        w->cbs.ctx,
                        static_cast<float>(wr.left) / s,
                        static_cast<float>(wr.top) / s);
                }
            }
            return 0;

        case WM_MOUSEMOVE: {
            if (!w->tracking_mouse) {
                TRACKMOUSEEVENT tme = {};
                tme.cbSize = sizeof(tme);
                tme.dwFlags = TME_LEAVE;
                tme.hwndTrack = hwnd;
                if (TrackMouseEvent(&tme)) {
                    w->tracking_mouse = true;
                    if (w->cbs.on_mouse_enter) {
                        w->cbs.on_mouse_enter(w->cbs.ctx);
                    }
                }
            }
            if (w->mouse_down) {
                emit_mouse(w, w->cbs.on_mouse_drag, lp, w->drag_button, 1);
            } else {
                emit_mouse(w, w->cbs.on_mouse_move, lp, SKIM_MOUSE_NONE, 1);
            }
            return 0;
        }

        case WM_MOUSELEAVE:
            w->tracking_mouse = false;
            if (w->cbs.on_mouse_exit) {
                w->cbs.on_mouse_exit(w->cbs.ctx);
            }
            return 0;

        case WM_LBUTTONDOWN:
            SetCapture(hwnd);
            w->mouse_down = true;
            w->drag_button = SKIM_MOUSE_LEFT;
            emit_mouse(w, w->cbs.on_mouse_down, lp, SKIM_MOUSE_LEFT, 1);
            return 0;

        case WM_LBUTTONDBLCLK:
            SetCapture(hwnd);
            w->mouse_down = true;
            w->drag_button = SKIM_MOUSE_LEFT;
            emit_mouse(w, w->cbs.on_mouse_down, lp, SKIM_MOUSE_LEFT, 2);
            return 0;

        case WM_LBUTTONUP:
            if (GetCapture() == hwnd) ReleaseCapture();
            w->mouse_down = false;
            w->drag_button = SKIM_MOUSE_NONE;
            emit_mouse(w, w->cbs.on_mouse_up, lp, SKIM_MOUSE_LEFT, 1);
            return 0;

        case WM_RBUTTONDOWN:
            SetCapture(hwnd);
            w->mouse_down = true;
            w->drag_button = SKIM_MOUSE_RIGHT;
            emit_mouse(w, w->cbs.on_mouse_down, lp, SKIM_MOUSE_RIGHT, 1);
            return 0;

        case WM_RBUTTONDBLCLK:
            SetCapture(hwnd);
            w->mouse_down = true;
            w->drag_button = SKIM_MOUSE_RIGHT;
            emit_mouse(w, w->cbs.on_mouse_down, lp, SKIM_MOUSE_RIGHT, 2);
            return 0;

        case WM_RBUTTONUP:
            if (GetCapture() == hwnd) ReleaseCapture();
            w->mouse_down = false;
            w->drag_button = SKIM_MOUSE_NONE;
            emit_mouse(w, w->cbs.on_mouse_up, lp, SKIM_MOUSE_RIGHT, 1);
            return 0;

        case WM_MBUTTONDOWN:
            SetCapture(hwnd);
            w->mouse_down = true;
            w->drag_button = SKIM_MOUSE_MIDDLE;
            emit_mouse(w, w->cbs.on_mouse_down, lp, SKIM_MOUSE_MIDDLE, 1);
            return 0;

        case WM_MBUTTONDBLCLK:
            SetCapture(hwnd);
            w->mouse_down = true;
            w->drag_button = SKIM_MOUSE_MIDDLE;
            emit_mouse(w, w->cbs.on_mouse_down, lp, SKIM_MOUSE_MIDDLE, 2);
            return 0;

        case WM_MBUTTONUP:
            if (GetCapture() == hwnd) ReleaseCapture();
            w->mouse_down = false;
            w->drag_button = SKIM_MOUSE_NONE;
            emit_mouse(w, w->cbs.on_mouse_up, lp, SKIM_MOUSE_MIDDLE, 1);
            return 0;

        case WM_MOUSEWHEEL: {
            if (w->cbs.on_scroll) {
                float dy = static_cast<float>(GET_WHEEL_DELTA_WPARAM(wp)) / static_cast<float>(WHEEL_DELTA);
                w->cbs.on_scroll(w->cbs.ctx, 0.0f, dy);
            }
            return 0;
        }

        case WM_MOUSEHWHEEL: {
            if (w->cbs.on_scroll) {
                float dx = static_cast<float>(GET_WHEEL_DELTA_WPARAM(wp)) / static_cast<float>(WHEEL_DELTA);
                w->cbs.on_scroll(w->cbs.ctx, dx, 0.0f);
            }
            return 0;
        }

        case WM_IME_STARTCOMPOSITION:
            if (w->ime_active) {
                w->apply_ime_rect();
                return 0;
            }
            break;

        case WM_IME_COMPOSITION:
            if (w->ime_active) {
                HIMC himc = ImmGetContext(hwnd);
                if (himc) {
                    if (lp & GCS_COMPSTR) {
                        LONG bytes = ImmGetCompositionStringW(himc, GCS_COMPSTR, nullptr, 0);
                        std::string utf8;
                        if (bytes > 0) {
                            std::wstring buf(static_cast<size_t>(bytes) / sizeof(wchar_t) + 1, L'\0');
                            ImmGetCompositionStringW(himc, GCS_COMPSTR, buf.data(), bytes);
                            utf8 = wide_to_utf8(buf.c_str());
                        }
                        LONG cursor = ImmGetCompositionStringW(himc, GCS_CURSORPOS, nullptr, 0);
                        if (w->cbs.on_ime_preedit) {
                            w->cbs.on_ime_preedit(w->cbs.ctx, utf8.c_str(), cursor > 0 ? static_cast<uint32_t>(cursor) : 0u);
                        }
                    }
                    if (lp & GCS_RESULTSTR) {
                        LONG bytes = ImmGetCompositionStringW(himc, GCS_RESULTSTR, nullptr, 0);
                        std::string utf8;
                        if (bytes > 0) {
                            std::wstring buf(static_cast<size_t>(bytes) / sizeof(wchar_t) + 1, L'\0');
                            ImmGetCompositionStringW(himc, GCS_RESULTSTR, buf.data(), bytes);
                            utf8 = wide_to_utf8(buf.c_str());
                        }
                        if (w->cbs.on_ime_preedit) {
                            w->cbs.on_ime_preedit(w->cbs.ctx, "", 0u);
                        }
                        if (!utf8.empty() && w->cbs.on_text_input) {
                            w->cbs.on_text_input(w->cbs.ctx, utf8.c_str());
                        }
                        ImmReleaseContext(hwnd, himc);
                        return 0;
                    }
                    ImmReleaseContext(hwnd, himc);
                }
                return 0;
            }
            break;

        case WM_IME_ENDCOMPOSITION:
            if (w->ime_active && w->cbs.on_ime_preedit) {
                w->cbs.on_ime_preedit(w->cbs.ctx, "", 0u);
                return 0;
            }
            break;

        case WM_CHAR:
            if (w->ime_active && w->cbs.on_text_input) {
                wchar_t ch = static_cast<wchar_t>(wp);
                if (ch >= 0xD800 && ch <= 0xDBFF) {
                    w->high_surrogate = ch;
                    return 0;
                }
                wchar_t seq[3] = {0, 0, 0};
                if (ch >= 0xDC00 && ch <= 0xDFFF && w->high_surrogate != 0) {
                    seq[0] = w->high_surrogate;
                    seq[1] = ch;
                    w->high_surrogate = 0;
                } else {
                    w->high_surrogate = 0;
                    if (ch < 0x20 || ch == 0x7F) return 0;
                    seq[0] = ch;
                }
                std::string utf8 = wide_to_utf8(seq);
                if (!utf8.empty()) {
                    w->cbs.on_text_input(w->cbs.ctx, utf8.c_str());
                }
                return 0;
            }
            break;

        case WM_KEYDOWN:
        case WM_SYSKEYDOWN: {
            if (w->ime_active && wp == VK_PROCESSKEY) {
                return 0;
            }
            if (w->cbs.on_key_down) {
                char text[16] = {};
                int text_len = translate_vk_text(wp, lp, text);
                uint16_t key = translate_vk(wp, lp);
                w->cbs.on_key_down(
                    w->cbs.ctx, key, current_modifiers(),
                    text_len > 0 ? text : nullptr, text_len);
            }
            if (msg == WM_SYSKEYDOWN) break;
            return 0;
        }

        case WM_KEYUP:
        case WM_SYSKEYUP: {
            if (w->cbs.on_key_up) {
                uint16_t key = translate_vk(wp, lp);
                w->cbs.on_key_up(w->cbs.ctx, key, current_modifiers(), nullptr, 0);
            }
            if (msg == WM_SYSKEYUP) break;
            return 0;
        }

        case WM_SETFOCUS:
            if (w->cbs.on_focus) {
                w->cbs.on_focus(w->cbs.ctx, true);
            }
            return 0;

        case WM_KILLFOCUS:
            if (w->cbs.on_focus) {
                w->cbs.on_focus(w->cbs.ctx, false);
            }
            return 0;

        case WM_CLOSE: {
            bool allow = true;
            if (w->cbs.on_close) {
                allow = w->cbs.on_close(w->cbs.ctx);
            }
            if (!allow) {
                return 0;
            }
            DestroyWindow(hwnd);
            if (!app_is_accessory() && visible_skim_windows() == 0) {
                PostQuitMessage(0);
            }
            return 0;
        }

        case WM_NCDESTROY: {
            /* Do NOT delete w here: Zig owns the handle and frees it in
             * skim_os_window_destroy(). Zero callbacks so teardown cannot
             * invoke stale handlers after the HWND is gone. */
            w->cbs = {};
            w->close_text_edit(false);
            w->reset_render_target();
            w->release_dib();
            w->hwnd = nullptr;
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
            return DefWindowProcW(hwnd, msg, wp, lp);
        }

        default:
            break;
    }

    return DefWindowProcW(hwnd, msg, wp, lp);
}

void ensure_window_class() {
    static bool s_registered = false;
    if (s_registered) return;
    s_registered = true;

    WNDCLASSEXW wc = {};
    wc.cbSize = sizeof(wc);
    wc.style = CS_DBLCLKS | CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = window_proc;
    wc.hInstance = app_hinstance();
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hIcon = LoadIconW(nullptr, IDI_APPLICATION);
    wc.lpszClassName = kWindowClass;
    RegisterClassExW(&wc);
}

SkimWinWindow* as_win(SkimWindow win) {
    return static_cast<SkimWinWindow*>(win);
}

} /* namespace */

} /* namespace skim_win */

extern "C" {

SkimWindow skim_os_window_create(
    const char* title,
    SkimWindowFlags flags,
    SkimRect frame,
    bool has_pos,
    const SkimWindowCallbacks* cbs
) {
    skim_win::ensure_window_class();

    DWORD style = 0;
    DWORD ex_style = 0;
    skim_win::compute_styles(flags, style, ex_style);

    auto* w = new skim_win::SkimWinWindow();
    w->flags = flags;
    if (cbs) {
        w->cbs = *cbs;
    }

    /* Initial scale from target logical point (matching skim_os_screen_list) */
    HMONITOR mon = nullptr;
    float initial_scale = 0.0f;
    if (has_pos) {
        skim_win::MonitorMatchCtx mctx = {frame.x, frame.y, nullptr, 1.0f};
        EnumDisplayMonitors(
            nullptr, nullptr, skim_win::find_logical_monitor_cb, reinterpret_cast<LPARAM>(&mctx));
        if (mctx.matched) {
            mon = mctx.matched;
            initial_scale = mctx.scale;
        }
    }
    if (!mon) {
        POINT pt = {0, 0};
        mon = MonitorFromPoint(pt, MONITOR_DEFAULTTOPRIMARY);
        initial_scale = mon ? skim_win::monitor_dpi_scale(mon) : 1.0f;
    }
    w->scale = initial_scale > 0.0f ? initial_scale : 1.0f;

    float lw = frame.w > 0.0f ? frame.w : 800.0f;
    float lh = frame.h > 0.0f ? frame.h : 600.0f;
    int phys_w = static_cast<int>(std::lround(lw * w->scale));
    int phys_h = static_cast<int>(std::lround(lh * w->scale));

    RECT adj = {0, 0, phys_w, phys_h};
    if (!w->is_transparent()) {
        skim_win::adjust_window_rect_for_dpi(&adj, style, ex_style, w->scale);
    }
    int win_w = adj.right - adj.left;
    int win_h = adj.bottom - adj.top;

    int win_x = has_pos ? static_cast<int>(std::lround(frame.x * w->scale)) : CW_USEDEFAULT;
    int win_y = has_pos ? static_cast<int>(std::lround(frame.y * w->scale)) : CW_USEDEFAULT;

    std::wstring wtitle = skim_win::utf8_to_wide(title ? title : "");

    HWND hwnd = CreateWindowExW(
        ex_style,
        skim_win::kWindowClass,
        wtitle.c_str(),
        style,
        win_x, win_y,
        win_w, win_h,
        nullptr, nullptr,
        skim_win::app_hinstance(),
        w);

    if (!hwnd) {
        delete w;
        return nullptr;
    }

    w->hwnd = hwnd;
    w->scale = skim_win::window_effective_dpi_scale(hwnd);

    if (w->is_exclude_capture()) {
        SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE);
    }

    if (w->is_no_shadow() && !w->is_transparent()) {
        int policy = DWMNCRP_DISABLED;
        DwmSetWindowAttribute(hwnd, DWMWA_NCRENDERING_POLICY, &policy, sizeof(policy));
    }

    return w;
}

void skim_os_window_destroy(SkimWindow win) {
    auto* w = skim_win::as_win(win);
    if (!w) return;
    w->cbs = {};
    HWND hwnd = w->hwnd;
    if (hwnd && IsWindow(hwnd)) {
        DestroyWindow(hwnd);
    }
    if (w->custom_icon) {
        DestroyIcon(w->custom_icon);
        w->custom_icon = nullptr;
    }
    w->close_text_edit(false);
    w->reset_render_target();
    w->release_dib();
    delete w;
}

void skim_os_window_set_title(SkimWindow win, const char* title) {
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd) return;
    std::wstring wtitle = skim_win::utf8_to_wide(title ? title : "");
    SetWindowTextW(w->hwnd, wtitle.c_str());
}

void skim_os_window_set_frame(SkimWindow win, SkimRect frame) {
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd) return;
    skim_win::MonitorMatchCtx mctx = {frame.x, frame.y, nullptr, w->scale > 0.0f ? w->scale : 1.0f};
    EnumDisplayMonitors(
        nullptr,
        nullptr,
        [](HMONITOR mon, HDC, LPRECT, LPARAM lp) -> BOOL {
            auto* ctx = reinterpret_cast<skim_win::MonitorMatchCtx*>(lp);
            MONITORINFO mi = {};
            mi.cbSize = sizeof(mi);
            if (!GetMonitorInfoW(mon, &mi)) return TRUE;
            float ms = skim_win::monitor_dpi_scale(mon);
            if (ms <= 0.0f) ms = 1.0f;
            float left = static_cast<float>(mi.rcMonitor.left) / ms;
            float top = static_cast<float>(mi.rcMonitor.top) / ms;
            float right = static_cast<float>(mi.rcMonitor.right) / ms;
            float bottom = static_cast<float>(mi.rcMonitor.bottom) / ms;
            if (ctx->lx >= left && ctx->lx < right && ctx->ly >= top && ctx->ly < bottom) {
                ctx->matched = mon;
                ctx->scale = ms;
                return FALSE;
            }
            return TRUE;
        },
        reinterpret_cast<LPARAM>(&mctx));
    float s = mctx.scale > 0.0f ? mctx.scale : 1.0f;
    if (s != w->scale) {
        w->scale = s;
        if (w->rt) {
            w->rt->SetDpi(96.0f * w->scale, 96.0f * w->scale);
        }
        if (w->cbs.on_dpi_change) {
            w->cbs.on_dpi_change(w->cbs.ctx, w->scale);
        }
    }
    int x = static_cast<int>(std::lround(frame.x * s));
    int y = static_cast<int>(std::lround(frame.y * s));
    int cw = static_cast<int>(std::lround(frame.w * s));
    int ch = static_cast<int>(std::lround(frame.h * s));
    SetWindowPos(w->hwnd, nullptr, x, y, cw, ch, SWP_NOZORDER | SWP_NOACTIVATE);
    if (w->is_transparent()) {
        w->release_dib();
        w->queue_layered_paint({0, 0, 0, 0}, true);
    }
}

SkimRect skim_os_window_get_frame(SkimWindow win) {
    SkimRect zero = {0, 0, 0, 0};
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd) return zero;
    RECT rc = {};
    if (!GetWindowRect(w->hwnd, &rc)) return zero;
    float s = w->scale > 0.0f ? w->scale : 1.0f;
    return {
        static_cast<float>(rc.left) / s,
        static_cast<float>(rc.top) / s,
        static_cast<float>(rc.right - rc.left) / s,
        static_cast<float>(rc.bottom - rc.top) / s,
    };
}

SkimSize skim_os_window_get_client_size(SkimWindow win) {
    SkimSize zero = {0, 0};
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd) return zero;
    RECT rc = {};
    if (!GetClientRect(w->hwnd, &rc)) return zero;
    float s = w->scale > 0.0f ? w->scale : 1.0f;
    return {
        static_cast<float>(rc.right - rc.left) / s,
        static_cast<float>(rc.bottom - rc.top) / s,
    };
}

void skim_os_window_show(SkimWindow win) {
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd) return;
    if (w->is_transparent()) {
        w->render_layered(true);
    }
    ShowWindow(w->hwnd, w->is_non_activating() ? SW_SHOWNA : SW_SHOW);
    if (!w->is_transparent()) {
        UpdateWindow(w->hwnd);
    }
}

void skim_os_window_hide(SkimWindow win) {
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd) return;
    ShowWindow(w->hwnd, SW_HIDE);
}

void skim_os_window_center(SkimWindow win) {
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd) return;
    RECT wr = {};
    if (!GetWindowRect(w->hwnd, &wr)) return;
    HMONITOR mon = MonitorFromWindow(w->hwnd, MONITOR_DEFAULTTOPRIMARY);
    MONITORINFO mi = {};
    mi.cbSize = sizeof(mi);
    if (!mon || !GetMonitorInfoW(mon, &mi)) return;

    int ww = wr.right - wr.left;
    int wh = wr.bottom - wr.top;
    int x = mi.rcWork.left + ((mi.rcWork.right - mi.rcWork.left) - ww) / 2;
    int y = mi.rcWork.top + ((mi.rcWork.bottom - mi.rcWork.top) - wh) / 2;
    SetWindowPos(w->hwnd, nullptr, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

float skim_os_window_dpi_scale(SkimWindow win) {
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd) return skim_os_app_dpi_scale();
    return skim_win::window_effective_dpi_scale(w->hwnd);
}

void skim_os_window_redraw(SkimWindow win) {
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd) return;
    if (w->is_transparent()) {
        w->queue_layered_paint({0, 0, 0, 0}, true);
    } else {
        InvalidateRect(w->hwnd, nullptr, FALSE);
    }
}

void skim_os_window_redraw_rect(SkimWindow win, SkimRect rect) {
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd) return;
    if (w->is_transparent()) {
        w->queue_layered_paint(rect, false);
    } else {
        float s = w->scale > 0.0f ? w->scale : 1.0f;
        RECT rc = {
            static_cast<LONG>(std::floor(rect.x * s)),
            static_cast<LONG>(std::floor(rect.y * s)),
            static_cast<LONG>(std::ceil((rect.x + rect.w) * s)),
            static_cast<LONG>(std::ceil((rect.y + rect.h) * s)),
        };
        InvalidateRect(w->hwnd, &rc, FALSE);
    }
}

void skim_os_window_set_opacity(SkimWindow win, float alpha) {
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd) return;
    float a = std::isnan(alpha) ? 1.0f : skim_win::clamp01(alpha);
    w->opacity = a;
    if (w->is_transparent()) {
        w->queue_layered_paint({0, 0, 0, 0}, true);
        return;
    }
    LONG_PTR ex = GetWindowLongPtrW(w->hwnd, GWL_EXSTYLE);
    if (a < 1.0f && (ex & WS_EX_LAYERED) == 0) {
        SetWindowLongPtrW(w->hwnd, GWL_EXSTYLE, ex | WS_EX_LAYERED);
        ex |= WS_EX_LAYERED;
    }
    if ((ex & WS_EX_LAYERED) != 0) {
        SetLayeredWindowAttributes(w->hwnd, 0, static_cast<BYTE>(std::lround(a * 255.0f)), LWA_ALPHA);
    }
}

void skim_os_window_set_icon(SkimWindow win, uint32_t width, uint32_t height, const uint8_t* rgba) {
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd || width == 0 || height == 0 || width > 16384 || height > 16384 || !rgba) return;

    BITMAPINFO bmi = {};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = static_cast<LONG>(width);
    bmi.bmiHeader.biHeight = -static_cast<LONG>(height); /* top-down */
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* bits = nullptr;
    HDC screen_dc = GetDC(nullptr);
    HBITMAP color_bmp = CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
    ReleaseDC(nullptr, screen_dc);
    if (!color_bmp || !bits) {
        if (color_bmp) DeleteObject(color_bmp);
        return;
    }

    size_t px_count = static_cast<size_t>(width) * static_cast<size_t>(height);
    uint8_t* dst = static_cast<uint8_t*>(bits);
    for (size_t i = 0; i < px_count; ++i) {
        dst[i * 4 + 0] = rgba[i * 4 + 2];
        dst[i * 4 + 1] = rgba[i * 4 + 1];
        dst[i * 4 + 2] = rgba[i * 4 + 0];
        dst[i * 4 + 3] = rgba[i * 4 + 3];
    }

    size_t mask_stride = ((static_cast<size_t>(width) + 15u) / 16u) * 2u;
    std::vector<uint8_t> mask_bits(mask_stride * static_cast<size_t>(height), 0);
    HBITMAP mask_bmp = CreateBitmap(
        static_cast<int>(width),
        static_cast<int>(height),
        1,
        1,
        mask_bits.data());
    ICONINFO ii = {};
    ii.fIcon = TRUE;
    ii.hbmMask = mask_bmp;
    ii.hbmColor = color_bmp;
    HICON icon = CreateIconIndirect(&ii);
    if (mask_bmp) DeleteObject(mask_bmp);
    DeleteObject(color_bmp);

    if (icon) {
        SendMessageW(w->hwnd, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(icon));
        SendMessageW(w->hwnd, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(icon));
        if (w->custom_icon) {
            DestroyIcon(w->custom_icon);
        }
        w->custom_icon = icon;
    }
}

void skim_os_window_focus(SkimWindow win) {
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd) return;
    if (IsIconic(w->hwnd)) {
        ShowWindow(w->hwnd, SW_RESTORE);
    }
    SetForegroundWindow(w->hwnd);
    SetFocus(w->hwnd);
}

void skim_os_window_set_cursor(SkimWindow win, uint8_t shape) {
    auto* w = skim_win::as_win(win);
    if (!w) return;
    w->cursor_shape = shape;
    if (w->hwnd && (w->tracking_mouse || GetCapture() == w->hwnd)) {
        SetCursor(LoadCursorW(nullptr, skim_win::cursor_id_for_shape(shape)));
    }
}

void skim_os_window_set_hit_regions(SkimWindow win, const SkimRect* regions, int32_t count) {
    auto* w = skim_win::as_win(win);
    if (!w) return;
    if (count < 0) {
        w->hit_mode = -1;
        w->hit_regions.clear();
    } else if (count == 0 || !regions) {
        w->hit_mode = 0;
        w->hit_regions.clear();
    } else {
        w->hit_mode = count;
        w->hit_regions.assign(regions, regions + count);
    }
}

void skim_os_window_begin_text_edit(SkimWindow win, SkimRect rect, const char* text) {
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd) return;
    w->close_text_edit(false);

    float s = w->scale > 0.0f ? w->scale : 1.0f;
    int x = static_cast<int>(std::lround(rect.x * s));
    int y = static_cast<int>(std::lround(rect.y * s));
    int width = std::max(16, static_cast<int>(std::lround(rect.w * s)));
    int height = std::max(16, static_cast<int>(std::lround(rect.h * s)));

    std::wstring wtext = skim_win::utf8_to_wide(text ? text : "");
    HWND edit = nullptr;
    bool use_popup = w->is_transparent() || w->is_non_activating();
    if (use_popup) {
        /* Layered (UpdateLayeredWindow) windows do not paint WS_CHILD HWNDs,
         * and WS_EX_NOACTIVATE blocks focus; use an owned WS_POPUP EDIT. */
        POINT scr = {x, y};
        ClientToScreen(w->hwnd, &scr);
        DWORD ex_style = WS_EX_TOOLWINDOW;
        if (w->is_always_on_top()) {
            ex_style |= WS_EX_TOPMOST;
        }
        edit = CreateWindowExW(
            ex_style,
            L"EDIT",
            wtext.c_str(),
            WS_POPUP | WS_VISIBLE | ES_AUTOHSCROLL | WS_BORDER,
            scr.x, scr.y, width, height,
            w->hwnd, nullptr,
            skim_win::app_hinstance(),
            nullptr);
    } else {
        edit = CreateWindowExW(
            0,
            L"EDIT",
            wtext.c_str(),
            WS_CHILD | WS_VISIBLE | ES_AUTOHSCROLL | WS_BORDER,
            x, y, width, height,
            w->hwnd, nullptr,
            skim_win::app_hinstance(),
            nullptr);
    }
    if (!edit) return;

    w->edit_hwnd = edit;
    w->edit_rect = rect;
    SetPropW(edit, skim_win::kEditProp, w);
    w->edit_orig_proc = reinterpret_cast<WNDPROC>(
        SetWindowLongPtrW(edit, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(skim_win::edit_subclass_proc)));

    SendMessageW(edit, EM_SETSEL, 0, -1);
    if (use_popup) {
        SetForegroundWindow(edit);
    }
    SetFocus(edit);
}

void skim_os_window_end_text_edit(SkimWindow win) {
    auto* w = skim_win::as_win(win);
    if (!w) return;
    w->close_text_edit(false);
}

void skim_os_window_begin_ime(SkimWindow win, SkimRect rect) {
    auto* w = skim_win::as_win(win);
    if (!w || !w->hwnd) return;
    w->close_text_edit(false);
    w->ime_active = true;
    w->ime_rect = rect;
    w->high_surrogate = 0;
    SetFocus(w->hwnd);
    w->apply_ime_rect();
}

void skim_os_window_set_ime_rect(SkimWindow win, SkimRect rect) {
    auto* w = skim_win::as_win(win);
    if (!w) return;
    w->ime_rect = rect;
    if (w->ime_active) w->apply_ime_rect();
}

void skim_os_window_end_ime(SkimWindow win) {
    auto* w = skim_win::as_win(win);
    if (!w) return;
    w->ime_active = false;
    w->high_surrogate = 0;
}

SkimCapabilities skim_os_window_capabilities(SkimWindow win) {
    (void)win;
    return skim_win::win_capabilities();
}

} /* extern "C" */
