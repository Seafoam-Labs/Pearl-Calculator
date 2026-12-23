const std = @import("std");
const core = @import("core.zig");
const basic = @import("modes/basic.zig");
const scientific = @import("modes/scientific.zig");

pub const limit = 1000;

pub const Entry = struct {
    expression: []const u8,
    result: []const u8,
    mode: core.Mode,
    base: core.Base,
};

pub const History = struct {
    alloc: std.mem.Allocator,
    entries: std.ArrayListUnmanaged(Entry) = .empty,

    pub fn init(alloc: std.mem.Allocator) History {
        return .{ .alloc = alloc };
    }

    pub fn deinit(self: *History) void {
        for (self.entries.items) |entry| {
            self.alloc.free(entry.expression);
            self.alloc.free(entry.result);
        }
        self.entries.deinit(self.alloc);
    }

    pub fn clear(self: *History) void {
        for (self.entries.items) |entry| {
            self.alloc.free(entry.expression);
            self.alloc.free(entry.result);
        }
        self.entries.clearRetainingCapacity();
    }

    pub fn len(self: *const History) usize {
        return self.entries.items.len;
    }

    pub fn append(self: *History, expression: []const u8, result: []const u8, mode: core.Mode, base: core.Base) !Entry {
        const copy = Entry{ .expression = try self.alloc.dupe(u8, expression), .result = try self.alloc.dupe(u8, result), .mode = mode, .base = base };
        if (self.entries.items.len >= limit) {
            const oldest = self.entries.items[0];
            self.alloc.free(oldest.expression);
            self.alloc.free(oldest.result);
            _ = self.entries.orderedRemove(0);
        }
        try self.entries.append(self.alloc, copy);
        return copy;
    }

    pub fn view(self: *const History) []const Entry {
        return self.entries.items;
    }

    pub fn entryAt(self: *const History, position: usize) ?Entry {
        if (position >= self.entries.items.len) return null;
        return self.entries.items[self.entries.items.len - 1 - position];
    }
};

test "append, storage order, and select" {
    var history = History.init(std.testing.allocator);
    defer history.deinit();

    _ = try history.append("12*(3+4)", "84", .basic, .dec);
    _ = try history.append("2+2", "4", .basic, .dec);
    _ = try history.append("7/2", "3.5", .basic, .dec);

    try std.testing.expectEqual(@as(usize, 3), history.len());
    try std.testing.expectEqualStrings("12*(3+4)", history.view()[0].expression);

    try std.testing.expectEqualStrings("7/2", history.entryAt(0).?.expression);
    try std.testing.expectEqualStrings("3.5", history.entryAt(0).?.result);
    try std.testing.expectEqualStrings("2+2", history.entryAt(1).?.expression);
    try std.testing.expectEqualStrings("12*(3+4)", history.entryAt(2).?.expression);
    try std.testing.expect(history.entryAt(3) == null);
    try std.testing.expect(history.entryAt(100) == null);
}

test "an entry remembers the mode it was calculated in" {
    var history = History.init(std.testing.allocator);
    defer history.deinit();

    _ = try history.append("2+2", "4", .basic, .dec);
    _ = try history.append("sqrt(16)", "4", .scientific, .dec);

    try std.testing.expectEqual(@as(usize, 2), history.len());
    try std.testing.expectEqual(@as(core.Mode, .scientific), history.entryAt(0).?.mode);
    try std.testing.expectEqual(@as(core.Mode, .basic), history.entryAt(1).?.mode);

    const scientific_entry = history.entryAt(0).?;
    try std.testing.expect(scientific.evaluate(scientific_entry.expression) == .value);
    try std.testing.expect(basic.evaluate(scientific_entry.expression) == .diagnostic);
}

test "bounded history evicts the oldest entry" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var history = History.init(alloc);
    defer history.deinit();

    for (0..limit) |i| {
        _ = try history.append(std.fmt.allocPrint(alloc, "{d}", .{i}) catch unreachable, "0", .basic, .dec);
    }
    try std.testing.expectEqual(@as(usize, limit), history.len());
    try std.testing.expectEqualStrings("999", history.entryAt(0).?.expression);
    try std.testing.expectEqualStrings("0", history.entryAt(limit - 1).?.expression);

    _ = try history.append("1000", "0", .basic, .dec);
    try std.testing.expectEqual(@as(usize, limit), history.len());
    try std.testing.expectEqualStrings("1000", history.entryAt(0).?.expression);
    try std.testing.expectEqualStrings("1", history.entryAt(limit - 1).?.expression);
}

test "clear empties the session history" {
    var history = History.init(std.testing.allocator);
    defer history.deinit();
    _ = try history.append("1+1", "2", .basic, .dec);
    _ = try history.append("2+2", "4", .basic, .dec);
    history.clear();
    try std.testing.expectEqual(@as(usize, 0), history.len());
    try std.testing.expect(history.entryAt(0) == null);
}

test "an entry remembers the base it was read in" {
    var history = History.init(std.testing.allocator);
    defer history.deinit();

    _ = try history.append("9 or 10", "19", .programmer, .hex);
    _ = try history.append("9 or 10", "11", .programmer, .dec);

    try std.testing.expectEqual(@as(core.Base, .dec), history.entryAt(0).?.base);
    try std.testing.expectEqual(@as(core.Base, .hex), history.entryAt(1).?.base);

    _ = try history.append("A or B", "B", .programmer, .hex);
    try std.testing.expectEqual(@as(core.Base, .hex), history.entryAt(0).?.base);
    try std.testing.expectEqualStrings("B", history.entryAt(0).?.result);
    try std.testing.expectEqual(@as(core.Base, .hex), history.entryAt(2).?.base);
}
