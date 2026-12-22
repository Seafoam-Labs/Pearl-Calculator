//! Length. Base unit: metre.

const std = @import("std");
const units = @import("unit.zig");

pub const table = [_]units.Unit{
    units.scaled("nm", 1e-9),
    units.scaled("um", 1e-6),
    units.scaled("mm", 1e-3),
    units.scaled("cm", 1e-2),
    units.scaled("m", 1),
    units.scaled("km", 1e3),
    units.scaled("in", 0.0254),
    units.scaled("ft", 0.3048),
    units.scaled("yd", 0.9144),
    units.scaled("mi", 1609.344),
    units.scaled("nmi", 1852),
};

pub const name = "Length";
pub const defaults = units.Pair{ .from = 5, .to = 9 }; // km, mi

test "length matches the published definitions" {
    const tolerance = 1e-7;
    try units.expectUnit(&table, "1 mi", "km", "km", 1.609344, tolerance);
    try units.expectUnit(&table, "1 nmi", "nmi", "km", 1.852, tolerance);
    try units.expectUnit(&table, "1 in", "in", "cm", 2.54, tolerance);
    try units.expectUnit(&table, "1 ft", "ft", "in", 12, tolerance);
    try units.expectUnit(&table, "1 yd", "yd", "ft", 3, tolerance);
    try units.expectUnit(&table, "1 km", "km", "m", 1000, tolerance);

    // The pair the mode opens on, so the indices `defaults` names are the units it
    // was written for.
    try std.testing.expectEqual(@as(usize, 5), units.index(&table, "km").?);
    try std.testing.expectEqual(@as(usize, 9), units.index(&table, "mi").?);
    try units.expectUnit(&table, "10", "km", "mi", 6.21371192237334, 1e-12);
}
