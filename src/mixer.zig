const std = @import("std");

// Assumes input and output sources have the same number of channels and sample data type
// Use provided converters prior to this function if this is not the case.
pub fn Mixer(
    comptime Sample: type,
    comptime num_channels: usize,
    comptime block_size: usize,
) type {
    if (!(Sample == i16 or Sample == i24 or Sample == i32 or Sample == f32)) {
        @compileError("Mixer was initialized with invalid sample type: " ++ @typeName(Sample) ++ "\nValid types include i16, i24, i32 and f32\n");
    }
    if (!std.math.isPowerOfTwo(block_size)) {
        @compileError("Mixer initialized with non power of two block size\n");
    }

    return struct {
        const vec_len = std.simd.suggestVectorLength(Sample) orelse 4;
        const Vec = @Vector(vec_len, Sample);

        pub fn mix(in1: [num_channels][]const Sample, in2: [num_channels][]const Sample, out: [num_channels][]Sample, vol_mult: u16) void {
            for (0..num_channels) |ch| {
                var i: usize = 0;

                switch (Sample) {
                    i16, i24, i32 => {
                        // Upcast the integer so we can scale it down later. This allows us to scale it down later.
                        // This allows us to reduce peaking when both sources are >50% amplitude.
                        const ScaleType = if (Sample == i32) i64 else i32;
                        const scaled_vec_len = std.simd.suggestVectorLength(ScaleType) orelse 4;
                        const InVec = @Vector(scaled_vec_len, Sample);
                        const ScaledVec = @Vector(scaled_vec_len, ScaleType);

                        // Pre-splat scalars into vectors for SIMD math
                        const vol_vec: ScaledVec = @splat(vol_mult);
                        const shift_vec: ScaledVec = @splat(8);
                        const min_vec: ScaledVec = @splat(std.math.minInt(Sample));
                        const max_vec: ScaledVec = @splat(std.math.maxInt(Sample));

                        while (i + scaled_vec_len <= block_size) : (i += scaled_vec_len) {
                            const in_vec1: InVec = in1[ch][i..][0..scaled_vec_len].*;
                            const in_vec2: InVec = in2[ch][i..][0..scaled_vec_len].*;

                            const sum = @as(ScaledVec, in_vec1) + @as(ScaledVec, in_vec2);
                            const scaled = (sum * vol_vec) >> shift_vec;

                            const clamped = std.math.clamp(scaled, min_vec, max_vec);

                            out[ch][i..][0..scaled_vec_len].* = @intCast(clamped);
                        }

                        // Scalar Remainder
                        while (i < block_size) : (i += 1) {
                            const sum = @as(ScaleType, in1[ch][i]) + @as(ScaleType, in2[ch][i]);
                            const scaled = (sum * vol_mult) >> 8;
                            out[ch][i] = @intCast(std.math.clamp(scaled, std.math.minInt(Sample), std.math.maxInt(Sample)));
                        }
                    },
                    f32 => {
                        const vol_f32 = @as(f32, @floatFromInt(vol_mult)) / 256.0;
                        const vol_vec: Vec = @splat(vol_f32);

                        while (i + vec_len <= block_size) : (i += vec_len) {
                            const in_vec1: Vec = in1[ch][i..][0..vec_len].*;
                            const in_vec2: Vec = in2[ch][i..][0..vec_len].*;
                            out[ch][i..][0..vec_len].* = (in_vec1 + in_vec2) * vol_vec;
                        }

                        while (i < block_size) : (i += 1) {
                            out[ch][i] = (in1[ch][i] + in2[ch][i]) * vol_f32;
                        }
                    },
                }
            }
        }
    };
}
