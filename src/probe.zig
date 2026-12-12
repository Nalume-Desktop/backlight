const std = @import("std");
const backlight = @import("backlight");
const display = @import("display");

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    const path = args.next();
    if (args.next() != null) return error.InvalidArguments;
    const service: backlight.Backlight = .{
        .io = init.io,
        .options = .{ .ddc_library_path = path, .panel_writer = .disabled },
    };
    const result = try display.scan(init.gpa, init.io, service.options.paths);
    defer result.deinit(init.gpa);
    if (result.panel_error) |err| std.debug.print("Panel discovery: {s}\n", .{@errorName(err)});
    if (result.drm_error) |err| std.debug.print("DRM discovery: {s}\n", .{@errorName(err)});
    var failed = result.panel_error != null or result.drm_error != null;
    for (result.displays) |output| {
        const name = if (output.edid) |*edid| if (edid.model) |*text| text.slice() else null else null;
        const target = output.brightness orelse {
            std.debug.print("{s} ({s}): no brightness target\n", .{ name orelse output.connector.slice(), output.connector.slice() });
            continue;
        };
        if (!report(service, target, name)) failed = true;
    }
    for (result.unassociated_panels) |panel| if (!report(service, .{ .panel = panel }, null)) {
        failed = true;
    };
    if (result.displays.len == 0 and result.unassociated_panels.len == 0) std.debug.print("No displays or backlight devices found.\n", .{});
    if (failed) return error.ProbeFailed;
}

fn report(service: backlight.Backlight, target: display.BrightnessTarget, model: ?[]const u8) bool {
    const level = service.read(target) catch |err| {
        std.debug.print("{s}: {s}\n", .{ target.name(), @errorName(err) });
        return err == error.UnsupportedBrightness;
    };
    std.debug.print("{s} ({s}): {d}/{d} ({d}%)\n", .{ model orelse target.name(), target.name(), level.current, level.max, level.percent() });
    return true;
}
