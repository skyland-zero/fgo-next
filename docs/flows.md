# TS/JS 流程任务（进程内 QuickJS）

## 概览

- 任务流程用 TS 写：`games/<game>/flows/<id>/flow.ts`，开发期用 Bun 打包成同目录 `flow.js`（编译产物，**不入库**，已列入 `.gitignore`；克隆后需先运行 `bun dev/build_flows.ts` 和 `bun games/fgo/tools/build_strategies.ts`，`start.ps1` 会自动执行；`games/demo_game` 用 `bun dev/build_flows.ts games/demo_game/flows`）。
- 运行时由 `flow_quickjs.dll`（quickjs-ng 0.18.0 引擎 + `framework/flow/quickjs_bridge.c`）在进程内执行，每个任务运行独立 `JSRuntime/JSContext`，任务线程独占。
- DLL 与 `automation_stb.dll` / OpenCV shim 同模式：主 exe 不链接 libc，Debug 自研后端仍可约 4s 增量编译；DLL 缺失或 ABI 不匹配时 flow 任务 fail-closed，原生任务不受影响。
- 识别（模板匹配/OCR/OCR 模型/卡牌打分）全部留在 Zig；TS 只做流程分支与策略，且只能通过粗粒度 `FlowContext` 调 Core。

## 目录与打包

```text
games/fgo/
  flows/
    _shared/            # FGO 通用 TS 编排积木（打包器自动跳过，按需内联进各 flow.js）
      README.md         # 共享模块总表 + Zig Native 热点清单（新建 flow 前先查）
      capabilities.json # 各共享模块依赖的 templates/native_tasks/ocr 声明
    spike_demo/
      flow.json         # manifest + capabilities
      flow.ts           # 源码
      flow.js           # dev/build_flows.ts 生成，勿手改
  types/fgo.d.ts        # FlowContext 类型契约
```

```powershell
bun dev/build_flows.ts                       # 打包 games/fgo/flows 下所有含 flow.ts 的流程
bun dev/build_flows.ts <flowsDir>            # 可选：指定其他流程目录
bun dev/build_flows.ts --skip id1,id2        # 可选：跳过指定流程（如存在并发编辑时）
```

若 `<flowsDir>/_shared/capabilities.json` 存在，打包器会递归追踪相对 `import`（忽略注释与 `import type`）的传递依赖，并在目标 `flow.json` 漏声明对应 `templates` / `native_tasks` / `ocr` 时直接报错失败。流程源码约定：`export default { run(ctx) { ... } }`。打包器生成单文件 CJS 并包一层，导出全局 `run(ctx)`；禁止外部 `require`。运行时不依赖 Bun/Node。

可选 hooks：在默认导出的 `hooks` 对象中定义，或作为命名导出函数（如 `export function onTurn`）：

```ts
export default {
  async run(ctx) { await ctx.runNative("fgo.battle-once", "{}"); },
  hooks: {
    onTurn(ctx, state) {
      if (state.turn === 1) return { strategy: "smart" };
      if (state.turn >= 3) return { stop: true };
    },
  },
};
```

目前支持的 hook 是 `onTurn`（FGO 战斗每回合开始前由 `fgo.battle-once` 触发），声明见生成类型 `FlowHooks`。

## flow.json

```json
{
  "title": "流程调试示例",
  "description": "...",
  "group": "其他",
  "phase": "骨架",
  "hint": "运行前提示（可选，UI 以警示条展示）",
  "confirm_text": "任务级二次确认文案（可选）",
  "options": [
    {
      "key": "max_challenges",
      "label": "挑战次数上限(0=不限)",
      "type": "number",
      "default": "0",
      "help": "选项说明（UI 作为副说明/tooltip 展示）",
      "section": "挑战设置",
      "advanced": false
    },
    {
      "key": "strategy",
      "label": "回合策略",
      "type": "select",
      "default": "auto",
      "choices": ["auto", "smart"],
      "choice_titles": ["auto · 全自动最优", "smart · 状态感知评分"]
    }
  ],
  "capabilities": {
    "templates": ["summon/"],
    "native_tasks": [],
    "ocr": false,
    "limits": {
      "memory_mb": 16,
      "stack_kb": 256,
      "max_run_ms": 60000,
      "checkpoint_bytes": 16384
    }
  }
}
```

