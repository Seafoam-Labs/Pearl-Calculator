//! Power. Base unit: watt.

const std = @import("std");
const units = @import("unit.zig");

pub const table = [_]units.Unit{
    units.scaled("w", 1),
    units.scaled("kw", 1e3),
    units.scaled("mw", 1e6),
    units.scaled("hp", 745.6998715822708),
    units.scaled("btuh", 1055.05585 / 3600.0),
};

pub const name = "Power";
pub const defaults = units.Pair{ .from = 1, .to = 3 }; // kw, hp

test "power matches the published definitions" {
    const tolerance = 1e-7;
    try units.expectUnit(&table, "1 hp", "hp", "w", 745.6998715822708, tolerance);
    try units.expectUnit(&table, "1 kw", "kw", "w", 1000, tolerance);
    try units.expectUnit(&table, "1 btuh", "btuh", "w", 1055.05585 / 3600.0, tolerance);

    try std.testing.expectEqual(@as(usize, 1), units.index(&table, "kw").?);
    try std.testing.expectEqual(@as(usize, 3), units.index(&table, "hp").?);
    try units.expectUnit(&table, "1", "kw", "hp", 1000.0 / 745.6998715822708, 1e-9);
}
