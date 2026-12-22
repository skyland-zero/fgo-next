-- 梦火续杯 / 羁绊轮换（Lua 版，平移 flows/_shared/bond_cycle.ts）。
-- - 复用 bond_stop 结算观察：命中目标 MAX 时不立即停，由 on_target_max 记录事件并继续推进结算；
-- - 结算结束后执行动作：dreamfire（显式白名单 + 梦火库存/保留 + 使用上限）或 rotate（按候选顺序换人）；
-- - 任意资格不明、模板缺失、动作复核失败均 fail-closed，保留现场；
-- - 账本 bond_cycle_ledger.json 记录梦火使用与轮换历史。

local host = require("shared.host")
local json = require("shared.json")
local opts_mod = require("shared.opts")
local bond_stop = require("shared.bond_stop")
local quest_prep = require("shared.quest_prep")
local screen = require("shared.screen")
local settle = require("shared.settle")

local M = {}

M.BOND_CYCLE_LEDGER_FILE = "bond_cycle_ledger.json"
M.LEDGER_FILE = M.BOND_CYCLE_LEDGER_FILE
M.ACTIONS = { "dreamfire", "rotate" }
M.BOND_CYCLE_ACTIONS = M.ACTIONS

M.TMPL = {
    bond_cap_unlock = "bond_cycle/bond_cap_unlock_btn",
    dreamfire_use = "bond_cycle/dreamfire_use_btn",
    dreamfire_confirm = "bond_cycle/dreamfire_confirm_btn",
    bond_cap_raised = "bond_cycle/bond_cap_raised",
    formation_edit = "bond_cycle/formation_edit",
    servant_select = "bond_cycle/servant_select",
    servant_confirm = "bond_cycle/servant_confirm",
}

M.ROI = {
    probe = { x = 80, y = 60, w = 1120, h = 600 },
    attack_btn = { x = 1155, y = 635, w = 55, h = 47 },
}

M.TH = {
    -- 待实机正/负样本对拍后校准（SQDIFF_NORMED）。
    ui = 0.08,
}

local SUPPORT_HEADER_ROI = { x = 900, y = 0, w = 380, h = 95 }

local function match_hit(name, threshold, roi)
    local hit, err = host.match(name, threshold, roi)
    if err then
        host.log("warn", "bond_cycle: match " .. tostring(name) .. " 失败: " .. tostring(err))
        return nil
    end
    if not hit or not hit.found then return nil end
    return hit
end

local function is_finite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function trunc(n)
    if n >= 0 then return math.floor(n) end
    return math.ceil(n)
end

local function contains(list, value)
    if type(list) ~= "table" then return false end
    for _, item in ipairs(list) do
        if item == value then return true end
    end
    return false
end