- `capabilities.templates`：模板名前缀白名单；包含 `""` 表示允许全部；空数组表示不允许任何模板（fail-closed）。
- `capabilities.native_tasks`：允许 `ctx.runNative` / `ctx.callNative` 调用的 native 任务/操作 id 列表（精确匹配）。
- `capabilities.data`（可选）：允许 `ctx.readData` / `ctx.writeData` 访问的顶层数据文件名白名单（精确匹配，禁止路径分隔符；落盘到 `<安装目录>\<name>`，原子写）。
- `capabilities.ocr`（可选，默认 `false`）：是否允许 `ctx.ocr`；未显式开启时调用会报 `ocr not allowed by flow capabilities`。静态 UI 禁止用 OCR，仅动态内容（关卡/从者名、数值等）在开启后才可读。
- 顶层 `options`：给 UI/MCP 展示的选项元数据（`key/label/type/default/choices/help`，可选 UI 字段 `section`、`advanced`、`choice_titles`，其中 `choice_titles` 必须与 `choices` 等长）；未知字段、重复 key、非法 type、select 空 choices 直接让整个 reload 失败。实际值由 `start_task` 的 opts JSON 经 `ctx.options` 注入，默认值由流程自行合并。
- 顶层可选 `phase`（骨架/待校准/已实机/示例，UI 阶段徽标）、`hint`（运行前安全提示）、`confirm_text`（任务级二次确认）；缺失时按空处理。
- `GET /api/tasks` / MCP `list_tasks` 与 UI WS `snapshot.tasks` 会合并 native 任务与全部 flow 任务：flow 条目映射为 `id="flow:<id>"`、`name=title`，携带 description/group/options/phase/hint/confirm_text；MCP `list_flows` 仍返回注册表原始形态。UI 任务目录由 `bun dev/sync_ui_tasks.ts` 从 flow.json 生成 `ui/src/taskCatalog.generated.ts`（Mock 模式使用），改完 flow.json 元数据后请重新运行。
- 未知 capability 键/非法范围直接让整个 reload 失败。
- 文件路径为 `games/fgo/flows/<id>/`；读不到 `flow.json` 的子目录被忽略，其他非法情况整个 reload 失败。

## FlowContext API

