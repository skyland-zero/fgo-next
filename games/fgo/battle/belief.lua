-- 战斗信念状态（逐字平移 games/fgo/core/battle_belief.zig）。
-- 记录本场已施放技能/增益与最近决策，供规划与 trace 使用；不逐帧分配（容量 48）。

local M = {}

local CAP = 48

local Belief = {}
Belief.__index = Belief

function M.new()
    return setmetatable({ casts = {}, cast_len = 0, last_stage = -1 }, Belief)
end

function M.reset_stage(self, stage)
    if self.last_stage ~= stage then
        self.last_stage = stage
        self.cast_len = 0
        for i = 1, #self.casts do self.casts[i] = nil end
    end
end

function M.record_cast(self, turn, pos, skill, target, offense_buff, duration)
    if self.cast_len >= CAP then
        -- 丢弃最旧一半，保持 O(1) 平摊
        local half = math.floor(CAP / 2)
        local keep = self.cast_len - half
        for i = 1, keep do
            self.casts[i] = self.casts[i + half]
        end
        for i = keep + 1, self.cast_len do
            self.casts[i] = nil
        end
        self.cast_len = keep
    end
    self.casts[self.cast_len + 1] = {
        turn = turn,
        pos = math.min(255, pos),
        skill = math.min(255, skill),
        target = math.min(255, target),
        zero_based = true,
        offense_buff = offense_buff == true,
        duration = duration,
    }
    self.cast_len = self.cast_len + 1
end

--- 估算当前回合目标从者身上“已施放且仍生效”的增伤 Buff 累计比例（每个 +0.25，上限 0.8）。
function M.offense_buff_bonus(self, pos, current_turn)
    local bonus = 0.0
    for i = 1, self.cast_len do
        local c = self.casts[i]
        if c.offense_buff and c.target == pos then
            local dur = c.duration
            if dur == 0 then dur = 1 end
            -- 施放当回合算第 1 回合；3T = cast_turn .. cast_turn+2
            if current_turn >= c.turn and current_turn < c.turn + dur then
                bonus = bonus + 0.25
            end
        end
    end
    if bonus > 0.8 then bonus = 0.8 end
    return bonus
end

function M.casts_on_turn(self, turn)
    local n = 0
    for i = 1, self.cast_len do
        if self.casts[i].turn == turn then n = n + 1 end
    end
    return n
end

function M.format_summary(self, pos, turn)
    local bonus = M.offense_buff_bonus(self, pos, turn)
    return string.format("信念: 共记录%d次施放, 本回合%d次, 目标位%d估计增伤+%.0f%%", self.cast_len, M.casts_on_turn(self, turn), pos, bonus * 100.0)
end

return M
