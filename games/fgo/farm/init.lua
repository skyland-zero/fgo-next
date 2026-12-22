-- 自动刷本（Lua 版，平移 flows/farm/flow.ts）。
-- 战前 AP/苹果、助战、编队、茶壶检查与战后结算/满羁绊停/掉落统计均在 Lua；
-- 单场战斗热循环委托 fgo.battle-once（Lua 战斗引擎 battle/dist/battle.lua）。
-- 所有点击走同帧识别证据（Act.tap_detected / shared 模块 host.tap_roi），缺证据 fail-closed。

local json = require("shared.json")
local result = require("shared.result")
local host = require("shared.host")
local opts_mod = require("shared.opts")
local util = require("shared.util")
local teapot = require("shared.teapot")
local bond_stop = require("shared.bond_stop")
local drop_tracker = require("shared.drop_tracker")
local settlement_report = require("shared.settlement_report")
local map_nav = require("shared.map_nav")
local quest_prep = require("shared.quest_prep")
local quest_list_select = require("shared.quest_list_select")
local screen = require("shared.screen")
local settle = require("shared.settle")

local M = {}

local SUPPORT_HEADER_ROI = { x = 900, y = 0, w = 380, h = 95 }
local ATTACK_ROI = { x = 1155, y = 635, w = 55, h = 47 }

local function match_found(name, th, roi)
    local hit, err = host.match(name, th, roi)
    if err then
        error("flow:farm match " .. tostring(name) .. " 失败: " .. tostring(err), 0)
    end
    return hit ~= nil and hit.found == true
end

local function parse_options(cfg)
    local opts = {}
    if type(cfg) == "string" and #cfg > 0 then
        local v = json.decode(cfg)
        if type(v) == "table" then opts = v end
    elseif type(cfg) == "table" then
        opts = cfg
    end
    return opts
end

local function fail(msg)
    host.log("error", msg)
    error({ flow_fail = true, msg = msg }, 0)
end

local function is_already_in_quest_or_battle()
    local rok, rerr = host.refresh()
    if not rok then
        fail("flow:farm 刷新帧失败: " .. tostring(rerr))
    end
    if screen.is_main_interface() then return false end
    return match_found("support/header_select", 0.05, SUPPORT_HEADER_ROI)
        or match_found("attack", 0.05, ATTACK_ROI)
end

