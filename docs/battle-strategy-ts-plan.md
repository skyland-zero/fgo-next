# TS 战斗策略系统实施方案（历史）

> **2026-12-23 迁移提示**：战斗策略已全量迁移到 Lua（`games/fgo/battle/strategies/*.lua`），TS 策略包、`build_strategies.ts` 与 QuickJS 策略 VM 已退役；本文仅保留历史设计与实施记录，现行说明见 [battle-strategies.md](battle-strategies.md)。

> 状态：已实施（2026-12-18；实施落点与偏差见文末「9. 实施记录」）  
> 策略内容基线见 `docs/battle-strategies.md`  
> 关联：`docs/architecture.md`、`docs/flows.md`、`docs/quest-strategy-coverage.md`、`framework/flow/`、`games/fgo/core/`

## 1. 已定决策摘要

1. **一次性全量迁移**：现有 `games/fgo/tables/quest_strategies.json` 的 139 条规则全部迁成 TS，TS 成为唯一策略数据源；迁移校验通过后删除 JSON 运行时加载路径。
2. **源码粒度**：按类别目录组织；简单/同构规则合并进类别 `rules.ts`，真正有动态机制或复杂说明的关卡单独文件；`index.ts` 汇总。
3. **构建粒度**：按类别打包成 `dist/<category>.js`（另生成 manifest），不按关卡拆 100+ 个 JS 文件。
4. **战斗执行层**：指令级 `DirectivePatch` + 波次/回合状态 hook（`onBattleStart`/`onWaveStart`/`onTurn`）；v1 不做逐技能/逐选卡动作级编排。
5. **编队阶段**：策略支持可选 `formation`/`formationSkip`/`noSupport`；只在队伍能力直接决定机制成败的关卡介入编队，其余复用默认编队模式。编队阶段在现有 `prepareAtFormationPage()` 处接入；战斗中途启动（未经过编队页）时跳过并告警。
6. **强化任务**：只写特例（安哥拉曼纽、阿摩耳〔卡莲〕，可选观察织田信胜/陈宫），其余默认走内置智能自动战斗。
7. **进阶关卡**：54 条全部迁移；按 `docs/battle-strategies.md` 的静态规则/TS hook/fail_safe 分组，特殊机制拆独立文件。
8. **热更新预留**：策略 bundle 独立于 exe，支持 compile-only 校验、原子重载、内容变更检测与旧版回退；后续资源更新包可只替换 `games/fgo/strategies/dist/`（含 manifest/version/apiVersion）。

## 2. TS 策略目录与构建

### 2.1 目录布局

```text
games/fgo/strategies/
  types.ts                  # 策略契约类型（TS 源码共享）
  helpers.ts                # defineRule / safePreset / 通用构造器
  index.ts                  # 导出全部类别（或各类别入口）
  interlude/
    index.ts
    rules.ts                # 34 条简单/同构规则
    <special_quest>.ts      # 后续需要 hook 的幕间单文件
  advanced/
    index.ts
    rules.ts                # 16 条 auto + 简单 static partial
    hera_glory.ts
    mystic_dry_eye.ts
    law_city.ts
    shakha_training.ts
    poison_paradise.ts
    puppet_formation.ts
    class_program.ts
    terrain_rotation.ts
    fail_safe.ts
  main_story/
    index.ts
    rules.ts                # 48 条基线（后续拆特殊机制）
  liberation/
    index.ts
    rules.ts                # 2 条基线
  rank_up/
    index.ts
    angra-manyu.ts          # 安哥拉曼纽
    amor-karen.ts           # 阿摩耳〔卡莲〕
  dist/
    manifest.json           # 类别/版本/哈希/生成时间（可扩展 apiVersion/min_app_version）
    interlude.js
    advanced.js
    main_story.js
    liberation.js
    rank_up.js
```

### 2.2 构建脚本

- 新增 `games/fgo/tools/build_strategies.ts`（参考 `dev/build_flows.ts`）：
  - 遍历 `games/fgo/strategies/<category>/index.ts`；
  - 用 `Bun.build({ format: "cjs", target: "browser", minify: false, sourcemap: "none" })` 打包成单文件 CJS；
  - 包装层暴露全局入口，例如 `globalThis.__fgoStrategies = [ ...策略对象 ]`（或 `export default { strategies }` 的等价包装），并校验至少包含 `id/match/keys`；
  - 输出 `games/fgo/strategies/dist/<category>.js` 与 `manifest.json`（类别版本、文件哈希、生成时间、`apiVersion`；预留 `min_app_version`）。
  - 禁止外部 `require`；产物为运行时唯一加载文件。
