# TS/JS 流程任务（进程内 QuickJS）

## 概览

- 任务流程用 TS 写：`games/<game>/flows/<id>/flow.ts`，开发期用 Bun 打包成同目录 `flow.js`。
- 运行时由 `flow_quickjs.dll`（quickjs-ng 0.18.0 引擎 + `framework/flow/quickjs_bridge.c`）在进程内执行，每个任务运行独立 `JSRuntime/JSContext`，任务线程独占。
- DLL 与 `automation_stb.dll` / OpenCV shim 同模式：主 exe 不链接 libc，Debug 自研后端仍可约 4s 增量编译；DLL 缺失或 ABI 不匹配时 flow 任务 fail-closed，原生任务不受影响。
- 识别（模板匹配/OCR/OCR 模型/卡牌打分）全部留在 Zig；TS 只做流程分支与策略，且只能通过粗粒度 `FlowContext` 调 Core。

## 目录与打包

```text
games/fgo/
  flows/
    spike_demo/
      flow.json       # manifest + capabilities
      flow.ts         # 源码
      flow.js         # dev/build_flows.ts 生成，勿手改
  types/fgo.d.ts      # FlowContext 类型契约
```

```powershell
bun dev/build_flows.ts              # 打包 games/fgo/flows 下所有含 flow.ts 的流程
bun dev/build_flows.ts <flowsDir>   # 可选：指定其他流程目录
```

流程源码约定：`export default { run(ctx) { ... } }`。打包器生成单文件 CJS 并包一层，导出全局 `run(ctx)`；禁止外部 `require`。运行时不依赖 Bun/Node。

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
  "group": "流程",
  "capabilities": {
    "templates": ["summon/"],
    "native_tasks": [],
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
- `capabilities.native_tasks`：允许 `ctx.runNative` 调用的 native 任务/操作 id 列表（精确匹配）。
- 未知 capability 键/非法范围直接让整个 reload 失败。
- 文件路径为 `games/fgo/flows/<id>/`；读不到 `flow.json` 的子目录被忽略，其他非法情况整个 reload 失败。

## FlowContext API

| 方法 | 说明 |
|---|---|
| `runId` | Engine 当前 `task_run_id`，日志/产物/飞书卡片共用 |
| `log(level,msg)` | 写入任务日志（走 Engine publishLog/SSE/飞书） |
| `refresh()` | 抓一帧，返回 `{seq,width,height}`；设备不可用抛异常 |
| `match(name, threshold?)` | 当前帧匹配；返回 `{id,name,score,x,y}` 或 null；模板缺失/无阈值/无权限抛异常 |
| `matchAny(names, threshold?)` | 按顺序返回首个命中 |
| `waitFor(names,{timeout,interval,threshold}?)` | 每次 refresh 后 matchAny，超时返回 null，取消抛异常 |
| `tapHit(hit)` | 只接受 match 返回的命中对象；中心点来自识别结果，token 用后失效，JS 不能伪造坐标 |
| `sleep(ms)` | 可取消等待；取消抛异常 |
| `cancelled()` | 当前任务是否请求取消 |
| `fail(message)` | 抛出错误终止流程 |
| `runNative(taskId, argsJson?)` | 调用 native 任务/操作（需白名单）；当前已注册 `fgo.login`（可选 argsJson `{pkg,timeout_ms}`）、`fgo.daily-fp`、`fgo.battle-once`（从当前战斗界面打完一场；argsJson 可选 `{strategy,max_turns,profile,skip_story}`） |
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
- 游戏模块根：`games/fgo/root.zig`（即构建模块 `fgo_game`），在 server/mcp 启动时调用 `fgo_game.register(&eng)` 注册；同时导出 `http_extension`/`mcp_extension` 注入通用协议层。`games/fgo/native/module.zig` 负责 native 操作与任务注册。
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

`dev/gen_flow_types.zig` 从 `framework/flow/types_gen.zig` 的 FlowContext 契约 + `fgo_game.getTaskMeta()`（`games/fgo/native/module.zig` 的 `task_meta`）生成 `games/fgo/types/fgo.d.ts`（含 `NativeTaskId` 联合与 `nativeTasks` 元数据），不要手改。

## 第二游戏包

`games/demo_game/` 为 TSX-only 示例包（`game.json`、独立 `templates/demo/marker.png`、`flows/demo_flow/`、`types/`）。host 已支持 `-game <dir>` 统一从 `game.json` 解析目录（相对 game 目录解析；`ocr` 省略时用共享 `assets/ocr`；显式 `-templates/-flows/-ocr` 仍可覆盖）：

```powershell
bun dev/build_flows.ts games/demo_game/flows
automation-mcp -game games/demo_game -device 127.0.0.1:16384
```

FGO 同样可用 `automation-mcp -game games/fgo ...`（`games/fgo/game.json` 指向同包 `templates`、`tables`、`flows`；OCR 仍共享 `assets/ocr`）。


## 已知边界/下一步

- 已完成 Phase 0/1/2 起步（native 白名单 + checkpoint 迁移）、原生循环反向 TSX Hook、`-game` 游戏包统一加载、第二游戏包 TSX-only 验证；`games/fgo/templates` 与 `games/fgo/tables` 已完成物理迁移，src 领域分组与 FGO 专用源码抽离待后续。
- `fgo.login` 已解析可选 `{pkg,timeout_ms}`；`fgo.daily-fp` 无参数；`fgo.battle-once` 已解析 `{strategy,max_turns,profile,skip_story}`。
- 运行前确认 `flow_quickjs.dll` 位于 exe 同目录或 `zig-out/bin`；可用环境变量 `FLOW_QUICKJS_DLL` 指定路径。