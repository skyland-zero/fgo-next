#!/usr/bin/env node
// 校验 games/fgo/tables/quest_strategies.json（关卡攻略策略库）。
// 用法: node dev/validate_quest_strategies.mjs [路径|-]
// 默认读取仓库根目录下 games/fgo/tables/quest_strategies.json；传 "-" 从 stdin 读取。
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const CATEGORIES = new Set(["interlude", "rank_up", "liberation", "advanced", "main_story", "general"]);
const TARGET_MODES = new Set(["auto", "multi_class_sweep", "adds_first", "focus_boss_first", "rush_break", "stall_survive"]);
const STATUSES = new Set(["", "auto", "partial", "fail_safe"]);
const BOOL_FIELDS = [
  "force_safe",
  "prefer_arts_charge",
  "no_wave_hold",
  "allow_support_np",
  "detect_immortal_boss",
  "focus_danger_np",
  "avoid_aoe_when_adds",
  "focus_immortal_for_guts",
  "prefer_same_color_chain",
  "protect_support",
  "avoid_buff_skills",
  "disable_master_skills",
  "buff_remove_on_boss",
  "sync_buff_with_np",
  "support_force_npc",
  "formation_skip",
];
const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");

function loadTableIds(relPath) {
  const file = path.join(REPO_ROOT, relPath);
  if (!fs.existsSync(file)) return null;
  const ids = new Set();
  const lines = fs.readFileSync(file, "utf8").split(/\r?\n/);
  for (let i = 1; i < lines.length; i++) {
    const id = lines[i].split("\t")[0];
    if (id) ids.add(id);
  }
  return ids;
}
const U8_FIELDS = ["max_skills_per_turn", "hold_np_turns"];

function isPlainObject(v) {
  return v !== null && typeof v === "object" && !Array.isArray(v);
}

function isIntInRange(v, min, max) {
  return Number.isInteger(v) && v >= min && v <= max;
}

function readInput() {
  const arg = process.argv[2];
  if (arg === "-") {
    const text = fs.readFileSync(0, "utf8");
    return { text, label: "<stdin>" };
  }
  let file = arg || "games/fgo/tables/quest_strategies.json";
  if (!arg && !fs.existsSync(file)) {
    const fallback = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "tables", "quest_strategies.json");
    if (fs.existsSync(fallback)) file = fallback;
  }
  return { text: fs.readFileSync(file, "utf8"), label: file };
}

