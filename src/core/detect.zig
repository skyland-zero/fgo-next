//! 界面判定与感知（Phase 3 切片 3，2026-12-13）。
//!
//! 矩形与阈值逐字平移 FGO-py 的 Detect（fgoDetect.py，1280x720 坐标）。
//! FGO-py 的 rect 为 (x1,y1,x2,y2) 开闭区间语义，这里统一换算为 Rect{x,y,w,h}。
//! 本层只读当前帧（Context.frame），不抓屏——抓屏节奏由 turn/battle  owns。

const std = @import("std");
const context = @import("context.zig");
const vision = @import("../vision.zig");
const templates_mod = @import("../templates.zig");
const tables = @import("../tables.zig");

pub const Rect = vision.Rect;
pub const default_rect = vision.default_rect;

/// 模板命中中心点（全图坐标）。
pub const HitPoint = struct { x: i32, y: i32 };

fn rr(x1: i32, y1: i32, x2: i32, y2: i32) Rect {
    return .{ .x = x1, .y = y1, .w = x2 - x1, .h = y2 - y1 };
}

const ClassTmpl = struct {
    name: []const u8,
    tmpl: vision.Template,
};

pub const Detect = struct {
    ctx: *context.Context,
    /// 敌方阵型：0=横排 3 敌（CN 默认），2=两行 6 敌（FGO-py enemyGird 语义，1 从未启用）。
    enemy_grid: u8 = 0,
    // 死亡监视基线（portrait 区域像素指纹 + 助战标记），setupServantDead 时建立。
    watch_ready: bool = false,
    watch_hash: [3]u64 = .{ 0, 0, 0 },
    watch_friend: [3]bool = .{ false, false, false },
    // 职阶模板缩放缓存（75% 敌方阵型判定 / 125% 场上从者职阶）。
    class_75: ?[]ClassTmpl = null,
    class_125: ?[]ClassTmpl = null,
    // 充能图标小图缓存（77% 缩放，6 敌阵型用；源 CHARGE{i}_SMALL）。
    charge_small: ?[3]vision.Template = null,

    pub fn init(ctx: *context.Context) Detect {
        return .{ .ctx = ctx };
    }

    pub fn deinit(self: *Detect) void {
        if (self.class_75) |list| freeClassList(self.ctx.deps.allocator, list);
        if (self.class_125) |list| freeClassList(self.ctx.deps.allocator, list);
        if (self.charge_small) |*arr| {
            for (arr) |*t| {
                self.ctx.deps.allocator.free(t.rgb);
                self.ctx.deps.allocator.free(t.mask);
            }
        }
        self.* = undefined;
    }

    fn freeClassList(alloc: std.mem.Allocator, list: []ClassTmpl) void {
        for (list) |ct| {
            alloc.free(ct.name);
            alloc.free(ct.tmpl.rgb);
            alloc.free(ct.tmpl.mask);
        }
        alloc.free(list);
    }

    // ---- 基础匹配工具 ----

    fn frame(self: *const Detect) ?*const vision.RgbaImage {
        return self.ctx.frame();
    }

    /// 命名模板在区域内的最佳分数（模板不可用记 +inf）。
    fn score(self: *const Detect, img: *const vision.RgbaImage, name: []const u8, region: Rect) f64 {
        const store = self.ctx.deps.templates orelse return std.math.inf(f64);
        const tmpl = store.load(name) catch return std.math.inf(f64);
        return vision.matchTemplate(img, tmpl, region).score;
    }

    /// 区域内多模板择优（FGO-py _select：argmin 且 < threshold 才算命中）。
    fn selectBest(self: *const Detect, img: *const vision.RgbaImage, names: []const []const u8, region: Rect, threshold: f64) ?usize {
        var best_idx: ?usize = null;
        var best: f64 = std.math.inf(f64);
        for (names, 0..) |n, i| {
            const s = self.score(img, n, region);
            if (s < best) {
                best = s;
                best_idx = i;
            }
        }
        if (best_idx == null or best >= threshold) return null;
        return best_idx;
    }

    fn has(self: *const Detect, name: []const u8, region: Rect, threshold: f64) bool {
        const img = self.frame() orelse return false;
        return self.score(img, name, region) < threshold;
    }

    fn hasDefault(self: *const Detect, name: []const u8, region: Rect) bool {
        return self.has(name, region, 0.05);
    }

    /// 区域内定位命中中心点（全图坐标）。
    pub fn find(self: *const Detect, name: []const u8, region: Rect, threshold: f64) ?HitPoint {
        const img = self.frame() orelse return null;
        const store = self.ctx.deps.templates orelse return null;
        const tmpl = store.load(name) catch return null;
        const c = vision.findCenter(img, tmpl, region, threshold) orelse return null;
        return .{ .x = c.x, .y = c.y };
    }

    /// 矩形平均亮度（仅 RGB 三通道均值，与源 numpy.mean(BGR) 同义；isTerminal/isHouguReady 用）。
    fn meanBrightness(self: *const Detect, region: Rect) f64 {
        const img = self.frame() orelse return 0;
        const sub = vision.crop(self.ctx.deps.allocator, img, region) catch return 0;
        defer self.ctx.deps.allocator.free(sub.pix);
        if (sub.pix.len == 0) return 0;
        var sum: u64 = 0;
        var i: usize = 0;
        while (i + 2 < sub.pix.len) : (i += 4) {
            sum += @as(u64, sub.pix[i]) + @as(u64, sub.pix[i + 1]) + @as(u64, sub.pix[i + 2]);
        }
        const count: f64 = @floatFromInt(sub.pix.len / 4 * 3);
        return @as(f64, @floatFromInt(sum)) / count;
    }

    // ---- 界面判定（FGO-py 同名函数逐项平移） ----

    pub fn isTurnBegin(self: *const Detect) bool {
        return self.hasDefault("attack", rr(1155, 635, 1210, 682));
    }
    pub fn isBattleFinished(self: *const Detect) bool {
        return self.hasDefault("dropitem", rr(110, 30, 264, 76));
    }
    pub fn isBattleDefeated(self: *const Detect) bool {
        return self.hasDefault("defeated", rr(603, 100, 690, 176));
    }
    pub fn isBattleContinue(self: *const Detect) bool {
        return self.hasDefault("battlecontinue", rr(704, 530, 976, 618));
    }
    pub fn isMainInterface(self: *const Detect) bool {
        return self.hasDefault("menu", rr(1104, 613, 1267, 676));
    }
    pub fn isApEmpty(self: *const Detect) bool {
        return self.hasDefault("apempty", rr(522, 582, 758, 652));
    }
    pub fn isBattleFormation(self: *const Detect) bool {
        return self.hasDefault("battlebegin", rr(1070, 632, 1270, 710));
    }
    pub fn isNetworkError(self: *const Detect) bool {
        return self.hasDefault("networkerror", rr(703, 529, 974, 597));
    }
    pub fn isSpecialDropSuspended(self: *const Detect) bool {
        return self.hasDefault("close", rr(6, 14, 28, 68));
    }
    pub fn isSpecialDropRainbowBox(self: *const Detect) bool {
        return self.has("rainbow", rr(957, 2, 990, 40), 0.1);
    }
    pub fn isAddFriend(self: *const Detect) bool {
        return self.hasDefault("addfriend", rr(161, 574, 499, 656));
    }
    pub fn isNoFriend(self: *const Detect) bool {
        return self.hasDefault("nofriend", rr(245, 362, 274, 392));
    }
    pub fn isSkillCastFailed(self: *const Detect) bool {
        return self.hasDefault("skillerror", rr(504, 528, 776, 597));
    }
    pub fn isSkillNone(self: *const Detect) bool {
        return self.hasDefault("cross", rr(1070, 45, 1105, 79)) or
            self.hasDefault("cross", rr(1093, 164, 1126, 196));
    }
    pub fn isTerminal(self: *const Detect) bool {
        return self.meanBrightness(rr(111, 571, 162, 610)) < 100;
    }
    pub fn isChooseFriend(self: *const Detect) bool {
        return self.hasDefault("choosefriend", rr(1189, 190, 1210, 243)) or
            self.hasDefault("choosefriendex", rr(1189, 190, 1210, 243));
    }
    /// pos=前排位 0..2。
    pub fn isServantFriend(self: *const Detect, pos: usize) bool {
        const x = 187 + 318 * @as(i32, @intCast(pos));
        return self.hasDefault("support", rr(x, 394, x + 38, 412));
    }
    /// 第 pos 位第 skill 个从者技能是否可用（冷却中模板 still 在场则不可用）。
    pub fn isSkillReady(self: *const Detect, pos: usize, skill: usize) bool {
        const x = 35 + 318 * @as(i32, @intCast(pos)) + 88 * @as(i32, @intCast(skill));
        return !self.has("still", rr(x, 598, x + 20, 618), 0.2);
    }
    /// 助战选择界面按模板名找人（全列表区，返回中心点）。
    pub fn findFriend(self: *const Detect, template_name: []const u8) ?HitPoint {
        return self.find(template_name, rr(13, 166, 1233, 720), 0.04);
    }
    /// 当前队伍页签号（0 起；teamindex 模板左上角 x / 25）。
    pub fn getTeamIndex(self: *const Detect) ?i32 {
        const img = self.frame() orelse return null;
        const store = self.ctx.deps.templates orelse return null;
        const tmpl = store.load("teamindex") catch return null;
        const r = vision.matchTemplate(img, tmpl, rr(452, 34, 828, 62));
        if (r.score >= 0.05) return null;
        return @divTrunc(r.x - 452, 25);
    }

    // ---- OCR 数值 ----

    fn ocrIntOr(self: *const Detect, region: Rect, fallback: i64) i64 {
        return self.ctx.ocrInt(region) catch fallback;
    }

    pub fn getStage(self: *const Detect) i64 {
        return self.ocrIntOr(rr(884, 14, 902, 37), -1);
    }
    pub fn getStageTotal(self: *const Detect) i64 {
        return self.ocrIntOr(rr(912, 13, 932, 38), -1);
    }
    pub fn getAp(self: *const Detect) i64 {
        return @divTrunc(self.ocrIntOr(rr(236, 664, 323, 684), 0), 1000);
    }
    /// 场上从者 HP（pos 0..2，OCR 失败记 0）。
    pub fn getFieldServantHp(self: *const Detect, pos: usize) i64 {
        const x = 200 + 317 * @as(i32, @intCast(pos));
        return self.ocrIntOr(rr(x, 620, x + 93, 644), 0);
    }
    /// 场上从者 NP 充能（pos 0..2，OCR 失败记 -1〔<100 视为未满，安全侧〕）。
    pub fn getFieldServantNp(self: *const Detect, pos: usize) i64 {
        const x = 220 + 317 * @as(i32, @intCast(pos));
        return self.ocrIntOr(rr(x, 655, x + 51, 680), -1);
    }

    // ---- 卡牌感知 ----

    /// 五张手卡颜色（0=Arts 1=Quick 2=Buster；无命中项回落 0）。
    pub fn getCardColor(self: *const Detect) [5]u8 {
        var out = [_]u8{ 0, 0, 0, 0, 0 };
        const img = self.frame() orelse return out;
        for (&out, 0..) |*v, i| {
            const x = 80 + 257 * @as(i32, @intCast(i));
            if (self.selectBest(img, &.{ "arts", "quick", "buster" }, rr(x, 537, x + 51, 581), 0.2)) |idx| {
                v.* = @intCast(idx);
            }
        }
        return out;
    }

    /// 暴击星数 0..10（模板序 CRITICAL1..9,0 的下标 +1；无命中记 0）。
    pub fn getCardCriticalRate(self: *const Detect) [5]u8 {
        var out = [_]u8{ 0, 0, 0, 0, 0 };
        const img = self.frame() orelse return out;
        const names = [_][]const u8{ "critical1", "critical2", "critical3", "critical4", "critical5", "critical6", "critical7", "critical8", "critical9", "critical0" };
        for (&out, 0..) |*v, i| {
            const x = 76 + 257 * @as(i32, @intCast(i));
            if (self.selectBest(img, &names, rr(x, 350, x + 37, 405), 0.06)) |idx| {
                v.* = @intCast(idx + 1);
            }
        }
        return out;
    }

    /// 相性 0=普通 1=弱点 2=抗性（前 5 手卡 + 后 3 宝具位）。
    pub fn getCardResist(self: *const Detect) [8]u8 {
        var out: [8]u8 = @splat(0);
        const img = self.frame() orelse return out;
        for (&out, 0..) |*v, i| {
            const region: Rect = if (i < 5)
                rr(180 + 257 * @as(i32, @intCast(i)), 318, 180 + 257 * @as(i32, @intCast(i)) + 46, 417)
            else
                rr(-695 + 232 * @as(i32, @intCast(i)), 54, -649 + 232 * @as(i32, @intCast(i)), 117);
            if (self.selectBest(img, &.{ "weak", "resist" }, region, 0.2)) |idx| {
                v.* = @intCast(idx + 1); // weak→1, resist→2
            }
        }
        return out;
    }

    /// 封印态（角色封印或技能封印图标）。
    pub fn isCardSealed(self: *const Detect) [5]bool {
        var out: [5]bool = @splat(false);
        for (&out, 0..) |*v, i| {
            const x = 76 + 257 * @as(i32, @intCast(i));
            const y = 44 + 257 * @as(i32, @intCast(i));
            v.* = self.has("charasealed", rr(x, 479, x + 149, 533), 0.3) or
                self.has("cardsealedarts", rr(y, 492, y + 24, 528), 0.14) or
                self.has("cardsealedquick", rr(y, 492, y + 24, 528), 0.14) or
                self.has("cardsealedbuster", rr(y, 492, y + 24, 528), 0.14);
        }
        return out;
    }

    /// 手卡归属分组（头像条纹互匹配聚类，FGO-py getCardGroup 原算法）：
    /// 第 i 张卡的 (113+257i,460)-(144+257i,472) 条纹作模板，
    /// 在被比卡的 (106+257item,440)-(150+257item,492) 区内找 <0.025 同簇；组号按发现序。
    pub fn getCardGroup(self: *const Detect) [5]u8 {
        var result = [_]u8{ 255, 255, 255, 255, 255 };
        const img = self.frame() orelse return result;
        const alloc = self.ctx.deps.allocator;
        var universe = [_]bool{ true, true, true, true, true };
        var remaining: usize = 5;
        var group_idx: u8 = 0;
        while (remaining > 0) {
            var item: usize = 0;
            while (!universe[item]) : (item += 1) {}
            const strip_rect = rr(113 + 257 * @as(i32, @intCast(item)), 460, 144 + 257 * @as(i32, @intCast(item)), 472);
            var strip = vision.crop(alloc, img, strip_rect) catch return result;
            var tmpl = vision.makeTemplate(alloc, &strip, "") catch {
                strip.deinit(alloc);
                return result;
            };
            strip.deinit(alloc);
            tmpl.sum_sq = vision.Template.computeSumSq(&tmpl);
            // 按原算法逐个尝试同簇合并（条纹来自 item，在 item 区内含自身必中）：
            var j: usize = 0;
            while (j < 5) : (j += 1) {
                if (!universe[j]) continue;
                const s = vision.matchTemplate(img, &tmpl, rr(106 + 257 * @as(i32, @intCast(j)), 440, 150 + 257 * @as(i32, @intCast(j)), 492)).score;
                if (s < 0.025) {
                    result[j] = group_idx;
                    universe[j] = false;
                    remaining -= 1;
                }
            }
            alloc.free(tmpl.rgb);
            alloc.free(tmpl.mask);
            group_idx += 1;
        }
        return result;
    }

    /// 宝具可释放判定（源：封印模板缺席 + 充能条亮度 > 55；单帧版，见注记）。
    pub fn isHouguReady(self: *const Detect) [3]bool {
        var out = [_]bool{ false, false, false };
        for (&out, 0..) |*v, i| {
            const x = 313 + 231 * @as(i32, @intCast(i));
            const sealed = self.has("hougusealed", rr(x, 172, x + 202, 258), 0.52) or
                self.has("charasealed", rr(x, 172, x + 202, 258), 0.52);
            const bx = 144 + 319 * @as(i32, @intCast(i));
            v.* = !sealed and self.meanBrightness(rr(bx, 679, bx + 12, 684)) > 55;
        }
        return out;
    }

    /// 技能选人对话框的目标列中心（全图 x 坐标）：cross 图标在场时数列高亮列组
    /// （膨胀合并间隔 <66 的亮列组），每组中心即一个可选目标的点击 x。
    /// 点击方把中心与对话框纵带中心组合成点（识别驱动，禁写死点位）。
    pub fn getSkillTargetColumns(self: *const Detect, out_centers: []i32) usize {
        if (!self.hasDefault("cross", rr(980, 0, 1280, 300))) return 0;
        const img = self.frame() orelse return 0;
        const alloc = self.ctx.deps.allocator;
        const band = rr(306, 320, 973, 547);
        var sub = vision.crop(alloc, img, band) catch return 0;
        defer sub.deinit(alloc);
        const w: usize = sub.width;
        const h: usize = sub.height;
        var col_any = alloc.alloc(bool, w) catch return 0;
        defer alloc.free(col_any);
        @memset(col_any, false);
        var y: usize = 0;
        while (y < h) : (y += 1) {
            var x: usize = 0;
            while (x < w) : (x += 1) {
                if (col_any[x]) continue;
                const i = (y * w + x) * 4;
                const m = @max(sub.pix[i], @max(sub.pix[i + 1], sub.pix[i + 2]));
                if (m > 67) col_any[x] = true;
            }
        }
        var groups: usize = 0;
        var in_group = false;
        var gap: usize = 0;
        var group_start: usize = 0;
        var group_end: usize = 0;
        for (col_any, 0..) |c, x| {
            if (c) {
                if (!in_group) {
                    in_group = true;
                    group_start = x;
                }
                group_end = x;
                gap = 0;
            } else if (in_group) {
                gap += 1;
                if (gap >= 66) {
                    if (groups < out_centers.len) {
                        out_centers[groups] = band.x + @as(i32, @intCast((group_start + group_end) / 2));
                    }
                    groups += 1;
                    in_group = false;
                }
            }
        }
        if (in_group and groups < out_centers.len) {
            out_centers[groups] = band.x + @as(i32, @intCast((group_start + group_end) / 2));
            groups += 1;
        }
        return groups;
    }

    /// 技能选人对话框的目标数（列组计数）。
    pub fn getSkillTargetCount(self: *const Detect) u8 {
        var buf: [16]i32 = undefined;
        return @intCast(self.getSkillTargetColumns(&buf));
    }

    // ---- 敌方 ----

    /// 构建缩放职阶模板缓存（scale 为 0.75 或 1.25）；条目自持 name 副本，
    /// 与 freeClassList 对称释放。
    fn classCache(self: *Detect, scale: f64) ?[]ClassTmpl {
        const alloc = self.ctx.deps.allocator;
        const store = self.ctx.deps.templates orelse return null;
        const names = store.names("class") catch return null;
        defer templates_mod.freeNames(alloc, names);
        var list: std.ArrayList(ClassTmpl) = .empty;
        errdefer {
            for (list.items) |ct| {
                alloc.free(ct.name);
                alloc.free(ct.tmpl.rgb);
                alloc.free(ct.tmpl.mask);
            }
            list.deinit(alloc);
        }
        for (names) |name| {
            var raw = store.loadImage(name) catch continue;
            const tw: u32 = @max(1, @as(u32, @intFromFloat(@round(@as(f64, @floatFromInt(raw.width)) * scale))));
            const th: u32 = @max(1, @as(u32, @intFromFloat(@round(@as(f64, @floatFromInt(raw.height)) * scale))));
            var scaled = vision.resize(alloc, &raw, tw, th) catch {
                raw.deinit(alloc);
                continue;
            };
            raw.deinit(alloc);
            const tmpl = vision.makeTemplate(alloc, &scaled, name) catch {
                scaled.deinit(alloc);
                continue;
            };
            scaled.deinit(alloc);
            const owned_name = alloc.dupe(u8, name) catch {
                alloc.free(tmpl.rgb);
                alloc.free(tmpl.mask);
                continue;
            };
            list.append(alloc, .{ .name = owned_name, .tmpl = tmpl }) catch {
                alloc.free(owned_name);
                alloc.free(tmpl.rgb);
                alloc.free(tmpl.mask);
                continue;
            };
        }
        return list.toOwnedSlice(alloc) catch return null;
    }

    fn classIdOf(name: []const u8) ?i32 {
        const dash = std.mem.indexOfScalar(u8, name, '-') orelse return null;
        return std.fmt.parseInt(i32, name[0..dash], 10) catch null;
    }

    /// 职阶判定（缩放档 75 或 125；无命中返回 null）。pos 为该档对应的槽位下标语义调用方给出 region。
    fn selectClass(self: *Detect, scaled125: bool, region: Rect) ?i32 {
        const alloc = self.ctx.deps.allocator;
        const cache: *?[]ClassTmpl = if (scaled125) &self.class_125 else &self.class_75;
        if (cache.* == null) {
            cache.* = self.classCache(if (scaled125) 1.25 else 0.75);
        }
        const list = cache.* orelse return null;
        const img = self.frame() orelse return null;
        var best_idx: ?usize = null;
        var best: f64 = std.math.inf(f64);
        for (list, 0..) |ct, i| {
            const s = vision.matchTemplate(img, &ct.tmpl, region).score;
            if (s < best) {
                best = s;
                best_idx = i;
            }
        }
        _ = alloc;
        if (best_idx == null or best >= 0.2) return null;
        return classIdOf(list[best_idx.?].name);
    }

    /// 阵型判定：三敌横排顶栏出现职阶图标 → 6 敌两行（grid=2），否则 grid=0。
    pub fn setupEnemyGrid(self: *Detect) u8 {
        for (0..3) |i| {
            const x = 110 + 200 * @as(i32, @intCast(i));
            if (self.selectClass(false, rr(x, 1, x + 63, 48)) != null) {
                self.enemy_grid = 2;
                return self.enemy_grid;
            }
        }
        self.enemy_grid = 0;
        return self.enemy_grid;
    }

    /// 敌方 HP（pos 0..5；grid0 仅前 3 位有效，其余记 0；OCR 失败记 0）。
    pub fn getEnemyHp(self: *const Detect, pos: usize) i64 {
        if (self.enemy_grid == 2) {
            const x: i32 = 190 + @as(i32, @intCast(pos % 3)) * 200 - @as(i32, @intCast(pos / 3)) * 100;
            const y: i32 = 28 + @as(i32, @intCast(pos / 3)) * 99;
            return self.ocrIntOr(rr(x, y, x + 97, y + 25), 0);
        }
        if (pos > 2) return 0;
        const x: i32 = 100 + 250 * @as(i32, @intCast(pos));
        return self.ocrIntOr(rr(x, 40, x + 122, 65), 0);
    }

    pub fn getEnemyHpAll(self: *const Detect) [6]i64 {
        var out: [6]i64 = @splat(0);
        for (&out, 0..) |*v, i| v.* = self.getEnemyHp(i);
        return out;
    }

    /// 充能图标计数（结果矩阵 <0.1 的连通域数，4-连通；源 _count 语义）。
    fn countComponents(self: *const Detect, img: *const vision.RgbaImage, tmpl: *const vision.Template, region: Rect) usize {
        const alloc = self.ctx.deps.allocator;
        if (tmpl.width == 0 or region.w < @as(i32, @intCast(tmpl.width)) or region.h < @as(i32, @intCast(tmpl.height))) return 0;
        const gw: usize = @intCast(region.w - @as(i32, @intCast(tmpl.width)) + 1);
        const gh: usize = @intCast(region.h - @as(i32, @intCast(tmpl.height)) + 1);
        const grid = alloc.alloc(bool, gw * gh) catch return 0;
        defer alloc.free(grid);
        var gy: usize = 0;
        while (gy < gh) : (gy += 1) {
            var gx: usize = 0;
            while (gx < gw) : (gx += 1) {
                const s = vision.matchScoreAt(img, tmpl, region.x + @as(i32, @intCast(gx)), region.y + @as(i32, @intCast(gy)));
                grid[gy * gw + gx] = s < 0.1;
            }
        }
        var seen = alloc.alloc(bool, gw * gh) catch return 0;
        defer alloc.free(seen);
        @memset(seen, false);
        var components: usize = 0;
        var stack: std.ArrayList(usize) = .empty;
        defer stack.deinit(alloc);
        for (grid, 0..) |on, idx| {
            if (!on or seen[idx]) continue;
            components += 1;
            stack.clearRetainingCapacity();
            stack.append(alloc, idx) catch return components;
            seen[idx] = true;
            while (stack.pop()) |cur| {
                const cx = cur % gw;
                const cy = cur / gw;
                const neigh = [_]struct { dx: i64, dy: i64 }{
                    .{ .dx = 1, .dy = 0 }, .{ .dx = -1, .dy = 0 },
                    .{ .dx = 0, .dy = 1 }, .{ .dx = 0, .dy = -1 },
                };
                for (neigh) |n| {
                    const nx = @as(i64, @intCast(cx)) + n.dx;
                    const ny = @as(i64, @intCast(cy)) + n.dy;
                    if (nx < 0 or ny < 0 or nx >= @as(i64, @intCast(gw)) or ny >= @as(i64, @intCast(gh))) continue;
                    const ni: usize = @intCast(@as(usize, @intCast(@as(u64, @intCast(ny)))) * gw + @as(usize, @intCast(@as(u64, @intCast(nx)))));
                    if (grid[ni] and !seen[ni]) {
                        seen[ni] = true;
                        stack.append(alloc, ni) catch continue;
                    }
                }
            }
        }
        return components;
    }

    fn chargeSmall(self: *Detect) ?*[3]vision.Template {
        if (self.charge_small != null) return &self.charge_small.?;
        const alloc = self.ctx.deps.allocator;
        const store = self.ctx.deps.templates orelse return null;
        var arr: [3]vision.Template = undefined;
        for (0..3) |i| {
            var name_buf: [24]u8 = undefined;
            const name = std.fmt.bufPrint(&name_buf, "charge{d}", .{i}) catch return null;
            var raw = store.loadImage(name) catch return null;
            defer raw.deinit(alloc);
            const tw: u32 = @max(1, @as(u32, @intFromFloat(@round(@as(f64, @floatFromInt(raw.width)) * 0.77))));
            const th: u32 = @max(1, @as(u32, @intFromFloat(@round(@as(f64, @floatFromInt(raw.height)) * 0.77))));
            var scaled = vision.resize(alloc, &raw, tw, th) catch return null;
            defer scaled.deinit(alloc);
            arr[i] = vision.makeTemplate(alloc, &scaled, "") catch return null;
        }
        self.charge_small = arr;
        return &self.charge_small.?;
    }

    /// 敌方充能计数 (a,b] 形如源 getEnemyNp 返回：charge2>0 时 (c2,c2)，
    /// 否则 (c1, c0+c1)。判满充条件为 b>0 and a==b。
    pub fn getEnemyNp(self: *Detect, pos: usize) [2]i32 {
        const img = self.frame() orelse return .{ 0, 0 };
        const store = self.ctx.deps.templates orelse return .{ 0, 0 };
        if (self.enemy_grid == 2) {
            const small = self.chargeSmall() orelse return .{ 0, 0 };
            const x: i32 = 231 + @as(i32, @intCast(pos % 3)) * 200 - @as(i32, @intCast(pos / 3)) * 100;
            const y: i32 = 49 + @as(i32, @intCast(pos / 3)) * 99;
            const region = rr(x, y, x + 80, y + 23);
            const c2: i32 = @intCast(self.countComponents(img, &small[2], region));
            if (c2 > 0) return .{ c2, c2 };
            const c1: i32 = @intCast(self.countComponents(img, &small[1], region));
            const c0: i32 = @intCast(self.countComponents(img, &small[0], region));
            return .{ c1, c0 + c1 };
        }
        if (pos > 2) return .{ 0, 0 };
        const x: i32 = 160 + 250 * @as(i32, @intCast(pos));
        const region = rr(x, 67, x + 90, 88);
        var counts = [_]i32{ 0, 0, 0 };
        for (0..3) |i| {
            var name_buf: [24]u8 = undefined;
            const name = std.fmt.bufPrint(&name_buf, "charge{d}", .{i}) catch continue;
            const tmpl = store.load(name) catch continue;
            counts[i] = @intCast(self.countComponents(img, tmpl, region));
        }
        if (counts[2] > 0) return .{ counts[2], counts[2] };
        return .{ counts[1], counts[0] + counts[1] };
    }

    /// 卡面从者槽位归属（hint 为前排三位从者 id；每张卡在三者头像中取 argmin 槽位）。
    /// 供 Turn 的 group8 计算（源 getCardServant + id→槽位映射）。
    pub fn getCardServantSlot(self: *const Detect, hint: [3]i32) [5]u8 {
        var out = [_]u8{ 0, 0, 0, 0, 0 };
        const img = self.frame() orelse return out;
        const alloc = self.ctx.deps.allocator;
        const store = self.ctx.deps.templates orelse return out;
        var crop = vision.crop(alloc, img, rr(76, 431, 113, 498)) catch return out;
        defer crop.deinit(alloc);
        for (&out, 0..) |*slot, i| {
            const x = 76 + 257 * @as(i32, @intCast(i));
            if (i > 0) {
                crop.deinit(alloc);
                crop = vision.crop(alloc, img, rr(x, 431, x + 108, 498)) catch return out;
            }
            var best: f64 = std.math.inf(f64);
            var best_slot: u8 = 0;
            for (hint, 0..) |sid, s| {
                if (sid == 0) continue;
                var name_buf: [48]u8 = undefined;
                const name = std.fmt.bufPrint(&name_buf, "servant_face/f_{d}", .{sid}) catch continue;
                const tmpl = store.load(name) catch continue;
                const sc = vision.matchTemplate(&crop, tmpl, default_rect).score;
                if (sc < best) {
                    best = sc;
                    best_slot = @intCast(s);
                }
            }
            slot.* = best_slot;
        }
        return out;
    }

    /// 场上第 pos 位从者的职阶（125% 档模板；无命中 null）。
    pub fn getFieldServantClassRank(self: *Detect, pos: usize) ?i32 {
        const x = 13 + 318 * @as(i32, @intCast(pos));
        return self.selectClass(true, rr(x, 618, x + 104, 702));
    }

    /// 场上第 pos 位从者身份（职阶过滤候选后头像匹配 argmin；无候选记 0）。
    pub fn getFieldServantId(self: *Detect, pos: usize, rows: []const tables.ServantRow) i32 {
        const cls = self.getFieldServantClassRank(pos) orelse return 0;
        const img = self.frame() orelse return 0;
        const alloc = self.ctx.deps.allocator;
        const store = self.ctx.deps.templates orelse return 0;
        var crop = vision.crop(alloc, img, rr(120 + 318 * @as(i32, @intCast(pos)), 421, 207 + 318 * @as(i32, @intCast(pos)), 490)) catch return 0;
        defer crop.deinit(alloc);
        var cand_buf: [600]i32 = undefined;
        const n = tables.classServantIds(rows, cls, &cand_buf);
        var best_id: i32 = 0;
        var best: f64 = std.math.inf(f64);
        var i: usize = 0;
        while (i < n) : (i += 1) {
            var name_buf: [64]u8 = undefined;
            const name = std.fmt.bufPrint(&name_buf, "servant_face/f_{d}", .{cand_buf[i]}) catch continue;
            const tmpl = store.load(name) catch continue;
            const s = vision.matchTemplate(&crop, tmpl, default_rect).score;
            if (s < best) {
                best = s;
                best_id = cand_buf[i];
            }
        }
        return best_id;
    }

    // ---- 死亡/abandon 监视（头像指纹 + 助战标记变化） ----

    fn portraitHash(self: *const Detect, pos: usize) u64 {
        const img = self.frame() orelse return 0;
        const x0: usize = 130 + 318 * pos;
        const y0: usize = 426;
        const x1: usize = 197 + 318 * pos;
        const y1: usize = 494;
        var h: u64 = 1469598103934665603;
        var y: usize = y0;
        while (y < y1) : (y += 5) {
            var x: usize = x0;
            while (x < x1) : (x += 5) {
                if (x >= img.width or y >= img.height) break;
                const i = (y * img.width + x) * 4;
                h ^= @as(u64, img.pix[i]) +% (@as(u64, img.pix[i + 1]) << 8) +% (@as(u64, img.pix[i + 2]) << 16);
                h *%= 1099511628211;
            }
        }
        return h;
    }

    pub fn setupServantDead(self: *Detect, friend: [3]bool) void {
        for (0..3) |i| {
            self.watch_hash[i] = self.portraitHash(i);
            self.watch_friend[i] = friend[i];
        }
        self.watch_ready = true;
    }

    /// 第 pos 位是否已阵亡（头像指纹或助战标记变化）。friend 参数为本回合实时助战判定，
    /// 与 setup 时基线比较（源语义：portrait 变化或 friend 标记变化任一即判死）。
    pub fn isServantDead(self: *Detect, pos: usize, friend_now: bool) bool {
        if (!self.watch_ready) return false;
        return self.portraitHash(pos) != self.watch_hash[pos] or friend_now != self.watch_friend[pos];
    }

    // ---- 测试辅助：供 turn 的贴图场景复用（同文件测试）
};

