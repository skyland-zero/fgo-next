//! 回合策略（Phase 3 切片 4）：ClassicTurn（固定技能序列）与 Turn（状态感知评分）。
//!
//! 公式与分派逐字平移 FGO-py 的 fgoKernel（ClassicTurn/Turn 两类）；
//! 点击一律识别驱动（命中中心/识别矩形中心/目标列中心，禁写死点位，见 keys.zig），
//! 延时按源 perform 的 delays 表近似复刻（逐键 tap + sleepMs）。
//! Classic 的技能/宝具表来自 farm 的 skills JSON（parseClassicConfig，
//! 结构对齐 FGO-py skillInfo/houguInfo/masterSkill 表，见该函数注记）。

const std = @import("std");
const context = @import("context.zig");
const device = @import("../device.zig");
const detect_mod = @import("detect.zig");
const keys = @import("keys.zig");
const card = @import("card.zig");
const tables = @import("../tables.zig");
const vision = @import("../vision.zig");
const plan_mod = @import("plan.zig");

// ---- 通用动作小工具 ----

/// 序列字符 → 点击矩形（识别门控口径：卡牌/宝具点各自识别矩形中心，见 keys.zig）。
fn charRect(c: u8) vision.Rect {
    return switch (c) {
        '1'...'5' => keys.cardRect(c - '1'),
        '6'...'8' => keys.npRect(c - '6'),
        ' ' => keys.attackRect(),
        0x08 => keys.backRect(),
        0x1B => keys.escRect(),
        else => keys.backRect(),
    };
}

/// 逐键点击（矩形中心）+ 键间延时（源 perform(seq, delays)：delays[i] 为第 i 键后等待，缺省用末值）。
fn performSeq(ctx: *context.Context, seq: []const u8, delays: []const u64) void {
    for (seq, 0..) |c, i| {
        keys.tapCenter(ctx, charRect(c));
        if (delays.len > 0) {
            const d = delays[@min(i, delays.len - 1)];
            if (d > 0) _ = ctx.sleepMs(d);
        }
    }
}

/// 攻击按钮点击：优先 attack 模板命中中心，无命中回落攻击矩形中心（状态已由判定确认）。
fn tapAttack(ctx: *context.Context, detect: *detect_mod.Detect) void {
    if (detect.find("attack", keys.attackRect(), 0.05)) |p| {
        const n = vision.toNormalized(p.x, p.y);
        ctx.tap(n.x, n.y) catch {};
    } else {
        keys.tapCenter(ctx, keys.attackRect());
    }
}

/// 敌方目标点击：点该敌位 HP 识别矩形中心（HP 已由 OCR 读出后才选目标）。
fn tapEnemyRect(ctx: *context.Context, detect: *detect_mod.Detect, pos: usize) void {
    keys.tapCenter(ctx, if (detect.enemy_grid == 2) keys.enemyRectGrid2(pos) else keys.enemyRectGrid0(pos));
}

/// 技能选人目标点击：按识别列组中心点纵带中心行；无列返回 false 不点。
fn tapSkillTarget(ctx: *context.Context, detect: *detect_mod.Detect, col_idx: usize) bool {
    var centers: [16]i32 = undefined;
    const n = detect.getSkillTargetColumns(&centers);
    if (n == 0) return false;
    const band = keys.skillTargetBandRect();
    const cx = centers[@min(n - 1, col_idx)];
    const cy = band.y + @divTrunc(band.h, 2);
    const p = vision.toNormalized(cx, cy);
    ctx.tap(p.x, p.y) catch {};
    return true;
}

/// 等待回到回合开始界面（攻击按钮在场），随后额外停 500ms（源 Detect(.5) 前置延时）。
fn waitTurnBegin(ctx: *context.Context, detect: *detect_mod.Detect) void {
    while (!ctx.isCancelled()) {
        _ = ctx.refresh() catch {
            _ = ctx.sleepMs(200);
            continue;
        };
        if (detect.isTurnBegin()) break;
        _ = ctx.sleepMs(200);
    }
    _ = ctx.sleepMs(500);
}

fn refreshOrLog(ctx: *context.Context) void {
    _ = ctx.refresh() catch |err| ctx.logf("warn", "截图失败: {s}", .{@errorName(err)});
}

fn stageGate(skill_stage: i32, stage_total: i64, stage: i64, stage_turn_of_skill: i32, stage_turn: i64) bool {
    const left: i64 = (@min(@as(i64, skill_stage), stage_total) << 8) | @as(i64, @intCast(@max(0, stage_turn_of_skill)));
    const right: i64 = (stage << 8) | stage_turn;
    return left <= right;
}

// ---- Classic 配置表 ----

pub const SkillInfo = struct { stage: i32 = 0, turn: i32 = 0, target: i32 = 0, prio: i32 = 7 };
pub const HouguInfo = struct { stage: i32 = 1, prio: i32 = 7 };
pub const MasterSkillInfo = struct {
    stage: i32 = 0,
    turn: i32 = 0,
    target: i32 = 0,
    prio: i32 = 7,
    /// 换人服字段（仅第 3 技能有意义）：from/to 为 1 起槽位号，0=不换。
    swap_from: i32 = 0,
    swap_to: i32 = 0,
};

pub const ClassicConfig = struct {
    skill_info: [6][3]SkillInfo = .{
        .{ .{}, .{}, .{} }, .{ .{}, .{}, .{} }, .{ .{}, .{}, .{} },
        .{ .{}, .{}, .{} }, .{ .{}, .{}, .{} }, .{ .{}, .{}, .{} },
    },
    master_skill: [3]MasterSkillInfo = .{ .{}, .{}, .{} },
    hougu_info: [6]HouguInfo = .{ .{}, .{}, .{}, .{}, .{}, .{} },
    /// 助战从者技能覆盖（friendInfo[0]，-1=用本体表）。
    friend_skill: [3][4]i32 = .{
        .{ -1, -1, -1, -1 }, .{ -1, -1, -1, -1 }, .{ -1, -1, -1, -1 },
    },
    friend_hougu: [2]i32 = .{ -1, -1 },
};

