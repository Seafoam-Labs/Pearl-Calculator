const std = @import("std");
const core = @import("../core.zig");

pub const Base = core.Base;

pub const default_word = Word.qword;

pub const Word = enum {
    byte,
    word,
    dword,
    qword,
    pub fn bits(self: Word) u7 {
        return switch (self) {
            .byte => 8,
            .word => 16,
            .dword => 32,
            .qword => 64,
        };
    }
    pub fn mask(self: Word) u128 {
        return (@as(u128, 1) << self.bits()) - 1;
    }
    pub fn wrap(self: Word, raw: u128) u128 {
        return raw & self.mask();
    }
    pub fn wrapSigned(self: Word, value: i128) u128 {
        return @as(u128, @bitCast(value)) & self.mask();
    }
    pub fn signed(self: Word, raw: u128) i128 {
        const sign_bit = @as(u128, 1) << (self.bits() - 1);
        if (raw >= sign_bit) return @as(i128, @intCast(raw)) - (@as(i128, 1) << self.bits());
        return @intCast(raw);
    }
};

pub fn evaluate(input: []const u8, base: Base, word: Word) core.Outcome {
    const query = std.mem.trim(u8, input, " \t\r\n");
    if (query.len == 0) return .incomplete;
    if (input.len > core.input_limit) return .{ .diagnostic = .{ .kind = error.Limit, .position = core.input_limit } };
    var parser: Parser = .{ .input = query, .base = base, .word = word };
    const raw = parser.run() catch |err| return .{ .diagnostic = .{
        .kind = err,
        .position = @intFromPtr(query.ptr) - @intFromPtr(input.ptr) + parser.position,
    } };
    return .{ .value = format(raw, base, word) };
}

pub const Op = enum {
    @"or",
    nor,
    xor,
    @"and",
    nand,
    lsh,
    rsh,
    add,
    sub,
    mul,
    div,
    mod,
    pow,
    fn fromName(name: []const u8) ?Op {
        inline for (@typeInfo(Op).@"enum".field_names) |field| if (std.ascii.eqlIgnoreCase(name, field)) return @field(Op, field);
        return null;
    }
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
            .@"or", .nor => 1,
            .xor => 2,
            .@"and", .nand => 3,
            .lsh, .rsh => 4,
            .add, .sub => 5,
            .mul, .div, .mod => 6,
            .pow => 8,
        };
    }
    fn apply(self: Op, left: u128, right: u128, word: Word) core.Failure!u128 {
        const x = word.signed(left);
        const y = word.signed(right);
        return switch (self) {
            .@"or" => word.wrap(left | right),
            .nor => word.wrap(~(left | right)),
            .xor => word.wrap(left ^ right),
            .@"and" => word.wrap(left & right),
            .nand => word.wrap(~(left & right)),
            .lsh, .rsh => blk: {
                if (right >= word.bits()) return error.Domain;
                const count: u7 = @intCast(right);
                break :blk if (self == .lsh) word.wrap(left << count) else word.wrap(left >> count);
            },
            .add => word.wrapSigned(x +% y),
            .sub => word.wrapSigned(x -% y),
            .mul => word.wrapSigned(x *% y),
            .div => if (y == 0) error.DivisionByZero else word.wrapSigned(@divTrunc(x, y)),
            .mod => if (y == 0) error.DivisionByZero else word.wrapSigned(@rem(x, y)),
            .pow => blk: {
                if (y < 0) return if (x == 0) error.DivisionByZero else error.Domain;
                var acc: u128 = 1;
                var value = word.wrap(left);
                var n = right;
                while (n > 0) {
                    if (n & 1 == 1) acc = word.wrapSigned(word.signed(acc) *% word.signed(value));
                    value = word.wrapSigned(word.signed(value) *% word.signed(value));
                    n >>= 1;
                }
                break :blk acc;
            },
        };
    }
};

const Token = union(enum) { end, number: u128, name: []const u8, symbol: u8 };

