-- general 类别装配：静态规则（general_rules）+ grand_duel / fast_quests hook。

local rules = require("battle.strategies.general_rules")
local grand = require("battle.strategies.grand_duel")
local fast = require("battle.strategies.fast_quests")

for i = 1, #rules do
    local id = rules[i].id
    local h = grand[id] or fast[id]
    if h then
        rules[i].onBattleStart = h.onBattleStart
        rules[i].onWaveStart = h.onWaveStart
        rules[i].onTurn = h.onTurn
    end
end

return rules
