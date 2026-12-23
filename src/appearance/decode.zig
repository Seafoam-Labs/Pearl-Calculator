const std = @import("std");
const glib = @import("glib2");
const fallback = @import("gtk.zig");

pub const read_limit: usize = 65536;
pub const max_depth: usize = 8;

pub const Variant = enum { dark, light };
pub const Mode = enum { static, dynamic, gtk, package };
pub const Density = enum { normal, compact };

pub const Palette = struct {
    surface: []const u8,
    low: []const u8,
    container: []const u8,
    high: []const u8,
    text: []const u8,
    secondary: []const u8,
    primary: []const u8,
    on_primary: []const u8,
    primary_container: []const u8,
    on_container: []const u8,
    outline: []const u8,
    error_color: []const u8,
    error_container: []const u8,
};

pub const dark_palette: Palette = .{
    .surface = "#141218",
    .low = "#1d1b20",
    .container = "#211f26",
    .high = "#2b2930",
    .text = "#e6e0e9",
    .secondary = "#cac4d0",
    .primary = "#d0bcff",
    .on_primary = "#381e72",
    .primary_container = "#4f378b",
    .on_container = "#eaddff",
    .outline = "#79747e",
    .error_color = "#ffb4ab",
    .error_container = "#601410",
};

pub const light_palette: Palette = .{
    .surface = "#fdf7ff",
    .low = "#f7f2fa",
    .container = "#f3edf7",
    .high = "#ece6f0",
    .text = "#1d1b20",
    .secondary = "#49454f",
    .primary = "#6750a4",
    .on_primary = "#ffffff",
    .primary_container = "#eaddff",
    .on_container = "#21005d",
    .outline = "#79747e",
    .error_color = "#8c1d18",
    .error_container = "#f9dedc",
};

pub const Shadow = struct {
    x: i8 = 0,
    y: i8 = 2,
    blur: u8 = 8,
    spread: u8 = 0,
    opacity_percent: u8 = 20,
};

pub const Tokens = struct {
    card_radius: ?u8 = null,
    control_radius: ?u8 = null,
    border_width: ?u8 = null,
    padding: ?u8 = null,
    padding_x: ?u8 = null,
    padding_y: ?u8 = null,
    title_scale_percent: ?u8 = null,
    shadow: ?Shadow = null,
    motion_ms: ?u16 = null,

    pub fn validate(self: Tokens) !void {
        if ((self.card_radius orelse 0) > 40 or
            (self.control_radius orelse 0) > 40 or
            (self.border_width orelse 0) > 4 or
            (self.padding orelse 0) > 32 or
            (self.padding_x orelse 0) > 32 or
            (self.padding_y orelse 0) > 32 or
            (self.motion_ms orelse 0) > 1000) return error.InvalidStyleToken;
        if (self.title_scale_percent) |value| {
            if (value < 80 or value > 160) return error.InvalidStyleToken;
        }
        if (self.shadow) |shadow| {
            if (shadow.x < -16 or shadow.x > 16 or
                shadow.y < -16 or shadow.y > 16 or
                shadow.blur > 32 or shadow.spread > 8 or
                shadow.opacity_percent > 40) return error.InvalidStyleToken;
        }
    }
};

pub const Snapshot = struct {
    revision: u64 = 0,
    mode: Mode = .static,
    variant: Variant = .dark,
    gtk_name: []const u8 = "",
    font: []const u8 = "",
    font_size: u8 = 14,
    density: Density = .normal,
    reduced_motion: bool = false,
    palette: Palette = dark_palette,
    style_tokens: Tokens = .{},

    pub fn read(alloc: std.mem.Allocator, value: std.json.Value) !Snapshot {
        _ = alloc;
        if (value != .object) return error.InvalidType;
        var result: Snapshot = .{};
        result.revision = try readRevision(try required(value, "revision"));
        result.mode = try readEnum(Mode, try required(value, "mode"));
        result.variant = try readEnum(Variant, try required(value, "variant"));
        result.gtk_name = try readString(try required(value, "gtk_name"));
        result.font = try readString(try required(value, "font"));
        result.font_size = try readInt(u8, try required(value, "font_size"));
        result.density = try readEnum(Density, try required(value, "density"));
        result.reduced_motion = try readBool(try required(value, "reduced_motion"));
        result.palette = try readPalette(try required(value, "palette"));
        if (value.object.get("style_tokens")) |tokens| result.style_tokens = try readTokens(tokens);
        return result;
    }
};

