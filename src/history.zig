//! Session history: memory-only, bounded, never persisted. Entries are the
//! calculations completed during this run in the order they were made. `view()`
//! returns them newest-first for display, and `entryAt()` resolves a visible
//! row so selection can recall its expression.
const std = @import("std");
const core = @import("core.zig");
const basic = @import("basic.zig");
const scientific = @import("scientific.zig");

pub const limit = 1000;

pub const Entry = struct {
    expression: []const u8,
    result: []const u8,
    /// The grammar that produced this result, so selecting the row restores the
    /// mode it was calculated in.
    mode: core.Mode,
    /// The numeral system the expression was read in. Only programmer mode has a
    /// choice, so the other modes record Dec, and a programmer entry can be
    /// re-evaluated to the same result after a base change.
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

    /// Records one completed calculation. Strings are duplicated so the
    /// caller's text (often a stack buffer) may be reused. When full, the
    /// oldest entry is dropped so the window always holds the newest `limit`.
    pub fn append(self: *History, expression: []const u8, result: []const u8, mode: core.Mode, base: core.Base) !Entry {
        const copy = Entry{ .expression = try self.alloc.dupe(u8, expression), .result = try self.alloc.dupe(u8, result), .mode = mode, .base = base };
        if (self.entries.items.len >= limit) {
            const oldest = self.entries.items[0];
            self.alloc.free(oldest.expression);
            self.alloc.free(oldest.result);
            _ = self.entries.orderedRemove(0); // bounded by `limit`, so this is cheap
        }
        try self.entries.append(self.alloc, copy);
        return copy;
    }

    /// Storage order, oldest first. Selection uses `entryAt` with the
    /// newest-first display position.
    pub fn view(self: *const History) []const Entry {
        return self.entries.items;
    }

    /// The entry at `position` in the newest-first display.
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

    // Selection recalls the entry's expression.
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

    // A scientific entry cannot be re-evaluated in basic mode, which is why
    // selection must restore the recorded mode.
    const scientific_entry = history.entryAt(0).?;
    try std.testing.expect(scientific.evaluate(scientific_entry.expression) == .value);
    try std.testing.expect(basic.evaluate(scientific_entry.expression) == .diagnostic);
}

test "bounded history evicts the oldest entry" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator(); // history copies and labels share it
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

    // The same text read in two bases gives two different results, so the base
    // has to travel with the entry the way the mode does.
    _ = try history.append("9 or 10", "19", .programmer, .hex); // 9 | 16
    _ = try history.append("9 or 10", "11", .programmer, .dec); // 9 | 10

    try std.testing.expectEqual(@as(core.Base, .dec), history.entryAt(0).?.base);
    try std.testing.expectEqual(@as(core.Base, .hex), history.entryAt(1).?.base);

    // A letter entry only exists in hex, so recalling it in the base it was
    // recorded in is what makes the row re-evaluate at all.
    _ = try history.append("A or B", "B", .programmer, .hex);
    try std.testing.expectEqual(@as(core.Base, .hex), history.entryAt(0).?.base);
    try std.testing.expectEqualStrings("B", history.entryAt(0).?.result);
    try std.testing.expectEqual(@as(core.Base, .hex), history.entryAt(2).?.base);
}
