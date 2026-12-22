//! Shared parts of the units mode: the unit shape, the conversion formula, the
//! grammar, and the test helper the category files use to check their own tables.
//!
//! A unit is a scale against its category's base unit, except where it also carries
//! an offset. An offset of zero changes nothing, so one formula serves both a
//! proportional unit and an affine one, and that is the only way `0 C` can be
//! `273.15 K`.
//!
//! Every symbol is a single alphanumeric token, so a unit can never be typed as
//! something the grammar would refuse. Numbers use the same rule the f64 modes use
//! (`core.zig`), so a quantity typed here reads exactly as it does in Basic or
//! Scientific.

const std = @import("std");
const core = @import("../core.zig");

pub const Unit = struct { symbol: [*:0]const u8, scale: f64, offset: f64 };

pub fn scaled(label: [*:0]const u8, scale: f64) Unit {
    return .{ .symbol = label, .scale = scale, .offset = 0 };
}

pub fn shifted(label: [*:0]const u8, scale: f64, offset: f64) Unit {
    return .{ .symbol = label, .scale = scale, .offset = offset };
}

/// The position of `text` in `table`, or null if it is not one of its units. Names
/// are case-insensitive, as in the other modes, and a unit in one category is never
/// reachable from another.
pub fn index(table: []const Unit, text: []const u8) ?usize {
    for (table, 0..) |unit, position| {
        if (std.ascii.eqlIgnoreCase(text, std.mem.span(unit.symbol))) return position;
    }
    return null;
}

/// `quantity` is in the unit at `from`; the result is in the unit at `to`.
pub fn convert(table: []const Unit, quantity: f64, from: usize, to: usize) core.Failure!f64 {
    if (from >= table.len or to >= table.len) return error.UnknownUnit;
    const source = table[from];
    const target = table[to];
    const in_base = source.scale * quantity + source.offset;
    const result = (in_base - target.offset) / target.scale;
    if (std.math.isNan(result)) return error.Domain;
    if (!std.math.isFinite(result)) return error.Overflow;
    return result;
}

/// The value with the unit it is expressed in, so the entry, history and any later
/// copy show one text. The headroom is checked rather than assumed, because
/// `core.format` writes into a fixed buffer with `catch unreachable`.
pub fn formatValue(number: f64, target: [*:0]const u8) core.Failure!core.Value {
    var result = core.format(number);
    const label = std.mem.span(target);
    if (result.len + 1 + label.len > core.value_limit) return error.Limit;
    result.bytes[result.len] = ' ';
    result.len += 1;
    @memcpy(result.bytes[result.len..][0..label.len], label);
    result.len += label.len;
    return result;
}

pub const Resolved = struct { outcome: core.Outcome, from: usize, to: usize };

/// The pair a category opens on. Positions belong to the table, so they are computed
/// rather than hardcoded, and every category can name them in its own file.
pub const Pair = struct { from: usize, to: usize };

const Scanner = struct {
    input: []const u8,
    table: []const Unit,
    cursor: usize = 0,
    position: usize = 0,
    tokens: usize = 0,
    token: core.Token = .end,

    fn next(self: *Scanner) core.Failure!void {
        while (self.cursor < self.input.len and std.ascii.isWhitespace(self.input[self.cursor])) self.cursor += 1;
        self.position = self.cursor;
        if (self.cursor == self.input.len) {
            self.token = .end;
            return;
        }
        self.tokens += 1;
        if (self.tokens > core.token_limit) return error.Limit;
        const start = self.cursor;
        const c = self.input[self.cursor];
        if (std.ascii.isDigit(c) or c == '.') {
            self.token = .{ .number = try core.readNumber(self.input, &self.cursor) };
        } else if (std.ascii.isAlphabetic(c)) {
            while (self.cursor < self.input.len and std.ascii.isAlphanumeric(self.input[self.cursor])) self.cursor += 1;
            self.token = .{ .name = self.input[start..self.cursor] };
        } else if (c == '+' or c == '-') {
            // A sign belongs to a quantity, so it only means anything at its start, and
            // it must be applied to the number it introduces rather than skipped.
            if (self.cursor + 1 >= self.input.len) return error.Syntax;
            const following = self.input[self.cursor + 1];
            if (!std.ascii.isDigit(following) and following != '.') return error.Syntax;
            self.cursor += 1;
            const value = try core.readNumber(self.input, &self.cursor);
            self.token = .{ .number = if (c == '-') -value else value };
        } else return if (c == '$' or c >= 128) error.NumberFormat else error.Syntax;
    }

    const Quantity = struct { value: f64, from: usize, to: usize };

    fn parse(self: *Scanner, from: usize, to: usize) core.Failure!Quantity {
        try self.next();
        if (self.token == .end) return error.Incomplete;
        // A quantity is a number; a unit on its own is not an input.
        if (self.token != .number) return error.Syntax;
        const quantity = self.token.number;
        try self.next();
        if (self.token == .end) return .{ .value = quantity, .from = from, .to = to };

        var used_from = from;
        var used_to = to;
        if (self.token == .name) {
            // `to` only means anything after the unit it converts from.
            if (std.ascii.eqlIgnoreCase(self.token.name, "to")) return error.Syntax;
            used_from = index(self.table, self.token.name) orelse return error.UnknownUnit;
            try self.next();
        }
        if (self.token == .end) return .{ .value = quantity, .from = used_from, .to = used_to };
        if (self.token != .name or !std.ascii.eqlIgnoreCase(self.token.name, "to")) return error.Syntax;
        try self.next();
        if (self.token == .end) return error.Incomplete;
        if (self.token != .name) return error.Syntax;
        used_to = index(self.table, self.token.name) orelse return error.UnknownUnit;
        try self.next();
        if (self.token != .end) return error.Syntax;
        return .{ .value = quantity, .from = used_from, .to = used_to };
    }
};

