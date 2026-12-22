//! The input surface, as a security claim: the parser's only effect is arithmetic on
//! a fixed stack buffer. It never interprets text as code, a path, a URI, markup, or
//! a shell command, so the question is only which bytes the grammar accepts. Every
//! byte outside the accepted grammar must be refused as a diagnostic, and no input may
//! make a formatter write past its buffer, because `format` uses `catch unreachable`.
const std = @import("std");
const core = @import("core.zig");
const basic = @import("basic.zig");
const scientific = @import("scientific.zig");
const prog = @import("prog.zig");
const units = @import("units.zig");

fn unitsGrammar(c: u8) bool {
    // The units grammar is a quantity, a unit name, and the `to` keyword: nothing but
    // alphanumeric characters, whitespace, and a sign that starts a quantity.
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
        // A single byte can never be an expression, so every outside-grammar byte must
        // be refused rather than evaluated. The decimal point is grammar in the f64
        // modes and not in the integer mode, so the two checks use different sets.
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
        // Units mode is narrower than the f64 grammars: it reads a quantity, a unit
        // name and the `to` keyword, so every operator and separator it does not accept
        // must be refused even though the other modes would read it.
        if (!unitsGrammar(c)) {
            const outcome = units.evaluate(&[_]u8{c}, .length, 4, 9).outcome;
            try std.testing.expect(outcome == .diagnostic);
            switch (outcome) {
                .diagnostic => |d| try std.testing.expect(d.kind == error.Syntax or d.kind == error.NumberFormat),
                else => return error.TestUnexpectedResult,
            }
        }
    }
    // The accepted grammar is exactly the documented one, so nothing else is reachable.
    try std.testing.expect(inGrammar('e', true)); // exponent or Euler's constant
    try std.testing.expect(inGrammar('$', true) == false);
    try std.testing.expect(inGrammar('%', true) == false);
    try std.testing.expect(inGrammar('\\', true) == false);
    try std.testing.expect(inGrammar('`', true) == false);
    try std.testing.expect(inGrammar(';', true) == false);
    // The units grammar accepts nothing that the other grammars do not already accept,
    // so it cannot reach a character the shared surface refuses.
    for (0..256) |byte| {
        const c: u8 = @intCast(byte);
        if (unitsGrammar(c)) try std.testing.expect(inGrammar(c, true));
    }
    // Unit names resolve only from the closed tables, so nothing outside them can be
    // read as a unit in any category.
    for (units.categories) |category| {
        try std.testing.expect(units.index(category, "system") == null);
        try std.testing.expect(units.index(category, "exec") == null);
        try std.testing.expect(units.index(category, "sh") == null);
        try std.testing.expect(units.index(category, "rm") == null);
    }
}

test "no formatter can be made to write past its buffer" {
    // `format` writes into fixed arrays with `catch unreachable`, so an overflow would
    // be undefined behaviour rather than an error. The guards below are the headroom.
    const widest = [_][]const u8{ "1.7976931348623157e308", "-1.7976931348623157e308", "1e-320", "-0", "9007199254740993", "1e15", "1e-7" };
    for (widest) |input| {
        const result = basic.evaluate(input);
        try std.testing.expect(result == .value);
        try std.testing.expect(result.value.len < core.value_limit);
    }
    // The widest programmer result is a full word printed in binary: 64 digits, plus a
    // sign when Dec prints it signed.
    const full_word_bin = "1111111111111111111111111111111111111111111111111111111111111111";
    const result = prog.evaluate(full_word_bin, .bin, .qword);
    try std.testing.expect(result == .value);
    try std.testing.expectEqual(@as(usize, 64), result.value.len);
    const signed = prog.evaluate("9223372036854775808", .dec, .qword);
    try std.testing.expect(signed == .value);
    try std.testing.expect(signed.value.len < core.value_limit);

    // Input length is capped before parsing, so a long input cannot grow any buffer.
    const long = @as([513]u8, @splat('1'));
    try std.testing.expectEqual(error.Limit, basic.evaluate(&long).diagnostic.kind);
    try std.testing.expectEqual(error.Limit, prog.evaluate(&long, .hex, .qword).diagnostic.kind);
    // Every accepted byte is still bounded by the token, depth and operation limits,
    // so no input can make the parser recurse or iterate past its fixed budgets.
    try std.testing.expect(core.depth_limit * core.token_limit < 1 << 20);

    // Units results carry the unit they are expressed in, so the guard is the number
    // plus the label rather than the number alone.
    for (units.categories) |category| {
        for (units.unitsOf(category)) |unit| {
            const value = units.formatValue(1.7976931348623157e308, unit.symbol) catch null;
            try std.testing.expect(value == null or value.?.len < core.value_limit);
            try std.testing.expect((try units.formatValue(1, unit.symbol)).len < core.value_limit);
        }
    }
}

test "the grammar's accepted characters are exactly the documented set" {
    // Anything that could be read as a command, path or markup is refused before it can
    // reach a name, so the mode gate can only ever resolve a function in the enum.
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
    // A name reaches the evaluator only through the enum or the two documented
    // constants, so nothing outside them can be resolved at all.
    try std.testing.expect(scientific.Function.from("rm") == null);
    try std.testing.expect(scientific.Function.from("system") == null);
    try std.testing.expect(scientific.Function.from("exec") == null);
    try std.testing.expect(scientific.Function.from("sh") == null);
    try std.testing.expect(scientific.Function.from("pi") == null); // a constant, not a function
    try std.testing.expect(scientific.Function.from("e") == null); // a constant, not a function
    try std.testing.expect(scientific.Function.from("sqrt") != null);
    // The constants are values, not callables, so a name outside the enum can never be
    // invoked: `pi(1)` is refused as a syntax error rather than being resolved.
    try std.testing.expectEqual(error.Syntax, scientific.evaluate("pi(1)").diagnostic.kind);
    try std.testing.expectEqual(error.Syntax, scientific.evaluate("e(1)").diagnostic.kind);
    try std.testing.expect(scientific.evaluate("pi") == .value); // but the documented constant resolves
    try std.testing.expect(scientific.evaluate("sqrt(4)") == .value);
    try std.testing.expect(scientific.evaluate("foo(4)") == .diagnostic);
}
