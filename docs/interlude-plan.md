# 幕间物语自动化任务 — 调研与实施计划（实时方案文档）

> 状态：**实时更新中**；方案已定，代码实施将在**单独 worktree** 进行，当前工作树不改代码
> 日期：2026-12-13（第二轮细化探查已并入第 4 节）
> 本文件路径：`D:\Coding\fgo-next\docs\interlude-plan.md`（已提交；worktree 可直接读取）
> 工程：`D:\Coding\fgo-next`（Zig 后端 `automation-server` + NSH 前端）
> 参考项目（只读）：`D:\Coding\fgo-refs\{FGO-py,MaaFgo,MaaFramework,BBChannel}`

---

## 0. 已确认的方向（用户定版）

| 决策点 | 结论 |
|---|---|
| 实现范围 | **直接做完整自动版**（MaaFgo `auto_interlude` 风格），不先做「手动选关 + farm 包装」的过渡版 |
| 模板来源 | **引入 MaaFgo 模板**，并按 `games/fgo/templates/README.md` 先例逐条登记 AGPL-3.0 来源 |
| 纯剧情条目 | **跳过剧情并计入完成次数**（与 MaaFgo 一致） |
| 区服 | 首版**国服优先**（用 MaaFgo `cn` 覆盖资源）；日服后续按 `TemplateStore` 区服覆盖机制补 |
| 纪律红线 | 点击必须识别驱动（模板命中中心 / 识别矩形派生点），禁止写死目标关卡坐标；阈值/常量逐字平移，不顺手优化；调试走 `automation-mcp`，不手敲 `screencap`；单元测试仅在用户明确要求时运行 |

---

## 1. 调研结论

### 1.1 FGO-py：**没有幕间专用实现**

关键结论：FGO-py 里**不存在**独立的「幕间物语 / Interlude」任务模块、入口、模板或数据表。它在源码、模板、i18n、git 历史中对 `幕间/幕間/interlude` **零命中**，只有两处 changelog 提及：

- `doc/versions.md:1921`（v3.8.6, 2020/04/11）：有幕间本/强化本少于 3 面，增加代码让技能/宝具提前使用
- `doc/versions.md:1447`（v4.9.6）与 `:1492-1499`（v4.8.1）：羁绊上升时正确判定战斗结束；「幕间物语开放 / 从者资料更新 / 追加语音」三提示同时出现，判定矩形上移

**实际机制**：玩家在游戏里手动把幕间本放到关卡列表前三位，程序用通用 free quest 链路反复打。

- 入口约定：`readme.md:92`「游戏中把你要刷的关卡放在第一个」；`readme.md:78` 幕间剧情锁人时「游戏内组好队就行，程序内还是只点击完成战斗」
- 选关三键（KEYMAP `fgoConst.py:14-23`）：`'8'=(845,203)`、`'4'=(875,440)`、`'L'=(891,573)`；`quest[-1]` 只能是 0/1/2
- 主循环：`goto()`（`fgoKernel.py:163-173`）→ `reishift()`（`fgoReishift.py:8-100`）→ `Operation` / `Main.__call__`（`fgoKernel.py:462-534`，核心段 469-517）→ `Battle.__call__`（423-461）→ `Turn`/`ClassicTurn`
- 战后连点 10 次空格跳过结算/羁绊/幕间开放弹窗：`perform(' '*10, (400,)*10)`（`fgoKernel.py:508-513`）
- AP：`isApEmpty()`（`fgoDetect.py:101`，`apempty.png`，矩形 `(522,582,758,652)`，阈值 .05）→ `eatApple()`（`fgoKernel.py:535-542`）；`Operation.__call__`（573-589）另有「等 AP」

**真正为幕间写过的两处适配（可借鉴）**：

1. **少于 3 面**：`getStageTotal()`（OCR 矩形 `(912,13,932,38)`，`fgoDetect.py:170`）+ `min(skillStage, stageTotal)` 让技能/宝具在第 1/2 面提前使用。落地点：`ClassicTurn.__call__`（`fgoKernel.py:203-218`）、`Turn.__call__`（259-274）、`dispatchSkill`（277-374）；`skillInfo[i][j][0]==0` / `houguInfo[i][0]==0` 表示「不使用」
2. **战后多弹窗**：`isBattleFinished()`（`fgoDetect.py:104`）用 `DROPITEM` 模板、矩形 `(110,30,264,76)`（从居中位置**上移**以避开弹窗），配合连点空格吞掉弹窗

**FGO-py 没有的东西**（不要期待照抄）：未通关筛选、AP 预判、解锁条件识别、幕间专用模板/数据表。`fgoImage/` 下无 interlude 图片；`story` 相关全是剧情卡池（`storysummon` / `dailyStorySummon` / `isSummonStory`）。

**阈值语义**：`TM_SQDIFF_NORMED`，分数越低越像，`score <= threshold` 命中；`_compare` 默认 .05，`_find` .05，`_select` .2，`_count` .1，`_isListBegin/_isListEnd` .1。

**可借鉴的识别 API 常量**（`fgoDetect.py`）：

| API | 行号 | 模板 | 矩形 | 阈值 |
|---|---|---|---|---|
| `isMainInterface` | 112 | `menu.png` | `(1104,613,1267,676)` | .05 |
| `isQuestListBegin` | 118 | `LISTBARINV` | x=1258 竖条 | .1 |
| `isQuestFreeContains/First` | 116/117 | `map/{chapter}.png` | `(1075,115,1111,575)` / `(1075,115,1111,270)` | .05 |
| `isBattleContinue` | 102 | `battlecontinue.png` | `(704,530,976,618)` | .05 |
| `isBattleFormation` | 105 | `battlebegin.png` | `(1070,632,1270,710)` | .05 |
| `isBattleFinished` | 104 | `dropitem.png` | `(110,30,264,76)` | .05 |
| `isBattleDefeated` | 103 | `defeated.png` | `(603,100,690,176)` | .05 |
| `isAddFriend` | 100 | `addfriend.png` | `(161,574,499,656)` | .05 |
| `isApEmpty` | 101 | `apempty.png` | `(522,582,758,652)` | .05 |
| `isSkillCastFailed` | 121 | `skillerror.png` | `(504,528,776,597)` | .05 |
| `isTerminal` | 133 | 像素均值 | `(111,571,162,610)` | <100 |
| `getStage` / `getStageTotal` | 167/170 | OCR | `(884,14,902,37)` / `(912,13,932,38)` | — |

### 1.2 MaaFgo：**独立完整任务（本次主要移植源）**

「自动幕间副本」分三层实现：

| 层 | 文件 |
|---|---|
| 任务/选项声明 | `assets\tasks\自动幕间副本.json`、`assets\options\自动幕间副本.json` |
| 固定识别/动作节点（base） | `assets\resource\base\pipeline\自动幕间副本.json` |
| 国服资源覆盖 | `assets\resource\cn\pipeline\自动幕间副本资源.json` |
| 日服资源覆盖 | `assets\resource\jp\pipeline\自动幕间副本资源.json` |
| 自定义调度 Action | `agent\custom\interlude_action.py`（`InterludeRunner` / `auto_interlude`） |
| 自定义逐行识别 | `agent\custom\interlude_recognition.py`（`interlude_entry`/`interlude_quest`/`interlude_scan`/`interlude_map`） |
| 复用主线单场战斗 | `agent\custom\main_story_action.py`（`StoryRunner`，幕间继承它） |
| 行为规格/实测记录 | `docs\自动幕间副本.md`、`README.md:79/203/211/303` |

注意区分：`main_interlude_action.py:297` 的 `auto_main_interlude` 是**「自动主线物语」**（虚数大海战等活动），**不是**从者幕间；从者幕间只有 `auto_interlude`。

#### 1.2.1 Pipeline 节点清单（坐标格式 `[x,y,w,h]`，1280×720）

`assets\resource\base\pipeline\自动幕间副本.json`：