| 方法 | 说明 |
|---|---|
| `runId` | Engine 当前 `task_run_id`，日志/产物/飞书卡片共用 |
| `options` | `start_task` 传入的 opts JSON 解析后的对象（只读）；默认值由流程合并 |
| `log(level,msg)` | 写入任务日志（走 Engine publishLog/SSE/飞书） |
| `refresh()` | 抓一帧，返回 `{seq,width,height}`；设备不可用抛异常 |
| `match(name, threshold?, roi?)` | 当前帧匹配；返回 `{id,name,score,x,y,w,h}` 或 null（`x/y` 为命中中心，`w/h` 为模板尺寸）；模板缺失/无阈值/无权限抛异常 |
| `matchAny(names, threshold?, roi?)` | 按顺序返回首个命中 |
| `matchAll(name, threshold?, roi?, limit?)` | 区域内多目标匹配（阈内 NMS），返回按 y/x 排序的命中数组；`limit` 默认/上限受 64 槽位约束；需要 opencv shim ABI v7 `ocv_match_all`，缺失 fail-closed |
| `waitFor(names,{timeout,interval,threshold,roi}?)` | 每次 refresh 后 matchAny，超时返回 null，取消抛异常 |
| `tapHit(hit)` | 只接受 match/matchAll 返回的命中对象，或 native 识别查询返回的 `hitId`（`tapHit({id: res.hitId})`）；中心点来自识别结果，token 绑定帧序号，`refresh()` 换帧或使用后失效，JS 不能伪造坐标 |
| `tapRoi(roi)` | 点击已识别/已确认 ROI 的中心（OCR 格子、结果动画区、已确认按钮中心等；调用方须先有识别证据） |
| `ocr(roi)` | 仅当 manifest `capabilities.ocr=true` 时可调用；返回 ROI 文本（动态内容专用，静态 UI 禁用） |
| `avgColor(roi)` | 当前帧 ROI 平均 RGB（0..255 浮点），用于按钮/勾选框选中态颜色判定（低饱和灰白=选中、蓝=未选中） |
| `imageStats(roi)` | 当前帧 ROI 的亮度/饱和度/明度均值与中位数（0..255），用于置灰/闭锁行亮度判定 |
| `imageFingerprint(roi)` | 当前帧 ROI 的 64 位像素哈希（十六进制字符串，同帧缓存）；对动画/闪光/加载图标敏感（静止帧也可能变化），列表滚动稳定判定应改用模板锚点布局签名 |
| `snapshot(roi)` / `diffRatio(snap, roi)` | 区域快照 token 与当前帧同尺寸 ROI 的像素差异率（0..1，任一通道差 >24 记为不同），用于滚动/面板是否发生位移 |
| `swipe(x1,y1,x2,y2,ms,holdMs?)` | 归一化坐标滑动（0..1，端点由识别几何派生）；`holdMs` 为终点按住时长 |
| `sleep(ms)` | 可取消等待；取消抛异常 |
| `cancelled()` | 当前任务是否请求取消 |
| `fail(message)` | 抛出错误终止流程 |
| `runNative(taskId, argsJson?)` | 调用 native 任务/操作（需白名单）；当前已注册 `fgo.launch-app`（启动包名）、`fgo.battle-once`（从当前战斗界面打完一场；argsJson 可选 `{strategy,max_turns,profile,skip_story,quest_title,config,plan,preset,skills,forced_npc}`）。`fgo.quest-battle` 已移除，战前准备由 `_shared/quest_prep.ts` 在 TS 编排（AP/苹果、`fgo.support-locate`、编队），战后由 `_shared/settle.ts` 推进 |
| `callNative(taskId, argsJson?)` | 只读 native 查询（需白名单），返回解析后的 JSON；当前已注册 `fgo.servant-locate`（`{servant_id,banned?,layout?}` → `{found,score,second,margin,stem,region,center,rect,rows_detected,hitId?}`）、`fgo.servant-verify`（`{servant_id}` → `{ok,level,level_ok,plus_present,stats_ok,expected_hp?,expected_atk?}`）、`fgo.servant-info`（`{servant_id}` → `{id,name,class,rarity}`）；查询期间 native 可把识别中心注册为帧绑定 Hit token（`hitId`） |
| `readData(name)` / `writeData(name, content)` | 读写 `capabilities.data` 白名单内的流程数据文件（`<安装目录>\<name>`，原子写）；`readData` 文件不存在返回 null |
| `checkpoint(state)` | JSON 序列化保存状态（上限 `checkpoint_bytes`）；若无新版本继续，若已有新版本则中止旧脚本并迁移 |

当前所有原生调用为同步绑定；TS 中 `await` 调用普通返回值合法。`sleep/waitFor` 内部阻塞当前任务线程但按取消令牌中断；`max_run_ms` 通过 QuickJS 中断回调强制终止死循环。点击约束由 API 强制：没有绝对坐标 `tap(x,y)`。

**async / Promise 支持**：`run`/`resume` 可以是 `async` 函数；入口调用后会抽干 QuickJS job queue（`JS_IsJobPending` / `JS_ExecutePendingJob`），从而执行 `await` 续体与 `Promise.then`。返回 Promise 被 reject 时转为任务失败并输出原因；Promise 一直 pending（例如 `await new Promise(()=>{})`）按失败处理并报 unresolved；job queue 执行期间同样检查取消与 `max_run_ms`。

## 模板阈值 meta

每个模板可在 PNG 同查找顺序放置 `<name>.meta.json`（支持 region 子目录）：

```json
{ "threshold": 0.05, "description": "免费单抽按钮（SQDIFF_NORMED）" }
```

