const std = @import("std");

pub const Level = struct {
    current: u32,
    max: u32,
    /// Optional physical level reported by the kernel backlight driver.
    actual: ?u32 = null,

    pub fn init(current: u32, max: u32, actual: ?u32) !Level {
        if (max == 0 or current > max) return error.InvalidBrightness;
        return .{ .current = current, .max = max, .actual = actual };
    }

    pub fn percent(self: Level) u8 {
        return @intCast((@as(u64, @min(self.current, self.max)) * 100 + self.max / 2) / @max(self.max, 1));
    }

    pub fn fromPercent(self: Level, value: u8) !u32 {
        if (value > 100 or self.max == 0) return error.InvalidBrightness;
        return @intCast((@as(u64, self.max) * value + 50) / 100);
    }
};

pub const WriteResult = union(enum) {
    confirmed: Level,
    different: Level,
    unverified: anyerror,

    pub fn verify(result: anyerror!Level, expected: u32) WriteResult {
        const level = result catch |err| return .{ .unverified = err };
        return if (level.current == expected) .{ .confirmed = level } else .{ .different = level };
    }
};

test "percentage rounding and wide brightness ranges" {
    const testing = std.testing;
    const level = try Level.init(69, 100, null);
    try testing.expectEqual(@as(u8, 69), level.percent());
    const wide = try Level.init(std.math.maxInt(u32), std.math.maxInt(u32), null);
    try testing.expectEqual(@as(u8, 100), wide.percent());
    try testing.expectEqual(@as(u32, std.math.maxInt(u32)), try wide.fromPercent(100));
    try testing.expectEqual(@as(u32, 2), try (try Level.init(0, 3, null)).fromPercent(50));
    try testing.expectError(error.InvalidBrightness, wide.fromPercent(101));
    try testing.expectError(error.InvalidBrightness, Level.init(1, 0, null));
}
