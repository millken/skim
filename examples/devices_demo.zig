//! Desktop utility UI showcase built directly with skim's layout engine,
//! pure headless interaction primitives (`buttonAreaWith`, `checkboxArea`,
//! `segmentedArea`, `beginScroll`/`endScroll`), `textTruncated`, and `DrawContext`.
//!
//! Controls:
//! - Mouse: switch Tailscale / LAN segments, click Copy Link, Connect/Show,
//!   checkboxes, or drag the scrollbar.
//! - Keyboard: `D` toggles Light/Dark palette, `Escape` quits.
//! - Note: On Linux desktop, GTK `scroll-event` is not yet wired in `window.c`;
//!   scroll the device list by dragging the scrollbar thumb or clicking the track.

const std = @import("std");
const skim = @import("skim");
const layout = skim.ui.layout;

const Palette = struct {
    window_bg: skim.Color,
    surface: skim.Color,
    surface_hot: skim.Color,
    surface_active: skim.Color,
    surface_subtle: skim.Color,
    surface_shadow: skim.Color,
    footer_bg: skim.Color,
    accent: skim.Color,
    accent_hot: skim.Color,
    accent_active: skim.Color,
    accent_text: skim.Color,
    accent_subtle: skim.Color,
    text: skim.Color,
    text_muted: skim.Color,
    border: skim.Color,
    divider: skim.Color,
    success: skim.Color,
    success_bg: skim.Color,

    fn light() Palette {
        return .{
            .window_bg = skim.Color.hex(0xF5F6F8),
            .surface = skim.Color.hex(0xFFFFFF),
            .surface_hot = skim.Color.hex(0xF3F4F6),
            .surface_active = skim.Color.hex(0xE5E7EB),
            .surface_subtle = skim.Color.hex(0xEAECEF),
            .surface_shadow = skim.Color.rgba(0, 0, 0, 0.08),
            .footer_bg = skim.Color.hex(0xFAFBFC),
            .accent = skim.Color.hex(0x2B7FFF),
            .accent_hot = skim.Color.hex(0x1E70F0),
            .accent_active = skim.Color.hex(0x165ED6),
            .accent_text = skim.Color.hex(0xFFFFFF),
            .accent_subtle = skim.Color.hex(0xEAF2FF),
            .text = skim.Color.hex(0x181C24),
            .text_muted = skim.Color.hex(0x6B7280),
            .border = skim.Color.rgba(0, 0, 0, 0.11),
            .divider = skim.Color.rgba(0, 0, 0, 0.07),
            .success = skim.Color.hex(0x1D9A52),
            .success_bg = skim.Color.hex(0xE6F6EC),
        };
    }

    fn dark() Palette {
        return .{
            .window_bg = skim.Color.hex(0x161922),
            .surface = skim.Color.hex(0x1F2430),
            .surface_hot = skim.Color.hex(0x282E3D),
            .surface_active = skim.Color.hex(0x1A1F2B),
            .surface_subtle = skim.Color.hex(0x262B38),
            .surface_shadow = skim.Color.rgba(0, 0, 0, 0.35),
            .footer_bg = skim.Color.hex(0x1A1E29),
            .accent = skim.Color.hex(0x3B82F6),
            .accent_hot = skim.Color.hex(0x2563EB),
            .accent_active = skim.Color.hex(0x1D4ED8),
            .accent_text = skim.Color.hex(0xFFFFFF),
            .accent_subtle = skim.Color.rgba(0.24, 0.54, 0.96, 0.18),
            .text = skim.Color.hex(0xF2F4F8),
            .text_muted = skim.Color.hex(0x9CA3AF),
            .border = skim.Color.rgba(1, 1, 1, 0.12),
            .divider = skim.Color.rgba(1, 1, 1, 0.08),
            .success = skim.Color.hex(0x22C55E),
            .success_bg = skim.Color.rgba(0.13, 0.77, 0.37, 0.16),
        };
    }
};

const DeviceKind = enum { desktop, laptop };

const Device = struct {
    name: [:0]const u8,
    kind: DeviceKind,
    latency_ms: u16,
    connected: bool,
    signal: u8,
};

