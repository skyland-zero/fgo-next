//! 回放设备（开发模式）：不连真机，先跑通链路再说。
//!
//! Phase 2 起从截图目录按序喂帧；骨架期返回 1x1 黑图并计数，
//! tap/swipe/key 只计数不动作，供无模拟器环境冒烟与集成测试。

const std = @import("std");
const device = @import("device.zig");
const vision = @import("../vision/vision.zig");

pub const ReplayDevice = struct {
    frame_index: std.atomic.Value(u64) = .init(0),
    tap_count: std.atomic.Value(u64) = .init(0),

    pub fn asDevice(self: *ReplayDevice) device.Device {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: device.VTable = .{
        .screenshot = screenshotFn,
        .tap = tapFn,
        .swipe = swipeFn,
        .key = keyFn,
        .text = textFn,
        .launch_app = launchFn,
        .stop_app = stopFn,
    };

    fn selfOf(ptr: *anyopaque) *ReplayDevice {
        return @ptrCast(@alignCast(ptr));
    }

    fn screenshotFn(ptr: *anyopaque, allocator: std.mem.Allocator) device.CallError!vision.RgbaImage {
        _ = selfOf(ptr).frame_index.fetchAdd(1, .monotonic);
        const pix = allocator.alloc(u8, 4) catch return error.DeviceUnavailable;
        pix.* = .{ 0, 0, 0, 255 };
        return .{ .width = 1, .height = 1, .pix = pix };
    }

    fn tapFn(ptr: *anyopaque, x: f64, y: f64) device.CallError!void {
        _ = x;
        _ = y;
        _ = selfOf(ptr).tap_count.fetchAdd(1, .monotonic);
    }

    fn swipeFn(ptr: *anyopaque, x1: f64, y1: f64, x2: f64, y2: f64, ms: i32) device.CallError!void {
        _ = .{ ptr, x1, y1, x2, y2, ms };
    }

    fn keyFn(ptr: *anyopaque, android_key: i32) device.CallError!void {
        _ = .{ ptr, android_key };
    }

    fn textFn(ptr: *anyopaque, s: []const u8) device.CallError!void {
        _ = .{ ptr, s };
    }

    fn launchFn(ptr: *anyopaque, pkg: []const u8) device.CallError!void {
        _ = .{ ptr, pkg };
        return error.NotImplemented;
    }

    fn stopFn(ptr: *anyopaque, pkg: []const u8) device.CallError!void {
        _ = .{ ptr, pkg };
        return error.NotImplemented;
    }
};

test "回放设备能产出帧并计数" {
    const testing = std.testing;
    var replay: ReplayDevice = .{};
    const dev = replay.asDevice();
    var frame = try dev.screenshot(testing.allocator);
    defer frame.deinit(testing.allocator);
    try testing.expectEqual(@as(u32, 1), frame.width);
    try dev.tap(0.5, 0.5);
    try testing.expectEqual(@as(u64, 1), replay.frame_index.load(.monotonic));
    try testing.expectEqual(@as(u64, 1), replay.tap_count.load(.monotonic));
}
