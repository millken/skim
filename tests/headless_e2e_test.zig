//! Comprehensive headless E2E test suite for skim + skim.ui.

const std = @import("std");
const skim = @import("skim");
const headless = skim.headless;

test "E2E: window lifecycle, WindowFlags, Screen.list, multi-window independent handlers" {
    headless.reset();
    defer headless.reset();

    skim.App.init(.{ .accessory = true });
    try std.testing.expect(headless.isAppInitialized());
    try std.testing.expect(headless.isAppAccessory());

    const screens = try skim.Screen.list(std.testing.allocator);
    defer std.testing.allocator.free(screens);
    try std.testing.expectEqual(@as(usize, 2), screens.len);
    try std.testing.expect(screens[0].is_primary);
    try std.testing.expectEqual(@as(f32, 2.0), screens[0].scale);
    try std.testing.expectEqual(@as(f32, 2560), screens[1].frame.w);

    const WinState = struct {
        draws: u32 = 0,
        clicks: u32 = 0,
        last_key: skim.Key = .undefined,

        pub fn onDraw(self: *@This(), _: *skim.Window, g: *skim.DrawContext) void {
            self.draws += 1;
            g.fillColor(skim.Color.hex(0x203040));
            g.fillRect(0, 0, g.getWidth(), g.getHeight());
        }

        pub fn onMouseDown(self: *@This(), _: *skim.Window, _: skim.EvMouse) void {
            self.clicks += 1;
        }

        pub fn onKeyDown(self: *@This(), _: *skim.Window, ev: skim.EvKey) void {
            self.last_key = ev.key;
        }
    };

    var st_a: WinState = .{};
    var st_b: WinState = .{};

    const flags_overlay: skim.WindowFlags = .{
        .title = false,
        .border = false,
        .resizable = false,
        .transparent = true,
        .always_on_top = true,
        .exclude_from_capture = true,
        .no_shadow = true,
        .non_activating = true,
    };

    const win_a = try skim.Window.create(std.testing.allocator, .{
        .title = "overlay-a",
        .flags = flags_overlay,
        .frame = .{ .x = 0, .y = 0, .w = 1920, .h = 1080 },
    }, &st_a);
    defer win_a.destroy();

    const win_b = try skim.Window.create(std.testing.allocator, .{
        .title = "tool-b",
        .width = 400,
        .height = 300,
    }, &st_b);
    defer win_b.destroy();

    win_a.show();
    win_b.show();
    try std.testing.expect(headless.isVisible(win_a.os_win));
    try std.testing.expect(headless.isVisible(win_b.os_win));
    try std.testing.expectEqualStrings("overlay-a", headless.lastTitle(win_a.os_win));
    try std.testing.expectEqualStrings("tool-b", headless.lastTitle(win_b.os_win));
    try std.testing.expectEqual(flags_overlay, headless.lastFlags(win_a.os_win));
    try std.testing.expect(!headless.lastFlags(win_b.os_win).transparent);

    headless.simulateMouseDown(win_a.os_win, .left, 10, 10, 0, 0, 1, .{});
    headless.simulateKeyDown(win_b.os_win, .escape, .{}, "");

    try std.testing.expectEqual(@as(u32, 1), st_a.clicks);
    try std.testing.expectEqual(@as(u32, 0), st_b.clicks);
    try std.testing.expectEqual(skim.Key.undefined, st_a.last_key);
    try std.testing.expectEqual(skim.Key.escape, st_b.last_key);

    win_b.hide();
    try std.testing.expect(!headless.isVisible(win_b.os_win));
    try std.testing.expect(headless.isVisible(win_a.os_win));
}

test "E2E: transparent auto_clear_dirty_rect, clearRect, and redrawRect dirtyRect propagation" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        last_dirty: skim.Rect = .{},

        pub fn onDraw(self: *@This(), _: *skim.Window, g: *skim.DrawContext) void {
            self.last_dirty = g.dirtyRect();
            g.fillColor(skim.Color.rgba(0, 0, 0, 0.45));
            g.fillRect(0, 0, g.getWidth(), g.getHeight());
            g.clearRect(100, 120, 300, 200);
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "clear-test",
        .flags = .{ .title = false, .transparent = true },
        .frame = .{ .x = 0, .y = 0, .w = 800, .h = 600 },
    }, &st);
    defer win.destroy();

    const dirty: skim.Rect = .{ .x = 50, .y = 400, .w = 420, .h = 44 };
    win.redrawRect(dirty);
    try std.testing.expectEqual(dirty, headless.pendingRedrawRect(win.os_win).?);

    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(dirty, st.last_dirty);

    const ops = headless.recordedOps(win.os_win);
    try std.testing.expect(ops.len >= 4);
    try std.testing.expectEqual(headless.DrawOpKind.auto_clear_dirty_rect, ops[0].kind);
    try std.testing.expectEqual(dirty, ops[0].rect);

    var found_clear = false;
    for (ops) |op| {
        if (op.kind == .clear_rect) {
            try std.testing.expectEqual(skim.Rect{ .x = 100, .y = 120, .w = 300, .h = 200 }, op.rect);
            found_clear = true;
        }
    }
    try std.testing.expect(found_clear);
}

test "E2E: setHitRegions, clearHitRegions, and hitTest pass-through vs interception" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        intercept_zone: skim.Rect = .{ .x = 10, .y = 10, .w = 100, .h = 50 },

        pub fn hitTest(self: *@This(), _: *skim.Window, x: f32, y: f32) bool {
            return self.intercept_zone.contains(x, y);
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "hit-test",
        .flags = .{ .title = false, .transparent = true },
        .frame = .{ .x = 0, .y = 0, .w = 500, .h = 400 },
    }, &st);
    defer win.destroy();

    // Default full_intercept still respects hitTest callback
    try std.testing.expectEqual(headless.HitRegionMode.full_intercept, headless.getHitRegionMode(win.os_win));
    try std.testing.expect(headless.hitTestPoint(win.os_win, 20, 20));
    try std.testing.expect(!headless.hitTestPoint(win.os_win, 200, 200));

    // Empty slice = full click-through
    win.setHitRegions(&.{});
    try std.testing.expectEqual(headless.HitRegionMode.click_through, headless.getHitRegionMode(win.os_win));
    try std.testing.expect(!headless.hitTestPoint(win.os_win, 20, 20));

    // Regions filter first, then hitTest callback
    win.setHitRegions(&.{
        .{ .x = 0, .y = 0, .w = 60, .h = 60 },
        .{ .x = 200, .y = 200, .w = 50, .h = 50 },
    });
    try std.testing.expectEqual(headless.HitRegionMode.regions, headless.getHitRegionMode(win.os_win));
    try std.testing.expect(headless.hitTestPoint(win.os_win, 20, 20)); // inside region AND hitTest
    try std.testing.expect(!headless.hitTestPoint(win.os_win, 80, 20)); // outside region, inside hitTest
    try std.testing.expect(!headless.hitTestPoint(win.os_win, 210, 210)); // inside region, outside hitTest

    // clearHitRegions restores full_intercept
    win.clearHitRegions();
    try std.testing.expectEqual(headless.HitRegionMode.full_intercept, headless.getHitRegionMode(win.os_win));
    try std.testing.expect(headless.hitTestPoint(win.os_win, 80, 20));
}

