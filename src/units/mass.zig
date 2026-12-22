//! Mass. Base unit: kilogram.

const std = @import("std");
const units = @import("unit.zig");

pub const table = [_]units.Unit{
    units.scaled("mg", 1e-6),
    units.scaled("g", 1e-3),
    units.scaled("kg", 1),
    units.scaled("t", 1e3),
    units.scaled("oz", 0.028349523125),
    units.scaled("lb", 0.45359237),
    units.scaled("st", 6.35029318),
};

pub const name = "Mass";
pub const defaults = units.Pair{ .from = 2, .to = 5 }; // kg, lb

test "mass matches the published definitions" {
    const tolerance = 1e-7;
    try units.expectUnit(&table, "1 lb", "lb", "kg", 0.45359237, tolerance);
    try units.expectUnit(&table, "1 oz", "oz", "g", 28.349523125, tolerance);
    try units.expectUnit(&table, "1 t", "t", "kg", 1000, tolerance);
    try units.expectUnit(&table, "1 st", "st", "lb", 14, tolerance);

    try std.testing.expectEqual(@as(usize, 2), units.index(&table, "kg").?);
    try std.testing.expectEqual(@as(usize, 5), units.index(&table, "lb").?);
    try units.expectUnit(&table, "10", "kg", "lb", 22.0462262184878, 1e-9);
}
