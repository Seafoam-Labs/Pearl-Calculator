const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const system_core = b.option(bool, "system-core", "Link the installed libpearl-1 core instead of building it in-tree") orelse true;

    const libpearl = b.dependency("libpearl", .{
        .target = target,
        .optimize = optimize,
        .@"system-core" = system_core,
    });
    const libpearl_i18n = b.dependency("libpearl_i18n", .{
        .target = target,
        .optimize = optimize,
    });
    const gobject_dep = b.dependency("gobject", .{
        .target = target,
        .optimize = optimize,
    });

    const app_id = "org.devario.Calc";
    const binary = "devario-calc";

    const root_module = createModule(b, b.path("src/main.zig"), target, optimize, libpearl, libpearl_i18n, gobject_dep);
    const exe = b.addExecutable(.{
        .name = binary,
        .root_module = root_module,
    });
    b.installArtifact(exe);

    b.installFile("packaging/org.devario.Calc.desktop", b.fmt("share/applications/{s}.desktop", .{app_id}));
    b.installFile("packaging/org.devario.Calc.metainfo.xml", b.fmt("share/metainfo/{s}.metainfo.xml", .{app_id}));
    b.installFile("packaging/org.devario.Calc.svg", b.fmt("share/icons/hicolor/scalable/apps/{s}.svg", .{app_id}));

    const run_step = b.step("run", "Run devario-calc");
    const run_cmd = b.addRunArtifact(exe);
    run_cmd.addPassthruArgs();
    run_step.dependOn(&run_cmd.step);

    const test_module = createModule(b, b.path("src/tests.zig"), target, optimize, libpearl, libpearl_i18n, gobject_dep);
    const tests = b.addTest(.{ .root_module = test_module });
    const test_step = b.step("test", "Test arithmetic outcomes, session history, and the appearance contract");
    test_step.dependOn(&b.addRunArtifact(tests).step);
}

fn createModule(b: *std.Build, root_source_file: std.Build.LazyPath, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, libpearl: *std.Build.Dependency, libpearl_i18n: *std.Build.Dependency, gobject_dep: *std.Build.Dependency) *std.Build.Module {
    const m = b.createModule(.{
        .root_source_file = root_source_file,
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    m.addImport("libpearl", libpearl.module("libpearl"));
    m.addImport("libpearl_pure", libpearl.module("libpearl_pure"));
    m.addImport("i18n", libpearl_i18n.module("libpearl-i18n"));
    for ([_][]const u8{ "gtk4", "gdk4", "gio2", "glib2", "gobject2" }) |name| m.addImport(name, gobject_dep.module(name));
    m.linkSystemLibrary("gtk4", .{ .use_pkg_config = .yes });
    return m;
}
