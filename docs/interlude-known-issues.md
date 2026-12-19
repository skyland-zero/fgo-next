# 幕间物语任务已知问题

> **状态更新（2026-12-19）**：幕间物语自动化（`interlude`）整体已实机测试通过；以下 2026-12-14/15 条目中标记「尚未重建/待重建」的修复大多已在后续多轮长跑中重建生效（如 `isScrollAtTop` 回顶改为拖动滚动条+签名兜底、`reentered_at` 守卫、结算提示模板/OCR、受限自动编队、礼装详情页返回）。仍待跟进的开放项统一追踪于 [todo.md](todo.md)（包括 `梦之终结` 3/4 四血条 Boss 策略补强、偶发 `0xC0000005` 崩溃排查、少量无正样本静态 OCR 替换）。以下保留原始排障记录供回溯。

## 2026-12-14 进入幕间列表未滚动回顶部

**现象**：任务进入「幕间物语总列表」后，没有从顶部第一个条目开始扫，而是从列表中间位置开始。
- 第一次运行日志：`[log#20] 当前不在幕间列表顶部，先滚动回顶部`，随后候选行 y=194。
- 第二次运行日志：只有 `已进入幕间物语总列表`，没有回顶日志，候选行 y=161（不同位置）。
- 用户实机观察：进入幕间物语时没有回顶、不是从顶部第一个任务开始。

**根因**：`scanEntries()` 用 `il.isScrollAtTop(ctx)`（右缘 x=1253..1259 / y=105..140 的单点亮度 >=185）
判断是否需要回顶。该启发式会误判——列表未到顶时也可能返回 true，于是整段回顶逻辑被跳过，
直接从当前（非顶部）位置扫描。

**修复（已改源码，尚未重建生效）**：`games/fgo/core/task_interlude.zig` 的 `scanEntries()`：
1. 进入总列表时不再看 `isScrollAtTop`，只要 `skip_next_reset == false` 就无条件执行回顶下滑。
2. 循环内移除 `isScrollAtTop` 的单帧提前 break，改用「连续两次下滑后列表签名不变」
   （`il.same` / stable_top>=2）判定确已到顶；已在顶部时最多多花 2 次下滑，无副作用。

**生效条件**：下次 `zig build -Doptimize=ReleaseFast` 并重启 automation-mcp/任务后生效。
正在运行的任务不受影响（已映射旧二进制）。

**验证办法**：重启后看日志应出现 `确保幕间列表已滚动至顶部`，且首个候选行为列表第 1 项。
## 2026-12-14 结算后重进列表仍失败（每场胜利后停机）

**现象**：战斗胜利后进入结算，`backToList()` 立刻报 `结算后重进列表仍失败，停机保留现场`，
任务结束（完成 0 个，战斗 1 场）。日志显示胜利到报错约 35s，期间无其他识别日志。

**根因**：启动时执行 `r.reentered_at = 0;`，而首场胜利时 `r.completed` 仍为 0
（completed 在 `backToList()` 成功之后才自增）。于是 `backToList()` 里的守卫
`if (self.reentered_at == self.completed)`（0 == 0）误判为「已经重试过重进」，直接停机，
从不真正调用 `reenterFromHome()`。

**修复（已改源码，尚未重建生效）**：`games/fgo/core/task_interlude.zig` 启动分支删除
`r.reentered_at = 0;`。`reentered_at` 保持 `Runner` 初值 -1，使 `backToList()` 在
首场结算失败时可真正重试一次 `reenterFromHome(true)`；仍保留「同一完成数不重复重进」的防环语义。

**当前缓解**：监控脚本已开启意外结束自动重启（最多 6 次），任务可继续刷，
但每场胜利后仍会经历一次停机+重启，效率低。**需重建后彻底解决。**
## 2026-12-14 结算页「请点击游戏界面」停留较久

**现象**：第二场胜利（15:47:05）后停在「战斗结果 / 请点击游戏界面」结算页，
约 45s 后（15:47:48）才回到幕间列表并进入下一关。期间无新日志，监控 idle 达到 35s。
用户观察到卡在结算页，稍后自行恢复。

**分析**：`task_farm.settleBattle()` 用 `settle/tap_hint` 模板（ROI x350..930 / y580..700）识别后点击；
`finishSettlement()` 也有 `il.hasTapHint()` 分支。此帧 OCR「请点击游戏界面」可见，
但模板命中/点击生效存在延迟，导致结算链多轮轮询后才推进。属于慢而非死锁。

