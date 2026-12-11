const std = @import("std");
const skydsp = @import("skydsp");
const ArgsMod = @import("args.zig");
const WavMod = @import("wav.zig");
const WavFile = WavMod.WavFile;
const Oscillator = skydsp.Oscillator;
const Mixer = skydsp.Mixer;
const c = skydsp.config;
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
    const wave_buffers: []c.Sample = try allocator.alloc(c.Sample, c.block_size * num_waves);
    defer allocator.free(wave_buffers);

    std.debug.assert(c.sample_rate == 48000);
    std.debug.print("File length in seconds: {d}\n", .{arguments.file_length});
    std.debug.assert(arguments.file_length == 10);
    const required_samples: usize = @as(usize, c.sample_rate) * arguments.file_length;

    var wav_file: WavFile = .{};
    try wav_file.open(init.io, arguments.output_file, required_samples);
    defer wav_file.close();

    var i: usize = 0;
    var out_buffer: [c.output_channels][c.block_size]c.Sample = @splat(@splat(0));
    while (i < required_samples) : (i += c.block_size) {
        fillWaveBuffers(wave_buffers, arguments.oscillators);
        try mixWaves(wave_buffers, &out_buffer);
        try wav_file.appendFile(std.mem.sliceAsBytes(&out_buffer));
    }

    std.debug.print("Output written to {s}\n", .{arguments.output_file});
}

fn fillWaveBuffers(wave_buffers: []c.Sample, oscillators: std.ArrayList(Oscillator)) void {
    var i: usize = 0;
    for (0..oscillators.items.len) |j| {
        oscillators.items[j].fillSamples(wave_buffers[i .. i + c.block_size]);
        i += c.block_size;
    }
}

fn mixWaves(wave_buffers: []c.Sample, out_buffer: *[c.output_channels][c.block_size]c.Sample) !void {
    const num_channels = c.output_channels;
    var i: usize = 0;
    while (i < wave_buffers.len) : (i += c.block_size) {
        const src: *[num_channels][c.block_size]c.Sample = @ptrCast(wave_buffers[i .. i + c.block_size]);
        Mixer.mix(
            num_channels,
            out_buffer,
            src,
            out_buffer,
            std.math.maxInt(i16),
            std.math.maxInt(i16),
        );
    }
}