const DemoState = struct {
    win: ?*skim.Window = null,
    copy_timer: ?skim.Timer = null,
    ui: skim.ui.Context = skim.ui.Context.init(),
    dark_mode: bool = false,
    network_mode: usize = 0,
    copied_feedback: bool = false,
    remote_unlock: bool = true,
    launch_at_login: bool = true,
    devices_scroll: skim.ui.ScrollState = .{},
    devices: [6]Device = .{
        .{ .name = "Windows Studio", .kind = .desktop, .latency_ms = 12, .connected = false, .signal = 4 },
        .{ .name = "MacBook Air", .kind = .laptop, .latency_ms = 8, .connected = true, .signal = 4 },
        .{ .name = "Linux Workstation (Primary Build Box)", .kind = .desktop, .latency_ms = 19, .connected = false, .signal = 3 },
        .{ .name = "Office Mac mini", .kind = .desktop, .latency_ms = 24, .connected = false, .signal = 3 },
        .{ .name = "Travel ThinkPad X1", .kind = .laptop, .latency_ms = 42, .connected = false, .signal = 2 },
        .{ .name = "Home Lab Server", .kind = .desktop, .latency_ms = 15, .connected = true, .signal = 4 },
    },

    fn triggerCopied(self: *DemoState) void {
        self.copied_feedback = true;
        if (self.copy_timer) |t| t.stop();
        self.copy_timer = skim.Timer.start(1500, self, onCopyTimerExpired);
    }

    fn onCopyTimerExpired(self: *DemoState) void {
        if (self.copy_timer) |t| {
            t.stop();
            self.copy_timer = null;
        }
        self.copied_feedback = false;
        if (self.win) |w| w.redraw();
    }

    pub fn onDraw(self: *DemoState, win: *skim.Window, g: *skim.DrawContext) void {
        const w = g.getWidth();
        const h = g.getHeight();
        const pal = if (self.dark_mode) Palette.dark() else Palette.light();
        self.ui.beginFrame();

        g.fillColor(pal.window_bg);
        g.fillRect(0, 0, w, h);

        var page = layout.VStack.init(.{ .x = 0, .y = 0, .w = w, .h = h }, .{ .gap = 0 });

        // Footer pinned to bottom
        const footer = page.nextEnd(46);
        g.fillColor(pal.footer_bg);
        g.fillRect(footer.x, footer.y, footer.w, footer.h);
        g.fillColor(pal.divider);
        g.fillRect(footer.x, footer.y, footer.w, 1);

        g.font("", 12.5);
        const cb1_w = 16 + 8 + g.measureText("Remote unlock").width;
        const cb2_w = 16 + 8 + g.measureText("Launch at login").width;
        const footer_cols = layout.row(footer, .{
            .gap = 20,
            .padding = layout.Insets.xy(20, 0),
            .justify = .end,
        }, .{ layout.px(cb1_w), layout.px(cb2_w) });

        drawCheckbox(&self.ui, g, pal, "remote_unlock", layout.alignRect(footer_cols[0], cb1_w, 28, .left, .center), "Remote unlock", &self.remote_unlock);
        drawCheckbox(&self.ui, g, pal, "launch_at_login", layout.alignRect(footer_cols[1], cb2_w, 28, .left, .center), "Launch at login", &self.launch_at_login);

        // Main body
        var body = layout.VStack.init(page.remaining(), .{
            .gap = 12,
            .padding = .{ .top = 14, .right = 18, .bottom = 14, .left = 18 },
        });

        // 1. Top bar: centered segmented control + right-aligned Ready pill
        const header = body.next(36);
        const seg_labels = [_][:0]const u8{ "Tailscale", "LAN / VPN" };
        g.fontStyled("", 12.5, .{ .bold = true });
        const seg_w = 6 + (24 + 12 + g.measureText(seg_labels[0]).width) + (24 + 12 + g.measureText(seg_labels[1]).width);
        const badge_w = 24 + 14 + g.measureText("Ready").width;

        const slots = layout.threeSlotBar(header, .{ .center_w = seg_w, .right_w = badge_w, .gap = 10 });
        if (!slots.center.isEmpty()) {
            drawSegmented(&self.ui, g, pal, "net_mode", layout.alignRect(slots.center, slots.center.w, 32, .center, .center), &seg_labels, &self.network_mode);
        }
        drawBadge(g, pal, layout.alignRect(slots.right, badge_w, 28, .right, .center), "Ready");

        // 2. "Share This Mac" card
        const share_lbl = body.next(18);
        self.ui.textTruncated(g, "Share This Mac", share_lbl, .{
            .font_size = 13.0,
            .style = .{ .bold = true },
            .color = pal.text_muted,
        });

        const share_card = body.next(146);
        drawCard(g, pal, share_card, 14);
        const share_cols = layout.row(share_card, .{ .gap = 16, .padding = layout.Insets.all(16) }, .{
            layout.flex(1),
            layout.px(110),
        });

        var share_left = layout.VStack.init(share_cols[0], .{ .gap = 14 });
        const host_row = share_left.next(46);
        const host_cols = layout.row(host_row, .{ .gap = 12 }, .{ layout.px(44), layout.flex(1) });
        const host_icon_box = layout.alignRect(host_cols[0], 44, 44, .center, .center);
        g.fillColor(pal.accent_subtle);
        g.fillRoundRect(host_icon_box.x, host_icon_box.y, host_icon_box.w, host_icon_box.h, 10);
        drawLaptopIcon(g, host_icon_box.inset(10, 10), pal.accent);

        const host_text = layout.col(host_cols[1], .{ .gap = 2, .padding = .{ .top = 2, .bottom = 2 } }, .{
            layout.px(22),
            layout.px(18),
        });
        self.ui.textTruncated(g, "MacBook Pro", host_text[0], .{
            .font_size = 16.0,
            .style = .{ .bold = true },
            .color = pal.text,
        });
        self.ui.textTruncated(g, "Scan with phone, or copy the link", host_text[1], .{
            .font_size = 12.5,
            .color = pal.text_muted,
        });

        const copy_rect = layout.alignRect(share_left.next(38), 144, 38, .left, .center);
        if (drawActionButton(&self.ui, g, pal, "copy_link", copy_rect, if (self.copied_feedback) "Copied!" else "Copy Link", true, drawLinkIcon, null)) {
            self.triggerCopied();
        }

        drawDemoQr(g, layout.alignRect(share_cols[1], 106, 106, .center, .center), if (self.network_mode == 0) 0x5A3C else 0xA91F, pal.text, pal.surface);

        // 3. "My Devices" scrollable card
        body.space(4);
        const dev_lbl = body.next(18);
        self.ui.textTruncated(g, "My Devices", dev_lbl, .{
            .font_size = 13.0,
            .style = .{ .bold = true },
            .color = pal.text_muted,
        });

        const dev_card = body.remaining();
        if (dev_card.h >= 40) {
            drawCard(g, pal, dev_card, 14);
            const row_h: f32 = 66.0;
            const total_h = row_h * @as(f32, @floatFromInt(self.devices.len));
            const scope = self.ui.beginScroll(g, "devices_scroll", dev_card, total_h, &self.devices_scroll, .{
                .corner_radius = 14.0,
                .thumb_color = pal.text_muted,
            });

            for (&self.devices, 0..) |*dev, idx| {
                const y = @as(f32, @floatFromInt(idx)) * row_h;
                const row_rect: skim.Rect = .{ .x = 0, .y = y, .w = dev_card.w, .h = row_h };
                if (idx > 0) {
                    g.fillColor(pal.divider);
                    g.fillRect(16, y, @max(0, dev_card.w - 32), 1);
                }

                const cols = layout.row(row_rect, .{
                    .gap = 12,
                    .padding = .{ .top = 10, .right = 16, .bottom = 10, .left = 16 },
                }, .{ layout.px(42), layout.flex(1), layout.px(102) });

                const icon_box = layout.alignRect(cols[0], 42, 42, .center, .center);
                g.fillColor(pal.accent_subtle);
                g.fillRoundRect(icon_box.x, icon_box.y, icon_box.w, icon_box.h, 10);
                switch (dev.kind) {
                    .desktop => drawMonitorIcon(g, icon_box.inset(10, 10), pal.accent),
                    .laptop => drawLaptopIcon(g, icon_box.inset(10, 10), pal.accent),
                }

                const info_rows = layout.col(cols[1], .{ .gap = 2, .padding = .{ .top = 2, .bottom = 2 } }, .{
                    layout.px(21),
                    layout.px(18),
                });
                self.ui.textTruncated(g, dev.name, info_rows[0], .{
                    .font_size = 15.0,
                    .style = .{ .bold = true },
                    .color = pal.text,
                });

                const meta_cols = layout.row(info_rows[1], .{ .gap = 6 }, .{ layout.px(14), layout.flex(1) });
                drawSignalBars(g, layout.alignRect(meta_cols[0], 14, 12, .left, .center), dev.signal, pal.success, pal.divider);

                var meta_buf: [48]u8 = undefined;
                const meta_txt = if (dev.connected)
                    std.mem.printSentinel(&meta_buf, "Connected \xc2\xb7 {d} ms", .{dev.latency_ms}, 0) catch "Connected"
                else
                    std.mem.printSentinel(&meta_buf, "{d} ms", .{dev.latency_ms}, 0) catch "0 ms";
                self.ui.textTruncated(g, meta_txt, meta_cols[1], .{
                    .font_size = 12.5,
                    .color = if (dev.connected) pal.success else pal.text_muted,
                });

                var key_buf: [24]u8 = undefined;
                const btn_key = std.mem.print(&key_buf, "dev_btn_{d}", .{idx}) catch "dev_btn";
                const btn_rect = layout.alignRect(cols[2], 100, 34, .right, .center);
                if (drawActionButton(&self.ui, g, pal, btn_key, btn_rect, if (dev.connected) "Show" else "Connect", !dev.connected, null, drawArrowUpRightIcon)) {
                    dev.connected = !dev.connected;
                }
            }

            self.ui.endScroll(g, scope);
        }

        _ = self.ui.endFrameAndSync(win, .{ .apply_hit_regions = false });
    }

    pub fn onMouseDown(self: *DemoState, win: *skim.Window, ev: skim.EvMouse) void {
        self.ui.feedMouseDown(&ev);
        win.redraw();
    }

    pub fn onMouseUp(self: *DemoState, win: *skim.Window, ev: skim.EvMouse) void {
        self.ui.feedMouseUp(&ev);
        win.redraw();
    }

    pub fn onMouseDrag(self: *DemoState, win: *skim.Window, ev: skim.EvMouse) void {
        self.ui.feedMouseDrag(&ev);
        win.redraw();
    }

    pub fn onMouseMove(self: *DemoState, win: *skim.Window, ev: skim.EvMouse) void {
        self.ui.feedMouseMove(&ev);
        win.redraw();
    }

    pub fn onMouseExit(self: *DemoState, win: *skim.Window) void {
        self.ui.feedMouseExit();
        win.redraw();
    }

    pub fn onScroll(self: *DemoState, win: *skim.Window, ev: skim.EvScroll) void {
        self.ui.feedScroll(&ev);
        win.redraw();
    }

    pub fn onKeyDown(self: *DemoState, win: *skim.Window, ev: skim.EvKey) void {
        if (ev.key == .escape) {
            skim.App.quit();
            return;
        }
        if (ev.key == .d and !ev.modifiers.ctrl and !ev.modifiers.command and !ev.modifiers.alt) {
            self.dark_mode = !self.dark_mode;
            win.redraw();
        }
    }
};

