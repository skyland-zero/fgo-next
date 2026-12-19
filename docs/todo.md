# 项目测试状态与 TODO（2026-12-19）

> 本文为跨模块 TODO 与实机测试状态的精简总览，方便快速定位当前已完成与待办项。
> 历史变更记录见 [PLAN.md](../PLAN.md) 第 4 节「进度记录」；全量任务矩阵见 [feature-matrix.md](feature-matrix.md)。
>
> 注：当前工作树存在进行中的协议 v3 / 性能监控通用化未提交改动，本次整理未触碰其源码与 [architecture.md](architecture.md) / [performance-monitor-plan.md](performance-monitor-plan.md)。

## 1. 已实机测试通过

| 模块 / 任务 | 入口 | 验证摘要 | 遗留备注 |
|---|---|---|---|
| 自动幕间副本 | `interlude`（`games/fgo/core/task_interlude.zig` + `detect_interlude.zig`） | 多轮 0 AP 幕间连刷、智能/受限编队、战败自动撤退跳关、剧情跳过、结算推进均已实机跑通（用户 2026-12-19 确认已测试） | 少量机制关/崩溃观察/静态 OCR 替换见下方 P1/P2 与 [interlude-known-issues.md](interlude-known-issues.md) |
| 强化任务关卡（TS 流程） | `flow:rankup_quest`（`games/fgo/flows/rankup_quest/` + native `fgo.rankup-battle`） | 2026-12-19 `max_challenges=0` 实机从头刷完 12 个小关（`run_id=2`，`succeeded`）；同日已完成回顶滚动条尖端模板优化并在 MuMu 实机验证 | — |

> 其余已有部分实机跑通证据但未做全量回归验收的能力：`login` / `daily-fp` / `daily-permanent`（一键日常 3/3 步）、`inventory-scan`（139 从者 + 166 礼装）、`roster-scan`（83 名 4/5★ 详情全量）、`skill-up`（摩根 704000 强化 16 次至素材不足停机）、`farm` 战斗核心（随幕间/强化任务大量验证）、`mumu:0` / ADB 基础通道、飞书扫码创建与 WS 连接。

## 2. P1：已知问题与优先优化

- [x] **强化任务列表回顶改用右侧滚动条拖动（`flow:rankup_quest`，2026-12-19 完成）**
  - 已将 `template_tool.{zig,ps1}` 迁至 `tools/` 并补充 `bright-rim` mask 预设；自采 FGO 专属上下尖端模板 `games/fgo/templates/scrollbar/thumb_{top,bottom}.png`（25×20，兼容可变长度滑块，thr 0.02），并抽为游戏包共享模块 `games/fgo/core/scrollbar.zig`（Zig，已接入 `task_interlude.zig`）与 `games/fgo/flows/_shared/scrollbar.ts`（TS，已接入 `rankup_quest`）；**不放入 `framework/`**。
  - 实机验证（MuMu `mumu:0`，零 AP）：顶部启动 **0 滑动**（同秒进入扫描）；从 `y=493` 底部回顶 **2 次拖动 / ~2s**（原 31 次滑动 / 89s）；在迦勒底之门 205px 长滑块上同样命中（`0.0008~0.0037`）。`task_interlude.zig` 接入后已编译通过，待下次刷幕间顺带复验。
- [ ] **幕间遗留项**（详见 [interlude-known-issues.md](interlude-known-issues.md)）
  - [ ] `梦之终结` 3/4 四血条 Boss 策略补强与复测（此前战败已记录跳过）。
  - [ ] 长跑偶发 `automation-mcp` 崩溃（`0xC0000005`）根因排查（现由守护进程兜底）。
- [ ] **礼装长列表漏命中排查**：礼装 `9403990`（名侦探芙尔摩斯）库存记录在库，但编队应用时扫到底仍未命中，需确认是否在灵基保管室或滚动步长跳过。
- [ ] **UI 既有测试断言修复**：`nsh test` 中设置弹窗居中布局 1 项基线失败待排查。

## 3. P2：待实机验证 / 校准

