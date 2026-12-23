# 项目测试状态与 TODO（2026-12-22）

> **2026-12-23 迁移提示**：LuaJIT 全量迁移已完成（27 个流程全部为 `games/fgo/<task>/` Lua 任务，策略在 `games/fgo/battle/strategies/`，QuickJS/TS 流程运行时已退役）。下文历史记录中的 `flow:<id>` / `games/fgo/flows/*.ts` 为迁移前路径，任务入口现统一为无前缀 `<id>`，详见 [lua-migration-plan.md](lua-migration-plan.md) 与 [flows.md](flows.md)。

> 本文为跨模块 TODO 与实机测试状态的精简总览，方便快速定位当前已完成与待办项。
> 历史变更记录见 [PLAN.md](../PLAN.md) 第 4 节「进度记录」；全量任务矩阵见 [feature-matrix.md](feature-matrix.md)。
>
> 注：当前工作树存在进行中的协议 v3 / 性能监控通用化未提交改动，本次整理未触碰其源码与 [architecture.md](architecture.md) / [performance-monitor-plan.md](performance-monitor-plan.md)。

## 1. 已实机测试通过

| 模块 / 任务 | 入口 | 验证摘要 | 遗留备注 |
|---|---|---|---|
| 自动幕间副本 | `interlude`（`games/fgo/core/task_interlude.zig` + `detect_interlude.zig`） | 多轮 0 AP 幕间连刷、智能/受限编队、战败自动撤退跳关、剧情跳过、结算推进均已实机跑通（用户 2026-12-19 确认已测试） | 少量机制关/崩溃观察/静态 OCR 替换见下方 P1/P2 与 [interlude-known-issues.md](interlude-known-issues.md) |
| 强化任务关卡（TS 流程） | `flow:rankup_quest`（`games/fgo/flows/rankup_quest/` + `_shared/quest_prep.ts` → Zig `fgo.battle-once`） | 2026-12-19 `max_challenges=0` 实机从头刷完 12 个小关（`run_id=2`，`succeeded`）；同日已完成回顶滚动条尖端模板优化并在 MuMu 实机验证 | — |
| 礼装只读全量盘点（TS 流程） | `flow:equip_scan`（`games/fgo/flows/equip_scan/` + `_shared/{collection_nav,collection_filter,archive_nav,collection_count,scrollbar}.ts` + `tools/equip_report.zig`） | 2026-12-21 实机（MCP，mumu:0，ReleaseFast）跑通：所持真礼装 **928 份 / 275 种**（按图鉴 ID 合并，卡面签名 307 组；5★112 / 4★540 / 3★226 / 2★24 / 1★26），全部逐卡记录满破/锁定/装备中；EquipFaces 未覆盖卡面按「列+全局行位置」去重，卡面签名分组后点详情页只读 OCR 名称（184 组/184 次点击），产物 `equip_audit.json` + `equip_checklist.md`；`equip_report.zig` 反查 MaaFgo catalog 生成 `equip_checklist_enriched.md`（图鉴 ID/中文名/星级/份数/状态；同名多 ID 取最小、按 ID 合并签名组） | 经验值礼装已扫 51 份，页签 987 表明仍有 8 张（疑为一整行 4★ 经验卡漏扫）；灵基保管室段尚未扫描；列表跨页位移靠估算，个别运行会漏/重一行（实测 904/920），当前清单以连续两次 928 的运行为准，待改滚动条逐行/行级去重后复验 |
| 搓丸子 / 概念礼装强化（TS 流程） | `flow:craft_essence`（`games/fgo/flows/craft_essence/` + `_shared/{craft_essence,craft_essence_runner,equip_capacity}.ts`）+ `daily_routine` 步骤 3 守卫 | 2026-12-22 MCP 实机（mumu:0，ReleaseFast）：`fast` 以游戏推荐自动填充（通常+1★/2★ 未强化+自动配置 ON）直喂锁定满破 `断绝`，1 批 3,552 QP、剩余经验 111,400→85,400；`qp_efficient` 全链路跑通：同名 `断绝` 原始卡突破至 Lv.4/20（60 QP）→推荐自动强化至 Lv.11/20（798 QP）→转移给锁定 `断绝` Lv.47/50（已强化素材灵基确认滑块解锁+确认框费用 1,776 校验，剩余经验 61,400→50,330）；多批运行 3 批共 2,364 QP（转移 2 张经验包 1,776 + 同名突破 60 + 自动强化 528）按 `batch_limit` 正常停机并安全回主界面；日常守卫探针读得 963/1000（空闲 37）不触发、强制阈值触发路径进入强化页扫空素材后 warn 并继续日常；未消耗 AP/有偿石/呼符，仅测试补充抽了 2 次友情 10 连（4,000 FP） | 未实机走到 `buildNewBase`（造新满破底卡，需无未完成锁定丸子且 5 张同名原始 1★；代码已修复同名素材筛选缺陷并对拍 4 张突破逻辑）；日常 `enable_craft_essence` 已改默认 `true`；`eat3`/`eat4` 默认及日常恒 false；`qp_efficient` 实际每轮需 1 个同名原始 1★ 对与若干 2★/1★ 未强化素材，库存不足时 `materials_exhausted` 安全停机 |