// ============================================================================
// App-local custom rendering built cleanly on skim's headless primitives
// ============================================================================

const IconFn = *const fn (*skim.DrawContext, skim.Rect, skim.Color) void;

fn drawCard(g: *skim.DrawContext, pal: Palette, r: skim.Rect, radius: f32) void {
    g.shadowRoundRect(r, radius, 12.0, 0, 2.0, pal.surface_shadow);
    g.fillColor(pal.surface);
    g.fillRoundRect(r.x, r.y, r.w, r.h, radius);
    g.strokeColor(pal.border);
    g.lineWidth(1.0);
    g.strokeRoundRect(r.x, r.y, r.w, r.h, radius);
}

fn drawBadge(g: *skim.DrawContext, pal: Palette, r: skim.Rect, label: [:0]const u8) void {
    g.fillColor(pal.success_bg);
    g.fillRoundRect(r.x, r.y, r.w, r.h, r.h * 0.5);
    g.fontStyled("", 12.5, .{ .bold = true });
    const tm = g.measureText(label);
    const total_w = 7 + 7 + tm.width;
    const sx = r.x + (r.w - total_w) * 0.5;
    const cy = r.y + r.h * 0.5;
    g.fillColor(pal.success);
    g.fillCircle(sx + 3.5, cy, 3.5);
    g.textColor(pal.success);
    g.textAlign(.left, .center);
    g.text(label, sx + 14, cy);
}

