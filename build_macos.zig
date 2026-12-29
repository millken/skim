//! macOS backend build configuration.
//! Compiles the AppKit/CoreGraphics/CoreText ObjC++ backend under `src/platform/macos/`.

const std = @import("std");

const mm_sources = [_][]const u8{
    "src/platform/macos/app.mm",
    "src/platform/macos/window.mm",
    "src/platform/macos/draw.mm",
    "src/platform/macos/image.mm",
};

pub fn configure(mod: *std.Build.Module, b: *std.Build) void {
    mod.addIncludePath(b.path("src/platform"));
    mod.addIncludePath(b.path("src/platform/macos"));
    for (mm_sources) |src| {
        mod.addCSourceFile(.{
            .file = b.path(src),
            .flags = &.{ "-fobjc-arc", "-std=c++17", "-Wall", "-Wextra" },
        });
    }
    mod.linkFramework("Cocoa", .{});
    mod.linkFramework("CoreGraphics", .{});
    mod.linkFramework("CoreText", .{});
    mod.linkFramework("QuartzCore", .{});
    mod.linkSystemLibrary("c++", .{});
}
