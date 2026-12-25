const std = @import("std");
const config = @import("config.zig");
const DspConfig = config.DspConfig;
pub const ChannelFormat = config.ChannelFormat;
const project_config: DspConfig = .{};

pub const AudioBufferConfig = struct {
    channel_format: ChannelFormat = project_config.channel_format,
    Sample: type = project_config.Sample,
    block_size: usize = project_config.block_size,
    num_channels: u8 = project_config.output_channels,
};

// Metadata wrapper for audio buffers. Defaults to project config if parameters left empty.
pub fn AudioBuffer(comptime c: AudioBufferConfig) type {
    const capacity = c.block_size * c.num_channels;
    const T = c.Sample;

    return struct {
        buffer: [capacity]T = @splat(0),
        comptime num_channels: u8 = c.num_channels,
        comptime block_size: usize = c.block_size,
        comptime sample_format: type = T,
        comptime channel_format: ChannelFormat = c.channel_format,
    };
}
