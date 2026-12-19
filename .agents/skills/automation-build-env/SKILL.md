---
name: automation-build-env
description: Build and run automation-mcp/automation-server in this repo - ReleaseFast single-target builds, TS flow/strategy hot reload, working directory, templates/OCR args, MuMu ADB connection and device contention rules.
---

# automation 构建与运行环境

在需要构建、重启 MCP/server、连接模拟器或准备运行参数时使用。

## 构建命令

本地调试/运行统一用 **ReleaseFast**（不用 Debug）。流程/策略脚本基本都用 TS 写，
改脚本走热重载，无需每次重编 exe；只有改 Zig/C 代码才重新构建。

```powershell
pwsh -NoProfile -File dev/devbuild.ps1 -Target mcp      # 只编 automation-mcp（ReleaseFast）
pwsh -NoProfile -File dev/devbuild.ps1 -Target server   # 只编 automation-server（ReleaseFast）
pwsh -NoProfile -File dev/devbuild.ps1 -Target release  # ReleaseFast 全量
```

- TS 流程/策略热重载：`bun dev/build_flows.ts` → MCP `reload_flows`；
  `bun games/fgo/tools/build_strategies.ts` → `reload_strategies`，不必重启 MCP 或重编 exe。
- dev 单目标构建输出与正式 exe **同名**并覆盖 `zig-out/bin`（同为 ReleaseFast，无需恢复 Debug/Release）。
- 正在运行的 `automation-mcp.exe` / `automation-server.exe` 会锁住文件；不能覆盖时用
  `zig build dev-mcp -Doptimize=ReleaseFast --prefix <临时目录>` 编译验证，不要擅自杀进程。
- 不要主动跑 `zig build test`（除非用户明确要求）。

## 运行参数

```powershell
zig-out\bin\automation-mcp.exe -templates games/fgo/templates -ocr assets/ocr
zig-out\bin\automation-server.exe -templates games/fgo/templates -ocr assets/ocr
```

- MCP 客户端工作目录设为仓库根，`games/fgo/templates`、`assets/ocr`、`.agents/skills`、`docs/` 等相对路径才可发现。
- MuMu 常见连接 serial 为 `mumu:0` 或 `127.0.0.1:16384`；优先 `list_devices` 看实际设备。
- `automation-mcp` 与 `automation-server` 各自持有 Engine，不能同时操作同一设备；调试只留一个。

## 产物与日志

- 每次 MCP 任务运行的证据：`debug/mcp/runs/<run_id>/run.log`、`status.json`、`screenshots/`、失败现场 `last.jpg`；默认保留 7 天。
- 空闲截图：`debug/mcp/observations/`。
- server 日志文件：`logs/automation-server.log`（按大小轮转）。
