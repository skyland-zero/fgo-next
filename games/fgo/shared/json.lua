-- 通用 JSON 编解码（委托 framework/flow/lua_bridge.c ABI v3 原生 C 实现）。
-- - decode(text) -> value | nil, err；保留 M.null、M.array_mt、M.object_mt 语义。
-- - encode(value) -> string；普通空表编码为 {}，M.array(t) 或 1..n 连续整数键编码为数组。

local M = {}

local h = host
if not (h and h.json_encode and h.json_decode_typed and h.json_null and h.json_array_mt and h.json_object_mt) then
    error("framework flow_lua bridge missing native JSON codec (ABI 3 required)")
end

M.null = h.json_null
M.array_mt = h.json_array_mt
M.object_mt = h.json_object_mt
M.encode = h.json_encode
M.decode = h.json_decode_typed

function M.array(t)
    return setmetatable(t or {}, M.array_mt)
end

function M.is_null(v)
    return v == M.null
end

return M
