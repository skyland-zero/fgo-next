-- 通用 JSON 编解码（纯 Lua，不依赖宿主）。
-- - decode(text) -> value | nil, err；JSON null 映射为 M.null（真值哨兵表）。
-- - encode(value) -> string；普通表默认按对象编码，M.array(t) 或 1..n 连续整数键编码为数组。
-- - Lua 5.1/LuaJIT 兼容（不使用 goto / 位运算 / table.unpack）。

local M = {}

M.null = setmetatable({}, { __tostring = function() return "null" end })

local array_mt = { __jsontype = "array" }
local object_mt = { __jsontype = "object" }

M.array_mt = array_mt
M.object_mt = object_mt

function M.array(t)
    return setmetatable(t or {}, array_mt)
end

function M.is_null(v)
    return v == M.null
end

-- ---------------------------------------------------------------- encode

local function escape_str(s)
    local out = { '"' }
    for i = 1, #s do
        local b = string.byte(s, i)
        local c = string.sub(s, i, i)
        if c == '"' then
            out[#out + 1] = '\\"'
        elseif c == "\\" then
            out[#out + 1] = "\\\\"
        elseif b == 8 then
            out[#out + 1] = "\\b"
        elseif b == 12 then
            out[#out + 1] = "\\f"
        elseif b == 10 then
            out[#out + 1] = "\\n"
        elseif b == 13 then
            out[#out + 1] = "\\r"
        elseif b == 9 then
            out[#out + 1] = "\\t"
        elseif b < 32 then
            out[#out + 1] = string.format("\\u%04x", b)
        else
            out[#out + 1] = c
        end
    end
    out[#out + 1] = '"'
    return table.concat(out)
end

local function is_array(t)
    if getmetatable(t) == array_mt then return true end
    local n = #t
    if n == 0 then return false end
    local count = 0
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or k > n or math.floor(k) ~= k then
            return false
        end
        count = count + 1
    end
    return count == n
end

local function encode_value(v, out)
    local tv = type(v)
    if v == M.null or v == nil then
        out[#out + 1] = "null"
    elseif tv == "boolean" then
        out[#out + 1] = v and "true" or "false"
    elseif tv == "number" then
        if v ~= v or v == math.huge or v == -math.huge then
            out[#out + 1] = "null"
        elseif math.floor(v) == v and math.abs(v) < 2 ^ 53 then
            out[#out + 1] = string.format("%.0f", v)
        else
            out[#out + 1] = string.format("%.17g", v)
        end
    elseif tv == "string" then
        out[#out + 1] = escape_str(v)
    elseif tv == "table" then
        if is_array(v) then
            out[#out + 1] = "["
            for i = 1, #v do
                if i > 1 then out[#out + 1] = "," end
                encode_value(v[i], out)
            end
            out[#out + 1] = "]"
        else
            local keys = {}
            for k in pairs(v) do
                if type(k) ~= "string" and type(k) ~= "number" then
                    error("json.encode: unsupported key type " .. type(k))
                end
                keys[#keys + 1] = k
            end
            table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
            out[#out + 1] = "{"
            for i = 1, #keys do
                if i > 1 then out[#out + 1] = "," end
                local k = keys[i]
                out[#out + 1] = escape_str(tostring(k))
                out[#out + 1] = ":"
                encode_value(v[k], out)
            end
            out[#out + 1] = "}"
        end
    else
        error("json.encode: unsupported value type " .. tv)
    end
end

function M.encode(v)
    local out = {}
    encode_value(v, out)
    return table.concat(out)
end

-- ---------------------------------------------------------------- decode

local function utf8_encode(cp)
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    elseif cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
    else
        return string.char(
            0xF0 + math.floor(cp / 0x40000),
            0x80 + math.floor(cp / 0x1000) % 0x40,
            0x80 + math.floor(cp / 0x40) % 0x40,
            0x80 + cp % 0x40
        )
    end
end

function M.decode(text)
    if type(text) ~= "string" then return nil, "json: input must be string" end
    local pos = 1
    local len = #text

    local function err(msg)
        error("json: " .. msg .. " at byte " .. pos, 0)
    end

    local function skip_ws()
        while pos <= len do
            local b = string.byte(text, pos)
            if b == 32 or b == 9 or b == 10 or b == 13 then
                pos = pos + 1
            else
                break
            end
        end
    end

    local parse_value

    local function parse_string()
        pos = pos + 1 -- skip opening quote
        local out = {}
        while true do
            if pos > len then err("unterminated string") end
            local c = string.sub(text, pos, pos)
            local b = string.byte(text, pos)
            if c == '"' then
                pos = pos + 1
                return table.concat(out)
            elseif c == "\\" then
                pos = pos + 1
                if pos > len then err("unterminated escape") end
                local e = string.sub(text, pos, pos)
                if e == '"' then out[#out + 1] = '"'
                elseif e == "\\" then out[#out + 1] = "\\"
                elseif e == "/" then out[#out + 1] = "/"
                elseif e == "b" then out[#out + 1] = "\b"
                elseif e == "f" then out[#out + 1] = "\f"
                elseif e == "n" then out[#out + 1] = "\n"
                elseif e == "r" then out[#out + 1] = "\r"
                elseif e == "t" then out[#out + 1] = "\t"
                elseif e == "u" then
                    local hex = string.sub(text, pos + 1, pos + 4)
                    if #hex ~= 4 or not string.match(hex, "^[0-9a-fA-F]+$") then err("bad \\u escape") end
                    local cp = tonumber(hex, 16)
                    pos = pos + 4
                    if cp >= 0xD800 and cp <= 0xDBFF and string.sub(text, pos + 1, pos + 2) == "\\u" then
                        local hex2 = string.sub(text, pos + 3, pos + 6)
                        if #hex2 == 4 and string.match(hex2, "^[0-9a-fA-F]+$") then
                            local lo = tonumber(hex2, 16)
                            if lo >= 0xDC00 and lo <= 0xDFFF then
                                cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00)
                                pos = pos + 6
                            end
                        end
                    end
                    out[#out + 1] = utf8_encode(cp)
                else
                    err("bad escape \\" .. e)
                end
                pos = pos + 1
            else
                if b < 32 then err("control char in string") end
                local start = pos
                while pos <= len do
                    local c2 = string.sub(text, pos, pos)
                    if c2 == '"' or c2 == "\\" then break end
                    pos = pos + 1
                end
                out[#out + 1] = string.sub(text, start, pos - 1)
            end
        end
    end

    local function parse_number()
        local start = pos
        if string.sub(text, pos, pos) == "-" then pos = pos + 1 end
        while pos <= len and string.match(string.sub(text, pos, pos), "%d") do pos = pos + 1 end
        if string.sub(text, pos, pos) == "." then
            pos = pos + 1
            while pos <= len and string.match(string.sub(text, pos, pos), "%d") do pos = pos + 1 end
        end
        local c = string.sub(text, pos, pos)
        if c == "e" or c == "E" then
            pos = pos + 1
            c = string.sub(text, pos, pos)
            if c == "+" or c == "-" then pos = pos + 1 end
            while pos <= len and string.match(string.sub(text, pos, pos), "%d") do pos = pos + 1 end
        end
        local s = string.sub(text, start, pos - 1)
        local n = tonumber(s)
        if n == nil then err("bad number " .. s) end
        return n
    end

    local function parse_array(depth)
        pos = pos + 1
        local arr = setmetatable({}, array_mt)
        skip_ws()
        if string.sub(text, pos, pos) == "]" then
            pos = pos + 1
            return arr
        end
        while true do
            skip_ws()
            arr[#arr + 1] = parse_value(depth + 1)
            skip_ws()
            local c = string.sub(text, pos, pos)
            if c == "," then
                pos = pos + 1
            elseif c == "]" then
                pos = pos + 1
                return arr
            else
                err("expected , or ] in array")
            end
        end
    end

    local function parse_object(depth)
        pos = pos + 1
        local obj = setmetatable({}, object_mt)
        skip_ws()
        if string.sub(text, pos, pos) == "}" then
            pos = pos + 1
            return obj
        end
        while true do
            skip_ws()
            if string.sub(text, pos, pos) ~= '"' then err("expected string key") end
            local key = parse_string()
            skip_ws()
            if string.sub(text, pos, pos) ~= ":" then err("expected :") end
            pos = pos + 1
            skip_ws()
            local val = parse_value(depth + 1)
            if val == nil then val = M.null end
            obj[key] = val
            skip_ws()
            local c = string.sub(text, pos, pos)
            if c == "," then
                pos = pos + 1
            elseif c == "}" then
                pos = pos + 1
                return obj
            else
                err("expected , or } in object")
            end
        end
    end

    function parse_value(depth)
        if depth > 128 then err("nesting too deep") end
        skip_ws()
        if pos > len then err("unexpected end") end
        local c = string.sub(text, pos, pos)
        if c == '"' then return parse_string() end
        if c == "{" then return parse_object(depth) end
        if c == "[" then return parse_array(depth) end
        if c == "t" and string.sub(text, pos, pos + 3) == "true" then
            pos = pos + 4
            return true
        end
        if c == "f" and string.sub(text, pos, pos + 4) == "false" then
            pos = pos + 5
            return false
        end
        if c == "n" and string.sub(text, pos, pos + 3) == "null" then
            pos = pos + 4
            return M.null
        end
        if c == "-" or string.match(c, "%d") then return parse_number() end
        err("unexpected char " .. c)
    end

    local ok, res = pcall(function()
        local v = parse_value(0)
        skip_ws()
        if pos <= len then err("trailing data") end
        return v
    end)
    if not ok then return nil, tostring(res) end
    return res
end

return M
