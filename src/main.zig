//! Devario Calculator: basic Windows-style arithmetic with a keypad and direct
//! expression entry, plus a memory-only session history. This file is thin UI
//! glue; each grammar lives in its own mode file over the shared core (`core.zig`)
//! and the session record lives in `history.zig`, so the keypad and typing share
//! one behavior.
const std = @import("std");
const gtk = @import("gtk4");
const gdk = @import("gdk4");
const gio = @import("gio2");
const gobject = @import("gobject2");
const pearl = @import("libpearl");
const core = @import("core.zig");
const basic = @import("basic.zig");
const scientific = @import("scientific.zig");
const prog = @import("prog.zig");
const units = @import("units.zig");
const history = @import("history.zig");
const layout = @import("layout.zig");
const appearance = @import("appearance.zig");
const w = pearl.widgets;

const a = std.heap.c_allocator;

const Action = enum { append, equals, clear_entry, clear_all, backspace, clear_history };
const Key = struct { app: *App, action: Action, token: [:0]const u8 = "" };

/// A digit key and the character it stands for, so `App.applyBase` can grey it
/// when the base in use does not have that digit.
const DigitKey = struct { button: *gtk.Button, c: u8 };

// Opening size and the room left for the titlebar when GTK draws the
// decoration. The window is never resizable: `App.fitWindow` sizes it to the
// keypad that is visible, so no key needs a scrollbar. The width comes from
// `layout.zig`, which is where the sum-of-parts rule is tested, so the numbers
// the tests check are the numbers the window uses.
const min_window_width: c_int = layout.min_window_width;
const min_window_height: c_int = 480;
const titlebar_buffer: c_int = 12;
const body_margin: c_int = layout.body_margin;
const body_spacing: c_int = layout.body_spacing;

// History is a side panel that expands out of the right edge, so the calculator
// is never replaced by a page. The toggle is a clock glyph; the panel is capped
// so a long session scrolls inside it rather than stretching the window.
const history_panel_width: c_int = layout.history_panel_width;
const history_panel_height: c_int = 240;
const history_icon_symbol = "preferences-system-time-symbolic";

// Units mode is reached by a toggle beside the history toggle rather than a dropdown
// entry, as the user asked. Its glyph is the flip, since a conversion is one reading
// turned into another; Adwaita has no ruler or measure symbolic.
const units_icon_symbol = "object-flip-horizontal-symbolic";

/// The entry is the calculator's display, so it gets a larger face than the rest
/// of the interface. Only a CSS rule can do this in GTK4, and libpearl's component
/// provider sits at USER+1, so this one must be above it to apply; only size is
/// set here, and the colors come from the palette, so the styling still follows the
/// user's theme.
const entry_css = "entry.pearl-display { font-size: 1.4em; min-height: 42px; padding: 0 12px; }\n";
const entry_width_chars: c_int = 26;

// The units page has two displays side by side, so each takes half the width rather
// than the full width the calculator's single display can use.
const units_entry_width_chars: c_int = 13;

// The swap between the two unit selectors. Adwaita has no symbolic for a conversion
// swap that follows the user's theme, so this uses a glyph, as the keypad does for
// `⌫`.
const swap_glyph = "\u{21c4}";