fn drawSegmented(
    ui: *skim.ui.Context,
    g: *skim.DrawContext,
    pal: Palette,
    key: []const u8,
    rect: skim.Rect,
    labels: []const [:0]const u8,
    selected: *usize,
) void {
    const inner = rect.inset(3, 3);
    var tracks: [4]layout.Track = undefined;
    var rects: [4]skim.Rect = undefined;
    g.fontStyled("", 12.5, .{ .bold = true });
    for (labels, 0..) |lbl, i| {
        tracks[i] = layout.flex(24 + 12 + g.measureText(lbl).width);
    }
    const item_rects = layout.solveSlice(inner, .horizontal, .{}, tracks[0..labels.len], rects[0..labels.len]);
    const inter = ui.segmentedArea(key, item_rects, selected, .{});

    g.fillColor(pal.surface_subtle);
    g.fillRoundRect(rect.x, rect.y, rect.w, rect.h, 9);

    for (labels, 0..) |lbl, i| {
        const ir = item_rects[i];
        const is_sel = inter.selected == i;
        if (is_sel) {
            g.shadowRoundRect(ir, 7, 6, 0, 1, pal.surface_shadow);
            g.fillColor(pal.surface);
            g.fillRoundRect(ir.x, ir.y, ir.w, ir.h, 7);
        } else if (inter.hot_index != null and inter.hot_index.? == i) {
            g.fillColor(skim.Color.rgba(pal.text.r, pal.text.g, pal.text.b, 0.05));
            g.fillRoundRect(ir.x, ir.y, ir.w, ir.h, 7);
        }
        g.fontStyled("", 12.5, .{ .bold = is_sel });
        const tm = g.measureText(lbl);
        const sx = ir.x + (ir.w - (12 + tm.width)) * 0.5;
        const cy = ir.y + ir.h * 0.5;
        g.fillColor(if (is_sel) pal.success else skim.Color.rgba(pal.success.r, pal.success.g, pal.success.b, 0.72));
        g.fillCircle(sx + 3, cy, 3);
        g.textColor(if (is_sel) pal.text else pal.text_muted);
        g.textAlign(.left, .center);
        g.text(lbl, sx + 12, cy);
    }
}