| 行 | 节点名 | 识别/类型 | 关键 template / 文字 | ROI / 坐标来源 | 控制流 |
|---|---|---|---|---|---|
| 2-6 | `自动幕间副本调度` | Custom Action `auto_interlude` | — | — | `on_error: []`（失败保留现场） |
| 7-9 | `幕间-配置` | attach | `quest_limit=999, transition_timeout=120, battle_mode=native, auto_handle_restrictions=true` | — | 选项覆盖入口 |
| 11-20 | `幕间-先发成员不足` | And(OCR+节点) | `^先发成员不足$` thr .8 + `主线-编队弹窗关闭保底` | `[360,55,620,110]`，`box_index:1` 点关闭 | `next: []` |
| 21-26 | `幕间-第三个先发位空缺` | OCR | `^选择$` thr .8 | `[440,263,187,77]` | 仅识别 |
| 27-31 | `幕间-主界面确认` | And | `主界面判断-main-ui` + `无弹窗` | — | 仅复核 |
| 32-41 | `幕间-进入迦勒底之门` | And(主界面+TemplateMatch) | `chaldea_gate/主界面页签-迦勒底之门.png` thr .8 | `[620,90,615,620]`，点匹配框 | `post_delay 1200`，`on_error: []` |
| 42-50 | `幕间-迦勒底之门界面` | And(后退+OCR) | `^迦勒底之门$` + `主线-列表后退` | OCR `[940,0,340,90]`，`color_filter: 剧情奖励-前景白字过滤` | 门页确认 |
| 51-57 | `幕间-选择幕间页签` | TemplateMatch | 日服 `chaldea_gate/幕间物语_日服.png` thr .85，裁 `[750,320,250,70]` | `[650,95,585,605]` | 点击后外层确认总列表 |
| 58-62 | `幕间-导航列表归位` | Swipe | — | `[929,130]→[929,600]`，`repeat:4` | 归位 |
| 63-67 | `幕间-查找迦门入口` | JumpBack | — | — | `next: [幕间-进入迦勒底之门, [JumpBack]幕间-主界面查找下滑]`，`timeout:3000` |
| 68-73 | `幕间-主界面查找下滑` | Swipe | 门控 `幕间-主界面确认` | `[941,520]→[941,220]`，`max_hit:20` | 有界翻页 |
| 74-78 | `幕间-查找幕间页签` | JumpBack | — | — | `next: [幕间-确认并选择页签, [JumpBack]幕间-迦门查找下滑]` |
| 79-83 | `幕间-确认并选择页签` | And | 门页标题 + 页签模板，`box_index:1` | 页签识别框点击 | 叶子点击 |
| 84-89 | `幕间-迦门查找下滑` | Swipe | 门控 `幕间-迦勒底之门界面` | `[941,520]→[941,220]`，`max_hit:20` | — |
| 90-101 | `幕间-列表界面` | And(OCR+OCR) | `幕间物语` + `^关闭$` | `[1000,0,280,90]`（前景白字过滤）+ `[0,0,175,90]` | 总列表确认，不点击 |
| 102-106 | `幕间-条目文字` | OCR | — | 默认 `[765,95,335,615]`，thr .6，`order_by:Vertical`；逐行由识别器动态覆盖 ROI | 供 4 个 CustomReco |
| 107-111 | `幕间-幕间标记` | OCR | Interlude 英文条，`only_rec:true` thr .5 | 地图行 `[780,y+44,170,24]`（基准 `[780,150,170,24]`） | 地图行二次确认 |
| 112-116 | `幕间-可挑战条目` | `interlude_entry` | 棕色亮卡 + AP/Interlude/前往故事 | 识别器 ROI `[624,95,610,615]`，`min_brightness=135` | Click，无 next |
| 117-121 | `幕间-地图关卡` | `interlude_quest` | 同卡 Interlude **且** AP，拒绝绿色 Free | 同上 | Click |
| 122-126 | `幕间-条目扫描` | `interlude_scan` | 状态报告（row/locked/uncertain/completed/free/empty_confirmed） | `custom_recognition_param.map` 由 Python 克隆覆盖 | 永远命中 |
| 127-136 | `幕间-返回列表` | And(ColorMatch+OCR) | 白底门控 + `前往幕间物语` thr .75 | `[15,100,150,65]`（count 2200）+ `[0,90,190,90]`，`box_index:1` | Click |
| 137-144 | `幕间-地图返回前景` | ColorMatch | 白底像素 ≥2200 | `[15,100,150,65]` | 门控 |
| 145-154 | `幕间-关闭按钮地图` | And(TemplateMatch+Custom) | `后退按钮.png` thr .8 + `interlude_map` | `[0,0,230,100]` | 仅识别地图身份 |
| 155-159 | `幕间-列表复位` | Swipe | — | `[980,190]→[980,550]`，`post_delay 3400` | 回顶，`same_list` 双帧稳定 |
| 160-164 | `幕间-列表向下滑动` | Swipe | — | `[980,550]→[980,190]`，`post_delay 2400` | 逐页扫描 |
| 165-173 | `幕间-地图列表复位/向下滑动` | Swipe | — | 同上 | 地图专用 |

**国服覆盖**（`cn\pipeline\自动幕间副本资源.json:2-7`）：`幕间-选择幕间页签` 改为 `chaldea_gate/幕间物语.png`，裁 `[776,210,200,68]`（避开四角新标记/数量/说明），ROI `[650,95,585,605]`，thr .85。**同路径不同层会累积候选，所以国服故意用不同文件名**，不复用日服图。

**日服覆盖**（`jp\pipeline\自动幕间副本资源.json`）：`幕间-配置.attach.server="jp"`；`^カルデアゲート$` ROI `[880,0,400,90]`（旧 x940 漏首字）；`幕間の物語` `[950,0,330,90]` + `^閉じる$` `[0,0,190,90]`；`^幕間の物語へ$` thr .75；`画面をタッチ...` 剧情继续 `[400,610,480,110]`。

#### 1.2.2 自定义识别（`interlude_recognition.py`）

- `row_candidates()`（`:23-69`）：1280×720 归一化 `sx,sy`；ROI `[624,95,610,615]`；HSV 暖色 `(3,55,40)~(35,255,255)`，采样列 x790–1085；亮度门槛 `min_brightness=135`；`warm_row_ratio=.40`；行高 `28~170*sy`；先用亮卡定位，再补不与亮卡重叠的暗卡（避免地图背景误判锁定）
- `scan_entries()`（`:116-228`）逐行 OCR（`幕间-条目文字`，ROI `[765*sx, y, 335*sx, h]`）：
  - `stage`：含「前往故事」或「物語の舞台」（`:138`）
  - `interlude`：正则 `[il1]nterlu(?:d)?e?` 或「幕间物语」「幕間の物語」（容忍国服字距拆成 `lnterlu/e`、I 读成 l）（`:140`）
  - `ap`：`ap[0-9o]`（`:141`）—— **AP0 也接受**
  - **判定式（:193）**：`accepted = (interlude and ap) if map_mode else (stage or (ap and (interlude or progress)))`
  - 地图模式只认同一卡片的 Interlude+AP，**绿色 Free 即使可打也绝不能选**（`:192`）
  - 锁定文本（`:156-159`）：CN「后开放/未开放/未解锁/未开启」；JP「後開放/未開放/…で開放/…に解放」，负向排除「済/中」
  - 暗卡 `brightness < 135`（`:162`）、progress 标记（`:160`）、完成角标 `clear/クリア済み/完成` 或地图模式复用 `Free-完成角标`（ROI `[624*sx,y+100*sy,200*sx,75*sy]`）（`:176-190`）
  - 暗且无任务证据、或亮但不 accepted → `uncertain_count++`（fail-closed，不点）
  - **点击点（:213-215）**：`box = [950*sx, min(y+74*sy, y+h-5), 1, 1]` —— x950 是刻意选的安全点，远离任务信息/奖励图标与底部菜单；来源是行矩形，不是写死整屏坐标
  - 空态（`:221-227`）：地图无候选时正向识别绿色 Free 行（「自由」+「关卡」/`freequest`/`フリークエスト`），只有存在完成/锁定/Free 且无不确定行才 `empty_confirmed=true`；整屏 0 行且无空态证据则强制 `uncertain_count>=1`
