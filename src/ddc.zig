const std = @import("std");
const model = @import("model.zig");
const display = @import("display");
const Io = std.Io;
const Handle = *anyopaque;
const Version = extern struct { major: u8, minor: u8, micro: u8 };
const Value = extern struct { max_hi: u8, max_lo: u8, current_hi: u8, current_lo: u8 };
// Stable public DDCA_Display_Info prefix for libddcutil.so.5.
const DisplayInfo = extern struct {
    marker: [4]u8,
    display_number: c_int,
    io_mode: c_int,
    bus: c_int,
    usb_bus: c_int,
    usb_device: c_int,
    manufacturer: [4]u8,
    model_name: [14]u8,
    serial: [14]u8,
    product_code: u16,
    edid: [128]u8,
};
const brightness_code = 0x10;
pub const soname = "libddcutil.so.5";
const Api = struct {
    ddca_ddcutil_version: *const fn () callconv(.c) Version,
    ddca_init: *const fn ([*:0]const u8, c_int, c_uint) callconv(.c) c_int,
    ddca_redetect_displays: *const fn () callconv(.c) c_int,
    ddca_create_busno_display_identifier: *const fn (c_int, *?Handle) callconv(.c) c_int,
    ddca_free_display_identifier: *const fn (Handle) callconv(.c) c_int,
    ddca_get_display_ref: *const fn (Handle, *?Handle) callconv(.c) c_int,
    ddca_get_display_info: *const fn (Handle, *?*DisplayInfo) callconv(.c) c_int,
    ddca_free_display_info: *const fn (*DisplayInfo) callconv(.c) void,
    ddca_open_display2: *const fn (Handle, bool, *?Handle) callconv(.c) c_int,
    ddca_close_display: *const fn (Handle) callconv(.c) c_int,
    ddca_get_non_table_vcp_value: *const fn (Handle, u8, *Value) callconv(.c) c_int,
    ddca_set_non_table_vcp_value2: *const fn (Handle, u8, u8, u8) callconv(.c) c_int,
};
const Runtime = struct {
    library: std.DynLib,
    api: Api,
    initialized: bool,
    requested_path: [std.fs.max_path_bytes]u8,
    path_len: usize,
};
var mutex: Io.Mutex = .init;
var runtime: ?Runtime = null;

pub const Lease = struct {
    api: *const Api,
    io: Io,

    pub fn acquire(io: Io, path: ?[]const u8) !Lease {
        const requested = path orelse soname;
        if (requested.len >= std.fs.max_path_bytes or std.mem.indexOfScalar(u8, requested, 0) != null or
            (path != null and !std.fs.path.isAbsolute(requested))) return error.InvalidLibraryPath;
        mutex.lockUncancelable(io);
        errdefer mutex.unlock(io);
        if (runtime == null) runtime = try load(requested);
        const instance = &runtime.?;
        if (!instance.initialized) return error.DdcInitializationFailed;
        if (path != null and !std.mem.eql(u8, requested, instance.requested_path[0..instance.path_len]))
            return error.DdcLibraryAlreadyLoaded;
        return .{ .api = &instance.api, .io = io };
    }

    pub fn release(self: Lease) void {
        mutex.unlock(self.io);
    }

    pub fn open(self: Lease, root: Io.Dir, target: display.DdcTarget) !Handle {
        try display.validateDdc(root, self.io, target);
        return self.openDetected(root, target) catch |err| switch (err) {
            error.DeviceGone, error.DdcDisplayUnavailable => {
                try display.validateDdc(root, self.io, target);
                try check(self.api.ddca_redetect_displays());
                return self.openDetected(root, target);
            },
            else => return err,
        };
    }

    fn openDetected(self: Lease, root: Io.Dir, target: display.DdcTarget) !Handle {
        var identifier: ?Handle = null;
        try check(self.api.ddca_create_busno_display_identifier(target.bus, &identifier));
        const selector = identifier orelse return error.DdcOperationFailed;
        defer _ = self.api.ddca_free_display_identifier(selector);
        var display_ref: ?Handle = null;
        try check(self.api.ddca_get_display_ref(selector, &display_ref));
        const reference = display_ref orelse return error.DeviceGone;
        var info: ?*DisplayInfo = null;
        try check(self.api.ddca_get_display_info(reference, &info));
        const record = info orelse return error.DdcOperationFailed;
        defer self.api.ddca_free_display_info(record);
        if (!std.mem.eql(u8, &record.marker, "DDIN")) return error.DdcIncompatibleAbi;
        if (record.io_mode != 0 or record.bus != target.bus or
            !std.mem.eql(u8, &record.edid, &target.edid)) return error.DeviceGone;
        var handle: ?Handle = null;
        try check(self.api.ddca_open_display2(reference, false, &handle));
        const opened = handle orelse return error.DdcOperationFailed;
        errdefer self.close(opened);
        try display.validateDdc(root, self.io, target);
        return opened;
    }

    pub fn close(self: Lease, handle: Handle) void {
        _ = self.api.ddca_close_display(handle);
    }

    pub fn read(self: Lease, handle: Handle) !model.Level {
        var value: Value = undefined;
        try check(self.api.ddca_get_non_table_vcp_value(handle, brightness_code, &value));
        const max = (@as(u16, value.max_hi) << 8) | value.max_lo;
        const current = (@as(u16, value.current_hi) << 8) | value.current_lo;
        return model.Level.init(current, max, null);
    }

    pub fn set(self: Lease, root: Io.Dir, target: display.DdcTarget, handle: Handle, value: u16) !void {
        try display.validateDdc(root, self.io, target);
        try check(self.api.ddca_set_non_table_vcp_value2(handle, brightness_code, @truncate(value >> 8), @truncate(value)));
    }
};

fn load(path: []const u8) !Runtime {
    var lib = std.DynLib.open(path) catch return error.DdcLibraryUnavailable;
    errdefer lib.close();
    var api: Api = undefined;
    inline for (comptime std.meta.fieldNames(Api)) |name| {
        @field(api, name) = lib.lookup(@TypeOf(@field(api, name)), name) orelse return error.DdcIncompatibleAbi;
    }
    const version = api.ddca_ddcutil_version();
    if (version.major != 2 or version.minor < 2 or (version.minor == 2 and version.micro < 6))
        return error.DdcIncompatibleAbi;
    // Pin the library even if initialization partially succeeds and returns an error.
    const syslog_error = 3;
    const disable_config_file = 1;
    var result: Runtime = .{
        .library = lib,
        .api = api,
        .initialized = api.ddca_init("", syslog_error, disable_config_file) == 0,
        .requested_path = undefined,
        .path_len = path.len,
    };
    @memcpy(result.requested_path[0..path.len], path);
    return result;
}

fn check(status: c_int) !void {
    switch (status) {
        0 => {},
        -1, -13 => return error.PermissionDenied,
        -2, -6, -19, -3029 => return error.DeviceGone,
        -16, -3025, -3026 => return error.DeviceBusy,
        -3005, -3012 => return error.UnsupportedBrightness,
        -3020 => return error.DdcDisplayUnavailable,
        else => return error.DdcOperationFailed,
    }
}
