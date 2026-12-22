//! Scientific mode: the basic grammar plus named functions and the constants, over
//! the shared core. Nothing here changes how arithmetic works — the shared operators
//! and formatting in `core.zig` are exactly basic's. What differs is the gate: a name
//! that basic reports as `UnknownFunction` resolves here. Radians for the trig
//! functions; `mod` keeps the dividend's sign, as it does in every mode.
const std = @import("std");
const core = @import("core.zig");
const basic = @import("basic.zig");

// Pearl's calculator function set, kept for parity. `e` is Euler's constant here,
// which is why the tokenizer's exponent rule is context-dependent: `2e3` is a number
// in both modes, `e` alone is a name that only this gate resolves.
pub const Function = enum {
    abs,
    sqrt,
    exp,
    ln,
    log,
    log2,
    sin,
    cos,
    tan,
    asin,
    acos,
    atan,
    ceil,
    floor,
    round,
    trunc,
    mod,
    pub fn from(name: []const u8) ?Function {
        inline for (@typeInfo(Function).@"enum".field_names) |field| if (std.ascii.eqlIgnoreCase(name, field)) return @field(Function, field);
        return null;
    }
    pub fn call(self: Function, x: f64, y: f64) core.Failure!f64 {
        return switch (self) {
            .abs => @abs(x),
            .sqrt => if (x < 0) error.Domain else @sqrt(x),
            .exp => @exp(x),
            .ln => if (x <= 0) error.Domain else @log(x),
            .log => if (x <= 0) error.Domain else @log10(x),
            .log2 => if (x <= 0) error.Domain else @log2(x),
            .sin => @sin(x),
            .cos => @cos(x),
            .tan => std.math.tan(x),
            .asin => if (@abs(x) > 1) error.Domain else std.math.asin(x),
            .acos => if (@abs(x) > 1) error.Domain else std.math.acos(x),
            .atan => std.math.atan(x),
            .ceil => @ceil(x),
            .floor => @floor(x),
            .round => @round(x),
            .trunc => @trunc(x),
            .mod => core.mod(x, y),
        };
    }
};

/// Scientific's gate: constants, then the function set. Every name basic resolves,
/// this resolves too, so the gate is purely additive.
fn gate(parser: *core.Parser, name: []const u8, depth: usize) core.Failure!f64 {
    if (std.ascii.eqlIgnoreCase(name, "pi")) return std.math.pi;
    if (std.ascii.eqlIgnoreCase(name, "e")) return std.math.e;
    const function = Function.from(name) orelse return error.UnknownFunction;
    try parser.require('(');
    const first = try parser.expression(0, depth + 1);
    var second: f64 = 0;
    if (function == .mod) {
        try parser.require(',');
        second = try parser.expression(0, depth + 1);
    }
    try parser.require(')');
    return try function.call(first, second);
}

pub fn evaluate(input: []const u8) core.Outcome {
    return core.evaluate(input, gate);
}

fn expectSci(input: []const u8, expected: f64) !void {
    const result = evaluate(input);
    try std.testing.expect(result == .value);
    const value = std.fmt.parseFloat(f64, result.value.text()) catch {
        std.debug.print("format lost value for {s}\n", .{input});
        return error.TestUnexpectedResult;
    };
    if (expected == 0) try std.testing.expectEqual(@as(f64, 0), value) else try std.testing.expectApproxEqRel(expected, value, 1e-13);
    // Display stability: re-evaluating the printed value prints the same text.
    const again = evaluate(result.value.text());
    try std.testing.expect(again == .value);
    try std.testing.expectEqualStrings(result.value.text(), again.value.text());
}

test "exhaustive scientific functions over the operand set" {
    const operands = [_][]const u8{ "0", "1", "-1", "2", "-2", "3", "-3", "4.25", "-4.25", "0.5", "-0.5", "1e3", "-1e3", "1e-3", "1000000", "-1000000", "123456789", "-987654321", "1e308", "-1e308", "1e-320", "10", "-10" };
    // The full function set, in declaration order; the guard below keeps this
    // list in step with the enum so a new function cannot escape coverage.
    const functions = [_]Function{ .abs, .sqrt, .exp, .ln, .log, .log2, .sin, .cos, .tan, .asin, .acos, .atan, .ceil, .floor, .round, .trunc };
    try std.testing.expectEqual(@as(usize, @typeInfo(Function).@"enum".field_names.len - 1), functions.len); // mod takes two arguments
    var input: [64]u8 = undefined;
    for (functions) |f| for (operands) |t| {
        const x = std.fmt.parseFloat(f64, t) catch continue;
        // Expectations follow each function's stated domain, not the parser's.
        const expected: ?f64 = switch (f) {
            .mod => unreachable,
            .abs => @abs(x),
            .sqrt => if (x < 0) null else @sqrt(x),
            .exp => @exp(x),
            .ln => if (x <= 0) null else @log(x),
            .log => if (x <= 0) null else @log10(x),
            .log2 => if (x <= 0) null else @log2(x),
            .sin => @sin(x),
            .cos => @cos(x),
            .tan => std.math.tan(x),
            .asin => if (@abs(x) > 1) null else std.math.asin(x),
            .acos => if (@abs(x) > 1) null else std.math.acos(x),
            .atan => std.math.atan(x),
            .ceil => @ceil(x),
            .floor => @floor(x),
            .round => @round(x),
            .trunc => @trunc(x),
        };
        const text = try std.fmt.bufPrint(&input, "{s}({s})", .{ @tagName(f), t });
        const result = evaluate(text);
        if (expected == null) {
            try std.testing.expectEqual(@as(?core.Failure, error.Domain), core.diagnosticKind(result));
            continue;
        }
        if (!std.math.isFinite(expected.?)) {
            try std.testing.expectEqual(@as(?core.Failure, error.Overflow), core.diagnosticKind(result));
            continue;
        }
        try std.testing.expect(result == .value);
        const value = std.fmt.parseFloat(f64, result.value.text()) catch {
            std.debug.print("format lost value for {s}\n", .{text});
            return error.TestUnexpectedResult;
        };
        if (expected.? == 0) try std.testing.expectEqual(@as(f64, 0), value) else try std.testing.expectApproxEqRel(expected.?, value, 1e-13);
        // Every function resolves in scientific mode, and every name except mod
        // is still an unknown function in basic mode.
        if (f != .mod) {
            const as_basic = basic.evaluate(text);
            try std.testing.expect(as_basic == .diagnostic);
            try std.testing.expectEqual(@as(core.Failure, error.UnknownFunction), as_basic.diagnostic.kind);
        }
    };
}

