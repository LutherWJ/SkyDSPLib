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
    const sample_rate: f64 = @floatFromInt(c.sample_rate);
    const num_channels: usize = c.output_channels;
    const block_size: usize = c.block_size;

    // Q30 fixed-point coefficients with 16-bit sub-sample state precision for integer types.
    const frac_bits: u6 = 30;
    const q_one_128: i128 = @as(i128, 1) << frac_bits;
    const half_q_128: i128 = @as(i128, 1) << (frac_bits - 1);
    const q_scale_f64: f64 = @floatFromInt(@as(i64, 1) << frac_bits);

    const sub_bits: u5 = 16;
    const half_sub_64: i64 = @as(i64, 1) << (sub_bits - 1);

    const min_int: i64 = if (is_float) 0 else std.math.minInt(Sample);
    const max_int: i64 = if (is_float) 0 else std.math.maxInt(Sample);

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

        b0: Coeff = if (is_float) 1.0 else @as(i64, 1) << frac_bits,
        b1: Coeff = 0,
        b2: Coeff = 0,
        a1: Coeff = 0,
        a2: Coeff = 0,
        states: [num_channels]ChannelState = @splat(.{}),

        /// Resets filter delay memory for all channels without altering coefficients.
        pub fn reset(self: *Self) void {
            self.states = @splat(.{});
        }

        /// Sets raw biquad coefficients, normalizing by a0.
        pub fn setCoefficients(self: *Self, b0: f64, b1: f64, b2: f64, a0: f64, a1: f64, a2: f64) void {
            const inv_a0 = 1.0 / a0;
            const nb0 = b0 * inv_a0;
            const nb1 = b1 * inv_a0;
            const nb2 = b2 * inv_a0;
            const na1 = a1 * inv_a0;
            const na2 = a2 * inv_a0;

            if (is_float) {
                self.b0 = nb0;
                self.b1 = nb1;
                self.b2 = nb2;
                self.a1 = na1;
                self.a2 = na2;
            } else {
                self.b0 = @intFromFloat(@round(nb0 * q_scale_f64));
                self.b1 = @intFromFloat(@round(nb1 * q_scale_f64));
                self.b2 = @intFromFloat(@round(nb2 * q_scale_f64));
                self.a1 = @intFromFloat(@round(na1 * q_scale_f64));
                self.a2 = @intFromFloat(@round(na2 * q_scale_f64));
            }
        }

        /// Configures the biquad filter using Audio EQ Cookbook formulas.
        pub fn configure(self: *Self, filter_type: FilterType, freq_hz: f64, q: f64, gain_db: f64) void {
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

fn generateSine(comptime Sample: type, buf: []Sample, freq_hz: f64, sample_rate: f64, amp_ratio: f64) void {
    for (buf, 0..) |*s, i| {
        const t = @as(f64, @floatFromInt(i)) / sample_rate;
        const val = @sin(2.0 * std.math.pi * freq_hz * t) * amp_ratio;
        s.* = switch (@typeInfo(Sample)) {
            .float => @floatCast(val),
            .int => @intFromFloat(@round(val * @as(f64, @floatFromInt(std.math.maxInt(Sample))))),
            else => unreachable,
        };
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

    generateSine(cfg.Sample, &in_buf.buffer, 1000.0, @floatFromInt(cfg.sample_rate), 0.5);
    eq.process(&in_buf, &out_buf);

    for (in_buf.buffer, out_buf.buffer) |a, b| {
        try std.testing.expectEqual(a, b);
    }
}

test "Equalizer lowpass and highpass" {
    const cfg: DspConfig = .{};
    const Eq = Equalizer(cfg);
    const fs: f64 = @floatFromInt(cfg.sample_rate);
    const settle_blocks = 4;

    // Lowpass at 500 Hz: 100 Hz should pass, 10 kHz should be strongly attenuated.
    var lp: Eq = .{};
    lp.configure(.lowpass, 500.0, 0.7071, 0.0);

    var buf: Eq.Buffer = .{};
    var low_in_rms: f64 = 0.0;
    var low_out_rms: f64 = 0.0;
    for (0..settle_blocks) |_| {
        generateSine(cfg.Sample, &buf.buffer, 100.0, fs, 0.5);
        low_in_rms = rms(cfg.Sample, &buf.buffer);
        lp.process(&buf, &buf);
        low_out_rms = rms(cfg.Sample, &buf.buffer);
    }
    try std.testing.expect(low_out_rms > low_in_rms * 0.85);

    lp.reset();
    var high_in_rms: f64 = 0.0;
    var high_out_rms: f64 = 0.0;
    for (0..settle_blocks) |_| {
        generateSine(cfg.Sample, &buf.buffer, 10000.0, fs, 0.5);
        high_in_rms = rms(cfg.Sample, &buf.buffer);
        lp.process(&buf, &buf);
        high_out_rms = rms(cfg.Sample, &buf.buffer);
    }
    try std.testing.expect(high_out_rms < high_in_rms * 0.05);

    // Highpass at 2000 Hz: 100 Hz should be strongly attenuated, 10 kHz should pass.
    var hp: Eq = .{};
    hp.configure(.highpass, 2000.0, 0.7071, 0.0);

    for (0..settle_blocks) |_| {
        generateSine(cfg.Sample, &buf.buffer, 100.0, fs, 0.5);
        hp.process(&buf, &buf);
        low_out_rms = rms(cfg.Sample, &buf.buffer);
    }
    try std.testing.expect(low_out_rms < low_in_rms * 0.05);

    hp.reset();
    for (0..settle_blocks) |_| {
        generateSine(cfg.Sample, &buf.buffer, 10000.0, fs, 0.5);
        hp.process(&buf, &buf);
        high_out_rms = rms(cfg.Sample, &buf.buffer);
    }
    try std.testing.expect(high_out_rms > high_in_rms * 0.85);
}

test "Equalizer channel independence" {
    const cfg: DspConfig = .{};
    if (cfg.output_channels < 2) return;

    const Eq = Equalizer(cfg);
    var eq: Eq = .{};
    eq.configure(.lowpass, 1000.0, 0.7071, 0.0);

    var buf: Eq.Buffer = .{};
    const zero_val: cfg.Sample = 0;
    const impulse_val: cfg.Sample = if (@typeInfo(cfg.Sample) == .float) 0.5 else std.math.maxInt(cfg.Sample) >> 2;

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
