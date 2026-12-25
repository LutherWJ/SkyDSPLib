const build_options = @import("build_options");

pub const ChannelFormat = enum {
    interleaved,
    planar,
};

pub fn channelFormatFromEnum(comptime fmt: @TypeOf(build_options.channel_format)) ChannelFormat {
    return switch (fmt) {
        .interleaved => .interleaved,
        .planar => .planar,
    };
}

const SampleFormat = @TypeOf(build_options.sample_format);
pub fn sampleTypeFromEnum(comptime fmt: SampleFormat) type {
    return switch (fmt) {
        .i16 => i16,
        .i24 => i24,
        .i32 => i32,
        .f32 => f32,
    };
}

pub const DspConfig = struct {
    comptime Sample: type = sampleTypeFromEnum(build_options.sample_format),
    comptime sample_rate: usize = build_options.sample_rate,
    comptime block_size: usize = build_options.block_size,
    comptime output_channels: u8 = build_options.output_channels,
    comptime channel_format: ChannelFormat = channelFormatFromEnum(build_options.channel_format),
};
