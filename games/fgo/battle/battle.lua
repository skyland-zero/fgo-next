-- 战斗外层状态机 + 战斗配置解析（与 fgo.battle-once 参数语义一致；
-- 战斗热循环同步执行）。
--
-- 对外 API：
--   M.parse_opts(opts) -> normalized, nil | nil, err
--     opts 可为表或 JSON 字符串；兼容 fgo.battle-once argsJson：
--       strategy  : "smart"|"auto" -> smart 模式；"classic"|"cards" -> classic 模式
--       max_turns : 0..1000 整数（0=无视上限；兼容旧 max_turn 字段）
--       profile   : "fast"|"safe"（兼容旧 battle_profile="safe"）
--       skip_story: bool（默认 true）
--       forced_npc: bool（默认 false；限编/剧情固定 NPC）
--       quest_title / quest / chapter : 关卡标题（匹配策略）
--       config    : 策略目录（Lua 版内置策略，不消费自定义 JS 目录）
--       plan      : plan JSON 文件路径（成功且有 turns 则切 plan 模式）
--       preset    : 内置打法预设 id（plan 未用时启用）
--       skills    : classic 模式农场 skills JSON（parseClassicConfig 同构）
--       formation_id : 可选编队槽位 id（1..9，用于编队预设核对）
--   M.run(opts) -> { won, turns, rainbow, exceeded, aborted }
--   M.run_once(opts) 同 M.run；M.create(opts) 返回可调用实例（:run()/:run_once()）。
--   可选 opts.turn_hook(turns) 在进入每个新回合前回调。
--
-- 说明：流程 onTurn 外部 hook 由未来 Lua task/bridge 的 turn_hook 承担；本模块
-- 保持 Victory/Defeat/彩箱、选卡停滞补选、弹窗/教学/剧情/提示页推进与日志语义。

local bh = require("shared.battle_host")
local json = require("shared.json")
local classic_mod = require("battle.classic")
local plan_turn_mod = require("battle.plan_turn")
local turn_mod = require("battle.turn")
local skills = require("battle.skills")
local timing_mod = require("battle.timing")
local directive_mod = require("battle.directive")
local strategy_mod = require("battle.strategy")

local M = {}

local function sleep(ms)
    if ms and ms > 0 then Svc.sleep(math.floor(ms)) end
end

local function log(level, msg)
    bh.log(level, msg)
end

local function tech_log(level, msg)
    bh.tech_log(level, msg)
end

local function logf(level, f, ...)
    local ok, s = pcall(string.format, f, ...)
    log(level, ok and s or tostring(f))
end

local function tech_logf(level, f, ...)
    local ok, s = pcall(string.format, f, ...)
    tech_log(level, ok and s or tostring(f))
end

local function aborted_result()
    return { won = false, turns = 0, rainbow = false, exceeded = false, aborted = true }
end

local function is_int_number(v, lo, hi)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge and
        math.floor(v) == v and v >= lo and v <= hi
end

local function opt_get(opts, key)
    local v = opts[key]
    if v == nil or v == json.null then return nil end
    return v
end

