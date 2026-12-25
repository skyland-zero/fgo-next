-- Lua 宿主客户端封装（直连 FFI 热路径 + 裸字节动态通道 + C 原生 JSON 兜底）。
-- - 模板/像素/OCR 数值/OCR 文本/刷新/手势/日志/时钟/tap_roi 全走零 JSON FFI 绑定；
-- - data_read / data_write / native_run / native_call 走裸字节动态缓冲通道（无 128KB 上限、无双重转义）；
-- - 其余变长/嵌套 RPC 走 host.callv（C 侧直接编解码 Lua table）。
-- 所有 ROI 必须为局部区域；全屏 ROI 会被宿主拒绝（见 lua_host.zig validateLocalRoi）。

local json = require("shared.json")

local M = {}

local LOG_LEVELS = {
    info = 0,
    warn = 1,
    error = 2,
    err = 2,
    debug = 4,
    trace = 5,
    perf = 6,
}

local ERR_NAMES = {
    [-1] = "NoEvidence",
    [-2] = "NoFrame",
    [-3] = "BadArg",
    [-4] = "IoFailed",
    [-5] = "ResultTooLarge",
    [-10] = "CallTooSmall",
    [-11] = "NotFound",
    [-20] = "TemplateNotAllowed",
    [-21] = "TemplateStoreUnavailable",
    [-22] = "TemplateUnavailable",
    [-23] = "MissingTemplateThreshold",
    [-24] = "InvalidTemplateMeta",
    [-25] = "InvalidTemplateName",
    [-26] = "OcrNotAllowed",
    [-27] = "OcrFailed",
    [-28] = "InvalidSnapshot",
    [-29] = "InvalidColorThreshold",
    [-30] = "OutOfMemory",
    [-31] = "NativeTaskNotAllowed",
    [-32] = "NativeRunnerUnavailable",
    [-33] = "NativeTaskFailed",
    [-34] = "DataNotAllowed",
    [-35] = "DataReadFailed",
    [-36] = "DataWriteFailed",
}

local function err_text(rc)
    return ERR_NAMES[rc] or ("rc=" .. tostring(rc))
end

local function log_level(level)
    if type(level) == "number" then return level end
    return LOG_LEVELS[string.lower(tostring(level or "info"))] or 0
end

--- 调用宿主 JSON RPC（保留兼容；动态输出缓冲无 128KB 限制）。
function M.rpc(op, args)
    local raw, rc = H.rpc(op, json.encode(args or {}))
    if raw == nil then
        return nil, "rpc unavailable " .. err_text(rc)
    end
    local v, err = json.decode(raw)
    if v == nil then
        return nil, "rpc decode: " .. tostring(err)
    end
    if v.ok == false then
        return nil, tostring(v.error or "rpc error")
    end
    return v, nil
end

--- 走 C 原生 callv：避免 Lua 侧产生 JSON 中间字符串。
local function rpc_v(op, args)
    local v, rc = host.callv(op, args or {})
    if rc ~= 0 then
        return nil, "rpc unavailable " .. err_text(rc)
    end
    if type(v) ~= "table" then
        return nil, "rpc bad response"
    end
    if v.ok == false then
        return nil, tostring(v.error or "rpc error")
    end
    return v, nil
end

function M.log(level, msg)
    H.log(log_level(level), tostring(msg))
    return nil
end

function M.tech_log(level, msg)
    H.tech_log(log_level(level), tostring(msg))
    return nil
end

--- 刷新当前帧；失败返回 false, err。
function M.refresh()
    local g = H.refresh()
    if g < 0 then return false, err_text(g) end
    return true, nil
end

--- 在局部 ROI 内匹配命名模板；命中返回 { found=true, x, y, w, h, score, tok }。
function M.match(name, threshold, roi)
    local ok, x, y, w, h, score, tok = H.match(name, threshold or 0, roi.x, roi.y, roi.w, roi.h)
    if ok == nil then return nil, err_text(x) end
    if not ok then return { found = false }, nil end
    return { found = true, x = x, y = y, w = w, h = h, score = score, tok = tok }, nil
end

--- 命中则用证据 token 点击；返回 (hit_table|false|nil, err|nil)。
function M.match_tap(name, threshold, roi)
    local hit, err = M.match(name, threshold, roi)
    if not hit then return nil, err end
    if not hit.found then return false, nil end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then return nil, "tap_detected rc=" .. tostring(rc) end
    return hit, nil
end

function M.match_any(names, threshold, roi)
    return rpc_v("match_any", {
        names = names,
        th = threshold or 0,
        roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h },
    })
end

function M.match_all(name, threshold, roi, limit)
    local v, err = rpc_v("match_all", {
        name = name,
        th = threshold or 0,
        limit = limit or 64,
        roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h },
    })
    if not v then return nil, err end
    return v.hits or {}, nil
end

--- OCR 局部 ROI：返回文本或整数（失败返回 nil, err）。
function M.ocr_text(roi)
    local txt, rc = H.ocr_text(roi.x, roi.y, roi.w, roi.h)
    if txt ~= nil then return txt, nil end
    if rc == -10 then
        local v, err = rpc_v("ocr", { roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h }, mode = "text" })
        if not v then return nil, err end
        return v.text, nil
    end
    return nil, err_text(rc)
end

function M.ocr_int(roi)
    local n, rc = H.ocr_int(roi.x, roi.y, roi.w, roi.h)
    if n == nil then return nil, err_text(rc) end
    return n, nil
