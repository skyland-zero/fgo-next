//! FGA AutoSkillCommand 文本转 neo-fgo plan JSON 离线工具（纯 Zig，零外部运行时）。
//!
//! 语法参考 Fate-Grand-Automata `AutoSkillCommand.kt`：
//!   * `#` 分隔波次（waves），`,` 分隔同波次回合（turns）
//!   * `a..c` = 从者1 技能1..3，`d..f` = 从者2 技能1..3，`g..i` = 从者3 技能1..3（后跟可选目标 `1..3`）
//!   * `j..l` = 御主技能1..3（后跟可选目标 `1..3`）
//!   * `x<front 1..3><sub 1..3|4..6>` = 换人（生成 swap_skill: "front-back"）
//!   * `t<1..3>` = 选中敌方目标（生成 target: 6..8）
//!   * `4..6` = 宝具槽位1..3（生成 noble_phantasm: 1..3）
//!   * `0` = 空操作（跳过）
//!
//! 用法：
//!   zig build fga-import -- --cmd "a1b2c3j14,#,d1e25,#,x14g1t26" [--out plan.json]

const std = @import("std");

const TurnSpec = struct {
    servant_skills: std.ArrayList(u8) = .empty,
    master_skills: std.ArrayList(u8) = .empty,
    swap_skill: [8]u8 = undefined,
    swap_len: usize = 0,
    noble_phantasm: u8 = 0,
    target: u8 = 0,
    skip_mc_probe: bool = true,

    fn deinit(self: *TurnSpec, alloc: std.mem.Allocator) void {
        self.servant_skills.deinit(alloc);
        self.master_skills.deinit(alloc);
    }

    fn appendCsv(list: *std.ArrayList(u8), alloc: std.mem.Allocator, token: []const u8) !void {
        if (list.items.len > 0) try list.append(alloc, ',');
        try list.appendSlice(alloc, token);
    }
};

fn parseOptionalTarget(cmd: []const u8, idx: *usize) void {
    if (idx.* >= cmd.len) return;
    const ch = cmd[idx.*];
    if (ch >= '1' and ch <= '3') {
        idx.* += 1;
        return;
    }
    if (ch == '[') {
        while (idx.* < cmd.len and cmd[idx.*] != ']') idx.* += 1;
        if (idx.* < cmd.len) idx.* += 1;
        return;
    }
    if (ch == '(') {
        while (idx.* < cmd.len and cmd[idx.*] != ')') idx.* += 1;
        if (idx.* < cmd.len) idx.* += 1;
    }
}

fn parseTurnSegment(alloc: std.mem.Allocator, raw: []const u8) !TurnSpec {
    var spec = TurnSpec{};
    errdefer spec.deinit(alloc);
    const cmd = std.mem.trim(u8, raw, " \t\r\n");
    var i: usize = 0;
    while (i < cmd.len) {
        const c = cmd[i];
        i += 1;
        if (c == ' ' or c == '\t' or c == '0') continue;
        if (c >= 'a' and c <= 'i') {
            const offset = c - 'a';
            const pos: u8 = (offset / 3) + 1;
            const skill: u8 = (offset % 3) + 1;
            parseOptionalTarget(cmd, &i);
            var buf: [4]u8 = undefined;
            const tok = std.fmt.bufPrint(&buf, "{d}-{d}", .{ pos, skill }) catch unreachable;
            try TurnSpec.appendCsv(&spec.servant_skills, alloc, tok);
        } else if (c >= 'j' and c <= 'l') {
            const mc_idx: u8 = (c - 'j') + 1;
            parseOptionalTarget(cmd, &i);
            var buf: [2]u8 = undefined;
            const tok = std.fmt.bufPrint(&buf, "{d}", .{mc_idx}) catch unreachable;
            try TurnSpec.appendCsv(&spec.master_skills, alloc, tok);
            spec.skip_mc_probe = false;
        } else if (c >= '4' and c <= '6') {
            const np_slot: u8 = (c - '4') + 1;
            if (spec.noble_phantasm == 0) spec.noble_phantasm = np_slot;
        } else if (c == 't') {
            if (i >= cmd.len or cmd[i] < '1' or cmd[i] > '3') return error.InvalidEnemyTarget;
            spec.target = 5 + (cmd[i] - '0');
            i += 1;
        } else if (c == 'x') {
            if (i + 1 >= cmd.len) return error.InvalidOrderChange;
            const f_ch = cmd[i];
            const s_ch = cmd[i + 1];
            i += 2;
            if (f_ch < '1' or f_ch > '3') return error.InvalidOrderChange;
            const front: u8 = f_ch - '0';
            var sub: u8 = 0;
            if (s_ch >= '1' and s_ch <= '3') {
                sub = (s_ch - '0') + 3;
            } else if (s_ch >= '4' and s_ch <= '6') {
                sub = s_ch - '0';
            } else {
                return error.InvalidOrderChange;
            }
            const sw = std.fmt.bufPrint(&spec.swap_skill, "{d}-{d}", .{ front, sub }) catch unreachable;
            spec.swap_len = sw.len;
            spec.skip_mc_probe = false;
        } else if (c == 'n') {
            // cards-before-NP: skip single digit
            if (i < cmd.len and cmd[i] >= '0' and cmd[i] <= '9') i += 1;
        } else {
            return error.UnknownToken;
        }
    }
    return spec;
}

