const std = @import("std");
const pearl = @import("pearl_pure.zig");
const glib = @import("glib2");
const decode = @import("appearance/decode.zig");
const monitor = @import("appearance/monitor.zig");
const core = @import("core.zig");
const basic = @import("modes/basic.zig");
const scientific = @import("modes/scientific.zig");
const prog = @import("modes/prog.zig");
const store = @import("history.zig");

test {
    _ = @import("core.zig");
    _ = @import("modes/basic.zig");
    _ = @import("modes/scientific.zig");
    _ = @import("history.zig");
    _ = @import("modes/prog.zig");
    _ = @import("security.zig");
    _ = @import("modes/units.zig");
    _ = @import("layout.zig");
    _ = @import("format.zig");
}

test "a completed calculation can be seen in history and re-evaluated after selection" {
    var history = store.History.init(std.testing.allocator);
    defer history.deinit();

    const inputs = [_][]const u8{ "12*(3+4)", "2^3^2", "mod(-7,4)", "0.1+0.2", "1/3" };
    for (inputs) |input| {
        const result = basic.evaluate(input);
        try std.testing.expect(result == .value);
        _ = try history.append(input, result.value.text(), .basic, .dec);
    }

    try std.testing.expectEqual(@as(usize, inputs.len), history.len());
    for (inputs, 0..) |input, i| {
        const position = inputs.len - 1 - i;
        const entry = history.entryAt(position) orelse return error.TestUnexpectedResult;
        try std.testing.expectEqualStrings(input, entry.expression);
        const recalled = basic.evaluate(entry.expression);
        try std.testing.expect(recalled == .value);
        try std.testing.expectEqualStrings(entry.result, recalled.value.text());
    }
    try std.testing.expect(history.entryAt(inputs.len) == null);
}

test "the mode toggle gates functions without changing shared arithmetic" {
    try std.testing.expect(basic.evaluate("sqrt(16)") == .diagnostic);
    try std.testing.expect(scientific.evaluate("sqrt(16)") == .value);
    try std.testing.expectEqualStrings("4", scientific.evaluate("sqrt(16)").value.text());
    try std.testing.expectEqualStrings("4", basic.evaluate("4").value.text());
    var history = store.History.init(std.testing.allocator);
    defer history.deinit();
    _ = try history.append("sqrt(16)", scientific.evaluate("sqrt(16)").value.text(), .scientific, .dec);
    _ = try history.append("2+2", basic.evaluate("2+2").value.text(), .basic, .dec);
    try std.testing.expectEqualStrings("2+2", history.entryAt(0).?.expression);
    try std.testing.expectEqualStrings("4", history.entryAt(0).?.result);
    try std.testing.expectEqualStrings("sqrt(16)", history.entryAt(1).?.expression);
    try std.testing.expectEqual(@as(core.Mode, .basic), history.entryAt(0).?.mode);
    try std.testing.expectEqual(@as(core.Mode, .scientific), history.entryAt(1).?.mode);
    const recalled_mode = history.entryAt(1).?.mode;
    try std.testing.expect(scientific.evaluate("sqrt(16)") == .value);
    try std.testing.expect(basic.evaluate("sqrt(16)") == .diagnostic);
    try std.testing.expect(recalled_mode == .scientific);
}

test "recalling a row restores its mode and a later mode change leaves history intact" {
    var history = store.History.init(std.testing.allocator);
    defer history.deinit();

    _ = try history.append("log(8)", scientific.evaluate("log(8)").value.text(), .scientific, .dec);
    const recalled = history.entryAt(0).?;
    try std.testing.expectEqual(@as(core.Mode, .scientific), recalled.mode);
    try std.testing.expect(scientific.evaluate(recalled.expression) == .value);

    try std.testing.expectEqual(@as(core.Mode, .scientific), history.entryAt(0).?.mode);
    try std.testing.expect(basic.evaluate(recalled.expression) == .diagnostic);
    const again = history.entryAt(0).?;
    try std.testing.expectEqualStrings(recalled.expression, again.expression);
    try std.testing.expectEqualStrings(recalled.result, again.result);
    try std.testing.expectEqual(@as(core.Mode, .scientific), again.mode);
    try std.testing.expect(scientific.evaluate(again.expression) == .value);
}

