const std = @import("std");
const core = @import("core.zig");

pub fn baseText(base: core.Base) [*:0]const u8 {
    return switch (base) {
        .bin => "BIN",
        .oct => "OCT",
        .dec => "DEC",
        .hex => "HEX",
    };
}

pub fn failureText(kind: core.Failure) []const u8 {
    return switch (kind) {
        error.Incomplete => "Finish input",
        error.Syntax => "Check syntax",
        error.UnknownFunction => "No function",
        error.UnknownUnit => "No unit",
        error.DivisionByZero => "Divide by zero",
        error.Domain => "Out of range",
        error.Overflow => "Too large",
        error.NumberFormat => "Invalid number",
        error.Limit => "Too complex",
    };
}

pub fn originalFailureText(kind: core.Failure) []const u8 {
    return switch (kind) {
        error.Incomplete => "Incomplete expression",
        error.Syntax => "Syntax error",
        error.UnknownFunction => "Unknown function",
        error.UnknownUnit => "Unknown unit",
        error.DivisionByZero => "Division by zero",
        error.Domain => "Out of range",
        error.Overflow => "Overflow",
        error.NumberFormat => "Invalid number",
        error.Limit => "Too complex",
    };
}

pub fn diagnosticText(allocator: std.mem.Allocator, d: core.Diagnostic) []const u8 {
    return std.fmt.allocPrint(allocator, "{s} (pos {d})", .{ failureText(d.kind), d.position + 1 }) catch failureText(d.kind);
}

pub fn diagnosticTooltipText(allocator: std.mem.Allocator, d: core.Diagnostic) []const u8 {
    return std.fmt.allocPrint(allocator, "{s} ({s}, pos {d})", .{ failureText(d.kind), originalFailureText(d.kind), d.position + 1 }) catch failureText(d.kind);
}

pub fn numberPart(text: []const u8) []const u8 {
    const space = std.mem.indexOfScalar(u8, text, ' ') orelse return text;
    return text[0..space];
}

test "every failure has a human-readable status message" {
    const cases = [_]struct { kind: core.Failure, text: []const u8 }{
        .{ .kind = error.Incomplete, .text = "Finish input" },
        .{ .kind = error.Syntax, .text = "Check syntax" },
        .{ .kind = error.UnknownFunction, .text = "No function" },
        .{ .kind = error.UnknownUnit, .text = "No unit" },
        .{ .kind = error.DivisionByZero, .text = "Divide by zero" },
        .{ .kind = error.Domain, .text = "Out of range" },
        .{ .kind = error.Overflow, .text = "Too large" },
        .{ .kind = error.NumberFormat, .text = "Invalid number" },
        .{ .kind = error.Limit, .text = "Too complex" },
    };
    for (cases) |case| try std.testing.expectEqualStrings(case.text, failureText(case.kind));
    try std.testing.expectEqualStrings("DEC", std.mem.span(baseText(.dec)));
}

test "short diagnostics fit the status label" {
    const alloc = std.testing.allocator;
    const kinds = [_]core.Failure{ error.Incomplete, error.Syntax, error.UnknownFunction, error.UnknownUnit, error.DivisionByZero, error.Domain, error.Overflow, error.NumberFormat, error.Limit };
    for (kinds) |kind| {
        try std.testing.expect(failureText(kind).len <= 16);
        const text = diagnosticText(alloc, .{ .kind = kind, .position = 2 });
        defer alloc.free(text);
        try std.testing.expect(std.mem.indexOfScalar(u8, text, '\n') == null);
        try std.testing.expect(text.len <= 26);
    }
    const text = diagnosticText(alloc, .{ .kind = error.DivisionByZero, .position = 2 });
    defer alloc.free(text);
    try std.testing.expectEqualStrings("Divide by zero (pos 3)", text);
    const tooltip = diagnosticTooltipText(alloc, .{ .kind = error.DivisionByZero, .position = 2 });
    defer alloc.free(tooltip);
    try std.testing.expectEqualStrings("Divide by zero (Division by zero, pos 3)", tooltip);
    try std.testing.expectEqualStrings("Syntax error", originalFailureText(error.Syntax));
    try std.testing.expectEqualStrings("Too complex", originalFailureText(error.Limit));
}

test "number output keeps only the numeric part" {
    try std.testing.expectEqualStrings("12", numberPart("12 meters"));
    try std.testing.expectEqualStrings("12", numberPart("12"));
}
