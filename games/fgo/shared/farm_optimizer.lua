-- 周回编队级自动优化闭环（纯 Lua，位于 shared 层，禁止 require battle）。
-- 职责：
--   1. 按编队指纹（关卡 + 6 槽从者/礼装 + 助战 + 御主礼装 + 策略/剧本哈希）分桶隔离；
--   2. 读写 <安装目录>/farm_profiles.json（LRU 64 桶 × 每桶滚动 20 场样本）；
--   3. P95 + AIMD 时序自适应与无效御主技能探测跳过；
--   4. 连续 3 场稳态 3T/固定回合序列自动固化为 auto_plan（waves[] + turns[]），异常立即回退；
--   5. 接入离线 laplace_check 技能剪枝建议，实机一旦补刀/拖回合立刻恢复并写入 prune_blacklist。

local json = require("shared.json")
local timing = require("shared.farm_timing")
local host = require("shared.host")

local M = {}

M.FILE = "farm_profiles.json"
M.SCHEMA_VERSION = 1
M.MAX_PROFILES = 64
M.MAX_SAMPLES = 20
M.STABLE_SEQ_TO_PLAN = 3
M.MAX_AUTO_PLAN_TURNS = 6
M.MIN_BATTLES_SKIP_MC = 3

local function is_obj(v)
    return type(v) == "table" and v ~= json.null
end