test "the display position used by selection is stable across appends" {
    var history = store.History.init(std.testing.allocator);
    defer history.deinit();
    _ = try history.append("sin(pi)", scientific.evaluate("sin(pi)").value.text(), .scientific, .dec);
    _ = try history.append("6/3", basic.evaluate("6/3").value.text(), .basic, .dec);

    try std.testing.expectEqual(@as(core.Mode, .basic), history.entryAt(0).?.mode);
    try std.testing.expectEqual(@as(core.Mode, .scientific), history.entryAt(1).?.mode);
    try std.testing.expectEqualStrings("sin(pi)", history.entryAt(1).?.expression);

    _ = try history.append("9 or 10", prog.evaluate("9 or 10", .hex, prog.default_word).value.text(), .programmer, .hex);
    const programmer = history.entryAt(0).?;
    try std.testing.expectEqual(@as(core.Mode, .programmer), programmer.mode);
    try std.testing.expectEqual(@as(core.Base, .hex), programmer.base);
    try std.testing.expectEqualStrings("19", prog.evaluate(programmer.expression, programmer.base, prog.default_word).value.text());
}

const read_limit: usize = 16384;
const max_depth: usize = 8;

const palette_json = "{\"surface\":\"#141218\",\"low\":\"#1d1b20\",\"container\":\"#211f26\",\"high\":\"#2b2930\",\"text\":\"#e6e0e9\",\"secondary\":\"#cac4d0\",\"primary\":\"#d0bcff\",\"on_primary\":\"#381e72\",\"primary_container\":\"#4f378b\",\"on_container\":\"#eaddff\",\"outline\":\"#79747e\",\"error_color\":\"#ffb4ab\",\"error_container\":\"#601410\"}";

const light_palette_json = "{\"surface\":\"#f8f9ff\",\"low\":\"#f2f3f9\",\"container\":\"#eceef4\",\"high\":\"#e6e8ee\",\"text\":\"#191c20\",\"secondary\":\"#42474e\",\"primary\":\"#35618e\",\"on_primary\":\"#ffffff\",\"primary_container\":\"#d1e4ff\",\"on_container\":\"#001d35\",\"outline\":\"#73777f\",\"error_color\":\"#ba1a1a\",\"error_container\":\"#ffdad6\"}";

// Leak-parsed to match decode.read: Snapshot string fields alias `alloc`, so
// these tests run on arenas that outlive the snapshot.
fn readSnapshot(alloc: std.mem.Allocator, text: []const u8) ?pearl.appearance.Snapshot {
    pearl.util.boundedJson(text, read_limit, max_depth) catch return null;
    const dom = std.json.parseFromSliceLeaky(std.json.Value, alloc, text, .{ .ignore_unknown_fields = true }) catch return null;
    return pearl.appearance.Snapshot.read(alloc, dom) catch null;
}

fn strictRead(alloc: std.mem.Allocator, text: []const u8) anyerror!pearl.appearance.Snapshot {
    try pearl.util.boundedJson(text, read_limit, max_depth);
    const dom = try std.json.parseFromSliceLeaky(std.json.Value, alloc, text, .{ .ignore_unknown_fields = true });
    return pearl.appearance.Snapshot.read(alloc, dom);
}

fn watchFired(context: *anyopaque) callconv(.c) void {
    const fired: *bool = @ptrCast(@alignCast(context));
    fired.* = true;
}

fn pumpMainContext(fired: *const bool, ms: i64) void {
    const ctx = glib.MainContext.default();
    const deadline = glib.getMonotonicTime() + ms * std.time.us_per_ms;
    while (!fired.* and glib.getMonotonicTime() < deadline) {
        _ = ctx.iteration(0);
    }
}

