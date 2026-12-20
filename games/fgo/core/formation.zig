//! 编队选择与开战前准备（指定/自动/智能 + 回退链 + 告警）。
//!
//! 规则（2026-12-16 更新）：
//!   - 指定编队：直接使用指定槽位；缺少配置从者 -> error 停机告警；缺少礼装 -> warn 后留空继续。
//!   - 智能编队：攻略编队 -> 回退指定编队 -> 可选自动编队 -> 可选游戏内置自动编队 -> 停机告警。
//!   - 自动编队：程序按库存+攻略组队 -> 可选游戏内置自动编队 -> 停机告警。
//!   - 游戏内置自动编队：直接切第 10 栏执行游戏自动编成。
//!   - 受限/单挑/强制编队幕间（rule.formation_skip）跳过编队写入。
//!   - 旧任务未设置 formation_mode（空串）时仍走原逻辑，不进入本模块。
//!
//! 所有失败均通过 ctx.log("error", ...) 输出，Engine 的日志适配器会把它转成通知失败事件。

const std = @import("std");
const context = @import("fgo_next").context;
const detect_mod = @import("detect.zig");
const keys = @import("keys.zig");
const formations = @import("formations.zig");
const mystic_code = @import("mystic_code.zig");
const tables = @import("tables.zig");
const team_mod = @import("team.zig");
const formation_ui = @import("formation_ui.zig");

/// 攻略（智能编队）推荐的己方从者/礼装（5 槽以内，按非助战槽位顺序）。
pub const SmartSpec = struct {
    servants: []const []const u8 = &.{},
    equips: []const []const u8 = &.{},
    /// 受限/单挑/强制编队关卡：跳过所有编队写入，沿用游戏处理。
    skip: bool = false,
    /// 不可使用支援从者的关卡（进阶关卡等）：保留助战位但留空，不依赖支援。
    no_support: bool = false,
};

const Mode = enum { specified, auto, smart, builtin };

fn parseMode(raw: []const u8) ?Mode {
    if (std.mem.eql(u8, raw, "specified")) return .specified;
    if (std.mem.eql(u8, raw, "auto")) return .auto;
    if (std.mem.eql(u8, raw, "smart")) return .smart;
    if (std.mem.eql(u8, raw, "builtin")) return .builtin;
    return null;
}

fn parseSlotId(cfg: *const formations.Config, raw: []const u8) ?u8 {
    const t = std.mem.trim(u8, raw, " \t\r\n");
    if (t.len == 0) return null;
    if (std.fmt.parseInt(u8, t, 10)) |v| {
        if (v >= 1 and v <= formations.smart_slot - 1) return v;
        return null;
    } else |_| {}
    // 兼容按名称选择（UI 用槽位号，手工/脚本可能传名称）
    for (cfg.formations[0 .. formations.smart_slot - 1]) |*f| {
        if (f.nameSlice().len > 0 and std.mem.eql(u8, f.nameSlice(), t)) return f.slot;
    }
    return null;
}

fn servantName(rows: []const tables.ServantListRow, id: []const u8) []const u8 {
    if (tables.findServantListById(rows, id)) |row| return row.name;
    return "";
}

fn equipName(rows: []const tables.EquipListRow, id: []const u8) []const u8 {
    if (tables.findEquipListById(rows, id)) |row| return row.name;
    return "";
}

fn logMissingServant(ctx: *context.Context, srows: []const tables.ServantListRow, id: []const u8, where: []const u8) void {
    const nm = servantName(srows, id);
    if (nm.len > 0) {
        ctx.logf("warn", "编队 {s} 所需从者「{s}」({s}) 未拥有/不可用", .{ where, nm, id });
    } else {
        ctx.logf("warn", "编队 {s} 所需从者 ID {s} 未拥有/不可用", .{ where, id });
    }
}

fn clearOtherSupportSlots(lineup: *formations.OwnedFormation, keep: usize) void {
    for (&lineup.slots, 0..) |*sl, i| {
        if (i != keep and sl.support) sl.support = false;
    }
}

