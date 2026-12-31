/**
 * window.c — GTK3 window, event dispatch, hit regions (X11 XShape / Wayland input region),
 * cursor management, and inline GtkEntry text editing.
 */

#include "skim_linux_internal.h"

#include <gdk/gdk.h>
#include <gdk/gdkkeysyms.h>
#include <gdk/gdkx.h>
#include <gtk/gtk.h>
#include <X11/Xlib.h>
#include <X11/extensions/shape.h>

#include <math.h>
#include <stdlib.h>
#include <string.h>

/* Defined in app.c */
SkimCapabilities skim_lin_query_capabilities(GdkDisplay* display, GdkScreen* screen);

typedef struct {
    GtkWidget* win;     /* Top-level GtkWindow */
    GtkWidget* overlay; /* GtkOverlay wrapping drawing area + optional GtkEntry */
    GtkWidget* area;    /* GtkDrawingArea */
    GtkWidget* edit;    /* Active inline GtkEntry, or NULL */

    SkimWindowFlags flags;
    SkimWindowCallbacks cbs;

    double last_x;
    double last_y;
    int last_w;
    int last_h;
    int pend_w;
    int pend_h;
    int last_scale;
    guint resize_idle;

    uint8_t cursor_shape;

    /* Input hit-testing region state:
     * hit_mode < 0:  full-window interception (default)
     * hit_mode == 0: full click-through (empty input region)
     * hit_mode > 0:  intercept only inside hit_regions[0..hit_count) */
    int32_t hit_mode;
    SkimRect* hit_regions;
    int32_t hit_count;

    /* Inline edit state (included in input shape while active). */
    bool edit_active;
    SkimRect edit_rect;

    /* Canvas IME context (for live WYSIWYG text editing). */
    GtkIMContext* im;
    bool ime_active;
    SkimRect ime_rect;
} SkimWin;

static uint32_t skim_lin_mods(guint state) {
    uint32_t m = 0;
    if (state & GDK_SHIFT_MASK) m |= SKIM_MOD_SHIFT;
    if (state & GDK_CONTROL_MASK) m |= SKIM_MOD_CTRL;
    if (state & GDK_MOD1_MASK) m |= SKIM_MOD_ALT;
    if (state & GDK_SUPER_MASK) m |= SKIM_MOD_COMMAND;
    return m;
}

static int32_t skim_lin_button(guint b) {
    switch (b) {
        case 1: return SKIM_MOUSE_LEFT;
        case 3: return SKIM_MOUSE_RIGHT;
        case 2: return SKIM_MOUSE_MIDDLE;
        default: return SKIM_MOUSE_NONE;
    }
}

static uint16_t skim_lin_keyval_to_key(guint kv) {
    if (kv >= GDK_KEY_a && kv <= GDK_KEY_z) return (uint16_t)(kv - GDK_KEY_a + 1);
    if (kv >= GDK_KEY_A && kv <= GDK_KEY_Z) return (uint16_t)(kv - GDK_KEY_A + 1);
    if (kv >= GDK_KEY_0 && kv <= GDK_KEY_9) return (uint16_t)(kv - GDK_KEY_0 + 27);
    if (kv >= GDK_KEY_KP_0 && kv <= GDK_KEY_KP_9) return (uint16_t)(kv - GDK_KEY_KP_0 + 27);
    switch (kv) {
        case GDK_KEY_Return:
        case GDK_KEY_KP_Enter: return 37;
        case GDK_KEY_Tab:
        case GDK_KEY_ISO_Left_Tab: return 38;
        case GDK_KEY_space: return 39;
        case GDK_KEY_BackSpace: return 40;
        case GDK_KEY_Escape: return 41;
        case GDK_KEY_Delete: return 42;
        case GDK_KEY_Home: return 43;
        case GDK_KEY_End: return 44;
        case GDK_KEY_Page_Up: return 45;
        case GDK_KEY_Page_Down: return 46;
        case GDK_KEY_Left: return 47;
        case GDK_KEY_Right: return 48;
        case GDK_KEY_Up: return 49;
        case GDK_KEY_Down: return 50;
        case GDK_KEY_F1: return 51;
        case GDK_KEY_F2: return 52;
        case GDK_KEY_F3: return 53;
        case GDK_KEY_F4: return 54;
        case GDK_KEY_F5: return 55;
        case GDK_KEY_F6: return 56;
        case GDK_KEY_F7: return 57;
        case GDK_KEY_F8: return 58;
        case GDK_KEY_F9: return 59;
        case GDK_KEY_F10: return 60;
        case GDK_KEY_F11: return 61;
        case GDK_KEY_F12: return 62;
        case GDK_KEY_Shift_L: return 63;
        case GDK_KEY_Shift_R: return 64;
        case GDK_KEY_Control_L: return 65;
        case GDK_KEY_Control_R: return 66;
        case GDK_KEY_Alt_L: return 67;
        case GDK_KEY_Alt_R: return 68;
        case GDK_KEY_Super_L:
        case GDK_KEY_Super_R:
        case GDK_KEY_Meta_L:
        case GDK_KEY_Meta_R: return 69;
        default: return 0;
    }
}

static const char* skim_lin_cursor_name(uint8_t shape) {
    switch (shape) {
        case SKIM_CURSOR_ARROW: return "default";
        case SKIM_CURSOR_POINTER: return "pointer";
        case SKIM_CURSOR_CROSSHAIR: return "crosshair";
        case SKIM_CURSOR_MOVE: return "move";
        case SKIM_CURSOR_RESIZE_EW: return "ew-resize";
        case SKIM_CURSOR_RESIZE_NS: return "ns-resize";
        case SKIM_CURSOR_RESIZE_NWSE: return "nwse-resize";
        case SKIM_CURSOR_RESIZE_NESW: return "nesw-resize";
        case SKIM_CURSOR_IBEAM: return "text";
        default: return "default";
    }
}

