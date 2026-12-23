//! 从 Lua 任务构建产物 `games/fgo/<task>/dist/<task>.json` 生成
//! `ui/src/taskCatalog.generated.ts`（Zig 工具，替代已退役的 dev/sync_ui_tasks.ts）。
//!
//! 用法：
//!   zig build build-lua -- all
//!   zig build sync-ui-tasks
//!   zig build sync-ui-tasks -- --check   # 只校验生成物是否为最新（不写文件）

const std = @import("std");

const fgo_root = "games/fgo";
const out_path = "ui/src/taskCatalog.generated.ts";

const reserved_dirs = [_][]const u8{
    "shared", "battle", "gen", "core", "flows", "strategies", "tables", "templates",
    "assets", "cards", "features", "host", "native", "tools", "types",
};

fn isReservedDir(name: []const u8) bool {
    for (reserved_dirs) |r| {
        if (std.mem.eql(u8, name, r)) return true;
    }
    return false;
}

fn valStr(v: std.json.Value) ?[]const u8 {
    return if (v == .string) v.string else null;
}

fn getStr(obj: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const v = obj.get(key) orelse return null;
    return valStr(v);
}

fn readFile(alloc: std.mem.Allocator, io: std.Io, path: []const u8, limit: usize) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(limit));
}

fn writeOutput(io: std.Io, content: []const u8) !void {
    var file = try std.Io.Dir.cwd().createFile(io, out_path, .{});
    defer file.close(io);
    try file.writeStreamingAll(io, content);
}

/// Windows checkout 可能把文本文件转成 CRLF；--check 时忽略 CRLF 差异，避免 CI 误报过期。
fn eqlIgnoringCrlf(existing: []const u8, expected: []const u8) bool {
    var i: usize = 0;
    var j: usize = 0;
    while (i < existing.len) {
        if (existing[i] == '\r' and i + 1 < existing.len and existing[i + 1] == '\n') {
            i += 1;
            continue;
        }
        if (j >= expected.len or existing[i] != expected[j]) return false;
        i += 1;
        j += 1;
    }
    return j == expected.len;
}

