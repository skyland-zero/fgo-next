// Generated from flow.ts by dev/build_flows.ts. DO NOT EDIT.
(function () {
  var module = { exports: {} };
var __defProp = Object.defineProperty;
var __getOwnPropNames = Object.getOwnPropertyNames;
var __getOwnPropDesc = Object.getOwnPropertyDescriptor;
var __hasOwnProp = Object.prototype.hasOwnProperty;
function __accessProp(key) {
  return this[key];
}
var __toCommonJS = (from) => {
  var entry = (__moduleCache ??= new WeakMap).get(from), desc;
  if (entry)
    return entry;
  entry = __defProp({}, "__esModule", { value: true });
  if (from && typeof from === "object" || typeof from === "function") {
    for (var key of __getOwnPropNames(from))
      if (!__hasOwnProp.call(entry, key))
        __defProp(entry, key, {
          get: __accessProp.bind(from, key),
          enumerable: !(desc = __getOwnPropDesc(from, key)) || desc.enumerable
        });
  }
  __moduleCache.set(from, entry);
  return entry;
};
var __moduleCache;
var __returnValue = (v) => v;
function __exportSetter(name, newValue) {
  this[name] = __returnValue.bind(null, newValue);
}
var __export = (target, all) => {
  for (var name in all)
    __defProp(target, name, {
      get: all[name],
      enumerable: true,
      configurable: true,
      set: __exportSetter.bind(all, name)
    });
};

// games/fgo/flows/bag_tidy/flow.ts
var exports_flow = {};
__export(exports_flow, {
  default: () => flow_default
});
module.exports = __toCommonJS(exports_flow);

// games/fgo/flows/_shared/opts.ts
function asInt(v, def) {
  if (typeof v === "number" && isFinite(v))
    return Math.trunc(v);
  if (typeof v === "string" && v.trim() !== "") {
    const n = Number(v);
    if (isFinite(n))
      return Math.trunc(n);
  }
  return def;
}
function asBool(v, def) {
  if (typeof v === "boolean")
    return v;
  if (typeof v === "number")
    return v !== 0;
  if (typeof v === "string") {
    const s = v.trim().toLowerCase();
    if (s === "true" || s === "1" || s === "yes" || s === "on")
      return true;
    if (s === "false" || s === "0" || s === "no" || s === "off")
      return false;
  }
  return def;
}

// games/fgo/flows/_shared/cleanup_policy.ts
var CLEANUP_POLICY_FILE = "cleanup_policy.json";
var CLEANUP_PLAN_FILE = "cleanup_plan.json";
var COLLECTION_AUDIT_FILE = "collection_audit.json";
var HARD_LOCKED_NEVER_TOUCH_SERVANT_IDS = [
  "800100"
];
var HARD_LOCKED_SERVANT_IDS = [
  "800100",
  "702800",
  "204100",
  "304900",
  "101200",
  "502100",
  "500200",
  "402500",
  "1100600",
  "504300",
  "603300",
  "703500"
];
var DEFAULT_KEEP_LV1_IDS = [
  "400600",
  "300900",
  "504400",
  "501500",
  "204100"
];
var DEFAULT_PROTECTED_CE_IDS = [
  "9400180"
];
var DEFAULT_PROTECTED_CE_NAMES = [
  "龙脉",
  "卡姆兰之战",
  "宝石剑泽尔里奇",
  "柳洞寺"
];
var HARD_NEVER_BURN_CE_TAGS = [
  "活动",
  "羁绊",
  "牵绊",
  "纪念",
  "配布",
  "经验值",
  "巧克力",
  "回礼"
];
var EMBER_CLASS_NAMES = [
  "saber",
  "archer",
  "lancer",
  "rider",
  "caster",
  "assassin",
  "berserker",
  "all"
];
function createDefaultPolicy() {
  return {
    schema_version: 1,
    servants: {
      mode: "allowlist",
      np_upgrade_allow_ids: [],
      allow_ids: [],
      protected_ids: [...HARD_LOCKED_SERVANT_IDS],
      keep_lv1_ids: [...DEFAULT_KEEP_LV1_IDS],
      keep_counts: {},
      require_locked_np5: true,
      allow_burn_star0: false,
      allow_burn_star12: false,
      allow_burn_star3: true,
      min_match_score: 0.78,
      max_np_per_run: 20,
      max_per_run: 50
    },
    embers: {
      mode: "allowlist",
      allow_burn_rarities: [],
      allow_burn_star4_classes: [],
      max_per_run: 100
    },
    equips: {
      mode: "allowlist",
      allow_burn_star3_ids: [],
      allow_bomb_star12_ids: [],
      protected_ids: [...DEFAULT_PROTECTED_CE_IDS],
      protected_names: [...DEFAULT_PROTECTED_CE_NAMES],
      never_burn_tags: [...HARD_NEVER_BURN_CE_TAGS],
      require_locked_mlb: true,
      reserve_mlb_copies: 1,
      min_match_score: 0.88,
      max_per_run: 50
    }
  };
}
function asStrArray(v, fallback) {
  if (!Array.isArray(v))
    return [...fallback];
  const out = [];
  for (const item of v) {
    if (typeof item === "string") {
      const s = item.trim();
      if (s.length > 0 && !out.includes(s))
        out.push(s);
    }
  }
  return out;
}
function asNumArray(v) {
  if (!Array.isArray(v))
    return [];
  const out = [];
  for (const item of v) {
    if (typeof item === "number" && isFinite(item)) {
      const n = Math.trunc(item);
      if (!out.includes(n))
        out.push(n);
    }
  }
  return out;
}
function asBool2(v, fallback) {
  return typeof v === "boolean" ? v : fallback;
}
function asInt2(v, fallback, min, max) {
  if (typeof v !== "number" || !isFinite(v))
    return fallback;
  const n = Math.trunc(v);
  return Math.max(min, Math.min(max, n));
}
function asFloat(v, fallback, min, max) {
  if (typeof v !== "number" || !isFinite(v))
    return fallback;
  return Math.max(min, Math.min(max, v));
}
function asKeepCounts(v) {
  const out = {};
  if (!v || typeof v !== "object" || Array.isArray(v))
    return out;
  for (const [k, rawVal] of Object.entries(v)) {
    const id = k.trim();
    if (id.length === 0)
      continue;
    if (typeof rawVal === "number" && isFinite(rawVal)) {
      out[id] = Math.max(1, Math.min(50, Math.trunc(rawVal)));
    }
  }
  return out;
}
function normalizePolicy(raw) {
  const base = createDefaultPolicy();
  const warnings = [];
  if (!raw || typeof raw !== "object") {
    warnings.push("策略文件为空或非对象，使用全空白名单默认策略（不碰任何资产）");
    return { policy: base, warnings };
  }
  const obj = raw;
  const sObj = obj.servants && typeof obj.servants === "object" ? obj.servants : {};
  const eObj = obj.embers && typeof obj.embers === "object" ? obj.embers : {};
  const cObj = obj.equips && typeof obj.equips === "object" ? obj.equips : {};
  if (sObj.mode !== undefined && sObj.mode !== "allowlist") {
    warnings.push("servants.mode 强制锁定为 allowlist，忽略 " + String(sObj.mode));
  }
  if (eObj.mode !== undefined && eObj.mode !== "allowlist") {
    warnings.push("embers.mode 强制锁定为 allowlist，忽略 " + String(eObj.mode));
  }
  if (cObj.mode !== undefined && cObj.mode !== "allowlist") {
    warnings.push("equips.mode 强制锁定为 allowlist，忽略 " + String(cObj.mode));
  }
  const protectedServants = new Set([...HARD_LOCKED_SERVANT_IDS, ...asStrArray(sObj.protected_ids, [])]);
  const keepLv1 = asStrArray(sObj.keep_lv1_ids, DEFAULT_KEEP_LV1_IDS);
  const keepCounts = asKeepCounts(sObj.keep_counts);
  const npUpgradeAllow = asStrArray(sObj.np_upgrade_allow_ids, []);
  const allowIds = asStrArray(sObj.allow_ids, []);
  for (const lockedId of HARD_LOCKED_NEVER_TOUCH_SERVANT_IDS) {
    if (npUpgradeAllow.includes(lockedId) || allowIds.includes(lockedId)) {
      warnings.push("servants 白名单含绝对禁动ID " + lockedId + "，已由代码硬锁拦截");
    }
  }
  const rawRarities = asNumArray(eObj.allow_burn_rarities);
  const filteredRarities = [];
  for (const r of rawRarities) {
    if (r >= 1 && r <= 4)
      filteredRarities.push(r);
    else if (r === 5)
      warnings.push("embers.allow_burn_rarities 含 5★，已被代码硬锁强制剔除");
  }
  const star4Classes = asStrArray(eObj.allow_burn_star4_classes, []).map((s) => s.toLowerCase());
  const protectedCeIds = new Set([...DEFAULT_PROTECTED_CE_IDS, ...asStrArray(cObj.protected_ids, [])]);
  const protectedCeNames = new Set([...DEFAULT_PROTECTED_CE_NAMES, ...asStrArray(cObj.protected_names, [])]);
  const neverBurnTags = new Set([...HARD_NEVER_BURN_CE_TAGS, ...asStrArray(cObj.never_burn_tags, [])]);
  const policy = {
    schema_version: 1,
    servants: {
      mode: "allowlist",
      np_upgrade_allow_ids: npUpgradeAllow,
      allow_ids: allowIds,
      protected_ids: Array.from(protectedServants),
      keep_lv1_ids: keepLv1,
      keep_counts: keepCounts,
      require_locked_np5: asBool2(sObj.require_locked_np5, true),
      allow_burn_star0: asBool2(sObj.allow_burn_star0, false),
      allow_burn_star12: asBool2(sObj.allow_burn_star12, false),
      allow_burn_star3: asBool2(sObj.allow_burn_star3, true),
      min_match_score: asFloat(sObj.min_match_score, 0.78, 0.5, 0.99),
      max_np_per_run: asInt2(sObj.max_np_per_run, 20, 0, 200),
      max_per_run: asInt2(sObj.max_per_run, 50, 0, 500)
    },
    embers: {
      mode: "allowlist",
      allow_burn_rarities: filteredRarities,
      allow_burn_star4_classes: star4Classes,
      max_per_run: asInt2(eObj.max_per_run, 100, 0, 500)
    },
    equips: {
      mode: "allowlist",
      allow_burn_star3_ids: asStrArray(cObj.allow_burn_star3_ids, []),
      allow_bomb_star12_ids: asStrArray(cObj.allow_bomb_star12_ids, []),
      protected_ids: Array.from(protectedCeIds),
      protected_names: Array.from(protectedCeNames),
      never_burn_tags: Array.from(neverBurnTags),
      require_locked_mlb: asBool2(cObj.require_locked_mlb, true),
      reserve_mlb_copies: asInt2(cObj.reserve_mlb_copies, 1, 1, 5),
      min_match_score: asFloat(cObj.min_match_score, 0.88, 0.5, 0.99),
      max_per_run: asInt2(cObj.max_per_run, 50, 0, 500)
    }
  };
  return { policy, warnings };
}
function hasProtectedTag(tag, forbidden) {
  if (!tag)
    return null;
  for (const kw of forbidden) {
    if (kw.length > 0 && tag.indexOf(kw) >= 0)
      return kw;
  }
  return null;
}
function planCleanup(audit, policy, opts) {
  const warnings = [];
  const notes = [
    "默认全空白名单：不在任何名单内的从者/种火/礼装一律 KEEP，绝不触碰。",
    "硬锁规则在代码层写死（4★/5★从者、800100玛修、5★种火、全部芙芙、4★/5★礼装、礼装经验卡、未识别ID）；0★安哥拉曼纽仅在显式授权后升满宝并在NP=5后按allow_burn_star0处理。",
    "实机执行变还/宝具强化时，必须在目标卡片上二次复核：高置信ID命中、未锁定、未编队/未装备、Lv.1 且保留份不动。"
  ];
  const servantCap = opts?.maxPerRunOverride !== undefined ? Math.max(0, Math.trunc(opts.maxPerRunOverride)) : policy.servants.max_per_run;
  const npCap = opts?.maxNpPerRunOverride !== undefined ? Math.max(0, Math.trunc(opts.maxNpPerRunOverride)) : policy.servants.max_np_per_run;
  const emberCap = opts?.maxPerRunOverride !== undefined ? Math.max(0, Math.trunc(opts.maxPerRunOverride)) : policy.embers.max_per_run;
  const equipCap = opts?.maxPerRunOverride !== undefined ? Math.max(0, Math.trunc(opts.maxPerRunOverride)) : policy.equips.max_per_run;
  const heldOk = audit.scan_complete?.held_servants === true && audit.checksums?.held_servants_copies_ok !== false;
  const stockOk = audit.held_stock?.exp?.ok === true;
  if (!heldOk) {
    warnings.push("审计中所持从者段未完成或未通过校验和，禁止实机执行变还（仅允许 dry_run 审阅）");
  }
  if (!stockOk) {
    warnings.push("审计中所持栏位种火矩阵未完成或不可用，所持种火计划仅覆盖已确认项");
  }
  const npUpgradeAllow = new Set(policy.servants.np_upgrade_allow_ids);
  const servantAllow = new Set(policy.servants.allow_ids);
  const neverTouchServants = new Set(HARD_LOCKED_NEVER_TOUCH_SERVANT_IDS);
  const servantProtected = new Set([...HARD_LOCKED_SERVANT_IDS, ...policy.servants.protected_ids]);
  const keepLv1Set = new Set(policy.servants.keep_lv1_ids);
  const servantRuntimeChecks = ["match_id_high_conf", "unlocked", "not_in_party", "level_eq_1", "locked_np5_exists"];
  const npRuntimeChecks = ["match_id_high_conf", "unlocked", "not_in_party", "level_eq_1", "np_target_le_5"];
  const servantItems = [];
  let servBurn = 0;
  let servFeedNp = 0;
  let servBurnAfterNp5Est = 0;
  let servDeferred = 0;
  let servKeepEntries = 0;
  let totalPrisms = 0;
  for (const s of audit.held_servants ?? []) {
    const id = typeof s.id === "string" ? s.id : "";
    const name = typeof s.name === "string" ? s.name : "";
    const cls = typeof s.class === "string" ? s.class : "";
    const rarity = typeof s.rarity === "number" && isFinite(s.rarity) ? Math.trunc(s.rarity) : -1;
    const copies = Math.max(0, Math.trunc(s.copies ?? 0));
    const score = typeof s.match_score === "number" ? s.match_score : 0;
    const hasCustomKeep = Object.prototype.hasOwnProperty.call(policy.servants.keep_counts, id);
    const reserve = hasCustomKeep ? Math.max(1, Math.trunc(policy.servants.keep_counts[id])) : 1 + (keepLv1Set.has(id) ? 1 : 0);
    const npKnown = s.detail_read === true && typeof s.np_level === "number" && isFinite(s.np_level) && s.np_level >= 1 && s.np_level <= 5;
    const npVal = npKnown ? Math.trunc(s.np_level) : null;
    const pushKeep = (reason) => {
      servKeepEntries++;
      servantItems.push({
        id,
        name,
        class: cls,
        rarity,
        copies,
        np_level: npVal,
        reserve,
        action: "KEEP",
        count: 0,
        estimated_burn_after_np5: 0,
        estimated_mana_prisms: 0,
        reason,
        require_runtime_checks: []
      });
    };
    if (!id) {
      pushKeep("missing_id");
      continue;
    }
    if (rarity < 0 || rarity >= 4 || rarity === 0 && id !== "1100100") {
      pushKeep("hard_locked_rarity");
      continue;
    }
    if (neverTouchServants.has(id)) {
      pushKeep("hard_locked_servant");
      continue;
    }
    const canFeedNp = npUpgradeAllow.has(id);
    const canBurnId = servantAllow.has(id);
    if (!canFeedNp && !canBurnId) {
      pushKeep("not_in_allowlist");
      continue;
    }
    if (score < policy.servants.min_match_score) {
      pushKeep("low_confidence(" + score.toFixed(3) + ")");
      continue;
    }
    if (copies <= 0) {
      pushKeep("zero_copies_in_scan");
      continue;
    }
    const isProtectedNoBurn = servantProtected.has(id);
    const burnRarityEnabled = rarity === 0 ? policy.servants.allow_burn_star0 : rarity === 1 || rarity === 2 ? policy.servants.allow_burn_star12 : policy.servants.allow_burn_star3;
    const burnDisabledReason = rarity === 0 ? "star0_burn_disabled" : rarity === 1 || rarity === 2 ? "star12_burn_disabled" : "star3_burn_disabled";
    const eligibleToBurn = canBurnId && !isProtectedNoBurn && burnRarityEnabled;
    if (canFeedNp) {
      if (npVal === null) {
        pushKeep("np_unknown_need_detail");
        continue;
      }
      if (npVal < 5) {
        if (copies <= reserve) {
          pushKeep("reserve_copy(keep=" + reserve + ")");
          continue;
        }
        const feedable = copies - reserve;
        const wanted = Math.min(feedable, 5 - npVal);
        const npRemaining = Math.max(0, npCap - servFeedNp);
        const takeNp = Math.min(wanted, npRemaining);
        const deferredNp = wanted - takeNp;
        const estBurnAfterNp5 = eligibleToBurn ? Math.max(0, copies - reserve - wanted) : 0;
        servBurnAfterNp5Est += estBurnAfterNp5;
        if (takeNp > 0) {
          servFeedNp += takeNp;
          servantItems.push({
            id,
            name,
            class: cls,
            rarity,
            copies,
            np_level: npVal,
            reserve,
            action: "FEED_NP",
            count: takeNp,
            estimated_burn_after_np5: estBurnAfterNp5,
            estimated_mana_prisms: 0,
            reason: "未满5宝(当前NP" + npVal + ")，先升满宝（预留" + reserve + "份不动）",
            require_runtime_checks: npRuntimeChecks
          });
        }
        if (deferredNp > 0) {
          servDeferred += deferredNp;
          servantItems.push({
            id,
            name,
            class: cls,
            rarity,
            copies,
            np_level: npVal,
            reserve,
            action: "DEFERRED_CAP",
            count: deferredNp,
            estimated_burn_after_np5: takeNp === 0 ? estBurnAfterNp5 : 0,
            estimated_mana_prisms: 0,
            reason: "超出单批宝具强化上限 max_np_per_run=" + npCap + "，留待下次",
            require_runtime_checks: npRuntimeChecks
          });
        }
        continue;
      }
      if (!canBurnId) {
        pushKeep("already_np5_not_in_burn_allowlist");
        continue;
      }
      if (isProtectedNoBurn) {
        pushKeep("protected_id_no_burn");
        continue;
      }
      if (!burnRarityEnabled) {
        pushKeep(burnDisabledReason);
        continue;
      }
    } else {
      if (isProtectedNoBurn) {
        pushKeep("protected_id_no_burn");
        continue;
      }
      if (!burnRarityEnabled) {
        pushKeep(burnDisabledReason);
        continue;
      }
      if (rarity === 0 || policy.servants.require_locked_np5) {
        if (npVal === null) {
          pushKeep("np_unknown_need_detail");
          continue;
        }
        if (npVal < 5) {
          pushKeep(rarity === 0 ? "star0_require_np5" : "np_lt5_not_in_np_upgrade_allowlist");
          continue;
        }
      }
    }
    if (copies <= reserve) {
      pushKeep("reserve_copy(keep=" + reserve + ")");
      continue;
    }
    const excess = copies - reserve;
    const remaining = Math.max(0, servantCap - servBurn);
    const take = Math.min(excess, remaining);
    const deferred = excess - take;
    const prismEach = rarity === 3 ? 3 : 0;
    const burnReason = rarity === 0 ? "白名单 0★ 满宝多余副本（保留" + reserve + "份）" : hasCustomKeep ? "白名单多余副本（保留" + reserve + "份）" : keepLv1Set.has(id) ? "白名单多余副本（保留1个NP5+1个Lv1）" : "白名单多余副本（保留1个NP5图鉴）";
    if (take > 0) {
      servBurn += take;
      totalPrisms += take * prismEach;
      servantItems.push({
        id,
        name,
        class: cls,
        rarity,
        copies,
        np_level: npVal,
        reserve,
        action: "BURN",
        count: take,
        estimated_burn_after_np5: 0,
        estimated_mana_prisms: take * prismEach,
        reason: burnReason,
        require_runtime_checks: servantRuntimeChecks
      });
    }
    if (deferred > 0) {
      servDeferred += deferred;
      servantItems.push({
        id,
        name,
        class: cls,
        rarity,
        copies,
        np_level: npVal,
        reserve,
        action: "DEFERRED_CAP",
        count: deferred,
        estimated_burn_after_np5: 0,
        estimated_mana_prisms: 0,
        reason: "超出单批上限 max_per_run=" + servantCap + "，留待下次",
        require_runtime_checks: servantRuntimeChecks
      });
    }
  }
  const emberAllowRarities = new Set(policy.embers.allow_burn_rarities.filter((r) => r >= 1 && r <= 4));
  const star4ClassAllow = new Set(policy.embers.allow_burn_star4_classes);
  const emberItems = [];
  let embBurn = 0;
  let embDeferred = 0;
  const expRows = audit.held_stock?.exp?.rows;
  if (Array.isArray(expRows) && expRows.length === 8) {
    for (let r = 0;r < 8; r++) {
      const row = expRows[r];
      if (!Array.isArray(row) || row.length !== 5)
        continue;
      const clsName = EMBER_CLASS_NAMES[r];
      for (let c = 0;c < 5; c++) {
        const count = Math.max(0, Math.trunc(row[c] ?? 0));
        if (count === 0)
          continue;
        const rarity = 5 - c;
        if (rarity === 5) {
          emberItems.push({
            location: "held",
            class_name: clsName,
            rarity,
            count_available: count,
            action: "KEEP",
            count: 0,
            estimated_mana_prisms: 0,
            reason: "hard_locked_star5_ember"
          });
          continue;
        }
        if (!emberAllowRarities.has(rarity)) {
          emberItems.push({
            location: "held",
            class_name: clsName,
            rarity,
            count_available: count,
            action: "KEEP",
            count: 0,
            estimated_mana_prisms: 0,
            reason: "not_in_allowlist"
          });
          continue;
        }
        if (rarity === 4 && !star4ClassAllow.has(clsName)) {
          emberItems.push({
            location: "held",
            class_name: clsName,
            rarity,
            count_available: count,
            action: "KEEP",
            count: 0,
            estimated_mana_prisms: 0,
            reason: "star4_class_not_in_allowlist"
          });
          continue;
        }
        const remaining = Math.max(0, emberCap - embBurn);
        const take = Math.min(count, remaining);
        const deferred = count - take;
        const prismEach = rarity >= 3 ? 1 : 0;
        if (take > 0) {
          embBurn += take;
          totalPrisms += take * prismEach;
          emberItems.push({
            location: "held",
            class_name: clsName,
            rarity,
            count_available: count,
            action: "BURN",
            count: take,
            estimated_mana_prisms: take * prismEach,
            reason: "白名单允许星级" + (rarity === 4 ? "与职阶" : "") + "种火"
          });
        }
        if (deferred > 0) {
          embDeferred += deferred;
          emberItems.push({
            location: "held",
            class_name: clsName,
            rarity,
            count_available: count,
            action: "DEFERRED_CAP",
            count: deferred,
            estimated_mana_prisms: 0,
            reason: "超出单批上限 max_per_run=" + emberCap + "，留待下次"
          });
        }
      }
    }
  }
  if ((audit.archive_embers_total ?? 0) > 0) {
    emberItems.push({
      location: "archive",
      class_name: "all",
      rarity: 0,
      count_available: Math.trunc(audit.archive_embers_total ?? 0),
      action: "REVIEW_ARCHIVE",
      count: 0,
      estimated_mana_prisms: 0,
      reason: "保管室种火未按星级拆分，禁卖；需实机按星级筛选核实后再处理"
    });
  }
  const atkFouTotal = audit.held_stock?.atk_fou?.total ?? 0;
  const hpFouTotal = audit.held_stock?.hp_fou?.total ?? 0;
  if (atkFouTotal + hpFouTotal > 0) {
    notes.push("所持芙芙（ATK=" + atkFouTotal + " / HP=" + hpFouTotal + "）全部硬锁禁卖；建议优先喂给未满1000/1000主力腾出所持格");
  }
  const ceBurnAllow = new Set(policy.equips.allow_burn_star3_ids);
  const ceBombAllow = new Set(policy.equips.allow_bomb_star12_ids);
  const ceProtectedIds = new Set([...DEFAULT_PROTECTED_CE_IDS, ...policy.equips.protected_ids]);
  const ceProtectedNames = new Set([...DEFAULT_PROTECTED_CE_NAMES, ...policy.equips.protected_names]);
  const ceNeverTags = [...new Set([...HARD_NEVER_BURN_CE_TAGS, ...policy.equips.never_burn_tags])];
  const ceRuntimeChecks = ["match_id_high_conf", "unlocked", "unequipped", "level_eq_1", "locked_mlb_exists"];
  const equipItems = [];
  let eqBurn = 0;
  let eqBomb = 0;
  let eqReviewMlb = 0;
  let eqDeferred = 0;
  for (const c of audit.held_equips ?? []) {
    const id = typeof c.id === "string" ? c.id : "";
    const name = typeof c.name === "string" ? c.name : "";
    const rarity = typeof c.rarity === "number" ? Math.trunc(c.rarity) : 0;
    const copies = Math.max(0, Math.trunc(c.copies ?? 0));
    const score = typeof c.match_score === "number" ? c.match_score : 0;
    const reserve = policy.equips.reserve_mlb_copies;
    const pushKeep = (reason) => {
      equipItems.push({
        id,
        name,
        rarity,
        copies,
        reserve,
        action: "KEEP",
        count: 0,
        estimated_mana_prisms: 0,
        reason,
        require_runtime_checks: []
      });
    };
    if (!id) {
      pushKeep("missing_id");
      continue;
    }
    if (id.startsWith("equip_exp_")) {
      pushKeep("hard_locked_equip_exp");
      continue;
    }
    if (rarity <= 0 || rarity >= 4) {
      pushKeep("hard_locked_rarity");
      continue;
    }
    if (ceProtectedIds.has(id) || name && ceProtectedNames.has(name)) {
      pushKeep("protected_ce");
      continue;
    }
    const badTag = hasProtectedTag(c.filter_tag, ceNeverTags);
    if (badTag) {
      pushKeep("protected_tag(" + badTag + ")");
      continue;
    }
    if (score < policy.equips.min_match_score) {
      pushKeep("low_confidence(" + score.toFixed(3) + ")");
      continue;
    }
    if (copies <= 0) {
      pushKeep("zero_copies_in_scan");
      continue;
    }
    if (rarity === 1 || rarity === 2) {
      if (!ceBombAllow.has(id)) {
        pushKeep("not_in_allowlist");
        continue;
      }
      if (copies <= reserve) {
        pushKeep("reserve_copy(keep=" + reserve + ")");
        continue;
      }
      const take = copies - reserve;
      eqBomb += take;
      equipItems.push({
        id,
        name,
        rarity,
        copies,
        reserve,
        action: "BOMB",
        count: take,
        estimated_mana_prisms: 0,
        reason: "白名单 1~2★ 礼装：留底后其余建议搓丸子（不卖）",
        require_runtime_checks: ["match_id_high_conf", "unlocked", "unequipped", "level_eq_1"]
      });
      continue;
    }
    if (!ceBurnAllow.has(id)) {
      pushKeep("not_in_allowlist");
      continue;
    }
    if (copies <= reserve) {
      pushKeep("reserve_copy(keep=" + reserve + ")");
      continue;
    }
    if (policy.equips.require_locked_mlb && copies < reserve * 5 + 1) {
      eqReviewMlb++;
      equipItems.push({
        id,
        name,
        rarity,
        copies,
        reserve,
        action: "REVIEW_MLB",
        count: 0,
        estimated_mana_prisms: 0,
        reason: "审计未读满破状态且副本数(" + copies + ")不足以保证留满破；需实机确认已锁满破后再变还",
        require_runtime_checks: ceRuntimeChecks
      });
      continue;
    }
    const excess = policy.equips.require_locked_mlb ? copies - reserve * 5 : copies - reserve;
    const remaining = Math.max(0, equipCap - eqBurn);
    const take = Math.min(excess, remaining);
    const deferred = excess - take;
    if (take > 0) {
      eqBurn += take;
      totalPrisms += take;
      equipItems.push({
        id,
        name,
        rarity,
        copies,
        reserve,
        action: "BURN",
        count: take,
        estimated_mana_prisms: take,
        reason: "白名单多余常驻 3★ 礼装",
        require_runtime_checks: ceRuntimeChecks
      });
    }
    if (deferred > 0) {
      eqDeferred += deferred;
      equipItems.push({
        id,
        name,
        rarity,
        copies,
        reserve,
        action: "DEFERRED_CAP",
        count: deferred,
        estimated_mana_prisms: 0,
        reason: "超出单批上限 max_per_run=" + equipCap + "，留待下次",
        require_runtime_checks: ceRuntimeChecks
      });
    }
  }
  return {
    schema_version: 1,
    kind: "cleanup_plan",
    mode: "dry_run",
    executable: heldOk && stockOk && warnings.length === 0,
    generated_at_epoch: opts?.nowEpoch ?? Math.floor(Date.now() / 1000),
    audit_generated_at_epoch: typeof audit.generated_at_epoch === "number" ? audit.generated_at_epoch : null,
    warnings,
    summary: {
      servants_burn: servBurn,
      servants_feed_np: servFeedNp,
      servants_burn_after_np5_est: servBurnAfterNp5Est,
      servants_deferred_cap: servDeferred,
      servants_keep_entries: servKeepEntries,
      embers_burn: embBurn,
      embers_deferred_cap: embDeferred,
      equips_burn: eqBurn,
      equips_bomb: eqBomb,
      equips_review_mlb: eqReviewMlb,
      equips_deferred_cap: eqDeferred,
      estimated_slots_freed_held_servant_tab: servBurn + servFeedNp + embBurn,
      estimated_slots_freed_held_equip_tab: eqBurn + eqBomb,
      estimated_mana_prisms: totalPrisms
    },
    servants: servantItems,
    embers: emberItems,
    equips: equipItems,
    notes
  };
}

// games/fgo/flows/bag_tidy/flow.ts
function runBagTidy(ctx) {
  const rawOpts = ctx.options;
  const o = rawOpts && typeof rawOpts.opts === "object" && rawOpts.opts !== null ? rawOpts.opts : rawOpts;
  const dryRun = asBool(o.dry_run, true);
  const confirmBurn = asBool(o.confirm_burn, false);
  const maxOverrideRaw = asInt(o.max_per_run, 0);
  const maxPerRunOverride = maxOverrideRaw > 0 ? maxOverrideRaw : undefined;
  if (!dryRun || confirmBurn) {
    ctx.fail("实机灵基变还尚未标定（需在维护结束后实拍确认锁态/编队角标/确认弹窗），当前仅允许 dry_run=true 规划，拒绝盲点");
  }
  let auditRaw = null;
  try {
    auditRaw = ctx.readData(COLLECTION_AUDIT_FILE);
  } catch (e) {
    ctx.fail("读取 " + COLLECTION_AUDIT_FILE + " 失败: " + String(e));
  }
  if (!auditRaw) {
    ctx.fail("未找到 " + COLLECTION_AUDIT_FILE + "，请先运行 flow:bag_scan 生成盘点审计");
  }
  let audit;
  try {
    audit = JSON.parse(auditRaw);
  } catch (e) {
    ctx.fail("解析 " + COLLECTION_AUDIT_FILE + " 失败: " + String(e));
  }
  let policyRaw = null;
  try {
    policyRaw = ctx.readData(CLEANUP_POLICY_FILE);
  } catch (e) {
    ctx.log("warn", "读取 " + CLEANUP_POLICY_FILE + " 失败，改用全空白名单默认策略（不碰任何资产）: " + String(e));
  }
  let parsedPolicy = null;
  let policyWarnings = [];
  if (!policyRaw) {
    ctx.log("info", "未找到 " + CLEANUP_POLICY_FILE + "，使用全空白名单默认策略（不会规划任何归还/变还）；配置方法见 docs/cleanup-policy.md");
    parsedPolicy = createDefaultPolicy();
  } else {
    try {
      parsedPolicy = JSON.parse(policyRaw);
    } catch (e) {
      policyWarnings.push("cleanup_policy.json 解析失败，fail-closed 改用全空白名单（不碰任何资产）: " + String(e));
      parsedPolicy = createDefaultPolicy();
    }
  }
  const normalized = normalizePolicy(parsedPolicy);
  const plan = planCleanup(audit, normalized.policy, { maxPerRunOverride });
  plan.warnings.unshift(...policyWarnings, ...normalized.warnings);
  if (plan.warnings.length > 0)
    plan.executable = false;
  try {
    ctx.writeData(CLEANUP_PLAN_FILE, JSON.stringify(plan, null, 2));
  } catch (e) {
    ctx.fail("写入 " + CLEANUP_PLAN_FILE + " 失败: " + String(e));
  }
  const s = plan.summary;
  ctx.log("info", "整理规划已写入 " + CLEANUP_PLAN_FILE + ": " + "从者[BURN=" + s.servants_burn + " FEED_NP=" + s.servants_feed_np + " 满宝后预估BURN=" + s.servants_burn_after_np5_est + " DEFER=" + s.servants_deferred_cap + " KEEP项=" + s.servants_keep_entries + "] " + "种火[BURN=" + s.embers_burn + " DEFER=" + s.embers_deferred_cap + "] " + "礼装[BURN=" + s.equips_burn + " BOMB=" + s.equips_bomb + " REVIEW_MLB=" + s.equips_review_mlb + " DEFER=" + s.equips_deferred_cap + "] " + "预计腾格(从者页=" + s.estimated_slots_freed_held_servant_tab + " 礼装页=" + s.estimated_slots_freed_held_equip_tab + ") " + "预计绿方块=" + s.estimated_mana_prisms + " warnings=" + plan.warnings.length);
  for (const w of plan.warnings) {
    ctx.log("warn", "[规划告警] " + w);
  }
}
var flow_default = {
  run(ctx) {
    runBagTidy(ctx);
  },
  resume(ctx, _state) {
    runBagTidy(ctx);
  }
};

  var __flow = module.exports && (module.exports.default || module.exports);
  if (!__flow || typeof __flow.run !== "function") throw new Error("flow.ts must export default { run(ctx) }");
  function __wrap(ctx) {
    var wrapped = Object.create(ctx);
    wrapped.fail = function (msg) { throw new Error(String(msg)); };
    wrapped.matchAny = function (names, threshold, roi) {
      for (var i = 0; i < names.length; i++) { var h = ctx.match(names[i], threshold, roi); if (h) return h; }
      return null;
    };
    wrapped.waitFor = function (names, opts) {
      opts = opts || {};
      var timeout = (opts.timeout === undefined || opts.timeout === null) ? 10000 : opts.timeout;
      var interval = opts.interval === undefined ? 200 : opts.interval;
      var deadline = Date.now() + timeout;
      for (;;) {
        ctx.refresh();
        var hit = wrapped.matchAny(names, opts.threshold, opts.roi);
        if (hit) return hit;
        if (ctx.cancelled()) throw new Error("flow cancelled");
        if (Date.now() >= deadline) return null;
        ctx.sleep(interval);
      }
    };
    return wrapped;
  }
  globalThis.run = function (ctx) { return __flow.run(__wrap(ctx)); };
  globalThis.resume = function (ctx, state) {
    if (typeof __flow.resume !== "function") throw new Error("flow has no resume(ctx, state) for checkpoint migration");
    return __flow.resume(__wrap(ctx), state);
  };
  // 原生 Zig 循环反向调用的 hooks：export const hooks 或命名导出函数（如 onTurn）。
  var __hookFns = {};
  function __collectHooks(src, skip) {
    if (!src) return;
    var keys = Object.keys(src);
    for (var i = 0; i < keys.length; i++) {
      var key = keys[i];
      if (skip && skip.indexOf(key) >= 0) continue;
      if (typeof src[key] === "function") __hookFns[key] = src[key];
    }
  }
  __collectHooks(__flow.hooks);
  __collectHooks(__flow, ["run", "resume", "hooks"]);
  if (module.exports && module.exports !== __flow) __collectHooks(module.exports, ["default", "run", "resume", "hooks"]);
  globalThis.__flowHooks = {};
  Object.keys(__hookFns).forEach(function (name) {
    var fn = __hookFns[name];
    globalThis.__flowHooks[name] = function (ctx, state) {
      return fn.call(__flow.hooks || __flow, __wrap(ctx), state);
    };
  });
})();
