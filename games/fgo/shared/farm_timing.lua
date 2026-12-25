-- 周回动作时序参数与 P95 + AIMD 数学模型（纯 Lua，位于 shared 层，供 farm_optimizer 与 battle 共用）。
-- 所有参数均带硬上下界，绝不跳过任何识别确认步骤。

local M = {}

M.KEYS = {
    "card_pick_delay_ms",
    "card_tail_delay_ms",
    "wait_cards_init_ms",
    "wait_cards_settle_ms",
    "wait_turn_init_ms",
    "skill_anim_gap_ms",
    "wait_cards_poll_ms",
    "wait_turn_poll_ms",
}

M.BOUNDS = {
    card_pick_delay_ms   = { min = 35,  max = 180 },
    card_tail_delay_ms   = { min = 10,  max = 90  },
    wait_cards_init_ms   = { min = 120, max = 450 },
    wait_cards_settle_ms = { min = 40,  max = 160 },
    wait_turn_init_ms    = { min = 30,  max = 200 },
    skill_anim_gap_ms    = { min = 20,  max = 120 },
    wait_cards_poll_ms   = { min = 30,  max = 110 },
    wait_turn_poll_ms    = { min = 30,  max = 110 },
}

-- 默认值与 2026-12-25 实机提速验证后的基线完全一致。
M.DEFAULTS = {
    fast = {
        card_pick_delay_ms   = 55,
        card_tail_delay_ms   = 20,
        wait_cards_init_ms   = 260,
        wait_cards_settle_ms = 75,
        wait_turn_init_ms    = 45,
        skill_anim_gap_ms    = 30,
        wait_cards_poll_ms   = 45,
        wait_turn_poll_ms    = 45,
    },
    safe = {
        card_pick_delay_ms   = 80,
        card_tail_delay_ms   = 30,
        wait_cards_init_ms   = 380,
        wait_cards_settle_ms = 100,
        wait_turn_init_ms    = 90,
        skill_anim_gap_ms    = 60,
        wait_cards_poll_ms   = 60,
        wait_turn_poll_ms    = 70,
    },
}

M.CLEAN_STREAK_TO_TIGHTEN = 3
M.BACKOFF_FACTOR = 1.25
M.TIGHTEN_STEP_RATIO = 0.10
M.TIGHTEN_STEP_MIN_MS = 10
M.WAIT_CARDS_SAFETY_MARGIN_MS = 40