static void skim_lin_apply_cursor(SkimWin* w) {
    if (!w || !w->area) return;
    GdkWindow* gw = gtk_widget_get_window(w->area);
    if (!gw) return;
    GdkDisplay* dpy = gtk_widget_get_display(w->area);
    if (!dpy) return;
    GdkCursor* cur = gdk_cursor_new_from_name(dpy, skim_lin_cursor_name(w->cursor_shape));
    if (!cur) cur = gdk_cursor_new_from_name(dpy, "default");
    gdk_window_set_cursor(gw, cur);
    if (cur) g_object_unref(cur);
}

static void skim_lin_apply_hit_regions(SkimWin* w) {
    if (!w || !w->win) return;
    GdkWindow* gw = gtk_widget_get_window(w->win);
    if (!gw) return;
    GdkDisplay* dpy = gtk_widget_get_display(w->win);
    bool include_edit = w->edit_active && w->edit_rect.w > 0.0f && w->edit_rect.h > 0.0f;

    if (dpy && GDK_IS_X11_DISPLAY(dpy)) {
        Display* xdisplay = gdk_x11_display_get_xdisplay(dpy);
        Window xid = gdk_x11_window_get_xid(gw);
        int shape_ev = 0;
        int shape_err = 0;
        if (xdisplay && XShapeQueryExtension(xdisplay, &shape_ev, &shape_err)) {
            int gdk_scale = gdk_window_get_scale_factor(gw);
            double x_scale = (double)(gdk_scale > 0 ? gdk_scale : 1);
            if (w->hit_mode < 0) {
                XShapeCombineMask(xdisplay, xid, ShapeInput, 0, 0, None, ShapeSet);
            } else {
                int32_t cap = (w->hit_mode > 0 && w->hit_count > 0 ? w->hit_count : 0) + (include_edit ? 1 : 0);
                if (cap == 0) {
                    XShapeCombineRectangles(xdisplay, xid, ShapeInput, 0, 0, NULL, 0, ShapeSet, Unsorted);
                } else {
                    XRectangle* xrects = (XRectangle*)g_malloc0(sizeof(XRectangle) * (size_t)cap);
                    int valid_n = 0;
                    if (w->hit_mode > 0 && w->hit_regions) {
                        for (int32_t i = 0; i < w->hit_count; ++i) {
                            const SkimRect* r = &w->hit_regions[i];
                            if (r->w <= 0.0f || r->h <= 0.0f) continue;
                            int x = (int)floor((double)r->x * x_scale);
                            int y = (int)floor((double)r->y * x_scale);
                            int rw = (int)ceil((double)r->w * x_scale);
                            int rh = (int)ceil((double)r->h * x_scale);
                            if (rw <= 0 || rh <= 0) continue;
                            xrects[valid_n].x = (short)x;
                            xrects[valid_n].y = (short)y;
                            xrects[valid_n].width = (unsigned short)rw;
                            xrects[valid_n].height = (unsigned short)rh;
                            valid_n++;
                        }
                    }
                    if (include_edit) {
                        int x = (int)floor((double)w->edit_rect.x * x_scale);
                        int y = (int)floor((double)w->edit_rect.y * x_scale);
                        int rw = (int)ceil((double)w->edit_rect.w * x_scale);
                        int rh = (int)ceil((double)w->edit_rect.h * x_scale);
                        if (rw > 0 && rh > 0) {
                            xrects[valid_n].x = (short)x;
                            xrects[valid_n].y = (short)y;
                            xrects[valid_n].width = (unsigned short)rw;
                            xrects[valid_n].height = (unsigned short)rh;
                            valid_n++;
                        }
                    }
                    XShapeCombineRectangles(
                        xdisplay,
                        xid,
                        ShapeInput,
                        0,
                        0,
                        valid_n > 0 ? xrects : NULL,
                        valid_n,
                        ShapeSet,
                        Unsorted
                    );
                    g_free(xrects);
                }
            }
            gdk_display_flush(dpy);
            return;
        }
    }

    /* Wayland or non-X11 (or XShape extension absent) fallback (GDK logical coords). */
    if (w->hit_mode < 0) {
        gdk_window_input_shape_combine_region(gw, NULL, 0, 0);
    } else {
        cairo_region_t* region = cairo_region_create();
        if (w->hit_mode > 0 && w->hit_regions) {
            for (int32_t i = 0; i < w->hit_count; ++i) {
                const SkimRect* r = &w->hit_regions[i];
                if (r->w <= 0.0f || r->h <= 0.0f) continue;
                cairo_rectangle_int_t rect;
                rect.x = (int)floor((double)r->x);
                rect.y = (int)floor((double)r->y);
                rect.width = (int)ceil((double)r->w);
                rect.height = (int)ceil((double)r->h);
                if (rect.width > 0 && rect.height > 0) {
                    cairo_region_union_rectangle(region, &rect);
                }
            }
        }
        if (include_edit) {
            cairo_rectangle_int_t rect;
            rect.x = (int)floor((double)w->edit_rect.x);
            rect.y = (int)floor((double)w->edit_rect.y);
            rect.width = (int)ceil((double)w->edit_rect.w);
            rect.height = (int)ceil((double)w->edit_rect.h);
            if (rect.width > 0 && rect.height > 0) {
                cairo_region_union_rectangle(region, &rect);
            }
        }
        gdk_window_input_shape_combine_region(gw, region, 0, 0);
        cairo_region_destroy(region);
    }
}

/* ---- Signal handlers ---------------------------------------------------- */

