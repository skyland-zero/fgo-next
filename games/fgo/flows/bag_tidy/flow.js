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

// games/fgo/flows/_shared/list_scale.ts
var ZOOM_ROI = { x: 2, y: 598, w: 110, h: 122 };
var TH = 0.14;
var SCALES = [
  ["finest", "inventory/icon_scale_small"],
  ["dense", "bond_fill/icon_scale_dense"],
  ["large", "bond_fill/icon_scale_large"]
];
function detectScaleHit(ctx) {
  let best = null;
  let scale = "unknown";
  for (const [s, name] of SCALES) {
    const h = ctx.match(name, TH, ZOOM_ROI);
    if (h && (best === null || h.score < best.score)) {
      best = h;
      scale = s;
    }
  }
  return { scale, hit: best };
}
function ensureFinestList(ctx) {
  let unknown = 0;
  for (let i = 0;i < 6; i++) {
    if (ctx.cancelled())
      return false;
    ctx.refresh();
    const d = detectScaleHit(ctx);
    if (d.scale === "finest")
      return true;
    if (d.scale !== "unknown" && d.hit) {
      unknown = 0;
      ctx.log("debug", "列表缩放按钮命中 " + d.scale + "，切换最大密度");
      ctx.tapHit(d.hit);
      ctx.sleep(900);
      continue;
    }
    unknown++;
    if (unknown >= 2) {
      ctx.log("warn", "列表图标缩放按钮三档模板均未命中，保持当前布局（fail-closed）");
      return false;
    }
    ctx.sleep(500);
  }
  ctx.refresh();
  return detectScaleHit(ctx).scale === "finest";
}

// games/fgo/flows/_shared/screen.ts
var SCREEN_ROI = {
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  backBtn: { x: 0, y: 0, w: 230, h: 100 },
  backMenu: { x: 0, y: 0, w: 260, h: 110 },
  networkError: { x: 703, y: 529, w: 271, h: 68 },
  networkOkCenter: { x: 835, y: 557, w: 1, h: 1 }
};
var SCREEN_TH = {
  menu: 0.05,
  backExclude: 0.03,
  back: 0.04,
  backMenu: 0.03,
  manageRoom: 0.1,
  networkError: 0.05
};
function isMainInterface(ctx) {
  const menu = ctx.match("menu", SCREEN_TH.menu, SCREEN_ROI.mainMenu) !== null || ctx.match("menu_cn", SCREEN_TH.menu, SCREEN_ROI.mainMenu) !== null;
  if (!menu)
    return false;
  if (ctx.match("后退按钮", SCREEN_TH.backExclude, SCREEN_ROI.backBtn) !== null)
    return false;
  if (ctx.match("enhance/back_menu_btn", SCREEN_TH.backExclude, SCREEN_ROI.backMenu) !== null)
    return false;
  return true;
}
function findBack(ctx, opts) {
  const roi = opts?.roi ?? SCREEN_ROI.backBtn;
  const backTh = opts?.backThreshold ?? SCREEN_TH.back;
  const h = ctx.match("后退按钮", backTh, roi);
  if (h)
    return h;
  if (opts?.includeSupportBack) {
    const s = ctx.match("support/back_text", 0.1, roi);
    if (s)
      return s;
  }
  if (opts?.includeManageRoom) {
    const m = ctx.match("popup/manage_room_text", SCREEN_TH.manageRoom, roi);
    if (m)
      return m;
  }
  if (opts?.includeDetailClose) {
    const d = ctx.match("enhance/detail_close", 0.08, roi);
    if (d)
      return d;
  }
  return ctx.match("enhance/back_menu_btn", SCREEN_TH.backMenu, SCREEN_ROI.backMenu);
}
function returnToMain(ctx, opts) {
  const maxSteps = opts?.maxSteps ?? 4;
  const stepSleepMs = opts?.stepSleepMs ?? 1200;
  const checkManageRoom = opts?.includeManageRoom === true;
  const doRefresh = opts?.refresh ?? (() => {
    try {
      ctx.refresh();
      return true;
    } catch (_e) {
      return false;
    }
  });
  const isAtMain = () => {
    if (!isMainInterface(ctx))
      return false;
    if (checkManageRoom && ctx.match("popup/manage_room_text", SCREEN_TH.manageRoom, SCREEN_ROI.backBtn) !== null) {
      return false;
    }
    return true;
  };
  const waitMain = (ms) => {
    const end = Date.now() + ms;
    for (;; ) {
      if (ctx.cancelled())
        return false;
      if (!doRefresh())
        return false;
      if (isAtMain())
        return true;
      if (Date.now() >= end)
        return false;
      ctx.sleep(350);
    }
  };
  if (!doRefresh())
    return false;
  if (isAtMain())
    return true;
  for (let i = 0;i < maxSteps; i++) {
    if (ctx.cancelled())
      return false;
    const back = findBack(ctx, {
      includeSupportBack: opts?.includeSupportBack,
      includeManageRoom: checkManageRoom,
      includeDetailClose: opts?.includeDetailClose,
      backThreshold: SCREEN_TH.backExclude
    });
    if (!back) {
      if (waitMain(3000))
        return true;
      if (ctx.cancelled())
        return false;
      continue;
    }
    ctx.tapHit(back);
    ctx.sleep(stepSleepMs);
    if (waitMain(6000))
      return true;
  }
  return isAtMain();
}

