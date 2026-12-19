#!/usr/bin/env node
// 校验 games/fgo/strategies/dist 下的 TS 策略打包产物：manifest、类别 bundle、字段 schema、
// key/id 唯一性、formation 从者/礼装 ID 白名单与计数一致性。
// 用法: node games/fgo/tools/validate_strategies.mjs [distDir]
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../../..");
const distDir = path.resolve(REPO_ROOT, process.argv[2] || "games/fgo/strategies/dist");
const TARGET_MODES = new Set(["auto", "multi_class_sweep", "adds_first", "focus_boss_first", "rush_break", "stall_survive"]);
const STATUSES = new Set(["", "auto", "partial", "fail_safe"]);
const BOOL_FIELDS = [
  "force_safe", "prefer_arts_charge", "no_wave_hold", "allow_support_np", "detect_immortal_boss",
  "focus_danger_np", "avoid_aoe_when_adds", "focus_immortal_for_guts", "prefer_same_color_chain",
  "protect_support", "avoid_buff_skills", "disable_master_skills", "buff_remove_on_boss",
  "sync_buff_with_np", "support_force_npc", "formation_skip",
];
const U8_FIELDS = ["max_skills_per_turn", "hold_np_turns"];
const CATEGORIES = new Set(["interlude", "rank_up", "liberation", "advanced", "main_story", "general"]);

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
const knownServantIds = loadTableIds("games/fgo/tables/servantlist.tsv");
const knownEquipIds = loadTableIds("games/fgo/tables/equiplist.tsv");

const isPlainObject = (v) => v !== null && typeof v === "object" && !Array.isArray(v);
const isIntInRange = (v, min, max) => Number.isInteger(v) && v >= min && v <= max;

function loadBundle(dir, cat) {
  const file = path.join(dir, cat.file);
  const code = fs.readFileSync(file, "utf8");
  const sandbox = { globalThis: null };
  sandbox.globalThis = sandbox;
  vm.runInNewContext(code, sandbox, { filename: cat.file, timeout: 5000 });
  const bundles = sandbox.__fgoStrategyBundles;
  if (!Array.isArray(bundles) || bundles.length !== 1) throw new Error(`bundle ${cat.file} did not register exactly one bundle`);
  if (bundles[0].category !== cat.category) throw new Error(`bundle category mismatch: ${bundles[0].category} != ${cat.category}`);
  if (!Array.isArray(bundles[0].strategies)) throw new Error(`bundle ${cat.file} strategies is not an array`);
  return bundles[0].strategies;
}