static gboolean on_draw_cb(GtkWidget* widget, cairo_t* cr, gpointer user) {
    SkimWin* w = (SkimWin*)user;
    if (!w) return FALSE;

    GtkAllocation alloc;
    gtk_widget_get_allocation(widget, &alloc);

    cairo_save(cr);

    double cx0 = 0.0, cy0 = 0.0, cx1 = (double)alloc.width, cy1 = (double)alloc.height;
    cairo_clip_extents(cr, &cx0, &cy0, &cx1, &cy1);
    SkimRect dirty = {
        (float)cx0,
        (float)cy0,
        (float)(cx1 > cx0 ? cx1 - cx0 : 0.0),
        (float)(cy1 > cy0 ? cy1 - cy0 : 0.0),
    };

    if ((w->flags & SKIM_WIN_TRANSPARENT) != 0) {
        cairo_save(cr);
        cairo_set_operator(cr, CAIRO_OPERATOR_CLEAR);
        cairo_rectangle(cr, dirty.x, dirty.y, dirty.w, dirty.h);
        cairo_fill(cr);
        cairo_restore(cr);
    }

    if (w->cbs.on_draw) {
        SkimDrawCtxImpl dc;
        skim_lin_dc_init(&dc, cr, (double)alloc.width, (double)alloc.height, dirty);
        w->cbs.on_draw(w->cbs.ctx, (SkimDrawCtx)&dc);
        skim_lin_dc_invalidate(&dc);
    }

    cairo_restore(cr);
    return TRUE;
}

static gboolean on_button_press(GtkWidget* widget, GdkEventButton* e, gpointer user) {
    (void)widget;
    SkimWin* w = (SkimWin*)user;
    if (!w) return FALSE;
    if ((w->flags & SKIM_WIN_NON_ACTIVATING) == 0 && !w->edit_active) {
        gtk_widget_grab_focus(w->area);
    }
    double lx = w->last_x;
    double ly = w->last_y;
    w->last_x = e->x;
    w->last_y = e->y;
    if (w->cbs.on_mouse_down) {
        int32_t clicks = (e->type == GDK_2BUTTON_PRESS) ? 2
                       : (e->type == GDK_3BUTTON_PRESS) ? 3 : 1;
        w->cbs.on_mouse_down(
            w->cbs.ctx,
            (float)w->last_x,
            (float)w->last_y,
            (float)lx,
            (float)ly,
            skim_lin_button(e->button),
            clicks,
            skim_lin_mods(e->state)
        );
    }
    return FALSE;
}

static gboolean on_button_release(GtkWidget* widget, GdkEventButton* e, gpointer user) {
    (void)widget;
    SkimWin* w = (SkimWin*)user;
    if (!w) return FALSE;
    double nx = e->x;
    double ny = e->y;
    if (w->cbs.on_mouse_up) {
        w->cbs.on_mouse_up(
            w->cbs.ctx,
            (float)nx,
            (float)ny,
            (float)w->last_x,
            (float)w->last_y,
            skim_lin_button(e->button),
            1,
            skim_lin_mods(e->state)
        );
    }
    w->last_x = nx;
    w->last_y = ny;
    return FALSE;
}

static gboolean on_motion(GtkWidget* widget, GdkEventMotion* e, gpointer user) {
    (void)widget;
    SkimWin* w = (SkimWin*)user;
    if (!w) return FALSE;
    double lx = w->last_x;
    double ly = w->last_y;
    w->last_x = e->x;
    w->last_y = e->y;
    gboolean dragging = (e->state & (GDK_BUTTON1_MASK | GDK_BUTTON2_MASK | GDK_BUTTON3_MASK)) != 0;
    if (dragging) {
        if (w->cbs.on_mouse_drag) {
            int32_t button = (e->state & GDK_BUTTON1_MASK) ? SKIM_MOUSE_LEFT
                           : (e->state & GDK_BUTTON3_MASK) ? SKIM_MOUSE_RIGHT
                           : (e->state & GDK_BUTTON2_MASK) ? SKIM_MOUSE_MIDDLE
                           : SKIM_MOUSE_NONE;
            w->cbs.on_mouse_drag(
                w->cbs.ctx,
                (float)w->last_x,
                (float)w->last_y,
                (float)lx,
                (float)ly,
                button,
                1,
                skim_lin_mods(e->state)
            );
        }
    } else if (w->cbs.on_mouse_move) {
        w->cbs.on_mouse_move(
            w->cbs.ctx,
            (float)w->last_x,
            (float)w->last_y,
            (float)lx,
            (float)ly,
            SKIM_MOUSE_NONE,
            0,
            skim_lin_mods(e->state)
        );
    }
    return FALSE;
}

static gboolean on_enter(GtkWidget* widget, GdkEventCrossing* e, gpointer user) {
    (void)widget;
    (void)e;
    SkimWin* w = (SkimWin*)user;
    if (w && w->cbs.on_mouse_enter) w->cbs.on_mouse_enter(w->cbs.ctx);
    return FALSE;
}

static gboolean on_leave(GtkWidget* widget, GdkEventCrossing* e, gpointer user) {
    (void)widget;
    (void)e;
    SkimWin* w = (SkimWin*)user;
    if (w && w->cbs.on_mouse_exit) w->cbs.on_mouse_exit(w->cbs.ctx);
    return FALSE;
}

static gboolean on_scroll_event(GtkWidget* widget, GdkEventScroll* e, gpointer user) {
    (void)widget;
    SkimWin* w = (SkimWin*)user;
    if (!w || !w->cbs.on_scroll) return FALSE;
    double dx = 0.0, dy = 0.0;
    if (e->direction == GDK_SCROLL_SMOOTH) {
        dx = e->delta_x;
        dy = e->delta_y;
    } else {
        switch (e->direction) {
            case GDK_SCROLL_UP: dy = -1.0; break;
            case GDK_SCROLL_DOWN: dy = 1.0; break;
            case GDK_SCROLL_LEFT: dx = -1.0; break;
            case GDK_SCROLL_RIGHT: dx = 1.0; break;
            default: break;
        }
    }
    w->cbs.on_scroll(w->cbs.ctx, (float)dx, (float)dy);
    return FALSE;
}

