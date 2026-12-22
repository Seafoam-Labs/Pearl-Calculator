//! The shared core for the modes that work in 64-bit floats: the value types, the
//! limits, the display formatting, and the grammar skeleton the f64 modes share.
//! Each mode file owns the one decision that makes its grammar its own — its gate,
//! which says what a name means — so Basic and Scientific differ only in which
//! names resolve, and their arithmetic is provably the same code. Programmer mode is
//! an integer mode with its own tokenizer, operator table and formatting
//! (`prog.zig`), but it shares these types and limits.
const std = @import("std");

pub const input_limit = 512;
pub const value_limit = 128;

pub const token_limit = 256;
pub const depth_limit = 32;
pub const operation_limit = 256;

pub const Failure = error{ Incomplete, Syntax, UnknownFunction, UnknownUnit, DivisionByZero, Domain, Overflow, NumberFormat, Limit };

pub const Diagnostic = struct { kind: Failure, position: usize };

pub const Mode = enum { basic, scientific, programmer, units };

// The numeral system the digits are read in. Programmer mode uses all four; the
// other modes read decimal only.
pub const Base = enum(u8) {
    bin = 2,
    oct = 8,
    dec = 10,
    hex = 16,
    /// The value of `c` as a digit in this base, or null if it is not one.
    pub fn digit(self: Base, c: u8) ?u8 {
        const value: u8 = switch (c) {
            '0'...'9' => c - '0',
            'a'...'f' => c - 'a' + 10,
            'A'...'F' => c - 'A' + 10,
            else => return null,
        };
        return if (value < @backingInt(self)) value else null;
    }
};

