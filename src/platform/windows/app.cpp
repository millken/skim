#include "skim_win_internal.h"

#include <cstdlib>
#include <vector>

namespace skim_win {

namespace {

/* Explicit COM IIDs to avoid MinGW __uuidof / uuid.lib link quirks. */
const IID kIID_ID2D1Factory = {
    0x06152247, 0x6f50, 0x465a, {0x92, 0x45, 0x11, 0x8b, 0xfd, 0x3b, 0x60, 0x07}
};
const IID kIID_IDWriteFactory = {
    0xb859ee5a, 0xd838, 0x4b5b, {0xa2, 0xe8, 0x1a, 0xdc, 0x7d, 0x93, 0xdb, 0x48}
};

constexpr const wchar_t* kDispatchClass = L"SkimWinDispatch";

ID2D1Factory* g_d2d_factory = nullptr;
IDWriteFactory* g_dwrite_factory = nullptr;
HWND g_dispatch_hwnd = nullptr;
bool g_com_initialized = false;
bool g_app_initialized = false;
bool g_app_accessory = false;

struct DispatchPayload {
    SkimDispatchFn cb;
    void* ctx;
};

struct TimerEntry {
    UINT_PTR id;
    SkimTimerFn cb;
    void* ctx;
    bool alive;
};

std::vector<TimerEntry*> g_timers;
UINT_PTR g_next_timer_id = 1;

void enable_dpi_awareness() {
    HMODULE user32 = GetModuleHandleW(L"user32.dll");
    if (user32) {
        using SetCtxFn = BOOL(WINAPI*)(HANDLE);
        auto set_ctx = reinterpret_cast<SetCtxFn>(
            reinterpret_cast<void*>(GetProcAddress(user32, "SetProcessDpiAwarenessContext")));
        if (set_ctx && set_ctx(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)) {
            return;
        }
    }

    HMODULE shcore = LoadLibraryW(L"shcore.dll");
    if (shcore) {
        using SetAwareFn = HRESULT(WINAPI*)(int);
        auto set_aware = reinterpret_cast<SetAwareFn>(
            reinterpret_cast<void*>(GetProcAddress(shcore, "SetProcessDpiAwareness")));
        /* 2 == PROCESS_PER_MONITOR_DPI_AWARE */
        if (set_aware && SUCCEEDED(set_aware(2))) {
            return;
        }
    }

    SetProcessDPIAware();
}

LRESULT CALLBACK dispatch_wnd_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    if (msg == SKIM_WM_DISPATCH) {
        auto* p = reinterpret_cast<DispatchPayload*>(lp);
        if (p) {
            if (p->cb) {
                p->cb(p->ctx);
            }
            delete p;
        }
        return 0;
    }
    if (msg == WM_TIMER) {
        UINT_PTR id = static_cast<UINT_PTR>(wp);
        for (TimerEntry* t : g_timers) {
            if (t && t->alive && t->id == id) {
                SkimTimerFn cb = t->cb;
                void* ctx = t->ctx;
                if (cb) {
                    cb(ctx);
                }
                return 0;
            }
        }
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

void ensure_dispatch_window() {
    if (g_dispatch_hwnd) return;
    WNDCLASSEXW wc = {};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = dispatch_wnd_proc;
    wc.hInstance = app_hinstance();
    wc.lpszClassName = kDispatchClass;
    RegisterClassExW(&wc);
    g_dispatch_hwnd = CreateWindowExW(
        0, kDispatchClass, L"", 0,
        0, 0, 0, 0,
        HWND_MESSAGE, nullptr, app_hinstance(), nullptr);
}

void ensure_factories() {
    if (!g_d2d_factory) {
        D2D1_FACTORY_OPTIONS opts = {};
        void* factory_ptr = nullptr;
        if (SUCCEEDED(D2D1CreateFactory(
                D2D1_FACTORY_TYPE_SINGLE_THREADED,
                kIID_ID2D1Factory,
                &opts,
                &factory_ptr))) {
            g_d2d_factory = static_cast<ID2D1Factory*>(factory_ptr);
        }
    }
    if (!g_dwrite_factory) {
        IUnknown* unk = nullptr;
        if (SUCCEEDED(DWriteCreateFactory(
                DWRITE_FACTORY_TYPE_SHARED,
                kIID_IDWriteFactory,
                &unk))) {
            g_dwrite_factory = static_cast<IDWriteFactory*>(unk);
        }
    }
}

float system_dpi_scale() {
    HDC dc = GetDC(nullptr);
    if (!dc) return 1.0f;
    int dpi = GetDeviceCaps(dc, LOGPIXELSX);
    ReleaseDC(nullptr, dc);
    return dpi > 0 ? static_cast<float>(dpi) / 96.0f : 1.0f;
}

struct EnumScreenCtx {
    SkimScreenInfo* out;
    uint32_t cap;
    uint32_t count;
};

BOOL CALLBACK enum_monitors_proc(HMONITOR mon, HDC, LPRECT, LPARAM lp) {
    auto* ctx = reinterpret_cast<EnumScreenCtx*>(lp);
    if (ctx->out && ctx->count < ctx->cap) {
        MONITORINFO mi = {};
        mi.cbSize = sizeof(mi);
        if (GetMonitorInfoW(mon, &mi)) {
            float scale = monitor_dpi_scale(mon);
            if (scale <= 0.0f) scale = 1.0f;

            /*
             * NOTE on multi-monitor mixed-DPI coordinates:
             * In Per-Monitor V2 DPI mode, MONITORINFO rects are in physical
             * virtual-screen pixels. Each monitor's frame and work_area are
             * converted to logical points by dividing by that monitor's scale.
             * Logical sizes (w, h) are exact for that monitor. On mixed-DPI
             * setups, virtual-screen origins (x, y) divided by each monitor's
             * own scale may not form a gapless logical layout; callers placing
             * windows across monitors should account for Win32 physical coords.
             */
            SkimScreenInfo info = {};
            info.frame.x = static_cast<float>(mi.rcMonitor.left) / scale;
            info.frame.y = static_cast<float>(mi.rcMonitor.top) / scale;
            info.frame.w = static_cast<float>(mi.rcMonitor.right - mi.rcMonitor.left) / scale;
            info.frame.h = static_cast<float>(mi.rcMonitor.bottom - mi.rcMonitor.top) / scale;
            info.work_area.x = static_cast<float>(mi.rcWork.left) / scale;
            info.work_area.y = static_cast<float>(mi.rcWork.top) / scale;
            info.work_area.w = static_cast<float>(mi.rcWork.right - mi.rcWork.left) / scale;
            info.work_area.h = static_cast<float>(mi.rcWork.bottom - mi.rcWork.top) / scale;
            info.scale = scale;
            info.is_primary = (mi.dwFlags & MONITORINFOF_PRIMARY) != 0;
            ctx->out[ctx->count] = info;
        }
    }
    ctx->count += 1;
    return TRUE;
}

} /* namespace */

HINSTANCE app_hinstance() {
    return GetModuleHandleW(nullptr);
}

bool app_is_accessory() {
    return g_app_accessory;
}

ID2D1Factory* d2d_factory() {
    ensure_factories();
    return g_d2d_factory;
}

IDWriteFactory* dwrite_factory() {
    ensure_factories();
    return g_dwrite_factory;
}

HWND dispatch_hwnd() {
    ensure_dispatch_window();
    return g_dispatch_hwnd;
}

float monitor_dpi_scale(HMONITOR mon) {
    using GetDpiForMonitorFn = HRESULT(WINAPI*)(HMONITOR, int, UINT*, UINT*);
    static GetDpiForMonitorFn s_fn = nullptr;
    static bool s_looked = false;
    if (!s_looked) {
        s_looked = true;
        HMODULE shcore = LoadLibraryW(L"shcore.dll");
        if (shcore) {
            s_fn = reinterpret_cast<GetDpiForMonitorFn>(
                reinterpret_cast<void*>(GetProcAddress(shcore, "GetDpiForMonitor")));
        }
    }
    if (mon && s_fn) {
        UINT dpi_x = 96;
        UINT dpi_y = 96;
        /* 0 == MDT_EFFECTIVE_DPI */
        if (SUCCEEDED(s_fn(mon, 0, &dpi_x, &dpi_y)) && dpi_x > 0) {
            return static_cast<float>(dpi_x) / 96.0f;
        }
    }
    return system_dpi_scale();
}

float window_effective_dpi_scale(HWND hwnd) {
    using GetDpiForWindowFn = UINT(WINAPI*)(HWND);
    static GetDpiForWindowFn s_fn = nullptr;
    static bool s_looked = false;
    if (!s_looked) {
        s_looked = true;
        HMODULE user32 = GetModuleHandleW(L"user32.dll");
        if (user32) {
            s_fn = reinterpret_cast<GetDpiForWindowFn>(
                reinterpret_cast<void*>(GetProcAddress(user32, "GetDpiForWindow")));
        }
    }
    if (hwnd && s_fn) {
        UINT dpi = s_fn(hwnd);
        if (dpi > 0) {
            return static_cast<float>(dpi) / 96.0f;
        }
    }
    if (hwnd) {
        HMONITOR mon = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
        if (mon) {
            return monitor_dpi_scale(mon);
        }
    }
    return system_dpi_scale();
}

SkimCapabilities win_capabilities() {
    SkimCapabilities caps = {};
    caps.per_pixel_alpha_supported = true;
    caps.exclude_from_capture_supported = true;
    caps.hit_test_callback_supported = true;
    caps.hit_regions_supported = true;
    caps.is_wayland = false;
    return caps;
}

} /* namespace skim_win */

extern "C" {

void skim_os_app_init(bool accessory) {
    if (skim_win::g_app_initialized) return;
    skim_win::g_app_initialized = true;
    skim_win::g_app_accessory = accessory;

    HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (SUCCEEDED(hr)) {
        skim_win::g_com_initialized = true;
    }

    skim_win::enable_dpi_awareness();
    skim_win::ensure_factories();
    skim_win::ensure_dispatch_window();
}

void skim_os_app_run(void) {
    MSG msg;
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
}

void skim_os_app_quit(void) {
    PostQuitMessage(0);
}

float skim_os_app_dpi_scale(void) {
    POINT pt = {0, 0};
    HMONITOR mon = MonitorFromPoint(pt, MONITOR_DEFAULTTOPRIMARY);
    if (mon) {
        return skim_win::monitor_dpi_scale(mon);
    }
    return skim_win::system_dpi_scale();
}

float skim_os_app_ui_scale(void) {
    return 1.0f;
}

bool skim_os_app_is_dark_mode(void) {
    DWORD val = 1;
    DWORD sz = sizeof(val);
    LONG st = RegGetValueW(
        HKEY_CURRENT_USER,
        L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        L"AppsUseLightTheme",
        RRF_RT_REG_DWORD,
        nullptr,
        &val,
        &sz);
    return (st == ERROR_SUCCESS && val == 0);
}

const char* skim_os_app_preferred_language(void) {
    thread_local char buf[LOCALE_NAME_MAX_LENGTH * 4];
    buf[0] = '\0';
    wchar_t wide[LOCALE_NAME_MAX_LENGTH] = {};
    if (GetUserDefaultLocaleName(wide, LOCALE_NAME_MAX_LENGTH) > 0) {
        WideCharToMultiByte(CP_UTF8, 0, wide, -1, buf, static_cast<int>(sizeof(buf)), nullptr, nullptr);
    }
    return buf;
}

void skim_os_dispatch_main(SkimDispatchFn cb, void* ctx) {
    if (!cb) return;
    HWND hwnd = skim_win::dispatch_hwnd();
    if (!hwnd) {
        cb(ctx);
        return;
    }
    auto* p = new skim_win::DispatchPayload{cb, ctx};
    if (!PostMessageW(hwnd, SKIM_WM_DISPATCH, 0, reinterpret_cast<LPARAM>(p))) {
        delete p;
    }
}

SkimTimer skim_os_timer_start(uint32_t interval_ms, SkimTimerFn cb, void* ctx) {
    HWND hwnd = skim_win::dispatch_hwnd();
    if (!hwnd) return nullptr;
    UINT ms = interval_ms == 0 ? 1u : static_cast<UINT>(interval_ms);
    UINT_PTR id = skim_win::g_next_timer_id++;
    if (id == 0) id = skim_win::g_next_timer_id++;

    auto* entry = new skim_win::TimerEntry{id, cb, ctx, true};
    skim_win::g_timers.push_back(entry);

    if (!SetTimer(hwnd, id, ms, nullptr)) {
        skim_win::g_timers.pop_back();
        delete entry;
        return nullptr;
    }
    return entry;
}

void skim_os_timer_stop(SkimTimer timer) {
    auto* entry = static_cast<skim_win::TimerEntry*>(timer);
    if (!entry) return;
    entry->alive = false;
    if (skim_win::g_dispatch_hwnd) {
        KillTimer(skim_win::g_dispatch_hwnd, entry->id);
    }
    for (auto it = skim_win::g_timers.begin(); it != skim_win::g_timers.end(); ++it) {
        if (*it == entry) {
            skim_win::g_timers.erase(it);
            break;
        }
    }
    delete entry;
}

uint32_t skim_os_screen_count(void) {
    skim_win::EnumScreenCtx ctx = {nullptr, 0, 0};
    EnumDisplayMonitors(nullptr, nullptr, skim_win::enum_monitors_proc, reinterpret_cast<LPARAM>(&ctx));
    return ctx.count;
}

uint32_t skim_os_screen_list(SkimScreenInfo* out, uint32_t cap) {
    if (!out || cap == 0) return 0;
    skim_win::EnumScreenCtx ctx = {out, cap, 0};
    EnumDisplayMonitors(nullptr, nullptr, skim_win::enum_monitors_proc, reinterpret_cast<LPARAM>(&ctx));
    return ctx.count < cap ? ctx.count : cap;
}

SkimCapabilities skim_os_capabilities(void) {
    return skim_win::win_capabilities();
}

} /* extern "C" */
