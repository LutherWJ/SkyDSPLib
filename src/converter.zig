const std = @import("std");
const DspConfig = @import("config.zig").DspConfig;
const AudioBuffer = @import("audio_buffer.zig").AudioBuffer;

pub fn Adapter(comptime c: DspConfig) type {
    return struct {
        pub const MonoBuffer = AudioBuffer(.{
            .Sample = c.Sample,
            .block_size = c.block_size,
            .num_channels = 1,
            .channel_format = c.channel_format,
        });

        pub const StereoBuffer = AudioBuffer(.{
            .Sample = c.Sample,
            .block_size = c.block_size,
            .num_channels = 2,
            .channel_format = c.channel_format,
        });

        pub fn monoToStereo(in: *const MonoBuffer, out: *StereoBuffer) void {
            switch (c.channel_format) {
                .interleaved => {
                    for (0..c.block_size) |i| {
                        const out_idx = i * 2;
                        out.buffer[out_idx] = in.buffer[i];
                        out.buffer[out_idx + 1] = in.buffer[i];
                    }
                },
                .planar => {
                    @memcpy(out.buffer[0..c.block_size], &in.buffer);
                    @memcpy(out.buffer[c.block_size .. c.block_size * 2], &in.buffer);
                },
            }
        }

        pub fn stereoToMono(in: *const StereoBuffer, out: *MonoBuffer) void {
            for (0..c.block_size) |i| {
                const left_idx = switch (c.channel_format) {
                    .interleaved => i * 2,
                    .planar => i,
                };
                const right_idx = switch (c.channel_format) {
                    .interleaved => i * 2 + 1,
                    .planar => c.block_size + i,
                };

                out.buffer[i] = switch (@typeInfo(c.Sample)) {
                    .float => (in.buffer[left_idx] + in.buffer[right_idx]) / 2.0,
                    .int => blk: {
                        const Wide = if (c.Sample == i32) i64 else i32;
                        const sum = @as(Wide, in.buffer[left_idx]) + @as(Wide, in.buffer[right_idx]);
                        break :blk @intCast(@divTrunc(sum, 2));
                    },
                    else => unreachable,
                };
            }
        }

        pub fn convertSampleType(
            comptime T: type,
            comptime num_channels: u8,
            in: *const AudioBuffer(.{
                .Sample = T,
                .block_size = c.block_size,
                .num_channels = num_channels,
                .channel_format = c.channel_format,
            }),
            out: *AudioBuffer(.{
                .Sample = c.Sample,
                .block_size = c.block_size,
                .num_channels = num_channels,
                .channel_format = c.channel_format,
            }),
        ) void {
            if (!(T == i16 or T == i24 or T == i32 or T == f32)) {
                @compileError("[SkyDSPLib] Passed invalid type to Converter.convertSampleType\n" ++
                    "Valid types include i16, i24, i32, and f32.\n");
            }

            switch (@typeInfo(T)) {
                .int => {
                    switch (@typeInfo(c.Sample)) {
                        .int => { // Converting between int types
                            const input_bits = @bitSizeOf(T);
                            const output_bits = @bitSizeOf(c.Sample);
                            if (input_bits < output_bits) {
                                const diff: std.math.Log2Int(c.Sample) = output_bits - input_bits;
                                for (0..in.buffer.len) |i| {
                                    out.buffer[i] = @as(c.Sample, in.buffer[i]) << diff;
                                }
                            } else if (input_bits > output_bits) {
                                const diff: std.math.Log2Int(T) = input_bits - output_bits;
                                for (0..in.buffer.len) |i| {
                                    out.buffer[i] = @intCast(in.buffer[i] >> diff);
                                }
                            } else {
                                @memcpy(&out.buffer, &in.buffer);
                            }
                        },
                        .float => { // Convert from int to float
                            const max_int_f64: f64 = @floatFromInt(std.math.maxInt(T));
                            for (0..in.buffer.len) |i| {
                                const sample: f64 = @floatFromInt(in.buffer[i]);
                                out.buffer[i] = @floatCast(sample / max_int_f64);
                            }
                        },
                        else => unreachable,
                    }
                },
                .float => {
                    switch (@typeInfo(c.Sample)) {
                        .int => { // Convert from float to int
                            const max_as_f64: f64 = @floatFromInt(std.math.maxInt(c.Sample));
                            for (0..in.buffer.len) |i| {
                                const sample: f64 = @floatCast(in.buffer[i]);
                                out.buffer[i] = @intFromFloat(@round(sample * max_as_f64));
                            }
                        },
                        .float => { // Convert from float to float
                            for (0..in.buffer.len) |i| {
                                out.buffer[i] = @floatCast(in.buffer[i]);
                            }
                        },
                        else => unreachable,
                    }
                },
                else => unreachable,
            }
        }
    };
}