static void skim_lin_deliver_key(GdkEventKey* e, SkimKeyFn cb, void* ctx) {
    if (!cb) return;
    uint16_t key = skim_lin_keyval_to_key(e->keyval);
    guint32 uc = gdk_keyval_to_unicode(e->keyval);
    char buf[8];
    const char* text = NULL;
    int32_t text_len = 0;
    if (uc != 0 && g_unichar_isprint((gunichar)uc)) {
        int n = g_unichar_to_utf8((gunichar)uc, buf);
        if (n > 0) {
            buf[n] = '\0';
            text = buf;
            text_len = (int32_t)n;
        }
    }
    cb(ctx, key, skim_lin_mods(e->state), text, text_len);
}

static void skim_lin_apply_ime_rect(SkimWin* w) {
    if (!w || !w->im) return;
    GdkRectangle gr = {
        (gint)round((double)w->ime_rect.x),
        (gint)round((double)w->ime_rect.y),
        (gint)ceil((double)w->ime_rect.w),
        (gint)ceil((double)w->ime_rect.h),
    };
    if (gr.width < 1) gr.width = 1;
    if (gr.height < 1) gr.height = 1;
    gtk_im_context_set_cursor_location(w->im, &gr);
}

static void on_im_commit(GtkIMContext* ctx, const gchar* str, gpointer user) {
    (void)ctx;
    SkimWin* w = (SkimWin*)user;
    if (!w || !w->ime_active || !str || str[0] == ' ') return;
    if (w->cbs.on_text_input) {
        w->cbs.on_text_input(w->cbs.ctx, str);
    }
}

static void on_im_preedit_changed(GtkIMContext* ctx, gpointer user) {
    SkimWin* w = (SkimWin*)user;
    if (!w || !w->ime_active) return;
    gchar* str = NULL;
    gint cursor_pos = 0;
    gtk_im_context_get_preedit_string(ctx, &str, NULL, &cursor_pos);
    if (w->cbs.on_ime_preedit) {
        uint32_t cp = cursor_pos > 0 ? (uint32_t)cursor_pos : 0u;
        w->cbs.on_ime_preedit(w->cbs.ctx, str ? str : "", cp);
    }
    g_free(str);
}

static gboolean on_key_press(GtkWidget* widget, GdkEventKey* e, gpointer user) {
    (void)widget;
    SkimWin* w = (SkimWin*)user;
    if (w && w->ime_active && w->im) {
        if (gtk_im_context_filter_keypress(w->im, e)) return TRUE;
    }
    if (w) skim_lin_deliver_key(e, w->cbs.on_key_down, w->cbs.ctx);
    return FALSE;
}

static gboolean on_key_release(GtkWidget* widget, GdkEventKey* e, gpointer user) {
    (void)widget;
    SkimWin* w = (SkimWin*)user;
    if (w && w->ime_active && w->im) {
        if (gtk_im_context_filter_keypress(w->im, e)) return TRUE;
    }
    if (w) skim_lin_deliver_key(e, w->cbs.on_key_up, w->cbs.ctx);
    return FALSE;
}

static gboolean on_focus_in(GtkWidget* widget, GdkEventFocus* e, gpointer user) {
    (void)widget;
    (void)e;
    SkimWin* w = (SkimWin*)user;
    if (w && w->ime_active && w->im) {
        gtk_im_context_focus_in(w->im);
    }
    if (w && w->cbs.on_focus) w->cbs.on_focus(w->cbs.ctx, true);
    return FALSE;
}

static gboolean on_focus_out(GtkWidget* widget, GdkEventFocus* e, gpointer user) {
    (void)widget;
    (void)e;
    SkimWin* w = (SkimWin*)user;
    if (w && w->ime_active && w->im) {
        gtk_im_context_focus_out(w->im);
    }
    if (w && w->cbs.on_focus) w->cbs.on_focus(w->cbs.ctx, false);
    return FALSE;
}

static gboolean resize_idle_cb(gpointer user) {
    SkimWin* w = (SkimWin*)user;
    w->resize_idle = 0;
    if (w->cbs.on_resize) {
        w->cbs.on_resize(w->cbs.ctx, (float)w->pend_w, (float)w->pend_h);
    }
    return G_SOURCE_REMOVE;
}

static void on_area_size_allocate(GtkWidget* widget, GdkRectangle* alloc, gpointer user) {
    (void)widget;
    SkimWin* w = (SkimWin*)user;
    if (!w || !alloc) return;
    if (alloc->width == w->last_w && alloc->height == w->last_h) return;
    w->last_w = alloc->width;
    w->last_h = alloc->height;
    w->pend_w = alloc->width;
    w->pend_h = alloc->height;
    if (w->cbs.on_resize && !w->resize_idle) {
        w->resize_idle = g_idle_add_full(GTK_PRIORITY_RESIZE + 5, resize_idle_cb, w, NULL);
    }
}

static gboolean on_win_configure(GtkWidget* widget, GdkEventConfigure* e, gpointer user) {
    (void)widget;
    SkimWin* w = (SkimWin*)user;
    if (!w) return FALSE;
    if (w->hit_mode >= 0 || w->edit_active) {
        skim_lin_apply_hit_regions(w);
    }
    if (w->cbs.on_moved) {
        w->cbs.on_moved(w->cbs.ctx, (float)e->x, (float)e->y);
    }
    return FALSE;
}

static void on_win_realize(GtkWidget* widget, gpointer user) {
    SkimWin* w = (SkimWin*)user;
    if (!w) return;
    w->last_scale = gtk_widget_get_scale_factor(widget);
    if (w->last_scale <= 0) w->last_scale = 1;
    if (w->im && w->area && gtk_widget_get_window(w->area)) {
        gtk_im_context_set_client_window(w->im, gtk_widget_get_window(w->area));
    }
    skim_lin_apply_cursor(w);
    if (w->hit_mode >= 0) {
        skim_lin_apply_hit_regions(w);
    }
}

