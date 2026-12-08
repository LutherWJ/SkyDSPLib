const std = @import("std");
const skydsp = @import("skydsp");

pub fn main() void {
    const c: skydsp.DspConfig = .{};
    var oscillator: skydsp.Oscillator = .{};

    var buf1: [c.block_size]c.Sample = undefined;
    oscillator.setFrequency(150);
    oscillator.fillSamples(.sine, &buf1);

    var buf2: [c.block_size]c.Sample = undefined;
    oscillator.setFrequency(1000);
    oscillator.fillSamples(.sine, &buf2);

    const volume: u16 = @intFromFloat(@round(std.math.maxInt(u16) * 0.75));
    var out_buf: [c.block_size]c.Sample = undefined;
    skydsp.Mixer.mix(
        1,
        &buf1,
        &buf2,
        &out_buf,
        volume,
        volume,
    );

    for (0..out_buf.len) |i| {
        std.debug.print("{d}:\t{d}\n", .{ i, out_buf[i] });
    }
}