- 流程匹配阈值优先级：`match(name, threshold)` 显式参数 > 模板 `meta.json` > fail-closed。
- meta 缺失或非法（非 JSON / threshold 不在 (0,1]）时 flow match 抛异常；原生任务仍按各自常量，不受影响。
- `TemplateStore.reload` 同时清图片缓存与 meta 缓存。
- 任务运行中调用 `reload_templates` 只挂起请求，任务结束后在任务边界执行（避免已持有模板指针失效）。

## 任务启动与热重载

- 任务 id：`flow:<flow-id>`（如 `flow:spike_demo`），通过 `start_task` / HTTP 启动，复用 task_run_id/SSE/飞书日志卡片/MCP 产物。
- 注册表：`FlowRegistry` 启动或首次使用时扫描 `<flows dir>/<id>/{flow.json,flow.js}`；MCP `list_flows` / `reload_flows`。
- 热重载：`reload_flows` 校验 manifest + **只编译不执行**校验 flow.js 语法（`JS_EVAL_FLAG_COMPILE_ONLY`，脚本顶层的语法错误不会等到运行时才暴露，且校验无副作用）后原子替换；失败保留旧版本并返回错误文本。运行中任务持有源码+manifest 快照不受影响；新任务使用新脚本。改完 TS 需重新打包再 `reload_flows`，无需重启 `automation-mcp`/不重连设备。
- 重启入口：`-flows <dir>`（默认 `games/fgo/flows`；main / mcp_main 均支持）。
- **检查点迁移（协作式）**：
  1. 旧任务在安全点调用 `ctx.checkpoint(state)`（state 需可 JSON 序列化，且不超过 `checkpoint_bytes`）。
  2. 若注册表代际未变，checkpoint 仅校验并继续；若已有新版本（`reload_flows` 成功）且流程仍存在，旧 VM 中止，状态由 Engine 取出。
  3. Engine 取最新快照，新建 VM 编译新脚本，调用 `export default { resume(ctx, state) }`（打包器映射为全局 `resume`）；`state` 为 JSON 解析后的对象。
  4. 新版本缺少 `resume` 或 resume 抛错：该 run 失败并保留日志，不静默回退旧版本。
  5. 可连续多次迁移，上限 16 次（防无限热重载循环）。
- 说明：只有调用 `checkpoint` 的流程能迁移运行中任务；未调用者保持旧版本跑完。

## Native 任务注册（混合模式）

- 通用注册表：`framework/flow/native_registry.zig`（id/title/description/run）。
- 游戏模块根：`games/fgo/root.zig`（即构建模块 `neo_fgo_game`），在 server/mcp 启动时调用 `neo_fgo_game.register(&eng)` 注册；同时导出 `http_extension`/`mcp_extension` 注入通用协议层。`games/fgo/native/module.zig` 负责 native 操作与任务注册。
- flow 通过 `ctx.runNative("fgo.login")` 调用；必须同时出现在 `flow.json capabilities.native_tasks` 白名单，否则报 `native task/op not allowed by flow capabilities`；白名单有但未注册报 `native task failed`（日志含 "native 任务不可用"）。
### 原生循环反向调用 TSX Hook

- 原生 Zig 循环（当前为战斗回合）在安全点调用 `ctx.invokeFlowHook("onTurn", argsJson, outBuf)`；FlowRunner 注入的适配器进入同一 VM 的 `globalThis.__flowHooks.onTurn(ctx, state)`，返回值 JSON 写回原生层。
- 未定义该 hook 时返回 `.not_present`，原生循环保持原行为；hook 抛错、返回非法 JSON/字段、超出缓冲或调用失败均 fail-closed，日志记录原因并停止战斗（`aborted=true`，`fgo.battle-once` 返回失败）。
- `onTurn` 参数：`{turn, max_turns, strategy, profile}`；可返回 `undefined/null` 或对象：`{stop?:boolean, strategy?:"smart"|"classic", profile?:"fast"|"safe", max_turns?:number}`（未知字段/非法类型拒绝）。
- hook 可以是 `async`，调用后会像入口一样抽干 job queue；hook 内递归触发另一个 hook 会被拒绝；`checkpoint()` 不允许在 hook 内调用（会作为 hook 失败处理，避免在原生调用栈中途迁移）。