const Parser = struct {
    input: []const u8,
    base: Base,
    word: Word,
    position: usize = 0,
    cursor: usize = 0,
    tokens: usize = 0,
    operations: usize = 0,
    token: Token = .end,

    fn next(self: *Parser) core.Failure!void {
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
        self.cursor += 1;
        if (std.ascii.isAlphanumeric(c)) {
            while (self.cursor < self.input.len and std.ascii.isAlphanumeric(self.input[self.cursor])) self.cursor += 1;
            const text = self.input[start..self.cursor];
            var all_digits = true;
            var all_letters = true;
            for (text) |ch| {
                if (self.base.digit(ch) == null) all_digits = false;
                if (!std.ascii.isAlphabetic(ch)) all_letters = false;
            }
            if (all_digits) {
                var raw: u128 = 0;
                const radix = @as(u128, @backingInt(self.base));
                for (text) |ch| {
                    raw = raw * radix + self.base.digit(ch).?;
                    if (raw > self.word.mask()) return error.Overflow;
                }
                self.token = .{ .number = raw };
            } else if (all_letters) {
                self.token = .{ .name = text };
            } else return error.NumberFormat;
        } else if (std.mem.indexOfScalar(u8, "+-*/^(),", c) != null) {
            self.token = .{ .symbol = c };
        } else return if (c == '$' or c >= 128) error.NumberFormat else error.Syntax;
    }

    fn is(self: *const Parser, c: u8) bool {
        return self.token == .symbol and self.token.symbol == c;
    }

    fn require(self: *Parser, c: u8) core.Failure!void {
        if (self.token == .end) return error.Incomplete;
        if (!self.is(c)) return error.Syntax;
        try self.next();
    }

    fn checked(self: *Parser, value: u128) core.Failure!u128 {
        self.operations += 1;
        if (self.operations > core.operation_limit) return error.Limit;
        return value;
    }

    fn run(self: *Parser) core.Failure!u128 {
        try self.next();
        const raw = try self.expression(0, 0);
        if (self.is(',')) return error.NumberFormat;
        if (self.token != .end) return error.Syntax;
        return raw;
    }

    fn expression(self: *Parser, minimum: u8, depth: usize) core.Failure!u128 {
        if (depth >= core.depth_limit) return error.Limit;
        var left: u128 = switch (self.token) {
            .end => return error.Incomplete,
            .number => |raw| blk: {
                try self.next();
                break :blk raw;
            },
            .symbol => |c| blk: {
                if (c == '+' or c == '-') {
                    try self.next();
                    const v = try self.expression(7, depth + 1);
                    break :blk try self.checked(if (c == '-') self.word.wrapSigned(-self.word.signed(v)) else v);
                }
                if (c != '(') return error.Syntax;
                try self.next();
                const v = try self.expression(0, depth + 1);
                try self.require(')');
                break :blk v;
            },
            .name => |name| blk: {
                try self.next();
                if (std.ascii.eqlIgnoreCase(name, "not")) {
                    try self.require('(');
                    const v = try self.expression(0, depth + 1);
                    try self.require(')');
                    break :blk try self.checked(self.word.wrap(~v));
                }
                if (std.ascii.eqlIgnoreCase(name, "mod")) {
                    try self.require('(');
                    const first = try self.expression(0, depth + 1);
                    try self.require(',');
                    const second = try self.expression(0, depth + 1);
                    try self.require(')');
                    break :blk try self.checked(try Op.mod.apply(first, second, self.word));
                }
                if (Op.fromName(name) != null) return error.Syntax;
                return error.UnknownFunction;
            },
        };
        while (self.token == .symbol or self.token == .name) {
            const op = switch (self.token) {
                .symbol => |c| Op.fromSymbol(c),
                .name => |name| Op.fromName(name),
                else => null,
            } orelse break;
            if (op.precedence() < minimum) break;
            try self.next();
            const right = try self.expression(if (op == .pow) op.precedence() else op.precedence() + 1, depth + 1);
            left = try self.checked(try op.apply(left, right, self.word));
        }
        return left;
    }
};

fn format(raw: u128, base: Base, word: Word) core.Value {
    var result: core.Value = .{};
    if (raw == 0) {
        result.bytes[0] = '0';
        result.len = 1;
        return result;
    }
    if (base == .dec) {
        const signed = word.signed(raw);
        if (signed < 0) {
            result.bytes[0] = '-';
            result.len = 1;
        }
        const digits = std.fmt.bufPrint(result.bytes[result.len..], "{d}", .{@abs(signed)}) catch unreachable;
        result.len += digits.len;
        return result;
    }
    var digits: [64]u8 = undefined;
    var n: usize = 0;
    var value = raw;
    const radix = @as(u128, @backingInt(base));
    while (value > 0) {
        const d = value % radix;
        digits[n] = if (d < 10) '0' + @as(u8, @intCast(d)) else 'A' + @as(u8, @intCast(d - 10));
        n += 1;
        value /= radix;
    }
    for (0..n) |i| result.bytes[result.len + i] = digits[n - 1 - i];
    result.len += n;
    return result;
}

