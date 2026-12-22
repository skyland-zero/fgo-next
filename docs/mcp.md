# automation-mcp：给自动化任务调试用的 MCP 工具面

> **2026-12-23 迁移提示**：全部流程已迁移为 Lua 任务，`start_task` / `list_tasks` 使用无前缀任务 id（如 `farm`、`mail`），不再有 `flow:` 前缀；`list_flows`/`reload_flows`/`reload_strategies` 为兼容保留。下文历史示例中的 `flow:<id>` 均按无前缀 `<id>` 使用。

**开发调试一律走 MCP**（`AGENTS.md` 调试纪律）：加/调自动化任务时，不要再手敲
`adb exec-out screencap` 肉眼比对，也不要为量分数临时写探针脚本。

`automation-mcp` 是一个 **stdio MCP 服务器**（JSON-RPC 2.0，每行一条消息），把 `automation`
的设备、模板匹配、OCR 和任务控制能力直接暴露给 AI 助手。可以让它自己抓图、量模板
分数、点一下验证落点、看任务日志，而不用手写 HTTP + 截图文件。

零外部依赖：直接复用 `neo_fgo` 模块的 `Engine`，与 `automation-server` 共用同一套设备通道、
模板商店、OCR 与任务注册表；不链接 MaaFramework。工具面与坐标约定参考
[MaaMCP](https://github.com/MaaXYZ/MaaMCP)（AGPL-3.0）的思路，只借鉴，不拷代码。

## 构建与运行

```powershell
zig build -Doptimize=ReleaseFast # 同时产出 zig-out/bin/automation-mcp.exe 与 automation-server.exe（本地调试统一 ReleaseFast）
zig-out\bin\automation-mcp.exe `
  -game games/fgo `
  -device 127.0.0.1:16384       # 可选：启动即连接设备
```

参数：

| 参数 | 默认 | 说明 |
|---|---|---|
| `-adb <path>` | `adb` | adb 可执行文件 |
| `-game <dir>` | `<安装目录>/games/fgo`（开发回退仓库根） | 游戏包目录（读取 game.json 的 templates/ocr/tables 等；Lua 任务扫描 `<game>/<task>/dist/`） |
| `-templates <dir>` | 由 game pack 决定 | 模板主目录（显式覆盖） |
| `-templates-fallback <dir>` | 空 | 模板回退目录 |
| `-ocr <dir>` | 由 game pack 决定 | OCR 模型目录（显式覆盖） |
| `-screenshot-dir <dir>` | `<安装目录>\debug\mcp` | 截图落盘目录 |
| `-device <serial>` | 空 | 启动后自动连接（也可后续调 `connect_device`） |
| `-log-file <file>` | `<安装目录>\logs\automation-mcp.log` | 日志文件路径 |

**stdout 只输出协议帧**；所有诊断/日志走 stderr，不会污染 MCP 通道。

> 注意：`automation-mcp` 自带一个 `Engine`，与正在运行的 `automation-server` 会争抢同一设备截图。
> 调试时二选一：要么只开 `automation-mcp`，要么不连设备、只用 `status`/`events` 读状态。

## 客户端配置示例

OpenCode（`opencode.json`）：

```json
{
  "$schema": "https://opencode.ai/config.json",
  "mcp": {
    "automation": {
      "type": "local",
      "command": ["<安装目录>\\automation-mcp.exe",
                  "-game", "games/fgo"],
      "enabled": true
    }
  }
}
```

其它 MCP 客户端（Cursor / Claude Desktop 等）格式相同：command 指向 `automation-mcp.exe`，
参数按上面传；便携安装目录下默认资源路径按 exe 目录解析，开发环境回退仓库根。仓库内也放了
一份可直接复制的 `dev/mcp-config.json`。

## 工具清单

| 工具 | 参数 | 作用 |
|---|---|---|
| `list_devices` | — | 列出 ADB 设备（与 `/api/devices` 同源） |
| `connect_device` | `serial` | 连接设备 |
| `status` | — | 引擎状态（设备/任务/阶段/回合） |
| `run_status` | 可选 `run_id` | 查询一次任务运行的状态/阶段/进度/错误/产物路径；省略则返回最近一次运行 |
| `list_skills` | — | 列出项目调试/规范技能（docs 与 `.agents/skills`） |
| `get_skill` | `skill_id` | 读取技能完整内容（也有 MCP resources `automation://skills/<id>`） |
| `list_tasks` | — | 任务注册表（id/名称/选项） |
| `get_formations` | — | 读取后端编队配置（`<安装目录>\formations.json`，同 `GET /api/formations`；只读，不连设备） |
| `set_formation` | `slot`（1-9），`slots`（按第 1/2/4/5/6 号位顺序最多 5 个 `{servant_id, equip_id}`），可选 `name` | 修改本地保存编队 1-9（第 3 号位自动固定为助战空位；**10 保留给智能/自动编队，不允许修改**）；只写 `formations.json`，不动游戏内编队；指定编队战斗时任务会按它应用到游戏 |
| `start_task` | `task_id`，可选 `interval_ms`/`times`/`quest`/`chapter`/`preset`/`steps`/`config`/`paid_story`/`battle_times`/`timeout_ms`/`output`/`pkg`/`formation_mode`/`formation_id`/`formation_fallback_auto`/`formation_fallback_builtin`（编队默认 smart + 回退编队 1 + 关闭自动/内置回退），幕间另可传 `max_challenges`/`skip_story`/`auto_handle_restrictions`，礼物盒另可传 `mode`/`max_stack`/`max_select`/`star3`/`star4`/`star5`/`scrolls_per_batch`/`max_batches`，`flow:lottery` 另可传 `mode`/`max_taps`/`max_rounds``flow:craft_essence` 另可传 `mode`/`ball_star`/`target_level`/`max_batches`/`max_qp`/`build_base`/`eat3`/`eat4`/`max_bombs`/`dry_run`（`fast` / `qp_efficient`，默认 `dry_run=true`），`flow:daily_routine` 另可传 `enable_craft_essence`/`craft_trigger_free_slots`/`craft_target_free_slots`/`craft_max_batches`/`craft_max_qp`（日常礼装栏位守卫，默认开启），从者库另可传 `max_pages`/`scope`/`equip_filter`（`output` 指定输出 JSON），强化类另可传 `servant_id`/`target_level`/`max_upgrades`/`unlock_skills`，羁绊补齐另可传 `replace_existing`/`max_fills`（`output` 指定本地库存 JSON） | 启动任务，语义同 `POST /api/tasks/start`；立即返回 `run_id` 与本次运行产物路径 |
| `stop_task` | 可选 `run_id` | 带 `run_id` 时异步请求取消并立即返回 `stopping`（用 `run_status` 等终态）；不带则同步停止当前任务 |
| `scheduler_list` | — | 列出引擎级定时排程（`<安装目录>\scheduler.json`，同 `GET /api/scheduler`） |
| `scheduler_upsert` | `task_id`，可选 `id`/`name`/`opts`/`opts_json`/`enabled`/`kind`(`interval`/`daily`)/`every_minutes`/`times`(`HH:MM,HH:MM`)/`utc_offset_minutes`(默认 480) | 新增/更新定时计划任务；`kind=daily` 的 `times` 非法会报错 |
| `scheduler_delete` | `id` | 删除计划任务 |
| `scheduler_set_enabled` | `id`、`enabled` | 启用/停用；重新启用从当前时间重算下次执行时刻 |
| `scheduler_run_now` | `id` | 请求立即执行一次；在 `automation-server` 中由排程线程下次 tick 且设备空闲时启动，未启线程的 MCP 进程会立刻尝试一次（设备未连接/已有任务时保持排队） |
| `screenshot` | 可选 `filename`、`inline` | **实时现抓**一帧（不走任务缓存，所见即当前屏幕）并落盘；任务运行中写入该 run 的 `screenshots/`，空闲写 `observations/`；返回 `path/bytes/seq/width/height/captured_at/cached=false`，`inline=true` 同时返回元数据文本与 base64 image |
| `frame_info` | — | 当前帧尺寸（1280×720）与序号 |
| `template_names` | 可选 `prefix` | 列模板名，`prefix=summon` 筛子目录 |
| `match` | `name`，可选 `x/y/w/h`、`threshold` | 单模板匹配，返回 **分数 + 命中中心** |
| `match_any` | `names[]`，可选 ROI/`threshold` | 多模板按序匹配，返回首个命中（任务分支同款） |
| `ocr` | 可选 `x/y/w/h` | ROI 内文字识别 |
| `ocr_area` | 可选 `x/y/w/h` | ROI 内多行 OCR（det+rec，按阅读顺序返回 lines；调试校准用） |
| `tap` | `x,y` | 点击（1280×720 基准） |
| `swipe` | `x1,y1,x2,y2`，可选 `duration_ms` | 滑动 |
| `key` | 可选 `key`（默认 4=返回） | Android 按键 |
| `input_text` | `text` | 输入文本 |
| `wait_template` | `name`，可选 ROI/`threshold`/`timeout_ms`/`interval_ms` | 轮询等模板出现，超时返回 `isError` |
| `events` | 可选 `after_id`/`limit` | 读事件环（log/status/frame），看任务日志 |
| `reload_templates` | — | 热重载模板，返回数量 |
| `enemy_target_probe` | 可选 `grid`（0=单排3敌，2=双排6敌） | 探测当前帧敌方蓝框选中态：各敌位上尖/左尖命中像素数与 `targeted`（只读，校准用） |
| `identify_servant` | `x/y/w/h` ROI（传**单个完整头像格**：最密 4x4 档约 113×116、密集 3x3 档 128×128 或大图 158×158），可选 `method`(feature/sqdiff)、`prefix`(默认 `servant_face_cn/`)、`class`/`rarity`/`id` 过滤、`threshold`、`margin` | 只读识别 ROI 内的从者：feature 走 `servant_engine.identifyByFeature`（全局 16x12 粗特征库粗筛 top40 + 48x38 彩色眼带余弦 + 窄带/上带子区域救助；阈值 0.88 / margin 0.12），返回 id/名称/分数/区域/次名/中心；或缩放模板 SQDIFF。**调试观察/校准用** |
| `locate_servant` | `servant_id`（图鉴 ID），可选 `layout`(`enhance` 7 列 / `formation` 8 列)、`threshold`、`margin`、`require_margin`、`x0`/`pitch_x`/`cell_w`/`cell_h` 覆盖 | 只读整页定位：最密 4x4 从者选择列表自动检测行相位/列位置 + 多区域特征 + 局部对齐 + 空背景梯度门控；返回 `found/score/base_score/second/region/rect/center_x/center_y/rows_detected/candidates`。不点击、不消耗材料，用于校准与回归 |
| `publish_log` | `message`，可选 `level` | 向事件环打一条标记日志 |

定时排程说明：排程工作线程只在 `automation-server` 内启动（1 秒 tick，仅任务空闲且设备连接就绪时启动任务），`automation-mcp` 仅提供同一 `scheduler.json` 的查询/编辑工具，不会自行长期运行排程或抢占设备；使用 `scheduler_*` 前避免与 `automation-server` 同时写排程配置。新增流程参数：`flow:farm` 支持 `teapot`/`bond_stop`/`record_stats`/`drop_stop_rules`；`flow:event_quest` 支持 `event_preset=raid`/`claim_reward_board`/`claim_event_shop`（默认关闭）/白名单选项；新流程 `flow:prism_shop`、`flow:free_clear`、`flow:bond_cycle` 的选项见 `list_flows`，均为 fail-closed 骨架（模板待实机采集）。

### 任务运行记录与产物

`start_task` 成功后会为本次任务执行分配 `run_id`（复用 Engine 的 `task_run_id`，与飞书日志卡片同一批次），并立即返回：

```json
{
  "started": true,
  "run_id": 6,
  "task_id": "farm",
  "task_name": "自动刷本",
  "state": "running",
  "artifact_directory": "<安装目录>\\debug\\mcp\\runs\\6",
  "run_log_path": "<安装目录>\\debug\\mcp\\runs\\6\\run.log",
  "status_path": "<安装目录>\\debug\\mcp\\runs\\6\\status.json"
}
```

后台 watcher 持续把该 run 的 UI 日志写入 `run.log`，并更新 `status.json`：

- 状态：`running` / `stopping` / `succeeded` / `failed` / `cancelled`（后三者终态）
- 字段：`phase`、`progress`、`error`、`started_at`、`finished_at`、`updated_at` 及 `*_epoch`、`artifact_directory`、`run_log_path`、`status_path`、可选 `screenshot_path`
- 任务运行期间调用的 `screenshot` 写入该 run 的 `screenshots/`；`failed`/`cancelled` 终态时 watcher 尝试再抓一张现场图保存为 `last.jpg` 并记入 `screenshot_path`
- TS 流程任务（`flow:servant_enhance` / `flow:mail`）的选项直接作为 `start_task` 参数传入（如 `stop_after` / `servant_id` / `material_mode` / `target_level` / `max_rounds` / `stop_at_cap` / `tidy_giftbox`；`flow:mail` 的 `mode` / `max_stack` / `dry_run` 等，完整列表见 `list_flows` 的 `options`）。`dry_run=true` 只导航/筛选/扫描不领取，可用于安全验证。
- 空闲时调用的 `screenshot` 写入 `observations/`

产物默认保留 **7 天**，MCP 调用时最多每小时清理一次过期的已完成 run 目录（只处理 `runs/` 下纯数字目录且 `status.json` 状态为终态、`finished_at_epoch` 过期的记录，不删除未知文件）。

`list_skills` / `get_skill` 同时把技能注册为 MCP resources：`resources/list` 返回 `automation://skills/<id>`，`resources/read` 读取 Markdown。内置条目包括 `mcp-debug`（本文件）、`best-practices`、`templates`、`agents-guide`，以及 `.agents/skills/*/SKILL.md`（返回绝对路径，便于按引用继续读本地文件）。

项目专用技能（借鉴 ok-script 的 skill 组织方式，自行编写）：

- `automation-mcp-debug`：MCP 调试/任务开发标准循环与识别/点击/付费石/fail-closed 纪律
- `automation-template-authoring`：模板来源许可、字芯 mask、正负样本对拍与阈值登记
- `automation-task-testing`：按行为边界选验证方式、正负样本、复跑与失败证据、单测纪律
- `automation-build-env`：devbuild 单目标 ReleaseFast、TS 热重载、运行参数、MuMu 设备与进程互斥

> 任务说明：`roster-scan`（整理从者详情）每次读完一名从者即原子写入
> `<output>.checkpoint.json`；中途失败/取消后用同一 `output` 重启会自动恢复并跳过已完成条目，
> 全部写出成功后删除检查点。详情扫描日志含 `roster perf <id>: total/open/meta/ocr/swipe/wait/close/steps`。

### 分数语义（调阈值必读）

`match`/`match_any` 用的是 SQDIFF_NORMED：**分数越低越像**，`score <= threshold` 才算命中。
实机精确命中约 `0.003~0.01`；近似误匹配可达 `0.08~0.10`。例如「免费召唤10次」模板
对付费「召唤×10次」按钮是 `0.103`，所以召唤按钮阈值收紧到 `0.05`。

可以直接用 `match` 量这个问题：

```json
{"name":"summon/free_fp10","x":200,"y":460,"w":1080,"h":260,"threshold":0.05}
```

返回里 `found` 看是否达阈值、`score` 看实际相似度、`center_x/center_y` 是可直接给 `tap`
的识别驱动落点。

## 典型调试流程

1. `connect_device` → `screenshot`（`inline=true` 直接看图）。
2. 用 `match` 量当前界面上目标模板的分数，定阈值。
3. 用 `match_any` 复现任务的分支判定（如 `summon/back` vs `fpsummon`）。
4. `start_task` 记下返回的 `run_id` → 用 `run_status(run_id)` 看状态/阶段/错误与产物路径（或 `events` 带 `after_id` 看事件流）→ `stop_task(run_id)` 取消并轮询到终态。
5. 幂等验证：在已抽过免费友情的状态下调 `match("summon/free_fp10", threshold=0.05)`，
   应 `found=false`；绝不因为高分数去点付费按钮。

## 纪律

- 点击仍需识别驱动：`tap` 只是调试验证工具，任务代码里禁止写死坐标。
- 有偿石（每日 1 石）只能显式传 `paid_story: true`，默认关闭。
- 模板来源/许可证见 `games/fgo/templates/README.md`；参考项目只读。
