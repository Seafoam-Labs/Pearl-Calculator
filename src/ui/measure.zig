const gtk = @import("gtk4");
const gobject = @import("gobject2");
const pearl = @import("../pearl.zig");
const w = pearl.widgets;

const floor_key = "pearl-floor-minimum";
const cap_key = "pearl-natural-cap";

fn intData(host: *gobject.Object, key: [*:0]const u8) c_int {
    const data = host.getData(key) orelse return 0;
    return @intCast(@intFromPtr(data));
}

fn setIntData(host: *gobject.Object, key: [*:0]const u8, value: c_int) void {
    host.setData(key, @ptrFromInt(@as(usize, @intCast(value))));
}

pub fn setFloor(host: *gobject.Object, minimum: c_int) void {
    setIntData(host, floor_key, minimum);
}

// One wrapper that either floors the natural width (the calculator column) or
// caps the natural height (the history panel); a zero bound means unbounded.
pub fn boundedColumn(floor: c_int, cap: c_int, expand: bool, child: *gtk.Widget) *gtk.Widget {
    const Layout = struct {
        fn mode(_: *gtk.Widget) callconv(.c) gtk.SizeRequestMode {
            return .height_for_width;
        }
        fn measure(host: *gtk.Widget, orientation: gtk.Orientation, for_size: c_int, minimum: *c_int, natural: *c_int, minimum_baseline: *c_int, natural_baseline: *c_int) callconv(.c) void {
            minimum.* = 0;
            natural.* = 0;
            minimum_baseline.* = -1;
            natural_baseline.* = -1;
            const inner = host.getFirstChild() orelse return;
            if (inner.getVisible() == 0) return;
            const floor_bound = intData(host.as(gobject.Object), floor_key);
            if (floor_bound > 0) {
                inner.measure(orientation, for_size, minimum, natural, null, null);
                if (orientation == .horizontal) natural.* = @max(natural.*, floor_bound);
                return;
            }
            inner.measure(orientation, for_size, minimum, natural, minimum_baseline, natural_baseline);
            const cap_bound = intData(host.as(gobject.Object), cap_key);
            if (orientation == .vertical and cap_bound > 0) natural.* = @max(minimum.*, @min(natural.*, cap_bound));
        }
        fn allocate(host: *gtk.Widget, available: c_int, height: c_int, baseline: c_int) callconv(.c) void {
            const inner = host.getFirstChild() orelse return;
            if (inner.getVisible() == 0) return;
            const area: gtk.Allocation = .{ .f_x = 0, .f_y = 0, .f_width = available, .f_height = height };
            inner.sizeAllocate(&area, baseline);
        }
    };

    const host = w.column(0);
    setIntData(host.as(gobject.Object), floor_key, floor);
    setIntData(host.as(gobject.Object), cap_key, cap);
    if (expand) {
        host.as(gtk.Widget).setHexpand(1);
        host.as(gtk.Widget).setVexpand(1);
    }
    host.as(gtk.Widget).setLayoutManager(gtk.CustomLayout.new(Layout.mode, Layout.measure, Layout.allocate).as(gtk.LayoutManager));
    host.append(child);
    return host.as(gtk.Widget);
}
