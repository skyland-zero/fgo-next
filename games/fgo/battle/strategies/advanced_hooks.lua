-- advanced 类别 5 条带 onTurn hook 的策略（逐字平移原 games/fgo/strategies/advanced/*.ts）。
-- 返回 { [strategy_id] = { onTurn = fn(state) } }；状态 state 为 BattleState 表（1 基数组）。

local M = {}

M["advanced:赫拉的荣耀"] = {
    onTurn = function(state)
        local turn = state and state.turn or 0
        if turn >= 5 then
            return {
                force_safe = true,
                prefer_arts_charge = true,
                no_wave_hold = true,
                focus_danger_np = true,
            }
        end
        return nil
    end,
}

M["advanced:神秘干眼"] = {
    onTurn = function(state)
        local turn = state and state.turn or 0
        -- 第 2/7/12 回合开始下雨并持续 2 回合（2-3、7-8、12-13）；水边攻击会叠魔术泪液，留 NP 到晴天清除。
        local rem = (turn - 2) % 5
        local rainy = turn >= 2 and (rem == 0 or rem == 1)
        return { hold_np_turns = rainy and 255 or 0 }
    end,
}

M["advanced:斯卡哈队长的特别指导"] = {
    onTurn = function(state)
        local turn = state and state.turn or 0
        -- 前三回合 Q/A/B 特训（色序 1=Quick、0=Arts、2=Buster）；第 3 次行动后进入 2 回合宝具窗口。
        if turn == 1 then return { card_combo = "111", hold_np_turns = 3 } end
        if turn == 2 then return { card_combo = "000", hold_np_turns = 3 } end
        if turn == 3 then return { card_combo = "222", hold_np_turns = 3 } end
        if turn == 4 or turn == 5 then return { card_combo = "", hold_np_turns = 0 } end
        return { card_combo = "" }
    end,
}

M["advanced:毒药☆天堂"] = {
    onTurn = function(state)
        local turn = state and state.turn or 0
        -- 缩壳怪登场首回合带 99% 宝具耐性，首回合留宝具，下一回合再放。
        return { hold_np_turns = turn <= 1 and 255 or 0 }
    end,
}

M["advanced:机关人偶阵型"] = {
    onTurn = function(state)
        local turn = state and state.turn or 0
        -- 装置人偶在 1 及 3 的倍数回合发动颓势的装置；演奏人偶偶数回合强化护卫；报时人偶奇数给充能/偶数给眩晕。
        if turn == 1 or turn % 3 == 0 then return { name_priority = { "装置人偶" } } end
        if turn % 2 == 0 then return { name_priority = { "演奏人偶", "装置人偶" } } end
        return { name_priority = { "报时人偶" } }
    end,
}

return M