test "E2E: skim.ui full interaction (button, toggle, slider, 8-dir resizeHandles, cursor, hollow pass-through)" {
    headless.reset();
    defer headless.reset();

    const OverlayApp = struct {
        ui: skim.ui.Context = skim.ui.Context.init(),
        clicks: u32 = 0,
        mic: bool = false,
        volume: f32 = 50.0,
        sel: skim.Rect = .{ .x = 200, .y = 150, .w = 300, .h = 200 },
        bounds: skim.Rect = .{ .x = 0, .y = 0, .w = 1000, .h = 700 },
        last_handle: skim.ui.Handle = .none,

        pub fn onDraw(self: *@This(), win: *skim.Window, g: *skim.DrawContext) void {
            self.ui.beginFrame();
            g.fillColor(skim.Color.rgba(0, 0, 0, 0.45));
            g.fillRect(0, 0, g.getWidth(), g.getHeight());
            g.clearRect(self.sel.x, self.sel.y, self.sel.w, self.sel.h);

            const rz = self.ui.resizeHandles(g, "sel", &self.sel, self.bounds, .{ .width = 100, .height = 80 });
            self.last_handle = rz.active_handle;

            if (self.ui.button(g, "btn", .{ .x = 20, .y = 20, .w = 80, .h = 30 }, "Rec")) {
                self.clicks += 1;
            }
            _ = self.ui.toggle(g, "mic", .{ .x = 110, .y = 20, .w = 70, .h = 30 }, "Mic", &self.mic);
            _ = self.ui.slider(g, "vol", .{ .x = 190, .y = 20, .w = 120, .h = 26 }, &self.volume, 0.0, 100.0);
            self.ui.meter(g, .{ .x = 320, .y = 24, .w = 80, .h = 16 }, 0.7, 0.9);

            const res = self.ui.endFrame();
            win.setHitRegions(res.hit_regions);
            win.setCursor(res.cursor);
        }

        pub fn onMouseDown(self: *@This(), win: *skim.Window, ev: skim.EvMouse) void {
            self.ui.feedMouseDown(&ev);
            win.redraw();
        }
        pub fn onMouseUp(self: *@This(), win: *skim.Window, ev: skim.EvMouse) void {
            self.ui.feedMouseUp(&ev);
            win.redraw();
        }
        pub fn onMouseDrag(self: *@This(), win: *skim.Window, ev: skim.EvMouse) void {
            self.ui.feedMouseDrag(&ev);
            win.redraw();
        }
        pub fn onMouseMove(self: *@This(), win: *skim.Window, ev: skim.EvMouse) void {
            self.ui.feedMouseMove(&ev);
            win.redraw();
        }
    };

    var app: OverlayApp = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "e2e-ui",
        .flags = .{ .title = false, .transparent = true },
        .frame = .{ .x = 0, .y = 0, .w = 1000, .h = 700 },
    }, &app);
    defer win.destroy();

    headless.pumpDraw(win.os_win);

    // Hollow interior of sel (350, 250) passes clicks through!
    try std.testing.expect(!headless.hitTestPoint(win.os_win, 350, 250));
    // Border strip and handles intercept
    try std.testing.expect(headless.hitTestPoint(win.os_win, 350, 150)); // top border
    try std.testing.expect(headless.hitTestPoint(win.os_win, 200, 150)); // NW handle
    try std.testing.expect(headless.hitTestPoint(win.os_win, 50, 30)); // button

    // Button click inside fires
    headless.simulateMouseDown(win.os_win, .left, 50, 30, 0, 0, 1, .{});
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(skim.CursorShape.pointer, headless.lastCursor(win.os_win));
    headless.simulateMouseUp(win.os_win, .left, 55, 32, 0, 0, 1, .{});
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), app.clicks);

    // Button press inside + release outside cancels
    headless.simulateMouseDown(win.os_win, .left, 50, 30, 0, 0, 1, .{});
    headless.pumpDraw(win.os_win);
    headless.simulateMouseUp(win.os_win, .left, 600, 600, 0, 0, 1, .{});
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), app.clicks);

    // Toggle flip
    headless.simulateMouseDown(win.os_win, .left, 140, 30, 0, 0, 1, .{});
    headless.pumpDraw(win.os_win);
    headless.simulateMouseUp(win.os_win, .left, 140, 30, 0, 0, 1, .{});
    headless.pumpDraw(win.os_win);
    try std.testing.expect(app.mic);

    // Slider drag clamping (min & max)
    headless.simulateMouseDown(win.os_win, .left, 250, 30, 0, 0, 1, .{});
    headless.pumpDraw(win.os_win);
    headless.simulateMouseDrag(win.os_win, .left, 900, 30, 0, 0, 1, .{});
    headless.pumpDraw(win.os_win);
    try std.testing.expectApproxEqAbs(@as(f32, 100.0), app.volume, 0.001);
    headless.simulateMouseDrag(win.os_win, .left, 50, 30, 0, 0, 1, .{});
    headless.pumpDraw(win.os_win);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), app.volume, 0.001);
    headless.simulateMouseUp(win.os_win, .left, 50, 30, 0, 0, 1, .{});
    headless.pumpDraw(win.os_win);

    // 8-direction resizeHandles: NW, N, NE, E, SE, S, SW, W + move
    const cases = [_]struct {
        sx: f32,
        sy: f32,
        ex: f32,
        ey: f32,
        cursor: skim.CursorShape,
        handle: skim.ui.Handle,
    }{
        .{ .sx = 200, .sy = 150, .ex = 180, .ey = 140, .cursor = .resize_nwse, .handle = .nw },
        .{ .sx = 350, .sy = 150, .ex = 350, .ey = 120, .cursor = .resize_ns, .handle = .n },
        .{ .sx = 500, .sy = 150, .ex = 520, .ey = 130, .cursor = .resize_nesw, .handle = .ne },
        .{ .sx = 500, .sy = 250, .ex = 530, .ey = 250, .cursor = .resize_ew, .handle = .e },
        .{ .sx = 500, .sy = 350, .ex = 540, .ey = 370, .cursor = .resize_nwse, .handle = .se },
        .{ .sx = 350, .sy = 350, .ex = 350, .ey = 390, .cursor = .resize_ns, .handle = .s },
        .{ .sx = 200, .sy = 350, .ex = 170, .ey = 380, .cursor = .resize_nesw, .handle = .sw },
        .{ .sx = 200, .sy = 250, .ex = 160, .ey = 250, .cursor = .resize_ew, .handle = .w },
        .{ .sx = 260, .sy = 150, .ex = 290, .ey = 170, .cursor = .move, .handle = .move },
    };

    for (cases) |c| {
        app.sel = .{ .x = 200, .y = 150, .w = 300, .h = 200 };
        headless.pumpDraw(win.os_win);
        headless.simulateMouseMove(win.os_win, c.sx, c.sy, 0, 0, .{});
        headless.pumpDraw(win.os_win);
        try std.testing.expectEqual(c.cursor, headless.lastCursor(win.os_win));

        headless.simulateMouseDown(win.os_win, .left, c.sx, c.sy, 0, 0, 1, .{});
        headless.pumpDraw(win.os_win);
        try std.testing.expectEqual(c.handle, app.last_handle);
        headless.simulateMouseDrag(win.os_win, .left, c.ex, c.ey, 0, 0, 1, .{});
        headless.pumpDraw(win.os_win);
        try std.testing.expectEqual(c.cursor, headless.lastCursor(win.os_win));
        headless.simulateMouseUp(win.os_win, .left, c.ex, c.ey, 0, 0, 1, .{});
        headless.pumpDraw(win.os_win);
    }

    // Move clamps inside bounds
    app.sel = .{ .x = 200, .y = 150, .w = 300, .h = 200 };
    headless.pumpDraw(win.os_win);
    headless.simulateMouseDown(win.os_win, .left, 260, 150, 0, 0, 1, .{});
    headless.pumpDraw(win.os_win);
    headless.simulateMouseDrag(win.os_win, .left, 2000, 2000, 0, 0, 1, .{});
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(f32, 700), app.sel.x);
    try std.testing.expectEqual(@as(f32, 500), app.sel.y);
    headless.simulateMouseUp(win.os_win, .left, 2000, 2000, 0, 0, 1, .{});
    headless.pumpDraw(win.os_win);
}

test "E2E: Timer.start + advanceTimeMs triggers partial redrawRect on toolbar" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        win: ?*skim.Window = null,
        toolbar: skim.Rect = .{ .x = 120, .y = 500, .w = 400, .h = 44 },
        ticks: u32 = 0,

        fn onTick(self: *@This()) void {
            self.ticks += 1;
            if (self.win) |w| w.redrawRect(self.toolbar);
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "timer-test",
        .frame = .{ .x = 0, .y = 0, .w = 800, .h = 600 },
    }, &st);
    defer win.destroy();
    st.win = win;

    const timer = skim.Timer.start(100, &st, State.onTick);
    defer timer.stop();

    try std.testing.expect(headless.pendingRedrawRect(win.os_win) == null);
    headless.advanceTimeMs(310);
    try std.testing.expectEqual(@as(u32, 3), st.ticks);
    try std.testing.expectEqual(st.toolbar, headless.pendingRedrawRect(win.os_win).?);
}

test "E2E: beginTextEdit / onEditCommit IME round-trip" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        committed: [64]u8 = @splat(0),
        len: usize = 0,

        pub fn onEditCommit(self: *@This(), _: *skim.Window, text: []const u8) void {
            const n = @min(text.len, self.committed.len);
            @memcpy(self.committed[0..n], text[0..n]);
            self.len = n;
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "ime-test",
        .frame = .{ .x = 0, .y = 0, .w = 400, .h = 200 },
    }, &st);
    defer win.destroy();

    const edit_rect: skim.Rect = .{ .x = 40, .y = 50, .w = 200, .h = 28 };
    win.beginTextEdit(edit_rect, "initial");
    try std.testing.expect(headless.isTextEditActive(win.os_win));
    try std.testing.expectEqual(edit_rect, headless.lastTextEditRect(win.os_win));
    try std.testing.expectEqualStrings("initial", headless.lastTextEditSeed(win.os_win));

    headless.simulateCommitTextEdit(win.os_win, "中文输入 OK");
    try std.testing.expect(!headless.isTextEditActive(win.os_win));
    try std.testing.expectEqualStrings("中文输入 OK", st.committed[0..st.len]);
}

test "E2E: Image.fromRGBA + drawImageRect + measureText" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        img: ?*skim.Image = null,
        metrics: skim.TextMetrics = .{},

        pub fn onDraw(self: *@This(), _: *skim.Window, g: *skim.DrawContext) void {
            g.font("", 20.0);
            self.metrics = g.measureText("Hello");
            if (self.img) |im| {
                g.drawImageRect(
                    im,
                    .{ .x = 0, .y = 0, .w = 8, .h = 8 },
                    .{ .x = 10, .y = 20, .w = 100, .h = 50 },
                );
            }
        }
    };

    const pixels: [16 * 16 * 4]u8 = @splat(255);
    const img = try skim.Image.fromRGBA(std.testing.allocator, 16, 16, &pixels);
    defer img.destroy();
    try std.testing.expectEqual(skim.Size{ .width = 16, .height = 16 }, img.getSize());

    var st: State = .{ .img = img };
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "image-test",
        .frame = .{ .x = 0, .y = 0, .w = 320, .h = 240 },
    }, &st);
    defer win.destroy();

    headless.pumpDraw(win.os_win);
    // Headless deterministic measureText: 5 chars * 20.0 * 0.6 = 60.0
    try std.testing.expectApproxEqAbs(@as(f32, 60.0), st.metrics.width, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 20.0), st.metrics.height, 0.001);

    const ops = headless.recordedOps(win.os_win);
    var saw_image_rect = false;
    for (ops) |op| {
        if (op.kind == .image_rect) {
            try std.testing.expectEqual(skim.Rect{ .x = 0, .y = 0, .w = 8, .h = 8 }, op.src_rect);
            try std.testing.expectEqual(skim.Rect{ .x = 10, .y = 20, .w = 100, .h = 50 }, op.rect);
            saw_image_rect = true;
        }
    }
    try std.testing.expect(saw_image_rect);
}