pub fn main(init: std.process.Init) !void {
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(alloc);

    var check_only = false;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--check")) {
            check_only = true;
        } else {
            std.debug.print("[sync_ui_tasks] 未知参数: {s}\n", .{args[i]});
            std.process.exit(2);
        }
    }

    var errors: std.ArrayList([]const u8) = .empty;
    var option_count: usize = 0;

    var root_dir = std.Io.Dir.cwd().openDir(io, fgo_root, .{ .iterate = true }) catch |err| {
        std.debug.print("[sync_ui_tasks] 无法打开 {s}: {s}\n", .{ fgo_root, @errorName(err) });
        std.process.exit(2);
    };
    defer root_dir.close(io);

    // 收集任务目录名并排序（稳定顺序）。
    var dir_names: std.ArrayList([]const u8) = .empty;
    var it = root_dir.iterate();
    while (try it.next(io)) |e| {
        if (e.name.len == 0 or e.name[0] == '.') continue;
        if (isReservedDir(e.name)) continue;
        const st = root_dir.statFile(io, e.name, .{}) catch continue;
        if (st.kind != .directory) continue;
        try dir_names.append(alloc, try alloc.dupe(u8, e.name));
    }
    std.mem.sort([]const u8, dir_names.items, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.lessThan);

    var tasks = std.json.Array.init(alloc);

    for (dir_names.items) |name| {
        const meta_lua = try std.fmt.allocPrint(alloc, "{s}/{s}/meta.lua", .{ fgo_root, name });
        std.Io.Dir.cwd().access(io, meta_lua, .{}) catch continue;
        const json_path = try std.fmt.allocPrint(alloc, "{s}/{s}/dist/{s}.json", .{ fgo_root, name, name });
        const raw = readFile(alloc, io, json_path, 1024 * 1024) catch |err| {
            try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}: 缺少构建产物 {s}（先运行 zig build build-lua -- all）: {s}", .{ name, json_path, @errorName(err) }));
            continue;
        };
        const parsed = std.json.parseFromSlice(std.json.Value, alloc, raw, .{}) catch |err| {
            try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}: JSON 解析失败: {s}", .{ name, @errorName(err) }));
            continue;
        };
        if (parsed.value != .object) {
            try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}: 元数据不是 JSON 对象", .{name}));
            continue;
        }
        const j = parsed.value.object;
        const id = getStr(j, "id") orelse "";
        if (id.len == 0) try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}: 缺少 id", .{name}));
        if (!std.mem.eql(u8, id, name)) {
            try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}: id 与目录名不一致（{s}）", .{ name, id }));
        }
        const title = getStr(j, "name") orelse "";
        if (title.len == 0) try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}: 缺少 name", .{name}));
        const description = getStr(j, "description") orelse "";
        if (description.len == 0) try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}: 缺少 description", .{name}));
        const group = getStr(j, "group") orelse "";
        if (group.len == 0) try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}: 缺少 group", .{name}));

        var opts = std.json.Array.init(alloc);
        var seen = std.StringHashMap(void).init(alloc);
        if (j.get("options")) |ov| {
            if (ov == .array) {
                for (ov.array.items) |o| {
                    if (o != .object) {
                        try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}: option 非对象", .{name}));
                        continue;
                    }
                    const oo = o.object;
                    const key = getStr(oo, "key") orelse "";
                    if (key.len == 0) try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}: option 缺少 key", .{name}));
                    if (seen.contains(key)) {
                        try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}: option key 重复 {s}", .{ name, key }));
                    }
                    try seen.put(key, {});
                    const label = getStr(oo, "label") orelse "";
                    if (label.len == 0) try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}.{s}: 缺少 label", .{ name, key }));
                    const otype = getStr(oo, "type") orelse "";
                    if (!(std.mem.eql(u8, otype, "text") or std.mem.eql(u8, otype, "number") or std.mem.eql(u8, otype, "bool") or std.mem.eql(u8, otype, "select") or std.mem.eql(u8, otype, "textarea"))) {
                        try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}.{s}: 非法 type {s}", .{ name, key, otype }));
                    }
                    if (oo.get("default")) |dv| {
                        if (dv != .string) try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}.{s}: default 必须是字符串", .{ name, key }));
                    }
                    if (oo.get("help")) |hv| {
                        if (hv != .string or hv.string.len == 0) try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}.{s}: help 说明必须是非空字符串", .{ name, key }));
                    }
                    if (oo.get("choices")) |cv| {
                        if (cv != .array) {
                            try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}.{s}: choices 非法", .{ name, key }));
                        } else if (cv.array.items.len > 0) {
                            for (cv.array.items) |c| {
                                if (c != .string) try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}.{s}: choices 元素必须是字符串", .{ name, key }));
                            }
                            const ct = oo.get("choice_titles");
                            if (ct == null or ct.? != .array) {
                                try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}.{s}: 缺少 choice_titles", .{ name, key }));
                            } else if (ct.?.array.items.len != cv.array.items.len) {
                                try errors.append(alloc, try std.fmt.allocPrint(alloc, "{s}.{s}: choice_titles 长度不匹配", .{ name, key }));
                            }
                        }
                    }

                    var clean = try std.json.ObjectMap.init(alloc, &.{}, &.{});
                    try clean.put(alloc, "key", .{ .string = key });
                    try clean.put(alloc, "label", .{ .string = label });
                    try clean.put(alloc, "type", .{ .string = otype });
                    if (oo.get("default")) |dv| try clean.put(alloc, "default", .{ .string = dv.string });
                    if (oo.get("choices")) |cv| {
                        if (cv == .array and cv.array.items.len > 0) try clean.put(alloc, "choices", cv);
                    }
                    if (oo.get("choice_titles")) |ctv| try clean.put(alloc, "choice_titles", ctv);
                    if (oo.get("help")) |hv| try clean.put(alloc, "help", hv);
                    if (oo.get("section")) |sv| try clean.put(alloc, "section", sv);
                    if (oo.get("advanced")) |av| {
                        if (av == .bool and av.bool) try clean.put(alloc, "advanced", .{ .bool = true });
                    }
                    try opts.append(.{ .object = clean });
                    option_count += 1;
                }
            }
        }

        var task = try std.json.ObjectMap.init(alloc, &.{}, &.{});
        try task.put(alloc, "id", .{ .string = id });
        try task.put(alloc, "name", .{ .string = title });
        try task.put(alloc, "description", .{ .string = description });
        try task.put(alloc, "group", .{ .string = group });
        try task.put(alloc, "implemented", .{ .bool = true });
        try task.put(alloc, "phase", .{ .string = getStr(j, "phase") orelse "Lua" });
        try task.put(alloc, "options", .{ .array = opts });
        if (getStr(j, "hint")) |h| {
            if (h.len > 0) try task.put(alloc, "hint", .{ .string = h });
        }
        if (getStr(j, "confirm_text")) |ct| {
            if (ct.len > 0) try task.put(alloc, "confirmText", .{ .string = ct });
        }
        try tasks.append(.{ .object = task });
    }

    if (errors.items.len > 0) {
        std.debug.print("[sync_ui_tasks] 元数据校验失败:\n", .{});
        for (errors.items) |e| std.debug.print("  - {s}\n", .{e});
        std.process.exit(1);
    }

    const tasks_json = try std.json.Stringify.valueAlloc(alloc, std.json.Value{ .array = tasks }, .{ .whitespace = .indent_2 });
    const content = try std.fmt.allocPrint(
        alloc,
        "// AUTO-GENERATED by dev/sync_ui_tasks.zig — 不要手改。\n" ++
            "// 源：games/fgo/*/dist/<task>.json（Lua 任务 meta.lua 构建产物）。\n" ++
            "import type {{ MockTaskMeta }} from \"./mockData\";\n\n" ++
            "export const GENERATED_FLOW_TASKS: MockTaskMeta[] = {s};\n",
        .{tasks_json},
    );

    if (check_only) {
        const existing = readFile(alloc, io, out_path, 16 * 1024 * 1024) catch |err| {
            std.debug.print("[sync_ui_tasks] 读取 {s} 失败: {s}\n", .{ out_path, @errorName(err) });
            std.process.exit(1);
        };
        if (!eqlIgnoringCrlf(existing, content)) {
            std.debug.print("[sync_ui_tasks] {s} 已过期，运行 zig build sync-ui-tasks 更新\n", .{out_path});
            std.process.exit(1);
        }
        std.debug.print("[sync_ui_tasks] OK {s} 为最新\n", .{out_path});
        return;
    }

    try writeOutput(io, content);
    std.debug.print("generated {d} Lua task(s), {d} option(s) -> {s}\n", .{ tasks.items.len, option_count, out_path });
}
