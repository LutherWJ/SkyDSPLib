const std = @import("std");

const ChannelFormat = enum { interleaved, planar };
const SampleFormat = enum { i16, i24, i32, f32 };

const ModuleOptions = struct {
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    sample_rate: usize,
    block_size: usize,
    output_channels: u8,
    channel_format: ChannelFormat,
    sample_format: SampleFormat,
};

fn addBuildOptions(b: *std.Build, mod: *std.Build.Module, cfg: ModuleOptions) void {
    const options = b.addOptions();
    options.addOption(usize, "sample_rate", cfg.sample_rate);
    options.addOption(usize, "block_size", cfg.block_size);
    options.addOption(u8, "output_channels", cfg.output_channels);
    options.addOption(ChannelFormat, "channel_format", cfg.channel_format);
    options.addOption(SampleFormat, "sample_format", cfg.sample_format);
    mod.addOptions("build_options", options);
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{ .preferred_optimize_mode = .debug });

    const sample_rate = b.option(usize, "sample_rate", "Audio sample rate in Hz") orelse 48000;
    const block_size = b.option(usize, "block_size", "Power-of-two buffer block size") orelse 128;
    const output_channels = b.option(u8, "output_channels", "Number of output audio channels") orelse 1;
    const channel_format = b.option(ChannelFormat, "channel_format", "Memory layout of channels (interleaved or planar)") orelse .interleaved;
    const sample_format = b.option(SampleFormat, "sample_format", "Sample representation (i16, i24, i32, f32)") orelse .f32;

    const mod = b.addModule("skydsp", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    addBuildOptions(b, mod, .{
        .target = target,
        .optimize = optimize,
        .sample_rate = sample_rate,
        .block_size = block_size,
        .output_channels = output_channels,
        .channel_format = channel_format,
        .sample_format = sample_format,
    });

    const build_cli = b.option(bool, "cli", "Build the example skydspcli executable") orelse false;

    const check = b.step("check", "Check if library (and optional CLI) compiles");
    const lib_check = b.addObject(.{
        .name = "skydsp",
        .root_module = mod,
    });
    check.dependOn(&lib_check.step);

    if (build_cli) {
        const exe_mod = b.createModule(.{
            .root_source_file = b.path("cli/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "skydsp", .module = mod },
            },
        });
        const exe = b.addExecutable(.{
            .name = "skydspcli",
            .root_module = exe_mod,
        });

        b.installArtifact(exe);

        const exe_check = b.addExecutable(.{
            .name = "skydspcli",
            .root_module = exe_mod,
        });
        check.dependOn(&exe_check.step);
    }

    const test_step = b.step("test", "Run library unit tests across all sample formats and mono/stereo");
    for ([_]SampleFormat{ .i16, .i24, .i32, .f32 }) |fmt| {
        for ([_]u8{ 1, 2 }) |channels| {
            const test_mod = b.createModule(.{
                .root_source_file = b.path("src/root.zig"),
                .target = target,
                .optimize = optimize,
            });
            addBuildOptions(b, test_mod, .{
                .target = target,
                .optimize = optimize,
                .sample_rate = sample_rate,
                .block_size = block_size,
                .output_channels = channels,
                .channel_format = channel_format,
                .sample_format = fmt,
            });
            const lib_tests = b.addTest(.{
                .name = b.fmt("test-{s}-ch{d}", .{ @tagName(fmt), channels }),
                .root_module = test_mod,
            });
            const run_lib_tests = b.addRunArtifact(lib_tests);
            test_step.dependOn(&run_lib_tests.step);
        }
    }
}
