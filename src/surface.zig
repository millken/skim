//! Offscreen RGBA8 drawing surface for WYSIWYG export using DrawContext.

const std = @import("std");
const types = @import("types.zig");
const DrawContext = @import("draw.zig").DrawContext;
const platform = @import("platform/platform.zig");

pub const Surface = struct {
    const Self = @This();

    os_surface: platform.backend.OsSurface,
    gpa: std.mem.Allocator,
    logical_width: u32,
    logical_height: u32,
    physical_width: u32,
    physical_height: u32,
    scale: f32,

    pub fn calcPhysicalDim(logical: u32, scale: f32) u32 {
        const s = if (scale > 0) scale else 1.0;
        return @max(@as(u32, 1), @as(u32, @intFromFloat(@round(@as(f32, @floatFromInt(logical)) * s))));
    }

    pub fn create(gpa: std.mem.Allocator, logical_w: u32, logical_h: u32, scale: f32) !*Self {
        if (logical_w == 0 or logical_h == 0) return error.InvalidSurfaceSize;
        const s = if (scale > 0) scale else 1.0;
        const phys_w = calcPhysicalDim(logical_w, s);
        const phys_h = calcPhysicalDim(logical_h, s);

        const os_surface = platform.backend.surfaceCreate(logical_w, logical_h, s) orelse
            return error.SurfaceCreateFailed;
        errdefer platform.backend.surfaceDestroy(os_surface);

        const self = try gpa.create(Self);
        self.* = .{
            .os_surface = os_surface,
            .gpa = gpa,
            .logical_width = logical_w,
            .logical_height = logical_h,
            .physical_width = phys_w,
            .physical_height = phys_h,
            .scale = s,
        };
        return self;
    }

    pub fn destroy(self: *Self) void {
        if (self.os_surface != null) {
            platform.backend.surfaceDestroy(self.os_surface);
            self.os_surface = null;
        }
        self.gpa.destroy(self);
    }

    pub fn physicalSize(self: *const Self) struct { width: u32, height: u32 } {
        return .{ .width = self.physical_width, .height = self.physical_height };
    }

    pub fn logicalSize(self: *const Self) types.Size {
        return .{
            .width = @floatFromInt(self.logical_width),
            .height = @floatFromInt(self.logical_height),
        };
    }

    pub fn beginDraw(self: *Self) ?*DrawContext {
        const dc = platform.backend.surfaceBeginDraw(self.os_surface) orelse return null;
        return @ptrCast(dc);
    }

    pub fn endDraw(self: *Self) void {
        platform.backend.surfaceEndDraw(self.os_surface);
    }

    /// Copy unpremultiplied RGBA8 physical pixels into `dst` (tightly packed).
    pub fn copyRGBA(self: *const Self, dst: []u8) !void {
        const stride: u32 = self.physical_width * 4;
        const needed: usize = @as(usize, stride) * @as(usize, self.physical_height);
        if (dst.len < needed) return error.BufferTooSmall;
        if (!platform.backend.surfaceCopyRGBA(self.os_surface, dst.ptr, stride)) {
            return error.SurfaceReadFailed;
        }
    }

    /// Allocate and return tightly packed unpremultiplied RGBA8 physical pixels.
    pub fn readRGBAAlloc(self: *const Self, gpa: std.mem.Allocator) ![]u8 {
        const needed: usize = @as(usize, self.physical_width) * @as(usize, self.physical_height) * 4;
        const buf = try gpa.alloc(u8, needed);
        errdefer gpa.free(buf);
        try self.copyRGBA(buf);
        return buf;
    }
};
