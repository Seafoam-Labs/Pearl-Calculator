const std = @import("std");
const gtk = @import("gtk4");
const gdk = @import("gdk4");
const gio = @import("gio2");
const gobject = @import("gobject2");
const pearl = @import("pearl.zig");
const core = @import("core.zig");
const basic = @import("modes/basic.zig");
const scientific = @import("modes/scientific.zig");
const prog = @import("modes/prog.zig");
const units = @import("modes/units.zig");
const history = @import("history.zig");
const layout = @import("layout.zig");
const format = @import("format.zig");
const input = @import("input.zig");
const decode = @import("appearance/decode.zig");
const fallback = @import("appearance/gtk.zig");
const monitor = @import("appearance/monitor.zig");
const keypad = @import("ui/keypad.zig");
const measure = @import("ui/measure.zig");
const log = std.log.scoped(.appearance);
const w = pearl.widgets;

const a = std.heap.c_allocator;

const Key = struct { app: *App, action: keypad.Action, token: [:0]const u8 = "" };

// Buttons are dropped from the keyboard focus chain, so Tab no longer stops on them.
// Keyboard control runs through the entry, which stays focusable.
fn noTabFocus(widget: *gtk.Widget) void {
    widget.setCanFocus(0);
}

const DigitKey = struct { button: *gtk.Button, c: u8 };

const min_window_width: c_int = layout.min_window_width;
const min_window_height: c_int = layout.min_window_height;
const titlebar_buffer: c_int = layout.titlebar_buffer;
const body_margin: c_int = layout.body_margin;
const body_spacing: c_int = layout.body_spacing;
const history_panel_width: c_int = layout.history_panel_width;
const history_panel_height: c_int = layout.history_panel_height;
const history_icon_symbol = "preferences-system-time-symbolic";

// Ordered as core.Mode, so a segment's index is the mode it selects. Each mode shows
// a universal indicator rather than its name: the row stays narrower than the keypad, so
// the keypad drives the window width again, and the segments come out equal. The name is
// kept on the tooltip and the accessible name, which still reads out in full.
const mode_glyphs = [_][*:0]const u8{ "\u{00b1}", "\u{221A}", "01", "\u{21c4}" };
const mode_names = [_][*:0]const u8{ "Basic", "Scientific", "Programmer", "Units" };

// Ordered as the segments appear, since core.Base's values are the radices themselves
// rather than positions, so the pill's index cannot be cast to a base.
const base_names = [_][*:0]const u8{ "HEX", "DEC", "OCT", "BIN" };
const base_values = [_]core.Base{ .hex, .dec, .oct, .bin };

// Only sizing, no colors, so the palette stays whatever libpearl resolves for the
// user's theme. The min-width keeps a one-letter unit from collapsing its segment.
const local_css = "entry.pearl-display { font-size: 1.4em; min-height: 42px; padding: 0 12px; }\ndropdown.pearl-select > button { min-width: 84px; padding: 4px 12px; }\n";
const entry_width_chars: c_int = 26;

const units_entry_width_chars: c_int = 13;

const swap_glyph = "\u{21c4}";

