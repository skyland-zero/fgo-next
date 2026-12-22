-- Lua 宿主 RPC 客户端封装（H/Act/Svc 之上的编排级薄封装）。
-- 高频战斗查询后续走专用 lane；此处用于页面/任务编排（match/ocr/日志/native 原语）。
-- 所有 ROI 必须为局部区域；全屏 ROI 会被宿主拒绝（见 lua_host.zig parseLocalRoi）。

local json = require("shared.json")

local M = {}

--- 调用宿主 RPC：返回解码后的表；失败返回 nil, err。
function M.rpc(op, args)
    local raw, rc = H.rpc(op, json.encode(args or {}))
    if raw == nil then
        return nil, "rpc unavailable rc=" .. tostring(rc)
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

function M.log(level, msg)
    local _, err = M.rpc("log", { level = level or "info", msg = tostring(msg) })
    return err
end

function M.tech_log(level, msg)
    local _, err = M.rpc("tech_log", { level = level or "info", msg = tostring(msg) })
    return err
end

--- 刷新当前帧；失败返回 false, err。
function M.refresh()
    local v, err = M.rpc("refresh", {})
    if not v then return false, err end
    return true, nil
end

--- 在局部 ROI 内匹配命名模板；命中返回 { found=true, x, y, w, h, score, tok }。
--- 注意：调用方若把 found=false 当结果，必须自行判断；模板不可用/未授权返回 nil, err。
function M.match(name, threshold, roi)
    local v, err = M.rpc("match", {
        name = name,
        th = threshold or 0,
        roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h },
    })
    if not v then return nil, err end
    return v, nil
end

--- 命中则用证据 token 点击；返回 (hit_table|nil, tap_rc|nil)。
function M.match_tap(name, threshold, roi)
    local hit, err = M.match(name, threshold, roi)
    if not hit then return nil, err end
    if not hit.found then return false, nil end
    local rc = Act.tap_detected(hit.tok)
    if rc ~= 0 then return nil, "tap_detected rc=" .. tostring(rc) end
    return hit, nil
end

function M.match_any(names, threshold, roi)
    local v, err = M.rpc("match_any", {
        names = names,
        th = threshold or 0,
        roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h },
    })
    if not v then return nil, err end
    return v, nil
end

function M.match_all(name, threshold, roi, limit)
    local v, err = M.rpc("match_all", {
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
    local v, err = M.rpc("ocr", { roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h }, mode = "text" })
    if not v then return nil, err end
    return v.text, nil
end

function M.ocr_int(roi)
    local v, err = M.rpc("ocr", { roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h }, mode = "int" })
    if not v then return nil, err end
    return v.text, nil
end

--- OCR 行：每行带 { text, x, y, w, h, conf, tok }；tok 可直接给 Act.tap_detected。
function M.ocr_lines(roi)
    local v, err = M.rpc("ocr_lines", { roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h } })
    if not v then return nil, err end
    return v.lines or {}, nil
end

--- 证据绑定动作：用已识别 hit 的 token 证明当前帧/界面，再点击指定局部 ROI 中心。
--- 用于点击由已识别几何推导出的按钮（如编队栏页签），token 一次性消费且须同帧。
function M.tap_roi(tok, roi)
    local v, err = M.rpc("tap_roi", { tok = tok, roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h } })
    if not v then return false, err end
    return true, nil
end

--- OCR 证据门控点击：对 ROI OCR，命中 needles 任一子串后点击该 ROI 中心；失败 fail-closed。
function M.tap_ocr(roi, needles)
    local v, err = M.rpc("tap_ocr", { roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h }, needles = needles })
    if not v then return false, err end
    return true, nil
end

function M.avg_color(roi)
    local v, err = M.rpc("avg_color", { roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h } })
    if not v then return nil, err end
    return { r = v.r, g = v.g, b = v.b }, nil
end