/// 解析 farm 的 skills JSON（分节整数扫描，键序固定为 skillInfo/masterSkill/houguInfo/friendSkill/friendHougu）。
/// 结构对齐 FGO-py 表：skillInfo[6][3][stage,turn,target,prio]、
/// masterSkill 每项 4 元 [stage,turn,target,prio] 或第 3 项 5 元 [stage,turn,from,to,prio]、
/// houguInfo[6][stage,prio]、friendSkill[3][4]、friendHougu[2]。缺节保持默认。
pub fn parseClassicConfig(alloc: std.mem.Allocator, json: []const u8) ClassicConfig {
    var cfg = ClassicConfig{};
    const sections = [_][]const u8{ "skillInfo", "masterSkill", "houguInfo", "friendSkill", "friendHougu" };
    var spans: [sections.len]?[]const u8 = @splat(null);
    for (sections, 0..) |key, si| {
        const pat = std.fmt.allocPrint(alloc, "\"{s}\"", .{key}) catch continue;
        defer alloc.free(pat);
        const start = std.mem.indexOf(u8, json, pat) orelse continue;
        var end: usize = json.len;
        for (sections[si + 1 ..]) |next_key| {
            const np = std.fmt.allocPrint(alloc, "\"{s}\"", .{next_key}) catch continue;
            defer alloc.free(np);
            if (std.mem.indexOf(u8, json[start + pat.len ..], np)) |rel| {
                end = @min(end, start + pat.len + rel);
            }
        }
        spans[si] = json[start + pat.len .. end];
    }
    const intsOf = struct {
        fn call(a: std.mem.Allocator, text: []const u8) []i32 {
            var list: std.ArrayList(i32) = .empty;
            var i: usize = 0;
            while (i < text.len) {
                const c = text[i];
                if (c == '-' or (c >= '0' and c <= '9')) {
                    const begin = i;
                    i += 1;
                    while (i < text.len and text[i] >= '0' and text[i] <= '9') i += 1;
                    if (std.fmt.parseInt(i32, text[begin..i], 10)) |v| {
                        list.append(a, v) catch break;
                    } else |_| {}
                } else {
                    i += 1;
                }
            }
            return list.toOwnedSlice(a) catch &.{};
        }
    };
    if (spans[0]) |text| {
        const ints = intsOf.call(alloc, text);
        defer alloc.free(ints);
        var k: usize = 0;
        for (&cfg.skill_info) |*row| {
            for (row) |*s| {
                if (k + 3 < ints.len) {
                    s.* = .{ .stage = ints[k], .turn = ints[k + 1], .target = ints[k + 2], .prio = ints[k + 3] };
                    k += 4;
                }
            }
        }
    }
    if (spans[1]) |text| {
        // 项内分组解析（每项 4 或 5 元）：按一层子数组切分。
        const groups = splitGroups(alloc, text);
        defer {
            for (groups) |g| alloc.free(g);
            alloc.free(groups);
        }
        for (groups, 0..) |g, mi| {
            if (mi >= 3) break;
            if (g.len >= 5) {
                cfg.master_skill[mi] = .{
                    .stage = g[0],
                    .turn = g[1],
                    .target = 0,
                    .swap_from = g[2],
                    .swap_to = g[3],
                    .prio = g[4],
                };
            } else if (g.len >= 4) {
                cfg.master_skill[mi] = .{ .stage = g[0], .turn = g[1], .target = g[2], .prio = g[3] };
            }
        }
    }
    if (spans[2]) |text| {
        const ints = intsOf.call(alloc, text);
        defer alloc.free(ints);
        var k: usize = 0;
        for (&cfg.hougu_info) |*h| {
            if (k + 1 < ints.len) {
                h.* = .{ .stage = ints[k], .prio = ints[k + 1] };
                k += 2;
            }
        }
    }
    if (spans[3]) |text| {
        const ints = intsOf.call(alloc, text);
        defer alloc.free(ints);
        var k: usize = 0;
        for (&cfg.friend_skill) |*row| {
            for (row) |*v| {
                if (k < ints.len) {
                    v.* = ints[k];
                    k += 1;
                }
            }
        }
    }
    if (spans[4]) |text| {
        const ints = intsOf.call(alloc, text);
        defer alloc.free(ints);
        if (ints.len >= 2) cfg.friend_hougu = .{ ints[0], ints[1] };
    }
    return cfg;
}

/// 顶层数组内的子数组分组（返回每组整数列表；所有权归调用方）。
fn splitGroups(alloc: std.mem.Allocator, text: []const u8) [][]i32 {
    var groups: std.ArrayList([]i32) = .empty;
    errdefer {
        for (groups.items) |g| alloc.free(g);
        groups.deinit(alloc);
    }
    var depth: i32 = 0;
    var cur: std.ArrayList(i32) = .empty;
    var i: usize = 0;
    while (i < text.len) {
        const c = text[i];
        if (c == '[') {
            depth += 1;
            if (depth == 2) {
                cur = .empty;
            }
            i += 1;
        } else if (c == ']') {
            if (depth == 2) {
                groups.append(alloc, cur.toOwnedSlice(alloc) catch return groups.toOwnedSlice(alloc) catch &.{}) catch return groups.toOwnedSlice(alloc) catch &.{};
            }
            depth -= 1;
            i += 1;
        } else if (c == '-' or (c >= '0' and c <= '9')) {
            const begin = i;
            i += 1;
            while (i < text.len and text[i] >= '0' and text[i] <= '9') i += 1;
            if (depth >= 2) {
                if (std.fmt.parseInt(i32, text[begin..i], 10)) |v| cur.append(alloc, v) catch {} else |_| {}
            }
        } else {
            i += 1;
        }
    }
    cur.deinit(alloc);
    return groups.toOwnedSlice(alloc) catch &.{};
}

// ---- ClassicTurn ----

