-- 任务选项解析工具（对应原 flows/_shared/opts.ts）。

local M = {}

function M.as_int(v, def)
    if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
        return math.floor(v)
    end
    if type(v) == "string" then
        local s = v:match("^%s*(.-)%s*$")
        if #s > 0 then
            local n = tonumber(s)
            if n and n == n and n ~= math.huge and n ~= -math.huge then
                return math.floor(n)
            end
        end
    end
    return def
end

function M.as_bool(v, def)
    local tv = type(v)
    if tv == "boolean" then return v end
    if tv == "number" then return v ~= 0 end
    if tv == "string" then
        local s = v:match("^%s*(.-)%s*$"):lower()
        if s == "true" or s == "1" or s == "yes" or s == "on" then return true end
        if s == "false" or s == "0" or s == "no" or s == "off" then return false end
    end
    return def
end

--- 保留显式空字符串 ""；仅非字符串回退默认值。
function M.as_str(v, def)
    if type(v) == "string" then return v end
    return def
end

--- 空字符串视为未填写，回退默认值。
function M.as_non_empty_str(v, def)
    if type(v) == "string" and v ~= "" then return v end
    return def
end

function M.as_enum(v, allowed, def)
    if type(v) == "string" then
        for _, a in ipairs(allowed) do
            if a == v then return v end
        end
    end
    return def
end

function M.clamp(n, min, max)
    if n < min then return min end
    if n > max then return max end
    return n
end

(function()
    local str_mt = getmetatable("")
    if str_mt and str_mt.__index and not str_mt.__index.trim then
        str_mt.__index.trim = function(s)
            return (s:gsub("^%s+", ""):gsub("%s+$", ""))
        end
    end
end)()

return M