fn drawActionButton(
    ui: *skim.ui.Context,
    g: *skim.DrawContext,
    pal: Palette,
    key: []const u8,
    rect: skim.Rect,
    label: [:0]const u8,
    primary: bool,
    leading: ?IconFn,
    trailing: ?IconFn,
) bool {
    const inter = ui.buttonAreaWith(key, rect, .{});
    const r: f32 = 9.0;

    if (primary) {
        g.shadowRoundRect(rect, r, 12, 0, 3, skim.Color.rgba(pal.accent.r, pal.accent.g, pal.accent.b, 0.36));
        g.fillColor(if (inter.active) pal.accent_active else if (inter.hot) pal.accent_hot else pal.accent);
        g.fillRoundRect(rect.x, rect.y, rect.w, rect.h, r);
    } else {
        g.fillColor(if (inter.active) pal.surface_active else if (inter.hot) pal.surface_hot else pal.surface);
        g.fillRoundRect(rect.x, rect.y, rect.w, rect.h, r);
        g.strokeColor(pal.border);
        g.lineWidth(1.0);
        g.strokeRoundRect(rect.x, rect.y, rect.w, rect.h, r);
    }

    const fg = if (primary) pal.accent_text else pal.text;
    g.fontStyled("", 13.0, .{ .bold = true });
    const tw = g.measureText(label).width;
    const ic: f32 = 14.0;
    const gap: f32 = 6.0;
    const total = tw + (if (leading != null) ic + gap else 0) + (if (trailing != null) ic + gap else 0);
    var cx = rect.x + (rect.w - total) * 0.5;
    const cy = rect.y + rect.h * 0.5;

    if (leading) |fn_ic| {
        fn_ic(g, .{ .x = cx, .y = cy - ic * 0.5, .w = ic, .h = ic }, fg);
        cx += ic + gap;
    }
    g.fontStyled("", 13.0, .{ .bold = true });
    g.textColor(fg);
    g.textAlign(.left, .center);
    g.text(label, cx, cy);
    cx += tw + gap;
    if (trailing) |fn_ic| {
        fn_ic(g, .{ .x = cx, .y = cy - ic * 0.5, .w = ic, .h = ic }, fg);
    }
    return inter.clicked;
}

