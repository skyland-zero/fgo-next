-- 跨任务通用纯工具（不得依赖 battle / 任务目录）。

local M = {}

function M.clamp(n, lo, hi)
  if n < lo then return lo end
  if n > hi then return hi end
  return n
end

function M.trim(s)
  return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

return M
