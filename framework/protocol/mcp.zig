//! automation-mcp：把自动化的识别/设备/任务能力暴露为 MCP tools（stdio JSON-RPC 2.0）。
//!
//! 用途：加自动化任务时用 AI 助手直接看图、量模板分数、OCR、点一下验证判定，
//! 比手写 HTTP + 截图文件方便。零外部依赖：直接复用核心 Engine，不链接
//! MaaFramework。工具面与坐标约定参考 MaaMCP（AGPL-3.0）的思路，不拷代码。
//!
//! 传输：MCP stdio，每行一条 JSON-RPC 消息；所有诊断走 stderr，stdout 只出协议。

const std = @import("std");
const api = @import("api.zig");
const engine_mod = @import("../engine/engine.zig");
const vision = @import("../vision/vision.zig");
const notify_mod = @import("../notify/notify.zig");
const mcp_ext = @import("mcp_extension.zig");

const Engine = engine_mod.Engine;

const protocol_version = "2024-11-05";
const server_name = "automation";
const server_version = api.server_version;

const Obj = std.json.ObjectMap;
const Arr = std.json.Array;
const Value = std.json.Value;

const ToolDef = struct {
    name: []const u8,
    description: []const u8,
    schema: []const u8,
};

const SkillRef = struct {
    id: []const u8,
    name: []const u8,
    description: []const u8,
    path: []const u8,
    uri: []const u8,
};

const RunState = enum { running, stopping, succeeded, failed, cancelled };

fn runStateName(state: RunState) []const u8 {
    return switch (state) {
        .running => "running",
        .stopping => "stopping",
        .succeeded => "succeeded",
        .failed => "failed",
        .cancelled => "cancelled",
    };
}

fn runStateTerminal(state: RunState) bool {
    return state == .succeeded or state == .failed or state == .cancelled;
}

fn nowEpochMs(io: std.Io) i64 {
    return @intCast(@divTrunc(std.Io.Timestamp.now(io, .real).toNanoseconds(), 1_000_000));
}

fn nowEpochSecs(io: std.Io) i64 {
    return std.Io.Timestamp.now(io, .real).toSeconds();
}

fn replaceOwnedString(alloc: std.mem.Allocator, slot: *[]u8, text: []const u8) void {
    const dup = alloc.dupe(u8, text) catch return;
    if (slot.*.len > 0) alloc.free(slot.*);
    slot.* = dup;
}

/// 校验 MCP screenshot 工具的 filename：仅允许不含目录分隔符/盘符/穿越的 .jpg/.jpeg/.png 文件名。
pub fn sanitizeScreenshotFilename(raw: []const u8) ?[]const u8 {
    if (raw.len == 0 or raw.len > 128) return null;
    if (raw[0] == '.') return null;
    if (std.mem.indexOf(u8, raw, "..") != null) return null;
    for (raw) |ch| {
        if (ch == '/' or ch == '\\' or ch == ':' or ch < 0x20 or ch == 0x7f) return null;
    }
    const dot = std.mem.lastIndexOfScalar(u8, raw, '.') orelse return null;
    const ext = raw[dot..];
    if (!std.ascii.eqlIgnoreCase(ext, ".jpg") and
        !std.ascii.eqlIgnoreCase(ext, ".jpeg") and
        !std.ascii.eqlIgnoreCase(ext, ".png"))
    {
        return null;
    }
    return raw;
}

/// 一次任务执行记录（借鉴 ok-script 的 run_id/状态/产物语义，独立实现）。
const RunRecord = struct {
    id: u64 = 0,
    task_id: []u8 = &.{},
    task_name: []u8 = &.{},
    state: RunState = .running,
    phase: []u8 = &.{},
    progress: []u8 = &.{},
    error_text: []u8 = &.{},
    started_epoch: i64 = 0,
    finished_epoch: i64 = 0,
    updated_epoch: i64 = 0,
    artifact_dir: []u8 = &.{},
    log_path: []u8 = &.{},
    status_path: []u8 = &.{},
    screenshot_path: []u8 = &.{},
    stop_requested: bool = false,
    stop_dispatched: bool = false,
    saw_error: bool = false,

    fn free(self: *RunRecord, alloc: std.mem.Allocator) void {
        const slots = [_]*[]u8{
            &self.task_id,      &self.task_name, &self.phase,       &self.progress,        &self.error_text,
            &self.artifact_dir, &self.log_path,  &self.status_path, &self.screenshot_path,
        };
        for (slots) |slot| {
            if (slot.*.len > 0) alloc.free(slot.*);
            slot.* = &.{};
        }
    }
};

