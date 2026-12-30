//! Fullscreen transparent recording-region overlay demo.
//! Follows skim's minimal self-drawn UI architecture:
//! - Dim backdrop with `clearRect` cutout over the selected region
//! - 8-direction resize handles + draggable border strips (hollow interior passes clicks through)
//! - Floating toolbar with stack-formatted `MM:SS` timer, Sys/Mic toggles, live audio meter, Record/Stop, and Quit
//! - 100ms timer triggering partial `redrawRect(toolbar_rect)` only

const std = @import("std");
const skim = @import("skim");

const OverlayState = struct {
    win: ?*skim.Window = null,
    timer: ?skim.Timer = null,
    ui: skim.ui.Context = skim.ui.Context.init(),
    bounds: skim.Rect = .{ .x = 0, .y = 0, .w = 1920, .h = 1080 },
    sel: skim.Rect = .{ .x = 400, .y = 220, .w = 640, .h = 400 },
    toolbar_rect: skim.Rect = .{},
    sys_audio: bool = true,
    mic_audio: bool = true,
    recording: bool = false,
    elapsed_ticks: u32 = 0, // 100ms per tick
    meter_level: f32 = 0.0,
    meter_peak: f32 = 0.0,

    fn updateToolbarRect(self: *OverlayState) void {
        const tb_w: f32 = 440;
        const tb_h: f32 = 44;
        const margin: f32 = 12;

        var tx = self.sel.x + (self.sel.w - tb_w) * 0.5;
        var ty = self.sel.y + self.sel.h + margin;
        if (ty + tb_h > self.bounds.y + self.bounds.h - margin) {
            ty = @max(self.bounds.y + margin, self.sel.y - tb_h - margin);
        }
        tx = std.math.clamp(tx, self.bounds.x + margin, @max(self.bounds.x + margin, self.bounds.x + self.bounds.w - tb_w - margin));
        self.toolbar_rect = .{ .x = tx, .y = ty, .w = tb_w, .h = tb_h };
    }

    pub fn onDraw(self: *OverlayState, win: *skim.Window, g: *skim.DrawContext) void {
        const w = g.getWidth();
        const h = g.getHeight();
        self.bounds = .{ .x = 0, .y = 0, .w = w, .h = h };
        self.updateToolbarRect();

        self.ui.beginFrame();

        // 1. Semi-transparent dim backdrop
        g.fillColor(skim.Color.rgba(0, 0, 0, 0.45));
        g.fillRect(0, 0, w, h);

        // 2. Cut out the transparent recording viewport
        g.clearRect(self.sel.x, self.sel.y, self.sel.w, self.sel.h);

        // 3. 8-direction resize handles & draggable perimeter border strips
        const resize = self.ui.resizeHandles(g, "sel", &self.sel, self.bounds, .{ .width = 120, .height = 80 });
        if (resize.changed) self.updateToolbarRect();

        // 4. Floating toolbar (zero heap allocations)
        const tb = self.toolbar_rect;
        self.ui.addHitRegion(tb);

        g.fillColor(self.ui.theme.bg);
        g.fillRoundRect(tb.x, tb.y, tb.w, tb.h, 8);
        g.strokeColor(self.ui.theme.border);
        g.lineWidth(1.0);
        g.strokeRoundRect(tb.x, tb.y, tb.w, tb.h, 8);

        var row = tb.inset(8, 8);

        // MM:SS timer formatted into a stack buffer
        const total_secs = self.elapsed_ticks / 10;
        const mins = (total_secs / 60) % 100;
        const secs = total_secs % 60;
        var time_buf: [16]u8 = undefined;
        const time_str = std.mem.printSentinel(&time_buf, "{d:0>2}:{d:0>2}", .{ mins, secs }, 0) catch "00:00";

        const timer_rect = row.cutLeft(54);
        g.font("", 14);
        g.textColor(if (self.recording) self.ui.theme.meter_peak else self.ui.theme.text);
        g.textAlign(.center, .center);
        g.text(time_str, timer_rect.x + timer_rect.w * 0.5, timer_rect.y + timer_rect.h * 0.5);

        _ = row.cutLeft(6);
        const sys_rect = row.cutLeft(48);
        _ = self.ui.toggle(g, "sys", sys_rect, "Sys", &self.sys_audio);

        _ = row.cutLeft(6);
        const mic_rect = row.cutLeft(48);
        _ = self.ui.toggle(g, "mic", mic_rect, "Mic", &self.mic_audio);

        _ = row.cutLeft(8);
        const meter_rect = row.cutLeft(96).inset(0, 6);
        self.ui.meter(g, meter_rect, self.meter_level, self.meter_peak);

        _ = row.cutLeft(8);
        const rec_rect = row.cutLeft(78);
        if (self.ui.button(g, "rec", rec_rect, if (self.recording) "Stop" else "Record")) {
            self.recording = !self.recording;
            if (!self.recording) {
                self.elapsed_ticks = 0;
                self.meter_level = 0;
                self.meter_peak = 0;
            }
        }

        _ = row.cutLeft(6);
        const quit_rect = row.cutLeft(56);
        if (self.ui.button(g, "quit", quit_rect, "Quit")) {
            skim.App.quit();
        }

        // 5. Commit hit regions (strips + handles + toolbar), cursor, and auto follow-up redraw
        _ = self.ui.endFrameAndSync(win, .{});
    }

    pub fn onMouseDown(self: *OverlayState, win: *skim.Window, ev: skim.EvMouse) void {
        self.ui.feedMouseDown(&ev);
        win.redraw();
    }

    pub fn onMouseUp(self: *OverlayState, win: *skim.Window, ev: skim.EvMouse) void {
        self.ui.feedMouseUp(&ev);
        win.redraw();
    }

    pub fn onMouseDrag(self: *OverlayState, win: *skim.Window, ev: skim.EvMouse) void {
        self.ui.feedMouseDrag(&ev);
        win.redraw();
    }

    pub fn onMouseMove(self: *OverlayState, win: *skim.Window, ev: skim.EvMouse) void {
        self.ui.feedMouseMove(&ev);
        win.redraw();
    }

    pub fn onMouseExit(self: *OverlayState, win: *skim.Window) void {
        self.ui.feedMouseExit();
        win.redraw();
    }

    pub fn onKeyDown(_: *OverlayState, _: *skim.Window, ev: skim.EvKey) void {
        if (ev.key == .escape) {
            skim.App.quit();
        }
    }

    pub fn onDpiChange(_: *OverlayState, win: *skim.Window, _: f32) void {
        win.redraw();
    }

    fn onTick(self: *OverlayState) void {
        if (self.recording) {
            self.elapsed_ticks +%= 1;
        }
        if (self.recording and (self.sys_audio or self.mic_audio)) {
            const phase: f32 = @floatFromInt(self.elapsed_ticks % 20);
            const wave = 0.45 + 0.45 * @sin(phase * 0.6);
            self.meter_level = std.math.clamp(wave, 0.0, 1.0);
            self.meter_peak = @max(self.meter_level, @max(0.0, self.meter_peak - 0.03));
        } else {
            self.meter_level = @max(0.0, self.meter_level - 0.12);
            self.meter_peak = @max(0.0, self.meter_peak - 0.04);
        }

        if (self.win) |w| {
            w.redrawRect(self.toolbar_rect);
        }
    }
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    skim.App.init(.{ .accessory = true });

    var primary_frame: skim.Rect = .{ .x = 0, .y = 0, .w = 1920, .h = 1080 };
    const screens = try skim.Screen.list(gpa);
    defer if (screens.len > 0) gpa.free(screens);
    for (screens) |s| {
        if (s.is_primary) {
            primary_frame = s.frame;
            break;
        }
    } else if (screens.len > 0) {
        primary_frame = screens[0].frame;
    }

    var state: OverlayState = .{
        .bounds = .{ .x = 0, .y = 0, .w = primary_frame.w, .h = primary_frame.h },
        .sel = .{
            .x = primary_frame.w * 0.2,
            .y = primary_frame.h * 0.2,
            .w = @max(240, primary_frame.w * 0.6),
            .h = @max(180, primary_frame.h * 0.55),
        },
    };
    state.updateToolbarRect();

    const win = try skim.Window.create(gpa, .{
        .title = "skim overlay",
        .flags = .{
            .border = false,
            .title = false,
            .maximize = false,
            .minimize = false,
            .close = false,
            .resizable = false,
            .transparent = true,
            .always_on_top = true,
            .exclude_from_capture = true,
            .no_shadow = true,
            .non_activating = true,
        },
        .frame = primary_frame,
    }, &state);
    defer win.destroy();

    state.win = win;
    const timer = skim.Timer.start(100, &state, OverlayState.onTick);
    defer timer.stop();
    state.timer = timer;

    win.show();
    skim.App.run();
}
