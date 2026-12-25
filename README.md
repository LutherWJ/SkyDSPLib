# SkyDSP and SkyDSPCLI
SkyDSPCLI is an example CLI program for showcasing SkyDSPLib. It allows users to specify the shape and frequency of waveforms to be generated. If the user specifies more than one wave, the program will automatically mix these waves together into a single audio stream. The program will then write the output to a wav file for the user to listen to with a media player of their choice.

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
