//! Basic mode: the standard calculator grammar — decimal numbers, unary signs,
//! parentheses, `+ - * / ^` and `mod(a,b)` — over the shared core. No constants and
//! no named functions, so a name that is not `mod` is `UnknownFunction`. That gate
//! is the whole mode.
const std = @import("std");
const core = @import("core.zig");

/// Basic's gate: only `mod(a,b)` resolves here.
fn gate(parser: *core.Parser, name: []const u8, depth: usize) core.Failure!f64 {
    if (!std.ascii.eqlIgnoreCase(name, "mod")) return error.UnknownFunction;
    try parser.require('(');
    const first = try parser.expression(0, depth + 1);
    try parser.require(',');
    const second = try parser.expression(0, depth + 1);
    try parser.require(')');
    return core.mod(first, second);
}

pub fn evaluate(input: []const u8) core.Outcome {
    return core.evaluate(input, gate);
}

fn expectValue(input: []const u8, expected: []const u8) !void {
    const result = evaluate(input);
    try std.testing.expect(result == .value);
    try std.testing.expectEqualStrings(expected, result.value.text());
    // Display stability: re-evaluating the printed value prints the same text.
    const again = evaluate(result.value.text());
    try std.testing.expect(again == .value);
    try std.testing.expectEqualStrings(expected, again.value.text());
}

test "exhaustive binary operators over the operand set" {
    const operands = [_][]const u8{ "0", "1", "-1", "2", "-2", "3", "-3", "4", "7", "-7", "10", "-10", "0.5", "-0.5", "0.1", "-0.1", "4.25", "-4.25", "123456789", "-987654321", "1e3", "-1e3", "1e-3", "1000000", "-1000000" };
    const ops = [_]u8{ '+', '-', '*', '/', '^' };
    var input: [64]u8 = undefined;
    for (ops) |op| for (operands) |a_text| for (operands) |b_text| {
        const a = std.fmt.parseFloat(f64, a_text) catch continue;
        const b = std.fmt.parseFloat(f64, b_text) catch continue;
        // The grammar binds unary below the power, so a negative base needs
        // parentheses in the source; the harness writes them for `^`.
        const text = if (op == '^' and a_text[0] == '-') try std.fmt.bufPrint(&input, "({s}){c}{s}", .{ a_text, op, b_text }) else try std.fmt.bufPrint(&input, "{s}{c}{s}", .{ a_text, op, b_text });
        const actual = evaluate(text);
        const expected: ?f64 = switch (op) {
            '+' => a + b,
            '-' => a - b,
            '*' => a * b,
            '/' => if (b != 0) a / b else null,
            '^' => blk: {
                if (a == 0 and b < 0) break :blk null;
                if (a < 0 and @trunc(b) != b) break :blk null;
                break :blk std.math.pow(f64, a, b);
            },
            else => null,
        };
        if (expected == null) {
            if (op == '^') try std.testing.expectEqual(@as(?core.Failure, if (a == 0 and b < 0) error.DivisionByZero else error.Domain), core.diagnosticKind(actual));
            continue;
        }
        if (!std.math.isFinite(expected.?)) {
            try std.testing.expectEqual(@as(?core.Failure, error.Overflow), core.diagnosticKind(actual));
            continue;
        }
        try std.testing.expect(actual == .value);
        const value = std.fmt.parseFloat(f64, actual.value.text()) catch {
            std.debug.print("format lost value for {s}\n", .{text});
            return error.TestUnexpectedResult;
        };
        if (expected.? == 0) try std.testing.expectEqual(@as(f64, 0), value) else try std.testing.expectApproxEqRel(expected.?, value, 1e-13);
    };
}

test "exhaustive mod over the operand set" {
    const operands = [_][]const u8{ "0", "1", "-1", "2", "-2", "3", "-3", "7", "-7", "0.5", "-0.5", "4.25", "-4.25", "1e3", "-1e3" };
    var input: [64]u8 = undefined;
    for (operands) |a_text| for (operands) |b_text| {
        const a = std.fmt.parseFloat(f64, a_text) catch continue;
        const b = std.fmt.parseFloat(f64, b_text) catch continue;
        const text = try std.fmt.bufPrint(&input, "mod({s},{s})", .{ a_text, b_text });
        if (b == 0) {
            try std.testing.expectEqual(@as(?core.Failure, error.DivisionByZero), core.diagnosticKind(evaluate(text)));
            continue;
        }
        const result = evaluate(text);
        try std.testing.expect(result == .value);
        // mod keeps the dividend's sign, matching @rem.
        try std.testing.expectApproxEqAbs(@rem(a, b), std.fmt.parseFloat(f64, result.value.text()) catch 0, 1e-9);
    };
}

test "exhaustive single-token inputs" {
    for ([_][]const u8{ "0", "5", "15", "1e3", "-5", "+5", "0.5", ".5", "-.5", "-0", "5.", "-5." }) |input| {
        const result = evaluate(input);
        try std.testing.expect(result == .value);
        try std.testing.expectApproxEqAbs(std.fmt.parseFloat(f64, input) catch 0, std.fmt.parseFloat(f64, result.value.text()) catch 0, 1e-12);
    }
    // A bare dot is a number-format error, not a zero.
    try std.testing.expectEqual(error.NumberFormat, evaluate(".").diagnostic.kind);
    try std.testing.expectEqual(error.NumberFormat, evaluate("-.").diagnostic.kind);
    try std.testing.expectEqualStrings("0", evaluate("-0").value.text());
}