- 4 个 CustomRecognition：`:236-243` `interlude_entry`、`:246-253` `interlude_quest`、`:256-261` `interlude_scan`、`:264-271` `interlude_map`

#### 1.2.3 自定义调度（`interlude_action.py`）

- 入口 `InterludeAction.run()`（`:455-473`）→ `InterludeRunner.run()`（`:425-452`）
- `starting_at_selected_quest()`（`:415-423`）：先看当前帧，`panel()`（总列表/地图）为真 → 常规选关；否则命中 `主线-助战界面` 或 `进本-队伍确认` → 只接管启动时已选的小关（也计入上限）；两者都不是 → `StoryStopped` 保留现场
- 常规 `locate()`（`:355-374`）：逐帧 `interrupt(forming=True)` → 总列表 `total_list()` / 地图 `on_map()` 分支
- `return_to_list()`（`:328-353`）：找不到 `幕间-返回列表` → 复核地图、`_scan_uncertain()`，再调 `reenter_from_home()`（`:177-211`）。固定链：`回主界面` → `幕间-主界面确认` → `幕间-导航列表归位` + `幕间-查找迦门入口`（`[JumpBack]幕间-主界面查找下滑`）→ `幕间-迦勒底之门界面` → `幕间-导航列表归位` + `幕间-查找幕间页签`（`[JumpBack]幕间-迦门查找下滑`）→ `幕间-列表界面`。防循环：`if self._reentered_at == self.completed: raise StoryStopped(...)`；导航在 `ctx.clone()` 里跑，不污染外层配置
- `same_list()`（`:33-78`）：只取 x777–1085 的标题色带 + 标题下方分隔线，比较绝对纵坐标（容差 `2*sy`）和标题灰度平均差 `< 1.5`（文档 `:16` 写 x745-765，以代码为准）；地图模式额外并入 `green_row_tops()`
- `interrupt()`（`:235-244`）：优先清四类奖励/详情弹窗（`剧情奖励-展示继续`、`剧情奖励-礼装详情关闭`、`剧情奖励-从者加入详情关闭`、`结算-奖励详情返回`），其余交回 `super().interrupt()`。不清会把奖励透出的背景列表误当结算出口
- 限制编队（`:104-119` / `:121-148`）：`auto_handle_restrictions` 默认开 → 识别 `幕间-先发成员不足` → 点关闭 → `主线限制-打开自动编队` → 处理自动编成弹窗 → 以 `进本-队伍确认页可开始` + `幕间-第三个先发位空缺` 复核；仍缺员/无法确认则停并提示「点第三个先发位的『选择』补人」。关开关时遇缺员直接停
- `enter()`（`:385-413`）：按 `detail.kind` 记日志，点击后逐帧 `failure()` + `_story_visible()`（即使关了跳过剧情也观察剧情）+ `interrupt(entering=True)`；`battle_ready()` → `"battle"`；列表条目点进地图且 `on_map` → `"map"`；剧情出现且稳定 3 秒回到 panel → `"story"`
- `scan_entries()`（`:263-326`）：复位/下滑按 `map_mode` 选节点；`bound = 12 if map_mode else 400`；两次 `same_list` 稳定才认定触顶/触底；**完成小关后跳过一次复位**（`_skip_next_reset`）；触底无目标且 `uncertain` 为真 → 停
- **主循环（`:425-452`）**：
  ```
  selected_quest = starting_at_selected_quest(frame)
  while completed < limit:
      reset_restriction_state(); _dialogue_choices.clear()
      if selected_quest: selected_quest=False; kind="battle"
      else:
          target = locate()
          if target is None: return "已扫描幕间列表，没有可挑战的已开启幕间…"
          kind = enter(target)
      if kind == "map": continue
      if kind == "battle":
          bond_stops.battle_started(...); self.fight(); self.settle(); self.battles += 1
      self.completed += 1          # 纯剧情也计一次
      self._skip_next_reset = True
  return "达到挑战次数上限…"
  ```
- 提前停止：`target is None`；`_reentered_at == completed`；地图已打开过且仍有返回按钮却无目标（`:367-369`）；未知画面/超时/战败 → `StoryStopped`；达到上限
- 失败传播：所有失败走 `StoryStopped`/`ValueError` → `InterludeAction.run()` catch → `幕间-结果提示` focus 文案 + `RunResult(success=ok)`；`on_error: []` 保证不误入通用回主界面恢复

#### 1.2.4 与 free 刷本的复用关系

- **代码级**：`free_quest_action.py:15` `from interlude_action import InterludeRunner`；`_MapInterludeRunner(InterludeRunner)`（`:19-41`）只覆写 `on_map/panel/enter`；`FreeQuestRunner.__init__`（`:75`）在 `clear_interludes=true` 时创建它
- **识别级**：`FreeQuestRunner.find_map_target()`（`:180-198`）先找 Free 未完成标记，再 `reco("幕间-地图关卡")` + `scan_entries(map_mode=True)`；`panel()`（`:84-85`）用 `幕间-关闭按钮地图` 且排除 `幕间-列表界面`
- **战斗级**：`runner = self.interludes if is_interlude else self; runner.fight(); runner.settle()`（`:388-390`）——共用 `StoryRunner`
- **资源级**：`Free-完成角标`（`free_quest/clear.png`）被幕间地图行完成判定复用；`主界面页签-迦勒底之门.png`、`后退按钮.png`、`剧情奖励-前景白字过滤` 共用
- **助战**：幕间自身没有助战筛选，通过 `StoryRunner.reach_formation()`（`:762-826`）读 `进本流程.next` 找唯一 support 节点：`助战action`/`Chaldea助战action` → `self.task(support_name, {...})`（即 `support_action`）；`进本-选择助战` → `self.action(...)` 点首个。选项「幕间与强化-助战方式」（`options\原生自动战斗助战方式.json:102-176`）三案：自定义助战 / 首个助战 / Chaldea 配置；「多次查找失败随机选择助战」`fallback_after_refresh`（`:177-200`）刷新 5 次仍无目标就用首个可用助战，`README.md:303` 说幕间默认开启
- **差异**：free 上限按战场次 `battles` 且 `pending_clear` 要回详情复核 CLEAR；幕间按 `completed`（含纯剧情、含启动时已选关），进地图不计；free 用 `same_quest()` NCC≥0.90，幕间用 `same_list()` y 坐标+灰度均值

#### 1.2.5 其它易混淆入口（不纳入本次主链）

- `进本流程.json:667-703` `进本-识别幕间强化界面`：模板 `幕间物语_红.png`（蓝底版 `幕间物语_蓝.png`），固定点击 `target:[907,148,68,29]`，走 `[JumpBack]全局-战前吃体力 → 编队提示 → 任务开始`。这是旧式「从主界面徽章进本」，与逐行识别的 `auto_interlude` 是两套逻辑
- `main_interlude_action.py` 是活动主线物语，不是从者幕间
- `strengthening_action.py:11` / `strengthening_recognition.py:11` 复用幕间识别原语做强化本，语义独立

### 1.3 当前 automation 工程现状

#### 任务注册（`games/fgo/native/task_defs.zig`，共 23 条）

`preview`、`login`、`map-nav`、`inventory-scan`、`close-game`、`farm`、`story-push`、`interlude`、`free-quest`、`mail`、`infinity-pool`、`lottery`、`fp`、`daily`、`daily-fp`、`daily-story`、`daily-permanent`、`talisman`、`enhance`、`skill-up`、`append-skill`、`screenshot`、`bond-fill`。

story 相关（`:114-149`）：

- `story-push` / `free-quest`：选项 `max_battles=10`
- `interlude`（`:126-137`）：选项 `max_challenges=10`，描述「从幕间列表进入并逐关完成从者幕间副本」
- `map-nav`（`:51-63`）：`chapter`、`quest` 文本选项（未解析）

