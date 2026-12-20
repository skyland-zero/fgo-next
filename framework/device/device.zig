//! 设备抽象接口（Zig 式接口：指针 + vtable）。
//!
//! Device 接口语义：
//! 坐标为归一化值 0..1，截图返回原始分辨率 RGBA。
//! launch/stop 为可选能力（仅 ADB 实现，其余返回 NotImplemented），

const std = @import("std");
const vision = @import("../vision/vision.zig");

pub const CallError = error{
    NotImplemented,
    DeviceUnavailable,
    AdbFailed,
    BadFrame,
    Timeout,
    JpegFailed,
    OutOfMemory,
};

pub const VTable = struct {
    screenshot: *const fn (*anyopaque, std.mem.Allocator) CallError!vision.RgbaImage,
    /// 可选：抓帧写入调用方提供的 dst（复用 dst.pix 缓冲，仅尺寸变化时重分配）。
    /// 空则调用方走 screenshot 拥有式路径。
    screenshot_into: ?*const fn (*anyopaque, std.mem.Allocator, *vision.RgbaImage) CallError!void = null,
    screenshot_raw_into: ?*const fn (*anyopaque, std.mem.Allocator, *vision.RgbaImage) CallError!void = null,
    tap: *const fn (*anyopaque, f64, f64) CallError!void,
    swipe: *const fn (*anyopaque, f64, f64, f64, f64, i32) CallError!void,
    /// 可选：滑动到终点后保持按住 hold_ms 毫秒再抬手（MaaFramework Swipe.end_hold 语义，
    /// 用于消除惯性滚动）；空则调用方回退到普通 swipe + 自行等待。
    swipe_hold: ?*const fn (*anyopaque, f64, f64, f64, f64, i32, i32) CallError!void = null,
    /// 可选：先在起点按住 hold_ms（长按/进入选择态），再用 ms 拖到终点后抬手。
    drag_hold: ?*const fn (*anyopaque, f64, f64, f64, f64, i32, i32) CallError!void = null,
    touch_down: ?*const fn (*anyopaque, f64, f64) CallError!void = null,
    touch_move: ?*const fn (*anyopaque, f64, f64) CallError!void = null,
    touch_up: ?*const fn (*anyopaque) CallError!void = null,
    key: *const fn (*anyopaque, i32) CallError!void,
    text: *const fn (*anyopaque, []const u8) CallError!void,
    launch_app: *const fn (*anyopaque, []const u8) CallError!void,
    stop_app: *const fn (*anyopaque, []const u8) CallError!void,
    /// 可选：任务结束/空闲时释放设备内部可重建大缓冲（如 ADB 解压暂存缓冲）。
    trim_buffers: ?*const fn (*anyopaque) void = null,
};

pub const Device = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub fn screenshot(self: Device, allocator: std.mem.Allocator) CallError!vision.RgbaImage {
        return self.vtable.screenshot(self.ptr, allocator);
    }

    /// 复用缓冲抓帧；设备不支持时返回 false（dst 不变）。
    pub fn screenshotInto(self: Device, allocator: std.mem.Allocator, dst: *vision.RgbaImage) CallError!bool {
        if (self.vtable.screenshot_into) |f| {
            try f(self.ptr, allocator, dst);
            return true;
        }
        return false;
    }

    pub fn trimBuffers(self: Device) void {
        if (self.vtable.trim_buffers) |f| f(self.ptr);
    }

    pub fn supportsRawScreenshot(self: Device) bool {
        return self.vtable.screenshot_raw_into != null;
    }

    pub fn screenshotRawInto(self: Device, allocator: std.mem.Allocator, dst: *vision.RgbaImage) CallError!bool {
        if (self.vtable.screenshot_raw_into) |f| {
            try f(self.ptr, allocator, dst);
            return true;
        }
        return false;
    }

    pub fn tap(self: Device, x: f64, y: f64) CallError!void {
        return self.vtable.tap(self.ptr, x, y);
    }

    pub fn swipe(self: Device, x1: f64, y1: f64, x2: f64, y2: f64, ms: i32) CallError!void {
        return self.vtable.swipe(self.ptr, x1, y1, x2, y2, ms);
    }

    /// 滑动并在终点保持 hold_ms 后抬手；设备不支持时返回 false（调用方回退）。
    pub fn swipeHold(self: Device, x1: f64, y1: f64, x2: f64, y2: f64, ms: i32, hold_ms: i32) CallError!bool {
        if (self.vtable.swipe_hold) |f| {
            try f(self.ptr, x1, y1, x2, y2, ms, hold_ms);
            return true;
        }
        return false;
    }

    /// 先按住 hold_ms 再拖动到终点抬手；设备不支持时返回 false（调用方回退）。
    pub fn dragHold(self: Device, x1: f64, y1: f64, x2: f64, y2: f64, hold_ms: i32, ms: i32) CallError!bool {
        if (self.vtable.drag_hold) |f| {
            try f(self.ptr, x1, y1, x2, y2, hold_ms, ms);
            return true;
        }
        return false;
    }

    pub fn touchDown(self: Device, x: f64, y: f64) CallError!bool {
        if (self.vtable.touch_down) |f| {
            try f(self.ptr, x, y);
            return true;
        }
        return false;
    }
    pub fn touchMove(self: Device, x: f64, y: f64) CallError!bool {
        if (self.vtable.touch_move) |f| {
            try f(self.ptr, x, y);
            return true;
        }
        return false;
    }
    pub fn touchUp(self: Device) CallError!bool {
        if (self.vtable.touch_up) |f| {
            try f(self.ptr);
            return true;
        }
        return false;
    }

    pub fn key(self: Device, android_key: i32) CallError!void {
        return self.vtable.key(self.ptr, android_key);
    }

    pub fn text(self: Device, s: []const u8) CallError!void {
        return self.vtable.text(self.ptr, s);
    }

    pub fn launchApp(self: Device, pkg: []const u8) CallError!void {
        return self.vtable.launch_app(self.ptr, pkg);
    }

    pub fn stopApp(self: Device, pkg: []const u8) CallError!void {
        return self.vtable.stop_app(self.ptr, pkg);
    }
};

/// Android 常用按键码（与旧版一致）。
pub const key_back: i32 = 4;
pub const key_home: i32 = 3;
pub const key_enter: i32 = 66;
pub const key_escape: i32 = 111;