pub const Value = struct {
    bytes: [value_limit]u8 = undefined,
    len: usize = 0,
    pub fn text(self: *const Value) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const Outcome = union(enum) { incomplete, value: Value, diagnostic: Diagnostic };

pub const Token = union(enum) { end, number: f64, name: []const u8, symbol: u8 };

// The operators the f64 modes share. Precedence is the shared one: additive below
// multiplicative, unary signs at 3 (below the power), power at 4. Programmer mode
// has its own table, because bitwise precedence is a different order there.
pub const Op = enum {
    add,
    sub,
    mul,
    div,
    pow,
    fn fromSymbol(c: u8) ?Op {
        return switch (c) {
            '+' => .add,
            '-' => .sub,
            '*' => .mul,
            '/' => .div,
            '^' => .pow,
            else => null,
        };
    }
    fn precedence(self: Op) u8 {
        return switch (self) {
            .add, .sub => 1,
            .mul, .div => 2,
            .pow => 4,
        };
    }
    fn apply(self: Op, left: f64, right: f64) Failure!f64 {
        return switch (self) {
            .add => left + right,
            .sub => left - right,
            .mul => left * right,
            .div => if (right == 0) error.DivisionByZero else left / right,
            .pow => if (left == 0 and right < 0) error.DivisionByZero else if (left < 0 and @trunc(right) != right) error.Domain else std.math.pow(f64, left, right),
        };
    }
};

/// The one name every mode knows, and the only one basic's gate resolves. `mod`
/// keeps the dividend's sign.
pub fn mod(a: f64, b: f64) Failure!f64 {
    if (b == 0) return error.DivisionByZero;
    return @rem(a, b);
}

/// A mode's gate: what a name means. Basic's resolves only `mod(a,b)`;
/// scientific's resolves Pearl's function set and the constants. This is the whole
/// difference between the two grammars.
pub const Gate = *const fn (parser: *Parser, name: []const u8, depth: usize) Failure!f64;

/// Reads one number, advancing `cursor` past it, and returns its value. This is the
/// number rule every mode shares, so a quantity means the same thing in the f64
/// grammars and in the units mode: digits and a decimal point, then `e` next to
/// digits as an exponent. Standing alone, `e` is a name, and only the gate decides
/// what it means.
pub fn readNumber(input: []const u8, cursor: *usize) Failure!f64 {
    const start = cursor.*;
    cursor.* += 1;
    while (cursor.* < input.len and (std.ascii.isDigit(input[cursor.*]) or input[cursor.*] == '.')) cursor.* += 1;
    if (cursor.* < input.len and (input[cursor.*] == 'e' or input[cursor.*] == 'E')) {
        cursor.* += 1;
        if (cursor.* < input.len and (input[cursor.*] == '+' or input[cursor.*] == '-')) cursor.* += 1;
        if (cursor.* == input.len) return error.Incomplete;
        while (cursor.* < input.len and std.ascii.isDigit(input[cursor.*])) cursor.* += 1;
    }
    const value = std.fmt.parseFloat(f64, input[start..cursor.*]) catch return error.NumberFormat;
    if (!std.math.isFinite(value)) return error.Overflow;
    return value;
}

pub const Parser = struct {
    input: []const u8,
    gate: Gate,
    position: usize = 0,
    cursor: usize = 0,
    tokens: usize = 0,
    operations: usize = 0,
    token: Token = .end,

    fn next(self: *Parser) Failure!void {
        while (self.cursor < self.input.len and std.ascii.isWhitespace(self.input[self.cursor])) self.cursor += 1;
        self.position = self.cursor;
        if (self.cursor == self.input.len) {
            self.token = .end;
            return;
        }
        self.tokens += 1;
        if (self.tokens > token_limit) return error.Limit;
        const start = self.cursor;
        const c = self.input[self.cursor];
        if (std.ascii.isDigit(c) or c == '.') {
            self.token = .{ .number = try readNumber(self.input, &self.cursor) };
        } else if (std.ascii.isAlphabetic(c)) {
            while (self.cursor < self.input.len and std.ascii.isAlphanumeric(self.input[self.cursor])) self.cursor += 1;
            self.token = .{ .name = self.input[start..self.cursor] };
        } else if (std.mem.indexOfScalar(u8, "+-*/^(),", c) != null) {
            self.cursor += 1;
            self.token = .{ .symbol = c };
        } else return if (c == '$' or c >= 128) error.NumberFormat else error.Syntax;
    }

    fn is(self: *const Parser, c: u8) bool {
        return self.token == .symbol and self.token.symbol == c;
    }

    pub fn require(self: *Parser, c: u8) Failure!void {
        if (self.token == .end) return error.Incomplete;
        if (!self.is(c)) return error.Syntax;
        try self.next();
    }

    fn checked(self: *Parser, value: f64) Failure!f64 {
        self.operations += 1;
        if (self.operations > operation_limit) return error.Limit;
        if (std.math.isNan(value)) return error.Domain;
        if (!std.math.isFinite(value)) return error.Overflow;
        return value;
    }

    pub fn run(self: *Parser) Failure!f64 {
        try self.next();
        const value = try self.expression(0, 0);
        if (self.is(',')) return error.NumberFormat; // thousands separators are not inputs
        if (self.token != .end) return error.Syntax;
        return value;
    }

    pub fn expression(self: *Parser, minimum: u8, depth: usize) Failure!f64 {
        if (depth >= depth_limit) return error.Limit;
        var left: f64 = switch (self.token) {
            .end => return error.Incomplete,
            .number => |v| blk: {
                try self.next();
                break :blk v;
            },
            .symbol => |c| blk: {
                if (c == '+' or c == '-') {
                    try self.next();
                    const v = try self.expression(3, depth + 1);
                    break :blk try self.checked(if (c == '-') -v else v);
                }
                if (c != '(') return error.Syntax;
                try self.next();
                const v = try self.expression(0, depth + 1);
                try self.require(')');
                break :blk v;
            },
            // The mode's gate is the only thing that decides what a name means.
            .name => |name| blk: {
                try self.next();
                break :blk try self.checked(try self.gate(self, name, depth + 1));
            },
        };
        while (self.token == .symbol) {
            const op = Op.fromSymbol(self.token.symbol) orelse break;
            const precedence = op.precedence();
            if (precedence < minimum) break;
            try self.next();
            const right = try self.expression(if (op == .pow) precedence else precedence + 1, depth + 1);
            left = try self.checked(try op.apply(left, right));
        }
        return left;
    }
};

pub fn evaluate(input: []const u8, gate: Gate) Outcome {
    const query = std.mem.trim(u8, input, " \t\r\n");
    if (query.len == 0) return .incomplete;
    if (input.len > input_limit) return .{ .diagnostic = .{ .kind = error.Limit, .position = input_limit } };
    var parser: Parser = .{ .input = query, .gate = gate };
    const number = parser.run() catch |err| return .{ .diagnostic = .{
        .kind = err,
        .position = @intFromPtr(query.ptr) - @intFromPtr(input.ptr) + parser.position,
    } };
    return .{ .value = format(number) };
}

// Round once to 15 significant digits, then lay out the decimal ourselves so
// display, history and any later copy or continuation share one value.
pub fn format(number: f64) Value {
    var result: Value = .{};
    if (number == 0) {
        result.bytes[0] = '0';
        result.len = 1;
        return result;
    }
    var scientific: [64]u8 = undefined;
    const text = std.fmt.bufPrint(&scientific, "{e:.14}", .{@abs(number)}) catch unreachable;
    const e = std.mem.indexOfScalar(u8, text, 'e').?;
    // Rounding the largest finite f64 upward to 15 digits would produce an
    // unparseable infinity. Round that one boundary down by one decimal ULP.
    if (!std.math.isFinite(std.fmt.parseFloat(f64, text) catch unreachable)) {
        var digit = e;
        while (digit > 0) {
            digit -= 1;
            if (text[digit] == '.') continue;
            if (text[digit] > '0') {
                text[digit] -= 1;
                break;
            }
            text[digit] = '9';
        }
    }
    const exponent = std.fmt.parseInt(i32, text[e + 1 ..], 10) catch unreachable;
    var digits: [32]u8 = undefined;
    var n: usize = 0;
    for (text[0..e]) |c| if (c != '.') {
        digits[n] = c;
        n += 1;
    };
    while (n > 1 and digits[n - 1] == '0') n -= 1;
    if (number < 0) {
        result.bytes[0] = '-';
        result.len = 1;
    }
    if (exponent < -6 or exponent >= 15) {
        result.bytes[result.len] = digits[0];
        result.len += 1;
        if (n > 1) {
            result.bytes[result.len] = '.';
            result.len += 1;
            @memcpy(result.bytes[result.len..][0 .. n - 1], digits[1..n]);
            result.len += n - 1;
        }
        const tail = std.fmt.bufPrint(result.bytes[result.len..], "e{d}", .{exponent}) catch unreachable;
        result.len += tail.len;
    } else {
        const point = exponent + 1;
        var i: i32 = @min(0, point);
        if (point <= 0) {
            result.bytes[result.len] = '0';
            result.len += 1;
        }
        while (i < @max(point, @as(i32, @intCast(n)))) : (i += 1) {
            if (i == point) {
                result.bytes[result.len] = '.';
                result.len += 1;
            }
            result.bytes[result.len] = if (i >= 0 and i < n) digits[@intCast(i)] else '0';
            result.len += 1;
        }
    }
    return result;
}

/// The failure class of an outcome, for tests that assert a class rather than a
/// value. Shared by the mode test files.
pub fn diagnosticKind(outcome: Outcome) ?Failure {
    return if (outcome == .diagnostic) outcome.diagnostic.kind else null;
}
