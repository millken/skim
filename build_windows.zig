//! Windows backend build configuration.
//! Compiles the Win32 / Per-Monitor V2 DPI / Direct2D / DirectWrite C++17 backend.

const std = @import("std");

const cpp_sources = [_][]const u8{
    "src/platform/windows/app.cpp",
    "src/platform/windows/window.cpp",
    "src/platform/windows/draw.cpp",
    "src/platform/windows/image.cpp",
};

const cpp_flags = [_][]const u8{
    "-std=c++17",
    "-Wall",
    "-Wextra",
    "-DUNICODE",
    "-D_UNICODE",
    "-DNOMINMAX",
    "-Wno-unknown-pragmas",
};

pub fn configure(mod: *std.Build.Module, b: *std.Build) void {
    mod.addIncludePath(b.path("src/platform"));
    mod.addIncludePath(b.path("src/platform/windows"));
    for (cpp_sources) |src| {
        mod.addCSourceFile(.{ .file = b.path(src), .flags = &cpp_flags });
    }
    for ([_][]const u8{ "user32", "gdi32", "d2d1", "dwrite", "dwmapi", "ole32", "shcore", "imm32", "advapi32" }) |lib| {
        mod.linkSystemLibrary(lib, .{ .use_pkg_config = .no });
    }
    mod.linkSystemLibrary("c++", .{});
}