pub const Theme = struct {
    variant: Variant = .dark,
    font: []const u8 = "",
    font_size: u8 = 14,
    reduced_motion: bool = false,
};

pub const Path = struct {
    preferences: [:0]const u8,
    publication: [:0]const u8,
};

pub fn paths(allocator: std.mem.Allocator) Path {
    return .{
        .preferences = std.fmt.allocPrintSentinel(allocator, "{s}/pearl/preferences.json", .{std.mem.span(glib.getUserConfigDir())}, 0) catch "",
        .publication = std.fmt.allocPrintSentinel(allocator, "{s}/pearl/appearance.json", .{std.mem.span(glib.getUserRuntimeDir())}, 0) catch "",
    };
}

fn required(value: std.json.Value, name: []const u8) !std.json.Value {
    if (value != .object) return error.InvalidType;
    return value.object.get(name) orelse error.MissingField;
}

fn readString(value: std.json.Value) ![]const u8 {
    if (value != .string) return error.InvalidType;
    return value.string;
}

fn readBool(value: std.json.Value) !bool {
    if (value != .bool) return error.InvalidType;
    return value.bool;
}

fn readInt(comptime T: type, value: std.json.Value) !T {
    if (value != .integer) return error.InvalidType;
    return std.math.cast(T, value.integer) orelse error.InvalidRange;
}

fn readOptionalInt(comptime T: type, value: std.json.Value) !?T {
    if (value == .null) return null;
    return try readInt(T, value);
}

fn readEnum(comptime T: type, value: std.json.Value) !T {
    if (value != .string) return error.InvalidType;
    return std.meta.stringToEnum(T, value.string) orelse error.InvalidEnum;
}

fn readRevision(value: std.json.Value) !u64 {
    const text = try readString(value);
    if (text.len == 0 or text.len > 20) return error.InvalidDecimal;
    for (text) |ch| if (!std.ascii.isDigit(ch)) return error.InvalidDecimal;
    return std.fmt.parseInt(u64, text, 10) catch return error.InvalidDecimal;
}

fn readPalette(value: std.json.Value) !Palette {
    if (value != .object) return error.InvalidType;
    var palette: Palette = undefined;
    inline for (@typeInfo(Palette).@"struct".field_names) |field| {
        const item = value.object.get(field) orelse return error.MissingField;
        @field(palette, field) = try readString(item);
    }
    return palette;
}

fn readTokens(value: std.json.Value) !Tokens {
    if (value != .object) return error.InvalidType;
    var tokens: Tokens = .{};
    if (value.object.get("card_radius")) |item| tokens.card_radius = try readOptionalInt(u8, item);
    if (value.object.get("control_radius")) |item| tokens.control_radius = try readOptionalInt(u8, item);
    if (value.object.get("border_width")) |item| tokens.border_width = try readOptionalInt(u8, item);
    if (value.object.get("padding")) |item| tokens.padding = try readOptionalInt(u8, item);
    if (value.object.get("padding_x")) |item| tokens.padding_x = try readOptionalInt(u8, item);
    if (value.object.get("padding_y")) |item| tokens.padding_y = try readOptionalInt(u8, item);
    if (value.object.get("title_scale_percent")) |item| tokens.title_scale_percent = try readOptionalInt(u8, item);
    if (value.object.get("motion_ms")) |item| tokens.motion_ms = try readOptionalInt(u16, item);
    if (value.object.get("shadow")) |item| {
        if (item == .null) {
            tokens.shadow = null;
        } else {
            if (item != .object) return error.InvalidType;
            var shadow: Shadow = .{};
            if (item.object.get("x")) |v| shadow.x = try readInt(i8, v);
            if (item.object.get("y")) |v| shadow.y = try readInt(i8, v);
            if (item.object.get("blur")) |v| shadow.blur = try readInt(u8, v);
            if (item.object.get("spread")) |v| shadow.spread = try readInt(u8, v);
            if (item.object.get("opacity_percent")) |v| shadow.opacity_percent = try readInt(u8, v);
            tokens.shadow = shadow;
        }
    }
    return tokens;
}