## 类型生成

```powershell
zig build flow-types
```

`dev/gen_flow_types.zig` 从 `framework/flow/types_gen.zig` 的 FlowContext 契约 + `neo_fgo_game.getTaskMeta()`（`games/fgo/native/module.zig` 的 `task_meta`）生成 `games/fgo/types/fgo.d.ts`（含 `NativeTaskId` 联合与 `nativeTasks` 元数据），不要手改。

## 第二游戏包

`games/demo_game/` 为 TSX-only 示例包（`game.json`、独立 `templates/demo/marker.png`、`flows/demo_flow/`、`types/`）。host 已支持 `-game <dir>` 统一从 `game.json` 解析目录（相对 game 目录解析；`ocr` 省略时用共享 `assets/ocr`；显式 `-templates/-flows/-ocr` 仍可覆盖）：

```powershell
bun dev/build_flows.ts games/demo_game/flows
automation-mcp -game games/demo_game -device 127.0.0.1:16384
```

FGO 同样可用 `automation-mcp -game games/fgo ...`（`games/fgo/game.json` 指向同包 `templates`、`tables`、`flows`；OCR 仍共享 `assets/ocr`）。



## TS 战斗策略运行时（共享 flow_quickjs.dll）

- 关卡策略打包产物 `games/fgo/strategies/dist/manifest.json` + `<category>.js` 由 `games/fgo/core/strategy_runtime.zig` 经 `framework/flow/strategy_vm.zig` 加载；复用 `flow_quickjs.dll` 但不占用流程 VM/context：向 `flow_bridge_vm_new` 传全拒绝 host 回调，`vm_eval` 加载调度 prelude + bundle，再经 `vm_call_hook("__strategy", req_json)` 调用纯 JSON 调度函数。
- 策略脚本只接收 JSON 状态、返回 JSON 指令 patch；不暴露 `refresh/match/tapHit` 等流程 ctx 能力（策略不会收到 ctx 对象）。每次调用前空 `eval` 重置桥接层超时起点；单次调用超时/内存受限。
- 运行时热更新按 manifest + bundle 内容哈希检测：变化时新建 VM 执行 `meta` 校验并原子替换，失败保留旧版本；`flow_quickjs.dll` 缺失或首次加载失败则 warn 一次并回落默认智能自动战斗。
- 策略构建/校验见 `games/fgo/strategies/README.md`（`bun games/fgo/tools/build_strategies.ts`、`bun games/fgo/tools/validate_strategies.ts`）。

## 已知边界/下一步

- 已完成 Phase 0/1/2 起步（native 白名单 + checkpoint 迁移）、原生循环反向 TSX Hook、`-game` 游戏包统一加载、第二游戏包 TSX-only 验证；`games/fgo/templates` 与 `games/fgo/tables` 已完成物理迁移，src 领域分组与 FGO 专用源码抽离待后续。
- `fgo.login` 已解析可选 `{pkg,timeout_ms}`；`fgo.daily-fp` 无参数；`fgo.battle-once` 已解析 `{strategy,max_turns,profile,skip_story}`。
- 运行前确认 `flow_quickjs.dll` 位于 exe 同目录或 `zig-out/bin`；可用环境变量 `FLOW_QUICKJS_DLL` 指定路径。


## 自由关卡列表默认选最上方可见行（farm / map_nav）