fn expectProg(input: []const u8, expected: []const u8, base: Base, word: Word) !void {
    const result = evaluate(input, base, word);
    try std.testing.expect(result == .value);
    try std.testing.expectEqualStrings(expected, result.value.text());
    const again = evaluate(result.value.text(), base, word);
    try std.testing.expect(again == .value);
    try std.testing.expectEqualStrings(expected, again.value.text());
}

fn expectKind(input: []const u8, base: Base, word: Word, expected: core.Failure) !void {
    const result = evaluate(input, base, word);
    try std.testing.expect(result == .diagnostic);
    try std.testing.expectEqual(expected, result.diagnostic.kind);
    try std.testing.expect(result.diagnostic.position <= input.len);
}

test "exhaustive bitwise operators over the operand set" {
    const operands = [_]u128{ 0, 1, 2, 3, 5, 7, 8, 15, 16, 31, 64, 85, 128, 170, 204, 255, 273, 512, 4096, 65535, 1000000007, 9223372036854775807, 9223372036854775808, 18446744073709551615 };
    const names = [_][]const u8{ "or", "nor", "xor", "and", "nand", "lsh", "rsh" };
    const full = 18446744073709551615;
    var input: [64]u8 = undefined;
    var expected: [64]u8 = undefined;
    for (names) |name| {
        const op = Op.fromName(name).?;
        for (operands) |a| for (operands) |b| {
            const text = try std.fmt.bufPrint(&input, "{X} {s} {X}", .{ a, name, b });
            if ((op == .lsh or op == .rsh) and b >= 64) {
                try expectKind(text, .hex, .qword, error.Domain);
                continue;
            }
            const want: u128 = switch (op) {
                .@"or" => a | b,
                .nor => ~(a | b) & full,
                .xor => a ^ b,
                .@"and" => a & b,
                .nand => ~(a & b) & full,
                .lsh => blk: {
                    const c: u7 = @intCast(b);
                    break :blk (a << c) & full;
                },
                .rsh => blk: {
                    const c: u7 = @intCast(b);
                    break :blk a >> c;
                },
                else => unreachable,
            };
            const result = evaluate(text, .hex, .qword);
            try std.testing.expect(result == .value);
            try std.testing.expectEqualStrings((std.fmt.bufPrint(&expected, "{X}", .{want}) catch unreachable), result.value.text());
        };
    }
}

test "bitwise operators at every word size" {
    try expectProg("FF and FF", "FF", .hex, .qword);
    try expectProg("FF and FF", "FF", .hex, .byte);
    try expectProg("1FF and FF", "FF", .hex, .word);
    try expectProg("F0 and FF", "F0", .hex, .byte);
    try expectProg("80 rsh 1", "40", .hex, .byte);
    try expectProg("80 lsh 1", "0", .hex, .byte);
    try expectProg("80 lsh 1", "100", .hex, .word);
    try expectProg("1 lsh F", "8000", .hex, .word);
    try expectProg("1 lsh 1F", "80000000", .hex, .dword);
    try expectProg("1 lsh 3F", "8000000000000000", .hex, .qword);
    try expectKind("1FF", .hex, .byte, error.Overflow);
    try expectKind("10000", .hex, .word, error.Overflow);
    try expectKind("100000000", .hex, .dword, error.Overflow);
    for ([_][]const u8{ "1 lsh 8", "1 rsh 8", "0 lsh 8", "1 lsh -1" }) |text| try expectKind(text, .hex, .byte, error.Domain);
    try expectKind("1 lsh 16", .hex, .word, error.Domain);
    try expectKind("1 lsh 32", .hex, .dword, error.Domain);
    try expectKind("1 lsh 64", .hex, .qword, error.Domain);
}

test "arithmetic wraps at the word, but a literal beyond the word does not" {
    try expectProg("FF+1", "0", .hex, .byte);
    try expectProg("1FF", "1FF", .hex, .word);
    try expectProg("FFFF+1", "0", .hex, .word);
    try expectProg("FFFFFFFF+1", "0", .hex, .dword);
    try expectProg("8000000000000000+1", "8000000000000001", .hex, .qword);
    try expectKind("100", .hex, .byte, error.Overflow);
    try expectKind("10000", .hex, .word, error.Overflow);
    try expectKind("100000000", .hex, .dword, error.Overflow);
    try expectKind("10000000000000000", .hex, .qword, error.Overflow);
    try expectProg("0-1", "FF", .hex, .byte);
    try expectProg("0-1", "FFFFFFFFFFFFFFFF", .hex, .qword);
    try expectProg("0-8000000000000000", "8000000000000000", .hex, .qword);
    try expectProg("80*2", "0", .hex, .byte);
    try expectProg("7F*2", "FE", .hex, .byte);
    try expectProg("2^10", "10000", .hex, .qword);
    try expectProg("2^64", "0", .hex, .qword);
    try expectProg("FF^2", "FE01", .hex, .qword);
}