/// A quantity read in `table`, converted between `from` and `to`. A unit typed in the
/// entry overrides the position it stands for, so the pair recorded is the one that
/// produced the result rather than the one the selectors happened to be on.
pub fn evaluate(table: []const Unit, input: []const u8, from: usize, to: usize) Resolved {
    const query = std.mem.trim(u8, input, " \t\r\n");
    if (query.len == 0) return .{ .outcome = .incomplete, .from = from, .to = to };
    if (input.len > core.input_limit) return .{
        .outcome = .{ .diagnostic = .{ .kind = error.Limit, .position = core.input_limit } },
        .from = from,
        .to = to,
    };
    const offset = @intFromPtr(query.ptr) - @intFromPtr(input.ptr);
    var scanner: Scanner = .{ .input = query, .table = table };
    const parsed = scanner.parse(from, to) catch |err| return .{
        .outcome = .{ .diagnostic = .{ .kind = err, .position = offset + scanner.position } },
        .from = from,
        .to = to,
    };
    const number = convert(table, parsed.value, parsed.from, parsed.to) catch |err| return .{
        .outcome = .{ .diagnostic = .{ .kind = err, .position = offset + scanner.position } },
        .from = parsed.from,
        .to = parsed.to,
    };
    const value = formatValue(number, table[parsed.to].symbol) catch |err| return .{
        .outcome = .{ .diagnostic = .{ .kind = err, .position = offset + scanner.position } },
        .from = parsed.from,
        .to = parsed.to,
    };
    return .{ .outcome = .{ .value = value }, .from = parsed.from, .to = parsed.to };
}

/// The numeric part of a formatted result, which is everything before the space.
fn numeric(text: []const u8) ?f64 {
    const space = std.mem.indexOfScalar(u8, text, ' ') orelse return null;
    return std.fmt.parseFloat(f64, text[0..space]) catch null;
}

/// A ground truth taken from the definition rather than recomputed from the table, so
/// a table that was copied from itself cannot pass. The tolerance covers the
/// constants that are published rounded, so the check is the published value rather
/// than an exact bit pattern.
pub fn expectUnit(table: []const Unit, input: []const u8, from: []const u8, to: []const u8, expected: f64, tolerance: f64) !void {
    const source = index(table, from) orelse return error.TestUnexpectedResult;
    const target = index(table, to) orelse return error.TestUnexpectedResult;
    const result = evaluate(table, input, source, target);
    try std.testing.expect(result.outcome == .value);
    const text = result.outcome.value.text();
    const value = numeric(text) orelse return error.TestUnexpectedResult;
    if (expected == 0) try std.testing.expectApproxEqAbs(@as(f64, 0), value, tolerance) else try std.testing.expectApproxEqRel(expected, value, tolerance);
    try std.testing.expectEqualStrings(std.mem.span(table[target].symbol), text[std.mem.indexOfScalar(u8, text, ' ').? + 1 ..]);
    // Display stability: the printed value, read back in the unit it was printed in,
    // prints the same text.
    const again = evaluate(table, text, target, target);
    try std.testing.expect(again.outcome == .value);
    try std.testing.expectEqualStrings(text, again.outcome.value.text());
}
