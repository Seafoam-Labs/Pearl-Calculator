//! Volume. Base unit: cubic metre.

const std = @import("std");
const units = @import("unit.zig");

pub const table = [_]units.Unit{
    units.scaled("ml", 1e-6),
    units.scaled("cl", 1e-5),
    units.scaled("l", 1e-3),
    units.scaled("cup", 0.0002365882365),
    units.scaled("qt", 0.000946352946),
    units.scaled("gal", 0.00378541178),
    units.scaled("in3", 1.6387064e-5), // 254^3 cm^3, not the published rounded 1.6387061e-5
    units.scaled("ft3", 0.028316846592),
    units.scaled("yd3", 0.764554857984), // exactly 27 ft3
    units.scaled("m3", 1),
};

pub const name = "Volume";
pub const defaults = units.Pair{ .from = 2, .to = 5 }; // l, gal

test "volume matches the published definitions" {
    const tolerance = 1e-7;
    try units.expectUnit(&table, "1 gal", "gal", "l", 3.78541178, tolerance);
    try units.expectUnit(&table, "1 gal", "gal", "qt", 4, tolerance);
    try units.expectUnit(&table, "1 qt", "qt", "cup", 4, tolerance);
    try units.expectUnit(&table, "1 l", "l", "ml", 1000, tolerance);
    try units.expectUnit(&table, "1 ft3", "ft3", "in3", 1728, tolerance);
    try units.expectUnit(&table, "1 cup", "cup", "ml", 236.5882365, tolerance);
    try units.expectUnit(&table, "1 yd3", "yd3", "ft3", 27, tolerance);

    try std.testing.expectEqual(@as(usize, 2), units.index(&table, "l").?);
    try std.testing.expectEqual(@as(usize, 5), units.index(&table, "gal").?);
    try units.expectUnit(&table, "1", "l", "gal", 1e-3 / 0.00378541178, 1e-9);
}