const App = struct {
    app: *gtk.Application,
    /// The window's dark preference. Pearl's committed appearance is the authority on a
    /// Pearl session, so it is read at startup; the GTK preference is the fallback, and
    /// Pearl's claim still wins if the GTK setting changes while running.
    committed: ?appearance.Variant = null,
    variant: appearance.Variant = .dark,
    style: *pearl.Style,
    window: ?(*gtk.Window) = null,
    history_panel: ?(*gtk.Widget) = null,
    calc_card: ?(*gtk.Widget) = null,
    units_card: ?(*gtk.Widget) = null,
    entry: *gtk.Entry,
    units_entry: ?(*gtk.Entry) = null,
    units_output: ?(*gtk.Entry) = null,
    units_status: ?(*gtk.Label) = null,
    status: *gtk.Label,
    empty: *gtk.Label,
    list: *gtk.ListBox,
    records: history.History,
    mode: core.Mode = .basic,
    base: core.Base = .hex,
    dropdown: *gtk.DropDown = undefined,
    basic_grid: ?(*gtk.Grid) = null,
    sci_grid: ?(*gtk.Grid) = null,
    prog_grid: ?(*gtk.Grid) = null,
    /// Every single-character digit key, so `applyBase` can grey the ones the
    /// base in use does not have.
    digit_keys: std.ArrayListUnmanaged(DigitKey) = .empty,
    /// The base selector, shown only in programmer mode.
    base_dropdown: ?(*gtk.DropDown) = null,
    /// Units is reached by its toggle rather than a dropdown entry, so its state
    /// lives here: the category and the pair a quantity is read in. A unit typed in
    /// the entry overrides the pair, so what history records is the pair that
    /// actually produced the result rather than the one the selectors happened to be
    /// on.
    category: units.Category = .length,
    from_unit: usize = 0,
    to_unit: usize = 0,
    /// The mode the calculator was on before units was toggled, so untoggling
    /// returns to it.
    last_mode: core.Mode = .basic,
    units_toggle: ?(*gtk.ToggleButton) = null,
    /// The history toggle and whether the panel is open, so the units page can hide
    /// the toggle (nothing on that page is recorded) and bring the panel back when a
    /// mode that does record is in view.
    history_toggle: ?(*gtk.ToggleButton) = null,
    history_open: bool = false,
    /// The clamp host holding the panel. Hiding it rather than the panel alone keeps
    /// the panel's contents unreachable on the units page, and its measure reports
    /// nothing when it is hidden, so the window refits without it.
    history_host: ?(*gtk.Widget) = null,
    /// The calculator column, so `fitWindow` can measure the part the toggles are
    /// anchored to rather than the whole window.
    calculator_column: ?(*gtk.Widget) = null,
    /// The options row, so `fitWindow` can record how wide it is.
    options_row: ?(*gtk.Widget) = null,
    /// The widest the options row and each page have measured. Recording the maximum
    /// rather than the part in view is what keeps the right edge in one place across a
    /// page swap: a page narrower than the column cannot pull it in, and the column's
    /// floor is set to this same maximum so the allocation and the measurement agree.
    options_width: c_int = 0,
    calc_page_width: c_int = 0,
    units_page_width: c_int = 0,
    /// The unit lists are `gtk.StringList`s rather than the fixed arrays the other
    /// dropdowns use, because their contents change with the category.
    unit_cat: ?(*gtk.DropDown) = null,
    unit_from: ?(*gtk.DropDown) = null,
    unit_to: ?(*gtk.DropDown) = null,
    unit_cat_list: ?(*gtk.StringList) = null,
    unit_from_list: ?(*gtk.StringList) = null,
    unit_to_list: ?(*gtk.StringList) = null,
    /// Set while a selector is moved to match app state, so the notify it emits
    /// does not echo back into the handlers.
    syncing: bool = false,
    /// Strings for labels built during this rebuild; reset when history is
    /// cleared, so the window does not grow across the session.
    arena: std.heap.ArenaAllocator = .init(a),

    fn z(self: *App, text: []const u8) [:0]const u8 {
        return self.arena.allocator().dupeSentinel(u8, text, 0) catch "";
    }

    fn setText(self: *App, label: *gtk.Label, text: []const u8) void {
        label.setText(self.z(text));
    }

    fn setStatus(self: *App, text: []const u8) void {
        self.setText(self.status, text);
    }

    /// The units page has its own status line, so a units reading never writes into
    /// the calculator's, which would leave a units message showing when the calculator
    /// page is back on screen.
    fn setUnitsStatus(self: *App, text: []const u8) void {
        const label = self.units_status orelse return;
        self.setText(label, text);
    }

    /// Shows a converted number in the result display. No unit is appended, because
    /// the selector under it already names the unit.
    fn showUnitsValue(self: *App, number: []const u8) void {
        const display = self.units_output orelse return;
        display.as(gtk.Editable).setText(self.z(number));
    }

    /// Re-reads the quantity and shows it. The units page is not part of history: a
    /// conversion is live, and a keystroke is not a completed calculation, so nothing
    /// here is ever recorded.
    fn refreshUnits(self: *App) void {
        const entry = self.units_entry orelse return;
        const query = std.mem.span(entry.as(gtk.Editable).getText());
        const resolved = units.evaluate(query, self.category, self.from_unit, self.to_unit);
        switch (resolved.outcome) {
            .incomplete => {
                self.showUnitsValue("");
                self.setUnitsStatus("");
            },
            .diagnostic => |d| self.setUnitsStatus(diagnosticText(d)),
            .value => |value| {
                // A unit typed in the entry overrides the selector it stands for, so the
                // selectors move to the pair that actually produced the reading.
                self.syncUnitSelectors(resolved.category, resolved.from, resolved.to);
                self.showUnitsValue(numberPart(value.text()));
                self.setUnitsStatus("");
            },
        }
    }

    /// Keys append, so the keypad and typing share the same buffer and the same
    /// evaluate path.
    fn appendToken(self: *App, token: []const u8) void {
        const text = std.mem.span(self.entry.as(gtk.Editable).getText());
        if (token.len > core.input_limit - text.len) return;
        const next = std.fmt.allocPrintSentinel(a, "{s}{s}", .{ text, token }, 0) catch return;
        defer a.free(next);
        self.entry.as(gtk.Editable).setText(next);
    }

    fn backspace(self: *App) void {
        const text = std.mem.span(self.entry.as(gtk.Editable).getText());
        if (text.len == 0) return;
        const next = a.dupeSentinel(u8, text[0 .. text.len - 1], 0) catch return;
        defer a.free(next);
        self.entry.as(gtk.Editable).setText(next);
    }

    fn setEntryText(self: *App, text: []const u8) void {
        const sentinel = self.z(text);
        self.entry.as(gtk.Editable).setText(sentinel);
    }

    /// One completed calculation. For the expression modes, the result replaces the
    /// entry, as a physical calculator display does, and is recorded. The units page is
    /// not recorded at all, so enter there only re-reads the quantity.
    /// Each mode has its own grammar file, so the dispatch is one switch.
    fn complete(self: *App) void {
        if (self.mode == .units) {
            self.refreshUnits();
            return;
        }
        const query = std.mem.span(self.entry.as(gtk.Editable).getText());
        const outcome = switch (self.mode) {
            .basic => basic.evaluate(query),
            .scientific => scientific.evaluate(query),
            .programmer => prog.evaluate(query, self.base, prog.default_word),
            // Units has no expression grammar, so it is handled above and cannot
            // reach this switch.
            .units => unreachable,
        };
        switch (outcome) {
            .incomplete => self.setStatus(""),
            .diagnostic => |d| {
                var buf: [128]u8 = undefined;
                const msg = std.fmt.bufPrint(&buf, "{s} at position {d}", .{ failureText(d.kind), d.position + 1 }) catch failureText(d.kind);
                self.setStatus(msg);
            },
            .value => |value| {
                const shown = value.text();
                // Re-pressing equals on an unchanged result must not add a
                // duplicate history entry.
                const last = if (self.records.len() > 0) self.records.view()[self.records.len() - 1] else null;
                if (last == null or !std.mem.eql(u8, query, last.?.result)) {
                    const record = self.records.append(query, shown, self.mode, if (self.mode == .programmer) self.base else .dec);
                    const entry = record catch {
                        self.setStatus("The history is full and this entry could not be stored.");
                        return;
                    };
                    self.addRow(entry);
                    self.empty.as(gtk.Widget).setVisible(0);
                }
                self.setEntryText(shown);
                self.setStatus("");
            },
        }
    }

    fn addRow(self: *App, record: history.Entry) void {
        const row = gtk.ListBoxRow.new();
        const box = w.column(4);
        // Labels are not selectable: selectable text captures the click, so the
        // row never activates on repeat clicks. The row itself is the target.
        const expression = w.label(self.z(record.expression), null);
        box.append(expression.as(gtk.Widget));
        const result = w.label(self.z(record.result), "pearl-secondary");
        box.append(result.as(gtk.Widget));
        // Programmer rows show the numeral system they were read in, since the same
        // digits mean different values in different bases.
        if (record.mode == .programmer) box.append(w.label(baseText(record.base), "pearl-secondary").as(gtk.Widget));
        row.setChild(box.as(gtk.Widget));
        // Newest first, matching history's display order.
        self.list.insert(row.as(gtk.Widget), 0);
    }

    fn clearHistory(self: *App) void {
        self.records.clear();
        while (self.list.as(gtk.Widget).getFirstChild()) |child| self.list.remove(child);
        _ = self.arena.reset(.retain_capacity);
        self.setStatus("");
        self.empty.as(gtk.Widget).setVisible(1);
    }

    fn activate(_: *gio.Application, self: *App) callconv(.c) void {
        const window = gtk.ApplicationWindow.new(self.app).as(gtk.Window);
        self.window = window;
        window.setTitle("Calculator");
        window.setDefaultSize(min_window_width, min_window_height);
        window.setResizable(0);
        self.committed = App.readCommitted();
        self.variant = appearance.resolve(self.committed, appearance.variantFromGtk(prefersDark()));
        self.applyVariant();
        watchSettings(self);

        const body = w.column(body_spacing);
        body.as(gtk.Widget).setHexpand(1);
        body.as(gtk.Widget).setMarginTop(body_margin);
        body.as(gtk.Widget).setMarginBottom(body_margin);
        body.as(gtk.Widget).setMarginStart(body_margin);
        body.as(gtk.Widget).setMarginEnd(body_margin);

        const side_by_side = w.row(body_spacing);
        side_by_side.as(gtk.Widget).setVexpand(1);

        // The calculator column: options row over the page in view. It is the part of
        // the window the toggles are anchored to, so they stay in place when the
        // history panel takes its own space beside it. The history panel is the other
        // child of `side_by_side`, so a row that filled the whole window would move
        // the toggles right every time the panel opened.
        const calculator_column = w.column(body_spacing);
        calculator_column.as(gtk.Widget).setHexpand(1);
        calculator_column.as(gtk.Widget).setVexpand(1);
        // The floor has to be enforced on the widget, not just in the arithmetic:
        // a Box allocates each child its natural width, so a floor that only exists in
        // `fitWindow` becomes leftover space handed to the expanding child, which is the
        // same drift as before. This host reports the floor as its natural width, so the
        // window is the sum of the parts and nothing is left to absorb.
        const floored = minColumnWidth(layout.min_column_width, calculator_column.as(gtk.Widget));
        self.calculator_column = floored;
        side_by_side.append(floored);

        // The options row sits at the top of the window rather than inside the
        // calculator card, so the mode selector and both toggles stay reachable while
        // the units page is showing; a page that replaces the calculator would hide
        // them behind its own content.
        const options = w.row(body_spacing);
        options.as(gtk.Widget).setHalign(.fill);
        // GTK reads this array of C strings until a null element, so it must be
        // null-terminated.
        const names = [_:null]?[*:0]const u8{ "Basic", "Scientific", "Programmer" };
        const dropdown = gtk.DropDown.newFromStrings(@ptrCast(&names));
        w.name(dropdown.as(gtk.Widget), "Mode");
        dropdown.as(gtk.Widget).setHexpand(0);
        dropdown.as(gtk.Widget).setHalign(.start);
        self.dropdown = dropdown;
        _ = gobject.Object.signals.notify.connect(dropdown.as(gobject.Object), *App, modeChanged, self, .{ .detail = "selected" });
        options.append(dropdown.as(gtk.Widget));

        // The numeral system is only a choice in programmer mode, so the selector
        // is hidden in the other two. It sits beside the mode selector and takes
        // only its natural width, so the row stays narrow.
        const base_names = [_:null]?[*:0]const u8{ "HEX", "DEC", "OCT", "BIN" };
        const base_dropdown = gtk.DropDown.newFromStrings(@ptrCast(&base_names));
        w.name(base_dropdown.as(gtk.Widget), "Base");
        base_dropdown.as(gtk.Widget).setHexpand(0);
        base_dropdown.as(gtk.Widget).setHalign(.start);
        base_dropdown.as(gtk.Widget).setVisible(0);
        self.base_dropdown = base_dropdown;
        _ = gobject.Object.signals.notify.connect(base_dropdown.as(gobject.Object), *App, baseChanged, self, .{ .detail = "selected" });
        options.append(base_dropdown.as(gtk.Widget));

        // Units is reached from here rather than from the mode dropdown, so its
        // toggle is always visible: it is the only way to reach the mode, unlike the
        // base selector, which is a choice inside one mode. Its cell takes the
        // leftover space, so this toggle and the history toggle read as one pair
        // grouped at the right edge rather than split across the row.
        const units_toggle = w.pill("", false);
        units_toggle.as(gtk.Button).setChild(w.icon(units_icon_symbol).as(gtk.Widget));
        units_toggle.as(gtk.Widget).setTooltipText("Units");
        w.name(units_toggle.as(gtk.Widget), "Units");
        self.units_toggle = units_toggle;
        // A Box allocates each child its natural width, so halign alone cannot move a
        // pill: the cell must expand, and the pill renders at its natural size inside
        // it. Aligning here puts the pill at the end of the cell, next to history.
        units_toggle.as(gtk.Widget).setHexpand(1);
        units_toggle.as(gtk.Widget).setHalign(.end);
        _ = gtk.ToggleButton.signals.toggled.connect(units_toggle, *App, unitsToggled, self, .{});
        options.append(units_toggle.as(gtk.Widget));

        // The clock toggle expands the history panel out of the side; the
        // calculator stays in view, so there is no heading and no page to switch.
        const toggle = w.pill("", false);
        toggle.as(gtk.Button).setChild(w.icon(history_icon_symbol).as(gtk.Widget));
        toggle.as(gtk.Widget).setTooltipText("History");
        w.name(toggle.as(gtk.Widget), "History");
        // History is the last item in the row, so it is flush with the right edge.
        // Its natural width is kept so the two pills sit adjacent rather than spread
        // apart.
        toggle.as(gtk.Widget).setHalign(.end);
        self.history_toggle = toggle;
        _ = gtk.ToggleButton.signals.toggled.connect(toggle, *App, historyToggled, self, .{});
        options.append(toggle.as(gtk.Widget));
        self.options_row = options.as(gtk.Widget);
        calculator_column.append(options.as(gtk.Widget));

        // The two pages: the calculator card and the units card. Only one is visible
        // at a time, and both are in the tree, so switching never moves widgets.
        const pages = w.column(10);
        pages.as(gtk.Widget).setHexpand(1);
        pages.as(gtk.Widget).setVexpand(1);

        // Entry, result, status, keypad.
        const card = w.card();
        const entry = gtk.Entry.new();
        entry.setMaxLength(core.input_limit);
        entry.as(gtk.Editable).setWidthChars(entry_width_chars);
        entry.as(gtk.Widget).addCssClass("pearl-display");
        w.name(entry.as(gtk.Widget), "Expression");
        _ = gtk.Entry.signals.activate.connect(entry, *App, entered, self, .{});
        card.append(entry.as(gtk.Widget));
        self.entry = entry;
        self.status = w.label("", "pearl-secondary");
        card.append(self.status.as(gtk.Widget));
        card.as(gtk.Widget).setValign(.fill);
        card.as(gtk.Widget).setVexpand(1);
        self.calc_card = card.as(gtk.Widget);
        const keypad = w.column(6);
        keypad.as(gtk.Widget).setVexpand(1);
        self.basic_grid = keypadGrid(self, &basic_keypad);
        self.sci_grid = keypadGrid(self, &sci_keypad);
        self.prog_grid = keypadGrid(self, &prog_keypad);
        // Functions above the digit block, as a scientific keypad arranges them,
        // so the standard digit and operator block stays in the same place in both
        // modes. In basic mode the function block is hidden and the keypad is the
        // standard block alone.
        keypad.append(self.prog_grid.?.as(gtk.Widget));
        keypad.append(self.sci_grid.?.as(gtk.Widget));
        keypad.append(self.basic_grid.?.as(gtk.Widget));
        card.append(keypad.as(gtk.Widget));
        pages.append(card.as(gtk.Widget));

        // The units page, as the user asked for it: a category dropdown at the top,
        // the quantity on the left with the unit it is read in, a swap in the middle
        // that trades the two readings, and the result on the right with its unit.
        // The result entry carries no notation, because the selector beside it
        // already names the unit. It is display-only, so a result can never be typed
        // back into it as an input.
        const units_card = w.card();
        units_card.as(gtk.Widget).setValign(.fill);
        units_card.as(gtk.Widget).setVexpand(1);
        // The category list never changes, so its dropdown can be built from a fixed
        // array. The unit lists change with the category, so those need models that
        // can be replaced. All three are narrow, so the page stays small.
        const cat_names = [_:null]?[*:0]const u8{
            units.name(.length), units.name(.area),        units.name(.volume), units.name(.mass),
            units.name(.speed),  units.name(.temperature), units.name(.time),   units.name(.data),
            units.name(.angle),  units.name(.pressure),    units.name(.energy), units.name(.power),
        };
        const cat_dropdown = gtk.DropDown.newFromStrings(@ptrCast(&cat_names));
        w.name(cat_dropdown.as(gtk.Widget), "Category");
        cat_dropdown.as(gtk.Widget).setHexpand(0);
        cat_dropdown.as(gtk.Widget).setHalign(.start);
        self.unit_cat = cat_dropdown;
        _ = gobject.Object.signals.notify.connect(cat_dropdown.as(gobject.Object), *App, unitCatChanged, self, .{ .detail = "selected" });
        units_card.append(cat_dropdown.as(gtk.Widget));

        const from_list = gtk.StringList.new(null);
        const to_list = gtk.StringList.new(null);
        self.unit_from_list = from_list;
        self.unit_to_list = to_list;
        const from_dropdown = gtk.DropDown.new(from_list.as(gio.ListModel), null);
        const to_dropdown = gtk.DropDown.new(to_list.as(gio.ListModel), null);
        w.name(from_dropdown.as(gtk.Widget), "From unit");
        w.name(to_dropdown.as(gtk.Widget), "To unit");
        from_dropdown.as(gtk.Widget).setHexpand(0);
        from_dropdown.as(gtk.Widget).setHalign(.start);
        to_dropdown.as(gtk.Widget).setHexpand(0);
        to_dropdown.as(gtk.Widget).setHalign(.start);
        self.unit_from = from_dropdown;
        self.unit_to = to_dropdown;
        _ = gobject.Object.signals.notify.connect(from_dropdown.as(gobject.Object), *App, unitPairChanged, self, .{ .detail = "selected" });
        _ = gobject.Object.signals.notify.connect(to_dropdown.as(gobject.Object), *App, unitPairChanged, self, .{ .detail = "selected" });

        const conversion = w.row(10);
        const left = w.column(6);
        left.as(gtk.Widget).setHexpand(1);
        const units_entry = gtk.Entry.new();
        units_entry.setMaxLength(core.input_limit);
        units_entry.as(gtk.Editable).setWidthChars(units_entry_width_chars);
        units_entry.as(gtk.Widget).addCssClass("pearl-display");
        w.name(units_entry.as(gtk.Widget), "Quantity");
        // The page converts live, so every change to the quantity re-reads it. Enter
        // still records; typing alone never does.
        _ = gtk.Entry.signals.activate.connect(units_entry, *App, entered, self, .{});
        _ = gtk.Editable.signals.changed.connect(units_entry.as(gtk.Editable), *App, unitsLive, self, .{});
        self.units_entry = units_entry;
        left.append(units_entry.as(gtk.Widget));
        left.append(from_dropdown.as(gtk.Widget));
        conversion.append(left.as(gtk.Widget));

        const swap = w.wrappingButton(swap_glyph);
        swap.as(gtk.Widget).setTooltipText("Swap");
        w.name(swap.as(gtk.Widget), "Swap");
        swap.as(gtk.Widget).setValign(.center);
        _ = gtk.Button.signals.clicked.connect(swap, *App, swapUnits, self, .{});
        conversion.append(swap.as(gtk.Widget));

        const right = w.column(6);
        right.as(gtk.Widget).setHexpand(1);
        const units_output = gtk.Entry.new();
        units_output.setMaxLength(core.input_limit);
        units_output.as(gtk.Editable).setWidthChars(units_entry_width_chars);
        units_output.as(gtk.Editable).setEditable(0);
        units_output.as(gtk.Widget).addCssClass("pearl-display");
        w.name(units_output.as(gtk.Widget), "Result");
        self.units_output = units_output;
        right.append(units_output.as(gtk.Widget));
        right.append(to_dropdown.as(gtk.Widget));
        conversion.append(right.as(gtk.Widget));
        units_card.append(conversion.as(gtk.Widget));

        self.units_status = w.label("", "pearl-secondary");
        units_card.append(self.units_status.?.as(gtk.Widget));

        // The selectors must show the units of the category they open on, so the
        // lists are filled before the first frame rather than on the first change.
        const open = units.defaults(.length);
        self.syncUnitSelectors(.length, open.from, open.to);
        units_card.as(gtk.Widget).setVisible(0);
        self.units_card = units_card.as(gtk.Widget);
        // Both cards must be in the tree, or the units page has nothing to render
        // when its toggle is flipped.
        pages.append(units_card.as(gtk.Widget));
        calculator_column.append(pages.as(gtk.Widget));

        // History: every calculation of this session, selectable. It expands out
        // of the side when the clock is toggled, so the keypad is never covered.
        // Both dimensions are capped, so a long session scrolls inside the panel
        // instead of stretching the window. Both head captions are single words,
        // so neither wraps inside the narrow panel.
        const page = w.column(10);
        page.as(gtk.Widget).addCssClass("pearl-card");
        page.as(gtk.Widget).setValign(.fill);
        const head = w.row(10);
        head.append(w.label("Session", "pearl-section-title").as(gtk.Widget));
        const clear = w.wrappingButton("Clear");
        addKey(self, clear, .clear_history, "");
        head.append(clear.as(gtk.Widget));
        page.append(head.as(gtk.Widget));
        self.empty = w.label("Nothing calculated yet.", "pearl-secondary");
        self.empty.as(gtk.Widget).setVisible(0);
        page.append(self.empty.as(gtk.Widget));
        self.list = gtk.ListBox.new();
        self.list.setSelectionMode(.none);
        // GTK activates rows on double-click by default; a single click should
        // recall the entry.
        self.list.setActivateOnSingleClick(1);
        _ = gtk.ListBox.signals.row_activated.connect(self.list, *App, rowActivated, self, .{});
        const scroll = gtk.ScrolledWindow.new();
        scroll.setPolicy(.never, .automatic);
        scroll.setPropagateNaturalHeight(1);
        scroll.setChild(self.list.as(gtk.Widget));
        const capped = cappedPanel(scroll.as(gtk.Widget));
        capped.setVexpand(1);
        page.append(capped);
        page.as(gtk.Widget).setVisible(0);
        self.history_panel = page.as(gtk.Widget);
        const host = w.clamp(history_panel_width, page.as(gtk.Widget));
        self.history_host = host.as(gtk.Widget);
        side_by_side.append(host.as(gtk.Widget));
        body.append(side_by_side.as(gtk.Widget));

        // Applied after every part it touches is in place, so the first frame does not
        // depend on field order: the toggle and the panel's host are both set by now.
        self.applyMode(.basic);

        window.setChild(body.as(gtk.Widget));
        _ = entry.as(gtk.Widget).grabFocus();
        window.present();
        // Measuring once the window is realized gives the sizes GTK will use;
        // before this, measure can return 0 and the default size is left as is.
        self.fitWindow();
    }

    /// Selecting a history row recalls its input into the entry. Rows are shown
    /// newest-first, so a row index is history's display position.
    /// Live theming within what the client can observe: the desktop settings
    /// object notifies dark-mode changes, so the window restyles without a
    /// restart. Font and theme-name changes land through refresh when they
    /// change too. libpearl has no file monitor, so Pearl palette edits made
    /// while running are not observed; those need a restart.
    fn watchSettings(self: *App) void {
        const settings = gtk.Settings.getDefault() orelse return;
        _ = gobject.Object.signals.notify.connect(settings.as(gobject.Object), *App, settingsChanged, self, .{ .detail = "gtk-application-prefer-dark-theme" });
    }

    fn settingsChanged(_: *gobject.Object, pspec: *gobject.ParamSpec, self: *App) callconv(.c) void {
        _ = pspec;
        // Pearl's variant is not propagated into the GTK setting, so a change here only
        // updates the fallback: a committed Pearl appearance still decides.
        self.variant = appearance.resolve(self.committed, appearance.variantFromGtk(prefersDark()));
        self.applyVariant();
    }

    /// Applies the variant the window should be styled with. Only the palette and the
    /// scope name change, so the styling still comes from the palette and follows the
    /// user's theme.
    fn applyVariant(self: *App) void {
        self.style.setPalette(appearance.scope(self.variant), if (self.variant == .dark) pearl.theme.dark else pearl.theme.light);
        self.style.refresh();
        if (self.window) |window| self.style.apply(window.as(gtk.Widget));
        // Font or palette changes can move the natural size, so refit.
        self.fitWindow();
    }

    /// The committed Pearl preference, read once at startup. Bounded, only looked for
    /// under the config directory, and only the variant is taken from it.
    fn readCommitted() ?appearance.Variant {
        const dir = appearance.configDir(a, envValue("XDG_CONFIG_HOME"), envValue("HOME")) orelse return null;
        defer a.free(dir);
        const path = std.fs.path.joinZ(a, &.{ dir, "pearl", "preferences.json" }) catch return null;
        defer a.free(path);
        const file = gio.File.newForPath(path);
        defer file.unref();
        var contents: [*]u8 = undefined;
        var length: usize = 0;
        if (file.loadContents(null, &contents, &length, null, null) == 0) return null;
        defer glib_free(contents);
        return appearance.variantFromCommitted(a, contents[0..length]);
    }

    /// Replaces the contents of the from and to lists with the units of the category
    /// in use. A unit in one category is never reachable from another, so a pair that
    /// was valid before can name a unit this category does not have, and the selectors
    /// must show only units that can actually be read.
    fn fillUnitLists(self: *App) void {
        const from_list = self.unit_from_list orelse return;
        const to_list = self.unit_to_list orelse return;
        const table = units.unitsOf(self.category);
        // GTK reads this array until a null element, so the slot after the table is
        // left null; the largest category table is twelve units.
        var names: [13]?[*:0]const u8 = undefined;
        for (table, 0..) |unit, position| names[position] = unit.symbol;
        names[table.len] = null;
        const additions: [*]const [*:0]const u8 = @ptrCast(&names);
        from_list.splice(0, from_list.as(gio.ListModel).getNItems(), additions);
        to_list.splice(0, to_list.as(gio.ListModel).getNItems(), additions);
    }

    /// Moves the selectors to a category and pair without letting the notifies they
    /// emit echo back into `unitCatChanged` or `unitPairChanged`, for the same reason
    /// as `syncDropdown`.
    fn syncUnitSelectors(self: *App, category: units.Category, from: usize, to: usize) void {
        self.category = category;
        self.from_unit = from;
        self.to_unit = to;
        // The guard covers the refill too, because replacing a list can move the
        // selection and fire the notify that would echo back into the handlers.
        self.syncing = true;
        defer self.syncing = false;
        // Always refill, so the selectors are populated at startup as well as on a
        // category change.
        self.fillUnitLists();
        // The category list is built in the order the enum is declared in, so the
        // position is the enum's own index.
        if (self.unit_cat) |dropdown| dropdown.setSelected(@backingInt(category));
        if (self.unit_from) |dropdown| dropdown.setSelected(@intCast(from));
        if (self.unit_to) |dropdown| dropdown.setSelected(@intCast(to));
    }

    fn unitCatChanged(_: *gobject.Object, pspec: *gobject.ParamSpec, self: *App) callconv(.c) void {
        _ = pspec;
        if (self.syncing) return;
        const dropdown = self.unit_cat orelse return;
        const position = dropdown.getSelected();
        if (position >= units.categories.len) return;
        const category = units.categories[position];
        // Each category opens on a pair that exists in it, so changing the category
        // can never leave a unit that is not in the list.
        const pair = units.defaults(category);
        self.syncUnitSelectors(category, pair.from, pair.to);
        // A number on screen belongs to the category it was typed in, so a category
        // change cannot convert it; both number boxes are cleared instead.
        if (self.mode == .units) self.clearUnitsBoxes();
    }

    /// Clears the quantity and the result. Used when the category changes, because a
    /// unit in one category is never reachable from another, so there is nothing left
    /// to convert. The guard keeps the text this writes from re-entering `unitsLive`.
    fn clearUnitsBoxes(self: *App) void {
        const entry = self.units_entry orelse return;
        const display = self.units_output orelse return;
        self.syncing = true;
        defer self.syncing = false;
        entry.as(gtk.Editable).setText(self.z(""));
        display.as(gtk.Editable).setText(self.z(""));
        self.setUnitsStatus("");
    }

    fn unitPairChanged(obj: *gobject.Object, pspec: *gobject.ParamSpec, self: *App) callconv(.c) void {
        _ = pspec;
        if (self.syncing) return;
        const from = self.unit_from orelse return;
        const to = self.unit_to orelse return;
        if (obj == from.as(gobject.Object)) {
            const position = from.getSelected();
            if (position >= units.unitsOf(self.category).len) return;
            self.from_unit = @intCast(position);
        } else if (obj == to.as(gobject.Object)) {
            const position = to.getSelected();
            if (position >= units.unitsOf(self.category).len) return;
            self.to_unit = @intCast(position);
        } else return;
        // Picking a unit is a new pair, so the number already in the entry is converted
        // again. The guard above means this only runs for a selection the user made, so
        // a refill or a recall does not re-convert here.
        if (self.mode == .units) self.refreshUnits();
    }

    /// Every change to the quantity re-reads it, which is what makes the conversion
    /// live. The units page is not recorded, so nothing here touches history.
    fn unitsLive(_: *gtk.Editable, self: *App) callconv(.c) void {
        if (self.mode != .units or self.syncing) return;
        self.refreshUnits();
    }

    /// Swaps the two readings: each number travels with the unit beside it, so the
    /// quantity on the left becomes what the result was and the result becomes what the
    /// quantity was. The pair is traded as well, so the number carried over is read in
    /// the unit it came from and converts back the other way.
    /// A typed unit in the entry overrides the selector it stands for, so the entry
    /// must be rewritten to the number it produced; without that, swapping the pair
    /// alone would move the selectors and leave the number on screen where it was.
    fn swapUnits(_: *gtk.Button, self: *App) callconv(.c) void {
        const entry = self.units_entry orelse return;
        const table = units.unitsOf(self.category);
        if (self.from_unit >= table.len or self.to_unit >= table.len) return;
        const from = self.from_unit;
        const to = self.to_unit;
        self.syncUnitSelectors(self.category, to, from);
        if (units.rewriteSwap(std.mem.span(entry.as(gtk.Editable).getText()), self.category, from, to, self.arena.allocator())) |swapped| {
            // The guard keeps the text this writes from re-entering `unitsLive`.
            self.syncing = true;
            defer self.syncing = false;
            entry.as(gtk.Editable).setText(self.z(swapped));
        }
        self.refreshUnits();
    }

    /// The units toggle is the entry point for this mode rather than a dropdown
    /// entry, so it behaves like the history toggle: on, it shows the units page; off,
    /// it returns to the mode the calculator was on before.
    fn unitsToggled(button: *gtk.ToggleButton, self: *App) callconv(.c) void {
        // The toggle can also be moved by recalling a units row, and that must not
        // re-enter this handler.
        if (self.syncing) return;
        if (button.getActive() != 0) {
            self.last_mode = if (self.mode == .units) self.last_mode else self.mode;
            self.applyMode(.units);
            return;
        }
        const back = if (self.last_mode == .units) core.Mode.basic else self.last_mode;
        self.applyMode(back);
    }

    /// The clock pill expands or collapses the history panel. The calculator
    /// stays in view, so this only changes what the window must fit.
    fn historyToggled(button: *gtk.ToggleButton, self: *App) callconv(.c) void {
        const panel = self.history_panel orelse return;
        self.history_open = button.getActive() != 0;
        panel.setVisible(@intFromBool(self.history_open));
        self.fitWindow();
    }

    /// The dropdown drives the grammar mode. All keypads are always in the tree;
    /// only the visible ones are shown, so switching never moves widgets and never
    /// touches the entry text. The window then refits to what is visible.
    /// Basic and Scientific share the standard block, so the basic grid stays
    /// visible in both and only the function block above it is toggled; Programmer
    /// has its own keypad and hides the shared block.
    fn applyMode(self: *App, mode: core.Mode) void {
        self.mode = mode;
        const units_mode = mode == .units;
        // Units is a page rather than a keypad, so the page swap is which card is
        // visible. The keypad grids belong to the calculator page and are unchanged
        // by it.
        self.basic_grid.?.as(gtk.Widget).setVisible(@intFromBool(mode != .programmer));
        self.sci_grid.?.as(gtk.Widget).setVisible(@intFromBool(mode == .scientific));
        self.prog_grid.?.as(gtk.Widget).setVisible(if (mode == .programmer) 1 else 0);
        if (self.calc_card) |card| card.setVisible(@intFromBool(!units_mode));
        if (self.units_card) |card| card.setVisible(@intFromBool(units_mode));
        if (self.base_dropdown) |dropdown| dropdown.as(gtk.Widget).setVisible(@intFromBool(mode == .programmer));
        // The mode selector is not a choice on the units page: units is reached only by
        // its toggle, so there is nothing to select there. It is hidden the same way the
        // history toggle is, and returns for a mode the dropdown does drive.
        self.dropdown.as(gtk.Widget).setVisible(@intFromBool(!units_mode));
        // Nothing on the units page is recorded, so the history toggle has nothing to
        // open there: the toggle and the panel are hidden together, and both come back
        // for a mode that does record. The panel returns to whatever the user had it
        // open to.
        if (self.history_toggle) |toggle| toggle.as(gtk.Widget).setVisible(@intFromBool(!units_mode));
        if (self.history_host) |host| host.setVisible(@intFromBool(!units_mode));
        // The toggle shows which mode is in use, so choosing a mode from the dropdown
        // must move it too. The guard keeps this from re-entering `unitsToggled`.
        if (self.units_toggle) |toggle| {
            self.syncing = true;
            defer self.syncing = false;
            toggle.setActive(@intFromBool(units_mode));
        }
        self.applyBase();
        self.setStatus("");
        if (units_mode) self.refreshUnits();
        self.fitWindow();
    }

    /// Grey the digit keys the base in use does not have. Only programmer mode has
    /// a base, so the other modes leave every digit key usable. Digits are never
    /// names here, so this is the only key set affected and the operators stay
    /// usable in every base.
    fn applyBase(self: *App) void {
        for (self.digit_keys.items) |key| {
            const usable = self.mode != .programmer or self.base.digit(key.c) != null;
            key.button.as(gtk.Widget).setSensitive(@intFromBool(usable));
        }
    }

    /// Records how wide a part of the column measures while it is in view, keeping the
    /// widest measurement it has ever had. A page that is never shown is never recorded,
    /// so the column is the widest part the user has actually seen.
    fn recordWidth(widget: ?(*gtk.Widget), field: *c_int) void {
        const part = widget orelse return;
        if (part.getVisible() == 0) return;
        var min: c_int = 0;
        var nat: c_int = 0;
        part.measure(.horizontal, -1, &min, &nat, null, null);
        field.* = @max(field.*, nat);
    }

    /// The window is not resizable, so its size is its natural request: fitting
    /// means measuring the natural size for the keypad that is visible and
    /// applying it, which is what keeps every key in view without a scrollbar.
    /// The width is the sum of the parts rather than a measurement of the whole
    /// window, so no leftover space is handed to the expanding calculator column,
    /// which is what keeps the toggles in place when the history panel opens. The
    /// floor keeps basic mode at its usual size, and the buffer covers the titlebar
    /// when GTK draws the decoration plus the rounding of the last keypad row.
    fn fitWindow(self: *App) void {
        const window = self.window orelse return;
        const widget = window.as(gtk.Widget);
        App.recordWidth(self.options_row, &self.options_width);
        App.recordWidth(self.calc_card, &self.calc_page_width);
        App.recordWidth(self.units_card, &self.units_page_width);
        const parts = [_]c_int{ self.options_width, self.calc_page_width, self.units_page_width };
        // The floor on the widget must be the same maximum the arithmetic uses. A floor
        // that only exists here, or one left at the opening size while a wider part is
        // measured, makes the host report one width and the window another; the
        // difference is leftover space, and the expanding child hands it to the row, so
        // the toggles drift right again.
        const column = layout.columnWidth(&parts);
        if (self.calculator_column) |host| setFloorMin(host, column);
        var pmin: c_int = 0;
        var pnat: c_int = 0;
        var panel_visible = false;
        if (self.history_host) |host| {
            panel_visible = host.getVisible() != 0;
            host.measure(.horizontal, -1, &pmin, &pnat, null, null);
        }
        const width = layout.windowWidth(&parts, panel_visible, pnat);
        var hmin: c_int = 0;
        var hnat: c_int = 0;
        widget.measure(.vertical, width, &hmin, &hnat, null, null);
        window.setDefaultSize(width, @max(hnat + titlebar_buffer, min_window_height));
        widget.queueResize();
    }

    /// Moves the dropdown without letting its notify echo into `modeChanged`, so
    /// recalling a row and changing the mode by hand never re-enter each other.
    fn syncDropdown(self: *App, mode: core.Mode) void {
        self.syncing = true;
        defer self.syncing = false;
        // Units is reached by its toggle, not by the dropdown, so there is no
        // position to move it to.
        if (mode == .units) return;
        self.dropdown.setSelected(switch (mode) {
            .basic => 0,
            .scientific => 1,
            .programmer => 2,
            .units => unreachable,
        });
    }

    /// Moves the base selector without letting its notify echo into `baseChanged`,
    /// for the same reason as `syncDropdown`.
    fn syncBase(self: *App, base: core.Base) void {
        const dropdown = self.base_dropdown orelse return;
        self.syncing = true;
        defer self.syncing = false;
        dropdown.setSelected(switch (base) {
            .hex => 0,
            .dec => 1,
            .oct => 2,
            .bin => 3,
        });
    }

    fn modeChanged(_: *gobject.Object, pspec: *gobject.ParamSpec, self: *App) callconv(.c) void {
        _ = pspec;
        if (self.syncing) return;
        self.applyMode(switch (self.dropdown.getSelected()) {
            1 => .scientific,
            2 => .programmer,
            else => .basic,
        });
    }

    fn baseChanged(_: *gobject.Object, pspec: *gobject.ParamSpec, self: *App) callconv(.c) void {
        _ = pspec;
        if (self.syncing) return;
        const dropdown = self.base_dropdown orelse return;
        self.base = switch (dropdown.getSelected()) {
            1 => .dec,
            2 => .oct,
            3 => .bin,
            else => .hex,
        };
        self.applyBase();
    }

    /// Selecting a history row recalls its input, the grammar it was calculated
    /// with, and the numeral system it was read in, so the entry can be
    /// re-evaluated to the same result. Rows can be clicked as often as the user
    /// wants.
    fn rowActivated(_: *gtk.ListBox, row: *gtk.ListBoxRow, self: *App) callconv(.c) void {
        const index: usize = @intCast(row.getIndex());
        const record = self.records.entryAt(index) orelse return;
        self.setEntryText(record.expression);
        self.setStatus("");
        // Restore the recorded grammar and base, then move the selectors to match.
        // The guard keeps the notifies these emit from re-entering the app state.
        self.applyMode(record.mode);
        self.syncDropdown(record.mode);
        if (record.mode == .programmer) self.syncBase(record.base);
    }

    fn entered(_: *gtk.Entry, self: *App) callconv(.c) void {
        self.complete();
    }

    // Every key carries its grid position, so the keypad can follow the standard
    // calculator arrangement instead of being filled left to right. The digit block
    // is 7-8-9 over 4-5-6 over 1-2-3 (top-down, as a calculator reads, not a phone),
    // the operators run down the right column, `0` spans two cells, and `=` is
    // bottom-right.
    const KeypadKey = struct {
        label: [:0]const u8,
        token: [:0]const u8,
        action: Action,
        column: c_int,
        row: c_int,
        width: c_int = 1,
        /// Set on a digit key so `applyBase` can grey it when the base in use does
        /// not have that digit. Operator names are not digits even when their
        /// letters are, so this is given only to the single-character digit keys.
        digit: ?u8 = null,
    };

    // Basic keypad. Rows 2-5 are the standard block exactly: 7-8-9 / 4-5-6 /
    // 1-2-3, operators down the right column, `0` spanning two cells, `.` and `=`
    // completing the bottom row. Row 1 is the clear row and row 0 is this grammar's
    // function row, since `^`, parentheses and `mod(a,b)` have no place in the
    // standard block. Constants are not here: basic mode knows only `mod`, so a
    // constant key would fail every time it was pressed.
    const basic_keypad = [_]KeypadKey{
        .{ .label = "^", .token = "^", .action = .append, .column = 0, .row = 0 },
        .{ .label = "(", .token = "(", .action = .append, .column = 1, .row = 0 },
        .{ .label = ")", .token = ")", .action = .append, .column = 2, .row = 0 },
        .{ .label = "mod", .token = "mod(", .action = .append, .column = 3, .row = 0 },
        .{ .label = "CE", .token = "", .action = .clear_entry, .column = 0, .row = 1 },
        .{ .label = "C", .token = "", .action = .clear_all, .column = 1, .row = 1 },
        .{ .label = "⌫", .token = "", .action = .backspace, .column = 2, .row = 1 },
        .{ .label = "÷", .token = "/", .action = .append, .column = 3, .row = 1 },
        .{ .label = "7", .token = "7", .action = .append, .column = 0, .row = 2 },
        .{ .label = "8", .token = "8", .action = .append, .column = 1, .row = 2 },
        .{ .label = "9", .token = "9", .action = .append, .column = 2, .row = 2 },
        .{ .label = "×", .token = "*", .action = .append, .column = 3, .row = 2 },
        .{ .label = "4", .token = "4", .action = .append, .column = 0, .row = 3 },
        .{ .label = "5", .token = "5", .action = .append, .column = 1, .row = 3 },
        .{ .label = "6", .token = "6", .action = .append, .column = 2, .row = 3 },
        .{ .label = "−", .token = "-", .action = .append, .column = 3, .row = 3 },
        .{ .label = "1", .token = "1", .action = .append, .column = 0, .row = 4 },
        .{ .label = "2", .token = "2", .action = .append, .column = 1, .row = 4 },
        .{ .label = "3", .token = "3", .action = .append, .column = 2, .row = 4 },
        .{ .label = "+", .token = "+", .action = .append, .column = 3, .row = 4 },
        .{ .label = "0", .token = "0", .action = .append, .column = 0, .row = 5, .width = 2 },
        .{ .label = ".", .token = ".", .action = .append, .column = 2, .row = 5 },
        .{ .label = "=", .token = "", .action = .equals, .column = 3, .row = 5 },
    };

    // Scientific functions, shown only while the dropdown is on Scientific, in the
    // standard grouping order: trigonometry, its inverses, logarithms, then
    // rounding. Tokens open their parenthesis so one press continues straight into
    // the argument. Pearl parity: its full function set, plus the pi constant.
    // Radians. This block is above the basic block, so the constants sit at the end
    // of it. They belong only to scientific mode: basic mode resolves names to
    // `mod` and rejects anything else, so a constant key in the basic block would
    // fail every time it was pressed.
    // Programmer keypad. The clear row, the digit block, and the operator column
    // are the standard block exactly as in Basic, so the keypad reads the same in
    // every mode: `7 8 9` / `4 5 6` / `1 2 3` with `÷ × − + =` running down the
    // right column, `0` spanning two cells, and `=` bottom-right. The rows above it
    // are the bitwise operators and the hex digits. Operator names carry spaces on
    // both sides, because `and` is a name even in hex where `a` is a digit, so a
    // key pressed after a digit must not run into it. `^` stays power (XOR is the
    // word `xor`), and `.` is not here because nothing in this mode is fractional,
    // so `=` takes the whole bottom row after `0`. `E` and `F` span two cells each
    // so the hex row fills the grid without a gap.
    const prog_keypad = [_]KeypadKey{
        .{ .label = "AND", .token = " and ", .action = .append, .column = 0, .row = 0 },
        .{ .label = "OR", .token = " or ", .action = .append, .column = 1, .row = 0 },
        .{ .label = "XOR", .token = " xor ", .action = .append, .column = 2, .row = 0 },
        .{ .label = "NOT", .token = "not(", .action = .append, .column = 3, .row = 0 },
        .{ .label = "NAND", .token = " nand ", .action = .append, .column = 0, .row = 1 },
        .{ .label = "NOR", .token = " nor ", .action = .append, .column = 1, .row = 1 },
        .{ .label = "LSH", .token = " lsh ", .action = .append, .column = 2, .row = 1 },
        .{ .label = "RSH", .token = " rsh ", .action = .append, .column = 3, .row = 1 },
        .{ .label = "A", .token = "A", .action = .append, .column = 0, .row = 2, .digit = 'A' },
        .{ .label = "B", .token = "B", .action = .append, .column = 1, .row = 2, .digit = 'B' },
        .{ .label = "C", .token = "C", .action = .append, .column = 2, .row = 2, .digit = 'C' },
        .{ .label = "D", .token = "D", .action = .append, .column = 3, .row = 2, .digit = 'D' },
        .{ .label = "E", .token = "E", .action = .append, .column = 0, .row = 3, .width = 2, .digit = 'E' },
        .{ .label = "F", .token = "F", .action = .append, .column = 2, .row = 3, .width = 2, .digit = 'F' },
        .{ .label = "^", .token = "^", .action = .append, .column = 0, .row = 4 },
        .{ .label = "(", .token = "(", .action = .append, .column = 1, .row = 4 },
        .{ .label = ")", .token = ")", .action = .append, .column = 2, .row = 4 },
        .{ .label = "mod", .token = " mod ", .action = .append, .column = 3, .row = 4 },
        .{ .label = "CE", .token = "", .action = .clear_entry, .column = 0, .row = 5 },
        .{ .label = "C", .token = "", .action = .clear_all, .column = 1, .row = 5 },
        .{ .label = "⌫", .token = "", .action = .backspace, .column = 2, .row = 5 },
        .{ .label = "÷", .token = "/", .action = .append, .column = 3, .row = 5 },
        .{ .label = "7", .token = "7", .action = .append, .column = 0, .row = 6, .digit = '7' },
        .{ .label = "8", .token = "8", .action = .append, .column = 1, .row = 6, .digit = '8' },
        .{ .label = "9", .token = "9", .action = .append, .column = 2, .row = 6, .digit = '9' },
        .{ .label = "×", .token = "*", .action = .append, .column = 3, .row = 6 },
        .{ .label = "4", .token = "4", .action = .append, .column = 0, .row = 7, .digit = '4' },
        .{ .label = "5", .token = "5", .action = .append, .column = 1, .row = 7, .digit = '5' },
        .{ .label = "6", .token = "6", .action = .append, .column = 2, .row = 7, .digit = '6' },
        .{ .label = "−", .token = "-", .action = .append, .column = 3, .row = 7 },
        .{ .label = "1", .token = "1", .action = .append, .column = 0, .row = 8, .digit = '1' },
        .{ .label = "2", .token = "2", .action = .append, .column = 1, .row = 8, .digit = '2' },
        .{ .label = "3", .token = "3", .action = .append, .column = 2, .row = 8, .digit = '3' },
        .{ .label = "+", .token = "+", .action = .append, .column = 3, .row = 8 },
        .{ .label = "0", .token = "0", .action = .append, .column = 0, .row = 9, .width = 2, .digit = '0' },
        .{ .label = "=", .token = "", .action = .equals, .column = 2, .row = 9, .width = 2 },
    };

    const sci_keypad = [_]KeypadKey{
        .{ .label = "sin", .token = "sin(", .action = .append, .column = 0, .row = 0 },
        .{ .label = "cos", .token = "cos(", .action = .append, .column = 1, .row = 0 },
        .{ .label = "tan", .token = "tan(", .action = .append, .column = 2, .row = 0 },
        .{ .label = "sqrt", .token = "sqrt(", .action = .append, .column = 3, .row = 0 },
        .{ .label = "asin", .token = "asin(", .action = .append, .column = 0, .row = 1 },
        .{ .label = "acos", .token = "acos(", .action = .append, .column = 1, .row = 1 },
        .{ .label = "atan", .token = "atan(", .action = .append, .column = 2, .row = 1 },
        .{ .label = "ln", .token = "ln(", .action = .append, .column = 3, .row = 1 },
        .{ .label = "log", .token = "log(", .action = .append, .column = 0, .row = 2 },
        .{ .label = "log2", .token = "log2(", .action = .append, .column = 1, .row = 2 },
        .{ .label = "exp", .token = "exp(", .action = .append, .column = 2, .row = 2 },
        .{ .label = "abs", .token = "abs(", .action = .append, .column = 3, .row = 2 },
        .{ .label = "ceil", .token = "ceil(", .action = .append, .column = 0, .row = 3 },
        .{ .label = "floor", .token = "floor(", .action = .append, .column = 1, .row = 3 },
        .{ .label = "round", .token = "round(", .action = .append, .column = 2, .row = 3 },
        .{ .label = "trunc", .token = "trunc(", .action = .append, .column = 3, .row = 3 },
        // The last row is the constants: `pi` and `e`, each spanning two cells, so
        // the block stays four columns wide with no gaps.
        .{ .label = "pi", .token = "pi", .action = .append, .column = 0, .row = 4, .width = 2 },
        .{ .label = "e", .token = "e", .action = .append, .column = 2, .row = 4, .width = 2 },
    };

    fn keypadGrid(self: *App, entries: []const KeypadKey) *gtk.Grid {
        const grid = gtk.Grid.new();
        grid.setColumnHomogeneous(1);
        grid.setRowHomogeneous(1);
        grid.setColumnSpacing(6);
        grid.setRowSpacing(6);

        for (entries) |key| {
            const button = if (key.action == .backspace) w.iconButton("pearl-edit-clear-all-symbolic", "Backspace") else gtk.Button.newWithLabel(key.label);
            addKey(self, button, key.action, key.token);
            if (key.digit) |c| self.digit_keys.append(a, .{ .button = button, .c = c }) catch {};
            grid.attach(button.as(gtk.Widget), key.column, key.row, key.width, 1);
        }
        return grid;
    }

    /// A key's handler needs a stable address, so Keys live on the C allocator
    /// for the window's lifetime rather than the display arena.
    fn addKey(self: *App, button: *gtk.Button, action: Action, token: [:0]const u8) void {
        const key = a.create(Key) catch return;
        key.* = .{ .app = self, .action = action, .token = token };
        _ = gtk.Button.signals.clicked.connect(button, *Key, keyPressed, key, .{});
    }

    fn keyPressed(_: *gtk.Button, key: *Key) callconv(.c) void {
        const self = key.app;
        switch (key.action) {
            .append => self.appendToken(key.token),
            .equals => self.complete(),
            .clear_entry => self.setEntryText(""),
            .clear_all => {
                self.setEntryText("");
                self.setStatus("");
            },
            .backspace => self.backspace(),
            .clear_history => self.clearHistory(),
        }
    }
};

