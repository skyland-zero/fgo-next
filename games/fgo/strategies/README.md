# FGO 关卡战斗策略（TS）

本目录是 FGO 关卡攻略与战斗策略的唯一数据源（原 `games/fgo/tables/quest_strategies.json` 已全量迁移并删除）。

## 目录

- `types.ts`：`StrategyDef` / `DirectivePatch` / `BattleState` / `QuestInfo` 等契约类型。
- `helpers.ts`：`defineStrategy` 辅助。
- `<category>/`：
  - `rules.ts`：该类别的静态/同构规则；
  - 复杂机制单独文件（如 `advanced/shakha_training.ts`、`rank_up/amor_karen.ts`）；
  - `index.ts`：汇总 default 导出 `StrategyDef[]`。
- `dist/`：构建产物（**不入库**，由 `bun games/fgo/tools/build_strategies.ts` 生成；发布包与安装包内已包含，运行时不需要 Bun）：
  - `manifest.json`（apiVersion=1、类别、文件、数量、sha256）；
  - `<category>.js`（单文件、无外部 `require`，执行时写入 `globalThis.__fgoStrategyBundles`）。

## 构建与校验

```powershell
bun games/fgo/tools/build_strategies.ts
bun games/fgo/tools/validate_strategies.ts
```

- 构建脚本会导入各类别 `index.ts` 校验 id/keys/hook，再打包并生成 manifest。
- 校验脚本加载 dist bundle，检查 schema、id/key 唯一性、formation 从者/礼装 ID 白名单、manifest 计数。
- 运行时从 `games/fgo/strategies/dist/manifest.json` 读取；修改源码后必须重新构建，运行时才会看到新产物（下一场战斗自动检测哈希热更新，或调用 `reload_strategies`）。

## 规则字段

静态字段 1:1 兼容旧 JSON：`category/keys/name/target_mode/force_safe/.../variants/stage_overrides/formation/formation_skip/status/source/notes`。
新增可选 hook：

```ts
onBattleStart?(info: QuestInfo): DirectivePatch | null | undefined;
onWaveStart?(state: BattleState): DirectivePatch | null | undefined;
onTurn?(state: BattleState): DirectivePatch | null | undefined;
```

- hook 只返回指令增量（`DirectivePatch`），不持有坐标/设备能力；非法字段/类型/越界会在 Zig 侧整体拒绝并记录 `[TS]` 错误日志。
- 无匹配规则时返回 null，使用默认智能自动战斗；`rank_up` 普通强化关卡不写规则。
- `formation.noSupport: true` 表示关卡不可使用支援从者（进阶关卡等），智能编队只使用自己的从者。
- 更详细的机制基线见仓库根 `docs/battle-strategies.md`，覆盖清单见 `docs/quest-strategy-coverage.md`，实施说明见 `docs/battle-strategy-ts-plan.md`。