test "detect 判定矩形与原 FGO-py 一致（isTurnBegin 区）" {
    const r = rr(1155, 635, 1210, 682);
    try std.testing.expectEqual(@as(i32, 1155), r.x);
    try std.testing.expectEqual(@as(i32, 635), r.y);
    try std.testing.expectEqual(@as(i32, 55), r.w);
    try std.testing.expectEqual(@as(i32, 47), r.h);
    try std.testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 1280, .h = 720 }, default_rect);
}

test "isTurnBegin 命中与未命中" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "../fgo-go/assets/templates");
    defer store.deinit();
    store.region = "cn";

    var token: context.CancelToken = .{};
    var ctx = context.Context.init(.{ .allocator = alloc, .io = std.testing.io, .templates = &store, .token = &token });
    defer ctx.deinit();
    var detect = Detect.init(&ctx);
    defer detect.deinit();

    const buildFrame = struct {
        fn call(a: std.mem.Allocator, s: *templates_mod.TemplateStore, atx: i32, aty: i32) !vision.RgbaImage {
            const pix = try a.alloc(u8, 1280 * 720 * 4);
            var y: u32 = 0;
            while (y < 720) : (y += 1) {
                var x: u32 = 0;
                while (x < 1280) : (x += 1) {
                    const i = (@as(usize, y) * 1280 + x) * 4;
                    pix[i] = @intCast(x % 251);
                    pix[i + 1] = @intCast(y % 241);
                    pix[i + 2] = @intCast((x + y) % 239);
                    pix[i + 3] = 255;
                }
            }
            var tmpl_img = s.loadImage("attack") catch |err| {
                a.free(pix);
                return err;
            };
            defer tmpl_img.deinit(a);
            var py: u32 = 0;
            while (py < tmpl_img.height) : (py += 1) {
                var px: u32 = 0;
                while (px < tmpl_img.width) : (px += 1) {
                    const si = (@as(usize, py) * tmpl_img.width + px) * 4;
                    if (tmpl_img.pix[si + 3] < 128) continue;
                    const di = (@as(usize, @intCast(aty + @as(i32, @intCast(py)))) * 1280 + @as(usize, @intCast(atx + @as(i32, @intCast(px))))) * 4;
                    pix[di] = tmpl_img.pix[si];
                    pix[di + 1] = tmpl_img.pix[si + 1];
                    pix[di + 2] = tmpl_img.pix[si + 2];
                    pix[di + 3] = 255;
                }
            }
            return .{ .width = 1280, .height = 720, .pix = pix };
        }
    };

    var frame_hit = buildFrame.call(alloc, &store, 1157, 637) catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    ctx.frame_img = frame_hit;
    frame_hit = undefined;
    try std.testing.expect(detect.isTurnBegin());

    var frame_miss = buildFrame.call(alloc, &store, 10, 10) catch |err| {
        if (err == error.FileNotFound) return error.SkipZigTest;
        return err;
    };
    if (ctx.frame_img) |*old| old.deinit(alloc);
    ctx.frame_img = frame_miss;
    frame_miss = undefined;
    try std.testing.expect(!detect.isTurnBegin());
}

