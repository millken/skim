//! Linux backend build configuration.
//! Stage 2 populates `c_sources` with the X11/Wayland/Cairo C implementation files.

const std = @import("std");

const c_sources = [_][]const u8{};

pub fn configure(mod: *std.Build.Module, b: *std.Build) void {
    mod.addIncludePath(b.path("src/platform"));
    mod.addIncludePath(b.path("src/platform/linux"));
    for (c_sources) |src| {
        mod.addCSourceFile(.{ .file = b.path(src), .flags = &.{ "-std=c11", "-Wall", "-Wextra" } });
    }
}
