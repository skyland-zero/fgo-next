//! 操作序列 plan（骨架占位，Phase 3）。
//!
//! 对照：BBChannel 的操作序列 JSON（每页队伍配置：从者技能 1-3、御主技能、换人、
//! 宝具号位、技能释放目标、高级选卡条件、令咒编入序列）与 MaaFgo 的 Chaldea 方案。
//! 项目约定（BBChannel 调查 P0/P3）：序列走 JSON 文件承载，farm 选项 plan 只放文件路径；
//! 多页面编排后置。旧 Go 版对应概念是 farm 的 skills/support JSON 选项（classic 策略），
//! plan 与之统一在 Phase 3 设计时收敛（字段以本文件类型为准，届时对齐旧 Go 测试译本）。

const std = @import("std");
const testing = std.testing;

/// 一回合的操作序列（字段骨架，语义在 Phase 3 对齐 BBC 行为与旧 Go skills 配置）。
pub const TurnPlan = struct {
    /// 从者技能位序列（如 "111222"：第1回合三从者各放技能1），空=不放。
    servant_skills: []const u8 = "",
    /// 御主技能位（如 "QW"），空=不放。
    master_skills: []const u8 = "",
    /// 换人服技能（第三御主技能位），空=不放。
    swap_skill: []const u8 = "",
    /// 宝具号位 1/2/3，0=不放。
    noble_phantasm: i32 = 0,
    /// 选定对象（敌方目标位 6/7/8 或技能目标键），0=不指定。
    target: i32 = 0,
    /// 选卡引用：空=走打分策略（Go 版 ChooseCards/Turn），非空为 BBC 高级条件选卡表达式（后置）。
    cards: []const u8 = "",
};

/// 整场战斗的操作序列：turns[i] 对应第 i+1 回合；超出长度的回合回落默认打分策略。
pub const Plan = struct {
    turns: []const TurnPlan = &.{},
};

/// plan JSON 解析（文件内容 → Plan），Phase 3 实现。
pub fn parsePlanJson(allocator: std.mem.Allocator, text: []const u8) error{NotImplemented}!Plan {
    _ = .{ allocator, text };
    return error.NotImplemented;
}

test "plan 骨架类型" {
    try testing.expectEqual(@as(usize, 0), (Plan{}).turns.len);
    try testing.expectError(error.NotImplemented, parsePlanJson(testing.allocator, "{}"));
}
