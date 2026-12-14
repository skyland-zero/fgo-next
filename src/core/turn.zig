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
const support_mod = @import("support.zig");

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

/// 只点击实际选中的牌/宝具（最多 3 张），不点废卡、不尾部死睡（交由 battle 轮询接管）。
fn tapSelectedOnly(ctx: *context.Context, seq: []const u8, profile: card.BattleProfile) void {
    const pick_delay: u64 = if (profile == .fast) 110 else 180;
    const tail_delay: u64 = if (profile == .fast) 40 else 90;
    for (seq, 0..) |c, i| {
        keys.tapCenter(ctx, charRect(c));
        if (i + 1 < seq.len) {
            _ = ctx.sleepMs(pick_delay);
        } else if (tail_delay > 0) {
            _ = ctx.sleepMs(tail_delay);
        }
    }
}

/// 技能点击/选目标后连点右上角加速动画（对齐 MaaFgo 战斗_技能末步加速 / 达芬奇 skip_after_confirmed_skill）。
fn accelerateSkillAnim(ctx: *context.Context, profile: card.BattleProfile) void {
    const gap: u64 = if (profile == .fast) 35 else 60;
    keys.tapCenter(ctx, keys.backRect());
    _ = ctx.sleepMs(gap);
    keys.tapCenter(ctx, keys.backRect());
}

/// 等待攻击按钮回到视野，并处理可能与主界面同帧出现的「技能使用」确认弹窗。
fn waitTurnBeginFast(ctx: *context.Context, detect: *detect_mod.Detect, profile: card.BattleProfile) void {
    const poll: u64 = if (profile == .fast) 70 else 110;
    const settle: u64 = if (profile == .fast) 30 else 100;
    _ = ctx.sleepMs(if (profile == .fast) 120 else 220);
    var ticks: usize = 0;
    while (!ctx.isCancelled()) : (ticks += 1) {
        _ = ctx.refresh() catch {
            _ = ctx.sleepMs(poll);
            continue;
        };
        const dlg = detect.checkSkillConfirmDialog();
        if (dlg.state == .confirm) {
            if (dlg.confirm_pt) |pt| {
                const n = vision.toNormalized(pt.x, pt.y);
                ctx.tap(n.x, n.y) catch {};
                _ = ctx.sleepMs(100);
                accelerateSkillAnim(ctx, profile);
                continue;
            }
        } else if (dlg.state == .already_used) {
            if (dlg.close_pt) |pt| {
                const n = vision.toNormalized(pt.x, pt.y);
                ctx.tap(n.x, n.y) catch {};
                _ = ctx.sleepMs(100);
                continue;
            }
        }
        if (detect.isTurnBegin()) break;
        if (ticks > 0 and ticks % 3 == 0) {
            keys.tapCenter(ctx, keys.backRect());
        }
        _ = ctx.sleepMs(poll);
    }
    if (settle > 0) _ = ctx.sleepMs(settle);
}

/// 点完 Attack 后动态等待指令卡入场，不再硬等 2100ms。
fn waitCommandCards(ctx: *context.Context, detect: *detect_mod.Detect, profile: card.BattleProfile) void {
    _ = ctx.sleepMs(if (profile == .fast) 550 else 950);
    const poll: u64 = if (profile == .fast) 70 else 110;
    var tries: usize = 0;
    while (tries < 20 and !ctx.isCancelled()) : (tries += 1) {
        refreshOrLog(ctx);
        if (detect.areCommandCardsVisible()) break;
        _ = ctx.sleepMs(poll);
    }
    _ = ctx.sleepMs(if (profile == .fast) 30 else 100);
}

/// 等待回到回合开始界面（兼容保留），内部走加速等待。
fn waitTurnBegin(ctx: *context.Context, detect: *detect_mod.Detect) void {
    waitTurnBeginFast(ctx, detect, .safe);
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
    profile: card.BattleProfile = .fast,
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
                    self.detect.updateServantWatch(i, self.friend[i]);
                }
            }
        }
        ctx.logf("info", "回合 {d} 波次 {d}-{d} 槽位 {},{},{}", .{ turn_no, self.stage, self.stage_turn, self.servant[0], self.servant[1], self.servant[2] });
        if (self.stage_turn == 1) _ = self.detect.setupEnemyGrid();
        self.dispatchSkill();
        tapAttack(ctx, &self.detect);
        waitCommandCards(ctx, &self.detect, self.profile);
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
            accelerateSkillAnim(ctx, self.profile);
            waitTurnBeginFast(ctx, &self.detect, self.profile);
        }
    }

    fn castServantSkill(self: *ClassicTurn, pos: usize, skill: usize) void {
        const ctx = self.detect.ctx;
        keys.tapCenter(ctx, keys.servantSkillRect(pos, skill));
        _ = ctx.sleepMs(if (self.profile == .fast) 140 else 300);
        refreshOrLog(ctx);
        const dlg = self.detect.checkSkillConfirmDialog();
        if (dlg.state == .confirm) {
            if (dlg.confirm_pt) |pt| {
                const n = vision.toNormalized(pt.x, pt.y);
                ctx.tap(n.x, n.y) catch {};
                _ = ctx.sleepMs(if (self.profile == .fast) 120 else 200);
                refreshOrLog(ctx);
            }
        } else if (dlg.state == .already_used) {
            if (dlg.close_pt) |pt| {
                const n = vision.toNormalized(pt.x, pt.y);
                ctx.tap(n.x, n.y) catch {};
            }
            self.countdown_s[pos][skill] = 1;
            return;
        }
        if (self.detect.isSkillNone()) {
            ctx.logf("warn", "从者{}技能{}不可用(X)", .{ pos + 1, skill + 1 });
            self.countdown_s[pos][skill] = 999;
        } else if (self.detect.isSkillCastFailed()) {
            self.countdown_s[pos][skill] = 1;
            keys.tapCenter(ctx, keys.cancelRect());
        } else if (self.detect.getSkillTargetCount() > 0) {
            const tgt: usize = @intCast(@max(0, @min(3, self.getSkillInfo(pos, skill, 2))));
            _ = tapSkillTarget(ctx, &self.detect, tgt);
            _ = ctx.sleepMs(if (self.profile == .fast) 80 else 150);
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
            _ = ctx.sleepMs(if (self.profile == .fast) 160 else 280);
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
                if (seq_len >= 3) break;
                seq_buf[seq_len] = '1' + @as(u8, @intCast(idx));
                seq_len += 1;
            }
        } else {
            scoreAndTapCards(ctx, &self.detect, self.profile);
            return;
        }
        tapSelectedOnly(ctx, seq_buf[0..@min(3, seq_len)], self.profile);
    }
};

