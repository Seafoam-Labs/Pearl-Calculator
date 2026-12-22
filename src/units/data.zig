//! Data. Base unit: byte. This category keeps both systems, since that is what
//! people compare: `10 gb to gib`.

const std = @import("std");
const units = @import("unit.zig");

pub const table = [_]units.Unit{
    units.scaled("bit", 0.125),
    units.scaled("byte", 1),
    units.scaled("kb", 1e3),
    units.scaled("mb", 1e6),
    units.scaled("gb", 1e9),
    units.scaled("tb", 1e12),
    units.scaled("pb", 1e15),
    units.scaled("kib", 1024),
    units.scaled("mib", 1048576),
    units.scaled("gib", 1073741824),
    units.scaled("tib", 1099511627776),
    units.scaled("pib", 1125899906842624),
};

pub const name = "Data";
pub const defaults = units.Pair{ .from = 4, .to = 9 }; // gb, gib

test "data matches the published definitions" {
    const tolerance = 1e-7;
    try units.expectUnit(&table, "1 byte", "byte", "bit", 8, tolerance);
    try units.expectUnit(&table, "1 kib", "kib", "byte", 1024, tolerance);
    try units.expectUnit(&table, "1 mib", "mib", "kib", 1024, tolerance);
    try units.expectUnit(&table, "1 gib", "gib", "mib", 1024, tolerance);
    try units.expectUnit(&table, "1 tib", "tib", "gib", 1024, tolerance);
    try units.expectUnit(&table, "1 pib", "pib", "tib", 1024, tolerance);
    try units.expectUnit(&table, "1 gb", "gb", "mb", 1000, tolerance);
    try units.expectUnit(&table, "1 pb", "pb", "kb", 1e12, tolerance);

    // The two systems are not interchangeable, which is the point of the pair.
    try std.testing.expectEqual(@as(usize, 4), units.index(&table, "gb").?);
    try std.testing.expectEqual(@as(usize, 9), units.index(&table, "gib").?);
    try units.expectUnit(&table, "1", "gb", "gib", @as(f64, 1e9) / @as(f64, 1073741824), 1e-9);
}