/// 将配置编队整理成运行期 lineup：缺失礼装 warn 后留空；可选严格检查缺失从者。
/// 返回 false 表示存在缺失从者（由调用方决定告警/回退）。
fn prepareLineup(
    ctx: *context.Context,
    src: *const formations.OwnedFormation,
    inv: *const formations.Inventory,
    srows: []const tables.ServantListRow,
    erows: []const tables.EquipListRow,
    who: []const u8,
    out: *formations.OwnedFormation,
) bool {
    out.* = .{};
    out.slot = src.slot;
    out.setName(src.nameSlice());
    out.setPresetId(src.presetIdSlice());
    out.mystic_code_id = src.mystic_code_id;
    for (src.slots, 0..) |sl, i| {
        out.slots[i] = sl;
    }
    // 规范助战位：确保只有一个；没有助战位时保留原样（applyLineup 会核对）
    var support_idx: ?usize = null;
    for (src.slots, 0..) |sl, i| {
        if (sl.support) {
            if (support_idx == null) support_idx = i else out.slots[i].support = false;
        }
    }
    if (support_idx) |si| {
        out.slots[si].clear();
        out.slots[si].support = true;
    }
    var ok = true;
    for (&out.slots, 0..) |*sl, i| {
        if (sl.support) continue;
        if (sl.servant_len > 0 and inv.servants_ready and !inv.servants.contains(sl.servant())) {
            logMissingServant(ctx, srows, sl.servant(), who);
            ok = false;
        }
        if (sl.equip_len > 0 and inv.equips_ready and !inv.equips.contains(sl.equip())) {
            const nm = equipName(erows, sl.equip());
            if (nm.len > 0) {
                ctx.logf("warn", "编队 {s} 槽位 {d} 礼装「{s}」({s}) 未拥有，留空继续", .{ who, i + 1, nm, sl.equip() });
            } else {
                ctx.logf("warn", "编队 {s} 槽位 {d} 礼装 ID {s} 未拥有，留空继续", .{ who, i + 1, sl.equip() });
            }
            sl.equip_len = 0;
        }
    }
    return ok;
}

fn applyErrorLabel(err: formation_ui.ApplyFailure) []const u8 {
    return switch (err) {
        error.NotAtFormationPage => "当前不在编队确认页",
        error.TabSwitchFailed => "切换游戏编队栏失败",
        error.EditEnterFailed => "进入编队编辑页失败",
        error.SupportSlotMismatch => "助战位与游戏当前编队不一致",
        error.SlotReplaceFailed => "替换从者/礼装槽位失败（可能缺少对应从者或礼装）",
        error.CommitFailed => "提交编队决定失败",
        error.CostUnknown => "无法确认 COST",
        error.CostExceeded => "编队 COST 超限",
        error.AutoFormationUnavailable => "游戏内置自动编队按钮不可用",
        error.AutoFormationFailed => "游戏内置自动编队执行失败",
        error.Cancelled => "任务已取消",
    };
}

fn applyLineupLogged(ctx: *context.Context, game_slot: u8, lineup: *const formations.OwnedFormation, hard_fail: bool) bool {
    formation_ui.applyLineup(ctx, game_slot, lineup) catch |err| {
        if (err == error.Cancelled) {
            ctx.log("info", "编队应用已取消");
        } else if (hard_fail) {
            ctx.logf("error", "应用编队到游戏编队栏 {d} 失败：{s}（{s}），任务停止并告警", .{ game_slot, applyErrorLabel(err), @errorName(err) });
        } else {
            ctx.logf("warn", "尝试应用编队到游戏编队栏 {d} 失败：{s}（{s}），继续回退", .{ game_slot, applyErrorLabel(err), @errorName(err) });
        }
        return false;
    };
    ctx.logf("info", "编队已写入游戏编队栏 {d}「{s}」", .{ game_slot, lineup.nameSlice() });
    return true;
}

const TabResult = enum { switched, already, failed };

fn switchGameTab(ctx: *context.Context, detect: *detect_mod.Detect, slot: u8) TabResult {
    if (detect.getTeamIndex()) |cur| {
        if (cur + 1 == @as(i32, slot)) return .already;
    }
    keys.tapCenter(ctx, keys.teamTabRect(@as(usize, slot - 1)));
    var tries: usize = 0;
    while (tries < 6) : (tries += 1) {
        _ = ctx.sleepMs(220);
        _ = ctx.refresh() catch {};
        if (detect.getTeamIndex()) |cur| {
            if (cur + 1 == @as(i32, slot)) return .switched;
        }
    }
    return .failed;
}