function M.image_stats(roi)
    local v, err = M.rpc("image_stats", { roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h } })
    if not v then return nil, err end
    return {
        mean_luma = v.mean_luma,
        median_luma = v.median_luma,
        mean_sat = v.mean_sat,
        median_sat = v.median_sat,
        mean_val = v.mean_val,
        median_val = v.median_val,
    }, nil
end

function M.count_pixels(roi, min_r, min_g, min_b)
    local v, err = M.rpc("count_pixels", {
        roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h },
        min_r = min_r or 0,
        min_g = min_g or 0,
        min_b = min_b or 0,
    })
    if not v then return nil, err end
    return v.count, nil
end

function M.image_fingerprint(roi)
    local v, err = M.rpc("image_fingerprint", { roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h } })
    if not v then return nil, err end
    return v.fp, nil
end

function M.snapshot(roi)
    local v, err = M.rpc("snapshot", { roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h } })
    if not v then return nil, err end
    return v.id, nil
end

function M.diff_ratio(id, roi)
    local v, err = M.rpc("diff_ratio", { id = id, roi = { x = roi.x, y = roi.y, w = roi.w, h = roi.h } })
    if not v then return nil, err end
    return v.ratio, nil
end

function M.swipe(x1, y1, x2, y2, ms, hold_ms)
    local v, err = M.rpc("swipe", { x1 = x1, y1 = y1, x2 = x2, y2 = y2, ms = ms, hold_ms = hold_ms or 0 })
    if not v then return false, err end
    return true, nil
end

function M.drag_hold(x1, y1, x2, y2, hold_ms, ms)
    local v, err = M.rpc("drag_hold", { x1 = x1, y1 = y1, x2 = x2, y2 = y2, hold_ms = hold_ms, ms = ms })
    if not v then return false, err end
    return true, nil
end

function M.touch_down(x, y)
    local v, err = M.rpc("touch_down", { x = x, y = y })
    if not v then return false, err end
    return true, nil
end

function M.touch_move(x, y)
    local v, err = M.rpc("touch_move", { x = x, y = y })
    if not v then return false, err end
    return true, nil
end

function M.touch_up()
    local v, err = M.rpc("touch_up", {})
    if not v then return false, err end
    return true, nil
end

function M.run_native(task_id, args)
    local args_text = type(args) == "string" and args or json.encode(args or {})
    local v, err = M.rpc("run_native", { id = task_id, args = args_text })
    if not v then return false, err end
    return true, nil
end

function M.call_native(task_id, args)
    local args_text = type(args) == "string" and args or json.encode(args or {})
    local v, err = M.rpc("call_native", { id = task_id, args = args_text })
    if not v then return nil, err end
    return v.result, nil
end

function M.launch_app(pkg)
    local v, err = M.rpc("launch_app", { pkg = pkg })
    if not v then return false, err end
    return true, nil
end

function M.stop_app(pkg)
    local v, err = M.rpc("stop_app", { pkg = pkg })
    if not v then return false, err end
    return true, nil
end

function M.frame_gen()
    local v, err = M.rpc("frame_gen", {})
    if not v then return nil, err end
    return v.gen, nil
end

--- 判断模板资源是否可用（不刷新帧；用于缺模板 fail-closed 预检）。
function M.template_available(name)
    local v, err = M.rpc("template_available", { name = name })
    if not v then return false, err end
    return v.available == true, nil
end

--- 当前墙钟时间（Unix 毫秒）。
function M.now_ms()
    local v, err = M.rpc("now_ms", {})
    if not v then return nil, err end
    return v.ms, nil
end

--- 读取任务声明的数据文件（meta.lua data 白名单）；不存在返回 nil；失败返回 false, err。
function M.read_data(name)
    local v, err = M.rpc("data_read", { name = name })
    if not v then return false, err end
    if v.text == nil then return nil, nil end
    return v.text, nil
end

--- 原子写入任务声明的数据文件；成功返回 true。
function M.write_data(name, content)
    local v, err = M.rpc("data_write", { name = name, content = tostring(content) })
    if not v then return false, err end
    return true, nil
end

return M
