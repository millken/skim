const std = @import("std");

const macos = @import("build_macos.zig");
const linux = @import("build_linux.zig");
const windows = @import("build_windows.zig");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const headless = b.option(bool, "headless", "Build with the pure-memory headless backend") orelse false;

    const skim_options = b.addOptions();
    skim_options.addOption(bool, "skim_headless", headless);

    const skim_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = !headless,
    });
    skim_mod.addOptions("skim_options", skim_options);
    if (!headless) configurePlatform(skim_mod, b, target.result.os.tag);

    const skim_public = b.addModule("skim", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = !headless,
    });
    skim_public.addOptions("skim_options", skim_options);
    if (!headless) configurePlatform(skim_public, b, target.result.os.tag);

    const skim_lib = b.addLibrary(.{
        .name = "skim",
        .root_module = skim_mod,
    });
    b.installArtifact(skim_lib);

    // Examples + convenience `zig build run-<name>` steps
    const example_specs = [_]struct { name: []const u8, step: []const u8, desc: []const u8 }{
        .{ .name = "overlay_demo", .step = "run-overlay", .desc = "Run recording overlay demo" },
        .{ .name = "widget_demo", .step = "run-widget", .desc = "Run widget & IME demo" },
        .{ .name = "devices_demo", .step = "run-devices", .desc = "Run desktop devices UI demo" },
    };
    for (example_specs) |spec| {
        const ex_mod = b.createModule(.{
            .root_source_file = b.path(b.fmt("examples/{s}.zig", .{spec.name})),
            .target = target,
            .optimize = optimize,
            .link_libc = !headless,
        });
        ex_mod.addImport("skim", skim_public);
        const ex_exe = b.addExecutable(.{
            .name = spec.name,
            .root_module = ex_mod,
        });
        b.installArtifact(ex_exe);

        const run_cmd = b.addRunArtifact(ex_exe);
        run_cmd.step.dependOn(b.getInstallStep());
        run_cmd.addPassthruArgs();
        const run_step = b.step(spec.step, spec.desc);
        run_step.dependOn(&run_cmd.step);
    }

    // Headless unit tests always force headless=true regardless of -Dheadless.
    const headless_options = b.addOptions();
    headless_options.addOption(bool, "skim_headless", true);

    const headless_test_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    headless_test_mod.addOptions("skim_options", headless_options);

    const headless_tests = b.addTest(.{
        .root_module = headless_test_mod,
    });
    const run_headless_tests = b.addRunArtifact(headless_tests);

    const headless_e2e_mod = b.createModule(.{
        .root_source_file = b.path("tests/headless_e2e_test.zig"),
        .target = target,
        .optimize = optimize,
    });
    headless_e2e_mod.addImport("skim", headless_test_mod);
    const headless_e2e_tests = b.addTest(.{
        .root_module = headless_e2e_mod,
    });
    const run_headless_e2e_tests = b.addRunArtifact(headless_e2e_tests);

    const test_headless_step = b.step("test-headless", "Run core, ui, and headless E2E tests");
    test_headless_step.dependOn(&run_headless_tests.step);
    test_headless_step.dependOn(&run_headless_e2e_tests.step);

    const test_step = b.step("test", "Run default tests");
    test_step.dependOn(&run_headless_tests.step);
    test_step.dependOn(&run_headless_e2e_tests.step);

    // Linux offscreen Cairo / PangoCairo tests (no DISPLAY required).
    if (target.result.os.tag == .linux) {
        const cairo_test_mod = b.createModule(.{
            .root_source_file = b.path("tests/linux_cairo_test.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        linux.configure(cairo_test_mod, b);
        const cairo_tests = b.addTest(.{
            .root_module = cairo_test_mod,
        });
        const run_cairo_tests = b.addRunArtifact(cairo_tests);
        const test_cairo_step = b.step("test-linux-cairo", "Run offscreen Linux Cairo tests");
        test_cairo_step.dependOn(&run_cairo_tests.step);
    }
}

fn configurePlatform(mod: *std.Build.Module, b: *std.Build, os_tag: std.Target.Os.Tag) void {
    switch (os_tag) {
        .linux => linux.configure(mod, b),
        .macos => macos.configure(mod, b),
        .windows => windows.configure(mod, b),
        else => {},
    }
}
