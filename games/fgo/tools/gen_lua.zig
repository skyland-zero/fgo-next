//! FGO 数据表与宿主 API 文档生成器（Zig 工具，替代旧 TS 生成链）。
//!
//! 用法：
//!   zig build fgo-lua-gen            生成 games/fgo/gen/tables/*.lua 与 games/fgo/gen/api.d.lua
//!   zig build fgo-lua-gen -- --check 仅校验生成物是否与当前表一致（不写文件）
//!
//! 单一真源为 games/fgo/tables/*.tsv；产物不入库（见 .gitignore），构建期生成。

const std = @import("std");

const tables_root = "games/fgo/tables";
const gen_root = "games/fgo/gen";

const Gen = struct {
    alloc: std.mem.Allocator,
    io: std.Io,
    check: bool = false,
    written: usize = 0,
    stale: usize = 0,
    err_msg: []const u8 = "",

    fn readTsv(self: *Gen, name: []const u8) ![]u8 {
        const path = try std.fmt.allocPrint(self.alloc, "{s}/{s}", .{ tables_root, name });
        return std.Io.Dir.cwd().readFileAlloc(self.io, path, self.alloc, .limited(16 * 1024 * 1024)) catch |e| {
            return self.fail("读取 {s} 失败: {s}", .{ path, @errorName(e) });
        };
    }

    fn fail(self: *Gen, comptime fmt: []const u8, args: anytype) anyerror {
        self.err_msg = try std.fmt.allocPrint(self.alloc, fmt, args);
        return error.GenFailed;
    }

    fn writeOut(self: *Gen, rel: []const u8, content: []const u8) !void {
        const path = try std.fmt.allocPrint(self.alloc, "{s}/{s}", .{ gen_root, rel });
        if (self.check) {
            const old = std.Io.Dir.cwd().readFileAlloc(self.io, path, self.alloc, .limited(64 * 1024 * 1024)) catch {
                std.debug.print("[fgo-lua-gen] 缺少生成物: {s}\n", .{path});
                self.stale += 1;
                return;
            };
            if (!std.mem.eql(u8, old, content)) {
                std.debug.print("[fgo-lua-gen] 生成物过期: {s}\n", .{path});
                self.stale += 1;
            }
            return;
        }
        const dir = std.fs.path.dirname(path) orelse gen_root;
        std.Io.Dir.cwd().createDirPath(self.io, dir) catch |e|
            return self.fail("创建目录 {s} 失败: {s}", .{ dir, @errorName(e) });
        const tmp = try std.fmt.allocPrint(self.alloc, "{s}.tmp", .{path});
        var f = std.Io.Dir.cwd().createFile(self.io, tmp, .{}) catch |e|
            return self.fail("写入 {s} 失败: {s}", .{ tmp, @errorName(e) });
        f.writeStreamingAll(self.io, content) catch |e| {
            f.close(self.io);
            return self.fail("写入 {s} 失败: {s}", .{ tmp, @errorName(e) });
        };
        f.close(self.io);
        std.Io.Dir.cwd().rename(tmp, std.Io.Dir.cwd(), path, self.io) catch |e|
            return self.fail("替换 {s} 失败: {s}", .{ path, @errorName(e) });
        self.written += 1;
    }
};

fn addFmt(alloc: std.mem.Allocator, out: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) !void {
    try out.appendSlice(alloc, try std.fmt.allocPrint(alloc, fmt, args));
}

fn luaEscape(alloc: std.mem.Allocator, out: *std.ArrayList(u8), s: []const u8) !void {
    try out.append(alloc, '"');
    for (s) |c| {
        switch (c) {
            '"' => try out.appendSlice(alloc, "\\\""),
            '\\' => try out.appendSlice(alloc, "\\\\"),
            '\n' => try out.appendSlice(alloc, "\\n"),
            '\r' => try out.appendSlice(alloc, "\\r"),
            '\t' => try out.appendSlice(alloc, "\\t"),
            else => {
                if (c < 32) {
                    try addFmt(alloc, out, "\\{d:0>3}", .{c});
                } else {
                    try out.append(alloc, c);
                }
            },
        }
    }
    try out.append(alloc, '"');
}

