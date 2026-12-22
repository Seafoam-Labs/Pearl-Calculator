//! The app's part in appearance is only this: get Pearl's committed selection
//! through libpearl's contract, and hand libpearl the palette libpearl owns. No
//! shapes of its own are defined here; every type is libpearl's.
const std = @import("std");
const pearl = @import("libpearl_pure");

const read_limit: usize = 16384;
const max_depth: usize = 8;

pub const Variant = pearl.selection.Variant;

/// Pearl's committed variant, read through libpearl's contract. A committed
/// Pearl appearance is the authority; null means Pearl made no claim.
pub fn variantFromCommitted(allocator: std.mem.Allocator, text: []const u8) ?Variant {
    pearl.util.boundedJson(text, read_limit, max_depth) catch return null;
    const dom = std.json.parseFromSlice(
        std.json.Value,
        allocator,
        text,
        .{ .ignore_unknown_fields = true },
    ) catch return null;
    defer dom.deinit();

    const theme = pearl.wire.field(dom.value, "theme") catch return null;
    const committed = pearl.wire.read(pearl.selection.Theme, allocator, theme) catch return null;
    return committed.variant;
}

/// Resolution order: Pearl's claim first, then the GTK fallback, then dark.
pub fn resolve(committed: ?Variant, gtk_fallback: ?Variant) Variant {
    if (committed) |claim| return claim;
    if (gtk_fallback) |fallback| return fallback;
    return .dark;
}

pub fn variantFromGtk(prefer_dark: bool) ?Variant {
    if (!prefer_dark) return null;
    return .dark;
}

/// The scope name libpearl's palette is published under.
pub fn scope(variant: Variant) [:0]const u8 {
    return switch (variant) {
        .dark => "pearl-dark",
        .light => "pearl-light",
    };
}

/// Only looked for under the config directory; no path traversal.
pub fn configDir(allocator: std.mem.Allocator, xdg_config: ?[]const u8, home: ?[]const u8) ?[]u8 {
    if (xdg_config) |config| {
        if (config.len > 0) return allocator.dupe(u8, config) catch null;
    }
    if (home) |h| {
        if (h.len > 0) return std.fs.path.join(allocator, &.{ h, ".config" }) catch null;
    }
    return null;
}

test "the committed theme section decodes through libpearl's contract" {
    const alloc = std.testing.allocator;
    const doc = "{\"night_light\":{\"enabled\":false},\"theme\":{\"variant\":\"dark\",\"seed\":\"#6750a4\",\"source\":\"wallpaper\",\"scheme\":\"tonal_spot\"},\"font_size\":14}";
    try std.testing.expectEqual(Variant.dark, variantFromCommitted(alloc, doc) orelse return error.TestUnexpectedResult);

    // A document with no theme section is no claim, so the fallback decides.
    try std.testing.expectEqual(Variant.light, resolve(variantFromCommitted(alloc, "{\"font_size\":14}"), Variant.light));
    try std.testing.expectEqual(Variant.dark, resolve(null, null));

    // Malformed JSON is refused by the bound, not parsed.
    try std.testing.expectEqual(null, variantFromCommitted(alloc, "{\"theme\":{\"variant\":\"light\"}}}"));
    try std.testing.expectEqualStrings("pearl-dark", scope(.dark));
    try std.testing.expectEqualStrings("pearl-light", scope(.light));
}