pub const ClassicTurn = struct {
    cfg: ClassicConfig = .{},
    detect: detect_mod.Detect,
    stage: i64 = 0,
    stage_turn: i64 = 0,
    stage_total: i64 = 0,
    /// 逻辑槽位内容（配置表下标序）：0..5 为配置槽，>=6 视为已阵亡。
    servant: [3]i32 = .{ 0, 1, 2 },
    order_change: [6]usize = .{ 0, 1, 2, 3, 4, 5 },
    friend: [3]bool = .{ false, false, false },
    countdown_s: [3][3]i32 = .{ .{ 0, 0, 0 }, .{ 0, 0, 0 }, .{ 0, 0, 0 } },
    countdown_m: [3]i32 = .{ 0, 0, 0 },

    pub fn init(ctx: *context.Context, cfg: ClassicConfig) ClassicTurn {
        return .{ .cfg = cfg, .detect = detect_mod.Detect.init(ctx) };
    }

    pub fn deinit(self: *ClassicTurn) void {
        self.detect.deinit();
    }

    fn getSkillInfo(self: *const ClassicTurn, pos: usize, skill: usize, arg: usize) i32 {
        if (self.friend[pos]) {
            const fv = self.cfg.friend_skill[skill][arg];
            if (fv >= 0) return fv;
        }
        const s = self.cfg.skill_info[self.order_change[@intCast(self.servant[pos])]][skill];
        return switch (arg) {
            0 => s.stage,
            1 => s.turn,
            2 => s.target,
            else => s.prio,
        };
    }
    fn getHouguInfo(self: *const ClassicTurn, pos: usize, arg: usize) i32 {
        if (self.friend[pos]) {
            const fv = self.cfg.friend_hougu[arg];
            if (fv >= 0) return fv;
        }
        const h = self.cfg.hougu_info[self.order_change[@intCast(self.servant[pos])]];
        return if (arg == 0) h.stage else h.prio;
    }

    /// 一回合（源 __call__）：更新波次/回合计数与阵亡，再技能→攻击→选卡。
    pub fn runTurn(self: *ClassicTurn, turn_no: i64) void {
        const ctx = self.detect.ctx;
        refreshOrLog(ctx);
        const stage_new = self.detect.getStage();
        if (stage_new >= 0 and stage_new != self.stage) {
            self.stage_turn = 0;
        }
        if (stage_new >= 0) self.stage = stage_new;
        self.stage_turn = 1 + self.stage_turn;
        for (&self.friend, 0..) |*f, i| f.* = self.detect.isServantFriend(i);
        if (turn_no == 1) {
            self.detect.setupServantDead(self.friend);
            const total = self.detect.getStageTotal();
            if (total >= 0) self.stage_total = total;
            for (&self.servant, 0..3) |*sv, i| {
                if (sv.* >= 6 or self.detect.getFieldServantClassRank(i) == null) sv.* = 6;
            }
        } else {
            for (0..3) |i| {
                if (self.servant[i] < 6 and self.detect.isServantDead(i, self.friend[i])) {
                    const mx = @max(self.servant[0], @max(self.servant[1], self.servant[2]));
                    self.servant[i] = mx + 1;
                    self.countdown_s[i] = .{ 0, 0, 0 };
                }
            }
        }
        ctx.logf("info", "回合 {d} 波次 {d}-{d} 槽位 {},{},{}", .{ turn_no, self.stage, self.stage_turn, self.servant[0], self.servant[1], self.servant[2] });
        if (self.stage_turn == 1) _ = self.detect.setupEnemyGrid();
        self.dispatchSkill();
        tapAttack(ctx, &self.detect);
        _ = ctx.sleepMs(2100);
        self.selectCard();
    }

    fn dispatchSkill(self: *ClassicTurn) void {
        const ctx = self.detect.ctx;
        for (&self.countdown_s) |*row| {
            for (row) |*v| v.* = @max(0, v.* - 1);
        }
        for (&self.countdown_m) |*v| v.* = @max(0, v.* - 1);
        while (!ctx.isCancelled()) {
            // 收集候选并取优先级最小者（源 min 按 prio；并列取先遇到的从者技能）。
            var best_prio: i32 = std.math.maxInt(i32);
            var best_kind: ?enum { servant, master } = null;
            var best_pos: usize = 0;
            var best_skill: usize = 0;
            for (0..3) |pos| {
                if (self.servant[pos] >= 6) continue;
                for (0..3) |skill| {
                    if (self.countdown_s[pos][skill] != 0) continue;
                    const t = self.getSkillInfo(pos, skill, 0);
                    if (t == 0) continue;
                    if (!stageGate(t, self.stage_total, self.stage, self.getSkillInfo(pos, skill, 1), self.stage_turn)) continue;
                    if (!self.detect.isSkillReady(pos, skill)) continue;
                    const prio = self.getSkillInfo(pos, skill, 3);
                    if (prio < best_prio) {
                        best_prio = prio;
                        best_kind = .servant;
                        best_pos = pos;
                        best_skill = skill;
                    }
                }
            }
            for (0..3) |mi| {
                if (self.countdown_m[mi] != 0) continue;
                const m = self.cfg.master_skill[mi];
                if (m.stage == 0) continue;
                if (!stageGate(m.stage, self.stage_total, self.stage, m.turn, self.stage_turn)) continue;
                if (m.prio < best_prio) {
                    best_prio = m.prio;
                    best_kind = .master;
                    best_pos = mi;
                }
            }
            const kind = best_kind orelse break;
            switch (kind) {
                .servant => self.castServantSkill(best_pos, best_skill),
                .master => self.castMasterSkill(best_pos),
            }
            keys.tapCenter(ctx, keys.backRect());
            _ = ctx.sleepMs(700);
            waitTurnBegin(ctx, &self.detect);
        }
    }

    fn castServantSkill(self: *ClassicTurn, pos: usize, skill: usize) void {
        const ctx = self.detect.ctx;
        keys.tapCenter(ctx, keys.servantSkillRect(pos, skill));
        _ = ctx.sleepMs(700);
        refreshOrLog(ctx);
        if (self.detect.isSkillNone()) {
            ctx.logf("warn", "从者{}技能{}不可用(X)", .{ pos + 1, skill + 1 });
            self.countdown_s[pos][skill] = 999;
        } else if (self.detect.isSkillCastFailed()) {
            // 源注记：Classic 此行原写 countDown[pos][skill]=1（疑笔误串到御主表），
            // 取 Turn 的正确索引 [0][pos][skill]（见 turn 文件头注记）。
            self.countdown_s[pos][skill] = 1;
            keys.tapCenter(ctx, keys.cancelRect());
        } else if (self.detect.getSkillTargetCount() > 0) {
            const tgt: usize = @intCast(@max(0, @min(3, self.getSkillInfo(pos, skill, 2))));
            _ = tapSkillTarget(ctx, &self.detect, tgt);
            _ = ctx.sleepMs(300);
        }
    }

    fn castMasterSkill(self: *ClassicTurn, skill: usize) void {
        const ctx = self.detect.ctx;
        const m = self.cfg.master_skill[skill];
        self.countdown_m[skill] = 15;
        keys.tapCenter(ctx, keys.masterSkillRect(0));
        _ = ctx.sleepMs(300);
        keys.tapCenter(ctx, keys.masterSkillRect(skill + 1));
        _ = ctx.sleepMs(300);
        if (skill == 2 and m.swap_to != 0) {
            refreshOrLog(ctx);
            const from_slot = m.swap_from - 1;
            const to_slot = m.swap_to - 1;
            if (from_slot < 0 or from_slot > 5 or to_slot < 0 or to_slot > 5) {
                keys.tapCenter(ctx, keys.backRect());
                _ = ctx.sleepMs(300);
                return;
            }
            const in_servant = self.servant[0] == from_slot or self.servant[1] == from_slot or self.servant[2] == from_slot;
            const to_in = self.servant[0] == to_slot or self.servant[1] == to_slot or self.servant[2] == to_slot;
            if (!in_servant or to_in) {
                keys.tapCenter(ctx, keys.backRect());
                _ = ctx.sleepMs(300);
                return;
            }
            const p: usize = for (self.servant, 0..) |sv, i| {
                if (sv == from_slot) break i;
            } else 0;
            keys.tapCenter(ctx, keys.orderSlotRect(p));
            _ = ctx.sleepMs(300);
            const mx = @max(self.servant[0], @max(self.servant[1], self.servant[2]));
            const second_idx: usize = @intCast(@max(0, @min(5, m.swap_to - mx)));
            keys.tapCenter(ctx, keys.orderSlotRect(second_idx));
            _ = ctx.sleepMs(300);
            keys.tapCenter(ctx, keys.orderConfirmRect());
            _ = ctx.sleepMs(2600);
            std.mem.swap(usize, &self.order_change[@intCast(@as(usize, @intCast(@max(0, from_slot))))], &self.order_change[@intCast(@as(usize, @intCast(@max(0, to_slot))))]);
            keys.tapCenter(ctx, keys.backRect());
            _ = ctx.sleepMs(2300);
            waitTurnBegin(ctx, &self.detect);
            for (&self.friend, 0..) |*f, i| f.* = self.detect.isServantFriend(i);
            self.detect.setupServantDead(self.friend);
        } else if (self.detect.getSkillTargetCount() > 0) {
            refreshOrLog(ctx);
            const t = self.detect.getSkillTargetCount();
            if (t > 0) {
                const tgt: usize = @intCast(@max(0, @min(3, m.target)));
                _ = tapSkillTarget(ctx, &self.detect, tgt);
                _ = ctx.sleepMs(300);
            }
        }
    }

    /// 选卡执行（源 ClassicTurn.selectCard）：宝具就绪走 NP 优先填位；
    /// 否则 card.chooseCards 后逐键点击（序列含剩余卡，源 perform 全序列）。
    pub fn selectCard(self: *ClassicTurn) void {
        const ctx = self.detect.ctx;
        const ready_flags = self.detect.isHouguReady();
        var np_ready = [_]bool{ false, false, false };
        for (0..3) |i| {
            if (self.servant[i] >= 6 or !ready_flags[i]) continue;
            const t = self.getHouguInfo(i, 0);
            if (t != 0 and self.stage >= @min(@as(i64, t), self.stage_total)) np_ready[i] = true;
        }
        const any_np = np_ready[0] or np_ready[1] or np_ready[2];
        if (any_np or self.stage_turn == 1) {
            var target: usize = 0;
            var best_hp: i64 = std.math.minInt(i64);
            for (0..6) |i| {
                const hp = self.detect.getEnemyHp(i);
                if (hp > best_hp) {
                    best_hp = hp;
                    target = i;
                }
            }
            tapEnemyRect(ctx, &self.detect, target);
            _ = ctx.sleepMs(500);
        }
        var seq_buf: [8]u8 = undefined;
        var seq_len: usize = 0;
        if (any_np) {
            // NP 位按 prio 升序（稳定排序：插入排序，同 prio 保槽位序）。
            var order = [_]usize{ 0, 1, 2 };
            var a: usize = 1;
            while (a < 3) : (a += 1) {
                var b: usize = a;
                while (b > 0 and np_ready[order[b]] and (!np_ready[order[b - 1]] or self.getHouguInfo(order[b], 1) < self.getHouguInfo(order[b - 1], 1))) : (b -= 1) {
                    std.mem.swap(usize, &order[b - 1], &order[b]);
                }
            }
            for (order) |pos| {
                if (!np_ready[pos]) continue;
                seq_buf[seq_len] = '6' + @as(u8, @intCast(pos));
                seq_len += 1;
            }
            // 手卡按单卡分降序（稳定）。
            const colors = self.detect.getCardColor();
            const resists = self.detect.getCardResist();
            const crits = self.detect.getCardCriticalRate();
            const sealed = self.detect.isCardSealed();
            var card_order = [_]usize{ 0, 1, 2, 3, 4 };
            var x: usize = 1;
            while (x < 5) : (x += 1) {
                var y: usize = x;
                while (y > 0 and singleScore(colors, resists, crits, sealed, card_order[y]) > singleScore(colors, resists, crits, sealed, card_order[y - 1])) : (y -= 1) {
                    std.mem.swap(usize, &card_order[y - 1], &card_order[y]);
                }
            }
            for (card_order) |idx| {
                seq_buf[seq_len] = '1' + @as(u8, @intCast(idx));
                seq_len += 1;
            }
        } else {
            scoreAndTapCards(ctx, &self.detect);
            return;
        }
        performSeq(ctx, seq_buf[0..seq_len], &.{ 300, 300, 2300, 1300, 6000 });
    }
};