function main() {
  const errors = [];
  const warnings = [];
  const knownServantIds = loadTableIds("games/fgo/tables/servantlist.tsv");
  const knownEquipIds = loadTableIds("games/fgo/tables/equiplist.tsv");
  const { text, label } = readInput();

  let cfg;
  try {
    cfg = JSON.parse(text);
  } catch (err) {
    console.error(`校验失败: ${label} JSON 解析错误: ${err.message}`);
    process.exit(1);
  }

  if (!isPlainObject(cfg)) {
    errors.push("根节点必须是 JSON 对象");
  } else {
    if (!Number.isInteger(cfg.version) || cfg.version < 1) {
      errors.push(`version 必须是 >=1 的整数，当前为 ${JSON.stringify(cfg.version)}`);
    }
    if (!Array.isArray(cfg.rules) || cfg.rules.length === 0) {
      errors.push("rules 必须是非空数组");
    }
  }
  const rules = isPlainObject(cfg) && Array.isArray(cfg.rules) ? cfg.rules : [];

  const categoryCounts = {};
  const statusCounts = {};
  const modeCounts = {};
  const keyOwners = new Map();

  rules.forEach((rule, i) => {
    const where = `rules[${i}]${isPlainObject(rule) && typeof rule.name === "string" && rule.name ? ` (${rule.name})` : ""}`;
    if (!isPlainObject(rule)) {
      errors.push(`${where} 必须是对象`);
      return;
    }

    if (typeof rule.category !== "string" || !CATEGORIES.has(rule.category)) {
      errors.push(`${where} category 非法: ${JSON.stringify(rule.category)}`);
    } else {
      categoryCounts[rule.category] = (categoryCounts[rule.category] || 0) + 1;
    }

    if (!Array.isArray(rule.keys) || rule.keys.length === 0) {
      errors.push(`${where} keys 必须是非空字符串数组`);
    } else {
      const seen = new Set();
      rule.keys.forEach((k, j) => {
        if (typeof k !== "string" || k.length === 0) {
          errors.push(`${where} keys[${j}] 必须是非空字符串`);
          return;
        }
        if (seen.has(k)) {
          errors.push(`${where} keys 内部重复: ${JSON.stringify(k)}`);
        }
        seen.add(k);
        if (!keyOwners.has(k)) keyOwners.set(k, []);
        keyOwners.get(k).push(i);
      });
    }

    if (rule.name !== undefined && typeof rule.name !== "string") {
      errors.push(`${where} name 必须是字符串`);
    }

    const mode = rule.target_mode === undefined ? "auto" : rule.target_mode;
    if (typeof mode !== "string" || !TARGET_MODES.has(mode)) {
      errors.push(`${where} target_mode 非法: ${JSON.stringify(rule.target_mode)}`);
    } else {
      modeCounts[mode] = (modeCounts[mode] || 0) + 1;
    }

    const status = rule.status === undefined ? "" : rule.status;
    if (typeof status !== "string" || !STATUSES.has(status)) {
      errors.push(`${where} status 非法: ${JSON.stringify(rule.status)}（允许 "", auto, partial, fail_safe）`);
    } else {
      const label = status === "" ? "(空)" : status;
      statusCounts[label] = (statusCounts[label] || 0) + 1;
      if (status !== "" && (typeof rule.source !== "string" || rule.source.trim() === "")) {
        errors.push(`${where} 已设置 status='${status}' 但缺少 source`);
      }
    }

    for (const f of ["source", "notes", "card_combo", "limited_mystic_code", "support_template"]) {
      if (rule[f] !== undefined && typeof rule[f] !== "string") {
        errors.push(`${where} ${f} 必须是字符串`);
      }
    }
    if (rule.name_priority !== undefined) {
      if (!Array.isArray(rule.name_priority) || rule.name_priority.some((s) => typeof s !== "string" || s.length === 0)) {
        errors.push(`${where} name_priority 必须是非空字符串数组`);
      }
    }
    if (rule.support_servant_id !== undefined && (!Number.isInteger(rule.support_servant_id) || rule.support_servant_id < 0)) {
      errors.push(`${where} support_servant_id 必须是 >=0 整数`);
    }
    if (rule.card_combo !== undefined && rule.card_combo !== "" && !/^[0-2]{3}$/.test(rule.card_combo)) {
      errors.push(`${where} card_combo 必须是 3 位 0..2 色序或空串，当前为 ${JSON.stringify(rule.card_combo)}`);
    }
    if (rule.limited_mystic_code !== undefined && rule.limited_mystic_code !== "" && rule.limited_mystic_code !== "ares") {
      errors.push(`${where} limited_mystic_code 仅支持 "ares" 或空串`);
    }
    if (status === "" || (typeof rule.source === "string" && rule.source.trim() === "")) {
      warnings.push(`${where} 缺少 status 或 source`);
    }

    for (const f of BOOL_FIELDS) {
      if (rule[f] !== undefined && typeof rule[f] !== "boolean") {
        errors.push(`${where} ${f} 必须是 bool`);
      }
    }
    for (const f of U8_FIELDS) {
      if (rule[f] !== undefined && !isIntInRange(rule[f], 0, 255)) {
        errors.push(`${where} ${f} 必须是 0..255 整数，当前为 ${JSON.stringify(rule[f])}`);
      }
    }

    if (rule.formation !== undefined) {
      if (!isPlainObject(rule.formation)) {
        errors.push(`${where} formation 必须是对象`);
      } else {
        const formation = rule.formation;
        const fw = `${where}.formation`;
        for (const [field, required] of [["servants", true], ["equips", false]]) {
          const arr = formation[field];
          if (arr === undefined) {
            if (required) errors.push(`${fw} ${field} 必须是最多 5 个 ID 的数组`);
            continue;
          }
          if (!Array.isArray(arr)) {
            errors.push(`${fw} ${field} 必须是数组`);
            continue;
          }
          if (arr.length > 5) {
            errors.push(`${fw} ${field} 最多 5 个 ID，当前为 ${arr.length}`);
          }
          arr.forEach((id, k) => {
            if (typeof id !== "string") {
              errors.push(`${fw} ${field}[${k}] 必须是字符串，当前为 ${JSON.stringify(id)}`);
            } else if (id.length === 0) {
              errors.push(`${fw} ${field}[${k}] 不能为空字符串`);
            } else if (id.length > 24 || !/^[0-9]+$/.test(id)) {
              errors.push(`${fw} ${field}[${k}] 必须是 1..24 位纯数字 ID，当前为 ${JSON.stringify(id)}`);
            } else if (field === "servants" && knownServantIds && !knownServantIds.has(id)) {
              errors.push(`${fw} servants[${k}] 从者 ID ${id} 不在 games/fgo/tables/servantlist.tsv`);
            } else if (field === "equips" && knownEquipIds && !knownEquipIds.has(id)) {
              errors.push(`${fw} equips[${k}] 礼装 ID ${id} 不在 games/fgo/tables/equiplist.tsv`);
            }
          });
        }
      }
    }

    if (rule.variants !== undefined) {
      if (!Array.isArray(rule.variants)) {
        errors.push(`${where} variants 必须是数组`);
      } else {
        rule.variants.forEach((v, j) => {
          const vw = `${where}.variants[${j}]`;
          if (!isPlainObject(v)) {
            errors.push(`${vw} 必须是对象`);
            return;
          }
          for (const f of ["min_enemy_hp", "max_enemy_hp"]) {
            if (v[f] !== undefined && (!Number.isInteger(v[f]) || v[f] < 0)) {
              errors.push(`${vw} ${f} 必须是 >=0 整数`);
            }
          }
          for (const f of ["min_enemies", "max_enemies"]) {
            if (v[f] !== undefined && !isIntInRange(v[f], 0, 6)) {
              errors.push(`${vw} ${f} 必须是 0..6 整数`);
            }
          }
          if (v.target_mode !== undefined && (typeof v.target_mode !== "string" || !TARGET_MODES.has(v.target_mode))) {
            errors.push(`${vw} target_mode 非法`);
          }
          for (const f of BOOL_FIELDS) {
            if (v[f] !== undefined && v[f] !== null && typeof v[f] !== "boolean") {
              errors.push(`${vw} ${f} 必须是 bool 或 null`);
            }
          }
          for (const f of U8_FIELDS) {
            if (v[f] !== undefined && v[f] !== null && !isIntInRange(v[f], 0, 255)) {
              errors.push(`${vw} ${f} 必须是 0..255 整数或 null`);
            }
          }
          for (const f of ["card_combo", "limited_mystic_code", "name"]) {
            if (v[f] !== undefined && typeof v[f] !== "string") errors.push(`${vw} ${f} 必须是字符串`);
          }
        });
      }
    }

    if (rule.stage_overrides !== undefined) {
      if (!Array.isArray(rule.stage_overrides)) {
        errors.push(`${where} stage_overrides 必须是数组`);
      } else {
        const stages = new Set();
        rule.stage_overrides.forEach((ov, j) => {
          const ow = `${where}.stage_overrides[${j}]`;
          if (!isPlainObject(ov)) {
            errors.push(`${ow} 必须是对象`);
            return;
          }
          if (!Number.isInteger(ov.stage) || ov.stage <= 0) {
            errors.push(`${ow} stage 必须是 >0 的整数，当前为 ${JSON.stringify(ov.stage)}`);
          } else if (stages.has(ov.stage)) {
            errors.push(`${ow} stage 重复: ${ov.stage}`);
          } else {
            stages.add(ov.stage);
          }
          if (ov.target_mode !== undefined && (typeof ov.target_mode !== "string" || !TARGET_MODES.has(ov.target_mode))) {
            errors.push(`${ow} target_mode 非法: ${JSON.stringify(ov.target_mode)}`);
          }
          for (const f of BOOL_FIELDS) {
            if (ov[f] !== undefined && ov[f] !== null && typeof ov[f] !== "boolean") {
              errors.push(`${ow} ${f} 必须是 bool 或 null`);
            }
          }
          for (const f of U8_FIELDS) {
            if (ov[f] !== undefined && ov[f] !== null && !isIntInRange(ov[f], 0, 255)) {
              errors.push(`${ow} ${f} 必须是 0..255 整数或 null`);
            }
          }
          if (ov.card_combo !== undefined && ov.card_combo !== null && typeof ov.card_combo !== "string") {
            errors.push(`${ow} card_combo 必须是字符串或 null`);
          }
        });
      }
    }
  });

  const dupes = [...keyOwners.entries()].filter(([, owners]) => owners.length > 1);
  for (const [key, owners] of dupes) {
    warnings.push(`重复 key ${JSON.stringify(key)} 出现在规则索引: ${owners.join(", ")}`);
  }

  const fmt = (obj) =>
    Object.entries(obj)
      .sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))
      .map(([k, v]) => `${k}=${v}`)
      .join(", ") || "(无)";

  console.log(`文件: ${label}`);
  console.log(`version: ${isPlainObject(cfg) ? JSON.stringify(cfg.version) : "?"}`);
  console.log(`规则总数: ${rules.length}`);
  console.log(`分类统计: ${fmt(categoryCounts)}`);
  console.log(`状态统计: ${fmt(statusCounts)}`);
  console.log(`target_mode 统计: ${fmt(modeCounts)}`);
  console.log(`重复 key 警告: ${dupes.length === 0 ? "无" : dupes.length + " 组"}`);
  for (const w of warnings) console.log(`[警告] ${w}`);
  for (const e of errors) console.log(`[错误] ${e}`);

  if (errors.length > 0) {
    console.error(`校验失败: ${errors.length} 个错误, ${warnings.length} 个警告`);
    process.exit(1);
  }
  console.log(`校验通过: ${rules.length} 条规则, ${warnings.length} 个警告`);
}

main();
