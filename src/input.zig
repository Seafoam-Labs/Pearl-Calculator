const std = @import("std");
const core = @import("core.zig");
const basic = @import("modes/basic.zig");
const scientific = @import("modes/scientific.zig");
const prog = @import("modes/prog.zig");
const units = @import("modes/units.zig");

// Which characters a keystroke may contribute. A character the grammar in view could never
// read is dropped as it is typed, so the entry can only hold text that could be parsed.
// Letters count only where they can belong to a name that mode knows: the letters of "mod"
// in Basic, the function names in Scientific, the gate names in Programmer, and the unit
// symbols of the category in view. "e" is allowed everywhere because it is part of a number
// as well as a name.
fn letterTable(comptime names: []const []const u8) [256]bool {
    var table = std.mem.zeroes([256]bool);
    for (names) |name| {
        for (name) |c| table[std.ascii.toLower(c)] = true;
    }
    return table;
}

fn enumLetterTable(comptime Enum: type, comptime extra: []const []const u8) [256]bool {
    var table = letterTable(extra);
    inline for (@typeInfo(Enum).@"enum".field_names) |field| {
        for (field) |c| table[std.ascii.toLower(c)] = true;
    }
    return table;
}

const basic_letters = letterTable(&basic.names);
const sci_letters = enumLetterTable(scientific.Function, &scientific.constants);
const prog_letters = enumLetterTable(prog.Op, &[_][]const u8{});

fn unitsLetter(c: u8, category: units.Category) bool {
    const lower = std.ascii.toLower(c);
    // "to" separates the pair, so its letters belong to this grammar as much as the symbols do.
    if (std.mem.indexOfScalar(u8, "to", lower) != null) return true;
    for (units.unitsOf(category)) |unit| {
        if (std.mem.indexOfScalar(u8, std.mem.span(unit.symbol), lower) != null) return true;
    }
    return false;
}

pub fn accepts(c: u8, mode: core.Mode, base: core.Base, category: units.Category) bool {
    if (std.ascii.isWhitespace(c)) return true;
    // A digit outside the base cannot be read, which is why the keypad disables those keys.
    if (std.ascii.isDigit(c)) return mode != .programmer or base.digit(c) != null;
    switch (c) {
        '.', '+', '-' => return true,
        '*', '/', '^', '(', ')' => return mode != .units,
        ',' => return mode != .units,
        else => {},
    }
    if (!std.ascii.isAlphabetic(c)) return false;
    return switch (mode) {
        .basic => basic_letters[std.ascii.toLower(c)],
        .scientific => sci_letters[std.ascii.toLower(c)],
        .programmer => prog_letters[std.ascii.toLower(c)],
        .units => unitsLetter(c, category),
    };
}

/// Whether a keystroke is blocked. A key that produces no character (unicode 0) is an
/// editing key, so it is never blocked, and a keystroke with a modifier other than Shift
/// or Lock is a shortcut rather than a character, so it passes through and sanitize cleans
/// whatever it inserts. Only printable characters are judged against the grammar.
pub fn blocksKey(unicode: u32, plain: bool, mode: core.Mode, base: core.Base, category: units.Category) bool {
    if (!plain) return false;
    if (unicode == 0) return false;
    if (unicode > 255) return true; // outside the alphabet any grammar reads
    return !accepts(@intCast(unicode), mode, base, category);
}

/// The text without the characters this mode could never read, or null when nothing had to
/// be dropped. A pasted string keeps the part that is valid.
pub fn sanitize(alloc: std.mem.Allocator, text: []const u8, mode: core.Mode, base: core.Base, category: units.Category) ?[]const u8 {
    const clean = alloc.alloc(u8, text.len) catch return null;
    var n: usize = 0;
    for (text) |c| {
        if (accepts(c, mode, base, category)) {
            clean[n] = c;
            n += 1;
        }
    }
    if (n == text.len) return null;
    return clean[0..n];
}

