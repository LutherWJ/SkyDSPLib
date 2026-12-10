const std = @import("std");
const skydsp = @import("skydsp");
const ArgsMod = @import("args.zig");
const WavMod = @import("wav.zig");
const WavFile = WavMod.WavFile;
const Oscillator = skydsp.Oscillator;
const Mixer = skydsp.Mixer;
const c: skydsp.DspConfig = .{};
const parse_args = ArgsMod.parse_args;
const Arguments = ArgsMod.Arguments;
const print_help = ArgsMod.print_help;
const OscillatorNode = ArgsMod.OscillatorNode;

pub fn main(init: std.process.Init) !void {
    var debug_alloc: std.heap.DebugAllocator(.{}) = .init;
    defer _ = debug_alloc.deinit();
    const allocator = debug_alloc.allocator();
    errdefer print_help(init.io);

    const arguments: *Arguments = try parse_args(init, allocator);
    defer arguments.deinit();

    const num_waves = arguments.oscillators.len();
    var wave_buffers: []c.Sample = try allocator.alloc(c.Sample, c.block_size * num_waves);
    defer allocator.free(wave_buffers);

    const num_channels = 1;

    var wav_file: WavFile = .{};
    try wav_file.open(init.io, arguments.output_file);
    defer wav_file.close();

    const required_samples: usize = @divCeil((c.sample_rate * arguments.file_length_ms), 1000);

    var i: usize = 0;
    while (i < required_samples) : (i += c.block_size) {
        fillWaveBuffers(wave_buffers, arguments.oscillators);

        var out_buffer: [num_channels][c.block_size]c.Sample = @splat(@splat(0));
        var j: usize = 0;
        while (j < wave_buffers.len) : (j += c.block_size) {
            const src: *[num_channels][c.block_size]c.Sample = @ptrCast(wave_buffers[i .. i + c.block_size]);
            Mixer.mix(
                num_channels,
                &out_buffer,
                src,
                &out_buffer,
                std.math.maxInt(i16),
                std.math.maxInt(i16),
            );
        }

        try wav_file.appendFile(std.mem.sliceAsBytes(&out_buffer));
    }

    std.debug.print("Output written to {s}\n", .{arguments.output_file});
}

fn fillWaveBuffers(wave_buffers: []c.Sample, oscillators: std.SinglyLinkedList) void {
    var i: usize = 0;
    var it = oscillators.first;
    while (it) |node| {
        const oNode: *OscillatorNode = @fieldParentPtr("node", node);
        var oscillator = oNode.oscillator;
        oscillator.fillSamples(wave_buffers[i .. i + c.block_size]);
        it = node.next;
        i += c.block_size;
    }
}