> 其余已有部分实机跑通证据但未做全量回归验收的能力：`login` / `daily-fp` / `daily-permanent`（一键日常 3/3 步）、`inventory-scan`（139 从者 + 166 礼装）、`roster-scan`（83 名 4/5★ 详情全量）、`skill-up`（摩根 704000 强化 16 次至素材不足停机）、`farm` 战斗核心（随幕间/强化任务大量验证）、`mumu:0` / ADB 基础通道、飞书扫码创建与 WS 连接。

## 2. P1：已知问题与优先优化

- [x] **强化任务列表回顶改用右侧滚动条拖动（`flow:rankup_quest`，2026-12-19 完成）**
  - 已将 `template_tool.{zig,ps1}` 迁至 `tools/` 并补充 `bright-rim` mask 预设；自采 FGO 专属上下尖端模板 `games/fgo/templates/scrollbar/thumb_{top,bottom}.png`（25×20，兼容可变长度滑块，thr 0.02），并抽为游戏包共享模块 `games/fgo/core/scrollbar.zig`（Zig，已接入 `task_interlude.zig`）与 `games/fgo/flows/_shared/scrollbar.ts`（TS，已接入 `rankup_quest`）；**不放入 `framework/`**。
  - 实机验证（MuMu `mumu:0`，零 AP）：顶部启动 **0 滑动**（同秒进入扫描）；从 `y=493` 底部回顶 **2 次拖动 / ~2s**（原 31 次滑动 / 89s）；在迦勒底之门 205px 长滑块上同样命中（`0.0008~0.0037`）。`task_interlude.zig` 接入后已编译通过，待下次刷幕间顺带复验。
- [ ] **幕间遗留项**（详见 [interlude-known-issues.md](interlude-known-issues.md)）
  - [ ] `梦之终结` 3/4 四血条 Boss 策略补强与复测（此前战败已记录跳过）。
  - [ ] 长跑偶发 `automation-mcp` 崩溃（`0xC0000005`）根因排查（现由守护进程兜底）。
- [ ] **礼装长列表漏命中排查**：礼装 `9403990`（名侦探芙尔摩斯）库存记录在库，但编队应用时扫到底仍未命中，需确认是否在灵基保管室或滚动步长跳过。
- [x] **全面盘点 v2 列表直读从者数值改造与实机验证（2026-12-21，MCP，mumu:0，ReleaseFast）**
  - 改造：移除详情页扫描与技能/追加技能识别；新增 `inventory/sort_*` 9 张模板与 `_shared/collection_sort.ts`；`fgo.collection-page-scan labels=level|bond|np` 每页单次 `textBatch` 批量读卡片角标（ROI `(x+49,y+8,67,18)`，白字芯连通域 + 中位数基线/黑描边环过滤 + 簇内相对几何识别斜杠 + 数字提取校验 + 失败项紧凑数字图重试一次，失败 fail-closed；等级上限校验要求 20..120 且为 5 的倍数或圣杯偶数，挡住 1/40→1/4 丢位并支持 102/108）；`_shared/servant_list_stats.ts` 检查点 v2 三趟合并（重复 id 各指标取 max）；`InstanceCounter` 改同 id+col 最近实例去重；相位探测仅全评估最佳/并列候选；空槽门控改亮度梯度门控 + 低分 margin 规则。
  - 实机结果（`scan_held=true, scan_archive=false, scan_items=false, read_servant_stats=true, min_rarity=1, max_pages=400, resume=false`）：所持栏位直读 395/232/263/159（和=1049，`held_tab_ok=true`）；所持从者 27 页/156 种/395 副本，三趟 ID 集合与副本数一致（`一致=true`），`detail_read=156/156`、`detail_failures=[]`、`完整=true`；0★ 安哥拉曼纽读全（Lv25/25、牵绊0、宝具5）；抽查 4000100 Lv120/120 牵绊11 宝具3、901400 Lv108/108 牵绊11 宝具2、2300500 Lv102/102 牵绊12 宝具1、303200 Lv100/100 牵绊6 宝具1、501500 Lv1/20 牵绊4 宝具1、2800700 Lv1/40 牵绊0 宝具1、600300 Lv30/30 牵绊2 宝具1。扫描结束恢复初始排序（等级顺序）并回到终端。性能（`logs/perf/perf-1-20261220-192240.meta.json`）：wall 373.2s、CPU 均值 1.55%（峰值 8.20%）、内存均值 155.9 MB（峰值 172.3 MB）、OCR 均值 14.54s、taps 50；对比旧详情扫描基线 CPU 均值 7.46%（峰值 16.40%）、内存均值 217.7 MB。
  - 兼容：审计保持 `schema_version=1`，保留 `detail_read` / `np_level` / `detail_failures`，移除 `skills` / `append_skills` / `skills_locked`；`flow:bag_tidy dry_run=true` 规划通过（`executable=true`，156 名全部 KEEP、0 动作、0 warnings，无实际变还）；`ui/src/taskCatalog.generated.ts` 已同步（27 flow / 320 options）。
  - 遗留：所持真礼装 171 种/611 副本仍不完整（`EquipFaces` 未覆盖卡面/识别异常）、经验值礼装模板未适配、保管室段与道具段未标定。
