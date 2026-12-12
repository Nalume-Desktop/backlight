const std = @import("std");
const model = @import("model.zig");
const display = @import("display");
const logind = @import("logind");
const Io = std.Io;

pub const Writer = union(enum) {
    logind: [:0]const u8,
    direct,
    disabled,
};

pub fn read(dir: Io.Dir, io: Io) !model.Level {
    const current = try readNumber(dir, io, "brightness");
    const max = try readNumber(dir, io, "max_brightness");
    const actual = readNumber(dir, io, "actual_brightness") catch null;
    return model.Level.init(current, max, actual);
}

pub fn set(root: Io.Dir, dir: Io.Dir, io: Io, target: display.PanelTarget, writer: Writer, value: u32) !void {
    switch (writer) {
        .disabled => return error.WritesDisabled,
        .logind => |session| {
            // logind addresses the current device by name. Recheck it immediately before calling.
            const current = try display.openPanel(root, io, target);
            current.close(io);
            try logind.setBrightness(io, session, .{ .subsystem = "backlight", .device = target.name.slice(), .value = value });
        },
        .direct => {
            const file = dir.openFile(io, "brightness", .{ .mode = .write_only, .follow_symlinks = false }) catch |err| switch (err) {
                error.AccessDenied => return error.PermissionDenied,
                error.FileNotFound => return error.DeviceGone,
                else => return err,
            };
            defer file.close(io);
            var buf: [16]u8 = undefined;
            const text = try std.fmt.bufPrint(&buf, "{d}\n", .{value});
            // The kernel parses this value as a single sysfs write.
            try file.writeStreamingAll(io, text);
        },
    }
}

fn readNumber(dir: Io.Dir, io: Io, name: []const u8) !u32 {
    var buf: [32]u8 = undefined;
    const text = try dir.readFile(io, name, &buf);
    if (text.len == buf.len) return error.InvalidBrightness;
    return std.fmt.parseUnsigned(u32, std.mem.trim(u8, text, " \t\r\n"), 10) catch error.InvalidBrightness;
}