/// 评分选卡（Classic 无宝具分支与 Plan 回落共用）：读卡色/相性/暴击/封印/分组，
/// 60 排列打分后按序点卡牌矩形中心。
fn scoreAndTapCards(ctx: *context.Context, detect: *detect_mod.Detect) void {
    const colors = detect.getCardColor();
    const resists = detect.getCardResist();
    const crits = detect.getCardCriticalRate();
    const sealed = detect.isCardSealed();
    const groups = detect.getCardGroup();
    var inputs: [5]card.CardScoreInput = undefined;
    for (&inputs, 0..) |*inp, i| {
        inp.* = .{
            .color = @enumFromInt(colors[i]),
            .resist = @enumFromInt(resists[i]),
            .crit_stars = crits[i],
            .sealed = sealed[i],
            .group = groups[i],
        };
    }
    const combo = card.chooseCards(inputs);
    ctx.logf("info", "选卡 {d}{d}{d}", .{ combo[0] + 1, combo[1] + 1, combo[2] + 1 });
    for (combo) |idx| {
        keys.tapCenter(ctx, keys.cardRect(idx));
        _ = ctx.sleepMs(300);
    }
    _ = ctx.sleepMs(2300);
}

// ---- PlanTurn（显式技能/宝具/选卡序列，手动顺序扩展） ----

pub const PlanTurn = struct {
    detect: detect_mod.Detect,
    plan: *const plan_mod.Plan,

    pub fn init(ctx: *context.Context, p: *const plan_mod.Plan) PlanTurn {
        return .{ .detect = detect_mod.Detect.init(ctx), .plan = p };
    }

    pub fn deinit(self: *PlanTurn) void {
        self.detect.deinit();
    }

    fn tapSkillTargetFor(ctx: *context.Context, detect: *detect_mod.Detect, target: i32, fallback_col: usize) void {
        const col: usize = if (target >= 6 and target <= 8) @intCast(target - 6) else fallback_col;
        _ = tapSkillTarget(ctx, detect, col);
    }

    fn castOneSkill(self: *PlanTurn, pos: usize, skill: usize, target: i32) void {
        const ctx = self.detect.ctx;
        keys.tapCenter(ctx, keys.servantSkillRect(pos, skill));
        _ = ctx.sleepMs(700);
        refreshOrLog(ctx);
        if (self.detect.isSkillNone()) {
            ctx.logf("warn", "计划：从者{}技能{}不可用(X)", .{ pos + 1, skill + 1 });
            keys.tapCenter(ctx, keys.backRect());
            _ = ctx.sleepMs(700);
            return;
        }
        if (self.detect.isSkillCastFailed()) {
            ctx.logf("warn", "计划：从者{}技能{}施放失败", .{ pos + 1, skill + 1 });
            keys.tapCenter(ctx, keys.cancelRect());
            _ = ctx.sleepMs(700);
            return;
        }
        if (self.detect.getSkillTargetCount() > 0) {
            tapSkillTargetFor(ctx, &self.detect, target, pos);
            _ = ctx.sleepMs(300);
        }
        keys.tapCenter(ctx, keys.backRect());
        _ = ctx.sleepMs(700);
        waitTurnBegin(ctx, &self.detect);
    }

    fn runServantSkills(self: *PlanTurn, spec: []const u8, target: i32) void {
        var it = std.mem.splitScalar(u8, spec, ',');
        while (it.next()) |tok_raw| {
            const tok = std.mem.trim(u8, tok_raw, " \t");
            if (tok.len == 0) continue;
            if (std.mem.eql(u8, tok, "all")) {
                // 通配：前排三位依次施放三个技能（不可用的由 X 判定自动跳过）。
                for (0..3) |p| {
                    for (0..3) |s| self.castOneSkill(p, s, target);
                }
                continue;
            }
            const dash = std.mem.indexOfScalar(u8, tok, '-') orelse continue;
            const p = std.fmt.parseInt(i32, tok[0..dash], 10) catch continue;
            const s = std.fmt.parseInt(i32, tok[dash + 1 ..], 10) catch continue;
            if (p < 1 or p > 3 or s < 1 or s > 3) {
                self.detect.ctx.logf("warn", "计划项非法（从者/技能越界）: {s}", .{tok});
                continue;
            }
            self.castOneSkill(@intCast(p - 1), @intCast(s - 1), target);
        }
    }

    fn runMasterSkills(self: *PlanTurn, spec: []const u8) void {
        const ctx = self.detect.ctx;
        var it = std.mem.splitScalar(u8, spec, ',');
        while (it.next()) |tok_raw| {
            const tok = std.mem.trim(u8, tok_raw, " \t");
            if (tok.len == 0) continue;
            const idx = std.fmt.parseInt(i32, tok, 10) catch continue;
            if (idx < 1 or idx > 3) {
                ctx.logf("warn", "计划御主技能越界: {s}", .{tok});
                continue;
            }
            keys.tapCenter(ctx, keys.masterSkillRect(0));
            _ = ctx.sleepMs(300);
            keys.tapCenter(ctx, keys.masterSkillRect(@intCast(idx)));
            _ = ctx.sleepMs(300);
            refreshOrLog(ctx);
            if (self.detect.getSkillTargetCount() > 0) _ = tapSkillTarget(ctx, &self.detect, 0);
            _ = ctx.sleepMs(300);
            keys.tapCenter(ctx, keys.backRect());
            _ = ctx.sleepMs(700);
            waitTurnBegin(ctx, &self.detect);
        }
    }

    fn runSwap(self: *PlanTurn, spec: []const u8) void {
        const ctx = self.detect.ctx;
        const tok = std.mem.trim(u8, spec, " \t");
        const dash = std.mem.indexOfScalar(u8, tok, '-') orelse {
            ctx.logf("warn", "计划换人格式非法: {s}", .{tok});
            return;
        };
        const from = std.fmt.parseInt(i32, tok[0..dash], 10) catch return;
        const to = std.fmt.parseInt(i32, tok[dash + 1 ..], 10) catch return;
        if (from < 1 or from > 6 or to < 1 or to > 6) {
            ctx.logf("warn", "计划换人越界: {s}", .{tok});
            return;
        }
        keys.tapCenter(ctx, keys.masterSkillRect(0));
        _ = ctx.sleepMs(300);
        keys.tapCenter(ctx, keys.masterSkillRect(3));
        _ = ctx.sleepMs(300);
        keys.tapCenter(ctx, keys.orderSlotRect(@intCast(from - 1)));
        _ = ctx.sleepMs(300);
        keys.tapCenter(ctx, keys.orderSlotRect(@intCast(to - 1)));
        _ = ctx.sleepMs(300);
        keys.tapCenter(ctx, keys.orderConfirmRect());
        _ = ctx.sleepMs(2600);
        keys.tapCenter(ctx, keys.backRect());
        _ = ctx.sleepMs(2300);
        waitTurnBegin(ctx, &self.detect);
    }

    pub fn runTurn(self: *PlanTurn, turn_no: i64) void {
        const ctx = self.detect.ctx;
        refreshOrLog(ctx);
        const tp = self.plan.turnFor(turn_no) orelse {
            ctx.logf("info", "回合 {d} 无计划，回落评分打法", .{turn_no});
            tapAttack(ctx, &self.detect);
            _ = ctx.sleepMs(2100);
            scoreAndTapCards(ctx, &self.detect);
            return;
        };
        ctx.logf("info", "回合 {d} 执行计划（技能 {s}，宝具 {d}，卡 {s}）", .{ turn_no, tp.servant_skills, tp.noble_phantasm, tp.cards });
        self.runServantSkills(tp.servant_skills, tp.target);
        self.runMasterSkills(tp.master_skills);
        if (tp.swap_skill.len > 0) self.runSwap(tp.swap_skill);
        if (tp.noble_phantasm > 0) {
            refreshOrLog(ctx);
            const ready = self.detect.isHouguReady();
            const slot: usize = @intCast(tp.noble_phantasm - 1);
            if (ready[slot]) {
                const tgt: usize = if (tp.target >= 6 and tp.target <= 8) @intCast(tp.target - 6) else blk: {
                    var best: usize = 0;
                    var hp: i64 = -1;
                    for (0..6) |i| {
                        const v = self.detect.getEnemyHp(i);
                        if (v > hp) {
                            hp = v;
                            best = i;
                        }
                    }
                    break :blk best;
                };
                tapEnemyRect(ctx, &self.detect, tgt);
                _ = ctx.sleepMs(500);
                keys.tapCenter(ctx, keys.npRect(slot));
                _ = ctx.sleepMs(300);
            } else {
                ctx.logf("warn", "计划宝具 {d} 未就绪，跳过（不猜）", .{tp.noble_phantasm});
            }
        }
        tapAttack(ctx, &self.detect);
        _ = ctx.sleepMs(2100);
        refreshOrLog(ctx);
        if (tp.cards.len > 0) {
            var it = std.mem.splitScalar(u8, tp.cards, ',');
            var tapped: usize = 0;
            while (it.next()) |tok_raw| {
                const tok = std.mem.trim(u8, tok_raw, " \t");
                if (tok.len == 0) continue;
                const idx = std.fmt.parseInt(i32, tok, 10) catch continue;
                if (idx < 1 or idx > 5) {
                    ctx.logf("warn", "计划卡下标越界: {s}", .{tok});
                    continue;
                }
                keys.tapCenter(ctx, keys.cardRect(@intCast(idx - 1)));
                _ = ctx.sleepMs(300);
                tapped += 1;
                if (tapped == 3) break;
            }
            _ = ctx.sleepMs(2300);
        } else {
            scoreAndTapCards(ctx, &self.detect);
        }
    }
};