fn useBuiltinAuto(ctx: *context.Context, detect: *detect_mod.Detect) bool {
    // 自动/智能工作栏固定保留为第 10 栏，避免覆盖用户 1-9 编队。
    switch (switchGameTab(ctx, detect, formations.smart_slot)) {
        .switched, .already => {},
        .failed => {
            ctx.log("error", "无法切换到保留的第 10 编队栏，无法使用游戏内置自动编队");
            return false;
        },
    }
    _ = ctx.refresh() catch {};
    if (!formation_ui.useBuiltinAutoFormation(ctx)) {
        ctx.log("error", "游戏内置自动编队不可用或执行失败，停止任务并告警");
        return false;
    }
    ctx.log("info", "已使用游戏内置自动编队（第 10 编队栏）");
    return true;
}

fn ownedEquipIds(alloc: std.mem.Allocator, erows: []const tables.EquipListRow, inv: *const formations.Inventory) ![]const []const u8 {
    const RowCand = struct { id: []const u8, rarity: i32, collection_no: i32 };
    var cands = std.ArrayList(RowCand).empty;
    defer cands.deinit(alloc);
    for (erows) |*row| {
        if (!inv.equips.contains(row.id)) continue;
        var dup = false;
        for (cands.items) |c| {
            if (std.mem.eql(u8, c.id, row.id)) {
                dup = true;
                break;
            }
        }
        if (!dup) cands.append(alloc, .{ .id = row.id, .rarity = row.rarity, .collection_no = row.collection_no }) catch {};
    }
    var a: usize = 1;
    while (a < cands.items.len) : (a += 1) {
        var b = a;
        while (b > 0) : (b -= 1) {
            const x = cands.items[b - 1];
            const y = cands.items[b];
            if (x.rarity > y.rarity or (x.rarity == y.rarity and x.collection_no <= y.collection_no)) break;
            cands.items[b - 1] = y;
            cands.items[b] = x;
        }
    }
    const out = try alloc.alloc([]const u8, cands.items.len);
    for (cands.items, 0..) |c, i| out[i] = c.id;
    return out;
}

