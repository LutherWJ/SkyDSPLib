const std = @import("std");
const skydsp = @import("skydsp");
const WaveShape = skydsp.WaveShape;
const Oscillator = skydsp.Oscillator;

const ParsingErrors = error{
    InvalidArgument,
    MissingArgument,
    InvalidWaveSyntax,
};

pub const Arguments = struct {
    allocator: std.mem.Allocator,
    oscillators: std.ArrayList(Oscillator),
    file_length: usize = 10,
    output_file: []const u8 = "output.wav",

    pub fn addWave(self: *@This(), shape: WaveShape, frequency: u32) !void {
        var oscillator: Oscillator = .{};
        oscillator.setWaveDefinition(shape, frequency);
        try self.oscillators.append(self.allocator, oscillator);
    }

    pub fn init(allocator: std.mem.Allocator) !*Arguments {
        const self = try allocator.create(Arguments);
        self.allocator = allocator;
        self.oscillators = .empty;
        self.output_file = "output.wav";
        self.file_length = 10;
        return self;
    }

    pub fn deinit(self: *@This()) void {
        self.oscillators.deinit(self.allocator);
        self.allocator.destroy(self);
    }
};

pub fn parse_args(init: std.process.Init, allocator: std.mem.Allocator) !*Arguments {
    var iterator = try std.process.Args.iterateAllocator(init.minimal.args, allocator);
    defer iterator.deinit();

    _ = iterator.skip(); // skip executable name
    const arguments: *Arguments = try .init(allocator);
    errdefer arguments.deinit();

    while (iterator.next()) |arg| {
        if (std.mem.eql(u8, arg, "--wave")) {
            const wave_description = iterator.next() orelse return ParsingErrors.MissingArgument;
            try parse_wave(wave_description, arguments);
        } else if (std.mem.eql(u8, arg, "--out")) {
            arguments.output_file = iterator.next() orelse return ParsingErrors.MissingArgument;
        } else if (std.mem.eql(u8, arg, "--length")) {
            const length = iterator.next() orelse return ParsingErrors.MissingArgument;
            arguments.file_length = std.fmt.parseInt(u32, length, 10) catch return ParsingErrors.InvalidArgument;
        } else {
            std.debug.print("INVALID INPUT: {s} is not a valid argument\n", .{arg});
            return ParsingErrors.InvalidArgument;
        }
    }

    return arguments;
}

pub fn print_help(io: std.Io) void {
    const string = "skydspcli version 0.0.1\n" ++
        "usage: skydspcli [options]\n" ++
        "Options:\n" ++
        "--wave <wave_shape>:<frequency>\n" ++
        "--length <time_in_seconds> (default: 10)\n" ++
        "--out <file_name> (default: output.wav)\n" ++
        "see README.md for more details";

    std.Io.File.stdout().writeStreamingAll(io, string) catch {};
}

fn parse_wave(wave_string: []const u8, arguments: *Arguments) !void {
    var it = std.mem.splitAny(u8, wave_string, ":");
    const shape_arg = it.first();
    var shape: WaveShape = undefined;

    if (std.mem.eql(u8, shape_arg, "sine")) {
        shape = .sine;
    } else if (std.mem.eql(u8, shape_arg, "square")) {
        shape = .square;
    } else if (std.mem.eql(u8, shape_arg, "triangle")) {
        shape = .triangle;
    } else if (std.mem.eql(u8, shape_arg, "sawtooth")) {
        shape = .sawtooth;
    } else {
        return ParsingErrors.InvalidWaveSyntax;
    }

    const frequency_arg = it.next() orelse return ParsingErrors.InvalidWaveSyntax;
    const frequency: u32 = std.fmt.parseInt(u32, frequency_arg, 10) catch {
        std.debug.print("INVALID INPUT: Frequency is not an integer\n", .{});
        return ParsingErrors.InvalidWaveSyntax;
    };

    try arguments.addWave(shape, frequency);
}
