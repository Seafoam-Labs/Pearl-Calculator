//! Pressure. Base unit: pascal.

const std = @import("std");
const units = @import("unit.zig");

pub const table = [_]units.Unit{
    units.scaled("pa", 1),
    units.scaled("hpa", 100),
    units.scaled("kpa", 1e3),
    units.scaled("mpa", 1e6),
    units.scaled("bar", 1e5),
    units.scaled("atm", 101325),
    units.scaled("mmhg", 101325.0 / 760.0),
    units.scaled("psi", 6894.757293168),
};

pub const name = "Pressure";
pub const defaults = units.Pair{ .from = 5, .to = 7 }; // atm, psi

test "pressure matches the published definitions" {
    const tolerance = 1e-7;
    try units.expectUnit(&table, "1 atm", "atm", "mmhg", 760, tolerance);
    try units.expectUnit(&table, "1 atm", "atm", "kpa", 101.325, tolerance);
    try units.expectUnit(&table, "1 bar", "bar", "kpa", 100, tolerance);
    try units.expectUnit(&table, "1 psi", "psi", "pa", 6894.757293168, tolerance);

    try std.testing.expectEqual(@as(usize, 5), units.index(&table, "atm").?);
    try std.testing.expectEqual(@as(usize, 7), units.index(&table, "psi").?);
    try units.expectUnit(&table, "1", "atm", "psi", 14.695948775513401, 1e-9);
}