static void on_win_scale_factor(GObject* obj, GParamSpec* pspec, gpointer user) {
    (void)pspec;
    SkimWin* w = (SkimWin*)user;
    if (!w) return;
    int scale = gtk_widget_get_scale_factor(GTK_WIDGET(obj));
    if (scale <= 0) scale = 1;
    if (scale == w->last_scale) return;
    w->last_scale = scale;
    if (w->hit_mode >= 0 || w->edit_active) {
        skim_lin_apply_hit_regions(w);
    }
    if (w->area) {
        gtk_widget_queue_draw(w->area);
    }
    if (w->cbs.on_dpi_change) {
        w->cbs.on_dpi_change(w->cbs.ctx, (float)scale);
    }
}

static gboolean on_win_map(GtkWidget* widget, GdkEventAny* e, gpointer user) {
    (void)widget;
    (void)e;
    SkimWin* w = (SkimWin*)user;
    if (!w) return FALSE;
    skim_lin_apply_cursor(w);
    if (w->hit_mode >= 0) {
        skim_lin_apply_hit_regions(w);
    }
    return FALSE;
}

static gboolean on_win_delete(GtkWidget* widget, GdkEvent* e, gpointer user) {
    (void)e;
    SkimWin* w = (SkimWin*)user;
    if (w && w->cbs.on_close) {
        if (!w->cbs.on_close(w->cbs.ctx)) return TRUE;
    }
    gtk_widget_hide(widget);
    GList* tops = gtk_window_list_toplevels();
    int visible = 0;
    for (GList* l = tops; l; l = l->next) {
        if (l->data != (gpointer)widget && gtk_widget_get_visible(GTK_WIDGET(l->data))) {
            visible++;
        }
    }
    g_list_free(tops);
    if (!skim_lin_is_accessory() && visible == 0 && gtk_main_level() > 0) {
        gtk_main_quit();
    }
    return TRUE;
}

/* ---- CSS helper --------------------------------------------------------- */

static void skim_lin_apply_css(GtkWidget* widget, const char* css) {
    GtkCssProvider* prov = gtk_css_provider_new();
    gtk_css_provider_load_from_data(prov, css, -1, NULL);
    gtk_style_context_add_provider(
        gtk_widget_get_style_context(widget),
        GTK_STYLE_PROVIDER(prov),
        GTK_STYLE_PROVIDER_PRIORITY_APPLICATION
    );
    g_object_unref(prov);
}

/* ---- Public window ABI -------------------------------------------------- */

