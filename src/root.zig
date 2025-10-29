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
                self.recv_cond.wait(&self.mutex);
            }

            // SAFETY: We checked that the queue length is greater than zero.
            const value = self.queue.popBack().?;
            self.send_cond.signal();

            return value;
        }
    };
}

const TestError = struct {
    mutex: std.Thread.Mutex = .{},
    errors: std.ArrayList([]const u8),
    allocator: std.mem.Allocator,

    fn init(allocator: std.mem.Allocator) TestError {
        return TestError{
            .errors = std.ArrayList([]const u8){},
            .allocator = allocator,
        };
    }

    fn deinit(self: *TestError) void {
        for (self.errors.items) |error_msg| {
            self.allocator.free(error_msg);
        }
        self.errors.deinit(self.allocator);
    }

    fn addError(self: *TestError, comptime fmt: []const u8, args: anytype) void {
        self.mutex.lock();
        defer self.mutex.unlock();

        const error_msg = std.fmt.allocPrint(self.allocator, fmt, args) catch return;
        self.errors.append(self.allocator, error_msg) catch return;
    }

    fn hasErrors(self: *TestError) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.errors.items.len > 0;
    }

    fn printErrors(self: *TestError) void {
        self.mutex.lock();
        defer self.mutex.unlock();

        for (self.errors.items) |error_msg| {
            std.debug.print("Test Error: {s}\n", .{error_msg});
        }
    }
};

test "Channel capacity and blocking behavior" {
    const allocator = std.testing.allocator;

    var channel = try Channel(u32).init(2, allocator);
    defer channel.deinit();

    try channel.send(1);
    try channel.send(2);

    try std.testing.expectEqual(@as(usize, 2), channel.queue.len);

    const msg1 = channel.recv();
    const msg2 = channel.recv();

    try std.testing.expectEqual(@as(u32, 1), msg1);
    try std.testing.expectEqual(@as(u32, 2), msg2);
    try std.testing.expectEqual(@as(usize, 0), channel.queue.len);
}

test "Channel should send 10 struct messages to another thread" {
    const allocator = std.testing.allocator;

    const Person = struct {
        first_name: []const u8,
        last_name: []const u8,
        age: u8,
    };

    const persons = [_]Person{
        .{ .first_name = "Alice", .last_name = "Smith", .age = 30 },
        .{ .first_name = "Bob", .last_name = "Johnson", .age = 25 },
        .{ .first_name = "Charlie", .last_name = "Brown", .age = 28 },
        .{ .first_name = "Diana", .last_name = "White", .age = 32 },
        .{ .first_name = "Ethan", .last_name = "Davis", .age = 27 },
        .{ .first_name = "Fiona", .last_name = "Miller", .age = 29 },
        .{ .first_name = "George", .last_name = "Wilson", .age = 31 },
        .{ .first_name = "Hannah", .last_name = "Moore", .age = 26 },
        .{ .first_name = "Ian", .last_name = "Taylor", .age = 33 },
        .{ .first_name = "Julia", .last_name = "Anderson", .age = 24 },
    };

    var channel = try Channel(Person).init(10, allocator);
    defer channel.deinit();

    var test_errors = TestError.init(allocator);
    defer test_errors.deinit();

    const Callbacks = struct {
        fn sender(comptime T: type, ch: *Channel(T), values: []const T) void {
            for (values, 0..) |value, i| {
                ch.send(value) catch |err| {
                    std.debug.print("Failed to send message {}: {}\n", .{ i, err });
                    return;
                };
            }
        }

        fn receiver(comptime T: type, ch: *Channel(T), values: []const T, errors: *TestError) void {
            const values_length = values.len;

            for (0..values_length) |i| {
                const received = ch.recv();

                if (std.meta.eql(received, values[i]) == false) {
                    errors.addError("Index {}: expected {any}, got {any}", .{ i, values[i], received });
                }
            }
        }
    };

    var receiver_thread = try std.Thread.spawn(.{}, Callbacks.receiver, .{ Person, &channel, &persons, &test_errors });
    var sender_thread = try std.Thread.spawn(.{}, Callbacks.sender, .{ Person, &channel, &persons });

    receiver_thread.join();
    sender_thread.join();

    if (test_errors.hasErrors()) {
        test_errors.printErrors();
    }

    try std.testing.expect(!test_errors.hasErrors());
}
