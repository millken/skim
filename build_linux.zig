//! Linux backend build configuration (GTK3 + Cairo + PangoCairo + X11 XShape / Wayland fallback).

const std = @import("std");

const c_sources = [_][]const u8{
    "src/platform/linux/app.c",
    "src/platform/linux/window.c",
    "src/platform/linux/draw.c",
    "src/platform/linux/image.c",
    "src/platform/linux/test_offscreen.c",
};

const system_libs = [_][]const u8{
    "gtk+-3.0",
    "cairo",
    "pangocairo",
    "x11",
    "xext",
};

pub fn configure(mod: *std.Build.Module, b: *std.Build) void {
    mod.addIncludePath(b.path("src/platform"));
    mod.addIncludePath(b.path("src/platform/linux"));
    for (c_sources) |src| {
        mod.addCSourceFile(.{
            .file = b.path(src),
            .flags = &.{ "-std=c11", "-Wall", "-Wextra", "-D_POSIX_C_SOURCE=200809L" },
        });
    }
    for (system_libs) |lib| {
        mod.linkSystemLibrary(lib, .{ .use_pkg_config = .force });
    }
}