- **共享选择器**：`games/fgo/flows/_shared/quest_list_select.ts`（TS）与 `games/fgo/core/quest_list.zig`（native）使用同一套几何/阈值，识别证据为静态模板 `map/quest_enter.png`（「任务进行度 >> ∞」，thr `0.04`）；`matchAll` 扫描列表区 `{x:600,y:88,w:640,h:562}`，按命中中心 `y` 取**当前可视最上方完整可见**的一行。模板实测卡片几何：中心距卡片顶约 99px、距底约 42px，裁切行与底部越界行均跳过；同一行重复命中去重。
- **绝不滑动列表**：不调用 `scrollToTop`、不 swipe、不翻页查找；只有裁切行/布局连续帧不稳定/模板缺失时直接 fail-closed 保留现场，不盲点。选中行需要连续两帧坐标稳定（`±12px`），再以模板命中中心点击。
- **接入入口**：`flow:farm` 起手或战后结算回到列表时自动选行（结算 done page 也识别列表），`flow:map_nav` 在未传 `questName` 时默认走同一选择器（指定 `questName` 仍在当前可视列表 OCR 匹配、不滚动）；native `task_farm.zig` 在 `isMainInterface` 之前识别自由关卡列表，避免列表右下「菜单」误触发固定开始位。已实拍确认列表区与模板几何（`nf-node-selected.jpg` 单卡 / `after-quicklink.jpg` 底部行），真实多行列表点击待维护后实机冒烟。

## 强化任务（挑战强化本）TS 流程

`games/fgo/flows/rankup_quest/` 是首个在 TS 中完成「导航 → 列表扫描/选关 → 接管判断 → 战后结算 → 回列表 → 循环计次」全链路的流程：战前准备由 `_shared/quest_prep.ts` 在 TS 编排（AP/苹果、`fgo.support-locate`、编队、开战），Zig 只负责纯战斗热循环 `fgo.battle-once`（到达结算画面立即返回）。

