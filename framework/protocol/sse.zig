//! SSE 事件面：订阅引擎事件枢纽。
//!
//! 行为（wire 格式与旧骨架一致）：
//!   - 无 Last-Event-ID：先补一帧当前 status，再从枢纽尾部增量推送；
//!   - 带 Last-Event-ID：从该序号之后补发（早于缓冲窗口则从最早保留事件开始）；
//!   - 空闲时每 5 秒一帧 `: hb` 心跳；写失败（客户端断开）即退出。
//! 实现：每连接一线程等待事件条件变量（1s 超时用于心跳），事件到达立即转发；慢客户端只堵自己。

const std = @import("std");
const engine_mod = @import("../engine/engine.zig");

fn flushBoth(body: *std.http.BodyWriter) !void {
    // 三级缓冲：body.writer 先排空成 chunk 帧到协议缓冲，
    // 再 body.flush() 把协议缓冲刷到 socket。顺序不能反。
    try body.writer.flush();
    try body.flush();
}

pub fn handle(eng: *engine_mod.Engine, body: *std.http.BodyWriter, last_event_id: ?u64, frames_enabled: bool) !void {
    // SSE 默认只推日志/状态事件；显式 ?frames=1 才订阅实时画面帧。
    if (frames_enabled) eng.addFrameConsumer();
    defer if (frames_enabled) eng.removeFrameConsumer();
    const alloc = std.heap.smp_allocator;

    var cursor: u64 = blk: {
        if (last_event_id) |lid| {
            const oldest = eng.oldestEventId();
            if (oldest > 0 and lid < oldest - 1) break :blk oldest - 1;
            break :blk lid;
        }
        break :blk eng.lastEventId();
    };

    if (last_event_id == null) {
        const id = @max(cursor, 1);
        if (eng.statusEventJson(alloc)) |data| {
            defer alloc.free(data);
            try body.writer.print("id: {d}\nevent: status\ndata: {s}\n\n", .{ id, data });
        } else |_| {
            try body.writer.writeAll("id: 1\nevent: status\ndata: {\"kind\":\"status\"}\n\n");
        }
        try flushBoth(body);
    }

    var last_write_ms: i64 = @intCast(@divTrunc(std.Io.Timestamp.now(eng.io, .awake).toNanoseconds(), 1_000_000));
    while (true) {
        const now_before_ms: i64 = @intCast(@divTrunc(std.Io.Timestamp.now(eng.io, .awake).toNanoseconds(), 1_000_000));
        const rem_ms: i64 = @max(@as(i64, 1), 5000 - (now_before_ms - last_write_ms));
        if (eng.waitEventAfterFiltered(cursor, alloc, @intCast(rem_ms), frames_enabled, true)) |maybe| {
            if (maybe) |ev| {
                defer alloc.free(ev.data);
                cursor = ev.id;
                try body.writer.print("id: {d}\nevent: {s}\ndata: {s}\n\n", .{ ev.id, ev.event, ev.data });
                try flushBoth(body);
                last_write_ms = @intCast(@divTrunc(std.Io.Timestamp.now(eng.io, .awake).toNanoseconds(), 1_000_000));
                continue;
            }
        } else |_| {
            return;
        }
        const now_ms: i64 = @intCast(@divTrunc(std.Io.Timestamp.now(eng.io, .awake).toNanoseconds(), 1_000_000));
        if (now_ms - last_write_ms >= 5000) {
            try body.writer.writeAll(": hb\n\n");
            try flushBoth(body);
            last_write_ms = now_ms;
        }
    }
}
