//! FGO 游戏逻辑模块根：供 FGO native 注册/扩展与开发工具引用。

pub const asset_pack = @import("asset_pack.zig");
pub const battle_directive = @import("battle_directive.zig");
pub const battle_plan_json = @import("battle_plan_json.zig");
pub const battle_runner = @import("battle_runner.zig");
pub const battlemeta = @import("battlemeta.zig");
pub const detect = @import("detect.zig");
pub const detect_interlude = @import("detect_interlude.zig");
pub const equip_face = @import("equip_face.zig");
pub const equip_packs = @import("equip_packs.zig");
pub const feature_pack = @import("feature_pack.zig");
pub const formation = @import("formation.zig");
pub const formation_presets = @import("formation_presets.zig");
pub const formation_ui = @import("formation_ui.zig");
pub const formations = @import("formations.zig");
pub const keys = @import("keys.zig");
pub const lua_engine = @import("lua_engine.zig");
pub const lua_host = @import("lua_host.zig");
pub const list_scale = @import("list_scale.zig");
pub const mystic_code = @import("mystic_code.zig");
pub const nav_atlas = @import("nav_atlas.zig");
pub const nav_world = @import("nav_world.zig");
pub const presets = @import("presets.zig");
pub const scrollbar = @import("scrollbar.zig");
pub const servant_detail = @import("servant_detail.zig");
pub const servant_engine = @import("servant_engine.zig");
pub const servant_face = @import("servant_face.zig");
pub const support = @import("support.zig");
pub const tables = @import("tables.zig");
pub const team = @import("team.zig");
pub const task_enhance = @import("task_enhance.zig");
pub const task_misc = @import("task_misc.zig");
pub const task_scan = @import("task_scan.zig");

pub const battle_tests = @import("battle_tests.zig");
