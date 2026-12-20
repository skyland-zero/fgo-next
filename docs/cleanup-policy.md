# 仓库安全整理策略（`cleanup_policy.json`）

`flow:bag_tidy` 采用**严格白名单制（Allowlist-only）+ 硬锁（Fail-closed）**：

- **不在任何白名单内的从者 / 种火 / 礼装，一律判定为 `KEEP`，绝不触碰。**
- 策略文件位置：`%LOCALAPPDATA%\automation\cleanup_policy.json`（与 `collection_audit.json`、`cleanup_plan.json` 同目录）。
- 策略文件缺失或 JSON 解析失败时，自动退回**全空白名单默认策略**（规划结果为 0 项变还 / 0 项搓丸子）。
- 即使手动修改策略 JSON 试图切到黑名单模式或把 5★ 种火写进列表，代码层也会强制拉回 `allowlist` 并剔除硬锁项。

## 1. 代码层硬锁（不可覆盖）

| 类别 | 硬锁对象 |
|---|---|
| 从者（绝对禁动） | 全部 **`4★` / `5★` 从者**、`800100 玛修`、未识别 ID 或低置信度命中（既禁 `FEED_NP` 也禁 `BURN`） |
| 从者（默认禁变还） | 剧情/活动限定 `1★/3★`（见下方清单；**可**显式写入 `np_upgrade_allow_ids` 同卡升满宝，但始终禁 `BURN`） |
| 从者（`0★` 收藏卡） | `1100100 安哥拉曼纽` 支持显式写入 `np_upgrade_allow_ids` 自动升到 NP5；仅当同时写入 `allow_ids` 且设 `allow_burn_star0: true` 时，才在确认 **NP=5** 后归还超出 `reserve`（默认 `1`）的多余副本 |
| 种火与芙芙 | 全部 **`5★` 种火**、全部 **ATK/HP 芙芙**（含 1~4★）、未按星级拆分的保管室种火 |
| 礼装 | 全部 **`4★` / `5★` 礼装**、礼装经验卡（`equip_exp_*`）、含受保护标签（`活动`/`羁绊`/`牵绊`/`纪念`/`配布`/`经验值`/`巧克力`/`回礼`）、未识别 ID 或低置信度命中 |

默认保护 ID（均已核对 [servantlist.tsv](../games/fgo/tables/servantlist.tsv) / [equiplist.tsv](../games/fgo/tables/equiplist.tsv)）：
- 绝对禁动：`800100` 玛修。
- 默认禁变还（限定低星）：`702800` 保罗·班扬、`204100` 织田信胜、`304900` 玛丽·安宁、`101200` 贝德维尔、`502100` 库·丘林〔Caster〕、`500200` 吉尔·德·雷〔Caster〕、`402500` 哥伦布、`1100600` 萨列里、`504300` 阿斯克勒庇俄斯、`603300` 冈田以藏、`703500` 森长可。
- 1 级工具人（`keep_lv1_ids`，`FEED_NP` 与 `BURN` 均额外保留 1 份 Lv.1）：`400600` 乔尔乔斯、`300900` 列奥尼达一世、`504400` 陈宫、`501500` 莫扎特、`204100` 织田信胜。
- 自定义保留数（`keep_counts`，如 `{"1100100": 1, "400600": 2}`）：优先级高于 `keep_lv1_ids`，下限硬锁为 `1`。
- 实用 3★ 礼装保护：`9400180` 龙脉，以及名称 `龙脉`、`卡姆兰之战`、`宝石剑泽尔里奇`、`柳洞寺`。

## 2. 配置文件结构（默认全空示例）

```json
{
  "schema_version": 1,
  "servants": {
    "mode": "allowlist",
    "np_upgrade_allow_ids": [],
    "allow_ids": [],
    "protected_ids": [],
    "keep_lv1_ids": ["400600", "300900", "504400", "501500", "204100"],
    "keep_counts": {},
    "require_locked_np5": true,
    "allow_burn_star0": false,
    "allow_burn_star12": false,
    "allow_burn_star3": true,
    "min_match_score": 0.78,
    "max_np_per_run": 20,
    "max_per_run": 50
  },
  "embers": {
    "mode": "allowlist",
    "allow_burn_rarities": [],
    "allow_burn_star4_classes": [],
    "max_per_run": 100
  },
  "equips": {
    "mode": "allowlist",
    "allow_burn_star3_ids": [],
    "allow_bomb_star12_ids": [],
    "protected_ids": ["9400180"],
    "protected_names": ["龙脉", "卡姆兰之战", "宝石剑泽尔里奇", "柳洞寺"],
    "never_burn_tags": ["活动", "羁绊", "牵绊", "纪念", "配布", "经验值", "巧克力", "回礼"],
    "require_locked_mlb": true,
    "reserve_mlb_copies": 1,
    "min_match_score": 0.88,
    "max_per_run": 50
  }
}
```

### 字段语义

