//! FGO Lua 任务运行时（通用宿主，不含具体业务规则）。
//!
//! - 按任务名加载 `<lua_tasks_dir>/<task>/dist/<task>.lua`，用 LuaJIT + FGO bootstrap 创建 VM；
//! - 协议：`init.lua` 返回 `{ start = fn(cfg_json), step = fn() -> result_code }`；
//!   `start` 返回 0 表示启动成功；`step` 返回值见 `shared/result.lua`：
//!   0 继续 / 1 完成 / 2 失败 / 3 取消；
//! - 每个 `step()` 是脚本调用边界：取消、OOM、超时、错误在此收口；
//! - 热重载：`step()` 边界检测 `dist/<task>.lua` 的 mtime/size 变化并调用 `vm.reload`，
//!   失败保留旧模块与 `STATE`，成功替换入口并在下一个 `step()` 生效。

const std = @import("std");
const fgo = @import("neo_fgo");
const api = fgo.api;
const context = fgo.context;
const lua_vm = fgo.flow_lua;
const lua_host = @import("lua_host.zig");

pub const result = struct {
    pub const running: i32 = 0;
    pub const done: i32 = 1;
    pub const failed: i32 = 2;
    pub const cancelled: i32 = 3;
};

pub const runtime = struct {
    pub const memory_bytes: u64 = 16 * 1024 * 1024;
    /// 单次 `start`/`step` 调用的看门狗超时。任务编排为长流程（farm/lottery/强化等，
    /// 可在单次 step 内 sleep/等待数分钟到数小时），这里放宽到 24 小时；取消仍由
    /// checkhook + cancel token 即时中断，脚本死循环也可通过取消/停止收口。
    pub const call_timeout_ms: u64 = 24 * 60 * 60 * 1000;
    pub const max_chunk_bytes: usize = 4 * 1024 * 1024;
    pub const max_meta_bytes: usize = 1024 * 1024;
};

const Sig = struct {
    mtime_ns: i96,
    size: u64,

    fn same(a: Sig, b: Sig) bool {
        return a.mtime_ns == b.mtime_ns and a.size == b.size;
    }
};

fn statPath(io: std.Io, path: []const u8) !std.Io.File.Stat {
    if (std.Io.Dir.path.isAbsolute(path)) {
        const dir_path = std.Io.Dir.path.dirname(path) orelse return error.FileNotFound;
        const base = std.Io.Dir.path.basename(path);
        var dir = try std.Io.Dir.openDirAbsolute(io, dir_path, .{});
        defer dir.close(io);
        return dir.statFile(io, base, .{});
    }
    return std.Io.Dir.cwd().statFile(io, path, .{});
}

fn statSig(io: std.Io, path: []const u8) ?Sig {
    const st = statPath(io, path) catch return null;
    if (st.kind != .file) return null;
    return .{ .mtime_ns = st.mtime.toNanoseconds(), .size = st.size };
}

fn readFileAny(io: std.Io, allocator: std.mem.Allocator, path: []const u8, comptime limit: usize) ![]u8 {
    if (std.Io.Dir.path.isAbsolute(path)) {
        const dir_path = std.Io.Dir.path.dirname(path) orelse return error.FileNotFound;
        const base = std.Io.Dir.path.basename(path);
        var dir = try std.Io.Dir.openDirAbsolute(io, dir_path, .{});
        defer dir.close(io);
        return dir.readFileAlloc(io, base, allocator, .limited(limit));
    }
    return std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(limit));
}

fn validTaskId(id: []const u8) bool {
    if (id.len == 0 or id.len > 64) return false;
    for (id) |c| {
        const ok = (c >= 'a' and c <= 'z') or (c >= '0' and c <= '9') or c == '_';
        if (!ok) return false;
    }
    return true;
}

fn logStatus(ctx: *context.Context, task_id: []const u8, rc: c_int, vm: *const lua_vm.Vm) void {
    switch (rc) {
        lua_vm.Status.timeout => ctx.logf("error", "Lua 任务超时: {s}（{d}ms）", .{ task_id, runtime.call_timeout_ms }),
        lua_vm.Status.cancelled => ctx.logf("info", "Lua 任务已取消: {s}", .{task_id}),
        lua_vm.Status.oom => ctx.logf("error", "Lua 任务内存超限: {s}（上限 {d} 字节）", .{ task_id, runtime.memory_bytes }),
        lua_vm.Status.invalid => ctx.logf("error", "Lua 任务调用无效: {s}: {s}", .{ task_id, vm.lastError() }),
        else => ctx.logf("error", "Lua 任务执行失败: {s}: {s}", .{ task_id, vm.lastError() }),
    }
}

