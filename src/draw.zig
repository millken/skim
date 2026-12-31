//! Immediate-mode 2D drawing context valid only inside `onDraw`.

const std = @import("std");
const types = @import("types.zig");
const Image = @import("image.zig").Image;
const platform = @import("platform/platform.zig");

pub const DrawContext = opaque {
    inline fn h(self: *DrawContext) platform.backend.OsDrawCtx {
        return @ptrCast(self);
    }

    pub fn getWidth(self: *DrawContext) f32 {
        return platform.backend.drawGetWidth(self.h());
    }

    pub fn getHeight(self: *DrawContext) f32 {
        return platform.backend.drawGetHeight(self.h());
    }

    pub fn dirtyRect(self: *DrawContext) types.Rect {
        return platform.backend.drawDirtyRect(self.h());
    }

    pub fn clearRect(self: *DrawContext, x: f32, y: f32, w: f32, height: f32) void {
        platform.backend.drawClearRect(self.h(), x, y, w, height);
    }

    // ---- Fill ----
    pub fn fillColor(self: *DrawContext, color: types.Color) void {
        platform.backend.drawFillColor(self.h(), color.r, color.g, color.b, color.a);
    }

    pub fn fillRect(self: *DrawContext, x: f32, y: f32, w: f32, height: f32) void {
        platform.backend.drawFillRect(self.h(), x, y, w, height);
    }

    pub fn fillCircle(self: *DrawContext, cx: f32, cy: f32, radius: f32) void {
        platform.backend.drawFillCircle(self.h(), cx, cy, radius);
    }

    pub fn fillEllipse(self: *DrawContext, cx: f32, cy: f32, rx: f32, ry: f32) void {
        platform.backend.drawFillEllipse(self.h(), cx, cy, rx, ry);
    }

    pub fn fillRoundRect(self: *DrawContext, x: f32, y: f32, w: f32, height: f32, radius: f32) void {
        platform.backend.drawFillRoundRect(self.h(), x, y, w, height, radius);
    }

    pub fn shadowRoundRect(
        self: *DrawContext,
        rect: types.Rect,
        radius: f32,
        blur: f32,
        offset_x: f32,
        offset_y: f32,
        color: types.Color,
    ) void {
        platform.backend.drawShadowRoundRect(
            self.h(),
            rect.x,
            rect.y,
            rect.w,
            rect.h,
            radius,
            blur,
            offset_x,
            offset_y,
            color.r,
            color.g,
            color.b,
            color.a,
        );
    }

    // ---- Stroke ----
    pub fn strokeColor(self: *DrawContext, color: types.Color) void {
        platform.backend.drawStrokeColor(self.h(), color.r, color.g, color.b, color.a);
    }

    pub fn lineWidth(self: *DrawContext, width: f32) void {
        platform.backend.drawLineWidth(self.h(), width);
    }

    pub fn lineCap(self: *DrawContext, cap: types.LineCap) void {
        platform.backend.drawLineCap(self.h(), @backingInt(cap));
    }

    pub fn lineJoin(self: *DrawContext, join: types.LineJoin) void {
        platform.backend.drawLineJoin(self.h(), @backingInt(join));
    }

    pub fn lineDash(self: *DrawContext, dashes: []const f32, offset: f32) void {
        if (dashes.len == 0) {
            platform.backend.drawLineDash(self.h(), null, 0, 0);
            return;
        }
        const n = @min(dashes.len, 16);
        platform.backend.drawLineDash(self.h(), dashes.ptr, @intCast(n), offset);
    }

    pub fn strokeLine(self: *DrawContext, x0: f32, y0: f32, x1: f32, y1: f32) void {
        platform.backend.drawStrokeLine(self.h(), x0, y0, x1, y1);
    }

    pub fn strokeRect(self: *DrawContext, x: f32, y: f32, w: f32, height: f32) void {
        platform.backend.drawStrokeRect(self.h(), x, y, w, height);
    }

    pub fn strokeCircle(self: *DrawContext, cx: f32, cy: f32, radius: f32) void {
        platform.backend.drawStrokeCircle(self.h(), cx, cy, radius);
    }

    pub fn strokeEllipse(self: *DrawContext, cx: f32, cy: f32, rx: f32, ry: f32) void {
        platform.backend.drawStrokeEllipse(self.h(), cx, cy, rx, ry);
    }

    pub fn strokeRoundRect(self: *DrawContext, x: f32, y: f32, w: f32, height: f32, radius: f32) void {
        platform.backend.drawStrokeRoundRect(self.h(), x, y, w, height, radius);
    }

    // ---- Path ----
    pub fn pathBegin(self: *DrawContext) void {
        platform.backend.drawPathBegin(self.h());
    }

    pub fn pathMoveTo(self: *DrawContext, x: f32, y: f32) void {
        platform.backend.drawPathMoveTo(self.h(), x, y);
    }

    pub fn pathLineTo(self: *DrawContext, x: f32, y: f32) void {
        platform.backend.drawPathLineTo(self.h(), x, y);
    }

    pub fn pathCurveTo(self: *DrawContext, cx1: f32, cy1: f32, cx2: f32, cy2: f32, x: f32, y: f32) void {
        platform.backend.drawPathCurveTo(self.h(), cx1, cy1, cx2, cy2, x, y);
    }

    pub fn pathClose(self: *DrawContext) void {
        platform.backend.drawPathClose(self.h());
    }

    pub fn pathFill(self: *DrawContext) void {
        platform.backend.drawPathFill(self.h());
    }

    pub fn pathStroke(self: *DrawContext) void {
        platform.backend.drawPathStroke(self.h());
    }

    pub fn pathFillStroke(self: *DrawContext) void {
        platform.backend.drawPathFillStroke(self.h());
    }

    // ---- Graphics state / transforms / clip ----
    pub fn save(self: *DrawContext) void {
        platform.backend.drawSave(self.h());
    }

    pub fn restore(self: *DrawContext) void {
        platform.backend.drawRestore(self.h());
    }

    pub fn translate(self: *DrawContext, tx: f32, ty: f32) void {
        platform.backend.drawTranslate(self.h(), tx, ty);
    }

    pub fn scale(self: *DrawContext, sx: f32, sy: f32) void {
        platform.backend.drawScale(self.h(), sx, sy);
    }

    pub fn rotate(self: *DrawContext, radians: f32) void {
        platform.backend.drawRotate(self.h(), radians);
    }

    pub fn clipRect(self: *DrawContext, x: f32, y: f32, w: f32, height: f32) void {
        platform.backend.drawClipRect(self.h(), x, y, w, height);
    }

    pub fn clipRoundRect(self: *DrawContext, x: f32, y: f32, w: f32, height: f32, radius: f32) void {
        platform.backend.drawClipRoundRect(self.h(), x, y, w, height, radius);
    }

    // ---- Gradient ----
    pub fn fillLinearGradient(
        self: *DrawContext,
        x0: f32,
        y0: f32,
        x1: f32,
        y1: f32,
        colors: []const types.Color,
        stops: ?[]const f32,
    ) void {
        if (colors.len == 0) return;
        if (stops) |s| std.debug.assert(s.len >= colors.len);
        const n = @min(colors.len, 16);
        var comps: [16 * 4]f32 = undefined;
        for (colors[0..n], 0..) |col, i| {
            comps[i * 4 + 0] = col.r;
            comps[i * 4 + 1] = col.g;
            comps[i * 4 + 2] = col.b;
            comps[i * 4 + 3] = col.a;
        }
        const stops_ptr: ?[*]const f32 = if (stops) |s| s.ptr else null;
        platform.backend.drawFillLinearGradient(self.h(), x0, y0, x1, y1, &comps, stops_ptr, @intCast(n));
    }

    // ---- Text ----
    pub fn font(self: *DrawContext, family: [:0]const u8, size: f32) void {
        platform.backend.drawFont(self.h(), family.ptr, size);
    }

    pub fn fontStyled(self: *DrawContext, family: [:0]const u8, size: f32, style: types.FontStyle) void {
        platform.backend.drawFontStyled(self.h(), family.ptr, size, @backingInt(style));
    }

    pub fn textColor(self: *DrawContext, color: types.Color) void {
        platform.backend.drawTextColor(self.h(), color.r, color.g, color.b, color.a);
    }

    pub fn textAlign(self: *DrawContext, h_align: types.Align, v_align: types.Align) void {
        platform.backend.drawTextAlign(self.h(), @backingInt(h_align), @backingInt(v_align));
    }

    pub fn text(self: *DrawContext, str: [:0]const u8, x: f32, y: f32) void {
        platform.backend.drawText(self.h(), str.ptr, x, y);
    }

    pub fn measureText(self: *DrawContext, str: [:0]const u8) types.TextMetrics {
        return platform.backend.drawMeasureText(self.h(), str.ptr);
    }

    // ---- Image ----
    pub fn imageFilter(self: *DrawContext, filter: types.ImageFilter) void {
        platform.backend.drawImageFilter(self.h(), @backingInt(filter));
    }

    pub fn drawImage(self: *DrawContext, img: *const Image, x: f32, y: f32) void {
        platform.backend.drawImage(self.h(), img.os_image, x, y);
    }

    pub fn drawImageRect(self: *DrawContext, img: *const Image, src: types.Rect, dst: types.Rect) void {
        platform.backend.drawImageRect(self.h(), img.os_image, src, dst);
    }
};
