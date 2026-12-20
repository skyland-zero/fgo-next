//! FGO team profile state and context-extension helpers.
//! 通用 Context 只提供不透明 user_data；FGO 通过 TaskState 挂载编队画像/苹果上报回调。

const std = @import("std");
const fgo = @import("fgo_next");
const context_mod = fgo.context;

pub const TeamNeed = enum(u8) {
    auto = 0,
    buster_support = 1,
    arts_support = 2,
    quick_support = 3,
    dps = 4,
};

/// 跨界面/跨局共享的编队画像（由队伍确认页或战斗首回合感知写入，供智能助战直选）。
pub const TeamProfile = struct {
    valid: bool = false,
    from_battle: bool = false,
    team_index: i32 = -1,
    primary_color: i8 = -1, // 0=Q, 1=A, 2=B, -1=未知
    servant_ids: [6]i32 = .{ 0, 0, 0, 0, 0, 0 },
    servant_classes: [6]i32 = .{ -1, -1, -1, -1, -1, -1 },
    support_slot: i8 = -1,
    dps_count: u8 = 0,
    meta_support_count: u8 = 0,
    buster_weight: u16 = 0,
    arts_weight: u16 = 0,
    quick_weight: u16 = 0,
    enemy_class: i32 = -1,
    need: TeamNeed = .auto,
    /// 是否已在当前会话内核对过国服「战斗菜单」加速选项（技能确认关/宝具匀速关/缩短消失开）。
    battle_settings_ok: bool = false,
    /// 本场助战是否检测到剧情固定 NPC/客将从者（供全任务触发限编安全策略）。
    forced_npc: bool = false,
    /// 编队确认页识别到的己方从者宝具等级（1..5，0=未读到）与主动技能等级（1..10，0=未知）。
    servant_np_lvs: [6]u8 = .{ 0, 0, 0, 0, 0, 0 },
    servant_skill_lvs: [6][3]u8 = @splat(.{ 0, 0, 0 }),
    /// 已选好友助战的宝具等级与满级技能数（供战斗估算宝具倍率与技能效果）。
    support_np_lv: u8 = 0,
    support_skills_ten: u8 = 0,
    /// 编队确认页自动识别到的御主礼装 ID（0=未识别，禁用御主技能）。
    mystic_code_id: i32 = 0,
    /// 当前运行期激活的软件编队槽位（1..10，0=未知）及期望御主礼装（0=不限）。
    formation_slot: u8 = 0,
    expected_mystic_code_id: i32 = 0,
    /// 热门编队内部推荐的后排换入拐（collection_no，0=自动择优）及最小换人波次（0=自动）。
    swap_prefer_support_id: i32 = 0,
    swap_min_stage: i64 = 0,
};

pub const Hooks = struct {
    ptr: *anyopaque,
    set_team: *const fn (ptr: *anyopaque, profile: *const TeamProfile) void,
    set_apple: *const fn (ptr: *anyopaque, kind: usize, count: i64) void,
};

/// 挂在 Context.user_data 上的 FGO 任务上下文扩展状态。
pub const TaskState = struct {
    hooks: Hooks,
    team_cache: TeamProfile = .{},
};

pub fn state(ctx: *const context_mod.Context) *TaskState {
    const c = @constCast(ctx);
    return @ptrCast(@alignCast(c.user_data.?));
}

/// 当前任务上下文中的编队画像指针（直接读写与旧 `ctx.team_cache` 等价）。
pub fn cache(ctx: *const context_mod.Context) *TeamProfile {
    return &state(ctx).team_cache;
}

pub fn updateProfile(ctx: *context_mod.Context, profile: TeamProfile) void {
    const st = state(ctx);
    st.team_cache = profile;
    st.hooks.set_team(st.hooks.ptr, &st.team_cache);
}

pub fn noteAppleCount(ctx: *const context_mod.Context, kind: usize, count: i64) void {
    const st = state(ctx);
    st.hooks.set_apple(st.hooks.ptr, kind, count);
}