pub fn boundedJson(bytes: []const u8, max: usize, depth_limit: usize) !void {
    if (bytes.len > max or !std.unicode.utf8ValidateSlice(bytes)) return error.InvalidConfig;
    var depth: usize = 0;
    var quoted = false;
    var escaped = false;
    for (bytes) |ch| {
        if (quoted) {
            if (escaped) {
                escaped = false;
            } else if (ch == '\\') {
                escaped = true;
            } else if (ch == '"') {
                quoted = false;
            }
            continue;
        }
        switch (ch) {
            '"' => quoted = true,
            '{', '[' => {
                depth += 1;
                if (depth > depth_limit) return error.InvalidConfig;
            },
            '}', ']' => {
                if (depth == 0) return error.InvalidConfig;
                depth -= 1;
            },
            else => {},
        }
    }
    if (quoted or depth != 0) return error.InvalidConfig;
}

pub fn read(allocator: std.mem.Allocator, text: []const u8) ?Snapshot {
    boundedJson(text, read_limit, max_depth) catch return null;
    const dom = std.json.parseFromSliceLeaky(std.json.Value, allocator, text, .{ .ignore_unknown_fields = true }) catch return null;
    return Snapshot.read(allocator, dom) catch null;
}

pub fn readFile(allocator: std.mem.Allocator, path: []const u8) ?Snapshot {
    return read(allocator, readFileText(allocator, path));
}

pub fn snapshot(allocator: std.mem.Allocator) Snapshot {
    return snapshotFrom(allocator, paths(allocator));
}

pub fn snapshotFrom(allocator: std.mem.Allocator, p: Path) Snapshot {
    const published_text = readFileText(allocator, p.publication);
    const prefs_text = readFileText(allocator, p.preferences);

    if (published_text.len > 0) {
        if (read(allocator, published_text)) |published| {
            validatePalette(published.palette) catch return .{};
            return published;
        }
        if (publicationFromText(allocator, published_text)) |published| {
            validatePalette(published.palette) catch return .{};
            var resolved: Snapshot = .{ .palette = published.palette };
            if (published.variant) |claim| {
                resolved.variant = claim;
            } else if (settingsFromText(allocator, prefs_text)) |committed| {
                resolved.variant = committed.variant;
            } else {
                resolved.variant = if (surfaceIsLight(published.palette.surface)) .light else .dark;
            }
            return resolved;
        }
    }
    if (prefs_text.len > 0) {
        if (settingsFromText(allocator, prefs_text)) |committed| return committed;
    }
    return .{ .variant = resolve(variantFromCommitted(allocator, prefs_text), fallback.gtkPreference()) };
}

pub const MinimalPublication = struct {
    palette: Palette,
    variant: ?Variant = null,
};

pub fn publicationFromText(allocator: std.mem.Allocator, text: []const u8) ?MinimalPublication {
    boundedJson(text, read_limit, max_depth) catch return null;
    const dom = std.json.parseFromSliceLeaky(std.json.Value, allocator, text, .{ .ignore_unknown_fields = true }) catch return null;
    if (dom != .object) return null;
    const palette = readPalette(dom.object.get("palette") orelse return null) catch return null;
    var variant: ?Variant = null;
    if (dom.object.get("variant")) |value| variant = readEnum(Variant, value) catch null;
    return .{ .palette = palette, .variant = variant };
}