- [ ] **全面盘点遗留项（真礼装/保管室/道具段、`bag_tidy execute` 与强化菜单/视图切换核查；2026-12-21 更新）**
  - 已落地并完成 `ReleaseFast` 全量编译与 11 流程打包：新采 `ce_filter/`、`inventory/filter_btn_blue.png`、`stock/`（含 `select_close.png`）；`fgo.collection-page-scan` 按 `kind` 懒加载并新增单格 `verify`；新增 `fgo.stock-sidebar-read`；重构 `flow:bag_scan`（侧边栏 3 页签直读 + 前置种类筛选 + 保管室互补减法 + 校验和）。
  - 维护前实机已确认：`从者强化 → 从者选择页` 左上 `持有从者=351` 排除种火/芙芙，右侧「所持栏位」`exp=228` / `atk=263` / `hp=157`（`351+228+263+157 == 999`，精确吻合 `灵基一览 999/1000`）；保管室无汇总栏，顶部 `从者=1100/1100`、`礼装=132/1100`（旧审计误差达 382/28 张）；灵基一览筛选 `servant` 17 页/33s、礼装 `real` 32 页/67s/487 副本。
  - [~] **复验修复项**：`hp` 页签读回 `157` 且 `held_tab_ok=true`（run 13 已确认）；零惯性 `300px/700ms/hold 220ms` 滑动下 `held_servant_copies` 实扫 342 vs 351（差 9，仍待查，run 13）；单格 `verify` 详情路径未跑（`include_detail=false`）；保管室真从者/芙芙占位阈值/种火互补减法/真礼装扫描已跑但芙芙 `exact=false`（6 页 42）；`stock/select_close` 退出强化页失败（run 13 备注）。
  - [x] **列表免点详情实机核查（目标：尽量不逐个点开详情页）**：
    - 已确认：小图标 `灵基一览` 卡片顶部可直接 OCR `等级 X/Y`（注意偶发 `新!` 遮挡）；默认 `等级顺序` 视图不显示宝具等级或技能。
    - [x] 点开 `灵基一览` 右上「等级顺序」排序弹窗：已确认支持 等级/牵绊等级/宝具等级 排序，切过去后卡片角标显示对应数值；已落地三趟列表直读（见上方 2026-12-21 完成项）。
    - [ ] 查看强化菜单下「宝具强化 / 技能强化 / 追加技能强化」选人列表：确认卡片是否直接显示 `宝具Lv`、持有技能或追加技能等级。
    - [ ] 检查左下角视图切换按钮：确认除 4×4 / 3×3 / 2×2 头像格之外，是否有带 `宝具 + 技能` 的横排信息视图。
    - [ ] 无论列表能否覆盖全部字段，后续接入「列表直读 `等级`（及可切出的角标）+ 差异触发详情」（仅新增从者/数值变化或显式 `force_detail: true` 才点详情）。
  - [x] **仓库安全整理（`flow:bag_tidy`）实机执行完成（2026-12-21）**：实现并验证 `phase=np`（最密列表 `ensureFinestList` + 滚动条回顶 + 慢拖翻页防惯性跳页 + 高等级基底优先 + 多 ROI 偏移 OCR 等级/NP）与 `phase=burn`（游戏筛选强制 ★1/★2/★3 + 种类仅从者，二次确认框 OCR 校验 QP/魔力棱镜，结果弹窗关闭，「已强化」警告框 fail-closed 取消，锁定/编队不可选副本按实际可选数量处理）；累计低星 NP 强化 44 名、变还 68 份多余副本；最终审计 156 种/196 副本（从者页签 850/1000，4★/5★ 95 副本完整），dry_run 计划 BURN=0/FEED_NP=0。保留项：`105800`/`205100`（Lv1 NP5 基底+多余 Lv1 不可区分）、`301600`（早期 NP5 落在 Lv1 副本，变还时触发「已强化」警告已取消并 KEEP）、`201400/203400/1001400` 剩余锁定/编队副本不可选；详见 [cleanup-policy.md](cleanup-policy.md)。
  - [ ] **TS/Zig 架构大重构（2026-12-20，重构前备份 tag：`pre-ts-refactor-20261220`）**：删除死辅助 `daily.zig`/`nav_guard.zig`/`nav_route.zig`/`places.zig` 与 `task_login.zig`，清理 `FarmOptions` 废字段；新增 `fgo.launch-app`、`fgo.support-locate`、`fgo.formation-cache` 并升级 `fgo.battle-once`（支持 `quest_title`/`config`/`plan`/`preset`/`skills`/`forced_npc`）；移除胖黑盒 `fgo.quest-battle` 与 `task_defs.zig` 的 `login`；新增 `_shared/{login,formation,quest_prep}.ts` 与 `flows/{login,farm}/`，将 `rankup_quest`/`grand_duel`/`weekly_missions`/`story_push`/`daily_routine` 全部切到 `quest_prep.ts + fgo.battle-once`。`task_defs.zig` 现仅剩 5 条：`preview`/`close-game`/`screenshot`/`farm`/`interlude`（`interlude` 外层保留至 16:00 开服验证完新链路后再迁）。
