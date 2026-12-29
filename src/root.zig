const std = @import("std");
const AudioBufferMod = @import("audio_buffer.zig");
const MixerMod = @import("mixer.zig");
const OscillatorMod = @import("oscillator.zig");
const ConverterMod = @import("converter.zig");
const EqualizerMod = @import("equalizer.zig");
pub const DspConfig = @import("config.zig").DspConfig;
pub const config: DspConfig = .{};
pub const ChannelFormat = AudioBufferMod.ChannelFormat;
pub const AudioBufferConfig = AudioBufferMod.AudioBufferConfig;
pub const AudioBuffer = AudioBufferMod.AudioBuffer;
pub const WaveShape = OscillatorMod.WaveShape;
pub const FilterType = EqualizerMod.FilterType;
pub const Mixer = MixerMod.Mixer(config);
pub const Oscillator = OscillatorMod.Oscillator(config);
pub const Adapter = ConverterMod.Adapter(config);
pub const Equalizer = EqualizerMod.Equalizer(config);

test {
    _ = AudioBufferMod;
    _ = MixerMod;
    _ = OscillatorMod;
    _ = ConverterMod;
    _ = EqualizerMod;
}
