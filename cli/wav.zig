const std = @import("std");
const Io = std.Io;
const File = Io.File;

const WavHeader = extern struct {
    chunk_id: [4]u8 = "RIFF",
    chunk_size: u32,
    format: [4]u8 = "WAVE",
    subchunk1_id: [4]u8 = "fmt ",
    subchunk1_size: u32,
    audio_format: u16,
    num_channels: u16,
    sample_rate: u32,
    byte_rate: u32,
    block_align: u16,
    bits_per_sample: u16,
    subchink2_id: [4]u8 = "data",
    subchink2_size: u32,
};

pub const WavFile = struct {
    io: std.Io = undefined,
    file: File = undefined,
    writer: File.Writer = undefined,
    buf: [1024]u8 = @splat(0),

    pub fn open(self: *WavFile, io: std.Io, path: []const u8) !void {
        self.io = io;
        self.file = try std.Io.Dir.cwd().createFile(io, path, .{});
        self.writer = self.file.writer(io, &self.buf);
    }

    pub fn appendFile(self: *WavFile, chunk: []const u8) !void {
        try self.writer.interface.writeAll(chunk);
    }

    pub fn close(self: *WavFile) void {
        self.file.close(self.io);
    }
};