test "integer division, mod and power read the word as signed" {
    try expectProg("7/2", "3", .dec, .qword);
    try expectProg("-7/2", "-3", .dec, .qword);
    try expectProg("-1/2", "0", .dec, .qword);
    try expectProg("7/2", "3", .dec, .byte);
    try expectProg("-128/2", "-64", .dec, .byte);
    try expectProg("mod(7,4)", "3", .dec, .qword);
    try expectProg("mod(-7,4)", "-3", .dec, .qword);
    try expectProg("-7 mod 4", "-3", .dec, .qword);
    try expectProg("1 mod 1", "0", .dec, .qword);
    try expectKind("1/0", .dec, .qword, error.DivisionByZero);
    try expectKind("mod(1,0)", .dec, .qword, error.DivisionByZero);
    try expectKind("2^-1", .dec, .qword, error.Domain);
    try expectKind("0^-1", .dec, .qword, error.DivisionByZero);
    try expectProg("2^3^2", "200", .hex, .qword);
    try expectProg("(2^63)", "-9223372036854775808", .dec, .qword);
    try expectProg("12*7", "84", .dec, .qword);
    try expectProg("10/2", "8", .hex, .qword);
    try expectProg("A0/3", "35", .hex, .qword);
    try expectProg("10/2", "5", .dec, .qword);
}

test "digits are checked against the base in use" {
    try expectProg("1001", "1001", .bin, .qword);
    try expectProg("11", "11", .bin, .qword);
    try expectProg("1010", "1010", .bin, .qword);
    try expectKind("9", .oct, .byte, error.NumberFormat);
    try expectKind("8", .oct, .byte, error.NumberFormat);
    try expectKind("2", .bin, .byte, error.NumberFormat);
    try expectKind("G", .hex, .byte, error.UnknownFunction);
    try expectKind("1F", .dec, .byte, error.NumberFormat);
    try expectKind("A1", .dec, .byte, error.NumberFormat);
    try expectProg("1F", "1F", .hex, .byte);
    try expectProg("a and b", "A", .hex, .qword);
    try expectProg("A AND B", "A", .hex, .qword);
    try expectProg("A OR B", "B", .hex, .qword);
    try expectKind("a", .dec, .qword, error.UnknownFunction);
    try expectKind("and 2", .dec, .qword, error.Syntax);
    try expectKind("7.", .hex, .qword, error.Syntax);
    try expectKind(".", .hex, .qword, error.Syntax);
    try expectKind("7.5", .hex, .qword, error.Syntax);
    try expectProg("F", "F", .hex, .byte);
    try expectProg("0", "0", .bin, .byte);
    try expectProg("10", "10", .bin, .qword);
}

test "display is signed in Dec and unsigned in the other bases" {
    try expectProg("127", "127", .dec, .byte);
    try expectProg("255", "-1", .dec, .byte);
    try expectProg("128", "-128", .dec, .byte);
    try expectProg("32768", "-32768", .dec, .word);
    try expectProg("65535", "-1", .dec, .word);
    try expectProg("2147483647", "2147483647", .dec, .dword);
    try expectProg("4294967295", "-1", .dec, .dword);
    try expectProg("9223372036854775808", "-9223372036854775808", .dec, .qword);
    try expectProg("18446744073709551615", "-1", .dec, .qword);
    try expectProg("0", "0", .dec, .qword);
    try expectProg("80", "80", .hex, .byte);
    try expectProg("FF", "FF", .hex, .qword);
    try expectProg("8000000000000000", "8000000000000000", .hex, .qword);
    try expectProg("377", "377", .oct, .qword);
    try expectProg("1010", "1010", .bin, .qword);
    try expectProg("-1", "1111111111111111111111111111111111111111111111111111111111111111", .bin, .qword);
    try expectProg("-1", "1777777777777777777777", .oct, .qword);
    try std.testing.expectEqualStrings("-1", evaluate("255", .dec, .byte).value.text());
    try expectProg("-1", "-1", .dec, .qword);
}