/// 工具清单（MCP tools/list 返回）。schema 为 JSON 文本，每人一条独立解析。
const tool_defs = [_]ToolDef{
    .{ .name = "list_devices", .description = "列出可用 ADB 设备/模拟器（含在线状态），取自 /api/devices 同一数据源", .schema = "{\"type\":\"object\",\"properties\":{}}" },
    .{ .name = "connect_device", .description = "连接 ADB 设备；serial 来自 list_devices", .schema = "{\"type\":\"object\",\"properties\":{\"serial\":{\"type\":\"string\",\"description\":\"设备序列号，如 127.0.0.1:16384\"}},\"required\":[\"serial\"]}" },
    .{ .name = "status", .description = "当前引擎状态：连接设备、任务 id、阶段、进度计数、时间戳", .schema = "{\"type\":\"object\",\"properties\":{}}" },
    .{ .name = "run_status", .description = "查询一次任务运行的状态/阶段/进度/错误与产物路径；省略 run_id 返回最近一次运行", .schema = "{\"type\":\"object\",\"properties\":{\"run_id\":{\"type\":\"integer\",\"description\":\"start_task 返回的 run_id；省略则查最近一次运行\"}}}" },
    .{ .name = "list_skills", .description = "列出可用的项目调试/规范技能（docs 与 .agents/skills）", .schema = "{\"type\":\"object\",\"properties\":{}}" },
    .{ .name = "get_skill", .description = "读取一个技能/规范的完整内容（skill_id 来自 list_skills）", .schema = "{\"type\":\"object\",\"properties\":{\"skill_id\":{\"type\":\"string\"}},\"required\":[\"skill_id\"]}" },
    .{ .name = "perf", .description = "读取并清零自上次调用以来的识别性能计数：截图/匹配/并发批次/缓存命中/OCR/帧跳过", .schema = "{\"type\":\"object\",\"properties\":{}}" },
    .{ .name = "perf_monitor", .description = "非破坏性读取性能监控快照（任务执行期间 1 秒采样：CPU 全核心%、物理内存 MB、取帧拆分(设备抓帧/后处理)、匹配、OCR、帧率），不影响 perf 工具计数；since/run_id 用于增量", .schema = "{\"type\":\"object\",\"properties\":{\"since\":{\"type\":\"integer\",\"description\":\"上次返回的 sample_count；0 或省略返回最近 limit 个样本\"},\"run_id\":{\"type\":\"integer\",\"description\":\"上次返回的 run_id，不一致时重新同步\"},\"limit\":{\"type\":\"integer\",\"description\":\"最多返回样本数，默认 300，上限 1800\"}}}" },
    .{ .name = "list_tasks", .description = "列出全部已注册任务 id 与选项说明", .schema = "{\"type\":\"object\",\"properties\":{}}" },
    .{ .name = "perf_runs", .description = "列出已落盘的性能监控历史任务运行（logs/perf 下的 summary，含 CPU/内存/耗时摘要）", .schema = "{\"type\":\"object\",\"properties\":{}}" },
    .{ .name = "perf_history", .description = "读取某次历史运行的监控样本与统计；run_id 来自 perf_runs；since 增量拉取", .schema = "{\"type\":\"object\",\"properties\":{\"run_id\":{\"type\":\"integer\",\"description\":\"历史运行 id，来自 perf_runs\"},\"since\":{\"type\":\"integer\",\"description\":\"上次返回的 sample_count；0 表示从头返回\"},\"limit\":{\"type\":\"integer\",\"description\":\"最多返回样本数，默认 300，上限 1800\"}},\"required\":[\"run_id\"]}" },
    .{ .name = "list_flows", .description = "列出已注册的 TS/JS 流程（游戏流程目录或 -flows 指定目录，校验通过的版本）及其资源限制", .schema = "{\"type\":\"object\",\"properties\":{}}" },
    .{ .name = "reload_flows", .description = "重新扫描/校验流程目录并原子替换注册表（失败保留旧版本）；新任务使用新脚本，运行中任务不受影响", .schema = "{\"type\":\"object\",\"properties\":{}}" },
    .{
        .name = "start_task",
        .description = "启动任务（与 POST /api/tasks/start 等价，任务选项按游戏包注册解析）；立即返回 run_id 与本次运行的产物路径，用 run_status(run_id) 轮询状态",
        .schema = "{\"type\":\"object\",\"properties\":{\"task_id\":{\"type\":\"string\",\"description\":\"任务 id，见 list_tasks\"},\"interval_ms\":{\"type\":\"integer\",\"default\":800}},\"required\":[\"task_id\"],\"additionalProperties\":true}",
    },
    .{ .name = "stop_task", .description = "停止任务；带 run_id 时异步请求取消并立即返回 stopping（用 run_status 等终态），不带则同步停止当前任务", .schema = "{\"type\":\"object\",\"properties\":{\"run_id\":{\"type\":\"integer\",\"description\":\"可选：要取消的 run_id\"}}}" },
    .{ .name = "scheduler_list", .description = "列出引擎级定时排程（scheduler.json，与 GET /api/scheduler 等价）；automation-server 内工作线程按到期时间启动任务", .schema = "{\"type\":\"object\",\"properties\":{}}" },
    .{ .name = "scheduler_upsert", .description = "新增/更新定时计划任务（id 可省略自动生成）；kind=interval 用 every_minutes，kind=daily 用 times=\"HH:MM,HH:MM\"（配合 utc_offset_minutes，默认 480）", .schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\"},\"name\":{\"type\":\"string\"},\"task_id\":{\"type\":\"string\"},\"opts\":{\"type\":\"object\"},\"opts_json\":{\"type\":\"string\"},\"enabled\":{\"type\":\"boolean\",\"default\":true},\"kind\":{\"type\":\"string\",\"enum\":[\"interval\",\"daily\"],\"default\":\"interval\"},\"every_minutes\":{\"type\":\"integer\",\"default\":60},\"times\":{\"type\":\"string\"},\"utc_offset_minutes\":{\"type\":\"integer\",\"default\":480}},\"required\":[\"task_id\"]}" },
    .{ .name = "scheduler_delete", .description = "删除定时计划任务", .schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\"}},\"required\":[\"id\"]}" },
    .{ .name = "scheduler_set_enabled", .description = "启用/停用定时计划任务；重新启用会从当前时间重算下次执行时刻", .schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\"},\"enabled\":{\"type\":\"boolean\"}},\"required\":[\"id\",\"enabled\"]}" },
    .{ .name = "scheduler_run_now", .description = "请求立即执行一次计划任务（下次 1 秒 tick 且设备空闲时启动；未启动排程线程的进程会立即尝试一次）", .schema = "{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\"}},\"required\":[\"id\"]}" },
    .{ .name = "notify_status", .description = "通知渠道状态：已配置渠道、连接状态与最近错误", .schema = "{\"type\":\"object\",\"properties\":{}}" },
    .{ .name = "notify_test", .description = "向所有已启用通知渠道发一条测试消息", .schema = "{\"type\":\"object\",\"properties\":{\"text\":{\"type\":\"string\"}}}" },
    .{
        .name = "screenshot",
        .description = "实时现抓一帧保存（任务运行中写入该 run 的 screenshots 目录，空闲写 observations），返回 path/尺寸/帧序号/captured_at/cached=false；inline=true 时同时返回 image 内容",
        .schema = "{\"type\":\"object\",\"properties\":{\"filename\":{\"type\":\"string\"},\"inline\":{\"type\":\"boolean\",\"default\":false}}}",
    },
    .{ .name = "frame_info", .description = "当前帧尺寸与帧序号（会现抓一帧）", .schema = "{\"type\":\"object\",\"properties\":{}}" },
    .{ .name = "template_names", .description = "列出模板名；prefix 可筛子目录（如 ui）", .schema = "{\"type\":\"object\",\"properties\":{\"prefix\":{\"type\":\"string\"}}}" },
    .{
        .name = "match",
        .description = "在 ROI 内匹配单个模板，返回 SQDIFF 分数与命中中心；调阈值/矩形时直接用它量实机分数",
        .schema = "{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\"},\"x\":{\"type\":\"integer\",\"default\":0},\"y\":{\"type\":\"integer\",\"default\":0},\"w\":{\"type\":\"integer\",\"default\":1280},\"h\":{\"type\":\"integer\",\"default\":720},\"threshold\":{\"type\":\"number\",\"default\":0.05}},\"required\":[\"name\"]}",
    },
    .{
        .name = "match_any",
        .description = "按优先级在 ROI 内匹配多个模板，返回首个命中者（任务分支判定同款）",
        .schema = "{\"type\":\"object\",\"properties\":{\"names\":{\"type\":\"array\",\"items\":{\"type\":\"string\"}},\"x\":{\"type\":\"integer\",\"default\":0},\"y\":{\"type\":\"integer\",\"default\":0},\"w\":{\"type\":\"integer\",\"default\":1280},\"h\":{\"type\":\"integer\",\"default\":720},\"threshold\":{\"type\":\"number\",\"default\":0.05}},\"required\":[\"names\"]}",
    },
    .{ .name = "ocr", .description = "识别 ROI 内文字（PP-OCRv4 rec 单行，ROI 需贴紧一行；未加载时报错）", .schema = "{\"type\":\"object\",\"properties\":{\"x\":{\"type\":\"integer\",\"default\":0},\"y\":{\"type\":\"integer\",\"default\":0},\"w\":{\"type\":\"integer\",\"default\":1280},\"h\":{\"type\":\"integer\",\"default\":720}}}" },
    .{ .name = "ocr_area", .description = "OCR 检测+识别 ROI 内多行文字（PP-OCRv4 det+rec，按阅读顺序返回 lines；调试校准用）", .schema = "{\"type\":\"object\",\"properties\":{\"x\":{\"type\":\"integer\",\"default\":0},\"y\":{\"type\":\"integer\",\"default\":0},\"w\":{\"type\":\"integer\",\"default\":1280},\"h\":{\"type\":\"integer\",\"default\":720}}}" },
    .{ .name = "tap", .description = "点击屏幕坐标（1280x720 基准），用于验证识别出的落点", .schema = "{\"type\":\"object\",\"properties\":{\"x\":{\"type\":\"number\"},\"y\":{\"type\":\"number\"}},\"required\":[\"x\",\"y\"]}" },
    .{ .name = "swipe", .description = "滑动手势（1280x720 基准）", .schema = "{\"type\":\"object\",\"properties\":{\"x1\":{\"type\":\"number\"},\"y1\":{\"type\":\"number\"},\"x2\":{\"type\":\"number\"},\"y2\":{\"type\":\"number\"},\"duration_ms\":{\"type\":\"integer\",\"default\":300}},\"required\":[\"x1\",\"y1\",\"x2\",\"y2\"]}" },
    .{ .name = "key", .description = "Android 按键（默认 4=返回；3=Home，66=Enter，111=ESC）", .schema = "{\"type\":\"object\",\"properties\":{\"key\":{\"type\":\"integer\",\"default\":4}}}" },
    .{ .name = "input_text", .description = "输入文本", .schema = "{\"type\":\"object\",\"properties\":{\"text\":{\"type\":\"string\"}},\"required\":[\"text\"]}" },
    .{
        .name = "wait_template",
        .description = "轮询等待模板出现（识别驱动），返回命中分数与中心；超时返回 isError",
        .schema = "{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\"},\"x\":{\"type\":\"integer\",\"default\":0},\"y\":{\"type\":\"integer\",\"default\":0},\"w\":{\"type\":\"integer\",\"default\":1280},\"h\":{\"type\":\"integer\",\"default\":720},\"threshold\":{\"type\":\"number\",\"default\":0.05},\"timeout_ms\":{\"type\":\"integer\",\"default\":10000},\"interval_ms\":{\"type\":\"integer\",\"default\":300}},\"required\":[\"name\"]}",
    },
    .{ .name = "events", .description = "读取引擎事件环（log/status/frame），用于观察任务日志", .schema = "{\"type\":\"object\",\"properties\":{\"after_id\":{\"type\":\"integer\",\"default\":0},\"limit\":{\"type\":\"integer\",\"default\":50}}}" },
    .{ .name = "reload_templates", .description = "热重载模板目录与策略包校验，返回加载数量", .schema = "{\"type\":\"object\",\"properties\":{}}" },
    .{ .name = "reload_strategies", .description = "校验并热重载 TS 策略包（bundle/manifest），返回规则数量", .schema = "{\"type\":\"object\",\"properties\":{\"config\":{\"type\":\"string\",\"description\":\"可选策略包目录/ manifest 路径，为空则使用游戏包默认 dist\"}}}" },
    .{ .name = "publish_log", .description = "向事件环写一条日志，用于给调试会话打标记", .schema = "{\"type\":\"object\",\"properties\":{\"level\":{\"type\":\"string\",\"default\":\"info\"},\"message\":{\"type\":\"string\"}},\"required\":[\"message\"]}" },
};

fn parseGameExtra(a: std.mem.Allocator, extra_json: []const u8) Value {
    const src = if (extra_json.len > 0) extra_json else "{}";
    return std.json.parseFromSliceLeaky(Value, a, src, .{ .allocate = .alloc_always }) catch Value{ .object = .empty };
}

// ---------------- 参数小工具 ----------------

fn getStr(args: Value, key: []const u8) ?[]const u8 {
    if (args != .object) return null;
    const v = args.object.get(key) orelse return null;
    return switch (v) {
        .string => |s| s,
        else => null,
    };
}

fn getInt(args: Value, key: []const u8, default: i64) i64 {
    if (args != .object) return default;
    const v = args.object.get(key) orelse return default;
    return switch (v) {
        .integer => |i| i,
        .float => |f| @intFromFloat(f),
        .string => |s| std.fmt.parseInt(i64, s, 10) catch default,
        else => default,
    };
}

fn getFloat(args: Value, key: []const u8, default: f64) f64 {
    if (args != .object) return default;
    const v = args.object.get(key) orelse return default;
    return switch (v) {
        .float => |f| f,
        .integer => |i| @floatFromInt(i),
        .string => |s| std.fmt.parseFloat(f64, s) catch default,
        else => default,
    };
}

fn getBool(args: Value, key: []const u8, default: bool) bool {
    if (args != .object) return default;
    const v = args.object.get(key) orelse return default;
    return switch (v) {
        .bool => |b| b,
        .integer => |i| i != 0,
        .string => |s| std.mem.eql(u8, s, "true") or std.mem.eql(u8, s, "1"),
        else => default,
    };
}

fn getRect(args: Value) vision.Rect {
    return .{
        .x = @intCast(getInt(args, "x", 0)),
        .y = @intCast(getInt(args, "y", 0)),
        .w = @intCast(getInt(args, "w", 1280)),
        .h = @intCast(getInt(args, "h", 720)),
    };
}

fn putString(obj: *Obj, a: std.mem.Allocator, key: []const u8, value: []const u8) !void {
    try obj.put(a, key, .{ .string = value });
}

fn putInt(obj: *Obj, a: std.mem.Allocator, key: []const u8, value: i64) !void {
    try obj.put(a, key, .{ .integer = value });
}

fn numberValue(comptime T: type, x: T) Value {
    return switch (@typeInfo(T)) {
        .int => .{ .float = @floatFromInt(x) },
        .float => .{ .float = @floatCast(x) },
        else => @compileError("numberValue: expected numeric type"),
    };
}

// ---------------- MCP 服务端 ----------------

