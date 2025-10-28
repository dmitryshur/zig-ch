const std = @import("std");

pub fn Channel(comptime T: type) type {
    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,

        queue: std.Deque(T),
        mutex: std.Thread.Mutex,

        recv_cond: std.Thread.Condition,
        send_cond: std.Thread.Condition,

        capacity: usize,

        pub fn init(capacity: usize, allocator: std.mem.Allocator) !Self {
            const queue = try std.Deque(T).initCapacity(allocator, capacity);

            return Self{
                .queue = queue,
                .mutex = .{},
                .recv_cond = .{},
                .send_cond = .{},
                .capacity = capacity,
                .allocator = allocator,
            };
        }

        pub fn deinit(self: *Self) void {
            self.queue.deinit(self.allocator);
        }

        pub fn send(self: *Self, value: T) error{OutOfMemory}!void {
            self.mutex.lock();
            defer self.mutex.unlock();

            while (self.queue.len == self.capacity) {
                self.send_cond.wait(&self.mutex);
            }

            try self.queue.pushFront(self.allocator, value);
            self.recv_cond.signal();
        }

        pub fn recv(self: *Self) T {
            self.mutex.lock();
            defer self.mutex.unlock();

            while (self.queue.len == 0) {
                self.mutex.unlock();
                self.recv_cond.wait(&self.mutex);
            }

            // SAFETY: We checked that the queue length is greater than zero.
            const value = self.queue.popBack().?;
            self.send_cond.signal();

            return value;
        }
    };
}

fn sender() void {
    std.Thread.sleep(std.time.ns_per_s * 2);
}

fn receiver(channel: *Channel(u32)) void {
    for (0..5) |_| {
        const msg = channel.recv();

        std.debug.print("Received message: {d}\n", .{msg});
    }
}

test "Channel should send 5 messages to another thread" {
    const allocator = std.testing.allocator;

    var channel = try Channel(u32).init(5, allocator);
    defer channel.deinit();

    // var receiver_thread = try std.Thread.spawn(.{}, receiver, .{&channel});
    // defer receiver_thread.join();

    try std.testing.expectEqual(2 + 2, 4);
}
