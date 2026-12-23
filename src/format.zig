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
    return std.fmt.allocPrint(allocator, "{s} at position {d}", .{ failureText(d.kind), d.position + 1 }) catch failureText(d.kind);
}

pub fn numberPart(text: []const u8) []const u8 {
    const space = std.mem.indexOfScalar(u8, text, ' ') orelse return text;
    return text[0..space];
}

test "the failure strings are what the status lines show" {
    try std.testing.expectEqualStrings("Syntax error", failureText(error.Syntax));
    try std.testing.expectEqualStrings("Too complex", failureText(error.Limit));
    try std.testing.expectEqualStrings("DEC", std.mem.span(baseText(.dec)));
}

test "a diagnostic reads as the position the entry shows" {
    const alloc = std.testing.allocator;
    const text = diagnosticText(alloc, .{ .kind = error.UnknownUnit, .position = 4 });
    defer alloc.free(text);
    try std.testing.expectEqualStrings("Unknown unit at position 5", text);
    try std.testing.expectEqualStrings("12", numberPart("12 meters"));
    try std.testing.expectEqualStrings("12", numberPart("12"));
}