end

--- OCR 行：每行带 { text, x, y, w, h, conf, tok }；tok 可直接给 Act.tap_detected。
function M.ocr_lines(roi)
    local v, err = rpc_v("ocr_lines", { roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h } })
    if not v then return nil, err end
    return v.lines or {}, nil
end

--- 证据绑定动作：用已识别 hit 的 token 证明当前帧/界面，再点击指定局部 ROI 中心。
function M.tap_roi(tok, roi)
    local rc = H.tap_roi(tok, roi.x, roi.y, roi.w, roi.h)
    if rc ~= 0 then return false, err_text(rc) end
    return true, nil
end

--- OCR 证据门控点击：对 ROI OCR，命中 needles 任一子串后点击该 ROI 中心；失败 fail-closed。
function M.tap_ocr(roi, needles)
    local v, err = rpc_v("tap_ocr", { roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h }, needles = needles })
    if not v then return false, err end
    return true, nil
end

function M.avg_color(roi)
    local r, g, b = H.avg_color(roi.x, roi.y, roi.w, roi.h)
    if r == nil then return nil, err_text(g) end
    return { r = r, g = g, b = b }, nil
end

function M.image_stats(roi)
    local ml, md_l, ms, md_s, mv, md_v = H.image_stats(roi.x, roi.y, roi.w, roi.h)
    if ml == nil then return nil, err_text(md_l) end
    return {
        mean_luma = ml,
        median_luma = md_l,
        mean_sat = ms,
        median_sat = md_s,
        mean_val = mv,
        median_val = md_v,
    }, nil
end

function M.count_pixels(roi, min_r, min_g, min_b)
    local n, rc = H.count_pixels(roi.x, roi.y, roi.w, roi.h, min_r or 0, min_g or 0, min_b or 0)
    if n == nil then return nil, err_text(rc) end
    return n, nil
end

function M.image_fingerprint(roi)
    local fp, rc = H.image_fingerprint(roi.x, roi.y, roi.w, roi.h)
    if fp == nil then return nil, err_text(rc) end
    return fp, nil
end

function M.snapshot(roi)
    local id, rc = H.snapshot(roi.x, roi.y, roi.w, roi.h)
    if id == nil then return nil, err_text(rc) end
    return id, nil
end

function M.diff_ratio(id, roi)
    local ratio, rc = H.diff_ratio(id, roi.x, roi.y, roi.w, roi.h)
    if ratio == nil then return nil, err_text(rc) end
    return ratio, nil
end

function M.swipe(x1, y1, x2, y2, ms, hold_ms)
    local rc = H.swipe(x1, y1, x2, y2, ms, hold_ms or 0)
    if rc ~= 0 then return false, err_text(rc) end
    return true, nil
end

function M.drag_hold(x1, y1, x2, y2, hold_ms, ms)
    local rc = H.drag_hold(x1, y1, x2, y2, hold_ms, ms)
    if rc ~= 0 then return false, err_text(rc) end
    return true, nil
end

function M.touch_down(x, y)
    local rc = H.touch_down(x, y)
    if rc ~= 0 then return false, err_text(rc) end
    return true, nil
end

function M.touch_move(x, y)
    local rc = H.touch_move(x, y)
    if rc ~= 0 then return false, err_text(rc) end
    return true, nil
end

function M.touch_up()
    local rc = H.touch_up()
    if rc ~= 0 then return false, err_text(rc) end
    return true, nil
end

function M.run_native(task_id, args)
    local args_text = type(args) == "string" and args or json.encode(args or {})
    local raw, rc = host.call("native_run:" .. tostring(task_id), args_text)
    if raw == nil then return false, err_text(rc) end
    return true, nil
end

function M.call_native(task_id, args)
    local args_text = type(args) == "string" and args or json.encode(args or {})
    local raw, rc = host.call("native_call:" .. tostring(task_id), args_text)
    if raw == nil then return nil, err_text(rc) end
    local v, err = json.decode(raw)
    if v == nil then return nil, "call_native decode: " .. tostring(err) end
    return v, nil
end

function M.launch_app(pkg)
    local v, err = rpc_v("launch_app", { pkg = pkg })
    if not v then return false, err end
    return true, nil
end

function M.stop_app(pkg)
    local v, err = rpc_v("stop_app", { pkg = pkg })
    if not v then return false, err end
    return true, nil
end

function M.frame_gen()
    return H.frame_gen(), nil
end

--- 判断模板资源是否可用（不刷新帧；用于缺模板 fail-closed 预检）。
function M.template_available(name)
    return H.template_available(tostring(name)), nil
end

--- 当前墙钟时间（Unix 毫秒；与单调时钟 Svc.now_ms 区分）。
function M.now_ms()
    return Svc.unix_ms(), nil
end

--- 读取任务声明的数据文件（裸字节直传，无 128KB 上限、无 JSON 转义）；不存在返回 nil；失败返回 false, err。
function M.read_data(name)
    local raw, rc = host.call("data_read:" .. tostring(name), "")
    if raw == nil then
        if rc == -11 then return nil, nil end
        return false, err_text(rc)
    end
    return raw, nil
end

--- 原子写入任务声明的数据文件（裸字节直传，无 JSON 转义）；成功返回 true。
function M.write_data(name, content)
    local raw, rc = host.call("data_write:" .. tostring(name), tostring(content))
    if raw == nil then return false, err_text(rc) end
    return true, nil
end

return M