- **native `fgo.battle-once`**：从当前战斗界面打完一场，每回合调用 `hooks.onTurn`；败北/超时/超回合作 fail-closed 停机；不处理结算/回列表（由 `_shared/settle.ts` 在 TS 推进）。
- **启动接管**：启动帧若识别为已选关卡的助战/编队/战斗画面，`quest_prep.ts` 直接接管战前并调用 `fgo.battle-once`；若在结算/奖励界面则直接进入 TS 结算；主界面/迦勒底之门会自动导航到强化任务列表（自采 `rankup/` 模板识别）。
- **列表识别**：`matchAll("rankup/row_anchor")` 找所有可挑战卡片「强化关卡」标签，经行几何派生整卡信息区 ROI（排除立绘与奖励图标），`imageStats` 按整卡亮度直接拒绝整片发灰的不可进入卡片（不论标题文字）；再按行几何取「任务进行度」最右侧箭头 ROI，`imageStats.medianSat` 区分蓝色已打进度（~101）与灰色未打进度（~43），跳过最右箭头已变蓝（3 格进度打满）的行，只对仍有灰色进度的行选关；两帧稳定后才点击。关卡名称这类动态文本用 `ctx.ocr` 读取（非阻塞，仅日志/策略匹配），`flow.json` 显式开启 `capabilities.ocr`。
- **滚动/回顶**：列表卡片存在闪光/图标加载动画，整帧像素哈希（`imageFingerprint`）在静止帧也会变化，故改用滚动签名：`matchAll("rankup/row_anchor")`（可挑战行）+ `matchAll("rankup/locked_anchor")`（整卡置灰的锁定行标题「达到灵基再临第4阶段 开放」，只用于定位滚动、绝不选入）的命中纵坐标集合；连续两次滑动后签名不变视为到顶/到底。翻页长短滑动端点均由列表区内接矩形派生。
- **战后结算**：复用 `settle/`、`popup/` 等既有模板推进战斗结果/战利品/牵绊提升/连续出击/好友申请弹窗，识别回到强化任务列表后计次；未知界面或非结算页出现立即 fail-closed 保留现场。
- **结算卡点修复（2026-12-19 实机复测）**：强化任务通关后可能出现「技能 获得强化 / SKILL POWER UP」全屏插页；`settle/skill_power_up_title` 字芯模板（thr 0.02，正样本 0.0004 / 负样本 ≥0.087）先确认插页再按底部提示推进，绕开 `settle/dialog_close` 在该插页 ROI 内实测 0.1546（紧贴 0.15 阈值）误命中点在技能面板吞掉推进的问题。另修两处实测卡点：①「任务完成/获得报酬」圣晶石动画实测 >14s，旧「连续 32 轮无证据」会在动画中误报停滞，现放宽到 160 轮，且已识别为结算页时只等可点提示、不累计空转，外层 90s 截止兜底；②暗/白过场帧跳过必须放在所有识别分支之后，且仅当既无结算标题也无底部提示时生效——战利品页半透明黑遮罩整体 meanLuma<60，若提前按亮度跳过就永远点不到「下一步」（深蓝转场帧 meanLuma~34 仍在此跳过）。过场不能用 `battle/loading_text` 判加载：实测它在「获得的战利品」页会把「下一步」按钮误判为加载页（0.019），导致无限跳过卡死。2026-12-19 用 `max_challenges=0` 从头刷完 12 个小关，`run_status=succeeded`，最终列表只剩锁定关卡，AP 123/140。
- **参数**：`flow.json` 的 `options` 与 `farm/interlude` 对齐（`max_challenges`、`skip_story`、`auto_handle_restrictions`、`strategy`、`battle_profile`、`settle_ms`、`timeout_ms`、`apples`、`apple_kind`、`preset`、`config`、`plan`、`support`、`support_template`、`skills`、`formation_mode`、`formation_id`、`formation_fallback_auto`、`formation_fallback_builtin`），启动时由 `ctx.options` 合并默认值并交给 `_shared/quest_prep.ts`（战斗参数透传 Zig `fgo.battle-once`）。
- **回顶优化（2026-12-19 已验证并抽为 FGO 共享模块）**：`ensureTop()` 统一复用 FGO 专属 [scrollbar.ts](../games/fgo/flows/_shared/scrollbar.ts)（对应 Zig 侧 [scrollbar.zig](../games/fgo/core/scrollbar.zig)，**禁止放进 `framework/`**）与公共上下尖端模板 `games/fgo/templates/scrollbar/thumb_{top,bottom}.png`（25×20 `bright-rim` mask，兼容不同长度滑块，thr 0.02）：顶部窄 ROI `{x:1235,y:84,w:44,h:34}` 命中即零滑动返回；未在顶部则拖动滑块至轨道顶沿 `y=84`（`ms=500, holdMs=120`）并复核（最多 4 次）；未识别或未到位再回退内容滑动 + `sameLayout`。后续所有 FGO 列表回顶/到底均复用此模块，使用方 `flow.json` 的 `capabilities.templates` 需包含 `"scrollbar/"`。MuMu 实测：顶部 **0 滑动**同秒进入扫描，`y=493` 底部回顶 **2 次拖动 / ~2s**（原 31 次 / 89s）。
- **识别纪律**：静态 UI（页面标题、迦门入口、行锚点）全部为本项目 MuMu 国服实机截图自采 alpha mask 模板（`games/fgo/templates/rankup/`），不复制参考项目图片；动态关卡名称才允许 OCR。

## 强化从者（TS）与整理礼物盒（TS）

`games/fgo/flows/servant_enhance/` 与 `games/fgo/flows/mail/` + 共享模块 `flows/_shared/{list_scale,giftbox}.ts` 实现「除从者识别外全部 TS」：