function validateRule(rule, where, errors, warnings, categoryCounts, statusCounts, modeCounts, keyOwners, idOwners) {
  if (!isPlainObject(rule)) {
    errors.push(`${where} 必须是对象`);
    return;
  }
  if (typeof rule.id !== "string" || rule.id.length === 0) errors.push(`${where} 缺少非空 id`);
  else {
    if (idOwners.has(rule.id)) errors.push(`${where} id 重复: ${rule.id}`);
    idOwners.set(rule.id, where);
  }
  if (typeof rule.category !== "string" || !CATEGORIES.has(rule.category)) {
    errors.push(`${where} category 非法: ${JSON.stringify(rule.category)}`);
  } else {
    categoryCounts[rule.category] = (categoryCounts[rule.category] || 0) + 1;
  }
  if (!Array.isArray(rule.keys) || rule.keys.length === 0) {
    if (typeof rule.match !== "function") errors.push(`${where} keys 必须是非空字符串数组`);
  } else {
    const seen = new Set();
    rule.keys.forEach((k, j) => {
      if (typeof k !== "string" || k.length === 0) {
        errors.push(`${where} keys[${j}] 必须是非空字符串`);
        return;
      }
      if (seen.has(k)) errors.push(`${where} keys 内部重复: ${JSON.stringify(k)}`);
      seen.add(k);
      if (!keyOwners.has(k)) keyOwners.set(k, []);
      keyOwners.get(k).push(where);
    });
  }
  if (rule.name !== undefined && typeof rule.name !== "string") errors.push(`${where} name 必须是字符串`);
  const mode = rule.target_mode === undefined ? "auto" : rule.target_mode;
  if (typeof mode !== "string" || !TARGET_MODES.has(mode)) errors.push(`${where} target_mode 非法: ${JSON.stringify(rule.target_mode)}`);
  else modeCounts[mode] = (modeCounts[mode] || 0) + 1;
  const status = rule.status === undefined ? "" : rule.status;
  if (typeof status !== "string" || !STATUSES.has(status)) errors.push(`${where} status 非法: ${JSON.stringify(rule.status)}`);
  else {
    const label = status === "" ? "(空)" : status;
    statusCounts[label] = (statusCounts[label] || 0) + 1;
    if (status !== "" && (typeof rule.source !== "string" || rule.source.trim() === "")) errors.push(`${where} 已设置 status='${status}' 但缺少 source`);
  }
  for (const f of ["source", "notes", "card_combo", "limited_mystic_code", "support_template"]) {
    if (rule[f] !== undefined && typeof rule[f] !== "string") errors.push(`${where} ${f} 必须是字符串`);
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
    errors.push(`${where} card_combo 必须是 3 位 0..2 色序或空串`);
  }
  if (rule.limited_mystic_code !== undefined && rule.limited_mystic_code !== "" && rule.limited_mystic_code !== "ares") {
    errors.push(`${where} limited_mystic_code 仅支持 "ares" 或空串`);
  }
  for (const f of BOOL_FIELDS) {
    if (rule[f] !== undefined && typeof rule[f] !== "boolean") errors.push(`${where} ${f} 必须是 bool`);
  }
  for (const f of U8_FIELDS) {
    if (rule[f] !== undefined && !isIntInRange(rule[f], 0, 255)) errors.push(`${where} ${f} 必须是 0..255 整数`);
  }
  for (const hook of ["onBattleStart", "onWaveStart", "onTurn", "match"]) {
    if (rule[hook] !== undefined && typeof rule[hook] !== "function") errors.push(`${where} ${hook} 必须是函数`);
  }
  if (rule.formation !== undefined && rule.formation !== null) {
    if (!isPlainObject(rule.formation)) errors.push(`${where} formation 必须是对象或 null`);
    else {
      const f = rule.formation;
      const fw = `${where}.formation`;
      if (!Array.isArray(f.servants) || f.servants.length > 5) errors.push(`${fw} servants 必须是 1..5 个 ID 的数组`);
      else f.servants.forEach((id, k) => {
        if (typeof id !== "string" || !/^[0-9]{1,24}$/.test(id)) errors.push(`${fw} servants[${k}] 非法 ID`);
        else if (knownServantIds && !knownServantIds.has(id)) errors.push(`${fw} servants[${k}] 从者 ID ${id} 不在 servantlist.tsv`);
      });
      if (f.equips !== undefined) {
        if (!Array.isArray(f.equips) || f.equips.length > 5) errors.push(`${fw} equips 必须是最多 5 个 ID 的数组`);
        else f.equips.forEach((id, k) => {
          if (typeof id !== "string" || !/^[0-9]{1,24}$/.test(id)) errors.push(`${fw} equips[${k}] 非法 ID`);
          else if (knownEquipIds && !knownEquipIds.has(id)) errors.push(`${fw} equips[${k}] 礼装 ID ${id} 不在 equiplist.tsv`);
        });
      }
      if (f.noSupport !== undefined && typeof f.noSupport !== "boolean") errors.push(`${fw} noSupport 必须是 bool`);
    }
  }
  if (rule.variants !== undefined) {
    if (!Array.isArray(rule.variants)) errors.push(`${where} variants 必须是数组`);
    else rule.variants.forEach((v, j) => {
      const vw = `${where}.variants[${j}]`;
      if (!isPlainObject(v)) { errors.push(`${vw} 必须是对象`); return; }
      for (const f of ["min_enemy_hp", "max_enemy_hp"]) {
        if (v[f] !== undefined && (!Number.isInteger(v[f]) || v[f] < 0)) errors.push(`${vw} ${f} 必须是 >=0 整数`);
      }
      for (const f of ["min_enemies", "max_enemies"]) {
        if (v[f] !== undefined && !isIntInRange(v[f], 0, 6)) errors.push(`${vw} ${f} 必须是 0..6 整数`);
      }
      if (v.target_mode !== undefined && (typeof v.target_mode !== "string" || !TARGET_MODES.has(v.target_mode))) errors.push(`${vw} target_mode 非法`);
      for (const f of BOOL_FIELDS) {
        if (v[f] !== undefined && v[f] !== null && typeof v[f] !== "boolean") errors.push(`${vw} ${f} 必须是 bool 或 null`);
      }
      for (const f of U8_FIELDS) {
        if (v[f] !== undefined && v[f] !== null && !isIntInRange(v[f], 0, 255)) errors.push(`${vw} ${f} 必须是 0..255 整数或 null`);
      }
      for (const f of ["card_combo", "limited_mystic_code", "name"]) {
        if (v[f] !== undefined && typeof v[f] !== "string") errors.push(`${vw} ${f} 必须是字符串`);
      }
    });
  }
  if (rule.stage_overrides !== undefined) {
    if (!Array.isArray(rule.stage_overrides)) errors.push(`${where} stage_overrides 必须是数组`);
    else {
      const stages = new Set();
      rule.stage_overrides.forEach((ov, j) => {
        const ow = `${where}.stage_overrides[${j}]`;
        if (!isPlainObject(ov)) { errors.push(`${ow} 必须是对象`); return; }
        if (!Number.isInteger(ov.stage) || ov.stage <= 0) errors.push(`${ow} stage 必须是 >0 整数`);
        else if (stages.has(ov.stage)) errors.push(`${ow} stage 重复: ${ov.stage}`);
        else stages.add(ov.stage);
        if (ov.target_mode !== undefined && (typeof ov.target_mode !== "string" || !TARGET_MODES.has(ov.target_mode))) errors.push(`${ow} target_mode 非法`);
        for (const f of BOOL_FIELDS) {
          if (ov[f] !== undefined && ov[f] !== null && typeof ov[f] !== "boolean") errors.push(`${ow} ${f} 必须是 bool 或 null`);
        }
        for (const f of U8_FIELDS) {
          if (ov[f] !== undefined && ov[f] !== null && !isIntInRange(ov[f], 0, 255)) errors.push(`${ow} ${f} 必须是 0..255 整数或 null`);
        }
        if (ov.card_combo !== undefined && ov.card_combo !== null && typeof ov.card_combo !== "string") errors.push(`${ow} card_combo 必须是字符串或 null`);
      });
    }
  }
}

