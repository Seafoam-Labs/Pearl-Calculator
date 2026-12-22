//! Angle. Base unit: radian.

const std = @import("std");
const units = @import("unit.zig");

pub const table = [_]units.Unit{
    units.scaled("rad", 1),
    units.scaled("deg", std.math.pi / 180.0),
    units.scaled("grad", std.math.pi / 200.0),
    units.scaled("arcmin", std.math.pi / 10800.0),
    units.scaled("arcsec", std.math.pi / 648000.0),
    units.scaled("turn", 2 * std.math.pi),
};

pub const name = "Angle";
pub const defaults = units.Pair{ .from = 1, .to = 0 }; // deg, rad

test "angle matches the published definitions" {
    const tolerance = 1e-7;
    try units.expectUnit(&table, "180 deg", "deg", "rad", std.math.pi, tolerance);
    try units.expectUnit(&table, "1 turn", "turn", "deg", 360, tolerance);
    try units.expectUnit(&table, "1 arcmin", "arcmin", "arcsec", 60, tolerance);
    try units.expectUnit(&table, "1 grad", "grad", "deg", 0.9, tolerance);

    try std.testing.expectEqual(@as(usize, 1), units.index(&table, "deg").?);
    try std.testing.expectEqual(@as(usize, 0), units.index(&table, "rad").?);
    try units.expectUnit(&table, "1", "deg", "rad", 0.017453292519943295, 1e-12);
}