> 注意统计口径不一致：`docs/feature-matrix.md:85` 写 22 条、`PLAN.md:302` 写 23 项、`tasks.zig` 实际 23 条（测试只断言 `>= 20`）。

#### 桩与分发

- `games/fgo/core/task_story.zig`（24 行）：`task_ids = {"story-push","interlude","free-quest"}`，`run(cancel: *const CancelToken) error{NotImplemented}!void`。**签名收 `CancelToken` 而非 `*Context`**，实际任务用 `*Context`
- `games/fgo/core/navigate.zig`（22 行）：`task_id="map-nav"`，同样 `NotImplemented`
- `framework/engine/engine.zig`：分发分支只有 `preview` / `farm` / `daily` / `login` / `daily-*` / `screenshot` / `close-game`；`interlude`/`story-push`/`free-quest`/`map-nav` 全落 `stubLoop`（`:728-729`、`:879-886`）只告警收尾
- `framework/protocol/http_server.zig`（`:281-359`）：`POST /api/task/start` 硬编码取字符串字段 `quest/strategy/support/support_template/skills/plan/preset/output/pkg/config/steps/paid`，数字字段组装 `FarmOptions`；**没有按 `TaskDef.options` 动态解析**，`max_challenges`/`max_battles`/`chapter` 完全没被读取

#### 可复用 API

- `framework/engine/context.zig`（L78-257）：`frame/refresh/tap/swipe/key/text/launchApp/stopApp/match/matchAny/ocrInt/ocrText/templateNames/templateImage/log/isCancelled/sleepMs/waitUntil`。`ocrText(r) CtxError![]u8` 是 **rec-only 裁剪识别**（`:229-234`），由调用方释放；`ctx.match` 默认阈值 0.05、缺失模板只告警不命中
- `framework/vision/ocr.zig`：`Ocr` 接口 `text`（rec-only 裁剪）/`int`/`area`（det+rec 全帧，返回多行文本但**无 bbox**）；`Context` 未暴露 `area`。逐行 OCR 用 `ocrText(行 ROI)` 即可，不必新增接口
- `games/fgo/core/detect.zig`（40k）：`isMainInterface/isNetworkError/isBattleFormation/isApEmpty/isBattleContinue/isBattleFinished/isAddFriend/isSpecialDropSuspended/isChooseFriend/getStage/getStageTotal/find` 等；**没有**地图/幕间列表专用判定
- `games/fgo/core/battle.zig`：`Battle.init(ctx, mode, cfg, opts)` / `setPlan` / `run() Result`
- `games/fgo/core/task_farm.zig`（`:126-317`）：`run(ctx, FarmOptions, Progress)`。`FarmOptions`（`:22-47`）含 `times/max_turn/settle_ms/quest/team/strategy/support_json/support_template/skills_json/plan_file/preset/apples/apple_kind/auto_formation/output/pkg/config/steps/paid_story/battle_times/timeout_ms`。主循环：主界面/连战/编队页 → 吃苹果 → `support_mod.choose` → `waitFormation` → `battlebegin` 模板命中中心点击 → `Battle.run()` → 结算连点空格 10 次。`quest` 与 `auto_formation` 只告警未接线（`:179-180`）
- `games/fgo/core/task_daily.zig`（691 行，已接真）：`openSummonPage/cycleTo/confirmAndWait/returnToMain/mainVisible/waitMain` 状态机范式（`:84-287`）；`runBattleStep`（`:420-429`）是「直接调 farm」最小样例；`:505-691` 有 `ScriptedDevice` + `pastePixels` 合成帧单测范式
- `games/fgo/core/keys.zig`（`:1-26`）：只提供识别矩形 + `tapCenter/around`，禁止按名点位点击
- `framework/vision/templates.zig`：`TemplateStore.load/loadImage/names`，区服子目录优先 → 主目录 → fallback 区服 → fallback；缓存指针 reload 后失效
- `games/fgo/core/daily.zig`：`Step/Config/parse/loadBuiltin/loadFile` 数据驱动清单范式，可做幕间从者清单（本次不需要）

#### 资产与表

- `games/fgo/templates/`：只有 `README.md` 和 `summon/`（16 个 PNG，已登记 MaaFgo AGPL 来源）；根目录无 PNG，其余靠 `-templates-fallback games/fgo/templates`
- `games/fgo/tables/`：`servantdata.tsv`、`presets.json`、`daily.json`、`README.md`（规划 `places.tsv` 但**未生成**）

#### 编码约定

任务落点 `task_<id>.zig`；执行入口 `run(ctx, opts) bool` 或 `run(ctx, opts, progress) void`；失败用 `bool` + fail-closed；日志只走 `ctx.log/ctx.logf`，错误带 `@errorName`；长循环 `while (!ctx.isCancelled())`，睡眠 `ctx.sleepMs`；SQDIFF_NORMED 分数越低越像；跨线程字符串由引擎 `replaceOwned` 持有；Zig 0.16 踩坑见 `AGENTS.md`。

---

## 2. 实施方案

### 2.1 总体架构与文件清单

| 文件 | 动作 | 职责 |
|---|---|---|
| `games/fgo/core/task_interlude.zig` | **新增** | 主状态机 + `InterludeOptions` + `run(ctx, opts, progress) bool` |
| `games/fgo/core/detect_interlude.zig` | **新增** | 界面判定 + 棕色行候选（HSV/亮度）+ 行 OCR 分类 + `same_list` 签名 + 稳定判定 |
| `games/fgo/core/task_farm.zig` | 改 | 抽出公有 `fightOnce(ctx, mode, cfg, plan, opts, progress)` 与 `eatApple(ctx, *i64, kind)`；farm 自身行为不变 |
| `games/fgo/core/support.zig` | 改（可选） | 「刷新 N 次无目标 → 首个可用助战」兜底（对应 MaaFgo `fallback_after_refresh`） |
| `games/fgo/core/task_story.zig` | 保留 | `interlude` 转交新模块，`story-push`/`free-quest` 仍是桩 |
| `games/fgo/native/task_defs.zig` | 改 | 补全 `interlude` 的 options 声明 |
| `framework/protocol/http_server.zig` | 改 | 字符串字段名单加 `max_challenges`/`skip_story`/`auto_handle_restrictions`；数字/布尔组装 |
| `framework/engine/engine.zig` | 改 | 新增 `interludeLoop` 线程分支，字符串按 `replaceOwned` 持有 |
| `games/fgo/core/keys.zig` | 可能改 | 迦门/幕间相关识别矩形（点击仍取识别中心/矩形派生点） |
| `games/fgo/templates/chaldea_gate/` | 新增 | 迦门页签、CN 幕间页签（预裁）、返回按钮；`free_quest/clear.png`、`后退按钮.png`、跳过剧情按钮 |
| `games/fgo/templates/README.md` | 改 | 逐条登记上述模板的 MaaFgo 来源 + AGPL-3.0 |
| `api.zig` / `ui/src/types.ts` | 预计不改 | 选项是 `/api/tasks` 动态 JSON，请求体通用解析；若实际需要改则两处同步并互相对拍 |

**不做**：通用 `places.tsv` / `navigate`（幕间走页签，不走章节地图；留给后续 free-quest 导航）。

### 2.2 识别层详细设计（常量逐字平移，按 automation 适配）

> 所有矩形统一转成 `vision.Rect{ .x=..., .y=..., .w=..., .h=... }`（MaaFgo `[x,y,w,h]`）。
> 阈值语义：SQDIFF_NORMED，`score <= threshold` 命中。

#### 界面进入

