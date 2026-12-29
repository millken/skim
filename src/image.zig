//! RGBA bitmap image resource.

const std = @import("std");
const types = @import("types.zig");
const platform = @import("platform/platform.zig");

pub const Image = struct {
    const Self = @This();

    os_image: platform.backend.OsImage,
    width: u32,
    height: u32,
    gpa: std.mem.Allocator,

    pub fn fromRGBA(gpa: std.mem.Allocator, width: u32, height: u32, rgba: []const u8) !*Self {
        return fromRGBAStride(gpa, width, height, width * 4, rgba);
    }

    pub fn fromRGBAStride(
        gpa: std.mem.Allocator,
        width: u32,
        height: u32,
        stride: u32,
        rgba: []const u8,
    ) !*Self {
        if (width == 0 or height == 0) return error.InvalidImageBuffer;
        const min_stride = std.math.mul(u32, width, 4) catch return error.InvalidImageBuffer;
        if (stride < min_stride) return error.InvalidImageBuffer;
        const required = std.math.mul(usize, stride, height) catch return error.InvalidImageBuffer;
        if (rgba.len < required) return error.InvalidImageBuffer;

        const handle = platform.backend.imageFromRGBA(width, height, stride, rgba.ptr) orelse return error.ImageCreateFailed;
        errdefer platform.backend.imageDestroy(handle);

        const self = try gpa.create(Self);
        self.* = .{
            .os_image = handle,
            .width = width,
            .height = height,
            .gpa = gpa,
        };
        return self;
    }

    pub fn destroy(self: *Self) void {
        platform.backend.imageDestroy(self.os_image);
        self.gpa.destroy(self);
    }

    pub fn getSize(self: *const Self) types.Size {
        return .{
            .width = @floatFromInt(self.width),
            .height = @floatFromInt(self.height),
        };
    }
};
