//! FGO 游戏包模块根。
//!
//! 统一导出 FGO 逻辑核心、native 注册、HTTP 路由扩展与 MCP 工具扩展；
//! 通用 fgo_next 模块不反向依赖本模块。

pub const core = @import("core/root.zig");
pub const native = @import("native/module.zig");
pub const http_routes = @import("native/http_routes.zig");
pub const mcp_tools = @import("native/mcp_tools.zig");

pub const task_meta = native.task_meta;
pub const getTaskMeta = native.getTaskMeta;
pub const install = native.install;
pub const register = native.register;

pub const http_extension = http_routes.extension;
pub const mcp_extension = mcp_tools.extension;