test "E2E: WeChat-style screenshot overlay workflow (select, cutout, icon toolbar, annotations, IME, undo)" {
    headless.reset();
    defer headless.reset();

    const Tool = enum { none, rect, arrow, text };

    const Icons = struct {
        fn rect(g: *skim.DrawContext, r: skim.Rect, col: skim.Color) void {
            g.strokeColor(col);
            g.strokeRoundRect(r.x, r.y, r.w, r.h, 2.0);
        }
        fn arrow(g: *skim.DrawContext, r: skim.Rect, col: skim.Color) void {
            g.strokeColor(col);
            g.strokeLine(r.x, r.y + r.h, r.x + r.w, r.y);
        }
        fn text(g: *skim.DrawContext, r: skim.Rect, col: skim.Color) void {
            g.strokeColor(col);
            g.strokeLine(r.x, r.y, r.x + r.w, r.y);
            g.strokeLine(r.x + r.w * 0.5, r.y, r.x + r.w * 0.5, r.y + r.h);
        }
        fn undo(g: *skim.DrawContext, r: skim.Rect, col: skim.Color) void {
            g.strokeColor(col);
            g.strokeLine(r.x, r.y + r.h * 0.5, r.x + r.w, r.y + r.h * 0.5);
        }
    };

    const Overlay = struct {
        ui: skim.ui.Context = skim.ui.Context.init(),
        ready: bool = false,
        dragging_sel: bool = false,
        sel_origin: skim.Point = .{},
        sel: skim.Rect = .{},
        tool: Tool = .none,
        ann_count: usize = 0,
        last_text: [32]u8 = @splat(0),
        last_text_len: usize = 0,
        pending_redraw: bool = false,
        tb_rects: [4]skim.Rect = .{
            .{ .x = 200, .y = 320, .w = 30, .h = 30 },
            .{ .x = 232, .y = 320, .w = 30, .h = 30 },
            .{ .x = 264, .y = 320, .w = 30, .h = 30 },
            .{ .x = 296, .y = 320, .w = 30, .h = 30 },
        },

        pub fn onDraw(self: *@This(), win: *skim.Window, g: *skim.DrawContext) void {
            self.ui.beginFrame();
            self.pending_redraw = false;

            g.fillColor(skim.Color.rgba(0, 0, 0, 0.45));
            g.fillRect(0, 0, g.getWidth(), g.getHeight());

            if (self.ready) {
                g.clearRect(self.sel.x, self.sel.y, self.sel.w, self.sel.h);
                g.save();
                g.clipRect(self.sel.x, self.sel.y, self.sel.w, self.sel.h);
                if (self.ann_count > 0) {
                    g.strokeColor(skim.Color.hex(0xFA5151));
                    g.strokeRect(self.sel.x + 12, self.sel.y + 12, 40, 30);
                }
                g.restore();
                _ = self.ui.resizeHandles(g, "sel", &self.sel, .{ .x = 0, .y = 0, .w = 800, .h = 600 }, .{ .width = 32, .height = 32 });

                if (self.ui.iconButton(g, "t_rect", self.tb_rects[0], .{ .selected = self.tool == .rect }, Icons.rect)) {
                    self.tool = if (self.tool == .rect) .none else .rect;
                    self.pending_redraw = true;
                }
                if (self.ui.iconButton(g, "t_arrow", self.tb_rects[1], .{ .selected = self.tool == .arrow }, Icons.arrow)) {
                    self.tool = if (self.tool == .arrow) .none else .arrow;
                    self.pending_redraw = true;
                }
                if (self.ui.iconButton(g, "t_text", self.tb_rects[2], .{ .selected = self.tool == .text }, Icons.text)) {
                    self.tool = if (self.tool == .text) .none else .text;
                    self.pending_redraw = true;
                }
                if (self.ui.iconButton(g, "t_undo", self.tb_rects[3], .{ .disabled = self.ann_count == 0 }, Icons.undo)) {
                    if (self.ann_count > 0) self.ann_count -= 1;
                    self.pending_redraw = true;
                }
            }
            const res = self.ui.endFrame();
            win.setCursor(if (res.cursor != .arrow) res.cursor else .crosshair);
            if (self.pending_redraw) win.redraw();
        }

        pub fn onMouseDown(self: *@This(), win: *skim.Window, ev: skim.EvMouse) void {
            self.ui.feedMouseDown(&ev);
            if (!self.ready) {
                self.dragging_sel = true;
                self.sel_origin = .{ .x = ev.x, .y = ev.y };
            } else if (self.sel.contains(ev.x, ev.y)) {
                if (self.tool == .text) {
                    win.beginTextEdit(.{ .x = ev.x, .y = ev.y, .w = 120, .h = 26 }, "");
                } else if (self.tool != .none) {
                    self.ann_count += 1;
                }
            }
            win.redraw();
        }

        pub fn onMouseDrag(self: *@This(), win: *skim.Window, ev: skim.EvMouse) void {
            self.ui.feedMouseDrag(&ev);
            if (self.dragging_sel) {
                self.sel = .{
                    .x = @min(self.sel_origin.x, ev.x),
                    .y = @min(self.sel_origin.y, ev.y),
                    .w = @abs(ev.x - self.sel_origin.x),
                    .h = @abs(ev.y - self.sel_origin.y),
                };
            }
            win.redraw();
        }

        pub fn onMouseUp(self: *@This(), win: *skim.Window, ev: skim.EvMouse) void {
            self.ui.feedMouseUp(&ev);
            if (self.dragging_sel) {
                self.dragging_sel = false;
                if (self.sel.w >= 6 and self.sel.h >= 6) self.ready = true;
            }
            win.redraw();
        }

        pub fn onEditCommit(self: *@This(), win: *skim.Window, text: []const u8) void {
            const n = @min(text.len, self.last_text.len);
            @memcpy(self.last_text[0..n], text[0..n]);
            self.last_text_len = n;
            self.ann_count += 1;
            win.redraw();
        }
    };

    var st: Overlay = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "shot-e2e",
        .frame = .{ .x = 0, .y = 0, .w = 800, .h = 600 },
        .flags = .{
            .border = false,
            .title = false,
            .resizable = false,
            .transparent = true,
            .always_on_top = true,
            .exclude_from_capture = true,
            .no_shadow = true,
        },
    }, &st);
    defer win.destroy();

    // 1. Rubber-band selection
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(skim.CursorShape.crosshair, headless.lastCursor(win.os_win));
    headless.simulateMouseDown(win.os_win, .left, 100, 100, 100, 100, 1, .{});
    headless.simulateMouseDrag(win.os_win, .left, 350, 310, 100, 100, 1, .{});
    headless.simulateMouseUp(win.os_win, .left, 350, 310, 350, 310, 1, .{});
    headless.pumpDraw(win.os_win);
    try std.testing.expect(st.ready);
    try std.testing.expectEqual(skim.Rect{ .x = 100, .y = 100, .w = 250, .h = 210 }, st.sel);

    // Confirm transparent cutout recorded
    var saw_clear = false;
    for (headless.recordedOps(win.os_win)) |op| {
        if (op.kind == .clear_rect and op.rect.x == 100 and op.rect.y == 100) saw_clear = true;
    }
    try std.testing.expect(saw_clear);

    // 2. Click rect icon button -> tool switches to .rect
    headless.simulateMouseDown(win.os_win, .left, 215, 335, 215, 335, 1, .{});
    headless.pumpDraw(win.os_win);
    headless.simulateMouseUp(win.os_win, .left, 215, 335, 215, 335, 1, .{});
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(Tool.rect, st.tool);

    // 3. Draw an annotation inside sel
    headless.simulateMouseDown(win.os_win, .left, 160, 160, 160, 160, 1, .{});
    headless.simulateMouseUp(win.os_win, .left, 220, 220, 160, 160, 1, .{});
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(usize, 1), st.ann_count);

    // 4. Click text icon button + trigger inline IME + commit UTF-8 text
    headless.simulateMouseDown(win.os_win, .left, 279, 335, 279, 335, 1, .{});
    headless.pumpDraw(win.os_win);
    headless.simulateMouseUp(win.os_win, .left, 279, 335, 279, 335, 1, .{});
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(Tool.text, st.tool);

    headless.simulateMouseDown(win.os_win, .left, 150, 150, 150, 150, 1, .{});
    try std.testing.expect(headless.isTextEditActive(win.os_win));
    headless.simulateCommitTextEdit(win.os_win, "截图标注");
    try std.testing.expectEqualStrings("截图标注", st.last_text[0..st.last_text_len]);
    try std.testing.expectEqual(@as(usize, 2), st.ann_count);

    // 5. Click undo icon button twice -> back to 0
    for (0..2) |_| {
        headless.simulateMouseDown(win.os_win, .left, 311, 335, 311, 335, 1, .{});
        headless.pumpDraw(win.os_win);
        headless.simulateMouseUp(win.os_win, .left, 311, 335, 311, 335, 1, .{});
        headless.pumpDraw(win.os_win);
    }
    try std.testing.expectEqual(@as(usize, 0), st.ann_count);

    // Disabled undo does not go negative
    headless.simulateMouseDown(win.os_win, .left, 311, 335, 311, 335, 1, .{});
    headless.pumpDraw(win.os_win);
    headless.simulateMouseUp(win.os_win, .left, 311, 335, 311, 335, 1, .{});
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(usize, 0), st.ann_count);
}