test "precedence and associativity" {
    try expectValue("12*(3+4)", "84");
    try expectValue("12*3+4", "40");
    try expectValue("2+3*4", "14");
    try expectValue("2^3^2", "512"); // powers associate right
    try expectValue("2*3^2", "18");
    try expectValue("-2^2", "-4"); // unary binds below the power
    try expectValue("2^-2", "0.25");
    try expectValue("(-2)^2", "4");
    try expectValue("8/4/2", "1"); // left-associative
    try expectValue("2-3-4", "-5");
    try expectValue("(-3+5)*2", "4");
    try expectValue("mod(7,4)+mod(-7,4)", "0"); // 3 + (-3), remainder keeps the dividend's sign
    try expectValue("0.1+0.2", "0.3");
    try expectValue("1/3", "0.333333333333333");
}

test "display formatting" {
    try expectValue("42", "42");
    try expectValue("-0", "0");
    try expectValue("1e-6", "0.000001");
    try expectValue("1e-7", "1e-7");
    try expectValue("1e14", "100000000000000");
    try expectValue("1e15", "1e15");
    try expectValue("1e308", "1e308");
    try expectValue("1e-320", "1e-320");
    try expectValue("1e-400", "0"); // underflows to zero
    try expectValue("999999999999999.9", "1e15");
    try expectValue("9007199254740993", "9.00719925474099e15");
    try expectValue("-123.456", "-123.456");
    try expectValue("12*7", "84");
}

test "every outcome class in basic mode" {
    for ([_][]const u8{ "", " ", "\t" }) |input| try std.testing.expect(evaluate(input) == .incomplete);
    // Incomplete expressions carry the Incomplete diagnostic with the position
    // where the parser ran out of input, so the UI can mark the caret.
    for ([_][]const u8{ "5+", "(3", "mod(7", "mod(7,", "1e-", "- ", "1+" }) |input| {
        const result = evaluate(input);
        try std.testing.expect(result == .diagnostic);
        try std.testing.expectEqual(error.Incomplete, result.diagnostic.kind);
        try std.testing.expect(result.diagnostic.position <= input.len);
    }

    const cases = [_]struct { input: []const u8, kind: core.Failure }{
        .{ .input = "1/0", .kind = error.DivisionByZero },
        .{ .input = "0^-1", .kind = error.DivisionByZero },
        .{ .input = "mod(1,0)", .kind = error.DivisionByZero },
        .{ .input = "(-1)^0.5", .kind = error.Domain },
        .{ .input = "1e308*10", .kind = error.Overflow },
        .{ .input = "1e309", .kind = error.Overflow },
        .{ .input = "1,234", .kind = error.NumberFormat }, // thousands separators are not inputs
        .{ .input = "$2", .kind = error.NumberFormat },
        .{ .input = "20%", .kind = error.Syntax }, // percent is not in either grammar
        .{ .input = "1..2", .kind = error.NumberFormat },
        .{ .input = "2(3)", .kind = error.Syntax }, // no implicit multiplication
        .{ .input = "1+2junk", .kind = error.Syntax }, // a name where an operator belongs
        .{ .input = "mod(1,2,3)", .kind = error.Syntax },
        .{ .input = "sqrt(4)", .kind = error.UnknownFunction }, // the gate knows only mod
        .{ .input = "pi", .kind = error.UnknownFunction },
    };
    for (cases) |case| {
        const result = evaluate(case.input);
        try std.testing.expect(result == .diagnostic);
        try std.testing.expectEqual(case.kind, result.diagnostic.kind);
        try std.testing.expect(result.diagnostic.position <= case.input.len);
    }
}

test "resource limits and bounded input never panic" {
    const too_long = @as([513]u8, @splat('1'));
    try std.testing.expectEqual(error.Limit, evaluate(&too_long).diagnostic.kind);

    const opens: [33]u8 = @splat('(');
    const closes: [33]u8 = @splat(')');
    const depth = opens ++ [_]u8{'1'} ++ closes;
    try std.testing.expectEqual(error.Limit, evaluate(&depth).diagnostic.kind);

    // A 33-deep nesting under one operand stays within the token budget, so
    // the depth guard is what fires.
    const deep = opens ++ [_]u8{'1'};
    try std.testing.expectEqual(error.Limit, evaluate(&deep).diagnostic.kind);

    const pluses: [257]u8 = @splat('+');
    const chained = [_]u8{'1'} ++ pluses ++ [_]u8{'1'};
    try std.testing.expectEqual(error.Limit, evaluate(&chained).diagnostic.kind);

    var parser: core.Parser = .{ .input = "1+2", .gate = gate, .operations = core.operation_limit };
    try std.testing.expectError(error.Limit, parser.run());
}

test "fuzz: malformed basic input never panics and values remain display-stable" {
    const alphabet = "0123456789.eE+-*/^(),$ \t\r\nabcmod\x00\xff";
    var random = std.Random.DefaultPrng.init(0xDECAF);
    var bytes: [512]u8 = undefined;
    for (0..10000) |_| {
        var rng = random.random();
        const length = rng.uintLessThan(usize, alphabet.len - 1) + 1;
        for (0..length) |i| bytes[i] = alphabet[rng.uintLessThan(usize, alphabet.len)];
        const result = evaluate(bytes[0..length]);
        switch (result) {
            .value => |value| {
                const again = evaluate(value.text());
                try std.testing.expect(again == .value);
                try std.testing.expectEqualStrings(value.text(), again.value.text());
            },
            .incomplete, .diagnostic => {},
        }
    }
}