const StepOutcome = enum { running, done, failed, cancelled, fault };

fn callStep(ctx: *context.Context, vm: *lua_vm.Vm, task_id: []const u8, out_ret: *i32) StepOutcome {
    const rc = vm.callStr("step", "");
    if (rc != lua_vm.Status.ok) {
        if (ctx.isCancelled() or rc == lua_vm.Status.cancelled) {
            ctx.logf("info", "Lua 任务已取消: {s}", .{task_id});
            return .cancelled;
        }
        logStatus(ctx, task_id, rc, vm);
        return .fault;
    }
    if (ctx.isCancelled()) {
        ctx.logf("info", "Lua 任务已取消: {s}", .{task_id});
        return .cancelled;
    }
    return switch (out_ret.*) {
        result.running => .running,
        result.done => .done,
        result.failed => blk: {
            ctx.logf("error", "Lua 任务返回失败: {s}（code={d}）", .{ task_id, out_ret.* });
            break :blk .failed;
        },
        result.cancelled => blk: {
            ctx.logf("info", "Lua 任务返回取消: {s}", .{task_id});
            break :blk .cancelled;
        },
        else => blk: {
            ctx.logf("error", "Lua 任务返回未知状态码: {s}: {d}", .{ task_id, out_ret.* });
            break :blk .fault;
        },
    };
}

fn freeTaskData(allocator: std.mem.Allocator, list: []const []const u8) void {
    for (list) |s| allocator.free(s);
    if (list.len > 0) allocator.free(list);
}

const TaskMeta = struct {
    data: []const []const u8 = &.{},
    templates: []const []const u8 = &.{},
    native_tasks: []const []const u8 = &.{},
    ocr: bool = false,
};

fn freeTaskMeta(allocator: std.mem.Allocator, meta: TaskMeta) void {
    freeTaskData(allocator, meta.data);
    freeTaskData(allocator, meta.templates);
    freeTaskData(allocator, meta.native_tasks);
}

fn parseStringArray(allocator: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8) ![]const []const u8 {
    const dv = obj.get(key) orelse return &.{};
    if (dv != .array or dv.array.items.len == 0) return &.{};
    const list = try allocator.alloc([]const u8, dv.array.items.len);
    var n: usize = 0;
    errdefer {
        for (list[0..n]) |s| allocator.free(s);
        allocator.free(list);
    }
    for (dv.array.items) |it| {
        if (it != .string) continue;
        list[n] = try allocator.dupe(u8, it.string);
        n += 1;
    }
    if (n == list.len) return list;
    const shrunk = try allocator.dupe([]const u8, list[0..n]);
    allocator.free(list);
    return shrunk;
}

fn readTaskMeta(allocator: std.mem.Allocator, io: std.Io, lua_root: []const u8, task_id: []const u8) !TaskMeta {
    const json_path = try std.fmt.allocPrint(allocator, "{s}/{s}/dist/{s}.json", .{ lua_root, task_id, task_id });
    defer allocator.free(json_path);
    const raw = try readFileAny(io, allocator, json_path, runtime.max_meta_bytes);
    defer allocator.free(raw);
    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, raw, .{});
    defer parsed.deinit();
    if (parsed.value != .object) return .{};
    const obj = parsed.value.object;
    var meta = TaskMeta{
        .data = try parseStringArray(allocator, obj, "data"),
        .templates = try parseStringArray(allocator, obj, "templates"),
        .native_tasks = try parseStringArray(allocator, obj, "native_tasks"),
    };
    if (obj.get("ocr")) |ov| {
        if (ov == .bool) meta.ocr = ov.bool;
    }
    return meta;
}

pub const Outcome = enum { done, failed, cancelled, fault };