test "E2E: stroke style (lineCap, lineJoin, lineDash) and shadowRoundRect ops" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        pub fn onDraw(_: *@This(), _: *skim.Window, g: *skim.DrawContext) void {
            g.shadowRoundRect(.{ .x = 20, .y = 20, .w = 120, .h = 60 }, 8.0, 14.0, 0.0, 4.0, skim.Color.rgba(0, 0, 0, 0.25));
            g.save();
            g.lineCap(.round);
            g.lineJoin(.bevel);
            g.lineDash(&.{ 6.0, 4.0 }, 2.0);
            g.strokeRect(20, 20, 120, 60);
            g.restore();
            g.lineDash(&.{}, 0.0);
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "style-shadow-test",
        .frame = .{ .x = 0, .y = 0, .w = 320, .h = 200 },
    }, &st);
    defer win.destroy();

    headless.pumpDraw(win.os_win);
    const ops = headless.recordedOps(win.os_win);

    var saw_shadow = false;
    var saw_cap = false;
    var saw_join = false;
    var saw_dash_on = false;
    var saw_dash_off = false;
    for (ops) |op| {
        switch (op.kind) {
            .shadow_round_rect => {
                saw_shadow = true;
                try std.testing.expectApproxEqAbs(@as(f32, 8.0), op.a, 0.001);
                try std.testing.expectApproxEqAbs(@as(f32, 14.0), op.b, 0.001);
                try std.testing.expectApproxEqAbs(@as(f32, 4.0), op.d, 0.001);
            },
            .line_cap => {
                saw_cap = true;
                try std.testing.expectEqual(@backingInt(skim.LineCap.round), op.h_align);
            },
            .line_join => {
                saw_join = true;
                try std.testing.expectEqual(@backingInt(skim.LineJoin.bevel), op.h_align);
            },
            .line_dash => {
                if (op.stops_count == 2) saw_dash_on = true;
                if (op.stops_count == 0) saw_dash_off = true;
            },
            else => {},
        }
    }
    try std.testing.expect(saw_shadow);
    try std.testing.expect(saw_cap);
    try std.testing.expect(saw_join);
    try std.testing.expect(saw_dash_on);
    try std.testing.expect(saw_dash_off);
}

test "E2E: dynamic DPI change callback and physical pixel conversions" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        dpi_events: u32 = 0,
        last_scale: f32 = 1.0,
        draws: u32 = 0,

        pub fn onDraw(self: *@This(), _: *skim.Window, _: *skim.DrawContext) void {
            self.draws += 1;
        }

        pub fn onDpiChange(self: *@This(), _: *skim.Window, scale: f32) void {
            self.dpi_events += 1;
            self.last_scale = scale;
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "dpi-test",
        .frame = .{ .x = 0, .y = 0, .w = 400, .h = 300 },
    }, &st);
    defer win.destroy();

    headless.setWindowDpiScale(win.os_win, 1.0);
    try std.testing.expectEqual(@as(f32, 1.0), win.dpiScale());
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), st.draws);

    // Same scale does not emit redundant callback
    headless.simulateDpiChange(win.os_win, 1.0);
    try std.testing.expectEqual(@as(u32, 0), st.dpi_events);

    // Move to 1.5x monitor -> fires onDpiChange and schedules full redraw
    headless.simulateDpiChange(win.os_win, 1.5);
    try std.testing.expectEqual(@as(u32, 1), st.dpi_events);
    try std.testing.expectEqual(@as(f32, 1.5), st.last_scale);
    try std.testing.expectEqual(@as(f32, 1.5), win.dpiScale());
    try std.testing.expect(headless.pendingRedrawRect(win.os_win) != null);
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 2), st.draws);

    // Exact vs even physical pixel conversions
    const sel: skim.Rect = .{ .x = 10, .y = 20, .w = 101, .h = 51 };
    try std.testing.expectEqual(skim.Rect{ .x = 15, .y = 30, .w = 152, .h = 77 }, sel.toPhysical(1.5));
    try std.testing.expectEqual(skim.Rect{ .x = 14, .y = 30, .w = 150, .h = 76 }, sel.toPhysicalEven(1.5));
    try std.testing.expectEqual(sel, sel.toPhysical(2.0).fromPhysical(2.0));
}

test "E2E: offscreen Surface supports HiDPI draw, image blit, and RGBA readback" {
    headless.reset();
    defer headless.reset();

    const surf = try skim.Surface.create(std.testing.allocator, 100, 60, 2.0);
    defer surf.destroy();
    const psize = surf.physicalSize();
    try std.testing.expectEqual(@as(u32, 200), psize.width);
    try std.testing.expectEqual(@as(u32, 120), psize.height);

    // 2x2 red/green/blue/white image
    const src_rgba = [_]u8{
        255, 0, 0,   255, 0,   255, 0,   255,
        0,   0, 255, 255, 255, 255, 255, 255,
    };
    const img = try skim.Image.fromRGBA(std.testing.allocator, 2, 2, &src_rgba);
    defer img.destroy();

    const g = surf.beginDraw() orelse return error.BeginDrawFailed;
    g.drawImageRect(img, .{ .x = 0, .y = 0, .w = 2, .h = 2 }, .{ .x = 0, .y = 0, .w = 100, .h = 60 });
    g.fillColor(skim.Color.rgba(1.0, 0.5, 0.0, 1.0));
    g.fillRect(40, 20, 20, 20);
    g.strokeColor(skim.Color.hex(0x07C160));
    g.lineWidth(3.0);
    g.strokeRect(10, 10, 80, 40);
    surf.endDraw();

    const rgba = try surf.readRGBAAlloc(std.testing.allocator);
    defer std.testing.allocator.free(rgba);
    try std.testing.expectEqual(@as(usize, 200 * 120 * 4), rgba.len);

    // Top-left quadrant comes from red pixel (0,0)
    try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255 }, rgba[0..4]);
    // Center (logical 50,30 -> physical 100,60) covered by orange fillRect
    const mid = (60 * 200 + 100) * 4;
    try std.testing.expectEqual(@as(u8, 255), rgba[mid + 0]);
    try std.testing.expectEqual(@as(u8, 128), rgba[mid + 1]);
    try std.testing.expectEqual(@as(u8, 0), rgba[mid + 2]);
    try std.testing.expectEqual(@as(u8, 255), rgba[mid + 3]);

    var saw_stroke = false;
    for (headless.surfaceRecordedOps(surf.os_surface)) |op| {
        if (op.kind == .stroke_rect) saw_stroke = true;
    }
    try std.testing.expect(saw_stroke);
}

test "E2E: max_draw_ops is 1024 and records > 256 ops without truncation" {
    headless.reset();
    defer headless.reset();

    try std.testing.expectEqual(@as(usize, 1024), headless.max_draw_ops);

    const State = struct {
        pub fn onDraw(_: *@This(), _: *skim.Window, g: *skim.DrawContext) void {
            for (0..400) |i| {
                const x: f32 = @floatFromInt(i);
                g.fillRect(x, 0, 1, 1);
            }
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "ops-cap-test",
        .frame = .{ .x = 0, .y = 0, .w = 400, .h = 100 },
    }, &st);
    defer win.destroy();

    headless.pumpDraw(win.os_win);
    const ops = headless.recordedOps(win.os_win);
    try std.testing.expectEqual(@as(usize, 400), ops.len);
    try std.testing.expectApproxEqAbs(@as(f32, 399.0), ops[399].rect.x, 0.001);
}

test "E2E: simulateClose mirrors real accessory vs non-accessory quit lifecycle" {
    headless.reset();
    defer headless.reset();

    const Empty = struct {};
    var e: Empty = .{};

    // Non-accessory: closing 1 of 2 visible windows does NOT quit; closing the last one quits.
    skim.App.init(.{ .accessory = false });
    const w1 = try skim.Window.create(std.testing.allocator, .{ .title = "w1", .width = 100, .height = 100 }, &e);
    defer w1.destroy();
    const w2 = try skim.Window.create(std.testing.allocator, .{ .title = "w2", .width = 100, .height = 100 }, &e);
    defer w2.destroy();
    w1.show();
    w2.show();

    try std.testing.expect(headless.simulateClose(w1.os_win));
    try std.testing.expect(!headless.isVisible(w1.os_win));
    try std.testing.expect(!headless.wasAppQuit());

    try std.testing.expect(headless.simulateClose(w2.os_win));
    try std.testing.expect(!headless.isVisible(w2.os_win));
    try std.testing.expect(headless.wasAppQuit());

    // Accessory: closing the last visible window does NOT quit.
    headless.reset();
    skim.App.init(.{ .accessory = true });
    const w3 = try skim.Window.create(std.testing.allocator, .{ .title = "w3", .width = 100, .height = 100 }, &e);
    defer w3.destroy();
    w3.show();

    try std.testing.expect(headless.simulateClose(w3.os_win));
    try std.testing.expect(!headless.isVisible(w3.os_win));
    try std.testing.expect(!headless.wasAppQuit());
}