fn parseInt(comptime T: type, s: []const u8) !T {
    return std.fmt.parseInt(T, std.mem.trim(u8, s, " \r\t"), 10) catch error.BadNumber;
}

const Row = struct { cols: []const []const u8 };

fn parseTsv(alloc: std.mem.Allocator, text: []const u8) !struct { header: []const []const u8, rows: []Row } {
    var lines = std.mem.splitScalar(u8, text, '\n');
    var header: []const []const u8 = &.{};
    var rows: std.ArrayList(Row) = .empty;
    var saw_header = false;
    while (lines.next()) |line_raw| {
        const line = std.mem.trim(u8, line_raw, "\r");
        if (line.len == 0) continue;
        if (line[0] == '#') continue;
        var cols: std.ArrayList([]const u8) = .empty;
        var it = std.mem.splitScalar(u8, line, '\t');
        while (it.next()) |f| try cols.append(alloc, f);
        if (!saw_header) {
            header = try cols.toOwnedSlice(alloc);
            saw_header = true;
        } else {
            try rows.append(alloc, .{ .cols = try cols.toOwnedSlice(alloc) });
        }
    }
    return .{ .header = header, .rows = try rows.toOwnedSlice(alloc) };
}

fn isNumericLiteral(s: []const u8) bool {
    if (s.len == 0) return false;
    _ = std.fmt.parseInt(i64, s, 10) catch {
        _ = std.fmt.parseFloat(f64, s) catch return false;
        // 排除 nan/inf 等非字面量写法
        for (s) |c| {
            if (!(std.ascii.isDigit(c) or c == '-' or c == '+' or c == '.' or c == 'e' or c == 'E')) return false;
        }
    };
    return true;
}

fn emitRowFields(alloc: std.mem.Allocator, out: *std.ArrayList(u8), header: []const []const u8, cols: []const []const u8, skip: usize) !void {
    var first = true;
    for (header[skip..], skip..) |h, ci| {
        if (ci >= cols.len) break;
        if (!first) try out.appendSlice(alloc, ", ");
        first = false;
        try addFmt(alloc, out, "{s} = ", .{h});
        const v = cols[ci];
        if (isNumericLiteral(v)) {
            try out.appendSlice(alloc, v);
        } else {
            try luaEscape(alloc, out, v);
        }
    }
}

fn genGeneric(self: *Gen, tsv_name: []const u8, out_rel: []const u8, note: []const u8, key_col: usize) !void {
    const raw = try self.readTsv(tsv_name);
    const t = try parseTsv(self.alloc, raw);
    if (t.header.len == 0) return self.fail("{s} 为空", .{tsv_name});
    var out: std.ArrayList(u8) = .empty;
    try addFmt(self.alloc, &out, "-- 生成物（zig build fgo-lua-gen），请勿手改；源：games/fgo/tables/{s}\n-- {s}\nreturn {{\n", .{ tsv_name, note });
    for (t.rows) |r| {
        if (key_col >= r.cols.len) continue;
        const kv = std.mem.trim(u8, r.cols[key_col], " \r\t");
        if (kv.len == 0) continue;
        try out.appendSlice(self.alloc, "  [");
        if (isNumericLiteral(kv)) try out.appendSlice(self.alloc, kv) else try luaEscape(self.alloc, &out, kv);
        try out.appendSlice(self.alloc, "] = { ");
        try emitRowFields(self.alloc, &out, t.header, r.cols, 0);
        try out.appendSlice(self.alloc, " },\n");
    }
    try out.appendSlice(self.alloc, "}\n");
    try self.writeOut(out_rel, out.items);
}

