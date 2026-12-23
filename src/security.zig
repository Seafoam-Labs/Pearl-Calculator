const std = @import("std");
const core = @import("core.zig");
const basic = @import("modes/basic.zig");
const scientific = @import("modes/scientific.zig");
const prog = @import("modes/prog.zig");
const units = @import("modes/units.zig");

fn unitsGrammar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or std.ascii.isWhitespace(c) or c == '+' or c == '-';
}

fn inGrammar(c: u8, accept_dot: bool) bool {
    if (std.ascii.isAlphanumeric(c) or std.ascii.isWhitespace(c)) return true;
    if (std.mem.indexOfScalar(u8, "+-*/^(),", c) != null) return true;
    return accept_dot and c == '.';
}

test "no byte outside the grammar can be read as anything but a number or an operator name" {
    for (0..256) |byte| {
        const c: u8 = @intCast(byte);
        if (!inGrammar(c, true)) {
            for ([_]core.Mode{ .basic, .scientific }) |mode| {
                const outcome = switch (mode) {
                    .basic => basic.evaluate(&[_]u8{c}),
                    .scientific => scientific.evaluate(&[_]u8{c}),
                    .programmer => unreachable,
                    .units => unreachable,
                };
                try std.testing.expect(outcome == .diagnostic);
                switch (outcome) {
                    .diagnostic => |d| try std.testing.expect(d.kind == error.Syntax or d.kind == error.NumberFormat),
                    else => return error.TestUnexpectedResult,
                }
            }
        }
        if (!inGrammar(c, false)) {
            const outcome = prog.evaluate(&[_]u8{c}, .hex, .qword);
            try std.testing.expect(outcome == .diagnostic);
            switch (outcome) {
                .diagnostic => |d| try std.testing.expect(d.kind == error.Syntax or d.kind == error.NumberFormat),
                else => return error.TestUnexpectedResult,
            }
        }
        if (!unitsGrammar(c)) {
            const outcome = units.evaluate(&[_]u8{c}, .length, 4, 9).outcome;
            try std.testing.expect(outcome == .diagnostic);
            switch (outcome) {
                .diagnostic => |d| try std.testing.expect(d.kind == error.Syntax or d.kind == error.NumberFormat),
                else => return error.TestUnexpectedResult,
            }
        }
    }
    try std.testing.expect(inGrammar('e', true));
    try std.testing.expect(inGrammar('$', true) == false);
    try std.testing.expect(inGrammar('%', true) == false);
    try std.testing.expect(inGrammar('\\', true) == false);
    try std.testing.expect(inGrammar('`', true) == false);
    try std.testing.expect(inGrammar(';', true) == false);
    for (0..256) |byte| {
        const c: u8 = @intCast(byte);
        if (unitsGrammar(c)) try std.testing.expect(inGrammar(c, true));
    }
    for (units.categories) |category| {
        try std.testing.expect(units.index(category, "system") == null);
        try std.testing.expect(units.index(category, "exec") == null);
        try std.testing.expect(units.index(category, "sh") == null);
        try std.testing.expect(units.index(category, "rm") == null);
    }
}

test "no formatter can be made to write past its buffer" {
    const widest = [_][]const u8{ "1.7976931348623157e308", "-1.7976931348623157e308", "1e-320", "-0", "9007199254740993", "1e15", "1e-7" };
    for (widest) |input| {
        const result = basic.evaluate(input);
        try std.testing.expect(result == .value);
        try std.testing.expect(result.value.len < core.value_limit);
    }
    const full_word_bin = "1111111111111111111111111111111111111111111111111111111111111111";
    const result = prog.evaluate(full_word_bin, .bin, .qword);
    try std.testing.expect(result == .value);
    try std.testing.expectEqual(@as(usize, 64), result.value.len);
    const signed = prog.evaluate("9223372036854775808", .dec, .qword);
    try std.testing.expect(signed == .value);
    try std.testing.expect(signed.value.len < core.value_limit);

    const long = @as([513]u8, @splat('1'));
    try std.testing.expectEqual(error.Limit, basic.evaluate(&long).diagnostic.kind);
    try std.testing.expectEqual(error.Limit, prog.evaluate(&long, .hex, .qword).diagnostic.kind);
    try std.testing.expect(core.depth_limit * core.token_limit < 1 << 20);

    for (units.categories) |category| {
        for (units.unitsOf(category)) |unit| {
            const value = units.formatValue(1.7976931348623157e308, unit.symbol) catch null;
            try std.testing.expect(value == null or value.?.len < core.value_limit);
            try std.testing.expect((try units.formatValue(1, unit.symbol)).len < core.value_limit);
        }
    }
}

test "the grammar's accepted characters are exactly the documented set" {
    const refused = [_][]const u8{ "$", "%", "\\", "`", ";", "!", "#", "@", "&", "|", "~", ":", "?", "<", ">", "=", "{", "}", "[", "]", "'", "\"", "\x00" };
    for (refused) |input| {
        const outcome = basic.evaluate(input);
        try std.testing.expect(outcome == .diagnostic);
        try std.testing.expect(outcome.diagnostic.kind == error.Syntax or outcome.diagnostic.kind == error.NumberFormat);
        const sci = scientific.evaluate(input);
        try std.testing.expect(sci == .diagnostic);
        try std.testing.expect(sci.diagnostic.kind == error.Syntax or sci.diagnostic.kind == error.NumberFormat);
        const programmer = prog.evaluate(input, .hex, .qword);
        try std.testing.expect(programmer == .diagnostic);
        try std.testing.expect(programmer.diagnostic.kind == error.Syntax or programmer.diagnostic.kind == error.NumberFormat);
    }
    try std.testing.expect(scientific.Function.from("rm") == null);
    try std.testing.expect(scientific.Function.from("system") == null);
    try std.testing.expect(scientific.Function.from("exec") == null);
    try std.testing.expect(scientific.Function.from("sh") == null);
    try std.testing.expect(scientific.Function.from("pi") == null);
    try std.testing.expect(scientific.Function.from("e") == null);
    try std.testing.expect(scientific.Function.from("sqrt") != null);
    try std.testing.expectEqual(error.Syntax, scientific.evaluate("pi(1)").diagnostic.kind);
    try std.testing.expectEqual(error.Syntax, scientific.evaluate("e(1)").diagnostic.kind);
    try std.testing.expect(scientific.evaluate("pi") == .value);
    try std.testing.expect(scientific.evaluate("sqrt(4)") == .value);
    try std.testing.expect(scientific.evaluate("foo(4)") == .diagnostic);
}