local function trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function int_list(arr, max_len)
    local out = {}
    if type(arr) ~= "table" or arr == json.null then return out end
    local n = math.min(#arr, max_len or 6)
    for i = 1, n do
        out[i] = math.floor(tonumber(arr[i]) or 0)
    end
    return out
end

local function str_list(arr)
    local out = {}
    if type(arr) ~= "table" or arr == json.null then return out end
    for i = 1, #arr do
        if type(arr[i]) == "string" and arr[i] ~= "" then
            out[#out + 1] = arr[i]
        end
    end
    return out
end

local function num_list(arr, limit)
    local out = {}
    if type(arr) ~= "table" or arr == json.null then return out end
    local start_i = 1
    if limit and #arr > limit then start_i = #arr - limit + 1 end
    for i = start_i, #arr do
        local v = tonumber(arr[i])
        if v and v == v and v ~= math.huge and v ~= -math.huge and v >= 0 then
            out[#out + 1] = math.floor(v + 0.5)
        end
    end
    return out
end

local function push_sample(list, val, limit)
    local v = tonumber(val)
    if not v or v ~= v or v == math.huge or v == -math.huge or v < 0 then return list end
    list[#list + 1] = math.floor(v + 0.5)
    local cap = limit or M.MAX_SAMPLES
    while #list > cap do
        table.remove(list, 1)
    end
    return list
end

local function mean(list)
    if type(list) ~= "table" or #list == 0 then return 0 end
    local sum = 0
    for i = 1, #list do sum = sum + (tonumber(list[i]) or 0) end
    return math.floor(sum / #list + 0.5)
end

-- 纯 Lua FNV-1a 32 位哈希（LuaJIT `bit` 可用；回退算术模实现以便任何 Lua 5.1 环境通过）。
local has_bit, bitlib = pcall(require, "bit")
local function fnv1a_hex(s)
    local h = 2166136261
    for i = 1, #s do
        local b = string.byte(s, i)
        if has_bit and bitlib then
            h = bitlib.bxor(h, b)
            -- 2^24 + 2^8 + 0x93 = 16777619，拆分避免 float53 溢出。
            local hi = math.floor(h / 65536)
            local lo = h - hi * 65536
            local p = (lo * 16777619 + (hi * 16777619) % 65536 * 65536) % 4294967296
            h = p < 0 and (p + 4294967296) or p
        else
            -- 简单 XOR（仅 8 位字节）。
            local res = 0
            local a, c, pow = h, b, 1
            for _ = 1, 8 do
                local ba = a % 2
                local bc = c % 2
                if ba ~= bc then res = res + pow end
                a = math.floor(a / 2)
                c = math.floor(c / 2)
                pow = pow * 2
            end
            h = (a * 256 + res) % 4294967296
            local hi = math.floor(h / 65536)
            local lo = h - hi * 65536
            h = (lo * 16777619 + (hi * 16777619) % 65536 * 65536) % 4294967296
        end
    end
    return string.format("%08x", h)
end

local function normalize_quest(s)
    local t = string.lower(trim(tostring(s or "")))
    t = t:gsub("%s+", "")
    return t
end

function M.hash_text(s)
    return fnv1a_hex(tostring(s or ""))
end

--- 根据关卡 + 编队阵容生成稳定隔离指纹。任一槽位/礼装/御主礼装/助战变化都会切到新桶。
function M.build_lineup_key(info)
    info = type(info) == "table" and info or {}
    local quest = normalize_quest(info.quest_key or info.quest_title or "")
    local servants = int_list(info.servants, 6)
    local equips = int_list(info.equips, 6)
    local sup_id = math.floor(tonumber(info.support_servant_id) or tonumber(info.support_collection_no) or 0)
    local mc_id = math.floor(tonumber(info.mystic_code_id) or 0)
    local strat = trim(tostring(info.strategy or "auto"))
    local plan_hash = trim(tostring(info.plan_hash or ""))
    local enemy_sig = trim(tostring(info.enemy_sig or ""))

    local canonical = table.concat({
        "q=" .. quest,
        "s=" .. table.concat(servants, ","),
        "e=" .. table.concat(equips, ","),
        "sup=" .. tostring(sup_id),
        "mc=" .. tostring(mc_id),
        "st=" .. strat,
        "pl=" .. plan_hash,
        "en=" .. enemy_sig,
    }, "|")
    local h = fnv1a_hex(canonical)
    local short_s = {}
    for i = 1, math.min(3, #servants) do
        if servants[i] > 0 then short_s[#short_s + 1] = tostring(servants[i]) end
    end
    local tag = #short_s > 0 and table.concat(short_s, "-") or "team"
    return "fp_" .. tag .. "_" .. h
end

local function new_object()
    return setmetatable({}, json.object_mt)
end

function M.empty_store()
    return {
        version = M.SCHEMA_VERSION,
        updated_at = 0,
        profiles = new_object(),
    }
end

local function sanitize_plan(p)
    if not is_obj(p) then return nil end
    local has_turns = is_obj(p.turns) and #p.turns > 0
    local has_waves = is_obj(p.waves) and #p.waves > 0
    if not has_turns and not has_waves then return nil end
    return {
        turns = has_turns and p.turns or json.array({}),
        waves = has_waves and p.waves or json.array({}),
        skip_mc_probe = p.skip_mc_probe == true,
    }
end

local function sanitize_profile(key, raw)
    raw = is_obj(raw) and raw or {}
    local prof = (raw.battle_profile == "safe") and "safe" or "fast"
    local p = {
        lineup_key = tostring(raw.lineup_key or key or ""),
        quest_title = tostring(raw.quest_title or ""),
        servants = json.array(int_list(raw.servants, 6)),
        equips = json.array(int_list(raw.equips, 6)),
        support_servant_id = math.floor(tonumber(raw.support_servant_id) or 0),
        mystic_code_id = math.floor(tonumber(raw.mystic_code_id) or 0),
        strategy = tostring(raw.strategy or "auto"),
        battle_profile = prof,
        battles = math.floor(tonumber(raw.battles) or 0),
        wins = math.floor(tonumber(raw.wins) or 0),
        avg_elapsed_ms = math.floor(tonumber(raw.avg_elapsed_ms) or 0),
        p95_elapsed_ms = math.floor(tonumber(raw.p95_elapsed_ms) or 0),
        p95_wait_cards_ms = math.floor(tonumber(raw.p95_wait_cards_ms) or 0),
        clean_streak = math.floor(tonumber(raw.clean_streak) or 0),
        backoff_count = math.floor(tonumber(raw.backoff_count) or 0),
        tighten_count = math.floor(tonumber(raw.tighten_count) or 0),
        anomaly_count = math.floor(tonumber(raw.anomaly_count) or 0),
        last_used_at = math.floor(tonumber(raw.last_used_at) or 0),
        mc_used_total = math.floor(tonumber(raw.mc_used_total) or 0),
        mc_used_turns = new_object(),
        elapsed_samples = json.array(num_list(raw.elapsed_samples, M.MAX_SAMPLES)),
        wait_cards_samples = json.array(num_list(raw.wait_cards_samples, M.MAX_SAMPLES)),
        timing = timing.resolve(prof, raw.timing),
        last_seq_sig = tostring(raw.last_seq_sig or ""),
        stable_seq_streak = math.floor(tonumber(raw.stable_seq_streak) or 0),
        target_turns = math.floor(tonumber(raw.target_turns) or 0),
        auto_plan_enabled = raw.auto_plan_enabled == true,
        auto_plan_turns = math.floor(tonumber(raw.auto_plan_turns) or 0),
        auto_plan_rollbacks = math.floor(tonumber(raw.auto_plan_rollbacks) or 0),
        auto_plan_disabled = raw.auto_plan_disabled == true,
        auto_plan = sanitize_plan(raw.auto_plan),
        pruned_skills = json.array(str_list(raw.pruned_skills)),
        prune_blacklist = json.array(str_list(raw.prune_blacklist)),
        prune_source = tostring(raw.prune_source or ""),
        prune_saved_ms = math.floor(tonumber(raw.prune_saved_ms) or 0),
        enemy_sig = tostring(raw.enemy_sig or ""),
    }
    if is_obj(raw.mc_used_turns) then
        for k, v in pairs(raw.mc_used_turns) do
            if tonumber(v) and tonumber(v) > 0 then
                p.mc_used_turns[tostring(k)] = math.floor(tonumber(v))
            end
        end
    end
    return p
end

local function trim_lru(store)
    local keys = {}
    for k, _ in pairs(store.profiles) do keys[#keys + 1] = k end
    if #keys <= M.MAX_PROFILES then return end
    table.sort(keys, function(a, b)
        local pa = store.profiles[a]
        local pb = store.profiles[b]
        return (pa and pa.last_used_at or 0) < (pb and pb.last_used_at or 0)
    end)
    local drop = #keys - M.MAX_PROFILES
    for i = 1, drop do
        store.profiles[keys[i]] = nil
    end
end

function M.load_store(io_opts)
    local read_fn = (io_opts and io_opts.read_data) or host.read_data
    local ok, raw = pcall(read_fn, M.FILE)
    if not ok or type(raw) ~= "string" or raw == "" then
        return M.empty_store()
    end
    local okd, obj = pcall(json.decode, raw)
    if not okd or not is_obj(obj) or not is_obj(obj.profiles) then
        return M.empty_store()
    end
    local store = M.empty_store()
    store.updated_at = math.floor(tonumber(obj.updated_at) or 0)
    for k, v in pairs(obj.profiles) do
        if type(k) == "string" and k ~= "" and is_obj(v) then
            store.profiles[k] = sanitize_profile(k, v)
        end
    end
    trim_lru(store)
    return store
end

function M.save_store(store, io_opts)
    local write_fn = (io_opts and io_opts.write_data) or host.write_data
    local now_fn = (io_opts and io_opts.now_ms) or host.now_ms
    store.version = M.SCHEMA_VERSION
    local nok, ts = pcall(now_fn)
    if nok and type(ts) == "number" then
        store.updated_at = math.floor(ts)
    end
    trim_lru(store)
    local ok, written, err = pcall(write_fn, M.FILE, json.encode(store))
    if not ok or written ~= true then
        return false, tostring(err or written)
    end
    return true, nil
end

function M.get_or_create(store, lineup_key, meta)
    meta = type(meta) == "table" and meta or {}
    local existing = store.profiles[lineup_key]
    if existing then
        if meta.quest_title and meta.quest_title ~= "" then
            existing.quest_title = tostring(meta.quest_title)
        end
        return existing
    end
    local p = sanitize_profile(lineup_key, {
        lineup_key = lineup_key,
        quest_title = meta.quest_title or "",
        servants = meta.servants or {},
        equips = meta.equips or {},
        support_servant_id = meta.support_servant_id or 0,
        mystic_code_id = meta.mystic_code_id or 0,
        strategy = meta.strategy or "auto",
        battle_profile = meta.battle_profile or "fast",
        enemy_sig = meta.enemy_sig or "",
    })
    store.profiles[lineup_key] = p
    return p
end

local function list_to_set(arr)
    local s = {}
    if type(arr) ~= "table" then return s end
    for i = 1, #arr do
        if type(arr[i]) == "string" and arr[i] ~= "" then s[arr[i]] = true end
    end
    return s
end

local function set_to_sorted_list(s)
    local out = {}
    for k, v in pairs(s) do
        if v then out[#out + 1] = k end
    end
    table.sort(out)
    return out
end

--- 为 fgo.battle-once-telemetry 构造优化覆盖参数。
--- explicit_plan_or_preset: true 时不覆盖用户手选剧本/预设，但仍注入时序与安全剪枝。
function M.build_battle_args_patch(profile, opts)
    opts = type(opts) == "table" and opts or {}
    if not profile then return {} end
    local patch = {
        timing = timing.resolve(profile.battle_profile, profile.timing),
    }
    -- 无效御主技能探测跳过：仅在连续积累 ≥ MIN_BATTLES_SKIP_MC 场且零次使用御主技能时开启。
    if profile.battles >= M.MIN_BATTLES_SKIP_MC and profile.mc_used_total == 0 then
        patch.skip_mc_probe = true
    end
    -- 仅放行未拉黑的剪枝技能。
    local bl = list_to_set(profile.prune_blacklist)
    local allowed_prune = {}
    for i = 1, #profile.pruned_skills do
        local sid = profile.pruned_skills[i]
        if not bl[sid] then allowed_prune[#allowed_prune + 1] = sid end
    end
    if #allowed_prune > 0 then
        patch.pruned_skills = json.array(allowed_prune)
    end
    -- 自动固化剧本：用户未指定 plan/preset、未被回滚禁用且已有有效剧本时启用。
    if (not opts.explicit_plan_or_preset)
        and profile.auto_plan_enabled == true
        and profile.auto_plan_disabled ~= true
        and sanitize_plan(profile.auto_plan) ~= nil then
        patch.plan_data = profile.auto_plan
    end
    return patch
end

--- 将 telemetry.turn_seq 转为标准签名与 plan_turn 兼容的 { waves, turns } 结构。
local function build_plan_from_seq(turn_seq)
    if type(turn_seq) ~= "table" or #turn_seq == 0 then return nil, "" end
    if #turn_seq > M.MAX_AUTO_PLAN_TURNS then return nil, "" end
    local sig_parts = {}
    local turns = {}
    local waves = {}
    local any_mc = false
    for i = 1, #turn_seq do
        local row = turn_seq[i]
        if type(row) ~= "table" then return nil, "" end
        local w = math.max(1, math.floor(tonumber(row.wave) or 1))
        local skills_s = trim(tostring(row.servant_skills or ""))
        local mc_s = trim(tostring(row.master_skills or ""))
        local swap_s = trim(tostring(row.swap_skill or ""))
        local np = math.floor(tonumber(row.noble_phantasm) or 0)
        local tgt = math.floor(tonumber(row.target) or 0)
        local cards_s = trim(tostring(row.cards or ""))
        if mc_s ~= "" or swap_s ~= "" then any_mc = true end
        local item = {
            servant_skills = skills_s,
            master_skills = mc_s,
            swap_skill = swap_s,
            noble_phantasm = np,
            target = (tgt >= 6 and tgt <= 8) and tgt or 0,
            cards = cards_s,
            skip_mc_probe = (mc_s == "" and swap_s == ""),
        }
        turns[#turns + 1] = item
        if not waves[w] then waves[w] = {} end
        waves[w][#waves[w] + 1] = item
        sig_parts[#sig_parts + 1] = string.format(
            "w%d:%s|%s|%s|%d|%d", w, skills_s, mc_s, swap_s, np, item.target
        )
    end
    -- 仅压缩为密集 waves 数组，若跳号则清空 waves 回退 turns[]。
    local max_w = 0
    for w, _ in pairs(waves) do
        if w > max_w then max_w = w end
    end
    local dense_waves = {}
    for w = 1, max_w do
        if not waves[w] then
            dense_waves = {}
            break
        end
        dense_waves[w] = json.array(waves[w])
    end
    return {
        turns = json.array(turns),
        waves = json.array(dense_waves),
        skip_mc_probe = not any_mc,
    }, table.concat(sig_parts, ";")
end

--- 记录单场战斗遥测并执行 AIMD、稳态固化与异常回滚。
--- 返回 { profile, actions = { ... } }，actions 描述日志摘要动作。
function M.record_battle(store, lineup_key, telemetry, meta)
    meta = type(meta) == "table" and meta or {}
    telemetry = type(telemetry) == "table" and telemetry or {}
    local p = M.get_or_create(store, lineup_key, meta)
    local actions = {}

    local won = telemetry.won == true
    local turns = math.floor(tonumber(telemetry.turns) or 0)
    local elapsed_ms = math.floor(tonumber(telemetry.elapsed_ms) or 0)
    local used_auto_plan = meta.used_auto_plan == true
    local active_pruned = str_list(meta.active_pruned_skills)
    local now_ts = math.floor(tonumber(meta.now_ms) or 0)
    if now_ts > 0 then p.last_used_at = now_ts end

    -- 补全编队身份快照（以战斗实际读取为准）。
    if type(telemetry.servants) == "table" and #telemetry.servants > 0 then
        p.servants = json.array(int_list(telemetry.servants, 6))
    end
    if type(telemetry.equips) == "table" and #telemetry.equips > 0 then
        p.equips = json.array(int_list(telemetry.equips, 6))
    end
    local mc_id = tonumber(telemetry.mystic_code_id) or 0
    if mc_id > 0 then p.mystic_code_id = math.floor(mc_id) end
    if type(telemetry.enemy_sig) == "string" and telemetry.enemy_sig ~= "" then
        p.enemy_sig = telemetry.enemy_sig
    end

    p.battles = p.battles + 1
    if won then p.wins = p.wins + 1 end
    if won and elapsed_ms > 0 then
        push_sample(p.elapsed_samples, elapsed_ms, M.MAX_SAMPLES)
        p.avg_elapsed_ms = mean(p.elapsed_samples)
        p.p95_elapsed_ms = timing.percentile(p.elapsed_samples, 0.95)
    end
    local wc_samples = num_list(telemetry.wait_cards_ms, M.MAX_SAMPLES)
    for i = 1, #wc_samples do
        push_sample(p.wait_cards_samples, wc_samples[i], M.MAX_SAMPLES)
    end
    p.p95_wait_cards_ms = timing.percentile(p.wait_cards_samples, 0.95)

    local anomalies = {
        attack_retaps = tonumber(telemetry.attack_retaps) or 0,
        card_stalls = tonumber(telemetry.card_stalls) or 0,
        rc_neg2 = tonumber(telemetry.rc_neg2) or 0,
        unexpected_modal = tonumber(telemetry.unexpected_modal) or 0,
    }
    local has_anomaly = (anomalies.attack_retaps + anomalies.card_stalls + anomalies.rc_neg2 + anomalies.unexpected_modal) > 0
    if has_anomaly then p.anomaly_count = p.anomaly_count + 1 end

    -- P95 + AIMD 时序更新。
    local aimd = timing.update_aimd(p.timing, p.battle_profile, p.clean_streak, p.wait_cards_samples, anomalies)
    p.timing = aimd.timing
    p.clean_streak = aimd.clean_streak
    if aimd.backed_off then
        p.backoff_count = p.backoff_count + 1
        actions[#actions + 1] = "aimd_backoff"
    elseif aimd.tightened then
        p.tighten_count = p.tighten_count + 1
        actions[#actions + 1] = "aimd_tighten"
    end

    -- 御主技能使用统计。
    local mc_used = math.floor(tonumber(telemetry.mc_used_count) or 0)
    p.mc_used_total = p.mc_used_total + mc_used
    if is_obj(telemetry.mc_used_turns) then
        for i = 1, #telemetry.mc_used_turns do
            local tno = tostring(math.floor(tonumber(telemetry.mc_used_turns[i]) or 0))
            p.mc_used_turns[tno] = (p.mc_used_turns[tno] or 0) + 1
        end
    end

    -- 剪枝技能实机回滚守卫：拖回合 / 补刀 / 战败立刻拉黑并恢复。
    local expected_turns = p.target_turns > 0 and p.target_turns or 3
    if #active_pruned > 0 and ((not won) or turns > expected_turns or telemetry.extra_cards_needed == true) then
        local bl = list_to_set(p.prune_blacklist)
        for i = 1, #active_pruned do bl[active_pruned[i]] = true end
        p.prune_blacklist = json.array(set_to_sorted_list(bl))
        local keep = {}
        for i = 1, #p.pruned_skills do
            if not bl[p.pruned_skills[i]] then keep[#keep + 1] = p.pruned_skills[i] end
        end
        p.pruned_skills = json.array(keep)
        p.clean_streak = 0
        actions[#actions + 1] = "prune_rollback"
    end

    -- 自动固化剧本实机回滚守卫：波次异常 / 拖回合 / 战败立刻退回 smart。
    if used_auto_plan and ((not won) or telemetry.wave_mismatch == true or (p.auto_plan_turns > 0 and turns > p.auto_plan_turns)) then
        p.auto_plan_enabled = false
        p.auto_plan_disabled = true
        p.auto_plan_rollbacks = p.auto_plan_rollbacks + 1
        p.stable_seq_streak = 0
        actions[#actions + 1] = "auto_plan_rollback"
    end

    -- 稳态序列录制：仅在 smart 模式下、未手工指定剧本、无异常、且未拉黑禁用时自动固化。
    if won and (not has_anomaly) and (not used_auto_plan) and (not meta.explicit_plan_or_preset)
        and p.auto_plan_disabled ~= true and turns > 0 and turns <= M.MAX_AUTO_PLAN_TURNS then
        local built_plan, sig = build_plan_from_seq(telemetry.turn_seq)
        if built_plan and sig ~= "" then
            if p.last_seq_sig == sig then
                p.stable_seq_streak = p.stable_seq_streak + 1
            else
                p.last_seq_sig = sig
                p.stable_seq_streak = 1
            end
            if p.target_turns == 0 or turns < p.target_turns then
                p.target_turns = turns
            end
            if p.stable_seq_streak >= M.STABLE_SEQ_TO_PLAN then
                p.auto_plan = built_plan
                p.auto_plan_enabled = true
                p.auto_plan_turns = turns
                actions[#actions + 1] = "auto_plan_promoted"
            end
        end
    end

    return { profile = p, actions = actions }
end

--- 合入离线 laplace_check.zig 输出的剪枝建议，严格尊重实机 prune_blacklist。
function M.apply_prune_suggestions(store, lineup_key, report)
    if not is_obj(report) then return false, "report must be object" end
    local p = store.profiles[lineup_key]
    if not p then
        p = M.get_or_create(store, lineup_key, { quest_title = report.quest_title or "" })
    end
    local bl = list_to_set(p.prune_blacklist)
    local cur = list_to_set(p.pruned_skills)
    local incoming = str_list(report.prunable_skills)
    local added = 0
    for i = 1, #incoming do
        local sid = incoming[i]
        if (not bl[sid]) and (not cur[sid]) then
            cur[sid] = true
            added = added + 1
        end
    end
    p.pruned_skills = json.array(set_to_sorted_list(cur))
    p.prune_source = "laplace_check"
    p.prune_saved_ms = math.floor(tonumber(report.estimated_saved_ms) or 0)
    return true, added
end

function M.reset_profile(store, lineup_key)
    local key = trim(tostring(lineup_key or ""))
    if key == "" then
        store.profiles = new_object()
        return true
    end
    if store.profiles[key] then
        store.profiles[key] = nil
        return true
    end
    return false
end

return M