test "E2E: window setOpacity, setIcon, focus, and App.isDarkMode" {
    headless.reset();
    defer headless.reset();

    const FocusState = struct {
        events: u32 = 0,
        last_focus: bool = false,

        pub fn onFocus(self: *@This(), _: *skim.Window, has_focus: bool) void {
            self.events += 1;
            self.last_focus = has_focus;
        }
    };

    var st_a: FocusState = .{};
    var st_b: FocusState = .{};

    const win_a = try skim.Window.create(std.testing.allocator, .{ .title = "a", .width = 120, .height = 80 }, &st_a);
    defer win_a.destroy();
    const win_b = try skim.Window.create(std.testing.allocator, .{ .title = "b", .width = 120, .height = 80 }, &st_b);
    defer win_b.destroy();

    // Opacity clamping
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), headless.lastOpacity(win_a.os_win), 0.001);
    win_a.setOpacity(0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), headless.lastOpacity(win_a.os_win), 0.001);
    win_a.setOpacity(-2.0);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), headless.lastOpacity(win_a.os_win), 0.001);
    win_a.setOpacity(5.0);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), headless.lastOpacity(win_a.os_win), 0.001);
    win_a.setOpacity(0.25);
    win_a.setOpacity(std.math.nan(f32));
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), headless.lastOpacity(win_a.os_win), 0.001);

    // Icon valid & undersized no-op
    const icon_rgba: [4 * 4 * 4]u8 = @splat(255);
    win_a.setIcon(&icon_rgba, 4, 4);
    try std.testing.expectEqual(@as(u32, 4), headless.lastIconSize(win_a.os_win).w);
    try std.testing.expectEqual(@as(u32, 4), headless.lastIconSize(win_a.os_win).h);
    win_a.setIcon(icon_rgba[0..8], 4, 4);
    try std.testing.expectEqual(@as(u32, 4), headless.lastIconSize(win_a.os_win).w);
    try std.testing.expectEqual(@as(u32, 4), headless.lastIconSize(win_a.os_win).h);

    // Focus switching fires onFocus(false) on previous and onFocus(true) on target
    win_a.focus();
    try std.testing.expect(headless.isFocused(win_a.os_win));
    try std.testing.expect(!headless.isFocused(win_b.os_win));
    try std.testing.expectEqual(@as(u32, 1), st_a.events);
    try std.testing.expect(st_a.last_focus);

    win_b.focus();
    try std.testing.expect(!headless.isFocused(win_a.os_win));
    try std.testing.expect(headless.isFocused(win_b.os_win));
    try std.testing.expectEqual(@as(u32, 2), st_a.events);
    try std.testing.expect(!st_a.last_focus);
    try std.testing.expectEqual(@as(u32, 1), st_b.events);
    try std.testing.expect(st_b.last_focus);

    // simulateFocus stays in sync with isFocused
    headless.simulateFocus(win_b.os_win, false);
    try std.testing.expect(!headless.isFocused(win_b.os_win));
    try std.testing.expectEqual(@as(u32, 2), st_b.events);
    try std.testing.expect(!st_b.last_focus);
    win_b.focus();
    try std.testing.expect(headless.isFocused(win_b.os_win));
    try std.testing.expectEqual(@as(u32, 3), st_b.events);
    try std.testing.expect(st_b.last_focus);

    // Dark mode
    try std.testing.expect(!skim.App.isDarkMode());
    headless.setDarkMode(true);
    try std.testing.expect(skim.App.isDarkMode());
}

test "E2E: imageFilter, clipRoundRect, and fontStyled ops and save/restore" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        pub fn onDraw(_: *@This(), _: *skim.Window, g: *skim.DrawContext) void {
            g.save();
            g.imageFilter(.nearest);
            g.clipRoundRect(10, 12, 80, 60, 8);
            g.fontStyled("sans-serif", 18.0, .{ .bold = true, .italic = true });
            g.restore();
            g.font("sans-serif", 14.0);
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "draw-ext-test",
        .frame = .{ .x = 0, .y = 0, .w = 200, .h = 150 },
    }, &st);
    defer win.destroy();

    headless.pumpDraw(win.os_win);
    const ops = headless.recordedOps(win.os_win);
    var saw_filter = false;
    var saw_clip_rr = false;
    var saw_font_styled = false;
    var saw_font_reset = false;
    for (ops) |op| {
        switch (op.kind) {
            .image_filter => {
                saw_filter = true;
                try std.testing.expectEqual(@backingInt(skim.ImageFilter.nearest), op.image_filter);
            },
            .clip_round_rect => {
                saw_clip_rr = true;
                try std.testing.expectEqual(skim.Rect{ .x = 10, .y = 12, .w = 80, .h = 60 }, op.rect);
                try std.testing.expectApproxEqAbs(@as(f32, 8.0), op.a, 0.001);
            },
            .font => {
                if (op.font_style == @backingInt(skim.FontStyle{ .bold = true, .italic = true })) {
                    saw_font_styled = true;
                } else if (op.font_style == 0 and op.a == 14.0) {
                    saw_font_reset = true;
                }
            },
            else => {},
        }
    }
    try std.testing.expect(saw_filter);
    try std.testing.expect(saw_clip_rr);
    try std.testing.expect(saw_font_styled);
    try std.testing.expect(saw_font_reset);
}

test "E2E: headless Surface save/translate/restore restores transform accurately" {
    headless.reset();
    defer headless.reset();

    const surf = try skim.Surface.create(std.testing.allocator, 60, 40, 1.0);
    defer surf.destroy();

    const g = surf.beginDraw() orelse return error.BeginDrawFailed;
    g.save();
    g.translate(20, 15);
    g.fillColor(skim.Color.hex(0x00FF00));
    g.fillRect(0, 0, 10, 10); // lands at (20..30, 15..25)
    g.restore();

    // After restore, translation must be back to (0, 0)
    g.fillColor(skim.Color.hex(0xFF0000));
    g.fillRect(2, 2, 6, 6); // lands at (2..8, 2..8), NOT (22..28, 17..23)
    surf.endDraw();

    const rgba = try surf.readRGBAAlloc(std.testing.allocator);
    defer std.testing.allocator.free(rgba);

    // (24, 19) is green
    const p_green = (19 * 60 + 24) * 4;
    try std.testing.expectEqualSlices(u8, &.{ 0, 255, 0, 255 }, rgba[p_green .. p_green + 4]);

    // (4, 4) is red (proves restore reset tx/ty to 0)
    const p_red = (4 * 60 + 4) * 4;
    try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255 }, rgba[p_red .. p_red + 4]);
}

test "E2E: keyboard focus ring, Tab/Shift+Tab wrap, key bursts ([Tab,Tab], [Tab,Space], [Right,Right]), Escape, and stale focus" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        ui: skim.ui.Context = skim.ui.Context.initWithTheme(skim.ui.Theme.light()),
        btn_clicks: u32 = 0,
        checked: bool = false,
        seg_idx: usize = 0,
        slider_val: f32 = 50.0,
        show_checkbox: bool = true,
        last_res: skim.ui.FrameResult = .{ .cursor = .arrow, .hit_regions = &.{}, .needs_redraw = false },

        pub fn onDraw(self: *@This(), win: *skim.Window, g: *skim.DrawContext) void {
            self.ui.beginFrame();
            if (self.ui.buttonAreaWith("btn_a", .{ .x = 10, .y = 10, .w = 80, .h = 30 }, .{}).clicked) {
                self.btn_clicks += 1;
            }
            if (self.show_checkbox) {
                _ = self.ui.checkboxArea("cb_b", .{ .x = 100, .y = 10, .w = 100, .h = 30 }, &self.checked, .{});
            }
            const seg_rects = [_]skim.Rect{
                .{ .x = 10, .y = 50, .w = 60, .h = 28 },
                .{ .x = 70, .y = 50, .w = 60, .h = 28 },
                .{ .x = 130, .y = 50, .w = 60, .h = 28 },
                .{ .x = 190, .y = 50, .w = 60, .h = 28 },
            };
            _ = self.ui.segmentedArea("seg_c", &seg_rects, &self.seg_idx, .{});
            _ = self.ui.sliderArea("sld_d", .{ .x = 10, .y = 90, .w = 120, .h = 24 }, 18, 104, &self.slider_val, 0, 100, .{ .step = 10 });
            _ = g;
            self.last_res = self.ui.endFrameAndSync(win, .{ .apply_hit_regions = false });
        }

        pub fn onKeyDown(self: *@This(), win: *skim.Window, ev: skim.EvKey) void {
            self.ui.feedKeyDown(&ev);
            win.redraw();
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "focus-e2e",
        .frame = .{ .x = 0, .y = 0, .w = 320, .h = 160 },
    }, &st);
    defer win.destroy();

    // Baseline idle frame
    headless.pumpDraw(win.os_win);
    try std.testing.expect(!st.ui.hasAnyFocus());
    try std.testing.expect(!st.last_res.needs_redraw);

    // Burst [Tab, Space] -> Frame 1 moves focus to btn_a and keeps Space; Frame 2 activates btn_a
    headless.simulateKeyDown(win.os_win, .tab, .{}, "");
    headless.simulateKeyDown(win.os_win, .space, .{}, "");
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(st.ui.id("btn_a"), st.ui.focus_id);
    try std.testing.expectEqual(@as(u32, 0), st.btn_clicks);
    try std.testing.expect(st.last_res.needs_redraw);

    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), st.btn_clicks);
    headless.pumpDraw(win.os_win);
    try std.testing.expect(!st.last_res.needs_redraw);

    // Burst [Tab, Tab] -> jumps from btn_a across cb_b to seg_c in one frame
    headless.simulateKeyDown(win.os_win, .tab, .{}, "");
    headless.simulateKeyDown(win.os_win, .tab, .{}, "");
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(st.ui.id("seg_c"), st.ui.focus_id);

    // Burst [Right, Right] -> advances seg_c twice in one frame (0 -> 2)
    headless.simulateKeyDown(win.os_win, .right, .{}, "");
    headless.simulateKeyDown(win.os_win, .right, .{}, "");
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(usize, 2), st.seg_idx);

    // Tab -> sld_d, then Right steps +10, Home -> 0, End -> 100
    headless.simulateKeyDown(win.os_win, .tab, .{}, "");
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(st.ui.id("sld_d"), st.ui.focus_id);
    headless.simulateKeyDown(win.os_win, .right, .{}, "");
    headless.pumpDraw(win.os_win);
    try std.testing.expectApproxEqAbs(@as(f32, 60.0), st.slider_val, 0.01);
    headless.simulateKeyDown(win.os_win, .end, .{}, "");
    headless.pumpDraw(win.os_win);
    try std.testing.expectApproxEqAbs(@as(f32, 100.0), st.slider_val, 0.01);

    // Tab wraps around from last (sld_d) back to first (btn_a), Shift+Tab wraps back to sld_d
    headless.simulateKeyDown(win.os_win, .tab, .{}, "");
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(st.ui.id("btn_a"), st.ui.focus_id);
    headless.simulateKeyDown(win.os_win, .tab, .{ .shift = true }, "");
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(st.ui.id("sld_d"), st.ui.focus_id);

    // Focus cb_b, then hide cb_b -> stale focus auto-clears
    headless.simulateKeyDown(win.os_win, .tab, .{}, "");
    headless.simulateKeyDown(win.os_win, .tab, .{}, "");
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(st.ui.id("cb_b"), st.ui.focus_id);
    headless.simulateKeyDown(win.os_win, .space, .{}, "");
    headless.pumpDraw(win.os_win);
    try std.testing.expect(st.checked);

    st.show_checkbox = false;
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 0), st.ui.focus_id);
    try std.testing.expect(st.last_res.needs_redraw);

    // Escape clears focus
    headless.simulateKeyDown(win.os_win, .tab, .{}, "");
    headless.pumpDraw(win.os_win);
    try std.testing.expect(st.ui.hasAnyFocus());
    headless.simulateKeyDown(win.os_win, .escape, .{}, "");
    headless.pumpDraw(win.os_win);
    try std.testing.expect(!st.ui.hasAnyFocus());
}

