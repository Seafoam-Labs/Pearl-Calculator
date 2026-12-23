//! Calculator-owned bindings to the installed libpearl-1 shared library.
const gtk = @import("gtk4");
const gdk = @import("gdk4");

const PearlStr = extern struct { ptr: [*]const u8, len: usize };
const PearlPalette = extern struct {
    surface: PearlStr,
    low: PearlStr,
    container: PearlStr,
    high: PearlStr,
    text: PearlStr,
    secondary: PearlStr,
    primary: PearlStr,
    on_primary: PearlStr,
    primary_container: PearlStr,
    on_container: PearlStr,
    outline: PearlStr,
    error_color: PearlStr,
    error_container: PearlStr,
};
const PearlStyle = opaque {};

extern fn pearl_init() void;
extern fn pearl_style_init(display: *gdk.Display) *PearlStyle;
extern fn pearl_style_provider(handle: *PearlStyle) *gtk.CssProvider;
extern fn pearl_style_refresh(handle: *PearlStyle) void;
extern fn pearl_style_apply(handle: *PearlStyle, widget: *gtk.Widget) void;
extern fn pearl_style_set_palette(handle: *PearlStyle, new_scope: [*:0]const u8, palette: PearlPalette) void;
extern fn pearl_style_deinit(handle: ?*PearlStyle) void;
extern fn pearl_label(text: [*:0]const u8, class: ?[*:0]const u8) *gtk.Label;
extern fn pearl_column(spacing: c_int) *gtk.Box;
extern fn pearl_row(spacing: c_int) *gtk.Box;
extern fn pearl_wrapping_button(text: [*:0]const u8) *gtk.Button;
extern fn pearl_name(widget: *gtk.Widget, text: [*:0]const u8) void;
extern fn pearl_icon(symbol: [*:0]const u8) *gtk.Image;
extern fn pearl_icon_button(symbol: [*:0]const u8, tooltip: [*:0]const u8) *gtk.Button;
extern fn pearl_card() *gtk.Box;
extern fn pearl_clamp(maximum: c_int, child: *gtk.Widget) *gtk.Widget;
extern fn pearl_pill(text: [*:0]const u8, active: bool) *gtk.ToggleButton;

pub fn init() void {
    pearl_init();
}

fn toPalette(p: anytype) PearlPalette {
    const S = struct {
        fn f(v: []const u8) PearlStr {
            return .{ .ptr = v.ptr, .len = v.len };
        }
    }.f;
    return .{
        .surface = S(@field(p, "surface")),
        .low = S(@field(p, "low")),
        .container = S(@field(p, "container")),
        .high = S(@field(p, "high")),
        .text = S(@field(p, "text")),
        .secondary = S(@field(p, "secondary")),
        .primary = S(@field(p, "primary")),
        .on_primary = S(@field(p, "on_primary")),
        .primary_container = S(@field(p, "primary_container")),
        .on_container = S(@field(p, "on_container")),
        .outline = S(@field(p, "outline")),
        .error_color = S(@field(p, "error_color")),
        .error_container = S(@field(p, "error_container")),
    };
}

pub const Style = struct {
    display: *gdk.Display,
    provider: *gtk.CssProvider,
    scope: [:0]const u8 = "pearl-dark",
    handle: *PearlStyle,

    pub fn init(display: *gdk.Display) Style {
        const handle = pearl_style_init(display);
        return .{ .display = display, .provider = pearl_style_provider(handle), .handle = handle };
    }
    pub fn refresh(self: *Style) void {
        pearl_style_refresh(self.handle);
    }
    pub fn apply(self: *Style, widget: *gtk.Widget) void {
        pearl_style_apply(self.handle, widget);
    }
    pub fn setPalette(self: *Style, new_scope: [:0]const u8, palette: anytype) void {
        self.scope = new_scope;
        pearl_style_set_palette(self.handle, new_scope, toPalette(palette));
    }
    pub fn deinit(self: *Style) void {
        pearl_style_deinit(self.handle);
    }
};

pub const widgets = struct {
    pub fn label(text: [*:0]const u8, class: ?[*:0]const u8) *gtk.Label {
        return pearl_label(text, class);
    }
    pub fn column(spacing: c_int) *gtk.Box {
        return pearl_column(spacing);
    }
    pub fn row(spacing: c_int) *gtk.Box {
        return pearl_row(spacing);
    }
    pub fn wrappingButton(text: [*:0]const u8) *gtk.Button {
        return pearl_wrapping_button(text);
    }
    pub fn name(widget: *gtk.Widget, text: [*:0]const u8) void {
        pearl_name(widget, text);
    }
    pub fn icon(symbol: [*:0]const u8) *gtk.Image {
        return pearl_icon(symbol);
    }
    pub fn iconButton(symbol: [*:0]const u8, tooltip: [*:0]const u8) *gtk.Button {
        return pearl_icon_button(symbol, tooltip);
    }
    pub fn card() *gtk.Box {
        return pearl_card();
    }
    pub fn clamp(comptime maximum: c_int, child: *gtk.Widget) *gtk.Widget {
        return pearl_clamp(maximum, child);
    }
    pub fn pill(text: [*:0]const u8, active: bool) *gtk.ToggleButton {
        return pearl_pill(text, active);
    }
};