/// 评分选卡（Classic 无宝具分支与 Plan 回落共用）：读卡色/相性/暴击/封印/分组，
/// 60 排列打分后按序点卡牌矩形中心。
fn scoreAndTapCards(ctx: *context.Context, detect: *detect_mod.Detect, profile: card.BattleProfile) void {
    const colors = detect.getCardColor();
    const resists = detect.getCardResist();
    const crits = detect.getCardCriticalRate();
    const sealed = detect.isCardSealed();
    const groups = detect.getCardGroup();
    var inputs: [5]card.CardScoreInput = undefined;
    for (&inputs, 0..) |*inp, i| {
        inp.* = .{
            .color = @fromBackingInt(@intCast(colors[i])),
            .resist = @fromBackingInt(@intCast(resists[i])),
            .crit_stars = crits[i],
            .sealed = sealed[i],
            .group = groups[i],
        };
    }
    const combo = card.chooseCards(inputs);
    ctx.logf("info", "选卡 {d}{d}{d}", .{ combo[0] + 1, combo[1] + 1, combo[2] + 1 });
    const pick_delay: u64 = if (profile == .fast) 110 else 180;
    for (combo, 0..) |idx, i| {
        keys.tapCenter(ctx, keys.cardRect(idx));
        if (i + 1 < combo.len) _ = ctx.sleepMs(pick_delay);
    }
    _ = ctx.sleepMs(if (profile == .fast) 40 else 90);
}

// ---- PlanTurn（显式技能/宝具/选卡序列，手动顺序扩展） ----

