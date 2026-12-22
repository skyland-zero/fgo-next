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

// games/fgo/flows/craft_essence/flow.ts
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
function asEnum(v, allowed, def) {
  if (typeof v === "string" && allowed.indexOf(v) >= 0)
    return v;
  return def;
}
function clamp(n, min, max) {
  if (n < min)
    return min;
  if (n > max)
    return max;
  return n;
}

// games/fgo/flows/_shared/craft_essence.ts
var CRAFT_ESSENCE_MODES = ["fast", "qp_efficient"];
var CRAFT_ESSENCE_RULES = {
  bombRarity: 1,
  bombLimitBreak: 4,
  bombMaxLevel: 50,
  bombMaxLevel2Star: 55,
  materialRarities: [1, 2],
  packetRarities: [1],
  packetMaxLevels: [20, 30, 40, 50],
  maxMaterialsPerBatch: 20,
  qpEfficientBombCount: 8,
  perBatchFreedEstimate: 19
};
var LOW_STAR_MAX_LEVELS = [10, 15, 20, 25, 30, 35, 40, 45, 50, 55];
var LOW_STAR_EQUIPS = [
  { id: "9400010", name: "顽强", rarity: 1 },
  { id: "9400020", name: "冥想", rarity: 1 },
  { id: "9400030", name: "技巧", rarity: 1 },
  { id: "9400040", name: "先制", rarity: 1 },
  { id: "9400050", name: "破坏", rarity: 1 },
  { id: "9400060", name: "闪光", rarity: 2 },
  { id: "9400070", name: "良机", rarity: 2 },
  { id: "9400080", name: "丰收", rarity: 2 },
  { id: "9400090", name: "集中", rarity: 2 },
  { id: "9400100", name: "天启", rarity: 2 },
  { id: "9403040", name: "斗争", rarity: 1 },
  { id: "9403050", name: "连锁", rarity: 1 },
  { id: "9403060", name: "断绝", rarity: 1 },
  { id: "9403070", name: "觉醒", rarity: 1 },
  { id: "9403080", name: "饥饿", rarity: 1 },
  { id: "9403090", name: "慈爱", rarity: 2 },
  { id: "9403100", name: "繁荣", rarity: 2 },
  { id: "9403110", name: "欺瞒", rarity: 2 },
  { id: "9403120", name: "同调", rarity: 2 },
  { id: "9403130", name: "暗澹", rarity: 2 }
];
function normalizeEquipName(raw) {
  return String(raw ?? "").normalize("NFKC").replace(/[\s\u3000]+/g, "").replace(/[·・•.,，。:：;；!！?？'"“”‘’()（）\[\]【】「」『』<>《》\-—_/\\|]/g, "").trim();
}
function matchLowStarEquipByName(raw) {
  const norm = normalizeEquipName(raw);
  if (!norm)
    return null;
  const hits = LOW_STAR_EQUIPS.filter((e) => normalizeEquipName(e.name) === norm);
  if (hits.length === 1)
    return hits[0];
  if (hits.length > 1)
    return null;
  const partial = LOW_STAR_EQUIPS.filter((e) => {
    const n = normalizeEquipName(e.name);
    return n.length >= 2 && norm.indexOf(n) >= 0;
  });
  return partial.length === 1 ? partial[0] : null;
}
function normalizeDigitsText(raw) {
  return String(raw ?? "").normalize("NFKC").replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 65296 + 48)).replace(/[，、]/g, ",").trim();
}
function parseNumberText(raw, allowSingleO = false) {
  const s = normalizeDigitsText(raw).replace(/\s+/g, "");
  if (!s)
    return null;
  if (allowSingleO && /^[oO○]$/.test(s))
    return 0;
  const m = s.match(/^-?\d{1,3}(?:,\d{3})+$|^-?\d+$/);
  if (!m) {
    const loose = s.replace(/,/g, "").match(/^\d+$/);
    if (!loose)
      return null;
    return parseInt(loose[0], 10);
  }
  return parseInt(s.replace(/,/g, ""), 10);
}
function isValidLowStarMax(max) {
  return LOW_STAR_MAX_LEVELS.indexOf(max) >= 0;
}
function parseLevelText(raw) {
  const s = normalizeDigitsText(raw).replace(/等级|等級|Lv\.?|LV\.?|级|級/gi, "").replace(/\s+/g, "");
  if (!s)
    return null;
  const slash = s.match(/^(\d{1,3})\/(\d{1,3})$/);
  if (slash) {
    const current = parseInt(slash[1], 10);
    const max = parseInt(slash[2], 10);
    if (current >= 1 && current <= max && isValidLowStarMax(max))
      return { current, max };
    return null;
  }
  if (!/^\d{2,6}$/.test(s))
    return null;
  const cands = [];
  for (const max of LOW_STAR_MAX_LEVELS) {
    const ms = String(max);
    if (s.length <= ms.length || !s.endsWith(ms))
      continue;
    const prefix = s.slice(0, s.length - ms.length);
    if (prefix.length < 1 || prefix.length > 2)
      continue;
    const current = parseInt(prefix, 10);
    if (current >= 1 && current <= max)
      cands.push({ current, max });
  }
  const uniq = new Map;
  for (const c of cands)
    uniq.set(c.current + "/" + c.max, c);
  if (uniq.size !== 1)
    return null;
  return Array.from(uniq.values())[0];
}
function rarityFromMaxLevel(max) {
  if ([10, 20, 30, 40, 50].indexOf(max) >= 0)
    return 1;
  if ([15, 25, 35, 45, 55].indexOf(max) >= 0)
    return 2;
  return null;
}
function maxLevelFor(rarity, limitBreak) {
  const base = rarity === 2 ? 15 : 10;
  const step = clamp(limitBreak, 0, 4);
  return base + step * 10;
}
function limitBreakFromMax(rarity, max) {
  const base = rarity === 2 ? 15 : 10;
  const d = max - base;
  if (d < 0 || d % 10 !== 0)
    return null;
  const lb = d / 10;
  return lb >= 0 && lb <= 4 ? lb : null;
}
function isCompletedBombByMax(rarity, current, max) {
  if (rarity === 1)
    return max === 50 && current === 50;
  if (rarity === 2)
    return max === 55 && current === 55;
  return false;
}
function isIncompleteMlbBomb(card, ballStar = 1, targetLevel) {
  const finalMax = ballStar === 2 ? 55 : 50;
  const target = clamp(targetLevel ?? finalMax, 1, finalMax);
  return card.rarity === ballStar && card.maxLevel === finalMax && card.limitBreak === 4 && card.level >= 1 && card.level < target && card.locked === true && card.marked !== true && card.isExpCard !== true;
}
function parseCraftEssenceOptions(raw) {
  const mode = asEnum(raw.mode, CRAFT_ESSENCE_MODES, "fast");
  const ballStar = clamp(asInt(raw.ball_star, 1), 1, 2);
  const finalMax = ballStar === 2 ? 55 : 50;
  const maxBatches = clamp(asInt(raw.max_batches, asInt(raw.max_rounds, 10)), 1, 9999);
  const maxQp = Math.max(0, asInt(raw.max_qp, 1e5));
  return {
    mode,
    ballStar,
    targetLevel: clamp(asInt(raw.target_level, finalMax), 1, finalMax),
    maxRounds: maxBatches,
    maxBatches,
    maxQp,
    buildBase: asBool(raw.build_base, true),
    eat3: asBool(raw.eat3, false),
    eat4: asBool(raw.eat4, false),
    dryRun: asBool(raw.dry_run, true),
    probeOnly: asBool(raw.probe_only, false),
    maxCompletedBombs: Math.max(0, asInt(raw.max_bombs, mode === "qp_efficient" ? CRAFT_ESSENCE_RULES.qpEfficientBombCount : 1))
  };
}
function isExpPacketMaterial(card) {
  return card.locked === false && card.marked !== true && card.isExpCard !== true && card.rarity === 1 && card.limitBreak >= 1 && card.limitBreak <= 4 && CRAFT_ESSENCE_RULES.packetMaxLevels.indexOf(card.maxLevel) >= 0 && card.level >= 1 && card.level <= card.maxLevel;
}
function materialAllowed(card, base, eat3 = false, eat4 = false, protectedIds = []) {
  const allowed = [1, 2];
  if (eat3)
    allowed.push(3);
  if (eat4)
    allowed.push(4);
  if (allowed.indexOf(card.rarity) < 0)
    return false;
  if (card.locked || card.marked === true || card.isExpCard === true)
    return false;
  if (protectedIds.indexOf(card.id) >= 0)
    return false;
  if (card.level !== 1 || card.maxLevel !== maxLevelFor(card.rarity, 0))
    return false;
  if (card.limitBreak !== 0 || card.upgraded === true)
    return false;
  const finalMax = base.rarity === 2 ? 55 : 50;
  if (base.maxLevel >= finalMax)
    return true;
  if (card.id && base.id && card.id === base.id)
    return true;
  const bn = base.name ? normalizeEquipName(base.name) : "";
  const cn = card.name ? normalizeEquipName(card.name) : "";
  return bn !== "" && bn === cn;
}
var CRAFT_ESSENCE_TMPL = {
  ceUpBar: "craft_essence/ce_up_bar",
  pageTitle: "craft_essence/page_title",
  materialTitle: "craft_essence/material_title",
  listMark: "craft_essence/list_mark",
  detailClose: "craft_essence/detail_close",
  lockOn: "craft_essence/lock_on",
  lockOff: "craft_essence/lock_off",
  cardEmptyA: "craft_essence/card_empty_a",
  cardEmptyB: "craft_essence/card_empty_b",
  cardMarked: "craft_essence/card_marked",
  recommendBtn: "craft_essence/recommend_btn",
  recommendTitle: "craft_essence/recommend_title",
  recommendClose: "craft_essence/recommend_close",
  recommendExecute: "enhance/recommend_execute",
  recommendEmpty: "craft_essence/recommend_empty",
  autoToggleOff: "enhance/auto_toggle_off",
  autoToggleOn: "enhance/auto_toggle_on",
  upgradeBtn: "craft_essence/upgrade_btn",
  clearBtn: "craft_essence/clear_btn",
  decideBtn: "craft_essence/decide_btn",
  decideAlt: "craft_essence/decide_alt",
  confirmCancel: "craft_essence/confirm_cancel",
  warnSliderLocked: "craft_essence/warn_slider_locked",
  warnSliderUnlocked: "craft_essence/warn_slider_unlocked",
  warnDecide: "craft_essence/warn_decide",
  warnCancel: "craft_essence/warn_cancel",
  noMaterial: "craft_essence/no_material",
  slotMark: "enhance/slot_mark",
  clearAll: "enhance/clear_all",
  backMenu: "enhance/back_menu_btn",
  reselect: "enhance/reselect_btn",
  interfaceMark: "enhance/interface_mark",
  closeBtn: "enhance/close_btn",
  filterActive: "enhance/filter_btn_active",
  filterBlue: "inventory/filter_btn_blue",
  filterDecide: "enhance/filter_decide",
  filterReset: "enhance/filter_reset",
  star1Off: "giftbox/1星未选中",
  star2Off: "giftbox/2星未选中",
  star1On: "craft_essence/star1_selected",
  star2On: "craft_essence/star2_selected",
  popupCloseText: "popup/close_text",
  ceFullTitle: "grand/ce_full_title",
  scrollBottom: "craft_essence/scroll_bottom",
  highStarConfirm: "craft_essence/high_star_confirm"
};
var CRAFT_ESSENCE_ROI = {
  ceUpBar: { x: 700, y: 350, w: 500, h: 220 },
  pageTitle: { x: 740, y: 0, w: 540, h: 90 },
  materialTitle: { x: 165, y: 0, w: 470, h: 78 },
  listMark: { x: 0, y: 300, w: 90, h: 115 },
  headerCount: { x: 30, y: 95, w: 380, h: 62 },
  filterBtn: { x: 860, y: 85, w: 210, h: 85 },
  filterBottomBar: { x: 0, y: 580, w: 1280, h: 130 },
  filterReset: { x: 80, y: 590, w: 320, h: 115 },
  filterDecide: { x: 900, y: 590, w: 340, h: 115 },
  starRow: { x: 180, y: 190, w: 1000, h: 120 },
  star1Off: { x: 930, y: 100, w: 200, h: 330 },
  star2Off: { x: 740, y: 100, w: 190, h: 330 },
  star1On: { x: 930, y: 100, w: 200, h: 330 },
  star2On: { x: 740, y: 100, w: 190, h: 330 },
  basePanelPlus: { x: 77, y: 293, w: 240, h: 216 },
  baseBackMenu: { x: 0, y: 0, w: 260, h: 110 },
  reselect: { x: 180, y: 0, w: 160, h: 100 },
  basePreviewCenter: { x: 180, y: 300, w: 1, h: 1 },
  slotMark: { x: 380, y: 180, w: 890, h: 430 },
  recommendBtn: { x: 1020, y: 135, w: 180, h: 50 },
  clearBtn: { x: 1140, y: 135, w: 140, h: 55 },
  upgradeBtn: { x: 1000, y: 610, w: 280, h: 110 },
  levelBanner: { x: 396, y: 444, w: 210, h: 58 },
  levelTight: { x: 460, y: 432, w: 150, h: 52 },
  remainExp: { x: 660, y: 459, w: 170, h: 34 },
  qpCost: { x: 700, y: 628, w: 190, h: 44 },
  recommendTitle: { x: 520, y: 30, w: 250, h: 56 },
  recommendClose: { x: 740, y: 600, w: 170, h: 70 },
  recommendExecute: { x: 900, y: 590, w: 300, h: 110 },
  autoToggle: { x: 720, y: 470, w: 180, h: 120 },
  recommendEmpty: { x: 380, y: 230, w: 520, h: 320 },
  popupCloseCenter: { x: 400, y: 480, w: 480, h: 200 },
  confirmTitle: { x: 520, y: 100, w: 260, h: 70 },
  confirmCancel: { x: 300, y: 550, w: 300, h: 80 },
  confirmDecide: { x: 680, y: 545, w: 320, h: 90 },
  confirmCost: { x: 620, y: 365, w: 200, h: 50 },
  resultTapHint: { x: 440, y: 620, w: 400, h: 90 },
  upgradedWarning: { x: 440, y: 10, w: 420, h: 80 },
  warnSlider: { x: 300, y: 460, w: 700, h: 130 },
  warnDecide: { x: 680, y: 560, w: 330, h: 110 },
  warnCancel: { x: 300, y: 560, w: 320, h: 110 },
  materialCount: { x: 560, y: 100, w: 150, h: 52 },
  clearAll: { x: 1020, y: 150, w: 260, h: 100 },
  materialDecide: { x: 1000, y: 610, w: 280, h: 110 },
  detailLock: { x: 0, y: 120, w: 90, h: 110 },
  detailName: { x: 1030, y: 0, w: 250, h: 115 },
  detailLevel: { x: 700, y: 235, w: 300, h: 75 },
  detailClose: { x: 0, y: 0, w: 120, h: 100 },
  detailMarked: { x: 0, y: 270, w: 100, h: 240 },
  ceFullTitle: { x: 400, y: 120, w: 480, h: 100 },
  ceFullClose: { x: 450, y: 480, w: 380, h: 200 }
};
var CRAFT_ESSENCE_TH = {
  ui: 0.08,
  entry: 0.05,
  pageTitle: 0.02,
  materialTitle: 0.006,
  filterBlue: 0.05,
  filterActive: 0.05,
  filterText: 0.05,
  starOn: 0.08,
  starOff: 0.05,
  listMark: 0.06,
  detailLock: 0.06,
  detailClose: 0.05,
  recommendBtn: 0.05,
  recommendTitle: 0.004,
  recommendClose: 0.06,
  recommendExecute: 0.18,
  recommendEmpty: 0.003,
  autoToggle: 0.05,
  upgradeBtn: 0.15,
  clearBtn: 0.05,
  confirmTitle: 0.05,
  confirmCancel: 0.05,
  upgradedWarning: 0.05,
  warnSlider: 0.03,
  warnDecide: 0.05,
  warnCancel: 0.05,
  decide: 0.14,
  noMaterial: 0.08,
  closeBtn: 0.14,
  backMenu: 0.05,
  reselect: 0.14,
  interfaceMark: 0.08,
  slotMark: 0.08,
  clearAll: 0.08,
  ceFull: 0.06,
  popupClose: 0.15
};
var CRAFT_GRID = {
  xs: [74, 207, 341, 474, 607, 741, 874],
  ys: [190, 332, 474, 616],
  w: 117,
  h: 128,
  headerH: 38
};
function gridCellRect(row, col) {
  const y = CRAFT_GRID.ys[row];
  const h = Math.max(1, Math.min(CRAFT_GRID.h, 720 - y));
  return { x: CRAFT_GRID.xs[col], y, w: CRAFT_GRID.w, h };
}
function gridCellCenter(row, col) {
  const r = gridCellRect(row, col);
  return { x: r.x + Math.floor(r.w / 2), y: r.y + Math.floor(r.h / 2) };
}
function gridCellHeaderRoi(row, col) {
  const r = gridCellRect(row, col);
  return { x: r.x, y: r.y, w: r.w, h: CRAFT_GRID.headerH };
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
function isNetworkError(ctx, opts) {
  const name = opts?.template ?? "networkerror";
  const th = opts?.threshold ?? SCREEN_TH.networkError;
  const roi = opts?.roi ?? SCREEN_ROI.networkError;
  return ctx.match(name, th, roi) !== null;
}
function handleNetworkError(ctx, opts) {
  if (!isNetworkError(ctx, opts))
    return false;
  ctx.tapRoi(opts?.okRoi ?? SCREEN_ROI.networkOkCenter);
  ctx.sleep(opts?.waitMs ?? 2000);
  return true;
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

// games/fgo/flows/_shared/craft_essence_runner.ts
var X = {
  synthTitle: { x: 1100, y: 0, w: 180, h: 110 },
  menuIcon: { x: 300, y: 500, w: 400, h: 220 },
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 },
  backBtn: { x: 0, y: 0, w: 230, h: 100 },
  closeTopLeft: { x: 0, y: 0, w: 260, h: 110 },
  zoom: { x: 2, y: 598, w: 110, h: 122 },
  centerPopup: { x: 240, y: 120, w: 800, h: 480 },
  popupDecide: { x: 620, y: 480, w: 520, h: 210 },
  overflowClose: { x: 480, y: 520, w: 360, h: 140 },
  recommendCloseNav: { x: 300, y: 590, w: 320, h: 90 },
  textRegion: { x: 240, y: 120, w: 850, h: 420 },
  listRegion: { x: 70, y: 170, w: 930, h: 530 },
  listBottomMarker: { x: 985, y: 660, w: 60, h: 55 },
  synthScroll: {
    trackRoi: { x: 1216, y: 80, w: 64, h: 250 },
    topTipRoi: { x: 1230, y: 84, w: 50, h: 44 },
    threshold: 0.02,
    maxDrags: 2,
    swipeMs: 300,
    settleMs: 300
  },
  listScroll: {
    trackRoi: { x: 985, y: 145, w: 55, h: 530 },
    topTipRoi: { x: 985, y: 185, w: 55, h: 75 },
    bottomTipRoi: { x: 985, y: 600, w: 55, h: 75 },
    threshold: 0.02,
    maxDrags: 3,
    swipeMs: 450,
    settleMs: 500
  },
  panelScroll: {
    trackRoi: { x: 1090, y: 80, w: 100, h: 580 },
    topTipRoi: { x: 1090, y: 95, w: 100, h: 40 },
    threshold: 0.02,
    maxDrags: 3,
    swipeMs: 240,
    settleMs: 180
  }
};
var EXTRA_T = {
  confirmTitle: "craft_essence/confirm_title",
  confirmTitleCompact: "craft_essence/confirm_title_compact",
  upgradedWarning: "craft_essence/upgraded_warning",
  tapHint: "craft_essence/tap_hint",
  filterTitle: "craft_essence/filter_title",
  recommendTitleAlt: "craft_essence/recommend_title_alt",
  recommendEmptyAlt: "craft_essence/recommend_empty_alt",
  selectedFrame: "craft_essence/selected_frame",
  scrollBottom: "craft_essence/scroll_bottom"
};
function refreshOk(ctx) {
  try {
    ctx.refresh();
    return true;
  } catch (_e) {
    return false;
  }
}
function check(ctx) {
  if (ctx.cancelled())
    throw new Error("cancelled");
}
function waitFor(ctx, cond, timeoutMs, intervalMs = 120) {
  const deadline = Date.now() + timeoutMs;
  for (;; ) {
    check(ctx);
    if (!refreshOk(ctx))
      return false;
    if (handleNetworkError(ctx))
      continue;
    if (cond())
      return true;
    if (Date.now() >= deadline)
      return false;
    ctx.sleep(intervalMs);
  }
}
function tapTemplate(ctx, name, th, roi) {
  const hit = ctx.match(name, th, roi);
  if (!hit)
    return null;
  ctx.tapHit(hit);
  return hit;
}
function longPressAt(ctx, cx, cy, holdMs = 1500) {
  const nx = cx / 1280;
  const ny = cy / 720;
  ctx.swipe(nx, ny, nx, ny, 32, holdMs);
}
function shortText(raw, maxLen = 80) {
  const s = String(raw ?? "").replace(/\s+/g, " ").trim();
  return s.length > maxLen ? s.slice(0, maxLen) + "…" : s;
}
var PREFLIGHT = [
  [CRAFT_ESSENCE_TMPL.ceUpBar, CRAFT_ESSENCE_ROI.ceUpBar],
  [CRAFT_ESSENCE_TMPL.pageTitle, CRAFT_ESSENCE_ROI.pageTitle],
  [CRAFT_ESSENCE_TMPL.materialTitle, CRAFT_ESSENCE_ROI.materialTitle],
  [CRAFT_ESSENCE_TMPL.listMark, CRAFT_ESSENCE_ROI.listMark],
  [CRAFT_ESSENCE_TMPL.detailClose, CRAFT_ESSENCE_ROI.detailClose],
  [CRAFT_ESSENCE_TMPL.lockOn, CRAFT_ESSENCE_ROI.detailLock],
  [CRAFT_ESSENCE_TMPL.lockOff, CRAFT_ESSENCE_ROI.detailLock],
  [CRAFT_ESSENCE_TMPL.cardEmptyA, gridCellRect(0, 0)],
  [CRAFT_ESSENCE_TMPL.cardEmptyB, gridCellRect(0, 0)],
  [EXTRA_T.selectedFrame, gridCellRect(0, 0)],
  [CRAFT_ESSENCE_TMPL.cardMarked, CRAFT_ESSENCE_ROI.detailMarked],
  [CRAFT_ESSENCE_TMPL.recommendBtn, CRAFT_ESSENCE_ROI.recommendBtn],
  [CRAFT_ESSENCE_TMPL.recommendTitle, CRAFT_ESSENCE_ROI.recommendTitle],
  [CRAFT_ESSENCE_TMPL.recommendClose, CRAFT_ESSENCE_ROI.recommendClose],
  [CRAFT_ESSENCE_TMPL.recommendExecute, CRAFT_ESSENCE_ROI.recommendExecute],
  [CRAFT_ESSENCE_TMPL.autoToggleOff, CRAFT_ESSENCE_ROI.autoToggle],
  [CRAFT_ESSENCE_TMPL.autoToggleOn, CRAFT_ESSENCE_ROI.autoToggle],
  [CRAFT_ESSENCE_TMPL.recommendEmpty, CRAFT_ESSENCE_ROI.recommendEmpty],
  [CRAFT_ESSENCE_TMPL.upgradeBtn, CRAFT_ESSENCE_ROI.upgradeBtn],
  [CRAFT_ESSENCE_TMPL.clearBtn, CRAFT_ESSENCE_ROI.clearBtn],
  [CRAFT_ESSENCE_TMPL.decideBtn, CRAFT_ESSENCE_ROI.materialDecide],
  [CRAFT_ESSENCE_TMPL.decideAlt, CRAFT_ESSENCE_ROI.materialDecide],
  [CRAFT_ESSENCE_TMPL.noMaterial, X.centerPopup],
  [CRAFT_ESSENCE_TMPL.star1Off, CRAFT_ESSENCE_ROI.star1Off],
  [CRAFT_ESSENCE_TMPL.star2Off, CRAFT_ESSENCE_ROI.star2Off],
  [CRAFT_ESSENCE_TMPL.star1On, CRAFT_ESSENCE_ROI.star1On],
  [CRAFT_ESSENCE_TMPL.star2On, CRAFT_ESSENCE_ROI.star2On],
  [CRAFT_ESSENCE_TMPL.filterActive, CRAFT_ESSENCE_ROI.filterBtn],
  [CRAFT_ESSENCE_TMPL.filterBlue, CRAFT_ESSENCE_ROI.filterBtn],
  [CRAFT_ESSENCE_TMPL.filterDecide, CRAFT_ESSENCE_ROI.filterDecide],
  [CRAFT_ESSENCE_TMPL.filterReset, CRAFT_ESSENCE_ROI.filterReset],
  [CRAFT_ESSENCE_TMPL.slotMark, CRAFT_ESSENCE_ROI.slotMark],
  [CRAFT_ESSENCE_TMPL.clearAll, CRAFT_ESSENCE_ROI.clearAll],
  [CRAFT_ESSENCE_TMPL.backMenu, CRAFT_ESSENCE_ROI.baseBackMenu],
  [CRAFT_ESSENCE_TMPL.reselect, CRAFT_ESSENCE_ROI.reselect],
  [CRAFT_ESSENCE_TMPL.interfaceMark, CRAFT_ESSENCE_ROI.basePanelPlus],
  [CRAFT_ESSENCE_TMPL.closeBtn, X.closeTopLeft],
  ["enhance/menu_enhance_icon", X.menuIcon],
  ["enhance/synth_title", X.synthTitle],
  ["enhance/overflow_close", X.overflowClose],
  ["menu", X.mainMenu],
  ["menu_cn", X.mainMenu],
  ["后退按钮", X.backBtn],
  ["networkerror", { x: 703, y: 529, w: 271, h: 68 }],
  ["inventory/icon_scale_small", X.zoom],
  ["scrollbar/thumb_top", X.listScroll.trackRoi],
  [CRAFT_ESSENCE_TMPL.ceFullTitle, CRAFT_ESSENCE_ROI.ceFullTitle],
  [EXTRA_T.confirmTitle, CRAFT_ESSENCE_ROI.confirmTitle],
  [CRAFT_ESSENCE_TMPL.confirmCancel, CRAFT_ESSENCE_ROI.confirmCancel],
  [EXTRA_T.upgradedWarning, CRAFT_ESSENCE_ROI.upgradedWarning],
  [CRAFT_ESSENCE_TMPL.warnSliderLocked, CRAFT_ESSENCE_ROI.warnSlider],
  [CRAFT_ESSENCE_TMPL.warnSliderUnlocked, CRAFT_ESSENCE_ROI.warnSlider],
  [CRAFT_ESSENCE_TMPL.warnDecide, CRAFT_ESSENCE_ROI.warnDecide],
  [CRAFT_ESSENCE_TMPL.warnCancel, CRAFT_ESSENCE_ROI.warnCancel],
  [EXTRA_T.tapHint, CRAFT_ESSENCE_ROI.resultTapHint],
  [EXTRA_T.scrollBottom, X.listBottomMarker]
];
function preflightTemplates(ctx) {
  const missing = [];
  for (const [name, roi] of PREFLIGHT) {
    try {
      ctx.match(name, 1, roi);
    } catch (_e) {
      if (missing.indexOf(name) < 0)
        missing.push(name);
    }
  }
  return missing;
}
function isCraftTitle(ctx) {
  return ctx.match(CRAFT_ESSENCE_TMPL.pageTitle, CRAFT_ESSENCE_TH.pageTitle, CRAFT_ESSENCE_ROI.pageTitle) !== null;
}
function isCraftSelectedPage(ctx) {
  return isCraftTitle(ctx) && ctx.match(CRAFT_ESSENCE_TMPL.recommendBtn, CRAFT_ESSENCE_TH.recommendBtn, CRAFT_ESSENCE_ROI.recommendBtn) !== null;
}
function isEmptyCePage(ctx) {
  return isCraftTitle(ctx) && ctx.match(CRAFT_ESSENCE_TMPL.interfaceMark, CRAFT_ESSENCE_TH.interfaceMark, CRAFT_ESSENCE_ROI.basePanelPlus) !== null;
}
function isBaseOrMaterialList(ctx) {
  return ctx.match(CRAFT_ESSENCE_TMPL.listMark, CRAFT_ESSENCE_TH.listMark, CRAFT_ESSENCE_ROI.listMark) !== null;
}
function isMaterialListPage(ctx) {
  return isBaseOrMaterialList(ctx) && ctx.match(CRAFT_ESSENCE_TMPL.materialTitle, CRAFT_ESSENCE_TH.materialTitle, CRAFT_ESSENCE_ROI.materialTitle) !== null;
}
function isBaseListPage(ctx) {
  return isBaseOrMaterialList(ctx) && ctx.match(CRAFT_ESSENCE_TMPL.materialTitle, CRAFT_ESSENCE_TH.materialTitle, CRAFT_ESSENCE_ROI.materialTitle) === null;
}
function isAnyCraftPage(ctx) {
  return isCraftTitle(ctx) && (isCraftSelectedPage(ctx) || isEmptyCePage(ctx) || isBaseOrMaterialList(ctx));
}
function isSynthPage(ctx) {
  return ctx.match("enhance/synth_title", 0.05, X.synthTitle) !== null;
}
function ensureAtCraftRoot(ctx) {
  if (!refreshOk(ctx))
    throw new Error("刷新画面失败");
  if (isAnyCraftPage(ctx))
    return;
  const deadline = Date.now() + 90000;
  let menuTappedAt = 0;
  for (;; ) {
    check(ctx);
    if (!refreshOk(ctx))
      throw new Error("刷新画面失败");
    if (handleNetworkError(ctx))
      continue;
    if (isAnyCraftPage(ctx))
      return;
    if (filterPanelOpen(ctx)) {
      ctx.log("info", "craft_essence: 检测到残留筛选面板，恢复初始筛选并关闭");
      dismissStrayFilterPanel(ctx);
      continue;
    }
    if (isSynthPage(ctx)) {
      const bar = ctx.match(CRAFT_ESSENCE_TMPL.ceUpBar, CRAFT_ESSENCE_TH.entry, CRAFT_ESSENCE_ROI.ceUpBar);
      if (bar) {
        ctx.tapHit(bar);
        ctx.sleep(1700);
        continue;
      }
      if (tapTemplate(ctx, "enhance/notice_close", 0.05, { x: 1180, y: 0, w: 100, h: 110 })) {
        ctx.sleep(700);
        continue;
      }
      const r = scrollToTop(ctx, X.synthScroll);
      if (r === "fallback") {
        ctx.swipe(900 / 1280, 220 / 720, 900 / 1280, 520 / 720, 450);
        ctx.sleep(500);
      } else {
        ctx.sleep(250);
      }
      continue;
    }
    const ei = ctx.match("enhance/menu_enhance_icon", 0.14, X.menuIcon);
    if (ei) {
      ctx.tapHit(ei);
      ctx.sleep(1600);
      continue;
    }
    if (tapTemplate(ctx, "enhance/overflow_close", 0.05, X.overflowClose)) {
      ctx.sleep(700);
      continue;
    }
    if (tapTemplate(ctx, CRAFT_ESSENCE_TMPL.recommendClose, CRAFT_ESSENCE_TH.recommendClose, CRAFT_ESSENCE_ROI.recommendClose)) {
      ctx.sleep(700);
      continue;
    }
    if (tapTemplate(ctx, "enhance/recommend_close", 0.04, X.recommendCloseNav)) {
      ctx.sleep(700);
      continue;
    }
    if (tapTemplate(ctx, CRAFT_ESSENCE_TMPL.closeBtn, CRAFT_ESSENCE_TH.closeBtn, X.centerPopup)) {
      ctx.sleep(600);
      continue;
    }
    if (tapTemplate(ctx, CRAFT_ESSENCE_TMPL.backMenu, CRAFT_ESSENCE_TH.backMenu, CRAFT_ESSENCE_ROI.baseBackMenu)) {
      ctx.sleep(1000);
      continue;
    }
    if (tapTemplate(ctx, "后退按钮", 0.04, X.backBtn)) {
      ctx.sleep(1000);
      continue;
    }
    if (isMainInterface(ctx) && Date.now() - menuTappedAt > 2500) {
      const m = ctx.match("inventory/menu", 0.03, { x: 1089, y: 599, w: 191, h: 86 }) || ctx.match("menu_cn", 0.05, X.mainMenu) || ctx.match("menu", 0.05, X.mainMenu);
      if (m) {
        menuTappedAt = Date.now();
        ctx.tapHit(m);
        ctx.sleep(800);
        waitFor(ctx, () => ctx.match("enhance/menu_enhance_icon", 0.14, X.menuIcon) !== null, 2200, 180);
        continue;
      }
    }
    if (!isSynthPage(ctx) && !isMainInterface(ctx) && !isAnyCraftPage(ctx) && Date.now() - menuTappedAt > 6000) {
      const back = ctx.match("enhance/back_menu_btn", 0.03, X.backBtn) || ctx.match("enhance/close_btn", 0.05, X.backBtn) || ctx.match("后退按钮", 0.04, X.backBtn);
      if (back) {
        ctx.tapHit(back);
        ctx.sleep(1000);
        continue;
      }
    }
    if (Date.now() >= deadline)
      throw new Error("未能在时限内进入概念礼装强化页");
    ctx.sleep(400);
  }
}
function ensureListIcons(ctx) {
  if (!refreshOk(ctx))
    return false;
  if (ctx.match("inventory/icon_scale_small", 0.06, X.zoom))
    return true;
  if (!ensureFinestList(ctx))
    return false;
  refreshOk(ctx);
  return ctx.match("inventory/icon_scale_small", 0.06, X.zoom) !== null;
}
function scrollCraftListTop(ctx) {
  if (!refreshOk(ctx))
    return false;
  if (isScrollbarAtTop(ctx, X.listScroll))
    return true;
  const anyThumb = ctx.match("scrollbar/thumb_top", 0.02, X.listScroll.trackRoi) !== null || ctx.match("scrollbar/thumb_bottom", 0.02, X.listScroll.trackRoi) !== null;
  if (!anyThumb)
    return true;
  for (let t = 0;t < 3; t++) {
    check(ctx);
    if (isScrollbarAtTop(ctx, X.listScroll))
      return true;
    const r = scrollToTop(ctx, X.listScroll);
    if (r === "reached")
      return true;
    if (r === "left_page")
      return false;
    ctx.sleep(300);
    refreshOk(ctx);
  }
  ctx.log("warn", "craft_essence: 列表滚动条回顶未确认，回退内容滑动");
  for (let i = 0;i < 4; i++) {
    check(ctx);
    if (isScrollbarAtTop(ctx, X.listScroll))
      return true;
    ctx.swipe(600 / 1280, 250 / 720, 600 / 1280, 600 / 720, 350);
    ctx.sleep(400);
    refreshOk(ctx);
  }
  return true;
}
function scrollCraftListDown(ctx) {
  if (ctx.match(EXTRA_T.scrollBottom, 0.1, X.listBottomMarker))
    return false;
  if (!findScrollbarThumb(ctx, X.listScroll))
    return false;
  const before = ctx.snapshot(X.listRegion);
  ctx.swipe(600 / 1280, 570 / 720, 600 / 1280, 230 / 720, 700, 220);
  ctx.sleep(550);
  if (!refreshOk(ctx))
    return false;
  return ctx.diffRatio(before, X.listRegion) >= 0.06;
}
function filterPanelOpen(ctx) {
  return ctx.match(CRAFT_ESSENCE_TMPL.filterDecide, 0.08, CRAFT_ESSENCE_ROI.filterDecide) !== null && ctx.match(CRAFT_ESSENCE_TMPL.filterReset, 0.08, CRAFT_ESSENCE_ROI.filterReset) !== null;
}
function openFilterPanel(ctx) {
  if (!refreshOk(ctx))
    return false;
  if (filterPanelOpen(ctx))
    return true;
  const fb = ctx.match(CRAFT_ESSENCE_TMPL.filterActive, CRAFT_ESSENCE_TH.filterActive, CRAFT_ESSENCE_ROI.filterBtn) || ctx.match(CRAFT_ESSENCE_TMPL.filterBlue, CRAFT_ESSENCE_TH.filterBlue, CRAFT_ESSENCE_ROI.filterBtn) || ctx.match("enhance/filter_btn", CRAFT_ESSENCE_TH.filterText, CRAFT_ESSENCE_ROI.filterBtn);
  if (!fb)
    return false;
  ctx.tapHit(fb);
  ctx.sleep(900);
  return waitFor(ctx, () => filterPanelOpen(ctx), 3500, 180);
}
function resetFilterPanel(ctx) {
  const h = ctx.match(CRAFT_ESSENCE_TMPL.filterReset, 0.08, CRAFT_ESSENCE_ROI.filterReset) || ctx.match("inventory/filter_reset", 0.08, CRAFT_ESSENCE_ROI.filterReset);
  if (!h)
    return false;
  ctx.tapHit(h);
  ctx.sleep(550);
  refreshOk(ctx);
  return true;
}
function scrollFilterPanelTop(ctx) {
  if (!refreshOk(ctx))
    return false;
  if (ctx.match(CRAFT_ESSENCE_TMPL.star1Off, CRAFT_ESSENCE_TH.starOff, CRAFT_ESSENCE_ROI.star1Off) || ctx.match(CRAFT_ESSENCE_TMPL.star2Off, CRAFT_ESSENCE_TH.starOff, CRAFT_ESSENCE_ROI.star2Off))
    return true;
  const r = scrollToTop(ctx, X.panelScroll);
  if (r === "reached")
    return true;
  for (let i = 0;i < 4; i++) {
    check(ctx);
    ctx.swipe(700 / 1280, 180 / 720, 700 / 1280, 500 / 720, 350);
    ctx.sleep(350);
    if (!refreshOk(ctx))
      return false;
    if (ctx.match(CRAFT_ESSENCE_TMPL.star1Off, CRAFT_ESSENCE_TH.starOff, CRAFT_ESSENCE_ROI.star1Off) || ctx.match(CRAFT_ESSENCE_TMPL.star2Off, CRAFT_ESSENCE_TH.starOff, CRAFT_ESSENCE_ROI.star2Off))
      return true;
  }
  return false;
}
function selectFilterStar(ctx, star) {
  const offTpl = star === 2 ? CRAFT_ESSENCE_TMPL.star2Off : CRAFT_ESSENCE_TMPL.star1Off;
  const onTpl = star === 2 ? CRAFT_ESSENCE_TMPL.star2On : CRAFT_ESSENCE_TMPL.star1On;
  const offRoi = star === 2 ? CRAFT_ESSENCE_ROI.star2Off : CRAFT_ESSENCE_ROI.star1Off;
  const onRoi = star === 2 ? CRAFT_ESSENCE_ROI.star2On : CRAFT_ESSENCE_ROI.star1On;
  for (let attempt = 0;attempt < 3; attempt++) {
    check(ctx);
    refreshOk(ctx);
    if (ctx.match(onTpl, CRAFT_ESSENCE_TH.starOn, onRoi) && ctx.match(offTpl, CRAFT_ESSENCE_TH.starOff, offRoi) === null)
      return true;
    const off = ctx.match(offTpl, CRAFT_ESSENCE_TH.starOff, offRoi);
    if (!off) {
      ctx.sleep(250);
      continue;
    }
    ctx.tapHit(off);
    ctx.sleep(550);
    refreshOk(ctx);
    if (ctx.match(onTpl, CRAFT_ESSENCE_TH.starOn, onRoi) && ctx.match(offTpl, CRAFT_ESSENCE_TH.starOff, offRoi) === null)
      return true;
  }
  return false;
}
function confirmFilterPanel(ctx) {
  const h = ctx.match(CRAFT_ESSENCE_TMPL.filterDecide, 0.08, CRAFT_ESSENCE_ROI.filterDecide) || ctx.match("inventory/filter_confirm", 0.08, CRAFT_ESSENCE_ROI.filterDecide);
  if (!h)
    return false;
  ctx.tapHit(h);
  ctx.sleep(700);
  const closed = waitFor(ctx, () => !filterPanelOpen(ctx), 3500, 180);
  ctx.sleep(350);
  refreshOk(ctx);
  return closed;
}
function applyRarityFilter(ctx, star) {
  if (!ensureListIcons(ctx))
    throw new Error("列表图标未能切到最密档");
  if (!openFilterPanel(ctx))
    throw new Error("筛选面板未能打开");
  if (!resetFilterPanel(ctx))
    throw new Error("筛选面板未找到回到初始设定");
  if (!scrollFilterPanelTop(ctx))
    throw new Error("筛选面板回到顶部失败，星级区未就绪");
  if (!selectFilterStar(ctx, star))
    throw new Error("筛选面板未能确认选中 " + star + "★");
  if (!confirmFilterPanel(ctx))
    throw new Error("筛选面板决定失败/未关闭");
  ctx.sleep(500);
  if (!refreshOk(ctx) || !isBaseOrMaterialList(ctx))
    throw new Error("筛选后列表身份未确认");
  ctx.log("info", `craft_essence: 已应用筛选 ${star}★`);
}
function restoreDefaultFilter(ctx) {
  try {
    if (!isBaseOrMaterialList(ctx))
      return;
    if (!openFilterPanel(ctx))
      return;
    if (!resetFilterPanel(ctx))
      return;
    confirmFilterPanel(ctx);
    ctx.log("info", "craft_essence: 已恢复列表初始筛选");
  } catch (e) {
    ctx.log("warn", "craft_essence: 恢复列表筛选失败: " + shortText(String(e)));
  }
}
function dismissStrayFilterPanel(ctx) {
  if (!filterPanelOpen(ctx))
    return true;
  if (!resetFilterPanel(ctx))
    return false;
  const closed = confirmFilterPanel(ctx);
  return closed && !filterPanelOpen(ctx);
}
function detailLockState(ctx) {
  const on = ctx.match(CRAFT_ESSENCE_TMPL.lockOn, CRAFT_ESSENCE_TH.detailLock, CRAFT_ESSENCE_ROI.detailLock);
  const off = ctx.match(CRAFT_ESSENCE_TMPL.lockOff, CRAFT_ESSENCE_TH.detailLock, CRAFT_ESSENCE_ROI.detailLock);
  if (on && off)
    return on.score <= off.score ? { locked: true } : { locked: false };
  if (on)
    return { locked: true };
  if (off)
    return { locked: false };
  return null;
}
function waitDetailOpen(ctx, timeoutMs) {
  return waitFor(ctx, () => detailLockState(ctx) !== null, timeoutMs, 150);
}
function waitDetailClosed(ctx, timeoutMs) {
  return waitFor(ctx, () => detailLockState(ctx) === null, timeoutMs, 150);
}
function readDetailLevel(ctx) {
  const rois = [
    CRAFT_ESSENCE_ROI.detailLevel,
    { x: 700, y: 230, w: 320, h: 90 },
    { x: 690, y: 225, w: 350, h: 100 }
  ];
  for (const roi of rois) {
    for (let t = 0;t < 2; t++) {
      try {
        const txt = ctx.ocr(roi);
        const lv = parseLevelText(txt);
        if (lv)
          return lv;
      } catch (_e) {}
      ctx.sleep(120);
      refreshOk(ctx);
    }
  }
  return null;
}
function readDetail(ctx) {
  let nameRaw = "";
  let lv = null;
  let locked = null;
  for (let attempt = 0;attempt < 4; attempt++) {
    check(ctx);
    if (!refreshOk(ctx))
      throw new Error("详情页刷新失败");
    const st = detailLockState(ctx);
    if (!st) {
      ctx.sleep(150);
      continue;
    }
    locked = st.locked;
    try {
      nameRaw = ctx.ocr(CRAFT_ESSENCE_ROI.detailName);
    } catch (_e) {
      nameRaw = "";
    }
    lv = readDetailLevel(ctx);
    if (nameRaw.trim() !== "" && lv)
      break;
    ctx.sleep(150);
  }
  if (locked === null)
    throw new Error("详情页锁定状态无法确认");
  if (!lv)
    throw new Error("详情页等级 OCR 失败");
  const equip = matchLowStarEquipByName(nameRaw);
  if (!equip && nameRaw.trim() === "")
    throw new Error("详情页名称 OCR 为空");
  const rarity = equip ? equip.rarity : rarityFromMaxLevel(lv.max) ?? 0;
  const lb = limitBreakFromMax(rarity > 0 ? rarity : 1, lv.max) ?? 0;
  const marked = ctx.match(CRAFT_ESSENCE_TMPL.cardMarked, 0.1, CRAFT_ESSENCE_ROI.detailMarked) !== null;
  return {
    name: equip ? equip.name : normalizeEquipName(nameRaw),
    equipId: equip ? equip.id : "",
    rarity,
    current: lv.current,
    maxLevel: lv.max,
    limitBreak: lb,
    locked,
    marked
  };
}
function closeDetail(ctx) {
  for (let i = 0;i < 3; i++) {
    check(ctx);
    if (!refreshOk(ctx))
      throw new Error("详情页刷新失败");
    if (detailLockState(ctx) === null && ctx.match(CRAFT_ESSENCE_TMPL.detailClose, CRAFT_ESSENCE_TH.detailClose, CRAFT_ESSENCE_ROI.detailClose) === null)
      return;
    const hit = ctx.match(CRAFT_ESSENCE_TMPL.detailClose, CRAFT_ESSENCE_TH.detailClose, CRAFT_ESSENCE_ROI.detailClose);
    if (!hit) {
      if (detailLockState(ctx) === null)
        return;
      throw new Error("详情页关闭按钮未命中");
    }
    ctx.tapHit(hit);
    ctx.sleep(650);
    if (waitDetailClosed(ctx, 1500)) {
      ctx.sleep(400);
      return;
    }
  }
  throw new Error("详情页未能关闭");
}
function previewAt(ctx, cx, cy) {
  refreshOk(ctx);
  longPressAt(ctx, cx, cy, 1500);
  if (!waitDetailOpen(ctx, 4500))
    return null;
  ctx.sleep(180);
  if (!refreshOk(ctx))
    throw new Error("详情页刷新失败");
  try {
    return readDetail(ctx);
  } finally {
    closeDetail(ctx);
  }
}
function cellEmpty(ctx, row, col) {
  const r = gridCellRect(row, col);
  if (ctx.match(CRAFT_ESSENCE_TMPL.cardEmptyA, 0.08, r))
    return true;
  if (ctx.match(CRAFT_ESSENCE_TMPL.cardEmptyB, 0.08, r))
    return true;
  return false;
}
function cellSelected(ctx, row, col) {
  return ctx.match(EXTRA_T.selectedFrame, 0.1, gridCellRect(row, col)) !== null;
}
function headerLevelAt(ctx, row, col) {
  for (let t = 0;t < 2; t++) {
    try {
      const raw = ctx.ocr(gridCellHeaderRoi(row, col));
      const lv = parseLevelText(raw);
      if (lv)
        return lv;
    } catch (_e) {}
    ctx.sleep(70);
  }
  return null;
}
function previewCell(ctx, row, col) {
  const c = gridCellCenter(row, col);
  return previewAt(ctx, c.x, c.y);
}
function previewCurrentBase(ctx) {
  refreshOk(ctx);
  longPressAt(ctx, 190, 320, 1500);
  if (!waitDetailOpen(ctx, 5000))
    throw new Error("长按当前底卡未打开详情");
  ctx.sleep(180);
  if (!refreshOk(ctx))
    throw new Error("当前底卡详情刷新失败");
  try {
    return readDetail(ctx);
  } finally {
    closeDetail(ctx);
  }
}
function sameCard(a, b) {
  return a.equipId === b.equipId && a.name === b.name && a.rarity === b.rarity && a.current === b.current && a.maxLevel === b.maxLevel && a.locked === b.locked && a.marked === b.marked;
}
function sameIdentity(a, b) {
  return a.equipId === b.equipId && a.name === b.name && a.rarity === b.rarity;
}
function openBaseList(ctx) {
  refreshOk(ctx);
  if (isMaterialListPage(ctx)) {
    closeMaterialList(ctx);
    refreshOk(ctx);
  }
  if (isBaseListPage(ctx)) {
    scrollCraftListTop(ctx);
    return;
  }
  if (isCraftSelectedPage(ctx)) {
    const r = ctx.match(CRAFT_ESSENCE_TMPL.reselect, CRAFT_ESSENCE_TH.reselect, CRAFT_ESSENCE_ROI.reselect);
    if (!r)
      throw new Error("未命中「重新选择概念礼装」按钮");
    ctx.tapHit(r);
  } else if (isEmptyCePage(ctx)) {
    const plus = ctx.match(CRAFT_ESSENCE_TMPL.interfaceMark, CRAFT_ESSENCE_TH.interfaceMark, CRAFT_ESSENCE_ROI.basePanelPlus);
    if (!plus)
      throw new Error("未命中底卡选择区「+」按钮");
    ctx.tapHit(plus);
  } else {
    throw new Error("当前不在概念礼装强化页，无法打开底卡列表");
  }
  ctx.sleep(1400);
  if (!waitFor(ctx, () => isBaseOrMaterialList(ctx), 5000, 200))
    throw new Error("底卡列表未能打开");
  if (isMaterialListPage(ctx))
    throw new Error("打开底卡列表却处于素材选择页");
  scrollCraftListTop(ctx);
}
function readMaterialCount(ctx) {
  for (let t = 0;t < 4; t++) {
    try {
      const txt = ctx.ocr(CRAFT_ESSENCE_ROI.materialCount);
      const s = normalizeDigitsText(txt).replace(/\s+/g, "");
      const m = s.match(/(\d{1,2})\s*\/\s*20/);
      if (m) {
        const n = parseInt(m[1], 10);
        if (n >= 0 && n <= 20)
          return n;
      }
    } catch (_e) {}
    ctx.sleep(140);
    if (!refreshOk(ctx))
      return null;
  }
  return null;
}
function clearSelectedPageMaterials(ctx) {
  if (!refreshOk(ctx))
    return false;
  for (let attempt = 0;attempt < 4; attempt++) {
    check(ctx);
    if (!refreshOk(ctx))
      return false;
    const cb = ctx.match(CRAFT_ESSENCE_TMPL.clearBtn, CRAFT_ESSENCE_TH.clearBtn, CRAFT_ESSENCE_ROI.clearBtn);
    if (cb) {
      ctx.tapHit(cb);
      ctx.sleep(750);
      refreshOk(ctx);
      if (ctx.match(CRAFT_ESSENCE_TMPL.clearBtn, CRAFT_ESSENCE_TH.clearBtn, CRAFT_ESSENCE_ROI.clearBtn) === null) {
        if (ctx.match(CRAFT_ESSENCE_TMPL.slotMark, CRAFT_ESSENCE_TH.slotMark, CRAFT_ESSENCE_ROI.slotMark))
          return true;
      }
      continue;
    }
    if (ctx.match(CRAFT_ESSENCE_TMPL.slotMark, CRAFT_ESSENCE_TH.slotMark, CRAFT_ESSENCE_ROI.slotMark))
      return true;
    ctx.sleep(200);
  }
  return false;
}
function openMaterialList(ctx) {
  refreshOk(ctx);
  if (isMaterialListPage(ctx))
    return;
  if (!isCraftSelectedPage(ctx))
    throw new Error("当前不在已选底卡的强化页，无法打开素材列表");
  if (!clearSelectedPageMaterials(ctx))
    throw new Error("强化页材料槽非空且清除失败");
  const slot = ctx.match(CRAFT_ESSENCE_TMPL.slotMark, CRAFT_ESSENCE_TH.slotMark, CRAFT_ESSENCE_ROI.slotMark);
  if (!slot)
    throw new Error("未命中强化页空材料槽");
  ctx.tapHit(slot);
  ctx.sleep(1300);
  if (!waitFor(ctx, () => isMaterialListPage(ctx), 5000, 200))
    throw new Error("素材选择页未能打开");
  if (!ensureListIcons(ctx))
    throw new Error("素材列表未能切到最密档");
  scrollCraftListTop(ctx);
}
function clearMaterialListSelection(ctx) {
  const n = readMaterialCount(ctx);
  if (n === null)
    throw new Error("素材已选数量 OCR 失败");
  if (n === 0)
    return;
  const h = ctx.match(CRAFT_ESSENCE_TMPL.clearAll, CRAFT_ESSENCE_TH.clearAll, CRAFT_ESSENCE_ROI.clearAll);
  if (!h)
    throw new Error("素材选择页未命中清除全部选择");
  ctx.tapHit(h);
  ctx.sleep(750);
  if (!waitFor(ctx, () => readMaterialCount(ctx) === 0, 3000, 200)) {
    throw new Error("清除全部选择后已选数量未归零");
  }
}
function closeMaterialList(ctx) {
  refreshOk(ctx);
  if (!isMaterialListPage(ctx))
    return;
  const n = readMaterialCount(ctx);
  if (n !== null && n > 0) {
    try {
      clearMaterialListSelection(ctx);
    } catch (e) {
      ctx.log("warn", "craft_essence: 关闭素材页前清除已选失败: " + shortText(String(e)));
    }
  }
  if (isBaseOrMaterialList(ctx))
    restoreDefaultFilter(ctx);
  const close = ctx.match(CRAFT_ESSENCE_TMPL.closeBtn, CRAFT_ESSENCE_TH.closeBtn, X.closeTopLeft) || ctx.match("后退按钮", 0.04, X.backBtn);
  if (!close)
    throw new Error("素材选择页关闭按钮未命中");
  ctx.tapHit(close);
  ctx.sleep(1000);
  if (!waitFor(ctx, () => isCraftSelectedPage(ctx) || isEmptyCePage(ctx), 5000, 200)) {
    throw new Error("关闭素材选择页后未回到概念礼装强化页");
  }
}
function scanList(ctx, headerFilter, onObs) {
  for (let page = 0;page < 12; page++) {
    check(ctx);
    if (!isBaseOrMaterialList(ctx))
      throw new Error("列表扫描时列表身份丢失");
    for (let row = 0;row < 4; row++) {
      for (let col = 0;col < 7; col++) {
        check(ctx);
        if (!refreshOk(ctx))
          throw new Error("列表扫描刷新失败");
        if (cellEmpty(ctx, row, col))
          continue;
        const lv = headerLevelAt(ctx, row, col);
        if (lv)
          ctx.log("info", `scanList p${page} r${row}c${col} lv=${lv.current}/${lv.max}`);
        if (lv !== null && !headerFilter(lv))
          continue;
        const obs = previewCell(ctx, row, col);
        if (!obs) {
          ctx.log("warn", `craft_essence: 格子 (${row},${col}) 长按未打开详情，跳过`);
          continue;
        }
        if (onObs({ page, row, col, obs }))
          return true;
      }
    }
    if (!scrollCraftListDown(ctx))
      return false;
  }
  throw new Error("列表扫描达到 12 页上限，未能确认已无更多对象");
}
function gotoListPage(ctx, pageIdx) {
  if (!scrollCraftListTop(ctx))
    throw new Error("列表回顶失败");
  for (let i = 0;i < pageIdx; i++) {
    if (!scrollCraftListDown(ctx))
      break;
  }
}
function findOnCurrentPage(ctx, headerFilter, accept) {
  let found = null;
  scanList(ctx, headerFilter, (c) => {
    if (accept(c.obs)) {
      found = c;
      return true;
    }
    return false;
  });
  return found;
}
function selectListCell(ctx, cell) {
  const now = previewCell(ctx, cell.row, cell.col);
  if (!now)
    throw new Error("底卡候选复核长按失败");
  if (!sameCard(now, cell.obs))
    throw new Error("底卡候选在点击前发生变化");
  ctx.sleep(350);
  ctx.tapRoi(gridCellRect(cell.row, cell.col));
  ctx.sleep(1400);
  if (!waitFor(ctx, () => isCraftSelectedPage(ctx), 7000, 200)) {
    throw new Error("点击底卡后未确认进入已选底卡强化页");
  }
  const base = previewCurrentBase(ctx);
  if (!sameCard(base, cell.obs))
    throw new Error("已选底卡详情与候选不一致");
  return base;
}
function selectMaterialCells(ctx, picks, expectedStart) {
  if (picks.length === 0)
    return;
  let expected = expectedStart;
  for (const pick of picks) {
    check(ctx);
    refreshOk(ctx);
    if (!isMaterialListPage(ctx))
      throw new Error("选素材时离开素材选择页");
    if (cellSelected(ctx, pick.row, pick.col)) {
      ctx.log("debug", `craft_essence: 格子 (${pick.row},${pick.col}) 已是选中态，跳过点击`);
      continue;
    }
    const now = previewCell(ctx, pick.row, pick.col);
    if (!now)
      throw new Error("素材候选复核长按失败");
    if (!sameCard(now, pick.obs))
      throw new Error("素材候选在点击前发生变化");
    ctx.sleep(350);
    ctx.tapRoi(gridCellRect(pick.row, pick.col));
    expected++;
    const okCount = waitFor(ctx, () => {
      const n = readMaterialCount(ctx);
      return n === expected;
    }, 2600, 180);
    if (!okCount) {
      const n = readMaterialCount(ctx);
      throw new Error(`已选数量未按预期递增：期望 ${expected}，OCR=${n === null ? "null" : n}`);
    }
  }
}
function matchAnyIn(ctx, specs, roi) {
  for (const [name, th] of specs) {
    const h = ctx.match(name, th, roi);
    if (h)
      return h;
  }
  return null;
}
var DECIDE_SPECS = [
  [CRAFT_ESSENCE_TMPL.decideBtn, CRAFT_ESSENCE_TH.decide],
  [CRAFT_ESSENCE_TMPL.decideAlt, CRAFT_ESSENCE_TH.decide],
  ["enhance/confirm_btn_wide", 0.08],
  ["enhance/confirm_btn", 0.14],
  ["enhance/execute_btn", 0.14]
];
var CONFIRM_DECIDE_SPECS = [
  ["enhance/confirm_btn_wide", 0.05],
  [CRAFT_ESSENCE_TMPL.decideAlt, 0.08],
  ["enhance/confirm_btn", 0.08],
  [CRAFT_ESSENCE_TMPL.decideBtn, CRAFT_ESSENCE_TH.decide],
  ["enhance/execute_btn", CRAFT_ESSENCE_TH.decide]
];
function clickMaterialDecide(ctx, allowUpgradedWarning) {
  const decide = matchAnyIn(ctx, DECIDE_SPECS, CRAFT_ESSENCE_ROI.materialDecide);
  if (!decide)
    throw new Error("素材选择页未命中决定按钮（可能未选中任何素材）");
  ctx.tapHit(decide);
  ctx.sleep(900);
  for (let i = 0;i < 8; i++) {
    check(ctx);
    if (!refreshOk(ctx))
      throw new Error("素材决定后刷新失败");
    if (handleNetworkError(ctx))
      continue;
    if (isCraftSelectedPage(ctx))
      return;
    if (isUpgradedWarningDialog(ctx)) {
      if (!allowUpgradedWarning) {
        cancelUpgradedWarning(ctx);
        throw new Error("出现未授权的已强化素材警告，拒绝确认");
      }
      if (!confirmUpgradedWarningDialog(ctx)) {
        cancelUpgradedWarning(ctx);
        throw new Error("已强化素材灵基确认滑块解锁/决定失败");
      }
      continue;
    }
    if (ctx.match(CRAFT_ESSENCE_TMPL.highStarConfirm, 0.1, X.centerPopup)) {
      cancelUpgradedWarning(ctx);
      throw new Error("出现高星素材警告，拒绝确认");
    }
    if (isMaterialListPage(ctx)) {
      ctx.sleep(300);
      continue;
    }
    ctx.sleep(300);
  }
  throw new Error("点击素材决定后未回到已选底卡强化页");
}
var TYPE_TOGGLES = [
  { label: "通常", roi: { x: 301, y: 188, w: 108, h: 38 } },
  { label: "魔力棱镜兑换", roi: { x: 479, y: 188, w: 108, h: 38 } },
  { label: "纪念活动", roi: { x: 655, y: 188, w: 108, h: 38 } },
  { label: "活动召唤", roi: { x: 830, y: 188, w: 108, h: 38 } },
  { label: "活动报酬", roi: { x: 1006, y: 188, w: 108, h: 38 } },
  { label: "经验值礼装", roi: { x: 301, y: 266, w: 108, h: 38 } },
  { label: "巧克力回礼", roi: { x: 479, y: 266, w: 108, h: 38 } }
];
var RARITY_TOGGLES = [
  { label: "★1", roi: { x: 301, y: 345, w: 108, h: 38 } },
  { label: "★2", roi: { x: 479, y: 345, w: 108, h: 38 } },
  { label: "★3", roi: { x: 655, y: 345, w: 108, h: 38 } },
  { label: "★4", roi: { x: 830, y: 345, w: 108, h: 38 } },
  { label: "★5", roi: { x: 1006, y: 345, w: 108, h: 38 } }
];
var STRENGTH_TOGGLES = [
  { label: "未强化", roi: { x: 301, y: 423, w: 108, h: 38 } },
  { label: "已强化", roi: { x: 479, y: 423, w: 108, h: 38 } }
];
function classifyToggle(ctx, roi) {
  const c = ctx.avgColor(roi);
  const lum = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b;
  if (lum >= 178)
    return "on";
  if (lum <= 150)
    return "off";
  return "unknown";
}
function setToggle(ctx, spec, wantOn, label) {
  for (let attempt = 0;attempt < 3; attempt++) {
    check(ctx);
    if (!refreshOk(ctx))
      return false;
    const st = classifyToggle(ctx, spec.roi);
    if (st === "unknown") {
      ctx.log("warn", `craft_essence: 推荐筛选「${label}/${spec.label}」状态无法确认（亮度灰区），fail-closed`);
      return false;
    }
    if (st === "on" === wantOn)
      return true;
    ctx.tapRoi(spec.roi);
    ctx.sleep(420);
  }
  refreshOk(ctx);
  const st = classifyToggle(ctx, spec.roi);
  return st !== "unknown" && st === "on" === wantOn;
}
function fastProfile(opts) {
  return {
    label: "fast",
    rarities: [true, true, opts.eat3, opts.eat4, false]
  };
}
var PROFILE_TWO = { label: "two", rarities: [false, true, false, false, false] };
var PROFILE_ONE = { label: "one", rarities: [true, false, false, false, false] };
function recommendDialogOpen(ctx) {
  return ctx.match(CRAFT_ESSENCE_TMPL.recommendTitle, CRAFT_ESSENCE_TH.recommendTitle, CRAFT_ESSENCE_ROI.recommendTitle) !== null && ctx.match(CRAFT_ESSENCE_TMPL.recommendClose, CRAFT_ESSENCE_TH.recommendClose, CRAFT_ESSENCE_ROI.recommendClose) !== null;
}
function configureRecommendDialog(ctx, profile) {
  for (let i = 0;i < TYPE_TOGGLES.length; i++) {
    if (!setToggle(ctx, TYPE_TOGGLES[i], i === 0, "种类")) {
      throw new Error("推荐选择种类筛选无法设为安全状态: " + TYPE_TOGGLES[i].label);
    }
  }
  for (let i = 0;i < RARITY_TOGGLES.length; i++) {
    if (!setToggle(ctx, RARITY_TOGGLES[i], profile.rarities[i], "稀有度")) {
      throw new Error("推荐选择稀有度筛选无法设为预期状态: " + RARITY_TOGGLES[i].label);
    }
  }
  for (let i = 0;i < STRENGTH_TOGGLES.length; i++) {
    if (!setToggle(ctx, STRENGTH_TOGGLES[i], i === 0, "强化状况")) {
      throw new Error("推荐选择强化状况筛选无法设为预期状态: " + STRENGTH_TOGGLES[i].label);
    }
  }
  let onOk = false;
  for (let attempt = 0;attempt < 3; attempt++) {
    refreshOk(ctx);
    if (ctx.match(CRAFT_ESSENCE_TMPL.autoToggleOn, CRAFT_ESSENCE_TH.autoToggle, CRAFT_ESSENCE_ROI.autoToggle)) {
      onOk = true;
      break;
    }
    const off = ctx.match(CRAFT_ESSENCE_TMPL.autoToggleOff, CRAFT_ESSENCE_TH.autoToggle, CRAFT_ESSENCE_ROI.autoToggle);
    if (!off)
      throw new Error("推荐弹窗自动配置开关状态未知");
    ctx.tapHit(off);
    ctx.sleep(450);
  }
  if (!onOk) {
    refreshOk(ctx);
    if (!ctx.match(CRAFT_ESSENCE_TMPL.autoToggleOn, CRAFT_ESSENCE_TH.autoToggle, CRAFT_ESSENCE_ROI.autoToggle))
      throw new Error("推荐弹窗自动配置未能切换为开");
  }
  refreshOk(ctx);
  for (let i = 0;i < TYPE_TOGGLES.length; i++) {
    if (classifyToggle(ctx, TYPE_TOGGLES[i].roi) === "on" !== (i === 0)) {
      throw new Error("推荐选择种类筛选最终复核不一致");
    }
  }
  for (let i = 0;i < RARITY_TOGGLES.length; i++) {
    if (classifyToggle(ctx, RARITY_TOGGLES[i].roi) === "on" !== profile.rarities[i]) {
      throw new Error("推荐选择稀有度筛选最终复核不一致");
    }
  }
  for (let i = 0;i < STRENGTH_TOGGLES.length; i++) {
    if (classifyToggle(ctx, STRENGTH_TOGGLES[i].roi) === "on" !== (i === 0)) {
      throw new Error("推荐选择强化状况筛选最终复核不一致");
    }
  }
}
function closeRecommendDialog(ctx) {
  for (let i = 0;i < 3; i++) {
    check(ctx);
    if (!refreshOk(ctx))
      throw new Error("推荐弹窗刷新失败");
    if (ctx.match(CRAFT_ESSENCE_TMPL.recommendClose, CRAFT_ESSENCE_TH.recommendClose, CRAFT_ESSENCE_ROI.recommendClose) === null) {
      if (ctx.match(CRAFT_ESSENCE_TMPL.recommendEmpty, CRAFT_ESSENCE_TH.recommendEmpty, CRAFT_ESSENCE_ROI.recommendEmpty)) {
        const c = ctx.match(CRAFT_ESSENCE_TMPL.closeBtn, CRAFT_ESSENCE_TH.closeBtn, CRAFT_ESSENCE_ROI.popupCloseCenter);
        if (c) {
          ctx.tapHit(c);
          ctx.sleep(700);
          continue;
        }
      }
      return;
    }
    const h = ctx.match(CRAFT_ESSENCE_TMPL.recommendClose, CRAFT_ESSENCE_TH.recommendClose, CRAFT_ESSENCE_ROI.recommendClose);
    if (h) {
      ctx.tapHit(h);
      ctx.sleep(750);
      refreshOk(ctx);
      if (ctx.match(CRAFT_ESSENCE_TMPL.recommendClose, CRAFT_ESSENCE_TH.recommendClose, CRAFT_ESSENCE_ROI.recommendClose) === null)
        return;
    }
  }
  throw new Error("推荐选择弹窗未能关闭");
}
function runRecommendAutoFill(ctx, profile) {
  if (!refreshOk(ctx) || !isCraftSelectedPage(ctx))
    throw new Error("推荐填充前不在已选底卡强化页");
  const btn = ctx.match(CRAFT_ESSENCE_TMPL.recommendBtn, CRAFT_ESSENCE_TH.recommendBtn, CRAFT_ESSENCE_ROI.recommendBtn);
  if (!btn)
    throw new Error("未命中推荐选择按钮");
  ctx.tapHit(btn);
  ctx.sleep(1000);
  if (!waitFor(ctx, () => recommendDialogOpen(ctx), 4000, 180))
    throw new Error("推荐选择弹窗未打开");
  try {
    configureRecommendDialog(ctx, profile);
    refreshOk(ctx);
    const exec = ctx.match(CRAFT_ESSENCE_TMPL.recommendExecute, CRAFT_ESSENCE_TH.recommendExecute, CRAFT_ESSENCE_ROI.recommendExecute);
    if (!exec)
      throw new Error("推荐弹窗未命中执行按钮");
    ctx.tapHit(exec);
    ctx.sleep(800);
    const deadline = Date.now() + 7000;
    for (;; ) {
      check(ctx);
      if (!refreshOk(ctx))
        throw new Error("推荐执行后刷新失败");
      if (handleNetworkError(ctx))
        continue;
      if (ctx.match(CRAFT_ESSENCE_TMPL.recommendEmpty, CRAFT_ESSENCE_TH.recommendEmpty, CRAFT_ESSENCE_ROI.recommendEmpty)) {
        const closeEmpty = ctx.match(CRAFT_ESSENCE_TMPL.closeBtn, CRAFT_ESSENCE_TH.closeBtn, CRAFT_ESSENCE_ROI.popupCloseCenter);
        if (!closeEmpty)
          throw new Error("推荐无匹配提示未命中关闭按钮");
        ctx.tapHit(closeEmpty);
        ctx.sleep(700);
        if (!waitFor(ctx, () => recommendDialogOpen(ctx), 2500, 180))
          throw new Error("关闭无匹配提示后未回到推荐弹窗");
        const closeDlg = ctx.match(CRAFT_ESSENCE_TMPL.recommendClose, CRAFT_ESSENCE_TH.recommendClose, CRAFT_ESSENCE_ROI.recommendClose);
        if (closeDlg)
          ctx.tapHit(closeDlg);
        ctx.sleep(700);
        waitFor(ctx, () => !recommendDialogOpen(ctx), 2500, 180);
        return "empty";
      }
      if (!recommendDialogOpen(ctx) && isCraftSelectedPage(ctx)) {
        ctx.sleep(350);
        refreshOk(ctx);
        return "filled";
      }
      if (Date.now() >= deadline)
        throw new Error("推荐执行后未确认返回强化页或空提示");
      ctx.sleep(250);
    }
  } catch (e) {
    try {
      closeRecommendDialog(ctx);
    } catch (_e2) {}
    throw e;
  }
}
function readRemainExp(ctx) {
  for (let t = 0;t < 3; t++) {
    try {
      const v = parseNumberText(ctx.ocr(CRAFT_ESSENCE_ROI.remainExp), false);
      if (v !== null && v >= 0)
        return v;
    } catch (_e) {}
    ctx.sleep(140);
    refreshOk(ctx);
  }
  return null;
}
function readQpCost(ctx, allowZero) {
  const rois = [CRAFT_ESSENCE_ROI.qpCost, { x: 690, y: 625, w: 220, h: 50 }, { x: 650, y: 620, w: 300, h: 60 }];
  for (const roi of rois) {
    for (let t = 0;t < 2; t++) {
      try {
        const v = parseNumberText(ctx.ocr(roi), true);
        if (v !== null && v >= 0 && (allowZero || v > 0))
          return v;
      } catch (_e) {}
      ctx.sleep(120);
      refreshOk(ctx);
    }
  }
  return null;
}
function extractLastNumber(text) {
  const norm = normalizeDigitsText(text);
  const ms = norm.match(/\d{1,3}(?:,\d{3})+|\d+/g);
  if (!ms || ms.length === 0)
    return null;
  const v = parseInt(ms[ms.length - 1].replace(/,/g, ""), 10);
  return Number.isFinite(v) ? v : null;
}
function readConfirmCost(ctx) {
  const dialogArea = { x: 340, y: 300, w: 600, h: 190 };
  try {
    const lines = ctx.ocrLines(dialogArea);
    if (lines.length > 0) {
      ctx.log("info", "craft_essence: confirm_ocr " + lines.map((l) => `"${shortText(l.text, 30)}"@${l.x},${l.y},${l.w},${l.h}`).join(" | "));
      let label = null;
      const numeric = [];
      for (const l of lines) {
        const compact = normalizeDigitsText(l.text).replace(/\s+/g, "");
        const cy = l.y + l.h / 2;
        if (!label && /所需|所須/.test(compact) && !/持有|所持/.test(compact))
          label = { line: l, cy };
        const value = extractLastNumber(l.text);
        if (value !== null)
          numeric.push({ line: l, cy, value });
      }
      if (label) {
        const isHold = (t) => /持有|所持/.test(t);
        if (!isHold(label.line.text)) {
          const sameLineVal = extractLastNumber(label.line.text);
          if (sameLineVal !== null)
            return { value: sameLineVal, raw: label.line.text, via: "label_line" };
        }
        const candidates = numeric.filter((n) => !isHold(n.line.text));
        candidates.sort((a, b) => Math.abs(a.cy - label.cy) - Math.abs(b.cy - label.cy));
        if (candidates.length > 0 && Math.abs(candidates[0].cy - label.cy) <= 32) {
          return { value: candidates[0].value, raw: candidates[0].line.text, via: "nearest_number" };
        }
      }
    }
  } catch (_e) {}
  try {
    const raw = ctx.ocr(CRAFT_ESSENCE_ROI.confirmCost);
    const value = parseNumberText(raw, true);
    if (value !== null && value >= 0)
      return { value, raw, via: "roi" };
  } catch (_e) {}
  return null;
}
function confirmDialogParts(ctx) {
  const title = ctx.match(EXTRA_T.confirmTitle, CRAFT_ESSENCE_TH.confirmTitle, CRAFT_ESSENCE_ROI.confirmTitle);
  if (!title)
    return null;
  const cancel = ctx.match(CRAFT_ESSENCE_TMPL.confirmCancel, CRAFT_ESSENCE_TH.confirmCancel, CRAFT_ESSENCE_ROI.confirmCancel);
  const decide = matchAnyIn(ctx, CONFIRM_DECIDE_SPECS, CRAFT_ESSENCE_ROI.confirmDecide);
  if (!cancel && !decide)
    return null;
  return { title, cancel, decide };
}
function ocrTextArea(ctx, roi) {
  try {
    const lines = ctx.ocrLines(roi);
    if (lines && lines.length > 0)
      return lines.map((l) => l.text).join("");
  } catch (_e) {}
  try {
    return ctx.ocr(roi);
  } catch (_e) {
    return "";
  }
}
function isQpInsufficientText(text) {
  const s = normalizeDigitsText(text).replace(/\s+/g, "");
  return /(?:QP|量子).*(?:不足|不够|不夠|足りません)/i.test(s) || /(?:不足|不够|不夠|足りません).*(?:QP|量子)/i.test(s);
}
function dismissCenterPopup(ctx) {
  const c = ctx.match(CRAFT_ESSENCE_TMPL.closeBtn, CRAFT_ESSENCE_TH.closeBtn, CRAFT_ESSENCE_ROI.popupCloseCenter) || ctx.match(CRAFT_ESSENCE_TMPL.popupCloseText, CRAFT_ESSENCE_TH.popupClose, CRAFT_ESSENCE_ROI.popupCloseCenter);
  if (c) {
    ctx.tapHit(c);
    ctx.sleep(700);
  }
}
function cancelConfirmDialog(ctx) {
  const c = ctx.match(CRAFT_ESSENCE_TMPL.confirmCancel, CRAFT_ESSENCE_TH.confirmCancel, CRAFT_ESSENCE_ROI.confirmCancel);
  if (c) {
    ctx.tapHit(c);
    ctx.sleep(700);
  }
}
function isUpgradedWarningDialog(ctx) {
  return ctx.match(EXTRA_T.upgradedWarning, CRAFT_ESSENCE_TH.upgradedWarning, CRAFT_ESSENCE_ROI.upgradedWarning) !== null;
}
function cancelUpgradedWarning(ctx) {
  const c = ctx.match(CRAFT_ESSENCE_TMPL.warnCancel, CRAFT_ESSENCE_TH.warnCancel, CRAFT_ESSENCE_ROI.warnCancel) || ctx.match(CRAFT_ESSENCE_TMPL.confirmCancel, CRAFT_ESSENCE_TH.confirmCancel, CRAFT_ESSENCE_ROI.confirmCancel);
  if (c) {
    ctx.tapHit(c);
    ctx.sleep(850);
  }
}
function confirmUpgradedWarningDialog(ctx) {
  for (let attempt = 0;attempt < 2; attempt++) {
    if (ctx.match(CRAFT_ESSENCE_TMPL.warnSliderUnlocked, CRAFT_ESSENCE_TH.warnSlider, CRAFT_ESSENCE_ROI.warnSlider))
      break;
    const lock = ctx.match(CRAFT_ESSENCE_TMPL.warnSliderLocked, CRAFT_ESSENCE_TH.warnSlider, CRAFT_ESSENCE_ROI.warnSlider);
    if (!lock)
      return false;
    const cx = lock.x + lock.w / 2;
    const cy = lock.y + lock.h / 2;
    ctx.swipe(cx / 1280, cy / 720, 1000 / 1280, cy / 720, 900);
    ctx.sleep(700);
    if (!refreshOk(ctx))
      return false;
  }
  if (!ctx.match(CRAFT_ESSENCE_TMPL.warnSliderUnlocked, CRAFT_ESSENCE_TH.warnSlider, CRAFT_ESSENCE_ROI.warnSlider))
    return false;
  const decide = ctx.match(CRAFT_ESSENCE_TMPL.warnDecide, CRAFT_ESSENCE_TH.warnDecide, CRAFT_ESSENCE_ROI.warnDecide);
  if (!decide)
    return false;
  ctx.tapHit(decide);
  ctx.sleep(950);
  return true;
}
function submitEnhancement(ctx, expectedCost, opts, allowUpgradedWarning = false) {
  if (!refreshOk(ctx) || !isCraftSelectedPage(ctx))
    throw new Error("提交强化前不在已选底卡强化页");
  let up = ctx.match(CRAFT_ESSENCE_TMPL.upgradeBtn, CRAFT_ESSENCE_TH.upgradeBtn, CRAFT_ESSENCE_ROI.upgradeBtn);
  for (let t = 0;!up && t < 8; t++) {
    ctx.sleep(200);
    if (!refreshOk(ctx))
      break;
    up = ctx.match(CRAFT_ESSENCE_TMPL.upgradeBtn, CRAFT_ESSENCE_TH.upgradeBtn, CRAFT_ESSENCE_ROI.upgradeBtn);
  }
  if (!up) {
    const any = ctx.match(CRAFT_ESSENCE_TMPL.upgradeBtn, 1, CRAFT_ESSENCE_ROI.upgradeBtn);
    const clearDiag = ctx.match(CRAFT_ESSENCE_TMPL.clearBtn, 1, CRAFT_ESSENCE_ROI.clearBtn);
    const recDiag = ctx.match(CRAFT_ESSENCE_TMPL.recommendBtn, 1, CRAFT_ESSENCE_ROI.recommendBtn);
    const costTxt = (() => {
      try {
        return ctx.ocr(CRAFT_ESSENCE_ROI.qpCost);
      } catch (_e) {
        return "ERR";
      }
    })();
    ctx.log("warn", `强化按钮未命中: upgradeBest=${any ? any.score.toFixed(3) : "none"} clearBest=${clearDiag ? clearDiag.score.toFixed(3) : "none"} recBest=${recDiag ? recDiag.score.toFixed(3) : "none"} qp="${shortText(costTxt, 30)}"`);
    throw new Error("未命中概念礼装强化按钮");
  }
  ctx.tapHit(up);
  ctx.sleep(800);
  const deadline = Date.now() + 45000;
  let confirmed = false;
  let acceptedViaWarning = false;
  let lastOcrAt = 0;
  let titleDiagLogged = 0;
  for (;; ) {
    check(ctx);
    if (!refreshOk(ctx))
      throw new Error("强化提交后刷新失败");
    if (handleNetworkError(ctx))
      continue;
    if (Date.now() - lastOcrAt >= 1500) {
      lastOcrAt = Date.now();
      const text = ocrTextArea(ctx, X.textRegion);
      if (isQpInsufficientText(text)) {
        dismissCenterPopup(ctx);
        return { state: "qp_insufficient" };
      }
    }
    if (ctx.match(CRAFT_ESSENCE_TMPL.highStarConfirm, 0.1, X.centerPopup)) {
      cancelUpgradedWarning(ctx);
      return { state: "blocked", reason: "high_star_material_warning" };
    }
    if (isUpgradedWarningDialog(ctx)) {
      if (!allowUpgradedWarning) {
        cancelUpgradedWarning(ctx);
        return { state: "blocked", reason: "upgraded_material_warning" };
      }
      if (!confirmUpgradedWarningDialog(ctx)) {
        cancelUpgradedWarning(ctx);
        return { state: "blocked", reason: "upgraded_warning_confirm_failed" };
      }
      acceptedViaWarning = true;
      continue;
    }
    const confirm = confirmDialogParts(ctx);
    if (confirm) {
      if (confirmed) {
        ctx.sleep(300);
        continue;
      }
      if (!confirm.decide) {
        cancelConfirmDialog(ctx);
        return { state: "blocked", reason: "confirm_decide_missing" };
      }
      const costRead = readConfirmCost(ctx);
      if (costRead === null) {
        if (Date.now() - titleDiagLogged > 3000) {
          titleDiagLogged = Date.now();
          ctx.log("warn", "craft_essence: 确认框费用OCR未读出，暂不点击，继续等待确认框/结果");
        }
        ctx.sleep(300);
        continue;
      }
      if (costRead.value !== expectedCost) {
        cancelConfirmDialog(ctx);
        return {
          state: "blocked",
          reason: `confirm_cost_mismatch: expected=${expectedCost} ocr=${costRead.value} via=${costRead.via} raw=${shortText(costRead.raw, 40)}`
        };
      }
      ctx.tapHit(confirm.decide);
      confirmed = true;
      ctx.sleep(900);
      continue;
    }
    if (ctx.match(CRAFT_ESSENCE_TMPL.noMaterial, CRAFT_ESSENCE_TH.noMaterial, X.centerPopup)) {
      dismissCenterPopup(ctx);
      return { state: "no_material" };
    }
    const hint = ctx.match(EXTRA_T.tapHint, 0.05, CRAFT_ESSENCE_ROI.resultTapHint);
    if (hint) {
      ctx.tapHit(hint);
      ctx.sleep(550);
      continue;
    }
    if (!isCraftSelectedPage(ctx)) {
      const c = ctx.match(CRAFT_ESSENCE_TMPL.closeBtn, CRAFT_ESSENCE_TH.closeBtn, X.centerPopup);
      if (c && (confirmed || acceptedViaWarning)) {
        ctx.tapHit(c);
        ctx.sleep(700);
        continue;
      }
    }
    if (isCraftSelectedPage(ctx)) {
      if (!confirmed && !acceptedViaWarning) {
        if (Date.now() + 3000 > deadline)
          throw new Error("提交强化后未出现确认框");
        ctx.sleep(300);
        continue;
      }
      if (confirmDialogParts(ctx))
        continue;
      return { state: "returned" };
    }
    if (Date.now() >= deadline)
      throw new Error("等待强化结果超时（45s）");
    ctx.sleep(350);
  }
}
function ensureCurrentBaseLocked(ctx, expected) {
  refreshOk(ctx);
  longPressAt(ctx, 190, 320, 1500);
  if (!waitDetailOpen(ctx, 5000))
    throw new Error("锁定保护：长按当前底卡未打开详情");
  ctx.sleep(180);
  if (!refreshOk(ctx))
    throw new Error("锁定保护：详情刷新失败");
  try {
    let obs = readDetail(ctx);
    if (!sameIdentity(obs, expected))
      throw new Error("锁定保护：当前底卡身份与预期不一致");
    if (obs.locked)
      return obs;
    const off = ctx.match(CRAFT_ESSENCE_TMPL.lockOff, CRAFT_ESSENCE_TH.detailLock, CRAFT_ESSENCE_ROI.detailLock);
    if (!off || ctx.match(CRAFT_ESSENCE_TMPL.lockOn, CRAFT_ESSENCE_TH.detailLock, CRAFT_ESSENCE_ROI.detailLock)) {
      throw new Error("锁定保护：未唯一确认详情锁图标为未锁定");
    }
    ctx.tapHit(off);
    ctx.sleep(700);
    if (!waitFor(ctx, () => {
      const on = ctx.match(CRAFT_ESSENCE_TMPL.lockOn, CRAFT_ESSENCE_TH.detailLock, CRAFT_ESSENCE_ROI.detailLock);
      const o2 = ctx.match(CRAFT_ESSENCE_TMPL.lockOff, CRAFT_ESSENCE_TH.detailLock, CRAFT_ESSENCE_ROI.detailLock);
      return on !== null && o2 === null;
    }, 2500, 150)) {
      throw new Error("锁定保护：点击锁定后未确认锁图标变为已锁定（绝不重复点击）");
    }
    if (!refreshOk(ctx))
      throw new Error("锁定保护：刷新失败");
    obs = readDetail(ctx);
    if (!obs.locked)
      throw new Error("锁定保护：复核仍显示未锁定");
    return obs;
  } finally {
    closeDetail(ctx);
  }
}
function rawHeaderFilter(ballStar) {
  const initMax = maxLevelFor(ballStar, 0);
  return (lv) => lv !== null && lv.current === 1 && lv.max === initMax;
}
function isUsableRawObs(obs, ballStar) {
  return obs.equipId !== "" && obs.rarity === ballStar && obs.current === 1 && obs.maxLevel === maxLevelFor(ballStar, 0) && obs.limitBreak === 0 && obs.locked === false && obs.marked === false;
}
function collectRawGroups(ctx, ballStar) {
  const groups = new Map;
  if (!scrollCraftListTop(ctx))
    throw new Error("原始底卡扫描回顶失败");
  scanList(ctx, rawHeaderFilter(ballStar), (c) => {
    if (!isUsableRawObs(c.obs, ballStar))
      return false;
    const key = c.obs.equipId || c.obs.name;
    const arr = groups.get(key) ?? [];
    arr.push(c);
    groups.set(key, arr);
    return false;
  });
  const out = [];
  for (const key of Array.from(groups.keys()).sort())
    out.push({ key, cells: groups.get(key) ?? [] });
  return out;
}
function findRawCellOnPage(ctx, ballStar, key) {
  return findOnCurrentPage(ctx, rawHeaderFilter(ballStar), (obs) => isUsableRawObs(obs, ballStar) && (obs.equipId || obs.name) === key);
}
function buildNewBase(ctx, opts, state, ballStar) {
  const groups = collectRawGroups(ctx, ballStar);
  groups.sort((a, b) => b.cells.length - a.cells.length || a.key.localeCompare(b.key));
  let chosen = null;
  for (const g of groups) {
    if (g.cells.length >= 5 && g.cells[0].obs.equipId !== "") {
      chosen = g;
      break;
    }
  }
  if (!chosen) {
    ctx.log("info", `craft_essence: ${ballStar}★ 未找到 ≥5 张同名未锁原始礼装，无法制作新底卡`);
    return null;
  }
  ctx.log("info", `craft_essence: 选定同名原始底卡组 ${chosen.key}（${chosen.cells.length} 张）`);
  const first = chosen.cells[0];
  gotoListPage(ctx, first.page);
  const baseCell = findRawCellOnPage(ctx, ballStar, chosen.key);
  if (!baseCell)
    throw new Error("造底卡：回页后未重新定位到同名原始卡");
  const base = selectListCell(ctx, baseCell);
  if (!isUsableRawObs(base, ballStar))
    throw new Error("造底卡：已选底卡不是未锁原始卡");
  openMaterialList(ctx);
  applyRarityFilter(ctx, ballStar);
  if (!ensureListIcons(ctx))
    throw new Error("造底卡：素材列表未能切最密档");
  scrollCraftListTop(ctx);
  clearMaterialListSelection(ctx);
  const picks = [];
  scanList(ctx, rawHeaderFilter(ballStar), (c) => {
    if (!isUsableRawObs(c.obs, ballStar))
      return false;
    if ((c.obs.equipId || c.obs.name) !== chosen.key)
      return false;
    picks.push(c);
    return picks.length >= 4;
  });
  if (picks.length < 4) {
    try {
      clearMaterialListSelection(ctx);
      closeMaterialList(ctx);
    } catch (_e) {}
    throw new Error(`造底卡：同名素材不足 4 张（仅找到 ${picks.length}）`);
  }
  selectMaterialCells(ctx, picks, 0);
  clickMaterialDecide(ctx, false);
  const cost = readQpCost(ctx, false);
  if (cost === null) {
    try {
      clearSelectedPageMaterials(ctx);
    } catch (_e) {}
    throw new Error("造底卡：未能读出所需 QP");
  }
  if (opts.maxQp > 0 && state.committedQp + cost > opts.maxQp) {
    clearSelectedPageMaterials(ctx);
    state.batches++;
    state.committedQp += cost;
    throw new Error("造底卡批次超出 QP 预算（已清空素材，未提交）");
  }
  if (state.batches >= opts.maxBatches) {
    clearSelectedPageMaterials(ctx);
    return null;
  }
  const sub = submitEnhancement(ctx, cost, opts);
  if (sub.state === "qp_insufficient") {
    state.batches++;
    throw new Error("造底卡：QP 不足");
  }
  if (sub.state !== "returned")
    throw new Error("造底卡提交被阻止: " + (sub.reason ?? sub.state));
  state.batches++;
  state.committedQp += cost;
  state.freedEstimate += 4;
  const after = previewCurrentBase(ctx);
  if (!sameIdentity(after, base))
    throw new Error("造底卡：强化后底卡身份变化");
  const finalMax = maxLevelFor(ballStar, 4);
  if (after.maxLevel !== finalMax || after.limitBreak !== 4) {
    const prot = ensureCurrentBaseLocked(ctx, after);
    ctx.log("warn", `craft_essence: 造底卡后上限=${prot.maxLevel} 非满破，已锁半成品保护并停止`);
    return null;
  }
  const locked = ensureCurrentBaseLocked(ctx, after);
  if (!locked.locked)
    throw new Error("造底卡：锁定后复核仍未锁定");
  ctx.log("info", `craft_essence: 新底卡 ${locked.name} 满破上限 ${locked.maxLevel} 已锁定，当前 Lv.${locked.current}/${locked.maxLevel}`);
  return locked;
}
function acquireTargetBase(ctx, opts, state, ballStar) {
  const finalMax = maxLevelFor(ballStar, 4);
  const targetLevel = Math.min(opts.targetLevel, finalMax);
  refreshOk(ctx);
  if (isCraftSelectedPage(ctx)) {
    const cur = previewCurrentBase(ctx);
    if (isIncompleteMlbBomb(obsAsCard(cur), ballStar, targetLevel)) {
      ctx.log("info", `craft_essence: 复用当前锁定丸子 ${cur.name} Lv.${cur.current}/${cur.maxLevel}`);
      return cur;
    }
  }
  openBaseList(ctx);
  applyRarityFilter(ctx, ballStar);
  if (!ensureListIcons(ctx))
    throw new Error("底卡列表未能切最密档");
  scrollCraftListTop(ctx);
  let found = null;
  scanList(ctx, (lv) => lv !== null && lv.max === finalMax && lv.current < targetLevel, (c) => {
    if (isIncompleteMlbBomb(obsAsCard(c.obs), ballStar, targetLevel) && c.obs.equipId !== "") {
      found = c;
      return true;
    }
    return false;
  });
  if (found) {
    const cell = found;
    const base = selectListCell(ctx, cell);
    if (!isIncompleteMlbBomb(obsAsCard(base), ballStar, targetLevel))
      throw new Error("选定目标丸子复核不满足未满级锁定满破条件");
    ctx.log("info", `craft_essence: 选定已有锁定丸子 ${base.name} Lv.${base.current}/${base.maxLevel}`);
    return base;
  }
  if (!opts.buildBase)
    return null;
  if (!scrollCraftListTop(ctx))
    throw new Error("底卡列表回顶失败");
  return buildNewBase(ctx, opts, state, ballStar);
}
function submitAutoBatchAndVerify(ctx, opts, state, before, prevRemain, cost) {
  if (state.batches >= opts.maxBatches) {
    clearSelectedPageMaterials(ctx);
    throw new Error("_batch_limit_precheck");
  }
  const sub = submitEnhancement(ctx, cost, opts);
  if (sub.state === "qp_insufficient")
    throw new Error("_qp_insufficient");
  if (sub.state === "no_material")
    throw new Error("_no_material");
  if (sub.state !== "returned")
    throw new Error("强化提交被阻止: " + (sub.reason ?? sub.state));
  if (!refreshOk(ctx) || !isCraftSelectedPage(ctx))
    throw new Error("强化返回后不在已选底卡强化页");
  const after = previewCurrentBase(ctx);
  if (!sameIdentity(after, before))
    throw new Error("强化后底卡身份变化");
  if (after.locked !== true)
    throw new Error("强化后底卡未处于锁定状态");
  if (after.maxLevel < before.maxLevel)
    throw new Error("强化后底卡上限异常下降");
  const afterRemain = readRemainExp(ctx);
  const grew = after.current > before.current || after.maxLevel > before.maxLevel || prevRemain !== null && afterRemain !== null && afterRemain > 0 && afterRemain < prevRemain;
  if (!grew)
    throw new Error("已提交强化但未确认等级/上限/剩余经验增长");
  state.batches++;
  state.committedQp += cost;
  state.freedEstimate += 19;
  return after;
}
function runFast(ctx, opts, state) {
  ensureAtCraftRoot(ctx);
  const ballStar = opts.ballStar;
  const targetLevel = Math.min(opts.targetLevel, maxLevelFor(ballStar, 4));
  let base = acquireTargetBase(ctx, opts, state, ballStar);
  if (!base)
    return finish(state, false, "stopped", "no_target_or_base");
  for (;; ) {
    check(ctx);
    if (state.batches >= opts.maxBatches) {
      return finish(state, state.batches > 0, "stopped", "batch_limit");
    }
    if (base.current >= targetLevel || isCompletedBombByMax(base.rarity, base.current, base.maxLevel)) {
      ctx.log("info", `craft_essence: 丸子完成 ${base.name} Lv.${base.current}/${base.maxLevel}（已完成 ${state.completedBombs + 1}）`);
      state.completedBombs++;
      if (state.completedBombs >= Math.max(1, opts.maxCompletedBombs ?? 1)) {
        return finish(state, true, "completed");
      }
      base = acquireTargetBase(ctx, opts, state, ballStar);
      if (!base)
        return finish(state, true, "completed", "no_more_targets");
      if (state.batches >= opts.maxBatches) {
        return finish(state, state.batches > 0, "stopped", "batch_limit");
      }
    }
    if (!clearSelectedPageMaterials(ctx))
      throw new Error("强化页预选素材无法清空");
    const cur = previewCurrentBase(ctx);
    if (!sameIdentity(cur, base) || !cur.locked || cur.maxLevel !== maxLevelFor(ballStar, 4)) {
      throw new Error("喂养前底卡身份/锁定/上限复核失败");
    }
    const prevRemain = readRemainExp(ctx);
    if (cur.current < cur.maxLevel && (prevRemain === null || prevRemain <= 0)) {
      throw new Error("未能读出底卡升级剩余经验，拒绝提交");
    }
    const fill = runRecommendAutoFill(ctx, fastProfile(opts));
    if (fill === "empty") {
      return finish(state, state.batches > 0, "stopped", "materials_exhausted");
    }
    const cost = readQpCost(ctx, false);
    if (cost === null) {
      clearSelectedPageMaterials(ctx);
      throw new Error("未能读出本批所需 QP，已清空素材并停止");
    }
    if (opts.maxQp > 0 && state.committedQp + cost > opts.maxQp) {
      clearSelectedPageMaterials(ctx);
      return finish(state, state.batches > 0, "stopped", "qp_budget");
    }
    if (state.batches >= opts.maxBatches) {
      clearSelectedPageMaterials(ctx);
      return finish(state, state.batches > 0, "stopped", "batch_limit");
    }
    base = submitAutoBatchAndVerify(ctx, opts, state, cur, prevRemain, cost);
  }
}
function packetHeaderFilter(lv) {
  return lv !== null && (lv.max === 20 || lv.max === 30 || lv.max === 40 || lv.max === 50);
}
function obsAsCard(obs) {
  return {
    id: obs.equipId || obs.name,
    name: obs.name,
    rarity: obs.rarity,
    limitBreak: obs.limitBreak,
    level: obs.current,
    maxLevel: obs.maxLevel,
    locked: obs.locked,
    marked: obs.marked
  };
}
function tryTransferPackets(ctx, target, opts, state) {
  openMaterialList(ctx);
  applyRarityFilter(ctx, 1);
  if (!ensureListIcons(ctx))
    throw new Error("转移经验包：素材列表未能切最密档");
  scrollCraftListTop(ctx);
  clearMaterialListSelection(ctx);
  const picks = [];
  scanList(ctx, packetHeaderFilter, (c) => {
    if (c.obs.rarity !== 1 || c.obs.equipId === "")
      return false;
    if (!isExpPacketMaterial(obsAsCard(c.obs)))
      return false;
    if (sameCard(c.obs, target))
      return false;
    picks.push(c);
    return picks.length >= 20;
  });
  if (picks.length === 0) {
    closeMaterialList(ctx);
    return { status: "empty" };
  }
  ctx.log("info", `craft_essence: 素材列表找到 ${picks.length} 张可转移经验包`);
  selectMaterialCells(ctx, picks, 0);
  clickMaterialDecide(ctx, true);
  const cost = readQpCost(ctx, false);
  if (cost === null) {
    clearSelectedPageMaterials(ctx);
    throw new Error("转移经验包：未能读出所需 QP，已清空素材");
  }
  if (opts.maxQp > 0 && state.committedQp + cost > opts.maxQp) {
    clearSelectedPageMaterials(ctx);
    return { status: "stop", reason: "qp_budget" };
  }
  if (state.batches >= opts.maxBatches) {
    clearSelectedPageMaterials(ctx);
    return { status: "stop", reason: "batch_limit" };
  }
  const prevRemain = readRemainExp(ctx);
  if (target.current < target.maxLevel && (prevRemain === null || prevRemain <= 0)) {
    clearSelectedPageMaterials(ctx);
    throw new Error("转移经验包：未能读出底卡升级剩余经验");
  }
  const sub = submitEnhancement(ctx, cost, opts, true);
  if (sub.state === "qp_insufficient")
    return { status: "stop", reason: "qp_insufficient" };
  if (sub.state === "no_material")
    return { status: "stop", reason: "materials_exhausted" };
  if (sub.state !== "returned")
    throw new Error("转移经验包被阻止: " + (sub.reason ?? sub.state));
  if (!refreshOk(ctx) || !isCraftSelectedPage(ctx))
    throw new Error("转移经验包后不在强化页");
  const after = previewCurrentBase(ctx);
  if (!sameIdentity(after, target))
    throw new Error("转移经验包后底卡身份变化");
  if (!after.locked)
    throw new Error("转移经验包后底卡未锁定");
  const afterRemain = readRemainExp(ctx);
  const grew = after.current > target.current || after.maxLevel > target.maxLevel || prevRemain !== null && afterRemain !== null && afterRemain > 0 && afterRemain < prevRemain;
  if (!grew)
    throw new Error("已提交经验包转移但未确认等级/剩余经验增长");
  state.batches++;
  state.committedQp += cost;
  state.freedEstimate += picks.length;
  return { status: "submitted", after };
}
function makeExpPacket(ctx, opts, state) {
  refreshOk(ctx);
  if (!isCraftSelectedPage(ctx))
    throw new Error("制作经验包前不在已选底卡强化页");
  openBaseList(ctx);
  applyRarityFilter(ctx, 1);
  if (!ensureListIcons(ctx))
    throw new Error("制作经验包：底卡列表未能切最密档");
  scrollCraftListTop(ctx);
  const groups = collectRawGroups(ctx, 1);
  groups.sort((a, b) => b.cells.length - a.cells.length || a.key.localeCompare(b.key));
  let chosen = null;
  for (const g of groups) {
    if (g.cells.length >= 2 && g.cells[0].obs.equipId !== "") {
      chosen = g;
      break;
    }
  }
  if (!chosen)
    return "empty";
  ctx.log("info", `craft_essence: 制作经验包底卡组 ${chosen.key}（${chosen.cells.length} 张）`);
  const first = chosen.cells[0];
  gotoListPage(ctx, first.page);
  const baseCell = findRawCellOnPage(ctx, 1, chosen.key);
  if (!baseCell)
    throw new Error("制作经验包：回页后未重新定位同名原始卡");
  const base = selectListCell(ctx, baseCell);
  if (!isUsableRawObs(base, 1))
    throw new Error("制作经验包：底卡不是未锁原始 1★");
  openMaterialList(ctx);
  applyRarityFilter(ctx, 1);
  if (!ensureListIcons(ctx))
    throw new Error("制作经验包：素材列表未能切最密档");
  scrollCraftListTop(ctx);
  clearMaterialListSelection(ctx);
  let pick = null;
  scanList(ctx, rawHeaderFilter(1), (c) => {
    ctx.log("info", `packetPick r${c.row}c${c.col} name=${c.obs.name} id=${c.obs.equipId} lv=${c.obs.current}/${c.obs.maxLevel} lb=${c.obs.limitBreak} lock=${c.obs.locked} mark=${c.obs.marked} usable=${isUsableRawObs(c.obs, 1)}`);
    if (!isUsableRawObs(c.obs, 1))
      return false;
    if ((c.obs.equipId || c.obs.name) !== chosen.key)
      return false;
    pick = c;
    return true;
  });
  if (!pick) {
    closeMaterialList(ctx);
    return "empty";
  }
  const pickCell = pick;
  const baseCard = {
    id: base.equipId,
    name: base.name,
    rarity: base.rarity,
    limitBreak: base.limitBreak,
    level: base.current,
    maxLevel: base.maxLevel,
    locked: base.locked,
    marked: base.marked
  };
  if (!materialAllowed(obsAsCard(pickCell.obs), baseCard, false, false)) {
    clearMaterialListSelection(ctx);
    throw new Error("制作经验包：同名副本未通过材料白名单");
  }
  selectMaterialCells(ctx, [pickCell], 0);
  clickMaterialDecide(ctx, false);
  const cost1 = readQpCost(ctx, false);
  if (cost1 === null) {
    clearSelectedPageMaterials(ctx);
    throw new Error("制作经验包：未能读出突破批所需 QP");
  }
  if (opts.maxQp > 0 && state.committedQp + cost1 > opts.maxQp) {
    clearSelectedPageMaterials(ctx);
    return "qp_budget";
  }
  if (state.batches >= opts.maxBatches) {
    clearSelectedPageMaterials(ctx);
    return "batch_limit";
  }
  const sub1 = submitEnhancement(ctx, cost1, opts);
  if (sub1.state === "qp_insufficient")
    return "qp_insufficient";
  if (sub1.state === "no_material")
    return "materials_exhausted";
  if (sub1.state !== "returned")
    throw new Error("经验包同名突破被阻止: " + (sub1.reason ?? sub1.state));
  if (!refreshOk(ctx) || !isCraftSelectedPage(ctx))
    throw new Error("经验包同名突破后不在强化页");
  state.batches++;
  state.committedQp += cost1;
  state.freedEstimate += 1;
  let packet = previewCurrentBase(ctx);
  if (!sameIdentity(packet, base))
    throw new Error("经验包同名突破后底卡身份变化");
  if (packet.maxLevel !== 20 || packet.limitBreak !== 1) {
    throw new Error(`经验包同名突破后上限异常: ${packet.current}/${packet.maxLevel}`);
  }
  ctx.log("info", `craft_essence: 经验包底卡突破成功 ${packet.name} Lv.${packet.current}/${packet.maxLevel}`);
  if (state.batches >= opts.maxBatches)
    return "made";
  if (!clearSelectedPageMaterials(ctx))
    throw new Error("经验包自动强化前清空素材失败");
  const prevRemain = readRemainExp(ctx);
  let fill = runRecommendAutoFill(ctx, PROFILE_TWO);
  if (fill === "empty") {
    fill = runRecommendAutoFill(ctx, PROFILE_ONE);
    if (fill === "empty") {
      ctx.log("info", "craft_essence: 经验包无可用 1/2★ 未强化素材，保留上限 20 底卡作为经验包");
      return "made";
    }
  }
  const cost2 = readQpCost(ctx, false);
  if (cost2 === null) {
    clearSelectedPageMaterials(ctx);
    throw new Error("经验包自动强化：未能读出所需 QP，已清空素材");
  }
  if (opts.maxQp > 0 && state.committedQp + cost2 > opts.maxQp) {
    clearSelectedPageMaterials(ctx);
    return "qp_budget";
  }
  if (state.batches >= opts.maxBatches) {
    clearSelectedPageMaterials(ctx);
    return "batch_limit";
  }
  const sub2 = submitEnhancement(ctx, cost2, opts);
  if (sub2.state === "qp_insufficient")
    return "qp_insufficient";
  if (sub2.state === "no_material")
    return "materials_exhausted";
  if (sub2.state !== "returned")
    throw new Error("经验包自动强化被阻止: " + (sub2.reason ?? sub2.state));
  if (!refreshOk(ctx) || !isCraftSelectedPage(ctx))
    throw new Error("经验包自动强化后不在强化页");
  const after = previewCurrentBase(ctx);
  if (!sameIdentity(after, packet))
    throw new Error("经验包自动强化后身份变化");
  if (after.maxLevel !== 20 && after.maxLevel !== 30 && after.maxLevel !== 40 && after.maxLevel !== 50) {
    throw new Error(`经验包自动强化后上限非法: ${after.current}/${after.maxLevel}`);
  }
  const afterRemain = readRemainExp(ctx);
  const grew = after.current > packet.current || after.maxLevel > packet.maxLevel || prevRemain !== null && afterRemain !== null && afterRemain > 0 && afterRemain < prevRemain;
  if (!grew)
    throw new Error("经验包自动强化后未确认等级/经验增长");
  state.batches++;
  state.committedQp += cost2;
  state.freedEstimate += 19;
  packet = after;
  ctx.log("info", `craft_essence: 经验包完成 ${packet.name} Lv.${packet.current}/${packet.maxLevel}`);
  return "made";
}
function runQpEfficient(ctx, opts, state) {
  ensureAtCraftRoot(ctx);
  const maxBombs = Math.max(1, opts.maxCompletedBombs ?? 8);
  let cur = acquireTargetBase(ctx, opts, state, 1);
  if (!cur)
    return finish(state, false, "stopped", "no_target_or_base");
  let loops = 0;
  const maxLoops = Math.max(16, opts.maxBatches * 6 + 16);
  for (;; ) {
    check(ctx);
    if (loops++ > maxLoops)
      throw new Error("qp_efficient 循环超出安全上限");
    if (state.batches >= opts.maxBatches) {
      return finish(state, state.batches > 0, "stopped", "batch_limit");
    }
    if (cur.current >= opts.targetLevel || isCompletedBombByMax(cur.rarity, cur.current, cur.maxLevel)) {
      ctx.log("info", `craft_essence: 丸子完成 ${cur.name} Lv.${cur.current}/${cur.maxLevel}（已完成 ${state.completedBombs + 1}）`);
      state.completedBombs++;
      if (state.completedBombs >= maxBombs)
        return finish(state, true, "completed");
      cur = acquireTargetBase(ctx, opts, state, 1);
      if (!cur)
        return finish(state, true, "completed", "no_more_targets");
      continue;
    }
    const tr = tryTransferPackets(ctx, cur, opts, state);
    if (tr.status === "stop")
      return finish(state, state.batches > 0, "stopped", tr.reason);
    if (tr.status === "submitted") {
      cur = tr.after;
      continue;
    }
    if (state.batches >= opts.maxBatches) {
      return finish(state, state.batches > 0, "stopped", "batch_limit");
    }
    const mk = makeExpPacket(ctx, opts, state);
    if (mk === "made") {
      cur = acquireTargetBase(ctx, opts, state, 1);
      if (!cur)
        return finish(state, state.completedBombs > 0 || state.batches > 0, "stopped", "no_target");
      continue;
    }
    if (mk === "qp_budget" || mk === "batch_limit" || mk === "qp_insufficient" || mk === "materials_exhausted") {
      return finish(state, state.batches > 0, "stopped", mk);
    }
    if (mk === "empty")
      return finish(state, state.batches > 0, "stopped", "materials_exhausted");
    return finish(state, state.batches > 0, "stopped", mk);
  }
}
function finish(state, ok, outcome, reason) {
  return {
    ok,
    outcome,
    reason,
    batches: state.batches,
    completedBombs: state.completedBombs,
    committedQp: state.committedQp,
    freedEstimate: state.freedEstimate
  };
}
function safeReturnMain(ctx) {
  try {
    if (!refreshOk(ctx))
      return;
    if (filterPanelOpen(ctx))
      dismissStrayFilterPanel(ctx);
    if (isAnyCraftPage(ctx) || isBaseOrMaterialList(ctx)) {
      if (isMaterialListPage(ctx)) {
        try {
          const n = readMaterialCount(ctx);
          if (n !== null && n > 0)
            clearMaterialListSelection(ctx);
        } catch (_e) {}
      }
      if (isBaseOrMaterialList(ctx)) {
        try {
          restoreDefaultFilter(ctx);
        } catch (_e) {}
      }
    }
    returnToMain(ctx, { maxSteps: 10, stepSleepMs: 900, refresh: () => refreshOk(ctx) });
  } catch (_e) {}
}
function runCraftEssence(ctx, opts) {
  const state = { batches: 0, committedQp: 0, freedEstimate: 0, completedBombs: 0, manualSelections: 0 };
  ctx.log("info", `craft_essence: mode=${opts.mode} ball_star=${opts.ballStar} target=${opts.targetLevel} max_batches=${opts.maxBatches} max_qp=${opts.maxQp} build_base=${opts.buildBase} eat3=${opts.eat3} eat4=${opts.eat4} dry_run=${opts.dryRun}`);
  const missing = preflightTemplates(ctx);
  if (missing.length > 0) {
    ctx.log("warn", "craft_essence: 模板预检失败（fail-closed，不点击）：" + missing.slice(0, 8).join(", "));
    return finish(state, false, "pending_templates", "missing_templates: " + missing.slice(0, 8).join(","));
  }
  if (opts.dryRun || opts.probeOnly) {
    ctx.log("info", "craft_essence: dry_run 模板预检通过（未导航、未点击、未消耗）");
    return finish(state, true, "dry_run");
  }
  let result;
  try {
    const effective = opts.mode === "qp_efficient" ? { ...opts, ballStar: 1 } : opts;
    if (effective.mode === "qp_efficient") {
      result = runQpEfficient(ctx, effective, state);
    } else {
      result = runFast(ctx, effective, state);
    }
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    if (msg === "cancelled") {
      result = finish(state, false, "stopped", "cancelled");
    } else if (msg === "_qp_insufficient") {
      result = finish(state, state.batches > 0, "stopped", "qp_insufficient");
    } else if (msg === "_no_material") {
      result = finish(state, state.batches > 0, "stopped", "materials_exhausted");
    } else if (msg === "_batch_limit_precheck") {
      result = finish(state, state.batches > 0, "stopped", "batch_limit");
    } else {
      ctx.log("error", "craft_essence 失败: " + shortText(msg, 300));
      result = finish(state, false, "failed", msg);
    }
  }
  safeReturnMain(ctx);
  ctx.log("info", `craft_essence 结束 outcome=${result.outcome} ok=${result.ok} reason=${result.reason ?? "-"} batches=${result.batches} bombs=${result.completedBombs} qp=${result.committedQp} freed_est=${result.freedEstimate}`);
  return result;
}

// games/fgo/flows/craft_essence/flow.ts
var flow = {
  run(ctx) {
    const opts = parseCraftEssenceOptions(ctx.options);
    const res = runCraftEssence(ctx, opts);
    if (!res.ok) {
      ctx.fail(`flow:craft_essence 未完成（${res.outcome}）${res.reason ? ": " + res.reason : ""}`);
    }
    ctx.log("info", `flow:craft_essence 完成 outcome=${res.outcome} batches=${res.batches} bombs=${res.completedBombs} qp=${res.committedQp}${res.reason ? " reason=" + res.reason : ""}`);
  }
};
var flow_default = flow;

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
