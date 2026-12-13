//! 任务上下文骨架：取消令牌。
//!
//! 旧 Go 版任务靠 context.Context 的取消传播（Stop 时任务循环在
//! Sleep/WaitUntil 处退出）。Zig 版对应物是 CancelToken：
//! 一个 AtomicBool，Sleep 以短步进轮询它，任务函数在每个等待点检查。
//! 完整 Context 接口（Refresh/Tap/Match/OCRInt/WaitUntil）在 Phase 3
//! 随 core 移植落地，见 PLAN.md。

const std = @import("std");

pub const CancelToken = struct {
    cancelled: std.atomic.Value(bool) = .init(false),

    pub fn cancel(self: *CancelToken) void {
        self.cancelled.store(true, .monotonic);
    }

    pub fn isCancelled(self: *const CancelToken) bool {
        return self.cancelled.load(.monotonic);
    }

    /// 可中断睡眠：ms 毫秒内被 cancel 则提前返回 true。
    pub fn sleepMs(self: *const CancelToken, io: std.Io, ms: u64) bool {
        var remaining = ms;
        while (remaining > 0) {
            if (self.isCancelled()) return true;
            const step = @min(remaining, 20);
            io.sleep(.fromMilliseconds(@intCast(step)), .awake) catch return true;
            remaining -= step;
        }
        return self.isCancelled();
    }
};

test "取消令牌" {
    var threaded: std.Io.Threaded = .init(std.testing.allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();

    var token: CancelToken = .{};
    try std.testing.expectEqual(false, token.sleepMs(io, 1));
    token.cancel();
    try std.testing.expectEqual(true, token.sleepMs(io, 1000));
}