const Server = struct {
    const WorkerHandle = struct {
        thread: std.Thread,
        done: std.atomic.Value(bool) = .init(false),
    };

    eng: *Engine,
    alloc: std.mem.Allocator,
    io: std.Io,
    screenshot_dir: []const u8,
    notify: ?*notify_mod.Hub = null,
    extensions: []const mcp_ext.Extension = &.{},
    runs_mutex: std.Io.Mutex = .init,
    runs: std.ArrayList(*RunRecord) = .empty,
    threads: std.ArrayList(*WorkerHandle) = .empty,
    shutdown: std.atomic.Value(bool) = .init(false),
    next_cleanup_ms: i64 = 0,

    fn textResult(self: *Server, a: std.mem.Allocator, text: []const u8, is_error: bool) !Value {
        var content: Arr = .init(a);
        var item: Obj = .empty;
        try putString(&item, a, "type", "text");
        try putString(&item, a, "text", try a.dupe(u8, text));
        try content.append(.{ .object = item });
        var root: Obj = .empty;
        try root.put(a, "content", .{ .array = content });
        if (is_error) try root.put(a, "isError", .{ .bool = true });
        _ = self;
        return .{ .object = root };
    }

    fn ok(self: *Server, a: std.mem.Allocator, text: []const u8) !Value {
        return self.textResult(a, text, false);
    }

    fn failText(self: *Server, a: std.mem.Allocator, text: []const u8) !Value {
        return self.textResult(a, text, true);
    }

    /// 设备类错误优先带引擎最近错误（含 unauthorized/offline 提示）。
    fn failEngine(self: *Server, a: std.mem.Allocator, fallback: []const u8) !Value {
        if (self.eng.lastErrorDup(self.alloc)) |msg| {
            defer self.alloc.free(msg);
            if (msg.len > 0) return self.failText(a, msg);
        } else |_| {}
        return self.failText(a, fallback);
    }

    fn okValue(self: *Server, a: std.mem.Allocator, value: Value) !Value {
        const text = try std.json.Stringify.valueAlloc(a, value, .{});
        return self.ok(a, text);
    }

    fn missing(self: *Server, a: std.mem.Allocator, field: []const u8) !Value {
        const msg = try std.fmt.allocPrint(a, "缺少必填参数: {s}", .{field});
        return self.failText(a, msg);
    }

    fn putRfc(self: *Server, a: std.mem.Allocator, obj: *Obj, key: []const u8, epoch: i64) !void {
        _ = self;
        var buf: [32]u8 = undefined;
        const s = engine_mod.formatRfc3339(&buf, epoch);
        try putString(obj, a, key, try a.dupe(u8, s));
    }

    /// 调用方须已持 runs_mutex；把运行记录写入 JSON 对象。
    fn fillRunJson(self: *Server, a: std.mem.Allocator, obj: *Obj, rec: *const RunRecord) !void {
        try putInt(obj, a, "run_id", @intCast(rec.id));
        try putString(obj, a, "task_id", try a.dupe(u8, rec.task_id));
        try putString(obj, a, "task_name", try a.dupe(u8, rec.task_name));
        try putString(obj, a, "state", runStateName(rec.state));
        try putString(obj, a, "phase", try a.dupe(u8, rec.phase));
        try putString(obj, a, "progress", try a.dupe(u8, rec.progress));
        try putString(obj, a, "error", try a.dupe(u8, rec.error_text));
        try self.putRfc(a, obj, "started_at", rec.started_epoch);
        try putInt(obj, a, "started_at_epoch", rec.started_epoch);
        if (rec.finished_epoch > 0) {
            try self.putRfc(a, obj, "finished_at", rec.finished_epoch);
            try putInt(obj, a, "finished_at_epoch", rec.finished_epoch);
        }
        try self.putRfc(a, obj, "updated_at", rec.updated_epoch);
        try putInt(obj, a, "updated_at_epoch", rec.updated_epoch);
        try putString(obj, a, "artifact_directory", try a.dupe(u8, rec.artifact_dir));
        try putString(obj, a, "run_log_path", try a.dupe(u8, rec.log_path));
        try putString(obj, a, "status_path", try a.dupe(u8, rec.status_path));
        if (rec.screenshot_path.len > 0) {
            try putString(obj, a, "screenshot_path", try a.dupe(u8, rec.screenshot_path));
        }
    }

    fn runJsonStringLocked(self: *Server, alloc: std.mem.Allocator, rec: *const RunRecord) ![]u8 {
        var obj: Obj = .empty;
        try self.fillRunJson(alloc, &obj, rec);
        return std.json.Stringify.valueAlloc(alloc, Value{ .object = obj }, .{});
    }

    fn writeRunStatus(self: *Server, rec: *RunRecord) void {
        // 持 runs_mutex 完成「生成 JSON + 写临时文件 + 原子替换」，串行化主线程与 watcher 的写入。
        // 使用局部 ArenaAllocator + 栈 tmp 路径，消除每秒 + 每条日志对 smp_allocator 的持续泄漏。
        self.runs_mutex.lockUncancelable(self.io);
        defer self.runs_mutex.unlock(self.io);
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        const text = self.runJsonStringLocked(arena.allocator(), rec) catch return;
        var tmp_buf: [512]u8 = undefined;
        const tmp = std.fmt.bufPrint(&tmp_buf, "{s}.tmp", .{rec.status_path}) catch return;
        var file = std.Io.Dir.cwd().createFile(self.io, tmp, .{}) catch return;
        defer file.close(self.io);
        file.writeStreamingAll(self.io, text) catch return;
        std.Io.Dir.cwd().rename(tmp, .cwd(), rec.status_path, self.io) catch {};
    }

    fn reapThreads(self: *Server) void {
        var i: usize = 0;
        while (i < self.threads.items.len) {
            const h = self.threads.items[i];
            if (h.done.load(.acquire)) {
                h.thread.join();
                self.alloc.destroy(h);
                _ = self.threads.orderedRemove(i);
                continue;
            }
            i += 1;
        }
    }

    /// 清理超过 7 天的已完成 run 产物目录；只处理 runs/ 下纯数字且 status.json 有效的目录。
    fn maybeCleanupRuns(self: *Server, a: std.mem.Allocator) void {
        const now_ms = nowEpochMs(self.io);
        if (self.next_cleanup_ms != 0 and now_ms < self.next_cleanup_ms) return;
        self.next_cleanup_ms = now_ms + 3600 * 1000;
        const cutoff = nowEpochSecs(self.io) - 7 * 86400;
        const runs_root = std.fmt.allocPrint(a, "{s}/runs", .{self.screenshot_dir}) catch return;
        var dir = std.Io.Dir.cwd().openDir(self.io, runs_root, .{ .iterate = true }) catch return;
        defer dir.close(self.io);
        var it = dir.iterate();
        while (it.next(self.io) catch null) |entry| {
            if (entry.name.len == 0) continue;
            var numeric = true;
            for (entry.name) |ch| {
                if (ch < '0' or ch > '9') {
                    numeric = false;
                    break;
                }
            }
            if (!numeric) continue;
            const status_path = std.fmt.allocPrint(a, "{s}/{s}/status.json", .{ runs_root, entry.name }) catch continue;
            const raw = std.Io.Dir.cwd().readFileAlloc(self.io, status_path, a, .limited(256 * 1024)) catch continue;
            const parsed = std.json.parseFromSlice(Value, a, raw, .{}) catch continue;
            if (parsed.value != .object) continue;
            const obj = parsed.value.object;
            const state_v = obj.get("state") orelse continue;
            if (state_v != .string) continue;
            const terminal = std.mem.eql(u8, state_v.string, "succeeded") or
                std.mem.eql(u8, state_v.string, "failed") or
                std.mem.eql(u8, state_v.string, "cancelled");
            if (!terminal) continue;
            const fin_v = obj.get("finished_at_epoch") orelse continue;
            const finished: i64 = switch (fin_v) {
                .integer => |i| i,
                .float => |f| @intFromFloat(f),
                else => continue,
            };
            if (finished >= cutoff) continue;
            const run_dir = std.fmt.allocPrint(a, "{s}/{s}", .{ runs_root, entry.name }) catch continue;
            std.Io.Dir.cwd().deleteTree(self.io, run_dir) catch {};
        }
    }

    fn parseFrontmatter(a: std.mem.Allocator, content: []const u8) struct { name: []const u8, description: []const u8 } {
        var name: []const u8 = "";
        var description: []const u8 = "";
        if (!std.mem.startsWith(u8, content, "---")) return .{ .name = name, .description = description };
        var it = std.mem.splitScalar(u8, content, '\n');
        _ = it.next();
        var desc_buf: std.ArrayList(u8) = .empty;
        var collecting = false;
        while (it.next()) |raw_line| {
            const line = std.mem.trimEnd(u8, raw_line, "\r");
            if (collecting) {
                if (line.len > 0 and (line[0] == ' ' or line[0] == '\t')) {
                    const t = std.mem.trim(u8, line, " \t");
                    if (t.len > 0) {
                        if (desc_buf.items.len > 0) desc_buf.append(a, ' ') catch {};
                        desc_buf.appendSlice(a, t) catch {};
                    }
                    continue;
                }
                collecting = false;
            }
            if (std.mem.eql(u8, line, "---")) break;
            if (std.mem.startsWith(u8, line, "name:")) {
                name = std.mem.trim(u8, line[5..], " \t\"");
            } else if (std.mem.startsWith(u8, line, "description:")) {
                const v = std.mem.trim(u8, line[12..], " \t");
                if (std.mem.eql(u8, v, ">") or std.mem.eql(u8, v, ">-") or std.mem.eql(u8, v, "|") or std.mem.eql(u8, v, "|-")) {
                    desc_buf.clearRetainingCapacity();
                    collecting = true;
                } else {
                    description = std.mem.trim(u8, v, " \t\"");
                }
            }
        }
        if (desc_buf.items.len > 0) {
            description = desc_buf.toOwnedSlice(a) catch description;
        }
        return .{ .name = name, .description = description };
    }

    fn resolveSkillPath(self: *Server, a: std.mem.Allocator, path: []const u8) []const u8 {
        const abs = std.Io.Dir.cwd().realPathFileAlloc(self.io, path, a) catch return path;
        return abs;
    }

    fn collectSkills(self: *Server, a: std.mem.Allocator) !std.ArrayList(SkillRef) {
        var out: std.ArrayList(SkillRef) = .empty;
        const curated = [_]struct { id: []const u8, name: []const u8, desc: []const u8, path: []const u8 }{
            .{ .id = "mcp-debug", .name = "automation-mcp 调试指南", .desc = "automation-mcp 工具清单、分数语义、典型调试流程与纪律", .path = "docs/mcp.md" },
            .{ .id = "best-practices", .name = "automation 最佳实践", .desc = "点击识别纪律、模板 mask 规范与常见反模式", .path = "docs/best-practices.md" },
            .{ .id = "agents-guide", .name = "automation AGENTS 指南", .desc = "项目结构、构建验证、通信契约与移植纪律", .path = "AGENTS.md" },
        };
        for (curated) |c| {
            const file = std.Io.Dir.cwd().openFile(self.io, c.path, .{}) catch continue;
            file.close(self.io);
            try out.append(a, .{
                .id = c.id,
                .name = c.name,
                .description = c.desc,
                .path = self.resolveSkillPath(a, c.path),
                .uri = try std.fmt.allocPrint(a, "automation://skills/{s}", .{c.id}),
            });
        }
        for (self.extensions) |ext| {
            for (ext.skills) |c| {
                const file = std.Io.Dir.cwd().openFile(self.io, c.path, .{}) catch continue;
                file.close(self.io);
                var duplicate = false;
                for (out.items) |s| {
                    if (std.mem.eql(u8, s.id, c.id)) {
                        duplicate = true;
                        break;
                    }
                }
                if (duplicate) continue;
                try out.append(a, .{
                    .id = c.id,
                    .name = c.name,
                    .description = c.description,
                    .path = self.resolveSkillPath(a, c.path),
                    .uri = try std.fmt.allocPrint(a, "automation://skills/{s}", .{c.id}),
                });
            }
        }
        const skills_root = ".agents/skills";
        var dir = std.Io.Dir.cwd().openDir(self.io, skills_root, .{ .iterate = true }) catch return out;
        defer dir.close(self.io);
        var it = dir.iterate();
        while (it.next(self.io) catch null) |entry| {
            if (entry.name.len == 0 or std.mem.indexOfScalar(u8, entry.name, '.') != null) continue;
            const path = std.fmt.allocPrint(a, "{s}/{s}/SKILL.md", .{ skills_root, entry.name }) catch continue;
            const content = std.Io.Dir.cwd().readFileAlloc(self.io, path, a, .limited(256 * 1024)) catch continue;
            const fm = parseFrontmatter(a, content);
            var duplicate = false;
            for (out.items) |s| {
                if (std.mem.eql(u8, s.id, entry.name)) {
                    duplicate = true;
                    break;
                }
            }
            if (duplicate) continue;
            try out.append(a, .{
                .id = try a.dupe(u8, entry.name),
                .name = if (fm.name.len > 0) try a.dupe(u8, fm.name) else try a.dupe(u8, entry.name),
                .description = try a.dupe(u8, if (fm.description.len > 0) fm.description else "项目技能"),
                .path = self.resolveSkillPath(a, path),
                .uri = try std.fmt.allocPrint(a, "automation://skills/{s}", .{entry.name}),
            });
        }
        // 字典序，便于客户端稳定展示。
        var i: usize = 1;
        while (i < out.items.len) : (i += 1) {
            var j: usize = i;
            while (j > 0 and std.mem.order(u8, out.items[j - 1].id, out.items[j].id) == .gt) : (j -= 1) {
                std.mem.swap(SkillRef, &out.items[j - 1], &out.items[j]);
            }
        }
        return out;
    }

    fn readSkillContent(self: *Server, a: std.mem.Allocator, skill_id: []const u8) !?[]u8 {
        var skills = try self.collectSkills(a);
        defer skills.deinit(a);
        for (skills.items) |s| {
            if (!std.mem.eql(u8, s.id, skill_id)) continue;
            return try std.Io.Dir.cwd().readFileAlloc(self.io, s.path, a, .limited(1 << 20));
        }
        return null;
    }

    fn skillsListResult(self: *Server, a: std.mem.Allocator) !Value {
        var skills = try self.collectSkills(a);
        defer skills.deinit(a);
        var arr: Arr = .init(a);
        for (skills.items) |s| {
            var item: Obj = .empty;
            try putString(&item, a, "id", s.id);
            try putString(&item, a, "name", s.name);
            try putString(&item, a, "description", s.description);
            try putString(&item, a, "path", s.path);
            try putString(&item, a, "uri", s.uri);
            try arr.append(.{ .object = item });
        }
        var r: Obj = .empty;
        try r.put(a, "skills", .{ .array = arr });
        return .{ .object = r };
    }

    fn getSkillResult(self: *Server, a: std.mem.Allocator, skill_id: []const u8) !Value {
        var skills = try self.collectSkills(a);
        defer skills.deinit(a);
        for (skills.items) |s| {
            if (!std.mem.eql(u8, s.id, skill_id)) continue;
            const content = try std.Io.Dir.cwd().readFileAlloc(self.io, s.path, a, .limited(1 << 20));
            var r: Obj = .empty;
            try putString(&r, a, "id", s.id);
            try putString(&r, a, "name", s.name);
            try putString(&r, a, "description", s.description);
            try putString(&r, a, "path", s.path);
            try putString(&r, a, "uri", s.uri);
            try putString(&r, a, "content", content);
            return self.okValue(a, .{ .object = r });
        }
        const msg = try std.fmt.allocPrint(a, "未知技能: {s}（先调用 list_skills）", .{skill_id});
        return self.failText(a, msg);
    }

    fn createRunRecord(self: *Server, a: std.mem.Allocator, run_id: u64, task_id_arg: []const u8, snap: api.Status) !*RunRecord {
        _ = a;
        const alloc = self.alloc;
        const rec = try alloc.create(RunRecord);
        const now_sec = nowEpochSecs(self.io);
        rec.* = .{
            .id = run_id,
            .started_epoch = now_sec,
            .updated_epoch = now_sec,
        };
        errdefer {
            rec.free(alloc);
            alloc.destroy(rec);
        }
        const task_id = if (snap.task_id.len > 0) snap.task_id else task_id_arg;
        const task_name = if (snap.task_name.len > 0) snap.task_name else task_id;
        rec.task_id = try alloc.dupe(u8, task_id);
        rec.task_name = try alloc.dupe(u8, task_name);
        rec.phase = try alloc.dupe(u8, if (snap.stage.len > 0) snap.stage else "启动中");
        rec.progress = try alloc.dupe(u8, snap.progress);
        rec.artifact_dir = try std.fmt.allocPrint(alloc, "{s}/runs/{d}", .{ self.screenshot_dir, run_id });
        rec.log_path = try std.fmt.allocPrint(alloc, "{s}/runs/{d}/run.log", .{ self.screenshot_dir, run_id });
        rec.status_path = try std.fmt.allocPrint(alloc, "{s}/runs/{d}/status.json", .{ self.screenshot_dir, run_id });
        std.Io.Dir.cwd().createDirPath(self.io, rec.artifact_dir) catch {};
        const shots = std.fmt.allocPrint(alloc, "{s}/screenshots", .{rec.artifact_dir}) catch null;
        if (shots) |sp| {
            defer alloc.free(sp);
            std.Io.Dir.cwd().createDirPath(self.io, sp) catch {};
        }
        return rec;
    }

    fn findRunLocked(self: *Server, run_id: u64) ?*RunRecord {
        for (self.runs.items) |rec| {
            if (rec.id == run_id) return rec;
        }
        return null;
    }

    fn activeRunLocked(self: *Server) ?*RunRecord {
        var i = self.runs.items.len;
        while (i > 0) {
            i -= 1;
            const rec = self.runs.items[i];
            if (!runStateTerminal(rec.state)) return rec;
        }
        return null;
    }

    fn callTool(self: *Server, a: std.mem.Allocator, name: []const u8, args: Value) !Value {
        self.reapThreads();
        self.maybeCleanupRuns(a);
        if (std.mem.eql(u8, name, "list_skills")) {
            return self.okValue(a, try self.skillsListResult(a));
        }
        if (std.mem.eql(u8, name, "get_skill")) {
            const skill_id = getStr(args, "skill_id") orelse return self.missing(a, "skill_id");
            return self.getSkillResult(a, skill_id);
        }
        if (std.mem.eql(u8, name, "run_status")) {
            const rid = getInt(args, "run_id", 0);
            self.runs_mutex.lockUncancelable(self.io);
            const rec_opt: ?*RunRecord = if (rid > 0)
                self.findRunLocked(@intCast(rid))
            else if (self.runs.items.len > 0)
                self.runs.items[self.runs.items.len - 1]
            else
                null;
            if (rec_opt) |rec| {
                var obj: Obj = .empty;
                self.fillRunJson(a, &obj, rec) catch |err| {
                    self.runs_mutex.unlock(self.io);
                    return err;
                };
                self.runs_mutex.unlock(self.io);
                return self.okValue(a, .{ .object = obj });
            }
            self.runs_mutex.unlock(self.io);
            if (rid > 0) {
                const msg = try std.fmt.allocPrint(a, "未知 run_id: {d}", .{rid});
                return self.failText(a, msg);
            }
            return self.failText(a, "暂无运行记录（先调用 start_task）");
        }
        if (std.mem.eql(u8, name, "list_devices")) {
            const data = try self.eng.devicesJson(a);
            return self.ok(a, data);
        }
        if (std.mem.eql(u8, name, "connect_device")) {
            const serial = getStr(args, "serial") orelse return self.missing(a, "serial");
            self.eng.connect(serial) catch return self.failEngine(a, "连接设备失败");
            var snap = try self.eng.snapshotDup(a);
            defer Engine.freeStatus(a, &snap);
            var r: Obj = .empty;
            try putString(&r, a, "device", snap.device);
            try r.put(a, "connected", .{ .bool = snap.connected });
            return self.okValue(a, .{ .object = r });
        }
        if (std.mem.eql(u8, name, "notify_status")) {
            const hub = self.notify orelse return self.textResult(a, "通知中枢未初始化", true);
            const data = try hub.statusJson(a);
            return self.ok(a, data);
        }
        if (std.mem.eql(u8, name, "notify_test")) {
            const hub = self.notify orelse return self.textResult(a, "通知中枢未初始化", true);
            const text = getStr(args, "text") orelse "automation-mcp 通知测试";
            hub.sendTest(text);
            return self.textResult(a, "测试消息已入队（用 notify_status 看最近错误）", false);
        }
        if (std.mem.eql(u8, name, "status")) {
            const data = try self.eng.statusJson(a);
            return self.ok(a, data);
        }
        if (std.mem.eql(u8, name, "perf_monitor")) {
            const since: u64 = @intCast(@max(@as(i64, 0), getInt(args, "since", 0)));
            const run_id: u64 = @intCast(@max(@as(i64, 0), getInt(args, "run_id", 0)));
            const limit: usize = @intCast(@max(@as(i64, 0), @min(getInt(args, "limit", 0), 1800)));
            const data = self.eng.perfSnapshotJson(a, since, run_id, limit) catch return self.failEngine(a, "性能监控快照读取失败");
            return self.ok(a, data);
        }
        if (std.mem.eql(u8, name, "perf_runs")) {
            const data = self.eng.perfRunsJson(a) catch return self.failEngine(a, "性能监控历史列表读取失败");
            return self.ok(a, data);
        }
        if (std.mem.eql(u8, name, "perf_history")) {
            const run_id: u64 = @intCast(@max(@as(i64, 0), getInt(args, "run_id", 0)));
            const since: u64 = @intCast(@max(@as(i64, 0), getInt(args, "since", 0)));
            const limit: usize = @intCast(@max(@as(i64, 0), @min(getInt(args, "limit", 0), 1800)));
            const data = self.eng.perfHistoryJson(a, run_id, since, limit) catch return self.failEngine(a, "性能监控历史读取失败");
            return self.ok(a, data);
        }
        if (std.mem.eql(u8, name, "perf")) {
            const s = self.eng.takePerf();
            var r: Obj = .empty;
            try putInt(&r, a, "refresh_count", s.refresh_count);
            try putInt(&r, a, "refresh_ns", @intCast(s.refresh_ns));
            try putInt(&r, a, "match_count", s.match_count);
            try putInt(&r, a, "match_ns", @intCast(s.match_ns));
            try putInt(&r, a, "batch_count", s.batch_count);
            try putInt(&r, a, "batch_parallel_count", s.batch_parallel_count);
            try putInt(&r, a, "match_cache_hit", s.match_cache_hit);
            try putInt(&r, a, "ocr_count", s.ocr_count);
            try putInt(&r, a, "ocr_ns", @intCast(s.ocr_ns));
            try putInt(&r, a, "ocr_cache_hit", s.ocr_cache_hit);
            try putInt(&r, a, "ocr_batch_count", s.ocr_batch_count);
            try putInt(&r, a, "ocr_batch_rois", s.ocr_batch_rois);
            try putInt(&r, a, "frame_skip_count", s.frame_skip_count);
            try putInt(&r, a, "tap_count", s.tap_count);
            return self.okValue(a, .{ .object = r });
        }
        if (std.mem.eql(u8, name, "list_tasks")) {
            const data = try self.eng.tasksJson(a);
            return self.ok(a, data);
        }
        if (std.mem.eql(u8, name, "list_flows")) {
            const data = self.eng.flowsJson(a) catch return self.failEngine(a, "流程列表读取失败");
            const out = try std.fmt.allocPrint(a, "{{\"generation\":{d},\"flows\":{s}}}", .{ self.eng.flowGeneration(), data });
            return self.ok(a, out);
        }
        if (std.mem.eql(u8, name, "reload_flows")) {
            const res = self.eng.reloadFlows() catch return self.failEngine(a, "流程重载失败");
            return self.okValue(a, .{ .object = blk: {
                var r: Obj = .empty;
                try putInt(&r, a, "count", @intCast(res.count));
                try putInt(&r, a, "generation", @intCast(res.generation));
                break :blk r;
            } });
        }
        if (std.mem.eql(u8, name, "start_task")) {
            const task_id = getStr(args, "task_id") orelse return self.missing(a, "task_id");
            const opts_json = std.json.Stringify.valueAlloc(a, args, .{}) catch return self.failText(a, "任务选项序列化失败");
            defer a.free(opts_json);
            const interval = getInt(args, "interval_ms", 800);
            const start_cursor = self.eng.lastEventId();
            self.eng.startTaskJson(task_id, interval, opts_json) catch return self.failEngine(a, "启动任务失败");
            const run_id = self.eng.currentTaskRunId();
            var snap = try self.eng.snapshotDup(a);
            defer Engine.freeStatus(a, &snap);
            const rec = self.createRunRecord(a, run_id, task_id, snap) catch return self.failEngine(a, "运行记录创建失败");
            self.runs_mutex.lockUncancelable(self.io);
            self.runs.append(self.alloc, rec) catch {
                self.runs_mutex.unlock(self.io);
                rec.free(self.alloc);
                self.alloc.destroy(rec);
                return self.failEngine(a, "运行记录保存失败");
            };
            self.runs_mutex.unlock(self.io);
            self.writeRunStatus(rec);
            if (self.alloc.create(WorkerHandle)) |wh| {
                wh.* = .{ .thread = undefined };
                if (std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, watchRun, .{ self, rec, start_cursor, wh })) |th| {
                    wh.thread = th;
                    self.threads.append(self.alloc, wh) catch {
                        th.join();
                        self.alloc.destroy(wh);
                    };
                } else |_| {
                    self.alloc.destroy(wh);
                }
            } else |_| {}
            var r: Obj = .empty;
            try r.put(a, "started", .{ .bool = true });
            self.runs_mutex.lockUncancelable(self.io);
            self.fillRunJson(a, &r, rec) catch {};
            self.runs_mutex.unlock(self.io);
            return self.okValue(a, .{ .object = r });
        }
        if (std.mem.eql(u8, name, "stop_task")) {
            const rid = getInt(args, "run_id", 0);
            if (rid > 0) {
                self.runs_mutex.lockUncancelable(self.io);
                const rec = self.findRunLocked(@intCast(rid)) orelse {
                    self.runs_mutex.unlock(self.io);
                    const msg = try std.fmt.allocPrint(a, "未知 run_id: {d}", .{rid});
                    return self.failText(a, msg);
                };
                var spawn_stop = false;
                if (!runStateTerminal(rec.state)) {
                    rec.stop_requested = true;
                    if (rec.state == .running) rec.state = .stopping;
                    if (!rec.stop_dispatched) {
                        rec.stop_dispatched = true;
                        spawn_stop = true;
                    }
                }
                var r: Obj = .empty;
                self.fillRunJson(a, &r, rec) catch {};
                self.runs_mutex.unlock(self.io);
                if (spawn_stop) {
                    if (self.alloc.create(WorkerHandle)) |wh| {
                        wh.* = .{ .thread = undefined };
                        if (std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, stopRunWorker, .{ self, wh })) |th| {
                            wh.thread = th;
                            self.threads.append(self.alloc, wh) catch {
                                th.join();
                                self.alloc.destroy(wh);
                            };
                        } else |_| {
                            self.alloc.destroy(wh);
                        }
                    } else |_| {}
                    self.writeRunStatus(rec);
                }
                return self.okValue(a, .{ .object = r });
            }
            // 兼容旧行为：不带 run_id 时同步停止当前任务。
            const cur_id = self.eng.currentTaskRunId();
            self.runs_mutex.lockUncancelable(self.io);
            if (self.findRunLocked(cur_id)) |rec| {
                if (!runStateTerminal(rec.state)) {
                    rec.stop_requested = true;
                    if (rec.state == .running) rec.state = .stopping;
                }
            }
            self.runs_mutex.unlock(self.io);
            self.eng.stopTask();
            return self.ok(a, "{\"stopped\":true}");
        }
        if (std.mem.eql(u8, name, "scheduler_list")) {
            const data = self.eng.schedulerJson(a) catch return self.failEngine(a, "排程状态读取失败");
            return self.ok(a, data);
        }
        if (std.mem.eql(u8, name, "scheduler_upsert")) {
            const body = std.json.Stringify.valueAlloc(a, args, .{}) catch return self.failText(a, "排程参数序列化失败");
            defer a.free(body);
            self.eng.schedulerUpsert(body) catch |err| {
                if (err == error.PersistFailed) return self.failText(a, "排程保存失败");
                const msg = try std.fmt.allocPrint(a, "排程配置无效: {s}", .{@errorName(err)});
                return self.failText(a, msg);
            };
            const data = self.eng.schedulerJson(a) catch return self.failEngine(a, "排程状态读取失败");
            return self.ok(a, data);
        }
        if (std.mem.eql(u8, name, "scheduler_delete")) {
            const id = getStr(args, "id") orelse return self.missing(a, "id");
            const deleted = self.eng.schedulerDelete(id) catch return self.failText(a, "排程保存失败");
            if (!deleted) return self.failText(a, "未找到计划任务");
            return self.ok(a, "{\"deleted\":true}");
        }
        if (std.mem.eql(u8, name, "scheduler_set_enabled")) {
            const id = getStr(args, "id") orelse return self.missing(a, "id");
            const enabled = getBool(args, "enabled", true);
            const updated = self.eng.schedulerSetEnabled(id, enabled) catch return self.failText(a, "排程保存失败");
            if (!updated) return self.failText(a, "未找到计划任务");
            const data = self.eng.schedulerJson(a) catch return self.failEngine(a, "排程状态读取失败");
            return self.ok(a, data);
        }
        if (std.mem.eql(u8, name, "scheduler_run_now")) {
            const id = getStr(args, "id") orelse return self.missing(a, "id");
            const queued = self.eng.schedulerRunNow(id) catch return self.failText(a, "排程保存失败");
            if (!queued) return self.failText(a, "未找到计划任务");
            return self.ok(a, "{\"queued\":true}");
        }
        if (std.mem.eql(u8, name, "reload_templates")) {
            const n = self.eng.reloadTemplates() catch return self.failText(a, "模板重载失败");
            const sr = self.eng.reloadStrategies(a, "") catch return self.failText(a, "关卡策略包校验失败");
            const game_val = parseGameExtra(a, sr.extra_json);
            var r: Obj = .empty;
            try putInt(&r, a, "count", @intCast(n));
            try putInt(&r, a, "loaded_count", @intCast(self.eng.templates.loadedCount()));
            try putInt(&r, a, "file_count", @intCast(self.eng.templates.fileCount()));
            try r.put(a, "game", game_val);
            return self.okValue(a, .{ .object = r });
        }
        if (std.mem.eql(u8, name, "reload_strategies")) {
            const custom = getStr(args, "config") orelse "";
            const sr = self.eng.reloadStrategies(self.alloc, custom) catch return self.failText(a, "关卡策略包校验失败");
            defer if (sr.extra_json.len > 0) self.alloc.free(sr.extra_json);
            const game_val = parseGameExtra(a, sr.extra_json);
            var r: Obj = .empty;
            try putInt(&r, a, "count", @intCast(sr.count));
            try r.put(a, "game", game_val);
            return self.okValue(a, .{ .object = r });
        }
        if (std.mem.eql(u8, name, "publish_log")) {
            const message = getStr(args, "message") orelse return self.missing(a, "message");
            const level = getStr(args, "level") orelse "info";
            self.eng.publishLog(level, message);
            return self.ok(a, "{\"published\":true}");
        }
        if (std.mem.eql(u8, name, "events")) {
            var cursor = getInt(args, "after_id", 0);
            const limit = @min(getInt(args, "limit", 50), @as(i64, 256));
            var arr: Arr = .init(a);
            var n: i64 = 0;
            while (n < limit) : (n += 1) {
                const ev = self.eng.eventAfter(@intCast(cursor), self.alloc) catch break;
                const copy = ev orelse break;
                defer self.alloc.free(copy.data);
                const copy_json = try a.dupe(u8, copy.data);
                var item: Obj = .empty;
                try putInt(&item, a, "id", @intCast(copy.id));
                try putString(&item, a, "event", try a.dupe(u8, copy.event));
                var data_val = std.json.parseFromSliceLeaky(Value, a, copy_json, .{}) catch blk: {
                    break :blk Value{ .string = copy_json };
                };
                try item.put(a, "data", data_val);
                try arr.append(.{ .object = item });
                cursor = @intCast(copy.id);
                _ = &data_val;
            }
            var r: Obj = .empty;
            try r.put(a, "events", .{ .array = arr });
            return self.okValue(a, .{ .object = r });
        }
        if (std.mem.eql(u8, name, "template_names")) {
            const prefix = getStr(args, "prefix") orelse "";
            const names = self.eng.templates.names(prefix) catch return self.failText(a, "模板目录读取失败");
            defer {
                for (names) |s| self.alloc.free(s);
                self.alloc.free(names);
            }
            var arr: Arr = .init(a);
            for (names) |s| try arr.append(.{ .string = try a.dupe(u8, s) });
            var r: Obj = .empty;
            try r.put(a, "names", .{ .array = arr });
            return self.okValue(a, .{ .object = r });
        }

        // 游戏包扩展工具。
        for (self.extensions) |ext| {
            for (ext.tools) |tool| {
                if (!std.mem.eql(u8, name, tool.def.name)) continue;
                var tctx = mcp_ext.ToolContext{ .alloc = a, .io = self.io, .engine = self.eng };
                return tool.handler(&tctx, args);
            }
        }

        // 以下工具需要设备帧：统一构造一个 Context（复用引擎的设备/模板/OCR）。
        var ctx = self.eng.createContext();
        defer ctx.deinit();
        if (std.mem.eql(u8, name, "tap")) {
            const x = getFloat(args, "x", std.math.nan(f64));
            const y = getFloat(args, "y", std.math.nan(f64));
            if (std.math.isNan(x) or std.math.isNan(y)) return self.missing(a, "x/y");
            // ctx.tap 收 0..1 归一化坐标；工具参数是 1280x720 基准的像素坐标。
            const n = vision.toNormalized(@intFromFloat(x), @intFromFloat(y));
            ctx.tap(n.x, n.y) catch return self.failEngine(a, "点击失败");
            var r: Obj = .empty;
            try r.put(a, "tapped", .{ .bool = true });
            try r.put(a, "x", numberValue(f64, x));
            try r.put(a, "y", numberValue(f64, y));
            return self.okValue(a, .{ .object = r });
        }
        if (std.mem.eql(u8, name, "swipe")) {
            const x1 = getFloat(args, "x1", std.math.nan(f64));
            const y1 = getFloat(args, "y1", std.math.nan(f64));
            const x2 = getFloat(args, "x2", std.math.nan(f64));
            const y2 = getFloat(args, "y2", std.math.nan(f64));
            if (std.math.isNan(x1) or std.math.isNan(y1) or std.math.isNan(x2) or std.math.isNan(y2)) return self.missing(a, "x1/y1/x2/y2");
            const duration: i32 = @intCast(getInt(args, "duration_ms", 300));
            const n1 = vision.toNormalized(@intFromFloat(x1), @intFromFloat(y1));
            const n2 = vision.toNormalized(@intFromFloat(x2), @intFromFloat(y2));
            ctx.swipe(n1.x, n1.y, n2.x, n2.y, duration) catch return self.failEngine(a, "滑动失败");
            return self.ok(a, "{\"swiped\":true}");
        }
        if (std.mem.eql(u8, name, "key")) {
            const key: i32 = @intCast(getInt(args, "key", 4));
            ctx.key(key) catch return self.failEngine(a, "按键失败");
            var r: Obj = .empty;
            try putInt(&r, a, "key", key);
            return self.okValue(a, .{ .object = r });
        }
        if (std.mem.eql(u8, name, "input_text")) {
            const text = getStr(args, "text") orelse return self.missing(a, "text");
            ctx.text(text) catch return self.failEngine(a, "输入文本失败");
            return self.ok(a, "{\"input\":true}");
        }
        if (std.mem.eql(u8, name, "screenshot")) {
            var seq: u64 = 0;
            // 调试截图必须实时：captureNow 无条件现抓，不用任务缓存帧。
            const jpg = self.eng.captureNow(&seq) catch return self.failEngine(a, "截图失败");
            defer self.alloc.free(jpg);
            const target_dir: []u8 = blk: {
                const cur_run = self.eng.currentTaskRunId();
                if (self.eng.isTaskRunning() and cur_run > 0) {
                    self.runs_mutex.lockUncancelable(self.io);
                    const rec_opt = self.findRunLocked(cur_run);
                    var found_dir: ?[]u8 = null;
                    if (rec_opt) |rec| {
                        found_dir = std.fmt.allocPrint(self.alloc, "{s}/screenshots", .{rec.artifact_dir}) catch null;
                    }
                    self.runs_mutex.unlock(self.io);
                    if (found_dir) |d| break :blk d;
                }
                break :blk std.fmt.allocPrint(self.alloc, "{s}/observations", .{self.screenshot_dir}) catch return self.failText(a, "路径分配失败");
            };
            defer self.alloc.free(target_dir);
            std.Io.Dir.cwd().createDirPath(self.io, target_dir) catch return self.failText(a, "截图目录创建失败");
            var name_buf: [128]u8 = undefined;
            const stamp = nowEpochMs(self.io);
            const file_name = if (getStr(args, "filename")) |f|
                sanitizeScreenshotFilename(f) orelse return self.failText(a, "非法截图文件名（仅允许不含路径的 .jpg/.jpeg/.png 文件名，长度 <= 128）")
            else
                std.fmt.bufPrint(&name_buf, "mcp-{d}-{d}.jpg", .{ stamp, seq }) catch "shot.jpg";
            const path = std.fmt.allocPrint(a, "{s}/{s}", .{ target_dir, file_name }) catch return self.failText(a, "路径分配失败");
            var file = std.Io.Dir.cwd().createFile(self.io, path, .{}) catch return self.failText(a, "截图写盘失败");
            defer file.close(self.io);
            file.writeStreamingAll(self.io, jpg) catch return self.failText(a, "截图写盘失败");
            var r: Obj = .empty;
            try putString(&r, a, "path", path);
            try putInt(&r, a, "bytes", @intCast(jpg.len));
            try putInt(&r, a, "seq", @intCast(seq));
            try putInt(&r, a, "width", 1280);
            try putInt(&r, a, "height", 720);
            try putInt(&r, a, "captured_at", stamp);
            try r.put(a, "cached", .{ .bool = false });
            if (getBool(args, "inline", false)) {
                const enc = std.base64.standard.Encoder;
                const buf = try a.alloc(u8, enc.calcSize(jpg.len));
                const b64 = enc.encode(buf, jpg);
                var content: Arr = .init(a);
                var text_item: Obj = .empty;
                try putString(&text_item, a, "type", "text");
                try putString(&text_item, a, "text", try std.json.Stringify.valueAlloc(a, Value{ .object = r }, .{}));
                try content.append(.{ .object = text_item });
                var img_item: Obj = .empty;
                try putString(&img_item, a, "type", "image");
                try putString(&img_item, a, "data", b64);
                try putString(&img_item, a, "mimeType", "image/jpeg");
                try content.append(.{ .object = img_item });
                var root: Obj = .empty;
                try root.put(a, "content", .{ .array = content });
                return .{ .object = root };
            }
            return self.okValue(a, .{ .object = r });
        }
        if (std.mem.eql(u8, name, "frame_info")) {
            const img = ctx.refresh() catch return self.failEngine(a, "取帧失败");
            var r: Obj = .empty;
            try putInt(&r, a, "width", @intCast(img.width));
            try putInt(&r, a, "height", @intCast(img.height));
            try putInt(&r, a, "seq", @intCast(self.eng.frame_seq));
            return self.okValue(a, .{ .object = r });
        }
        if (std.mem.eql(u8, name, "ocr")) {
            const roi = getRect(args);
            _ = ctx.refresh() catch return self.failEngine(a, "取帧失败");
            const text = ctx.ocrText(roi) catch |err| {
                const msg = try std.fmt.allocPrint(a, "OCR 失败: {s}", .{@errorName(err)});
                return self.failText(a, msg);
            };
            defer ctx.deps.allocator.free(text);
            var r: Obj = .empty;
            try putString(&r, a, "text", text);
            return self.okValue(a, .{ .object = r });
        }
        if (std.mem.eql(u8, name, "ocr_area")) {
            const roi = getRect(args);
            _ = ctx.refresh() catch return self.failEngine(a, "取帧失败");
            const frame = ctx.frame() orelse return self.failText(a, "无帧");
            var crop = ctx.cropImage(frame, roi) catch |err| {
                const msg = try std.fmt.allocPrint(a, "裁剪失败: {s}", .{@errorName(err)});
                return self.failText(a, msg);
            };
            defer crop.deinit(ctx.deps.allocator);
            const ocr_impl = ctx.deps.ocr orelse return self.failText(a, "OCR 未启用");
            const lines = ocr_impl.area(a, &crop) catch |err| {
                const msg = try std.fmt.allocPrint(a, "OCR area 失败: {s}", .{@errorName(err)});
                return self.failText(a, msg);
            };
            defer {
                for (lines) |l| a.free(l);
                a.free(lines);
            }
            var arr: Arr = .init(a);
            for (lines) |l| try arr.append(.{ .string = try a.dupe(u8, l) });
            var r: Obj = .empty;
            try r.put(a, "lines", .{ .array = arr });
            return self.okValue(a, .{ .object = r });
        }
        if (std.mem.eql(u8, name, "match") or std.mem.eql(u8, name, "match_any") or std.mem.eql(u8, name, "wait_template")) {
            const roi = getRect(args);
            const threshold = getFloat(args, "threshold", 0.05);
            if (std.mem.eql(u8, name, "match_any")) {
                var names: std.ArrayList([]const u8) = .empty;
                if (args == .object) {
                    if (args.object.get("names")) |v| {
                        if (v == .array) {
                            for (v.array.items) |item| {
                                if (item == .string) try names.append(a, item.string);
                            }
                        }
                    }
                }
                if (names.items.len == 0) return self.missing(a, "names");
                _ = ctx.refresh() catch return self.failEngine(a, "取帧失败");
                if (ctx.ocvReady() == null) return self.failEngine(a, "OpenCV shim 不可用");
                for (names.items) |tname| {
                    const tmpl = self.eng.templates.load(tname) catch continue;
                    const res = ctx.matchInfoTemplate(tmpl, roi, threshold);
                    if (res.score <= threshold) {
                        var r: Obj = .empty;
                        try putString(&r, a, "name", tname);
                        try r.put(a, "score", numberValue(f64, res.score));
                        try putInt(&r, a, "x", res.x);
                        try putInt(&r, a, "y", res.y);
                        try putInt(&r, a, "center_x", res.x + @divTrunc(@as(i32, @intCast(tmpl.width)), 2));
                        try putInt(&r, a, "center_y", res.y + @divTrunc(@as(i32, @intCast(tmpl.height)), 2));
                        return self.okValue(a, .{ .object = r });
                    }
                }
                return self.ok(a, "{\"hit\":null}");
            }

            const tname = getStr(args, "name") orelse return self.missing(a, "name");
            const tmpl = self.eng.templates.load(tname) catch |err| {
                const msg = try std.fmt.allocPrint(a, "模板加载失败 {s}: {s}", .{ tname, @errorName(err) });
                return self.failText(a, msg);
            };
            const timeout = getInt(args, "timeout_ms", 10000);
            const interval: i64 = @max(getInt(args, "interval_ms", 300), 10);
            const start_ms = std.Io.Timestamp.now(self.io, .real).toMilliseconds();
            while (true) {
                _ = ctx.refresh() catch return self.failEngine(a, "取帧失败");
                if (ctx.ocvReady() == null) return self.failEngine(a, "OpenCV shim 不可用");
                const res = ctx.matchInfoTemplate(tmpl, roi, threshold);
                if (res.score <= threshold or std.mem.eql(u8, name, "match")) {
                    var r: Obj = .empty;
                    try putString(&r, a, "name", tname);
                    try r.put(a, "score", numberValue(f64, res.score));
                    try r.put(a, "found", .{ .bool = res.score <= threshold });
                    try putInt(&r, a, "x", res.x);
                    try putInt(&r, a, "y", res.y);
                    try putInt(&r, a, "center_x", res.x + @divTrunc(@as(i32, @intCast(tmpl.width)), 2));
                    try putInt(&r, a, "center_y", res.y + @divTrunc(@as(i32, @intCast(tmpl.height)), 2));
                    try r.put(a, "threshold", numberValue(f64, threshold));
                    return self.okValue(a, .{ .object = r });
                }
                if (std.Io.Timestamp.now(self.io, .real).toMilliseconds() - start_ms >= timeout) {
                    const msg = try std.fmt.allocPrint(a, "等待 {s} 超时（{d}ms）", .{ tname, timeout });
                    return self.failText(a, msg);
                }
                self.io.sleep(std.Io.Duration.fromMilliseconds(interval), .awake) catch {};
            }
        }
        return self.failText(a, "未知工具");
    }

    fn taskToolOverride(self: *Server) ?mcp_ext.ToolOverride {
        for (self.extensions) |ext| {
            if (ext.start_task) |ov| return ov;
        }
        return null;
    }

    fn toolsList(self: *Server, a: std.mem.Allocator) !Value {
        var arr: Arr = .init(a);
        for (tool_defs) |def| {
            var t: Obj = .empty;
            try putString(&t, a, "name", def.name);
            const override = if (std.mem.eql(u8, def.name, "start_task")) self.taskToolOverride() else null;
            const description = if (override) |ov| ov.description orelse def.description else def.description;
            const schema_src = if (override) |ov| ov.schema orelse def.schema else def.schema;
            try putString(&t, a, "description", description);
            const schema = try std.json.parseFromSliceLeaky(Value, a, schema_src, .{});
            try t.put(a, "inputSchema", schema);
            try arr.append(.{ .object = t });
        }
        for (self.extensions) |ext| {
            for (ext.tools) |tool| {
                var t: Obj = .empty;
                try putString(&t, a, "name", tool.def.name);
                try putString(&t, a, "description", tool.def.description);
                const schema = try std.json.parseFromSliceLeaky(Value, a, tool.def.schema, .{});
                try t.put(a, "inputSchema", schema);
                try arr.append(.{ .object = t });
            }
        }
        var r: Obj = .empty;
        try r.put(a, "tools", .{ .array = arr });
        return .{ .object = r };
    }

    fn initialize(self: *Server, a: std.mem.Allocator) !Value {
        _ = self;
        var tools_cap: Obj = .empty;
        try tools_cap.put(a, "listChanged", .{ .bool = false });
        var res_cap: Obj = .empty;
        try res_cap.put(a, "listChanged", .{ .bool = false });
        var caps: Obj = .empty;
        try caps.put(a, "tools", .{ .object = tools_cap });
        try caps.put(a, "resources", .{ .object = res_cap });
        var info: Obj = .empty;
        try putString(&info, a, "name", server_name);
        try putString(&info, a, "version", server_version);
        var r: Obj = .empty;
        try putString(&r, a, "protocolVersion", protocol_version);
        try r.put(a, "capabilities", .{ .object = caps });
        try r.put(a, "serverInfo", .{ .object = info });
        try putString(&r, a, "instructions", "调试 automation 前先调用 list_skills 再用 get_skill 读取 mcp-debug / best-practices 等规范。启动任务用 start_task，记录返回的 run_id；用 run_status(run_id) 轮询状态与产物路径（debug/mcp/runs/<run_id>/run.log、status.json、screenshots），用 stop_task(run_id) 异步取消、events 看事件/screenshot 看现场。模板/OCR/点击工具只是验证手段，任务实现仍须识别驱动、fail-closed。");
        return .{ .object = r };
    }

    fn resourcesList(self: *Server, a: std.mem.Allocator) !Value {
        var skills = try self.collectSkills(a);
        defer skills.deinit(a);
        var arr: Arr = .init(a);
        for (skills.items) |s| {
            var item: Obj = .empty;
            try putString(&item, a, "uri", s.uri);
            try putString(&item, a, "name", s.name);
            try putString(&item, a, "description", s.description);
            try putString(&item, a, "mimeType", "text/markdown");
            try arr.append(.{ .object = item });
        }
        var r: Obj = .empty;
        try r.put(a, "resources", .{ .array = arr });
        return .{ .object = r };
    }

    fn resourcesRead(self: *Server, a: std.mem.Allocator, uri: []const u8) !Value {
        const prefix = "automation://skills/";
        if (!std.mem.startsWith(u8, uri, prefix)) {
            const msg = try std.fmt.allocPrint(a, "未知资源 URI: {s}", .{uri});
            return self.failText(a, msg);
        }
        const skill_id = uri[prefix.len..];
        const content = (try self.readSkillContent(a, skill_id)) orelse {
            const msg = try std.fmt.allocPrint(a, "未知技能资源: {s}", .{skill_id});
            return self.failText(a, msg);
        };
        var item: Obj = .empty;
        try putString(&item, a, "uri", uri);
        try putString(&item, a, "mimeType", "text/markdown");
        try putString(&item, a, "text", content);
        var arr: Arr = .init(a);
        try arr.append(.{ .object = item });
        var r: Obj = .empty;
        try r.put(a, "contents", .{ .array = arr });
        return .{ .object = r };
    }

    fn send(writer: *std.Io.Writer, a: std.mem.Allocator, value: Value) !void {
        const text = try std.json.Stringify.valueAlloc(a, value, .{});
        try writer.writeAll(text);
        try writer.writeAll("\n");
    }

    fn rpcError(a: std.mem.Allocator, id: Value, code: i64, message: []const u8) !Value {
        var err_obj: Obj = .empty;
        try putInt(&err_obj, a, "code", code);
        try putString(&err_obj, a, "message", message);
        var r: Obj = .empty;
        try putString(&r, a, "jsonrpc", "2.0");
        try r.put(a, "id", id);
        try r.put(a, "error", .{ .object = err_obj });
        return .{ .object = r };
    }

    /// 处理一行请求；返回 false 表示 stdin 结束。
    fn handleLine(self: *Server, line: []const u8, writer: *std.Io.Writer) !bool {
        var arena = std.heap.ArenaAllocator.init(self.alloc);
        defer arena.deinit();
        const a = arena.allocator();

        const parsed = std.json.parseFromSlice(Value, a, line, .{}) catch {
            try send(writer, a, try rpcError(a, .null, -32700, "Parse error"));
            return true;
        };
        const root = parsed.value;
        if (root != .object) {
            try send(writer, a, try rpcError(a, .null, -32600, "Invalid Request"));
            return true;
        }
        const id_value = root.object.get("id") orelse .null;
        const is_notification = root.object.get("id") == null;
        const method_value = root.object.get("method") orelse {
            if (!is_notification) try send(writer, a, try rpcError(a, id_value, -32600, "Missing method"));
            return true;
        };
        if (method_value != .string) {
            if (!is_notification) try send(writer, a, try rpcError(a, id_value, -32600, "Invalid method"));
            return true;
        }
        const method = method_value.string;
        const params = root.object.get("params") orelse Value{ .object = .empty };

        if (std.mem.eql(u8, method, "notifications/initialized") or std.mem.eql(u8, method, "notifications/cancelled")) {
            return true;
        }

        var result: Value = undefined;
        if (std.mem.eql(u8, method, "initialize")) {
            result = try self.initialize(a);
        } else if (std.mem.eql(u8, method, "ping")) {
            result = .{ .object = .empty };
        } else if (std.mem.eql(u8, method, "tools/list")) {
            result = try self.toolsList(a);
        } else if (std.mem.eql(u8, method, "resources/list")) {
            result = try self.resourcesList(a);
        } else if (std.mem.eql(u8, method, "resources/read")) {
            const uri = getStr(params, "uri") orelse {
                if (!is_notification) try send(writer, a, try rpcError(a, id_value, -32602, "Missing resource uri"));
                return true;
            };
            result = try self.resourcesRead(a, uri);
        } else if (std.mem.eql(u8, method, "tools/call")) {
            const name = getStr(params, "name") orelse {
                if (!is_notification) try send(writer, a, try rpcError(a, id_value, -32602, "Missing tool name"));
                return true;
            };
            const args = if (params == .object) params.object.get("arguments") orelse Value{ .object = .empty } else Value{ .object = .empty };
            result = self.callTool(a, name, args) catch |err| blk: {
                const msg = try std.fmt.allocPrint(a, "工具 {s} 执行失败: {s}", .{ name, @errorName(err) });
                break :blk try self.failText(a, msg);
            };
        } else {
            if (!is_notification) try send(writer, a, try rpcError(a, id_value, -32601, "Method not found"));
            return true;
        }

        if (!is_notification) {
            var r: Obj = .empty;
            try putString(&r, a, "jsonrpc", "2.0");
            try r.put(a, "id", id_value);
            try r.put(a, "result", result);
            try send(writer, a, .{ .object = r });
        }
        return true;
    }

    fn serve(self: *Server) !void {
        var in_buf: [128 * 1024]u8 = undefined;
        var out_buf: [128 * 1024]u8 = undefined;
        var reader = std.Io.File.stdin().reader(self.io, &in_buf);
        var file_writer = std.Io.File.stdout().writer(self.io, &out_buf);
        const writer = &file_writer.interface;

        while (true) {
            const raw_line = reader.interface.takeDelimiter('\n') catch |err| switch (err) {
                error.StreamTooLong => {
                    // 丢弃超长行剩余字节直到换行，返回 -32600 并刷新输出，避免崩掉整个 MCP 进程。
                    while (true) {
                        _ = reader.interface.discardDelimiterInclusive('\n') catch |derr| switch (derr) {
                            error.EndOfStream => return,
                            else => return derr,
                        };
                        break;
                    }
                    var err_arena = std.heap.ArenaAllocator.init(self.alloc);
                    defer err_arena.deinit();
                    try send(writer, err_arena.allocator(), try rpcError(err_arena.allocator(), .null, -32600, "Request too large"));
                    try writer.flush();
                    try file_writer.flush();
                    continue;
                },
                else => return err,
            } orelse break;
            const line = std.mem.trimEnd(u8, raw_line, "\r");
            if (line.len == 0) continue;
            if (line.len > in_buf.len / 2) {
                var err_arena = std.heap.ArenaAllocator.init(self.alloc);
                defer err_arena.deinit();
                try send(writer, err_arena.allocator(), try rpcError(err_arena.allocator(), .null, -32600, "Request too large"));
                try writer.flush();
                try file_writer.flush();
                continue;
            }
            _ = try self.handleLine(line, writer);
            try writer.flush();
            try file_writer.flush();
        }
    }
};

