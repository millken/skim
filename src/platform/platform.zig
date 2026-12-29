//! Platform backend selection.
//! Switches on `build_options.headless` first, then `builtin.target.os.tag`.

const builtin = @import("builtin");
const build_options = @import("build_options");

pub const is_headless: bool = build_options.headless;

pub const backend = if (is_headless)
    @import("headless.zig")
else switch (builtin.target.os.tag) {
    .macos => @import("macos.zig"),
    .linux => @import("linux.zig"),
    .windows => @import("windows.zig"),
    else => @compileError("skim: unsupported target OS (supported: macOS, Linux, Windows, or -Dheadless=true)"),
};
