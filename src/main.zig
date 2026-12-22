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
const log = std.log.scoped(.appearance);
const w = pearl.widgets;

const a = std.heap.c_allocator;

const Action = enum { append, equals, clear_entry, clear_all, backspace, clear_history };
const Key = struct { app: *App, action: Action, token: [:0]const u8 = "" };

const DigitKey = struct { button: *gtk.Button, c: u8 };

const min_window_width: c_int = layout.min_window_width;
const min_window_height: c_int = 480;
const titlebar_buffer: c_int = 12;
const body_margin: c_int = layout.body_margin;
const body_spacing: c_int = layout.body_spacing;

const history_panel_width: c_int = layout.history_panel_width;
const history_panel_height: c_int = 240;
const history_icon_symbol = "preferences-system-time-symbolic";

const units_icon_symbol = "object-flip-horizontal-symbolic";

const entry_css = "entry.pearl-display { font-size: 1.4em; min-height: 42px; padding: 0 12px; }\n";
const entry_width_chars: c_int = 26;

const units_entry_width_chars: c_int = 13;

const swap_glyph = "\u{21c4}";

const App = struct {
    app: *gtk.Application,
    variant: pearl.selection.Variant = .dark,
    snapshot: pearl.appearance.Snapshot = .{},
    watch: appearance.Watch = .{},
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
    dropdown: *gtk.DropDown = undefined,
    basic_grid: ?(*gtk.Grid) = null,
    sci_grid: ?(*gtk.Grid) = null,
    prog_grid: ?(*gtk.Grid) = null,
    digit_keys: std.ArrayListUnmanaged(DigitKey) = .empty,
    base_dropdown: ?(*gtk.DropDown) = null,
    category: units.Category = .length,
    from_unit: usize = 0,
    to_unit: usize = 0,
    last_mode: core.Mode = .basic,
    units_toggle: ?(*gtk.ToggleButton) = null,
    history_toggle: ?(*gtk.ToggleButton) = null,
    history_open: bool = false,
    history_host: ?(*gtk.Widget) = null,
    calculator_column: ?(*gtk.Widget) = null,
    options_row: ?(*gtk.Widget) = null,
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
        label.setText(self.z(text));
    }

    fn setStatus(self: *App, text: []const u8) void {
        self.setText(self.status, text);
    }

    fn setUnitsStatus(self: *App, text: []const u8) void {
        const label = self.units_status orelse return;
        self.setText(label, text);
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
            .diagnostic => |d| self.setUnitsStatus(diagnosticText(d)),
            .value => |value| {
                self.syncUnitSelectors(resolved.category, resolved.from, resolved.to);
                self.showUnitsValue(numberPart(value.text()));
                self.setUnitsStatus("");
            },
        }
    }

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
            .diagnostic => |d| {
                var buf: [128]u8 = undefined;
                const msg = std.fmt.bufPrint(&buf, "{s} at position {d}", .{ failureText(d.kind), d.position + 1 }) catch failureText(d.kind);
                self.setStatus(msg);
            },
            .value => |value| {
                const shown = value.text();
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
        const expression = w.label(self.z(record.expression), null);
        box.append(expression.as(gtk.Widget));
        const result = w.label(self.z(record.result), "pearl-secondary");
        box.append(result.as(gtk.Widget));
        if (record.mode == .programmer) box.append(w.label(baseText(record.base), "pearl-secondary").as(gtk.Widget));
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
        window.setDefaultSize(min_window_width, min_window_height);
        window.setResizable(0);
        self.variant = appearance.resolve(.dark, appearance.gtkPreference());
        self.snapshot = appearance.snapshot(self.appearance_arena.allocator());
        self.applyTheme(self.snapshot);
        self.applyFont();
        _ = gtk.Window.signals.close_request.connect(window.as(gtk.Window), *App, windowClosed, self, .{});
        _ = appearance.Watch.bind(&self.watch, appearance.paths(self.appearance_arena.allocator()).preferences, self, appearanceChanged) catch null;
        _ = appearance.Watch.bind(&self.watch, appearance.paths(self.appearance_arena.allocator()).publication, self, appearanceChanged) catch null;

        const body = w.column(body_spacing);
        body.as(gtk.Widget).setHexpand(1);
        body.as(gtk.Widget).setMarginTop(body_margin);
        body.as(gtk.Widget).setMarginBottom(body_margin);
        body.as(gtk.Widget).setMarginStart(body_margin);
        body.as(gtk.Widget).setMarginEnd(body_margin);

        const side_by_side = w.row(body_spacing);
        side_by_side.as(gtk.Widget).setVexpand(1);

        const calculator_column = w.column(body_spacing);
        calculator_column.as(gtk.Widget).setHexpand(1);
        calculator_column.as(gtk.Widget).setVexpand(1);
        const floored = minColumnWidth(layout.min_column_width, calculator_column.as(gtk.Widget));
        self.calculator_column = floored;
        side_by_side.append(floored);

        const options = w.row(body_spacing);
        options.as(gtk.Widget).setHalign(.fill);
        const names = [_:null]?[*:0]const u8{ "Basic", "Scientific", "Programmer" };
        const dropdown = gtk.DropDown.newFromStrings(@ptrCast(&names));
        w.name(dropdown.as(gtk.Widget), "Mode");
        dropdown.as(gtk.Widget).setHexpand(0);
        dropdown.as(gtk.Widget).setHalign(.start);
        self.dropdown = dropdown;
        _ = gobject.Object.signals.notify.connect(dropdown.as(gobject.Object), *App, modeChanged, self, .{ .detail = "selected" });
        options.append(dropdown.as(gtk.Widget));

        const base_names = [_:null]?[*:0]const u8{ "HEX", "DEC", "OCT", "BIN" };
        const base_dropdown = gtk.DropDown.newFromStrings(@ptrCast(&base_names));
        w.name(base_dropdown.as(gtk.Widget), "Base");
        base_dropdown.as(gtk.Widget).setHexpand(0);
        base_dropdown.as(gtk.Widget).setHalign(.start);
        base_dropdown.as(gtk.Widget).setVisible(0);
        self.base_dropdown = base_dropdown;
        _ = gobject.Object.signals.notify.connect(base_dropdown.as(gobject.Object), *App, baseChanged, self, .{ .detail = "selected" });
        options.append(base_dropdown.as(gtk.Widget));

        const units_toggle = w.pill("", false);
        units_toggle.as(gtk.Button).setChild(w.icon(units_icon_symbol).as(gtk.Widget));
        units_toggle.as(gtk.Widget).setTooltipText("Units");
        w.name(units_toggle.as(gtk.Widget), "Units");
        self.units_toggle = units_toggle;
        units_toggle.as(gtk.Widget).setHexpand(1);
        units_toggle.as(gtk.Widget).setHalign(.end);
        _ = gtk.ToggleButton.signals.toggled.connect(units_toggle, *App, unitsToggled, self, .{});
        options.append(units_toggle.as(gtk.Widget));

        const toggle = w.pill("", false);
        toggle.as(gtk.Button).setChild(w.icon(history_icon_symbol).as(gtk.Widget));
        toggle.as(gtk.Widget).setTooltipText("History");
        w.name(toggle.as(gtk.Widget), "History");
        toggle.as(gtk.Widget).setHalign(.end);
        self.history_toggle = toggle;
        _ = gtk.ToggleButton.signals.toggled.connect(toggle, *App, historyToggled, self, .{});
        options.append(toggle.as(gtk.Widget));
        self.options_row = options.as(gtk.Widget);
        calculator_column.append(options.as(gtk.Widget));

        const pages = w.column(10);
        pages.as(gtk.Widget).setHexpand(1);
        pages.as(gtk.Widget).setVexpand(1);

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
        keypad.append(self.prog_grid.?.as(gtk.Widget));
        keypad.append(self.sci_grid.?.as(gtk.Widget));
        keypad.append(self.basic_grid.?.as(gtk.Widget));
        card.append(keypad.as(gtk.Widget));
        pages.append(card.as(gtk.Widget));

        const units_card = w.card();
        units_card.as(gtk.Widget).setValign(.fill);
        units_card.as(gtk.Widget).setVexpand(1);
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

        const open = units.defaults(.length);
        self.syncUnitSelectors(.length, open.from, open.to);
        units_card.as(gtk.Widget).setVisible(0);
        self.units_card = units_card.as(gtk.Widget);
        pages.append(units_card.as(gtk.Widget));
        calculator_column.append(pages.as(gtk.Widget));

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

        self.applyMode(.basic);

        window.setChild(body.as(gtk.Widget));
        _ = entry.as(gtk.Widget).grabFocus();
        window.present();
        self.fitWindow();
    }

    fn applyTheme(self: *App, snapshot: pearl.appearance.Snapshot) void {
        self.variant = snapshot.variant;
        self.style.setPalette(appearance.scope(self.variant), snapshot.palette);
        self.style.refresh();
        if (self.window) |window| {
            const widget = window.as(gtk.Widget);
            self.style.apply(widget);
            // Density rides Pearl's component CSS through the scoped class.
            const density = appearance.densityClass(snapshot.density);
            if (density) |class| widget.addCssClass(class) else widget.removeCssClass("pearl-compact");
        }
        self.fitWindow();
    }

    fn refreshAppearance(self: *App) void {
        const alloc = self.appearance_arena.allocator();
        const snapshot = appearance.snapshot(alloc);
        pearl.theme.validate(snapshot.palette) catch |err| {
            log.warn("event=appearance-rejected error={s}", .{@errorName(err)});
            return;
        };
        self.snapshot = snapshot;
        self.applyTheme(snapshot);
        self.applyFont();
    }

    fn applyFont(self: *App) void {
        const alloc = self.arena.allocator();
        const current = appearance.scope(self.variant);
        const base = pearl.theme.scopedCss(alloc, "", current, self.snapshot.palette) catch return;
        var css: [:0]const u8 = base;
        const font = if (self.snapshot.font.len > 0) self.snapshot.font else (appearance.gtkFont() orelse "");
        if (font.len > 0) {
            const quoted = std.json.Stringify.valueAlloc(alloc, self.snapshot.font, .{}) catch return;
            const size = if (self.snapshot.font_size > 0) self.snapshot.font_size else 14;
            const sheet = if (self.snapshot.reduced_motion) std.fmt.allocPrintSentinel(alloc, "{s}\n.{s} * {{ font-family: {s}; font-size: {d}px; transition-duration: 0ms; animation-duration: 0ms; }}", .{ base, current, quoted, size }, 0) else std.fmt.allocPrintSentinel(alloc, "{s}\n.{s} * {{ font-family: {s}; font-size: {d}px; }}", .{ base, current, quoted, size }, 0);
            css = sheet catch return;
        }
        if (appearance.tokensSheet(alloc, self.snapshot)) |tokens| css = std.fmt.allocPrintSentinel(alloc, "{s}\n{s}", .{ css, tokens }, 0) catch css;
        self.font_provider.loadFromData(css, -1);
    }

    fn fillUnitLists(self: *App) void {
        const from_list = self.unit_from_list orelse return;
        const to_list = self.unit_to_list orelse return;
        const table = units.unitsOf(self.category);
        var names: [13]?[*:0]const u8 = undefined;
        for (table, 0..) |unit, position| names[position] = unit.symbol;
        names[table.len] = null;
        const additions: [*]const [*:0]const u8 = @ptrCast(&names);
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

    fn unitsLive(_: *gtk.Editable, self: *App) callconv(.c) void {
        if (self.mode != .units or self.syncing) return;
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

    fn unitsToggled(button: *gtk.ToggleButton, self: *App) callconv(.c) void {
        if (self.syncing) return;
        if (button.getActive() != 0) {
            self.last_mode = if (self.mode == .units) self.last_mode else self.mode;
            self.applyMode(.units);
            return;
        }
        const back = if (self.last_mode == .units) core.Mode.basic else self.last_mode;
        self.applyMode(back);
    }

    fn historyToggled(button: *gtk.ToggleButton, self: *App) callconv(.c) void {
        const panel = self.history_panel orelse return;
        self.history_open = button.getActive() != 0;
        panel.setVisible(@intFromBool(self.history_open));
        self.fitWindow();
    }

    fn applyMode(self: *App, mode: core.Mode) void {
        self.mode = mode;
        const units_mode = mode == .units;
        self.basic_grid.?.as(gtk.Widget).setVisible(@intFromBool(mode != .programmer));
        self.sci_grid.?.as(gtk.Widget).setVisible(@intFromBool(mode == .scientific));
        self.prog_grid.?.as(gtk.Widget).setVisible(if (mode == .programmer) 1 else 0);
        if (self.calc_card) |card| card.setVisible(@intFromBool(!units_mode));
        if (self.units_card) |card| card.setVisible(@intFromBool(units_mode));
        if (self.base_dropdown) |dropdown| dropdown.as(gtk.Widget).setVisible(@intFromBool(mode == .programmer));
        self.dropdown.as(gtk.Widget).setVisible(@intFromBool(!units_mode));
        if (self.history_toggle) |toggle| toggle.as(gtk.Widget).setVisible(@intFromBool(!units_mode));
        if (self.history_host) |host| host.setVisible(@intFromBool(!units_mode));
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

    fn applyBase(self: *App) void {
        for (self.digit_keys.items) |key| {
            const usable = self.mode != .programmer or self.base.digit(key.c) != null;
            key.button.as(gtk.Widget).setSensitive(@intFromBool(usable));
        }
    }

    fn recordWidth(widget: ?(*gtk.Widget), field: *c_int) void {
        const part = widget orelse return;
        if (part.getVisible() == 0) return;
        var min: c_int = 0;
        var nat: c_int = 0;
        part.measure(.horizontal, -1, &min, &nat, null, null);
        field.* = @max(field.*, nat);
    }

    fn fitWindow(self: *App) void {
        const window = self.window orelse return;
        const widget = window.as(gtk.Widget);
        App.recordWidth(self.options_row, &self.options_width);
        App.recordWidth(self.calc_card, &self.calc_page_width);
        App.recordWidth(self.units_card, &self.units_page_width);
        const parts = [_]c_int{ self.options_width, self.calc_page_width, self.units_page_width };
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

    fn syncDropdown(self: *App, mode: core.Mode) void {
        self.syncing = true;
        defer self.syncing = false;
        if (mode == .units) return;
        self.dropdown.setSelected(switch (mode) {
            .basic => 0,
            .scientific => 1,
            .programmer => 2,
            .units => unreachable,
        });
    }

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

    fn rowActivated(_: *gtk.ListBox, row: *gtk.ListBoxRow, self: *App) callconv(.c) void {
        const index: usize = @intCast(row.getIndex());
        const record = self.records.entryAt(index) orelse return;
        self.setEntryText(record.expression);
        self.setStatus("");
        self.applyMode(record.mode);
        self.syncDropdown(record.mode);
        if (record.mode == .programmer) self.syncBase(record.base);
    }

    fn entered(_: *gtk.Entry, self: *App) callconv(.c) void {
        self.complete();
    }

    const KeypadKey = struct {
        label: [:0]const u8,
        token: [:0]const u8,
        action: Action,
        column: c_int,
        row: c_int,
        width: c_int = 1,
        digit: ?u8 = null,
    };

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

fn scope(variant: pearl.selection.Variant) [:0]const u8 {
    return appearance.scope(variant);
}

fn appearanceChanged(context: *anyopaque) callconv(.c) void {
    const self: *App = @ptrCast(@alignCast(context));
    self.refreshAppearance();
}

fn windowClosed(_: *gtk.Window, self: *App) callconv(.c) c_int {
    appearance.Watch.stop(&self.watch);
    return 0; // not handled: let the window close normally
}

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

fn diagnosticText(d: core.Diagnostic) []const u8 {
    var buf: [128]u8 = undefined;
    return std.fmt.bufPrint(&buf, "{s} at position {d}", .{ failureText(d.kind), d.position + 1 }) catch failureText(d.kind);
}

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
