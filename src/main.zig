const std = @import("std");
const DSP = @import("root").SkyZigAudioLib;
const Io = std.Io;

const SkyZigAudioLib = @import("SkyZigAudioLib");

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    _ = io;
    const sample_rate = 44_100;
    const block_size = 64;
    var oscillator: DSP.Oscillator(block_size, sample_rate, f32) = .{};
    var buf: [block_size]f32 = undefined;
    while (true) {
        oscillator.setFrequency(150);
        oscillator.fillSamples(.sine, &buf);
    }
}
