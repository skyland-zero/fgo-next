-- advanced 类别装配：静态规则（advanced_rules）+ 5 条带 onTurn hook 的策略（advanced_hooks）。

local rules = require("battle.strategies.advanced_rules")
local hooks = require("battle.strategies.advanced_hooks")

for i = 1, #rules do
    local id = rules[i].id
    local h = hooks[id]
    if h then
        rules[i].onBattleStart = h.onBattleStart
        rules[i].onWaveStart = h.onWaveStart
        rules[i].onTurn = h.onTurn
    end
end

return rules
