const std = @import("std");

pub const body_margin: c_int = 16;
pub const body_spacing: c_int = 14;
pub const history_panel_width: c_int = 190;
pub const history_panel_height: c_int = 240;

pub const min_window_width: c_int = 360;
pub const min_window_height: c_int = 480;
pub const titlebar_buffer: c_int = 12;

pub const min_column_width: c_int = min_window_width - 2 * body_margin;

pub fn columnWidth(measured: []const c_int) c_int {
    var widest: c_int = 0;
    for (measured) |part| widest = @max(widest, part);
    return @max(widest, min_column_width);
}

pub fn panelContribution(visible: bool, natural: c_int) c_int {
    return if (visible) body_spacing + natural else 0;
}

pub fn windowWidth(measured: []const c_int, panel_visible: bool, panel_natural: c_int) c_int {
    return columnWidth(measured) + 2 * body_margin + panelContribution(panel_visible, panel_natural);
}

pub fn leftover(window: c_int, column: c_int, panel_contribution: c_int) c_int {
    return window - (column + 2 * body_margin + panel_contribution);
}

test "the column is the widest page, not the one in view" {
    const keypad = [_]c_int{ 260, 420 };
    const units = [_]c_int{ 260, 420, 300 };
    try std.testing.expectEqual(columnWidth(&keypad), columnWidth(&units));
    try std.testing.expect(columnWidth(&[_]c_int{ 260, 300 }) < columnWidth(&units));
    try std.testing.expectEqual(@as(c_int, 420), columnWidth(&[_]c_int{ 420, 260, 300 }));
    try std.testing.expectEqual(@as(c_int, 420), columnWidth(&[_]c_int{ 300, 420, 260 }));
    try std.testing.expectEqual(@as(c_int, 420), columnWidth(&[_]c_int{ 260, 300, 420 }));
}

test "the column is never smaller than the opening size" {
    for ([_]c_int{ 0, min_column_width - 1, min_column_width, min_column_width + 1, 1000 }) |natural| {
        try std.testing.expect(columnWidth(&[_]c_int{natural}) >= min_column_width);
        try std.testing.expect(columnWidth(&[_]c_int{natural}) >= natural);
    }
}

test "the column's width does not depend on whether the panel is open" {
    for ([_]c_int{ 0, 1, min_column_width - 1, min_column_width, min_column_width + 1, 400, 1000 }) |natural| {
        const closed = windowWidth(&[_]c_int{natural}, false, history_panel_width);
        const open = windowWidth(&[_]c_int{natural}, true, history_panel_width);
        try std.testing.expectEqual(body_spacing + history_panel_width, open - closed);
        try std.testing.expectEqual(@as(c_int, 0), leftover(closed, columnWidth(&[_]c_int{natural}), 0));
        try std.testing.expectEqual(@as(c_int, 0), leftover(open, columnWidth(&[_]c_int{natural}), body_spacing + history_panel_width));
    }
}

test "the floor keeps basic mode at the size it has always had" {
    try std.testing.expectEqual(min_window_width, windowWidth(&[_]c_int{0}, false, 0));
    try std.testing.expectEqual(min_window_width, windowWidth(&[_]c_int{min_column_width}, false, 0));
    try std.testing.expectEqual(min_window_width + body_spacing + history_panel_width, windowWidth(&[_]c_int{0}, true, history_panel_width));
    try std.testing.expect(min_window_width < windowWidth(&[_]c_int{500}, false, 0));
    try std.testing.expectEqual(500 + 2 * body_margin, windowWidth(&[_]c_int{500}, false, 0));
}

test "the window is always the sum of its parts" {
    const measured = [_]c_int{ 200, 460 };
    const column = columnWidth(&measured);
    try std.testing.expectEqual(@as(c_int, 460), column);
    const Panel = struct { visible: bool, natural: c_int };
    for ([_]Panel{
        .{ .visible = false, .natural = 0 },
        .{ .visible = true, .natural = 0 },
        .{ .visible = true, .natural = history_panel_width },
        .{ .visible = true, .natural = 60 },
    }) |state| {
        const panel = panelContribution(state.visible, state.natural);
        const width = windowWidth(&measured, state.visible, state.natural);
        try std.testing.expectEqual(column + 2 * body_margin + panel, width);
        try std.testing.expectEqual(@as(c_int, 0), leftover(width, column, panel));
    }
}

test "a hidden panel takes no gap, a visible one does" {
    try std.testing.expectEqual(@as(c_int, 0), panelContribution(false, 0));
    try std.testing.expectEqual(@as(c_int, 0), panelContribution(false, history_panel_width));
    try std.testing.expectEqual(body_spacing, panelContribution(true, 0));
    try std.testing.expectEqual(body_spacing + history_panel_width, panelContribution(true, history_panel_width));
}

test "a page measured later cannot change the column once the widest is known" {
    var widest: c_int = 0;
    widest = @max(widest, 420);
    widest = @max(widest, 300);
    try std.testing.expectEqual(@as(c_int, 420), columnWidth(&[_]c_int{ widest, 260 }));
    const order_swapped = @max(@max(300, 420), 260);
    try std.testing.expectEqual(@as(c_int, 420), columnWidth(&[_]c_int{order_swapped}));
}
