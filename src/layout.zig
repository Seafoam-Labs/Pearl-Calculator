//! The window's width, computed so the calculator column is never handed leftover
//! space. A horizontal Box gives each child its natural width and gives any leftover to
//! the child that expands, so a row anchored to the right edge moves when leftover
//! appears — which is what happened when the history panel opened. Sizing the window to
//! exactly the sum of its parts means there is no leftover, so the toggles stay put.
//!
//! The column's width is dynamic: it is the widest of the parts that share the column,
//! measured rather than assumed. Measuring only the page in view made the edge move when
//! a narrower page replaced a wider one, so the column is held to the widest page it has
//! seen, which is the same width on every page.
//!
//! `main.zig` measures the parts and passes them here; what this module guarantees is
//! that the width is exactly those parts, and that it does not depend on whether the
//! panel is open. Being pure arithmetic, the invariant can be checked without a display.

const std = @import("std");

pub const body_margin: c_int = 16;
pub const body_spacing: c_int = 14;
pub const history_panel_width: c_int = 190;

/// The window's floor, kept from before so basic mode keeps the size it has always had.
pub const min_window_width: c_int = 360;

/// The column's floor: the window's floor less the two body margins, so holding the
/// column to it is the same as holding a closed window to `min_window_width`. A page
/// that needs more than this is never cut back, so this only catches the case where
/// every part measures narrower than the opening size.
pub const min_column_width: c_int = min_window_width - 2 * body_margin;

/// The column's width is the widest part that shares it — the options row and whichever
/// page is in view, and any page it has measured before. Holding it to the widest page
/// rather than the visible one is what keeps the right edge in one place as pages are
/// swapped, since a page narrower than the column cannot make it shrink.
pub fn columnWidth(measured: []const c_int) c_int {
    var widest: c_int = 0;
    for (measured) |part| widest = @max(widest, part);
    return @max(widest, min_column_width);
}

/// What the history side contributes to the window's width. A hidden host contributes
/// nothing, including its gap, because a Box puts spacing only between visible children.
/// A visible host measuring zero still takes its gap — that is the panel closed with its
/// toggle showing, which is the state the toggles moved through before.
pub fn panelContribution(visible: bool, natural: c_int) c_int {
    return if (visible) body_spacing + natural else 0;
}

/// The window's width is the margins, the column and the panel, and nothing else. If a
/// measured width ever exceeds this, the difference is leftover space an expanding child
/// would absorb, and the toggles would move.
pub fn windowWidth(measured: []const c_int, panel_visible: bool, panel_natural: c_int) c_int {
    return columnWidth(measured) + 2 * body_margin + panelContribution(panel_visible, panel_natural);
}

/// The leftover a Box would hand to an expanding child for a given window width. Zero
/// means nothing can move a right-aligned row.
pub fn leftover(window: c_int, column: c_int, panel_contribution: c_int) c_int {
    return window - (column + 2 * body_margin + panel_contribution);
}

test "the column is the widest page, not the one in view" {
    // The same set of pages measured from either page gives the same column, so swapping
    // pages cannot move the right edge. A page narrower than the column never makes it
    // shrink, which is the whole point of holding it to the widest part seen.
    const keypad = [_]c_int{ 260, 420 }; // options row, keypad page
    const units = [_]c_int{ 260, 420, 300 }; // the units page measured as well
    try std.testing.expectEqual(columnWidth(&keypad), columnWidth(&units));
    // Measuring only the visible page would have moved the edge, so the two are not the
    // same value; that difference is the bug this test is holding shut.
    try std.testing.expect(columnWidth(&[_]c_int{ 260, 300 }) < columnWidth(&units));
    // The widest part always wins, in any order.
    try std.testing.expectEqual(@as(c_int, 420), columnWidth(&[_]c_int{ 420, 260, 300 }));
    try std.testing.expectEqual(@as(c_int, 420), columnWidth(&[_]c_int{ 300, 420, 260 }));
    try std.testing.expectEqual(@as(c_int, 420), columnWidth(&[_]c_int{ 260, 300, 420 }));
}

