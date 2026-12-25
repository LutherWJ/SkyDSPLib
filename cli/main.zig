const std = @import("std");
const skydsp = @import("skydsp");
const ArgsMod = @import("args.zig");
const WavMod = @import("wav.zig");
const WavFile = WavMod.WavFile;
const Oscillator = skydsp.Oscillator;
const Mixer = skydsp.Mixer;
const c = skydsp.config;
const MonoBuffer = skydsp.AudioBuffer(.{ .num_channels = 1 });
const OutputBuffer = skydsp.AudioBuffer(.{});
const parse_args = ArgsMod.parse_args;
const Arguments = ArgsMod.Arguments;
const print_help = ArgsMod.print_help;

pub fn main(init: std.process.Init) !void {
    var debug_alloc: std.heap.DebugAllocator(.{}) = .init;
    defer _ = debug_alloc.deinit();
    const allocator = debug_alloc.allocator();
    errdefer print_help(init.io);

    const arguments: *Arguments = try parse_args(init, allocator);
    defer arguments.deinit();

    const num_waves = arguments.oscillators.items.len;
    const wave_buffers = try allocator.alloc(MonoBuffer, num_waves);
    defer allocator.free(wave_buffers);
    @memset(wave_buffers, .{});

    std.debug.assert(c.sample_rate == 48000);
    std.debug.print("File length in seconds: {d}\n", .{arguments.file_length});
    std.debug.assert(arguments.file_length == 10);
    const required_samples: usize = @as(usize, c.sample_rate) * arguments.file_length;

    var wav_file: WavFile = .{};
    try wav_file.open(init.io, arguments.output_file, required_samples);
    defer wav_file.close();

    var i: usize = 0;
    var out_buffer: OutputBuffer = .{};
    while (i < required_samples) : (i += c.block_size) {
        out_buffer = .{};
        fillWaveBuffers(wave_buffers, arguments.oscillators);
        mixWaves(wave_buffers, &out_buffer);
        try wav_file.appendFile(std.mem.sliceAsBytes(&out_buffer.buffer));
    }

    std.debug.print("Output written to {s}\n", .{arguments.output_file});
}

fn fillWaveBuffers(wave_buffers: []MonoBuffer, oscillators: std.ArrayList(Oscillator)) void {
    for (oscillators.items, 0..) |*osc, j| {
        osc.fillSamples(&wave_buffers[j]);
    }
}

fn mixWaves(wave_buffers: []const MonoBuffer, out_buffer: *OutputBuffer) void {
    if (c.output_channels == 1) {
        for (wave_buffers) |*src| {
            Mixer.mix(
                1,
                out_buffer,
                src,
                out_buffer,
                std.math.maxInt(i16),
                std.math.maxInt(i16),
            );
        }
    } else if (c.output_channels == 2) {
        var mono_mix: MonoBuffer = .{};
        for (wave_buffers) |*src| {
            Mixer.mix(
                1,
                &mono_mix,
                src,
                &mono_mix,
                std.math.maxInt(i16),
                std.math.maxInt(i16),
            );
        }
        skydsp.Adapter.monoToStereo(&mono_mix, out_buffer);
    } else {
        @compileError("Unsupported output_channels count in CLI");
    }
}
