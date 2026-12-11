const std = @import("std");
const Io = std.Io;
const File = Io.File;
const skydsp = @import("skydsp");
const config = skydsp.config;

const PCM_FORMAT_ID = 1;
const IEEE_FLOAT_FORMAT_ID = 3;

const WavHeader = extern struct {
    chunk_id: [4]u8 = "RIFF".*,
    chunk_size: u32, // 36 + subchunk2_size
    format: [4]u8 = "WAVE".*,
    subchunk1_id: [4]u8 = "fmt ".*,
    subchunk1_size: u32 = 16,
    audio_format: u16,
    num_channels: u16,
    sample_rate: u32,
    byte_rate: u32,
    block_align: u16,
    bits_per_sample: u16,
    subchunk2_id: [4]u8 = "data".*,
    subchunk2_size: u32,
};

pub const WavFile = struct {
    io: std.Io = undefined,
    file: File = undefined,
    writer: File.Writer = undefined,
    buf: [1024]u8 = @splat(0),

    pub fn open(self: *WavFile, io: std.Io, path: []const u8, total_samples_per_channel: usize) !void {
        self.io = io;
        self.file = try std.Io.Dir.cwd().createFile(io, path, .{});
        self.writer = self.file.writer(io, &self.buf);

        const bytes_per_sample: u32 = @bitSizeOf(config.Sample) / 8;
        const channels: u32 = @intCast(config.output_channels);
        const sample_byte_count: u32 = @intCast(bytes_per_sample * channels * total_samples_per_channel);

        const header: WavHeader = .{
            .chunk_size = sample_byte_count + 36,
            .subchunk1_size = 16,
            .audio_format = if (@typeInfo(config.Sample) == .int) PCM_FORMAT_ID else IEEE_FLOAT_FORMAT_ID,
            .num_channels = config.output_channels,
            .sample_rate = config.sample_rate,
            .byte_rate = bytes_per_sample * config.sample_rate * channels,
            .block_align = @intCast(channels * bytes_per_sample),
            .bits_per_sample = @bitSizeOf(config.Sample),
            .subchunk2_size = sample_byte_count,
        };
        try self.writer.interface.writeAll(std.mem.asBytes(&header));
    }

    pub fn appendFile(self: *WavFile, chunk: []const u8) !void {
        try self.writer.interface.writeAll(chunk);
    }

    pub fn close(self: *WavFile) void {
        self.writer.interface.flush() catch {};
        self.file.close(self.io);
    }
};