fn singleScore(colors: [5]u8, resists: [8]u8, crits: [5]u8, sealed: [5]bool, idx: usize) f64 {
    // 源：-color*resist*(not sealed)*(1+critical) 的 key（越大越优，排序取负后升序即降序）。
    const cw = card.color_weight[colors[idx]];
    const rw = card.resist_weight[resists[idx]];
    return cw * rw * @as(f64, @floatFromInt(@intFromBool(!sealed[idx]))) * (1.0 + @as(f64, @floatFromInt(crits[idx])) / 10.0);
}

// ---- Turn（状态感知评分） ----

pub const Turn = struct {
    detect: detect_mod.Detect,
    rows: []tables.ServantRow = &.{},
    servant_id: [3]i32 = .{ 0, 0, 0 },
    stage: i64 = 0,
    stage_turn: i64 = 0,
    stage_total: i64 = 0,
    enemy_hp: [6]i64 = @splat(0),
    target: usize = 2,
    countdown_s: [3][3]i32 = .{ .{ 0, 0, 0 }, .{ 0, 0, 0 }, .{ 0, 0, 0 } },

    pub fn init(ctx: *context.Context) Turn {
        return .{ .detect = detect_mod.Detect.init(ctx) };
    }

    pub fn deinit(self: *Turn) void {
        if (self.rows.len > 0) self.detect.ctx.deps.allocator.free(self.rows);
        self.detect.deinit();
    }

    fn ensureRows(self: *Turn) void {
        if (self.rows.len > 0) return;
        self.rows = tables.loadServantData(self.detect.ctx.deps.allocator) catch &.{};
    }

    fn rowOf(self: *const Turn, pos: usize) ?*const tables.ServantRow {
        if (self.servant_id[pos] == 0) return null;
        return tables.findServant(self.rows, self.servant_id[pos]);
    }

    pub fn runTurn(self: *Turn, turn_no: i64) void {
        const ctx = self.detect.ctx;
        refreshOrLog(ctx);
        self.ensureRows();
        const stage_new = self.detect.getStage();
        if (stage_new >= 0 and stage_new != self.stage) self.stage_turn = 0;
        if (stage_new >= 0) self.stage = stage_new;
        self.stage_turn = 1 + self.stage_turn;
        if (turn_no == 1) {
            var friend = [_]bool{ false, false, false };
            for (&friend, 0..) |*f, i| f.* = self.detect.isServantFriend(i);
            self.detect.setupServantDead(friend);
            const total = self.detect.getStageTotal();
            if (total >= 0) self.stage_total = total;
            for (&self.servant_id, 0..3) |*sid, i| sid.* = self.detect.getFieldServantId(i, self.rows);
        } else {
            for (0..3) |i| {
                if (self.servant_id[i] != 0 and self.detect.isServantDead(i, self.detect.isServantFriend(i))) {
                    self.servant_id[i] = self.detect.getFieldServantId(i, self.rows);
                    self.countdown_s[i] = .{ 0, 0, 0 };
                }
            }
        }
        ctx.logf("info", "回合 {d} 波次 {d}-{d} 从者 {},{},{}", .{ turn_no, self.stage, self.stage_turn, self.servant_id[0], self.servant_id[1], self.servant_id[2] });
        if (self.stage_turn == 1) {
            const grid = self.detect.setupEnemyGrid();
            self.target = if (grid == 2) 5 else 2;
        }
        self.enemy_hp = self.detect.getEnemyHpAll();
        self.dispatchSkill();
        tapAttack(ctx, &self.detect);
        _ = ctx.sleepMs(2100);
        self.selectCard();
    }

    fn dispatchSkill(self: *Turn) void {
        for (&self.countdown_s) |*row| {
            for (row) |*v| v.* = @max(0, v.* - 1);
        }
        while (!self.detect.ctx.isCancelled()) {
            var acted = false;
            for (0..3) |pos| {
                const row = self.rowOf(pos) orelse continue;
                for (0..3) |skill| {
                    if (self.countdown_s[pos][skill] != 0) continue;
                    const typ = row.skills[skill][0];
                    const par = row.skills[skill][1];
                    if (typ == 0) continue;
                    if (!self.detect.isSkillReady(pos, skill)) continue;
                    const cast_target = self.decideSkillCast(pos, typ, par);
                    if (cast_target) |tgt| {
                        self.castServantSkill(pos, skill, tgt);
                        acted = true;
                    } else {
                        self.countdown_s[pos][skill] = 1;
                    }
                }
            }
            if (!acted) break;
        }
    }

    fn fieldNpList(self: *const Turn) [3]i64 {
        var np = [_]i64{ 100, 100, 100 };
        for (&np, 0..) |*v, i| {
            if (self.servant_id[i] != 0) v.* = self.detect.getFieldServantNp(i);
        }
        return np;
    }

    /// 返回是否施放及目标参数（源 match 分派，target 为传给 castServantSkill 的 target 标量）。
    fn decideSkillCast(self: *Turn, pos: usize, typ: i32, par: i32) ?i32 {
        switch (typ) {
            1 => return @intCast(pos + 1),
            2 => {
                var np = self.fieldNpList();
                switch (par) {
                    0 => {
                        if (np[0] < 100 or np[1] < 100 or np[2] < 100) return 0;
                    },
                    1 => {
                        var tgt: usize = 0;
                        for (np, 0..) |v, i| {
                            if (v < np[tgt]) tgt = i;
                        }
                        if (np[tgt] < 100) return @intCast(tgt + 1);
                    },
                    2 => {
                        np[pos] = 100;
                        if (np[0] < 100 or np[1] < 100 or np[2] < 100) return 0;
                    },
                    3, 4 => {
                        if (self.stage_turn > 1) return 0;
                    },
                    5 => {
                        if (np[pos] < 100) return @intCast(pos + 1);
                    },
                    else => return 0,
                }
                return null;
            },
            3 => {
                var np = [_]i64{ 0, 0, 0 };
                for (&np, 0..) |*v, i| {
                    if (self.servant_id[i] != 0) v.* = self.detect.getFieldServantNp(i);
                }
                switch (par) {
                    0, 3, 4 => {
                        if (np[0] >= 100 or np[1] >= 100 or np[2] >= 100) return 0;
                    },
                    1 => {
                        var tgt: usize = 0;
                        for (np, 0..) |v, i| {
                            if (v > np[tgt]) tgt = i;
                        }
                        if (np[tgt] >= 100) return @intCast(tgt + 1);
                    },
                    2 => {
                        np[pos] = 0;
                        if (np[0] >= 100 or np[1] >= 100 or np[2] >= 100) return 0;
                    },
                    5 => {
                        if (np[pos] >= 100) return @intCast(pos + 1);
                    },
                    else => return 0,
                }
                return null;
            },
            4, 5, 6 => return 0,
            7 => {
                var hp = [_]i64{ 999999, 999999, 999999 };
                for (&hp, 0..) |*v, i| {
                    if (self.servant_id[i] != 0) v.* = self.detect.getFieldServantHp(i);
                }
                switch (par) {
                    0 => {
                        if (hp[0] < 6600 or hp[1] < 6600 or hp[2] < 6600) return 0;
                    },
                    1 => {
                        var tgt: usize = 0;
                        for (hp, 0..) |v, i| {
                            if (v < hp[tgt]) tgt = i;
                        }
                        if (hp[tgt] < 6600) return @intCast(tgt + 1);
                    },
                    2 => {
                        hp[pos] = 999999;
                        if (hp[0] < 6600 or hp[1] < 6600 or hp[2] < 6600) return 0;
                    },
                    3, 4 => return 0,
                    5 => {
                        if (hp[pos] < 6600) return @intCast(pos + 1);
                    },
                    else => return 0,
                }
                return null;
            },
            8 => {
                for (0..6) |i| {
                    const en = self.detect.getEnemyNp(i);
                    if (en[1] > 0 and en[0] == en[1]) return @intCast(pos + 1);
                }
                return null;
            },
            9 => {
                if (self.detect.getFieldServantHp(pos) < 3300) return @intCast(pos + 1);
                for (0..6) |i| {
                    const en = self.detect.getEnemyNp(i);
                    if (en[1] > 0 and en[0] == en[1]) return @intCast(pos + 1);
                }
                return null;
            },
            else => return null,
        }
    }

    fn castServantSkill(self: *Turn, pos: usize, skill: usize, target: i32) void {
        const ctx = self.detect.ctx;
        keys.tapCenter(ctx, keys.servantSkillRect(pos, skill));
        _ = ctx.sleepMs(700);
        refreshOrLog(ctx);
        if (self.detect.isSkillNone()) {
            ctx.logf("warn", "从者{}技能{}不可用(X)", .{ pos + 1, skill + 1 });
            self.countdown_s[pos][skill] = 999;
            keys.tapCenter(ctx, keys.backRect());
            _ = ctx.sleepMs(700);
        } else if (self.detect.isSkillCastFailed()) {
            ctx.logf("warn", "从者{}技能{}施放失败", .{ pos + 1, skill + 1 });
            self.countdown_s[pos][skill] = 1;
            keys.tapCenter(ctx, keys.cancelRect());
        } else if (self.detect.getSkillTargetCount() > 0) {
            const f = self.rowOf(pos).?.skills[skill][1];
            const raw_idx: usize = if (f >= 6 and f <= 8) @intCast(f - 5) else @intCast(@max(0, @min(3, target)));
            const col: usize = if (raw_idx == 0) 0 else raw_idx - 1;
            _ = tapSkillTarget(ctx, &self.detect, col);
            _ = ctx.sleepMs(300);
            keys.tapCenter(ctx, keys.backRect());
            _ = ctx.sleepMs(700);
        } else {
            keys.tapCenter(ctx, keys.backRect());
            _ = ctx.sleepMs(700);
        }
        waitTurnBegin(ctx, &self.detect);
    }

    /// Turn 选卡评分（源 evaluate，见文件头注记的移植范围）。
    fn evaluate(self: *const Turn, picks: []const usize, color8: [8]u8, sealed5: [5]bool, resist8: [8]f64, crit5: [5]f64, group8: [8]u8, np_not_ready: [3]bool) f64 {
        var chain_error = false;
        for (picks) |p| {
            if (p < 5 and sealed5[p]) chain_error = true;
        }
        // colorChain 码：单色 0/1/2、三色齐全 3、其余 -1。
        var seen = [_]bool{ false, false, false };
        var distinct: usize = 0;
        var only_color: u8 = 0;
        for (picks) |p| {
            const c = color8[p];
            if (!seen[c]) {
                seen[c] = true;
                distinct += 1;
                only_color = c;
            }
        }
        const code: i32 = if (distinct == 1) @intCast(only_color) else if (distinct == 3) 3 else -1;
        const fb: u32 = if (code == 3) 7 else (@as(u32, 1) << @intCast(color8[0]));
        const turn_color_w = [_]f64{ 1.0, 0.8, 1.1 };
        var score: f64 = 0;
        for (picks, 0..) |p, i| {
            if (p >= 5) continue;
            const bonus: f64 = (if ((fb & 4) != 0) @as(f64, 0.3) else 0) + (if ((fb & 1) != 0) @as(f64, 0.1) else 0);
            var crit_boost = crit5[p];
            if ((fb & 2) != 0) crit_boost += 0.2;
            const term = (bonus + card.position_weight[i] * turn_color_w[color8[p]]) *
                (1.0 + @min(1.0, crit_boost)) +
                @as(f64, @floatFromInt(@intFromBool(code == 2)));
            score += term * resist8[p] * @as(f64, @floatFromInt(@intFromBool(!sealed5[p])));
        }
        // 组切换项。
        var alive: usize = 0;
        for (self.enemy_hp) |hp| {
            if (hp > 0) alive += 1;
        }
        if (alive > 1 and self.enemy_hp[self.target] < 20000) {
            var switches: usize = 0;
            var prev: ?u8 = null;
            for (picks) |p| {
                if (p >= 5) continue;
                if (prev) |pv| {
                    if (group8[p] != pv) switches += 1;
                }
                prev = group8[p];
            }
            score += 4.0 * @as(f64, @floatFromInt(switches));
        }
        // 同组项。
        var same_group = true;
        for (picks[1..]) |p| {
            if (group8[p] != group8[picks[0]]) same_group = false;
        }
        if (!chain_error and same_group) {
            score += (if (code == -1) @as(f64, 1.8) else 3.0) * resist8[picks[0]];
        }
        // Arts 同色 + NP 未满组加成。
        if (code == 0) {
            var seen_groups = [_]bool{ false, false, false };
            var count: usize = 0;
            for (picks) |p| {
                if (p >= 5) continue;
                const g = group8[p];
                if (g < 3 and np_not_ready[g] and !seen_groups[g]) {
                    seen_groups[g] = true;
                    count += 1;
                }
            }
            score += 2.3 * @as(f64, @floatFromInt(count));
        }
        if (code == 1) score += 3.0;
        return score;
    }

    pub fn selectCard(self: *Turn) void {
        const ctx = self.detect.ctx;
        self.ensureRows();
        const colors5 = self.detect.getCardColor();
        var color8: [8]u8 = @splat(0);
        @memcpy(color8[0..5], &colors5);
        for (0..3) |i| {
            color8[5 + i] = if (self.rowOf(i)) |r| @intCast(@max(0, @min(2, r.np[1]))) else 0;
        }
        const sealed5 = self.detect.isCardSealed();
        const ready = self.detect.isHouguReady();
        var np_not_ready = [_]bool{ false, false, false };
        for (&np_not_ready, 0..) |*v, i| v.* = self.detect.getFieldServantNp(i) < 100;
        const resist_raw = self.detect.getCardResist();
        var resist8: [8]f64 = @splat(0);
        for (&resist8, 0..) |*v, i| v.* = card.resist_weight[resist_raw[i]];
        const crit_raw = self.detect.getCardCriticalRate();
        var crit5: [5]f64 = @splat(0);
        for (&crit5, 0..) |*v, i| v.* = @as(f64, @floatFromInt(crit_raw[i])) / 10.0;
        var group8: [8]u8 = @splat(0);
        @memcpy(group8[0..5], &self.detect.getCardServantSlot(self.servant_id));
        group8[5] = 0;
        group8[6] = 1;
        group8[7] = 2;

        var support: []const usize = &.{};
        var area: []const usize = &.{};
        var targeted: []const usize = &.{};
        var support_buf: [3]usize = undefined;
        var area_buf: [3]usize = undefined;
        var targeted_buf: [3]usize = undefined;
        var support_n: usize = 0;
        var area_n: usize = 0;
        var targeted_n: usize = 0;
        for (0..3) |j| {
            if (!ready[j] or self.servant_id[j] == 0) continue;
            const cat = if (self.rowOf(j)) |r| r.np[0] else -1;
            if (cat == 0) {
                support_buf[support_n] = j;
                support_n += 1;
            } else if (cat == 1) {
                area_buf[area_n] = j;
                area_n += 1;
            } else if (cat == 2) {
                targeted_buf[targeted_n] = j;
                targeted_n += 1;
            }
        }
        var sum_hp: i64 = 0;
        var alive: usize = 0;
        var max_hp: i64 = 0;
        for (self.enemy_hp) |hp| {
            sum_hp += hp;
            if (hp > 0) alive += 1;
            max_hp = @max(max_hp, hp);
        }
        const keep_area = self.stage == self.stage_total or (alive > 1 and sum_hp > 12000);
        if (!keep_area) area_n = 0;
        const keep_targeted = self.stage == self.stage_total or max_hp > 23000 + 8000 * @as(i64, @intCast(area_n));
        if (!keep_targeted) targeted_n = 0;
        support = support_buf[0..support_n];
        area = area_buf[0..area_n];
        targeted = targeted_buf[0..targeted_n];

        var hougu_picks: [3]usize = undefined;
        var hougu_len: usize = 0;
        for (support) |j| {
            hougu_picks[hougu_len] = j + 5;
            hougu_len += 1;
        }
        for (area) |j| {
            hougu_picks[hougu_len] = j + 5;
            hougu_len += 1;
        }
        for (targeted) |j| {
            hougu_picks[hougu_len] = j + 5;
            hougu_len += 1;
        }

        if (self.stage_turn == 1 or targeted.len > 0 or self.enemy_hp[self.target] == 0) {
            var tgt: usize = 0;
            for (self.enemy_hp, 0..) |hp, i| {
                if (hp > self.enemy_hp[tgt]) tgt = i;
            }
            self.target = tgt;
            tapEnemyRect(ctx, &self.detect, self.target);
            _ = ctx.sleepMs(500);
        }
        for (&self.enemy_hp) |*hp| hp.* = @max(0, hp.* - 18000 * @as(i64, @intCast(area.len)));
        if (anyAlive(self.enemy_hp) and self.enemy_hp[self.target] == 0) self.target = lastAlive(self.enemy_hp);
        for (targeted) |_| {
            self.enemy_hp[self.target] = @max(0, self.enemy_hp[self.target] - 48000);
            if (anyAlive(self.enemy_hp) and self.enemy_hp[self.target] == 0) self.target = lastAlive(self.enemy_hp);
        }

        // 枚举剩余卡排列取 evaluate 最大组合。
        const need: usize = 3 - hougu_len;
        var best_picks: [3]usize = .{ 0, 1, 2 };
        var best_score: f64 = -std.math.inf(f64);
        var iter = Permutations{ .need = need };
        while (iter.next()) |perm| {
            var all: [3]usize = undefined;
            @memcpy(all[0..hougu_len], hougu_picks[0..hougu_len]);
            @memcpy(all[hougu_len..3], perm[0..need]);
            const s = self.evaluate(all[0..3], color8, sealed5, resist8, crit5, group8, np_not_ready);
            if (s > best_score) {
                best_score = s;
                best_picks = perm;
            }
        }
        var seq_buf: [8]u8 = undefined;
        var seq_len: usize = 0;
        for (hougu_picks[0..hougu_len]) |p| {
            seq_buf[seq_len] = '1' + @as(u8, @intCast(p - 5)) + 5; // '6'..'8'
            seq_len += 1;
        }
        for (best_picks[0..need]) |idx| {
            seq_buf[seq_len] = '1' + @as(u8, @intCast(idx));
            seq_len += 1;
        }
        for (0..5) |idx| {
            var used = false;
            for (best_picks[0..need]) |b| {
                if (b == idx) used = true;
            }
            if (!used) {
                seq_buf[seq_len] = '1' + @as(u8, @intCast(idx));
                seq_len += 1;
            }
        }
        performSeq(ctx, seq_buf[0..seq_len], &.{ 300, 300, 2300, 1300, 6000 });
    }
};

