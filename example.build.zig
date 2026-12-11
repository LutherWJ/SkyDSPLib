const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const skydsp_dep = b.dependency("skydsp", .{
        .target = target,
        .optimize = optimize,
        .sample_rate = @as(usize, 44100),
        .block_size = @as(usize, 512),
        .output_channels = @as(u16, 2),
        .sample_format = .f32,
    });

    const app_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "skydsp", .module = skydsp_dep.module("skydsp") },
        },
    });

    const exe = b.addExecutable(.{
        .name = "my_audio_app",
        .root_module = app_mod,
    });
    b.installArtifact(exe);
}