- **native 边界（只读识别/数据查询）**：`fgo.servant-locate`（单帧头像定位，模板按 servant_id 进程内缓存，支持 `banned` 黑名单）、`fgo.servant-verify`（等级 OCR + HP/ATK 数值核验）、`fgo.servant-info`（rarity 等静态数据）；均不点击、不持有状态、不写文件。原 `fgo.enhance-campaign-save` / `fgo.list-dense` / `fgo.servant-pick` 已删除。
- **阶段 1**：纯导航（含残页/再临页/礼物盒关闭按钮 `后退按钮` 0.03）、合成页滚动条回顶、点击「从者强化」条进强化页；不再 OCR 入口活动横幅、不写活动缓存（原 `exp_bonus` / `campaign_watch_ms` 选项与 `enhance_campaigns.json` 已删除）。
- **阶段 2 选人**：`_shared/list_scale.ts` 的 `ensureFinestList`（三档缩放模板 + tapHit，4x4 最密档）；`resetFilter` 打开筛选面板（蓝底 `enhance/filter_btn` 0.14 / 橙底激活态自采字芯 `enhance/filter_btn_active` 0.006）回到初始设定；TS 编排头像定位（首帧 `fgo.servant-locate` 命中即停，未命中按相位 `[0,420,570,430,580]` 多帧兜底；不识别活动倍率）、黑名单、翻页、`tapHit({id: hitId})` 点击与 `fgo.servant-verify` 失败拉黑重开列表。2 倍经验活动期间实机验证首帧即可命中（0.978~0.987），无需识别是否 2 倍。
- **阶段 3 强化循环**：等级 OCR、再临上限/`stop_at_cap`、`ascend_btn` 再临分支、`clearPreselected`、素材 `auto`（`recommend_btn_on` 0.08 / `recommend_btn` 0.14；自动配置 OFF 对话框 关→开→执行）与 `manual`（4×7 网格逐格 OCR 种火星级/芙芙，最多 20 张，翻页）、`upgradeOnce`（强化→决定→限时从者实行→结果跳过→停点 all_done/reached/material_short/level_full/network_error）、`max_rounds`/`target_level`/`stop_at_cap`/`tidy_giftbox`；`stop_after` 支持 `enter`/`select`/`prep`/`all`（`prep` 在素材就绪、点强化前停）。狗粮张数完全交给游戏「推荐选择」自动填充（游戏按当前经验加成计算张数，与 MaaFgo 一致，不手动减卡）；`target_level` 只作循环停点，自动推荐会填到当前再临上限。
- **礼物盒 TS（`_shared/giftbox.ts`）**：`navigateGiftbox`（主界面判定 = 右下菜单命中且左上无关闭/返回强化菜单；子页逐级后退 `后退按钮` / `enhance/back_menu_btn`；点礼物盒图标）、`applyFilter`（筛选面板回顶、回到初始设定 thr 0.25 限底部 ROI、从者经验值选中态颜色+OCR 双核、星级 3/4/5 颜色判定切换、决定）、`rowCandidates`（递归 findAll ±36px 去重）、`isChosen`/`rowCount`（OCR 堆叠数 / `parseStackCount` / `mail/1..6` 兜底）、`holdingFull`、`handleClaim`、`runStack`/`runAll`；`dry_run` 只扫描不领取。`flow:mail` 独立暴露；`servant_enhance` 的 `tidy_giftbox` 复用同一模块（最多 10 轮补领）。
- **新模板（自采，见 templates/README.md）**：`enhance/filter_btn_active.png`（80×34，橙底激活态「筛选」字芯，thr 0.006）、`enhance/recommend_btn_on.png`（82×19，启用态「推荐选择」字芯，thr 0.08）。
- **实机验证（2026-12-19，MuMu mumu:0）**：阶段 1 导航/回顶进入强化页；阶段 2 重置筛选后 2 倍经验活动期间首帧定位 摩根 0.987 / 阿瓦隆女士 0.978~0.980（列表底部页含新!叠字、黑剪影页），verify Lv.100 / Lv.50 / Lv.1 通过；`stop_after=prep` 自动推荐填充 11 张 5★ 狗粮后停在点强化前；1 轮真实强化 阿瓦隆女士 Lv.1→Lv.50/50（QP 1,227,864,461→1,227,861,161）；`stop_at_cap=true` 在 Lv.50 识别前往灵基再临并安全停机；`flow:mail dry_run` 进入礼物盒→筛选（从者经验值+3/4/5星）→扫描 3 行（×460/×320/×323）不领取。
- **已知边界**：礼物盒列表无 4x4 缩放按钮（`ensureDenseList` 告警后按当前布局继续）；邮箱领取/全部领取、再临确认、手动选材、`tidy_giftbox` 补领回强化页尚未真机完整回归（实机仅 `dry_run` 与上述路径）。
