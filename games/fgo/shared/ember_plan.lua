-- 从者经验表与种火收益估算（Lua 版，平移 flows/_shared/ember_plan.ts）。
-- 仅用于估算/预算/日志；实际选卡以游戏显示的经验预览与等级预测为准。

local M = {}

local TAIL_90_99 = {
    12567000, 13021900, 13532000, 14116500, 14795000,
    15587500, 16514400, 17596500, 18855000,
}

function M.cumulative_servant_exp(level)
    if type(level) ~= "number" or level ~= level or level < 1 or level > 120 then return nil end
    local n = math.floor(level)
    if n <= 90 then
        return ((n - 1) * n * (n + 1) * 100) / 6
    end
    if n <= 99 then return TAIL_90_99[n - 90] end
    return TAIL_90_99[9] + (n - 99) * 20311500
end

function M.exp_between_levels(current, target)
    local a = M.cumulative_servant_exp(current)
    local b = M.cumulative_servant_exp(target)
    if a == nil or b == nil or target < current then return nil end
    return b - a
end

--- 单张种火经验：3^(星-1) × (同职阶/ALL ? 1200 : 1000) × 活动倍率（默认 1）。
function M.ember_card_exp(stars, matching_class, event_mult)
    local s = math.max(1, math.min(5, math.floor(stars or 1)))
    local base = (3 ^ (s - 1)) * (matching_class and 1200 or 1000)
    local mult = event_mult or 1
    if mult <= 0 then mult = 1 end
    -- JS Math.round: 四舍五入（.5 向上）
    return math.floor(base * mult + 0.5)
end

function M.estimate_ember_need(current, target, stars, matching_class, event_mult)
    local need_exp = M.exp_between_levels(current, target)
    if need_exp == nil then return nil end
    local y = M.ember_card_exp(stars, matching_class, event_mult)
    return {
        need_exp = need_exp,
        need_cards = y > 0 and math.ceil(need_exp / y) or 0,
        yield_per_card = y,
    }
end

function M.parse_first_int_loose(text)
    local s = tostring(text or ""):gsub(",", "")
    local m = s:match("%d+")
    if not m then return nil end
    return tonumber(m)
end

function M.parse_last_int_loose(text)
    local s = tostring(text or ""):gsub(",", "")
    local last = nil
    for m in s:gmatch("%d+") do last = m end
    if not last then return nil end
    return tonumber(last)
end

return M