pub fn settingsFromText(allocator: std.mem.Allocator, text: []const u8) ?Snapshot {
    if (read(allocator, text)) |committed| return if (committed.revision != 0) committed else null;
    boundedJson(text, read_limit, max_depth) catch return null;
    const dom = std.json.parseFromSliceLeaky(std.json.Value, allocator, text, .{ .ignore_unknown_fields = true }) catch return null;
    if (dom != .object) return null;
    const theme_value = dom.object.get("theme") orelse return null;
    if (theme_value != .object) return null;

    var resolved: Snapshot = .{};
    if (theme_value.object.get("mode")) |value| resolved.mode = readEnum(Mode, value) catch return null;
    if (theme_value.object.get("variant")) |value| resolved.variant = readEnum(Variant, value) catch return null;
    if (theme_value.object.get("gtk_name")) |value| resolved.gtk_name = readString(value) catch return null;
    if (dom.object.get("font")) |value| resolved.font = readString(value) catch resolved.font;
    if (dom.object.get("font_size")) |value| resolved.font_size = readInt(u8, value) catch resolved.font_size;
    if (dom.object.get("density")) |value| resolved.density = readEnum(Density, value) catch resolved.density;
    if (dom.object.get("reduced_motion")) |value| resolved.reduced_motion = readBool(value) catch resolved.reduced_motion;
    return resolved;
}

fn surfaceIsLight(hex: []const u8) bool {
    if (hex.len != 7 or hex[0] != '#') return false;
    var rgb: [3]f64 = undefined;
    for (&rgb, 0..) |*value, i| {
        const channel = @as(f64, @floatFromInt(std.fmt.parseInt(u8, hex[1 + i * 2 ..][0..2], 16) catch return false)) / 255;
        value.* = if (channel <= 0.04045) channel / 12.92 else std.math.pow(f64, (channel + 0.055) / 1.055, 2.4);
    }
    return rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722 > 0.5;
}

fn readFileText(allocator: std.mem.Allocator, path: []const u8) []const u8 {
    const io = std.Io.Threaded.global_single_threaded.io();
    const file = std.Io.Dir.openFileAbsolute(io, path, .{}) catch return "";
    defer file.close(io);
    var buffer: [read_limit]u8 = undefined;
    const n = file.readPositionalAll(io, &buffer, 0) catch return "";
    return allocator.dupe(u8, buffer[0..n]) catch "";
}

pub fn variantFromCommitted(allocator: std.mem.Allocator, text: []const u8) ?Variant {
    const committed = read(allocator, text) orelse return null;
    if (committed.revision == 0) return null;
    return committed.variant;
}

pub fn resolve(committed: ?Variant, gtk_fallback: ?bool) Variant {
    if (committed) |claim| return claim;
    if (gtk_fallback) |dark| return if (dark) .dark else .light;
    return .dark;
}

pub fn scope(variant: Variant) [:0]const u8 {
    return switch (variant) {
        .dark => "pearl-dark",
        .light => "pearl-light",
    };
}

pub fn densityClass(density: Density) ?[*:0]const u8 {
    return if (density == .compact) "pearl-compact" else null;
}

fn isHex(value: []const u8) bool {
    if (value.len != 7 or value[0] != '#') return false;
    for (value[1..]) |ch| if (!std.ascii.isHex(ch)) return false;
    return true;
}

fn luminance(hex: []const u8) f64 {
    var rgb: [3]f64 = undefined;
    for (&rgb, 0..) |*value, i| {
        const channel = @as(f64, @floatFromInt(std.fmt.parseInt(u8, hex[1 + i * 2 ..][0..2], 16) catch return 0)) / 255;
        value.* = if (channel <= 0.04045) channel / 12.92 else std.math.pow(f64, (channel + 0.055) / 1.055, 2.4);
    }
    return rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722;
}

pub fn validatePalette(palette: Palette) !void {
    inline for (@typeInfo(Palette).@"struct".field_names) |field| {
        if (!isHex(@field(palette, field))) return error.InvalidPalette;
    }
    const pairs = [_][2][]const u8{
        .{ palette.text, palette.surface },
        .{ palette.text, palette.high },
        .{ palette.secondary, palette.container },
        .{ palette.on_primary, palette.primary },
        .{ palette.on_container, palette.primary_container },
        .{ palette.error_color, palette.error_container },
    };
    for (pairs) |pair| {
        const first = luminance(pair[0]);
        const second = luminance(pair[1]);
        if ((@max(first, second) + 0.05) / (@min(first, second) + 0.05) < 4.5) return error.InsufficientContrast;
    }
}

