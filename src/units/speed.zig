//! Speed. Base unit: metre per second.

const std = @import("std");
const units = @import("unit.zig");

pub const table = [_]units.Unit{
    units.scaled("mps", 1),
    units.scaled("kmh", 1.0 / 3.6),
    units.scaled("mph", 0.44704),
    units.scaled("knot", 1852.0 / 3600.0),
    units.scaled("fps", 0.3048),
};

pub const name = "Speed";
pub const defaults = units.Pair{ .from = 1, .to = 2 }; // kmh, mph

test "speed matches the published definitions" {
    const tolerance = 1e-7;
    try units.expectUnit(&table, "1 mph", "mph", "kmh", 1.609344, tolerance);
    try units.expectUnit(&table, "1 knot", "knot", "kmh", 1.852, tolerance);
    try units.expectUnit(&table, "1 kmh", "kmh", "mps", 1.0 / 3.6, tolerance);
    try units.expectUnit(&table, "1 mph", "mph", "fps", 22.0 / 15.0, tolerance);

    try std.testing.expectEqual(@as(usize, 1), units.index(&table, "kmh").?);
    try std.testing.expectEqual(@as(usize, 2), units.index(&table, "mph").?);
    try units.expectUnit(&table, "100", "kmh", "mph", 62.1371192237334, 1e-9);
}