/// 程序自动组队：库存从者优先攻略指定且已拥有者，其余按稀有度/图鉴号；
/// 礼装从已拥有礼装按稀有度/图鉴号（或攻略对应礼装优先）填充。库存未就绪返回 false。
fn buildAutoLineup(
    alloc: std.mem.Allocator,
    cfg: *const formations.Config,
    inv: *const formations.Inventory,
    smart: ?SmartSpec,
    srows: []const tables.ServantListRow,
    erows: []const tables.EquipListRow,
    out: *formations.OwnedFormation,
) bool {
    if (!inv.servants_ready) return false;
    out.* = .{};
    out.slot = formations.smart_slot;
    out.setName("自动编队");
    // 使用保留栏的助战位（默认第 3 格），并保留 5 个己方槽
    const reserved = cfg.getConst(formations.smart_slot);
    var support_idx: usize = 2;
    if (reserved) |r| {
        if (r.supportIndex()) |si| support_idx = si;
    }
    for (&out.slots, 0..) |*sl, i| {
        sl.* = .{};
        sl.support = (i == support_idx);
    }

    var chosen = [_][]const u8{ "", "", "", "", "" };
    var count: usize = 0;
    // 攻略指定且拥有的从者优先
    if (smart) |sp| {
        for (sp.servants) |raw| {
            if (count >= 5) break;
            const id = std.mem.trim(u8, raw, " \t\r\n");
            if (id.len == 0 or id.len > formations.max_id_len) continue;
            if (!inv.servants.contains(id)) continue;
            if (tables.findServantListById(srows, id) == null) continue;
            var dup = false;
            for (chosen[0..count]) |prev| {
                if (std.mem.eql(u8, prev, id)) {
                    dup = true;
                    break;
                }
            }
            if (!dup) {
                chosen[count] = id;
                count += 1;
            }
        }
    }
    // 其余按库存从者评分排序补满 5 个己方槽（插入排序）
    const RowCand = struct { id: []const u8, rarity: i32, collection_no: i32 };
    var cands = std.ArrayList(RowCand).empty;
    defer cands.deinit(alloc);
    for (srows) |*row| {
        if (!inv.servants.contains(row.id)) continue;
        var dup = false;
        for (chosen[0..count]) |prev| {
            if (std.mem.eql(u8, prev, row.id)) {
                dup = true;
                break;
            }
        }
        if (dup) continue;
        for (cands.items) |c| {
            if (std.mem.eql(u8, c.id, row.id)) {
                dup = true;
                break;
            }
        }
        if (dup) continue;
        cands.append(alloc, .{ .id = row.id, .rarity = row.rarity, .collection_no = row.collection_no }) catch {};
    }
    var a: usize = 1;
    while (a < cands.items.len) : (a += 1) {
        var b = a;
        while (b > 0) : (b -= 1) {
            const x = cands.items[b - 1];
            const y = cands.items[b];
            if (x.rarity > y.rarity or (x.rarity == y.rarity and x.collection_no <= y.collection_no)) break;
            cands.items[b - 1] = y;
            cands.items[b] = x;
        }
    }
    for (cands.items) |c| {
        if (count >= 5) break;
        chosen[count] = c.id;
        count += 1;
    }
    if (count < 2) {
        // 至少需要 2 名己方先发 + 1 助战才能组成先发 3 人
        return false;
    }

    var empty_equips = [_][]const u8{};
    const equip_cands: []const []const u8 = ownedEquipIds(alloc, erows, inv) catch empty_equips[0..];
    defer if (equip_cands.len > 0) alloc.free(equip_cands);
    // 攻略指定礼装对应下标：仅当该位从者与攻略从者一致且礼装已拥有
    var equips_for_servant = [_][]const u8{ "", "", "", "", "" };
    if (smart) |sp| {
        if (inv.equips_ready) {
            const n = @min(@min(sp.servants.len, sp.equips.len), 5);
            for (0..n) |j| {
                const sid = std.mem.trim(u8, sp.servants[j], " \t\r\n");
                const eid = std.mem.trim(u8, sp.equips[j], " \t\r\n");
                if (sid.len == 0 or eid.len == 0) continue;
                if (!inv.equips.contains(eid)) continue;
                for (chosen[0..count], 0..) |cs, ci| {
                    if (std.mem.eql(u8, cs, sid)) equips_for_servant[ci] = eid;
                }
            }
        }
    }
    var equip_idx: usize = 0;
    var slot_ptr: usize = 0;
    for (0..formations.slot_count) |si| {
        if (out.slots[si].support) continue;
        if (slot_ptr >= count) break;
        const sid = chosen[slot_ptr];
        out.slots[si].setServant(sid);
        const eid = equips_for_servant[slot_ptr];
        if (eid.len > 0) {
            out.slots[si].setEquip(eid);
        } else if (inv.equips_ready and equip_idx < equip_cands.len) {
            // 已按稀有度排序且每个 ID 仅取一次（保守；多张同名礼装由用户指定编队）
            out.slots[si].setEquip(equip_cands[equip_idx]);
            equip_idx += 1;
        }
        slot_ptr += 1;
    }
    return true;
}

fn trySpecified(
    ctx: *context.Context,
    detect: *detect_mod.Detect,
    cfg: *const formations.Config,
    inv: *const formations.Inventory,
    srows: []const tables.ServantListRow,
    erows: []const tables.EquipListRow,
    formation_id: []const u8,
    strict: bool,
) bool {
    const slot = parseSlotId(cfg, formation_id) orelse {
        if (strict) {
            ctx.logf("error", "指定编队无效或未选择（formation_id='{s}'），停止任务并告警", .{formation_id});
        } else {
            ctx.logf("warn", "指定编队无效或未选择（formation_id='{s}'），跳过指定编队回退", .{formation_id});
        }
        return false;
    };
    const src = cfg.getConst(slot) orelse return false;
    const who = if (src.nameSlice().len > 0) src.nameSlice() else "指定编队";
    var lineup: formations.OwnedFormation = .{};
    const no_missing_servant = prepareLineup(ctx, src, inv, srows, erows, who, &lineup);
    if (!no_missing_servant) {
        if (strict) {
            ctx.logf("error", "指定编队「{s}」缺少对应从者，停止任务并告警", .{who});
        } else {
            ctx.logf("warn", "指定编队「{s}」缺少对应从者，无法作为回退", .{who});
        }
        return false;
    }
    if (!inv.servants_ready) {
        ctx.log("warn", "本地从者库存未就绪，无法预检指定编队；将在游戏选择列表中实际核验，失败则停机告警");
    }
    if (applyLineupLogged(ctx, slot, &lineup, strict)) {
        const tc = team_mod.cache(ctx);
        tc.formation_slot = slot;
        tc.expected_mystic_code_id = src.mystic_code_id;
        if (src.mystic_code_id > 0) {
            _ = mystic_code.ensureEquipped(ctx, detect, src.mystic_code_id);
        }
        return true;
    }
    return false;
}