1. **主界面 → 迦门页签**：模板 `chaldea_gate/主界面页签-迦勒底之门.png`，ROI `(620,90,615,620)`，thr 0.8，`ctx.match` → 命中中心 `ctx.tap`。找不到时从 ROI 派生 swipe 端点做有界翻页（`max_hit 20`，对应 `幕间-主界面查找下滑` `[941,520]→[941,220]`），且先经 `幕间-主界面确认`（`isMainInterface()` 且无弹窗）
2. **迦门页确认**：模板页签 + OCR `迦勒底之门`（ROI `(940,0,340,90)`）。MaaFgo 带 `color_filter: 剧情奖励-前景白字过滤`，automation 无该能力 → 用 **模板 + OCR 子串双证据**补强
3. **幕间页签（CN）**：模板 `chaldea_gate/幕间物语.png`，crop `(776,210,200,68)` → 导入时**预裁成独立文件**（如 `chaldea_gate/幕间物语-cn.png`），避免运行时 crop 语义差异；ROI `(650,95,585,605)`，thr 0.85；命中中心点击，随后确认总列表
4. **总列表/地图确认**：`ocrText((1000,0,280,90))` 含「幕间物语」且 `ocrText((0,0,175,90))` 含「关闭」；地图身份用 `后退按钮.png` + `interlude_map` 语义（无专用模板时以地图卡片特征 + 返回按钮判定）

#### 行候选与分类

- 行 ROI `(624,95,610,615)`；逐列采样 x790–1085；HSV 暖色 `(3,55,40)~(35,255,255)`；亮度 ≥135；暖色比 ≥0.40；行高 `28~170`（1280×720 基准）
- 先定位亮卡，再补不与亮卡重叠的暗卡（避免地图背景误判锁定）
- 每行 `ocrText((765, y, 335, h))`，分类：
  - `stage`：含「前往故事」/「物語の舞台」
  - `interlude`：匹配 `[il1]nterlu(?:d)?e?` 或「幕间物语」「幕間の物語」（容忍国服字距拆成 `lnterlu/e`、I 读成 l）
  - `ap`：`ap[0-9o]`（`ap0` 算战斗证据）
  - `locked`：CN「后开放/未开放/未解锁/未开启」，负向排除「済/中」
  - `completed`：`clear/クリア済み/完成`，或地图行用 `free_quest/clear.png` 在 `(624, y+100, 200, 75)` 匹配
  - **accepted**：地图模式 `interlude && ap`；总列表模式 `stage || (ap && (interlude || progress))`
  - 暗且无任务证据、或亮但不 accepted → `uncertain`，停机不点
- **点击点**：`row.x + 326`（行 x=624 → 950），y 取 `min(y+74, y+h-5)` —— **识别矩形派生**，符合点击纪律；x950 刻意远离右侧任务信息与底部菜单
- **空态**：地图无候选时正向识别绿色 Free 行（「自由」+「关卡」/`freequest`/`フリークエスト`），只有存在完成/锁定/Free 且无不确定行才认定空态；整屏 0 行且无空态证据 → 强制 uncertain 停机

#### 翻页与稳定性

- 列表复位 swipe `(980,190)→(980,550)`（post_delay 3400）、下滑 `(980,550)→(980,190)`（post_delay 2400）——实现时从列表 ROI 中心派生端点，不用字面固定坐标
- `same_list()`：取标题色带 x777–1085，比较行 y 绝对坐标（容差 2px）与标题灰度均值差 `<1.5`，双帧稳定才认定触顶/触底；地图模式并入 `green_row_tops()`
- 翻页上限：总列表 400、地图 12（对应 MaaFgo `bound`）

#### 战后处理（FGO-py + MaaFgo 双保险）

- 胜利后连点空格 10 次（现有 farm 已有），吞「羁绊上升 / 幕间物语开放 / 从者资料更新 / 追加语音」
- `isBattleFinished` 的 DROPITEM 判定用高置矩形 `(110,30,264,76)`（本工程 `detect.zig` 需核对/补此矩形）
- 优先清四类奖励详情弹窗，再点 `前往幕间物语` 返回列表（模板/OCR 命中框点击）

### 2.3 主状态机（详细伪代码）

```zig
pub fn run(ctx: *Context, opts: InterludeOptions, progress: Progress) bool {
    alloc, detect
    completed = 0
    battles = 0
    apples_left = opts.apples
    selected_at_start = detect.isSupportScreen() or detect.isFormationScreen()
    reentered_at = -1

    while (!ctx.isCancelled() and completed < opts.max_challenges) {
        restriction_state.reset()
        dialogue_choices.clear()

        var kind: EnterKind = undefined;
        if (selected_at_start) {
            selected_at_start = false;
            kind = .battle;                  // 启动时已选关，只接管一次
        } else {
            const target = locate(ctx) orelse {
                ctx.log("info", "已扫描幕间列表，没有可挑战的已开启幕间");
                break;
            };
            kind = enter(ctx, target);       // .battle / .map / .story
        }

        if (kind == .map) continue;          // 进专属地图不计次数
        if (kind == .battle) {
            if (!clearRewardDialogs(ctx)) return fail;
            if (!handleRestrictedFormation(ctx, opts.auto_handle_restrictions)) return fail;
            if (!chooseSupport(ctx, opts)) return fail;
            if (!fightOnce(ctx, mode, cfg, plan, opts, progress)) return fail;
            battles += 1;
            if (!settleBackToList(ctx)) return fail;
        } else if (kind == .story) {
            if (opts.skip_story) {
                if (!skipDialogue(ctx)) return fail;
                if (!settleBackToList(ctx)) return fail;
            }
        }
        completed += 1;                      // 纯剧情也计一次
        skip_next_reset = true;              // 结算后直接扫描，不首次复位
    }
    log("幕间完成 {d} 个（战斗 {d} 场）", .{completed, battles});
    return true;
}
```

**`locate(ctx)`**：

```
interrupt(ctx)                 // 先清奖励弹窗
if total_list(): return scanEntries(map_mode=false)
if on_map():     return scanEntries(map_mode=true)
return reenterFromHome(ctx)     // 未知界面 → 有界恢复
```

**`scanEntries(map_mode)`**：

```
if !skip_next_reset:
    repeat until same_list(2 次稳定) or bound:
        swipe 复位; refresh
up/down 循环 (bound = 12 if map else 400):
    rows = rowCandidates(frame)
    for row in rows:
        entry = classify(row)           // ocrText 逐行
        if entry.uncertain: return stop("列表中有无法确认是否开启的幕间")
        if entry.accepted: return tap(row 派生点) 后返回 entry
    swipe 下滑; refresh
    if same_list 连续 2 次稳定: break
if uncertain_count > 0: stop fail-closed
return null
```

**`enter(target)`**：点击后逐帧检查 `failure()`（战败/超时/未知界面 → `StoryStopped` 保留现场）+ `_story_visible()`（即使关了跳过剧情也观察剧情）；`battle_ready()` → `.battle`；点进地图 → `.map`；剧情出现且稳定 3 秒回面板 → `.story`。

**`reenterFromHome(ctx)`**：`回主界面` → `幕间-主界面确认` → `幕间-导航列表归位` + `幕间-查找迦门入口`（JumpBack）→ `幕间-迦勒底之门界面` → `幕间-导航列表归位` + `幕间-查找幕间页签`（JumpBack）→ `幕间-列表界面`。若 `reentered_at == completed` 则停机，防同进度反复重进。

**`handleRestrictedFormation(ctx, enabled)`**（`auto_handle_restrictions`）：

```
if !enabled: if 先发不足 → 停机
if ocrText((360,55,620,110)) 含 "先发成员不足":
    点击关闭（识别框）→ 打开自动编队（模板）→ 确认自动编成弹窗
    以 "进本-队伍确认页可开始" + 第三个先发位 OCR "选择"((440,263,187,77)) 复核
    仍缺员/无法确认 → 停机并提示"点第三个先发位的『选择』补人"
```

**`skipDialogue(ctx)`**：跳过按钮模板命中中心点击；无模板时点对话区域 ROI 中心（识别派生）；出现「剧情奖励-展示继续」等按 `interrupt()` 清；稳定回到面板即完成。

### 2.4 选项与接线（只加法，不改 DTO 语义）

`games/fgo/native/task_defs.zig` 中 `interlude` 选项：