test "precedence follows the usual bitwise order" {
    try expectProg("1 + 2 and 3", "3", .hex, .byte);
    try expectProg("1 or 2 and 3", "3", .hex, .byte);
    try expectProg("1 lsh 2 and 3", "0", .hex, .byte);
    try expectProg("1 + 2 lsh 3", "18", .hex, .byte);
    try expectProg("-1 and 2", "2", .hex, .byte);
    try expectProg("not(0)", "FF", .hex, .byte);
    try expectProg("not(1)", "FE", .hex, .byte);
    try expectProg("0 nand 0", "FF", .hex, .byte);
    try expectProg("1 nand 2", "FF", .hex, .byte);
    try expectProg("1 nor 2", "FC", .hex, .byte);
    try expectProg("(1 or 2) and 3", "3", .hex, .byte);
    try expectProg("2^10 mod 5", "1", .hex, .qword);
    try expectProg("mod(2^3, 5)", "3", .hex, .qword);
    try expectProg("1 or 2 or 4", "7", .hex, .byte);
    try expectProg("6 xor 3 xor 3", "6", .hex, .byte);
    try expectProg("1 lsh 1 + 1", "4", .hex, .byte);
}

test "outcome classes in programmer mode" {
    for ([_][]const u8{ "", " ", "\t" }) |input| try std.testing.expect(evaluate(input, .hex, .qword) == .incomplete);
    for ([_][]const u8{ "5+", "5 and", "(3", "not(", "mod(7", "mod(7,", "1 lsh" }) |input| {
        const result = evaluate(input, .hex, .qword);
        try std.testing.expect(result == .diagnostic);
        try std.testing.expectEqual(error.Incomplete, result.diagnostic.kind);
        try std.testing.expect(result.diagnostic.position <= input.len);
    }
    const cases = [_]struct { input: []const u8, kind: core.Failure }{
        .{ .input = "5 junk", .kind = error.Syntax },
        .{ .input = "junk", .kind = error.UnknownFunction },
        .{ .input = "and 2", .kind = error.Syntax },
        .{ .input = "2(3)", .kind = error.Syntax },
        .{ .input = "20%", .kind = error.Syntax },
        .{ .input = "1,234", .kind = error.NumberFormat },
        .{ .input = "$2", .kind = error.NumberFormat },
        .{ .input = "sqrt(4)", .kind = error.UnknownFunction },
        .{ .input = "pi", .kind = error.UnknownFunction },
    };
    for (cases) |case| try expectKind(case.input, .hex, .qword, case.kind);
    try expectProg("1E", "1E", .hex, .qword);
    try expectProg("1e", "1E", .hex, .qword);
}

test "programmer resource limits match the other modes" {
    const too_long = @as([513]u8, @splat('1'));
    try expectKind(&too_long, .hex, .qword, error.Limit);
    const opens: [33]u8 = @splat('(');
    const closes: [33]u8 = @splat(')');
    const depth = opens ++ [_]u8{'1'} ++ closes;
    try expectKind(&depth, .hex, .qword, error.Limit);
    const pluses: [257]u8 = @splat('+');
    const chained = [_]u8{'1'} ++ pluses ++ [_]u8{'1'};
    try expectKind(&chained, .hex, .qword, error.Limit);
    var parser: Parser = .{ .input = "1 or 2", .base = .hex, .word = .qword, .operations = core.operation_limit };
    try std.testing.expectError(error.Limit, parser.run());
}

test "fuzz: programmer input never panics and values remain display-stable" {
    const alphabet = "0123456789abcdefABCDEFandornotxshlrs+-*/^(),$ \t\r\n\x00\xff";
    var random = std.Random.DefaultPrng.init(0xC0FFEE);
    var bytes: [512]u8 = undefined;
    for (0..10000) |_| {
        var rng = random.random();
        const length = rng.uintLessThan(usize, alphabet.len - 1) + 1;
        for (0..length) |i| bytes[i] = alphabet[rng.uintLessThan(usize, alphabet.len)];
        for ([_]Base{ .bin, .oct, .dec, .hex }) |base| {
            for ([_]Word{ .byte, .word, .dword, .qword }) |word| {
                const result = evaluate(bytes[0..length], base, word);
                switch (result) {
                    .value => |value| {
                        const again = evaluate(value.text(), base, word);
                        try std.testing.expect(again == .value);
                        try std.testing.expectEqualStrings(value.text(), again.value.text());
                    },
                    .incomplete, .diagnostic => {},
                }
            }
        }
    }
}