--- 解析并校验战斗配置（battle-once 参数兼容；未知字段忽略）。
function M.parse_opts(raw)
    local opts = raw
    if opts == nil then
        opts = {}
    elseif type(opts) == "string" then
        if opts:match("^%s*$") then
            opts = {}
        else
            local decoded, err = json.decode(opts)
            if decoded == nil then
                return nil, "InvalidArgsJson: " .. tostring(err)
            end
            if type(decoded) ~= "table" or decoded == json.null or getmetatable(decoded) == json.array_mt then
                return nil, "ArgsNotObject"
            end
            opts = decoded
        end
    elseif type(opts) ~= "table" or opts == json.null or getmetatable(opts) == json.array_mt then
        return nil, "ArgsNotObject"
    end

    local out = {
        strategy = "smart",
        mode = "smart",
        max_turns = 0,
        profile = "fast",
        skip_story = true,
        forced_npc = false,
        quest_title = "",
        quest = "",
        chapter = "",
        config = "",
        plan = "",
        preset = "",
        skills = "",
        formation_id = "",
        guide_id = "",
        timing = nil,
        skip_mc_probe = false,
        skip_mc_turns = {},
        pruned_skills = {},
        plan_data = nil,
    }

    local strategy = opt_get(opts, "strategy")
    if strategy ~= nil then
        if type(strategy) ~= "string" then
            return nil, "strategy must be string"
        end
        if strategy == "classic" or strategy == "cards" then
            out.mode = "classic"
        elseif strategy == "smart" or strategy == "auto" then
            out.mode = "smart"
        else
            return nil, "strategy must be smart/auto/classic/cards"
        end
        out.strategy = strategy
    end

    local max_turns = opt_get(opts, "max_turns")
    if max_turns ~= nil then
        if not is_int_number(max_turns, 0, 1000) then
            return nil, "max_turns must be integer 0..1000"
        end
        out.max_turns = max_turns
    else
        local max_turn = opt_get(opts, "max_turn")
        if max_turn ~= nil and is_int_number(max_turn, 0, 1000) then
            out.max_turns = max_turn
        end
    end

    local profile = opt_get(opts, "profile")
    if profile ~= nil then
        if profile ~= "fast" and profile ~= "safe" then
            return nil, "profile must be fast/safe"
        end
        out.profile = profile
    else
        local bp = opt_get(opts, "battle_profile")
        if type(bp) == "string" and bp == "safe" then out.profile = "safe" end
    end

    local skip_story = opt_get(opts, "skip_story")
    if skip_story ~= nil then
        if type(skip_story) ~= "boolean" then return nil, "skip_story must be bool" end
        out.skip_story = skip_story
    end

    local forced_npc = opt_get(opts, "forced_npc")
    if forced_npc ~= nil then
        if type(forced_npc) ~= "boolean" then return nil, "forced_npc must be bool" end
        out.forced_npc = forced_npc
    end

    local str_fields = {
        "quest_title", "quest", "chapter", "config", "plan", "preset", "skills", "formation_id", "guide_id",
    }
    for _, k in ipairs(str_fields) do
        local v = opt_get(opts, k)
        if v ~= nil then
            if type(v) ~= "string" then return nil, k .. " must be string" end
            out[k] = v
        end
    end
    local tm_opt = opt_get(opts, "timing")
    if tm_opt ~= nil then
        if type(tm_opt) ~= "table" then return nil, "timing must be object" end
        out.timing = tm_opt
    end
    local skip_mc = opt_get(opts, "skip_mc_probe")
    if skip_mc ~= nil then
        if type(skip_mc) ~= "boolean" then return nil, "skip_mc_probe must be bool" end
        out.skip_mc_probe = skip_mc
    end
    local skip_mc_turns = opt_get(opts, "skip_mc_turns")
    if skip_mc_turns ~= nil and type(skip_mc_turns) == "table" then
        for i = 1, #skip_mc_turns do
            local tn = tonumber(skip_mc_turns[i])
            if tn and tn >= 1 then out.skip_mc_turns[math.floor(tn)] = true end
        end
    end
    local pruned = opt_get(opts, "pruned_skills")
    if pruned ~= nil and type(pruned) == "table" then
        for i = 1, #pruned do
            if type(pruned[i]) == "string" and pruned[i] ~= "" then
                out.pruned_skills[pruned[i]] = true
            end
        end
    end
    local pd = opt_get(opts, "plan_data")
    if pd ~= nil and type(pd) == "table" then
        out.plan_data = pd
    end
    return out, nil
end

-- ---------------------------------------------------------------- 剧情对白推进

local function step_story_dialogue(story)
    local yes_tok = bh.find_confirm_yes()
    if yes_tok ~= 0 then
        story.blocked = 0
        bh.tap_detected(yes_tok)
        sleep(350)
        return true
    end
    local skip_tok = bh.find_skip()
    if skip_tok == 0 then return false end
    local disabled = bh.is_skip_disabled()
    if disabled or story.blocked >= 3 then
        local choice_tok = bh.find_story_choice()
        if choice_tok ~= 0 then
            log("info", "检测到剧情强制选项，点击首项推进")
            bh.tap_detected(choice_tok)
            story.blocked = 0
            sleep(750)
            return true
        end
        if bh.has_story_continue_mark() or (disabled and bh.has_dialogue_box_text()) then
            log("info", "跳过置灰等待对白，点击对话区展开")
            bh.tap_story_dialogue()
            story.blocked = 0
            sleep(650)
            return true
        end
        if disabled then return false end
    end
    log("info", "战斗流程中检测到剧情对白，点击「跳过」")
    story.blocked = story.blocked + 1
    bh.tap_detected(skip_tok)
    sleep(280)
    return true
