# 自动化战斗架构与策略逻辑说明

> **2026-12-15 战斗策略 v3 更新**：新增 `games/fgo/core/battle_planner.zig`（真实宝具倍率估算/NP 回收/目标列/战续判定纯函数）、`games/fgo/core/battle_belief.zig`（施放与增伤持续回合/决策 trace）、`games/fgo/core/battlemeta.zig` + `games/fgo/tables/battlemeta.tsv`/`games/fgo/tables/mysticcode.tsv`（结构化技能/宝具/御主礼装元数据）、`games/fgo/core/mystic_code.zig`（编队页御主礼装自动识别、御主技能 CD/展开态、选项菜单探测）；`Turn` 已接入敌方目标/选项菜单安全处理、御主技能自动决策、自动 Order Change、Break 安全宝具裁剪与攻略状态日志；攻略库扩至 137 条（覆盖进阶关卡第 1～18 弹与主线 2.6/2.7 关键战，含 `avoid_buff_skills`/`status`/`source`/`notes`）。完整方案与边界见 `docs/battle-strategy-v3-plan.md`、`docs/quest-strategy-coverage.md` 与 `PLAN.md`。

> 本文档记录 `fgo-next` 当前自动化战斗系统的完整链路、识别口径、团队决策与选卡打分规则，方便后续排查阈值、扩展预设或继续优化。所有文件路径与常量均对应当前代码实现（2026-12-13）。

---

## 1. 整体分层与模块地图

战斗控制自上而下分为四层，调度任务复用了同一套 `Battle` 状态环：

