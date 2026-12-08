const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mod = b.addModule("skydsp", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const sample_rate = b.option(usize, "sample_rate", "Audio sample rate in Hz") orelse 48000;
    const block_size = b.option(usize, "block_size", "Power-of-two buffer block size") orelse 256;
    const output_channels = b.option(usize, "channels", "Output channel count") orelse 2;
    const sample_format = b.option(
        enum { i16, i24, i32, f32 },
        "sample_format",
        "Sample representation (i16, i24, i32, f32)",
    ) orelse .f32;

    const options = b.addOptions();
    options.addOption(usize, "sample_rate", sample_rate);
    options.addOption(usize, "block_size", block_size);
    options.addOption(usize, "output_channels", output_channels);
    options.addOption(@TypeOf(sample_format), "sample_format", sample_format);
    mod.addOptions("build_options", options);

    const exe = b.addExecutable(.{
        .name = "skydspcli",
        .root_module = b.createModule(.{
            .root_source_file = b.path("cli/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "skydsp", .module = mod },
            },
        }),
    });

    const zaudio = b.dependency("zaudio", .{});
    exe.root_module.addImport("zaudio", zaudio.module("root"));
    exe.root_module.linkLibrary(zaudio.artifact("miniaudio"));

    b.installArtifact(exe);

    const run_step = b.step("run", "Run the app");

    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(b.getInstallStep());

    run_cmd.addPassthruArgs();
}