--- 解析显式从者 ID 列表（逗号/空格分隔，仅保留数字串）。
function M.parse_id_list(text)
    local out = {}
    local seen = {}
    for part in tostring(text or ""):gmatch("[0-9A-Za-z_]+") do
        if #part > 0 and part:match("^%d+$") and not seen[part] then
            seen[part] = true
            out[#out + 1] = part
        end
    end
    return out
end

--- 解析任务选项（raw 为 start(cfg) 解码后的选项表）。
function M.parse_bond_cycle_options(raw)
    raw = raw or {}
    return {
        action = opts_mod.as_enum(raw.bond_action, M.ACTIONS, "dreamfire"),
        allowed_servants = M.parse_id_list(opts_mod.as_str(raw.bond_servants, "")),
        rotate_candidates = M.parse_id_list(opts_mod.as_str(raw.bond_rotate_candidates, "")),
        dreamfire_max = math.max(1, opts_mod.as_int(raw.dreamfire_max, 1)),
        dreamfire_reserve = math.max(0, opts_mod.as_int(raw.dreamfire_reserve, 0)),
        stop_on_bond_ce = opts_mod.as_bool(raw.stop_on_bond_ce, true),
        max_battles = math.max(0, opts_mod.as_int(raw.max_battles, 1)),
        quest_title = opts_mod.as_str(raw.quest_title, ""),
        settle_ms = math.max(10000, opts_mod.as_int(raw.settle_ms, 60000)),
        max_turn = math.max(1, opts_mod.as_int(raw.max_turn, 40)),
        strategy = opts_mod.as_str(raw.strategy, "auto"),
        battle_profile = opts_mod.as_str(raw.battle_profile, "fast"),
        config = opts_mod.as_str(raw.config, ""),
        plan = opts_mod.as_str(raw.plan, ""),
        battle_preset = opts_mod.as_str(raw.battle_preset, ""),
        support_template = opts_mod.as_str(raw.support_template, ""),
        skills = opts_mod.as_str(raw.skills, ""),
        formation_mode = opts_mod.as_str(raw.formation_mode, "smart"),
        formation_id = opts_mod.as_str(raw.formation_id, "1"),
        formation_fallback_auto = opts_mod.as_bool(raw.formation_fallback_auto, false),
        formation_fallback_builtin = opts_mod.as_bool(raw.formation_fallback_builtin, false),
    }
end

M.parse_options = M.parse_bond_cycle_options

function M.create_empty_ledger()
    return { version = 1, dreamfire = {}, rotations = {} }
end

M.create_empty_bond_cycle_ledger = M.create_empty_ledger

function M.normalize_bond_cycle_ledger(raw)
    if type(raw) ~= "table" then return M.create_empty_ledger() end
    local dreamfire = {}
    if type(raw.dreamfire) == "table" then
        for k, v in pairs(raw.dreamfire) do
            local ks = tostring(k)
            if ks:match("^%d+$") and is_finite(v) and v > 0 then
                dreamfire[ks] = trunc(v)
            end
        end
    end
    local rotations = {}
    if type(raw.rotations) == "table" then
        for _, item in ipairs(raw.rotations) do
            if type(item) == "table" and type(item.from) == "string" and type(item.to) == "string" then
                rotations[#rotations + 1] = { from = item.from, to = item.to }
            end
        end
    end
    return { version = 1, dreamfire = dreamfire, rotations = rotations }
end

M.normalize_ledger = M.normalize_bond_cycle_ledger

function M.record_dreamfire_used(ledger, servant_id)
    local dreamfire = {}
    for k, v in pairs(ledger.dreamfire or {}) do dreamfire[k] = v end
    dreamfire[servant_id] = (dreamfire[servant_id] or 0) + 1
    return { version = 1, dreamfire = dreamfire, rotations = ledger.rotations }
end

function M.record_rotation(ledger, from_id, to_id)
    local rotations = {}
    for _, item in ipairs(ledger.rotations or {}) do
        rotations[#rotations + 1] = { from = item.from, to = item.to }
    end
    rotations[#rotations + 1] = { from = from_id, to = to_id }
    return { version = 1, dreamfire = ledger.dreamfire, rotations = rotations }
end

--- 纯决策：是否允许对目标从者使用梦火续杯。
function M.decide_dreamfire_eligibility(input)
    input = input or {}
    local servant_id = input.servant_id
    if not contains(input.allowed_servant_ids, servant_id) then
        return { allowed = false, reason = "servant_not_whitelisted" }
    end
    if input.bond_ce_blocked and input.stop_on_bond_ce then
        return { allowed = false, reason = "bond_ce_unclaimed" }
    end
    local used_raw = input.used_count
    if type(used_raw) ~= "number" or not is_finite(used_raw) then used_raw = 0 end
    local used = math.max(0, trunc(used_raw))
    local max_raw = input.max_per_servant
    if type(max_raw) ~= "number" or not is_finite(max_raw) then max_raw = 1 end
    local max_per = math.max(1, trunc(max_raw))
    if used >= max_per then return { allowed = false, reason = "dreamfire_max_reached" } end
    local owned = input.dreamfire_owned
    if owned == nil or type(owned) ~= "number" or not is_finite(owned) or owned < 0 then
        return { allowed = false, reason = "dreamfire_inventory_unknown" }
    end
    local reserve_raw = input.dreamfire_reserve
    if type(reserve_raw) ~= "number" or not is_finite(reserve_raw) then reserve_raw = 0 end
    local reserve = math.max(0, trunc(reserve_raw))
    if trunc(owned) <= reserve then
        return { allowed = false, reason = "dreamfire_reserve_kept" }
    end
    return { allowed = true, reason = "allowed" }
end

--- 纯选择：按候选列表顺序选第一个不在当前队伍中的轮换从者 ID。
function M.select_rotation_candidate(candidates, current_party_ids)
    for _, id in ipairs(candidates or {}) do
        if not contains(current_party_ids, id) then return id end
    end
    return nil
end

--- 只读预检 bond_cycle/* 模板可加载；缺失返回错误文本。
function M.probe_bond_cycle_templates(action)
    local ok, err = host.refresh()
    if not ok then return tostring(err) end
    local names
    if action == "dreamfire" then
        names = {
            M.TMPL.bond_cap_unlock,
            M.TMPL.dreamfire_use,
            M.TMPL.dreamfire_confirm,
            M.TMPL.bond_cap_raised,
        }
    else
        names = {
            M.TMPL.formation_edit,
            M.TMPL.servant_select,
            M.TMPL.servant_confirm,
        }
    end
    for _, name in ipairs(names) do
        local hit, merr = host.match(name, M.TH.ui, M.ROI.probe)
        if merr then return tostring(merr) end
        if not hit then return "match 返回空: " .. tostring(name) end
    end
    return nil
end

M.probe_templates = M.probe_bond_cycle_templates

local function load_ledger()
    local raw = host.read_data(M.BOND_CYCLE_LEDGER_FILE)
    if raw == nil or raw == false or raw == "" or type(raw) ~= "string" then
        return M.create_empty_ledger()
    end
    local parsed = json.decode(raw)
    if parsed == nil then return M.create_empty_ledger() end
    return M.normalize_bond_cycle_ledger(parsed)
end

local function save_ledger(ledger)
    local ok, err = host.write_data(M.BOND_CYCLE_LEDGER_FILE, json.encode(ledger))
    if not ok then
        host.log("error", "bond_cycle: 写入账本失败: " .. tostring(err))
        return false
    end
    return true
end

--- 执行一次事件的梦火/轮换动作；任何资格不明或操作失败返回 false。
--- adapters: read_dreamfire_owned() -> number|nil, is_bond_ce_blocked() -> bool,
---   resolve_target_servant(event) -> string|nil, read_current_party_ids() -> {string},
---   use_dreamfire(servant_id) -> bool, rotate_servant(from_id, to_id) -> bool。
function M.handle_bond_cycle_event(opts, event, ledger, adapters)
    if opts.action == "dreamfire" then
        local servant_id = adapters.resolve_target_servant(event)
        if not servant_id then
            return { ok = false, ledger = ledger, action = false, reason = "target_servant_unknown" }
        end
        local dec = M.decide_dreamfire_eligibility({
            servant_id = servant_id,
            allowed_servant_ids = opts.allowed_servants,
            used_count = (ledger.dreamfire or {})[servant_id] or 0,
            max_per_servant = opts.dreamfire_max,
            dreamfire_owned = adapters.read_dreamfire_owned(),
            dreamfire_reserve = opts.dreamfire_reserve,
            bond_ce_blocked = adapters.is_bond_ce_blocked(),
            stop_on_bond_ce = opts.stop_on_bond_ce,
        })
        if not dec.allowed then
            host.log("info", "bond_cycle: 梦火续杯未获准（" .. tostring(dec.reason) .. "），停机保留现场")
            return { ok = true, ledger = ledger, action = false, reason = dec.reason }
        end
        if not adapters.use_dreamfire(servant_id) then
            return { ok = false, ledger = ledger, action = false, reason = "dreamfire_action_failed" }
        end
        local next_ledger = M.record_dreamfire_used(ledger, servant_id)
        if not save_ledger(next_ledger) then
            return { ok = false, ledger = ledger, action = false, reason = "ledger_write_failed" }
        end
        host.log("info", "bond_cycle: 已对从者 " .. tostring(servant_id) .. " 使用梦火续杯")
        return { ok = true, ledger = next_ledger, action = true }
    end

    local from_id = adapters.resolve_target_servant(event)
    if not from_id then
        return { ok = false, ledger = ledger, action = false, reason = "target_servant_unknown" }
    end
    local to_id = M.select_rotation_candidate(opts.rotate_candidates, adapters.read_current_party_ids())
    if not to_id or to_id == from_id then
        host.log("info", "bond_cycle: 没有可用轮换候选，停机保留现场")
        return { ok = true, ledger = ledger, action = false, reason = "no_rotation_candidate" }
    end
    if not adapters.rotate_servant(from_id, to_id) then
        return { ok = false, ledger = ledger, action = false, reason = "rotate_action_failed" }
    end
    local next_ledger = M.record_rotation(ledger, from_id, to_id)
    if not save_ledger(next_ledger) then
        return { ok = false, ledger = ledger, action = false, reason = "ledger_write_failed" }
    end
    host.log(
        "info",
        "bond_cycle: 已轮换从者 " .. tostring(from_id) .. " → " .. tostring(to_id)
    )
    return { ok = true, ledger = next_ledger, action = true }
end

--- 骨架战斗循环（适配层校准后启用）：
--- 开战（shared/quest_prep → Zig fgo.battle-once）→ settle（bond_stop 守卫记录 MAX 事件并继续）
--- → 结算结束后按 action 执行梦火续杯/轮换 → 下一场。
function M.run_bond_cycle_battle_loop(opts, adapters)
    local ledger = load_ledger()
    local done = 0
    local actions_done = 0
    local pending = {}
    local guard = bond_stop.create_guard({
        mode = "all",
        has_more_battles = function()
            return opts.max_battles == 0 or done < opts.max_battles
        end,
        battle_key = function() return done end,
        on_target_max = function(ev)
            pending[#pending + 1] = ev
            return true
        end,
    })

    while Svc.cancelled() == 0 and (opts.max_battles == 0 or done < opts.max_battles) do
        pending = {}
        local br = quest_prep.run_quest_battle({
            quest_title = opts.quest_title,
            strategy = opts.strategy,
            battle_profile = opts.battle_profile,
            max_turn = opts.max_turn,
            config = opts.config,
            plan = opts.plan,
            preset = opts.battle_preset,
            support_template = opts.support_template,
            skills = opts.skills,
            apples = 0,
            formation_mode = opts.formation_mode,
            formation_id = opts.formation_id,
            formation_fallback_auto = opts.formation_fallback_auto,
            formation_fallback_builtin = opts.formation_fallback_builtin,
        })
        if br.outcome == "cancelled" then
            return { ok = true, outcome = "cancelled", battles_done = done, actions_done = actions_done }
        end
        if br.outcome == "ap_empty" then
            return {
                ok = true,
                outcome = "completed",
                battles_done = done,
                actions_done = actions_done,
                reason = "ap_empty",
            }
        end
        if br.outcome ~= "won" then
            return {
                ok = false,
                outcome = "failed",
                battles_done = done,
                actions_done = actions_done,
                reason = "battle_" .. tostring(br.outcome),
            }
        end
        done = done + 1

        local settle_res = settle.advance_settlement({
            timeout_ms = opts.settle_ms,
            done_label = "主界面/助战界面",
            is_done_page = function()
                if screen.is_main_interface() then return true end
                return match_hit("support/header_select", 0.05, SUPPORT_HEADER_ROI) ~= nil
            end,
            is_non_settle_page = function()
                if screen.is_main_interface() then return true end
                return match_hit("attack", 0.05, M.ROI.attack_btn) ~= nil
            end,
            before_advance = guard,
        })
        if settle_res == "stopped" then
            return {
                ok = true,
                outcome = "stopped",
                battles_done = done,
                actions_done = actions_done,
                reason = "bond_stop_guard_stopped",
            }
        end

        for _, ev in ipairs(pending) do
            local res = M.handle_bond_cycle_event(opts, ev, ledger, adapters)
            ledger = res.ledger
            if not res.ok then
                return {
                    ok = false,
                    outcome = "failed",
                    battles_done = done,
                    actions_done = actions_done,
                    reason = res.reason,
                }
            end
            if res.action then
                actions_done = actions_done + 1
            else
                return {
                    ok = true,
                    outcome = "stopped",
                    battles_done = done,
                    actions_done = actions_done,
                    reason = res.reason or "action_not_allowed",
                }
            end
        end
        if #pending == 0 then
            -- 本场未命中 MAX：动作型任务无需空转加场；如需复核可循环到 max_battles。
            if opts.max_battles ~= 0 and done >= opts.max_battles then break end
        end
    end
    return { ok = true, outcome = "completed", battles_done = done, actions_done = actions_done }
end

M.run_battle_loop = M.run_bond_cycle_battle_loop

--- 骨架入口：校验配置 + 台账读取 + 模板预检；未校准前 fail-closed，不点击。
function M.run_bond_cycle(opts)
    host.log(
        "info",
        string.format(
            "bond_cycle: action=%s allowed_servants=[%s] rotate_candidates=[%s] dreamfire_max=%d reserve=%d stop_on_bond_ce=%s max_battles=%d",
            tostring(opts.action),
            table.concat(opts.allowed_servants, ","),
            table.concat(opts.rotate_candidates, ","),
            opts.dreamfire_max,
            opts.dreamfire_reserve,
            tostring(opts.stop_on_bond_ce),
            opts.max_battles
        )
    )
    if opts.action == "dreamfire" and #opts.allowed_servants == 0 then
        return {
            ok = false,
            outcome = "invalid_config",
            battles_done = 0,
            actions_done = 0,
            reason = "dreamfire 模式必须显式配置 bond_servants 白名单",
        }
    end
    if opts.action == "rotate" and #opts.rotate_candidates == 0 then
        return {
            ok = false,
            outcome = "invalid_config",
            battles_done = 0,
            actions_done = 0,
            reason = "rotate 模式必须显式配置 bond_rotate_candidates",
        }
    end
    local ledger = load_ledger()
    local dreamfire_names = 0
    for _ in pairs(ledger.dreamfire or {}) do dreamfire_names = dreamfire_names + 1 end
    host.log(
        "info",
        string.format(
            "bond_cycle: 账本已记录梦火使用 %d 名从者、轮换 %d 次",
            dreamfire_names,
            #(ledger.rotations or {})
        )
    )
    local missing = M.probe_bond_cycle_templates(opts.action)
    if missing then
        host.log(
            "warn",
            "bond_cycle: 模板预检未通过（bond_cycle/* 待实机采集，fail-closed，不点击）：" .. tostring(missing)
        )
        return {
            ok = false,
            outcome = "pending_templates",
            battles_done = 0,
            actions_done = 0,
            reason = missing,
        }
    end
    local missing_stop = bond_stop.probe_templates()
    if missing_stop then
        host.log(
            "warn",
            "bond_cycle: bond_stop/* 模板预检未通过（fail-closed，不点击）：" .. tostring(missing_stop)
        )
        return {
            ok = false,
            outcome = "pending_templates",
            battles_done = 0,
            actions_done = 0,
            reason = missing_stop,
        }
    end
    host.log("warn", "bond_cycle: 模板预检通过，但梦火/轮换页面适配层尚未实机校准，骨架阶段不点击")
    return {
        ok = false,
        outcome = "pending_calibration",
        battles_done = 0,
        actions_done = 0,
        reason = "梦火续杯/羁绊轮换页面适配层待实机校准",
    }
end

M.run = M.run_bond_cycle

return M