/// The width counterpart of `cappedPanel`: a floor rather than a cap. `w.clamp` can
/// only bound a child from above, so a minimum that exists only in `fitWindow` becomes
/// leftover space handed to the expanding child, which is the same drift the floor was
/// meant to remove. Reporting the floor as the host's natural width makes the
/// measurement and the allocation agree, so the window is the sum of its parts and the
/// options row is filled by its own width.
const floor_min_key = "pearl-floor-minimum";
fn floorMin(host: *gtk.Widget) c_int {
    const data = host.as(gobject.Object).getData(floor_min_key) orelse return 0;
    return @intCast(@intFromPtr(data));
}
fn setFloorMin(host: *gtk.Widget, minimum: c_int) void {
    host.as(gobject.Object).setData(floor_min_key, @ptrFromInt(@as(usize, @intCast(minimum))));
}
fn minColumnWidth(minimum: c_int, child: *gtk.Widget) *gtk.Widget {
    const Layout = struct {
        fn mode(_: *gtk.Widget) callconv(.c) gtk.SizeRequestMode {
            return .height_for_width;
        }
        fn measure(host: *gtk.Widget, orientation: gtk.Orientation, for_size: c_int, min: *c_int, natural: *c_int, min_baseline: *c_int, natural_baseline: *c_int) callconv(.c) void {
            min.* = 0;
            natural.* = 0;
            min_baseline.* = -1;
            natural_baseline.* = -1;
            const inner = host.getFirstChild() orelse return;
            if (inner.getVisible() == 0) return;
            inner.measure(orientation, for_size, min, natural, null, null);
            if (orientation == .horizontal) natural.* = @max(natural.*, floorMin(host));
        }
        fn allocate(host: *gtk.Widget, available: c_int, height: c_int, baseline: c_int) callconv(.c) void {
            const inner = host.getFirstChild() orelse return;
            if (inner.getVisible() == 0) return;
            const area: gtk.Allocation = .{ .f_x = 0, .f_y = 0, .f_width = available, .f_height = height };
            inner.sizeAllocate(&area, baseline);
        }
    };
    const host = w.column(0);
    host.as(gobject.Object).setData(floor_min_key, @ptrFromInt(@as(usize, @intCast(minimum))));
    host.as(gtk.Widget).setHexpand(1);
    host.as(gtk.Widget).setVexpand(1);
    host.as(gtk.Widget).setLayoutManager(gtk.CustomLayout.new(Layout.mode, Layout.measure, Layout.allocate).as(gtk.LayoutManager));
    host.append(child);
    return host.as(gtk.Widget);
}