- [ ] **强化类三任务完整校准**（`enhance` / `skill-up` / `append-skill`）
  - [ ] `enhance`：密排网格几何、EXP 加成字样、手动选材格位/名字 OCR、link 模式星级/职介筛选点击、礼物盒补领后回强化页导航。
  - [ ] `skill-up`：补充素材后验证 9→10 满级收口。
  - [ ] `append-skill`：5 槽等级读取、解放分支与硬币不足停机实机验证。
- [ ] **日常与收纳任务校准**
  - [ ] `mail`（整理礼物盒）：密排后 OCR 列位、阈值与翻页落点。
  - [ ] `lottery`（搓丸子） / `infinity-pool`（无限池）：进池识别、亮字门控、横幅阈值、重置确认与满盒停机。
  - [ ] `bond-fill`（自动补齐礼装）：空槽判定、COST OCR、头像/礼装阈值与提交落点。
  - [ ] `formation-import`（读取游戏编队）：10 栏全量只读导入实机验证。
  - [ ] `daily-story`（每日 1 石）：显式有偿石门控与实抽流程（默认关闭）。
- [ ] **主线 / Free / 地图导航**
  - [ ] `story-push` / `free-quest`：补充 `story/{start_confirm,skip,skip_yes,reward_continue}` 实拍模板，校准列表 ROI/阈值并验证 Free 本与主线差异。
  - [ ] `map-nav`：校准 atlas 匹配阈值（0.5）、章节入口阈值（0.05）、列表搜索预算，以及 Mictlan / Ordael 固定点序列。
- [ ] **战斗策略 v3 与 `safe` 档校准**（详见 [quest-strategy-coverage.md](quest-strategy-coverage.md)）
  - [ ] 御主技能菜单展开态修复后的真实战斗复测、自动换人御主礼装编排。
  - [ ] 敌方单体选敌与 `enemy_target_probe` 复核、选项菜单自动选项（现为安全取消）。
  - [ ] 140 条 TS 策略逐关实机校准；识别缺口 `partial` 关卡（天气/地形/隐藏计数/身份/轮换耐性/耐久等）与动作级 hook。
  - [ ] `safe` 档长期压测；`478–487` 号从者战斗模板真机分数校准。
- [ ] **静态 UI OCR → mask 模板第二批**
  - [ ] `detect.findEnemyStatusClose` 标题、`detect.checkSkillConfirmDialog`「无法行动」徽标、`detect_interlude.hasInventoryFull`、`support.findGuestNpcCard`「客将」。
  - [ ] `mail` / `lottery` / `scan` / `story_observe` / `nav_guard` 中剩余静态标签 OCR。
- [ ] **前端「性能」页**：见 [performance-monitor-plan.md](performance-monitor-plan.md) §11.4（`PerfPage.tsx`、轮询、侧栏入口）。
- [ ] **飞书通知实机肉眼确认**：测试消息、`/status` 双向命令、每任务一张实时卡片原地 PATCH 刷新。
- [ ] **识别性能进一步 A/B**：`AUTOMATION_MATCH_WORKERS` × `AUTOMATION_OCV_THREADS` 战斗长测；OCR 二值化/亮度预处理回放对拍；帧缓冲复用/JPEG 编码器评估。
- [ ] **终端 HUD 探测完善**：AP 数字偶发识别偏差改进、苹果持有数独立探测。

## 4. P3：未实现骨架 / 打包与真机加固

- [ ] `talisman`（自动抽护符）：仍为骨架，待实现。
- [ ] `close-game`（关闭游戏）：仅 ADB 支持，代码就绪待真机点验。
- [ ] `farm` 独立入口验收：预战剧情跳过、具体 Boss 预设库扩充、Chaldea/礼装/技能等级助战筛选。
- [ ] **打包与 Phase 0 遗留**：NSH 打包版 `automation-server.exe` 同目录解析、`dist/` 组装、截图 Blob 刷新与 spawn 授权打包复核、ORT int8/minimal 体积与速度复测。
- [ ] **D3 真机加固**：非 16:9 真机帧黑边裁剪、真实手机 `unauthorized` / `offline` 状态验证。
