const std = @import("std");
const DspConfig = @import("config.zig").DspConfig;
const AudioBuffer = @import("audio_buffer.zig").AudioBuffer;

pub const FilterType = enum {
    lowpass,
    highpass,
    bandpass,
    notch,
    allpass,
    peaking,
    low_shelf,
    high_shelf,
};

pub fn Equalizer(comptime c: DspConfig) type {
    const Sample = c.Sample;
    if (!(Sample == i16 or Sample == i24 or Sample == i32 or Sample == f32)) {
        @compileError("[SkyDSPLib] Unsupported Sample type for Equalizer. Valid types: i16, i24, i32, f32.");
    }
    if (c.output_channels == 0) {
        @compileError("[SkyDSPLib] Equalizer requires at least 1 output channel.");
    }

    const is_float = @typeInfo(Sample) == .float;
    const num_channels: usize = c.output_channels;
    const block_size: usize = c.block_size;

    // Q30 fixed-point coefficients with 16-bit sub-sample state precision for integer types.
    const frac_bits: u6 = 30;
    const q_one: i64 = @as(i64, 1) << frac_bits;
    const q_one_128: i128 = @as(i128, 1) << frac_bits;
    const half_q_128: i128 = @as(i128, 1) << (frac_bits - 1);

    const sub_bits: u5 = 16;
    const half_sub_64: i64 = @as(i64, 1) << (sub_bits - 1);

    const min_int: i64 = if (is_float) 0 else std.math.minInt(Sample);
    const max_int: i64 = if (is_float) 0 else std.math.maxInt(Sample);

    // Comptime LUTs for integer-only trigonometry and pow2 (avoiding runtime float math).
    const sin_table_bits = 10;
    const sin_table_size = 1 << sin_table_bits;
    const sin_frac_bits = 32 - sin_table_bits;
    const sin_lut: [sin_table_size + 1]i32 = if (is_float) undefined else blk: {
        @setEvalBranchQuota(sin_table_size * 10);
        var table: [sin_table_size + 1]i32 = undefined;
        const scale: f64 = @floatFromInt(q_one);
        for (0..sin_table_size) |i| {
            const angle = (@as(f64, @floatFromInt(i)) / @as(f64, sin_table_size)) * std.math.tau;
            table[i] = @intFromFloat(@round(@sin(angle) * scale));
        }
        table[sin_table_size] = table[0];
        break :blk table;
    };

    const exp2_table_bits = 8;
    const exp2_table_size = 1 << exp2_table_bits;
    const exp2_lut: [exp2_table_size + 1]i64 = if (is_float) undefined else blk: {
        @setEvalBranchQuota(exp2_table_size * 100);
        var table: [exp2_table_size + 1]i64 = undefined;
        const scale: f64 = @floatFromInt(q_one);
        for (0..exp2_table_size + 1) |i| {
            const x = @as(f64, @floatFromInt(i)) / @as(f64, exp2_table_size);
            table[i] = @intFromFloat(@round(@exp2(x) * scale));
        }
        break :blk table;
    };

    const log2_10_div_40_q30: i64 = if (is_float) 0 else @intFromFloat(@round((@log2(10.0) / 40.0) * @as(f64, q_one)));

    const Coeff = if (is_float) f64 else i64;
    const StateVal = if (is_float) f64 else i64;

    const ChannelState = struct {
        x1: StateVal = 0,
        x2: StateVal = 0,
        y1: StateVal = 0,
        y2: StateVal = 0,
    };

    return struct {
        const Self = @This();

        pub const Buffer = AudioBuffer(.{
            .Sample = Sample,
            .block_size = block_size,
            .num_channels = c.output_channels,
            .channel_format = c.channel_format,
        });

        /// Frequency parameter type: f64 Hz for float configs, u32 Hz for integer configs.
        pub const FreqParam = if (is_float) f64 else u32;
        /// Q-factor parameter type: f64 for float configs, Q16.16 u32 for integer configs.
        pub const QParam = if (is_float) f64 else u32;
        /// Gain parameter type: f64 dB for float configs, Q16.16 i32 dB for integer configs.
        pub const GainParam = if (is_float) f64 else i32;
        /// Coefficient parameter type: f64 for float configs, Q30 i64 for integer configs.
        pub const CoeffParam = if (is_float) f64 else i64;

        b0: Coeff = if (is_float) 1.0 else q_one,
        b1: Coeff = 0,
        b2: Coeff = 0,
        a1: Coeff = 0,
        a2: Coeff = 0,
        states: [num_channels]ChannelState = @splat(.{}),

        /// Resets filter delay memory for all channels without altering coefficients.
        pub fn reset(self: *Self) void {
            self.states = @splat(.{});
        }

        inline fn q30Mul(a: i64, b: i64) i64 {
            const prod: i128 = @as(i128, a) * @as(i128, b);
            return @intCast(if (prod >= 0) (prod + half_q_128) >> frac_bits else -((-prod + half_q_128) >> frac_bits));
        }

        inline fn sinFromPhaseQ30(phase: u32) i64 {
            const idx: usize = phase >> sin_frac_bits;
            const frac: i64 = @intCast(phase & ((@as(u32, 1) << sin_frac_bits) - 1));
            const s0: i64 = sin_lut[idx];
            const s1: i64 = sin_lut[idx + 1];
            return s0 + (((s1 - s0) * frac) >> sin_frac_bits);
        }

        inline fn pow2Q30(x_q16: i32) i64 {
            const int_part: i32 = x_q16 >> 16;
            const frac_q16: u32 = @intCast(x_q16 & 0xFFFF);
            const idx: usize = frac_q16 >> 8;
            const sub: i64 = @intCast(frac_q16 & 0xFF);
            const e0: i64 = exp2_lut[idx];
            const e1: i64 = exp2_lut[idx + 1];
            const base_q30: i64 = e0 + (((e1 - e0) * sub) >> 8);
            if (int_part >= 0) {
                return base_q30 << @intCast(int_part);
            } else {
                return base_q30 >> @intCast(-int_part);
            }
        }

        /// Sets raw biquad coefficients, normalizing by a0.
        /// Uses f64 for f32 configs and Q30 fixed-point i64 for integer configs.
        pub fn setCoefficients(
            self: *Self,
            b0: CoeffParam,
            b1: CoeffParam,
            b2: CoeffParam,
            a0: CoeffParam,
            a1: CoeffParam,
            a2: CoeffParam,
        ) void {
            if (is_float) {
                const inv_a0 = 1.0 / a0;
                self.b0 = b0 * inv_a0;
                self.b1 = b1 * inv_a0;
                self.b2 = b2 * inv_a0;
                self.a1 = a1 * inv_a0;
                self.a2 = a2 * inv_a0;
            } else {
                self.b0 = @intCast(@divTrunc(@as(i128, b0) << frac_bits, @as(i128, a0)));
                self.b1 = @intCast(@divTrunc(@as(i128, b1) << frac_bits, @as(i128, a0)));
                self.b2 = @intCast(@divTrunc(@as(i128, b2) << frac_bits, @as(i128, a0)));
                self.a1 = @intCast(@divTrunc(@as(i128, a1) << frac_bits, @as(i128, a0)));
                self.a2 = @intCast(@divTrunc(@as(i128, a2) << frac_bits, @as(i128, a0)));
            }
        }

        /// Configures the biquad filter using Audio EQ Cookbook formulas.
        /// Avoids all floating-point operations when c.Sample is an integer type.
        pub fn configure(self: *Self, filter_type: FilterType, freq_hz: FreqParam, q: QParam, gain_db: GainParam) void {
            if (is_float) {
                const sample_rate: f64 = @floatFromInt(c.sample_rate);
                const clamped_freq = std.math.clamp(freq_hz, 1.0, sample_rate * 0.499);
                const clamped_q = @max(q, 0.001);

                const w0 = (2.0 * std.math.pi * clamped_freq) / sample_rate;
                const cos_w0 = @cos(w0);
                const sin_w0 = @sin(w0);
                const alpha = sin_w0 / (2.0 * clamped_q);
                const a_lin = std.math.pow(f64, 10.0, gain_db / 40.0);

                var b0: f64 = 1.0;
                var b1: f64 = 0.0;
                var b2: f64 = 0.0;
                var a0: f64 = 1.0;
                var a1: f64 = 0.0;
                var a2: f64 = 0.0;

                switch (filter_type) {
                    .lowpass => {
                        b0 = (1.0 - cos_w0) * 0.5;
                        b1 = 1.0 - cos_w0;
                        b2 = (1.0 - cos_w0) * 0.5;
                        a0 = 1.0 + alpha;
                        a1 = -2.0 * cos_w0;
                        a2 = 1.0 - alpha;
                    },
                    .highpass => {
                        b0 = (1.0 + cos_w0) * 0.5;
                        b1 = -(1.0 + cos_w0);
                        b2 = (1.0 + cos_w0) * 0.5;
                        a0 = 1.0 + alpha;
                        a1 = -2.0 * cos_w0;
                        a2 = 1.0 - alpha;
                    },
                    .bandpass => {
                        b0 = alpha;
                        b1 = 0.0;
                        b2 = -alpha;
                        a0 = 1.0 + alpha;
                        a1 = -2.0 * cos_w0;
                        a2 = 1.0 - alpha;
                    },
                    .notch => {
                        b0 = 1.0;
                        b1 = -2.0 * cos_w0;
                        b2 = 1.0;
                        a0 = 1.0 + alpha;
                        a1 = -2.0 * cos_w0;
                        a2 = 1.0 - alpha;
                    },
                    .allpass => {
                        b0 = 1.0 - alpha;
                        b1 = -2.0 * cos_w0;
                        b2 = 1.0 + alpha;
                        a0 = 1.0 + alpha;
                        a1 = -2.0 * cos_w0;
                        a2 = 1.0 - alpha;
                    },
                    .peaking => {
                        b0 = 1.0 + alpha * a_lin;
                        b1 = -2.0 * cos_w0;
                        b2 = 1.0 - alpha * a_lin;
                        a0 = 1.0 + alpha / a_lin;
                        a1 = -2.0 * cos_w0;
                        a2 = 1.0 - alpha / a_lin;
                    },
                    .low_shelf => {
                        const two_sqrt_a_alpha = 2.0 * @sqrt(a_lin) * alpha;
                        b0 = a_lin * ((a_lin + 1.0) - (a_lin - 1.0) * cos_w0 + two_sqrt_a_alpha);
                        b1 = 2.0 * a_lin * ((a_lin - 1.0) - (a_lin + 1.0) * cos_w0);
                        b2 = a_lin * ((a_lin + 1.0) - (a_lin - 1.0) * cos_w0 - two_sqrt_a_alpha);
                        a0 = (a_lin + 1.0) + (a_lin - 1.0) * cos_w0 + two_sqrt_a_alpha;
                        a1 = -2.0 * ((a_lin - 1.0) + (a_lin + 1.0) * cos_w0);
                        a2 = (a_lin + 1.0) + (a_lin - 1.0) * cos_w0 - two_sqrt_a_alpha;
                    },
                    .high_shelf => {
                        const two_sqrt_a_alpha = 2.0 * @sqrt(a_lin) * alpha;
                        b0 = a_lin * ((a_lin + 1.0) + (a_lin - 1.0) * cos_w0 + two_sqrt_a_alpha);
                        b1 = -2.0 * a_lin * ((a_lin - 1.0) + (a_lin + 1.0) * cos_w0);
                        b2 = a_lin * ((a_lin + 1.0) + (a_lin - 1.0) * cos_w0 - two_sqrt_a_alpha);
                        a0 = (a_lin + 1.0) - (a_lin - 1.0) * cos_w0 + two_sqrt_a_alpha;
                        a1 = 2.0 * ((a_lin - 1.0) - (a_lin + 1.0) * cos_w0);
                        a2 = (a_lin + 1.0) - (a_lin - 1.0) * cos_w0 - two_sqrt_a_alpha;
                    },
                }

                self.setCoefficients(b0, b1, b2, a0, a1, a2);
            } else {
                const max_freq: u32 = @intCast((c.sample_rate * 499) / 1000);
                const clamped_freq: u32 = std.math.clamp(freq_hz, 1, @max(max_freq, 1));
                const clamped_q: u32 = @max(q, 65); // >= ~0.001 in Q16.16
                const clamped_gain_q16: i32 = std.math.clamp(gain_db, -(48 << 16), 48 << 16);

                const phase: u32 = @intCast(((@as(u64, clamped_freq) << 32) + (c.sample_rate / 2)) / c.sample_rate);
                const sin_w0: i64 = sinFromPhaseQ30(phase);
                const cos_w0: i64 = sinFromPhaseQ30(phase +% 0x4000_0000);

                // alpha = sin_w0 / (2 * q) in Q30, where q is Q16.16.
                const alpha: i64 = @intCast(@divTrunc(@as(i128, sin_w0) << 16, @as(i128, 2) * @as(i128, clamped_q)));

                var b0: i64 = q_one;
                var b1: i64 = 0;
                var b2: i64 = 0;
                var a0: i64 = q_one;
                var a1: i64 = 0;
                var a2: i64 = 0;

                switch (filter_type) {
                    .lowpass => {
                        const one_minus_cos = q_one - cos_w0;
                        b0 = one_minus_cos >> 1;
                        b1 = one_minus_cos;
                        b2 = one_minus_cos >> 1;
                        a0 = q_one + alpha;
                        a1 = -2 * cos_w0;
                        a2 = q_one - alpha;
                    },
                    .highpass => {
                        const one_plus_cos = q_one + cos_w0;
                        b0 = one_plus_cos >> 1;
                        b1 = -one_plus_cos;
                        b2 = one_plus_cos >> 1;
                        a0 = q_one + alpha;
                        a1 = -2 * cos_w0;
                        a2 = q_one - alpha;
                    },
                    .bandpass => {
                        b0 = alpha;
                        b1 = 0;
                        b2 = -alpha;
                        a0 = q_one + alpha;
                        a1 = -2 * cos_w0;
                        a2 = q_one - alpha;
                    },
                    .notch => {
                        b0 = q_one;
                        b1 = -2 * cos_w0;
                        b2 = q_one;
                        a0 = q_one + alpha;
                        a1 = -2 * cos_w0;
                        a2 = q_one - alpha;
                    },
                    .allpass => {
                        b0 = q_one - alpha;
                        b1 = -2 * cos_w0;
                        b2 = q_one + alpha;
                        a0 = q_one + alpha;
                        a1 = -2 * cos_w0;
                        a2 = q_one - alpha;
                    },
                    .peaking => {
                        const x_a_q16: i32 = @intCast((@as(i64, clamped_gain_q16) * log2_10_div_40_q30) >> frac_bits);
                        const a_lin = pow2Q30(x_a_q16);
                        const alpha_mul_a = q30Mul(alpha, a_lin);
                        const alpha_div_a: i64 = @intCast(@divTrunc(@as(i128, alpha) << frac_bits, @as(i128, a_lin)));

                        b0 = q_one + alpha_mul_a;
                        b1 = -2 * cos_w0;
                        b2 = q_one - alpha_mul_a;
                        a0 = q_one + alpha_div_a;
                        a1 = -2 * cos_w0;
                        a2 = q_one - alpha_div_a;
                    },
                    .low_shelf => {
                        const x_a_q16: i32 = @intCast((@as(i64, clamped_gain_q16) * log2_10_div_40_q30) >> frac_bits);
                        const a_lin = pow2Q30(x_a_q16);
                        const sqrt_a = pow2Q30(x_a_q16 >> 1);
                        const two_sqrt_a_alpha = 2 * q30Mul(sqrt_a, alpha);
                        const a_plus_1 = a_lin + q_one;
                        const a_minus_1 = a_lin - q_one;
                        const am1_cos = q30Mul(a_minus_1, cos_w0);
                        const ap1_cos = q30Mul(a_plus_1, cos_w0);

                        b0 = q30Mul(a_lin, a_plus_1 - am1_cos + two_sqrt_a_alpha);
                        b1 = 2 * q30Mul(a_lin, a_minus_1 - ap1_cos);
                        b2 = q30Mul(a_lin, a_plus_1 - am1_cos - two_sqrt_a_alpha);
                        a0 = a_plus_1 + am1_cos + two_sqrt_a_alpha;
                        a1 = -2 * (a_minus_1 + ap1_cos);
                        a2 = a_plus_1 + am1_cos - two_sqrt_a_alpha;
                    },
                    .high_shelf => {
                        const x_a_q16: i32 = @intCast((@as(i64, clamped_gain_q16) * log2_10_div_40_q30) >> frac_bits);
                        const a_lin = pow2Q30(x_a_q16);
                        const sqrt_a = pow2Q30(x_a_q16 >> 1);
                        const two_sqrt_a_alpha = 2 * q30Mul(sqrt_a, alpha);
                        const a_plus_1 = a_lin + q_one;
                        const a_minus_1 = a_lin - q_one;
                        const am1_cos = q30Mul(a_minus_1, cos_w0);
                        const ap1_cos = q30Mul(a_plus_1, cos_w0);

                        b0 = q30Mul(a_lin, a_plus_1 + am1_cos + two_sqrt_a_alpha);
                        b1 = -2 * q30Mul(a_lin, a_minus_1 + ap1_cos);
                        b2 = q30Mul(a_lin, a_plus_1 + am1_cos - two_sqrt_a_alpha);
                        a0 = a_plus_1 - am1_cos + two_sqrt_a_alpha;
                        a1 = 2 * (a_minus_1 - ap1_cos);
                        a2 = a_plus_1 - am1_cos - two_sqrt_a_alpha;
                    },
                }

                self.setCoefficients(b0, b1, b2, a0, a1, a2);
            }
        }

        /// Processes a single sample for the given channel index.
        pub inline fn processSample(self: *Self, channel: usize, sample: Sample) Sample {
            const st = &self.states[channel];

            if (is_float) {
                const x0: f64 = @floatCast(sample);
                const y0: f64 = self.b0 * x0 + self.b1 * st.x1 + self.b2 * st.x2 - self.a1 * st.y1 - self.a2 * st.y2;

                st.x2 = st.x1;
                st.x1 = x0;
                st.y2 = st.y1;
                st.y1 = y0;

                return @floatCast(y0);
            } else {
                const x0_sub: i64 = @as(i64, sample) << sub_bits;
                const acc: i128 =
                    @as(i128, self.b0) * x0_sub +
                    @as(i128, self.b1) * st.x1 +
                    @as(i128, self.b2) * st.x2 -
                    @as(i128, self.a1) * st.y1 -
                    @as(i128, self.a2) * st.y2;

                const y0_sub_128: i128 = if (acc >= 0)
                    @divTrunc(acc + half_q_128, q_one_128)
                else
                    @divTrunc(acc - half_q_128, q_one_128);
                const y0_sub: i64 = @intCast(y0_sub_128);

                st.x2 = st.x1;
                st.x1 = x0_sub;
                st.y2 = st.y1;
                st.y1 = y0_sub;

                const rounded: i64 = if (y0_sub >= 0)
                    (y0_sub + half_sub_64) >> sub_bits
                else
                    -((-y0_sub + half_sub_64) >> sub_bits);

                return @intCast(std.math.clamp(rounded, min_int, max_int));
            }
        }

        /// Processes an entire audio buffer (supports in-place processing).
        pub fn process(self: *Self, in: *const Buffer, out: *Buffer) void {
            switch (c.channel_format) {
                .interleaved => {
                    for (0..block_size) |i| {
                        const base = i * num_channels;
                        for (0..num_channels) |ch| {
                            out.buffer[base + ch] = self.processSample(ch, in.buffer[base + ch]);
                        }
                    }
                },
                .planar => {
                    for (0..num_channels) |ch| {
                        const base = ch * block_size;
                        for (0..block_size) |i| {
                            out.buffer[base + i] = self.processSample(ch, in.buffer[base + i]);
                        }
                    }
                },
            }
        }
    };
}