fn anyAlive(hp: [6]i64) bool {
    for (hp) |v| {
        if (v > 0) return true;
    }
    return false;
}
fn lastAlive(hp: [6]i64) usize {
    var i: usize = 6;
    while (i > 0) {
        i -= 1;
        if (hp[i] > 0) return i;
    }
    return 0;
}

/// 5 选 need 的有序排列迭代器（里程表步进 + 合法性过滤，need<=3）。
const Permutations = struct {
    need: usize,
    cur: [3]usize = .{ 0, 0, 0 },
    started: bool = false,
    done: bool = false,

    fn next(self: *Permutations) ?[3]usize {
        if (self.done) return null;
        if (!self.started) {
            self.started = true;
            if (self.need == 0 or validPerm(self.cur, self.need)) {
                if (self.need == 0) self.done = true;
                return self.cur;
            }
            // need>0 且 (0,0,0) 不合法时从步进入手。
        }
        while (!self.done) {
            if (!advance(self)) return null;
            if (validPerm(self.cur, self.need)) return self.cur;
        }
        return null;
    }

    fn advance(self: *Permutations) bool {
        var pos: usize = self.need;
        while (pos > 0) {
            pos -= 1;
            self.cur[pos] += 1;
            if (self.cur[pos] < 5) return true;
            self.cur[pos] = 0;
        }
        self.done = true;
        return false;
    }

    fn validPerm(cur: [3]usize, need: usize) bool {
        for (cur[0..need], 0..) |v, i| {
            if (v >= 5) return false;
            for (cur[i + 1 .. need]) |w| {
                if (w == v) return false;
            }
        }
        return true;
    }
};