test "the app follows the user theme from Pearl's real files and reacts live to a change" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const dir = try std.fmt.allocPrintSentinel(alloc, "{s}/devario-follow-{d}/pearl", .{ std.mem.span(glib.getTmpDir()), glib.getMonotonicTime() }, 0);
    if (glib.mkdirWithParents(dir, 0o700) != 0) return error.TestUnexpectedResult;
    const prefs = try std.fmt.allocPrintSentinel(alloc, "{s}/preferences.json", .{dir}, 0);
    const publication = try std.fmt.allocPrintSentinel(alloc, "{s}/appearance.json", .{dir}, 0);
    const p: decode.Path = .{ .preferences = prefs, .publication = publication };

    // Pearl writes the settings document shape; the committed claim is the nested theme object.
    const settings_json = "{\"version\":1,\"theme\":{\"mode\":\"dynamic\",\"variant\":\"light\",\"scheme\":\"tonal_spot\",\"source\":\"wallpaper\",\"seed\":\"#6750a4\"}}";
    if (glib.fileSetContents(prefs, settings_json, settings_json.len, null) == 0) return error.TestUnexpectedResult;
    try std.testing.expectEqual(pearl.selection.Variant.light, decode.snapshotFrom(alloc, p).variant);

    // A minimal publication takes precedence for the palette; the committed claim
    // carries the variant when the publication has none.
    const published_json = "{\"version\":1,\"palette\":" ++ palette_json ++ "}";
    if (glib.fileSetContents(publication, published_json, published_json.len, null) == 0) return error.TestUnexpectedResult;
    const combined = decode.snapshotFrom(alloc, p);
    try std.testing.expectEqual(pearl.selection.Variant.light, combined.variant);
    try std.testing.expectEqualStrings("#141218", combined.palette.surface);

    // Live reaction: a change to the watched file fires the handler, like appearanceChanged.
    var fired = false;
    var watch: monitor.Watch = .{};
    try watch.bind(publication, &fired, watchFired);
    defer watch.stop();

    // A different file in the same directory must not fire.
    const decoy = try std.fmt.allocPrintSentinel(alloc, "{s}/other.json", .{dir}, 0);
    if (glib.fileSetContents(decoy, "{}", 2, null) == 0) return error.TestUnexpectedResult;
    pumpMainContext(&fired, 1000);
    try std.testing.expect(!fired);

    // The user changes their theme through Pearl; the app must notice.
    const changed_json = "{\"version\":1,\"palette\":" ++ light_palette_json ++ "}";
    if (glib.fileSetContents(publication, changed_json, changed_json.len, null) == 0) return error.TestUnexpectedResult;
    pumpMainContext(&fired, 3000);
    try std.testing.expect(fired);

    // What refreshAppearance does on the event: re-read and re-apply the user's choice.
    const refreshed = decode.snapshotFrom(alloc, p);
    try std.testing.expectEqual(pearl.selection.Variant.light, refreshed.variant);
    try std.testing.expectEqualStrings("#f8f9ff", refreshed.palette.surface);
}

test "Pearl's real file shapes decode through libpearl's wire types" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // Settings document shape: the committed claim is the nested theme object.
    const settings = decode.settingsFromText(alloc, "{\"version\":1,\"theme\":{\"mode\":\"dynamic\",\"variant\":\"light\",\"scheme\":\"tonal_spot\",\"source\":\"wallpaper\",\"seed\":\"#6750a4\"},\"font\":\"Inter\",\"font_size\":15,\"density\":\"normal\",\"reduced_motion\":false}") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(pearl.selection.Variant.light, settings.variant);
    try std.testing.expectEqual(pearl.selection.Mode.dynamic, settings.mode);
    try std.testing.expectEqualStrings("Inter", settings.font);
    try std.testing.expectEqual(@as(u8, 15), settings.font_size);

    // Minimal publication shape: palette only, variant absent.
    const minimal = decode.publicationFromText(alloc, "{\"version\":1,\"palette\":" ++ light_palette_json ++ "}") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(null, minimal.variant);
    try pearl.theme.validate(minimal.palette);
    try std.testing.expectEqualStrings("#f8f9ff", minimal.palette.surface);

    // A publication that carries an explicit variant is honored as-is.
    const explicit = decode.publicationFromText(alloc, "{\"version\":1,\"variant\":\"dark\",\"palette\":" ++ light_palette_json ++ "}") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(pearl.selection.Variant.dark, explicit.variant orelse pearl.selection.Variant.light);

    // Full-shape Snapshot documents still take the strict contract path.
    const full = decode.settingsFromText(alloc, "{\"revision\":\"9\",\"mode\":\"dynamic\",\"variant\":\"light\",\"gtk_name\":\"\",\"font\":\"\",\"font_size\":14,\"density\":\"normal\",\"reduced_motion\":false,\"palette\":" ++ light_palette_json ++ "}") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u64, 9), full.revision);

    // Shapes that are neither are rejected, not guessed.
    try std.testing.expectEqual(null, decode.settingsFromText(alloc, "{\"theme\":\"light\"}"));
    try std.testing.expectEqual(null, decode.publicationFromText(alloc, "{\"version\":1}"));
    try std.testing.expectEqual(null, decode.settingsFromText(alloc, "not json"));
}