| 层级 | 文件 | 职责 |
|---|---|---|
| 任务入口 | [task_farm.zig](file:///d:/Coding/fgo-next/games/fgo/core/task_farm.zig) / [task_interlude.zig](file:///d:/Coding/fgo-next/games/fgo/core/task_interlude.zig) | 解析 `strategy` / `battle_profile` / `preset` / `plan_file`，处理助战与编队开战，调用 `fightOnce()` 并负责战后结算推进（`settleBattle`） |
| 单场状态环 | [battle.zig](file:///d:/Coding/fgo-next/games/fgo/core/battle.zig) | 轮询画面分派 `isTurnBegin`、`isSpecialDropSuspended`（送 ESC）、`isSpecialDropRainbowBox`（彩箱记日志）、`isBattleFinished` / `isBattleResult`（胜利）、`isBattleDefeated`（败北）、`findScreenAdvanceHint`（仅 `.fast` 结算推进提示） |
| 回合策略层 | [turn.zig](file:///d:/Coding/fgo-next/games/fgo/core/turn.zig) | 实现三种策略执行器：`Turn`（Smart AI，`"auto"`/`"smart"`）、`ClassicTurn`（序列配置，`"classic"`/`"cards"`）、`PlanTurn`（`.plan` / `presets.json`），及共用加速点击辅助函数 |
| 选卡/点位/感知/表 | [card.zig](file:///d:/Coding/fgo-next/games/fgo/core/card.zig) / [keys.zig](file:///d:/Coding/fgo-next/games/fgo/core/keys.zig) / [detect.zig](file:///d:/Coding/fgo-next/games/fgo/core/detect.zig) / [tables.zig](file:///d:/Coding/fgo-next/games/fgo/core/tables.zig) | 提供 `BattleProfile` 枚举、基础选卡评分 `comboScore`、1280×720 布局矩形、OpenCV/ONNX-OCR 感知接口、内嵌静态表解析（`servantdata.tsv`、`skillmeta.tsv`） |

> **点击纪律（[keys.zig](file:///d:/Coding/fgo-next/games/fgo/core/keys.zig)）**：严禁脱离画面状态盲点。所有按钮/目标点击必须先由 `Detect` 确认界面状态，优先取模板匹配命中中心或 OCR 矩形中心；固定按钮（如技能位、指令卡、攻击、右上角加速）仅在对应画面已确认在场时按布局矩形中心点击。

---

## 2. 战斗模式与风控档位（`BattleProfile`）

### 2.1 三种 `Strategy`

1. **`smart`（对应配置 `"auto"` / `"smart"`，默认）**：由 `Turn` 驱动。结合从者属性/技能标签、职阶克制、敌我 HP/NP 与波次，动态决定主 C、技能释放顺序/目标、宝具门控与选卡切换。
2. **`classic`（`"classic"` / `"cards"`）**：由 `ClassicTurn` 驱动。按固定 `skill_info` / `hougu_info` / `master_skill` 表（`stage/turn/target/prio`）依次放技，选卡复用 `card.chooseCards` 或宝具优先级排列。
3. **`plan`**：由 `PlanTurn` 驱动。优先读取 `-plan` 文件，否则按 [presets.json](file:///d:/Coding/fgo-next/games/fgo/tables/presets.json) 内置 4 套机制模板（`safe` / `burst` / `np-loop` / `charge`）；若当前回合无显式配置或 `cards` 为空，回落至 `scoreAndTapCards`。

### 2.2 `fast`（默认速刷）vs `safe`（稳健高难）对照

| 维度 | `fast`（极限省时 3T / 速刷） | `safe`（稳健高难防翻车） |
|---|---|---|
| `Battle` 轮询间隔 | `90ms` | `160ms` |
| Turn 1 职阶入场等待 | `320ms` | `500ms` |
| Turn > 1 回合过渡等待 | `90ms` | `150ms` |
| 技能施放 / 确认 / 选人延时 | 点击技能 `140ms` / 弹窗确认 `120ms` / 选人 `80ms` | 点击技能 `280ms` / 弹窗确认 `200ms` / 选人 `150ms` |
| 右上角技能动画加速点击间隔 | 连点两下 [backRect()](file:///d:/Coding/fgo-next/games/fgo/core/keys.zig#L32-L35) `(1253, 46)`，间隔 `35ms` | 间隔 `60ms` |
| `waitTurnBeginFast` | 首等 `120ms`，每 `70ms` 轮询（同时检查技能二次确认窗，每 3 tick 补点右上角），恢复后稳定 `30ms` | 首等 `220ms`，每 `110ms` 轮询，恢复后稳定 `100ms` |
| `waitCommandCards` | 点 Attack 后先等 `550ms`，每 `70ms` 检卡面可视，稳定 `30ms` | 先等 `950ms`，每 `110ms` 检卡面，稳定 `100ms` |
| `tapSelectedOnly` | 仅点已选 1~3 张卡（卡间 `110ms`，尾等 `40ms`，**取消尾部死睡**） | 卡间 `180ms`，尾等 `90ms` |
| 治疗与生存技能门控 | 纯治疗仅当有队友 HP `< 2800`；纯生存/控场仅当敌方满充能且（终波 Boss ≥ `60000` 或队友极残 `< 3000`） | 治疗阈值 `< 6600`；生存 `< 4200` 或敌满充能即开；控场见满充能或大 Boss ≥ `80000` 即开 |
| 低压波次技能保留（`enemy_easy`） | 非终波且总 HP ≤ `28000` 且最高 ≤ `18000` 视为简单波：跳过无关 1T Buff / 产星 / 纯群充；`waves_left >= 2` 时省 3T 动画 | 仅在总 HP ≤ `18000` 且最高 ≤ `12000` 时判定为简单波，其他照常开 3T Buff |
| 终波残血直砍（`final_sweep_easy` / `final_easy_kill`） | 终波可读血量下，总 HP ≤ `15000` & 最高 ≤ `10000` 停放增伤/充能技能；单怪 ≤ `12000` 或 ≤ 2 怪合计 ≤ `15000` **不开任何宝具**直接平砍收尾 | 仅极低残血（单怪 ≤ `5000` 或合计 ≤ `6000`）时停技能/宝具，其余终波照常交爆发防留丝血 |
| 辅助宝具 (`np_type=2`) | 仅终波 Boss ≥ `45000`（或非终波超大怪 ≥ `85000`）时使用，平时跳过省动画 | 终波 ≥ `22000`、不可读血、多怪 ≥ `50000` 或单怪 ≥ `55000` 均允许使用 |
| 多敌切目标（`multi_kill`）阈值 | 光炮后仍剩 ≥ 2 敌且最低存活 HP `< 24000` 时锁最低血怪并鼓励跨从者选卡 | 最低存活 HP `< 18000` 时启用切目标，避免伤害估算不足漏刀 |
| 结算画面推进提示 | `findScreenAdvanceHint()` 匹配 `settle/tap_hint`（≤ `0.08`）即点 | 关闭额外提示点击，等待标准结算模板 |

---

## 3. 战斗感知管线（`Detect`）与实机标定

全部基于 `1280×720` 标准化坐标系，`TM_SQDIFF_NORMED` 语义为**分数越低越像**。

### 3.1 关键检测与阈值

- **回合开始与战斗结束（[battle.zig](file:///d:/Coding/fgo-next/games/fgo/core/battle.zig) / [detect.zig](file:///d:/Coding/fgo-next/games/fgo/core/detect.zig)）**：
  - `isTurnBegin()`：`attack` 模板在 `(1155, 635, 1210, 682)` 阈值 `< 0.05`（实机典型 `~0.004`）。
  - `isBattleFinished()`：`dropitem` 在 `(110, 30, 264, 76)` 阈值 `< 0.05`。
  - `isBattleResult()`：OCR 读取 `(520, 30, 770, 90)` 判含 `"战斗结果"`。**在 `Battle.run()` 中通过 `poll_ticks % 12 == 0` 节流至每 ~1.1s 执行一次**，避免战斗动画期间频繁触发 ONNX OCR 拖慢吞吐或拉高 CPU。
  - `findScreenAdvanceHint()`：仅检测底部 `(350, 580, 930, 700)` 的 `settle/tap_hint`（`< 0.08`）；已移除原 `battle/跳过文字`，防止二值文字图在暗金色战斗 HUD 右上角误匹配点击。
- **战斗倍速与技能弹窗**：
  - `findBattleSpeed1x()`：在选卡界面右上角 `(1080, 18, 1185, 92)`，先排斥 `battle/speed_2`（`< 0.14`），再查 `battle/speed_1`（`< 0.14`）；命中则单局只切一次 `1x -> 2x`。
  - `checkSkillConfirmDialog()`：匹配 `battle/dialog_skill_use`（`(515, 138, 740, 222)`, `< 0.14`），按确认键区域 `(724, 407, 774, 439)` 均值亮度区分：
    - `> 180.0` → `.confirm`，点击 `dlg + (205, 238)` 决定；
    - 否则 → `.already_used`，优先匹配 `close` 或回落 `dlg + (468, -3)` 关闭并标记 `countdown_s = 1`。
- **我方从者感知**：
  - 职阶：`getFieldServantClassRank(pos)` 使用 `class125/` 51 个模板（阈值 `< 0.18`，含 `10-3` / `13-3` / `14-3`，实机如 `14-3`、`6-0`、`8-0`、`7-3` 得分 `0.02~0.088`，可有效排斥空敌位 `0.24+` 噪声）。
  - 身份：`getFieldServantId(pos)` 按职阶过滤候选后匹配 `servant/<id>/portrait.png`（63px 分片，阈值 `< 0.35`，实机 `#444 / #314 / #357` 得分 `0.03~0.047`）；若未入库（`id == 0`）仍保留 `servant_class[pos]` 供克制与 `slotActive` 判定。
  - 技能冷却：`isSkillReady(pos, skill)` 检测 `(35+318p+88s, 598, +20, +20)` 是否含 `still`（`< 0.20`；实机冷却中 `"剩余"` 得分 `0.058~0.107`，可用技能 `0.48~0.61`）。
  - 阵亡替补监视：`setupServantDead` 对头像 `(130+318p, 426)` 采样 `14×14` RGB 降采样网格并记录 `isServantFriend(pos)`；次回合触发 `isServantDead`（`portraitSqdiffNormed > 0.035` 或助战标变化）时，在 `Turn.runTurn` 中额外间隔 `140ms` 双帧复核，过滤回合切入瞬态粒子/闪烁误判。
- **敌方阵型、职阶与血量**：
  - `setupEnemyGrid()`：先用 `class75/` 扫顶排 `(110+200i, 1, +63, +48)`，任一命中即为 6 敌两行（`grid=2`），否则 3 敌横排（`grid=0`）。
  - **`getEnemyClass(pos)`**：`grid=2` 用 `class75/`；`grid=0` 使用 **`class95/`**（`class/*.png` 的 `0.95` 双三次缩放，区域 `(5+250p, 2, +92, +76)`）。实机对比：误用 75% 缩放得 `0.32~0.50` 全漏判，原图 100% 得 `0.20~0.30`，改用 `class95/` 后稳定 `0.018~0.023`。
  - `getEnemyHpAll()` / `getEnemyNp(pos)` / `classAdvantage(atk_cls, def_cls)`：仅在 `stage_turn == 1` 缓存敌方职阶 `enemy_class`，每回合 OCR 读取 6 槽位血量，`enemy_np_full` 仅在待审技能含生存/控场时按需扫描。
- **指令卡与宝具**：
  - `areCommandCardsVisible()`：点 Attack 后的动态判稳，第 1/3/5 张卡中至少 2 张识别出 `arts`/`quick`/`buster`（`< 0.20`）即结束等待。
  - `getCardColor()` / `getCardResist()` / `getCardCriticalRate()` / `isCardSealed()` / `isHouguReady()`。
  - `getCardServantSlot(hint)`：先在已识别三位从者的 `card.png`（47px 分片，`< 0.30`）中归属；无法识别（`<0.30` 不命中）的卡位自动切换 `getCardGroup()`（卡面头像条纹互匹配聚类 `< 0.025`）并加偏移 `+3`，杜绝未知卡统一归零造成虚假 Brave Chain。

---

## 4. `Turn`（Smart AI v2）核心决策流程

单回合 `Turn.runTurn()` 执行链路如下：

```
refreshOrLog -> [Turn1 等320/500ms | Turn>1 等90/150ms] -> getStage/stage_turn
 -> [Turn1 建阵亡基线+读总波数+识别3从者 | Turn>1 双帧确认阵亡替换]
 -> [Wave首回合 setupEnemyGrid + 缓存 enemy_class] -> getEnemyHpAll
 -> captureTurnState (最多3次NP OCR) -> updateTeamPlan (算主C)
 -> dispatchSkill (按优先级动态挑技 -> 施放 -> 刷新状态)
 -> tapAttack -> waitCommandCards -> selectCard (选目标+宝具门控+60排列打分+只点3张)
```

### 4.1 动态主 C 评选（`updateTeamPlan`）

参考 `ok-ww` 的角色主从协同思路，每回合（及每次放技导致 NP 变化后）为每位存活前排从者评分并选出 `main_carry`：

$$\text{carry\_score}_i = \frac{\max(1000, \text{ATK}_i)}{10000} \times \text{adv}_i \times \text{role\_fit}_i + \text{np\_ready}_i + \frac{\text{np\_score}_i}{40}$$

- $\text{adv}_i$：使用 `Detect.classAdvantage(servant_class[i], enemy_class[e])` 计算；单体宝具取最高血量敌方克制，光炮取所有存活敌方平均克制。
- $\text{role\_fit}_i$：
  - `np_type == 2`（辅助宝具）：`0.35`（强约束不抢输出 Buff/单体充能）；
  - `np_type == 0`（单体宝具）：单敌或终波大怪（≥ 55k）取 `1.35`，否则 `0.95`；
  - `np_type == 1`（光炮宝具）：多敌（≥ 2）取 `1.35`，否则 `1.05`。
- $\text{np\_ready}_i$：NP ≥ 100 加 `0.65`，≥ 50 加 `0.25`。

### 4.2 双源技能元数据与宝具分类口径

- **元数据表（[tables.zig](file:///d:/Coding/fgo-next/games/fgo/core/tables.zig) / [skillmeta.tsv](file:///d:/Coding/fgo-next/games/fgo/tables/skillmeta.tsv)）**：由 [gen_skillmeta.ps1](file:///d:/Coding/fgo-next/games/fgo/tools/gen_skillmeta.ps1) 从 MaaFgo `catalog.json` 提取 `477` 行全从者技能数据（覆及图鉴 `#1..#487`），字段包含：`atk`、`np_type`、`np_color`（0=Arts, 1=Quick, 2=Buster）、`np_score` 及三技能各自的 `(cd, target_kind, tags_bitmask, charge_np)`。
- **`np_type` 语义**：与 `servantdata.tsv` 统一为 **`0 = 单体(ST)`、`1 = 光炮(AoE)`、`2 = 辅助(Support)`**（已修正旧版把 `0`/`2` 写反的 Bug）。
- **`SkillTag` 位掩码**：
  - `atk_up (1)`、`card_up (2)`、`np_dmg (4)`、`crit_up (8)` → 合称 `offense = 0x0F`
  - `np_charge (16)`、`np_gain (32)`、`star (64)`、`survive (128)`、`heal (256)`、`control (512)`、`team_ally (1024)`、`short_1t (2048)`。
- **`target_kind`**：`0 = 无目标（自身/全体）`、`1 = 单体友方`、`2 = 单体敌方`、`3 = 多选分支（如变化宝具色，选人时传入 m.np_color 自动匹配蓝/绿/红分支）`。

### 4.3 技能释放优先级与防重机制（`dispatchSkill` / `decideSkillCastSmart`）

每轮循环遍历全部可用且 `countdown_s[pos][skill] == 0` 的技能，选 **`prio` 数值最小者**优先施放：

1. **`prio 10 / 12 / 14` — NP 充能（最先抬 NP，确保后续 Buff 与主 C 判断掌握最新 NP 状态）**：
   - **单体充能 (`target_kind == 1`)** 调用 `pickAllyForBattery`：优先把充能喂给能靠本技能跨过 `100%` 的输出位（`+60`）、当前 `main_carry`（`+45`）和当波适配宝具位（`+25`），强力避开已满 100% 单位（非终波 Boss 带攻防复合技直接跳过）与辅助位（`.fast` 下扣 `-120`）；若 `.fast` 简单波已有现成输出宝具就绪则保留充能。
   - **群体充能 (`team_ally`)**：存在输出位未满 100% NP，或带攻击增益且非无意义简单波时开启；`final_sweep_easy` 下跳过。
   - **自充**：未满 100% 且符合波次/非浪费原则时开启；若含 `short_1t` 且非主 C 在低血小怪波则留技。
2. **`prio 20 / 22` — 持续性增伤 Buff（`!short_1t`）**：单体增伤指定 `main_carry`（`.fast` 避免给纯辅助）；`.fast` 下极简单首波且后续还有 ≥ 2 波时（`waves_left >= 2`）暂留 3T Buff 兼顾后两波节奏。
3. **`prio 30 / 32` — 1T 爆发 Buff（`short_1t`）**：`.fast` 非终波仅在高血波（单怪 ≥ `32000` / 合计 ≥ `45000`）或目标手握 ≥100% NP 面对 ≥ `26000` 血怪时开启，其余场景留到终波。
4. **`prio 36 / 38` — NP 回收率 / 产星辅助**：仅非简单波、NP 未满或 Boss 波启用，不在白给波白放动画。
5. **`prio 45` — `skillmeta` 空标签或未收录新从者兜底**：优先走 `decideSkillCastLegacy`（读取 `servantdata.tsv`），仍无数据则只在终波或 ≥ `40000` 血量波保守指向 `main_carry` 并依确认窗/X 标兜底。
6. **`prio 50 / 52 / 55` — 纯控场 / 纯生存 / 纯治疗**：仅在敌满充能或危急血线（见 2.2 表）触发；此外 `hp` 与 `enemy_np_full` 均采用**按需惰性扫描**，常规 3T 速刷波 0 次额外 OCR。
7. **防同一回合双击**：`castServantSkillFast` 在通过二次确认、`isSkillNone`（设 `999`）、`isSkillCastFailed` 校验并完成施放后，立刻置 **`countdown_s[pos][skill] = 1`**（次回合开局自动减 1 复原），即使高帧率下 Attack 淡出慢也绝不在同回合重复点击同一技能。

### 4.4 目标锁定、宝具裁剪与选卡评分（`selectCard` / `evaluate`）

1. **首回合切 2 倍速**：第一次进选卡页检查 `findBattleSpeed1x()`，确认为 `1x` 时自动点切至 `2x`（本场只查一次）。
2. **宝具筛选与波次防溢杀**：
   - 将就绪且可用宝具分成 `support` (`2`)、`area` (`1`)、`targeted` (`0`) 三类；若未知从者 (`id == 0`) 满 NP，按保守光炮纳入。
   - 多个光炮按预估伤害 `estAoeNpDmg = base * avg_adv * atk_f`（常规估算基数 `22000`，终波/.safe 保守基数 `16000`）**降序排列**，模拟逐发扣减 `sim_hp`，一发即可清场（剩余最大 HP ≤ `4000` fast / `2500`）时截断后续光炮，省去多余宝具动画。
   - 单体宝具同理按 `estSingleNpDmg`（`46000` / 保守 `34000`）模拟当前 `sim_tgt` 血量，击破后切下一个最高血敌人；敌方清空或残血 ≤ `4000`（`.fast`）即截断多余单体宝具。
   - `final_easy_kill` 时（终波单怪 ≤ `12000` 或 ≤ 2 怪合计 ≤ `15000`），清空所有宝具队列只出 3 张平 A 卡快速结束战斗。
3. **目标选择逻辑**：
   - 若本回合排队了**单体宝具**：先锁定血量最高的存活敌人 (`highestAlive`)。
   - 若无单体宝具：在**扣除光炮模拟伤害后的残局 `sim_hp`** 中，若仍存活 `>= 2` 名敌人且最低血敌人 HP `< kill_thresh`（`.fast` `24000` / `.safe` `18000`），优先锁定 **`lowestAlive`** 并在 `evaluate` 中开启 **`multi_kill = true`**；否则锁定 **`highestAlive`** 集中火力。
   - 仅当目标变化、波次首回合、有单体宝具或原目标已归零时才点击敌方 HP 栏换锁，省去无效切换延时。
4. **选卡排列枚举（`5P(3 - hougu_len)`）与评分公式（`evaluate`）**：
   - 按 **`辅助宝具 → 光炮 → 单体宝具`**（最多 3 张）固定前置宝具槽位，随后穷举剩余手牌排列，选 `evaluate()` 最高者；并修复了原版首卡色误读 `color8[0]` 的 Bug，正确读取 **`color8[picks[0]]`**（三色 **Mighty Chain** `code == 3` 视为 `fb = 7` 同时触发红/蓝/绿首卡加成，并额外 `+2.2` 分）。
   - 单张手牌分：叠加首卡加成、位置权重 `[1.0, 1.2, 1.4]`、卡色权重 `[1.0, 0.8, 1.15]`、暴击期望（含 Quick 首卡 `+0.2`）、Buster Chain（`code == 2` 时 `+1.0`）、属性相性 `resist_weight` `[1.0, 1.7, 0.6]`、以及从者 ATK 权重 `0.85 + 0.15 * clamp(atk/10000, ..., 1.6)`；`multi_kill` 且 `.fast` 时首张红卡额外 `+0.45` 帮助一击线斩杀。
   - **跨从者切目标 vs 同组 Brave 连携**：
     - **`multi_kill == true`**：FGO 中同从者连续出牌在击杀后仍会鞭尸溢出，**只有切换不同从者的卡牌才会自动转向下一个存活敌人**。因此每次相邻卡切换从者（`group8[p] != prev`）加 **`+5.5`**，三张全同组倒扣 **`-4.5`**。
     - **`multi_kill == false`**：鼓励集火与额外攻击，非封印同组 Brave Chain 加 **`+2.4 * resist`**（同色同组 **`+3.8 * resist`**）。
   - **Chains 加成**：Arts Chain（`code == 0`）按所含未满 NP 输出/辅助从者数每名 `+2.1`（非终波还有待充能主/副 C 时提至 `+2.8`）；Quick Chain（`code == 1`）加 `+3.0`。
   - **只点最终选出的 3 张**（`tapSelectedOnly`），不再补点第 4/5 张废卡、也不在出卡后死等 `6~28s`。

---

## 5. 资源与表资产清单一览

- **从者数据表**：
  - [games/fgo/tables/servantdata.tsv](file:///d:/Coding/fgo-next/games/fgo/tables/servantdata.tsv)：`475` 行（已剔除 NPC 空占位并补至 `#487`）。
  - [games/fgo/tables/skillmeta.tsv](file:///d:/Coding/fgo-next/games/fgo/tables/skillmeta.tsv)：`477` 行（由 [games/fgo/tools/gen_skillmeta.ps1](file:///d:/Coding/fgo-next/games/fgo/tools/gen_skillmeta.ps1) 生成，内嵌编译进可执行文件）。
- **模板资产（出处与许可证详见 [games/fgo/templates/SOURCES.md](file:///d:/Coding/fgo-next/games/fgo/templates/SOURCES.md)）**：
  - `games/fgo/templates/class/`、`class75/`、`class95/`、`class125/`：各 `51` 个全职阶模板（含 `10-3 / 13-3 / 14-3`）。
  - `games/fgo/templates/battle/{speed_1,speed_2,dialog_skill_use}.png`：来自 MIT 项目 `fgo-davinci-workshop`，按 `2/3` 缩放对齐 `1280×720`。
  - `games/fgo/templates/servant/`：在回退目录 `games/fgo/templates/servant/`（425 名）基础上从 `FGO-py` 补齐 `#426+` 等 `40` 名从者（含 `#444` Ｕ－奥尔加玛丽等）`portrait.png` / `card.png`。

---

## 6. 已验证实机表现与后续优化方向

1. **已实机验证项（MuMu `mumu:0`, 2026-12-13）**：
   - `class125/14-3` (`0.0346`)、`6-0` (`0.0198`)、`8-0` (`0.0295`) 及 `#444 / #314 / #357` 头像匹配 (`0.030~0.047`) 全部命中；
   - `class95` 3 敌横排职阶匹配从原先 75% 误缩的 `0.32~0.50` 收敛至 `0.018~0.023`；
   - 终波残血 `1543 HP`（`final_sweep_easy` + `final_easy_kill`）实测跳过技能与宝具动画，只点 3 张卡直接收尾并在 `19.1s` 判胜、`44.7s` 结束结算。
2. **后续可继续增强点**：
   - **完整 Wave 1→3 3T 对拍校准**：对多波杂兵与绿卡/蓝卡连发回收做更多关卡实测，细调 `estAoeNpDmg` 与 `1T` Buff 留手血线阈值；
   - **换人礼装与多核接力**：当前 `Turn` 主要处理前排 3 人技能，后续可将御主技能（Order Change 换人、加攻、充能）纳入 `Turn` 自动编排；
   - **跨副本故事/战斗切换**：`farm` 任务假定关卡无预战剧情；含剧情的关卡（幕间/主线）应使用 `interlude` / `story-push`，或在需要时为 `farm` 增加可选的剧情跳过开关。
3. **编队感知智能助战选人（`support.zig` + `detect.zig`）**：
   - 未显式配置 `servant_id` / `template` 时，优先读取 `Engine` / `Context` 跨关共享的 `TeamProfile`（由「队伍确认」`readFormationSlots` 的 `class` 100% 图标与五卡色彩票配比，以及战斗首回合精确身份识别共同维护）；
   - 若首次运行尚未缓存编队且列表存在玩家助战，支持单次预览「队伍确认」读取主色与已上阵拐体系（`红/蓝/绿卡拐` 或无打手时选 `主攻手`）后再点「返回」精准切换助战职阶页签（`Assassin / EX / Caster / Berserker` 等），按目标体系权重 + 宝具等级 + 满破练度 + `10/10/10` 技能 + 敌职阶克制打分直选最优助战。
