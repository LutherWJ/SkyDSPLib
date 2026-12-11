const std = @import("std");
const build_options = @import("build_options");
const RingBufferMod = @import("ring_buffer.zig");
const MixerMod = @import("mixer.zig");
const OscillatorMod = @import("oscillator.zig");
const ConverterMod = @import("converter.zig");

pub const SampleFormat = @TypeOf(build_options.sample_format);

pub fn sampleTypeFromEnum(comptime fmt: SampleFormat) type {
    return switch (fmt) {
        .i16 => i16,
        .i24 => i24,
        .i32 => i32,
        .f32 => f32,
    };
}

const DspConfig = struct {
    comptime Sample: type = sampleTypeFromEnum(build_options.sample_format),
    comptime sample_rate: usize = build_options.sample_rate,
    comptime block_size: usize = build_options.block_size,
    comptime output_channels: u16 = build_options.output_channels,
};
pub const config: DspConfig = .{};

pub const WaveShape = OscillatorMod.WaveShape;
pub const RingBuffer = RingBufferMod.RingBuffer;
pub const Mixer = MixerMod.Mixer(config.Sample, config.block_size);
pub const Oscillator = OscillatorMod.Oscillator(config.Sample, config.sample_rate, config.block_size);
pub const Adapter = ConverterMod.Adapter(config.Sample, config.block_size);