- [x] **UI 既有测试断言修复（2026-12-20）**：设置弹窗内容加 `Scroll` 限高滚动后居中布局测试通过，Mock 任务总数断言同步为 23；`nsh test` 5/5 通过。
- [x] **UI 全量任务接入（2026-12-20）**：
  - 后端 `GET /api/tasks`（及 MCP `list_tasks` / UI WS `snapshot.tasks`）合并 native 5 项 + 全部 26 个 flow 任务（`flow:<id>`、`name=title`），透传 description/group/options 与可选 `phase`/`hint`/`confirm_text`；`flow.json` 新增元数据校验（option 字段白名单/重复 key/select choices/choice_titles 等长，非法 manifest reload 失败保留旧版）。
  - 26 个 flow.json 共 308 个选项全部补齐 `help`、`section`、`advanced`、`choice_titles`，并标注 `phase`（骨架/待校准/已实机/示例）与高风险流程 `hint`；新增 `dev/sync_ui_tasks.ts` 生成 `ui/src/taskCatalog.generated.ts`，Mock 任务目录同步为 31 项（5 native + 26 flow），删除过期旧任务 ID。
  - UI：`mergeRealTasks` 保留后端 phase/hint/confirm_text 并按 schema 对齐选项默认值；任务工作台按选项 schema 分组/折叠高级配置并展示选项说明，编队块与从者选择器改为数据驱动（覆盖 flow:servant_enhance/flow:servant_skill 与所有带 formation_* 的流程）；`startTask` 对 `dry_run=false`、`paid_story`、`confirm_paid_fp`、`confirm_tickets`、`confirm_burn`、活动商店兑换、梦火白名单等动态二次确认；首页入口与 summary 修复 flow ID；`SchedulerSettings` 打开自动刷新，任务 ID 改为任务目录下拉，选项支持任务 schema 表单（保留 JSON 模式）与默认选项填充。
  - 验证：`zig build -Doptimize=ReleaseFast` 通过；临时目录启动 `automation-server` 校验 `/api/tasks` 返回 31 项（26 flow + 5 native）、flow options help 缺失 0、无非法 group；`ui` 下 `nsh check`、`nsh build App.tsx`、`nsh test`（6/6）通过。模板采集/实机校准仍按下方 P2 项待维护后执行。

## 3. P2：待实机验证 / 校准

