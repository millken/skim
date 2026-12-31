/**
 * app.c — GTK3 application lifecycle, timers, screen enumeration, and capabilities.
 */

#include "skim_linux_internal.h"

#include <gdk/gdk.h>
#include <gdk/gdkx.h>
#include <gtk/gtk.h>
#include <stdlib.h>
#include <string.h>

static float s_dpi_scale = 1.0f;
static bool s_gtk_ready = false;

static float skim_lin_query_default_dpi(void) {
    GdkDisplay* display = gdk_display_get_default();
    if (!display) return 1.0f;
    GdkMonitor* mon = gdk_display_get_primary_monitor(display);
    if (!mon && gdk_display_get_n_monitors(display) > 0) {
        mon = gdk_display_get_monitor(display, 0);
    }
    if (mon) {
        int scale = gdk_monitor_get_scale_factor(mon);
        if (scale > 0) return (float)scale;
    }
    GdkScreen* screen = gdk_display_get_default_screen(display);
    if (screen) {
        double dpi = gdk_screen_get_resolution(screen);
        if (dpi > 0.0) return (float)(dpi / 96.0);
    }
    return 1.0f;
}

SkimCapabilities skim_lin_query_capabilities(GdkDisplay* display, GdkScreen* screen) {
    SkimCapabilities caps;
    memset(&caps, 0, sizeof(caps));
    if (!screen && display) {
        screen = gdk_display_get_default_screen(display);
    }
    caps.per_pixel_alpha_supported = (screen != NULL && gdk_screen_get_rgba_visual(screen) != NULL);
    caps.exclude_from_capture_supported = false;
    caps.hit_test_callback_supported = false;
    caps.hit_regions_supported = true;
    caps.is_wayland = (display != NULL && !GDK_IS_X11_DISPLAY(display));
    return caps;
}

static bool s_is_accessory = false;

bool skim_lin_is_accessory(void) {
    return s_is_accessory;
}

void skim_os_app_init(bool accessory) {
    s_is_accessory = accessory;
    s_gtk_ready = gtk_init_check(NULL, NULL) ? true : false;
    if (s_gtk_ready) {
        s_dpi_scale = skim_lin_query_default_dpi();
    } else {
        s_dpi_scale = 1.0f;
    }
}

void skim_os_app_run(void) {
    if (!s_gtk_ready) return;
    gtk_main();
}

void skim_os_app_quit(void) {
    if (!s_gtk_ready) return;
    if (gtk_main_level() > 0) {
        gtk_main_quit();
    }
}

static float skim_lin_query_ui_scale(void) {
    if (!s_gtk_ready) return 1.0f;
    GdkDisplay* display = gdk_display_get_default();
    if (!display) return 1.0f;

    int backing_scale = 1;
    GdkMonitor* mon = gdk_display_get_primary_monitor(display);
    if (!mon && gdk_display_get_n_monitors(display) > 0) {
        mon = gdk_display_get_monitor(display, 0);
    }
    if (mon) {
        int ms = gdk_monitor_get_scale_factor(mon);
        if (ms > 0) backing_scale = ms;
    }

    float scale = 0.0f;
    GdkScreen* screen = gdk_display_get_default_screen(display);
    if (screen) {
        double dpi = gdk_screen_get_resolution(screen);
        if (dpi > 0.0) {
            scale = (float)(dpi / 96.0);
        }
    }
    if (scale <= 0.0f) {
        GtkSettings* settings = gtk_settings_get_default();
        if (settings) {
            gint xft_dpi = -1;
            g_object_get(settings, "gtk-xft-dpi", &xft_dpi, NULL);
            if (xft_dpi > 0) {
                scale = (float)(((double)xft_dpi / 1024.0) / (96.0 * (double)backing_scale));
            }
        }
    }
    if (scale <= 0.0f) {
        const char* env = getenv("GDK_DPI_SCALE");
        if (env && env[0] != '\0') {
            double v = g_ascii_strtod(env, NULL);
            if (v > 0.0) scale = (float)v;
        }
    }
    if (scale < 1.0f) scale = 1.0f;
    if (scale > 3.0f) scale = 3.0f;
    return scale;
}

float skim_os_app_dpi_scale(void) {
    return s_dpi_scale > 0.0f ? s_dpi_scale : 1.0f;
}

float skim_os_app_ui_scale(void) {
    return skim_lin_query_ui_scale();
}

static bool str_contains_dark_ci(const char* s) {
    if (!s) return false;
    for (const char* p = s; p[0] && p[1] && p[2] && p[3]; ++p) {
        char c0 = (p[0] >= 'A' && p[0] <= 'Z') ? (char)(p[0] + 32) : p[0];
        char c1 = (p[1] >= 'A' && p[1] <= 'Z') ? (char)(p[1] + 32) : p[1];
        char c2 = (p[2] >= 'A' && p[2] <= 'Z') ? (char)(p[2] + 32) : p[2];
        char c3 = (p[3] >= 'A' && p[3] <= 'Z') ? (char)(p[3] + 32) : p[3];
        if (c0 == 'd' && c1 == 'a' && c2 == 'r' && c3 == 'k') return true;
    }
    return false;
}

