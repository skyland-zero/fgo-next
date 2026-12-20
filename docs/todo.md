# 项目测试状态与 TODO（2026-12-19）

> 本文为跨模块 TODO 与实机测试状态的精简总览，方便快速定位当前已完成与待办项。
> 历史变更记录见 [PLAN.md](../PLAN.md) 第 4 节「进度记录」；全量任务矩阵见 [feature-matrix.md](feature-matrix.md)。
>
> 注：当前工作树存在进行中的协议 v3 / 性能监控通用化未提交改动，本次整理未触碰其源码与 [architecture.md](architecture.md) / [performance-monitor-plan.md](performance-monitor-plan.md)。

## 1. 已实机测试通过

| 模块 / 任务 | 入口 | 验证摘要 | 遗留备注 |
|---|---|---|---|
| 自动幕间副本 | `interlude`（`games/fgo/core/task_interlude.zig` + `detect_interlude.zig`） | 多轮 0 AP 幕间连刷、智能/受限编队、战败自动撤退跳关、剧情跳过、结算推进均已实机跑通（用户 2026-12-19 确认已测试） | 少量机制关/崩溃观察/静态 OCR 替换见下方 P1/P2 与 [interlude-known-issues.md](interlude-known-issues.md) |
| 强化任务关卡（TS 流程） | `flow:rankup_quest`（`games/fgo/flows/rankup_quest/` + native `fgo.quest-battle`） | 2026-12-19 `max_challenges=0` 实机从头刷完 12 个小关（`run_id=2`，`succeeded`）；同日已完成回顶滚动条尖端模板优化并在 MuMu 实机验证 | — |

> 其余已有部分实机跑通证据但未做全量回归验收的能力：`login` / `daily-fp` / `daily-permanent`（一键日常 3/3 步）、`inventory-scan`（139 从者 + 166 礼装）、`roster-scan`（83 名 4/5★ 详情全量）、`skill-up`（摩根 704000 强化 16 次至素材不足停机）、`farm` 战斗核心（随幕间/强化任务大量验证）、`mumu:0` / ADB 基础通道、飞书扫码创建与 WS 连接。

## 2. P1：已知问题与优先优化

- [x] **强化任务列表回顶改用右侧滚动条拖动（`flow:rankup_quest`，2026-12-19 完成）**
  - 已将 `template_tool.{zig,ps1}` 迁至 `tools/` 并补充 `bright-rim` mask 预设；自采 FGO 专属上下尖端模板 `games/fgo/templates/scrollbar/thumb_{top,bottom}.png`（25×20，兼容可变长度滑块，thr 0.02），并抽为游戏包共享模块 `games/fgo/core/scrollbar.zig`（Zig，已接入 `task_interlude.zig`）与 `games/fgo/flows/_shared/scrollbar.ts`（TS，已接入 `rankup_quest`）；**不放入 `framework/`**。
  - 实机验证（MuMu `mumu:0`，零 AP）：顶部启动 **0 滑动**（同秒进入扫描）；从 `y=493` 底部回顶 **2 次拖动 / ~2s**（原 31 次滑动 / 89s）；在迦勒底之门 205px 长滑块上同样命中（`0.0008~0.0037`）。`task_interlude.zig` 接入后已编译通过，待下次刷幕间顺带复验。
- [ ] **幕间遗留项**（详见 [interlude-known-issues.md](interlude-known-issues.md)）
  - [ ] `梦之终结` 3/4 四血条 Boss 策略补强与复测（此前战败已记录跳过）。
  - [ ] 长跑偶发 `automation-mcp` 崩溃（`0xC0000005`）根因排查（现由守护进程兜底）。