- [x] **2026-12-20 维护后实机验证记录（MCP，mumu:0，ReleaseFast；未触碰 ui/）**
  - 已跑通 / 修复后通过（run 号见 `debug/mcp/runs/`）：
    - ✅ `flow:mission_claim` `read_only=true`：修复 `_shared/mission_claim.ts` 每日页签切换竞态（仅命中 off 态模板时重试、轮询 on 态模板 ≤1.8s、最多 3 次）后，读取每日 2 + 每周 8 条，无切换告警（run 14）。
    - ✅ `flow:map_nav`（冬木 1-0-0，`expected_max_ap=3`）：部入口 → 地点 → 自由关卡列表默认选最上方完整可见关卡 `@y=220`（不滑动）→ 抵达助战页（run 21）；未消耗 AP。另本次重跑还验证：从章节地图返回可经 `popup/manage_room_text` 回到终端（`returnToMain` 需开启 `includeManageRoom`）。
    - ✅ `flow:farm`（TS 外层）：冬木 3 AP 关实机 2 场，均 2 回合胜利（run 25）；起手与战后回列表均选最上方完整可见关卡（`@y=220` / `@y=214`）不滑动。修复 `_shared/quest_prep.ts` 的 `ctx.swipe` 未归一化、开战按钮 `START_RECT` 宽度不足（`battlebegin` 模板 196×74 超出原 260 宽 ROI）以及编队确认页被 `support/header_select` 误判为助战页（实机负样本 0.071~0.074 < 0.08，加入 `onFormationConfirmPage` 排除）的问题；同步修复 `_shared/formation.ts` 未归一化滑动。消耗 2×3 AP。
    - ✅ native `farm`：实机 1 场，2 回合胜利（run 26）；起手识别最上方完整可见关卡 `y=214` 不滑动，消耗 3 AP。
    - ✅ `flow:grand_duel` `probe_only=true`：命中首选 100★★★ 钻研战；AP 不足时识别「当前AP不足，无法开始该关卡」确认框并点「取消」，不点回复AP/不吃苹果，自动退回主界面（run 28）。修复 `_shared/grand_duel.ts` 未处理该 AP 不足确认弹窗（此前 run 15 会残留弹窗；OCR 须用 `ocrLines` 汇总跨行文案）。完整 40 AP 战斗未跑。
    - ✅ `flow:login`：已登录主界面判定通过（run 29；MuMu 下 `fgo.launch-app` 返回 NotImplemented，按已打开游戏继续）。
    - ✅ `flow:mail` `dry_run=true`：自动进入礼物盒并完成 1 批扫描，未勾选/未领取（run 36）；提示图标密排缩放按钮未确认（待校准）。
    - ✅ `flow:servant_enhance` `stop_after=enter`：从主界面自动导航到合成页「从者强化」入口并停止（run 39；未选人、未消耗素材/QP）。
    - ✅ `flow:servant_skill` `kind=skill` `check_only=true`（久远寺有珠 505500）：自动定位/选中并通过数值核验，只读读取技能 1/2/3 均 Lv.1，未升级（run 41）。注：对已满技能从者（摩根 704000，10/10/10）卡片不可选，流程会反复定位至 80 轮后失败（run 40），建议后续识别不可选卡并快速收敛。
    - ⚠ `flow:servant_skill` `kind=append` `check_only=true`：导航实际进入「追加技能强化」页，但 `enhance/append_interface` 标题模板实机得分 0.148 > 0.02，无法识别界面，25s 后失败并停在页面（run 43/44）；未选人/未强化/未消耗，需重采或校准追加技能标题模板。
    - ✅ `flow:daily_summon` 安全门控：`paid_story` 未开启、`fp_paid` 未确认、`talisman` 未确认均 `skipped` 0 抽；`free` 两开关关闭 `skipped`（run 30–33）。实际免费抽卡未执行（背包接近满，避免变更库存）。
    - ✅ `flow:lottery` `single_pool` 非奖池页 fail-closed（run 34）；`flow:story_push` 非剧情/自由关列表页 fail-closed（run 35）；`flow:ordeal_call` 未解析 spotId（run 17）与 `spot_id=1` 未登记覆写（run 42）均 fail-closed；`flow:formation_import` / `flow:bond_fill` 非对应编队页 fail-closed 拒绝执行（run 37/38）。
    - ✅ 骨架 dry_run / 模板预检：`prism_shop`（run 1）、`free_clear` dry_run（run 2）及非 dry_run 模板预检失败（run 18）、`craft_essence`（run 3）、`bag_tidy` dry_run 规划（run 4）、`event_quest` dummy 目标预检失败（run 16）、`bond_cycle` 模板预检失败（run 7）、`weekly_missions` dry_run（run 9）、`bronze_tree` dry_run 安全取消（run 10）、`daily_routine` dry_run（run 12）、`spike_demo`（run 45）。
    - ⚠ `flow:bag_scan`（`include_detail=false, scan_items=false, resume=false`，run 13）：所持栏位直读精确（351/228/263/157，和=999）；灵基一览顶部从者 999/1000、礼装 916/1000；所持从者实扫 25 页/132 种/342 副本 vs 351（差 9，`scan_complete.held_servants=false`）；所持真礼装 27 页/122 种/280 副本，经验值礼装 3 页命中 0；保管室顶部 1100/1100、132/1100，真从者 3 种/8 副本，芙芙 42（`exact=false`，6 页），种火按互补减法 1050，真礼装 0/经验卡 132；`强化选择页退出失败`；道具段未标定。需继续排查所持从者少 9 与芙芙/种火精确计数，并问题修复后复跑 `include_detail=true` 单格 verify 路径。
  - 资源与现场：本次实机消耗 `flow:farm` 2 场 6 AP + native `farm` 1 场 3 AP = 9 AP；无有偿石/苹果/素材消耗。收尾停在终端主界面，AP 28/140，御主等级 142。
  - 代码修复补充：`bond_fill/flow.ts`、`servant_skill/flow.ts`、`story_push/flow.ts` 的未归一化 `ctx.swipe` 一并修正（`bun dev/build_flows.ts` 通过，MCP `reload_flows` generation 7）。
