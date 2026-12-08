const std = @import("std");

pub const RingBufferError = error{
    BufferFull,
    BufferEmpty,
};

pub fn RingBuffer(comptime T: type, capacity: usize) type {
    return struct {
        buffer: [capacity]T,
        head: usize = 0,
        tail: usize = 0,
        len: usize = 0,

        pub fn push(self: @This(), item: T) !void {
            if (self.len == capacity) {
                return RingBufferError.BufferFull;
            }

            self.buffer[self.head] = item;
            self.head = (self.head + 1) % capacity;
            self.len += 1;
        }

        pub fn pop(self: @This()) !T {
            if (self.len == 0) {
                return RingBufferError.BufferEmpty;
            }

            const item = self.buffer[self.tail];
            self.tail = (self.tail + 1) % capacity;
            self.len -= 1;
            return item;
        }
    };
}