end

-- ---------------------------------------------------------------- 战斗初始化辅助

local function fetch_team()
    local ok, tc = pcall(bh.team_get)
    if ok and type(tc) == "table" and tc ~= json.null then return tc end
    if not ok then
        tech_log("warn", "battle: 读取队伍缓存失败: " .. tostring(tc))
    end
    return nil
end

local function match_rule(primary, secondary, guide_id)
    if type(guide_id) == "string" and guide_id ~= "" then
        local ok, parsed, err = pcall(strategy_mod.match_by_id, guide_id)
        if not ok then
            tech_log("error", "[TS] 按 guide_id 匹配策略失败: " .. tostring(parsed))
        elseif err then
            tech_log("error", "[TS] 按 guide_id 匹配策略失败: " .. tostring(err))
        elseif parsed then
            tech_logf("info", "[TS] 显式 guide_id 命中策略: %s", guide_id)
            return parsed
        else
            tech_logf("warn", "[TS] 显式 guide_id 未找到对应策略: %s，回退标题匹配", guide_id)
        end
    end
    if primary == "" and secondary == "" then return nil end
    local ok, parsed, err = pcall(strategy_mod.match, primary, secondary)
    if not ok then
        tech_log("error", "[TS] 关卡策略匹配失败: " .. tostring(parsed))
        return nil
    end
    if err then
        tech_log("error", "[TS] 关卡策略匹配失败: " .. tostring(err))
        return nil
    end
    return parsed
end

