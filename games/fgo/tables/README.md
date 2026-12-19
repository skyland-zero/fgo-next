# games/fgo/tables 生成表（计划）

这个目录放生成的数据表：`places.tsv`（章节/地图跳转坐标）、
`servantdata.tsv`（从者技能效果数据）、`servantlist.tsv`（从者名单）。

## 为什么用 TSV 而不是生成 Zig 常量数组

- 生成表是上游 FGO-py / MaaFgo 变更时才动的低频数据，几千行常量数组
  每次变动都吃编译器的 codegen 时间；
- TSV 用 `@embedFile` 嵌进二进制，启动时解析成结构体喂给 core，
  解析几千行只花几毫秒，编译期零负担。

## 生成方式（Phase 3 落地）

`tools/gen_*.ps1` 改为输出 TSV（
新 TSV 供 Zig，数值比对通过后再删旧的）。

表结构与解析器随 Phase 3 的 core 移植一起设计。

## 已生成的表

| 文件 | 生成脚本 | 来源 / 用途 |
|---|---|---|
| `servantdata.tsv` | `games/fgo/tools/gen_servantdata.ps1` | FGO-py `fgoMetadata.servantData`，Turn 技能评分 |
| `servantlist.tsv` | `games/fgo/tools/gen_servantlist.ps1` | MaaFgo `agent/custom/servant_list.json`（AGPL-3.0），构建从者库：图鉴号/名称/职阶/稀有度/头像模板清单；列 `id, collection_no, name, class, rarity, images`（images 为逗号分隔的模板 stem，无 `.png`），排除 2 个无正式图鉴号的内部变体 |
| `equiplist.tsv` | `games/fgo/tools/gen_equiplist.ps1` | MaaFgo `agent/custom/equip_list.json`（AGPL-3.0），构建礼装库：列 `id, collection_no, name, rarity, images, filter_tag`；1176 条 |
| （已迁移）`../strategies/` | `bun games/fgo/tools/build_strategies.ts` + `node games/fgo/tools/validate_strategies.mjs` | 关卡战斗策略已迁为 TS 源码 + `dist/manifest.json`/`dist/<category>.js`，原 `quest_strategies.json` 已删除；见 `../strategies/README.md` |
| `battlemeta.tsv` | `games/fgo/tools/gen_battlemeta.mjs` | MaaFgo `agent/battle_editor/data/catalog.json`（AGPL-3.0），结构化战斗元数据：从者 ATK / 宝具类型·颜色·倍率·标记 + 3 技能 tags/充能/CD/目标/选项/回合；477 条 |
| `mysticcode.tsv` | `games/fgo/tools/gen_battlemeta.mjs` | MaaFgo `agent/battle_editor/data/catalog.json` 与 `agent/custom/mystic_code_data.json`（AGPL-3.0），御主礼装 28 套：名称/男女图标/order_change + 3 技能 tags/充能/CD/目标 |