// games/fgo/flows/_shared/scrollbar.ts
var FGO_SCROLLBAR_TOP_TEMPLATE = "scrollbar/thumb_top";
var FGO_SCROLLBAR_BOTTOM_TEMPLATE = "scrollbar/thumb_bottom";
var FGO_SCROLLBAR_THRESHOLD = 0.02;
var FGO_SCROLLBAR_ROI = {
  track: { x: 1235, y: 84, w: 44, h: 520 },
  topTip: { x: 1235, y: 84, w: 44, h: 34 },
  bottomTip: { x: 1235, y: 550, w: 44, h: 54 }
};
function resolve(opts) {
  return {
    trackRoi: opts?.trackRoi ?? FGO_SCROLLBAR_ROI.track,
    topTipRoi: opts?.topTipRoi ?? FGO_SCROLLBAR_ROI.topTip,
    bottomTipRoi: opts?.bottomTipRoi ?? FGO_SCROLLBAR_ROI.bottomTip,
    threshold: opts?.threshold ?? FGO_SCROLLBAR_THRESHOLD,
    maxDrags: opts?.maxDrags ?? 4,
    swipeMs: opts?.swipeMs ?? 500,
    holdMs: opts?.holdMs ?? 120,
    settleMs: opts?.settleMs ?? 500,
    shouldContinue: opts?.shouldContinue
  };
}
function isScrollbarAtTop(ctx, opts) {
  const o = resolve(opts);
  return ctx.match(FGO_SCROLLBAR_TOP_TEMPLATE, o.threshold, o.topTipRoi) !== null;
}
function findScrollbarThumb(ctx, opts, preferBottom = false) {
  const o = resolve(opts);
  const first = preferBottom ? FGO_SCROLLBAR_BOTTOM_TEMPLATE : FGO_SCROLLBAR_TOP_TEMPLATE;
  const second = preferBottom ? FGO_SCROLLBAR_TOP_TEMPLATE : FGO_SCROLLBAR_BOTTOM_TEMPLATE;
  return ctx.match(first, o.threshold, o.trackRoi) || ctx.match(second, o.threshold, o.trackRoi);
}
function scrollToTop(ctx, opts) {
  const o = resolve(opts);
  ctx.refresh();
  if (o.shouldContinue && !o.shouldContinue())
    return "left_page";
  if (isScrollbarAtTop(ctx, o))
    return "reached";
  const targetY = o.topTipRoi.y / 720;
  for (let i = 0;i < o.maxDrags; i++) {
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    const thumb = findScrollbarThumb(ctx, o, false);
    if (!thumb) {
      ctx.log("info", "未识别到 FGO 右侧滚动条滑块，回退内容滑动回顶");
      return "fallback";
    }
    ctx.log("info", "识别到滚动条滑块 " + thumb.name + "=(" + thumb.x + "," + thumb.y + ") score=" + thumb.score.toFixed(4) + "，拖动回顶");
    ctx.swipe(thumb.x / 1280, thumb.y / 720, thumb.x / 1280, targetY, o.swipeMs, o.holdMs);
    ctx.sleep(o.settleMs);
    ctx.refresh();
    if (o.shouldContinue && !o.shouldContinue())
      return "left_page";
    if (isScrollbarAtTop(ctx, o))
      return "reached";
  }
  return isScrollbarAtTop(ctx, o) ? "reached" : "fallback";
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
var LIST_ROI = { x: 70, y: 170, w: 1160, h: 520 };
var R = {
  mainMenu: { x: 1089, y: 599, w: 191, h: 86 },
  npTitle: { x: 960, y: 0, w: 320, h: 120 },
  dialogCancel: { x: 240, y: 520, w: 500, h: 170 },
  dialogConfirm: { x: 650, y: 520, w: 500, h: 170 },
  completeMark: { x: 0, y: 480, w: 560, h: 240 },
  allDoneSlot: { x: 40, y: 250, w: 340, h: 320 },
  menuEnhance: { x: 300, y: 500, w: 400, h: 220 },
  menuShop: { x: 700, y: 500, w: 220, h: 180 },
  menuClose: { x: 1050, y: 400, w: 230, h: 130 },
  noticeClose: { x: 1180, y: 0, w: 100, h: 110 },
  npEntry: { x: 620, y: 120, w: 620, h: 580 },
  burnEntry: { x: 640, y: 250, w: 220, h: 170 },
  close: { x: 0, y: 0, w: 260, h: 110 },
  hintLeft: { x: 100, y: 0, w: 500, h: 80 },
  npPick: { x: 20, y: 430, w: 360, h: 220 },
  npSlot: { x: 370, y: 420, w: 760, h: 200 },
  npDecide: { x: 1000, y: 600, w: 280, h: 120 },
  upgradeBtn: { x: 1000, y: 600, w: 260, h: 100 },
  confirmBtn: { x: 660, y: 545, w: 360, h: 125 },
  tapHint: { x: 340, y: 600, w: 600, h: 120 },
  resultTouch: { x: 430, y: 620, w: 420, h: 80 },
  npMatHeader: { x: 10, y: 100, w: 300, h: 55 },
  npSelected: { x: 420, y: 100, w: 290, h: 55 },
  npConfirmNp: { x: 380, y: 370, w: 360, h: 80 },
  burnTitle: { x: 990, y: 0, w: 290, h: 100 },
  burnClear: { x: 1000, y: 170, w: 260, h: 100 },
  burnDecide: { x: 1000, y: 600, w: 280, h: 120 },
  burnSelected: { x: 680, y: 100, w: 270, h: 55 },
  burnDialogRewards: { x: 320, y: 490, w: 640, h: 32 }
};
var TH2 = {
  mainMenu: 0.14,
  menuIcon: 0.14,
  menuShop: 0.05,
  menuClose: 0.04,
  noticeClose: 0.02,
  npEntry: 0.05,
  burnEntry: 0.03,
  npTitle: 0.02,
  npPick: 0.05,
  npBaseHint: 0.012,
  npMatHint: 0.01,
  npSlot: 0.03,
  npDecide: 0.04,
  upgrade: 0.05,
  confirm: 0.05,
  cancel: 0.03,
  backMenu: 0.03,
  close: 0.14,
  burnTitle: 0.03,
  burnDecide: 0.04,
  burnClear: 0.04,
  burnConfirm: 0.04,
  tapHint: 0.05,
  tapHintCore: 0.1,
  complete: 0.14,
  allDone: 0.08,
  manageRoom: 0.1
};
function refreshOk(ctx) {
  try {
    ctx.refresh();
    return true;
  } catch (_e) {
    return false;
  }
}
function hit(ctx, name, thr, roi) {
  return ctx.match(name, thr, roi);
}
function tapTemplate(ctx, name, thr, roi) {
  const h = hit(ctx, name, thr, roi);
  if (!h)
    return false;
  ctx.tapHit(h);
  return true;
}
function waitFor(ctx, pred, timeoutMs, intervalMs = 350) {
  const end = Date.now() + timeoutMs;
  for (;; ) {
    if (ctx.cancelled())
      return false;
    if (!refreshOk(ctx))
      return false;
    if (pred())
      return true;
    if (Date.now() >= end)
      return false;
    ctx.sleep(intervalMs);
  }
}
function normalizeOcr(s) {
  let out = "";
  for (const ch of s) {
    const cp = ch.codePointAt(0) ?? 0;
    if (cp >= 65296 && cp <= 65305)
      out += String.fromCharCode(cp - 65296 + 48);
    else if (ch === "／" || ch === "⁄")
      out += "/";
    else if (ch === "：" || ch === "∶")
      out += ":";
    else
      out += ch;
  }
  return out;
}
function ocrText(ctx, roi) {
  try {
    return normalizeOcr(ctx.ocr(roi));
  } catch (_e) {
    return "";
  }
}
function parsePair(text) {
  const m = text.match(/(\d+)\s*[\/|丨]\s*(\d+)/);
  if (!m)
    return null;
  const a = parseInt(m[1], 10);
  const b = parseInt(m[2], 10);
  if (!isFinite(a) || !isFinite(b))
    return null;
  return [a, b];
}
function parsePairLoose(text, expectedSecond) {
  const p = parsePair(text);
  if (p)
    return p;
  const idx = Math.max(text.lastIndexOf(":"), text.lastIndexOf("："));
  const tail = idx >= 0 ? text.slice(idx + 1) : text;
  const digits = tail.replace(/[^0-9]/g, "");
  if (!digits)
    return null;
  if (expectedSecond !== undefined) {
    const s = String(expectedSecond);
    if (digits === s + s)
      return [expectedSecond, expectedSecond];
    if (digits.length === s.length * 2 + 1 && digits.startsWith(s) && digits.endsWith(s)) {
      return [expectedSecond, expectedSecond];
    }
  }
  if (digits.length >= 2 && digits.length % 2 === 0) {
    const half = digits.length / 2;
    return [parseInt(digits.slice(0, half), 10), parseInt(digits.slice(half), 10)];
  }
  return null;
}
function parseSelectedNp(text) {
  const pair = parsePair(text);
  if (pair && pair[1] === 4 && pair[0] >= 0 && pair[0] <= 4)
    return pair[0];
  const idx = Math.max(text.lastIndexOf(":"), text.lastIndexOf("："), text.lastIndexOf("选中"));
  const tail = idx >= 0 ? text.slice(idx + 1) : text;
  const digits = tail.replace(/[^0-9]/g, "");
  if (!digits)
    return null;
  if (digits.endsWith("4") && digits.length >= 2) {
    const first = digits[0];
    if (first >= "0" && first <= "4")
      return parseInt(first, 10);
  }
  return null;
}
function parseNpText(text) {
  const clean = text.replace(/\s+/g, "");
  const m = clean.match(/([1-5])\s*[\/|丨]\s*5/);
  if (m)
    return parseInt(m[1], 10);
  const p = parsePair(clean);
  if (p && p[1] === 5 && p[0] >= 1 && p[0] <= 5)
    return p[0];
  const idx = clean.lastIndexOf("等级");
  const tail = idx >= 0 ? clean.slice(idx + 2) : clean;
  const digits = tail.replace(/[^0-9]/g, "");
  if (digits.length >= 2 && digits.length <= 3 && digits.endsWith("5")) {
    const first = digits[0];
    if (first >= "1" && first <= "5")
      return parseInt(first, 10);
  }
  return null;
}
function locateServant(ctx, id, layout, banned, threshold = 0.86, fixedGrid = false) {
  try {
    const raw = ctx.callNative("fgo.servant-locate", JSON.stringify({ servant_id: id, layout, banned, require_margin: false, threshold, margin: 0, fixed_grid: fixedGrid }));
    const obj = typeof raw === "string" ? JSON.parse(raw) : raw;
    if (!obj || obj.found !== true)
      return null;
    return obj;
  } catch (e) {
    ctx.log("warn", "fgo.servant-locate 查询失败: " + String(e));
    return null;
  }
}
function tapLocated(ctx, loc) {
  const x = Math.round(loc.center.x);
  const y = Math.round(loc.center.y);
  ctx.tapRoi({ x: x - 4, y: y - 4, w: 8, h: 8 });
}
function isTerminal(ctx) {
  return isMainInterface(ctx);
}
function isDrawerOpen(ctx) {
  return hit(ctx, "shop/menu_shop_icon", TH2.menuShop, R.menuShop) !== null;
}
function ensureTerminal(ctx) {
  for (let i = 0;i < 12; i++) {
    if (ctx.cancelled())
      return false;
    if (!refreshOk(ctx))
      return false;
    if (isTerminal(ctx))
      return true;
    ctx.log("info", "[终端恢复] iter=" + i + " 非终端，尝试识别可返回/弹窗入口");
    if (tapTemplate(ctx, "enhance/notice_close", TH2.noticeClose, R.noticeClose)) {
      ctx.log("info", "[终端恢复] 关闭游戏公告");
      ctx.sleep(1000);
      continue;
    }
    if (tapTemplate(ctx, "enhance/np_confirm_cancel", TH2.cancel, R.dialogCancel)) {
      ctx.log("info", "[终端恢复] 取消宝具强化确认框");
      ctx.sleep(700);
      continue;
    }
    if (tapTemplate(ctx, "shop/burn_confirm_cancel", TH2.burnConfirm, R.dialogCancel)) {
      ctx.log("info", "[终端恢复] 取消灵基变还确认框");
      ctx.sleep(700);
      continue;
    }
    if (burnFilterModalOpen(ctx) && tapTemplate(ctx, "archive/cancel_btn", 0.02, BURN_FILTER.filterCancel)) {
      ctx.log("info", "[终端恢复] 取消筛选面板");
      ctx.sleep(600);
      continue;
    }
    const centerClose = hit(ctx, "enhance/close_btn", 0.05, { x: 450, y: 560, w: 400, h: 150 });
    if (centerClose) {
      ctx.log("info", "[终端恢复] 关闭居中结果弹窗");
      ctx.tapHit(centerClose);
      ctx.sleep(900);
      continue;
    }
    if (isDrawerOpen(ctx) && tapTemplate(ctx, "shop/menu_close", TH2.menuClose, R.menuClose)) {
      ctx.log("info", "[终端恢复] 关闭主菜单抽屉");
      ctx.sleep(800);
      continue;
    }
    if (tapTemplate(ctx, "enhance/tap_hint", TH2.tapHint, R.tapHint)) {
      ctx.log("info", "[终端恢复] 点击结果页提示");
      ctx.sleep(700);
      continue;
    }
    const back = hit(ctx, "后退按钮", 0.03, { x: 0, y: 0, w: 230, h: 100 });
    if (back) {
      ctx.log("info", "[终端恢复] 点击左上后退按钮");
      ctx.tapHit(back);
      ctx.sleep(1000);
      continue;
    }
    const backMenu = hit(ctx, "enhance/back_menu_btn", 0.03, R.close);
    if (backMenu) {
      ctx.log("info", "[终端恢复] 点击返回强化菜单");
      ctx.tapHit(backMenu);
      ctx.sleep(1000);
      continue;
    }
    if (returnToMain(ctx, { maxSteps: 3, stepSleepMs: 900, refresh: () => refreshOk(ctx) })) {
      return true;
    }
    ctx.sleep(600);
  }
  return isTerminal(ctx);
}
function enterEnhanceMenu(ctx) {
  for (let attempt = 0;attempt < 4; attempt++) {
    if (!ensureTerminal(ctx)) {
      ctx.log("warn", "进入强化菜单前未能回到终端");
      return false;
    }
    ctx.sleep(700);
    if (!refreshOk(ctx))
      return false;
    if (!isDrawerOpen(ctx)) {
      if (!tapTemplate(ctx, "inventory/menu", TH2.mainMenu, R.mainMenu)) {
        ctx.log("warn", "未找到终端菜单按钮");
        ctx.sleep(500);
        continue;
      }
      ctx.sleep(400);
    }
    if (!waitFor(ctx, () => hit(ctx, "enhance/menu_enhance_icon", TH2.menuIcon, R.menuEnhance) !== null, 3000)) {
      ctx.log("warn", "菜单抽屉未出现强化入口");
      if (isDrawerOpen(ctx)) {
        tapTemplate(ctx, "shop/menu_close", TH2.menuClose, R.menuClose);
        ctx.sleep(500);
      }
      continue;
    }
    if (!tapTemplate(ctx, "enhance/menu_enhance_icon", TH2.menuIcon, R.menuEnhance))
      continue;
    if (waitFor(ctx, () => hit(ctx, "enhance/close_btn", TH2.close, R.close) !== null && hit(ctx, "shop/menu_shop_icon", TH2.menuShop, R.menuShop) === null, 5000)) {
      return true;
    }
    ctx.log("warn", "点击强化入口后未进入强化菜单");
  }
  return false;
}
function enterNpScreen(ctx) {
  if (!enterEnhanceMenu(ctx)) {
    ctx.log("warn", "进入强化菜单失败");
    return false;
  }
  if (!isScrollbarAtTop(ctx, ENHANCE_MENU_SCROLL_OPTS)) {
    for (let t = 0;t < 3; t++) {
      if (isScrollbarAtTop(ctx, ENHANCE_MENU_SCROLL_OPTS))
        break;
      const sr = scrollToTop(ctx, ENHANCE_MENU_SCROLL_OPTS);
      if (sr === "reached" || sr === "left_page")
        break;
      ctx.sleep(250);
      if (!refreshOk(ctx))
        return false;
    }
  }
  ctx.sleep(500);
  let found = false;
  for (let i = 0;i < 10; i++) {
    if (!refreshOk(ctx))
      return false;
    let h = hit(ctx, "enhance/np_entry_text", TH2.npEntry, R.npEntry);
    if (!h) {
      ctx.sleep(450);
      if (!refreshOk(ctx))
        return false;
      h = hit(ctx, "enhance/np_entry_text", TH2.npEntry, R.npEntry);
    }
    if (h) {
      ctx.log("info", "找到从者宝具强化入口 iter=" + i + " score=" + h.score.toFixed(3));
      found = true;
      break;
    }
    ctx.swipe(900 / 1280, 600 / 720, 900 / 1280, 150 / 720, 350, 0);
    ctx.sleep(900);
  }
  if (!found) {
    ctx.log("warn", "未找到从者宝具强化入口");
    return false;
  }
  if (!tapTemplate(ctx, "enhance/np_entry_text", TH2.npEntry, R.npEntry))
    return false;
  return waitFor(ctx, () => isNpEmpty(ctx), 6000);
}
function isNpTitle(ctx) {
  return hit(ctx, "enhance/np_title", TH2.npTitle, R.npTitle) !== null;
}
function isNpEmpty(ctx) {
  return isNpTitle(ctx) && hit(ctx, "enhance/np_pick_servant", TH2.npPick, R.npPick) !== null;
}
function isNpBaseSelect(ctx) {
  return isNpTitle(ctx) && hit(ctx, "enhance/np_base_hint", TH2.npBaseHint, R.hintLeft) !== null;
}
function isNpBaseSelected(ctx) {
  return isNpTitle(ctx) && hit(ctx, "enhance/back_menu_btn", TH2.backMenu, R.close) !== null && !isNpBaseSelect(ctx);
}
function isNpMaterialSelect(ctx) {
  return isNpTitle(ctx) && hit(ctx, "enhance/np_material_hint", TH2.npMatHint, R.hintLeft) !== null;
}
function isNpConfirm(ctx) {
  return hit(ctx, "enhance/np_confirm_cancel", TH2.cancel, R.dialogCancel) !== null && hit(ctx, "enhance/confirm_btn", TH2.confirm, R.confirmBtn) !== null;
}
function swipeListDown(ctx) {
  ctx.swipe(600 / 1280, 600 / 720, 600 / 1280, 240 / 720, 850, 300);
}
function swipeListUp(ctx) {
  ctx.swipe(600 / 1280, 220 / 720, 600 / 1280, 620 / 720, 350, 0);
}
var NP_LIST_SCROLL_OPTS = {
  trackRoi: { x: 985, y: 145, w: 55, h: 550 },
  topTipRoi: { x: 985, y: 195, w: 55, h: 35 },
  bottomTipRoi: { x: 985, y: 555, w: 55, h: 95 },
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 400,
  settleMs: 400
};
var ENHANCE_MENU_SCROLL_OPTS = {
  trackRoi: { x: 1235, y: 84, w: 44, h: 540 },
  topTipRoi: { x: 1235, y: 90, w: 44, h: 40 },
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 350,
  settleMs: 350
};
var FILTER_PANEL_SCROLL_OPTS = {
  trackRoi: { x: 1090, y: 80, w: 100, h: 580 },
  topTipRoi: { x: 1090, y: 95, w: 100, h: 40 },
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 280,
  settleMs: 280
};
var BURN_LIST_SCROLL_OPTS = {
  trackRoi: { x: 990, y: 140, w: 60, h: 560 },
  topTipRoi: { x: 990, y: 158, w: 60, h: 40 },
  bottomTipRoi: { x: 990, y: 600, w: 60, h: 100 },
  threshold: 0.02,
  maxDrags: 3,
  swipeMs: 400,
  settleMs: 400
};
function scrollListTop(ctx, opts = NP_LIST_SCROLL_OPTS) {
  if (!refreshOk(ctx))
    return;
  if (isScrollbarAtTop(ctx, opts))
    return;
  if (!findScrollbarThumb(ctx, opts, false)) {
    ctx.sleep(400);
    if (!refreshOk(ctx))
      return;
    if (!findScrollbarThumb(ctx, opts, false))
      return;
  }
  for (let t = 0;t < 3; t++) {
    if (isScrollbarAtTop(ctx, opts))
      break;
    const r = scrollToTop(ctx, opts);
    if (r === "reached" || r === "left_page")
      break;
    ctx.sleep(300);
    if (!refreshOk(ctx))
      return;
  }
  if (!isScrollbarAtTop(ctx, opts)) {
    ctx.log("warn", "列表滚动条回顶未确认，回退少量内容滑动");
    for (let i = 0;i < 6; i++) {
      if (isScrollbarAtTop(ctx, opts))
        break;
      const snap = ctx.snapshot(LIST_ROI);
      swipeListUp(ctx);
      ctx.sleep(400);
      if (!refreshOk(ctx))
        return;
      if (ctx.diffRatio(snap, LIST_ROI) < 0.004)
        break;
    }
  }
  ctx.sleep(450);
  refreshOk(ctx);
}
function readNpLevel(ctx, rect, layout) {
  const rx = Math.round(rect.x);
  const ry = Math.round(rect.y);
  const rois = layout === "np" ? [{ x: rx + 45, y: ry + 95, w: 155, h: 48 }] : [
    { x: rx + 20, y: ry + 76, w: 100, h: 30 },
    { x: rx + 18, y: ry + 74, w: 104, h: 32 },
    { x: rx + 22, y: ry + 78, w: 96, h: 28 }
  ];
  for (let i = 0;i < rois.length; i++) {
    if (i > 0) {
      ctx.sleep(120);
      if (!refreshOk(ctx))
        return null;
    }
    const t = ocrText(ctx, rois[i]);
    const np = parseNpText(t);
    ctx.log("debug", "角标OCR 宝具 layout=" + layout + " try=" + i + " ROI=" + JSON.stringify(rois[i]) + " text=[" + t + "] np=" + String(np));
    if (np !== null)
      return np;
  }
  return null;
}
function parseCardLevelStrict(text, rarity) {
  const cap = rarity === 1 ? 20 : rarity === 2 ? 25 : rarity === 3 ? 30 : 0;
  const pair = parsePair(text);
  if (pair && pair[0] >= 1 && pair[0] <= 90 && pair[1] >= pair[0] && pair[1] <= 120)
    return pair[0];
  const idx = text.indexOf("等级");
  const tail = idx >= 0 ? text.slice(idx + 2) : text;
  const digits = tail.replace(/[^0-9]/g, "");
  if (!digits || cap === 0)
    return null;
  const s = String(cap);
  if (digits.endsWith(s) && digits.length > s.length) {
    const prefix = digits.slice(0, digits.length - s.length);
    const asWhole = parseInt(prefix, 10);
    const wholeOk = prefix.length >= 1 && prefix.length <= 2 && asWhole >= 1 && asWhole <= cap;
    const trimmed = prefix.length >= 2 ? prefix.slice(0, -1) : "";
    const asTrim = trimmed ? parseInt(trimmed, 10) : NaN;
    const trimOk = trimmed.length >= 1 && trimmed.length <= 2 && asTrim >= 1 && asTrim <= cap;
    if (wholeOk && trimOk) {
      if (asWhole !== asTrim)
        return null;
      return asWhole;
    }
    if (wholeOk)
      return asWhole;
    if (trimOk)
      return asTrim;
  }
  return null;
}
function readCardLevel(ctx, layout, rect, rarity) {
  const rx = Math.round(rect.x);
  const ry = Math.round(rect.y);
  const rois = layout === "np" ? [{ x: rx + 35, y: ry + 2, w: 130, h: 38 }] : [
    { x: rx + 18, y: ry + 2, w: 96, h: 30 },
    { x: rx + 12, y: ry + 0, w: 96, h: 28 },
    { x: rx + 12, y: ry + 6, w: 96, h: 32 },
    { x: rx + 16, y: ry + 4, w: 96, h: 28 },
    { x: rx + 14, y: ry + 2, w: 104, h: 28 },
    { x: rx + 22, y: ry + 4, w: 96, h: 32 },
    { x: rx + 12, y: ry + 0, w: 88, h: 28 },
    { x: rx + 12, y: ry + 0, w: 96, h: 32 },
    { x: rx + 12, y: ry + 6, w: 104, h: 32 },
    { x: rx + 20, y: ry + 2, w: 104, h: 28 },
    { x: rx + 14, y: ry + 4, w: 96, h: 32 },
    { x: rx + 16, y: ry + 2, w: 88, h: 30 }
  ];
  let noSlash = null;
  let noSlashConflict = false;
  let lastText = "";
  for (let i = 0;i < rois.length; i++) {
    if (i > 0) {
      ctx.sleep(120);
      if (!refreshOk(ctx))
        return null;
    }
    const t = ocrText(ctx, rois[i]);
    lastText = t;
    const lvl = parseCardLevelStrict(t, rarity);
    ctx.log("debug", "卡片等级OCR layout=" + layout + " try=" + i + " ROI=" + JSON.stringify(rois[i]) + " text=[" + t + "] lv=" + String(lvl));
    if (lvl === null)
      continue;
    if (t.indexOf("/") >= 0 || t.indexOf("／") >= 0)
      return lvl;
    if (noSlash === lvl)
      return lvl;
    if (noSlash === null)
      noSlash = lvl;
    else
      noSlashConflict = true;
  }
  if (noSlash !== null && !noSlashConflict)
    return noSlash;
  ctx.log("warn", "卡片等级OCR无法确认 layout=" + layout + " ROI=" + JSON.stringify(rois[0]) + " rarity=" + rarity + " last=[" + lastText + "]");
  return null;
}
function readNpSelected(ctx) {
  for (let i = 0;i < 4; i++) {
    if (i > 0) {
      ctx.sleep(250);
      if (!refreshOk(ctx))
        return null;
    }
    const t = ocrText(ctx, R.npSelected);
    const n = parseSelectedNp(t);
    if (n !== null) {
      ctx.log("info", "已选中OCR text=[" + t + "] -> " + n + "/4");
      return n;
    }
    ctx.log("debug", "已选中OCR失败 text=[" + t + "]");
  }
  return null;
}
function burnCountCandidates(text) {
  const out = [];
  const pair = parsePair(text);
  if (pair && pair[1] === 999)
    return [pair[0]];
  const idx = Math.max(text.lastIndexOf(":"), text.lastIndexOf("："), text.lastIndexOf("选中"));
  const tail = idx >= 0 ? text.slice(idx + 1) : text;
  const digits = tail.replace(/[^0-9]/g, "");
  if (digits.endsWith("999")) {
    const prefix = digits.slice(0, -3);
    if (prefix.length === 1) {
      out.push(parseInt(prefix, 10));
    } else if (prefix.length > 1) {
      if (prefix[0] === "0") {
        out.push(0);
      } else {
        out.push(parseInt(prefix, 10));
        out.push(parseInt(prefix.slice(0, -1), 10));
      }
    }
  }
  return out.filter((n) => isFinite(n) && n >= 0 && n <= 999);
}
function readBurnCandidates(ctx) {
  for (let i = 0;i < 3; i++) {
    if (i > 0) {
      ctx.sleep(180);
      if (!refreshOk(ctx))
        return null;
    }
    const t = ocrText(ctx, R.burnSelected);
    const c = burnCountCandidates(t);
    if (c.length > 0)
      return c;
  }
  return null;
}
function readBurnSelected(ctx, expected) {
  for (let i = 0;i < 5; i++) {
    if (i > 0) {
      ctx.sleep(220);
      if (!refreshOk(ctx))
        return null;
    }
    const t = ocrText(ctx, R.burnSelected);
    const c = burnCountCandidates(t);
    if (c.length > 0) {
      ctx.log("info", "变还已选中OCR text=[" + t + "] cands=" + c.join(",") + (expected !== undefined ? " expect=" + expected : ""));
      if (expected !== undefined) {
        if (c.includes(expected))
          return expected;
        continue;
      }
      return c[0];
    }
  }
  return null;
}
function waitBurnCountChange(ctx, before, timeoutMs = 2200) {
  const end = Date.now() + timeoutMs;
  for (;; ) {
    if (ctx.cancelled())
      return null;
    const c = readBurnCandidates(ctx);
    if (!c)
      return null;
    if (c.includes(before + 1))
      return before + 1;
    if (c.includes(before - 1))
      return before - 1;
    if (Date.now() >= end) {
      if (c.includes(before))
        return before;
      return c[0];
    }
    ctx.sleep(200);
    if (!refreshOk(ctx))
      return null;
  }
}
function findNpBaseCard(ctx, item) {
  scrollListTop(ctx);
  let still = 0;
  let maxLevelSeen = 0;
  let fallback = null;
  for (let page = 0;page < 40; page++) {
    if (ctx.cancelled())
      return null;
    if (!refreshOk(ctx))
      return null;
    const banned = [];
    const pageCands = [];
    for (let k = 0;k < 16; k++) {
      const loc = locateServant(ctx, item.id, "enhance", banned, 0.86);
      if (!loc)
        break;
      const cx = Math.round(loc.center.x);
      const cy = Math.round(loc.center.y);
      banned.push({ x: cx, y: cy });
      const lvl = readCardLevel(ctx, "enhance", loc.rect, item.rarity);
      const np = readNpLevel(ctx, loc.rect, "enhance");
      pageCands.push({ loc, lvl, np });
      ctx.log("debug", "NP基座候选 id=" + item.id + " center=(" + cx + "," + cy + ") score=" + loc.score.toFixed(3) + " lv=" + String(lvl) + " np=" + String(np) + " expect=" + String(item.np_level));
    }
    for (const c of pageCands) {
      if (c.lvl !== null && c.lvl > maxLevelSeen)
        maxLevelSeen = c.lvl;
    }
    for (const c of pageCands) {
      if (c.np === null || c.np !== item.np_level)
        continue;
      if (c.lvl !== null && c.lvl >= maxLevelSeen)
        return { loc: c.loc, np: c.np };
      if (!fallback || (c.lvl ?? 0) > fallback.level)
        fallback = { loc: c.loc, np: c.np, level: c.lvl ?? 0 };
    }
    const before = ctx.snapshot(LIST_ROI);
    swipeListDown(ctx);
    ctx.sleep(800);
    if (!refreshOk(ctx))
      return null;
    if (ctx.diffRatio(before, LIST_ROI) < 0.004) {
      still++;
      if (still >= 2)
        break;
    } else {
      still = 0;
    }
  }
  if (fallback) {
    ctx.log("warn", "未找到最高等级匹配基底，回退最高等级候选 lv=" + String(fallback.level) + " np=" + String(fallback.np));
    return { loc: fallback.loc, np: fallback.np };
  }
  return null;
}
function waitSelectedChange(ctx, read, before, timeoutMs = 2000) {
  const end = Date.now() + timeoutMs;
  for (;; ) {
    if (ctx.cancelled())
      return null;
    const now = read();
    if (now === null)
      return null;
    if (now !== before)
      return now;
    if (Date.now() >= end)
      return now;
    ctx.sleep(250);
    if (!refreshOk(ctx))
      return null;
  }
}
function selectNpMaterials(ctx, item) {
  const totalText = ocrText(ctx, R.npMatHeader);
  const totalPair = parsePairLoose(totalText, item.copies);
  if (!totalPair) {
    ctx.log("error", "素材页持有卡牌数量 OCR 失败: [" + totalText + "]");
    return false;
  }
  if (totalPair[0] !== item.copies) {
    ctx.log("error", "素材页持有卡牌数量不符: 实际=" + totalPair[0] + " 计划=" + item.copies + " text=[" + totalText + "]");
    return false;
  }
  let selected = readNpSelected(ctx);
  if (selected === null || selected !== 0) {
    ctx.log("error", "素材页初始已选中数异常: " + String(selected));
    return false;
  }
  const candidates = [];
  const banned = [];
  for (let k = 0;k < 16; k++) {
    if (ctx.cancelled())
      return false;
    const loc = locateServant(ctx, item.id, "np_finest", banned, 0.86, true);
    if (!loc)
      break;
    const cx = Math.round(loc.center.x);
    const cy = Math.round(loc.center.y);
    banned.push({ x: cx, y: cy });
    const lvl = readCardLevel(ctx, "np_finest", loc.rect, item.rarity);
    ctx.log("info", "素材候选 id=" + item.id + " center=(" + cx + "," + cy + ") score=" + loc.score.toFixed(3) + " lv=" + String(lvl));
    if (lvl === 1)
      candidates.push(loc);
  }
  ctx.log("info", "素材候选合计: id=" + item.id + " lv1=" + candidates.length + " need=" + item.count + " total=" + totalPair[0]);
  for (const loc of candidates) {
    if (selected >= item.count)
      break;
    if (ctx.cancelled())
      return false;
    const cx = Math.round(loc.center.x);
    const cy = Math.round(loc.center.y);
    const before = selected;
    tapLocated(ctx, loc);
    let now = waitSelectedChange(ctx, () => readNpSelected(ctx), before, 2200);
    if (now === before) {
      ctx.sleep(350);
      if (!refreshOk(ctx))
        return false;
      tapLocated(ctx, loc);
      now = waitSelectedChange(ctx, () => readNpSelected(ctx), before, 2200);
    }
    if (now === null) {
      ctx.log("error", "素材选择后已选中数 OCR 失败");
      return false;
    }
    if (now === before + 1) {
      selected = now;
      ctx.log("info", "素材已选中: id=" + item.id + " " + selected + "/" + item.count + " center=(" + cx + "," + cy + ")");
      continue;
    }
    if (now === before - 1) {
      ctx.tapRoi({ x: cx - 5, y: cy - 5, w: 10, h: 10 });
      ctx.sleep(450);
      refreshOk(ctx);
      const restored = readNpSelected(ctx);
      ctx.log("warn", "素材卡已处于选中态，已恢复: count=" + String(restored));
      if (restored !== before)
        return false;
      continue;
    }
    ctx.log("warn", "素材卡不可选，跳过: id=" + item.id + " center=(" + cx + "," + cy + ") count=" + now);
  }
  return selected === item.count;
}
function verifyNpConfirm(ctx, oldNp, newNp, materialCount) {
  const rois = materialCount >= 4 ? [
    { x: 245, y: 392, w: 175, h: 40 },
    { x: 240, y: 390, w: 185, h: 45 },
    { x: 300, y: 390, w: 190, h: 45 }
  ] : materialCount === 3 ? [
    { x: 300, y: 388, w: 190, h: 45 },
    { x: 310, y: 390, w: 180, h: 42 },
    { x: 285, y: 390, w: 200, h: 45 },
    { x: 430, y: 385, w: 190, h: 45 }
  ] : [
    { x: 430, y: 385, w: 190, h: 45 },
    R.npConfirmNp,
    { x: 410, y: 355, w: 420, h: 115 }
  ];
  for (const roi of rois) {
    const t = ocrText(ctx, roi);
    const digits = t.replace(/[^0-9]/g, "");
    const iOld = digits.indexOf(String(oldNp));
    const iNew = iOld >= 0 ? digits.indexOf(String(newNp), iOld + 1) : -1;
    const ok = iOld >= 0 && iNew > iOld;
    ctx.log("info", "宝具强化确认 OCR roi=" + JSON.stringify(roi) + " text=[" + t + "] old=" + oldNp + " new=" + newNp + " ok=" + String(ok));
    if (ok)
      return true;
  }
  return false;
}
function waitNpUpgradeResult(ctx) {
  for (let i = 0;i < 60; i++) {
    if (ctx.cancelled())
      return false;
    if (!refreshOk(ctx))
      return false;
    if (isNpBaseSelect(ctx) || isNpEmpty(ctx) || isNpBaseSelected(ctx) || isTerminal(ctx))
      return true;
    const core = hit(ctx, "settle/tap_hint_core", TH2.tapHintCore, R.resultTouch);
    if (core) {
      ctx.tapHit(core);
      ctx.sleep(900);
      continue;
    }
    if (tapTemplate(ctx, "enhance/tap_hint", TH2.tapHint, R.tapHint)) {
      ctx.sleep(700);
      continue;
    }
    if (hit(ctx, "enhance/complete_mark", TH2.complete, R.completeMark) || hit(ctx, "enhance/all_done", TH2.allDone, R.allDoneSlot)) {
      ctx.tapRoi(R.resultTouch);
      ctx.sleep(700);
      continue;
    }
    ctx.sleep(500);
  }
  return false;
}
function executeOneNpUpgrade(ctx, item) {
  if (!enterNpScreen(ctx)) {
    ctx.log("error", "进入宝具强化页失败: id=" + item.id);
    return false;
  }
  if (!tapTemplate(ctx, "enhance/np_pick_servant", TH2.npPick, R.npPick)) {
    ctx.log("error", "未能点击选择强化从者入口");
    return false;
  }
  if (!waitFor(ctx, () => isNpBaseSelect(ctx), 6000)) {
    ctx.log("error", "未进入宝具强化从者选择列表");
    return false;
  }
  if (!ensureFinestList(ctx)) {
    ctx.log("error", "宝具强化从者列表未能切到最密档（fail-closed）");
    return false;
  }
  ctx.sleep(500);
  if (!refreshOk(ctx))
    return false;
  const base = findNpBaseCard(ctx, item);
  if (!base) {
    ctx.log("error", "未找到期望 NP 的基座卡: id=" + item.id + " expectNp=" + String(item.np_level));
    return false;
  }
  ctx.log("info", "宝具强化基座命中: " + item.name + " id=" + item.id + " NP=" + base.np + " score=" + base.loc.score.toFixed(3));
  tapLocated(ctx, base.loc);
  if (!waitFor(ctx, () => isNpBaseSelected(ctx), 6000)) {
    ctx.log("error", "选择基座后未进入素材槽页面");
    return false;
  }
  if (!tapTemplate(ctx, "enhance/np_material_slot", TH2.npSlot, R.npSlot)) {
    ctx.log("error", "未找到强化用素材槽");
    return false;
  }
  if (!waitFor(ctx, () => isNpMaterialSelect(ctx), 6000)) {
    ctx.log("error", "未进入宝具强化素材选择列表");
    return false;
  }
  if (!ensureFinestList(ctx)) {
    ctx.log("error", "宝具强化素材列表未能切到最密档（fail-closed）");
    return false;
  }
  ctx.sleep(700);
  if (!refreshOk(ctx))
    return false;
  if (!selectNpMaterials(ctx, item)) {
    ctx.log("error", "素材选择失败: id=" + item.id + " need=" + item.count);
    return false;
  }
  if (!tapTemplate(ctx, "enhance/np_decide", TH2.npDecide, R.npDecide)) {
    ctx.log("error", "未找到素材决定按钮");
    return false;
  }
  if (!waitFor(ctx, () => hit(ctx, "enhance/upgrade_btn", TH2.upgrade, R.upgradeBtn) !== null, 6000)) {
    ctx.log("error", "素材决定后未回到强化确认页");
    return false;
  }
  if (!tapTemplate(ctx, "enhance/upgrade_btn", TH2.upgrade, R.upgradeBtn)) {
    ctx.log("error", "未找到强化按钮");
    return false;
  }
  if (!waitFor(ctx, () => isNpConfirm(ctx), 6000)) {
    ctx.log("error", "未弹出宝具强化二次确认框");
    return false;
  }
  const oldNp = item.np_level ?? 0;
  const newNp = Math.min(5, oldNp + item.count);
  if (!verifyNpConfirm(ctx, oldNp, newNp, item.count)) {
    tapTemplate(ctx, "enhance/np_confirm_cancel", TH2.cancel, R.dialogCancel);
    ctx.sleep(700);
    ctx.log("error", "宝具强化确认框 NP 结果校验失败，已取消");
    return false;
  }
  if (!tapTemplate(ctx, "enhance/confirm_btn", TH2.confirm, R.confirmBtn)) {
    ctx.log("error", "未找到宝具强化确认按钮");
    return false;
  }
  ctx.sleep(1200);
  if (!waitNpUpgradeResult(ctx)) {
    ctx.log("error", "宝具强化结果页未回到已知界面");
    return false;
  }
  return true;
}
function executeNpPhase(ctx, plan, report) {
  const items = plan.servants.filter((x) => x.action === "FEED_NP");
  ctx.log("info", "开始宝具强化阶段: " + items.length + " 名 / 共 " + plan.summary.servants_feed_np + " 份素材");
  for (const item of items) {
    if (ctx.cancelled())
      return false;
    const ok = executeOneNpUpgrade(ctx, item);
    report.actions.push({
      id: item.id,
      name: item.name,
      action: "FEED_NP",
      count: item.count,
      status: ok ? "done" : "failed",
      detail: "NP" + String(item.np_level) + "->" + String(Math.min(5, (item.np_level ?? 0) + item.count)) + " feed=" + item.count
    });
    if (!ok) {
      report.warnings.push("宝具强化失败，已停机保留现场: " + item.id + " " + item.name);
      return false;
    }
    ctx.log("info", "宝具强化完成: " + item.id + " " + item.name + " feed=" + item.count);
    if (!ensureTerminal(ctx)) {
      ctx.log("error", "宝具强化后未能回到终端");
      return false;
    }
  }
  return true;
}
function isBurnTitle(ctx) {
  return hit(ctx, "shop/burn_title", TH2.burnTitle, R.burnTitle) !== null;
}
function isBurnConfirm(ctx) {
  return hit(ctx, "shop/burn_confirm_cancel", TH2.burnConfirm, R.dialogCancel) !== null && hit(ctx, "shop/burn_confirm_exec", TH2.burnConfirm, R.dialogConfirm) !== null;
}
function enterBurnScreen(ctx) {
  for (let attempt = 0;attempt < 4; attempt++) {
    if (!ensureTerminal(ctx)) {
      ctx.log("warn", "进入灵基变还前未能回到终端");
      return false;
    }
    ctx.sleep(700);
    if (!refreshOk(ctx))
      return false;
    if (!isDrawerOpen(ctx)) {
      if (!tapTemplate(ctx, "inventory/menu", TH2.mainMenu, R.mainMenu)) {
        ctx.log("warn", "未找到终端菜单按钮");
        ctx.sleep(500);
        continue;
      }
      ctx.sleep(400);
    }
    if (!waitFor(ctx, () => hit(ctx, "shop/menu_shop_icon", TH2.menuShop, R.menuShop) !== null, 3000)) {
      ctx.log("warn", "菜单抽屉未出现商店入口");
      if (isDrawerOpen(ctx)) {
        tapTemplate(ctx, "shop/menu_close", TH2.menuClose, R.menuClose);
        ctx.sleep(500);
      }
      continue;
    }
    if (!tapTemplate(ctx, "shop/menu_shop_icon", TH2.menuShop, R.menuShop))
      continue;
    if (!waitFor(ctx, () => hit(ctx, "shop/burn_entry", TH2.burnEntry, R.burnEntry) !== null, 1e4)) {
      ctx.log("warn", "商店页未找到灵基变还入口");
      continue;
    }
    if (!tapTemplate(ctx, "shop/burn_entry", TH2.burnEntry, R.burnEntry))
      continue;
    if (waitFor(ctx, () => isBurnTitle(ctx), 1e4)) {
      if (!ensureFinestList(ctx)) {
        ctx.log("warn", "灵基变还列表未能确认最密档");
        return false;
      }
      ctx.sleep(700);
      return refreshOk(ctx);
    }
    ctx.log("warn", "点击灵基变还入口后未进入列表页");
  }
  return false;
}
var BURN_FILTER = {
  starRow: { x: 150, y: 200, w: 1000, h: 100 },
  panelInner: { x: 200, y: 120, w: 880, h: 460 },
  filterBtnSearch: { x: 800, y: 80, w: 300, h: 110 },
  filterReset: { x: 80, y: 585, w: 340, h: 105 },
  filterDecide: { x: 880, y: 580, w: 380, h: 120 },
  filterCancel: { x: 650, y: 580, w: 350, h: 120 },
  kindArea: { x: 200, y: 100, w: 900, h: 500 }
};
var BURN_FILTER_TH = {
  star: 0.02
};
function burnFilterModalOpen(ctx) {
  return hit(ctx, "archive/decide_btn", 0.02, BURN_FILTER.filterDecide) !== null;
}
function openBurnFilterModal(ctx) {
  if (burnFilterModalOpen(ctx))
    return true;
  for (let i = 0;i < 4; i++) {
    if (!refreshOk(ctx))
      return false;
    if (burnFilterModalOpen(ctx))
      return true;
    const btn = hit(ctx, "enhance/filter_btn_active", 0.05, BURN_FILTER.filterBtnSearch) || hit(ctx, "inventory/filter_btn_blue", 0.06, BURN_FILTER.filterBtnSearch) || hit(ctx, "enhance/filter_btn", 0.1, BURN_FILTER.filterBtnSearch);
    if (!btn) {
      ctx.sleep(300);
      continue;
    }
    ctx.tapHit(btn);
    for (let j = 0;j < 8; j++) {
      ctx.sleep(200);
      if (!refreshOk(ctx))
        return false;
      if (burnFilterModalOpen(ctx))
        return true;
    }
  }
  return false;
}
function resetBurnFilterModal(ctx) {
  for (let i = 0;i < 4; i++) {
    if (!refreshOk(ctx))
      return false;
    const h = hit(ctx, "inventory/filter_reset", 0.05, BURN_FILTER.filterReset) || hit(ctx, "giftbox/初始设定按钮", 0.25, BURN_FILTER.filterReset);
    if (!h) {
      ctx.sleep(250);
      continue;
    }
    ctx.tapHit(h);
    ctx.sleep(350);
    return refreshOk(ctx);
  }
  return false;
}
function confirmBurnFilterModal(ctx) {
  if (!refreshOk(ctx))
    return false;
  const h = hit(ctx, "archive/decide_btn", 0.02, BURN_FILTER.filterDecide);
  if (!h)
    return false;
  ctx.tapHit(h);
  for (let i = 0;i < 10; i++) {
    ctx.sleep(200);
    if (!refreshOk(ctx))
      return false;
    if (!burnFilterModalOpen(ctx))
      return true;
  }
  return false;
}
function cancelBurnFilterModal(ctx) {
  if (!refreshOk(ctx))
    return false;
  const h = hit(ctx, "archive/cancel_btn", 0.02, BURN_FILTER.filterCancel);
  if (!h)
    return false;
  ctx.tapHit(h);
  for (let i = 0;i < 8; i++) {
    ctx.sleep(180);
    if (!refreshOk(ctx))
      return false;
    if (!burnFilterModalOpen(ctx))
      return true;
  }
  return false;
}
function hitRectOf(h) {
  return {
    x: Math.max(0, Math.round(h.x - h.w / 2)),
    y: Math.max(0, Math.round(h.y - h.h / 2)),
    w: Math.max(1, Math.round(h.w)),
    h: Math.max(1, Math.round(h.h))
  };
}
function hitIsLight(ctx, h) {
  const c = ctx.avgColor(hitRectOf(h));
  const mn = Math.min(c.r, c.g, c.b);
  return mn >= 120;
}
function scrollBurnFilterTop(ctx) {
  if (!refreshOk(ctx))
    return false;
  if (isScrollbarAtTop(ctx, FILTER_PANEL_SCROLL_OPTS))
    return true;
  for (let t = 0;t < 3; t++) {
    if (isScrollbarAtTop(ctx, FILTER_PANEL_SCROLL_OPTS))
      return true;
    const r = scrollToTop(ctx, FILTER_PANEL_SCROLL_OPTS);
    if (r === "reached" || r === "left_page")
      return true;
    ctx.sleep(250);
    if (!refreshOk(ctx))
      return false;
  }
  ctx.log("warn", "筛选面板滚动条回顶未确认，回退少量内容滑动");
  for (let i = 0;i < 4; i++) {
    if (isScrollbarAtTop(ctx, FILTER_PANEL_SCROLL_OPTS))
      return true;
    const before = ctx.snapshot(BURN_FILTER.panelInner);
    ctx.swipe(700 / 1280, 190 / 720, 700 / 1280, 520 / 720, 380);
    ctx.sleep(350);
    if (!refreshOk(ctx))
      return false;
    if (ctx.diffRatio(before, BURN_FILTER.panelInner) < 0.01)
      return true;
  }
  return true;
}
function applyBurnRarityFilter(ctx) {
  if (!openBurnFilterModal(ctx)) {
    ctx.log("error", "变还筛选面板未打开");
    return false;
  }
  if (!resetBurnFilterModal(ctx)) {
    ctx.log("error", "变还筛选未找到「回到初始设定」按钮");
    cancelBurnFilterModal(ctx);
    return false;
  }
  ctx.sleep(300);
  if (!refreshOk(ctx))
    return false;
  if (!scrollBurnFilterTop(ctx))
    return false;
  ctx.sleep(200);
  if (!refreshOk(ctx))
    return false;
  const allStars = ["archive/star5", "archive/star4", "archive/star3", "archive/star2", "archive/star1"];
  for (const tpl of allStars) {
    const h = hit(ctx, tpl, BURN_FILTER_TH.star, BURN_FILTER.starRow);
    if (!h || hitIsLight(ctx, h)) {
      ctx.log("error", "变还筛选重置后星级按钮状态异常: " + tpl);
      cancelBurnFilterModal(ctx);
      return false;
    }
  }
  for (const tpl of ["archive/star3", "archive/star2", "archive/star1"]) {
    const hNow = hit(ctx, tpl, BURN_FILTER_TH.star, BURN_FILTER.starRow);
    if (!hNow) {
      ctx.log("error", "变还筛选未找到星级按钮: " + tpl);
      cancelBurnFilterModal(ctx);
      return false;
    }
    ctx.tapHit(hNow);
    let unselectedBlueGone = false;
    for (let i = 0;i < 8; i++) {
      ctx.sleep(150);
      if (!refreshOk(ctx))
        return false;
      if (hit(ctx, tpl, BURN_FILTER_TH.star, BURN_FILTER.starRow) === null) {
        unselectedBlueGone = true;
        break;
      }
    }
    if (!unselectedBlueGone) {
      ctx.log("error", "变还筛选点击后仍为未选中态: " + tpl);
      cancelBurnFilterModal(ctx);
      return false;
    }
    let light = false;
    for (let i = 0;i < 6; i++) {
      if (hitIsLight(ctx, hNow)) {
        light = true;
        break;
      }
      ctx.sleep(120);
      if (!refreshOk(ctx))
        return false;
    }
    if (!light) {
      ctx.log("error", "变还筛选星级按钮未确认变亮: " + tpl);
      cancelBurnFilterModal(ctx);
      return false;
    }
  }
  for (const tpl of ["archive/star5", "archive/star4"]) {
    if (hit(ctx, tpl, BURN_FILTER_TH.star, BURN_FILTER.starRow) === null) {
      ctx.log("error", "变还筛选安全拦截: 检测到高星按钮被选中 " + tpl);
      cancelBurnFilterModal(ctx);
      return false;
    }
  }
  let kindFound = false;
  for (let step = 0;step < 14; step++) {
    if (ctx.cancelled())
      return false;
    if (!refreshOk(ctx))
      return false;
    if (hit(ctx, "archive/servant_btn", 0.02, BURN_FILTER.kindArea) !== null) {
      kindFound = true;
      break;
    }
    const before = ctx.snapshot(BURN_FILTER.panelInner);
    ctx.swipe(700 / 1280, 520 / 720, 700 / 1280, 340 / 720, 400, 100);
    ctx.sleep(450);
    if (!refreshOk(ctx))
      return false;
    if (hit(ctx, "archive/servant_btn", 0.02, BURN_FILTER.kindArea) !== null) {
      kindFound = true;
      break;
    }
    if (ctx.diffRatio(before, BURN_FILTER.panelInner) < 0.008)
      break;
  }
  if (!kindFound) {
    ctx.log("error", "变还筛选未找到种类区（从者/经验值/芙芙）");
    cancelBurnFilterModal(ctx);
    return false;
  }
  for (const tpl of ["archive/servant_btn", "archive/exp_btn", "archive/fou_btn"]) {
    const h = hit(ctx, tpl, 0.02, BURN_FILTER.kindArea);
    if (!h || hitIsLight(ctx, h)) {
      ctx.log("error", "变还筛选重置后种类按钮状态异常: " + tpl);
      cancelBurnFilterModal(ctx);
      return false;
    }
  }
  const svt = hit(ctx, "archive/servant_btn", 0.02, BURN_FILTER.kindArea);
  if (!svt) {
    ctx.log("error", "变还筛选未定位到种类「从者」按钮");
    cancelBurnFilterModal(ctx);
    return false;
  }
  ctx.tapHit(svt);
  let svtSelected = false;
  for (let i = 0;i < 8; i++) {
    ctx.sleep(150);
    if (!refreshOk(ctx))
      return false;
    if (hit(ctx, "archive/servant_btn", 0.02, BURN_FILTER.kindArea) === null) {
      svtSelected = true;
      break;
    }
  }
  if (!svtSelected) {
    ctx.log("error", "变还筛选点击种类「从者」后仍为未选中态");
    cancelBurnFilterModal(ctx);
    return false;
  }
  let svtLight = false;
  for (let i = 0;i < 6; i++) {
    if (hitIsLight(ctx, svt)) {
      svtLight = true;
      break;
    }
    ctx.sleep(120);
    if (!refreshOk(ctx))
      return false;
  }
  if (!svtLight) {
    ctx.log("error", "变还筛选种类「从者」未确认变亮");
    cancelBurnFilterModal(ctx);
    return false;
  }
  for (const tpl of ["archive/exp_btn", "archive/fou_btn"]) {
    if (hit(ctx, tpl, 0.02, BURN_FILTER.kindArea) === null) {
      ctx.log("error", "变还筛选安全拦截: 检测到非从者种类被选中 " + tpl);
      cancelBurnFilterModal(ctx);
      return false;
    }
  }
  if (!confirmBurnFilterModal(ctx)) {
    ctx.log("error", "变还筛选决定关闭失败");
    return false;
  }
  ctx.sleep(700);
  if (!refreshOk(ctx))
    return false;
  ctx.log("info", "灵基变还筛选已应用: 稀有度仅 ★1/★2/★3 + 种类仅 从者（已确认 ★4/★5、经验值、芙芙未选中）");
  return true;
}
function enumerateBurnLv1OnPage(ctx, item) {
  const out = [];
  const banned = [];
  for (let k = 0;k < 28; k++) {
    if (ctx.cancelled())
      break;
    const loc = locateServant(ctx, item.id, "burn", banned, 0.86, false);
    if (!loc)
      break;
    const cx = Math.round(loc.center.x);
    const cy = Math.round(loc.center.y);
    banned.push({ x: cx, y: cy });
    const lvl = readCardLevel(ctx, "burn", loc.rect, item.rarity);
    ctx.log("debug", "变还候选 id=" + item.id + " center=(" + cx + "," + cy + ") score=" + loc.score.toFixed(3) + " lv=" + String(lvl));
    if (lvl === 1)
      out.push(loc);
  }
  return out;
}
function selectBurnCardCopies(ctx, item, selectedStart) {
  let remaining = item.count;
  let selected = selectedStart;
  scrollListTop(ctx, BURN_LIST_SCROLL_OPTS);
  let still = 0;
  for (let page = 0;page < 40 && remaining > 0; page++) {
    if (ctx.cancelled())
      return null;
    if (!refreshOk(ctx))
      return null;
    const lv1 = enumerateBurnLv1OnPage(ctx, item);
    for (const loc of lv1) {
      if (remaining <= 0)
        break;
      if (ctx.cancelled())
        return null;
      const cx = Math.round(loc.center.x);
      const cy = Math.round(loc.center.y);
      const before = selected;
      tapLocated(ctx, loc);
      let now = waitBurnCountChange(ctx, before, 2200);
      if (now === before) {
        ctx.sleep(350);
        if (!refreshOk(ctx))
          return null;
        tapLocated(ctx, loc);
        now = waitBurnCountChange(ctx, before, 2200);
      }
      if (now === null) {
        ctx.log("error", "变还选择后已选中数 OCR 失败");
        return null;
      }
      if (now === before + 1) {
        selected = now;
        remaining--;
        ctx.log("info", "变还已选中: id=" + item.id + " " + (item.count - remaining) + "/" + item.count + " center=(" + cx + "," + cy + ")");
        continue;
      }
      if (now === before - 1) {
        ctx.tapRoi({ x: cx - 5, y: cy - 5, w: 10, h: 10 });
        ctx.sleep(400);
        if (!refreshOk(ctx))
          return null;
        const restored = readBurnSelected(ctx, before);
        if (restored === null)
          return null;
        continue;
      }
      ctx.log("warn", "变还卡不可选，跳过: id=" + item.id + " center=(" + cx + "," + cy + ") count=" + now);
    }
    if (remaining <= 0)
      break;
    const snap = ctx.snapshot(LIST_ROI);
    swipeListDown(ctx);
    ctx.sleep(800);
    if (!refreshOk(ctx))
      return null;
    if (ctx.diffRatio(snap, LIST_ROI) < 0.004) {
      still++;
      if (still >= 2)
        break;
    } else {
      still = 0;
    }
  }
  const added = selected - selectedStart;
  if (remaining > 0) {
    ctx.log("warn", "变还可选副本不足，按实际可选数量继续: id=" + item.id + " 计划=" + item.count + " 实际可选=" + added + " 还差=" + remaining);
  }
  return { total: selected, added };
}
function parseOcrInt(s) {
  const d = s.replace(/[^0-9]/g, "");
  if (!d)
    return null;
  const n = parseInt(d, 10);
  return isFinite(n) ? n : null;
}
function verifyBurnDialog(ctx, expectedQp, expectedPrisms) {
  const rois = [
    R.burnDialogRewards,
    { x: 330, y: 492, w: 620, h: 28 },
    { x: 320, y: 488, w: 640, h: 34 },
    { x: 330, y: 495, w: 620, h: 26 }
  ];
  for (let attempt = 0;attempt < 3; attempt++) {
    if (attempt > 0) {
      ctx.sleep(300);
      if (!refreshOk(ctx))
        return false;
    }
    for (const roi of rois) {
      const raw = ocrText(ctx, roi);
      const clean = raw.replace(/\s+/g, " ").trim();
      if (!clean)
        continue;
      const qpM = clean.match(/量子\s*[：:]?\s*([0-9][0-9,，]*)\s*量子/);
      const rareM = clean.match(/稀有魔力棱镜\s*[：:]?\s*([0-9][0-9,，]*)/);
      const rareIdx = clean.indexOf("稀有魔力棱镜");
      const beforeRare = rareIdx >= 0 ? clean.slice(0, rareIdx) : clean;
      const prM = beforeRare.match(/魔力棱镜\s*[：:]?\s*([0-9][0-9,，]*)/);
      const qp = qpM ? parseOcrInt(qpM[1]) : null;
      const pr = prM ? parseOcrInt(prM[1]) : null;
      const rare = rareM ? parseOcrInt(rareM[1]) : null;
      const ok = qp === expectedQp && pr === expectedPrisms && rare === 0;
      ctx.log("info", "灵基变还确认框 OCR[" + JSON.stringify(roi) + "]: [" + clean + "] qp=" + String(qp) + "/" + expectedQp + " prisms=" + String(pr) + "/" + expectedPrisms + " rare=" + String(rare) + " ok=" + String(ok));
      if (ok)
        return true;
    }
  }
  return false;
}
function waitAfterBurnConfirm(ctx) {
  for (let i = 0;i < 60; i++) {
    if (ctx.cancelled())
      return false;
    if (!refreshOk(ctx))
      return false;
    if (isBurnTitle(ctx) && !isBurnConfirm(ctx))
      return true;
    if (isTerminal(ctx))
      return true;
    const core = hit(ctx, "settle/tap_hint_core", TH2.tapHintCore, R.resultTouch);
    if (core) {
      ctx.tapHit(core);
      ctx.sleep(900);
      continue;
    }
    if (tapTemplate(ctx, "enhance/tap_hint", TH2.tapHint, R.tapHint)) {
      ctx.sleep(700);
      continue;
    }
    if (hit(ctx, "enhance/complete_mark", TH2.complete, R.completeMark) || hit(ctx, "enhance/all_done", TH2.allDone, R.allDoneSlot)) {
      ctx.tapRoi(R.resultTouch);
      ctx.sleep(700);
      continue;
    }
    const closeBtn = hit(ctx, "enhance/close_btn", 0.05, { x: 450, y: 560, w: 400, h: 150 });
    if (closeBtn) {
      ctx.tapHit(closeBtn);
      ctx.sleep(900);
      continue;
    }
    ctx.sleep(500);
  }
  return false;
}
function executeBurnPhase(ctx, plan, audit, report) {
  const items = plan.servants.filter((x) => x.action === "BURN");
  const total = items.reduce((a, x) => a + x.count, 0);
  ctx.log("info", "开始灵基变还阶段: " + items.length + " 名 / 共 " + total + " 份多余副本");
  if (total <= 0)
    return true;
  if (total > 500) {
    ctx.log("error", "变还总数超过单批硬上限: " + total);
    return false;
  }
  const auditLevel = new Map;
  for (const s of audit.held_servants ?? []) {
    if (typeof s.id === "string")
      auditLevel.set(s.id, typeof s.level === "number" ? Math.trunc(s.level) : -1);
  }
  for (const item of items) {
    const lv = auditLevel.get(item.id) ?? -1;
    if (lv <= 1) {
      ctx.log("error", "拒绝变还基底等级<=1的从者（无法区分Lv1基底与多余副本）: " + item.id + " lv=" + lv);
      return false;
    }
  }
  if (!enterBurnScreen(ctx)) {
    ctx.log("error", "进入灵基变还页面失败");
    return false;
  }
  if (!applyBurnRarityFilter(ctx)) {
    ctx.log("error", "灵基变还稀有度筛选未确认，拒绝选卡（fail-closed）");
    return false;
  }
  let selected = readBurnSelected(ctx, 0);
  if (selected === null) {
    ctx.log("error", "灵基变还已选中数 OCR 失败（期望 0）");
    return false;
  }
  if (selected !== 0) {
    if (!tapTemplate(ctx, "shop/burn_clear_all", TH2.burnClear, R.burnClear)) {
      ctx.log("error", "灵基变还初始已选中数非 0 且无法清除: " + selected);
      return false;
    }
    ctx.sleep(600);
    if (!refreshOk(ctx))
      return false;
    selected = readBurnSelected(ctx, 0);
    if (selected !== 0) {
      ctx.log("error", "清除全部选择后已选中数仍非 0: " + String(selected));
      return false;
    }
  }
  let actualTotal = 0;
  let actualPrisms = 0;
  let actualQp = 0;
  for (const item of items) {
    if (ctx.cancelled())
      return false;
    const picked = selectBurnCardCopies(ctx, item, selected);
    if (picked === null) {
      report.actions.push({
        id: item.id,
        name: item.name,
        action: "BURN",
        count: 0,
        status: "failed",
        detail: "selected=0/" + item.count
      });
      report.warnings.push("灵基变还选卡失败，已停机保留现场: " + item.id + " " + item.name);
      return false;
    }
    selected = picked.total;
    const added = picked.added;
    actualTotal += added;
    actualPrisms += added * (item.rarity === 3 ? 3 : 0);
    actualQp += added * (item.rarity >= 3 ? 1000 : 500);
    report.actions.push({
      id: item.id,
      name: item.name,
      action: "BURN",
      count: added,
      status: added > 0 ? "done" : "skipped",
      detail: "selected=" + added + "/" + item.count
    });
    if (added < item.count) {
      report.warnings.push("变还可选副本不足，按实际可选数量处理: " + item.id + " " + item.name + " 实际=" + added + "/计划=" + item.count);
    }
    if (added > 0) {
      ctx.log("info", "灵基变还已选中: " + item.id + " " + item.name + " x" + added + "（计划 " + item.count + "）");
    } else {
      ctx.log("warn", "变还无可选 Lv1 副本，跳过: " + item.id + " " + item.name);
    }
  }
  if (actualTotal <= 0) {
    ctx.log("warn", "本批没有实际可选的变还副本，跳过确认执行");
    return true;
  }
  const finalSelected = readBurnSelected(ctx, actualTotal);
  if (finalSelected === null) {
    ctx.log("error", "灵基变还最终已选中数 OCR 无法确认期望值: " + actualTotal);
    return false;
  }
  if (!tapTemplate(ctx, "shop/burn_decide", TH2.burnDecide, R.burnDecide)) {
    ctx.log("error", "未找到灵基变还决定按钮");
    return false;
  }
  let dialogKind = "none";
  let enhancedStreak = 0;
  const confirmDeadline = Date.now() + 9000;
  for (;; ) {
    if (ctx.cancelled())
      return false;
    if (!refreshOk(ctx))
      return false;
    if (isBurnConfirm(ctx)) {
      dialogKind = "normal";
      break;
    }
    const cancelOnly = hit(ctx, "shop/burn_confirm_cancel", TH2.burnConfirm, R.dialogCancel) !== null && hit(ctx, "shop/burn_confirm_exec", TH2.burnConfirm, R.dialogConfirm) === null;
    if (cancelOnly) {
      enhancedStreak++;
      if (enhancedStreak >= 2) {
        dialogKind = "enhanced";
        break;
      }
    } else {
      enhancedStreak = 0;
    }
    if (Date.now() >= confirmDeadline)
      break;
    ctx.sleep(300);
  }
  if (dialogKind === "enhanced") {
    ctx.log("error", "灵基变还弹出「包含已经完成强化的灵基」警告：选中项含已强化副本（可能误选 Lv1 NP5 基底），已取消并停机");
    if (tapTemplate(ctx, "shop/burn_confirm_cancel", TH2.burnConfirm, R.dialogCancel)) {
      ctx.sleep(700);
    }
    return false;
  }
  if (dialogKind !== "normal") {
    ctx.log("error", "未弹出灵基变还二次确认框");
    return false;
  }
  if (!verifyBurnDialog(ctx, actualQp, actualPrisms)) {
    ctx.log("error", "灵基变还确认框数量/收益校验失败，已取消");
    if (tapTemplate(ctx, "shop/burn_confirm_cancel", TH2.burnConfirm, R.dialogCancel)) {
      ctx.sleep(700);
    }
    return false;
  }
  if (!tapTemplate(ctx, "shop/burn_confirm_exec", TH2.burnConfirm, R.dialogConfirm)) {
    ctx.log("error", "未找到灵基变还确认执行按钮");
    return false;
  }
  ctx.sleep(1200);
  if (!waitAfterBurnConfirm(ctx)) {
    ctx.log("error", "灵基变还确认后未回到列表页");
    return false;
  }
  if (isBurnTitle(ctx)) {
    const after = readBurnSelected(ctx, 0);
    if (after === null) {
      ctx.log("warn", "灵基变还完成后已选中数未确认归零");
    }
  }
  if (!ensureTerminal(ctx)) {
    ctx.log("warn", "灵基变还完成后未能自动回到终端");
  }
  return true;
}
function runBagTidy(ctx) {
  const rawOpts = ctx.options;
  const o = rawOpts && typeof rawOpts.opts === "object" && rawOpts.opts !== null ? rawOpts.opts : rawOpts;
  const dryRun = asBool(o.dry_run, true);
  const confirmBurn = asBool(o.confirm_burn, false);
  const phaseRaw = typeof o.phase === "string" ? o.phase.trim().toLowerCase() : "np";
  const phase = phaseRaw === "burn" ? "burn" : phaseRaw === "np" ? "np" : "";
  const maxOverrideRaw = asInt(o.max_per_run, 0);
  const maxPerRunOverride = maxOverrideRaw > 0 ? maxOverrideRaw : undefined;
  if (!dryRun && !confirmBurn) {
    ctx.fail("实机执行必须同时设置 dry_run=false 且 confirm_burn=true（显式确认强化/变还），拒绝盲点");
  }
  if (!dryRun && phase === "") {
    ctx.fail("phase 仅支持 np / burn（两阶段之间必须重跑 flow:bag_scan 复扫确认 NP=5）");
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
  if (dryRun)
    return;
  if (!plan.executable) {
    ctx.fail("整理计划 executable=false（存在告警或审计不完整），拒绝实机执行");
  }
  if (phase === "np" && s.servants_feed_np <= 0) {
    ctx.log("info", "计划无 FEED_NP 项，无需执行宝具强化阶段");
    return;
  }
  if (phase === "burn" && s.servants_burn <= 0) {
    ctx.log("info", "计划无 BURN 项，无需执行灵基变还阶段");
    return;
  }
  const report = {
    schema_version: 1,
    kind: "cleanup_exec_report",
    phase,
    audit_generated_at_epoch: typeof audit.generated_at_epoch === "number" ? audit.generated_at_epoch : null,
    started_at_epoch: Math.floor(Date.now() / 1000),
    finished_at_epoch: 0,
    ok: false,
    actions: [],
    warnings: []
  };
  let ok = false;
  if (phase === "np") {
    ok = executeNpPhase(ctx, plan, report);
  } else {
    ok = executeBurnPhase(ctx, plan, audit, report);
  }
  report.ok = ok;
  report.finished_at_epoch = Math.floor(Date.now() / 1000);
  try {
    ctx.writeData("cleanup_exec_report.json", JSON.stringify(report, null, 2));
  } catch (e) {
    ctx.log("warn", "写入 cleanup_exec_report.json 失败: " + String(e));
  }
  if (!ok) {
    ctx.fail("整理执行未完成（phase=" + phase + "），详见 cleanup_exec_report.json");
  }
  ctx.log("info", "整理执行阶段完成: phase=" + phase + " actions=" + report.actions.length);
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