test "the column is never smaller than the opening size" {
    // A page that needs more than the floor is never cut back, so the dynamic width only
    // ever grows past the floor rather than trading the floor for a narrow page.
    for ([_]c_int{ 0, min_column_width - 1, min_column_width, min_column_width + 1, 1000 }) |natural| {
        try std.testing.expect(columnWidth(&[_]c_int{natural}) >= min_column_width);
        try std.testing.expect(columnWidth(&[_]c_int{natural}) >= natural);
    }
}

test "the column's width does not depend on whether the panel is open" {
    for ([_]c_int{ 0, 1, min_column_width - 1, min_column_width, min_column_width + 1, 400, 1000 }) |natural| {
        const closed = windowWidth(&[_]c_int{natural}, false, history_panel_width);
        const open = windowWidth(&[_]c_int{natural}, true, history_panel_width);
        // The difference between the two states is exactly the panel and its gap, so the
        // window grows by the panel rather than by rounding.
        try std.testing.expectEqual(body_spacing + history_panel_width, open - closed);
        // Each state is the sum of its parts, so nothing is left for the expanding column
        // to absorb.
        try std.testing.expectEqual(@as(c_int, 0), leftover(closed, columnWidth(&[_]c_int{natural}), 0));
        try std.testing.expectEqual(@as(c_int, 0), leftover(open, columnWidth(&[_]c_int{natural}), body_spacing + history_panel_width));
    }
}

test "the floor keeps basic mode at the size it has always had" {
    try std.testing.expectEqual(min_window_width, windowWidth(&[_]c_int{0}, false, 0));
    try std.testing.expectEqual(min_window_width, windowWidth(&[_]c_int{min_column_width}, false, 0));
    try std.testing.expectEqual(min_window_width + body_spacing + history_panel_width, windowWidth(&[_]c_int{0}, true, history_panel_width));
    // At and above the floor, the window follows what is visible rather than the floor,
    // so the row is filled by its own natural width.
    try std.testing.expect(min_window_width < windowWidth(&[_]c_int{500}, false, 0));
    try std.testing.expectEqual(500 + 2 * body_margin, windowWidth(&[_]c_int{500}, false, 0));
}

test "the window is always the sum of its parts" {
    const measured = [_]c_int{ 200, 460 };
    const column = columnWidth(&measured);
    // The column is the widest of the parts, not one of them in isolation.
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
        // No rounding, no leftover: the window is the margins, the column and the
        // panel, so an expanding child has nothing to move a right-aligned row into.
        try std.testing.expectEqual(column + 2 * body_margin + panel, width);
        try std.testing.expectEqual(@as(c_int, 0), leftover(width, column, panel));
    }
}

test "a hidden panel takes no gap, a visible one does" {
    try std.testing.expectEqual(@as(c_int, 0), panelContribution(false, 0));
    try std.testing.expectEqual(@as(c_int, 0), panelContribution(false, history_panel_width));
    // The state the toggles used to move through: a visible host whose panel is closed
    // measures zero but still takes its gap.
    try std.testing.expectEqual(body_spacing, panelContribution(true, 0));
    try std.testing.expectEqual(body_spacing + history_panel_width, panelContribution(true, history_panel_width));
}

test "a page measured later cannot change the column once the widest is known" {
    // Recording the widest part seen is what makes the width stable across a page swap:
    // the units page measuring narrower than the keypad does not pull the edge in.
    var widest: c_int = 0;
    widest = @max(widest, 420); // keypad measured first
    widest = @max(widest, 300); // units measured second, narrower
    try std.testing.expectEqual(@as(c_int, 420), columnWidth(&[_]c_int{ widest, 260 }));
    const order_swapped = @max(@max(300, 420), 260);
    try std.testing.expectEqual(@as(c_int, 420), columnWidth(&[_]c_int{order_swapped}));
}