fn tryProgramAuto(
    alloc: std.mem.Allocator,
    ctx: *context.Context,
    cfg: *const formations.Config,
    inv: *const formations.Inventory,
    smart: ?SmartSpec,
    srows: []const tables.ServantListRow,
    erows: []const tables.EquipListRow,
) bool {
    if (!inv.servants_ready) {
        ctx.log("warn", "本地从者库存未就绪（servant_inventory.json 缺失或 scan_complete=false），无法程序自动组队");
        return false;
    }
    var lineup: formations.OwnedFormation = .{};
    if (!buildAutoLineup(alloc, cfg, inv, smart, srows, erows, &lineup)) {
        ctx.log("warn", "自动组队未找到可用阵容（库存从者不足或数据不可用）");
        return false;
    }
    if (!applyLineupLogged(ctx, formations.smart_slot, &lineup, false)) {
        ctx.log("warn", "程序自动编队应用失败");
        return false;
    }
    const tc = team_mod.cache(ctx);
    tc.formation_slot = formations.smart_slot;
    tc.expected_mystic_code_id = 0;
    return true;
}

fn tryBuiltinAuto(ctx: *context.Context, detect: *detect_mod.Detect) bool {
    return useBuiltinAuto(ctx, detect);
}

/// 在“队伍确认”页（已选好助战后）按任务编队设置准备本场编队。
/// mode:
///   - ""         : 旧行为，直接返回 true（调用方处理旧 team 切换/当前编队）
///   - "specified": 直接指定编队（缺从者 -> error 停机告警）
///   - "smart"    : 攻略编队 -> 回退指定编队 -> 可选自动编队 -> 可选游戏内置自动编队 -> 停机告警
///   - "auto"     : 程序自动编队 -> 可选游戏内置自动编队 -> 停机告警
///   - "builtin"  : 游戏内置自动编队（第 10 栏）-> 停机告警
/// formation_id: 指定/回退编队槽位号 1..9（字符串）
/// smart       : 当前关卡攻略推荐编队（可空；skip=true 时跳过编队写入）
/// fallback_auto / fallback_builtin: 智能/自动链的可选回退开关
pub fn prepareAtFormationPage(
    ctx: *context.Context,
    detect: *detect_mod.Detect,
    mode: []const u8,
    formation_id: []const u8,
    smart: ?SmartSpec,
    fallback_auto: bool,
    fallback_builtin: bool,
) bool {
    if (mode.len == 0) return true;
    const parsed_mode = parseMode(mode) orelse {
        ctx.logf("error", "未知编队方式 '{s}'（支持 specified / smart / auto / builtin），停止任务并告警", .{mode});
        return false;
    };
    if (smart) |sp| {
        if (sp.skip) {
            ctx.log("info", "当前关卡为受限/单挑/强制编队幕间，跳过编队写入（沿用游戏编队）");
            return true;
        }
    }
    const alloc = ctx.deps.allocator;
    const cfg = formations.loadConfig(alloc, ctx.deps.io, null);
    var inv = formations.loadInventory(alloc, ctx.deps.io);
    defer inv.deinit();
    const srows = tables.getServantList();
    const erows = tables.getEquipList();

    switch (parsed_mode) {
        .specified => {
            if (!trySpecified(ctx, detect, &cfg, &inv, srows, erows, formation_id, true)) {
                ctx.log("error", "指定编队不可用或应用失败，停止任务并告警");
                return false;
            }
            return true;
        },
        .smart => {
            // 1) 攻略智能编队（仅在库存就绪且所需从者全部拥有时）
            if (smart) |sp| {
                if (sp.no_support) ctx.log("info", "当前关卡不可使用支援从者：攻略智能编队仅使用自己的从者，助战位留空");
                if (sp.servants.len == 0) {
                    ctx.log("info", "当前关卡攻略未提供智能编队，按回退链继续");
                } else if (!inv.servants_ready) {
                    ctx.log("warn", "本地从者库存未就绪，无法确认攻略智能编队从者，按回退链继续");
                } else {
                    var lineup: formations.OwnedFormation = .{};
                    var support_idx: usize = 2;
                    if (cfg.getConst(formations.smart_slot)) |res| {
                        if (res.supportIndex()) |si| support_idx = si;
                    }
                    lineup.slot = formations.smart_slot;
                    lineup.setName("智能编队");
                    for (&lineup.slots, 0..) |*sl, i| {
                        sl.* = .{};
                        sl.support = (i == support_idx);
                    }
                    var sidx: usize = 0;
                    var missing = false;
                    for (lineup.slots[0..], 0..) |*sl, si| {
                        if (sl.support) continue;
                        if (sidx >= sp.servants.len) break;
                        const raw_id = std.mem.trim(u8, sp.servants[sidx], " \t\r\n");
                        const raw_eq = if (sidx < sp.equips.len) std.mem.trim(u8, sp.equips[sidx], " \t\r\n") else "";
                        sidx += 1;
                        if (raw_id.len == 0) continue;
                        if (!inv.servants.contains(raw_id)) {
                            logMissingServant(ctx, srows, raw_id, "攻略智能编队");
                            missing = true;
                            break;
                        }
                        sl.setServant(raw_id);
                        if (raw_eq.len > 0) {
                            if (inv.equips_ready and !inv.equips.contains(raw_eq)) {
                                ctx.logf("warn", "攻略智能编队槽位 {d} 礼装 ID {s} 未拥有，留空继续", .{ si + 1, raw_eq });
                            } else {
                                sl.setEquip(raw_eq);
                            }
                        }
                    }
                    if (!missing) {
                        if (applyLineupLogged(ctx, formations.smart_slot, &lineup, false)) return true;
                        ctx.log("warn", "攻略智能编队应用失败，继续按回退链尝试");
                    } else {
                        ctx.log("warn", "攻略智能编队缺少对应从者，继续按回退链尝试");
                    }
                }
            } else {
                ctx.log("info", "当前关卡无攻略智能编队，按回退链继续");
            }
            // 2) 回退指定编队（失败不立刻停机，继续按开关尝试后续回退）
            if (formation_id.len > 0) {
                if (parseSlotId(&cfg, formation_id) != null) {
                    if (trySpecified(ctx, detect, &cfg, &inv, srows, erows, formation_id, false)) return true;
                    ctx.logf("warn", "回退指定编队 {s} 不可用或应用失败", .{formation_id});
                } else {
                    ctx.logf("warn", "回退指定编队无效（formation_id='{s}'），跳过", .{formation_id});
                }
            } else {
                ctx.log("warn", "未配置回退指定编队，跳过");
            }
            // 3) 可选：程序自动编队
            if (fallback_auto) {
                if (tryProgramAuto(alloc, ctx, &cfg, &inv, smart, srows, erows)) return true;
                ctx.log("warn", "回退自动编队失败，继续后续回退");
            } else {
                ctx.log("info", "自动编队回退未启用，跳过");
            }
            // 4) 可选：游戏内置自动编队（第 10 栏）
            if (fallback_builtin) {
                if (tryBuiltinAuto(ctx, detect)) return true;
                ctx.log("warn", "游戏内置自动编队回退失败");
            } else {
                ctx.log("info", "游戏内置自动编队回退未启用，跳过");
            }
            ctx.log("error", "智能编队及已启用的回退均失败，停止任务并告警");
            return false;
        },
        .auto => {
            if (tryProgramAuto(alloc, ctx, &cfg, &inv, smart, srows, erows)) return true;
            if (fallback_builtin) {
                if (tryBuiltinAuto(ctx, detect)) return true;
                ctx.log("error", "自动编队失败且游戏内置自动编队回退失败，停止任务并告警");
                return false;
            }
            ctx.log("error", "自动编队失败且未启用游戏内置自动编队回退，停止任务并告警");
            return false;
        },
        .builtin => {
            if (tryBuiltinAuto(ctx, detect)) return true;
            ctx.log("error", "游戏内置自动编队失败，停止任务并告警");
            return false;
        },
    }
}
