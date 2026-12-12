const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const logind = b.dependency("logind", .{ .target = target, .optimize = optimize }).module("logind");
    const display = b.dependency("display", .{ .target = target, .optimize = optimize }).module("display");
    const module = b.addModule("backlight", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "display", .module = display },
            .{ .name = "logind", .module = logind },
        },
    });
    module.linkSystemLibrary("dl", .{});

    const test_step = b.step("test", "Run fixture-based backlight tests");
    const tests = b.addTest(.{ .root_module = module });
    test_step.dependOn(&b.addRunArtifact(tests).step);

    const fixture_module = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    fixture_module.addCSourceFile(.{ .file = b.path("src/test_ddc.c"), .flags = &.{ "-std=c11", "-Wall", "-Wextra", "-Werror" } });
    const fixture = b.addLibrary(.{ .name = "ddc-fixture", .linkage = .dynamic, .root_module = fixture_module });
    const test_options = b.addOptions();
    test_options.addOptionPath("ddc_library_path", fixture.getEmittedBin());
    const integration = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "backlight", .module = module },
            .{ .name = "display", .module = display },
            .{ .name = "test_options", .module = test_options.createModule() },
        },
    }) });
    test_step.dependOn(&b.addRunArtifact(integration).step);

    const probe = b.addExecutable(.{
        .name = "backlight-probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/probe.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "backlight", .module = module },
                .{ .name = "display", .module = display },
            },
        }),
    });
    b.installArtifact(probe);
    const run = b.addRunArtifact(probe);
    run.addPassthruArgs();
    b.step("probe", "List devices and read brightness on this host").dependOn(&run.step);
}