- 类型检查：开发期对 `games/fgo/strategies/**/*.ts` 做 TypeScript 检查（Bun 只剥离类型不报类型错）；可加脚本 `bunx tsc --noEmit` 或独立 tsconfig，至少保证 `types.ts` 与规则源码类型一致。运行时仍依赖 bridge 的字段校验。

### 2.3 契约类型（`strategies/types.ts`）

```ts
export interface QuestInfo {
  title: string;                 // 列表/关卡标题
  category?: string;             // "interlude" | "advanced" | "rank_up" | ...
  chapter?: string;
  hasSupport?: boolean;          // 进阶关卡等为 false
}

export interface WaveState {
  quest?: QuestInfo;
  battle: { turn: number; wave: number; isFinalWave?: boolean };
  party: Array<{ slot: number; hp?: number; np?: number; alive?: boolean }>;
  enemies: Array<{
    slot: number; name?: string; class?: string;
    hp?: number; maxHp?: number; alive?: boolean;
    barIndex?: number; barCount?: number; charge?: number;
  }>;
  // 按可靠识别逐步扩展：cards/master/buffs 等
}

export interface DirectivePatch {
  target_mode?: "auto" | "multi_class_sweep" | "adds_first" | "focus_boss_first" | "rush_break" | "stall_survive";
  force_safe?: boolean;
  prefer_arts_charge?: boolean;
  no_wave_hold?: boolean;
  allow_support_np?: boolean;
  detect_immortal_boss?: boolean;
  focus_danger_np?: boolean;
  avoid_aoe_when_adds?: boolean;
  focus_immortal_for_guts?: boolean;
  prefer_same_color_chain?: boolean;
  protect_support?: boolean;
  max_skills_per_turn?: number;
  hold_np_turns?: number;
  avoid_buff_skills?: boolean;
  disable_master_skills?: boolean;
  buff_remove_on_boss?: boolean;
  sync_buff_with_np?: boolean;
  card_combo?: string;
  name_priority?: string[];
  limited_mystic_code?: string;
  variants?: unknown[];
  stage_overrides?: unknown[];
}

export interface StrategyDef {
  id: string;
  category?: string;
  keys?: string[];
  match?: (info: QuestInfo) => boolean;
  directive?: DirectivePatch;       // 战斗开场静态指令
  formation?: { servants: string[]; equips?: string[]; noSupport?: boolean };
  formationSkip?: boolean;
  status?: "auto" | "partial" | "fail_safe";
  source?: string;
  notes?: string;
  onBattleStart?: (info: QuestInfo) => DirectivePatch | null | undefined;
  onWaveStart?: (state: WaveState) => DirectivePatch | null | undefined;
  onTurn?: (state: WaveState) => DirectivePatch | null | undefined;
}
```

说明：状态字段只暴露当前 Zig 侧能可靠获取的内容；缺失字段保持 `undefined`，不编造。后续需要 `enemy.buffs`、`hidden.comboCounts`、`ally.regen` 等时按需扩展 DTO 与 Zig 快照。

## 3. QuickJS 策略运行时

### 3.1 Bridge 扩展

- 复用 `third_party/quickjs` + `flow_quickjs.dll`：
  - 在 `framework/flow/quickjs_bridge.c` 增加策略专用最小接口并递增 bridge ABI（当前 v4 → v5）：
    - VM 创建/销毁：独立 `JSRuntime/JSContext`，设置内存/栈/调用超时限制；
    - 脚本加载/编译校验：`JS_EVAL_FLAG_COMPILE_ONLY` 做语法/编译校验，再执行脚本求值；
    - 调用入口：纯 JSON 字符串输入/输出（例如 `strategy_match(info_json)`、`strategy_call(hook_name, state_json, out_buf)`），所有参数/返回值走 JSON，不暴露 `refresh/match/tap` 等设备能力，也不接受坐标；策略是纯决策函数。
  - 也可以在当前 bridge 里复用 `vm_eval` + 新增一个通用 `json_call` 导出；关键是**不引入新的 JS 库依赖**，复用现有 DLL。
- 限制：单次调用超时（如 50ms~200ms，超时报错回退）、内存上限（如 8MB）、栈上限沿用现有约定；异常/非法 JSON/非法字段全部 fail-closed（记录日志，停止应用该 patch 或中止当前策略决策，按严重级别处理）。

