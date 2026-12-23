const std = @import("std");
const glib = @import("glib2");
const gio = @import("gio2");

const a = std.heap.c_allocator;

pub const Watch = struct {
    context: ?*anyopaque = null,
    changed: ?*const fn (*anyopaque) callconv(.c) void = null,
    path: ?[:0]const u8 = null,
    directory: ?[:0]const u8 = null,
    monitor: ?*gio.FileMonitor = null,

    pub fn bind(self: *Watch, path: []const u8, context: *anyopaque, handler: *const fn (*anyopaque) callconv(.c) void) !void {
        self.context = context;
        self.changed = handler;
        if (path.len == 0) return;
        self.path = try a.dupeSentinel(u8, path, 0);
        errdefer a.free(self.path.?);
        self.directory = try a.dupeSentinel(u8, std.fs.path.dirname(path) orelse return error.InvalidPath, 0);
        errdefer a.free(self.directory.?);
        const file = gio.File.newForPath(self.directory.?);
        defer file.unref();
        self.monitor = file.monitorDirectory(.{ .watch_moves = true }, null, null) orelse return;
        _ = gio.FileMonitor.signals.changed.connect(self.monitor.?, *Watch, event, self, .{});
    }

    pub fn stop(self: *Watch) void {
        if (self.monitor) |m| _ = m.cancel();
        if (self.path) |v| a.free(v);
        if (self.directory) |v| a.free(v);
        self.monitor = null;
        self.path = null;
        self.directory = null;
    }

    fn matches(file: *gio.File, path: []const u8) bool {
        const name = file.getPath() orelse return false;
        defer glib.free(name);
        return std.mem.eql(u8, std.mem.span(name), path);
    }

    fn event(_: *gio.FileMonitor, file: *gio.File, other: ?*gio.File, kind: gio.FileMonitorEvent, self: *Watch) callconv(.c) void {
        if (self.changed == null) return;
        switch (kind) {
            // Writers like g.fileSetContents save atomically: temp file then a
            // rename/move whose destination (`other`) is the watched path, so
            // the rename event itself must be accepted, not just its kinds.
            .changed, .changes_done_hint, .created, .moved, .renamed => {},
            else => return,
        }
        if (other) |o| {
            if (matches(o, self.path orelse "")) {
                self.changed.?(self.context.?);
                return;
            }
        }
        if (matches(file, self.path orelse "")) self.changed.?(self.context.?);
    }
};