fn stopRunWorker(server: *Server, handle: *Server.WorkerHandle) void {
    defer handle.done.store(true, .release);
    server.eng.stopTask();
}

/// 每个任务 run 一个轻量 watcher：把该 run 的 UI 日志落到 run.log、状态落 status.json，
/// 终态时尝试保留一张失败/取消现场截图；不阻塞 MCP 请求线程。
fn watchRun(server: *Server, rec: *RunRecord, start_cursor: u64, handle: *Server.WorkerHandle) void {
    defer handle.done.store(true, .release);
    const alloc = server.alloc;
    const io = server.io;
    var cursor = start_cursor;
    var tick_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer tick_arena.deinit();
    const log_file: ?std.Io.File = std.Io.Dir.cwd().createFile(io, rec.log_path, .{ .truncate = false, .read = true }) catch null;
    defer if (log_file) |f| f.close(io);
    var log_size: u64 = 0;
    if (log_file) |f| {
        if (f.stat(io)) |st| log_size = st.size else |_| {}
    }
    var last_status_ms = nowEpochMs(io);
    var ending_samples: u8 = 0;
    while (!server.shutdown.load(.acquire)) {
        _ = tick_arena.reset(.{ .retain_with_limit = 64 * 1024 });
        const ta = tick_arena.allocator();
        var dirty = false;
        var next_cursor: u64 = cursor;
        if (server.eng.uiLogsAfter(ta, cursor, 256, &next_cursor)) |entries| {
            cursor = next_cursor;
            for (entries) |e| {
                if (e.run_id != rec.id) continue;
                var aw = std.Io.Writer.Allocating.init(ta);
                if (e.level.len > 0 and !std.mem.eql(u8, e.level, "info")) {
                    aw.writer.print("{s} [{s}] {s}\n", .{ e.time, e.level, e.message }) catch {};
                } else {
                    aw.writer.print("{s} {s}\n", .{ e.time, e.message }) catch {};
                }
                if (log_file) |f| {
                    f.writePositionalAll(io, aw.writer.buffered(), log_size) catch {};
                    log_size += aw.writer.buffered().len;
                }
                server.runs_mutex.lockUncancelable(io);
                if (e.level.len > 0 and std.mem.eql(u8, e.level, "error")) {
                    rec.saw_error = true;
                    replaceOwnedString(alloc, &rec.error_text, e.message);
                }
                rec.updated_epoch = nowEpochSecs(io);
                server.runs_mutex.unlock(io);
                dirty = true;
            }
        } else |_| {}

        const snap = server.eng.snapshotDup(ta) catch continue;
        const cur_run = server.eng.currentTaskRunId();
        const running = server.eng.isTaskRunning();
        const now_sec = nowEpochSecs(io);
        const now_ms = nowEpochMs(io);
        var terminal = false;
        var failure_shot = false;
        server.runs_mutex.lockUncancelable(io);
        if (rec.stop_requested and rec.state == .running) {
            rec.state = .stopping;
            dirty = true;
        }
        if (cur_run == rec.id and snap.task_id.len > 0) {
            if (!std.mem.eql(u8, rec.phase, snap.stage)) {
                replaceOwnedString(alloc, &rec.phase, snap.stage);
                dirty = true;
            }
            if (!std.mem.eql(u8, rec.progress, snap.progress)) {
                replaceOwnedString(alloc, &rec.progress, snap.progress);
                dirty = true;
            }
        }
        const ended = !running or cur_run != rec.id;
        if (ended) {
            ending_samples += 1;
            if (ending_samples >= 2) {
                if (!runStateTerminal(rec.state)) {
                    rec.state = if (rec.stop_requested) .cancelled else if (rec.saw_error) .failed else .succeeded;
                    rec.finished_epoch = now_sec;
                    replaceOwnedString(alloc, &rec.phase, if (rec.stop_requested) "已取消" else if (rec.saw_error) "失败" else "已完成");
                    failure_shot = rec.state == .failed or rec.state == .cancelled;
                }
                rec.updated_epoch = now_sec;
                terminal = true;
                dirty = true;
            }
        } else {
            ending_samples = 0;
        }
        server.runs_mutex.unlock(io);

        if (terminal) {
            if (failure_shot and !server.eng.isTaskRunning() and rec.artifact_dir.len > 0) {
                var shot_seq: u64 = 0;
                if (server.eng.captureNow(&shot_seq)) |jpg| {
                    defer server.eng.allocator.free(jpg);
                    const shot_path = std.fmt.allocPrint(alloc, "{s}/last.jpg", .{rec.artifact_dir}) catch null;
                    if (shot_path) |sp| {
                        defer alloc.free(sp);
                        if (std.Io.Dir.cwd().createFile(io, sp, .{})) |f| {
                            defer f.close(io);
                            f.writeStreamingAll(io, jpg) catch {};
                            server.runs_mutex.lockUncancelable(io);
                            replaceOwnedString(alloc, &rec.screenshot_path, sp);
                            server.runs_mutex.unlock(io);
                        } else |_| {}
                    }
                } else |_| {}
            }
            server.writeRunStatus(rec);
            break;
        }
        if (dirty or now_ms - last_status_ms >= 1000) {
            server.writeRunStatus(rec);
            last_status_ms = now_ms;
        }
        io.sleep(.fromMilliseconds(if (ended) 120 else 150), .awake) catch break;
    }
}

