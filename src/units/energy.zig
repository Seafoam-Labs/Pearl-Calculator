//! Energy. Base unit: joule.

const std = @import("std");
const units = @import("unit.zig");

pub const table = [_]units.Unit{
    units.scaled("j", 1),
    units.scaled("kj", 1e3),
    units.scaled("mj", 1e6),
    units.scaled("cal", 4.184),
    units.scaled("kcal", 4184),
    units.scaled("wh", 3600),
    units.scaled("kwh", 3.6e6),
    units.scaled("btu", 1055.05585),
    units.scaled("ev", 1.602176634e-19),
};

pub const name = "Energy";
pub const defaults = units.Pair{ .from = 1, .to = 4 }; // kj, kcal

test "energy matches the published definitions" {
    const tolerance = 1e-7;
    try units.expectUnit(&table, "1 btu", "btu", "j", 1055.05585, tolerance);
    try units.expectUnit(&table, "1 kcal", "kcal", "cal", 1000, tolerance);
    try units.expectUnit(&table, "1 wh", "wh", "j", 3600, tolerance);
    try units.expectUnit(&table, "1 kwh", "kwh", "wh", 1000, tolerance);
    try units.expectUnit(&table, "1 ev", "ev", "j", 1.602176634e-19, tolerance);

    try std.testing.expectEqual(@as(usize, 1), units.index(&table, "kj").?);
    try std.testing.expectEqual(@as(usize, 4), units.index(&table, "kcal").?);
    try units.expectUnit(&table, "1", "kj", "kcal", 1000.0 / 4184.0, 1e-9);
}