/// 运行一个 Lua 任务并返回收口状态（任务线程内同步执行）。
pub fn runTask(ctx: *context.Context, lua_root: []const u8, task_id: []const u8, opts_json: []const u8) Outcome {
    if (!validTaskId(task_id)) {
        ctx.logf("error", "Lua 任务 id 非法: {s}", .{task_id});
        return .fault;
    }
    if (lua_root.len == 0) {
        ctx.logf("error", "Lua 任务根目录未配置: {s}", .{task_id});
        return .fault;
    }
    const allocator = ctx.deps.allocator;
    const io = ctx.deps.io;
    const chunk_path = std.fmt.allocPrint(allocator, "{s}/{s}/dist/{s}.lua", .{ lua_root, task_id, task_id }) catch {
        ctx.logf("error", "Lua 任务路径分配失败: {s}", .{task_id});
        return .fault;
    };
    defer allocator.free(chunk_path);

    const src = readFileAny(io, allocator, chunk_path, runtime.max_chunk_bytes) catch |err| {
        ctx.logf("error", "Lua 任务脚本读取失败: {s} ({s})", .{ chunk_path, @errorName(err) });
        return .fault;
    };
    defer allocator.free(src);
    var seen_sig = statSig(io, chunk_path);

    const task_meta = readTaskMeta(allocator, io, lua_root, task_id) catch TaskMeta{};
    defer freeTaskMeta(allocator, task_meta);
    const host = lua_host.Host.init(allocator, io, ctx, .{
        .data = task_meta.data,
        .templates = task_meta.templates,
        .native_tasks = task_meta.native_tasks,
        .ocr = task_meta.ocr,
    }) catch |err| {
        ctx.logf("error", "Lua 宿主初始化失败: {s}", .{@errorName(err)});
        return .fault;
    };
    defer host.deinit();

    var lib_host = lua_vm.Host{
        .@"opaque" = @ptrCast(host),
        .cancelled_fn = lua_host.svcCancelled,
        .call_fn = lua_host.hostCall,
    };

    const limits = lua_vm.Limits{
        .memory_bytes = runtime.memory_bytes,
        .run_timeout_ms = runtime.call_timeout_ms,
    };
    var vm = lua_vm.Vm.initWithOptions(allocator, &lib_host, limits, host.bootstrap()) catch |err| {
        ctx.logf("error", "Lua VM 创建失败: {s}: {s}", .{ task_id, @errorName(err) });
        return .fault;
    };
    defer vm.deinit();

    var in_i: [16]i32 = @splat(0);
    var in_f: [16]f64 = @splat(0);
    var in_b: [1024]u8 = @splat(0);
    var out_i: [16]i32 = @splat(0);
    var out_f: [16]f64 = @splat(0);
    var out_count: i32 = 0;
    var out_ret: i32 = 0;
    var q_i: [16]i32 = @splat(0);
    var q_f: [16]f64 = @splat(0);
    var q_b: [1024]u8 = @splat(0);
    const lanes = lua_vm.LanesView{
        .in_i = &in_i,
        .in_f = &in_f,
        .in_b = &in_b,
        .out_i = &out_i,
        .out_f = &out_f,
        .out_count = &out_count,
        .out_ret = &out_ret,
        .q_i = &q_i,
        .q_f = &q_f,
        .q_b = &q_b,
        .in_i_cap = in_i.len,
        .in_f_cap = in_f.len,
        .in_b_cap = in_b.len,
        .out_i_cap = out_i.len,
        .out_f_cap = out_f.len,
        .q_i_cap = q_i.len,
        .q_f_cap = q_f.len,
        .q_b_cap = q_b.len,
    };
    if (vm.bind(&lanes) != lua_vm.Status.ok) {
        ctx.logf("error", "Lua lane 绑定失败: {s}: {s}", .{ task_id, vm.lastError() });
        return .fault;
    }

    const chunk_name = std.fmt.allocPrintSentinel(allocator, "lua_task_{s}", .{task_id}, 0) catch {
        ctx.logf("error", "Lua chunk 名称分配失败: {s}", .{task_id});
        return .fault;
    };
    defer allocator.free(chunk_name);

    if (vm.eval(src, chunk_name) != lua_vm.Status.ok) {
        ctx.logf("error", "Lua 任务加载失败: {s}: {s}", .{ task_id, vm.lastError() });
        return .fault;
    }
    ctx.logf("info", "Lua 任务启动: {s}", .{task_id});

    out_ret = 0;
    const start_rc = vm.callStr("start", opts_json);
    if (start_rc != lua_vm.Status.ok) {
        if (start_rc == lua_vm.Status.cancelled or ctx.isCancelled()) {
            ctx.logf("info", "Lua 任务已取消: {s}", .{task_id});
            return .cancelled;
        }
        logStatus(ctx, task_id, start_rc, &vm);
        return .fault;
    }
    if (ctx.isCancelled()) {
        ctx.logf("info", "Lua 任务已取消: {s}", .{task_id});
        return .cancelled;
    }
    if (out_ret != result.running) {
        ctx.logf("error", "Lua 任务 start 返回非 0: {s}: {d}", .{ task_id, out_ret });
        return .fault;
    }

    var steps: u64 = 0;
    const reload_interval_ms: i64 = 500;
    var last_reload_check_ms: i64 = @intCast(@divTrunc(std.Io.Timestamp.now(io, .awake).toNanoseconds(), std.time.ns_per_ms));
    while (true) {
        if (ctx.isCancelled()) {
            ctx.logf("info", "Lua 任务已取消: {s}", .{task_id});
            return .cancelled;
        }
        // 仅在 step 边界节流（500ms）检查 dist 产物变化并热重载，避免高频短 step 每轮 stat。
        const now_ms: i64 = @intCast(@divTrunc(std.Io.Timestamp.now(io, .awake).toNanoseconds(), std.time.ns_per_ms));
        if (now_ms - last_reload_check_ms >= reload_interval_ms) {
            last_reload_check_ms = now_ms;
            if (statSig(io, chunk_path)) |sig| {
                if (seen_sig) |prev| {
                    if (!Sig.same(prev, sig)) {
                        seen_sig = sig;
                        if (readFileAny(io, allocator, chunk_path, runtime.max_chunk_bytes)) |new_src| {
                            defer allocator.free(new_src);
                            const rrc = vm.reload(new_src, chunk_name);
                            if (rrc == lua_vm.Status.ok) {
                                ctx.logf("info", "Lua 任务热重载成功: {s}", .{task_id});
                            } else if (rrc == lua_vm.Status.cancelled or ctx.isCancelled()) {
                                ctx.logf("info", "Lua 任务已取消: {s}", .{task_id});
                                return .cancelled;
                            } else {
                                ctx.logf("error", "Lua 任务热重载失败（保留旧版本）: {s}: {s}", .{ task_id, vm.lastError() });
                            }
                        } else |err| {
                            ctx.logf("warn", "Lua 任务热重载读取失败（保留旧版本）: {s}: {s}", .{ chunk_path, @errorName(err) });
                        }
                    }
                } else {
                    seen_sig = sig;
                }
            }
        }
        out_ret = 0;
        switch (callStep(ctx, &vm, task_id, &out_ret)) {
            .running => {},
            .done => {
                ctx.logf("info", "Lua 任务完成: {s}（steps={d}）", .{ task_id, steps + 1 });
                return .done;
            },
            .failed => return .failed,
            .cancelled => return .cancelled,
            .fault => return .fault,
        }
        steps += 1;
    }
}