fn drawCheckbox(
    ui: *skim.ui.Context,
    g: *skim.DrawContext,
    pal: Palette,
    key: []const u8,
    rect: skim.Rect,
    label: [:0]const u8,
    checked: *bool,
) void {
    const inter = ui.checkboxArea(key, rect, checked, .{});
    const box: skim.Rect = .{ .x = rect.x, .y = rect.y + (rect.h - 16) * 0.5, .w = 16, .h = 16 };
    if (inter.checked) {
        g.fillColor(if (inter.active) pal.accent_active else if (inter.hot) pal.accent_hot else pal.accent);
        g.fillRoundRect(box.x, box.y, box.w, box.h, 4);
        g.strokeColor(pal.accent_text);
        g.lineWidth(2.0);
        g.lineCap(.round);
        g.lineJoin(.round);
        g.pathBegin();
        g.pathMoveTo(box.x + 3.6, box.y + 8.3);
        g.pathLineTo(box.x + 6.9, box.y + 11.5);
        g.pathLineTo(box.x + 12.5, box.y + 4.8);
        g.pathStroke();
    } else {
        g.fillColor(if (inter.hot) pal.surface_hot else pal.surface);
        g.fillRoundRect(box.x, box.y, box.w, box.h, 4);
        g.strokeColor(if (inter.hot) pal.accent else pal.border);
        g.lineWidth(1.2);
        g.strokeRoundRect(box.x, box.y, box.w, box.h, 4);
    }
    g.font("", 12.5);
    g.textColor(pal.text_muted);
    g.textAlign(.left, .center);
    g.text(label, box.x + 24, rect.y + rect.h * 0.5);
}

// ============================================================================
// Vector icons & procedural QR code
// ============================================================================

fn drawLaptopIcon(g: *skim.DrawContext, r: skim.Rect, col: skim.Color) void {
    g.strokeColor(col);
    g.lineWidth(1.6);
    g.lineCap(.round);
    g.lineJoin(.round);
    g.strokeRoundRect(r.x + r.w * 0.12, r.y + r.h * 0.16, r.w * 0.76, r.h * 0.54, 2.0);
    g.strokeLine(r.x + r.w * 0.04, r.y + r.h * 0.82, r.x + r.w * 0.96, r.y + r.h * 0.82);
}

fn drawMonitorIcon(g: *skim.DrawContext, r: skim.Rect, col: skim.Color) void {
    g.strokeColor(col);
    g.lineWidth(1.6);
    g.lineCap(.round);
    g.lineJoin(.round);
    const screen: skim.Rect = .{ .x = r.x + r.w * 0.08, .y = r.y + r.h * 0.10, .w = r.w * 0.84, .h = r.h * 0.56 };
    g.strokeRoundRect(screen.x, screen.y, screen.w, screen.h, 2.0);
    const cx = r.x + r.w * 0.5;
    g.strokeLine(cx, screen.y + screen.h, cx, r.y + r.h * 0.86);
    g.strokeLine(r.x + r.w * 0.28, r.y + r.h * 0.86, r.x + r.w * 0.72, r.y + r.h * 0.86);
}