/// The height counterpart of `w.clamp`, which only caps width. Without a height
/// cap, a session that fills the 1000-entry history would make the panel ask for
/// enough height to show every row, and `fitWindow` would grow the window to it
/// instead of letting the panel scroll.
fn cappedPanel(child: *gtk.Widget) *gtk.Widget {
    const Layout = struct {
        fn mode(_: *gtk.Widget) callconv(.c) gtk.SizeRequestMode {
            return .height_for_width;
        }
        fn measure(host: *gtk.Widget, orientation: gtk.Orientation, for_size: c_int, minimum: *c_int, natural: *c_int, minimum_baseline: *c_int, natural_baseline: *c_int) callconv(.c) void {
            const inner = host.getFirstChild() orelse return;
            inner.measure(orientation, for_size, minimum, natural, minimum_baseline, natural_baseline);
            if (orientation == .vertical) natural.* = @max(minimum.*, @min(natural.*, history_panel_height));
        }
        fn allocate(host: *gtk.Widget, available: c_int, height: c_int, baseline: c_int) callconv(.c) void {
            const inner = host.getFirstChild() orelse return;
            const area: gtk.Allocation = .{ .f_x = 0, .f_y = 0, .f_width = available, .f_height = height };
            inner.sizeAllocate(&area, baseline);
        }
    };
    const host = w.column(0);
    host.as(gtk.Widget).setLayoutManager(gtk.CustomLayout.new(Layout.mode, Layout.measure, Layout.allocate).as(gtk.LayoutManager));
    host.append(child);
    return host.as(gtk.Widget);
}