// --------------------------------------------------------------------------
// 任务 DTO 扫描（meta.lua 构建产物 dist/<task>.json）
// --------------------------------------------------------------------------

fn dupField(allocator: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8, required: bool, default: []const u8) ![]const u8 {
    const v = obj.get(key) orelse {
        if (required) return error.InvalidTaskDef;
        return default;
    };
    if (v != .string) return error.InvalidTaskDef;
    return allocator.dupe(u8, v.string);
}

fn dupStringArrayField(allocator: std.mem.Allocator, obj: std.json.ObjectMap, key: []const u8) ![]const []const u8 {
    const v = obj.get(key) orelse return &.{};
    if (v != .array) return error.InvalidTaskDef;
    if (v.array.items.len == 0) return &.{};
    const list = try allocator.alloc([]const u8, v.array.items.len);
    for (v.array.items, 0..) |it, i| {
        if (it != .string) return error.InvalidTaskDef;
        list[i] = try allocator.dupe(u8, it.string);
    }
    return list;
}

fn parseTaskDef(allocator: std.mem.Allocator, raw: []const u8, dir_name: []const u8) !api.TaskDef {
    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, raw, .{});
    defer parsed.deinit();
    if (parsed.value != .object) return error.InvalidTaskDef;
    const obj = parsed.value.object;

    const id = try dupField(allocator, obj, "id", true, "");
    if (!validTaskId(id) or !std.mem.eql(u8, id, dir_name)) return error.InvalidTaskDef;
    const name = try dupField(allocator, obj, "name", true, "");
    if (name.len == 0) return error.InvalidTaskDef;

    var def = api.TaskDef{
        .id = id,
        .name = name,
        .description = try dupField(allocator, obj, "description", false, ""),
        .group = try dupField(allocator, obj, "group", false, ""),
        .phase = try dupField(allocator, obj, "phase", false, "Lua"),
        .hint = try dupField(allocator, obj, "hint", false, ""),
        .confirm_text = try dupField(allocator, obj, "confirm_text", false, ""),
    };

    if (obj.get("options")) |ov| {
        if (ov != .array) return error.InvalidTaskDef;
        if (ov.array.items.len > 0) {
            const opts = try allocator.alloc(api.OptionDef, ov.array.items.len);
            for (ov.array.items, 0..) |item, i| {
                if (item != .object) return error.InvalidTaskDef;
                const oo = item.object;
                opts[i] = .{
                    .key = try dupField(allocator, oo, "key", true, ""),
                    .label = try dupField(allocator, oo, "label", true, ""),
                    .type = try dupField(allocator, oo, "type", true, ""),
                    .default = try dupField(allocator, oo, "default", false, ""),
                    .choices = try dupStringArrayField(allocator, oo, "choices"),
                    .help = try dupField(allocator, oo, "help", false, ""),
                    .section = try dupField(allocator, oo, "section", false, ""),
                    .advanced = blk: {
                        const av = oo.get("advanced") orelse break :blk false;
                        if (av != .bool) return error.InvalidTaskDef;
                        break :blk av.bool;
                    },
                    .choice_titles = try dupStringArrayField(allocator, oo, "choice_titles"),
                };
            }
            def.options = opts;
        }
    }
    return def;
}