// ---- 测试 ----

test "parseClassicConfig 解析三节表" {
    const alloc = std.testing.allocator;
    const json = "{\"skillInfo\":[[[2,1,0,5],[0,0,0,7],[0,0,0,7]],[[0,0,0,7],[3,2,1,4],[0,0,0,7]]],\"houguInfo\":[[2,1],[1,7]]}";
    const cfg = parseClassicConfig(alloc, json);
    try std.testing.expectEqual(@as(i32, 2), cfg.skill_info[0][0].stage);
    try std.testing.expectEqual(@as(i32, 5), cfg.skill_info[0][0].prio);
    try std.testing.expectEqual(@as(i32, 3), cfg.skill_info[1][1].stage);
    try std.testing.expectEqual(@as(i32, 1), cfg.skill_info[1][1].target);
    try std.testing.expectEqual(@as(i32, 2), cfg.hougu_info[0].stage);
    try std.testing.expectEqual(@as(i32, 7), cfg.hougu_info[5].prio); // 缺行保持默认
    try std.testing.expectEqual(@as(i32, -1), cfg.friend_skill[0][0]);
}

test "Permutations 枚举 5P3=60 且不重复" {
    var it = Permutations{ .need = 3 };
    var seen: [125]bool = @splat(false);
    var count: usize = 0;
    while (it.next()) |p| {
        count += 1;
        const key = (p[0] * 5 + p[1]) * 5 + p[2];
        try std.testing.expect(!seen[key]);
        seen[key] = true;
    }
    try std.testing.expectEqual(@as(usize, 60), count);
}