test "density and style tokens from Pearl apply through libpearl's conventions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // Density rides Pearl's component CSS through the scoped class.
    try std.testing.expectEqualStrings("pearl-compact", std.mem.span(decode.densityClass(.compact) orelse return error.TestUnexpectedResult));
    try std.testing.expectEqual(null, decode.densityClass(.normal));
    const settings = decode.settingsFromText(alloc, "{\"version\":1,\"theme\":{\"variant\":\"light\"},\"density\":\"compact\"}") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(pearl.selection.Density.compact, settings.density);

    // Bounded tokens render only libpearl's grammar, scoped to the live variant.
    const tokens = try strictRead(alloc, "{\"revision\":\"1\",\"mode\":\"static\",\"variant\":\"light\",\"gtk_name\":\"\",\"font\":\"\",\"font_size\":14,\"density\":\"normal\",\"reduced_motion\":false,\"palette\":" ++ light_palette_json ++ ",\"style_tokens\":{\"card_radius\":12,\"motion_ms\":200}}");
    const sheet = decode.tokensSheet(alloc, tokens) orelse return error.TestUnexpectedResult;
    try std.testing.expect(std.mem.indexOf(u8, sheet, ".pearl-root.pearl-light .pearl-card") != null);
    try std.testing.expect(std.mem.indexOf(u8, sheet, "border-radius: 12px") != null);
    try std.testing.expect(std.mem.indexOf(u8, sheet, "transition-duration: 200ms") != null);

    // Reduced motion zeroes token motion, and out-of-range tokens are rejected.
    const reduced = try strictRead(alloc, "{\"revision\":\"2\",\"mode\":\"static\",\"variant\":\"dark\",\"gtk_name\":\"\",\"font\":\"\",\"font_size\":14,\"density\":\"normal\",\"reduced_motion\":true,\"palette\":" ++ palette_json ++ ",\"style_tokens\":{\"motion_ms\":200}}");
    const reduced_sheet = decode.tokensSheet(alloc, reduced) orelse return error.TestUnexpectedResult;
    try std.testing.expect(std.mem.indexOf(u8, reduced_sheet, "transition-duration: 0ms") != null);
    const out_of_range = try strictRead(alloc, "{\"revision\":\"3\",\"mode\":\"static\",\"variant\":\"dark\",\"gtk_name\":\"\",\"font\":\"\",\"font_size\":14,\"density\":\"normal\",\"reduced_motion\":false,\"palette\":" ++ palette_json ++ ",\"style_tokens\":{\"card_radius\":41}}");
    try std.testing.expectEqual(null, decode.tokensSheet(alloc, out_of_range));
    const no_tokens = try strictRead(alloc, "{\"revision\":\"4\",\"mode\":\"static\",\"variant\":\"dark\",\"gtk_name\":\"\",\"font\":\"\",\"font_size\":14,\"density\":\"normal\",\"reduced_motion\":false,\"palette\":" ++ palette_json ++ "}");
    try std.testing.expectEqual(null, decode.tokensSheet(alloc, no_tokens));
}

fn fontSheet(alloc: std.mem.Allocator, snapshot: pearl.appearance.Snapshot) ![:0]const u8 {
    try pearl.theme.validate(snapshot.palette);
    const current = switch (snapshot.variant) {
        .dark => "pearl-dark",
        .light => "pearl-light",
    };
    const base = try pearl.theme.scopedCss(alloc, "", current, snapshot.palette);
    if (snapshot.font.len == 0) return base;
    const quoted = try std.json.Stringify.valueAlloc(alloc, snapshot.font, .{});
    if (snapshot.reduced_motion) return std.fmt.allocPrintSentinel(alloc, "{s}\n.{s} * {{ font-family: {s}; font-size: {d}px; transition-duration: 0ms; animation-duration: 0ms; }}", .{ base, current, quoted, snapshot.font_size }, 0);
    return std.fmt.allocPrintSentinel(alloc, "{s}\n.{s} * {{ font-family: {s}; font-size: {d}px; }}", .{ base, current, quoted, snapshot.font_size }, 0);
}

