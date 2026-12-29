# SkyDSPLib & SkyDSPCLI

SkyDSPLib is a zero-allocation, freestanding-compatible Zig DSP library (Zig 0.17.1).

## Using as a Library (Git Submodule)

1. Add `SkyDSPLib` as a submodule in your embedded project:
   ```bash
   git submodule add <repo-url> deps/SkyDSPLib
   ```

2. Declare the local path dependency in your project's `build.zig.zon`:
   ```zig
   .dependencies = .{
       .skydsp = .{
           .path = "deps/SkyDSPLib",
       },
   },
   ```

3. Configure and import `skydsp` in your project's `build.zig`:
   ```zig
   const skydsp_dep = b.dependency("skydsp", .{
       .target = target,
       .optimize = optimize,
       .sample_rate = @as(usize, 48000),
       .block_size = @as(usize, 128),
       .output_channels = @as(u8, 2),
       .channel_format = .interleaved,
       .sample_format = .f32,
   });

   app_mod.addImport("skydsp", skydsp_dep.module("skydsp"));
   ```

4. Use `skydsp.config` as the read-only single source of truth in your Zig code:
   ```zig
   const skydsp = @import("skydsp");

   const Sample = skydsp.config.Sample;
   const block_size = skydsp.config.block_size;
   ```

### Build Configuration Options

| Option | Type | Default | Description |
| --- | --- | --- | --- |
| `sample_rate` | `usize` | `48000` | Audio sample rate in Hz |
| `block_size` | `usize` | `128` | Power-of-two buffer block size |
| `output_channels` | `u8` | `1` | Number of output audio channels |
| `channel_format` | `enum { interleaved, planar }` | `.interleaved` | Memory layout of channels |
| `sample_format` | `enum { i16, i24, i32, f32 }` | `.f32` | Sample representation |
| `cli` | `bool` | `false` | Build the example `skydspcli` executable |

---

## SkyDSPCLI (Example CLI)
SkyDSPCLI is an example CLI program for showcasing SkyDSPLib. It allows users to specify the shape and frequency of waveforms to be generated. If the user specifies more than one wave, the program will automatically mix these waves together into a single audio stream. The program will then write the output to a wav file for the user to listen to with a media player of their choice.

## Building the project
Requires Zig version 0.17.1
```bash
# Check library compilation
zig build check

# Run library unit tests
zig build test

# Build the optional example CLI
zig build -Dcli=true
```

## Example usage
### Generic Usage 
``` Bash
./skydspcli [OPTIONS]
``` 

### Specific example
``` Bash
./skydspcli --wave triangle:50 --wave sine:500 --length 10 --out output.wav
``` 

## Options syntax

- --wave <wave_shape>:<frequency_hz>
    - Expects the user to provide a wave shape and a frequency separated by a colon.
    - Valid wave shapes include: sine, square, triangle, sawtooth.
    - Frequency is provided in hz.

- --length <seconds>
    - Specifies how long the .wav file will be in seconds.
    - This argument is not required and will default to 10 seconds if omitted.

- --out <file_name>
    - Specifies the name of the output file.
    - The file is created relative to the directory the executable is ran from.
    - This argument is not required and will default to "output.wav" if omitted.