fn cssName(ch: u8) bool {
    return std.ascii.isAlphanumeric(ch) or ch == '-' or ch == '_';
}

fn paletteValue(value: []const u8) bool {
    if (isHex(value)) return true;
    const prefix = "var(--";
    if (value.len <= prefix.len + 1 or !std.mem.startsWith(u8, value, prefix) or value[value.len - 1] != ')') return false;
    for (value[prefix.len .. value.len - 1]) |ch| if (!cssName(ch)) return false;
    return true;
}

const palette_roles = .{
    .{ "surface", "--pearl-surface" },
    .{ "low", "--pearl-low" },
    .{ "container", "--pearl-container" },
    .{ "high", "--pearl-high" },
    .{ "text", "--pearl-text" },
    .{ "secondary", "--pearl-secondary" },
    .{ "primary", "--pearl-primary" },
    .{ "on_primary", "--pearl-on-primary" },
    .{ "primary_container", "--pearl-primary-container" },
    .{ "on_container", "--pearl-on-container" },
    .{ "outline", "--pearl-outline" },
    .{ "error_color", "--pearl-error" },
    .{ "error_container", "--pearl-error-container" },
};

pub fn scopedRules(allocator: std.mem.Allocator, template: []const u8, scope_name: []const u8) ![:0]const u8 {
    var sheet = try std.mem.replaceOwned(u8, allocator, template, "$scope", scope_name);
    defer allocator.free(sheet);
    inline for (palette_roles) |role| {
        const placeholder = "$" ++ role[0] ++ "$";
        const replacement = "var(" ++ role[1] ++ ")";
        const next = try std.mem.replaceOwned(u8, allocator, sheet, placeholder, replacement);
        allocator.free(sheet);
        sheet = next;
    }
    return allocator.dupeSentinel(u8, sheet, 0);
}

pub fn paletteVars(allocator: std.mem.Allocator, scope_name: []const u8, palette: Palette) ![]u8 {
    if (scope_name.len == 0) return error.InvalidPalette;
    for (scope_name) |ch| if (!cssName(ch)) return error.InvalidPalette;
    inline for (palette_roles) |role| {
        if (!paletteValue(@field(palette, role[0]))) return error.InvalidPalette;
    }
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.print(allocator, ".{s} {{", .{scope_name});
    inline for (palette_roles) |role| {
        try out.print(allocator, " {s}: {s};", .{ role[1], @field(palette, role[0]) });
    }
    try out.appendSlice(allocator, " }\n");
    return out.toOwnedSlice(allocator);
}

pub fn scopedCss(allocator: std.mem.Allocator, template: []const u8, scope_name: []const u8, palette: Palette) ![:0]const u8 {
    const rules = try scopedRules(allocator, template, scope_name);
    defer allocator.free(rules);
    const vars = try paletteVars(allocator, scope_name, palette);
    defer allocator.free(vars);
    return std.mem.concatWithSentinel(allocator, u8, &.{ vars, rules }, 0);
}