const App = struct {
    app: *gtk.Application,
    snapshot: decode.Snapshot = .{},
    watch: monitor.Watch = .{},
    appearance_arena: std.heap.ArenaAllocator = .init(a),
    font_provider: *gtk.CssProvider = undefined,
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
    mode_pills: [4]?(*gtk.ToggleButton) = .{ null, null, null, null },
    basic_grid: ?(*gtk.Widget) = null,
    sci_grid: ?(*gtk.Widget) = null,
    prog_grid: ?(*gtk.Widget) = null,
    digit_keys: std.ArrayListUnmanaged(DigitKey) = .empty,
    base_pills: [4]?(*gtk.ToggleButton) = .{ null, null, null, null },
    base_row: ?(*gtk.Widget) = null,
    category: units.Category = .length,
    from_unit: usize = 0,
    to_unit: usize = 0,
    history_toggle: ?(*gtk.ToggleButton) = null,
    history_open: bool = false,
    history_host: ?(*gtk.Widget) = null,
    calculator_column: ?(*gtk.Widget) = null,
    options_area: ?(*gtk.Widget) = null,
    options_width: c_int = 0,
    calc_page_width: c_int = 0,
    units_page_width: c_int = 0,
    unit_cat: ?(*gtk.DropDown) = null,
    unit_from: ?(*gtk.DropDown) = null,
    unit_to: ?(*gtk.DropDown) = null,
    unit_cat_list: ?(*gtk.StringList) = null,
    unit_from_list: ?(*gtk.StringList) = null,
    unit_to_list: ?(*gtk.StringList) = null,
    syncing: bool = false,
    arena: std.heap.ArenaAllocator = .init(a),

    fn z(self: *App, text: []const u8) [:0]const u8 {
        return self.arena.allocator().dupeSentinel(u8, text, 0) catch "";
    }

    fn setText(self: *App, label: *gtk.Label, text: []const u8) void {
        const sentinel = self.z(text);
        label.setText(sentinel);
        label.as(gtk.Widget).setTooltipText(if (text.len > 0) sentinel else null);
        // The line exists only to carry a message, so an empty one takes no room.
        // Left visible it keeps a blank line in the card whether or not there is a
        // diagnostic to show.
        label.as(gtk.Widget).setVisible(@intFromBool(text.len > 0));
    }

    fn setStatus(self: *App, text: []const u8) void {
        self.setText(self.status, text);
    }

    fn setUnitsStatus(self: *App, text: []const u8) void {
        const label = self.units_status orelse return;
        self.setText(label, text);
    }

    fn setDiagnostic(self: *App, label: *gtk.Label, d: core.Diagnostic) void {
        const alloc = self.arena.allocator();
        self.setText(label, format.diagnosticText(alloc, d));
        label.as(gtk.Widget).setTooltipText(self.z(format.diagnosticTooltipText(alloc, d)));
    }

    // Guard for text that does not come through a key event, which is paste and text set
    // programmatically; typed characters are blocked before they reach the entry by
    // addKeyFilter. Rewriting the text fires changed again, so the guard keeps this from
    // feeding itself.
    fn filterEntry(self: *App, editable: *gtk.Editable) void {
        if (self.syncing) return;
        const alloc = self.arena.allocator();
        const clean = input.sanitize(alloc, std.mem.span(editable.getText()), self.mode, self.base, self.category) orelse return;
        self.syncing = true;
        defer self.syncing = false;
        editable.setText(alloc.dupeSentinel(u8, clean, 0) catch return);
    }

    // A keystroke the grammar in view could never read is blocked at the key press, so it
    // never enters the entry. The insert-prefix signal these bindings expose does not exist
    // for a plain editable, so this is a key controller instead.
    fn addKeyFilter(self: *App, widget: *gtk.Widget) void {
        const filter = gtk.EventControllerKey.new();
        _ = gtk.EventControllerKey.signals.key_pressed.connect(filter, *App, keyFiltered, self, .{});
        widget.addController(filter.as(gtk.EventController));
    }

    fn keyFiltered(_: *gtk.EventControllerKey, keyval: c_uint, _: c_uint, state: gdk.ModifierType, self: *App) callconv(.c) c_int {
        // Shift and Lock only change which character a key produces, so the keystroke is
        // still text and the grammar judges it; any other modifier means it is a shortcut.
        const special = state.control_mask or state.alt_mask or state.super_mask or state.hyper_mask or state.meta_mask;
        if (input.blocksKey(gdk.keyvalToUnicode(keyval), !special, self.mode, self.base, self.category)) return 1;
        return 0;
    }

    fn showUnitsValue(self: *App, number: []const u8) void {
        const display = self.units_output orelse return;
        display.as(gtk.Editable).setText(self.z(number));
    }

    fn refreshUnits(self: *App) void {
        const entry = self.units_entry orelse return;
        const query = std.mem.span(entry.as(gtk.Editable).getText());
        const resolved = units.evaluate(query, self.category, self.from_unit, self.to_unit);
        switch (resolved.outcome) {
            .incomplete => {
                self.showUnitsValue("");
                self.setUnitsStatus("");
            },
            .diagnostic => |d| {
                if (self.units_status) |label| self.setDiagnostic(label, d);
            },
            .value => |value| {
                self.syncUnitSelectors(resolved.category, resolved.from, resolved.to);
                self.showUnitsValue(format.numberPart(value.text()));
                self.setUnitsStatus("");
            },
        }
    }

    fn appendToken(self: *App, token: [:0]const u8) void {
        const editable = self.entry.as(gtk.Editable);
        editable.deleteSelection();
        const text = std.mem.span(editable.getText());
        if (token.len > core.input_limit - text.len) return;
        var position = editable.getPosition();
        editable.insertText(token, @intCast(token.len), &position);
        editable.setPosition(position);
    }

    fn backspace(self: *App) void {
        const editable = self.entry.as(gtk.Editable);
        var start: c_int = 0;
        var end: c_int = 0;
        if (editable.getSelectionBounds(&start, &end) != 0) {
            editable.deleteSelection();
            return;
        }
        const position = editable.getPosition();
        if (position == 0) return;
        editable.deleteText(position - 1, position);
    }

    fn setEntryText(self: *App, text: []const u8) void {
        const editable = self.entry.as(gtk.Editable);
        editable.setText(self.z(text));
        editable.setPosition(-1);
    }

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
            .units => unreachable,
        };
        switch (outcome) {
            .incomplete => self.setStatus(""),
            .diagnostic => |d| self.setDiagnostic(self.status, d),
            .value => |value| {
                const shown = value.text();
                const last = self.records.entryAt(0);
                if (last == null or !std.mem.eql(u8, query, last.?.result)) {
                    const record = self.records.append(query, shown, self.mode, if (self.mode == .programmer) self.base else .dec);
                    const entry = record catch {
                        self.setStatus("History full");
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
        const expression = w.label(self.z(record.expression), null);
        box.append(expression.as(gtk.Widget));
        const result = w.label(self.z(record.result), "pearl-secondary");
        box.append(result.as(gtk.Widget));
        if (record.mode == .programmer) box.append(w.label(format.baseText(record.base), "pearl-secondary").as(gtk.Widget));
        row.setChild(box.as(gtk.Widget));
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
        // The opening size only; fitWindow then sizes the window to the page in view.
        window.setDefaultSize(min_window_width, min_window_height);
        window.setResizable(0);
        self.snapshot = decode.snapshot(self.appearance_arena.allocator());
        self.applyTheme(self.snapshot);
        self.applyFont();
        _ = gtk.Window.signals.close_request.connect(window, *App, windowClosed, self, .{});
        const paths = decode.paths(self.appearance_arena.allocator());
        _ = monitor.Watch.bind(&self.watch, paths.preferences, self, appearanceChanged) catch null;
        _ = monitor.Watch.bind(&self.watch, paths.publication, self, appearanceChanged) catch null;

        const body = w.column(body_spacing);
        const body_widget = body.as(gtk.Widget);
        body_widget.setHexpand(1);
        body_widget.setMarginTop(body_margin);
        body_widget.setMarginBottom(body_margin);
        body_widget.setMarginStart(body_margin);
        body_widget.setMarginEnd(body_margin);

        const side_by_side = w.row(body_spacing);
        side_by_side.as(gtk.Widget).setVexpand(1);
        side_by_side.append(self.buildCalculatorColumn());
        side_by_side.append(self.buildHistoryPanel());
        body.append(side_by_side.as(gtk.Widget));

        self.applyMode(.basic);

        window.setChild(body.as(gtk.Widget));
        _ = self.entry.as(gtk.Widget).grabFocus();
        window.present();
        self.fitWindow();
    }

    fn buildCalculatorColumn(self: *App) *gtk.Widget {
        const column = w.column(body_spacing);
        const widget = column.as(gtk.Widget);
        widget.setHexpand(1);
        widget.setVexpand(1);
        column.append(self.buildOptions());

        const pages = w.column(10);
        const pages_widget = pages.as(gtk.Widget);
        pages_widget.setHexpand(1);
        pages_widget.setVexpand(1);
        pages.append(self.buildCalcCard());
        pages.append(self.buildUnitsCard());
        column.append(pages_widget);

        self.calculator_column = measure.boundedColumn(layout.min_column_width, 0, true, widget);
        return self.calculator_column.?;
    }

    fn buildOptions(self: *App) *gtk.Widget {
        const options = w.column(body_spacing);
        const widget = options.as(gtk.Widget);
        widget.setHalign(.fill);

        // One linked row reads as a single control: every mode is visible at once,
        // the segment for the mode in use is filled with the palette accent, and a
        // mode is one click away rather than a click plus a popover. The history chip
        // ends the same line, so it is part of that control instead of sitting alone
        // on a second line with nothing beside it.
        const segments = w.row(0);
        const segments_widget = segments.as(gtk.Widget);
        segments_widget.addCssClass("linked");
        segments_widget.setHexpand(1);
        w.name(segments_widget, "Mode");
        var first: ?(*gtk.ToggleButton) = null;
        for (mode_glyphs, 0..) |glyph, index| {
            const segment = w.pill(glyph, false);
            segment.as(gtk.Widget).setHexpand(1);
            segment.as(gtk.Widget).setTooltipText(mode_names[index]);
            w.name(segment.as(gtk.Widget), mode_names[index]);
            if (first) |anchor| segment.setGroup(anchor) else first = segment;
            noTabFocus(segment.as(gtk.Widget));
            self.mode_pills[index] = segment;
            _ = gtk.Button.signals.clicked.connect(segment.as(gtk.Button), *App, modePicked, self, .{});
            segments.append(segment.as(gtk.Widget));
        }
        const line = w.row(6);
        line.append(segments_widget);

        const history_toggle = w.pill("", false);
        history_toggle.as(gtk.Button).setChild(w.icon(history_icon_symbol).as(gtk.Widget));
        history_toggle.as(gtk.Widget).setTooltipText("History");
        w.name(history_toggle.as(gtk.Widget), "History");
        noTabFocus(history_toggle.as(gtk.Widget));
        self.history_toggle = history_toggle;
        _ = gtk.ToggleButton.signals.toggled.connect(history_toggle, *App, historyToggled, self, .{});
        line.append(history_toggle.as(gtk.Widget));
        options.append(line.as(gtk.Widget));

        self.options_area = widget;
        return widget;
    }

    fn buildCalcCard(self: *App) *gtk.Widget {
        const card = w.card();
        // Tighter than the card default, so the display and the base read as one block.
        // The base carries its own bottom gap below, so the keypad is not glued to it.
        card.setSpacing(6);
        const entry = gtk.Entry.new();
        entry.setMaxLength(core.input_limit);
        entry.as(gtk.Editable).setWidthChars(entry_width_chars);
        // Button labels center by default, so the display text has to center too or the
        // card reads as left-aligned under a centered keypad.
        entry.as(gtk.Editable).setAlignment(0.5);
        entry.as(gtk.Widget).addCssClass("pearl-display");
        w.name(entry.as(gtk.Widget), "Expression");
        _ = gtk.Entry.signals.activate.connect(entry, *App, entered, self, .{});
        _ = gtk.Editable.signals.changed.connect(entry.as(gtk.Editable), *App, entryChanged, self, .{});
        self.addKeyFilter(entry.as(gtk.Widget));
        card.append(entry.as(gtk.Widget));
        self.entry = entry;

        self.status = w.label("", "pearl-secondary");
        self.status.setXalign(0.5);
        self.status.as(gtk.Widget).setHexpand(1);
        self.status.setEllipsize(.end);
        self.status.setMaxWidthChars(26);
        self.setStatus("");
        card.append(self.status.as(gtk.Widget));

        // The base belongs to Programmer mode, so it lives with the keypad it controls
        // rather than in the options line. Centered and not expanding, it takes only the
        // width of its labels. Same linked pills as the mode selector: all four bases
        // are visible at once, so switching is one click rather than a popover.
        const base_row = w.row(0);
        const base_widget = base_row.as(gtk.Widget);
        base_widget.addCssClass("linked");
        base_widget.setHalign(.center);
        base_widget.setVisible(0);
        // Card spacing is uniform, so the extra room between the base and the keys is
        // the row's own margin: tight under the display, clear air above the keypad.
        base_widget.setMarginBottom(8);
        w.name(base_widget, "Base");
        var anchor: ?(*gtk.ToggleButton) = null;
        for (base_names, 0..) |label, index| {
            const segment = w.pill(label, base_values[index] == self.base);
            segment.as(gtk.Widget).setTooltipText(label);
            w.name(segment.as(gtk.Widget), label);
            noTabFocus(segment.as(gtk.Widget));
            if (anchor) |first| segment.setGroup(first) else anchor = segment;
            self.base_pills[index] = segment;
            _ = gtk.Button.signals.clicked.connect(segment.as(gtk.Button), *App, basePicked, self, .{});
            base_row.append(segment.as(gtk.Widget));
        }
        self.base_row = base_widget;
        card.append(base_widget);

        card.as(gtk.Widget).setValign(.fill);
        card.as(gtk.Widget).setVexpand(1);

        const grid = w.column(6);
        grid.as(gtk.Widget).setVexpand(1);
        self.basic_grid = keypadGrid(self, &keypad.basic_keypad);
        self.sci_grid = keypadGrid(self, &keypad.sci_keypad);
        self.prog_grid = keypadGrid(self, &keypad.prog_keypad);
        grid.append(self.prog_grid.?.as(gtk.Widget));
        grid.append(self.sci_grid.?.as(gtk.Widget));
        grid.append(self.basic_grid.?.as(gtk.Widget));
        card.append(grid.as(gtk.Widget));

        self.calc_card = card.as(gtk.Widget);
        return self.calc_card.?;
    }

    fn buildUnitsCard(self: *App) *gtk.Widget {
        const card = w.card();
        const widget = card.as(gtk.Widget);
        widget.setValign(.fill);
        widget.setVexpand(1);

        const cat_names = [_:null]?[*:0]const u8{
            units.name(.length), units.name(.area),        units.name(.volume), units.name(.mass),
            units.name(.speed),  units.name(.temperature), units.name(.time),   units.name(.data),
            units.name(.angle),  units.name(.pressure),    units.name(.energy), units.name(.power),
        };
        const cat_dropdown = gtk.DropDown.newFromStrings(@ptrCast(&cat_names));
        w.name(cat_dropdown.as(gtk.Widget), "Category");
        cat_dropdown.as(gtk.Widget).setHexpand(0);
        // Content-width instead of fill, so the select is only as long as the longest
        // category name rather than the whole card.
        cat_dropdown.as(gtk.Widget).setHalign(.center);
        cat_dropdown.as(gtk.Widget).addCssClass("pearl-select");
        self.unit_cat = cat_dropdown;
        _ = gobject.Object.signals.notify.connect(cat_dropdown.as(gobject.Object), *App, unitCatChanged, self, .{ .detail = "selected" });
        card.append(cat_dropdown.as(gtk.Widget));

        const from_list = gtk.StringList.new(null);
        const to_list = gtk.StringList.new(null);
        self.unit_from_list = from_list;
        self.unit_to_list = to_list;
        const from_dropdown = gtk.DropDown.new(from_list.as(gio.ListModel), null);
        const to_dropdown = gtk.DropDown.new(to_list.as(gio.ListModel), null);
        w.name(from_dropdown.as(gtk.Widget), "From unit");
        w.name(to_dropdown.as(gtk.Widget), "To unit");
        for ([_]*gtk.DropDown{ from_dropdown, to_dropdown }) |dropdown| {
            // Content-width like the category select; both models hold the same category's
            // names, so the two selects end up the same width and the strip reads even.
            dropdown.as(gtk.Widget).addCssClass("pearl-select");
        }
        self.unit_from = from_dropdown;
        self.unit_to = to_dropdown;
        _ = gobject.Object.signals.notify.connect(from_dropdown.as(gobject.Object), *App, unitPairChanged, self, .{ .detail = "selected" });
        _ = gobject.Object.signals.notify.connect(to_dropdown.as(gobject.Object), *App, unitPairChanged, self, .{ .detail = "selected" });

        const values = w.row(10);
        const quantity = gtk.Entry.new();
        quantity.setMaxLength(core.input_limit);
        quantity.as(gtk.Editable).setWidthChars(units_entry_width_chars);
        quantity.as(gtk.Editable).setAlignment(0.5);
        quantity.as(gtk.Widget).addCssClass("pearl-display");
        quantity.as(gtk.Widget).setHexpand(1);
        w.name(quantity.as(gtk.Widget), "Quantity");
        _ = gtk.Entry.signals.activate.connect(quantity, *App, entered, self, .{});
        _ = gtk.Editable.signals.changed.connect(quantity.as(gtk.Editable), *App, unitsLive, self, .{});
        self.addKeyFilter(quantity.as(gtk.Widget));
        self.units_entry = quantity;
        values.append(quantity.as(gtk.Widget));

        const output = gtk.Entry.new();
        output.setMaxLength(core.input_limit);
        output.as(gtk.Editable).setWidthChars(units_entry_width_chars);
        output.as(gtk.Editable).setEditable(0);
        output.as(gtk.Editable).setAlignment(0.5);
        output.as(gtk.Widget).addCssClass("pearl-display");
        output.as(gtk.Widget).setHexpand(1);
        w.name(output.as(gtk.Widget), "Result");
        self.units_output = output;
        values.append(output.as(gtk.Widget));
        card.append(values.as(gtk.Widget));

        // Space either side of the swap, so it reads as its own control between the two
        // selects rather than being welded into the strip.
        const selects = w.row(10);
        const selects_widget = selects.as(gtk.Widget);
        selects_widget.setHalign(.center);
        w.name(selects_widget, "Units");

        const swap = w.wrappingButton(swap_glyph);
        swap.as(gtk.Widget).setTooltipText("Swap");
        w.name(swap.as(gtk.Widget), "Swap");
        noTabFocus(swap.as(gtk.Widget));
        swap.as(gtk.Widget).setValign(.fill);
        _ = gtk.Button.signals.clicked.connect(swap, *App, swapUnits, self, .{});

        selects.append(from_dropdown.as(gtk.Widget));
        selects.append(swap.as(gtk.Widget));
        selects.append(to_dropdown.as(gtk.Widget));
        card.append(selects_widget);

        self.units_status = w.label("", "pearl-secondary");
        self.units_status.?.setXalign(0.5);
        self.units_status.?.as(gtk.Widget).setHexpand(1);
        self.units_status.?.setEllipsize(.end);
        self.units_status.?.setMaxWidthChars(26);
        self.setUnitsStatus("");
        card.append(self.units_status.?.as(gtk.Widget));

        const open = units.defaults(.length);
        self.syncUnitSelectors(.length, open.from, open.to);
        widget.setVisible(0);
        self.units_card = widget;
        return widget;
    }

    fn buildHistoryPanel(self: *App) *gtk.Widget {
        const page = w.column(10);
        const widget = page.as(gtk.Widget);
        widget.addCssClass("pearl-card");
        widget.setValign(.fill);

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
        self.list.setActivateOnSingleClick(1);
        _ = gtk.ListBox.signals.row_activated.connect(self.list, *App, rowActivated, self, .{});

        const scroll = gtk.ScrolledWindow.new();
        scroll.setPolicy(.never, .automatic);
        scroll.setPropagateNaturalHeight(1);
        scroll.setChild(self.list.as(gtk.Widget));
        const capped = measure.boundedColumn(0, layout.history_panel_height, false, scroll.as(gtk.Widget));
        capped.setVexpand(1);
        page.append(capped);
        widget.setVisible(0);
        self.history_panel = widget;

        const host = w.clamp(history_panel_width, widget);
        self.history_host = host.as(gtk.Widget);
        return self.history_host.?;
    }

    fn applyTheme(self: *App, snap: decode.Snapshot) void {
        self.style.setPalette(decode.scope(snap.variant), snap.palette);
        self.style.refresh();
        if (self.window) |window| {
            const widget = window.as(gtk.Widget);
            self.style.apply(widget);
            // Density rides Pearl's component CSS through the scoped class.
            const density = decode.densityClass(snap.density);
            if (density) |class| widget.addCssClass(class) else widget.removeCssClass("pearl-compact");
        }
        self.fitWindow();
    }

    fn refreshAppearance(self: *App) void {
        const alloc = self.appearance_arena.allocator();
        const snapshot = decode.snapshot(alloc);
        decode.validatePalette(snapshot.palette) catch |err| {
            log.warn("event=appearance-rejected error={s}", .{@errorName(err)});
            return;
        };
        self.snapshot = snapshot;
        self.applyTheme(snapshot);
        self.applyFont();
    }

    fn applyFont(self: *App) void {
        const alloc = self.arena.allocator();
        const current = decode.scope(self.snapshot.variant);
        const base = decode.scopedCss(alloc, "", current, self.snapshot.palette) catch return;
        var css: [:0]const u8 = base;
        const font = if (self.snapshot.font.len > 0) self.snapshot.font else (fallback.gtkFont() orelse "");
        if (font.len > 0) {
            const quoted = std.json.Stringify.valueAlloc(alloc, self.snapshot.font, .{}) catch return;
            const size = if (self.snapshot.font_size > 0) self.snapshot.font_size else 14;
            const sheet = if (self.snapshot.reduced_motion) std.fmt.allocPrintSentinel(alloc, "{s}\n.{s} * {{ font-family: {s}; font-size: {d}px; transition-duration: 0ms; animation-duration: 0ms; }}", .{ base, current, quoted, size }, 0) else std.fmt.allocPrintSentinel(alloc, "{s}\n.{s} * {{ font-family: {s}; font-size: {d}px; }}", .{ base, current, quoted, size }, 0);
            css = sheet catch return;
        }
        if (decode.tokensSheet(alloc, self.snapshot)) |tokens| css = std.fmt.allocPrintSentinel(alloc, "{s}\n{s}", .{ css, tokens }, 0) catch css;
        self.font_provider.loadFromData(css, -1);
    }

    fn fillUnitLists(self: *App) void {
        const from_list = self.unit_from_list orelse return;
        const to_list = self.unit_to_list orelse return;
        const alloc = self.arena.allocator();
        const table = units.unitsOf(self.category);
        // The additions are a null-terminated array, so the buffer is sized to
        // the table plus its terminator rather than a fixed guess.
        const names = alloc.alloc(?[*:0]const u8, table.len + 1) catch return;
        for (table, 0..) |unit, position| names[position] = unit.symbol;
        names[table.len] = null;
        const additions: [*]const [*:0]const u8 = @ptrCast(names);
        from_list.splice(0, from_list.as(gio.ListModel).getNItems(), additions);
        to_list.splice(0, to_list.as(gio.ListModel).getNItems(), additions);
    }

    fn syncUnitSelectors(self: *App, category: units.Category, from: usize, to: usize) void {
        self.category = category;
        self.from_unit = from;
        self.to_unit = to;
        self.syncing = true;
        defer self.syncing = false;
        self.fillUnitLists();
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
        const pair = units.defaults(category);
        self.syncUnitSelectors(category, pair.from, pair.to);
        if (self.mode == .units) self.clearUnitsBoxes();
    }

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
        if (self.mode == .units) self.refreshUnits();
    }

    fn unitsLive(editable: *gtk.Editable, self: *App) callconv(.c) void {
        if (self.mode != .units or self.syncing) return;
        // Filter first, so evaluation only ever sees characters this grammar can read.
        self.filterEntry(editable);
        self.refreshUnits();
    }

    fn swapUnits(_: *gtk.Button, self: *App) callconv(.c) void {
        const entry = self.units_entry orelse return;
        const table = units.unitsOf(self.category);
        if (self.from_unit >= table.len or self.to_unit >= table.len) return;
        const from = self.from_unit;
        const to = self.to_unit;
        self.syncUnitSelectors(self.category, to, from);
        if (units.rewriteSwap(std.mem.span(entry.as(gtk.Editable).getText()), self.category, from, to, self.arena.allocator())) |swapped| {
            self.syncing = true;
            defer self.syncing = false;
            entry.as(gtk.Editable).setText(self.z(swapped));
        }
        self.refreshUnits();
    }

    // clicked is read from the button that fired rather than from which segment is
    // active: the group clears the old segment after the new one reports, so a scan
    // for the active segment would find the one already in use. Pressing the segment
    // that is already selected turns it off, so it is put back before applying.
    fn modePicked(button: *gtk.Button, self: *App) callconv(.c) void {
        for (self.mode_pills, 0..) |pill, index| {
            const segment = pill orelse continue;
            if (segment.as(gtk.Button) != button) continue;
            if (segment.getActive() == 0) segment.setActive(1);
            // Selecting a mode starts a fresh line, so nothing from the mode being left
            // carries over. A history row is different: it recalls its own expression, so
            // it is not cleared here.
            self.setEntryText("");
            self.clearUnitsBoxes();
            self.applyMode(@fromBackingInt(@intCast(index)));
            return;
        }
    }

    fn historyToggled(button: *gtk.ToggleButton, self: *App) callconv(.c) void {
        const panel = self.history_panel orelse return;
        self.history_open = button.getActive() != 0;
        panel.setVisible(@intFromBool(self.history_open));
        show(self.history_host, self.panelShows());
        self.fitWindow();
    }

    // The host is only an anchor for the panel: while the panel is closed it shows
    // nothing and must take no space, otherwise the row puts a gap after it and the
    // window comes out wider than its content on the right side.
    fn panelShows(self: *App) bool {
        return self.history_open and self.mode != .units;
    }

    fn applyMode(self: *App, mode: core.Mode) void {
        self.mode = mode;
        const units_mode = mode == .units;
        show(self.basic_grid, mode != .programmer);
        show(self.sci_grid, mode == .scientific);
        show(self.prog_grid, mode == .programmer);
        show(self.calc_card, !units_mode);
        show(self.units_card, units_mode);
        show(self.base_row, mode == .programmer);
        show(self.history_toggle, !units_mode);
        show(self.history_host, self.panelShows());
        self.syncModePills(mode);
        self.applyBase();
        self.setStatus("");
        if (units_mode) self.refreshUnits();
        self.fitWindow();
    }

    fn applyBase(self: *App) void {
        for (self.digit_keys.items) |key| {
            const usable = self.mode != .programmer or self.base.digit(key.c) != null;
            key.button.as(gtk.Widget).setSensitive(@intFromBool(usable));
        }
    }

    fn recordWidth(widget: ?(*gtk.Widget), field: *c_int) void {
        const part = widget orelse return;
        // A page that is not in view gives up its claim on the column, so the
        // window can return to the size of the page in view. The high-water mark
        // is kept only while the page is showing, so content within a page cannot
        // pull the edge back in.
        if (part.getVisible() == 0) {
            field.* = 0;
            return;
        }
        var min: c_int = 0;
        var nat: c_int = 0;
        part.measure(.horizontal, -1, &min, &nat, null, null);
        field.* = @max(field.*, nat);
    }

    fn fitWindow(self: *App) void {
        const window = self.window orelse return;
        const widget = window.as(gtk.Widget);
        App.recordWidth(self.options_area, &self.options_width);
        App.recordWidth(self.calc_card, &self.calc_page_width);
        App.recordWidth(self.units_card, &self.units_page_width);
        const parts = [_]c_int{ self.options_width, self.calc_page_width, self.units_page_width };
        const column = layout.columnWidth(&parts);
        if (self.calculator_column) |host| measure.setFloor(host.as(gobject.Object), column);
        var pmin: c_int = 0;
        var pnat: c_int = 0;
        var panel_visible = false;
        if (self.history_host) |host| {
            panel_visible = self.panelShows();
            host.measure(.horizontal, -1, &pmin, &pnat, null, null);
        }
        const width = layout.windowWidth(&parts, panel_visible, pnat);
        var hmin: c_int = 0;
        var hnat: c_int = 0;
        widget.measure(.vertical, width, &hmin, &hnat, null, null);
        window.setDefaultSize(width, layout.windowHeight(hnat));
        widget.queueResize();
    }

    fn syncModePills(self: *App, mode: core.Mode) void {
        self.syncing = true;
        defer self.syncing = false;
        for (self.mode_pills, 0..) |pill, index| {
            const segment = pill orelse continue;
            segment.setActive(@intFromBool(index == @backingInt(mode)));
        }
    }

    fn syncBase(self: *App, base: core.Base) void {
        for (self.base_pills, 0..) |pill, index| {
            const segment = pill orelse continue;
            segment.setActive(@intFromBool(base_values[index] == base));
        }
    }

    fn basePicked(button: *gtk.Button, self: *App) callconv(.c) void {
        for (self.base_pills, 0..) |pill, index| {
            const segment = pill orelse continue;
            if (segment.as(gtk.Button) != button) continue;
            if (segment.getActive() == 0) segment.setActive(1);
            self.base = base_values[index];
            self.applyBase();
            return;
        }
    }

    fn entryChanged(editable: *gtk.Editable, self: *App) callconv(.c) void {
        self.filterEntry(editable);
    }

    fn rowActivated(_: *gtk.ListBox, row: *gtk.ListBoxRow, self: *App) callconv(.c) void {
        const index: usize = @intCast(row.getIndex());
        const record = self.records.entryAt(index) orelse return;
        self.setEntryText(record.expression);
        self.setStatus("");
        self.applyMode(record.mode);
        if (record.mode == .programmer) self.syncBase(record.base);
    }

    fn entered(_: *gtk.Entry, self: *App) callconv(.c) void {
        self.complete();
    }

    fn keypadGrid(self: *App, entries: []const keypad.KeypadKey) *gtk.Widget {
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
        return grid.as(gtk.Widget);
    }

    fn addKey(self: *App, button: *gtk.Button, action: keypad.Action, token: [:0]const u8) void {
        noTabFocus(button.as(gtk.Widget));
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

fn appearanceChanged(context: *anyopaque) callconv(.c) void {
    const self: *App = @ptrCast(@alignCast(context));
    self.refreshAppearance();
}

fn windowClosed(_: *gtk.Window, self: *App) callconv(.c) c_int {
    monitor.Watch.stop(&self.watch);
    return 0; // not handled: let the window close normally
}

// Every visibility toggle goes through here: the widgets are stored as their
// concrete types for the signal handlers, so the cast happens once.
fn show(part: anytype, visible: bool) void {
    const widget = (part orelse return).as(gtk.Widget);
    widget.setVisible(@intFromBool(visible));
}

pub fn main() void {
    gtk.init();
    pearl.init();
    const display = gdk.Display.getDefault() orelse return;
    var style = pearl.Style.init(display);
    defer style.deinit();

    const provider = gtk.CssProvider.new();
    provider.loadFromData(local_css, -1);
    gtk.StyleContext.addProviderForDisplay(display, provider.as(gtk.StyleProvider), gtk.STYLE_PROVIDER_PRIORITY_USER + 2);
    defer gtk.StyleContext.removeProviderForDisplay(display, provider.as(gtk.StyleProvider));
    defer provider.unref();

    const font_provider = gtk.CssProvider.new();
    gtk.StyleContext.addProviderForDisplay(display, font_provider.as(gtk.StyleProvider), gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 2);
    defer gtk.StyleContext.removeProviderForDisplay(display, font_provider.as(gtk.StyleProvider));
    defer font_provider.unref();

    const app = gtk.Application.new("org.devario.Calc", .{ .non_unique = true });
    defer app.unref();
    var state: App = .{
        .app = app,
        .style = &style,
        .font_provider = font_provider,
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
