//! Temperature. Base unit: kelvin. This is the one affine category: each unit is
//! `scale * quantity + offset`, so a doubled Celsius reading is not a doubled
//! Fahrenheit reading, and a proportional table alone would be wrong.

const std = @import("std");
const units = @import("unit.zig");

pub const table = [_]units.Unit{
    units.shifted("k", 1, 0),
    units.shifted("c", 1, 273.15),
    units.shifted("f", 5.0 / 9.0, 273.15 - 160.0 / 9.0),
    units.shifted("r", 5.0 / 9.0, 0),
};

pub const name = "Temperature";
pub const defaults = units.Pair{ .from = 1, .to = 2 }; // c, f

test "temperature matches the published definitions" {
    const tolerance = 1e-7;
    try units.expectUnit(&table, "100 c", "c", "r", 671.67, tolerance);
    try units.expectUnit(&table, "100 c", "c", "k", 373.15, tolerance);
    try units.expectUnit(&table, "100 c", "c", "f", 212, tolerance);
}

test "temperature is affine, not proportional" {
    try units.expectUnit(&table, "0 c", "c", "f", 32, 1e-12);
    try units.expectUnit(&table, "32 f", "f", "c", 0, 1e-12);
    try units.expectUnit(&table, "0 c", "c", "k", 273.15, 1e-12);
    try units.expectUnit(&table, "273.15 k", "k", "c", 0, 1e-12);
    try units.expectUnit(&table, "0 f", "f", "c", -17.77777777777778, 1e-12);
    try units.expectUnit(&table, "-40 f", "f", "c", -40, 1e-12); // the one point where the scales agree
    try units.expectUnit(&table, "200 c", "c", "f", 392, 1e-12); // a proportional table would give 64
    try units.expectUnit(&table, "2 c", "c", "f", 35.6, 1e-12);
    try units.expectUnit(&table, "0 k", "k", "c", -273.15, 1e-12);
    try units.expectUnit(&table, "1 c", "c", "k", 274.15, 1e-12);

    try std.testing.expectEqual(@as(usize, 1), units.index(&table, "c").?);
    try std.testing.expectEqual(@as(usize, 2), units.index(&table, "f").?);
    try units.expectUnit(&table, "37", "c", "f", 98.6, 1e-9);
}
