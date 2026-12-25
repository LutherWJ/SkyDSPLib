const std = @import("std");
const DspConfig = @import("config.zig").DspConfig;

pub fn Equalizer(comptime c: DspConfig) type {
    _ = c;
    return struct {};
}