SkimWindow skim_os_window_create(
    const char* title,
    SkimWindowFlags flags,
    SkimRect frame,
    bool has_pos,
    const SkimWindowCallbacks* cbs
) {
    if (!gdk_display_get_default()) return NULL;

    GtkWidget* win = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    if (!win) return NULL;
    g_object_ref_sink(win);

    SkimWin* w = (SkimWin*)g_malloc0(sizeof(SkimWin));
    w->win = win;
    w->flags = flags;
    w->hit_mode = -1;
    w->cursor_shape = SKIM_CURSOR_ARROW;
    if (cbs) w->cbs = *cbs;

    bool has_title = (flags & SKIM_WIN_TITLE) != 0;
    bool has_border = (flags & SKIM_WIN_BORDER) != 0;
    bool resizable = (flags & SKIM_WIN_RESIZABLE) != 0;
    bool transparent = (flags & SKIM_WIN_TRANSPARENT) != 0;
    bool always_on_top = (flags & SKIM_WIN_ALWAYS_ON_TOP) != 0;
    bool no_shadow = (flags & SKIM_WIN_NO_SHADOW) != 0;
    bool non_activating = (flags & SKIM_WIN_NON_ACTIVATING) != 0;
    bool fullscreen = (flags & SKIM_WIN_FULLSCREEN) != 0;

    gtk_window_set_title(GTK_WINDOW(win), title ? title : "");
    gtk_window_set_decorated(GTK_WINDOW(win), (!fullscreen && has_title && !no_shadow) ? TRUE : FALSE);
    /* X11 WMs such as xfwm4 may refuse/glitch _NET_WM_STATE_FULLSCREEN if resizable is FALSE. */
    gtk_window_set_resizable(GTK_WINDOW(win), (fullscreen || resizable) ? TRUE : FALSE);

    if (always_on_top || fullscreen) {
        gtk_window_set_keep_above(GTK_WINDOW(win), TRUE);
    }
    if (fullscreen || (!has_title && always_on_top)) {
        gtk_window_set_skip_taskbar_hint(GTK_WINDOW(win), TRUE);
        gtk_window_set_skip_pager_hint(GTK_WINDOW(win), TRUE);
        gtk_widget_set_app_paintable(win, TRUE);
    }
    if (non_activating) {
        gtk_window_set_accept_focus(GTK_WINDOW(win), FALSE);
        gtk_window_set_focus_on_map(GTK_WINDOW(win), FALSE);
    }

    if (transparent) {
        GdkScreen* screen = gtk_widget_get_screen(win);
        GdkVisual* rgba = screen ? gdk_screen_get_rgba_visual(screen) : NULL;
        if (rgba) {
            gtk_widget_set_visual(win, rgba);
        }
        gtk_widget_set_app_paintable(win, TRUE);
        skim_lin_apply_css(win, "window, window.background { background: transparent; box-shadow: none; }");
    } else if (no_shadow) {
        skim_lin_apply_css(win, "window, .csd, .decoration { box-shadow: none; border: none; }");
    }

    int def_w = frame.w > 0.0f ? (int)ceil((double)frame.w) : 800;
    int def_h = frame.h > 0.0f ? (int)ceil((double)frame.h) : 600;
    w->last_w = def_w;
    w->last_h = def_h;
    gtk_window_set_default_size(GTK_WINDOW(win), def_w, def_h);
    if (has_pos) {
        gtk_window_move(GTK_WINDOW(win), (gint)round((double)frame.x), (gint)round((double)frame.y));
    }

    w->overlay = gtk_overlay_new();
    w->area = gtk_drawing_area_new();
    gtk_widget_set_hexpand(w->area, TRUE);
    gtk_widget_set_vexpand(w->area, TRUE);
    gtk_widget_set_can_focus(w->area, !non_activating);
    gtk_widget_add_events(
        w->area,
        GDK_BUTTON_PRESS_MASK | GDK_BUTTON_RELEASE_MASK |
        GDK_POINTER_MOTION_MASK | GDK_SCROLL_MASK | GDK_SMOOTH_SCROLL_MASK |
        GDK_KEY_PRESS_MASK | GDK_KEY_RELEASE_MASK |
        GDK_ENTER_NOTIFY_MASK | GDK_LEAVE_NOTIFY_MASK |
        GDK_FOCUS_CHANGE_MASK
    );
    if (transparent || fullscreen || (!has_title && always_on_top)) {
        gtk_widget_set_app_paintable(w->area, TRUE);
    }
    if (has_border && (!has_title || no_shadow)) {
        skim_lin_apply_css(w->area, "* { border: 1px solid alpha(currentColor, 0.4); }");
    }

    w->im = gtk_im_multicontext_new();
    if (w->im) {
        gtk_im_context_set_use_preedit(w->im, TRUE);
        g_signal_connect(w->im, "commit", G_CALLBACK(on_im_commit), w);
        g_signal_connect(w->im, "preedit-changed", G_CALLBACK(on_im_preedit_changed), w);
    }

    gtk_container_add(GTK_CONTAINER(w->overlay), w->area);
    gtk_container_add(GTK_CONTAINER(win), w->overlay);
    gtk_widget_show(w->area);
    gtk_widget_show(w->overlay);

    g_signal_connect(win, "delete-event", G_CALLBACK(on_win_delete), w);
    g_signal_connect(win, "configure-event", G_CALLBACK(on_win_configure), w);
    g_signal_connect(win, "realize", G_CALLBACK(on_win_realize), w);
    g_signal_connect(win, "notify::scale-factor", G_CALLBACK(on_win_scale_factor), w);
    g_signal_connect(win, "map-event", G_CALLBACK(on_win_map), w);

    g_signal_connect(w->area, "draw", G_CALLBACK(on_draw_cb), w);
    g_signal_connect(w->area, "button-press-event", G_CALLBACK(on_button_press), w);
    g_signal_connect(w->area, "button-release-event", G_CALLBACK(on_button_release), w);
    g_signal_connect(w->area, "motion-notify-event", G_CALLBACK(on_motion), w);
    g_signal_connect(w->area, "enter-notify-event", G_CALLBACK(on_enter), w);
    g_signal_connect(w->area, "leave-notify-event", G_CALLBACK(on_leave), w);
    g_signal_connect(w->area, "scroll-event", G_CALLBACK(on_scroll_event), w);
    g_signal_connect(w->area, "key-press-event", G_CALLBACK(on_key_press), w);
    g_signal_connect(w->area, "key-release-event", G_CALLBACK(on_key_release), w);
    g_signal_connect(w->area, "focus-in-event", G_CALLBACK(on_focus_in), w);
    g_signal_connect(w->area, "focus-out-event", G_CALLBACK(on_focus_out), w);
    g_signal_connect(w->area, "size-allocate", G_CALLBACK(on_area_size_allocate), w);

    if (fullscreen) {
        GdkScreen* screen = gtk_widget_get_screen(win);
        GdkDisplay* display = screen ? gdk_screen_get_display(screen) : gdk_display_get_default();
        if (screen && display) {
            gint mon_idx = 0;
            int cx = (int)round((double)(frame.x + frame.w * 0.5f));
            int cy = (int)round((double)(frame.y + frame.h * 0.5f));
            GdkMonitor* target_mon = gdk_display_get_monitor_at_point(display, cx, cy);
            int n_mons = gdk_display_get_n_monitors(display);
            for (int i = 0; i < n_mons; i++) {
                if (gdk_display_get_monitor(display, i) == target_mon) {
                    mon_idx = i;
                    break;
                }
            }
            gtk_window_fullscreen_on_monitor(GTK_WINDOW(win), screen, mon_idx);
        } else {
            gtk_window_fullscreen(GTK_WINDOW(win));
        }
    }

    return (SkimWindow)w;
}

void skim_os_window_destroy(SkimWindow win) {
    SkimWin* w = (SkimWin*)win;
    if (!w) return;
    /* Silence callbacks before tearing down widgets (e.g. focus-out on destroy). */
    memset(&w->cbs, 0, sizeof(w->cbs));
    w->edit_active = false;
    w->ime_active = false;
    if (w->im) {
        gtk_im_context_set_client_window(w->im, NULL);
        g_object_unref(w->im);
        w->im = NULL;
    }
    if (w->resize_idle) {
        g_source_remove(w->resize_idle);
        w->resize_idle = 0;
    }
    if (w->edit) {
        GtkWidget* e = w->edit;
        w->edit = NULL;
        gtk_widget_destroy(e);
    }
    if (w->win) {
        gtk_widget_destroy(w->win);
        g_object_unref(w->win);
        w->win = NULL;
    }
    g_free(w->hit_regions);
    w->hit_regions = NULL;
    g_free(w);
}

void skim_os_window_set_title(SkimWindow win, const char* title) {
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->win) return;
    gtk_window_set_title(GTK_WINDOW(w->win), title ? title : "");
}

void skim_os_window_set_frame(SkimWindow win, SkimRect frame) {
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->win) return;
    gtk_window_move(GTK_WINDOW(w->win), (gint)round((double)frame.x), (gint)round((double)frame.y));
    if (frame.w > 0.0f && frame.h > 0.0f) {
        gtk_window_resize(GTK_WINDOW(w->win), (gint)ceil((double)frame.w), (gint)ceil((double)frame.h));
    }
}

SkimRect skim_os_window_get_frame(SkimWindow win) {
    SkimRect r = {0.0f, 0.0f, 0.0f, 0.0f};
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->win) return r;
    gint x = 0, y = 0, ww = 0, wh = 0;
    gtk_window_get_position(GTK_WINDOW(w->win), &x, &y);
    gtk_window_get_size(GTK_WINDOW(w->win), &ww, &wh);
    r.x = (float)x;
    r.y = (float)y;
    r.w = (float)ww;
    r.h = (float)wh;
    return r;
}