| key | 类型 | 默认 | 说明 |
|---|---|---|---|
| `max_challenges` | number | 10 | 完成上限（含纯剧情/启动时已选关） |
| `skip_story` | bool | true | 纯剧情条目跳过并计次 |
| `auto_handle_restrictions` | bool | true | 先发不足时自动编队 |
| `strategy` / `preset` / `plan` | text | 空 | 沿用 farm 打法 |
| `support` / `support_template` | text | 空 | 沿用助战筛选 |
| `apples` / `apple_kind` | number | 0 | 沿用 AP 补充 |
| `timeout_ms` | number | 90000 | 单步超时 |

`http_server.zig`：固定字符串名单加 `max_challenges`/`skip_story`/`auto_handle_restrictions`（用现有 `extractStringField`），布尔按 `true/1` 解析（与 `paid_story` 同风格）。`engine.zig`：新增 `interludeLoop`，字符串字段按 `replaceOwned` 持有后再跨线程；`InterludeOptions` 由 `FarmOptions` + 新字段构造。DTO 结构不改；若发现必须改 `api.zig`，同步改 `ui/src/types.ts` 并互相对拍。

### 2.5 模板资产与许可证

从 MaaFgo 搬入（逐条在 `games/fgo/templates/README.md` 登记「文件名 / 上游路径 / AGPL-3.0」）：

- `chaldea_gate/主界面页签-迦勒底之门.png`（base `image/`）
- `chaldea_gate/幕间物语-cn.png`（cn `image/chaldea_gate/幕间物语.png`，预裁 `[776,210,200,68]`）
- `free_quest/clear.png`（base，完成角标）
- `跳过剧情` 相关按钮模板（base `pipeline/跳过剧情.json` 引用）
- `主线限制-打开自动编队` 相关模板（base pipeline 引用）
- 可选：`幕间物语_红.png`（旧式徽章入口，本次主链不用，除非做兼容）

查找顺序走 `TemplateStore`：区服子目录优先 → 主目录 → fallback 区服 → fallback（`-templates-fallback games/fgo/templates`）。

### 2.6 验证方案

**单测**（仅用户明确要求时运行 `zig build test`）：

- 按 `task_daily.zig:505-691` 的 `ScriptedDevice` + `pastePixels` 范式合成幕间列表帧
- 测：行候选（亮卡/暗卡/地图背景）、OCR 分类（含 `ap0`、字距拆分、锁定文本）、`accepted`/`uncertain` 判定、`same_list` 稳定性、点击点派生、剧情计次、上限停机
- 测试帧可用 MaaFgo 模板拼接（注意 AGPL 登记），或纯合成色块避免资产问题

**真机调试**（严格按 `AGENTS.md` + `docs/mcp.md`）：

1. 不与 `automation-server` 同时连同一设备
2. `connect_device` → `screenshot(inline=true)` 看图
3. `match` 量迦门页签 / CN 幕间页签分数与 `center_x/y`；`match_any` 复现任务分支
4. `start_task`（`interlude`，带 `max_challenges` 等选项）→ `events` 看日志 → `stop_task`
5. 阈值语义：分数越低越像，`score <= threshold` 才命中；幕间页签按 MaaFgo 0.85 起步，实机校准
6. 幂等场景先确认免费/可打按钮确实不存在再跳过；有偿石只能显式开启

**构建**：`zig build` 编译即可；UI 改了才跑 `nsh check` / `nsh build App.tsx`。

### 2.7 落地顺序（里程碑）

1. **模板**：导入并登记 MaaFgo AGPL 模板；`zig build` 确认 `TemplateStore` 能加载
2. **识别层**：`detect_interlude.zig` 行候选 + 逐行 OCR 分类 + 界面判定 + `same_list`；单测（如获准）
3. **战斗抽出**：`task_farm.zig` 抽 `fightOnce` / `eatApple`，保持 farm 行为不变，`zig build` + 现有 farm 逻辑对照
4. **状态机**：`task_interlude.zig` 主循环 + 限制编队 + 剧情跳过 + 回列表 + 防循环恢复
5. **接线**：HTTP 选项解析 + `engine.zig` 的 `interludeLoop` + `tasks.zig` 选项声明
6. **验证**：MCP 真机闭环 + 日志/事件核对；按证据微调阈值与 ROI

### 2.8 风险与待确认

| 风险 | 说明 / 对策 |
|---|---|
| OCR 能力差异 | MaaFgo 用 det+rec + 白字颜色过滤；本工程 `ocrText` 是裁剪 rec-only。CN 实机字体/背景可能不稳 → 通过 MCP 截图校准；必要时给 `Context` 补 `ocrArea`（det+rec 多行，无 bbox 也可按行裁剪） |
| 模板 crop 语义 | MaaFgo 的 `crop` 是运行时裁模板；本工程预裁成独立文件，需在登记中注明来源裁切参数 |
| 区服覆盖层级 | MaaFgo 同路径不同层累积候选，CN 故意换文件名；本工程 `TemplateStore` 是「区服优先→主目录→fallback」，按实际行为适配 |
| 固定 swipe 坐标 | MaaFgo pipeline 的 `[980,...]` 等是字面坐标；按点击纪律改为 ROI 派生 swipe 端点 |
| 战后再判定 | 「幕间开放/资料更新/追加语音」三弹窗叠加是历史坑，连点空格 + 高置 DROPITEM 矩形双保险 |
| 助战方式 | MaaFgo 的「幕间与强化-助战方式」三案 + `fallback_after_refresh`；本工程已有 `support_json`/`support_template`，可在选项里先支持「定向模板 / 首个可用」两案，Chaldea 配置按证据后补 |
| 保持 farm 行为 | 抽出 `fightOnce` 时不能改变 farm 自身循环语义；抽出后先 `zig build` 并对照 |
| 选项统计口径 | `tasks.zig` 实际 23 条而文档写 22/23，本次不动计数口径，测试仍用 `>= 20` |

---

## 3. 执行前置条件

- 代码实施在**单独 worktree** 做；当前工作树只维护本文档，不改代码
- 真机验证需 MuMu/设备可用且 `automation-mcp` 可连接（当前仅 MuMu 在连）
- 运行单元测试需用户明确指定（默认只 `zig build`）
- **当前工作树有未提交改动（非本次任务产生）**：`games/fgo/core/detect.zig`、`framework/vision/opencv_shim.zig`（涉及 shim 匹配/fail-closed，且在我核对期间内容仍在变化）。worktree 实施前务必以最新基线为准，勿覆盖或重复这些改动

---

## 4. 实时细化探查（2026-12-13 第二轮，代码实施前核对）

### 4.1 模板资产已核实清单

MaaFgo 模板文件已逐一确认存在并读取尺寸，可直接导入（**尚未导入工作树**，留待 worktree 实施）：

| 目标文件（相对 `games/fgo/templates/`） | 上游源文件 | 实测尺寸 | 用途 / 阈值 |
|---|---|---|---|
| `chaldea_gate/主界面页签-迦勒底之门.png` | `MaaFgo/assets/resource/cn/image/chaldea_gate/主界面页签-迦勒底之门.png` | 210×45 | 主界面迦门页签；base 版 211×49，CN 版优先；thr 0.8，ROI `(620,90,615,620)` |
| `chaldea_gate/幕间物语.png` | `MaaFgo/assets/resource/cn/image/chaldea_gate/幕间物语.png` | **200×68** | 已等同源 pipeline 的 crop `[776,210,200,68]`，**无需运行时裁剪**；thr 0.85，ROI `(650,95,585,605)` |
| `后退按钮.png` | `MaaFgo/assets/resource/cn/image/后退按钮.png` | 129×31 | 列表/地图返回；thr 0.8，ROI `(0,0,230,100)` |
| `battle/是.png` | `MaaFgo/assets/resource/cn/image/battle/是.png` | — | 跳过剧情确认弹窗；thr 0.8，ROI `(756,535,144,49)` |
| `free_quest/clear.png` | `MaaFgo/assets/resource/base/image/free_quest/clear.png` | 116×23 | 地图行完成角标；ROI `(624, y+100, 200, 75)` |

导入时必须在 `games/fgo/templates/README.md` 按上表逐条登记（AGPL-3.0 红线，格式沿用现有 `summon/` 表）。

