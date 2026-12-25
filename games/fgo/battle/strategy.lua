-- 战斗策略匹配与 hook 调度。
-- - 策略数据/钩子来自 battle/strategies/*.lua；按类别字典序装配。
-- - 匹配：先 secondary 再 primary；keys 命中长度最长者胜（平局取先出现者）；match 谓词存在时需为真。
-- - 返回的 ParsedRule：{ id, rule, hooks={on_battle_start,...} }，
--   并附带 strategy 原始表引用（含 hook 函数）供 invoke_hook 使用。

local directive = require("battle.directive")
local json = require("shared.json")

local M = {}

local BUNDLES = {
    { category = "advanced", list = require("battle.strategies.advanced") },
    { category = "general", list = require("battle.strategies.general") },
    { category = "interlude", list = require("battle.strategies.interlude") },
    { category = "liberation", list = require("battle.strategies.liberation") },
    { category = "main_story", list = require("battle.strategies.main_story") },
    { category = "rank_up", list = require("battle.strategies.rank_up") },
}

local entries = {}
for _, b in ipairs(BUNDLES) do
    local list = b.list
    if type(list) == "table" then
        for i = 1, #list do
            entries[#entries + 1] = { strategy = list[i], category = b.category }
        end
    end
end

function M.count()
    return #entries
end

--- 数据校验（等价原 JS dispatcher validate()，返回错误字符串数组）。
function M.validate()
    local errors = {}
    local ids = {}
    for i = 1, #entries do
        local s = entries[i].strategy
        local where = "bundle[" .. (i - 1) .. "]"
        if type(s) ~= "table" then
            errors[#errors + 1] = where .. " must be object"
        elseif type(s.id) ~= "string" or #s.id == 0 then
            errors[#errors + 1] = where .. " missing id"
        else
            where = s.id
            if ids[s.id] then
                errors[#errors + 1] = "duplicate id " .. s.id
            else
                ids[s.id] = true
                local has_match_fn = type(s.match) == "function"
                local keys_ok = type(s.keys) == "table" and #s.keys > 0
                if (not keys_ok) and (not has_match_fn) then
                    errors[#errors + 1] = where .. " keys required"
                end
                if s.target_mode ~= nil and not directive.TARGET_MODES[s.target_mode] then
                    errors[#errors + 1] = where .. " invalid target_mode"
                end
                if s.formation ~= nil and s.formation ~= json.null then
                    if type(s.formation) ~= "table" or type(s.formation.servants) ~= "table" then
                        errors[#errors + 1] = where .. " invalid formation"
                    end
                end
            end
        end
    end
    return errors
end

local function longest_key_len(hay, keys)
    if hay == "" then return 0 end
    local best = 0
    if type(keys) ~= "table" then return 0 end
    for i = 1, #keys do
        local k = keys[i]
        if type(k) == "string" and #k > best and string.find(hay, k, 1, true) then
            best = #k
        end
    end
    return best
end

local function find_match_entry(primary, secondary)
    local info = { title = (primary ~= "") and primary or secondary, primary = primary, secondary = secondary }
    local passes = { secondary, primary }
    for pass = 1, 2 do
        local hay = passes[pass]
        if hay ~= "" then
            local best = nil
            local best_len = 0
            for i = 1, #entries do
                local e = entries[i]
                local s = e.strategy
                if type(s) == "table" then
                    local has_match_fn = type(s.match) == "function"
                    local skip = false
                    if has_match_fn then
                        local ok, res = pcall(s.match, info)
                        if not ok then
                            return nil, "strategy " .. tostring(s.id) .. " match failed: " .. tostring(res)
                        end
                        if not res then skip = true end
                    end
                    if not skip then
                        local has_keys = type(s.keys) == "table" and #s.keys > 0
                        local l = longest_key_len(hay, has_keys and s.keys or {})
                        if (not has_keys) and l == 0 and has_match_fn then l = 1 end
                        if l > best_len then
                            best_len = l
                            best = e
                        end
                    end
                end
            end
            if best then return best, nil end
        end
    end
    return nil, nil
end

--- 匹配关卡：返回 ParsedRule（{id, rule, hooks, strategy}）或 nil；内部错误返回 nil, err。
function M.match(primary, secondary)
    local p = type(primary) == "string" and primary or ""
    local s = type(secondary) == "string" and secondary or ""
    local best, merr = find_match_entry(p, s)
    if merr then return nil, merr end
    if not best then return nil, nil end
    local norm = directive.normalize(best.strategy, best.category)
    local parsed, err = directive.validate_rule(norm)
    if not parsed then return nil, err end
    parsed.strategy = best.strategy
    return parsed, nil
end

--- 按策略 id 直接匹配并返回 ParsedRule（供 quest_prep 显式传入 guide_id，避免同名节点误配）。
function M.match_by_id(id)
    if type(id) ~= "string" or #id == 0 then return nil, nil end
    for i = 1, #entries do
        local e = entries[i]
        local s = e.strategy
        if type(s) == "table" and s.id == id then
            local norm = directive.normalize(s, e.category)
            local parsed, err = directive.validate_rule(norm)
            if not parsed then return nil, err end
            parsed.strategy = s
            return parsed, nil
        end
    end
    return nil, nil
end

--- 按策略 id 查找原始策略表（首个）。
function M.find_by_id(id)
    if type(id) ~= "string" or #id == 0 then return nil end
    for i = 1, #entries do
        local s = entries[i].strategy
        if type(s) == "table" and s.id == id then return s end
    end
    return nil
end

local ALLOWED_HOOKS = { onBattleStart = true, onWaveStart = true, onTurn = true }

--- 调用策略 hook（state 为 Lua 状态表）；返回 patch（可为 nil=不改）或 nil, err。
-- fail-closed：hook 缺失/抛错/返回非法 patch 都返回 error。
function M.invoke_hook(id_or_strategy, hook_name, state)
    local s = id_or_strategy
    if type(s) == "string" then s = M.find_by_id(s) end
    if type(s) ~= "table" then return nil, "strategy not found: " .. tostring(id_or_strategy) end
    if not ALLOWED_HOOKS[hook_name] then return nil, "unknown hook: " .. tostring(hook_name) end
    local fn = s[hook_name]
    if type(fn) ~= "function" then return nil, "hook not defined: " .. tostring(hook_name) end
    local ok, res = pcall(fn, state)
    if not ok then return nil, tostring(res) end
    if res == nil or res == json.null then return nil, nil end
    local patch, perr = directive.validate_patch(res)
    if not patch then return nil, "patch 非法: " .. tostring(perr) end
    return patch, nil
end

--- 调用 hook 并合并进指令；返回 (changed, patch, err)。err 非 nil 时指令不变。
function M.apply_hook(d, id_or_strategy, hook_name, state)
    local patch, err = M.invoke_hook(id_or_strategy, hook_name, state)
    if err then return false, nil, err end
    if not patch then return false, nil, nil end
    local changed = directive.apply_patch(d, patch)
    return changed, patch, nil
end

return M
