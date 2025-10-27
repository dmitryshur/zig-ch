pub fn adder(a: i32, b: i32) i32 {
    return a + b;
}

test "Adder works" {
    const std = @import("std");

    try std.testing.expect(adder(2, 3) == 5);
}
