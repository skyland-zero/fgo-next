//! FGO 游戏逻辑模块根：供 FGO native 注册/扩展与开发工具引用。

pub const battle = @import("battle.zig");
pub const battle_belief = @import("battle_belief.zig");
pub const battle_planner = @import("battle_planner.zig");
pub const battlemeta = @import("battlemeta.zig");
pub const card = @import("card.zig");
pub const detect = @import("detect.zig");
pub const detect_interlude = @import("detect_interlude.zig");
pub const equip_face = @import("equip_face.zig");
pub const formation = @import("formation.zig");
pub const formation_presets = @import("formation_presets.zig");
pub const formation_ui = @import("formation_ui.zig");
pub const formations = @import("formations.zig");
pub const strategy_types = @import("strategy_types.zig");
pub const strategy_runtime = @import("strategy_runtime.zig");
pub const keys = @import("keys.zig");
pub const list_scale = @import("list_scale.zig");
pub const mystic_code = @import("mystic_code.zig");
pub const nav_atlas = @import("nav_atlas.zig");
pub const nav_world = @import("nav_world.zig");
pub const plan = @import("plan.zig");
pub const presets = @import("presets.zig");
pub const scrollbar = @import("scrollbar.zig");
pub const servant_detail = @import("servant_detail.zig");
pub const servant_engine = @import("servant_engine.zig");
pub const servant_face = @import("servant_face.zig");
pub const support = @import("support.zig");
pub const tables = @import("tables.zig");
pub const team = @import("team.zig");
pub const task_enhance = @import("task_enhance.zig");
pub const task_farm = @import("task_farm.zig");
pub const task_interlude = @import("task_interlude.zig");
pub const task_misc = @import("task_misc.zig");
pub const task_scan = @import("task_scan.zig");
pub const turn = @import("turn.zig");

pub const battle_tests = @import("battle_tests.zig");
