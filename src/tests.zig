const std = @import("std");
const backlight = @import("backlight");
const display = @import("display");
const options = @import("test_options");

const io = std.testing.io;
const allocator = std.testing.allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const expectError = std.testing.expectError;

const Fixture = struct {
    tmp: std.testing.TmpDir,
    panel_path: [:0]u8,
    drm_path: [:0]u8,

    fn init() !Fixture {
        var tmp = std.testing.tmpDir(.{});
        errdefer tmp.cleanup();
        try tmp.dir.createDirPath(io, "backlight/intel_backlight");
        try tmp.dir.createDirPath(io, "drm/card0-DP-2");
        try tmp.dir.createDirPath(io, "drm/card0-eDP-1");
        try write(tmp.dir, "backlight/intel_backlight/brightness", "30\n");
        try write(tmp.dir, "backlight/intel_backlight/max_brightness", "100\n");
        try write(tmp.dir, "backlight/intel_backlight/actual_brightness", "28\n");
        var edid: [128]u8 = @splat(0);
        edid[0..9].* = .{ 0, 255, 255, 255, 255, 255, 255, 0, 1 };
        edid[127] = 5;
        for ([_][]const u8{ "drm/card0-DP-2", "drm/card0-eDP-1" }) |connector| {
            const dir = try tmp.dir.openDir(io, connector, .{});
            defer dir.close(io);
            try write(dir, "status", "connected\n");
            try write(dir, "edid", &edid);
            try dir.symLink(io, "../i2c-6", "ddc", .{});
        }
        const panel_path = try tmp.dir.realPathFileAlloc(io, "backlight", allocator);
        errdefer allocator.free(panel_path);
        const drm_path = try tmp.dir.realPathFileAlloc(io, "drm", allocator);
        return .{ .tmp = tmp, .panel_path = panel_path, .drm_path = drm_path };
    }

    fn deinit(self: *Fixture) void {
        allocator.free(self.panel_path);
        allocator.free(self.drm_path);
        self.tmp.cleanup();
    }

    fn open(self: Fixture, path: ?[]const u8) backlight.Backlight {
        return .{ .io = io, .options = .{
            .paths = .{ .backlight = self.panel_path, .drm = self.drm_path },
            .panel_writer = .direct,
            .ddc_library_path = path,
        } };
    }
};

fn write(dir: std.Io.Dir, path: []const u8, data: []const u8) !void {
    try dir.writeFile(io, .{ .sub_path = path, .data = data });
}

test "panel remains usable when the DDC library cannot be loaded" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const missing_library = try std.fs.path.join(allocator, &.{ fixture.drm_path, "missing.so" });
    defer allocator.free(missing_library);
    var service = fixture.open(missing_library);
    const targets = try display.scan(allocator, io, service.options.paths);
    defer targets.deinit(allocator);
    try expectEqual(@as(usize, 2), targets.displays.len);
    const external = targets.displays[1].brightness.?;
    service.options.ddc_library_path = "relative.so";
    try expectError(error.InvalidLibraryPath, service.read(external));
    service.options.ddc_library_path = missing_library;
    if (service.read(external)) |_| {
        return error.ExpectedDdcError;
    } else |err| try expect(err == error.DdcLibraryUnavailable or err == error.DdcLibraryAlreadyLoaded);

    try expectEqual(@as(usize, 1), targets.unassociated_panels.len);
    const panel: display.BrightnessTarget = .{ .panel = targets.unassociated_panels[0] };
    try expectEqualStrings("intel_backlight", panel.name());
    const level = try service.read(panel);
    try expectEqual(@as(?u32, 28), level.actual);
    try expectEqual(@as(u8, 30), level.percent());
    try expectEqual(@as(u32, 45), (try service.setPercent(panel, 45)).confirmed.current);
    try expectEqual(@as(u32, 45), (try service.read(panel)).current);
    try expectError(error.InvalidBrightness, service.setRaw(panel, 101));
    service.options.panel_writer = .{ .logind = "invalid-session-path" };
    try expectError(error.InvalidSessionPath, service.setRaw(panel, 45));
    service.options.panel_writer = .disabled;
    try expectError(error.WritesDisabled, service.setRaw(panel, 45));
    try std.Io.Dir.rename(fixture.tmp.dir, "backlight/intel_backlight", fixture.tmp.dir, "retired", io);
    try fixture.tmp.dir.createDirPath(io, "backlight/intel_backlight");
    try expectError(error.DeviceGone, service.setRaw(panel, 45));
}

test "DDC dynamically loads, verifies writes and rejects stale or mismatched identities" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const library = try std.Io.Dir.cwd().realPathFileAlloc(io, options.ddc_library_path, allocator);
    defer allocator.free(library);
    const service = fixture.open(library);
    const targets = try display.scan(allocator, io, service.options.paths);
    defer targets.deinit(allocator);
    const target = targets.displays[1].brightness.?;
    try expectEqualStrings("card0-DP-2", target.name());
    const level = try service.read(target);
    try expectEqual(@as(u32, 69), level.current);
    try expectEqual(@as(u32, 400), level.max);
    try expectEqual(@as(u32, 320), (try service.setPercent(target, 80)).confirmed.current);
    try expectEqual(@as(u32, 200), (try service.setRaw(target, 201)).different.current);
    try expectEqual(error.DdcOperationFailed, (try service.setRaw(target, 202)).unverified);
    try expectEqual(@as(u32, 202), (try service.read(target)).current);
    try expectError(error.InvalidBrightness, service.setRaw(target, 401));
    try expectError(error.InvalidBrightness, service.setPercent(target, 101));

    var other = target;
    other.ddc.edid[8] = 2;
    try write(fixture.tmp.dir, "drm/card0-DP-2/edid", &other.ddc.edid);
    try expectError(error.DeviceGone, service.setRaw(target, 200));
    try expectError(error.DeviceGone, service.setRaw(other, 200));
    try write(fixture.tmp.dir, "drm/card0-DP-2/edid", &target.ddc.edid);
    try expectEqual(@as(u32, 202), (try service.read(target)).current);
    try write(fixture.tmp.dir, "drm/card0-DP-2/status", "disconnected\n");
    try expectError(error.DeviceGone, service.setRaw(target, 200));
}
