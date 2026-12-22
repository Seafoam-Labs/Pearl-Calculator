//! Area. Base unit: square metre.

const std = @import("std");
const units = @import("unit.zig");

pub const table = [_]units.Unit{
    units.scaled("sqmm", 1e-6),
    units.scaled("sqcm", 1e-4),
    units.scaled("sqm", 1),
    units.scaled("ha", 1e4),
    units.scaled("sqkm", 1e6),
    units.scaled("sqin", 0.00064516),
    units.scaled("sqft", 0.09290304),
    units.scaled("sqyd", 0.83612736), // exactly 9 sqft
    units.scaled("sqmi", 2589988.110336),
};

pub const name = "Area";
pub const defaults = units.Pair{ .from = 2, .to = 6 }; // sqm, sqft

test "area matches the published definitions" {
    const tolerance = 1e-7;
    try units.expectUnit(&table, "1 ha", "ha", "sqm", 10000, tolerance);
    try units.expectUnit(&table, "1 sqkm", "sqkm", "ha", 100, tolerance);
    try units.expectUnit(&table, "1 sqft", "sqft", "sqin", 144, tolerance);
    try units.expectUnit(&table, "1 sqyd", "sqyd", "sqft", 9, tolerance);

    try std.testing.expectEqual(@as(usize, 2), units.index(&table, "sqm").?);
    try std.testing.expectEqual(@as(usize, 6), units.index(&table, "sqft").?);
    try units.expectUnit(&table, "1", "sqm", "sqft", 10.76391041670972, 1e-9);
}