### 3.2 StrategyRegistry / Runtime

- 新增 `framework/flow/strategy_vm.zig`（通用 QuickJS 纯 JSON 调用封装）与 FGO 适配 `games/fgo/core/strategy_runtime.zig`（或原名 `interlude_strategy.zig` 的替代实现）：
  - **路径**：优先 `games/fgo/strategies/dist/<category>.js`（游戏包 `game.json` 增加 `"strategies": "strategies"`，支持 `-strategies <dir>` 覆盖，后续资源包覆盖层用）。
  - **匹配**：按 `QuestInfo` 匹配 `keys` 或 `match(info)`；对同一标题按固定顺序检查，重复 key/重复 id 在加载校验阶段拒绝；无匹配返回 null（默认策略）。
  - **加载校验**：扫描 `manifest.json` + 各类别 bundle；逐个 compile-only 校验并解析导出表；缺 DLL/缺文件/语法错/字段非法时：记录错误，保留上次有效版本（热重载时）或回退默认策略（启动时）。
  - **热重载**：
    - 战斗开始前按内容/哈希检测磁盘 bundle 变化（类似 JSON `reloadIfNeeded`），或通过显式命令 `reload_strategies` / 合并到 `/api/admin/reload`、MCP reload、WS `reload`；
    - 所有类别校验通过后原子替换 registry；当前战斗/任务持有快照不变，后续战斗使用新版本；
    - 校验失败保留旧版本并返回错误文本；未打包 TS 源码不会在运行时执行。
  - **回退**：`flow_quickjs.dll` 缺失或 bundle 不可用 → 日志 warn，策略查询返回 null，走默认智能自动战斗；若某策略标记为必须执行且加载失败，可按策略字段决定 fail-closed（v1 默认回退默认战斗保证原生任务可用）。

### 3.3 输出校验与指令合并

- TS 返回 `DirectivePatch` 字段必须全在白名单内、类型/范围合法（如 `max_skills_per_turn` 0..10、`hold_np_turns` 0..99、`card_combo` 字符串长度/字符校验、`target_mode` 枚举）；未知字段/非法值拒绝该 patch 并记录 `error` 日志（不崩溃）。
- 指令合并优先级：
  1. 默认 `BattleDirective`（无匹配时默认值，等价现有“未匹配到攻略”）；
  2. 规则 `directive`；
  3. 战斗开场 `onBattleStart(info)`（或 `variants` 选出的变体）；
  4. 波次覆盖 `stage_overrides`；
  5. 运行时 `onWaveStart(state)` / `onTurn(state)` patch（只覆盖返回字段）。
- 同一回合多个 hook 都返回时按 `onWaveStart` → `onTurn` 顺序合并；每次实际变更写日志（含策略 id/name/字段变化），与现有 `套用关卡攻略[...]` 日志兼容并标注 `[TS]`。

## 4. 战斗执行层扩展

### 4.1 解耦 `BattleDirective`

- 将 `BattleDirective`/`DirectivePatch` 的解析/合并从 JSON `QuestRule` 中解耦（可保留在 `interlude_strategy.zig` 或新建 `games/fgo/core/strategy_types.zig`），`turn.zig` 继续消费同一结构体，减少侵入。
- 现有 `variants`/`stage_overrides`/`avoid_buff_skills`/`hold_np_turns`/`name_priority`/`card_combo` 等字段语义**保持不变**；新增字段只加不改。
- `name_priority`、`protect_support`、`stage_overrides` 等现有执行路径沿用；迁移测试需确认与 JSON 行为一致。

### 4.2 Hook 调用点

- `task_farm.zig` / `task_interlude.zig` 等战斗入口：
  - 解析关卡标题/类别后调用 `StrategyRuntime.match(info)`；
  - 命中 TS 策略时把规则 `directive` 和策略句柄传入 `Turn`/`battle`；
  - 未命中时保持默认策略；`rank_up` 普通关卡不刷 warn（info/debug 一次）。
- `Turn`/`battle`：
  - **战斗开始**：应用规则 directive，调用 `onBattleStart(info)`（若无函数则跳过，避免 JS 调用开销）；
  - **新波次检测**：首次进入某波次时调用 `onWaveStart(state)`，把 patch 合并进当前指令；
  - **回合开始**：捕获状态后、技能/选卡决策前调用 `onTurn(state)`（仅当策略声明了该 hook 时才构建完整状态 JSON 并调用）；
  - hook 返回 null/undefined 表示不改指令；异常/超时/非法 patch 记录错误并保持原指令；绝不因策略错误卡死战斗线程。