// ---- 合成画面测试辅助（确定性底纹 + 贴图） ----

fn testPatternFrame(alloc: std.mem.Allocator) !vision.RgbaImage {
    const pix = try alloc.alloc(u8, 1280 * 720 * 4);
    var y: u32 = 0;
    while (y < 720) : (y += 1) {
        var x: u32 = 0;
        while (x < 1280) : (x += 1) {
            const i = (@as(usize, y) * 1280 + x) * 4;
            // 确定性伪随机噪声（避免平滑渐变对封印类模板的宽松阈值误命中）。
            const h1: u32 = (x *% 374761393 +% y *% 668265263) ^ ((x *% 2246822519) ^ (y *% 3266489917));
            pix[i] = @intCast((h1 >> 13) & 0xff);
            pix[i + 1] = @intCast((h1 >> 5) & 0xff);
            pix[i + 2] = @intCast(h1 & 0xff);
            pix[i + 3] = 255;
        }
    }
    return .{ .width = 1280, .height = 720, .pix = pix };
}

fn pasteImage(frame: *vision.RgbaImage, img: *const vision.RgbaImage, atx: i32, aty: i32) void {
    var py: u32 = 0;
    while (py < img.height) : (py += 1) {
        var px: u32 = 0;
        while (px < img.width) : (px += 1) {
            const si = (@as(usize, py) * img.width + px) * 4;
            if (img.pix[si + 3] < 128) continue;
            const dx = atx + @as(i32, @intCast(px));
            const dy = aty + @as(i32, @intCast(py));
            if (dx < 0 or dy < 0 or dx >= @as(i32, @intCast(frame.width)) or dy >= @as(i32, @intCast(frame.height))) continue;
            const di = (@as(usize, @intCast(@as(u32, @intCast(dy)))) * frame.width + @as(usize, @intCast(@as(u32, @intCast(dx))))) * 4;
            frame.pix[di] = img.pix[si];
            frame.pix[di + 1] = img.pix[si + 1];
            frame.pix[di + 2] = img.pix[si + 2];
            frame.pix[di + 3] = 255;
        }
    }
}