- [ ] **2026-12-20 新增自动化骨架（TS，已打包，待维护后截图/实机校准）**
  - [x] `flow:craft_essence`（搓丸子/概念礼装强化，P0，2026-12-22 完成）：`_shared/craft_essence.ts`（纯策略/低星目录/level 与数值解析/ROI·模板名·SQDIFF 阈值/7×4 网格几何）、`_shared/craft_essence_runner.ts`（页面适配状态机：主界面→强化→合成→概念礼装强化导航、列表/素材筛选、7×4 网格长按详情核验锁/标记/名称/等级、推荐自动填充逐项复核、确认框费用 OCR、已强化素材灵基确认滑块、锁定保护、经验包制作与转移、批数/QP 预算、安全回主界面）与 `_shared/equip_capacity.ts`（礼装 `used/cap` 只读探针与满包弹窗）全部落地；`craft_essence/` 51 张模板完成正/负样本对拍与来源登记（MaaFgo AGPL 复制/派生 32 张、davinci MIT 4 张、其余 15 张 MuMu 国服自采 CN mask），详见 `games/fgo/templates/README.md` 与 `THIRD_PARTY_NOTICES.md`。实机验证：`fast` 1 批（3,552 QP，剩余经验 111,400→85,400，锁定丸子 `断绝`）；`qp_efficient` 同名突破 Lv.4/20（60 QP）+推荐自动强化 Lv.11/20（798 QP）+转移给锁定 `断绝` 47/50（1,776 QP，剩余经验 61,400→50,330）；多批 3 批 2,364 QP 按 `batch_limit` 正常停机；日常 `daily_routine` 步骤 3 守卫/空闲探针不触发与触发路径/`daily_summon` 满包结构化返回已接入并验证，`enable_craft_essence` 默认改为 `true`。修复实机发现的问题：同名经验包被 `sameIdentity` 误排除（改为仅排除同一卡）、造底卡误排除同名突破素材、确认框因素材数量布局上移导致旧 ROI 误读「持有量子」（改用 `ocrLines` 按「所需」标签关联数值行）、OCR 把千分位逗号读成句点 `1.776`（`extractLastNumber` 兼容）、`confirm_title` 亮背景假阳性（改为标题+取消/决定按钮组合判定）、补采已强化素材灵基确认滑块/决定/取消 CN mask。未实机覆盖：`buildNewBase`（需 5 张同名原始 1★ 且无未完成锁定丸子）。
  - [ ] `flow:ordeal_call`（白纸化地球日常 + 风暴罐预算，P1）：`_shared/storm_pod.ts` 纯预算已实现，`flow` 战斗循环已接 `_shared/quest_prep.ts` → Zig `fgo.battle-once` → `_shared/settle.ts`；待维护后实拍 `ordeal_call/`、`storm_pod/` 模板，登记 `ORDEAL_SPOT_OVERRIDES`（白纸化地球地标落点），替换 `ordeal_call/flow.ts` 中 `probePod` 探针适配器，并验证 dry_run → 单场 → 连续场次/防溢出。
  - [ ] `flow:event_quest`（通用活动骨架，P1）：选项/预检/战斗循环骨架与 `runEventQuestBattleLoop`（quest_prep + `fgo.battle-once` + settle + 可选满羁绊守卫）已就绪；`event_preset` 支持 generic/hell_trial/raid，新增 `claim_reward_board` 钩子与可选活动白名单商店（`claim_event_shop` 默认关闭、`shop_dry_run=true`，复用 `shop_plan.ts`，不盲换活动货币）；待按当期活动采集 `event_quest/` 模板（活动入口横幅、活动页锚点、活动任务入口/领取按钮、锁定关卡标识），补齐选关/领任务/点数阶梯领取适配器；活动商店适配器`runEventShop` 需按当期商品登记后接入。`hell_trial` / `raid` 为预设位。
  - [ ] `flow:farm` 新增 `teapot` / `bond_stop` / `record_stats` / `drop_stop_rules` 选项（默认 `skip` / `off` / `false` / 空，不影响现有路径）：待采集 `teapot/`（外层自动道具栏 ON/OFF、无道具栏、弹窗标题、茶壶行开关 ON/OFF、弹窗关闭）、`bond_stop/`（普通羁绊页标题、升级说明横幅、单栏 MAX 徽标）与 `drop_tracker/grid_anchor` 模板，校准 ROI/阈值（掉落网格 OCR ROI 初值占位）；`bond_stop=slots` 的编队槽位采集与结算栏位几何待实机动工/校准；掉落计数停按本次任务累计，达阈值保留战利品页现场，累计统计写 `settlement_stats.json`。另：`storm_pod` 的 HUD 模板/ROI 与 `grand_duel` 的预算收敛留待实机确认。
  - [ ] `flow:prism_shop`（魔力棱镜商店白名单，P1）：`_shared/shop_plan.ts`（白名单购买规划 + 自然月账本 `prism_shop_ledger.json` + 月限/预算/保留余额）与 `_shared/prism_shop.ts` 已完成，默认 `dry_run=true`；待采集 `prism_shop/` 9 张模板（入口、页标题、商品卡片/售罄角标、数量确认弹窗、确认/取消、成功关闭、余额标签），校准余额/库存/价格读区后实现 `readPrismShopQuote` 与购买执行/成功复核；未校准前非 dry_run 预检 fail-closed。
  - [ ] 种火补给闭环（`flow:servant_enhance` 的 `refill_ember=farm/fp`、`refill_fou=fp`，P1）：`_shared/ember_refill_plan.ts`（AP 解析与补货规划）与 `_shared/ember_farm.ts`（迦勒底之门 → 种火本/友情池骨架）已接入；待采集 `chaldea_gate/` 与 `ember_loop/`（ember_category、difficulty_row、start_btn 等）模板，实现 AP 读取/难度选择/导航/结算返回强化页与友情池补给适配（`confirm_paid_fp=true` 才允许付费友情点）；缺模板或 AP 不明 fail-closed。
  - [ ] `flow:free_clear`（0 AP 自由本多章连清，P1）：`_shared/free_clear_plan.ts` 已实现离线 22 章/261 关队列（`data/mission_data.ts` 的 `FREE_QUESTS`）、章节筛选、首通台账 `first_clear_ledger.json` 幂等去重、0 AP 硬门控（AP 必须为 0）与连续非 0 熔断；`_shared/free_clear.ts` 已接 `map_nav` → `quest_prep`（严禁苹果）→ `settle` 循环并支持 `dry_run` 离线校验；待采集 `free_clear/`（关卡详情锚点、0 AP 标识、已通关标识、领取按钮）模板并实现 AP 读取/0 AP 标识复核/首通奖励确认适配。
  - [ ] `flow:bond_cycle`（梦火续杯 / 羁绊轮换，P1）：`_shared/bond_cycle.ts` 已实现 `dreamfire` / `rotate` 选择、显式从者白名单、每从者梦火上限、梦火库存保留、羁绊礼装未领停止、轮换候选顺序与账本 `bond_cycle_ledger.json`；复用 `bond_stop` 的 `onTargetMax`（每场只回调一次，结算后执行动作）；待采集 `bond_cycle/`（羁绊上限解放/梦火使用/确认/上限提升复核、编队编辑/选人/确认）与 `bond_stop/` 模板并实现从者 ID 解析、库存读取、梦火使用与轮换适配；任何资格不明 fail-closed。
  - [ ] 引擎级定时排程（已实现，待 UI/实机冒烟）：`framework/engine/scheduler.zig`（`<安装目录>\scheduler.json` 持久化，interval/daily(HH:MM) 触发，1 秒 tick，1MB 栈工作线程，仅任务空闲且设备就绪时启动）；REST `GET /api/scheduler`、`POST /api/scheduler/{job,delete,enable,run}`，MCP `scheduler_list/upsert/delete/set_enabled/run_now`，设置页 `SchedulerSettings`；仅 `automation-server` 调 `Engine.startScheduler()`，MCP 调试实例不启线程避免抢设备。待实机验证每日时刻/跨时区、设备未连接时保持排队、任务运行中跳过、重启后从 `scheduler.json` 恢复、删除/停用/立即运行与 UI 联调。
  - [x] 离线验证记录（2026-12-20）：`bun dev/build_flows.ts` 已生成 26 个 flow.js（含 `prism_shop` / `free_clear` / `bond_cycle`）；`bun x tsc --noEmit -p games/fgo/flows/tsconfig.json` 对新增/修改模块无新增错误（仓库既有 `collection_count.ts`/`lottery.ts`/`stock_sidebar.ts`/`bag_scan`/`servant_enhance` touchUp/touchDown/touchMove 类型错误待另行修复）；纯规划/账本/停规则函数与 `bond_stop` 单次回调、`drop_tracker` 守卫已跑临时桩检查；`dev/devbuild.ps1 -Target server` / `-Target mcp` ReleaseFast 均编译通过；临时目录启动 server 验证 `/api/scheduler` 列表/新增/停用/立即运行/删除/非法 times 拒绝与 `scheduler.json` 持久化通过；`nsh check` / `nsh build App.tsx` / `nsh test`（5/5）通过。
