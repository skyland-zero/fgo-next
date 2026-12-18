---
name: fgo-build-env
description: Build and run fgo-next/fgo-mcp/fgo-server in this repo - devbuild incremental targets, ReleaseFast restore, working directory, templates/OCR args, MuMu ADB connection and device contention rules.
---

# fgo-next 构建与运行环境

在需要构建、重启 MCP/server、连接模拟器或准备运行参数时使用。

## 构建命令

```powershell
pwsh -NoProfile -File dev/devbuild.ps1 -Target mcp      # 增量编 fgo-mcp（Debug，快）
pwsh -NoProfile -File dev/devbuild.ps1 -Target server   # 增量编 fgo-server
pwsh -NoProfile -File dev/devbuild.ps1 -Target release  # ReleaseFast 全量（恢复正式 exe）
```

- dev 构建输出与正式 exe **同名**并覆盖 `zig-out/bin`；调试结束记得跑 `-Target release` 或从 ReleaseFast prefix 恢复。
- 正在运行的 `fgo-mcp.exe` 会锁住文件；不能覆盖时用 `zig build dev-mcp -Doptimize=Debug --prefix <临时目录>` 编译验证，不要擅自杀进程。
- 不要主动跑 `zig build test`（除非用户明确要求）。

## 运行参数

```powershell
zig-out\bin\fgo-mcp.exe -templates games/fgo/templates -ocr assets/ocr
zig-out\bin\fgo-server.exe -templates games/fgo/templates -ocr assets/ocr
```

- MCP 客户端工作目录设为仓库根，`games/fgo/templates`、`assets/ocr`、`.agents/skills`、`docs/` 等相对路径才可发现。
- MuMu 常见连接 serial 为 `mumu:0` 或 `127.0.0.1:16384`；优先 `list_devices` 看实际设备。
- `fgo-mcp` 与 `fgo-server` 各自持有 Engine，不能同时操作同一设备；调试只留一个。

## 产物与日志

- 每次 MCP 任务运行的证据：`debug/mcp/runs/<run_id>/run.log`、`status.json`、`screenshots/`、失败现场 `last.jpg`；默认保留 7 天。
- 空闲截图：`debug/mcp/observations/`。
- server 日志文件：`logs/fgo-server.log`（按大小轮转）。
