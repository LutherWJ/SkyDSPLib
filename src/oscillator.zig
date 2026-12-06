const std = @import("std");

pub const WaveShape = enum { sine, square, triangle, sawtooth };

// TODO Everything works fine but the phase is innacurate causing slight drift.
// Also consider adding pulse as a wave type.

pub fn Oscillator(comptime block_size: usize, comptime sample_rate: usize, comptime Sample: type) type {
    const min: Sample = if (Sample == f32) -1.0 else std.math.minInt(Sample);
    const max: Sample = if (Sample == f32) 1.0 else std.math.maxInt(Sample);

    // Compile time generated lookup table for sine waves
    const table_bits = 10;
    const table_size = 1 << table_bits; // 1024 entries
    const frac_bits = 32 - table_bits; // 22 fractional bits
    const threshold = 0x8000_0000; // Halfway point in the phase that marks whether its low or high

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
        phase: u32 = 0,
        phase_inc: u32 = 0,

        pub fn setFrequency(self: *@This(), frequency: u32) void {
            const numerator: u64 = (@as(u64, frequency) << 32) + (sample_rate / 2);
            self.phase_inc = @intCast(numerator / sample_rate);
        }

        pub fn fillSamples(self: *@This(), comptime wave_shape: WaveShape, out: *[block_size]Sample) void {
            var i: usize = 0;
            switch (wave_shape) {
                .sine => {
                    while (i < block_size) : (i += 1) {
                        const idx = self.phase >> frac_bits;
                        out[i] = sine_lut[idx];
                        self.phase +%= self.phase_inc;
                    }
                },
                .square => {
                    while (i < block_size) : (i += 1) {
                        out[i] = if (self.phase < threshold) min else max;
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
                                out[i] = clamped;
                            },
                            .int => {
                                const phase64: i64 = @intCast(self.phase);
                                const min64: i64 = @intCast(min);
                                const max64: i64 = @intCast(max);
                                const result64: i64 = min64 + @divTrunc((phase64 * (max64 - min64)), threshold);
                                const clamped: Sample = @intCast(std.math.clamp(result64, min, max));
                                out[i] = clamped;
                            },
                            else => unreachable,
                        }
                        self.phase +%= self.phase_inc;
                    }
                },
                .sawtooth => {
                    while (i < block_size) : (i += 1) {
                        out[i] = if (i > threshold) min else switch (@typeInfo(Sample)) {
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

inline fn u32ToSample(comptime Sample: type, value: u32) Sample {
    return switch (Sample) {
        i16 => {},
        i24 => {},
        i32 => value,
        f32 => {},
    };
}

test "Print Oscillation" {
    const sample_rate = 48_000;
    const freq = 1200;
    const block_size = 64;
    const Sample = f32;
    var phase_sim: u32 = 0;

    var o: Oscillator(block_size, sample_rate, Sample) = .{};
    o.setFrequency(freq);
    var buf: [block_size]Sample = undefined;
    o.fillSamples(.triangle, &buf);
    for (0..block_size) |i| {
        std.debug.print("{d}: {d}\n", .{ i, buf[i] });
        phase_sim +%= o.phase_inc;
    }
}