fn fillRect(frame: *vision.RgbaImage, region: Rect, rgb: [3]u8) void {
    var y: i32 = region.y;
    while (y < region.y + region.h) : (y += 1) {
        var x: i32 = region.x;
        while (x < region.x + region.w) : (x += 1) {
            if (x < 0 or y < 0 or x >= @as(i32, @intCast(frame.width)) or y >= @as(i32, @intCast(frame.height))) continue;
            const i = (@as(usize, @intCast(@as(u32, @intCast(y)))) * frame.width + @as(usize, @intCast(@as(u32, @intCast(x))))) * 4;
            frame.pix[i] = rgb[0];
            frame.pix[i + 1] = rgb[1];
            frame.pix[i + 2] = rgb[2];
            frame.pix[i + 3] = 255;
        }
    }
}

fn setupDetectFrame(alloc: std.mem.Allocator, store: *templates_mod.TemplateStore, ctx: *context.Context) void {
    _ = store;
    if (ctx.frame_img) |*old| old.deinit(alloc);
    ctx.frame_img = testPatternFrame(alloc) catch return;
}

test "getCardColor 解码贴图卡色" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "../fgo-go/assets/templates");
    defer store.deinit();
    store.region = "cn";
    var token: context.CancelToken = .{};
    var ctx = context.Context.init(.{ .allocator = alloc, .io = std.testing.io, .templates = &store, .token = &token });
    defer ctx.deinit();
    var detect = Detect.init(&ctx);
    defer detect.deinit();
    setupDetectFrame(alloc, &store, &ctx);
    const frame = &ctx.frame_img.?;

    const names = [_][]const u8{ "arts", "quick", "buster" };
    for (names, 0..) |nm, i| {
        var img = store.loadImage(nm) catch return error.SkipZigTest;
        defer img.deinit(alloc);
        // 模板原生尺寸（35x20）直接贴入判定区，匹配应精确命中。
        pasteImage(frame, &img, 80 + 257 * @as(i32, @intCast(i)), 537);
    }
    const colors = detect.getCardColor();
    try std.testing.expectEqual(@as(u8, 0), colors[0]);
    try std.testing.expectEqual(@as(u8, 1), colors[1]);
    try std.testing.expectEqual(@as(u8, 2), colors[2]);
}