local function is_finite_number(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

function M.clamp(key, val)
    local b = M.BOUNDS[key]
    if not b then return nil end
    if not is_finite_number(val) then return nil end
    local n = math.floor(val + 0.5)
    if n < b.min then return b.min end
    if n > b.max then return b.max end
    return n
end

function M.defaults_for(profile)
    local src = profile == "safe" and M.DEFAULTS.safe or M.DEFAULTS.fast
    local out = {}
    for i = 1, #M.KEYS do
        local k = M.KEYS[i]
        out[k] = src[k]
    end
    return out
end

--- 将可选 override 合入 profile 默认值并逐项限幅，返回一个干净的新表。
function M.resolve(profile, override)
    local out = M.defaults_for(profile)
    if type(override) ~= "table" then return out end
    for i = 1, #M.KEYS do
        local k = M.KEYS[i]
        local clamped = M.clamp(k, override[k])
        if clamped ~= nil then
            out[k] = clamped
        end
    end
    return out
end

--- 从数值数组计算最近秩分位数（p ∈ (0, 1]，默认 0.95）。空数组返回 0。
function M.percentile(samples, p)
    if type(samples) ~= "table" or #samples == 0 then return 0 end
    local sorted = {}
    for i = 1, #samples do
        local v = samples[i]
        if is_finite_number(v) and v >= 0 then
            sorted[#sorted + 1] = v
        end
    end
    if #sorted == 0 then return 0 end
    table.sort(sorted)
    local pct = is_finite_number(p) and p or 0.95
    if pct <= 0 then return sorted[1] end
    if pct >= 1 then return sorted[#sorted] end
    local idx = math.ceil(pct * #sorted)
    if idx < 1 then idx = 1 end
    if idx > #sorted then idx = #sorted end
    return math.floor(sorted[idx] + 0.5)
end

local function tighten_toward(cur, target, min_val)
    if cur <= target then return cur end
    local step = math.max(M.TIGHTEN_STEP_MIN_MS, math.floor(cur * M.TIGHTEN_STEP_RATIO + 0.5))
    local nxt = cur - step
    if nxt < target then nxt = target end
    if nxt < min_val then nxt = min_val end
    return nxt
end

local function backoff_param(cur, key)
    local b = M.BOUNDS[key]
    local nxt = math.ceil(cur * M.BACKOFF_FACTOR)
    if nxt == cur then nxt = cur + M.TIGHTEN_STEP_MIN_MS end
    if nxt > b.max then nxt = b.max end
    return nxt
end

--- 根据本场异常与滚动等卡样本更新 AIMD 时序参数。
--- anomalies: { attack_retaps, card_stalls, rc_neg2, unexpected_modal }
--- 返回 { timing, clean_streak, backed_off, tightened }。
function M.update_aimd(current_timing, profile, clean_streak, wait_cards_samples, anomalies)
    local t = M.resolve(profile, current_timing)
    local a = type(anomalies) == "table" and anomalies or {}
    local retaps = tonumber(a.attack_retaps) or 0
    local stalls = tonumber(a.card_stalls) or 0
    local rc2 = tonumber(a.rc_neg2) or 0
    local modals = tonumber(a.unexpected_modal) or 0
    local backed_off = false
    local tightened = false

    if retaps > 0 or stalls > 0 or rc2 > 0 or modals > 0 then
        -- 乘性回退（MD）：只回退受影响的参数，绝不放宽模板阈值。
        if retaps > 0 or modals > 0 then
            t.wait_cards_init_ms = backoff_param(t.wait_cards_init_ms, "wait_cards_init_ms")
            t.wait_cards_settle_ms = backoff_param(t.wait_cards_settle_ms, "wait_cards_settle_ms")
            t.wait_cards_poll_ms = backoff_param(t.wait_cards_poll_ms, "wait_cards_poll_ms")
        end
        if stalls > 0 then
            t.card_pick_delay_ms = backoff_param(t.card_pick_delay_ms, "card_pick_delay_ms")
            t.card_tail_delay_ms = backoff_param(t.card_tail_delay_ms, "card_tail_delay_ms")
            t.wait_cards_settle_ms = backoff_param(t.wait_cards_settle_ms, "wait_cards_settle_ms")
        end
        if rc2 > 0 then
            t.wait_turn_init_ms = backoff_param(t.wait_turn_init_ms, "wait_turn_init_ms")
            t.wait_turn_poll_ms = backoff_param(t.wait_turn_poll_ms, "wait_turn_poll_ms")
            t.skill_anim_gap_ms = backoff_param(t.skill_anim_gap_ms, "skill_anim_gap_ms")
        end
        return {
            timing = t,
            clean_streak = 0,
            backed_off = true,
            tightened = false,
        }
    end

    local streak = (tonumber(clean_streak) or 0) + 1
    if streak >= M.CLEAN_STREAK_TO_TIGHTEN then
        -- 加性收紧（AI）：等待类参数朝 P95-margin 收敛（始终 >= 下界），点击间隔逐步探底。
        local p95_wc = M.percentile(wait_cards_samples, 0.95)
        local target_init = M.BOUNDS.wait_cards_init_ms.min
        if p95_wc > 0 then
            local est = p95_wc - M.WAIT_CARDS_SAFETY_MARGIN_MS
            target_init = M.clamp("wait_cards_init_ms", est) or target_init
            -- 如果观测到 P95 远高于当前 init，不盲目压低，保留在当前值以下或相等。
            if target_init > t.wait_cards_init_ms then target_init = t.wait_cards_init_ms end
        end
        local function try_tighten(k, target)
            local prev = t[k]
            local nxt = tighten_toward(prev, target, M.BOUNDS[k].min)
            if nxt ~= prev then
                t[k] = nxt
                tightened = true
            end
        end
        try_tighten("wait_cards_init_ms", target_init)
        try_tighten("wait_cards_settle_ms", M.BOUNDS.wait_cards_settle_ms.min)
        try_tighten("card_pick_delay_ms", M.BOUNDS.card_pick_delay_ms.min)
        try_tighten("card_tail_delay_ms", M.BOUNDS.card_tail_delay_ms.min)
        try_tighten("wait_turn_init_ms", M.BOUNDS.wait_turn_init_ms.min)
        try_tighten("skill_anim_gap_ms", M.BOUNDS.skill_anim_gap_ms.min)
        streak = 0
    end

    return {
        timing = t,
        clean_streak = streak,
        backed_off = backed_off,
        tightened = tightened,
    }
end

return M