fn genServantData(self: *Gen) !void {
    const raw = try self.readTsv("servantdata.tsv");
    const t = try parseTsv(self.alloc, raw);
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(self.alloc, "-- 生成物（zig build fgo-lua-gen）；源：games/fgo/tables/servantdata.tsv\nreturn {\n");
    for (t.rows) |r| {
        if (r.cols.len < 13) return self.fail("servantdata.tsv 列数不足", .{});
        const id = try parseInt(i32, r.cols[0]);
        try addFmt(self.alloc, &out, "  [{d}] = {{ id = {d}, class = {d}, np = {{ {s}, {s} }}, skills = {{ {{ {s}, {s} }}, {{ {s}, {s} }}, {{ {s}, {s} }} }} }},\n", .{
            id, id, try parseInt(i32, r.cols[1]),
            r.cols[5], r.cols[6],
            r.cols[7], r.cols[8], r.cols[9], r.cols[10], r.cols[11], r.cols[12],
        });
    }
    try out.appendSlice(self.alloc, "}\n");
    try self.writeOut("tables/servantdata.lua", out.items);
}

fn genSkillMeta(self: *Gen) !void {
    const raw = try self.readTsv("skillmeta.tsv");
    const t = try parseTsv(self.alloc, raw);
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(self.alloc, "-- 生成物（zig build fgo-lua-gen）；源：games/fgo/tables/skillmeta.tsv\nreturn {\n");
    for (t.rows) |r| {
        if (r.cols.len < 17) return self.fail("skillmeta.tsv 列数不足", .{});
        const id = try parseInt(i32, r.cols[0]);
        try addFmt(self.alloc, &out, 
            "  [{d}] = {{ id = {d}, atk = {s}, np_type = {s}, np_color = {s}, np_score = {s}, skills = {{ {{ cd = {s}, target_kind = {s}, tags = {s}, charge_np = {s} }}, {{ cd = {s}, target_kind = {s}, tags = {s}, charge_np = {s} }}, {{ cd = {s}, target_kind = {s}, tags = {s}, charge_np = {s} }} }} }},\n",
            .{ id, id, r.cols[1], r.cols[2], r.cols[3], r.cols[4], r.cols[5], r.cols[6], r.cols[7], r.cols[8], r.cols[9], r.cols[10], r.cols[11], r.cols[12], r.cols[13], r.cols[14], r.cols[15], r.cols[16] },
        );
    }
    try out.appendSlice(self.alloc, "}\n");
    try self.writeOut("tables/skillmeta.lua", out.items);
}

fn genBattleMeta(self: *Gen) !void {
    const raw = try self.readTsv("battlemeta.tsv");
    const t = try parseTsv(self.alloc, raw);
    if (t.header.len != 31) return self.fail("battlemeta.tsv 表头列数应为 31，实际 {d}", .{t.header.len});
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(self.alloc, "-- 生成物（zig build fgo-lua-gen）；源：games/fgo/tables/battlemeta.tsv\nreturn {\n");
    for (t.rows) |r| {
        if (r.cols.len < 31) return self.fail("battlemeta.tsv 列数不足", .{});
        const id = try parseInt(i32, r.cols[0]);
        const c = r.cols;
        try addFmt(self.alloc, &out, 
            "  [{d}] = {{ id = {d}, atk = {s}, np_type = {s}, np_color = {s}, np_mult1 = {s}, np_mult5 = {s}, np_flags = {s}, skills = {{\n" ++
                "    {{ tags = {s}, charge_np = {s}, cd = {s}, target_kind = {s}, opt_count = {s}, opt_kinds = \"{s}\", turns = {s}, min_np = {s} }},\n" ++
                "    {{ tags = {s}, charge_np = {s}, cd = {s}, target_kind = {s}, opt_count = {s}, opt_kinds = \"{s}\", turns = {s}, min_np = {s} }},\n" ++
                "    {{ tags = {s}, charge_np = {s}, cd = {s}, target_kind = {s}, opt_count = {s}, opt_kinds = \"{s}\", turns = {s}, min_np = {s} }},\n" ++
                "  }} }},\n",
            .{
                id, id, c[1], c[2], c[3], c[4], c[5], c[6],
                c[7], c[8], c[9], c[10], c[11], if (std.mem.eql(u8, c[12], "-")) "" else c[12], c[13], c[14],
                c[15], c[16], c[17], c[18], c[19], if (std.mem.eql(u8, c[20], "-")) "" else c[20], c[21], c[22],
                c[23], c[24], c[25], c[26], c[27], if (std.mem.eql(u8, c[28], "-")) "" else c[28], c[29], c[30],
            },
        );
    }
    try out.appendSlice(self.alloc, "}\n");
    try self.writeOut("tables/battlemeta.lua", out.items);
}