- **线程与 VM 生命周期**：每个任务/每场战斗持有独立策略句柄/快照；同一时间只由任务线程调用；任务结束/下一次加载时释放；热重载不影响正在运行战斗持有的快照。
- **性能**：每回合最多 1 次 JSON 序列化 + QuickJS 调用（只有声明 `onTurn` 时），状态 JSON 控制大小（敌我槽位+必要字段）；不逐 tick 调用。10 秒/百回合的额外开销可忽略；如需可后续加按需字段裁剪。

### 4.3 状态快照 v1

按 `WaveState` 契约提供当前已可靠识别的字段：

- 回合/波次：`turn`（总回合）、`wave`（当前波次/进行度内计数）、`isFinalWave`；
- 我方：槽位、HP、NP、存活（来自已有回合快照）；
- 敌方：槽位、名字（如已识别）、职阶（如已识别）、HP/最大 HP、存活、血槽 index/count（若已有识别）、充能（若已有识别）；
- 缺失/不可靠时不填；后续按进阶关卡缺口（天气/地形/计数/敌方 buff/我方 buff）逐步扩展。

### 4.4 编队阶段集成

- 在 `task_farm.zig` 的 `prepareAtFormationPage` 调用前，将现有 `smartSpecFromRule` 替换为 TS 策略的 `formation` 解析：
  - `formation` 存在：转换为现有 `formation.SmartSpec`（`servants/equips/noSupport`）；`formationSkip` 仍可跳过编队写入；
  - `noSupport: true`（进阶关卡等）：智能编队不得填写助战位/不依赖助战选择；若当前界面是“不可用支援”的编队确认页，直接按游戏当前规则处理/跳过助战筛选；
  - 仅当任务 `formation_mode == "smart"` 时应用推荐；`specified`/`auto`/`builtin` 保持用户/内置语义（除非 `formationSkip` 的受限编队处理逻辑）；
  - 战斗中途启动（无编队页）时跳过编队阶段，仅执行战斗 hook，日志提示“当前队伍可能不满足编队建议”；
  - 编队推荐同样受 `formation` 白名单 ID 校验（servantlist/equiplist）。

## 5. 现有 139 条规则一次性迁移

### 5.1 迁移方式

- 写一次性转换脚本（不入正式运行时）读取 `games/fgo/tables/quest_strategies.json`，按 category 生成：
  - `interlude/rules.ts`（34）
  - `advanced/rules.ts`（静态部分，另手写特例文件；54 条基线中简单规则入 rules.ts，复杂规则拆文件）
  - `main_story/rules.ts`（48）
  - `liberation/rules.ts`（2）
  - `rank_up/angra-manyu.ts`（原 1 条迁移）+ `rank_up/amor-karen.ts`（新增特例）
- 每条规则保留原字段 1:1：`category/keys/name/target_mode/force_safe/.../variants/stage_overrides/formation/formation_skip/status/source/notes`；生成后人工整理为 `defineRule(...)`/helpers，去掉重复默认值但**不改变语义**。
- **迁移对拍**：校验脚本加载编译后的类别 bundle，对原 JSON 的 139 条规则逐条构造匹配输入，比较 TS 产出的 directive/formation/status 等字段与原 JSON 一致；同时校验 key 唯一性、servant/equip ID 白名单、字段范围。对拍通过后才删除旧 JSON 加载代码与文件。
- 注意：`advanced` 原 JSON 中 status 为 partial/fail_safe 的关卡保持原状态；迁移后再按 `docs/battle-strategies.md` 用 TS hook 逐步提升。

### 5.2 下线 JSON 路径

- 删除/替换 `interlude_strategy.zig` 的 JSON 解析/热加载逻辑（保留必要的 `BattleDirective` 类型与字段校验辅助）；移除 `build.zig` 中 `quest_strategies_json`/内置 JSON 导入（可保留旧字段兼容期接口返回）。
- 任务选项 `config`：从“攻略 JSON 路径”改为可选“自定义策略 bundle 目录/JS 路径”（留空 = 默认 `games/fgo/strategies/dist`）；同步更新 `games/fgo/native/task_defs.zig` 的 label/help、UI 表单说明、HTTP/MCP 启动参数解析。
- 重载接口：`/api/admin/reload`、MCP `reload_templates`/新增 `reload_strategies`、WS `reload` 更新为“模板 + TS 策略 bundle”重载；响应保留 `interlude_strategies`/`quest_strategies` 兼容字段（填当前 TS 规则数）或新增 `strategies` 计数字段。
- 更新文档：`docs/quest-strategy-coverage.md`（按新状态/TS 文件更新）、`games/fgo/tables/README.md`、`docs/flows.md`（策略不是 flow，但可说明共用 QuickJS DLL）、`PLAN.md` 进度记录。