### 4.2 剧情跳过（复用 MaaFgo `跳过剧情.json`，无需新按钮模板）

- 跳过按钮**靠 OCR 识别**，不靠图像模板：ROI `(1143,24,80,35)`，expected `跳过` / `SKIP`，`only_rec:true`，thr 0.5。文档明确「国服『跳过』被拆成『跳』『过』，整行识别避免」。
- 点击跳过后检查确认弹窗：模板 `battle/是.png`，ROI `(756,535,144,49)`，thr 0.8；无弹窗则视为跳过完成。
- 点击后等 4 秒切换动画（`战斗-剧情切换等待`，`post_delay:4000`），避免旧帧重复触发 SKIP。
- 剧情也可能直接回列表；必须组合「可能已在主界面」检查后停止盲点，再继续扫描。
- automation 落地：`skipDialogue()` 用 `ocrText((1143,24,80,35))` 找「跳过/SKIP」→ 点识别框中心 → `ctx.match("battle/是", (756,535,144,49), 0.8)` 命中则点中心 → 等 4s → 回面板判定。

### 4.3 限制编队（来自 `主线限制编队.json` + 幕间 pipeline）

- `幕间-先发成员不足`：OCR `(360,55,620,110)` = `^先发成员不足$` thr 0.8，且须同时有 `主线-编队弹窗关闭保底`（OCR `(490,520,300,120)` = `^关闭$`/`^閉じる$`，thr 0.8）；命中点关闭按钮，`post_delay 500`。
- `幕间-第三个先发位空缺`：OCR `(440,263,187,77)` = `^选择$` thr 0.8，仅识别不点。
- `主线限制-打开自动编队`：And（队伍确认页 + `formation_confirmation_lighting` 自定义识别 + OCR `(260,640,85,75)` = `^自$`/`^自动(编队|编成)?$`/`自動編成` thr 0.8），`box_index:1` 点击，`post_delay 700`。
- automation 简化落地：用 `detect.isBattleFormation()` 代替「队伍确认页」，用 `ocrText((260,640,85,75))` 找「自/自动编队/自动编成/自動編成」，命中点该 OCR 区域中心；再用 `(440,263,187,77)` 的「选择」复核是否仍缺员。无证据则停机并提示用户手动补第三个先发位。

### 4.4 代码落点细化（供 worktree 实施照做）

#### `games/fgo/core/detect_interlude.zig`（新增，纯识别，不抓屏）

- 常量 ROI（全部 `vision.Rect{x,y,w,h}`，1280×720）：
  - `gate_tab = (620,90,615,620)`、`gate_title = (940,0,340,90)`
  - `interlude_tab = (650,95,585,605)`、`list_title = (1000,0,280,90)`、`list_close = (0,0,175,90)`
  - `row = (624,95,610,615)`、行 OCR = `(765, y, 335, h)`、标题色带 = `(777,95,308,520)`
  - `back = (0,0,230,100)`、`restriction = (360,55,620,110)`、`popup_close = (490,520,300,120)`
  - `auto_formation = (260,640,85,75)`、`third_slot = (440,263,187,77)`
  - `skip = (1143,24,80,35)`、`confirm_yes = (756,535,144,49)`、`return_list = (0,90,190,90)`
- 对外 API 建议：
  - `hasText(ctx, roi, needle) bool` / `hasAnyText(ctx, roi, needles) bool`（`ocrText` + `indexOf`，负责 free）
  - `rowCandidates(alloc, img) ![]Candidate`：`row` 区内 x790–1085 逐行采样，HSV 暖色 `(3,55,40)~(35,255,255)`（转成 RGB 近似：高饱和度橙棕、亮度 ≥135），暖色比 ≥0.40，行高 28–170；暗卡（亮度 <135、暖色比 ≥0.12）单独标记 `dim`
  - `classify(ctx, row, dim, map_mode) Judgment`：`Judgment{accepted:?Kind, uncertain:bool, locked:bool}`；`Kind = {battle, story}`
  - `isGatePage(ctx)` / `isInterludeList(ctx)` / `isOnMap(ctx, detect)` / `hasRestriction(ctx)` / `hasSkip(ctx)` / `hasConfirmYes(ctx, detect)` / `hasAutoFormation(ctx)` / `hasThirdSlotSelect(ctx)` / `hasReturnToList(ctx)`
  - `signature(ctx) ?Signature` + `same(a,b) bool`：x777–1085 标题色带按行暖色分组，记录每组 top y（最多 16 组）+ 灰度均值；`count` 相同、`|gray差|<1.5`、各 top 差 ≤2px 视为同一列表
- 分类规则（逐字平移 MaaFgo `:193`）：`accepted = (interlude && ap) if map_mode else (stage || (ap && (interlude || progress)))`；`ap0` 算证据；锁定文本（CN「后开放/未开放/未解锁/未开启」，负向排除「済/中」）；完成角标 `clear/クリア済み/完成`；绿 Free 行在地图模式拒绝且不算 uncertain；整屏 0 行且无空态证据 → 强制 uncertain。
- 点击点：`row.x + min(326, row.w-5)`、`row.y + min(74, row.h-5)`（源 `[950,y+74]` 即 x624+326，**识别矩形派生**，非写死坐标）。

#### `games/fgo/core/task_interlude.zig`（新增，状态机）

- `pub fn run(ctx: *context.Context, opts: task_farm.FarmOptions, progress: task_farm.Progress) bool`
- 直接使用 `FarmOptions` 新增字段（见下），不另建 Options 结构
- 主循环按第 2.3 节伪代码；`locate/scanEntries/enter/settleBackToList/handleRestrictedFormation/skipDialogue/reenterFromHome` 均为私有 `fn`
- `fightOnce` 复用 farm 抽出函数；`eatApple` 复用 farm 公有化函数
- 助战复用 `support_mod.choose(ctx, &detect, &cfg, opts.settle_ms)`；配置用 `support_mod.parseConfig` + `opts.support_template`
- 翻页 swipe 用 `vision.toNormalized` 从列表 ROI 中心派生端点，不写死字面坐标

#### `games/fgo/core/task_farm.zig`（最小改动）

- `fn eatApple` → `pub fn eatApple`（行为不变）
- 抽出 `pub fn fightOnce(ctx, mode, cfg, plan, max_turn, progress) FightResult`，内容 = 现有 `:283-291` 的 `Battle.init/setPlan/run/deinit` + `exceeded` 判定；原 `run` 改为调用它，保持农场行为逐字不变
- `FarmOptions` **附加**字段（只加不改）：`max_challenges:i64=10`、`skip_story:bool=true`、`auto_handle_restrictions:bool=true`

#### `framework/protocol/http_server.zig`（选项解析）

- 在 `farm_opts` 构造处追加：
  - `.max_challenges = optInt(alloc, body, "max_challenges", 10)`
  - `.skip_story = optInt(alloc, body, "skip_story", 1) != 0`
  - `.auto_handle_restrictions = optInt(alloc, body, "auto_handle_restrictions", 1) != 0`
- 均为通用字段，farm 等任务忽略即可；无需新增字符串字段

#### `framework/engine/engine.zig`（分发）

- 字符串持有块（`:684-691`）的条件由 `farm` 扩展为 `farm or interlude`，让幕间复用 `farm_quest/farm_skills/farm_support/farm_support_template/farm_plan/farm_preset` 槽位（同时只有一个任务运行，安全）
- 线程分发的 `farm` 分支后追加 `interlude` → `std.Thread.spawn(.{}, interludeLoop, .{ self, farm_opts })`
- 新增 `fn interludeLoop(self, opts)`，仿 `farmLoop`：`createContext` → `task_interlude.run(&ctx, opts, .{.ptr=self,.set=farmProgressSet})` → `finishTask(self, "自动幕间副本")`

#### `games/fgo/native/task_defs.zig`（任务声明）

- `interlude` 的 `.options` 在 `max_challenges` 之外追加 `skip_story`（bool，默认 `true`）、`auto_handle_restrictions`（bool，默认 `true`），并补 `strategy`/`preset`/`support` 复用说明；`.description` 去掉「骨架」字样
- 任务计数口径不动（实际 23 条，测试仍 `>= 20`）

