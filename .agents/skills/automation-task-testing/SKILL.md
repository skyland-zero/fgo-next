---
name: automation-task-testing
description: Choose and run verification for automation task changes - boundary table for recognition, geometry, decisions, retry/counters and persistence, positive/negative fixtures, MCP real-device loop and failure evidence.
---

# automation 任务验证与测试

修改识别、决策、重试、状态或持久化逻辑后，按行为边界选择最小但真实的验证方式。开始前读取 `get_skill("mcp-debug")`。

## 验证边界

| 行为 | 优先方式 |
|---|---|
| 从保存画面识别界面/状态 | 用既有实拍帧或 MCP `screenshot` 帧跑真实识别函数；断言结果与 ROI/分数 |
| 模板裁剪、缩放、锚点 | 真实模板资源 + 正/负样本对拍；检查中心/ROI 几何 |
| 选卡/分支决策/动作顺序 | 构造最小输入或 mock 设备动作，保持生产决策函数真实；断言返回值与状态变化 |
| 重试循环/计数/超时/取消 | 有界场景 + 假时钟/假依赖；断言终止与恢复路径，避免真实 sleep |
| 持久化/清理/恢复 | 临时目录/临时配置；验证失败/中断后重跑能幂等恢复 |
| 真实点击与设备交互 | 通过 automation-mcp `start_task` → `run_status` → 产物检查做真机验证 |

## 断言原则

- 优先断言可观察行为/状态/分数/顺序；不要用源码文本匹配、print 日志或“不崩”冒充验证。
- 正样本与负样本都要有；误匹配类回归必须有相邻干扰项或相似错误按钮负样本。
- 失败路径必须断言“不会发生非法点击/消耗”；带消耗场景先确认免费/幂等条件。
- 真实设备验证前恢复安全起始状态，有界等待；重复执行验证幂等；失败保留 `debug/mcp/runs/<run_id>/` 证据。

## 单元测试与构建纪律

- **项目纪律（2026-12-13；2026-12-18 补：本地构建统一 ReleaseFast）**：除非用户明确要求，不运行 `zig build test`；日常只做 `dev/devbuild.ps1`（ReleaseFast）编译与 MCP 实机验证；TS 流程/策略改动走热重载。
- 如需补充单测，仍可写测试代码随源码编译检查，但不要擅自执行 test runner。
- 不引入 LLM 调用到运行时；不在任务里写临时探针分支绕过识别纪律。