test "the symbols every mode reads" {
    for ([_]u8{ '0', '9', '.', '+', '-', '*', '/', '^', '(', ')', ',', ' ' }) |c| {
        for ([_]core.Mode{ .basic, .scientific, .programmer }) |mode| try std.testing.expect(accepts(c, mode, .hex, .length));
    }
    // The units grammar reads a quantity and names, so an operator is not part of it.
    for ([_]u8{ '*', '/', '^', '(', ')', ',' }) |c| try std.testing.expect(!accepts(c, .units, .hex, .length));
    for ([_]u8{ '.', '+', '-', ' ' }) |c| try std.testing.expect(accepts(c, .units, .hex, .length));
    try std.testing.expect(!accepts('$', .basic, .hex, .length));
    try std.testing.expect(!accepts('!', .scientific, .hex, .length));
}

test "a letter only lands where a name it belongs to exists" {
    // Basic knows one name, "mod".
    for ([_]u8{ 'm', 'o', 'd', 'e' }) |c| try std.testing.expect(accepts(c, .basic, .hex, .length));
    for ([_]u8{ 'x', 's', 'v' }) |c| try std.testing.expect(!accepts(c, .basic, .hex, .length));
    // Scientific reads its functions and the two constants.
    for ([_]u8{ 's', 'q', 'v' }) |c| try std.testing.expect(accepts(c, .scientific, .hex, .length));
    try std.testing.expect(!accepts('k', .scientific, .hex, .length));
    // Programmer reads its gates; "xor" has the x Basic cannot read.
    for ([_]u8{ 'x', 'w', 'h' }) |c| try std.testing.expect(accepts(c, .programmer, .hex, .length));
    try std.testing.expect(!accepts('q', .programmer, .hex, .length));
    // Units accepts the letters of the symbols in view and the keyword.
    try std.testing.expect(accepts('k', .units, .dec, .length)); // km
    try std.testing.expect(accepts('t', .units, .dec, .length)); // the keyword
    try std.testing.expect(!accepts('q', .units, .dec, .length));
}

test "a digit outside the base is not read" {
    try std.testing.expect(accepts('9', .programmer, .hex, .length));
    try std.testing.expect(!accepts('9', .programmer, .dec, .length));
    try std.testing.expect(!accepts('7', .programmer, .oct, .length));
    try std.testing.expect(accepts('1', .programmer, .bin, .length));
    try std.testing.expect(!accepts('2', .programmer, .bin, .length));
    // The other modes read digits as numbers regardless of any base.
    for ([_]core.Mode{ .basic, .scientific, .units }) |mode| try std.testing.expect(accepts('9', mode, .bin, .length));
}

test "pasted text keeps the part the mode could read" {
    const alloc = std.testing.allocator;
    try std.testing.expect(sanitize(alloc, "2+3", .basic, .hex, .length) == null);
    const dropped = sanitize(alloc, "2*z", .basic, .hex, .length) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("2+", dropped);
    const base = sanitize(alloc, "F9 and 3", .programmer, .dec, .length) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("9 and 3", base);
    try std.testing.expect(sanitize(alloc, "10 km to mi", .units, .dec, .length) == null);
    const unit = sanitize(alloc, "10 km % to mi", .units, .dec, .length) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("10 km  to mi", unit);
    alloc.free(dropped);
    alloc.free(base);
    alloc.free(unit);
}

test "a keystroke only reaches the entry when the grammar in view could read it" {
    // Editing keys produce no character, so they are never blocked.
    try std.testing.expect(!blocksKey(0, true, .basic, .hex, .length));
    // A shortcut is not a character, so it passes through even when its key is otherwise invalid.
    try std.testing.expect(!blocksKey('z', false, .basic, .hex, .length));
    // Plain keystrokes are judged by the grammar.
    try std.testing.expect(!blocksKey('m', true, .basic, .hex, .length));
    try std.testing.expect(blocksKey('z', true, .basic, .hex, .length));
    try std.testing.expect(blocksKey(8364, true, .basic, .hex, .length));
    // The same key is judged by the base and category in view.
    try std.testing.expect(blocksKey('9', true, .programmer, .dec, .length));
    try std.testing.expect(!blocksKey('9', true, .programmer, .hex, .length));
}
