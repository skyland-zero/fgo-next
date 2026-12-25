-- 战斗规划纯函数。
-- 约定：颜色 0=Arts 1=Quick 2=Buster（0 基）；位置 pos 0..2；picks 为 1 基下标数组；
-- active 为 1..3 布尔数组，slot 为 1..3，target_column_for_active 返回 1..3 列号。

local M = {}

--- 职阶攻击力补正（对应 detect.zig 职阶枚举 0..14）。
function M.class_atk_mod(cls)
    if cls == 2 then return 0.95 end
    if cls == 3 then return 1.05 end
    if cls == 5 or cls == 6 then return 0.9 end
    if cls == 7 or cls == 8 or cls == 9 then return 1.1 end
    return 1.0
end

--- 宝具色卡倍率（0=Arts 1.0, 1=Quick 0.8, 2=Buster 1.5）。
function M.np_color_mod(np_color)
    if np_color == 1 then return 0.8 end
    if np_color == 2 then return 1.5 end
    return 1.0
end

--- 宝具伤害估算（Mooncell 公式，保守/常规）。
function M.estimate_np_damage_detailed(atk, np_mult_pct, np_color, attacker_class, class_adv, skill_scale, buff_pct, conservative)
    if np_mult_pct <= 0 then return 0 end
    local atk_f = math.max(1000, atk)
    local mult_f = np_mult_pct / 100.0
    local random_f = 1.0
    if conservative then random_f = 0.9 end
    local raw = atk_f * 0.23 * mult_f * M.np_color_mod(np_color) * M.class_atk_mod(attacker_class) *
        math.max(0.5, class_adv) * math.max(0.5, skill_scale) * math.max(0.0, 1.0 + buff_pct) * random_f
    raw = math.max(0.0, raw)
    return math.floor(raw + 0.5)
end

--- 兼容旧签名（Arts 1.0 与职阶补正 1.0）。
function M.estimate_np_damage(atk, np_mult_pct, class_adv, skill_scale, buff_pct, conservative)
    return M.estimate_np_damage_detailed(atk, np_mult_pct, 0, 1, class_adv, skill_scale, buff_pct, conservative)
end

--- 指令卡 NP 回收相对评分（Arts=3, Quick=1, Buster=0；位置倍率 1/1.5/2；Arts 首卡 +1）。
function M.np_gain_score(color, pos, arts_first)
    local base = 0.0
    if color == 0 then base = 3.0 elseif color == 1 then base = 1.0 end
    local pos_mult = 1.0
    if pos == 0 then pos_mult = 1.0 elseif pos == 1 then pos_mult = 1.5 else pos_mult = 2.0 end
    local add = 0.0
    if arts_first and base > 0.0 then add = 1.0 end
    return (base + add) * pos_mult
end

--- 选卡 NP 回收总分：picks 为 1 基下标数组；首张宝具卡 color==0 时后续卡仍享 Arts 首卡加成。
function M.hand_np_gain(colors, picks, first_pick_np)
    if #picks == 0 then return 0.0 end
    local first_color = 255
    if picks[1] >= 1 and picks[1] <= #colors then first_color = colors[picks[1]] end
    local arts_first = first_color == 0
    local sum = 0.0
    for i = 1, #picks do
        local p = picks[i]
        local skip = (first_pick_np and i == 1) or p < 1 or p > 5 or p > #colors
        if not skip then
            sum = sum + M.np_gain_score(colors[p], i - 1, arts_first)
        end
    end
    return sum
end

--- 单个敌方目标受击后的 Break 安全扣除：不把溢出伤害计入下一血条。
function M.apply_bar_damage(hp, dmg)
    if hp <= 0 then return 0 end
    return math.max(0, hp - math.max(0, dmg))
end

--- 逻辑槽位 → 当前存活/在场友方目标列（active[1..3]，slot 1..3，返回 1..3）。
function M.target_column_for_active(active, slot)
    local any = false
    for i = 1, 3 do
        if active[i] then any = true end
    end
    if not any then return 1 end
    local target = slot
    if type(target) ~= "number" or target < 1 or target > 3 or not active[target] then
        target = 1
        for i = 1, 3 do
            if active[i] then
                target = i
                break
            end
        end
    end
    local col = 1
    for i = 1, target - 1 do
        if active[i] then col = col + 1 end
    end
    return col
end

--- 敌方宝具是否即将在下一次充能后释放（含每回合多格充能如 7-2 的 +2）。
function M.is_enemy_np_imminent(cur, max, charge_per_turn)
    if type(cur) ~= "number" or type(max) ~= "number" or max <= 0 then return false end
    local step = (type(charge_per_turn) == "number" and charge_per_turn > 0) and charge_per_turn or 1
    return cur >= max or (cur + step >= max)
end

--- 无限战续观察（返回 { streak, mark, clear }）。
--- allow_solo=true 时允许单体 Boss（如 2-8/5-2/7-2）触发疑似战续追踪。
function M.observe_immortal(prev_hp, cur_hp, other_alive, prev_streak, allow_solo)
    if prev_hp > 0 and cur_hp > 0 and cur_hp < prev_hp then
        return { streak = 0, mark = false, clear = true }
    end
    if prev_hp > 0 and cur_hp >= prev_hp and (other_alive or allow_solo == true) then
        local s = math.min(3, prev_streak + 1)
        return { streak = s, mark = s >= 2, clear = false }
    end
    return { streak = 0, mark = false, clear = false }
end

return M
