const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    // Mirrors libpearl's own option: link the installed core instead of the
    // in-tree static archive.
    const system_core = b.option(bool, "system-core", "Link the installed libpearl-1 core instead of building it in-tree") orelse false;

    const bindings = b.dependency("gobject", .{ .target = target, .optimize = optimize });
    const libpearl = b.dependency("libpearl", .{ .target = target, .optimize = optimize, .@"system-core" = system_core });

    const app_id = "org.devario.Calc";
    const binary = "devario-calc";

    const module = b.addModule("devario_calc", .{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    for ([_][]const u8{ "gtk4", "gdk4", "gio2", "glib2", "gobject2" }) |name| module.addImport(name, bindings.module(name));
    module.addImport("libpearl", libpearl.module("libpearl"));
    module.addImport("libpearl_pure", libpearl.module("libpearl_pure"));
    module.linkSystemLibrary("gtk4", .{ .use_pkg_config = .yes });

    const exe = b.addExecutable(.{ .name = binary, .root_module = module });
    b.installArtifact(exe);

    // Desktop integration, following the Coral convention.
    b.installFile("packaging/org.devario.Calc.desktop", b.fmt("share/applications/{s}.desktop", .{app_id}));
    b.installFile("packaging/org.devario.Calc.metainfo.xml", b.fmt("share/metainfo/{s}.metainfo.xml", .{app_id}));
    b.installFile("packaging/org.devario.Calc.svg", b.fmt("share/icons/hicolor/scalable/apps/{s}.svg", .{app_id}));

    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Launch the Devario Calculator").dependOn(&run.step);

    // Pure contracts only: no display, so this runs headless.
    const test_module = b.addModule("devario_calc_tests", .{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
    });
    test_module.addImport("libpearl_pure", libpearl.module("libpearl_pure"));
    const tests = b.addTest(.{ .root_module = test_module });
    const test_step = b.step("test", "Test arithmetic outcomes and session history");
    test_step.dependOn(&b.addRunArtifact(tests).step);
}