fn genMysticCode(self: *Gen) !void {
    const raw = try self.readTsv("mysticcode.tsv");
    const t = try parseTsv(self.alloc, raw);
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(self.alloc, "-- 生成物（zig build fgo-lua-gen）；源：games/fgo/tables/mysticcode.tsv\nreturn {\n");
    for (t.rows) |r| {
        if (r.cols.len < 17) return self.fail("mysticcode.tsv 列数不足", .{});
        const id = try parseInt(i32, r.cols[0]);
        const oc = !std.mem.eql(u8, r.cols[2], "0");
        try out.appendSlice(self.alloc, "  [");
        try addFmt(self.alloc, &out, "{d}] = {{ id = {d}, name = ", .{ id, id });
        try luaEscape(self.alloc, &out, r.cols[1]);
        try addFmt(self.alloc, &out, ", order_change = {s}, male_icon = ", .{if (oc) "true" else "false"});
        try luaEscape(self.alloc, &out, r.cols[3]);
        try out.appendSlice(self.alloc, ", female_icon = ");
        try luaEscape(self.alloc, &out, r.cols[4]);
        try out.appendSlice(self.alloc, ", skills = {");
        var s: usize = 0;
        while (s < 3) : (s += 1) {
            const b = 5 + s * 4;
            if (s > 0) try out.appendSlice(self.alloc, ", ");
            try addFmt(self.alloc, &out, "{{ tags = {s}, charge_np = {s}, cd = {s}, target_kind = {s} }}", .{ r.cols[b], r.cols[b + 1], r.cols[b + 2], r.cols[b + 3] });
        }
        try out.appendSlice(self.alloc, " } },\n");
    }
    try out.appendSlice(self.alloc, "}\n");
    try self.writeOut("tables/mysticcode.lua", out.items);
}