test "E2E: segmentedControl disabled segment skip, end clamping, and mouse click" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        ui: skim.ui.Context = skim.ui.Context.initWithTheme(skim.ui.Theme.light()),
        sel: usize = 0,
        changes: u32 = 0,

        pub fn onDraw(self: *@This(), _: *skim.Window, g: *skim.DrawContext) void {
            self.ui.beginFrame();
            const items = [_]skim.ui.SegmentItem{
                .{ .label = "A" },
                .{ .label = "B", .disabled = true },
                .{ .label = "C" },
            };
            if (self.ui.segmentedControl(g, "seg", .{ .x = 10, .y = 10, .w = 240, .h = 32 }, &items, &self.sel, .{ .equal_width = true })) {
                self.changes += 1;
            }
            _ = self.ui.endFrame();
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "seg-e2e",
        .frame = .{ .x = 0, .y = 0, .w = 300, .h = 100 },
    }, &st);
    defer win.destroy();

    headless.pumpDraw(win.os_win);
    // Focus via Tab, then Right skips disabled index 1 -> lands on index 2
    st.ui.feedKeyDown(&.{ .key = .tab });
    headless.pumpDraw(win.os_win);
    st.ui.feedKeyDown(&.{ .key = .right });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(usize, 2), st.sel);
    try std.testing.expectEqual(@as(u32, 1), st.changes);

    // Another Right clamps at end (stays 2)
    st.ui.feedKeyDown(&.{ .key = .right });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(usize, 2), st.sel);

    // Clicking disabled middle segment (x=130, y=26) is ignored
    st.ui.feedMouseDown(&.{ .button = .left, .x = 130, .y = 26 });
    headless.pumpDraw(win.os_win);
    st.ui.feedMouseUp(&.{ .button = .left, .x = 130, .y = 26 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(usize, 2), st.sel);

    // Clicking first segment (x=40, y=26) selects 0
    st.ui.feedMouseDown(&.{ .button = .left, .x = 40, .y = 26 });
    headless.pumpDraw(win.os_win);
    st.ui.feedMouseUp(&.{ .button = .left, .x = 40, .y = 26 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(usize, 0), st.sel);
}

test "E2E: beginScroll/endScroll wheel, thumb drag outside viewport, clipped existing widgets, and nested innermost-wins" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        ui: skim.ui.Context = skim.ui.Context.initWithTheme(skim.ui.Theme.light()),
        outer_scroll: skim.ui.ScrollState = .{},
        inner_scroll: skim.ui.ScrollState = .{},
        last_outer: skim.ui.ScrollInteraction = undefined,
        last_inner: skim.ui.ScrollInteraction = undefined,
        btn0_clicks: u32 = 0,
        btn_offscreen_clicks: u32 = 0,
        toggle_val: bool = false,
        slider_val: f32 = 0.0,
        last_res: skim.ui.FrameResult = .{ .cursor = .arrow, .hit_regions = &.{}, .needs_redraw = false },

        pub fn onDraw(self: *@This(), win: *skim.Window, g: *skim.DrawContext) void {
            self.ui.beginFrame();

            // Outer scroll viewport at (20, 20, 260, 120), content height = 400
            const vp: skim.Rect = .{ .x = 20, .y = 20, .w = 260, .h = 120 };
            const outer = self.ui.beginScroll(g, "outer", vp, 400, &self.outer_scroll, .{
                .wheel_scale = 20.0,
                .corner_radius = 8.0,
            });
            self.last_outer = outer.interaction;

            // Existing widgets inside scrolled viewport (content-local coords):
            if (self.ui.button(g, "btn0", .{ .x = 10, .y = 10, .w = 100, .h = 30 }, "Top")) {
                self.btn0_clicks += 1;
            }
            _ = self.ui.toggle(g, "tog0", .{ .x = 120, .y = 10, .w = 80, .h = 30 }, "Tog", &self.toggle_val);
            _ = self.ui.slider(g, "sld0", .{ .x = 10, .y = 50, .w = 120, .h = 24 }, &self.slider_val, 0.0, 100.0);

            // Nested inner scroll viewport at content-local (10, 80, 180, 50), content = 200
            const inner_vp: skim.Rect = .{ .x = 10, .y = 80, .w = 180, .h = 50 };
            const inner = self.ui.beginScroll(g, "inner", inner_vp, 200, &self.inner_scroll, .{ .wheel_scale = 10.0 });
            self.last_inner = inner.interaction;
            self.ui.endScroll(g, inner);

            // Button far down at content-local y=200 (off-screen when offset_y == 0)
            if (self.ui.button(g, "btn_far", .{ .x = 10, .y = 200, .w = 100, .h = 30 }, "Far")) {
                self.btn_offscreen_clicks += 1;
            }

            self.ui.endScroll(g, outer);
            self.last_res = self.ui.endFrameAndSync(win, .{ .apply_hit_regions = true });
        }

        pub fn onScroll(self: *@This(), win: *skim.Window, ev: skim.EvScroll) void {
            self.ui.feedScroll(&ev);
            win.redraw();
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "scroll-e2e",
        .frame = .{ .x = 0, .y = 0, .w = 320, .h = 260 },
    }, &st);
    defer win.destroy();

    // Initial draw: verify recorded save/clip_round_rect/translate/restore sequence
    headless.pumpDraw(win.os_win);
    var saw_clip_rr = false;
    var saw_translate = false;
    var saw_restore = false;
    for (headless.recordedOps(win.os_win)) |op| {
        if (op.kind == .clip_round_rect) saw_clip_rr = true;
        if (op.kind == .translate and op.a == 20 and op.b == 20) saw_translate = true;
        if (op.kind == .restore) saw_restore = true;
    }
    try std.testing.expect(saw_clip_rr);
    try std.testing.expect(saw_translate);
    try std.testing.expect(saw_restore);

    // Off-screen btn_far at y=200 (window y=220) is clipped out -> clicking (40, 235) MUST NOT fire
    st.ui.feedMouseDown(&.{ .button = .left, .x = 40, .y = 235 });
    headless.pumpDraw(win.os_win);
    st.ui.feedMouseUp(&.{ .button = .left, .x = 40, .y = 235 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 0), st.btn_offscreen_clicks);

    // Click btn0 at content (10..110, 10..40) -> window (30..130, 30..60)
    st.ui.feedMouseDown(&.{ .button = .left, .x = 50, .y = 40 });
    headless.pumpDraw(win.os_win);
    st.ui.feedMouseUp(&.{ .button = .left, .x = 50, .y = 40 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), st.btn0_clicks);

    // Wheel scroll down (dy = -2.0 -> offset_y += 40) while hovering outer viewport (not inner)
    st.ui.feedMouseMove(&.{ .button = .none, .x = 50, .y = 40 });
    headless.pumpDraw(win.os_win);
    headless.simulateScroll(win.os_win, 0, -2.0);
    headless.pumpDraw(win.os_win);
    try std.testing.expectApproxEqAbs(@as(f32, 40.0), st.outer_scroll.offset_y, 0.01);
    try std.testing.expect(st.last_res.needs_redraw);
    // Scheduled follow-up redraw renders at the new offset (clearing btn0's hover/focus as it scrolls out)
    headless.pumpDraw(win.os_win);
    try std.testing.expect(st.last_outer.offset_changed);
    try std.testing.expectEqual(@as(u32, 0), st.ui.focus_id);
    // Next frame settles cleanly at 0% idle CPU
    headless.pumpDraw(win.os_win);
    try std.testing.expect(!st.last_res.needs_redraw);

    // After scrolling offset_y = 40, btn0 (content y=10..40) is now at window y=-10..20 (fully above viewport y=20)
    // Clicking at (50, 15) MUST NOT hit btn0; toggle at content y=10..40 is also scrolled out.
    st.ui.feedMouseDown(&.{ .button = .left, .x = 50, .y = 15 });
    headless.pumpDraw(win.os_win);
    st.ui.feedMouseUp(&.{ .button = .left, .x = 50, .y = 15 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), st.btn0_clicks);

    // Existing slider at content (10..130, 50..74) is now at window (30..150, 30..54): drag it to max!
    st.ui.feedMouseDown(&.{ .button = .left, .x = 80, .y = 42 });
    headless.pumpDraw(win.os_win);
    st.ui.feedMouseDrag(&.{ .button = .left, .x = 200, .y = 42 });
    headless.pumpDraw(win.os_win);
    st.ui.feedMouseUp(&.{ .button = .left, .x = 200, .y = 42 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectApproxEqAbs(@as(f32, 100.0), st.slider_val, 0.01);

    // Nested innermost-wins: hover inner viewport at window (30..210, 60..110), then scroll down -> inner moves, outer stays 40
    st.ui.feedMouseMove(&.{ .button = .none, .x = 60, .y = 80 });
    headless.pumpDraw(win.os_win);
    headless.simulateScroll(win.os_win, 0, -3.0);
    headless.pumpDraw(win.os_win);
    try std.testing.expectApproxEqAbs(@as(f32, 30.0), st.inner_scroll.offset_y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 40.0), st.outer_scroll.offset_y, 0.01);

    // Scrollbar thumb drag on outer scrollbar continues even when mouse leaves viewport horizontally!
    const thumb = st.last_outer.thumb_rect;
    st.ui.feedMouseDown(&.{ .button = .left, .x = thumb.x + 2, .y = thumb.y + 4 });
    headless.pumpDraw(win.os_win);
    try std.testing.expect(st.last_outer.thumb_active);
    st.ui.feedMouseDrag(&.{ .button = .left, .x = 310, .y = thumb.y + 200 }); // outside viewport
    headless.pumpDraw(win.os_win);
    try std.testing.expectApproxEqAbs(@as(f32, 280.0), st.outer_scroll.offset_y, 0.01); // clamped to 400 - 120
    st.ui.feedMouseUp(&.{ .button = .left, .x = 310, .y = thumb.y + 200 });
    headless.pumpDraw(win.os_win);

    // Now btn_far (content y=200..230) is visible at window y = 20 - 280 + 200 = -60 (Wait: scroll back to offset 140 -> y = 80..110!)
    st.outer_scroll.offset_y = 140;
    headless.pumpDraw(win.os_win);
    st.ui.feedMouseDown(&.{ .button = .left, .x = 60, .y = 95 });
    headless.pumpDraw(win.os_win);
    st.ui.feedMouseUp(&.{ .button = .left, .x = 60, .y = 95 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), st.btn_offscreen_clicks);
}