## 6. 验证计划

1. **构建与打包**：
   - `bun games/fgo/tools/build_strategies.ts` 成功生成 5 个类别 bundle + manifest；
   - `node games/fgo/tools/validate_strategies.mjs`（或 bun）通过：139 条对拍、key 唯一、字段/ID 校验；
   - `pwsh -NoProfile -File dev/devbuild.ps1 -Target server` 与 `-Target mcp` 编译通过。
2. **不做的事**：按项目纪律不主动运行 `zig build test`（除非用户明确指定）；验证以构建、校验脚本、回放/实机为主。
3. **实机/回放验证**：
   - 选一个已迁移幕间/强化特例（如安哥拉曼纽或已有幕间）在 farm 指定标题，确认日志 `[TS]` 命中、指令/行为与旧 JSON 一致；
   - 选一个普通强化任务（无匹配），确认走默认智能自动战斗且无错误日志；
   - 进阶关卡特例（如赫拉的荣耀/神秘干眼/法规之城，条件允许时）验证 `onTurn` patch 生效日志与回合行为；
   - 编队阶段：`formation_mode=smart` 时验证 TS `formation`/`noSupport` 路径；战斗中途启动验证跳过编队并告警。
4. **热重载/回退**：
   - 修改策略 TS → 打包 → `reload_strategies`/下一场战斗自动检测，确认新规则生效；
   - 故意破坏 bundle 语法/字段 → 确认旧版本保留或回退默认、日志有错误、任务不崩；
   - 临时重命名 `flow_quickjs.dll` → 确认原生任务仍走默认策略，策略任务 fail-soft/明确告警。
5. **文档/对拍**：更新 `docs/battle-strategies.md`（状态变更时）、`docs/quest-strategy-coverage.md`、`games/fgo/tables/README.md`、`PLAN.md`。

## 7. 变更文件清单（预计）

**新增**
- `games/fgo/strategies/**`（types/helpers/各 category 源码/特例文件）
- `games/fgo/tools/build_strategies.ts`
- `games/fgo/tools/validate_strategies.mjs`（或 `.ts`）
- `framework/flow/strategy_vm.zig`
- `games/fgo/core/strategy_runtime.zig`（或替代原加载器）
- 本目录相关文档（已有 `docs/battle-strategies.md`、本文档）

**修改**
- `framework/flow/quickjs_bridge.c`、`quickjs_lib.zig`（ABI v5 + 策略 JSON 调用）
- `framework/engine/engine.zig`、`framework/engine/game_pack.zig`（策略路径/加载/重载）
- `games/fgo/core/interlude_strategy.zig`（替换/解耦 JSON 解析）、`task_farm.zig`、`task_interlude.zig`、`turn.zig`、`battle.zig`
- `games/fgo/native/tasks.zig`、`task_defs.zig`（重载回调/config 选项文案）
- `framework/protocol/http_server.zig`、`mcp.zig`、`ui_ws.zig`（reload/策略参数）
- `games/fgo/game.json`（strategies 路径）、`build.zig`（移除 JSON 内嵌/加入需要的策略加载依赖）
- `docs/flows.md`、`docs/quest-strategy-coverage.md`、`games/fgo/tables/README.md`、`PLAN.md`

**删除/废弃**
- `games/fgo/tables/quest_strategies.json`（迁移对拍通过并移除加载路径后删除；旧版本留在 git 历史）
- `dev/validate_quest_strategies.mjs`（由新校验脚本替代或改写）
- `build.zig` 中 `quest_strategies_json` 匿名导入

## 8. 风险与注意事项