**建议（未改）**：后续可给结算链加阶段性日志（进入/点击/离开），并缩短无效轮询；
当前不影响连续刷本，先观察复现频率。
### 根因确认（2026-12-14 补充）

对比当时截图与模板：
- 用户画面：`战斗结果` + 暗底白字 `请点击游戏界面`，没有箭头条/蓝色渐变。
- `games/fgo/templates/settle/tap_hint.png`：带左右箭头 + 亮蓝渐变条的旧版样式。

因此 `tapTmpl(ctx, "settle/tap_hint", ROI, 0.15)` 分数 > 0.15，**命中失败，不点击**。
而 `isSettling()` 里的 `settle/result_title`（`战斗结果` 标题）仍能命中 → 一直返回 true。

`settleBattle()` 底部原逻辑：
```
if (isSettling(ctx)) { saw_settle = true; idle_ticks = 0; }
else if (saw_settle) { idle_ticks += 1; if (idle_ticks >= 22) break; }
```
结算界面没被点掉时 `isSettling` 恒真，`idle_ticks` 被反复清零，**永远不会触发 idle 退出**，
只能空转满 80 轮（每轮抓帧 + 4 个模板匹配 + 70ms 睡眠）。

更糟的是结算链会调用 `settleBattle()` **两次**：
1. `fightOnceFull()` 检测到 `isSettling` → 调一次；
2. `fightAndSettle()` 拿到 `result.won` 后 `finishSettlement()` → 再调一次。

两次 80 轮空转 ≈ 40-50s，正好对应观测到的 45s 卡顿。最终是 `finishSettlement()` 里
基于 OCR 的 `il.hasTapHint()`（识别 `请点击游戏界面`）兜底点击才把流程推过去。

### 修复（已改源码，待重建生效）

`games/fgo/core/task_farm.zig` 的 `settleBattle()`：
1. 第 4 步 `settle/tap_hint` 模板命中失败后，加 OCR 兜底：
   在 ROI (350,580,580,120) 识别 `请点击游戏界面 / 点击游戏界面 / 点击屏幕`，命中即点 ROI 中心。
2. `isSettling(ctx)` 为真但无任何可行动作命中时，改为 `idle_ticks += 1`，
   达到 30 轮有界退出，让上层 `finishSettlement()` 的 OCR 分支接管，杜绝双 80 轮空转。
### 补充实例：技能获得强化结算页（2026-12-14）

用户再次截图：`技能获得强化 / SKILL POWER UP` 页面，底部仍是 `请点击游戏界面`。
这是与「战斗结果」不同的另一种结算变体（奖励页背景、标题都不同），
但可行动作同样是底部那句提示。旧模板 `settle/tap_hint.png`（蓝色箭头条）依旧匹配不上，
所以会复现同样的空转。上面的 OCR 兜底（ROI 350,580,580,120 识别「请点击游戏界面」）
不依赖背景，对这一页同样生效。
## 2026-12-14 长时间运行后 automation-mcp 崩溃（0xC0000005）

**现象**：任务连续运行约 5.5 小时后，21:16:04 automation-mcp 以退出码 `3221225477`
（0xC0000005，访问违例）崩溃。当时正处于战斗 T2（从者 184,355,440）。
监控脚本未识别子进程死亡，继续对其发 RPC，全部超时，任务停机近 2 小时未恢复。

**修复（监控层，已生效）**：
1. `games/fgo/tools/interlude_watch.mjs`：监听 automation-mcp 子进程 `exit`，非正常退出时记录 fatal 并
   `process.exit(2)`；正常收尾置 `shuttingDown` 标志避免误重启。
2. 新增 `games/fgo/tools/watch_supervisor.mjs` 守护进程：监控脚本以非 0 退出时，5 秒后自动重启；
   正常退出（收到 STOP_INTERLUDE）则不重启。
3. 当前由守护进程（PID 22860）常驻托管，已验证在 23:11 自动拉起任务并恢复正常刷本。

**待查**：崩溃根因未定位（WER 无 automation-mcp dump）。疑似长时间运行的内存问题或
特定帧上的模板匹配/OCR 访问越界。后续若复现需收集更详细的崩溃上下文。
## 2026-12-15 受限幕间「梦之先后」必须先从助战选 Napoleon

