-- P0 最小 Lua 任务骨架：入口协议 { start(cfg_json), step() -> result_code }。

local result = require("shared.result")
local util = require("shared.util")

local M = {}

local function cfg_number(cfg, key, fallback)
  local s = string.match(cfg or "", '"' .. key .. '"%s*:%s*(%d+)')
  if not s then return fallback end
  return tonumber(s) or fallback
end

local function cfg_string(cfg, key, fallback)
  local s = string.match(cfg or "", '"' .. key .. '"%s*:%s*"([^"]*)"')
  return s or fallback
end

function M.start(cfg)
  STATE.runs = (STATE.runs or 0) + 1
  STATE.steps = 0
  STATE.target = util.clamp(cfg_number(cfg, "steps", 3), 1, 1000)
  STATE.sleep_ms = util.clamp(cfg_number(cfg, "sleep_ms", 50), 0, 60000)
  STATE.mode = cfg_string(cfg, "mode", "normal")
  STATE.cfg = cfg or ""
  STATE.started_ms = Svc.now_ms()
  return result.RUNNING
end

function M.step()
  STATE.steps = STATE.steps + 1
  if STATE.mode == "cancel" and STATE.steps >= 1 then
    return result.CANCELLED
  end
  if Svc.cancelled() ~= 0 then
    return result.CANCELLED
  end
  if STATE.steps >= STATE.target then
    -- 查询一次宿主状态（有界、只读），证明 H 表与 RPC 通道在沙箱内可用。
    local _ = H.is_turn_begin()
    local rpc_json, rpc_rc = H.rpc("frame_gen", "{}")
    if rpc_json == nil then
      error("H.rpc unavailable: " .. tostring(rpc_rc))
    end
    return result.DONE
  end
  local rc = Svc.sleep(STATE.sleep_ms)
  if rc ~= 0 then
    return result.FAILED
  end
  return result.RUNNING
end

return M
