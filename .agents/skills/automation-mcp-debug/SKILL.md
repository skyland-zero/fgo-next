---
name: automation-mcp-debug
description: Debug or develop automation through automation-mcp - connect device, inspect screenshots, measure template scores, run tasks, poll run_status and read per-run artifacts without breaking recognition/click or paid-stone rules.
---

# automation MCP 调试与任务开发

当任务是新增/调整 automation 自动化、校准阈值与 ROI、复现识别分支或观察任务日志时使用本技能。开始前先调用 MCP 的 `list_skills` 读取相关条目。

## 前置检查

1. 确认设备没有被两个进程争抢：`automation-mcp` 与 `automation-server` 不要同时持有同一台设备截图通道；调试时只保留一个。
2. `list_devices` → `connect_device(serial)`；`screenshot(inline=true)` 看当前画面（MCP 截图是实时现抓，不是任务缓存）。
3. 明确当前界面、预期分支、成功条件和是否会产生不可逆消耗（AP、付费石、材料、编队变更）。

## 标准调试循环

1. 用 `template_names` / `match` / `match_any` 量实机分数与命中中心；仅对动态文本使用 `ocr` / `ocr_area`。
2. 用 `tap` / `swipe` / `key` 验证落点前，先取得识别证据；`wait_template` 用于观察界面稳定，不替代任务内判定。
3. 启动任务：`start_task(...)`，记下返回的 `run_id` 和产物目录。
4. 轮询 `run_status(run_id)` 看 `state/phase/progress/error`；用 `events(after_id=...)` 看事件流。
5. 检查本次运行产物：`debug/mcp/runs/<run_id>/run.log`、`status.json`、`screenshots/`；失败/取消终态会有 `last.jpg` 现场图。
6. 取消用 `stop_task(run_id)`，轮询到终态后再做下一次尝试；不要并发启动第二个任务。
7. 完成后停止任务、恢复可安全恢复的界面状态，并报告证据路径与未验证项。

## 硬性纪律

- **点击纪律**：任务代码禁止写死坐标点击；点击必须来自模板命中中心、已识别矩形中心或 OCR 区域中心，并 fail-closed。
- **识别纪律**：静态 UI（按钮/标题/弹窗/固定标签）优先带 alpha mask 的模板，禁止对其使用 OCR 或“模板失败再 OCR”双路径；只有动态内容（HP/NP/等级/数值/名字/计数/进度）才用 OCR。
- **阈值语义**：SQDIFF 分数越低越像；新阈值必须用实拍正/负样本对拍，不能为通过而放宽阈值。
- **付费石**：`paid_story: true` 只能由用户显式要求；默认绝不消耗有偿石；幂等场景先确认免费按钮不存在再跳过。
- **不绕过 MCP**：不要手敲 `adb exec-out screencap` 或临时写探针脚本来替代上述工具；需要新工具/字段时先补 MCP。
- **单元测试纪律**：除非用户明确要求，不运行 `zig build test`；日常验证用编译与 MCP 实机流程。

## 工具与文档

- 工具清单/参数/分数含义：`get_skill("mcp-debug")`（docs/mcp.md）。
- 最佳实践与反模式：`get_skill("best-practices")`。
- 摄像头/设备/构建细节：`get_skill("automation-build-env")`。
