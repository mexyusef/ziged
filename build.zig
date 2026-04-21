const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const ziggy_mod = b.createModule(.{
        .root_source_file = b.path("../ziggy/src/ziggy.zig"),
        .target = target,
        .optimize = optimize,
    });

    const ziged_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    ziged_mod.addImport("ziggy", ziggy_mod);

    const exe = b.addExecutable(.{
        .name = "ziged",
        .root_module = ziged_mod,
    });
    b.installArtifact(exe);

    const tests_mod = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
    });
    tests_mod.addImport("ziggy", ziggy_mod);

    const tests = b.addTest(.{
        .root_module = tests_mod,
    });
    const run_tests = b.addRunArtifact(tests);
    const run_exe = b.addRunArtifact(exe);

    const run_step = b.step("run", "Run ziged");
    run_step.dependOn(&run_exe.step);

    const test_step = b.step("test", "Run ziged tests");
    test_step.dependOn(&run_tests.step);
}
