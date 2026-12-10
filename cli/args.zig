const std = @import("std");
const skydsp = @import("skydsp");
const WaveShape = skydsp.WaveShape;
const Oscillator = skydsp.Oscillator;

const ParsingErrors = error{
    InvalidArgument,
    MissingArgument,
    InvalidWaveSyntax,
};

const Node = std.SinglyLinkedList.Node;

pub const OscillatorNode = struct {
    oscillator: Oscillator = .{},
    node: Node = .{},
};

pub const Arguments = struct {
    allocator: std.mem.Allocator,
    oscillators: std.SinglyLinkedList,
    file_length_ms: usize = 10000,
    output_file: []const u8 = "output.wav",

    pub fn addWave(self: *@This(), shape: WaveShape, frequency: u32) !void {
        const oNode = try self.allocator.create(OscillatorNode);
        oNode.oscillator.setWaveDefinition(shape, frequency);
        self.oscillators.prepend(&oNode.node);
    }

    pub fn init(allocator: std.mem.Allocator) !*Arguments {
        const self = try allocator.create(Arguments);
        self.allocator = allocator;
        self.oscillators = .{};
        return self;
    }

    pub fn deinit(self: *@This()) void {
        var it: ?*Node = self.oscillators.first;
        while (it) |node| {
            const oNode: *OscillatorNode = @fieldParentPtr("node", node);
            it = node.next;
            self.allocator.destroy(oNode);
        }
        self.allocator.destroy(self);
    }
};

pub fn parse_args(init: std.process.Init, allocator: std.mem.Allocator) !*Arguments {
    var iterator = try std.process.Args.iterateAllocator(init.minimal.args, allocator);
    defer iterator.deinit();

    _ = iterator.skip(); // skip executable name
    const arguments: *Arguments = try .init(allocator);

    while (iterator.next()) |arg| {
        if (std.mem.eql(u8, arg, "--wave")) {
            const wave_description = iterator.next() orelse return ParsingErrors.MissingArgument;
            try parse_wave(wave_description, arguments);
        } else if (std.mem.eql(u8, arg, "--out")) {
            arguments.output_file = iterator.next() orelse return ParsingErrors.MissingArgument;
        } else if (std.mem.eql(u8, arg, "--length")) {
            const length_ms = iterator.next() orelse return ParsingErrors.MissingArgument;
            arguments.file_length_ms = std.fmt.parseInt(u32, length_ms, 10) catch return ParsingErrors.InvalidArgument;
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
        "--wave <wave shape>:<frequency>\n" ++
        "--length <time in miliseconds>\n" ++
        "--out <filepath>\n";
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