test "E2E: textTruncated UTF-8 multibyte boundary, narrow no-op, and >255 byte input" {
    headless.reset();
    defer headless.reset();

    // Headless measureText width = codepoint_count * font_size * 0.6.
    // With font_size = 10.0, each codepoint is 6.0px wide.
    const State = struct {
        ui: skim.ui.Context = skim.ui.Context.init(),

        pub fn onDraw(self: *@This(), _: *skim.Window, g: *skim.DrawContext) void {
            // 1. Fits verbatim (4 chars = 24px <= 40px)
            self.ui.textTruncated(g, "Test", .{ .x = 0, .y = 0, .w = 40, .h = 20 }, .{ .font_size = 10.0 });
            // 2. UTF-8 multibyte ("你好世界测试" = 6 codepoints = 36px; rect w=24 -> 3 chars + "…" = 4 cp = 24px)
            self.ui.textTruncated(g, "你好世界测试", .{ .x = 0, .y = 20, .w = 24, .h = 20 }, .{ .font_size = 10.0 });
            // 3. Narrower than ellipsis ("…" = 6px > 4px) -> draws nothing
            self.ui.textTruncated(g, "Hello", .{ .x = 0, .y = 40, .w = 4, .h = 20 }, .{ .font_size = 10.0 });
            // 4. Input > 255 bytes -> safely truncated with ellipsis
            const long_str: [:0]const u8 =
                "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" ++
                "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" ++
                "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc" ++
                "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd" ++
                "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee";
            self.ui.textTruncated(g, long_str, .{ .x = 0, .y = 60, .w = 3000, .h = 20 }, .{ .font_size = 10.0 });
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "trunc-e2e",
        .frame = .{ .x = 0, .y = 0, .w = 400, .h = 120 },
    }, &st);
    defer win.destroy();

    headless.pumpDraw(win.os_win);
    var texts: [8][]const u8 = undefined;
    var t_len: usize = 0;
    for (headless.recordedOps(win.os_win)) |*op| {
        if (op.kind == .text and t_len < texts.len) {
            texts[t_len] = op.textSlice();
            t_len += 1;
        }
    }

    // 3 text draws expected (case 3 draws nothing)
    try std.testing.expectEqual(@as(usize, 3), t_len);
    try std.testing.expectEqualStrings("Test", texts[0]);
    try std.testing.expectEqualStrings("你好世\xe2\x80\xa6", texts[1]);
    try std.testing.expect(std.unicode.utf8ValidateSlice(texts[1]));
    try std.testing.expect(texts[2].len == 255);
    try std.testing.expect(std.mem.endsWith(u8, texts[2], "\xe2\x80\xa6"));
}

test "E2E: desktop widgets (card, badge, buttonStyled, checkbox, segmentedControl) render and settle at 0% idle CPU" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        ui: skim.ui.Context = skim.ui.Context.initWithTheme(skim.ui.Theme.light()),
        mode: usize = 0,
        copied: u32 = 0,
        auto_start: bool = true,
        last_res: skim.ui.FrameResult = .{ .cursor = .arrow, .hit_regions = &.{}, .needs_redraw = false },

        fn noopIcon(g: *skim.DrawContext, r: skim.Rect, col: skim.Color) void {
            g.strokeColor(col);
            g.strokeRect(r.x, r.y, r.w, r.h);
        }

        pub fn onDraw(self: *@This(), win: *skim.Window, g: *skim.DrawContext) void {
            self.ui.beginFrame();
            const seg_items = [_]skim.ui.SegmentItem{
                .{ .label = "Tailscale", .dot_color = self.ui.theme.success },
                .{ .label = "LAN / VPN", .dot_color = self.ui.theme.success },
            };
            const seg_sz = self.ui.measureSegmented(g, &seg_items, .{});
            const badge_sz = self.ui.measureBadge(g, "Ready", .{ .dot_color = self.ui.theme.success });
            const bar = skim.layout.threeSlotBar(.{ .x = 0, .y = 0, .w = 460, .h = 40 }, .{
                .center_w = seg_sz.width,
                .right_w = badge_sz.width,
            });
            _ = self.ui.segmentedControl(g, "mode", bar.center, &seg_items, &self.mode, .{});
            self.ui.badge(g, bar.right, "Ready", .{ .dot_color = self.ui.theme.success });

            const card_r: skim.Rect = .{ .x = 16, .y = 50, .w = 428, .h = 120 };
            self.ui.card(g, card_r, .{});
            if (self.ui.buttonStyled(g, "copy", .{ .x = 32, .y = 110, .w = 130, .h = 36 }, "Copy Link", .{
                .variant = .primary,
                .shadow = true,
                .leading_icon = noopIcon,
            })) {
                self.copied += 1;
            }
            self.ui.divider(g, .{ .x = 0, .y = 190, .w = 460, .h = 1 });
            const cb_sz = self.ui.measureCheckbox(g, "Launch at login", .{});
            _ = self.ui.checkbox(g, "launch", .{ .x = 300, .y = 200, .w = cb_sz.width, .h = 26 }, "Launch at login", &self.auto_start, .{});

            self.last_res = self.ui.endFrameAndSync(win, .{ .apply_hit_regions = false });
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "desktop-e2e",
        .frame = .{ .x = 0, .y = 0, .w = 460, .h = 240 },
    }, &st);
    defer win.destroy();

    // Frame 1 settles with zero pending redraw
    headless.pumpDraw(win.os_win);
    try std.testing.expect(!st.last_res.needs_redraw);
    try std.testing.expect(headless.pendingRedrawRect(win.os_win) == null);

    // Click Copy Link
    st.ui.feedMouseDown(&.{ .button = .left, .x = 80, .y = 128 });
    headless.pumpDraw(win.os_win);
    st.ui.feedMouseUp(&.{ .button = .left, .x = 80, .y = 128 });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 1), st.copied);
    try std.testing.expect(st.last_res.needs_redraw);

    // Follow-up frame settles immediately (0% idle CPU)
    headless.pumpDraw(win.os_win);
    try std.testing.expect(!st.last_res.needs_redraw);
    try std.testing.expect(headless.pendingRedrawRect(win.os_win) == null);

    // Toggle checkbox via click
    st.ui.feedMouseDown(&.{ .button = .left, .x = 310, .y = 212 });
    headless.pumpDraw(win.os_win);
    st.ui.feedMouseUp(&.{ .button = .left, .x = 310, .y = 212 });
    headless.pumpDraw(win.os_win);
    try std.testing.expect(!st.auto_start);
}