fn generateSine(comptime cfg: DspConfig, buf: *[cfg.block_size * cfg.output_channels]cfg.Sample, freq_hz: f64, amp_ratio: f64) void {
    const fs: f64 = @floatFromInt(cfg.sample_rate);
    for (0..cfg.block_size) |i| {
        const t = @as(f64, @floatFromInt(i)) / fs;
        const val = @sin(2.0 * std.math.pi * freq_hz * t) * amp_ratio;
        const s: cfg.Sample = switch (@typeInfo(cfg.Sample)) {
            .float => @floatCast(val),
            .int => @intFromFloat(@round(val * @as(f64, @floatFromInt(std.math.maxInt(cfg.Sample))))),
            else => unreachable,
        };
        for (0..cfg.output_channels) |ch| {
            const idx = switch (cfg.channel_format) {
                .interleaved => i * cfg.output_channels + ch,
                .planar => ch * cfg.block_size + i,
            };
            buf[idx] = s;
        }
    }
}

fn rms(comptime Sample: type, buf: []const Sample) f64 {
    var sum: f64 = 0.0;
    for (buf) |s| {
        const v: f64 = switch (@typeInfo(Sample)) {
            .float => @floatCast(s),
            .int => @as(f64, @floatFromInt(s)) / @as(f64, @floatFromInt(std.math.maxInt(Sample))),
            else => unreachable,
        };
        sum += v * v;
    }
    return @sqrt(sum / @as(f64, @floatFromInt(buf.len)));
}