**现象**：任务反复选中「梦之先后」后停机（完成 0 场）。编队页左侧提示
「编队限制 / 拿破仑 / 由于未持有该从者，请从助战中进行选择编队」。
OCR 对该编队页与随后弹出的「自动编成执行确认」弹窗**全部返回空**，
旧 hasAutoFormation() / hasAutoFormationConfirm()（纯 OCR，且弹窗 ROI 位置错位：
标题写在 y≈120 却查 y=70，按钮在 y≈557 却查 y≈597）双双失效 →
点不到自动编队入口 → 走「跳过该幕间」→ 任务结束/重启循环。

**MCP 实测确认的有效路径**（手动点击验证，2026-12-15 03:00）：
1. 编队页左下「自动编队」按钮，实测中心 (298,681)，模板命中 score=0.005。
2. 弹出「自动编成执行确认」对话框，右侧「自动编成」按钮，实测中心 (925,557)。
3. 点确认后游戏**自动从助战选出指定的限定从者**填入先发位（画面显示弓兵 +「编队限制」标记）。
4. 点「决定」回到队伍确认页（此时按钮变「战斗开始」），任务原流程即可开战。

**修复（已改源码并重建验证）**：
- 新模板 games/fgo/templates/settle/auto_formation_btn.png（从左下按钮截图裁剪）。
- 新模板 games/fgo/templates/settle/auto_formation_confirm_btn.png（从确认弹窗截图裁剪）。
- detect_interlude.zig 新增 findAutoFormationBtn() / findAutoFormationConfirmBtn()（模板命中，
  MatchHit.x/y 即按钮中心）；hasAutoFormationConfirm() 改为「模板 OR 旧 OCR」。
- task_interlude.zig 的 handleRestrictedFormation() 在 OCR 找不到自动编队入口时，
  先用模板命中左下按钮并点击；clearDialogs() / 开战循环 / 受限分支三处确认点击统一走
  tapAutoFormationConfirm()，取模板命中中心，OCR 兜底才用旧固定矩形。
- 实测点自动编队后限制提示消失，战斗正常开始（T1→T7 多血条 Boss 仍在打）。
### 补充：牵绊等级提升页导致结算慢（2026-12-15 诊断，已改源码待重建）

实测 `03:10:48 胜利 → 03:11:38 进下一关`，中间 50s 无有效动作；`03:11:13` 截图为
「牵绊等级提升」全屏页：底部「请点击游戏界面」被白色从者立绘与经验条压住、低对比度，
OCR 读不到；`settle/tap_hint` 旧箭头模板也不匹配。但 `isSettling()` 靠「战斗结果」
标题仍为真 → `settleBattle()` 无动作空转到 30 轮上限；`hasTapHint()` 标题词表又没有
「牵绊等级提升」→ `finishSettlement()` 只能盲点 attackRect 推进。两轮空转合计 ~50s。

修复（源码已改、未重建）：
- `detect_interlude.zig` `hasTapHint()` 的 reward_title / power_up_title 词表加「牵绊等级提升」。
- `task_farm.zig` `settleBattle()` 第 4 步后加 4b：标题 ROI OCR 命中「牵绊等级提升」
  即点 `tap_roi` 中心推进，不再空转。
### 补充：自动编成确认弹窗的第二种变体（2026-12-15，已改源码待重建）

03:39:43 选中「仰望白」后停在三按钮版「自动编成执行确认」弹窗：左侧
「不进行自动编成」、中间「详细设定」、右侧「自动编成」（按钮 y≈568..630，
比两按钮版下移约 40px）。旧模板只在 y≈528..586 处匹配，ROI 高度 85 也盖不住新位置，
导致 hasAutoFormationConfirm() 失效 → 03:40:58 等待编队界面超时 停机（监控自动重启 1 次）。

修复：auto_formation_confirm_roi 扩为 (780,510,300,140)，
findAutoFormationConfirmBtn() 依次尝试新模板 settle/auto_formation_confirm_btn2.png
（从该帧右侧按钮裁剪）与旧模板，命中即取中心点击。
### 补充：礼装详情页导致「未知界面」停机（2026-12-15，已改源码待重建）

06:44:39 胜利后，滑落到「获得报酬」页的盲点误开礼装详情「黑勾玉」，
左上按钮是「关闭」而非「返回」，后退模板匹配不到 → `reenterFromHome()` 连续
16 tick 找不到后退按钮，06:45:34 停机；监控自动重启 6 次后达到上限退出，
游戏最终停在剧情对话页（MCP 手动跳过 + 点「是」+ 点奖励页后已恢复到幕间列表）。

修复：`detect_interlude.zig` 的 `findBack()` 在模板未命中时，若左上 ROI
(0,0,110,80) OCR 读到「关闭」，返回该 ROI 中心作为识别驱动的点击点。