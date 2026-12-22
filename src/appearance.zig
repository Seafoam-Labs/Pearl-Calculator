const std = @import("std");
const glib = @import("glib2");
const gio = @import("gio2");
const gobject = @import("gobject2");
const pearl = @import("libpearl_pure");

const a = std.heap.c_allocator;

pub const read_limit: usize = 65536;
pub const max_depth: usize = 8;

pub const Theme = struct {
    variant: pearl.selection.Variant = .dark,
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

pub fn read(allocator: std.mem.Allocator, text: []const u8) ?pearl.appearance.Snapshot {
    pearl.util.boundedJson(text, read_limit, max_depth) catch return null;
    // Leak-parsed: Snapshot string fields point into `allocator` for its whole
    // lifetime, so the caller (the appearance arena) must outlive the snapshot.
    const dom = std.json.parseFromSliceLeaky(std.json.Value, allocator, text, .{ .ignore_unknown_fields = true }) catch return null;
    return pearl.appearance.Snapshot.read(allocator, dom) catch null;
}

pub fn readFile(allocator: std.mem.Allocator, path: []const u8) ?pearl.appearance.Snapshot {
    return read(allocator, readFileText(allocator, path));
}

pub fn gtkPreference() ?bool {
    const settings = gtkSettings() orelse return null;
    var value = std.mem.zeroes(gobject.Value);
    _ = value.init(gobject.typeFromName("gboolean"));
    defer value.unset();
    settings.as(gobject.Object).getProperty("gtk-application-prefer-dark-theme", &value);
    return value.getBoolean() != 0;
}

pub fn gtkFont() ?[]const u8 {
    const settings = gtkSettings() orelse return null;
    var value = std.mem.zeroes(gobject.Value);
    _ = value.init(gobject.typeFromName("gchararray"));
    defer value.unset();
    settings.as(gobject.Object).getProperty("gtk-font-name", &value);
    const text = value.getString() orelse return null;
    return std.mem.span(text);
}

fn gtkSettings() ?*gobject.Object {
    const settings = @import("gtk4").Settings.getDefault() orelse return null;
    return settings.as(gobject.Object);
}

pub fn snapshot(allocator: std.mem.Allocator) pearl.appearance.Snapshot {
    return snapshotFrom(allocator, paths(allocator));
}

pub fn snapshotFrom(allocator: std.mem.Allocator, p: Path) pearl.appearance.Snapshot {
    const published_text = readFileText(allocator, p.publication);
    const prefs_text = readFileText(allocator, p.preferences);

    if (published_text.len > 0) {
        if (read(allocator, published_text)) |published| {
            pearl.theme.validate(published.palette) catch return pearl.appearance.Snapshot{};
            return published;
        }
        // Pearl v1 publication shape: {"version":1,"palette":{...}}. Its palette
        // wins; when it carries no variant, the committed claim fills it, else
        // the palette itself decides (dynamic mode).
        if (publicationFromText(allocator, published_text)) |published| {
            pearl.theme.validate(published.palette) catch return pearl.appearance.Snapshot{};
            var resolved: pearl.appearance.Snapshot = .{ .palette = published.palette };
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
    return .{ .variant = resolve(variantFromCommitted(allocator, prefs_text), gtkPreference()) };
}

pub const MinimalPublication = struct {
    palette: pearl.theme.Palette,
    variant: ?pearl.selection.Variant = null,
};

// Pearl's live publication is minimal; strict Snapshot.read stays the full-shape
// path, and this decodes the rest through libpearl's wire types.
pub fn publicationFromText(allocator: std.mem.Allocator, text: []const u8) ?MinimalPublication {
    pearl.util.boundedJson(text, read_limit, max_depth) catch return null;
    const dom = std.json.parseFromSliceLeaky(std.json.Value, allocator, text, .{ .ignore_unknown_fields = true }) catch return null;
    if (dom != .object) return null;
    const palette = pearl.wire.read(pearl.theme.Palette, allocator, dom.object.get("palette") orelse return null) catch return null;
    var variant: ?pearl.selection.Variant = null;
    if (dom.object.get("variant")) |v| variant = pearl.wire.read(pearl.selection.Variant, allocator, v) catch null;
    return .{ .palette = palette, .variant = variant };
}

// Pearl's settings document keeps the committed claim under a nested "theme"
// object matching pearl.selection.Theme exactly; full-shape snapshots still win.
pub fn settingsFromText(allocator: std.mem.Allocator, text: []const u8) ?pearl.appearance.Snapshot {
    if (read(allocator, text)) |committed| return if (committed.revision != 0) committed else null;
    pearl.util.boundedJson(text, read_limit, max_depth) catch return null;
    const dom = std.json.parseFromSliceLeaky(std.json.Value, allocator, text, .{ .ignore_unknown_fields = true }) catch return null;
    if (dom != .object) return null;
    const theme = pearl.wire.read(pearl.selection.Theme, allocator, dom.object.get("theme") orelse return null) catch return null;
    var resolved: pearl.appearance.Snapshot = .{ .mode = theme.mode, .variant = theme.variant, .gtk_name = theme.gtk_name };
    if (dom.object.get("font")) |v| resolved.font = pearl.wire.read([]const u8, allocator, v) catch resolved.font;
    if (dom.object.get("font_size")) |v| resolved.font_size = pearl.wire.read(u8, allocator, v) catch resolved.font_size;
    if (dom.object.get("density")) |v| resolved.density = pearl.wire.read(pearl.selection.Density, allocator, v) catch resolved.density;
    if (dom.object.get("reduced_motion")) |v| resolved.reduced_motion = pearl.wire.read(bool, allocator, v) catch resolved.reduced_motion;
    return resolved;
}

fn surfaceIsLight(hex: []const u8) bool {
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
    // Snapshot fields alias the parsed text, so the text must outlive the stack frame.
    return allocator.dupe(u8, buffer[0..n]) catch "";
}

pub fn variantFromCommitted(allocator: std.mem.Allocator, text: []const u8) ?pearl.selection.Variant {
    const committed = read(allocator, text) orelse return null;
    if (committed.revision == 0) return null;
    return committed.variant;
}

pub fn resolve(committed: ?pearl.selection.Variant, gtk_fallback: ?bool) pearl.selection.Variant {
    if (committed) |claim| return claim;
    if (gtk_fallback) |dark| return if (dark) .dark else .light;
    return .dark;
}

pub fn scope(variant: pearl.selection.Variant) [:0]const u8 {
    return switch (variant) {
        .dark => "pearl-dark",
        .light => "pearl-light",
    };
}

// Pearl's component CSS keys density rules off this class on the scoped toplevel.
pub fn densityClass(density: pearl.selection.Density) ?[*:0]const u8 {
    return if (density == .compact) "pearl-compact" else null;
}

// Bounded style tokens through libpearl's grammar; nothing outside it is emitted.
pub fn tokensSheet(allocator: std.mem.Allocator, snap: pearl.appearance.Snapshot) ?[:0]const u8 {
    snap.style_tokens.validate() catch return null;
    const raw = pearl.style.tokenCss(allocator, snap.style_tokens, snap.reduced_motion) catch return null;
    if (raw.len == 0) return null;
    return pearl.theme.scopedRules(allocator, raw, scope(snap.variant)) catch null;
}

pub const Watch = struct {
    context: ?*anyopaque = null,
    changed: ?*const fn (*anyopaque) callconv(.c) void = null,
    path: ?[:0]const u8 = null,
    directory: ?[:0]const u8 = null,
    monitor: ?*gio.FileMonitor = null,

    pub fn bind(self: *Watch, path: []const u8, context: *anyopaque, handler: *const fn (*anyopaque) callconv(.c) void) !void {
        self.context = context;
        self.changed = handler;
        if (path.len == 0) return;
        self.path = try a.dupeSentinel(u8, path, 0);
        errdefer a.free(self.path.?);
        self.directory = try a.dupeSentinel(u8, std.fs.path.dirname(path) orelse return error.InvalidPath, 0);
        errdefer a.free(self.directory.?);
        const file = gio.File.newForPath(self.directory.?);
        defer file.unref();
        self.monitor = file.monitorDirectory(.{ .watch_moves = true }, null, null) orelse return;
        _ = gio.FileMonitor.signals.changed.connect(self.monitor.?, *Watch, event, self, .{});
    }

    pub fn stop(self: *Watch) void {
        if (self.monitor) |m| _ = m.cancel();
        if (self.path) |v| a.free(v);
        if (self.directory) |v| a.free(v);
        self.monitor = null;
        self.path = null;
        self.directory = null;
    }

    fn matches(file: *gio.File, path: []const u8) bool {
        const name = file.getPath() orelse return false;
        defer glib.free(name);
        return std.mem.eql(u8, std.mem.span(name), path);
    }

    fn event(_: *gio.FileMonitor, file: *gio.File, other: ?*gio.File, kind: gio.FileMonitorEvent, self: *Watch) callconv(.c) void {
        if (self.changed == null) return;
        switch (kind) {
            // Writers like g.fileSetContents save atomically: temp file then a
            // rename/move whose destination (`other`) is the watched path, so
            // the rename event itself must be accepted, not just its kinds.
            .changed, .changes_done_hint, .created, .moved, .renamed => {},
            else => return,
        }
        if (other) |o| {
            if (matches(o, self.path orelse "")) {
                self.changed.?(self.context.?);
                return;
            }
        }
        if (matches(file, self.path orelse "")) self.changed.?(self.context.?);
    }
};

test "the committed appearance decodes through libpearl's contract" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const committed = try strictRead(alloc, "{\"revision\":\"7\",\"mode\":\"dynamic\",\"variant\":\"dark\",\"gtk_name\":\"\",\"font\":\"Inter\",\"font_size\":16,\"density\":\"normal\",\"reduced_motion\":true,\"palette\":" ++ palette_json ++ "}");
    try std.testing.expectEqual(@as(u64, 7), committed.revision);
    try std.testing.expectEqual(pearl.selection.Variant.dark, committed.variant);
    try std.testing.expectEqualStrings("Inter", committed.font);

    // A published snapshot has the full wire shape (wire.field is strict).
    const published = try strictRead(alloc, "{\"revision\":\"1\",\"mode\":\"dynamic\",\"variant\":\"dark\",\"gtk_name\":\"\",\"font\":\"\",\"font_size\":14,\"density\":\"normal\",\"reduced_motion\":false,\"palette\":" ++ palette_json ++ "}");
    try std.testing.expectEqual(pearl.selection.Variant.dark, published.variant);
    try std.testing.expectEqualStrings("#141218", published.palette.surface);

    try std.testing.expectEqual(null, read(alloc, "{\"theme\":{\"variant\":\"light\"}}"));
    try std.testing.expectEqual(null, read(alloc, "not json"));
    try std.testing.expectEqual(null, variantFromCommitted(alloc, "{\"font_size\":14}"));
}

test "resolution prefers the committed claim over the gtk fallback" {
    const alloc = std.testing.allocator;
    try std.testing.expectEqual(pearl.selection.Variant.dark, resolve(.dark, false));
    try std.testing.expectEqual(pearl.selection.Variant.light, resolve(null, false));
    try std.testing.expectEqual(pearl.selection.Variant.dark, resolve(null, null));
    _ = alloc;
}

test "the appearance paths are scoped under pearl without traversal" {
    const alloc = std.testing.allocator;
    const p = paths(alloc);
    try std.testing.expect(std.mem.indexOf(u8, p.preferences, "/pearl/preferences.json") != null);
    try std.testing.expect(std.mem.indexOf(u8, p.publication, "/pearl/appearance.json") != null);
    try std.testing.expectEqualStrings("pearl-dark", scope(.dark));
    try std.testing.expectEqualStrings("pearl-light", scope(.light));
    alloc.free(@constCast(p.preferences));
    alloc.free(@constCast(p.publication));
}

fn strictRead(alloc: std.mem.Allocator, text: []const u8) anyerror!pearl.appearance.Snapshot {
    try pearl.util.boundedJson(text, read_limit, max_depth);
    const dom = try std.json.parseFromSliceLeaky(std.json.Value, alloc, text, .{ .ignore_unknown_fields = true });
    return pearl.appearance.Snapshot.read(alloc, dom);
}

const palette_json = "{\"surface\":\"#141218\",\"low\":\"#1d1b20\",\"container\":\"#211f26\",\"high\":\"#2b2930\",\"text\":\"#e6e0e9\",\"secondary\":\"#cac4d0\",\"primary\":\"#d0bcff\",\"on_primary\":\"#381e72\",\"primary_container\":\"#4f378b\",\"on_container\":\"#eaddff\",\"outline\":\"#79747e\",\"error_color\":\"#ffb4ab\",\"error_container\":\"#601410\"}";