1. **并行重构**：当前仓库由另一 agent 修改中（`framework/`、`games/fgo/` 仍在迁移）；实施前先同步最新工作区并重新确认路径/接口，禁止覆盖其改动。
2. **QuickJS ABI**：修改 `quickjs_bridge.c` 必须同步更新 ABI 版本与两端（Zig/C）布局；DLL 需随构建安装；旧 DLL 缺新导出应 fail-soft/给出明确错误。
3. **性能**：`onTurn` 每回合 JSON 编码+VM 调用，需控制状态大小；无 `onTurn` 的策略不构建状态、不调用 JS。
4. **安全性/点击纪律**：策略 VM 不暴露设备/点击能力，只能返回受校验的指令 patch；未来动作级 hook 也必须走识别驱动的受控动作 API。
5. **识别缺口**：进阶关卡中 10 条需状态/动作级、5 条 fail_safe 不能仅靠 TS 解决；迁移时保持 `partial/fail_safe` 标记，不可误标 `auto`。
6. **热更新一致性**：类别 bundle 与 manifest 必须一起校验/切换；单类别校验失败不应替换旧版本；运行时持有快照不受重载影响。
7. **来源与许可证**：`docs/battle-strategies.md` 的 Mooncell 机制摘要保留来源标注；不整段拷贝 Wiki 文本或模板资源。
8. **旧自定义 JSON**：`config` 选项语义变化可能影响已有用户脚本/配置；需在 UI/README 说明迁移为自定义策略 bundle 路径，或在过渡期给出明确报错/兼容提示。

## 9. 实施记录（2026-12-18）

- **策略源**：`games/fgo/strategies/` 新建 `types.ts`/`helpers.ts` 与 5 个类别目录；139 条旧 JSON 规则全量转 TS 并通过 Node 对拍（0 diff），另增 `rank_up/amor_karen.ts`（共 140 条）。
- **特例 hook**：advanced 拆出 `hera_glory.ts` / `mystic_dry_eye.ts` / `shakha_training.ts` / `poison_paradise.ts` / `puppet_formation.ts`，各自提供 `onTurn` 返回 `DirectivePatch`。
- **构建**：`games/fgo/tools/build_strategies.ts` 打包 `dist/<category>.js` + `manifest.json`（apiVersion=1、sha256、count）；`games/fgo/tools/validate_strategies.mjs` 校验 dist。`.gitignore` 加 `!games/fgo/strategies/dist/` 保证产物可跟踪。
- **运行时**：`framework/flow/strategy_vm.zig` + `games/fgo/core/strategy_types.zig` + `strategy_runtime.zig`；删除 `interlude_strategy.zig` 与 `quest_strategies.json`、旧校验脚本及 `build.zig` 匿名导入。
- **偏离原计划的实现选择**：不修改 `quickjs_bridge.c`/不递增 ABI；复用现有 `flow_bridge_vm_eval` + `flow_bridge_vm_call_hook`：加载「调度 prelude + 类别 bundle」，以全拒绝 host 回调与 `vm_call_hook("__strategy", ...)` 调用纯 JSON 调度函数；每次调用前空 `eval` 重置桥接层计时起点；策略 VM 不接触设备能力。DLL 缺失/ABI 不匹配/包加载失败时 warn 一次并回落默认智能战斗。
- **hook 接入**：`Battle.init` 应用 `onBattleStart`；`Turn.runTurn` 在回合状态捕获后按 `stage_turn==1` 调 `onWaveStart`（patch 持久到本波次结束，重放在 `applyStageDirective`），每回合调 `onTurn`（仅当前回合）；状态快照 v1 含 turn/stage/stage_turn/stage_total/is_final_wave/party(np、可选 hp)/enemies(hp/cls/name)。无 hook 的策略不构建状态、不调用 JS。
- **编队**：`SmartSpec` 增 `no_support`；`formation.noSupport` 从 TS 规则传入并在智能编队日志提示，助战位保持留空。未经过编队阶段时记录编队建议未应用提示。
- **重载/查询**：`reload_strategies`/WS `reload`/HTTP admin reload 走新 `strategy_runtime.loadFresh` 校验并返回 `strategies/interlude_strategies/quest_strategies` 计数；MCP `strategy_match` 走新运行时（返回 source_file/rule_count）。
- **验证**：`bun games/fgo/tools/build_strategies.ts`（140 条，0 警告）；`node games/fgo/tools/validate_strategies.mjs` 通过；`dev/devbuild.ps1 -Target mcp` 与 `-Target server` 编译通过；MCP `strategy_match` 对 139 条旧规则逐条命中一致（0 mismatch），5 个 advanced hook 的 `onTurn` 经 QuickJS 实测产出预期 patch（临时探针已移除）；未跑单元测试。