bool skim_os_app_is_dark_mode(void) {
    GtkSettings* settings = gtk_settings_get_default();
    if (settings) {
        gboolean prefer_dark = FALSE;
        g_object_get(settings, "gtk-application-prefer-dark-theme", &prefer_dark, NULL);
        if (prefer_dark) return true;
        gchar* theme = NULL;
        g_object_get(settings, "gtk-theme-name", &theme, NULL);
        bool dark = str_contains_dark_ci(theme);
        g_free(theme);
        if (dark) return true;
    }
    return str_contains_dark_ci(getenv("GTK_THEME"));
}

const char* skim_os_app_preferred_language(void) {
    static _Thread_local char buf[64];
    buf[0] = '\0';
    const gchar* const* names = g_get_language_names();
    const char* locale = (names && names[0]) ? names[0] : "";
    size_t n = 0;
    for (; locale[n] && locale[n] != '.' && locale[n] != '@' && n < sizeof(buf) - 1; ++n) {
        buf[n] = (locale[n] == '_') ? '-' : locale[n];
    }
    buf[n] = '\0';
    if (strcmp(buf, "C") == 0 || strcmp(buf, "POSIX") == 0) {
        buf[0] = '\0';
    }
    return buf;
}

typedef struct {
    SkimDispatchFn cb;
    void* ctx;
} SkimDispatchItem;

static gboolean skim_dispatch_trampoline(gpointer data) {
    SkimDispatchItem* item = (SkimDispatchItem*)data;
    SkimDispatchFn cb = item->cb;
    void* ctx = item->ctx;
    g_free(item);
    if (cb) cb(ctx);
    return G_SOURCE_REMOVE;
}

void skim_os_dispatch_main(SkimDispatchFn cb, void* ctx) {
    if (!cb) return;
    SkimDispatchItem* item = (SkimDispatchItem*)g_malloc0(sizeof(SkimDispatchItem));
    item->cb = cb;
    item->ctx = ctx;
    g_idle_add(skim_dispatch_trampoline, item);
}

typedef struct {
    SkimTimerFn cb;
    void* ctx;
    guint source_id;
} SkimTimerImpl;

static gboolean skim_timer_trampoline(gpointer data) {
    SkimTimerImpl* t = (SkimTimerImpl*)data;
    SkimTimerFn cb = t->cb;
    void* ctx = t->ctx;
    if (cb) cb(ctx);
    /* Callback may have called skim_os_timer_stop(t); do not dereference t. */
    return G_SOURCE_CONTINUE;
}

SkimTimer skim_os_timer_start(uint32_t interval_ms, SkimTimerFn cb, void* ctx) {
    SkimTimerImpl* t = (SkimTimerImpl*)g_malloc0(sizeof(SkimTimerImpl));
    t->cb = cb;
    t->ctx = ctx;
    guint ms = interval_ms > 0 ? (guint)interval_ms : 1u;
    t->source_id = g_timeout_add(ms, skim_timer_trampoline, t);
    return (SkimTimer)t;
}

void skim_os_timer_stop(SkimTimer timer) {
    SkimTimerImpl* t = (SkimTimerImpl*)timer;
    if (!t) return;
    if (t->source_id != 0) {
        g_source_remove(t->source_id);
        t->source_id = 0;
    }
    g_free(t);
}

uint32_t skim_os_screen_count(void) {
    GdkDisplay* display = gdk_display_get_default();
    if (!display) return 0;
    int n = gdk_display_get_n_monitors(display);
    return n > 0 ? (uint32_t)n : 0;
}

uint32_t skim_os_screen_list(SkimScreenInfo* out, uint32_t cap) {
    if (!out || cap == 0) return 0;
    GdkDisplay* display = gdk_display_get_default();
    if (!display) return 0;
    int n = gdk_display_get_n_monitors(display);
    if (n <= 0) return 0;
    uint32_t count = (uint32_t)n;
    if (count > cap) count = cap;
    for (uint32_t i = 0; i < count; ++i) {
        GdkMonitor* mon = gdk_display_get_monitor(display, (int)i);
        memset(&out[i], 0, sizeof(SkimScreenInfo));
        if (!mon) continue;
        GdkRectangle geom = {0, 0, 0, 0};
        GdkRectangle work = {0, 0, 0, 0};
        gdk_monitor_get_geometry(mon, &geom);
        gdk_monitor_get_workarea(mon, &work);
        out[i].frame.x = (float)geom.x;
        out[i].frame.y = (float)geom.y;
        out[i].frame.w = (float)geom.width;
        out[i].frame.h = (float)geom.height;
        out[i].work_area.x = (float)work.x;
        out[i].work_area.y = (float)work.y;
        out[i].work_area.w = (float)work.width;
        out[i].work_area.h = (float)work.height;
        int scale = gdk_monitor_get_scale_factor(mon);
        out[i].scale = scale > 0 ? (float)scale : 1.0f;
        out[i].is_primary = gdk_monitor_is_primary(mon) ? true : false;
    }
    return count;
}

SkimCapabilities skim_os_capabilities(void) {
    GdkDisplay* display = gdk_display_get_default();
    GdkScreen* screen = display ? gdk_display_get_default_screen(display) : NULL;
    return skim_lin_query_capabilities(display, screen);
}
