-- 选卡打分（纯逻辑，无宿主/设备依赖；逐字平移 games/fgo/core/card.zig）。
-- 注意：相对 Zig 的 1-based 换算——cards 为 1..5 数组；颜色/相性枚举保持 0 基
-- （0=Arts/Quick/Buster 对应 card.zig 的 color 0/1/2、resist 0/1/2）。
-- combo 为 1..3 的 cards 下标表（1 基）。

local M = {}

-- 卡色权重（序 arts / quick / buster，0 基索引）。
M.color_weight = { [0] = 0.8, [1] = 1.0, [2] = 1.1 }
-- 相性权重（0 普通 / 1 弱点 / 2 抗性）。
M.resist_weight = { [0] = 1.0, [1] = 1.7, [2] = 0.6 }
-- 出牌位置权重（第 1/2/3 张，1 基索引）。
M.position_weight = { 1.0, 1.2, 1.4 }

local function color_w(c)
    return M.color_weight[c.color or 0]
end

local function resist_w(c)
    return M.resist_weight[c.resist or 0]
end

local function is_sealed(c)
    return c.sealed == true
end

--- 一个有序三组合的分数（ClassicTurn.selectCard 公式逐字平移，见 card.zig）。
function M.combo_score(cards, combo)
    local first = cards[combo[1]]
    local second = cards[combo[2]]
    local third = cards[combo[3]]
    local first_bonus = 0.0
    if color_w(first) == 1.1 then first_bonus = 0.3 end
    local c1, c2, c3 = first.color or 0, second.color or 0, third.color or 0
    local color_chain = (c1 == c2 and c2 == c3)
    local g1, g2, g3 = first.group or 0, second.group or 0, third.group or 0
    local same_group = (g1 == g2 and g2 == g3)

    local any_sealed = false
    local score = 0.0
    for pos = 1, 3 do
        local c = cards[combo[pos]]
        if is_sealed(c) then any_sealed = true end
        local crit_rate = (c.crit_stars or 0) / 10.0
        local alive = 1.0
        if is_sealed(c) then alive = 0.0 end
        local term = (first_bonus + M.position_weight[pos] * color_w(c)) *
            (1.0 + crit_rate) * resist_w(c) * alive
        score = score + term
    end
    if not any_sealed then
        local chain = 0.0
        if color_chain then chain = 1.0 end
        local group = 0.0
        if same_group then group = 1.0 end
        local chain_bonus = 1.8
        if color_chain then chain_bonus = 3.0 end
        score = score + 4.8 * chain + (first_bonus + 1.0) * chain_bonus * group * resist_w(first)
    end
    return score
end

--- 从 5 张手牌中选最优有序三张（60 排列全枚举；严格大于保持字典序首个，与源 max 语义一致）。
-- 返回 { a, b, c }（1 基下标）。
function M.choose(cards)
    local best = { 1, 2, 3 }
    local best_score = -math.huge
    for a = 1, 5 do
        for b = 1, 5 do
            if b ~= a then
                for c = 1, 5 do
                    if c ~= a and c ~= b then
                        local combo = { a, b, c }
                        local s = M.combo_score(cards, combo)
                        if s > best_score then
                            best_score = s
                            best = combo
                        end
                    end
                end
            end
        end
    end
    return best
end

--- 单卡排序分（turn.zig singleScore 逐字平移；colors/resists/crits/sealed 为 1..5 数组，idx 1 基）。
function M.single_score(colors, resists, crits, sealed, idx)
    local cw = M.color_weight[colors[idx] or 0]
    local rw = M.resist_weight[resists[idx] or 0]
    local alive = 1.0
    if sealed[idx] then alive = 0.0 end
    return cw * rw * alive * (1.0 + (crits[idx] or 0) / 10.0)
end

--- 解析 "202" 形式的三卡色序 → {2,0,2}；非法返回 nil。
function M.parse_combo(raw)
    if type(raw) ~= "string" or #raw ~= 3 then return nil end
    local out = {}
    for i = 1, 3 do
        local b = string.byte(raw, i)
        if b < 48 or b > 50 then return nil end
        out[i] = b - 48
    end
    return out
end

return M