test "the committed snapshot decodes through libpearl's pure contract" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const snapshot = try strictRead(alloc, "{\"revision\":\"4\",\"mode\":\"dynamic\",\"variant\":\"dark\",\"gtk_name\":\"\",\"font\":\"Inter\",\"font_size\":16,\"density\":\"normal\",\"reduced_motion\":true,\"palette\":" ++ palette_json ++ "}");
    try std.testing.expectEqual(@as(u64, 4), snapshot.revision);
    try std.testing.expectEqual(pearl.selection.Variant.dark, snapshot.variant);
    try std.testing.expectEqualStrings("Inter", snapshot.font);
    try std.testing.expectEqual(@as(u8, 16), snapshot.font_size);
    try std.testing.expect(snapshot.reduced_motion);
    try std.testing.expectEqualStrings("#141218", snapshot.palette.surface);

    const huge = try strictRead(alloc, "{\"revision\":\"18446744073709551615\",\"mode\":\"static\",\"variant\":\"dark\",\"gtk_name\":\"\",\"font\":\"\",\"font_size\":24,\"density\":\"normal\",\"reduced_motion\":false,\"palette\":" ++ palette_json ++ "}");
    try std.testing.expectEqual(@as(u64, std.math.maxInt(u64)), huge.revision);
    try std.testing.expectEqual(@as(u8, 24), huge.font_size);

    try std.testing.expectError(error.MissingField, strictRead(alloc, "{\"revision\":\"18446744073709551615\",\"font_size\":24}"));
    try std.testing.expectError(error.InvalidDecimal, strictRead(alloc, "{\"revision\":\"4.5\",\"mode\":\"static\",\"variant\":\"dark\",\"gtk_name\":\"\",\"font\":\"\",\"font_size\":14,\"density\":\"normal\",\"reduced_motion\":false,\"palette\":" ++ palette_json ++ "}"));
    try std.testing.expectEqual(null, readSnapshot(alloc, "{\"theme\":{\"variant\":\"light\"}}"));
    try std.testing.expectEqual(null, readSnapshot(alloc, "not json"));
}

test "the resolved sheet follows the snapshot palette and font without leftovers" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const snapshot = try strictRead(alloc, "{\"revision\":\"1\",\"mode\":\"static\",\"variant\":\"light\",\"gtk_name\":\"\",\"font\":\"Inter\",\"font_size\":15,\"density\":\"normal\",\"reduced_motion\":false,\"palette\":" ++ palette_json ++ "}");
    const css = try fontSheet(alloc, snapshot);
    try std.testing.expect(std.mem.indexOf(u8, css, "$scope") == null);
    try std.testing.expect(std.mem.indexOf(u8, css, ".pearl-light") != null);
    try std.testing.expect(std.mem.indexOf(u8, css, "font-family: \"Inter\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, css, "font-size: 15px") != null);
    try std.testing.expect(std.mem.indexOf(u8, css, "transition-duration") == null);

    const dark = try strictRead(alloc, "{\"revision\":\"2\",\"mode\":\"static\",\"variant\":\"dark\",\"gtk_name\":\"\",\"font\":\"Inter\",\"font_size\":14,\"density\":\"normal\",\"reduced_motion\":true,\"palette\":" ++ palette_json ++ "}");
    const motion = try fontSheet(alloc, dark);
    try std.testing.expect(std.mem.indexOf(u8, motion, ".pearl-dark") != null);
    try std.testing.expect(std.mem.indexOf(u8, motion, "animation-duration: 0ms") != null);

    try std.testing.expect(std.mem.indexOf(u8, css, pearl.theme.dark.surface) != null);
    try std.testing.expectEqualStrings("#141218", pearl.theme.dark.surface);
    try std.testing.expectEqualStrings("#fdf7ff", pearl.theme.light.surface);
}

test "a palette is rejected when it fails libpearl's contrast contract" {
    const alloc = std.testing.allocator;
    try pearl.theme.validate(pearl.theme.dark);
    try pearl.theme.validate(pearl.theme.light);
    var bad: pearl.theme.Palette = pearl.theme.dark;
    @field(bad, "text") = "#141218";
    try std.testing.expectError(error.InsufficientContrast, pearl.theme.validate(bad));
    var broken: pearl.theme.Palette = pearl.theme.dark;
    @field(broken, "outline") = "notahex";
    try std.testing.expectError(error.InvalidPalette, pearl.theme.validate(broken));
    _ = alloc;
}
test "the mode files share the core types and limits" {
    try std.testing.expectEqualStrings(@typeName(core.Base), @typeName(prog.Base));
    try std.testing.expectEqualStrings(@typeName(core.Outcome), @typeName(@TypeOf(prog.evaluate("1", .hex, .qword))));
    try std.testing.expectEqualStrings(@typeName(core.Diagnostic), @typeName(@TypeOf(prog.evaluate("1/0", .hex, .qword).diagnostic)));
    var history = store.History.init(std.testing.allocator);
    defer history.deinit();
    const entry = try history.append("1", "1", .basic, .dec);
    try std.testing.expectEqualStrings(@typeName(core.Mode), @typeName(@TypeOf(entry.mode)));
    try std.testing.expectEqualStrings(@typeName(core.Base), @typeName(@TypeOf(entry.base)));
    try std.testing.expectEqual(@as(usize, core.input_limit), 512);
    try std.testing.expect(prog.default_word == .qword);
}
