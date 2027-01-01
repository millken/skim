//! Desktop utility UI showcase exercising skim's zero-allocation layout engine,
//! headless interaction primitives, Light/Dark themes, ScrollView, and desktop widgets.
//!
//! Controls:
//! - Mouse: click segmented tabs, Copy Link, Connect/Show, checkboxes, or drag scrollbar.
//! - Keyboard: Tab / Shift+Tab focus navigation, Left/Right on segmented control,
//!   Space / Enter to activate, Escape to blur (or quit when unfocused), D to toggle theme.
//! - Note: On Linux desktop, mouse wheel scroll is not yet wired in the GTK backend;
//!   scroll the device list by dragging the scrollbar thumb or clicking the track.

const std = @import("std");
const skim = @import("skim");
const layout = skim.ui.layout;

const DeviceKind = enum {
    desktop,
    laptop,
};

const Device = struct {
    name: [:0]const u8,
    kind: DeviceKind,
    latency_ms: u16,
    connected: bool,
    signal: u8, // 1..4 bars
};

const DemoState = struct {
    win: ?*skim.Window = null,
    copy_timer: ?skim.Timer = null,
    ui: skim.ui.Context = skim.ui.Context.initWithTheme(skim.ui.Theme.light()),
    dark_mode: bool = false,
    network_mode: usize = 0, // 0 = Tailscale, 1 = LAN / VPN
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
        const theme = self.ui.theme;
        self.ui.beginFrame();

        // Window background
        g.fillColor(theme.window_bg);
        g.fillRect(0, 0, w, h);

        const full: skim.Rect = .{ .x = 0, .y = 0, .w = w, .h = h };
        var page = layout.VStack.init(full, .{ .gap = 0 });

        // Bottom footer pinned first so remaining() gets the exact scrollable body space
        const footer = page.nextEnd(46);
        g.fillColor(theme.footer_bg);
        g.fillRect(footer.x, footer.y, footer.w, footer.h);
        self.ui.divider(g, .{ .x = footer.x, .y = footer.y, .w = footer.w, .h = 1 });

        const cb_style: skim.ui.CheckboxStyle = .{ .font_size = 12.5 };
        const cb1_sz = self.ui.measureCheckbox(g, "Remote unlock", cb_style);
        const cb2_sz = self.ui.measureCheckbox(g, "Launch at login", cb_style);
        const footer_cols = layout.row(footer, .{
            .gap = 20,
            .padding = layout.Insets.xy(20, 0),
            .justify = .end,
        }, .{
            layout.px(cb1_sz.width),
            layout.px(cb2_sz.width),
        });
        _ = self.ui.checkbox(
            g,
            "remote_unlock",
            layout.alignRect(footer_cols[0], cb1_sz.width, 28, .left, .center),
            "Remote unlock",
            &self.remote_unlock,
            cb_style,
        );
        _ = self.ui.checkbox(
            g,
            "launch_at_login",
            layout.alignRect(footer_cols[1], cb2_sz.width, 28, .left, .center),
            "Launch at login",
            &self.launch_at_login,
            cb_style,
        );

        // Main content column
        var body = layout.VStack.init(page.remaining(), .{
            .gap = 12,
            .padding = .{ .top = 14, .right = 18, .bottom = 14, .left = 18 },
        });

        // 1. Top bar: centered segmented control + right-aligned Ready pill
        const header = body.next(36);
        const seg_items = [_]skim.ui.SegmentItem{
            .{ .label = "Tailscale", .dot_color = theme.success },
            .{ .label = "LAN / VPN", .dot_color = theme.success },
        };
        const seg_style: skim.ui.SegmentedStyle = .{ .height = 32, .font_size = 12.5 };
        const seg_sz = self.ui.measureSegmented(g, &seg_items, seg_style);

        const badge_style: skim.ui.BadgeStyle = .{
            .dot_color = theme.success,
            .height = 28,
            .font_size = 12.5,
        };
        const badge_sz = self.ui.measureBadge(g, "Ready", badge_style);

        const slots = layout.threeSlotBar(header, .{
            .left_w = 0,
            .center_w = seg_sz.width,
            .right_w = badge_sz.width,
            .gap = 10,
        });
        if (!slots.center.isEmpty()) {
            const seg_rect = layout.alignRect(slots.center, slots.center.w, seg_sz.height, .center, .center);
            _ = self.ui.segmentedControl(g, "net_mode", seg_rect, &seg_items, &self.network_mode, seg_style);
        }
        const badge_rect = layout.alignRect(slots.right, badge_sz.width, badge_sz.height, .right, .center);
        self.ui.badge(g, badge_rect, "Ready", badge_style);

        // 2. "Share This Mac" section
        const share_lbl = body.next(18);
        self.ui.textTruncated(g, "Share This Mac", share_lbl, .{
            .font_size = 13.0,
            .style = .{ .bold = true },
            .color = theme.text_muted,
        });

        const share_card = body.next(146);
        self.ui.card(g, share_card, .{ .corner_radius = 14 });
        const share_cols = layout.row(share_card, .{
            .gap = 16,
            .padding = layout.Insets.all(16),
        }, .{
            layout.flex(1),
            layout.px(110),
        });

        // Left side of share card: icon + title/subtitle on top, Copy Link button below
        var share_left = layout.VStack.init(share_cols[0], .{ .gap = 14 });
        const host_row = share_left.next(46);
        const host_cols = layout.row(host_row, .{ .gap = 12 }, .{
            layout.px(44),
            layout.flex(1),
        });
        const host_icon_box = layout.alignRect(host_cols[0], 44, 44, .center, .center);
        g.fillColor(theme.accent_subtle);
        g.fillRoundRect(host_icon_box.x, host_icon_box.y, host_icon_box.w, host_icon_box.h, 10);
        drawLaptopIcon(g, host_icon_box.inset(10, 10), theme.accent);

        const host_text = layout.col(host_cols[1], .{ .gap = 2, .padding = .{ .top = 2, .bottom = 2 } }, .{
            layout.px(22),
            layout.px(18),
        });
        self.ui.textTruncated(g, "MacBook Pro", host_text[0], .{
            .font_size = 16.0,
            .style = .{ .bold = true },
        });
        self.ui.textTruncated(g, "Scan with phone, or copy the link", host_text[1], .{
            .font_size = 12.5,
            .color = theme.text_muted,
        });

        const copy_slot = share_left.next(38);
        const copy_btn_rect = layout.alignRect(copy_slot, 144, 38, .left, .center);
        const copy_label: [:0]const u8 = if (self.copied_feedback) "Copied!" else "Copy Link";
        if (self.ui.buttonStyled(g, "copy_link", copy_btn_rect, copy_label, .{
            .variant = .primary,
            .shadow = true,
            .leading_icon = drawLinkIcon,
            .font_size = 13.5,
            .corner_radius = 9.0,
        })) {
            self.triggerCopied();
        }

        // Right side of share card: procedural QR matrix
        const qr_rect = layout.alignRect(share_cols[1], 106, 106, .center, .center);
        drawDemoQr(g, qr_rect, if (self.network_mode == 0) 0x5A3C else 0xA91F, theme.text, theme.surface);

        // 3. "My Devices" section + scrollable card
        body.space(4);
        const dev_lbl = body.next(18);
        self.ui.textTruncated(g, "My Devices", dev_lbl, .{
            .font_size = 13.0,
            .style = .{ .bold = true },
            .color = theme.text_muted,
        });

        const dev_card = body.remaining();
        if (dev_card.h >= 40) {
            self.ui.card(g, dev_card, .{ .corner_radius = 14 });
            const row_h: f32 = 66.0;
            const total_content_h = row_h * @as(f32, @floatFromInt(self.devices.len));
            const scope = self.ui.beginScroll(
                g,
                "devices_scroll",
                dev_card,
                total_content_h,
                &self.devices_scroll,
                .{ .corner_radius = 14.0 },
            );

            for (&self.devices, 0..) |*dev, idx| {
                const y = @as(f32, @floatFromInt(idx)) * row_h;
                const row_rect: skim.Rect = .{ .x = 0, .y = y, .w = dev_card.w, .h = row_h };
                if (idx > 0) {
                    self.ui.divider(g, .{ .x = 16, .y = y, .w = @max(0, dev_card.w - 32), .h = 1 });
                }

                const cols = layout.row(row_rect, .{
                    .gap = 12,
                    .padding = .{ .top = 10, .right = 16, .bottom = 10, .left = 16 },
                }, .{
                    layout.px(42),
                    layout.flex(1),
                    layout.px(102),
                });

                const icon_box = layout.alignRect(cols[0], 42, 42, .center, .center);
                g.fillColor(theme.accent_subtle);
                g.fillRoundRect(icon_box.x, icon_box.y, icon_box.w, icon_box.h, 10);
                switch (dev.kind) {
                    .desktop => drawMonitorIcon(g, icon_box.inset(10, 10), theme.accent),
                    .laptop => drawLaptopIcon(g, icon_box.inset(10, 10), theme.accent),
                }

                const info_rows = layout.col(cols[1], .{ .gap = 2, .padding = .{ .top = 2, .bottom = 2 } }, .{
                    layout.px(21),
                    layout.px(18),
                });
                self.ui.textTruncated(g, dev.name, info_rows[0], .{
                    .font_size = 15.0,
                    .style = .{ .bold = true },
                });

                const meta_cols = layout.row(info_rows[1], .{ .gap = 6 }, .{
                    layout.px(14),
                    layout.flex(1),
                });
                drawSignalBars(g, layout.alignRect(meta_cols[0], 14, 12, .left, .center), dev.signal, theme.success, theme.divider);

                var meta_buf: [48]u8 = undefined;
                const meta_txt = if (dev.connected)
                    std.mem.printSentinel(&meta_buf, "Connected \xc2\xb7 {d} ms", .{dev.latency_ms}, 0) catch "Connected"
                else
                    std.mem.printSentinel(&meta_buf, "{d} ms", .{dev.latency_ms}, 0) catch "0 ms";
                self.ui.textTruncated(g, meta_txt, meta_cols[1], .{
                    .font_size = 12.5,
                    .color = if (dev.connected) theme.success else theme.text_muted,
                });

                var key_buf: [24]u8 = undefined;
                const btn_key = std.mem.print(&key_buf, "dev_btn_{d}", .{idx}) catch "dev_btn";
                const btn_rect = layout.alignRect(cols[2], 100, 34, .right, .center);
                if (self.ui.buttonStyled(g, btn_key, btn_rect, if (dev.connected) "Show" else "Connect", .{
                    .variant = if (dev.connected) .secondary else .primary,
                    .shadow = !dev.connected,
                    .trailing_icon = drawArrowUpRightIcon,
                    .font_size = 13.0,
                    .icon_size = 13.0,
                    .icon_gap = 5.0,
                    .corner_radius = 9.0,
                })) {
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
        if (ev.key == .escape and !self.ui.hasAnyFocus()) {
            skim.App.quit();
            return;
        }
        if (ev.key == .d and !ev.modifiers.ctrl and !ev.modifiers.command) {
            self.dark_mode = !self.dark_mode;
            self.ui.theme = skim.ui.Theme.forMode(self.dark_mode);
            win.redraw();
            return;
        }
        self.ui.feedKeyDown(&ev);
        win.redraw();
    }
};

// ============================================================================
// Vector icons & procedural QR code (zero external assets)
// ============================================================================

fn drawLaptopIcon(g: *skim.DrawContext, r: skim.Rect, col: skim.Color) void {
    g.strokeColor(col);
    g.lineWidth(1.6);
    g.lineCap(.round);
    g.lineJoin(.round);
    const screen: skim.Rect = .{ .x = r.x + r.w * 0.12, .y = r.y + r.h * 0.16, .w = r.w * 0.76, .h = r.h * 0.54 };
    g.strokeRoundRect(screen.x, screen.y, screen.w, screen.h, 2.0);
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
    g.rotate(-0.785398); // -45 deg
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
    const x0 = r.x + r.w * 0.22;
    const y0 = r.y + r.h * 0.78;
    const x1 = r.x + r.w * 0.78;
    const y1 = r.y + r.h * 0.22;
    g.strokeLine(x0, y0, x1, y1);
    g.pathBegin();
    g.pathMoveTo(r.x + r.w * 0.34, y1);
    g.pathLineTo(x1, y1);
    g.pathLineTo(x1, r.y + r.h * 0.66);
    g.pathStroke();
}

fn drawSignalBars(g: *skim.DrawContext, r: skim.Rect, active_bars: u8, active_col: skim.Color, dim_col: skim.Color) void {
    const count: usize = 4;
    const gap: f32 = 1.5;
    const bar_w = @max(1.5, (r.w - gap * 3.0) / 4.0);
    for (0..count) |i| {
        const frac = @as(f32, @floatFromInt(i + 1)) / 4.0;
        const bh = r.h * (0.28 + 0.72 * frac);
        const bx = r.x + @as(f32, @floatFromInt(i)) * (bar_w + gap);
        const by = r.y + r.h - bh;
        g.fillColor(if (i < active_bars) active_col else dim_col);
        g.fillRoundRect(bx, by, bar_w, bh, 1.0);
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
                const h = (@as(u32, @intCast(row_i)) *% 73856093) ^
                    (@as(u32, @intCast(col_i)) *% 19349663) ^ seed;
                break :blk (h & 3) == 0 or ((h >> 4) & 3) == 1;
            };
            if (filled) {
                g.fillRect(
                    r.x + @as(f32, @floatFromInt(col_i)) * cell,
                    r.y + @as(f32, @floatFromInt(row_i)) * cell,
                    cell + 0.25,
                    cell + 0.25,
                );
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
            const outer = dr == 0 or dr == 6 or dc == 0 or dc == 6;
            const inner = dr >= 2 and dr <= 4 and dc >= 2 and dc <= 4;
            return outer or inner;
        }
        // 1-cell quiet separator around finder patterns
        const r_near = (row_i + 1 >= o[0]) and (row_i <= o[0] + 7);
        const c_near = (col_i + 1 >= o[1]) and (col_i <= o[1] + 7);
        if (r_near and c_near) return false;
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
