const std = @import("std");

const macos = @import("build_macos.zig");
const linux = @import("build_linux.zig");
const windows = @import("build_windows.zig");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const headless = b.option(bool, "headless", "Build with the pure-memory headless backend") orelse false;

    const build_options = b.addOptions();
    build_options.addOption(bool, "headless", headless);

    const skim_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = !headless,
    });
    skim_mod.addOptions("build_options", build_options);
    if (!headless) configurePlatform(skim_mod, b, target.result.os.tag);

    const skim_public = b.addModule("skim", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = !headless,
    });
    skim_public.addOptions("build_options", build_options);
    if (!headless) configurePlatform(skim_public, b, target.result.os.tag);

    const skim_lib = b.addLibrary(.{
        .name = "skim",
        .root_module = skim_mod,
    });
    b.installArtifact(skim_lib);

    // Headless unit tests always force headless=true regardless of -Dheadless.
    const headless_options = b.addOptions();
    headless_options.addOption(bool, "headless", true);

    const headless_test_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    headless_test_mod.addOptions("build_options", headless_options);

    const headless_tests = b.addTest(.{
        .root_module = headless_test_mod,
    });
    const run_headless_tests = b.addRunArtifact(headless_tests);

    const test_headless_step = b.step("test-headless", "Run core and headless backend tests");
    test_headless_step.dependOn(&run_headless_tests.step);

    const test_step = b.step("test", "Run default tests");
    test_step.dependOn(&run_headless_tests.step);
}

fn configurePlatform(mod: *std.Build.Module, b: *std.Build, os_tag: std.Target.Os.Tag) void {
    switch (os_tag) {
        .linux => linux.configure(mod, b),
        .macos => macos.configure(mod, b),
        .windows => windows.configure(mod, b),
        else => {},
    }
}