- **`servants.np_upgrade_allow_ids`**：允许自动化**强化宝具等级**的 `0★~3★` 低星白名单（`4★/5★` 与 `800100 玛修` 硬锁不可入）。
  - `NP < 5` 时先按 `feedable = max(0, copies - reserve)` 规划 `FEED_NP`（**不会吞掉 `keep_lv1_ids` 或 `keep_counts` 预留份**），单批上限 `max_np_per_run`。
  - 喂满宝后若同时在 `allow_ids` 内，仅把预估余量记入 `estimated_burn_after_np5`，**不提前计入 `summary.servants_burn`**，须复扫确认 `NP == 5` 后才会进入 `BURN`。
  - 示例（仅手动配置后生效）：`0★ 安哥拉曼纽` 留 1 个满宝可写 `np_upgrade_allow_ids: ["1100100"]`、`allow_ids: ["1100100"]`、`allow_burn_star0: true`、`keep_counts: {"1100100": 1}`（注：`bag_scan` 旧 run 曾把低分干扰卡误配成 `1100100` `score=0.66`，`min_match_score=0.78` 会拦截，切勿为凑数降低门槛）。
- **`servants.allow_ids`**：允许归还多余副本的 `0★~3★` 常驻从者白名单（剧情/活动限定低星仍被 `protected_ids` 保护禁卖）。
  - 常规 `reserve = 1`（在 `keep_lv1_ids` 内为 `2`，`keep_counts[id]` 可显式覆盖但硬锁 `>= 1`）；`0★` 另需 `allow_burn_star0: true`、`1~2★` 另需 `allow_burn_star12: true`、`3★` 另需 `allow_burn_star3: true`。
- **`embers.allow_burn_rarities`**：允许变还的种火星级白名单（取值仅限 `1~4`，写 `5` 会被强行剔除）。
  - 若包含 `4`，还必须同时在 `allow_burn_star4_classes` 显式列出职阶（`"saber"|"archer"|"lancer"|"rider"|"caster"|"assassin"|"berserker"|"all"`），空列表代表不碰 4★ 种火。
  - 保管室种火在未按星级筛选拆分前一律标 `REVIEW_ARCHIVE`，禁止变还。
- **`equips.allow_burn_star3_ids`**：允许变还换绿方块的常驻 3★ 礼装 ID 列表。
  - 若 `require_locked_mlb: true`：审计暂不含满破信息时，只有 `copies >= reserve_mlb_copies * 5 + 1` 才放行多余份 `BURN`，否则标 `REVIEW_MLB` 等待实机核实锁态/满破。
- **`equips.allow_bomb_star12_ids`**：允许用来「搓丸子」的 1~2★ 礼装 ID 列表（`BOMB`，不卖）。

## 3. 输出动作（`cleanup_plan.json`）

- `KEEP`：保留不动（含不在白名单、硬锁、低置信度、仅留底副本）。
- `FEED_NP`：同名白名单低星尚未满 5 宝，建议先喂宝具再归还。
- `BURN`：白名单内且满足全部前置条件的拟变还数量（实机执行前仍需逐卡二次校验锁态、编队/装备、Lv.1、保留份）。
- `BOMB`：白名单 1~2★ 礼装留底后的多余搓丸子素材。
- `REVIEW_MLB` / `REVIEW_ARCHIVE`：信息不足，暂不碰，需实机核实。
- `DEFERRED_CAP`：超出单批 `max_per_run` 上限，留待下次。

## 4. 使用流程与实机执行顺序（待维护后标定）

1. 运行 `flow:bag_scan` 生成通过校验和的 `collection_audit.json`。
2. 在 `%LOCALAPPDATA%\automation\cleanup_policy.json` 中手动填入确认过的白名单 ID / `keep_counts` / 种火星级。
3. 运行 `flow:bag_tidy`（默认 `dry_run: true`），人工审阅 `%LOCALAPPDATA%\automation\cleanup_plan.json`。
4. **实机执行顺序**（2026-12-20 16:00 维护结束后实拍标定再开放 `execute`）：
   - **Step A：自动化宝具强化（`强化 → 从者宝具强化`）**：以高练度/锁定份为基底，仅勾选同 ID、未锁定、未编队、Lv.1 的多余副本（总计 `<= min(5 - currentNp, copies - reserve)`），确认前 OCR 校验 `宝具等级 X → Y` 且 `Y <= 5`；
   - **Step B：复扫确认 `NP == 5`**（仅重扫本批操作过的 ID 或重跑 `bag_scan`）；
   - **Step C：灵基变还多余副本**（仅白名单内且确认保留份已锁定、目标未锁/未编队/Lv.1，确认前 OCR 校验数量 `<= max_per_run`）。
   - 当前 `dry_run: false` / `confirm_burn: true` 会显式 fail-closed 拒绝点击。日常抽友情池新出的 1~3★ 垃圾建议直接开启游戏内「自动变还」。