test "Equalizer bypass identity" {
    const cfg: DspConfig = .{};
    const Eq = Equalizer(cfg);
    var eq: Eq = .{};
    var in_buf: Eq.Buffer = .{};
    var out_buf: Eq.Buffer = .{};

    generateSine(cfg, &in_buf.buffer, 1000.0, 0.5);
    eq.process(&in_buf, &out_buf);

    for (in_buf.buffer, out_buf.buffer) |a, b| {
        try std.testing.expectEqual(a, b);
    }
}

test "Equalizer lowpass and highpass" {
    const cfg: DspConfig = .{};
    const Eq = Equalizer(cfg);
    const is_float = @typeInfo(cfg.Sample) == .float;
    const settle_blocks = 4;

    const q_butterworth: Eq.QParam = if (is_float) 0.7071 else 46341; // ~0.7071 in Q16.16
    const zero_gain: Eq.GainParam = if (is_float) 0.0 else 0;

    // Lowpass at 500 Hz: 100 Hz should pass, 10 kHz should be strongly attenuated.
    var lp: Eq = .{};
    lp.configure(.lowpass, if (is_float) 500.0 else 500, q_butterworth, zero_gain);

    var buf: Eq.Buffer = .{};
    var low_in_rms: f64 = 0.0;
    var low_out_rms: f64 = 0.0;
    for (0..settle_blocks) |_| {
        generateSine(cfg, &buf.buffer, 100.0, 0.5);
        low_in_rms = rms(cfg.Sample, &buf.buffer);
        lp.process(&buf, &buf);
        low_out_rms = rms(cfg.Sample, &buf.buffer);
    }
    try std.testing.expect(low_out_rms > low_in_rms * 0.85);

    lp.reset();
    var high_in_rms: f64 = 0.0;
    var high_out_rms: f64 = 0.0;
    for (0..settle_blocks) |_| {
        generateSine(cfg, &buf.buffer, 10000.0, 0.5);
        high_in_rms = rms(cfg.Sample, &buf.buffer);
        lp.process(&buf, &buf);
        high_out_rms = rms(cfg.Sample, &buf.buffer);
    }
    try std.testing.expect(high_out_rms < high_in_rms * 0.05);

    // Highpass at 2000 Hz: 100 Hz should be strongly attenuated, 10 kHz should pass.
    var hp: Eq = .{};
    hp.configure(.highpass, if (is_float) 2000.0 else 2000, q_butterworth, zero_gain);

    for (0..settle_blocks) |_| {
        generateSine(cfg, &buf.buffer, 100.0, 0.5);
        hp.process(&buf, &buf);
        low_out_rms = rms(cfg.Sample, &buf.buffer);
    }
    try std.testing.expect(low_out_rms < low_in_rms * 0.05);

    hp.reset();
    for (0..settle_blocks) |_| {
        generateSine(cfg, &buf.buffer, 10000.0, 0.5);
        hp.process(&buf, &buf);
        high_out_rms = rms(cfg.Sample, &buf.buffer);
    }
    try std.testing.expect(high_out_rms > high_in_rms * 0.85);
}

