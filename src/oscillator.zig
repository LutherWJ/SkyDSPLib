const std = @import("std");
const DspConfig = @import("config.zig").DspConfig;
const AudioBuffer = @import("audio_buffer.zig").AudioBuffer;

pub const WaveShape = enum { sine, square, triangle, sawtooth };

// TODO Everything works fine but the phase is innacurate causing slight drift.
// consider adding pulse as a wave type.
// Lacks SIMD

pub fn Oscillator(comptime c: DspConfig) type {
    const Sample = c.Sample;
    const sample_rate = c.sample_rate;
    const block_size = c.block_size;

    const min: Sample = if (Sample == f32) -1.0 else std.math.minInt(Sample);
    const max: Sample = if (Sample == f32) 1.0 else std.math.maxInt(Sample);

    // Compile time generated lookup table for sine waves
    const table_bits = 10;
    const table_size = 1 << table_bits; // 1024 entries
    const frac_bits = 32 - table_bits; // 22 fractional bits
    const threshold = 0x8000_0000; // Halfway point in the phase that marks whether its low or high

    // SIMD typedefs
    const vec_len_32 = std.simd.suggestVectorLength(u32) orelse 4;
    const VecSample = @Vector(vec_len_32, Sample);
    const VecU32 = @Vector(vec_len_32, u32);
    const VecF32 = @Vector(vec_len_32, f32);
    const VecF64 = @Vector(vec_len_32, f64);
    const VecI64 = @Vector(vec_len_32, i64);
    const VecShiftU32 = @Vector(vec_len_32, std.math.Log2Int(u32));
    const VecShiftI64 = @Vector(vec_len_32, std.math.Log2Int(i64));

    // Vectorized versions of above constants
    const threshold_vec: VecU32 = @splat(threshold);
    const min_vec: VecSample = @splat(min);
    const max_vec: VecSample = @splat(max);

    // Precompute one sine cycle at compile time for the target Sample type
    const sine_lut: [table_size + 1]Sample = blk: {
        @setEvalBranchQuota(table_size * 10);
        var table: [table_size + 1]Sample = undefined;

        for (0..table_size) |i| {
            const angle = (@as(f64, @floatFromInt(i)) / @as(f64, table_size)) * std.math.tau;
            const s = @sin(angle);

            table[i] = switch (@typeInfo(Sample)) {
                .float => @floatCast(s),
                .int => blk_int: {
                    const max_amp = std.math.maxInt(Sample);
                    break :blk_int @intFromFloat(@round(s * @as(f64, @floatFromInt(max_amp))));
                },
                else => @compileError("Unsupported sample type"),
            };
        }
        // Guard sample so `lut[idx + 1]` wraps seamlessly without a branch
        table[table_size] = table[0];
        break :blk table;
    };

    return struct {
        pub const MonoBuffer = AudioBuffer(.{
            .Sample = Sample,
            .block_size = block_size,
            .num_channels = 1,
            .channel_format = c.channel_format,
        });

        phase: u32 = 0,
        phase_inc: u32 = 0,
        wave_shape: WaveShape = .sine,

        pub fn setWaveDefinition(self: *@This(), shape: WaveShape, frequency: u32) void {
            self.wave_shape = shape;
            const numerator: u64 = (@as(u64, frequency) << 32) + (sample_rate / 2);
            self.phase_inc = @intCast(numerator / sample_rate);
        }

        /// Builds the initial SIMD phase vector from `phase` and `phase_inc`.
        fn initPhaseVec(phase: u32, phase_inc: u32) VecU32 {
            var phase_vec: VecU32 = undefined;
            inline for (0..vec_len_32) |lane| {
                phase_vec[lane] = phase +% (phase_inc *% @as(u32, lane));
            }
            return phase_vec;
        }

        /// Computes a clamped linear ramp across `phase_vec` for triangle/sawtooth waves.
        fn computeRampVec(phase_vec: VecU32) VecSample {
            return switch (@typeInfo(Sample)) {
                .float => blk: {
                    const min64: VecF64 = @splat(@as(f64, @floatCast(min)));
                    const max64: VecF64 = @splat(@as(f64, @floatCast(max)));
                    const threshold64: VecF64 = @splat(@as(f64, @floatFromInt(threshold)));
                    const phase64: VecF64 = @floatFromInt(phase_vec);
                    const result64: VecF64 = min64 + ((phase64 * (max64 - min64)) / threshold64);
                    break :blk @floatCast(@min(@max(result64, min64), max64));
                },
                .int => blk: {
                    const min64: VecI64 = @splat(@as(i64, @intCast(min)));
                    const max64: VecI64 = @splat(@as(i64, @intCast(max)));
                    const threshold64: VecI64 = @splat(@as(i64, threshold));
                    const phase64: VecI64 = @intCast(phase_vec);
                    const result64: VecI64 = min64 + @divTrunc(phase64 * (max64 - min64), threshold64);
                    break :blk @intCast(@min(@max(result64, min64), max64));
                },
                else => unreachable,
            };
        }

        /// Computes a clamped scalar linear ramp for remainder samples.
        fn computeRampScalar(phase: u32) Sample {
            return switch (@typeInfo(Sample)) {
                .float => blk: {
                    const phase64: f64 = @floatFromInt(phase);
                    const min64: f64 = @floatCast(min);
                    const max64: f64 = @floatCast(max);
                    const result64: f64 = min64 + ((phase64 * (max64 - min64)) / threshold);
                    break :blk @floatCast(std.math.clamp(result64, min, max));
                },
                .int => blk: {
                    const phase64: i64 = @intCast(phase);
                    const min64: i64 = @intCast(min);
                    const max64: i64 = @intCast(max);
                    const result64: i64 = min64 + @divTrunc((phase64 * (max64 - min64)), threshold);
                    break :blk @intCast(std.math.clamp(result64, min, max));
                },
                else => unreachable,
            };
        }

        pub fn fillSamples(self: *@This(), out: *MonoBuffer) void {
            var i: usize = 0;
            var phase_vec = initPhaseVec(self.phase, self.phase_inc);
            const phase_step_vec: VecU32 = @splat(self.phase_inc *% @as(u32, vec_len_32));
            const phase_step_scalar: u32 = self.phase_inc *% @as(u32, vec_len_32);

            switch (self.wave_shape) {
                .sine => {
                    const frac_mask: u32 = (@as(u32, 1) << frac_bits) - 1;
                    const frac_mask_vec: VecU32 = @splat(frac_mask);
                    const frac_bits_u32_vec: VecShiftU32 = @splat(frac_bits);

                    switch (@typeInfo(Sample)) {
                        .float => {
                            const inv_frac_scale: f32 = 1.0 / @as(f32, @floatFromInt(@as(u32, 1) << frac_bits));
                            const inv_frac_scale_vec: VecF32 = @splat(inv_frac_scale);

                            while (i + vec_len_32 <= block_size) : (i += vec_len_32) {
                                const idx_vec = phase_vec >> frac_bits_u32_vec;
                                const frac_vec = @as(VecF32, @floatFromInt(phase_vec & frac_mask_vec)) * inv_frac_scale_vec;

                                var a: VecF32 = undefined;
                                var b: VecF32 = undefined;
                                inline for (0..vec_len_32) |lane| {
                                    const idx = idx_vec[lane];
                                    a[lane] = sine_lut[idx];
                                    b[lane] = sine_lut[idx + 1];
                                }

                                out.buffer[i..][0..vec_len_32].* = a + frac_vec * (b - a);
                                phase_vec +%= phase_step_vec;
                                self.phase +%= phase_step_scalar;
                            }

                            while (i < block_size) : (i += 1) {
                                const idx = self.phase >> frac_bits;
                                const frac = @as(f32, @floatFromInt(self.phase & frac_mask)) * inv_frac_scale;
                                const a = sine_lut[idx];
                                const b = sine_lut[idx + 1];
                                out.buffer[i] = a + frac * (b - a);
                                self.phase +%= self.phase_inc;
                            }
                        },
                        .int => {
                            const half_step: i64 = @as(i64, 1) << (frac_bits - 1);
                            const half_step_vec: VecI64 = @splat(half_step);
                            const frac_bits_i64_vec: VecShiftI64 = @splat(frac_bits);

                            while (i + vec_len_32 <= block_size) : (i += vec_len_32) {
                                const idx_vec = phase_vec >> frac_bits_u32_vec;
                                const frac_int_vec: VecI64 = @intCast(phase_vec & frac_mask_vec);

                                var a: VecI64 = undefined;
                                var b: VecI64 = undefined;
                                inline for (0..vec_len_32) |lane| {
                                    const idx = idx_vec[lane];
                                    a[lane] = sine_lut[idx];
                                    b[lane] = sine_lut[idx + 1];
                                }

                                const interp = ((b - a) * frac_int_vec + half_step_vec) >> frac_bits_i64_vec;
                                out.buffer[i..][0..vec_len_32].* = @as(VecSample, @intCast(a + interp));
                                phase_vec +%= phase_step_vec;
                                self.phase +%= phase_step_scalar;
                            }

                            while (i < block_size) : (i += 1) {
                                const idx = self.phase >> frac_bits;
                                const frac_int: i64 = @intCast(self.phase & frac_mask);

                                const a: i64 = sine_lut[idx];
                                const b: i64 = sine_lut[idx + 1];

                                const interp = ((b - a) * frac_int + half_step) >> frac_bits;
                                out.buffer[i] = @intCast(a + interp);

                                self.phase +%= self.phase_inc;
                            }
                        },
                        else => unreachable,
                    }
                },
                .square => {
                    while (i + vec_len_32 <= block_size) : (i += vec_len_32) {
                        const results = phase_vec < threshold_vec;
                        out.buffer[i..][0..vec_len_32].* = @select(Sample, results, min_vec, max_vec);
                        phase_vec +%= phase_step_vec;
                        self.phase +%= phase_step_scalar;
                    }

                    while (i < block_size) : (i += 1) {
                        out.buffer[i] = if (self.phase < threshold) min else max;
                        self.phase +%= self.phase_inc;
                    }
                },
                .triangle => {
                    while (i + vec_len_32 <= block_size) : (i += vec_len_32) {
                        out.buffer[i..][0..vec_len_32].* = computeRampVec(phase_vec);
                        phase_vec +%= phase_step_vec;
                        self.phase +%= phase_step_scalar;
                    }

                    while (i < block_size) : (i += 1) {
                        out.buffer[i] = computeRampScalar(self.phase);
                        self.phase +%= self.phase_inc;
                    }
                },
                .sawtooth => {
                    while (i + vec_len_32 <= block_size) : (i += vec_len_32) {
                        const ramp_vec = computeRampVec(phase_vec);
                        out.buffer[i..][0..vec_len_32].* = @select(Sample, phase_vec > threshold_vec, min_vec, ramp_vec);
                        phase_vec +%= phase_step_vec;
                        self.phase +%= phase_step_scalar;
                    }

                    while (i < block_size) : (i += 1) {
                        out.buffer[i] = if (self.phase > threshold) min else computeRampScalar(self.phase);
                        self.phase +%= self.phase_inc;
                    }
                },
            }
        }
    };
}

test "Oscillator fills MonoBuffer across wave shapes" {
    const test_cfg: DspConfig = .{};
    const Osc = Oscillator(test_cfg);
    inline for (.{ WaveShape.sine, WaveShape.square, WaveShape.triangle, WaveShape.sawtooth }) |shape| {
        var o: Osc = .{};
        o.setWaveDefinition(shape, 1200);
        var buf: Osc.MonoBuffer = .{};
        o.fillSamples(&buf);
        try std.testing.expectEqual(@as(u8, 1), buf.num_channels);
        try std.testing.expectEqual(@as(usize, test_cfg.block_size), buf.block_size);
    }
}
