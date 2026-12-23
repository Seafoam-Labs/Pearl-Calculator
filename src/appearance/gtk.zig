const std = @import("std");
const gobject = @import("gobject2");

pub fn gtkPreference() ?bool {
    const settings = gtkSettings() orelse return null;
    var value = std.mem.zeroes(gobject.Value);
    _ = value.init(gobject.typeFromName("gboolean"));
    defer value.unset();
    settings.as(gobject.Object).getProperty("gtk-application-prefer-dark-theme", &value);
    return value.getBoolean() != 0;
}

pub fn gtkFont() ?[]const u8 {
    const settings = gtkSettings() orelse return null;
    var value = std.mem.zeroes(gobject.Value);
    _ = value.init(gobject.typeFromName("gchararray"));
    defer value.unset();
    settings.as(gobject.Object).getProperty("gtk-font-name", &value);
    const text = value.getString() orelse return null;
    return std.mem.span(text);
}

fn gtkSettings() ?*gobject.Object {
    const settings = @import("gtk4").Settings.getDefault() orelse return null;
    return settings.as(gobject.Object);
}