/// Follows the user's dark preference, as GTK reports it.
fn prefersDark() bool {
    const settings = gtk.Settings.getDefault() orelse return true;
    var value = std.mem.zeroes(gobject.Value);
    _ = value.init(gobject.typeFromName("gboolean"));
    defer value.unset();
    _ = settings.as(gobject.Object).getProperty("gtk-application-prefer-dark-theme", &value);
    return value.getBoolean() != 0;
}

fn envValue(name: [:0]const u8) ?[]const u8 {
    const value = std.c.getenv(name) orelse return null;
    return std.mem.span(value);
}

/// Memory GLib allocated for the caller.
extern fn g_free(p_mem: ?*anyopaque) void;
const glib_free = g_free;

/// The short label history shows for the numeral system a programmer entry was
/// read in, matching the base selector.
fn baseText(base: core.Base) [*:0]const u8 {
    return switch (base) {
        .bin => "BIN",
        .oct => "OCT",
        .dec => "DEC",
        .hex => "HEX",
    };
}

fn failureText(kind: core.Failure) []const u8 {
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

/// A failure is reported the same way in every mode, so the calculator and the units
/// page show one message. It is built on a caller's buffer, so nothing is kept.
fn diagnosticText(d: core.Diagnostic) []const u8 {
    var buf: [128]u8 = undefined;
    return std.fmt.bufPrint(&buf, "{s} at position {d}", .{ failureText(d.kind), d.position + 1 }) catch failureText(d.kind);
}

/// The numeric part of a units result, which is everything before the space the unit
/// is printed after. The unit itself is not shown in the result display, because the
/// selector beside it names it.
fn numberPart(text: []const u8) []const u8 {
    const space = std.mem.indexOfScalar(u8, text, ' ') orelse return text;
    return text[0..space];
}

pub fn main() void {
    gtk.init();
    pearl.init();
    const display = gdk.Display.getDefault() orelse return;
    var style = pearl.Style.init(display);
    defer style.deinit();

    const provider = gtk.CssProvider.new();
    provider.loadFromData(entry_css, -1);
    // Above libpearl's component priority so the entry rule is not overridden.
    gtk.StyleContext.addProviderForDisplay(display, provider.as(gtk.StyleProvider), gtk.STYLE_PROVIDER_PRIORITY_USER + 2);
    defer gtk.StyleContext.removeProviderForDisplay(display, provider.as(gtk.StyleProvider));
    defer provider.unref();

    const app = gtk.Application.new("org.devario.Calc", .{ .non_unique = true });
    defer app.unref();
    var state: App = .{
        .app = app,
        .style = &style,
        .entry = undefined,
        .status = undefined,
        .empty = undefined,
        .list = undefined,
        .records = history.History.init(std.heap.c_allocator),
    };
    defer state.records.deinit();

    _ = gio.Application.signals.activate.connect(app.as(gio.Application), *App, App.activate, &state, .{});
    _ = app.as(gio.Application).run(0, null);
}