/// 扫描 `<lua_root>/*/dist/*.json` 得到 Lua 任务 DTO（启动期注册用；字符串由 allocator 持有）。
pub fn scanTaskDefs(allocator: std.mem.Allocator, io: std.Io, lua_root: []const u8) ![]const api.TaskDef {
    var root_dir = if (std.Io.Dir.path.isAbsolute(lua_root))
        std.Io.Dir.openDirAbsolute(io, lua_root, .{ .iterate = true }) catch return &.{}
    else
        std.Io.Dir.cwd().openDir(io, lua_root, .{ .iterate = true }) catch return &.{};
    defer root_dir.close(io);
    var names: std.ArrayList([]const u8) = .empty;
    var it = root_dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.name.len == 0 or entry.name[0] == '.') continue;
        if (!validTaskId(entry.name)) continue;
        const st = root_dir.statFile(io, entry.name, .{}) catch continue;
        if (st.kind != .directory) continue;
        try names.append(allocator, try allocator.dupe(u8, entry.name));
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn lt(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.lt);

    var out: std.ArrayList(api.TaskDef) = .empty;
    for (names.items) |name| {
        const json_path = try std.fmt.allocPrint(allocator, "{s}/{s}/dist/{s}.json", .{ lua_root, name, name });
        defer allocator.free(json_path);
        const lua_path = try std.fmt.allocPrint(allocator, "{s}/{s}/dist/{s}.lua", .{ lua_root, name, name });
        defer allocator.free(lua_path);
        const json_st = statPath(io, json_path) catch continue;
        if (json_st.kind != .file) continue;
        const lua_st = statPath(io, lua_path) catch continue;
        if (lua_st.kind != .file) continue;
        const raw = readFileAny(io, allocator, json_path, runtime.max_meta_bytes) catch continue;
        defer allocator.free(raw);
        const def = parseTaskDef(allocator, raw, name) catch |err| {
            std.debug.print("[lua_engine] 忽略非法任务 DTO {s}: {s}\n", .{ json_path, @errorName(err) });
            continue;
        };
        try out.append(allocator, def);
    }
    return try out.toOwnedSlice(allocator);
}