SkimSize skim_os_window_get_client_size(SkimWindow win) {
    SkimSize sz = {0.0f, 0.0f};
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->area) return sz;
    GtkAllocation alloc;
    gtk_widget_get_allocation(w->area, &alloc);
    if (alloc.width > 1 && alloc.height > 1) {
        sz.width = (float)alloc.width;
        sz.height = (float)alloc.height;
        return sz;
    }
    gint ww = 0, wh = 0;
    gtk_window_get_size(GTK_WINDOW(w->win), &ww, &wh);
    sz.width = (float)ww;
    sz.height = (float)wh;
    return sz;
}

void skim_os_window_show(SkimWindow win) {
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->win) return;
    gtk_widget_show(w->win);
    if ((w->flags & SKIM_WIN_FULLSCREEN) != 0 && (w->flags & SKIM_WIN_NON_ACTIVATING) == 0) {
        gtk_window_present(GTK_WINDOW(w->win));
    }
    if (w->hit_mode >= 0) {
        skim_lin_apply_hit_regions(w);
    }
}

void skim_os_window_hide(SkimWindow win) {
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->win) return;
    gtk_widget_hide(w->win);
}

void skim_os_window_center(SkimWindow win) {
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->win) return;
    gtk_window_set_position(GTK_WINDOW(w->win), GTK_WIN_POS_CENTER);
}

float skim_os_window_dpi_scale(SkimWindow win) {
    SkimWin* w = (SkimWin*)win;
    if (w && w->win) {
        GdkWindow* gw = gtk_widget_get_window(w->win);
        if (gw) {
            int scale = gdk_window_get_scale_factor(gw);
            if (scale > 0) return (float)scale;
        }
    }
    return skim_os_app_dpi_scale();
}

void skim_os_window_redraw(SkimWindow win) {
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->area) return;
    gtk_widget_queue_draw(w->area);
}

void skim_os_window_redraw_rect(SkimWindow win, SkimRect rect) {
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->area) return;
    int x = (int)floor((double)rect.x);
    int y = (int)floor((double)rect.y);
    int rw = (int)ceil((double)rect.w) + 2;
    int rh = (int)ceil((double)rect.h) + 2;
    if (rw <= 0 || rh <= 0) return;
    gtk_widget_queue_draw_area(w->area, x, y, rw, rh);
}

void skim_os_window_set_opacity(SkimWindow win, float alpha) {
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->win) return;
    float a = isnan(alpha) ? 1.0f : alpha;
    if (a < 0.0f) a = 0.0f;
    if (a > 1.0f) a = 1.0f;
    gtk_widget_set_opacity(w->win, (double)a);
}

static void skim_lin_free_pixbuf_pixels(guchar* pixels, gpointer data) {
    (void)data;
    g_free(pixels);
}

void skim_os_window_set_icon(SkimWindow win, uint32_t width, uint32_t height, const uint8_t* rgba) {
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->win || width == 0 || height == 0 || width > 16384 || height > 16384 || !rgba) return;
    if ((size_t)width > SIZE_MAX / 4 || (size_t)height > (SIZE_MAX / 4) / (size_t)width) return;
    size_t row_bytes = (size_t)width * 4u;
    size_t byte_len = row_bytes * (size_t)height;
    guchar* copy = (guchar*)g_malloc(byte_len);
    if (!copy) return;
    memcpy(copy, rgba, byte_len);
    GdkPixbuf* pb = gdk_pixbuf_new_from_data(
        copy,
        GDK_COLORSPACE_RGB,
        TRUE,
        8,
        (int)width,
        (int)height,
        (int)row_bytes,
        skim_lin_free_pixbuf_pixels,
        NULL
    );
    if (pb) {
        gtk_window_set_icon(GTK_WINDOW(w->win), pb);
        g_object_unref(pb);
    } else {
        g_free(copy);
    }
}

void skim_os_window_focus(SkimWindow win) {
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->win) return;
    gtk_window_present(GTK_WINDOW(w->win));
    if ((w->flags & SKIM_WIN_NON_ACTIVATING) == 0 && w->area) {
        gtk_widget_grab_focus(w->area);
    }
}

void skim_os_window_set_cursor(SkimWindow win, uint8_t shape) {
    SkimWin* w = (SkimWin*)win;
    if (!w) return;
    w->cursor_shape = shape;
    skim_lin_apply_cursor(w);
}

void skim_os_window_set_hit_regions(SkimWindow win, const SkimRect* regions, int32_t count) {
    SkimWin* w = (SkimWin*)win;
    if (!w) return;
    g_free(w->hit_regions);
    w->hit_regions = NULL;
    w->hit_count = 0;

    if (count < 0) {
        w->hit_mode = -1;
    } else if (count == 0 || !regions) {
        w->hit_mode = 0;
    } else {
        w->hit_mode = 1;
        w->hit_count = count;
        w->hit_regions = (SkimRect*)g_malloc(sizeof(SkimRect) * (size_t)count);
        memcpy(w->hit_regions, regions, sizeof(SkimRect) * (size_t)count);
    }

    if (w->win && gtk_widget_get_realized(w->win)) {
        skim_lin_apply_hit_regions(w);
    }
}

/* ---- Inline text editing (GtkEntry in GtkOverlay) ----------------------- */