pub fn tokenCss(allocator: std.mem.Allocator, tokens: Tokens, reduced: bool) ![]const u8 {
    try tokens.validate();
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    if (tokens.card_radius) |value| try out.print(allocator, ".pearl-root.$scope .pearl-card, .pearl-root.$scope .settings-card {{ border-radius: {d}px; }}\n", .{value});
    if (tokens.control_radius) |value| try out.print(allocator, ".pearl-root.$scope button, .pearl-root.$scope entry {{ border-radius: {d}px; }}\n", .{value});
    if (tokens.border_width) |value| try out.print(allocator, ".pearl-root.$scope button, .pearl-root.$scope .pearl-card, .pearl-root.$scope .settings-card {{ border-width: {d}px; border-style: solid; }}\n", .{value});
    if (tokens.padding) |value| try out.print(allocator, ".pearl-root.$scope:not(.pearl-compact) .pearl-card {{ padding: {d}px; }}\n", .{value});
    if (tokens.padding_x) |value| try out.print(allocator, ".pearl-root.$scope:not(.pearl-compact) .pearl-card {{ padding-left: {d}px; padding-right: {d}px; }}\n", .{ value, value });
    if (tokens.padding_y) |value| try out.print(allocator, ".pearl-root.$scope:not(.pearl-compact) .pearl-card {{ padding-top: {d}px; padding-bottom: {d}px; }}\n", .{ value, value });
    if (tokens.title_scale_percent) |value| try out.print(allocator, ".pearl-root.$scope .pearl-card-title {{ font-size: {d}%; }}\n", .{value});
    if (tokens.shadow) |shadow| try out.print(allocator, ".pearl-root.$scope .pearl-card, .pearl-root.$scope .settings-card {{ box-shadow: {d}px {d}px {d}px {d}px alpha(var(--pearl-surface), 0.{d:0>2}); }}\n", .{ shadow.x, shadow.y, shadow.blur, shadow.spread, shadow.opacity_percent });
    if (tokens.motion_ms) |value| try out.print(allocator, ".pearl-root.$scope button {{ transition-duration: {d}ms; }}\n", .{if (reduced) @as(u16, 0) else value});
    return out.toOwnedSlice(allocator);
}

pub fn tokensSheet(allocator: std.mem.Allocator, snap: Snapshot) ?[:0]const u8 {
    snap.style_tokens.validate() catch return null;
    const raw = tokenCss(allocator, snap.style_tokens, snap.reduced_motion) catch return null;
    defer allocator.free(raw);
    if (raw.len == 0) return null;
    return scopedRules(allocator, raw, scope(snap.variant)) catch null;
}

fn strictRead(alloc: std.mem.Allocator, text: []const u8) !Snapshot {
    try boundedJson(text, read_limit, max_depth);
    const dom = try std.json.parseFromSliceLeaky(std.json.Value, alloc, text, .{ .ignore_unknown_fields = true });
    return Snapshot.read(alloc, dom);
}

const palette_json = "{\"surface\":\"#141218\",\"low\":\"#1d1b20\",\"container\":\"#211f26\",\"high\":\"#2b2930\",\"text\":\"#e6e0e9\",\"secondary\":\"#cac4d0\",\"primary\":\"#d0bcff\",\"on_primary\":\"#381e72\",\"primary_container\":\"#4f378b\",\"on_container\":\"#eaddff\",\"outline\":\"#79747e\",\"error_color\":\"#ffb4ab\",\"error_container\":\"#601410\"}";

test "appearance documents decode with bounded input" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const committed = try strictRead(alloc, "{\"revision\":\"7\",\"mode\":\"dynamic\",\"variant\":\"dark\",\"gtk_name\":\"\",\"font\":\"Inter\",\"font_size\":16,\"density\":\"normal\",\"reduced_motion\":true,\"palette\":" ++ palette_json ++ "}");
    try std.testing.expectEqual(@as(u64, 7), committed.revision);
    try std.testing.expectEqual(Variant.dark, committed.variant);
    try std.testing.expectEqualStrings("Inter", committed.font);
    try std.testing.expectEqual(null, read(alloc, "{\"theme\":{\"variant\":\"light\"}}"));
    try std.testing.expectEqual(null, read(alloc, "not json"));
}

test "appearance paths and scope remain calculator-owned" {
    const alloc = std.testing.allocator;
    const p = paths(alloc);
    try std.testing.expect(std.mem.indexOf(u8, p.preferences, "/pearl/preferences.json") != null);
    try std.testing.expect(std.mem.indexOf(u8, p.publication, "/pearl/appearance.json") != null);
    try std.testing.expectEqualStrings("pearl-dark", scope(.dark));
    try std.testing.expectEqualStrings("pearl-light", scope(.light));
    alloc.free(@constCast(p.preferences));
    alloc.free(@constCast(p.publication));
}