### 4.5 实施 checklist（worktree 内按顺序打勾）

- [x] 导入 4.1 的 5 个模板 + `games/fgo/templates/README.md` 登记 AGPL 来源（2026-12-13，worktree `dev`）
- [x] `detect_interlude.zig`：ROI 常量、`hasText`、`rowCandidates`、`classify`、`signature/same`、界面判定 + 单测（单测已写，按纪律未运行）
- [x] `task_farm.zig`：`eatApple` 公有化、抽 `fightOnce`/`readPlanFile`、`FarmOptions` 加三字段，`zig build` 验证 farm 行为未变
- [x] `task_interlude.zig`：状态机全链路（含剧情计次、fail-closed、防重进）
- [x] `http_server.zig` + `engine.zig` + `tasks.zig`（另含 `mcp.zig`/`docs/mcp.md`）：选项与分发接线
- [x] `zig build` 通过（Zig 0.17.1，automation-server/automation-mcp 双目标）；UI 未改，`nsh check` 跳过
- [ ] MCP 真机闭环：`connect_device` → `screenshot(inline=true)` → `match` 迦门/幕间页签 → `start_task` → `events` → `stop_task`（本机 MuMu 被另一 agent 占用，待设备空闲）
- [ ] 按实机分数微调阈值/ROI，把校准结果回填本文档

### 4.6 风险补充

- `detect.zig` / `opencv_shim.zig` 的已有未提交改动使模板匹配在 shim 缺失时 fail-closed；幕间识别若走 `ctx.match` 同样依赖 shim，真机调试前需确认 `-Dopencv=true` 构建路径可用，并以最新工作树内容为准
- `ocrText` 是 rec-only 裁剪识别；幕间页签/标题/锁定文本都依赖它，若 CN 实机识别不稳，优先补 `Context.ocrArea`（det+rec）或给关键判定加模板双证据，不要放宽 fail-closed
- 模板 `幕间物语.png` 已是 200×68 裁图，不要再按 pipeline 的 `crop` 二次裁剪，否则模板尺寸与 ROI 不匹配

---

## 5. 真机调试问题记录（2026-12-13，MuMu 国服 `mumu:0`，全程 `automation-mcp`）

> 调试纪律：所有分数来自 `match`，日志来自 `events`，不手敲 screencap。
> 模板匹配为 SQDIFF_NORMED（分数越低越像，真匹配约 0.003~0.02，误匹配 >=0.1）。

### 5.1 为什么不是从列表最上面那一条开始打

`scanEntries` 原本只做**一次**整屏下滑归位。真机列表长、起始位置又在中段，单次滑动到不了顶，于是从中间开始扫描。
实测日志：页0 候选0 `y=236 unc=1`（最上面那行是未开放条目，被判 uncertain 跳过），候选1 `y=424 acc=1` 被选中——看似「没从最上面打」。
**修复**：归顶改为连续 4 次整屏下滑（端点仍由 `il.row` ROI 派生），再从顶部逐行扫描；最上面的未开放条目按 fail-closed 跳过，下一个已开启条目才是目标。

### 5.2 问题清单与修复

| # | 现象与证据 | 根因 | 修复 |
|---|---|---|---|
| 1 | 进迦门后直接点了顶部「每日任务」：`幕间物语` 模板对它得分 0.268，阈值 0.85 仍 `found=true` | MaaFgo 的 0.8/0.85 是 CCOEFF（越高越像），本项目 SQDIFF 越低越像；照搬等于「几乎什么都命中」 | `detect_interlude.zig`/`task_interlude.zig` 全部 0.8/0.85 → **0.08** |
| 2 | 迦门页没滚到幕间物语位置就硬匹配，报「未找到幕间物语页签」 | 归位只滑一次，且用整屏滑动会跳过入口 | 进迦门先 4 次下滑归顶，再用 `swipeStepEnds`（ROI 派生的小步端点）逐屏下滑 + 每停一次识别 |
| 3 | 进了幕间列表却不认，继续在列表里滑到底 | `isInterludeList` 要求左上「关闭」OCR，但该按钮带菱形图标，rec-only 读成「《翔」而非「关闭」 | 改用「后退按钮」模板（实测 0.0048）+ 标题 OCR 双证据 |
| 4 | 3 个行候选 brightness≈195/warm≈0.94，但全部 `unc=1`，空滑 2 分钟 | rec-only OCR 把整行 144px 压扁成空串（实测返回 `""`），分类拿不到「前往故事/任务进行进度/AP0」证据 | `rowText` 分 4 条 36px 窄带 OCR 后拼接（40px 窄 ROI 实测能正确读出「安哥拉曼纽」） |
| 5 | 点条目后报「点击后仍停在列表」 | 弹出「该关卡将在战斗前进行编队。是否开始关卡？」确认框，代码没处理 | 导入 MaaFgo `cn/image/开始.png`（登记 AGPL），`enter()` 用 `ctx.match("battle/开始", …, 0.08)` 命中中心点击 |
| 6 | 剧情跳过确认框弹出后反复点右上「跳过」（日志连续 30+ 次 (1183,41)），卡死 | 确认框弹出后「跳过」仍可见，`hasSkip` 每次都先命中 | `clearDialogs()` 把 `battle/是` 确认判定**提到**跳过之前；任务启动第一步就先 `clearDialogs()`（否则报「未知界面且无后退按钮」） |
| 7 | 「编制限制：限制对象从者不可作为候补队员出击」弹窗挡住队伍确认页 | `hasRestriction` 只认「先发成员不足」，宽 ROI 又把「关闭」压成单字「关」 | 新增 `restriction_title/restriction_close` 窄 ROI（实测 OCR「编制限制」「关闭」）+ 关闭分支 |
| 8 | 关掉编制限制后又弹「自动编成执行确认」 | 没有对应判定 | 新增 `auto_formation_title/auto_formation_button` 双证据，点「自动编成」 |
| 9 | 自动编队过场中点「战斗开始」被吞，任务日志已写「战斗开始」但游戏仍停在队伍确认 | 点击时机太早，过场动画期间输入被忽略 | `fightAndSettle` 改为有界重试 8 次：每轮重新 `refresh()` + 模板命中中心点击，直到 `isTurnBegin()` |
| 10 | 胜利后停「战斗结果」页不推进，`Battle.run()` 不退出 | `isBattleFinished` 只查左上 `dropitem` 角标（110,30~264,76），国服结算页没有该角标 | `Detect.isBattleResult()` OCR「战斗结果」（实测 (520,30,250,60) 读对）并入战斗结束判定 |

### 5.3 实测结果

- 完整链路走通：迦门页签 → 幕间列表 → 选条目 → 跳过剧情（计次）→ 编制限制/自动编队弹窗 → 进战斗 → **自动打满 9 回合胜利**（2/2 波、剩 0 敌，御主经验 +44,380）。
- 自动战斗本身正常：选卡、攻击、额外攻击/过量伤害、NP 蓄积都无异常。
- **未放技能**：日志「从者 0,0,0」=`getFieldServantId` 未识别，`Turn.dispatchSkill()` 无技能表可用。要放技能需传 `strategy=classic` + `skills` JSON 或 `preset=burst/np-loop`，或修好从者 ID 识别。
- 阈值校准：`主界面页签-迦勒底之门` 0.0034（中心 832,522）、`幕间物语` 0.0032（中心 876,448）、`后退按钮` 0.0048、`battle/开始` 0.0003、`battle/是` 0.0193、`battlebegin` 0.0041（中心 1170,671）——统一 0.08（battlebegin 沿用 0.05）均有充足余量。

### 5.4 遗留

- 结算页退出（#10）与开战重试（#9）改动已编译通过，需再跑一轮完整闭环确认。
- `#5` 导入的 `battle/开始.png` 与 `README.md` 的来源登记尚未提交。
- 本轮所有改动都在主工作树未提交，dev worktree 停在旧提交 `4299778`。