test "getCardGroup 同头像条纹聚类" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "../fgo-go/assets/templates");
    defer store.deinit();
    var token: context.CancelToken = .{};
    var ctx = context.Context.init(.{ .allocator = alloc, .io = std.testing.io, .templates = &store, .token = &token });
    defer ctx.deinit();
    var detect = Detect.init(&ctx);
    defer detect.deinit();
    setupDetectFrame(alloc, &store, &ctx);
    const frame = &ctx.frame_img.?;
    // 卡 0、2 同色条纹；1、3、4 另一色条纹。
    for (0..5) |i| {
        const col: [3]u8 = if (i == 0 or i == 2) .{ 200, 30, 30 } else .{ 30, 30, 200 };
        fillRect(frame, rr(113 + 257 * @as(i32, @intCast(i)), 460, 144 + 257 * @as(i32, @intCast(i)), 472), col);
    }
    const g = detect.getCardGroup();
    try std.testing.expectEqual(g[0], g[2]);
    try std.testing.expectEqual(g[1], g[3]);
    try std.testing.expectEqual(g[1], g[4]);
    try std.testing.expect(g[0] != g[1]);
}

test "isSkillReady 与 isHouguReady 合成画面" {
    const alloc = std.testing.allocator;
    var store = templates_mod.TemplateStore.init(alloc, std.testing.io, "../fgo-go/assets/templates");
    defer store.deinit();
    store.region = "cn";
    var token: context.CancelToken = .{};
    var ctx = context.Context.init(.{ .allocator = alloc, .io = std.testing.io, .templates = &store, .token = &token });
    defer ctx.deinit();
    var detect = Detect.init(&ctx);
    defer detect.deinit();
    setupDetectFrame(alloc, &store, &ctx);
    const frame = &ctx.frame_img.?;

    var still = store.loadImage("still") catch return error.SkipZigTest;
    defer still.deinit(alloc);
    pasteImage(frame, &still, 35, 598);
    try std.testing.expect(!detect.isSkillReady(0, 0));
    try std.testing.expect(detect.isSkillReady(0, 1));

    fillRect(frame, rr(144, 679, 156, 684), .{ 255, 255, 255 });
    fillRect(frame, rr(144 + 319, 679, 156 + 319, 684), .{ 0, 0, 0 });
    const ready = detect.isHouguReady();
    try std.testing.expect(ready[0]);
    try std.testing.expect(!ready[1]);
}