test "E2E: nested scroll first-frame innermost-wins and clamp-boundary hand-off to outer" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        ui: skim.ui.Context = skim.ui.Context.init(),
        outer: skim.ui.ScrollState = .{},
        inner: skim.ui.ScrollState = .{},

        pub fn onDraw(self: *@This(), win: *skim.Window, g: *skim.DrawContext) void {
            self.ui.beginFrame();
            // Outer viewport (0, 0, 300, 120), content = 400 (max_off = 280)
            const s_out = self.ui.beginScroll(g, "outer", .{ .x = 0, .y = 0, .w = 300, .h = 120 }, 400, &self.outer, .{ .wheel_scale = 20.0 });
            // Inner viewport at content-local (10, 10, 200, 80), content = 230 (max_off = 150)
            const s_in = self.ui.beginScroll(g, "inner", .{ .x = 10, .y = 10, .w = 200, .h = 80 }, 230, &self.inner, .{ .wheel_scale = 10.0 });
            self.ui.endScroll(g, s_in);
            self.ui.endScroll(g, s_out);
            _ = self.ui.endFrameAndSync(win, .{ .apply_hit_regions = false });
        }

        pub fn onScroll(self: *@This(), win: *skim.Window, ev: skim.EvScroll) void {
            self.ui.feedScroll(&ev);
            win.redraw();
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "nested-scroll-handoff",
        .frame = .{ .x = 0, .y = 0, .w = 300, .h = 140 },
    }, &st);
    defer win.destroy();

    // Case 1: First-frame move directly onto inner + scroll in the SAME frame (no prior hover redraw)
    st.ui.feedMouseMove(&.{ .button = .none, .x = 50, .y = 40 });
    headless.simulateScroll(win.os_win, 0, -3.0);
    headless.pumpDraw(win.os_win);
    try std.testing.expectApproxEqAbs(@as(f32, 30.0), st.inner.offset_y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), st.outer.offset_y, 0.01);

    // Case 2: Inner at bottom clamp boundary (150), wheel down -> outer takes over seamlessly on same frame
    st.inner.offset_y = 150.0;
    headless.pumpDraw(win.os_win);
    headless.simulateScroll(win.os_win, 0, -1.5);
    headless.pumpDraw(win.os_win);
    try std.testing.expectApproxEqAbs(@as(f32, 150.0), st.inner.offset_y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 30.0), st.outer.offset_y, 0.01);
}

test "E2E: clipped-out widgets excluded from Tab focus ring and scrolled-out focus auto-clears" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        ui: skim.ui.Context = skim.ui.Context.init(),
        scroll: skim.ui.ScrollState = .{},
        top_clicks: u32 = 0,
        far_clicks: u32 = 0,
        far_slider: f32 = 50.0,
        far_seg: usize = 0,

        pub fn onDraw(self: *@This(), win: *skim.Window, g: *skim.DrawContext) void {
            self.ui.beginFrame();
            const scope = self.ui.beginScroll(g, "list", .{ .x = 20, .y = 20, .w = 260, .h = 120 }, 400, &self.scroll, .{});
            if (self.ui.button(g, "btn_top", .{ .x = 10, .y = 10, .w = 100, .h = 30 }, "Top")) {
                self.top_clicks += 1;
            }
            // All three widgets below live at y >= 200 (completely outside 120px viewport at offset 0)
            if (self.ui.button(g, "btn_far", .{ .x = 10, .y = 200, .w = 100, .h = 30 }, "Far")) {
                self.far_clicks += 1;
            }
            _ = self.ui.slider(g, "sld_far", .{ .x = 10, .y = 240, .w = 120, .h = 24 }, &self.far_slider, 0, 100);
            const segs = [_]skim.Rect{
                .{ .x = 10, .y = 280, .w = 60, .h = 28 },
                .{ .x = 70, .y = 280, .w = 60, .h = 28 },
            };
            _ = self.ui.segmentedArea("seg_far", &segs, &self.far_seg, .{});
            self.ui.endScroll(g, scope);
            _ = self.ui.endFrameAndSync(win, .{ .apply_hit_regions = false });
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "clipped-focus-e2e",
        .frame = .{ .x = 0, .y = 0, .w = 300, .h = 200 },
    }, &st);
    defer win.destroy();

    headless.pumpDraw(win.os_win);

    // Tab focuses btn_top; another Tab wraps back to btn_top (clipped widgets NOT in focus ring)
    st.ui.feedKeyDown(&.{ .key = .tab });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(st.ui.id("btn_top"), st.ui.focus_id);

    st.ui.feedKeyDown(&.{ .key = .tab });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(st.ui.id("btn_top"), st.ui.focus_id);
    try std.testing.expectEqual(@as(u32, 0), st.far_clicks);

    // Scroll btn_top completely out of view (offset_y = 60 -> btn_top y=10..40 is above viewport):
    // stale focus auto-clears AND Space does NOT fire btn_top!
    st.scroll.offset_y = 60.0;
    st.ui.feedKeyDown(&.{ .key = .space });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(u32, 0), st.top_clicks);
    try std.testing.expectEqual(@as(u32, 0), st.ui.focus_id);
}

test "E2E: pushClipOffset at max_clip_depth and 9th nested beginScroll/endScroll preserve parent stack" {
    headless.reset();
    defer headless.reset();

    // Direct pushClipOffset saturation check
    var ui = skim.ui.Context.init();
    ui.beginFrame();
    for (0..skim.ui.max_clip_depth) |_| {
        try std.testing.expect(ui.pushClipOffset(.{ .x = 0, .y = 0, .w = 200, .h = 200 }, 1, 1));
    }
    try std.testing.expectEqual(skim.ui.max_clip_depth, ui.clip_depth);
    try std.testing.expect(!ui.pushClipOffset(.{ .x = 0, .y = 0, .w = 200, .h = 200 }, 1, 1));
    try std.testing.expectEqual(skim.ui.max_clip_depth, ui.clip_depth);
    try std.testing.expectEqual(skim.Rect{ .x = 8, .y = 8, .w = 10, .h = 10 }, ui.localToWindow(.{ .x = 0, .y = 0, .w = 10, .h = 10 }));

    // 9 nested beginScroll/endScroll calls via ScrollScope.pushed_clip
    const State = struct {
        ui: skim.ui.Context = skim.ui.Context.init(),
        states: [9]skim.ui.ScrollState = @splat(.{}),
        depth_after_9th_end: usize = 0,
        ninth_pushed: bool = true,

        pub fn onDraw(self: *@This(), _: *skim.Window, g: *skim.DrawContext) void {
            self.ui.beginFrame();
            var scopes: [9]skim.ui.ScrollScope = undefined;
            for (0..9) |i| {
                var kbuf: [16]u8 = undefined;
                const k = std.mem.print(&kbuf, "sc_{d}", .{i}) catch "sc";
                scopes[i] = self.ui.beginScroll(g, k, .{ .x = 1, .y = 1, .w = 100, .h = 100 }, 200, &self.states[i], .{});
            }
            self.ninth_pushed = scopes[8].pushed_clip;
            self.ui.endScroll(g, scopes[8]);
            self.depth_after_9th_end = self.ui.clip_depth;
            var j: usize = 8;
            while (j > 0) {
                j -= 1;
                self.ui.endScroll(g, scopes[j]);
            }
            _ = self.ui.endFrame();
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "clip-depth-e2e",
        .frame = .{ .x = 0, .y = 0, .w = 200, .h = 200 },
    }, &st);
    defer win.destroy();

    headless.pumpDraw(win.os_win);
    try std.testing.expect(!st.ninth_pushed);
    try std.testing.expectEqual(skim.ui.max_clip_depth, st.depth_after_9th_end);
    try std.testing.expectEqual(@as(usize, 0), st.ui.clip_depth);
}

test "E2E: segmentedArea Left from invalid/disabled selection picks last enabled segment" {
    headless.reset();
    defer headless.reset();

    const State = struct {
        ui: skim.ui.Context = skim.ui.Context.init(),
        sel: usize = 1, // initially pointing at disabled segment 1

        pub fn onDraw(self: *@This(), _: *skim.Window, _: *skim.DrawContext) void {
            self.ui.beginFrame();
            const rects = [_]skim.Rect{
                .{ .x = 0, .y = 0, .w = 50, .h = 28 },
                .{ .x = 50, .y = 0, .w = 50, .h = 28 },
                .{ .x = 100, .y = 0, .w = 50, .h = 28 },
            };
            _ = self.ui.segmentedArea("seg", &rects, &self.sel, .{ .disabled_mask = 1 << 1 });
            _ = self.ui.endFrame();
        }
    };

    var st: State = .{};
    const win = try skim.Window.create(std.testing.allocator, .{
        .title = "seg-invalid-left",
        .frame = .{ .x = 0, .y = 0, .w = 200, .h = 80 },
    }, &st);
    defer win.destroy();

    headless.pumpDraw(win.os_win);
    st.ui.feedKeyDown(&.{ .key = .tab });
    headless.pumpDraw(win.os_win);
    st.ui.feedKeyDown(&.{ .key = .left });
    headless.pumpDraw(win.os_win);
    try std.testing.expectEqual(@as(usize, 2), st.sel);
}