test "Equalizer peaking and shelf filters" {
    const cfg: DspConfig = .{};
    const Eq = Equalizer(cfg);
    const is_float = @typeInfo(cfg.Sample) == .float;
    const settle_blocks = 4;

    const q_one_param: Eq.QParam = if (is_float) 1.0 else (1 << 16);
    const boost_6db: Eq.GainParam = if (is_float) 6.0 else (6 << 16);

    // Peaking +6 dB at 1000 Hz should boost 1000 Hz signal.
    var pk: Eq = .{};
    pk.configure(.peaking, if (is_float) 1000.0 else 1000, q_one_param, boost_6db);

    var buf: Eq.Buffer = .{};
    var in_rms: f64 = 0.0;
    var out_rms: f64 = 0.0;
    for (0..settle_blocks) |_| {
        generateSine(cfg, &buf.buffer, 1000.0, 0.25);
        in_rms = rms(cfg.Sample, &buf.buffer);
        pk.process(&buf, &buf);
        out_rms = rms(cfg.Sample, &buf.buffer);
    }
    try std.testing.expect(out_rms > in_rms * 1.8);
}

test "Equalizer channel independence" {
    const cfg: DspConfig = .{};
    if (cfg.output_channels < 2) return;

    const Eq = Equalizer(cfg);
    const is_float = @typeInfo(cfg.Sample) == .float;
    const q_butterworth: Eq.QParam = if (is_float) 0.7071 else 46341;
    const zero_gain: Eq.GainParam = if (is_float) 0.0 else 0;

    var eq: Eq = .{};
    eq.configure(.lowpass, if (is_float) 1000.0 else 1000, q_butterworth, zero_gain);

    var buf: Eq.Buffer = .{};
    const zero_val: cfg.Sample = 0;
    const impulse_val: cfg.Sample = if (is_float) 0.5 else std.math.maxInt(cfg.Sample) >> 2;

    for (0..cfg.block_size) |i| {
        const val = if (i < 10) impulse_val else zero_val;
        if (cfg.channel_format == .interleaved) {
            buf.buffer[i * cfg.output_channels] = val;
            for (1..cfg.output_channels) |ch| {
                buf.buffer[i * cfg.output_channels + ch] = zero_val;
            }
        } else {
            buf.buffer[i] = val;
            for (1..cfg.output_channels) |ch| {
                buf.buffer[ch * cfg.block_size + i] = zero_val;
            }
        }
    }

    eq.process(&buf, &buf);

    for (0..cfg.block_size) |i| {
        for (1..cfg.output_channels) |ch| {
            const sample = if (cfg.channel_format == .interleaved)
                buf.buffer[i * cfg.output_channels + ch]
            else
                buf.buffer[ch * cfg.block_size + i];
            try std.testing.expectEqual(zero_val, sample);
        }
    }
}
