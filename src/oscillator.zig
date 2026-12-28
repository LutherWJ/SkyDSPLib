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

        pub fn fillSamples(self: *@This(), out: *MonoBuffer) void {
            var i: usize = 0;
            switch (self.wave_shape) {
                .sine => {
                    switch (@typeInfo(Sample)) {
                        .float => {
                            const frac_mask: u32 = (@as(u32, 1) << frac_bits) - 1;
                            const inv_frac_scale: f32 = 1.0 / @as(f32, @floatFromInt(@as(u32, 1) << frac_bits));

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
                            const frac_mask: u32 = (@as(u32, 1) << frac_bits) - 1;
                            const half_step: i64 = @as(i64, 1) << (frac_bits - 1);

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
                    var phase_vec: VecU32 = undefined;
                    inline for (0..vec_len_32) |lane| {
                        phase_vec[lane] = self.phase +% (self.phase_inc *% @as(u32, lane));
                    }

                    while (i + vec_len_32 < block_size) : (i += vec_len_32) {
                        const results = phase_vec < threshold_vec;
                        out.buffer[i..][0..vec_len_32].* = @select(Sample, results, min_vec, max_vec);
                        self.phase +%= self.phase_inc *% vec_len_32;
                    }

                    // Scalar remainder
                    while (i < block_size) : (i += 1) {
                        out.buffer[i] = if (self.phase < threshold) min else max;
                        self.phase +%= self.phase_inc;
                    }
                },
                .triangle => {
                    while (i < block_size) : (i += 1) {
                        switch (@typeInfo(Sample)) {
                            .float => {
                                const phase64: f64 = @floatFromInt(self.phase);
                                const min64: f64 = @floatCast(min);
                                const max64: f64 = @floatCast(max);
                                const result64: f64 = min64 + ((phase64 * (max64 - min64)) / threshold);
                                const clamped: Sample = @floatCast(std.math.clamp(result64, min, max));
                                out.buffer[i] = clamped;
                            },
                            .int => {
                                const phase64: i64 = @intCast(self.phase);
                                const min64: i64 = @intCast(min);
                                const max64: i64 = @intCast(max);
                                const result64: i64 = min64 + @divTrunc((phase64 * (max64 - min64)), threshold);
                                const clamped: Sample = @intCast(std.math.clamp(result64, min, max));
                                out.buffer[i] = clamped;
                            },
                            else => unreachable,
                        }
                        self.phase +%= self.phase_inc;
                    }
                },
                .sawtooth => {
                    while (i < block_size) : (i += 1) {
                        out.buffer[i] = if (i > threshold) min else switch (@typeInfo(Sample)) {
                            .float => blk: {
                                const phase64: f64 = @floatFromInt(self.phase);
                                const min64: f64 = @floatCast(min);
                                const max64: f64 = @floatCast(max);
                                const result64: f64 = min64 + ((phase64 * (max64 - min64)) / threshold);
                                const clamped: Sample = @floatCast(std.math.clamp(result64, min, max));
                                break :blk clamped;
                            },
                            .int => blk: {
                                const phase64: i64 = @intCast(self.phase);
                                const min64: i64 = @intCast(min);
                                const max64: i64 = @intCast(max);
                                const result64: i64 = min64 + @divTrunc((phase64 * (max64 - min64)), threshold);
                                const clamped: Sample = @intCast(std.math.clamp(result64, min, max));
                                break :blk clamped;
                            },
                            else => unreachable,
                        };
                        self.phase +%= self.phase_inc;
                    }
                },
            }
        }
    };
}

test "Oscillator fills MonoBuffer" {
    const test_cfg: DspConfig = .{};
    const Osc = Oscillator(test_cfg);
    var o: Osc = .{};
    o.setWaveDefinition(.triangle, 1200);
    var buf: Osc.MonoBuffer = .{};
    o.fillSamples(&buf);
    try std.testing.expectEqual(@as(u8, 1), buf.num_channels);
    try std.testing.expectEqual(@as(usize, test_cfg.block_size), buf.block_size);
}