fn appendJsonEscaped(out: *std.ArrayList(u8), alloc: std.mem.Allocator, s: []const u8) !void {
    try out.append(alloc, '"');
    for (s) |ch| {
        switch (ch) {
            '"' => try out.appendSlice(alloc, "\\\""),
            '\\' => try out.appendSlice(alloc, "\\\\"),
            '\n' => try out.appendSlice(alloc, "\\n"),
            '\r' => try out.appendSlice(alloc, "\\r"),
            '\t' => try out.appendSlice(alloc, "\\t"),
            else => try out.append(alloc, ch),
        }
    }
    try out.append(alloc, '"');
}

fn appendTurnJson(out: *std.ArrayList(u8), alloc: std.mem.Allocator, t: *const TurnSpec) !void {
    try out.appendSlice(alloc, "{\"servant_skills\":");
    try appendJsonEscaped(out, alloc, t.servant_skills.items);
    try out.appendSlice(alloc, ",\"master_skills\":");
    try appendJsonEscaped(out, alloc, t.master_skills.items);
    try out.appendSlice(alloc, ",\"swap_skill\":");
    try appendJsonEscaped(out, alloc, t.swap_skill[0..t.swap_len]);
    var num_buf: [96]u8 = undefined;
    const tail = std.fmt.bufPrint(
        &num_buf,
        ",\"noble_phantasm\":{d},\"target\":{d},\"cards\":\"\",\"skip_mc_probe\":{s}}}",
        .{ t.noble_phantasm, t.target, if (t.skip_mc_probe) "true" else "false" },
    ) catch unreachable;
    try out.appendSlice(alloc, tail);
}

pub fn convert(alloc: std.mem.Allocator, command: []const u8) ![]u8 {
    var waves: std.ArrayList(std.ArrayList(TurnSpec)) = .empty;
    defer {
        for (waves.items) |*w| {
            for (w.items) |*t| t.deinit(alloc);
            w.deinit(alloc);
        }
        waves.deinit(alloc);
    }

    var flat: std.ArrayList(*const TurnSpec) = .empty;
    defer flat.deinit(alloc);

    var any_mc = false;
    var wave_it = std.mem.splitScalar(u8, command, '#');
    while (wave_it.next()) |raw_wave| {
        const wtrim = std.mem.trim(u8, raw_wave, " \t\r\n,");
        if (wtrim.len == 0) continue;
        var wlist: std.ArrayList(TurnSpec) = .empty;
        errdefer {
            for (wlist.items) |*t| t.deinit(alloc);
            wlist.deinit(alloc);
        }
        var turn_it = std.mem.splitScalar(u8, wtrim, ',');
        while (turn_it.next()) |raw_turn| {
            const ttrim = std.mem.trim(u8, raw_turn, " \t\r\n");
            if (ttrim.len == 0) continue;
            const parsed = try parseTurnSegment(alloc, ttrim);
            if (!parsed.skip_mc_probe) any_mc = true;
            try wlist.append(alloc, parsed);
        }
        if (wlist.items.len > 0) {
            try waves.append(alloc, wlist);
        } else {
            wlist.deinit(alloc);
        }
    }

    if (waves.items.len == 0) return error.EmptyCommand;

    for (waves.items) |w| {
        for (w.items) |*t| try flat.append(alloc, t);
    }

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(alloc);
    try out.appendSlice(alloc, "{\"source\":\"fga_import\",\"skip_mc_probe\":");
    try out.appendSlice(alloc, if (any_mc) "false" else "true");
    try out.appendSlice(alloc, ",\"turns\":[");
    for (flat.items, 0..) |t, idx| {
        if (idx > 0) try out.append(alloc, ',');
        try appendTurnJson(&out, alloc, t);
    }
    try out.appendSlice(alloc, "],\"waves\":[");
    for (waves.items, 0..) |w, wi| {
        if (wi > 0) try out.append(alloc, ',');
        try out.append(alloc, '[');
        for (w.items, 0..) |*t, ti| {
            if (ti > 0) try out.append(alloc, ',');
            try appendTurnJson(&out, alloc, t);
        }
        try out.append(alloc, ']');
    }
    try out.appendSlice(alloc, "]}\n");
    return out.toOwnedSlice(alloc);
}

pub fn main(init: std.process.Init) !void {
    const alloc = init.arena.allocator();
    const args = try init.minimal.args.toSlice(alloc);
    var cmd: ?[]const u8 = null;
    var out_path: ?[]const u8 = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--cmd") and i + 1 < args.len) {
            i += 1;
            cmd = args[i];
        } else if (std.mem.eql(u8, args[i], "--out") and i + 1 < args.len) {
            i += 1;
            out_path = args[i];
        } else if (std.mem.eql(u8, args[i], "--help") or std.mem.eql(u8, args[i], "-h")) {
            try std.Io.File.stdout().writeStreamingAll(
                init.io,
                "用法: fga-import --cmd \"a1b2c3,j1,4,#,d1e2,5,#,x14,g1,6\" [--out plan.json]\n",
            );
            return;
        }
    }
    const input = cmd orelse return error.MissingCmdArg;
    const json_out = try convert(alloc, input);
    if (out_path) |p| {
        try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = p, .data = json_out });
    } else {
        try std.Io.File.stdout().writeStreamingAll(init.io, json_out);
    }
}