fn genApiDoc(self: *Gen) !void {
    const doc =
        \\-- 生成物（zig build fgo-lua-gen）：FGO Lua 宿主能力面文档（仅注释，运行时不存在）。
        \\-- 由 games/fgo/core/lua_host.zig 的 H / Act / Svc 导出；新增宿主函数时同步更新此处。
        \\-- 所有宿主表只读；脚本无坐标/原始 ROI 点击能力。
        \\--
        \\-- 返回码：
        \\--   0  成功
        \\--  -1  证据/token 缺失、过期、已使用或帧已变化（需重新识别）
        \\--  -2  当前界面/前置状态不满足
        \\--  -3  参数越界
        \\--  -4  设备动作失败（无设备/通信失败）
        \\--
        \\---@class FgoHostH
        \\H = {}
        \\---@return boolean
        \\function H.is_turn_begin() end
        \\---@return boolean
        \\function H.is_battle_finished() end
        \\---@return boolean
        \\function H.is_battle_result() end
        \\---@return boolean
        \\function H.is_battle_defeated() end
        \\---@return boolean
        \\function H.are_command_cards_visible() end
        \\---@return integer
        \\function H.get_stage() end
        \\---@return integer
        \\function H.get_stage_total() end
        \\---@param pos integer 0..5
        \\---@return number
        \\function H.get_enemy_hp(pos) end
        \\---@param pos integer 0..2
        \\---@return number
        \\function H.get_field_servant_hp(pos) end
        \\---@return number 0=未命中，否则为证据 token
        \\function H.find_back() end
        \\---@return number
        \\function H.find_confirm_yes() end
        \\---@return number
        \\function H.find_skill_modal_close() end
        \\---@return number
        \\function H.find_battle_menu_close() end
        \\--
        \\---@class FgoHostAct
        \\Act = {}
        \\---@param tok number H.find_* 返回的证据 token
        \\---@return integer code
        \\function Act.tap_detected(tok) end
        \\---@param idx integer 0..4 指令卡槽位
        \\---@return integer code
        \\function Act.tap_card(idx) end
        \\---@return integer code
        \\function Act.tap_attack() end
        \\--
        \\---@class FgoHostSvc
        \\Svc = {}
        \\---@return boolean
        \\function Svc.cancelled() end
        \\---@param ms integer 0..600000
        \\---@return integer code
        \\function Svc.sleep(ms) end
        \\---@return number 单调毫秒
        \\function Svc.now_ms() end
        \\---@return number Unix 墙钟毫秒
        \\function Svc.unix_ms() end
        \\---@return number 帧代际（<0 失败）
        \\function H.refresh() end
        \\---@return number
        \\function H.frame_gen() end
        \\---@return integer
        \\function H.frame_motion_cells() end
        \\---@param level integer
        \\---@param msg string
        \\function H.log(level, msg) end
        \\---@param level integer
        \\---@param msg string
        \\function H.tech_log(level, msg) end
        \\---@param name string
        \\---@return boolean
        \\function H.template_available(name) end
        \\---@param name string
        \\---@param th number
        \\---@param x integer
        \\---@param y integer
        \\---@param w integer
        \\---@param h integer
        \\---@return boolean|nil found
        \\---@return integer x_or_rc
        \\---@return integer|nil y
        \\---@return integer|nil w
        \\---@return integer|nil h
        \\---@return number|nil score
        \\---@return number|nil tok
        \\function H.match(name, th, x, y, w, h) end
        \\---@param op string
        \\---@param args string|nil
        \\---@return string|nil raw
        \\---@return integer|nil rc
        \\function H.rpc(op, args) end
        \\
    ;
    try self.writeOut("api.d.lua", doc);
}

pub fn main(init: std.process.Init) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const args = try init.minimal.args.toSlice(alloc);
    var g = Gen{ .alloc = alloc, .io = init.io };
    for (args[1..]) |arg| {
        // 作为 build-lua/lua-check 的依赖时也会收到下游参数（all/<task>/--entry ...），忽略即可。
        if (std.mem.eql(u8, arg, "--check")) g.check = true;
    }
    genServantData(&g) catch return report(&g);
    genSkillMeta(&g) catch return report(&g);
    genBattleMeta(&g) catch return report(&g);
    genMysticCode(&g) catch return report(&g);
    genGeneric(&g, "servantlist.tsv", "tables/servantlist.lua", "从者图鉴", 0) catch return report(&g);
    genGeneric(&g, "costumes.tsv", "tables/costumes.lua", "灵衣", 0) catch return report(&g);
    genGeneric(&g, "equiplist.tsv", "tables/equiplist.lua", "礼装图鉴", 0) catch return report(&g);
    genGeneric(&g, "equiplist_lowstar.tsv", "tables/equiplist_lowstar.lua", "低星礼装", 0) catch return report(&g);
    genApiDoc(&g) catch return report(&g);
    if (g.check) {
        if (g.stale > 0) {
            std.debug.print("[fgo-lua-gen] {d} 个生成物缺失或过期\n", .{g.stale});
            std.process.exit(1);
        }
        std.debug.print("[fgo-lua-gen] OK (生成物均为最新)\n", .{});
    } else {
        std.debug.print("[fgo-lua-gen] OK 写出 {d} 个文件\n", .{g.written});
    }
}

fn report(g: *Gen) void {
    std.debug.print("[fgo-lua-gen] 失败: {s}\n", .{g.err_msg});
    std.process.exit(1);
}