// ---- ClassicTurn.selectCard 宝具分支测试（合成帧 + 假设备） ----

const FakeDevice = struct {
    alloc: std.mem.Allocator,
    frame_pix: []const u8,
    taps: std.ArrayList([2]i32) = .empty,

    fn asDevice(self: *FakeDevice) device.Device {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: device.VTable = .{
        .screenshot = shotFn,
        .tap = tapFn,
        .swipe = noopSwipe,
        .key = noopKey,
        .text = noopText,
        .launch_app = noopApp,
        .stop_app = noopApp,
    };

    fn shotFn(ptr: *anyopaque, alloc: std.mem.Allocator) device.CallError!vision.RgbaImage {
        const self: *FakeDevice = @ptrCast(@alignCast(ptr));
        return .{
            .width = vision.standard_width,
            .height = vision.standard_height,
            .pix = try alloc.dupe(u8, self.frame_pix),
        };
    }

    fn tapFn(ptr: *anyopaque, x: f64, y: f64) device.CallError!void {
        const self: *FakeDevice = @ptrCast(@alignCast(ptr));
        try self.taps.append(self.alloc, .{
            @intFromFloat(x * @as(f64, @floatFromInt(vision.standard_width))),
            @intFromFloat(y * @as(f64, @floatFromInt(vision.standard_height))),
        });
    }

    fn noopSwipe(_: *anyopaque, _: f64, _: f64, _: f64, _: f64, _: i32) device.CallError!void {}
    fn noopKey(_: *anyopaque, _: i32) device.CallError!void {}
    fn noopText(_: *anyopaque, _: []const u8) device.CallError!void {}
    fn noopApp(_: *anyopaque, _: []const u8) device.CallError!void {}
};

test "ClassicTurn 宝具就绪时先点一号宝具" {
    const alloc = std.testing.allocator;
    var store = @import("../templates.zig").TemplateStore.init(alloc, std.testing.io, "../fgo-go/assets/templates");
    defer store.deinit();
    store.region = "cn";

    // 噪声底帧 + 一号位宝具充能条刷白。
    const pix = try alloc.alloc(u8, 1280 * 720 * 4);
    defer alloc.free(pix);
    var yy: u32 = 0;
    while (yy < 720) : (yy += 1) {
        var xx: u32 = 0;
        while (xx < 1280) : (xx += 1) {
            const i = (@as(usize, yy) * 1280 + xx) * 4;
            const h1: u32 = (xx *% 374761393 +% yy *% 668265263) ^ ((xx *% 2246822519) ^ (yy *% 3266489917));
            pix[i] = @intCast((h1 >> 13) & 0xff);
            pix[i + 1] = @intCast((h1 >> 5) & 0xff);
            pix[i + 2] = @intCast(h1 & 0xff);
            pix[i + 3] = 255;
        }
    }
    var y2: i32 = 679;
    while (y2 < 684) : (y2 += 1) {
        var x2: i32 = 144;
        while (x2 < 156) : (x2 += 1) {
            const i = (@as(usize, @intCast(y2)) * 1280 + @as(usize, @intCast(x2))) * 4;
            pix[i] = 255;
            pix[i + 1] = 255;
            pix[i + 2] = 255;
        }
    }

    var fake = FakeDevice{ .alloc = alloc, .frame_pix = pix };
    defer fake.taps.deinit(alloc);
    var token: context.CancelToken = .{};
    token.cancel(); // 跳过全部延时睡眠，测试只验点击序列。
    var ctx = context.Context.init(.{
        .allocator = alloc,
        .io = std.testing.io,
        .device = fake.asDevice(),
        .templates = &store,
        .token = &token,
    });
    defer ctx.deinit();
    ctx.frame_img = .{ .width = 1280, .height = 720, .pix = try alloc.dupe(u8, pix) };

    var turn = ClassicTurn.init(&ctx, .{});
    defer turn.deinit();
    turn.stage = 1;
    turn.stage_turn = 1;
    turn.stage_total = 3;
    turn.selectCard();

    try std.testing.expect(fake.taps.items.len >= 2);
    // 敌方目标 HP 矩形中心（stageTurn==1；归一化往返容忍 1px）。
    try std.testing.expect(@abs(fake.taps.items[0][0] - 161) <= 1 and @abs(fake.taps.items[0][1] - 52) <= 1);
    var saw_np = false;
    for (fake.taps.items) |t| {
        if (t[0] == 431 and t[1] == 203) saw_np = true; // '6' 一号宝具位
    }
    try std.testing.expect(saw_np);
}

test "PlanTurn 按计划点卡（1,3,5）并跳过技能" {
    const alloc = std.testing.allocator;
    var store = @import("../templates.zig").TemplateStore.init(alloc, std.testing.io, "../fgo-go/assets/templates");
    defer store.deinit();
    store.region = "cn";

    const pix = try alloc.alloc(u8, 1280 * 720 * 4);
    defer alloc.free(pix);
    @memset(pix, 120);

    var fake = FakeDevice{ .alloc = alloc, .frame_pix = pix };
    defer fake.taps.deinit(alloc);
    var token: context.CancelToken = .{};
    token.cancel();
    var ctx = context.Context.init(.{
        .allocator = alloc,
        .io = std.testing.io,
        .device = fake.asDevice(),
        .templates = &store,
        .token = &token,
    });
    defer ctx.deinit();

    var plan = try plan_mod.parsePlanJson(alloc, "{\"turns\":[{\"cards\":\"1,3,5\"}]}");
    defer plan.deinit(alloc);
    var pt = PlanTurn.init(&ctx, &plan);
    defer pt.deinit();
    pt.runTurn(1);

    // 点击序列：攻击按钮 + 三张计划卡（1/3/5）中心。
    try std.testing.expectEqual(@as(usize, 4), fake.taps.items.len);
    try std.testing.expect(@abs(fake.taps.items[0][0] - 1231) <= 1 and @abs(fake.taps.items[0][1] - 687) <= 1);
    const want_x = [_]i32{ 150, 664, 1178 };
    for (want_x, 0..) |wx, i| {
        try std.testing.expect(@abs(fake.taps.items[i + 1][0] - wx) <= 1);
        try std.testing.expect(@abs(fake.taps.items[i + 1][1] - 506) <= 1);
    }
}