static void skim_lin_edit_finish(SkimWin* w, gboolean commit) {
    GtkWidget* e = w->edit;
    if (!e) return;
    w->edit = NULL; /* Re-entrancy guard: destroy fires focus-out. */
    w->edit_active = false;
    char* text = commit ? g_strdup(gtk_entry_get_text(GTK_ENTRY(e))) : NULL;
    gtk_widget_destroy(e);
    if ((w->flags & SKIM_WIN_NON_ACTIVATING) != 0 && w->win) {
        gtk_window_set_accept_focus(GTK_WINDOW(w->win), FALSE);
    } else if (w->area) {
        gtk_widget_grab_focus(w->area);
    }
    if (w->win && gtk_widget_get_realized(w->win) && w->hit_mode >= 0) {
        skim_lin_apply_hit_regions(w);
    }
    if (commit && w->cbs.on_edit_commit) {
        w->cbs.on_edit_commit(w->cbs.ctx, text ? text : "");
    }
    g_free(text);
    if (w->area) gtk_widget_queue_draw(w->area);
}

static void on_edit_activate(GtkEntry* e, gpointer user) {
    (void)e;
    skim_lin_edit_finish((SkimWin*)user, TRUE);
}

static gboolean on_edit_focus_out(GtkWidget* e, GdkEventFocus* ev, gpointer user) {
    (void)e;
    (void)ev;
    skim_lin_edit_finish((SkimWin*)user, TRUE);
    return FALSE;
}

static gboolean on_edit_key_press(GtkWidget* e, GdkEventKey* ev, gpointer user) {
    (void)e;
    if (ev->keyval == GDK_KEY_Escape) {
        skim_lin_edit_finish((SkimWin*)user, FALSE);
        return TRUE;
    }
    return FALSE;
}

void skim_os_window_begin_text_edit(SkimWindow win, SkimRect rect, const char* text) {
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->overlay) return;

    if (w->edit) {
        GtkWidget* old = w->edit;
        w->edit = NULL;
        w->edit_active = false;
        gtk_widget_destroy(old);
    }

    GtkWidget* e = gtk_entry_new();
    gtk_entry_set_text(GTK_ENTRY(e), text ? text : "");
    skim_lin_apply_css(e, "entry { min-height: 0; padding: 1px 4px; }");

    int ox = (int)round((double)rect.x);
    int oy = (int)round((double)rect.y);
    int ow = (int)round((double)rect.w);
    int oh = (int)round((double)rect.h);
    if (ox < 0) ox = 0;
    if (oy < 0) oy = 0;
    if (ow < 1) ow = 1;
    if (oh < 1) oh = 1;

    gtk_widget_set_halign(e, GTK_ALIGN_START);
    gtk_widget_set_valign(e, GTK_ALIGN_START);
    gtk_widget_set_margin_start(e, ox);
    gtk_widget_set_margin_top(e, oy);
    gtk_widget_set_size_request(e, ow, oh);

    g_signal_connect(e, "activate", G_CALLBACK(on_edit_activate), w);
    g_signal_connect(e, "focus-out-event", G_CALLBACK(on_edit_focus_out), w);
    g_signal_connect(e, "key-press-event", G_CALLBACK(on_edit_key_press), w);

    w->edit = e;
    w->edit_rect = rect;
    w->edit_active = true;
    if ((w->flags & SKIM_WIN_NON_ACTIVATING) != 0 && w->win) {
        gtk_window_set_accept_focus(GTK_WINDOW(w->win), TRUE);
    }
    if (w->win && gtk_widget_get_realized(w->win) && w->hit_mode >= 0) {
        skim_lin_apply_hit_regions(w);
    }

    gtk_overlay_add_overlay(GTK_OVERLAY(w->overlay), e);
    gtk_widget_show(e);
    if ((w->flags & SKIM_WIN_NON_ACTIVATING) != 0 && w->win && gtk_widget_get_visible(w->win)) {
        gtk_window_present(GTK_WINDOW(w->win));
    }
    gtk_widget_grab_focus(e);
    gtk_editable_select_region(GTK_EDITABLE(e), 0, -1);
}

void skim_os_window_end_text_edit(SkimWindow win) {
    SkimWin* w = (SkimWin*)win;
    if (!w) return;
    skim_lin_edit_finish(w, FALSE);
}

void skim_os_window_begin_ime(SkimWindow win, SkimRect rect) {
    SkimWin* w = (SkimWin*)win;
    if (!w) return;
    if (w->edit) {
        skim_lin_edit_finish(w, FALSE);
    }
    w->ime_active = true;
    w->ime_rect = rect;
    if ((w->flags & SKIM_WIN_NON_ACTIVATING) != 0 && w->win) {
        gtk_window_set_accept_focus(GTK_WINDOW(w->win), TRUE);
    }
    if (w->area) {
        if (!gtk_widget_get_can_focus(w->area)) {
            gtk_widget_set_can_focus(w->area, TRUE);
        }
        if (w->im && gtk_widget_get_window(w->area)) {
            gtk_im_context_set_client_window(w->im, gtk_widget_get_window(w->area));
        }
        gtk_widget_grab_focus(w->area);
    }
    skim_lin_apply_ime_rect(w);
    if (w->im) {
        gtk_im_context_focus_in(w->im);
    }
}

void skim_os_window_set_ime_rect(SkimWindow win, SkimRect rect) {
    SkimWin* w = (SkimWin*)win;
    if (!w) return;
    w->ime_rect = rect;
    skim_lin_apply_ime_rect(w);
}

void skim_os_window_end_ime(SkimWindow win) {
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->ime_active) return;
    w->ime_active = false;
    if (w->im) {
        gtk_im_context_reset(w->im);
        gtk_im_context_focus_out(w->im);
    }
    if ((w->flags & SKIM_WIN_NON_ACTIVATING) != 0 && w->win) {
        gtk_window_set_accept_focus(GTK_WINDOW(w->win), FALSE);
        if (w->area) gtk_widget_set_can_focus(w->area, FALSE);
    }
}

SkimCapabilities skim_os_window_capabilities(SkimWindow win) {
    SkimWin* w = (SkimWin*)win;
    if (!w || !w->win) return skim_os_capabilities();
    GdkDisplay* display = gtk_widget_get_display(w->win);
    GdkScreen* screen = gtk_widget_get_screen(w->win);
    return skim_lin_query_capabilities(display, screen);
}
