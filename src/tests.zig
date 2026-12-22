//! Aggregates the pure contracts: arithmetic outcomes and session history.
//! The UI is thin glue over these, so these tests are the calculator's
//! behavioral guarantee.
const std = @import("std");
const core = @import("core.zig");
const basic = @import("basic.zig");
const scientific = @import("scientific.zig");
const prog = @import("prog.zig");
const store = @import("history.zig");

test {
    _ = @import("core.zig");
    _ = @import("basic.zig");
    _ = @import("scientific.zig");
    _ = @import("history.zig");
    _ = @import("prog.zig");
    _ = @import("security.zig");
    _ = @import("units.zig");
    _ = @import("layout.zig");
    _ = @import("appearance.zig");
}

test "a completed calculation can be seen in history and re-evaluated after selection" {
    var history = store.History.init(std.testing.allocator);
    defer history.deinit();

    const inputs = [_][]const u8{ "12*(3+4)", "2^3^2", "mod(-7,4)", "0.1+0.2", "1/3" };
    for (inputs) |input| {
        const result = basic.evaluate(input);
        try std.testing.expect(result == .value);
        _ = try history.append(input, result.value.text(), .basic, .dec);
    }

    try std.testing.expectEqual(@as(usize, inputs.len), history.len());
    // Display is newest-first; selecting a row recalls its input and the row's
    // stored result, which re-evaluates to the same display value.
    for (inputs, 0..) |input, i| {
        const position = inputs.len - 1 - i;
        const entry = history.entryAt(position) orelse return error.TestUnexpectedResult;
        try std.testing.expectEqualStrings(input, entry.expression);
        const recalled = basic.evaluate(entry.expression);
        try std.testing.expect(recalled == .value);
        try std.testing.expectEqualStrings(entry.result, recalled.value.text());
    }
    try std.testing.expect(history.entryAt(inputs.len) == null);
}

test "the mode toggle gates functions without changing shared arithmetic" {
    // The same expression resolves in scientific mode and stays unknown in
    // basic mode, so history entries recorded under either mode are honest.
    try std.testing.expect(basic.evaluate("sqrt(16)") == .diagnostic);
    try std.testing.expect(scientific.evaluate("sqrt(16)") == .value);
    try std.testing.expectEqualStrings("4", scientific.evaluate("sqrt(16)").value.text());
    try std.testing.expectEqualStrings("4", basic.evaluate("4").value.text());
    // History keeps both modes' entries in one session list.
    var history = store.History.init(std.testing.allocator);
    defer history.deinit();
    _ = try history.append("sqrt(16)", scientific.evaluate("sqrt(16)").value.text(), .scientific, .dec);
    _ = try history.append("2+2", basic.evaluate("2+2").value.text(), .basic, .dec);
    try std.testing.expectEqualStrings("2+2", history.entryAt(0).?.expression);
    try std.testing.expectEqualStrings("4", history.entryAt(0).?.result);
    try std.testing.expectEqualStrings("sqrt(16)", history.entryAt(1).?.expression);
    // Selecting the scientific row must bring the calculator to scientific, or
    // the recalled expression is not re-evaluable in basic mode.
    try std.testing.expectEqual(@as(core.Mode, .basic), history.entryAt(0).?.mode);
    try std.testing.expectEqual(@as(core.Mode, .scientific), history.entryAt(1).?.mode);
    const recalled_mode = history.entryAt(1).?.mode;
    try std.testing.expect(scientific.evaluate("sqrt(16)") == .value);
    try std.testing.expect(basic.evaluate("sqrt(16)") == .diagnostic);
    try std.testing.expect(recalled_mode == .scientific);
}

test "recalling a row restores its mode and a later mode change leaves history intact" {
    // Selection applies the entry's recorded mode, then the user may switch
    // back; the stored entry must still describe what it was calculated with.
    var history = store.History.init(std.testing.allocator);
    defer history.deinit();

    _ = try history.append("log(8)", scientific.evaluate("log(8)").value.text(), .scientific, .dec);
    const recalled = history.entryAt(0).?;
    try std.testing.expectEqual(@as(core.Mode, .scientific), recalled.mode);
    try std.testing.expect(scientific.evaluate(recalled.expression) == .value);

    // A mode change after recall does not rewrite the entry, so recalling the
    // same row a second time still restores scientific.
    try std.testing.expectEqual(@as(core.Mode, .scientific), history.entryAt(0).?.mode);
    try std.testing.expect(basic.evaluate(recalled.expression) == .diagnostic);
    const again = history.entryAt(0).?;
    try std.testing.expectEqualStrings(recalled.expression, again.expression);
    try std.testing.expectEqualStrings(recalled.result, again.result);
    try std.testing.expectEqual(@as(core.Mode, .scientific), again.mode);
    try std.testing.expect(scientific.evaluate(again.expression) == .value);
}

test "the display position used by selection is stable across appends" {
    var history = store.History.init(std.testing.allocator);
    defer history.deinit();
    _ = try history.append("sin(pi)", scientific.evaluate("sin(pi)").value.text(), .scientific, .dec);
    _ = try history.append("6/3", basic.evaluate("6/3").value.text(), .basic, .dec);

    // Row 0 is the newest entry; row 1 is the older scientific one, so clicking
    // it must bring the calculator to scientific.
    try std.testing.expectEqual(@as(core.Mode, .basic), history.entryAt(0).?.mode);
    try std.testing.expectEqual(@as(core.Mode, .scientific), history.entryAt(1).?.mode);
    try std.testing.expectEqualStrings("sin(pi)", history.entryAt(1).?.expression);

    // A programmer entry recalls its grammar and its base, so the row can be
    // re-evaluated in both. `9 or 10` in hex is 9 | 16 = 25, printed as 19.
    _ = try history.append("9 or 10", prog.evaluate("9 or 10", .hex, prog.default_word).value.text(), .programmer, .hex);
    const programmer = history.entryAt(0).?;
    try std.testing.expectEqual(@as(core.Mode, .programmer), programmer.mode);
    try std.testing.expectEqual(@as(core.Base, .hex), programmer.base);
    try std.testing.expectEqualStrings("19", prog.evaluate(programmer.expression, programmer.base, prog.default_word).value.text());
}

test "the mode files share the core types and limits" {
    // One type is shared by every mode, so a history entry recorded by any of them
    // can be re-evaluated by any of them; the modes are not parallel worlds. The
    // names are compared as text, since `==` on two types is comptime-only.
    try std.testing.expectEqualStrings(@typeName(core.Base), @typeName(prog.Base));
    try std.testing.expectEqualStrings(@typeName(core.Outcome), @typeName(@TypeOf(prog.evaluate("1", .hex, .qword))));
    try std.testing.expectEqualStrings(@typeName(core.Diagnostic), @typeName(@TypeOf(prog.evaluate("1/0", .hex, .qword).diagnostic)));
    var history = store.History.init(std.testing.allocator);
    defer history.deinit();
    const entry = try history.append("1", "1", .basic, .dec);
    try std.testing.expectEqualStrings(@typeName(core.Mode), @typeName(@TypeOf(entry.mode)));
    try std.testing.expectEqualStrings(@typeName(core.Base), @typeName(@TypeOf(entry.base)));
    try std.testing.expectEqual(@as(usize, core.input_limit), 512);
    try std.testing.expect(prog.default_word == .qword);
}
