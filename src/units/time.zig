//! Time. Base unit: second.

const std = @import("std");
const units = @import("unit.zig");

pub const table = [_]units.Unit{
    units.scaled("ns", 1e-9),
    units.scaled("us", 1e-6),
    units.scaled("ms", 1e-3),
    units.scaled("s", 1),
    units.scaled("min", 60),
    units.scaled("h", 3600),
    units.scaled("d", 86400),
    units.scaled("wk", 604800),
    units.scaled("yr", 31557600), // the Julian year, 365.25 days
};

pub const name = "Time";
pub const defaults = units.Pair{ .from = 4, .to = 5 }; // min, h

test "time matches the published definitions" {
    const tolerance = 1e-7;
    try units.expectUnit(&table, "1 min", "min", "s", 60, tolerance);
    try units.expectUnit(&table, "1 h", "h", "min", 60, tolerance);
    try units.expectUnit(&table, "1 d", "d", "h", 24, tolerance);
    try units.expectUnit(&table, "1 wk", "wk", "d", 7, tolerance);
    try units.expectUnit(&table, "1 yr", "yr", "d", 365.25, tolerance);
    try units.expectUnit(&table, "1 ms", "ms", "us", 1000, tolerance);

    try std.testing.expectEqual(@as(usize, 4), units.index(&table, "min").?);
    try std.testing.expectEqual(@as(usize, 5), units.index(&table, "h").?);
    try units.expectUnit(&table, "1", "min", "h", 1.0 / 60.0, 1e-9);
}
