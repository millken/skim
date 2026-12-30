//! Standard decorated window demo exercising skim.ui widgets, measureText,
//! procedural RGBA images with drawImageRect, and inline IME text editing.

const std = @import("std");
const skim = @import("skim");

const DemoState = struct {
    ui: skim.ui.Context = skim.ui.Context.init(),
    image: ?*skim.Image = null,
    enabled: bool = true,
    gain: f32 = 0.65,
    clicks: u32 = 0,
    name_buf: [64:0]u8 = undefined,
    name_len: usize = 0,

    fn setName(self: *DemoState, text: []const u8) void {
        const n = @min(text.len, self.name_buf.len);
        @memcpy(self.name_buf[0..n], text[0..n]);
        self.name_buf[n] = 0;
        self.name_len = n;
    }

    fn nameSlice(self: *const DemoState) [:0]const u8 {
        return self.name_buf[0..self.name_len :0];
    }

    pub fn onDraw(self: *DemoState, win: *skim.Window, g: *skim.DrawContext) void {
        const w = g.getWidth();
        const h = g.getHeight();
        self.ui.beginFrame();

        // Dark solid background
        g.fillColor(skim.Color.hex(0x161922));
        g.fillRect(0, 0, w, h);

        var area: skim.Rect = .{ .x = 24, .y = 24, .w = @max(100, w - 48), .h = @max(100, h - 48) };

        // Header + measureText dynamic pill
        const header = area.cutTop(44);
        g.font("", 18);
        g.textColor(self.ui.theme.text);
        g.textAlign(.left, .center);
        g.text("skim widget demo", header.x, header.y + header.h * 0.5);

        var pill_buf: [32]u8 = undefined;
        const pill_txt = std.mem.printSentinel(&pill_buf, "Clicks: {d}", .{self.clicks}, 0) catch "Clicks: ?";
        g.font("", 12);
        const tm = g.measureText(pill_txt);
        const pill_w = tm.width + 20;
        const pill_rect: skim.Rect = .{
            .x = header.x + header.w - pill_w,
            .y = header.y + (header.h - 24) * 0.5,
            .w = pill_w,
            .h = 24,
        };
        g.fillColor(self.ui.theme.accent);
        g.fillRoundRect(pill_rect.x, pill_rect.y, pill_rect.w, pill_rect.h, 12);
        g.textColor(self.ui.theme.text);
        g.textAlign(.center, .center);
        g.text(pill_txt, pill_rect.x + pill_rect.w * 0.5, pill_rect.y + pill_rect.h * 0.5);

        _ = area.cutTop(12);

        // Controls row: button + toggle
        var row1 = area.cutTop(36);
        const btn_rect = row1.cutLeft(120);
        if (self.ui.button(g, "inc", btn_rect, "Increment")) {
            self.clicks += 1;
        }
        _ = row1.cutLeft(12);
        const tog_rect = row1.cutLeft(120);
        _ = self.ui.toggle(g, "enabled", tog_rect, if (self.enabled) "Audio ON" else "Audio OFF", &self.enabled);

        _ = area.cutTop(16);

        // Gain slider + level meter
        var row2 = area.cutTop(30);
        const label_rect = row2.cutLeft(90);
        g.font("", 13);
        g.textColor(self.ui.theme.text_muted);
        g.textAlign(.left, .center);
        g.text("Gain", label_rect.x, label_rect.y + label_rect.h * 0.5);
        const slider_rect = row2.cutLeft(220);
        _ = self.ui.slider(g, "gain", slider_rect, &self.gain, 0.0, 1.0);

        _ = area.cutTop(12);
        var meter_row = area.cutTop(18);
        const meter_rect = meter_row.cutLeft(310);
        const level: f32 = if (self.enabled) self.gain else 0.0;
        self.ui.meter(g, meter_rect, level, @min(1.0, level + 0.08));

        _ = area.cutTop(20);

        // Inline IME text editing row
        var row3 = area.cutTop(34);
        const edit_label = row3.cutLeft(90);
        g.font("", 13);
        g.textColor(self.ui.theme.text_muted);
        g.textAlign(.left, .center);
        g.text("Name:", edit_label.x, edit_label.y + edit_label.h * 0.5);

        const name_rect = row3.cutLeft(200);
        g.fillColor(self.ui.theme.bg_active);
        g.fillRoundRect(name_rect.x, name_rect.y, name_rect.w, name_rect.h, 6);
        g.strokeColor(self.ui.theme.border);
        g.lineWidth(1.0);
        g.strokeRoundRect(name_rect.x, name_rect.y, name_rect.w, name_rect.h, 6);
        g.font("", 13);
        g.textColor(self.ui.theme.text);
        g.textAlign(.left, .center);
        g.text(self.nameSlice(), name_rect.x + 10, name_rect.y + name_rect.h * 0.5);

        _ = row3.cutLeft(12);
        const edit_btn = row3.cutLeft(110);
        if (self.ui.button(g, "edit_name", edit_btn, "Edit Name")) {
            win.beginTextEdit(name_rect, self.nameSlice());
        }

        _ = area.cutTop(24);

        // Procedural checkerboard + gradient image via drawImageRect (source crop + scaled destination)
        if (self.image) |img| {
            const img_size = img.getSize();
            const dst: skim.Rect = .{ .x = area.x, .y = area.y, .w = 240, .h = 120 };
            const src: skim.Rect = .{
                .x = img_size.width * 0.25,
                .y = img_size.height * 0.25,
                .w = img_size.width * 0.5,
                .h = img_size.height * 0.5,
            };
            g.drawImageRect(img, src, dst);
            g.strokeColor(self.ui.theme.border);
            g.lineWidth(1.0);
            g.strokeRect(dst.x, dst.y, dst.w, dst.h);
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

    pub fn onEditCommit(self: *DemoState, win: *skim.Window, text: []const u8) void {
        self.setName(text);
        win.redraw();
    }

    pub fn onKeyDown(_: *DemoState, _: *skim.Window, ev: skim.EvKey) void {
        if (ev.key == .escape) skim.App.quit();
    }
};

fn buildCheckerGradient(gpa: std.mem.Allocator, width: u32, height: u32) !*skim.Image {
    const pixels = try gpa.alloc(u8, width * height * 4);
    defer gpa.free(pixels);

    var y: u32 = 0;
    while (y < height) : (y += 1) {
        var x: u32 = 0;
        while (x < width) : (x += 1) {
            const idx = (y * width + x) * 4;
            const checker = ((x / 8) + (y / 8)) % 2 == 0;
            const base: u8 = if (checker) 40 else 90;
            const gx: u16 = @intCast((x * 200) / @max(width, 1));
            const gy: u16 = @intCast((y * 200) / @max(height, 1));
            pixels[idx + 0] = @intCast(@min(@as(u16, 255), @as(u16, base) + gx / 2));
            pixels[idx + 1] = @intCast(@min(@as(u16, 255), @as(u16, base) + gy / 2));
            pixels[idx + 2] = @intCast(@min(@as(u16, 255), @as(u16, 120) + (gx + gy) / 4));
            pixels[idx + 3] = 255;
        }
    }

    return skim.Image.fromRGBA(gpa, width, height, pixels);
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    skim.App.init(.{});

    const img = try buildCheckerGradient(gpa, 64, 64);
    defer img.destroy();

    var state: DemoState = .{ .image = img };
    state.setName("skim user");

    const win = try skim.Window.create(gpa, .{
        .title = "skim widget demo",
        .width = 640,
        .height = 420,
    }, &state);
    defer win.destroy();

    win.center();
    win.show();
    skim.App.run();
}
