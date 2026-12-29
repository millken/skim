//! Windows backend build configuration.
//! Stage 2 populates `c_sources` with the Win32/Direct2D/DirectWrite C implementation files.

const std = @import("std");

const c_sources = [_][]const u8{};

pub fn configure(mod: *std.Build.Module, b: *std.Build) void {
    mod.addIncludePath(b.path("src/platform"));
    mod.addIncludePath(b.path("src/platform/windows"));
    for (c_sources) |src| {
        mod.addCSourceFile(.{ .file = b.path(src), .flags = &.{ "-std=c11", "-Wall", "-Wextra" } });
    }
    for ([_][]const u8{ "user32", "gdi32", "d2d1", "dwrite", "dwmapi", "ole32", "shcore" }) |lib| {
        mod.linkSystemLibrary(lib, .{ .use_pkg_config = .no });
    }
}