pub const PlanTurn = struct {
    detect: detect_mod.Detect,
    plan: *const plan_mod.Plan,
    profile: card.BattleProfile = .fast,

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
        _ = ctx.sleepMs(if (self.profile == .fast) 260 else 420);
        refreshOrLog(ctx);
        const dlg = self.detect.checkSkillConfirmDialog();
        if (dlg.state == .confirm) {
            if (dlg.confirm_pt) |pt| {
                const n = vision.toNormalized(pt.x, pt.y);
                ctx.tap(n.x, n.y) catch {};
                _ = ctx.sleepMs(220);
                refreshOrLog(ctx);
            }
        } else if (dlg.state == .already_used) {
            if (dlg.close_pt) |pt| {
                const n = vision.toNormalized(pt.x, pt.y);
                ctx.tap(n.x, n.y) catch {};
            }
            return;
        }
        if (self.detect.isSkillNone()) {
            ctx.logf("warn", "计划：从者{}技能{}不可用(X)", .{ pos + 1, skill + 1 });
            accelerateSkillAnim(ctx, self.profile);
            return;
        }
        if (self.detect.isSkillCastFailed()) {
            ctx.logf("warn", "计划：从者{}技能{}施放失败", .{ pos + 1, skill + 1 });
            keys.tapCenter(ctx, keys.cancelRect());
            _ = ctx.sleepMs(300);
            return;
        }
        if (self.detect.getSkillTargetCount() > 0) {
            tapSkillTargetFor(ctx, &self.detect, target, pos);
            _ = ctx.sleepMs(160);
        }
        accelerateSkillAnim(ctx, self.profile);
        waitTurnBeginFast(ctx, &self.detect, self.profile);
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
            accelerateSkillAnim(ctx, self.profile);
            waitTurnBeginFast(ctx, &self.detect, self.profile);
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
        _ = ctx.sleepMs(240);
        keys.tapCenter(ctx, keys.masterSkillRect(3));
        _ = ctx.sleepMs(240);
        keys.tapCenter(ctx, keys.orderSlotRect(@intCast(from - 1)));
        _ = ctx.sleepMs(200);
        keys.tapCenter(ctx, keys.orderSlotRect(@intCast(to - 1)));
        _ = ctx.sleepMs(200);
        keys.tapCenter(ctx, keys.orderConfirmRect());
        _ = ctx.sleepMs(1800);
        accelerateSkillAnim(ctx, self.profile);
        waitTurnBeginFast(ctx, &self.detect, self.profile);
    }

    pub fn runTurn(self: *PlanTurn, turn_no: i64) void {
        const ctx = self.detect.ctx;
        refreshOrLog(ctx);
        const tp = self.plan.turnFor(turn_no) orelse {
            ctx.logf("info", "回合 {d} 无计划，回落评分打法", .{turn_no});
            tapAttack(ctx, &self.detect);
            waitCommandCards(ctx, &self.detect, self.profile);
            scoreAndTapCards(ctx, &self.detect, self.profile);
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
                _ = ctx.sleepMs(if (self.profile == .fast) 70 else 160);
                keys.tapCenter(ctx, keys.npRect(slot));
                _ = ctx.sleepMs(if (self.profile == .fast) 100 else 180);
            } else {
                ctx.logf("warn", "计划宝具 {d} 未就绪，跳过（不猜）", .{tp.noble_phantasm});
            }
        }
        tapAttack(ctx, &self.detect);
        waitCommandCards(ctx, &self.detect, self.profile);
        refreshOrLog(ctx);
        if (tp.cards.len > 0) {
            var it = std.mem.splitScalar(u8, tp.cards, ',');
            var tapped: usize = 0;
            const pick_delay: u64 = if (self.profile == .fast) 110 else 180;
            while (it.next()) |tok_raw| {
                const tok = std.mem.trim(u8, tok_raw, " \t");
                if (tok.len == 0) continue;
                const idx = std.fmt.parseInt(i32, tok, 10) catch continue;
                if (idx < 1 or idx > 5) {
                    ctx.logf("warn", "计划卡下标越界: {s}", .{tok});
                    continue;
                }
                keys.tapCenter(ctx, keys.cardRect(@intCast(idx - 1)));
                tapped += 1;
                if (tapped == 3) break;
                _ = ctx.sleepMs(pick_delay);
            }
            _ = ctx.sleepMs(if (self.profile == .fast) 40 else 90);
        } else {
            scoreAndTapCards(ctx, &self.detect, self.profile);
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
    profile: card.BattleProfile = .fast,
    rows: []tables.ServantRow = &.{},
    meta_rows: []tables.ServantMetaRow = &.{},
    servant_id: [3]i32 = .{ 0, 0, 0 },
    servant_class: [3]i32 = .{ -1, -1, -1 },
    enemy_class: [6]i32 = @splat(-1),
    stage: i64 = 0,
    stage_turn: i64 = 0,
    stage_total: i64 = 0,
    enemy_hp: [6]i64 = @splat(0),
    target: usize = 2,
    countdown_s: [3][3]i32 = .{ .{ 0, 0, 0 }, .{ 0, 0, 0 }, .{ 0, 0, 0 } },
    main_carry: usize = 0,
    speed_checked: bool = false,

    const TurnState = struct {
        np: [3]i64 = .{ 0, 0, 0 },
        hp: [3]i64 = .{ 999999, 999999, 999999 },
        hp_scanned: bool = false,
        enemy_hp_max: i64 = 0,
        enemy_hp_sum: i64 = 0,
        enemy_alive: usize = 0,
        hp_readable: bool = false,
        enemy_np_full: bool = false,
        enemy_np_scanned: bool = false,
        waves_left: i64 = 0,
        is_final_wave: bool = false,
    };

    const SkillDecision = struct {
        target_slot: usize = 0,
        prio: i32 = 999,
        untargeted_known: bool = false,
    };

    const EvalContext = struct {
        multi_kill: bool = false,
        prefers_np_recharge: bool = false,
        first_buster: bool = false,
        servant_atk: [3]i32 = .{ 10000, 10000, 10000 },
    };

    pub fn init(ctx: *context.Context) Turn {
        return .{ .detect = detect_mod.Detect.init(ctx) };
    }

    pub fn deinit(self: *Turn) void {
        if (self.rows.len > 0) self.detect.ctx.deps.allocator.free(self.rows);
        if (self.meta_rows.len > 0) self.detect.ctx.deps.allocator.free(self.meta_rows);
        self.detect.deinit();
    }

    fn ensureRows(self: *Turn) void {
        if (self.rows.len == 0) {
            self.rows = tables.loadServantData(self.detect.ctx.deps.allocator) catch &.{};
        }
        if (self.meta_rows.len == 0) {
            self.meta_rows = tables.loadServantMeta(self.detect.ctx.deps.allocator) catch &.{};
        }
    }

    fn rowOf(self: *const Turn, pos: usize) ?*const tables.ServantRow {
        if (self.servant_id[pos] == 0) return null;
        return tables.findServant(self.rows, self.servant_id[pos]);
    }

    fn metaOf(self: *const Turn, pos: usize) ?*const tables.ServantMetaRow {
        if (self.servant_id[pos] == 0) return null;
        return tables.findServantMeta(self.meta_rows, self.servant_id[pos]);
    }

    fn npTypeOf(self: *const Turn, pos: usize) u8 {
        if (self.metaOf(pos)) |m| return m.np_type;
        if (self.rowOf(pos)) |r| return @intCast(std.math.clamp(r.np[0], 0, 2));
        return 1;
    }

    fn atkOf(self: *const Turn, pos: usize) i32 {
        if (self.metaOf(pos)) |m| return m.atk;
        return 10000;
    }

    fn slotActive(self: *const Turn, pos: usize) bool {
        return self.servant_id[pos] != 0 or self.servant_class[pos] >= 0;
    }

    pub fn runTurn(self: *Turn, turn_no: i64) void {
        const ctx = self.detect.ctx;
        refreshOrLog(ctx);
        self.ensureRows();
        // 回合开始的职阶图标有入场动画；立刻识别会拿到动画帧（实测 6-0 从 0.15 恶化到 0.79）。
        // 先等动画落定再抓一帧，身份识别失败时 resolveServantId 还会重试。
        if (turn_no == 1) {
            _ = ctx.sleepMs(if (self.profile == .fast) 320 else 500);
            refreshOrLog(ctx);
        } else {
            // 回合切换时 Attack 先于底部状态栏淡入：稍候一帧再检测阵亡与血量，避免瞬态闪光误判换人。
            _ = ctx.sleepMs(if (self.profile == .fast) 90 else 150);
            refreshOrLog(ctx);
        }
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
            for (0..3) |i| self.resolveServantSlot(i);
        } else {
            for (0..3) |i| {
                const friend_now = self.detect.isServantFriend(i);
                if (self.slotActive(i) and self.detect.isServantDead(i, friend_now)) {
                    _ = ctx.sleepMs(220);
                    refreshOrLog(ctx);
                    const friend_chk = self.detect.isServantFriend(i);
                    if (self.detect.isServantDead(i, friend_chk)) {
                        self.resolveServantSlot(i);
                        self.countdown_s[i] = .{ 0, 0, 0 };
                        self.detect.updateServantWatch(i, friend_chk);
                    }
                }
            }
        }
        if (self.stage_turn == 1) {
            const grid = self.detect.setupEnemyGrid();
            self.target = if (grid == 2) 5 else 2;
            self.enemy_class = @splat(-1);
            const max_slots: usize = if (grid == 2) 6 else 3;
            for (0..max_slots) |i| {
                self.enemy_class[i] = self.detect.getEnemyClass(i) orelse -1;
            }
        }
        if (turn_no == 1) {
            var friend_b = [_]bool{ false, false, false };
            for (&friend_b, 0..) |*f, i| f.* = self.detect.isServantFriend(i);
            support_mod.updateFromBattle(ctx, self.rows, self.meta_rows, self.servant_id, self.servant_class, friend_b, self.enemy_class[0]);
        }
        self.enemy_hp = self.detect.getEnemyHpAll();
        var st = self.captureTurnState();
        self.updateTeamPlan(&st);
        ctx.logf(
            "info",
            "回合 {d} 波次 {d}/{d}(T{d}) [{s}] 从者 {},{},{} 主C=位{d} 敌HP={d}",
            .{ turn_no, self.stage, self.stage_total, self.stage_turn, @tagName(self.profile), self.servant_id[0], self.servant_id[1], self.servant_id[2], self.main_carry + 1, st.enemy_hp_sum },
        );
        self.dispatchSkill(&st);
        tapAttack(ctx, &self.detect);
        waitCommandCards(ctx, &self.detect, self.profile);
        self.selectCard();
    }

    fn resolveServantSlot(self: *Turn, pos: usize) void {
        const ctx = self.detect.ctx;
        var tries: usize = 0;
        var cls: i32 = -1;
        while (tries < 4 and !ctx.isCancelled()) : (tries += 1) {
            if (self.detect.getFieldServantClassRank(pos)) |c| cls = c;
            const id = self.detect.getFieldServantId(pos, self.rows);
            if (id != 0) {
                self.servant_id[pos] = id;
                self.servant_class[pos] = if (cls >= 0) cls else if (self.rowOf(pos)) |r| r.class else -1;
                return;
            }
            _ = ctx.sleepMs(if (self.profile == .fast) 110 else 180);
            refreshOrLog(ctx);
        }
        self.servant_id[pos] = 0;
        self.servant_class[pos] = cls;
    }

    fn captureTurnState(self: *const Turn) TurnState {
        var st = TurnState{};
        for (0..3) |i| {
            if (self.slotActive(i)) {
                st.np[i] = self.detect.getFieldServantNp(i);
            }
        }
        for (self.enemy_hp) |hp| {
            st.enemy_hp_sum += hp;
            if (hp > 0) st.enemy_alive += 1;
            st.enemy_hp_max = @max(st.enemy_hp_max, hp);
        }
        st.hp_readable = st.enemy_hp_sum > 0;
        if (!st.hp_readable) {
            var alive_cls: usize = 0;
            for (self.enemy_class) |c| {
                if (c >= 0) alive_cls += 1;
            }
            if (alive_cls > 0) st.enemy_alive = alive_cls;
        }
        st.is_final_wave = self.stage_total > 0 and self.stage >= self.stage_total;
        st.waves_left = if (self.stage_total > 0) @max(0, self.stage_total - self.stage) else 1;
        return st;
    }

    fn ensureServantHp(self: *const Turn, st: *TurnState) void {
        if (st.hp_scanned) return;
        st.hp_scanned = true;
        for (0..3) |i| {
            if (self.slotActive(i)) st.hp[i] = self.detect.getFieldServantHp(i);
        }
    }

    fn ensureEnemyNpFull(self: *Turn, st: *TurnState) void {
        if (st.enemy_np_scanned) return;
        st.enemy_np_scanned = true;
        const max_slots: usize = if (self.detect.enemy_grid == 2) 6 else 3;
        for (0..max_slots) |i| {
            const en = self.detect.getEnemyNp(i);
            if (en[1] > 0 and en[0] == en[1]) {
                st.enemy_np_full = true;
                return;
            }
        }
    }

    fn bestAdvantageForServant(self: *const Turn, pos: usize, st: *const TurnState) f64 {
        const atk_cls = self.servant_class[pos];
        if (atk_cls < 0) return 1.0;
        var sum_adv: f64 = 0;
        var count: usize = 0;
        var max_hp: i64 = -1;
        var boss_adv: f64 = 1.0;
        const max_slots: usize = if (self.detect.enemy_grid == 2) 6 else 3;
        for (0..max_slots) |e| {
            if (st.hp_readable and self.enemy_hp[e] <= 0) continue;
            const ec = self.enemy_class[e];
            if (ec < 0) continue;
            const adv = detect_mod.Detect.classAdvantage(atk_cls, ec);
            sum_adv += adv;
            count += 1;
            if (self.enemy_hp[e] > max_hp) {
                max_hp = self.enemy_hp[e];
                boss_adv = adv;
            }
        }
        if (count == 0) return 1.0;
        if (self.npTypeOf(pos) == 0) return boss_adv;
        return sum_adv / @as(f64, @floatFromInt(count));
    }

    /// 结合从者 ATK、职阶克制、宝具定位与当前 NP 就绪度计算本波主 C。
    fn updateTeamPlan(self: *Turn, st: *const TurnState) void {
        var best_pos: usize = 0;
        var best_score: f64 = -1000.0;
        for (0..3) |i| {
            if (!self.slotActive(i)) continue;
            const atk_f = @as(f64, @floatFromInt(@max(1000, self.atkOf(i)))) / 10000.0;
            const adv = self.bestAdvantageForServant(i, st);
            const np_t = self.npTypeOf(i);
            const is_meta_sup = self.servant_id[i] != 0 and support_mod.isMetaSupportId(self.servant_id[i], self.rows, self.meta_rows);
            const role_fit: f64 = if (is_meta_sup) @as(f64, 0.45) else switch (np_t) {
                2 => 0.35,
                0 => if (st.enemy_alive <= 1 or (st.enemy_hp_max >= 55000 and st.is_final_wave)) 1.35 else 0.95,
                else => if (st.enemy_alive >= 2) 1.35 else 1.05,
            };
            const np_ready_bonus: f64 = if (st.np[i] >= 100) 0.65 else if (st.np[i] >= 50) 0.25 else 0.0;
            const np_s: f64 = if (self.metaOf(i)) |m| @as(f64, @floatFromInt(m.np_score)) / 40.0 else 0.0;
            const score = atk_f * adv * role_fit + np_ready_bonus + np_s;
            if (score > best_score) {
                best_score = score;
                best_pos = i;
            }
        }
        self.main_carry = best_pos;
    }

    fn dispatchSkill(self: *Turn, st: *TurnState) void {
        for (&self.countdown_s) |*row| {
            for (row) |*v| v.* = @max(0, v.* - 1);
        }
        while (!self.detect.ctx.isCancelled()) {
            var best_pos: usize = 0;
            var best_skill: usize = 0;
            var best_dec: ?SkillDecision = null;
            for (0..3) |pos| {
                if (!self.slotActive(pos)) continue;
                for (0..3) |skill| {
                    if (self.countdown_s[pos][skill] != 0) continue;
                    if (!self.detect.isSkillReady(pos, skill)) continue;
                    const dec = self.decideSkillCastSmart(pos, skill, st) orelse continue;
                    if (best_dec == null or dec.prio < best_dec.?.prio) {
                        best_dec = dec;
                        best_pos = pos;
                        best_skill = skill;
                    }
                }
            }
            const chosen = best_dec orelse break;
            self.castServantSkillFast(best_pos, best_skill, chosen.target_slot, chosen.untargeted_known);
            // 仅刷新 NP/HP（敌方血量与波次未变，节省重复 OCR）。
            st.* = self.captureTurnState();
            self.updateTeamPlan(st);
        }
    }

    fn pickAllyForBattery(self: *const Turn, caster: usize, charge_amt: i32, st: *const TurnState, allow_full_if_boss: bool) ?usize {
        var best_j: ?usize = null;
        var best_score: f64 = -9999.0;
        const charge_f: i64 = @max(10, charge_amt);
        for (0..3) |j| {
            if (!self.slotActive(j)) continue;
            const np_t = self.npTypeOf(j);
            var sc: f64 = 0;
            if (st.np[j] >= 100) {
                if (!allow_full_if_boss) continue;
                sc -= 60.0;
            } else if (st.np[j] + charge_f >= 100) {
                sc += 60.0;
            } else {
                sc += @as(f64, @floatFromInt(st.np[j])) * 0.35;
            }
            if (j == self.main_carry) sc += 45.0;
            if (np_t == 2) {
                if (self.profile == .fast and (!st.is_final_wave or charge_amt >= 30)) sc -= 120.0 else sc -= 40.0;
            } else if (np_t == 1 and st.enemy_alive >= 2) {
                sc += 25.0;
            } else if (np_t == 0 and (st.enemy_alive <= 1 or st.enemy_hp_max >= 55000)) {
                sc += 25.0;
            }
            if (j == caster) sc -= 2.0;
            if (sc > best_score) {
                best_score = sc;
                best_j = j;
            }
        }
        return best_j;
    }

    fn hasReadyAttackNp(self: *const Turn, st: *const TurnState) bool {
        for (0..3) |i| {
            if (!self.slotActive(i)) continue;
            if (st.np[i] >= 100 and self.npTypeOf(i) != 2) return true;
        }
        return false;
    }

    fn anyDpsNeedsNp(self: *const Turn, st: *const TurnState) bool {
        for (0..3) |i| {
            if (!self.slotActive(i)) continue;
            if (self.npTypeOf(i) != 2 and st.np[i] < 100) return true;
        }
        return false;
    }

    fn decideSkillCastSmart(self: *Turn, pos: usize, skill: usize, st: *TurnState) ?SkillDecision {
        const final_sweep_easy = st.is_final_wave and st.hp_readable and
            st.enemy_hp_sum <= (if (self.profile == .fast) @as(i64, 15000) else 6000) and
            st.enemy_hp_max <= (if (self.profile == .fast) @as(i64, 10000) else 5000);
        const enemy_easy = final_sweep_easy or ((!st.is_final_wave) and st.hp_readable and
            st.enemy_hp_sum <= (if (self.profile == .fast) @as(i64, 28000) else 18000) and
            st.enemy_hp_max <= (if (self.profile == .fast) @as(i64, 18000) else 12000));
        const is_boss_wave = (!final_sweep_easy) and (st.is_final_wave or (!st.hp_readable) or
            st.enemy_hp_max >= (if (self.profile == .fast) @as(i64, 55000) else 35000));

        const m = self.metaOf(pos) orelse {
            if (self.rowOf(pos)) |r| {
                const typ = r.skills[skill][0];
                const par = r.skills[skill][1];
                if (typ == 0) return null;
                if (self.decideSkillCastLegacy(pos, typ, par, st, enemy_easy, is_boss_wave)) |tgt| {
                    return .{
                        .target_slot = if (tgt <= 0) 0 else @intCast(@min(2, tgt - 1)),
                        .prio = if (typ == 2) 10 else if (typ == 1 or typ == 3) 20 else 40,
                        .untargeted_known = false,
                    };
                }
                return null;
            }
            // 未收录新从者保守兜底：仅在终波或中高血量波释放，优先选主 C 为目标。
            if (st.is_final_wave or (!enemy_easy and st.enemy_hp_max >= 40000)) {
                return .{ .target_slot = self.main_carry, .prio = 45, .untargeted_known = false };
            }
            return null;
        };

        const smeta = m.skills[skill];
        if (smeta.tags == 0) {
            if (self.rowOf(pos)) |r| {
                const typ = r.skills[skill][0];
                const par = r.skills[skill][1];
                if (typ != 0) {
                    if (self.decideSkillCastLegacy(pos, typ, par, st, enemy_easy, is_boss_wave)) |tgt| {
                        return .{
                            .target_slot = if (tgt <= 0) 0 else @intCast(@min(2, tgt - 1)),
                            .prio = if (typ == 2) 10 else 25,
                            .untargeted_known = smeta.target_kind == 0,
                        };
                    }
                    return null;
                }
            }
            if (is_boss_wave) {
                return .{ .target_slot = self.main_carry, .prio = 45, .untargeted_known = smeta.target_kind == 0 };
            }
            return null;
        }

        const untargeted = smeta.target_kind == 0 or smeta.target_kind == 2;
        const opt_slot: usize = @intCast(std.math.clamp(m.np_color, 0, 2));

        // 1. 纯生存 / 治疗类
        if (smeta.isPureDefensiveOrHeal()) {
            if (smeta.has(tables.SkillTag.heal)) {
                self.ensureServantHp(st);
                var min_hp: i64 = 999999;
                var min_pos: usize = pos;
                for (0..3) |j| {
                    if (self.slotActive(j) and st.hp[j] < min_hp) {
                        min_hp = st.hp[j];
                        min_pos = j;
                    }
                }
                const thresh: i64 = if (self.profile == .fast) 2800 else 6600;
                if (min_hp < thresh) {
                    return .{
                        .target_slot = if (smeta.target_kind == 1) min_pos else self.main_carry,
                        .prio = 55,
                        .untargeted_known = untargeted,
                    };
                }
            }
            if (smeta.has(tables.SkillTag.survive)) {
                self.ensureServantHp(st);
                self.ensureEnemyNpFull(st);
                const low_hp = st.hp[pos] < (if (self.profile == .fast) @as(i64, 3000) else 4200);
                const urgent = st.enemy_np_full and (self.profile == .safe or (st.is_final_wave and st.enemy_hp_max >= 60000));
                if (low_hp or urgent) {
                    return .{
                        .target_slot = if (smeta.target_kind == 1) self.main_carry else pos,
                        .prio = 52,
                        .untargeted_known = untargeted,
                    };
                }
            }
            return null;
        }

        // 2. 纯控场类
        if (smeta.has(tables.SkillTag.control) and !smeta.has(tables.SkillTag.offense | tables.SkillTag.np_charge)) {
            self.ensureEnemyNpFull(st);
            if (st.enemy_np_full and (self.profile == .safe or is_boss_wave)) {
                return .{ .target_slot = pos, .prio = 50, .untargeted_known = untargeted };
            }
            return null;
        }

        // 3. 充能类（最高优先级先抬 NP，便于后续判断）
        if (smeta.has(tables.SkillTag.np_charge)) {
            if (final_sweep_easy) return null;
            const has_offense = smeta.has(tables.SkillTag.offense);
            if (smeta.target_kind == 1) {
                if (self.profile == .fast and enemy_easy and self.hasReadyAttackNp(st)) return null;
                const allow_full = has_offense and st.is_final_wave and st.enemy_hp_max >= 50000;
                if (self.pickAllyForBattery(pos, smeta.charge_np, st, allow_full)) |tgt| {
                    return .{ .target_slot = tgt, .prio = 10, .untargeted_known = false };
                }
                return null;
            }
            if (smeta.has(tables.SkillTag.team_ally)) {
                if (final_sweep_easy) return null;
                if (self.profile == .fast and enemy_easy and self.hasReadyAttackNp(st) and !has_offense) return null;
                if (self.anyDpsNeedsNp(st) or (has_offense and (st.is_final_wave or !enemy_easy))) {
                    const tgt = if (smeta.target_kind == 3) opt_slot else self.main_carry;
                    return .{ .target_slot = tgt, .prio = 12, .untargeted_known = untargeted };
                }
                return null;
            }
            // 自充
            if (st.np[pos] >= 100) {
                if (!(has_offense and (st.is_final_wave or is_boss_wave) and pos == self.main_carry)) return null;
            }
            if (self.profile == .fast and enemy_easy and self.hasReadyAttackNp(st)) return null;
            if (smeta.has(tables.SkillTag.short_1t) and !st.is_final_wave and enemy_easy and self.main_carry != pos) return null;
            const tgt = if (smeta.target_kind == 3) opt_slot else pos;
            return .{ .target_slot = tgt, .prio = 14, .untargeted_known = untargeted };
        }

        // 4. 增伤/攻防混合类
        if (smeta.has(tables.SkillTag.offense)) {
            if (final_sweep_easy) return null;
            const is_1t = smeta.has(tables.SkillTag.short_1t);
            if (is_1t) {
                if (self.profile == .fast and !st.is_final_wave) {
                    const high_wave = (!st.hp_readable) or st.enemy_hp_max >= 32000 or st.enemy_hp_sum >= 45000;
                    const carrying_np = st.hp_readable and st.enemy_hp_max >= 26000 and
                        ((smeta.target_kind == 1 and st.np[self.main_carry] >= 100) or (smeta.target_kind != 1 and st.np[pos] >= 100));
                    if (!high_wave and !carrying_np) return null;
                } else if (enemy_easy and !st.is_final_wave) {
                    return null;
                }
            } else if (self.profile == .fast and enemy_easy and st.waves_left >= 2) {
                // 超简单 1T 杂鱼波省动画保留 3T Buff 给第 2~3 波
                return null;
            }
            if (smeta.target_kind == 1) {
                // 单体增伤给主 C（非辅助）
                const tgt = self.main_carry;
                if (self.profile == .fast and self.npTypeOf(tgt) == 2 and !is_boss_wave) return null;
                return .{ .target_slot = tgt, .prio = if (is_1t) 30 else 20, .untargeted_known = false };
            }
            const tgt = if (smeta.target_kind == 3) opt_slot else pos;
            return .{ .target_slot = tgt, .prio = if (is_1t) 32 else 22, .untargeted_known = untargeted };
        }

        // 5. NP 回收率 / 产星辅助类（不无脑点）
        if (smeta.has(tables.SkillTag.np_gain | tables.SkillTag.star)) {
            if (enemy_easy) return null;
            if (smeta.target_kind == 1) {
                if (st.np[self.main_carry] < 100 or is_boss_wave) {
                    return .{ .target_slot = self.main_carry, .prio = 36, .untargeted_known = false };
                }
                return null;
            }
            if (st.np[pos] < 100 or is_boss_wave) {
                const tgt = if (smeta.target_kind == 3) opt_slot else pos;
                return .{ .target_slot = tgt, .prio = 38, .untargeted_known = untargeted };
            }
            return null;
        }

        // 6. 剩余携带 survive 混合类（例如无敌产星等）：仅终波或高压启用
        if (smeta.has(tables.SkillTag.survive)) {
            self.ensureServantHp(st);
            self.ensureEnemyNpFull(st);
            if (st.enemy_np_full or (self.profile == .safe and st.hp[pos] < 4500)) {
                return .{ .target_slot = if (smeta.target_kind == 1) self.main_carry else pos, .prio = 52, .untargeted_known = untargeted };
            }
            return null;
        }
        return null;
    }

    fn decideSkillCastLegacy(self: *Turn, pos: usize, typ: i32, par: i32, st: *TurnState, enemy_easy: bool, is_boss_wave: bool) ?i32 {
        switch (typ) {
            1 => {
                if (self.profile == .fast and enemy_easy and st.waves_left >= 2) return null;
                return @intCast(pos + 1);
            },
            2 => {
                var np = st.np;
                switch (par) {
                    0 => {
                        if (self.anyDpsNeedsNp(st)) return 0;
                    },
                    1 => {
                        if (self.profile == .fast and enemy_easy and self.hasReadyAttackNp(st)) return null;
                        if (self.pickAllyForBattery(pos, 30, st, false)) |tgt| return @intCast(tgt + 1);
                    },
                    2 => {
                        np[pos] = 100;
                        if (np[0] < 100 or np[1] < 100 or np[2] < 100) return 0;
                    },
                    3, 4 => {
                        if (self.stage_turn <= 1 and !enemy_easy) return 0;
                    },
                    5 => {
                        if (np[pos] < 100 and !(self.profile == .fast and enemy_easy and self.hasReadyAttackNp(st))) {
                            return @intCast(pos + 1);
                        }
                    },
                    else => return 0,
                }
                return null;
            },
            3 => {
                switch (par) {
                    0, 3, 4 => {
                        if (st.np[0] >= 100 or st.np[1] >= 100 or st.np[2] >= 100) return 0;
                    },
                    1 => {
                        if (st.np[self.main_carry] >= 100) return @intCast(self.main_carry + 1);
                        var tgt: usize = 0;
                        for (st.np, 0..) |v, i| {
                            if (v > st.np[tgt]) tgt = i;
                        }
                        if (st.np[tgt] >= 100) return @intCast(tgt + 1);
                    },
                    2 => {
                        for (0..3) |i| {
                            if (i != pos and st.np[i] >= 100) return 0;
                        }
                    },
                    5 => {
                        if (st.np[pos] >= 100) return @intCast(pos + 1);
                    },
                    else => return 0,
                }
                return null;
            },
            4, 5, 6 => {
                if (self.profile == .fast and enemy_easy and !st.is_final_wave) return null;
                return @intCast(self.main_carry + 1);
            },
            7 => {
                self.ensureServantHp(st);
                const thresh: i64 = if (self.profile == .fast) 2800 else 6600;
                switch (par) {
                    0 => {
                        if (st.hp[0] < thresh or st.hp[1] < thresh or st.hp[2] < thresh) return 0;
                    },
                    1 => {
                        var tgt: usize = 0;
                        for (st.hp, 0..) |v, i| {
                            if (v < st.hp[tgt]) tgt = i;
                        }
                        if (st.hp[tgt] < thresh) return @intCast(tgt + 1);
                    },
                    2 => {
                        for (0..3) |i| {
                            if (i != pos and st.hp[i] < thresh) return 0;
                        }
                    },
                    5 => {
                        if (st.hp[pos] < thresh) return @intCast(pos + 1);
                    },
                    else => {},
                }
                return null;
            },
            8 => {
                self.ensureEnemyNpFull(st);
                if (st.enemy_np_full and (self.profile == .safe or is_boss_wave)) return @intCast(pos + 1);
                return null;
            },
            9 => {
                self.ensureServantHp(st);
                self.ensureEnemyNpFull(st);
                if (st.hp[pos] < (if (self.profile == .fast) @as(i64, 2800) else 3500)) return @intCast(pos + 1);
                if (st.enemy_np_full and (self.profile == .safe or is_boss_wave)) return @intCast(pos + 1);
                return null;
            },
            else => return null,
        }
    }

    fn castServantSkillFast(self: *Turn, pos: usize, skill: usize, target_slot: usize, untargeted_known: bool) void {
        const ctx = self.detect.ctx;
        keys.tapCenter(ctx, keys.servantSkillRect(pos, skill));
        _ = ctx.sleepMs(if (self.profile == .fast) 140 else 280);
        refreshOrLog(ctx);

        const dlg = self.detect.checkSkillConfirmDialog();
        if (dlg.state == .confirm) {
            if (dlg.confirm_pt) |pt| {
                const n = vision.toNormalized(pt.x, pt.y);
                ctx.tap(n.x, n.y) catch {};
                _ = ctx.sleepMs(if (self.profile == .fast) 120 else 200);
                refreshOrLog(ctx);
            }
        } else if (dlg.state == .already_used) {
            if (dlg.close_pt) |pt| {
                const n = vision.toNormalized(pt.x, pt.y);
                ctx.tap(n.x, n.y) catch {};
            }
            self.countdown_s[pos][skill] = 1;
            return;
        }

        if (self.detect.isSkillNone()) {
            ctx.logf("warn", "从者{}技能{}不可用(X)", .{ pos + 1, skill + 1 });
            self.countdown_s[pos][skill] = 999;
            return;
        }
        if (self.detect.isSkillCastFailed()) {
            ctx.logf("warn", "从者{}技能{}施放失败", .{ pos + 1, skill + 1 });
            self.countdown_s[pos][skill] = 1;
            keys.tapCenter(ctx, keys.cancelRect());
            _ = ctx.sleepMs(120);
            return;
        }

        const n_targets = self.detect.getSkillTargetCount();
        if (n_targets > 0) {
            const col: usize = if (target_slot < n_targets) target_slot else 0;
            _ = tapSkillTarget(ctx, &self.detect, col);
            _ = ctx.sleepMs(if (self.profile == .fast) 80 else 150);
        } else if (!untargeted_known) {
            // 仅在未知是否无选人框时留短缓冲防止动画还没进
        }
        self.countdown_s[pos][skill] = 1;
        accelerateSkillAnim(ctx, self.profile);
        waitTurnBeginFast(ctx, &self.detect, self.profile);
    }

    /// Turn 选卡评分（修正首卡色 bug、加入 Mighty Chain/多怪切目标/高血连携与 ATK 权重）。
    fn evaluate(
        picks: []const usize,
        color8: [8]u8,
        sealed5: [5]bool,
        resist8: [8]f64,
        crit5: [5]f64,
        group8: [8]u8,
        np_not_ready: [3]bool,
        eval_ctx: EvalContext,
    ) f64 {
        var chain_error = false;
        for (picks) |p| {
            if (p < 5 and sealed5[p]) chain_error = true;
        }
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
        // 修正：首卡染色看 picks[0]，三色 Mighty Chain 视为三首卡同时生效 (fb = 7)
        const fb: u32 = if (code == 3) 7 else (@as(u32, 1) << @intCast(color8[picks[0]]));
        const turn_color_w = [_]f64{ 1.0, 0.8, 1.15 };
        var score: f64 = 0;
        for (picks, 0..) |p, i| {
            if (p >= 5) continue;
            const bonus: f64 = (if ((fb & 4) != 0) @as(f64, 0.3) else 0) + (if ((fb & 1) != 0) @as(f64, 0.1) else 0);
            var crit_boost = crit5[p];
            if ((fb & 2) != 0) crit_boost += 0.2;
            const g = group8[p];
            const atk_w: f64 = if (g < 3)
                0.85 + 0.15 * @min(1.6, @as(f64, @floatFromInt(@max(1000, eval_ctx.servant_atk[g]))) / 10000.0)
            else
                1.0;
            var term = (bonus + card.position_weight[i] * turn_color_w[color8[p]]) *
                (1.0 + @min(1.0, crit_boost)) +
                @as(f64, @floatFromInt(@intFromBool(code == 2)));
            if (eval_ctx.first_buster and i == 0 and color8[p] == 2) term += 0.45;
            score += term * resist8[p] * atk_w * @as(f64, @floatFromInt(@intFromBool(!sealed5[p])));
        }
        if (code == 3) score += 2.2;

        var same_group = true;
        for (picks[1..]) |p| {
            if (group8[p] != group8[picks[0]]) same_group = false;
        }
        if (eval_ctx.multi_kill) {
            var switches: usize = 0;
            var prev: ?u8 = null;
            for (picks) |p| {
                if (p >= 5) continue;
                if (prev) |pv| {
                    if (group8[p] != pv) switches += 1;
                }
                prev = group8[p];
            }
            score += 5.5 * @as(f64, @floatFromInt(switches));
            if (same_group) score -= 4.5;
        } else if (!chain_error and same_group) {
            score += (if (code == -1) @as(f64, 2.4) else 3.8) * resist8[picks[0]];
        }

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
            const arts_w: f64 = if (eval_ctx.prefers_np_recharge) 2.8 else 2.1;
            score += arts_w * @as(f64, @floatFromInt(count));
        }
        if (code == 1) score += 3.0;
        return score;
    }

    fn estAoeNpDmg(self: *const Turn, pos: usize, conservative: bool) i64 {
        const atk_f = @as(f64, @floatFromInt(@max(6000, self.atkOf(pos)))) / 10000.0;
        var adv_sum: f64 = 0.0;
        var count: usize = 0;
        const max_slots: usize = if (self.detect.enemy_grid == 2) 6 else 3;
        for (0..max_slots) |e| {
            if (self.enemy_hp[e] <= 0) continue;
            const ec = self.enemy_class[e];
            if (ec >= 0) {
                adv_sum += detect_mod.Detect.classAdvantage(self.servant_class[pos], ec);
                count += 1;
            }
        }
        const avg_adv = if (count > 0) adv_sum / @as(f64, @floatFromInt(count)) else 1.0;
        const base: f64 = if (conservative) 16000.0 else 22000.0;
        return @intFromFloat(@round(base * avg_adv * atk_f));
    }

    fn estSingleNpDmg(self: *const Turn, pos: usize, target_pos: usize, conservative: bool) i64 {
        const atk_f = @as(f64, @floatFromInt(@max(6000, self.atkOf(pos)))) / 10000.0;
        const adv = detect_mod.Detect.classAdvantage(self.servant_class[pos], self.enemy_class[target_pos]);
        const base: f64 = if (conservative) 34000.0 else 46000.0;
        return @intFromFloat(@round(base * adv * atk_f));
    }

    pub fn selectCard(self: *Turn) void {
        const ctx = self.detect.ctx;
        self.ensureRows();
        if (!self.speed_checked) {
            self.speed_checked = true;
            if (self.detect.findBattleSpeed1x()) |sp| {
                const n = vision.toNormalized(sp.x, sp.y);
                ctx.tap(n.x, n.y) catch {};
                ctx.log("info", "检测到 1x 战斗倍速，切换为 2x");
                _ = ctx.sleepMs(70);
                refreshOrLog(ctx);
            }
        }

        const colors5 = self.detect.getCardColor();
        var color8: [8]u8 = @splat(0);
        @memcpy(color8[0..5], &colors5);
        for (0..3) |i| {
            color8[5 + i] = if (self.metaOf(i)) |m| m.np_color else if (self.rowOf(i)) |r| @intCast(@max(0, @min(2, r.np[1]))) else 0;
        }
        const sealed5 = self.detect.isCardSealed();
        const ready = self.detect.isHouguReady();
        var np_not_ready = [_]bool{ false, false, false };
        for (&np_not_ready, 0..) |*v, i| v.* = !ready[i];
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

        // 修正：0=单体(ST), 1=光炮(AoE), 2=辅助(Support)
        var support_buf: [3]usize = undefined;
        var area_buf: [3]usize = undefined;
        var targeted_buf: [3]usize = undefined;
        var support_n: usize = 0;
        var area_n: usize = 0;
        var targeted_n: usize = 0;
        for (0..3) |j| {
            if (!ready[j] or !self.slotActive(j)) continue;
            if (self.servant_id[j] == 0) {
                // 未知新从者已满 NP：在末波或非低血波按 AoE 保守出牌
                area_buf[area_n] = j;
                area_n += 1;
                continue;
            }
            const cat = self.npTypeOf(j);
            if (cat == 0) {
                targeted_buf[targeted_n] = j;
                targeted_n += 1;
            } else if (cat == 1) {
                area_buf[area_n] = j;
                area_n += 1;
            } else {
                support_buf[support_n] = j;
                support_n += 1;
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
        const hp_readable = sum_hp > 0;
        const is_final = self.stage_total > 0 and self.stage >= self.stage_total;
        const conservative = self.profile == .safe or is_final;

        // 光炮排序：预估高伤光炮排前面，尽量 1 发清场省动画
        if (area_n > 1) {
            var a: usize = 0;
            while (a < area_n) : (a += 1) {
                var b: usize = a + 1;
                while (b < area_n) : (b += 1) {
                    if (self.estAoeNpDmg(area_buf[b], conservative) > self.estAoeNpDmg(area_buf[a], conservative)) {
                        const tmp = area_buf[a];
                        area_buf[a] = area_buf[b];
                        area_buf[b] = tmp;
                    }
                }
            }
        }

        // 光炮门控 + 防多余动画溢杀（残血收尾直接平砍省宝具动画）
        const final_easy_kill = is_final and hp_readable and
            ((alive == 1 and max_hp <= (if (self.profile == .fast) @as(i64, 12000) else 5000)) or
                (alive <= 2 and sum_hp <= (if (self.profile == .fast) @as(i64, 15000) else 6000)));
        const area_sum_thresh: i64 = if (self.profile == .fast) 10000 else 14000;
        const area_solo_thresh: i64 = if (self.profile == .fast) 24000 else 28000;
        const keep_area = (!final_easy_kill) and (is_final or !hp_readable or (alive >= 2 and sum_hp > area_sum_thresh) or (alive == 1 and max_hp > area_solo_thresh));
        var sim_hp = self.enemy_hp;
        var kept_area_n: usize = 0;
        if (keep_area) {
            for (area_buf[0..area_n]) |j| {
                if (hp_readable and kept_area_n > 0) {
                    const left_hp = maxAliveHp(sim_hp);
                    if (self.profile == .fast and left_hp <= 4000) break;
                    if (is_final and self.profile == .safe) {
                        // 高难稳健终波可多补光炮
                    } else if (left_hp <= 2500) {
                        break;
                    }
                }
                area_buf[kept_area_n] = j;
                kept_area_n += 1;
                if (hp_readable) {
                    const dmg = self.estAoeNpDmg(j, conservative);
                    for (&sim_hp) |*hp| hp.* = @max(0, hp.* - dmg);
                }
            }
        }
        area_n = kept_area_n;

        // 单体门控
        const st_base: i64 = if (self.profile == .fast) 18000 else 22000;
        const keep_targeted = (!final_easy_kill) and (is_final or !hp_readable or max_hp > st_base + 12000 * @as(i64, @intCast(area_n)));
        if (!keep_targeted) targeted_n = 0;

        // 辅助宝具门控：速刷非高压/非终波绝不放动画，终波低血杂鱼也跳过
        const keep_support = if (final_easy_kill)
            false
        else if (self.profile == .fast)
            (is_final and (!hp_readable or max_hp >= 45000)) or (hp_readable and max_hp >= 85000)
        else
            (is_final and (!hp_readable or max_hp >= 22000)) or (!hp_readable) or (alive >= 2 and sum_hp >= 50000) or (max_hp >= 55000);
        if (!keep_support) support_n = 0;

        // 确定本回合首选目标（决定单敌集火还是多敌连杀）
        const prev_target = self.target;
        var tgt_before = prev_target;
        if (hp_readable) {
            if (targeted_n > 0) {
                tgt_before = highestAlive(self.enemy_hp) orelse 0;
            } else {
                const post_aoe_alive = countAlive(sim_hp);
                const kill_thresh: i64 = if (self.profile == .fast) 24000 else 18000;
                if (post_aoe_alive >= 2) {
                    if (lowestAlive(sim_hp)) |low_pos| {
                        tgt_before = if (sim_hp[low_pos] < kill_thresh) low_pos else (highestAlive(sim_hp) orelse low_pos);
                    }
                } else if (highestAlive(sim_hp)) |hi_pos| {
                    tgt_before = hi_pos;
                }
            }
        }
        self.target = tgt_before;
        if (hp_readable and (self.stage_turn == 1 or targeted_n > 0 or self.target != prev_target or self.enemy_hp[prev_target] <= 0)) {
            tapEnemyRect(ctx, &self.detect, self.target);
            _ = ctx.sleepMs(if (self.profile == .fast) 70 else 150);
        }

        // 模拟单体宝具减伤并截断溢出单体宝具
        var kept_st_n: usize = 0;
        var sim_tgt = self.target;
        for (targeted_buf[0..targeted_n]) |j| {
            if (hp_readable and kept_st_n > 0) {
                if (!anyAlive(sim_hp)) break;
                if (sim_hp[sim_tgt] <= 0) {
                    sim_tgt = highestAlive(sim_hp) orelse break;
                }
                if (self.profile == .fast and sim_hp[sim_tgt] <= 4000) break;
            }
            if (hp_readable and sim_hp[sim_tgt] <= 0 and !is_final) continue;
            targeted_buf[kept_st_n] = j;
            kept_st_n += 1;
            if (hp_readable) {
                const dmg = self.estSingleNpDmg(j, sim_tgt, conservative);
                sim_hp[sim_tgt] = @max(0, sim_hp[sim_tgt] - dmg);
                if (anyAlive(sim_hp) and sim_hp[sim_tgt] == 0) {
                    sim_tgt = highestAlive(sim_hp) orelse sim_tgt;
                }
            }
        }
        targeted_n = kept_st_n;
        self.target = sim_tgt;

        // 最多 3 张牌：先辅助宝具，再光炮，再单体
        var hougu_picks: [3]usize = undefined;
        var hougu_len: usize = 0;
        for (support_buf[0..support_n]) |j| {
            if (hougu_len < 3) {
                hougu_picks[hougu_len] = j + 5;
                hougu_len += 1;
            }
        }
        for (area_buf[0..area_n]) |j| {
            if (hougu_len < 3) {
                hougu_picks[hougu_len] = j + 5;
                hougu_len += 1;
            }
        }
        for (targeted_buf[0..targeted_n]) |j| {
            if (hougu_len < 3) {
                hougu_picks[hougu_len] = j + 5;
                hougu_len += 1;
            }
        }

        const sim_alive_post = if (hp_readable) countAlive(sim_hp) else 1;
        const post_min_hp: i64 = if (hp_readable) blk: {
            if (lowestAlive(sim_hp)) |lp| break :blk sim_hp[lp];
            break :blk 0;
        } else 999999;
        const kill_thresh: i64 = if (self.profile == .fast) 24000 else 18000;
        const multi_kill = hp_readable and sim_alive_post >= 2 and post_min_hp > 0 and post_min_hp < kill_thresh;
        const eval_ctx = EvalContext{
            .multi_kill = multi_kill,
            .prefers_np_recharge = (!is_final) and self.anyDpsStillCharging(&ready),
            .first_buster = self.profile == .fast and multi_kill,
            .servant_atk = .{ self.atkOf(0), self.atkOf(1), self.atkOf(2) },
        };

        const need: usize = 3 - hougu_len;
        var best_picks: [3]usize = .{ 0, 1, 2 };
        var best_score: f64 = -std.math.inf(f64);
        var iter = Permutations{ .need = need };
        while (iter.next()) |perm| {
            var all: [3]usize = undefined;
            @memcpy(all[0..hougu_len], hougu_picks[0..hougu_len]);
            @memcpy(all[hougu_len..3], perm[0..need]);
            const s = evaluate(all[0..3], color8, sealed5, resist8, crit5, group8, np_not_ready, eval_ctx);
            if (s > best_score) {
                best_score = s;
                best_picks = perm;
            }
        }

        var seq_buf: [3]u8 = undefined;
        var seq_len: usize = 0;
        for (hougu_picks[0..hougu_len]) |p| {
            seq_buf[seq_len] = '1' + @as(u8, @intCast(p - 5)) + 5; // '6'..'8'
            seq_len += 1;
        }
        for (best_picks[0..need]) |idx| {
            seq_buf[seq_len] = '1' + @as(u8, @intCast(idx));
            seq_len += 1;
        }
        tapSelectedOnly(ctx, seq_buf[0..seq_len], self.profile);
    }

    fn anyDpsStillCharging(self: *const Turn, ready: *const [3]bool) bool {
        for (0..3) |i| {
            if (self.slotActive(i) and self.npTypeOf(i) != 2 and !ready[i]) return true;
        }
        return false;
    }
};

fn anyAlive(hp: [6]i64) bool {
    for (hp) |v| {
        if (v > 0) return true;
    }
    return false;
}
fn countAlive(hp: [6]i64) usize {
    var c: usize = 0;
    for (hp) |v| {
        if (v > 0) c += 1;
    }
    return c;
}
fn maxAliveHp(hp: [6]i64) i64 {
    var mx: i64 = 0;
    for (hp) |v| mx = @max(mx, v);
    return mx;
}
fn highestAlive(hp: [6]i64) ?usize {
    var best: ?usize = null;
    var best_hp: i64 = 0;
    for (hp, 0..) |v, i| {
        if (v > best_hp) {
            best_hp = v;
            best = i;
        }
    }
    return best;
}
fn lowestAlive(hp: [6]i64) ?usize {
    var best: ?usize = null;
    var best_hp: i64 = std.math.maxInt(i64);
    for (hp, 0..) |v, i| {
        if (v > 0 and v < best_hp) {
            best_hp = v;
            best = i;
        }
    }
    return best;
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
