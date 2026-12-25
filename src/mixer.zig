const std = @import("std");
const DspConfig = @import("config.zig").DspConfig;
const AudioBuffer = @import("audio_buffer.zig").AudioBuffer;

// Assumes input and output sources have the same number of channels and sample data type
// Use provided converters prior to this function if this is not the case.
pub fn Mixer(comptime c: DspConfig) type {
    const Sample = c.Sample;
    const block_size = c.block_size;

    const min: Sample = if (Sample == f32) -1.0 else std.math.minInt(Sample);
    const max: Sample = if (Sample == f32) 1.0 else std.math.maxInt(Sample);
    const vec_len = std.simd.suggestVectorLength(Sample) orelse 4;
    const Vec = @Vector(vec_len, Sample);

    return struct {
        pub fn BufferType(comptime num_channels: u8) type {
            return AudioBuffer(.{
                .Sample = Sample,
                .block_size = block_size,
                .num_channels = num_channels,
                .channel_format = c.channel_format,
            });
        }

        pub fn mix(
            comptime num_channels: u8, // Number of channels per source, all buffers must be same size.
            in1: *const BufferType(num_channels),
            in2: *const BufferType(num_channels),
            out: *BufferType(num_channels),
            vol1: u16, // Volume for input source 1
            vol2: u16, // Volume for input source 2
        ) void {
            const len = in1.buffer.len;
            var i: usize = 0;
            switch (@typeInfo(Sample)) {
                .int => {
                    // Upcast the integer so we can scale it down later.
                    // This allows us to reduce peaking when both sources are >50% amplitude.
                    const ScaleType = if (Sample == i32) i64 else i32;
                    const scaled_vec_len = std.simd.suggestVectorLength(ScaleType) orelse 4;
                    const ScaledVec = @Vector(scaled_vec_len, ScaleType);

                    // Pre-splat scalars into vectors for SIMD math
                    const shift_vec: ScaledVec = @splat(8); // For dividing volume by 256
                    const min_vec: ScaledVec = @splat(min);
                    const max_vec: ScaledVec = @splat(max);

                    while (i + scaled_vec_len <= len) : (i += scaled_vec_len) {
                        const in_vec1: ScaledVec = in1.buffer[i..][0..scaled_vec_len].*;
                        const in_vec2: ScaledVec = in2.buffer[i..][0..scaled_vec_len].*;

                        const scaled1 = (in_vec1 * @as(ScaledVec, @splat(vol1))) >> shift_vec;
                        const scaled2 = (in_vec2 * @as(ScaledVec, @splat(vol2))) >> shift_vec;
                        const sum = scaled1 + scaled2;

                        const clamped = std.math.clamp(sum, min_vec, max_vec);
                        out.buffer[i..][0..scaled_vec_len].* = @as(@Vector(scaled_vec_len, Sample), @intCast(clamped));
                    }

                    // Scalar Remainder
                    while (i < len) : (i += 1) {
                        const sum = ((@as(ScaleType, in1.buffer[i]) * vol1) + (@as(ScaleType, in2.buffer[i]) * vol2)) >> 8;
                        out.buffer[i] = @intCast(std.math.clamp(sum, min, max));
                    }
                },
                .float => {
                    const vol1_f32 = @as(Sample, @floatFromInt(vol1)) / 256.0;
                    const vol1_vec: Vec = @splat(vol1_f32);
                    const vol2_f32 = @as(Sample, @floatFromInt(vol2)) / 256.0;
                    const vol2_vec: Vec = @splat(vol2_f32);

                    while (i + vec_len <= len) : (i += vec_len) {
                        const in_vec1: Vec = in1.buffer[i..][0..vec_len].*;
                        const in_vec2: Vec = in2.buffer[i..][0..vec_len].*;
                        const sum = (in_vec1 * vol1_vec) + (in_vec2 * vol2_vec);
                        out.buffer[i..][0..vec_len].* = std.math.clamp(sum, @as(Vec, @splat(min)), @as(Vec, @splat(max)));
                    }

                    while (i < len) : (i += 1) {
                        const sum = (in1.buffer[i] * vol1_f32) + (in2.buffer[i] * vol2_f32);
                        out.buffer[i] = std.math.clamp(sum, min, max);
                    }
                },
                else => unreachable,
            }
        }
    };
}
