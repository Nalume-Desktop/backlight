const std = @import("std");
const model = @import("model.zig");
const panel = @import("panel.zig");
const ddc = @import("ddc.zig");
const logind = @import("logind");
const Io = std.Io;

pub const Level = model.Level;
const display = @import("display");
pub const WriteResult = model.WriteResult;
pub const PanelWriter = panel.Writer;

pub const Options = struct {
    paths: display.Paths = .{},
    panel_writer: PanelWriter = .{ .logind = logind.self_session },
    enable_ddc: bool = true,
    ddc_library_path: ?[]const u8 = null,
};

/// Synchronous brightness access. Run DDC operations on a background worker in GUI applications.
/// Options and their strings are borrowed and must remain valid for the lifetime of this value.
pub const Backlight = struct {
    io: Io,
    options: Options = .{},

    fn openRoot(self: Backlight, target: display.BrightnessTarget) !Io.Dir {
        if (target == .ddc and !self.options.enable_ddc) return error.DdcDisabled;
        const path = switch (target) {
            .panel => self.options.paths.backlight,
            .ddc => self.options.paths.drm,
        };
        return Io.Dir.cwd().openDir(self.io, path, .{});
    }

    pub fn read(self: Backlight, id: display.BrightnessTarget) !Level {
        return self.operate(id, .read, {});
    }

    pub fn setRaw(self: Backlight, id: display.BrightnessTarget, value: u32) !WriteResult {
        return self.operate(id, .write, .{ .raw = value });
    }

    pub fn setPercent(self: Backlight, id: display.BrightnessTarget, value: u8) !WriteResult {
        return self.operate(id, .write, .{ .percent = value });
    }

    const Target = union(enum) {
        raw: u32,
        percent: u8,

        fn resolve(self: Target, level: Level) !u32 {
            switch (self) {
                .raw => |value| return if (value <= level.max) value else error.InvalidBrightness,
                .percent => |value| return level.fromPercent(value),
            }
        }
    };
    const Operation = enum { read, write };
    fn operate(self: Backlight, id: display.BrightnessTarget, comptime operation: Operation, target: if (operation == .write) Target else void) !if (operation == .read) Level else WriteResult {
        const root = self.openRoot(id) catch |err| switch (err) {
            error.FileNotFound, error.NotDir => return error.DeviceGone,
            else => return err,
        };
        defer root.close(self.io);
        switch (id) {
            .panel => |device| {
                const dir = try display.openPanel(root, self.io, device);
                defer dir.close(self.io);
                const level = try panel.read(dir, self.io);
                if (operation == .read) return level;
                const value = try target.resolve(level);
                try panel.set(root, dir, self.io, device, self.options.panel_writer, value);
                const current = display.openPanel(root, self.io, device) catch |err| return .{ .unverified = err };
                defer current.close(self.io);
                return WriteResult.verify(panel.read(current, self.io), value);
            },
            .ddc => |device| {
                const lease = try ddc.Lease.acquire(self.io, self.options.ddc_library_path);
                defer lease.release();
                const handle = try lease.open(root, device);
                defer lease.close(handle);
                const level = try lease.read(handle);
                if (operation == .read) return level;
                const value = try target.resolve(level);
                try lease.set(root, device, handle, @intCast(value));
                display.validateDdc(root, self.io, device) catch |err| return .{ .unverified = err };
                return WriteResult.verify(lease.read(handle), value);
            },
        }
    }
};

test {
    _ = model;
}
