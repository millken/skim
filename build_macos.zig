//! macOS backend build configuration.
//! Stage 2 populates `mm_sources` with the AppKit/CoreGraphics/CoreText ObjC++ files.

const std = @import("std");

const mm_sources = [_][]const u8{};

pub fn configure(mod: *std.Build.Module, b: *std.Build) void {
    mod.addIncludePath(b.path("src/platform"));
    mod.addIncludePath(b.path("src/platform/macos"));
    for (mm_sources) |src| {
        mod.addCSourceFile(.{ .file = b.path(src), .flags = &.{"-fobjc-arc"} });
    }
    mod.linkFramework("Cocoa", .{});
    mod.linkFramework("CoreGraphics", .{});
    mod.linkFramework("CoreText", .{});
    mod.linkFramework("QuartzCore", .{});
    mod.linkSystemLibrary("c++", .{});
}