pub fn run(eng: *Engine, io: std.Io, alloc: std.mem.Allocator, screenshot_dir: []const u8, notify: ?*notify_mod.Hub, extensions: []const mcp_ext.Extension) !void {
    var server = Server{
        .eng = eng,
        .alloc = alloc,
        .io = io,
        .screenshot_dir = screenshot_dir,
        .notify = notify,
        .extensions = extensions,
    };
    defer {
        server.shutdown.store(true, .release);
        for (server.threads.items) |h| {
            h.thread.join();
            alloc.destroy(h);
        }
        server.threads.deinit(alloc);
        for (server.runs.items) |rec| {
            rec.free(alloc);
            alloc.destroy(rec);
        }
        server.runs.deinit(alloc);
    }
    try server.serve();
}

test "sanitizeScreenshotFilename 拦截路径穿越与非法文件名" {
    try std.testing.expectEqualStrings("ok.jpg", sanitizeScreenshotFilename("ok.jpg").?);
    try std.testing.expectEqualStrings("shot_01.JPEG", sanitizeScreenshotFilename("shot_01.JPEG").?);
    try std.testing.expectEqualStrings("cap-2.png", sanitizeScreenshotFilename("cap-2.png").?);

    try std.testing.expectEqual(@as(?[]const u8, null), sanitizeScreenshotFilename(""));
    try std.testing.expectEqual(@as(?[]const u8, null), sanitizeScreenshotFilename("../evil.jpg"));
    try std.testing.expectEqual(@as(?[]const u8, null), sanitizeScreenshotFilename("a/b.jpg"));
    try std.testing.expectEqual(@as(?[]const u8, null), sanitizeScreenshotFilename("a\\b.jpg"));
    try std.testing.expectEqual(@as(?[]const u8, null), sanitizeScreenshotFilename("C:evil.jpg"));
    try std.testing.expectEqual(@as(?[]const u8, null), sanitizeScreenshotFilename(".hidden.jpg"));
    try std.testing.expectEqual(@as(?[]const u8, null), sanitizeScreenshotFilename("a..b.jpg"));
    try std.testing.expectEqual(@as(?[]const u8, null), sanitizeScreenshotFilename("evil.exe"));
    try std.testing.expectEqual(@as(?[]const u8, null), sanitizeScreenshotFilename("bad\x00name.jpg"));
    const long_name: [129]u8 = @as([125]u8, @splat('a')) ++ ".jpg".*;
    try std.testing.expectEqual(@as(?[]const u8, null), sanitizeScreenshotFilename(&long_name));
}