local function run_farm(raw_options)
    local options = raw_options or {}
    local times = math.max(0, opts_mod.as_int(options.times, 1))
    local max_turn = math.max(0, opts_mod.as_int(options.max_turn, 0))
    local settle_ms = math.max(10000, opts_mod.as_int(options.settle_ms, 60000))
    local apples_left = math.max(0, opts_mod.as_int(options.apples, 0))
    local apple_kind = opts_mod.as_int(options.apple_kind, 0)
    local quest_mode = opts_mod.as_str(options.quest_mode, "topmost")
    local war_id = math.max(0, opts_mod.as_int(options.war_id, 0))
    local spot_id = math.max(0, opts_mod.as_int(options.spot_id, 0))
    local quest_id = math.max(0, opts_mod.as_int(options.quest_id, 0))
    local spot_name = util.trim(opts_mod.as_str(options.spot_name, ""))
    local quest_name = util.trim(opts_mod.as_str(options.quest_name, ""))
    local raw_quest_title = util.trim(opts_mod.as_str(options.quest_title, ""))
    local quest_title = raw_quest_title
    if quest_title == "" then quest_title = quest_name end
    if quest_title == "" then quest_title = spot_name end

    if quest_mode == "specific" and war_id == 0 and quest_id == 0 and quest_name == "" then
        fail("flow:farm 已选「指定关卡」，但尚未选择具体关卡（请先点击「选择关卡」）")
    end

    local strategy = opts_mod.as_str(options.strategy, "auto")
    local battle_profile = opts_mod.as_str(options.battle_profile, "fast")
    local config = opts_mod.as_str(options.config, "")
    local plan = opts_mod.as_str(options.plan, "")
    local preset = opts_mod.as_str(options.preset, "")
    local support_template = opts_mod.as_str(options.support_template, "")
    local skills = opts_mod.as_str(options.skills, "")
    local formation_mode = opts_mod.as_str(options.formation_mode, "smart")
    local formation_id = opts_mod.as_str(options.formation_id, "1")
    local formation_fallback_auto = opts_mod.as_bool(options.formation_fallback_auto, false)
    local formation_fallback_builtin = opts_mod.as_bool(options.formation_fallback_builtin, false)
    local teapot_mode = teapot.parse_mode(options.teapot)
    local bond_stop_mode = bond_stop.parse_mode(options.bond_stop)
    local bond_stop_slots = bond_stop.parse_slots(options.bond_stop_slots)
    local record_stats = opts_mod.as_bool(options.record_stats, false)
    local drop_rule_text = opts_mod.as_str(options.drop_stop_rules, "")
    local drop_rule_parsed = settlement_report.parse_drop_stop_rules(drop_rule_text)
    if #drop_rule_parsed.errors > 0 then
        fail("flow:farm drop_stop_rules 配置错误: " .. table.concat(drop_rule_parsed.errors, "; "))
    end
    local drop_rules = drop_rule_parsed.rules
    local drop_tracking_enabled = record_stats or #drop_rules > 0

    if teapot_mode ~= "skip" then
        -- 开战前预检茶壶模板，避免走到编队确认页（可能已扣 AP）才失败。
        local missing_teapot = teapot.probe_teapot_templates()
        if missing_teapot then
            fail("flow:farm teapot=" .. tostring(teapot_mode)
                .. " 模板未就绪（teapot/* 待实机采集，fail-closed）: " .. tostring(missing_teapot))
        end
    end

    if bond_stop_mode == "slots" then
        host.log("warn", "flow:farm bond_stop=slots 请求号位 ["
            .. table.concat(bond_stop_slots, ",")
            .. "]，编队槽位采集/结算栏位几何待实机校准")
        fail("flow:farm bond_stop=slots 骨架尚未接入编队槽位映射与结算栏位定位；当前请使用 bond_stop=all 或 off")
    end

    if bond_stop_mode ~= "off" then
        -- 开战前只读预检模板，避免消耗 AP 后到结算页才发现模板缺失。
        local missing = bond_stop.probe_templates()
        if missing then
            fail("flow:farm bond_stop=" .. tostring(bond_stop_mode)
                .. " 模板未就绪（bond_stop/* 待实机采集，fail-closed）: " .. tostring(missing))
        end
    end

    if drop_tracking_enabled then
        local missing_drop = drop_tracker.probe_templates()
        if missing_drop then
            fail("flow:farm 结算统计/掉落停模板未就绪（drop_tracker/* 待实机采集，fail-closed）: "
                .. tostring(missing_drop))
        end
    end

    local done = 0
    local before_battle_start = nil
    if teapot_mode ~= "skip" then
        before_battle_start = function()
            local tp = teapot.ensure_teapot_for_battle(teapot_mode)
            if not tp.ok then
                host.log("error", string.format(
                    "flow:farm 茶壶检查失败 outcome=%s reason=%s，停机保留现场",
                    tostring(tp.outcome), tostring(tp.reason or "unknown")))
                return false
            end
            host.log("info", "flow:farm 茶壶检查通过 outcome=" .. tostring(tp.outcome))
            return true
        end
    end
    local bond_guard = bond_stop.create_guard({
        mode = bond_stop_mode,
        target_settlement_columns = #bond_stop_slots > 0 and bond_stop_slots or nil,
        has_more_battles = function() return times == 0 or done < times end,
        battle_key = function() return done end,
    })
    local tracker = drop_tracker.create_guard({
        record_stats = record_stats,
        rules = drop_rules,
        battle_key = function() return done end,
    })
    local drop_guard = tracker.guard
    local settle_guard = nil
    if bond_guard and drop_guard then
        settle_guard = function()
            if bond_guard() == "stop" then return "stop" end
            return drop_guard()
        end
    elseif bond_guard then
        settle_guard = bond_guard
    elseif drop_guard then
        settle_guard = drop_guard
    end

    local rule_parts = {}
    for _, r in ipairs(drop_rules) do
        rule_parts[#rule_parts + 1] = tostring(r.name) .. ">=" .. tostring(r.min_count)
    end
    local drop_rules_desc = #rule_parts > 0 and table.concat(rule_parts, ",") or "(none)"
    local target_suffix = ""
    if quest_mode == "specific" then
        target_suffix = " target=" .. (quest_name ~= "" and quest_name or tostring(quest_id))
    end
    host.log("info", string.format(
        "flow:farm 启动 times=%s quest_mode=%s%s strategy=%s profile=%s apples=%s teapot=%s bond_stop=%s record_stats=%s drop_rules=%s",
        tostring(times),
        tostring(quest_mode),
        target_suffix,
        tostring(strategy),
        tostring(battle_profile),
        tostring(apples_left),
        tostring(teapot_mode),
        tostring(bond_stop_mode),
        tostring(record_stats),
        drop_rules_desc))

    -- 起手或战后回到主界面/关卡列表时：
    --   - topmost（默认）：只选当前可视最上方完整可见关卡（绝不滑动列表）；
    --   - specific：自动导航至指定关卡（未开放/失败直接 fail-closed 停机，不改刷其他本）。
    local function ensure_quest_ready()
        if quest_mode == "specific" then
            if is_already_in_quest_or_battle() then return true end
            local nav_res = map_nav.navigate_to_quest({
                war_id = war_id > 0 and war_id or nil,
                spot_id = spot_id > 0 and spot_id or nil,
                quest_id = quest_id > 0 and quest_id or nil,
                spot_name = spot_name ~= "" and spot_name or nil,
                quest_name = quest_name ~= "" and quest_name or nil,
            })
            if nav_res == "arrived" then return true end
            if nav_res == "cancelled" then return false end
            fail("flow:farm 导航至指定关卡「"
                .. (quest_name ~= "" and quest_name or tostring(quest_id))
                .. "」失败 (outcome=" .. tostring(nav_res) .. ")，停机保留现场")
        end
        local sel = quest_list_select.select_topmost_visible_quest()
        if sel.status == "selected" then
            if not sel.hit or sel.hit.tok == nil then
                fail("flow:farm 关卡列表选中行缺少同帧识别证据 token，fail-closed")
            end
            host.log("info", string.format(
                "flow:farm 关卡列表选最上方完整可见关卡 @y=%s (hits=%s)，不滑动列表",
                tostring(sel.hit.y), tostring(sel.total)))
            local rc = Act.tap_detected(sel.hit.tok)
            if rc ~= 0 then
                fail("flow:farm 关卡列表点击最上方关卡失败 rc=" .. tostring(rc))
            end
            Svc.sleep(1500)
            return true
        end
        if sel.status == "cancelled" then return false end
        if sel.status == "clipped" or sel.status == "unstable" then
            fail(string.format(
                "flow:farm 关卡列表无完整可见行或布局未稳定 (status=%s, hits=%s)，停机保留现场（不滑动列表）",
                tostring(sel.status), tostring(sel.total)))
        end
        if sel.status == "error" then
            host.log("warn", "flow:farm 关卡列表选关识别不可用: "
                .. tostring(sel.reason or "unknown")
                .. "（继续按当前界面试探，缺模板会 fail-closed）")
        end
        return true
    end

    local function is_done_page()
        return screen.is_main_interface()
            or quest_list_select.is_on_quest_list()
            or match_found("support/header_select", 0.05, SUPPORT_HEADER_ROI)
    end

    local function is_non_settle_page()
        return screen.is_main_interface()
            or match_found("support/header_select", 0.05, SUPPORT_HEADER_ROI)
            or match_found("attack", 0.05, ATTACK_ROI)
    end

    while Svc.cancelled() == 0 and (times == 0 or done < times) do
        if not ensure_quest_ready() then break end
        if Svc.cancelled() ~= 0 then break end
        local br = quest_prep.run_quest_battle({
            quest_title = quest_title,
            strategy = strategy,
            battle_profile = battle_profile,
            max_turn = max_turn,
            config = config,
            plan = plan,
            preset = preset,
            support_template = support_template,
            skills = skills,
            apples = apples_left,
            apple_kind = apple_kind,
            formation_mode = formation_mode,
            formation_id = formation_id,
            formation_fallback_auto = formation_fallback_auto,
            formation_fallback_builtin = formation_fallback_builtin,
            before_battle_start = before_battle_start,
        })
        if type(br) ~= "table" then
            fail("flow:farm 战斗结果非法")
        end
        apples_left = br.apples_left
        if br.outcome == "ap_empty" then
            host.log("info", string.format("flow:farm AP 不足且无可用苹果，完成 %d 场后结束", done))
            break
        end
        if br.outcome == "cancelled" then break end
        if br.outcome ~= "won" then
            fail(string.format("flow:farm 第 %d 场战前准备/战斗未完成: %s", done + 1, tostring(br.outcome)))
        end
        done = done + 1
        local settle_res = settle.advance_settlement({
            timeout_ms = settle_ms,
            done_label = "主界面/关卡界面/助战界面",
            is_done_page = is_done_page,
            is_non_settle_page = is_non_settle_page,
            before_advance = settle_guard,
        })
        if settle_res == "stopped" then
            local drop_stop = tracker.get_state().stop_reason
            if drop_stop then
                host.log("info", string.format(
                    "flow:farm 掉落计数停触发（%s），已完成 %d 场后停止并保留现场",
                    tostring(drop_stop), done))
            else
                host.log("info", string.format(
                    "flow:farm 满羁绊停触发，已完成 %d 场后停止并保留现场", done))
            end
            break
        end
        host.log("info", string.format(
            "flow:farm 已完成 %d%s 场",
            done, times > 0 and ("/" .. tostring(times)) or ""))
    end
    return { ok = true }
end

function M.start(cfg)
    STATE.options = parse_options(cfg)
    STATE.ran = false
    STATE.ok = false
    STATE.outcome = nil
    return result.RUNNING
end

function M.step()
    if Svc.cancelled() ~= 0 then return result.CANCELLED end
    if STATE.ran then
        if STATE.ok then return result.DONE end
        return result.FAILED
    end
    STATE.ran = true
    local pok, res = pcall(run_farm, STATE.options or {})
    if not pok then
        if Svc.cancelled() ~= 0 then
            host.log("info", "flow:farm 已取消")
            STATE.ok = false
            return result.CANCELLED
        end
        local msg = type(res) == "table" and res.msg or tostring(res)
        if not (type(res) == "table" and res.flow_fail) then
            host.log("error", "flow:farm 异常终止: " .. tostring(msg))
        end
        STATE.ok = false
        return result.FAILED
    end
    if Svc.cancelled() ~= 0 then
        host.log("info", "flow:farm 已取消")
        STATE.ok = false
        return result.CANCELLED
    end
    if type(res) ~= "table" or not res.ok then
        host.log("error", "flow:farm 未完成")
        STATE.ok = false
        return result.FAILED
    end
    STATE.ok = true
    return result.DONE
end

return M