- [ ] **强化类三任务完整校准**（`enhance` / `skill-up` / `append-skill`）
  - [ ] `enhance`：密排网格几何、EXP 加成字样、手动选材格位/名字 OCR、link 模式星级/职介筛选点击、礼物盒补领后回强化页导航。
  - [ ] `skill-up`：补充素材后验证 9→10 满级收口。
  - [ ] `append-skill`：5 槽等级读取、解放分支与硬币不足停机实机验证。
- [ ] **日常与收纳任务校准**
  - [ ] `mail`（整理礼物盒）：密排后 OCR 列位、阈值与翻页落点。
  - [ ] `flow:lottery`（活动单箱/无限池，**不含搓丸子**）：进池识别、亮字门控、横幅阈值、重置确认与满盒停机。
  - [ ] `bond-fill`（自动补齐礼装）：空槽判定、COST OCR、头像/礼装阈值与提交落点。
  - [ ] `formation-import`（读取游戏编队）：10 栏全量只读导入实机验证。
  - [ ] `daily-story`（每日 1 石）：显式有偿石门控与实抽流程（默认关闭）。
- [ ] **主线 / Free / 地图导航**
  - [ ] `story-push` / `free-quest`：补充缺失的 `story/{skip_yes,reward_continue}` 实拍模板（败北/AP恢复/跳过/开始/通关标题已改用 `defeated`、`battlecontinue`、`apempty`、`battle/跳过文字`、`battle/开始`、`settle/{quest_done_title,reward_got_title}` 小 ROI 模板），校准列表与战斗/确认 ROI/阈值并验证 Free 本与主线差异。
  - [ ] `map-nav`：校准 atlas 匹配阈值（0.5）、章节入口阈值（0.05）、列表搜索预算，以及 Mictlan / Ordael 固定点序列。
  - [~] 自由关卡列表「默认选可视最上方完整可见行、不滑动列表」（`_shared/quest_list_select.ts` + `core/quest_list.zig`，已接入 `flow:farm` / native `farm` / `map_nav`）：已用实拍帧 `nf-node-selected.jpg` / `after-quicklink.jpg` 校验模板几何与纯排序/裁剪过滤/两帧稳定逻辑；实机 `flow:map_nav`（冬木 1-0-0）确认默认选中 @y=220 不滑动（run 21）；实机 `flow:farm` 2 场确认起手 @y=220 与战后回列表 @y=214 连刷（run 25），native `farm` 1 场确认起手 y=214（run 26）。滚动到中/底部后的选择行为待复验。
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