function main() {
  const errors = [];
  const warnings = [];
  const manifestPath = path.join(distDir, "manifest.json");
  if (!fs.existsSync(manifestPath)) {
    console.error("缺少 manifest.json:", manifestPath);
    process.exit(1);
  }
  let manifest;
  try { manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8")); }
  catch (err) { console.error("manifest.json 解析失败:", err.message); process.exit(1); }
  if (!isPlainObject(manifest)) errors.push("manifest 根节点必须是对象");
  if (!Number.isInteger(manifest.version) || manifest.version < 1) errors.push("manifest.version 必须是 >=1 整数");
  if (manifest.apiVersion !== 1) errors.push("manifest.apiVersion 必须为 1");
  if (!Array.isArray(manifest.categories) || manifest.categories.length === 0) errors.push("manifest.categories 必须是非空数组");
  const categoryCounts = {}, statusCounts = {}, modeCounts = {};
  const keyOwners = new Map(), idOwners = new Map();
  let total = 0;
  const seenCats = new Set();
  for (const cat of manifest.categories || []) {
    if (!isPlainObject(cat) || typeof cat.category !== "string" || typeof cat.file !== "string") {
      errors.push("manifest.categories 条目缺少 category/file");
      continue;
    }
    if (seenCats.has(cat.category)) errors.push(`manifest 类别重复: ${cat.category}`);
    seenCats.add(cat.category);
    if (cat.file.includes("..") || cat.file.includes("/") || cat.file.includes("\\")) errors.push(`manifest 类别 ${cat.category} file 必须是 dist 下的文件名`);
    const file = path.join(distDir, cat.file);
    if (!fs.existsSync(file)) { errors.push(`缺少策略包: ${cat.file}`); continue; }
    let strategies;
    try { strategies = loadBundle(distDir, cat); }
    catch (err) { errors.push(`${cat.file}: ${err.message}`); continue; }
    if (cat.count !== undefined && cat.count !== strategies.length) errors.push(`${cat.file}: manifest count=${cat.count} != 实际 ${strategies.length}`);
    total += strategies.length;
    strategies.forEach((rule, i) => {
      const where = `${cat.file}[${i}]${rule && typeof rule.name === "string" ? ` (${rule.name})` : ""}`;
      validateRule(rule, where, errors, warnings, categoryCounts, statusCounts, modeCounts, keyOwners, idOwners);
    });
  }
  const dupes = [...keyOwners.entries()].filter(([, owners]) => owners.length > 1);
  for (const [key, owners] of dupes) warnings.push(`重复 key ${JSON.stringify(key)} 出现在: ${owners.join(", ")}`);
  const fmt = (obj) => Object.entries(obj).sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])).map(([k, v]) => `${k}=${v}`).join(", ") || "(无)";
  console.log(`dist: ${distDir}`);
  console.log(`策略总数: ${total}`);
  console.log(`分类: ${fmt(categoryCounts)}`);
  console.log(`status: ${fmt(statusCounts)}`);
  console.log(`target_mode: ${fmt(modeCounts)}`);
  console.log(`重复 key: ${dupes.length}`);
  for (const w of warnings) console.log(`[警告] ${w}`);
  for (const e of errors) console.log(`[错误] ${e}`);
  if (errors.length > 0) {
    console.error(`校验失败: ${errors.length} 个错误, ${warnings.length} 个警告`);
    process.exit(1);
  }
  console.log(`校验通过: ${total} 条策略, ${warnings.length} 个警告`);
}
main();