- [ ] **礼装长列表漏命中排查**：礼装 `9403990`（名侦探芙尔摩斯）库存记录在库，但编队应用时扫到底仍未命中，需确认是否在灵基保管室或滚动步长跳过。
- [ ] **全面盘点 v2（`flow:bag_scan`）维护后复验与「免点详情」列表直读核实（2026-12-20，待 16:00 开服）**
  - 已落地并完成 `ReleaseFast` 全量编译与 11 流程打包：新采 `ce_filter/`、`inventory/filter_btn_blue.png`、`stock/`（含 `select_close.png`）；`fgo.collection-page-scan` 按 `kind` 懒加载并新增单格 `verify`；新增 `fgo.stock-sidebar-read`；重构 `flow:bag_scan`（侧边栏 3 页签直读 + 前置种类筛选 + 保管室互补减法 + 校验和）。
  - 维护前实机已确认：`从者强化 → 从者选择页` 左上 `持有从者=351` 排除种火/芙芙，右侧「所持栏位」`exp=228` / `atk=263` / `hp=157`（`351+228+263+157 == 999`，精确吻合 `灵基一览 999/1000`）；保管室无汇总栏，顶部 `从者=1100/1100`、`礼装=132/1100`（旧审计误差达 382/28 张）；灵基一览筛选 `servant` 17 页/33s、礼装 `real` 32 页/67s/487 副本。
  - [ ] **复验修复项**：`hp` 页签 `6`/`8`（紧包双线性 3× 放大 + 触边连通域剔除）读回 `157` 且 `held_tab_ok=true`；零惯性 `300px/700ms/hold 220ms` 滑动下 `held_servant_copies == 351`（此前 `410px/500ms` 惯性跳行仅扫 277）；单格 `verify` 详情路径；保管室真从者/芙芙占位阈值/种火互补减法/真礼装扫描；`stock/select_close` 退出强化页。
  - [ ] **列表免点详情实机核查（目标：尽量不逐个点开详情页）**：
    - 已确认：小图标 `灵基一览` 卡片顶部可直接 OCR `等级 X/Y`（注意偶发 `新!` 遮挡）；默认 `等级顺序` 视图不显示宝具等级或技能。
    - [ ] 点开 `灵基一览` 右上「等级顺序」排序弹窗：确认是否有 `宝具等级` / `羁绊等级` / `技能等级` 排序项，以及切过去后卡片角标是否切换显示对应数值（若支持则切排序整页 OCR 直读）。
    - [ ] 查看强化菜单下「宝具强化 / 技能强化 / 追加技能强化」选人列表：确认卡片是否直接显示 `宝具Lv`、持有技能或追加技能等级。
    - [ ] 检查左下角视图切换按钮：确认除 4×4 / 3×3 / 2×2 头像格之外，是否有带 `宝具 + 技能` 的横排信息视图。
    - [ ] 无论列表能否覆盖全部字段，后续接入「列表直读 `等级`（及可切出的角标）+ 差异触发详情」（仅新增从者/数值变化或显式 `force_detail: true` 才点详情）。
  - [ ] **仓库安全整理（`flow:bag_tidy`）**：已实现严格白名单规划器与 `dry_run` 流程（见 [cleanup-policy.md](cleanup-policy.md)，默认全空白名单零触碰、硬锁代码化，支持 `np_upgrade_allow_ids` 低星/0★自动升满宝与 `keep_counts`/`keep_lv1_ids` 精确留底）；待维护结束后实拍标定「从者宝具强化」与「灵基变还」页（锁态/编队角标/二次确认弹窗）再开放 `execute`。
  - [ ] **非热点任务迁 TS 第一轮（2026-12-20 完成迁移、旧 Zig 删除与构建）**：已删除 `task_mail`/`task_lottery`/`task_infinity_pool`/`task_bond_fill`/`task_story`/`story_observe`/`story_phase`/`task_daily`/`navigate` 共 9 个旧 Zig 文件，移除 `fgo.daily-fp`、`task_enhance.run`、`formation_ui.importFromGame`、`task_scan.{run,runRoster}`，并在 `task_defs.zig` 中仅保留 `preview`/`login`/`close-game`/`farm`/`interlude`/`screenshot` 共 6 条 native 任务；新增只读查询 `fgo.bright-count`、`fgo.equip-locate`、`fgo.formation-read-slots` 及 `fgo.servant-verify(mode=skill)`；新增 TS 流程 `flow:map_nav`、`flow:servant_skill`、`flow:lottery`、`flow:story_push`、`flow:bond_fill`、`flow:formation_import`，扩展 `flow:daily_summon`（默认仍仅跑免费召唤）。`mission/`(14)、`tree/`(8)、`grand/`(24) 模板已就绪；16:00 开服后逐项热重载验收。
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
