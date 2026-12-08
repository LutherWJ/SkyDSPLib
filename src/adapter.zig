pub fn Adapter(comptime Sample: type, comptime block_size: usize) type {
    return struct {
        pub fn monoToStereo(in: *[block_size]Sample, out: *[2][block_size]Sample) void {
            for (0..block_size) |i| {
                const out_idx = i * 2;
                out[out_idx] = in[i];
                out[out_idx + 1] = in[i];
            }
        }

        pub fn stereoToMono(in: *[2][block_size]Sample, out: *[block_size]Sample) void {
            for (0..block_size) |i| {
                const in_idx = i * 2;
                out[i] = (in[in_idx] + in[in_idx + 1]) / 2;
            }
        }
    };
}
