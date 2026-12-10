# SkyDSP and SkyDSPCLI

## Building the project
Requires Zig version 0.17.1
``` Bash
zig build
```

## Example usage
### Generic Usage 
``` Bash
./skydspcli [OPTIONS]
``` 

### Specific example
``` Bash
./skydspcli --wave triangle:150 --wave sine:1000 --length 10000 --out output.wav
``` 

## Options syntax

- --wave <wave_shape>:<frequency_hz>
    - Expects the user to provide a wave shape and a frequency separated by a colon.
    - Valid wave shapes include: sine, square, triangle, sawtooth.
    - Frequency is provided in hz.

- --length <milliseconds>
    - Specifies how long the .wav file will be in milliseconds.
    - This argument is not required and will default to 10 seconds if omitted.

- --out <file_name>
    - Specifies the name of the output file.
    - The file is created relative to the directory the executable is ran from.
    - This argument is not required and will default to "output.wav" if omitted.