fn drawLinkIcon(g: *skim.DrawContext, r: skim.Rect, col: skim.Color) void {
    g.strokeColor(col);
    g.lineWidth(1.7);
    g.lineCap(.round);
    g.lineJoin(.round);
    g.save();
    g.translate(r.x + r.w * 0.5, r.y + r.h * 0.5);
    g.rotate(-0.785398);
    const hw = r.w * 0.44;
    const hh = r.h * 0.22;
    g.strokeRoundRect(-hw, -hh, hw * 1.15, hh * 2.0, hh);
    g.strokeRoundRect(-hw * 0.15, -hh, hw * 1.15, hh * 2.0, hh);
    g.restore();
}

fn drawArrowUpRightIcon(g: *skim.DrawContext, r: skim.Rect, col: skim.Color) void {
    g.strokeColor(col);
    g.lineWidth(1.6);
    g.lineCap(.round);
    g.lineJoin(.round);
    const x1 = r.x + r.w * 0.78;
    const y1 = r.y + r.h * 0.22;
    g.strokeLine(r.x + r.w * 0.22, r.y + r.h * 0.78, x1, y1);
    g.pathBegin();
    g.pathMoveTo(r.x + r.w * 0.34, y1);
    g.pathLineTo(x1, y1);
    g.pathLineTo(x1, r.y + r.h * 0.66);
    g.pathStroke();
}

fn drawSignalBars(g: *skim.DrawContext, r: skim.Rect, active_bars: u8, active_col: skim.Color, dim_col: skim.Color) void {
    const gap: f32 = 1.5;
    const bar_w = @max(1.5, (r.w - gap * 3.0) / 4.0);
    for (0..4) |i| {
        const frac = @as(f32, @floatFromInt(i + 1)) / 4.0;
        const bh = r.h * (0.28 + 0.72 * frac);
        g.fillColor(if (i < active_bars) active_col else dim_col);
        g.fillRoundRect(r.x + @as(f32, @floatFromInt(i)) * (bar_w + gap), r.y + r.h - bh, bar_w, bh, 1.0);
    }
}

fn drawDemoQr(g: *skim.DrawContext, r: skim.Rect, seed: u32, fg: skim.Color, bg: skim.Color) void {
    const n: usize = 21;
    const cell = r.w / @as(f32, @floatFromInt(n));
    g.fillColor(bg);
    g.fillRoundRect(r.x - 4, r.y - 4, r.w + 8, r.h + 8, 6);
    g.fillColor(fg);
    for (0..n) |row_i| {
        for (0..n) |col_i| {
            const filled = isQrFinder(row_i, col_i, n) orelse blk: {
                const h = (@as(u32, @intCast(row_i)) *% 73856093) ^ (@as(u32, @intCast(col_i)) *% 19349663) ^ seed;
                break :blk (h & 3) == 0 or ((h >> 4) & 3) == 1;
            };
            if (filled) {
                g.fillRect(r.x + @as(f32, @floatFromInt(col_i)) * cell, r.y + @as(f32, @floatFromInt(row_i)) * cell, cell + 0.25, cell + 0.25);
            }
        }
    }
}

fn isQrFinder(row_i: usize, col_i: usize, n: usize) ?bool {
    const origins = [_][2]usize{ .{ 0, 0 }, .{ 0, n - 7 }, .{ n - 7, 0 } };
    for (origins) |o| {
        if (row_i >= o[0] and row_i < o[0] + 7 and col_i >= o[1] and col_i < o[1] + 7) {
            const dr = row_i - o[0];
            const dc = col_i - o[1];
            return dr == 0 or dr == 6 or dc == 0 or dc == 6 or (dr >= 2 and dr <= 4 and dc >= 2 and dc <= 4);
        }
        if ((row_i + 1 >= o[0]) and (row_i <= o[0] + 7) and (col_i + 1 >= o[1]) and (col_i <= o[1] + 7)) return false;
    }
    return null;
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    skim.App.init(.{});

    var state: DemoState = .{};
    const win = try skim.Window.create(gpa, .{
        .title = "skim devices demo",
        .width = 480,
        .height = 470,
    }, &state);
    defer {
        if (state.copy_timer) |t| t.stop();
        win.destroy();
    }
    state.win = win;

    win.center();
    win.show();
    skim.App.run();
}