local function load_plan_and_preset(parsed, mode)
    local plan = nil
    local plan_owned = false
    if parsed.plan ~= "" then
        local ok, text = pcall(bh.plan_read, parsed.plan)
        if not ok then
            tech_log("error", "plan 文件读取失败: " .. tostring(text))
        elseif type(text) == "string" then
            local p, perr = plan_turn_mod.parse_plan_json(text)
            if p then
                if #p.turns > 0 then
                    plan = p
                    plan_owned = true
                    mode = "plan"
                    logf("info", "已加载 plan（%d 回合）: %s", #p.turns, parsed.plan)
                end
            else
                logf("error", "plan 文件解析失败（%s）: %s", tostring(perr), parsed.plan)
            end
        end
    end

    if not plan_owned and parsed.plan_data ~= nil then
        local p, perr = plan_turn_mod.parse_plan_table(parsed.plan_data)
        if p and ((#p.turns > 0) or (p.waves and #p.waves > 0)) then
            plan = p
            plan_owned = true
            mode = "plan"
            logf("info", "已加载自动固化剧本（turns=%d waves=%d）", #p.turns, p.waves and #p.waves or 0)
        elseif perr then
            logf("warn", "自动固化剧本解析失败（%s），回落智能策略", tostring(perr))
        end
    end

    if not plan_owned and parsed.preset ~= "" then
        local ok, p, pplan = pcall(plan_turn_mod.load_preset, parsed.preset)
        if not ok then
            tech_log("warn", "读取内置预设失败: " .. tostring(p))
            p = nil
        end
        if p then
            local pname = type(p.name) == "string" and p.name or ""
            if pplan and #pplan.turns > 0 then
                plan = pplan
                mode = "plan"
                logf("info", "已启用打法预设 %s（%s）", parsed.preset, pname)
            else
                logf("info", "已启用打法预设 %s（%s）", parsed.preset, pname)
            end
        else
            logf("warn", "未找到打法预设 %s，回落全自动评分", parsed.preset)
        end
    end
    return plan, mode
end

local function apply_formation_preset(directive, mode, formation_id, has_quest_rule, is_forced_npc)
    if mode ~= "smart" then return nil end
    local ok, ovr = pcall(bh.formation_active_override, {
        formation_id = formation_id or "",
        has_quest_rule = has_quest_rule == true,
        is_forced_npc = is_forced_npc == true,
    })
    if not ok then
        tech_log("warn", "编队预设核对失败: " .. tostring(ovr))
        return nil
    end
    if type(ovr) ~= "table" or ovr == json.null then return nil end
    if ovr.applied == true then
        if type(ovr.fields) == "table" and ovr.fields ~= json.null then
            for k, val in pairs(ovr.fields) do
                if val ~= nil and val ~= json.null then directive[k] = val end
            end
        end
        if type(ovr.profile) == "string" and ovr.profile ~= "" then
            return ovr.profile
        end
    end
    return nil
end

local function log_hook_patch(rule_id, hook_name, directive)
    tech_logf(
        "info",
        "[TS] 策略 %s %s 指令已更新 target_mode=%s force_safe=%s prefer_arts_charge=%s hold_np=%d card_combo='%s' avoid_buff=%s name_priority=%d",
        tostring(rule_id or "-"), hook_name, tostring(directive.target_mode),
        tostring(directive.force_safe), tostring(directive.prefer_arts_charge),
        directive.hold_np_turns or 0, directive.card_combo or "",
        tostring(directive.avoid_buff_skills), #(directive.name_priority or {})
    )
end

local function apply_battle_start_hook(rule, directive, primary, secondary)
    if not rule then return end
    local hooks = rule.hooks or {}
    local raw_fn = type(rule.strategy) == "table" and rule.strategy.onBattleStart or nil
    if not (hooks.on_battle_start or type(raw_fn) == "function") then return end
    local info = {
        title = (primary ~= "") and primary or secondary,
        primary = primary,
        secondary = secondary,
        id = rule.id or "",
        category = rule.rule and rule.rule.category or "",
        name = rule.rule and rule.rule.name or "",
        status = rule.rule and rule.rule.status or "",
    }
    local src = rule.strategy or rule.id
    local patch, err = strategy_mod.invoke_hook(src, "onBattleStart", info)
    if err then
        tech_logf("error", "[TS] 策略 %s onBattleStart 调用失败: %s", tostring(rule.id or ""), tostring(err))
        return
    end
    if patch then
        local changed = directive_mod.apply_patch(directive, patch)
        if changed then log_hook_patch(rule.id, "onBattleStart", directive) end
    end
end

-- ---------------------------------------------------------------- 战斗主循环

local function run_parsed(raw_opts, parsed)
    local primary = parsed.quest_title ~= "" and parsed.quest_title or parsed.quest
    local secondary = parsed.chapter ~= "" and parsed.chapter or parsed.quest
    local mode = parsed.mode
    local max_turns = parsed.max_turns
    local skip_story = parsed.skip_story

    local plan, resolved_mode = load_plan_and_preset(parsed, mode)
    mode = resolved_mode

    local cfg
    if mode == "classic" and parsed.skills ~= "" then
        cfg = classic_mod.parse_config(parsed.skills)
    else
        cfg = classic_mod.default_config()
    end

    local team = fetch_team()
    local is_forced_npc = parsed.forced_npc or (team ~= nil and team.forced_npc == true)
    local rule = match_rule(primary, secondary, parsed.guide_id)
    local directive = directive_mod.directive_for(rule and rule.rule or nil, is_forced_npc)
    if rule and (directive.guide_id == nil or directive.guide_id == "") then
        directive.guide_id = rule.id or ""
    end

    if rule or primary ~= "" or secondary ~= "" then
        if directive.guide_name ~= "" then
            tech_logf(
                "info",
                "套用关卡攻略[%s/%s/%s]: %s (npc=%s source=%s)",
                tostring(directive.guide_category), tostring(directive.target_mode),
                (directive.guide_status ~= "" and directive.guide_status) or "auto",
                tostring(directive.guide_name), tostring(is_forced_npc),
                tostring(directive.guide_source)
            )
        else
            tech_logf(
                "info",
                "未匹配到关卡攻略，使用默认策略 (primary='%s' secondary='%s' npc=%s)",
                primary, secondary, tostring(is_forced_npc)
            )
        end
    end

    -- 编队预设覆盖（仅 smart 模式；与 applyActiveFormationPreset 同序：在 onBattleStart 前）
    local preset_profile = apply_formation_preset(
        directive, mode, parsed.formation_id, rule ~= nil, is_forced_npc
    )
    local eff_profile_a = directive.force_safe and "safe" or (preset_profile or parsed.profile)

    apply_battle_start_hook(rule, directive, primary, secondary)

    local eff_profile = directive.force_safe and "safe" or eff_profile_a
    local poll_ms = (eff_profile == "safe") and 160 or 65

    local resolved_timing = timing_mod.resolve(eff_profile, parsed.timing or (plan and plan.timing or nil))
    local team_servants = {}
    local team_equips = {}
    if type(team) == "table" then
        if type(team.servant_ids) == "table" then
            for i = 1, math.min(6, #team.servant_ids) do team_servants[i] = math.floor(tonumber(team.servant_ids[i]) or 0) end
        end
        if type(team.equip_ids) == "table" then
            for i = 1, math.min(6, #team.equip_ids) do team_equips[i] = math.floor(tonumber(team.equip_ids[i]) or 0) end
        end
    end
    local telemetry = {
        won = false,
        turns = 0,
        elapsed_ms = 0,
        wait_cards_ms = {},
        attack_retaps = 0,
        card_stalls = 0,
        rc_neg2 = 0,
        unexpected_modal = 0,
        mc_used_count = 0,
        mc_used_turns = {},
        extra_cards_needed = false,
        wave_mismatch = false,
        servants = team_servants,
        equips = team_equips,
        mystic_code_id = (type(team) == "table" and math.floor(tonumber(team.mystic_code_id) or 0)) or 0,
        enemy_sig = "",
        turn_seq = {},
        mode = mode,
    }
    skills.set_runtime_timing(resolved_timing)
    skills.set_runtime_telemetry(telemetry)

    local classic_turn = classic_mod.new(cfg, eff_profile)
    local smart_turn = turn_mod.new({
        profile = eff_profile,
        directive = directive,
        rule = rule,
        skip_mc_probe = parsed.skip_mc_probe,
        skip_mc_turns = parsed.skip_mc_turns,
        pruned_skills = parsed.pruned_skills,
        telemetry = telemetry,
    })
    local plan_turn_obj = nil
    if mode == "plan" and plan then
        plan_turn_obj = plan_turn_mod.new(plan, eff_profile, telemetry)
    end

    local turn_hook = nil
    if type(raw_opts) == "table" and raw_opts ~= json.null and type(raw_opts.turn_hook) == "function" then
        turn_hook = raw_opts.turn_hook
    end

    local result = { won = false, turns = 0, rainbow = false, exceeded = false, aborted = false, telemetry = telemetry }
    local poll_ticks = 0
    local card_stall_ticks = 0
    local card_recover_tries = 0
    local unknown_ticks = 0
    local story = { blocked = 0 }
    local last_hint_probe_ms = 0
    local last_full_hint_probe_ms = 0
    local last_hint_probe_gen = 0
    local hint_probes = 0
    local hint_full_probes = 0
    local hint_probe_hits = 0
    local wait_start_ms = Svc.now_ms()
    local wait_polls = 0
    local battle_start_ms = wait_start_ms
    bh.take_perf()
    local total_refresh = 0
    local total_refresh_ns = 0
    local total_ocr = 0
    local total_ocr_ns = 0
    local total_tap = 0

    local function accumulate_perf(p)
        if type(p) ~= "table" then return end
        total_refresh = total_refresh + (tonumber(p.refresh_count) or 0)
        total_refresh_ns = total_refresh_ns + (tonumber(p.refresh_ns) or 0)
        total_ocr = total_ocr + (tonumber(p.ocr_count) or 0)
        total_ocr_ns = total_ocr_ns + (tonumber(p.ocr_ns) or 0)
        total_tap = total_tap + (tonumber(p.tap_count) or 0)
    end

    local function perf_fields(p)
        p = type(p) == "table" and p or {}
        return {
            refresh_count = tonumber(p.refresh_count) or 0,
            refresh_ns = tonumber(p.refresh_ns) or 0,
            ocr_count = tonumber(p.ocr_count) or 0,
            ocr_ns = tonumber(p.ocr_ns) or 0,
            tap_count = tonumber(p.tap_count) or 0,
            match_count = tonumber(p.match_count) or 0,
            match_ns = tonumber(p.match_ns) or 0,
            ocr_cache_hit = tonumber(p.ocr_cache_hit) or 0,
            frame_skip_count = tonumber(p.frame_skip_count) or 0,
            match_cache_hit = tonumber(p.match_cache_hit) or 0,
            prefilter_skip_count = tonumber(p.prefilter_skip_count) or 0,
        }
    end

    log("info", "战斗开始")

    local function tick_once(tick)
        wait_polls = wait_polls + 1
        local ok_refresh, refresh_err = bh.refresh()
        if not ok_refresh then
            sleep(poll_ms)
            return nil
        end

        if bh.is_turn_begin() then
            local menu_tok = bh.find_battle_menu_close()
            if menu_tok ~= 0 then
                log("warn", "战斗中检测到「战斗菜单」未关闭，先关闭菜单")
                bh.tap_detected(menu_tok)
                sleep(240)
                return nil
            end
            if result.turns > 0 then
                local p = perf_fields(bh.take_perf())
                accumulate_perf(p)
                local now_ms = Svc.now_ms()
                logf(
                    "debug",
                    "[perf] T%d动画等=%dms(轮询=%d) | 抓帧=%d/%dms skip=%d match=%d/%dms(cache=%d) pf=%d ocr=%d/%dms(cache=%d)",
                    result.turns, math.floor(now_ms - wait_start_ms), wait_polls,
                    p.refresh_count, math.floor(p.refresh_ns / 1000000), p.frame_skip_count,
                    p.match_count, math.floor(p.match_ns / 1000000), p.match_cache_hit,
                    p.prefilter_skip_count, p.ocr_count, math.floor(p.ocr_ns / 1000000), p.ocr_cache_hit
                )
            else
                local p0 = perf_fields(bh.take_perf())
                accumulate_perf(p0)
            end
            card_stall_ticks = 0
            card_recover_tries = 0
            unknown_ticks = 0
            story.blocked = 0
            result.turns = result.turns + 1
            if max_turns > 0 and result.turns > max_turns then
                logf("error", "超过单场回合上限 %d，停机", max_turns)
                result.exceeded = true
                result.won = false
                return result
            end
            if turn_hook then
                local hok, herr = pcall(turn_hook, result.turns)
                if not hok then
                    log("error", "turn_hook 调用失败: " .. tostring(herr))
                    result.aborted = true
                    return result
                end
            end
            if mode == "classic" then
                classic_turn:runTurn(result.turns)
            elseif mode == "plan" then
                if plan_turn_obj then
                    plan_turn_obj:runTurn(result.turns)
                else
                    smart_turn:runTurn(result.turns)
                end
            else
                smart_turn:runTurn(result.turns)
            end
            local pt = perf_fields(bh.take_perf())
            accumulate_perf(pt)
            logf(
                "debug",
                "[perf] T%d资源 抓帧=%d/%dms skip=%d match=%d/%dms(cache=%d) pf=%d ocr=%d/%dms(cache=%d) 点击=%d",
                result.turns, pt.refresh_count, math.floor(pt.refresh_ns / 1000000), pt.frame_skip_count,
                pt.match_count, math.floor(pt.match_ns / 1000000), pt.match_cache_hit,
                pt.prefilter_skip_count, pt.ocr_count, math.floor(pt.ocr_ns / 1000000),
                pt.ocr_cache_hit, pt.tap_count
            )
            wait_start_ms = Svc.now_ms()
            wait_polls = 0

        elseif bh.is_special_drop_suspended() then
            card_stall_ticks = 0
            unknown_ticks = 0
            log("warn", "特殊掉落挂起（羁绊礼装弹窗），发送 ESC")
            bh.tap_esc()
            sleep(250)
            return nil

        elseif (not result.rainbow) and bh.is_special_drop_rainbow_box() then
            result.rainbow = true
            log("warn", "检测到彩箱掉落")

        elseif bh.is_battle_finished() or (tick % 12 == 0 and bh.is_battle_result()) then
            local pw = perf_fields(bh.take_perf())
            accumulate_perf(pw)
            local tot_ms = math.floor(Svc.now_ms() - battle_start_ms)
            logf("info", "战斗胜利（回合 %d，耗时 %dms）", result.turns, tot_ms)
            tech_logf(
                "info",
                "战斗胜利 [总=%dms 回合=%d | 抓帧=%d/%dms ocr=%d/%dms 点击=%d]",
                tot_ms, result.turns, total_refresh, math.floor(total_refresh_ns / 1000000),
                total_ocr, math.floor(total_ocr_ns / 1000000), total_tap
            )
            tech_logf(
                "info", "提示页探测统计: 次数=%d 完整=%d 命中=%d",
                hint_probes, hint_full_probes, hint_probe_hits
            )
            result.won = true
            return result

        elseif bh.is_battle_defeated() then
            log("warn", "战斗败北")
            result.won = false
            return result

        elseif bh.are_command_cards_visible() then
            unknown_ticks = 0
            story.blocked = 0
            card_stall_ticks = card_stall_ticks + 1
            if card_stall_ticks >= 14 then
                if card_recover_tries >= 4 then
                    log("error", "选卡恢复失败，停机保留现场")
                    result.won = false
                    return result
                end
                log("warn", "检测到选卡界面停滞（可能宝具封印或漏点），自动补选普通指令卡")
                telemetry.card_stalls = telemetry.card_stalls + 1
                skills.recover_card_selection(eff_profile, card_recover_tries)
                card_recover_tries = card_recover_tries + 1
                card_stall_ticks = 0
            end

        else
            card_stall_ticks = 0
            unknown_ticks = unknown_ticks + 1
            if unknown_ticks >= 2 then
                if unknown_ticks == 2 or unknown_ticks % 8 == 0 then
                    local tok = bh.find_enemy_status_close()
                    if tok ~= 0 then
                        log("warn", "战斗中检测到状态弹窗（敌方状态变化/从者状态），点击叉号关闭")
                        bh.tap_detected(tok)
                        unknown_ticks = 0
                        sleep(200)
                        return nil
                    end
                    tok = bh.find_skill_modal_close()
                    if tok ~= 0 then
                        log("warn", "战斗中检测到详情/弹窗遮罩，点击右上角关闭")
                        bh.tap_detected(tok)
                        unknown_ticks = 0
                        sleep(200)
                        return nil
                    end
                    tok = bh.find_tutorial_advance()
                    if tok ~= 0 then
                        log("warn", "战斗中检测到教学说明遮罩，点击前进")
                        bh.tap_detected(tok)
                        unknown_ticks = 0
                        sleep(300)
                        return nil
                    end
                    if bh.is_interlude_list() or bh.is_on_map() or bh.is_gate_page() then
                        log("info", "已返回幕间列表/地图，战斗流程结束")
                        result.won = true
                        return result
                    end
                end
                if skip_story and unknown_ticks >= 14 and unknown_ticks % 6 == 0 then
                    local story_cue = (bh.find_confirm_yes() ~= 0) or (bh.find_skip() ~= 0) or
                        (bh.find_story_choice() ~= 0)
                    if story_cue and step_story_dialogue(story) then
                        unknown_ticks = 0
                        return nil
                    end
                end
            end
            if unknown_ticks >= 2 then
                local gen = bh.frame_gen() or 0
                if gen ~= last_hint_probe_gen then
                    local motion = bh.frame_motion_cells() or 0
                    local low_motion = (motion == 0)
                    local gap_ms = low_motion and 500 or 1200
                    local now = Svc.now_ms()
                    if last_hint_probe_ms == 0 or now - last_hint_probe_ms >= gap_ms then
                        last_hint_probe_gen = gen
                        last_hint_probe_ms = now
                        hint_probes = hint_probes + 1
                        local hp_tok = bh.find_screen_advance_hint()
                        if hp_tok ~= 0 then
                            unknown_ticks = 0
                            hint_probe_hits = hint_probe_hits + 1
                            bh.tap_detected(hp_tok)
                        else
                            local do_full = low_motion or last_full_hint_probe_ms == 0 or
                                now - last_full_hint_probe_ms >= 3000
                            if do_full then
                                last_full_hint_probe_ms = now
                                hint_full_probes = hint_full_probes + 1
                            end
                            local hint_tok
                            if do_full then
                                hint_tok = bh.find_tap_hint()
                            else
                                hint_tok = bh.find_tap_hint_bottom()
                            end
                            if hint_tok ~= 0 then
                                unknown_ticks = 0
                                hint_probe_hits = hint_probe_hits + 1
                                bh.tap_detected(hint_tok)
                            end
                        end
                    end
                end
            end
        end

        sleep(poll_ms)
        return nil
    end

    while Svc.cancelled() == 0 do
        local tick = poll_ticks
        poll_ticks = poll_ticks + 1
        local done = tick_once(tick)
        if done then
            telemetry.won = done.won == true
            telemetry.turns = done.turns or 0
            telemetry.elapsed_ms = math.max(0, math.floor(Svc.now_ms() - battle_start_ms))
            skills.set_runtime_timing(nil)
            skills.set_runtime_telemetry(nil)
            return done
        end
    end
    log("info", "战斗循环被取消")
    telemetry.won = false
    telemetry.turns = result.turns or 0
    telemetry.elapsed_ms = math.max(0, math.floor(Svc.now_ms() - battle_start_ms))
    skills.set_runtime_timing(nil)
    skills.set_runtime_telemetry(nil)
    return result
end

--- 执行一场战斗（同步；返回 {won,turns,rainbow,exceeded,aborted}）。
function M.run(opts)
    local parsed, err = M.parse_opts(opts)
    if not parsed then
        log("error", "battle: 参数非法: " .. tostring(err))
        return aborted_result()
    end
    return run_parsed(opts, parsed)
end

M.run_once = M.run

--- Lua VM 桥接入口：返回 1=获胜（未超回合/未中止），0=其他（失败/超回合/中止/参数无效）。
--- 同时经宿主 `__result` 通道发布本场紧凑遥测 JSON，供周回优化器消费（不影响原有 bool 返回契约）。
function M.run_code(opts)
    local r = M.run(opts)
    if type(r) == "table" and type(r.telemetry) == "table" then
        local ok, encoded = pcall(json.encode, r.telemetry)
        if ok and type(encoded) == "string" then
            pcall(H.rpc, "__result", encoded)
        end
    end
    if type(r) == "table" and r.won == true and not r.exceeded and not r.aborted then
        return 1
    end
    return 0
end

--- 只读策略匹配查询（MCP strategy_match）：把匹配结果 JSON 经宿主 `__result` 通道回传。
--- query_json: {"primary":"...","secondary":"..."}；返回 1 已发布 / 0 发布失败。
function M.strategy_match_publish(query_json)
    local q = json.decode(query_json or "{}")
    if type(q) ~= "table" or q == json.null or getmetatable(q) == json.array_mt then
        local out = {
            matched = false,
            reason = "bad_query",
            source_file = "games/fgo/battle/dist/battle.lua",
            rule_count = strategy_mod.count(),
        }
        H.rpc("__result", json.encode(out))
        return 0
    end
    local primary = type(q.primary) == "string" and q.primary or ""
    local secondary = type(q.secondary) == "string" and q.secondary or ""
    local out = {
        primary = primary,
        secondary = secondary,
        source_file = "games/fgo/battle/dist/battle.lua",
        rule_count = strategy_mod.count(),
    }
    local ok, rule, merr = pcall(strategy_mod.match, primary, secondary)
    if not ok then
        out.matched = false
        out.reason = "strategy_match_failed"
        out.error = tostring(rule)
    elseif merr then
        out.matched = false
        out.reason = "strategy_match_failed"
        out.error = tostring(merr)
    elseif not rule then
        out.matched = false
        out.reason = "no_key_matched"
    else
        local r = rule.rule or {}
        out.matched = true
        out.id = rule.id or ""
        out.name = r.name or ""
        out.category = r.category or ""
        out.target_mode = r.target_mode or "auto"
        out.status = (type(r.status) == "string" and #r.status > 0) and r.status or "auto"
        out.source = r.source or ""
        out.notes = r.notes or ""
        local keys = {}
        local rk = r.keys or {}
        for i = 1, #rk do keys[i] = rk[i] end
        out.keys = json.array(keys)
    end
    local raw = json.encode(out)
    local published = H.rpc("__result", raw)
    if published == nil then
        log("error", "策略匹配结果回传失败")
        return 0
    end
    return 1
end

--- 创建可复用战斗实例：obj:run() / obj:run_once() / obj()。
function M.create(opts)
    local parsed, err = M.parse_opts(opts)
    if not parsed then
        log("error", "battle: 参数非法: " .. tostring(err))
        local dead = {
            opts = nil,
            result = aborted_result(),
        }
        function dead:run() return self.result end
        function dead:run_once() return self.result end
        return setmetatable(dead, {
            __index = dead,
            __call = function(self) return self:run() end,
        })
    end
    local inst = { opts = parsed, result = nil }
    function inst:run()
        self.result = run_parsed(opts, self.opts)
        return self.result
    end
    function inst:run_once() return self:run() end
    return setmetatable(inst, {
        __index = inst,
        __call = function(self) return self:run() end,
    })
end

return M
