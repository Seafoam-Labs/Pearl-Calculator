const std = @import("std");
const core = @import("../core.zig");
const basic = @import("basic.zig");

/// The names this grammar reads besides the functions: exported so the keystroke filter can
/// tell which letters a typed character could belong to.
pub const constants = [_][]const u8{ "pi", "e" };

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

fn gate(parser: *core.Parser, name: []const u8, depth: usize) core.Failure!f64 {
    if (std.ascii.eqlIgnoreCase(name, constants[0])) return std.math.pi;
    if (std.ascii.eqlIgnoreCase(name, constants[1])) return std.math.e;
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
    const again = evaluate(result.value.text());
    try std.testing.expect(again == .value);
    try std.testing.expectEqualStrings(result.value.text(), again.value.text());
}

test "exhaustive scientific functions over the operand set" {
    const operands = [_][]const u8{ "0", "1", "-1", "2", "-2", "3", "-3", "4.25", "-4.25", "0.5", "-0.5", "1e3", "-1e3", "1e-3", "1000000", "-1000000", "123456789", "-987654321", "1e308", "-1e308", "1e-320", "10", "-10" };
    const functions = [_]Function{ .abs, .sqrt, .exp, .ln, .log, .log2, .sin, .cos, .tan, .asin, .acos, .atan, .ceil, .floor, .round, .trunc };
    try std.testing.expectEqual(@as(usize, @typeInfo(Function).@"enum".field_names.len - 1), functions.len);
    var input: [64]u8 = undefined;
    for (functions) |f| for (operands) |t| {
        const x = std.fmt.parseFloat(f64, t) catch continue;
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
    try expectSci("-sqrt(4)", -2);
    try expectSci("2^sqrt(4)", 4);
    try expectSci("floor(1.9)", 1);
    try expectSci("ceil(-1.9)", -1);
    try expectSci("round(2.5)", 3);
    try expectSci("trunc(-1.9)", -1);
    try expectSci("ln(e)", 1);
    try expectSci("log(1000)", 3);
    try expectSci("log2(1024)", 10);
    try expectSci("exp(ln(5))", 5);
    try expectSci("mod(7,4)", 3);
    try expectSci("mod(-7,4)", -3);
    try std.testing.expectEqualStrings("2000", evaluate("2e3").value.text());
    try std.testing.expectEqualStrings("2000", basic.evaluate("2e3").value.text());
    try std.testing.expectEqualStrings("0", evaluate("SIN(0)").value.text());
    try std.testing.expectEqual(error.Incomplete, evaluate("sqrt(").diagnostic.kind);
    try std.testing.expectEqual(error.Incomplete, evaluate("ln").diagnostic.kind);
    try std.testing.expectEqual(error.Syntax, evaluate("sqrt(4))").diagnostic.kind);
    try std.testing.expectEqual(error.UnknownFunction, evaluate("foo(4)").diagnostic.kind);
    const calls: [4]u8 = .{ 's', 'q', 'r', 't' };
    const opens: [33]u8 = @splat('(');
    const closes: [33]u8 = @splat(')');
    const nested = calls ++ opens ++ [_]u8{'1'} ++ closes;
    try std.testing.expectEqual(error.Limit, evaluate(&nested).diagnostic.kind);
    try std.testing.expectEqual(error.UnknownFunction, basic.evaluate("sqrt(16)").diagnostic.kind);
    try std.testing.expectEqual(error.UnknownFunction, basic.evaluate("pi").diagnostic.kind);
}

test "shared arithmetic is unchanged by the gate" {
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