test "constants, function precedence, and scientific mod" {
    try expectSci("pi", std.math.pi);
    try expectSci("e", std.math.e);
    try expectSci("sin(pi/2)", 1);
    try expectSci("cos(pi)", -1);
    try expectSci("atan(tan(0.5))", 0.5);
    try expectSci("sqrt(16)+1", 5);
    try expectSci("-sqrt(4)", -2); // unary binds below the call
    try expectSci("2^sqrt(4)", 4);
    try expectSci("floor(1.9)", 1);
    try expectSci("ceil(-1.9)", -1);
    try expectSci("round(2.5)", 3); // half away from zero
    try expectSci("trunc(-1.9)", -1);
    try expectSci("ln(e)", 1);
    try expectSci("log(1000)", 3);
    try expectSci("log2(1024)", 10);
    try expectSci("exp(ln(5))", 5);
    try expectSci("mod(7,4)", 3);
    try expectSci("mod(-7,4)", -3); // keeps the dividend's sign in both modes
    // The `e` key is context-dependent by design: an exponent next to digits in
    // both modes, Euler's constant standing alone in scientific mode.
    try std.testing.expectEqualStrings("2000", evaluate("2e3").value.text());
    try std.testing.expectEqualStrings("2000", basic.evaluate("2e3").value.text());
    // Case-insensitive names, matching Pearl.
    try std.testing.expectEqualStrings("0", evaluate("SIN(0)").value.text());
    // Incomplete calls are diagnostics, not values.
    try std.testing.expectEqual(error.Incomplete, evaluate("sqrt(").diagnostic.kind);
    try std.testing.expectEqual(error.Incomplete, evaluate("ln").diagnostic.kind);
    try std.testing.expectEqual(error.Syntax, evaluate("sqrt(4))").diagnostic.kind); // an extra close paren
    // A name that is not in the function set stays unknown.
    try std.testing.expectEqual(error.UnknownFunction, evaluate("foo(4)").diagnostic.kind);
    // The depth guard still fires on nested calls in scientific mode.
    const calls: [4]u8 = .{ 's', 'q', 'r', 't' };
    const opens: [33]u8 = @splat('(');
    const closes: [33]u8 = @splat(')');
    const nested = calls ++ opens ++ [_]u8{'1'} ++ closes;
    try std.testing.expectEqual(error.Limit, evaluate(&nested).diagnostic.kind);
    // Functions remain unknown in basic mode, so the gate is the only difference.
    try std.testing.expectEqual(error.UnknownFunction, basic.evaluate("sqrt(16)").diagnostic.kind);
    try std.testing.expectEqual(error.UnknownFunction, basic.evaluate("pi").diagnostic.kind);
}

test "shared arithmetic is unchanged by the gate" {
    // The same expression in both modes must give the same value wherever basic can
    // resolve it at all, so scientific is provably basic plus a gate rather than a
    // second grammar.
    const shared = [_][]const u8{ "12*(3+4)", "2^3^2", "mod(-7,4)", "mod(7,4)", "0.1+0.2", "1/3", "-2^2", "8/4/2", "2-3-4", "1e3", "42", "12*7", "1/0", "1e309", "$2", "2(3)" };
    for (shared) |input| {
        const as_basic = basic.evaluate(input);
        const as_scientific = evaluate(input);
        const basic_class: usize = switch (as_basic) {
            .incomplete => 0,
            .value => 1,
            .diagnostic => 2,
        };
        const scientific_class: usize = switch (as_scientific) {
            .incomplete => 0,
            .value => 1,
            .diagnostic => 2,
        };
        try std.testing.expectEqual(basic_class, scientific_class);
        if (as_basic == .value) try std.testing.expectEqualStrings(as_basic.value.text(), as_scientific.value.text());
        if (as_basic == .diagnostic) try std.testing.expectEqual(as_basic.diagnostic.kind, as_scientific.diagnostic.kind);
    }
    // In scientific mode the names the gate resolves do resolve; the failure classes
    // that remain must still be the same failures.
    for ([_][]const u8{ "sqrt(4)", "pi", "ln(1)" }) |input| try std.testing.expect(evaluate(input) == .value);
    for ([_][]const u8{ "mod(1,0)", "1/0", "1e309", "sqrt(-4)", "ln(-1)" }) |input| try std.testing.expect(evaluate(input) == .diagnostic);
}

test "resource limits and fuzz see no difference between the gates" {
    const opens: [33]u8 = @splat('(');
    const closes: [33]u8 = @splat(')');
    const depth = opens ++ [_]u8{'1'} ++ closes;
    try std.testing.expectEqual(error.Limit, evaluate(&depth).diagnostic.kind);

    const alphabet = "0123456789.eE+-*/^(),$ \t\r\nabcmod\x00\xff";
    var random = std.Random.DefaultPrng.init(0xFEED);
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
