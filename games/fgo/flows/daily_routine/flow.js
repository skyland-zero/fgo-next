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

// games/fgo/flows/daily_routine/flow.ts
var exports_flow = {};
__export(exports_flow, {
  default: () => flow_default
});
module.exports = __toCommonJS(exports_flow);

// games/fgo/flows/_shared/popup.ts
var POPUP_ROI = {
  topClose: { x: 1130, y: 0, w: 150, h: 120 },
  centerClose: { x: 450, y: 480, w: 380, h: 200 },
  leftClose: { x: 290, y: 515, w: 290, h: 100 },
  popupWide: { x: 290, y: 480, w: 700, h: 200 },
  popupBtnRow: { x: 290, y: 540, w: 700, h: 110 },
  confirmYes: { x: 756, y: 535, w: 144, h: 49 }
};
var POPUP_TH = {
  close: 0.08,
  closeText: 0.15,
  confirmText: 0.1,
  confirmYes: 0.08
};
function findTopRightClose(ctx) {
  return ctx.match("lottery/draw100_help_close_cn", POPUP_TH.close, POPUP_ROI.topClose) || ctx.match("cross", POPUP_TH.closeText, POPUP_ROI.topClose);
}
function findCenterClose(ctx, opts) {
  const h1 = ctx.match("enhance/close_btn", POPUP_TH.close, POPUP_ROI.centerClose);
  if (h1)
    return h1;
  if (opts?.includeContinueClose !== false) {
    const c = ctx.match("settle/continue_close", POPUP_TH.close, POPUP_ROI.centerClose);
    if (c)
      return c;
  }
  const h2 = ctx.match("popup/close_text", POPUP_TH.closeText, POPUP_ROI.popupWide) || ctx.match("popup/exit_text", POPUP_TH.closeText, POPUP_ROI.popupWide) || ctx.match("popup/cancel_text2", POPUP_TH.closeText, POPUP_ROI.popupWide);
  if (h2)
    return h2;
  if (opts?.includeLeftClose) {
    const l = ctx.match("enhance/close_btn", POPUP_TH.close, POPUP_ROI.leftClose) || ctx.match("popup/close_text", POPUP_TH.closeText, POPUP_ROI.leftClose);
    if (l)
      return l;
  }
  if (opts?.includeConfirmText) {
    return ctx.match("popup/confirm_text2", POPUP_TH.confirmText, POPUP_ROI.popupBtnRow);
  }
  return null;
}
function tapConfirmYes(ctx) {
  const h = ctx.match("battle/是", POPUP_TH.confirmYes, POPUP_ROI.confirmYes);
  if (!h)
    return false;
  ctx.tapHit(h);
  return true;
}
function dismissSafePopups(ctx, opts) {
  const maxSteps = opts?.maxSteps ?? 6;
  const allowConfirmYes = opts?.allowConfirmYes ?? true;
  const includeTopRight = opts?.includeTopRight ?? true;
  let acted = false;
  for (let i = 0;i < maxSteps; i++) {
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    ctx.refresh();
    if (opts?.checkDanger) {
      const danger = opts.checkDanger(ctx);
      if (danger) {
        ctx.log("warn", "检测到危险弹窗（" + danger + "），拒绝按普通弹窗关闭");
        return acted;
      }
    }
    if (opts?.beforeClose && opts.beforeClose(ctx)) {
      acted = true;
      continue;
    }
    if (allowConfirmYes && tapConfirmYes(ctx)) {
      ctx.sleep(420);
      acted = true;
      continue;
    }
    const close = findCenterClose(ctx, { includeContinueClose: true });
    if (close) {
      ctx.tapHit(close);
      ctx.sleep(350);
      acted = true;
      continue;
    }
    if (includeTopRight) {
      const top = findTopRightClose(ctx);
      if (top) {
        ctx.tapHit(top);
        ctx.sleep(350);
        acted = true;
        continue;
      }
    }
    break;
  }
  return acted;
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

// games/fgo/flows/_shared/bronze_tree.ts
var TREE_TMPL = {
  apPlus: "tree/ap_plus",
  saplingIcon: "tree/sapling_btn",
  qtyPlus: "tree/qty_plus",
  qtyMax: "tree/qty_max",
  exchangeTitle: "tree/exchange_title",
  exchangeConfirm: "tree/exchange_confirm",
  exchangeCancel: "tree/exchange_cancel",
  panelClose: "tree/panel_close"
};
var TREE_ROI = {
  apPlus: { x: 120, y: 650, w: 80, h: 65 },
  sapling: { x: 780, y: 570, w: 210, h: 100 },
  qtyState: { x: 850, y: 615, w: 100, h: 42 },
  qtyPanel: { x: 850, y: 220, w: 195, h: 115 },
  exchangeTitle: { x: 440, y: 60, w: 240, h: 70 },
  exchangeConfirm: { x: 720, y: 560, w: 200, h: 90 },
  exchangeCancel: { x: 350, y: 560, w: 220, h: 90 },
  exchangeDoneClose: { x: 480, y: 510, w: 320, h: 90 },
  panelClose: { x: 520, y: 580, w: 240, h: 80 },
  apCostRow: { x: 280, y: 395, w: 720, h: 55 }
};
var TREE_TH = {
  ui: 0.06,
  confirm: 0.06
};
function closePanelAndReturnMain(ctx, stage) {
  for (let i = 0;i < 3 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (isMainInterface(ctx))
      return true;
    const closeHit = ctx.match(TREE_TMPL.panelClose, TREE_TH.ui, TREE_ROI.panelClose);
    if (!closeHit)
      break;
    ctx.tapHit(closeHit);
    ctx.sleep(800);
  }
  ctx.refresh();
  if (isMainInterface(ctx))
    return true;
  if (returnToMain(ctx, { maxSteps: 3 }))
    return true;
  ctx.log("warn", `bronze_tree: ${stage}后未能关闭体力面板回到主界面`);
  return false;
}
function parseExchangeAp(ctx) {
  try {
    const text = ctx.ocrLines(TREE_ROI.apCostRow).map((l) => l.text).join(" ").replace(/\s+/g, "");
    const m = text.match(/(\d+)行动力\/所持(\d+)/);
    if (!m)
      return null;
    const need = Number.parseInt(m[1], 10);
    const have = Number.parseInt(m[2], 10);
    if (!Number.isFinite(need) || !Number.isFinite(have))
      return null;
    return { need, have };
  } catch {
    return null;
  }
}
function cancelDialogAndClose(ctx, stage) {
  const cancelHit = ctx.match(TREE_TMPL.exchangeCancel, TREE_TH.ui, TREE_ROI.exchangeCancel);
  if (cancelHit) {
    ctx.tapHit(cancelHit);
    ctx.sleep(600);
    ctx.refresh();
  }
  closePanelAndReturnMain(ctx, stage);
}
function runBronzeTree(ctx, dryRun = false) {
  ctx.log("info", `bronze_tree: 开始种树存体力 (dry_run=${dryRun})`);
  ctx.refresh();
  if (!isMainInterface(ctx)) {
    dismissSafePopups(ctx, { maxSteps: 3, allowConfirmYes: false });
    if (!returnToMain(ctx, { maxSteps: 4 })) {
      ctx.log("error", "bronze_tree: 未能回到主界面（fail-closed）");
      return { ok: false, outcome: "failed", reason: "not_on_main" };
    }
  }
  const plusHit = ctx.match(TREE_TMPL.apPlus, TREE_TH.ui, TREE_ROI.apPlus);
  if (!plusHit) {
    ctx.log("error", "bronze_tree: 未识别到主界面体力「+」按钮（待阶段2实拍模板 tree/ap_plus）");
    return { ok: false, outcome: "failed", reason: "missing_ap_plus_template" };
  }
  ctx.tapHit(plusHit);
  ctx.sleep(900);
  ctx.refresh();
  if (handleNetworkError(ctx))
    ctx.refresh();
  const saplingHit = ctx.match(TREE_TMPL.saplingIcon, TREE_TH.ui, TREE_ROI.sapling);
  if (!saplingHit) {
    ctx.log("error", "bronze_tree: 体力界面未识别到「兑换青铜树苗」按钮（fail-closed）");
    return { ok: false, outcome: "failed", reason: "missing_sapling_template" };
  }
  ctx.tapHit(saplingHit);
  ctx.sleep(900);
  ctx.refresh();
  const titleHit = ctx.match(TREE_TMPL.exchangeTitle, TREE_TH.confirm, TREE_ROI.exchangeTitle);
  if (!titleHit) {
    ctx.log("info", "bronze_tree: 未打开「青铜果实」兑换弹窗（可能当前无可兑换青铜果实），安全关闭");
    closePanelAndReturnMain(ctx, "无可兑换青铜果实");
    return { ok: true, outcome: "none_available" };
  }
  if (dryRun) {
    ctx.log("info", "bronze_tree: dry_run=true，已确认打开「青铜果实」兑换弹窗，安全取消");
    cancelDialogAndClose(ctx, "dry_run 取消兑换");
    return { ok: true, outcome: "exchanged" };
  }
  const apInfo = parseExchangeAp(ctx);
  if (apInfo && apInfo.have < apInfo.need) {
    ctx.log("info", `bronze_tree: 当前自然体力不足以兑换青铜果实 (${apInfo.have}/${apInfo.need})，取消并跳过`);
    cancelDialogAndClose(ctx, "体力不足无需兑换");
    return { ok: true, outcome: "none_available" };
  }
  const maxBtn = ctx.match(TREE_TMPL.qtyMax, TREE_TH.ui, TREE_ROI.qtyPanel);
  if (maxBtn) {
    ctx.tapHit(maxBtn);
    ctx.sleep(350);
  }
  for (let i = 0;i < 10 && !ctx.cancelled(); i++) {
    ctx.refresh();
    const plus = ctx.match(TREE_TMPL.qtyPlus, TREE_TH.ui, TREE_ROI.qtyPanel);
    if (!plus)
      break;
    const before = ctx.imageFingerprint(TREE_ROI.qtyPanel);
    ctx.tapHit(plus);
    ctx.sleep(250);
    ctx.refresh();
    if (ctx.imageFingerprint(TREE_ROI.qtyPanel) === before)
      break;
  }
  if (!ctx.match(TREE_TMPL.exchangeTitle, TREE_TH.confirm, TREE_ROI.exchangeTitle)) {
    ctx.log("error", "bronze_tree: 兑换前标题复核失败，fail-closed");
    return { ok: false, outcome: "failed", reason: "exchange_title_unverified" };
  }
  const confirmHit = ctx.match(TREE_TMPL.exchangeConfirm, TREE_TH.confirm, TREE_ROI.exchangeConfirm);
  if (!confirmHit) {
    ctx.log("error", "bronze_tree: 未识别到青铜果实「交换」按钮，fail-closed");
    return { ok: false, outcome: "failed", reason: "missing_exchange_confirm" };
  }
  ctx.tapHit(confirmHit);
  ctx.sleep(1000);
  ctx.refresh();
  dismissSafePopups(ctx, { maxSteps: 4, allowConfirmYes: false });
  closePanelAndReturnMain(ctx, "青铜果实兑换完成");
  ctx.log("info", "bronze_tree: 青铜果实兑换完成");
  return { ok: true, outcome: "exchanged" };
}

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
function asStr(v, def) {
  return typeof v === "string" ? v : def;
}
function asNonEmptyStr(v, def) {
  return typeof v === "string" && v !== "" ? v : def;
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
function computeReliefBatches(freeSlots, targetFreeSlots, maxBatches, perBatch = CRAFT_ESSENCE_RULES.perBatchFreedEstimate) {
  const gap = Math.max(0, targetFreeSlots - freeSlots);
  if (gap <= 0 || maxBatches <= 0)
    return 0;
  const per = perBatch > 0 ? perBatch : 19;
  return clamp(Math.ceil(gap / per), 0, maxBatches);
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
function isScrollbarAtBottom(ctx, opts) {
  const o = resolve(opts);
  return ctx.match(FGO_SCROLLBAR_BOTTOM_TEMPLATE, o.threshold, o.bottomTipRoi) !== null;
}
function findScrollbarThumb(ctx, opts, preferBottom = false) {
  const o = resolve(opts);
  const first = preferBottom ? FGO_SCROLLBAR_BOTTOM_TEMPLATE : FGO_SCROLLBAR_TOP_TEMPLATE;
  const second = preferBottom ? FGO_SCROLLBAR_TOP_TEMPLATE : FGO_SCROLLBAR_BOTTOM_TEMPLATE;
  return ctx.match(first, o.threshold, o.trackRoi) || ctx.match(second, o.threshold, o.trackRoi);
}
function getScrollbarThumbPos(ctx, opts) {
  const o = resolve(opts);
  const top = ctx.match(FGO_SCROLLBAR_TOP_TEMPLATE, o.threshold, o.trackRoi);
  const bottom = ctx.match(FGO_SCROLLBAR_BOTTOM_TEMPLATE, o.threshold, o.trackRoi);
  if (!top && !bottom)
    return null;
  const x = top ? top.x : bottom.x;
  const centerY = top && bottom && bottom.y >= top.y ? (top.y + bottom.y) / 2 : top ? top.y : bottom.y;
  const trackTop = o.topTipRoi.y;
  const trackBottom = o.bottomTipRoi.y + o.bottomTipRoi.h;
  const span = Math.max(1, trackBottom - trackTop);
  const ratio = Math.max(0, Math.min(1, (centerY - trackTop) / span));
  return { x, centerY, ratio };
}
function jumpScrollbarToRatio(ctx, ratio, opts) {
  const o = resolve(opts);
  const trackTop = o.topTipRoi.y;
  const trackBottom = o.bottomTipRoi.y + o.bottomTipRoi.h;
  const clamped = Math.max(0, Math.min(1, ratio));
  const rawY = trackTop + clamped * Math.max(1, trackBottom - trackTop);
  const targetY = Math.round(Math.max(trackTop + 10, Math.min(trackBottom - 10, rawY)));
  let moved = false;
  for (let i = 0;i < 2; i++) {
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    ctx.refresh();
    if (o.shouldContinue && !o.shouldContinue())
      return false;
    const cur = getScrollbarThumbPos(ctx, o);
    if (!cur)
      return moved;
    if (Math.abs(cur.centerY - targetY) <= 28)
      return true;
    ctx.swipe(cur.x / 1280, cur.centerY / 720, cur.x / 1280, targetY / 720, o.swipeMs, o.holdMs);
    moved = true;
    ctx.sleep(o.settleMs);
  }
  ctx.refresh();
  return moved;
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

// games/fgo/flows/_shared/list_nav.ts
function swipePoints(ctx, a, b, ms, holdMs) {
  if (holdMs !== undefined) {
    ctx.swipe(a.x / 1280, a.y / 720, b.x / 1280, b.y / 720, ms, holdMs);
  } else {
    ctx.swipe(a.x / 1280, a.y / 720, b.x / 1280, b.y / 720, ms);
  }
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

// games/fgo/flows/_shared/collection_nav.ts
var R = {
  menu: { x: 1089, y: 599, w: 191, h: 86 },
  formation: { x: 185, y: 521, w: 235, h: 178 },
  servantEntry: { x: 640, y: 67, w: 598, h: 526 },
  iconSmall: { x: 2, y: 598, w: 110, h: 122 },
  iconScaleBtn: { x: 19, y: 670, w: 11, h: 10 },
  filterToggle: { x: 972, y: 122, w: 19, h: 10 },
  filterBtnSearch: { x: 800, y: 80, w: 300, h: 110 },
  filterPanelTop: { x: 1135, y: 99, w: 1, h: 1 },
  filterBottomBar: { x: 0, y: 590, w: 1280, h: 100 },
  listResetBtn: { x: 1231, y: 186, w: 21, h: 6 },
  equipTab: { x: 269, y: 118, w: 46, h: 21 },
  equipTabRoi: { x: 202, y: 98, w: 168, h: 61 },
  servantTab: { x: 81, y: 118, w: 46, h: 21 },
  servantTabRoi: { x: 14, y: 98, w: 168, h: 61 },
  closeBtn: { x: 8, y: 8, w: 262, h: 68 },
  listRegion: { x: 70, y: 165, w: 1160, h: 530 }
};
var INV_TAB_COUNT_ROIS = {
  servant: { x: 14, y: 126, w: 168, h: 32 },
  equip: { x: 202, y: 126, w: 168, h: 32 }
};
var TH2 = {
  template: 0.14,
  menu: 0.03,
  formation: 0.05,
  servantEntry: 0.03,
  panelButton: 0.05,
  filterActive: 0.01,
  filterBlue: 0.03
};
function refreshOk(ctx) {
  try {
    ctx.refresh();
    return true;
  } catch (e) {
    return false;
  }
}
function smallIconsVisible(ctx) {
  return ctx.match("inventory/icon_scale_small", TH2.template, R.iconSmall) !== null;
}
function enterServantList(ctx) {
  const start = Date.now();
  let entered = false;
  while (!ctx.cancelled()) {
    if (Date.now() - start > 20000) {
      ctx.log("error", "进入灵基一览超时（已进入但缩放未确认），保留现场");
      return false;
    }
    if (!refreshOk(ctx))
      return false;
    if (smallIconsVisible(ctx))
      return true;
    if (entered) {
      ctx.tapRoi(R.iconScaleBtn);
      ctx.sleep(1000);
      continue;
    }
    const formHit = ctx.match("inventory/formation", TH2.formation, R.formation);
    if (formHit) {
      ctx.tapHit(formHit);
      ctx.sleep(1000);
      continue;
    }
    const entryHit = ctx.match("inventory/servant_list_entry", TH2.servantEntry, R.servantEntry);
    if (entryHit) {
      ctx.tapHit(entryHit);
      entered = true;
      ctx.sleep(1500);
      continue;
    }
    const menuHit = ctx.match("inventory/menu", TH2.menu, R.menu);
    if (menuHit) {
      ctx.tapHit(menuHit);
      ctx.sleep(1000);
      continue;
    }
    if (isMainInterface(ctx) && !entered) {
      ctx.log("warn", "主界面未识别到 MENU 抽屉，无法进入灵基一览");
      return false;
    }
    if (Date.now() - start > 20000) {
      ctx.log("error", "进入灵基一览超时，保留现场");
      return false;
    }
    ctx.sleep(500);
  }
  return false;
}
function closeServantList(ctx) {
  if (!refreshOk(ctx) || !smallIconsVisible(ctx))
    return false;
  ctx.tapRoi(R.closeBtn);
  ctx.sleep(1200);
  return refreshOk(ctx);
}
function equipTabSelected(ctx) {
  const c = ctx.avgColor(R.equipTabRoi);
  ctx.log("debug", "礼装页签均色 r=" + Math.round(c.r) + " g=" + Math.round(c.g) + " b=" + Math.round(c.b));
  return c.r > 140 && c.r - c.b > 35;
}
function switchToEquipPage(ctx) {
  if (!smallIconsVisible(ctx))
    return false;
  for (let i = 0;i < 12; i++) {
    if (ctx.cancelled())
      return false;
    ctx.tapRoi(R.equipTab);
    ctx.sleep(1200);
    if (!refreshOk(ctx))
      return false;
    if (smallIconsVisible(ctx) && equipTabSelected(ctx))
      return true;
  }
  ctx.log("error", "未能切换到礼装仓库页，保留现场");
  return false;
}

// games/fgo/flows/_shared/equip_capacity.ts
function refreshOk2(ctx) {
  try {
    ctx.refresh();
    return true;
  } catch (_e) {
    return false;
  }
}
function parseCapacityFraction(raw) {
  const s = String(raw ?? "").normalize("NFKC").replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 65296 + 48)).replace(/[，、\s]+/g, "");
  const m = s.match(/(\d{1,3}(?:,\d{3})+|\d+)\/(\d{1,3}(?:,\d{3})+|\d+)/);
  if (!m)
    return null;
  const used = parseInt(m[1].replace(/,/g, ""), 10);
  const cap = parseInt(m[2].replace(/,/g, ""), 10);
  if (!isFinite(used) || !isFinite(cap) || cap <= 0 || used < 0 || used > cap)
    return null;
  return { used, cap };
}
function readEquipTabCount(ctx) {
  if (!refreshOk2(ctx) || !smallIconsVisible(ctx))
    return null;
  for (let i = 0;i < 4; i++) {
    try {
      const txt = ctx.ocr(INV_TAB_COUNT_ROIS.equip);
      const pair = parseCapacityFraction(txt);
      ctx.log("debug", "礼装容量 OCR=" + JSON.stringify(txt) + " => " + (pair ? pair.used + "/" + pair.cap : "未解析"));
      if (pair)
        return { used: pair.used, cap: pair.cap, free: pair.cap - pair.used };
    } catch (_e) {}
    ctx.sleep(180);
    if (!refreshOk2(ctx))
      return null;
  }
  return null;
}
function probeEquipCapacity(ctx) {
  if (!refreshOk2(ctx))
    return null;
  if (!isMainInterface(ctx)) {
    if (!returnToMain(ctx, { maxSteps: 6, stepSleepMs: 900, refresh: () => refreshOk2(ctx) })) {
      ctx.log("warn", "equip_capacity: 未能回到主界面，跳过容量探测");
      return null;
    }
  }
  if (!enterServantList(ctx)) {
    ctx.log("warn", "equip_capacity: 未能进入灵基一览，跳过容量探测");
    returnToMain(ctx, { maxSteps: 4, stepSleepMs: 900, refresh: () => refreshOk2(ctx) });
    return null;
  }
  let cap = null;
  if (switchToEquipPage(ctx)) {
    cap = readEquipTabCount(ctx);
  } else {
    ctx.log("warn", "equip_capacity: 未能切换到礼装页签");
  }
  if (smallIconsVisible(ctx))
    closeServantList(ctx);
  if (!isMainInterface(ctx)) {
    returnToMain(ctx, { maxSteps: 6, stepSleepMs: 900, refresh: () => refreshOk2(ctx) });
  }
  if (cap) {
    ctx.log("info", `equip_capacity: 礼装栏位 ${cap.used}/${cap.cap}（空闲 ${cap.free}）`);
  }
  return cap;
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
function refreshOk3(ctx) {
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
    if (!refreshOk3(ctx))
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
  if (!refreshOk3(ctx))
    throw new Error("刷新画面失败");
  if (isAnyCraftPage(ctx))
    return;
  const deadline = Date.now() + 90000;
  let menuTappedAt = 0;
  for (;; ) {
    check(ctx);
    if (!refreshOk3(ctx))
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
  if (!refreshOk3(ctx))
    return false;
  if (ctx.match("inventory/icon_scale_small", 0.06, X.zoom))
    return true;
  if (!ensureFinestList(ctx))
    return false;
  refreshOk3(ctx);
  return ctx.match("inventory/icon_scale_small", 0.06, X.zoom) !== null;
}
function scrollCraftListTop(ctx) {
  if (!refreshOk3(ctx))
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
    refreshOk3(ctx);
  }
  ctx.log("warn", "craft_essence: 列表滚动条回顶未确认，回退内容滑动");
  for (let i = 0;i < 4; i++) {
    check(ctx);
    if (isScrollbarAtTop(ctx, X.listScroll))
      return true;
    ctx.swipe(600 / 1280, 250 / 720, 600 / 1280, 600 / 720, 350);
    ctx.sleep(400);
    refreshOk3(ctx);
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
  if (!refreshOk3(ctx))
    return false;
  return ctx.diffRatio(before, X.listRegion) >= 0.06;
}
function filterPanelOpen(ctx) {
  return ctx.match(CRAFT_ESSENCE_TMPL.filterDecide, 0.08, CRAFT_ESSENCE_ROI.filterDecide) !== null && ctx.match(CRAFT_ESSENCE_TMPL.filterReset, 0.08, CRAFT_ESSENCE_ROI.filterReset) !== null;
}
function openFilterPanel(ctx) {
  if (!refreshOk3(ctx))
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
  refreshOk3(ctx);
  return true;
}
function scrollFilterPanelTop(ctx) {
  if (!refreshOk3(ctx))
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
    if (!refreshOk3(ctx))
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
    refreshOk3(ctx);
    if (ctx.match(onTpl, CRAFT_ESSENCE_TH.starOn, onRoi) && ctx.match(offTpl, CRAFT_ESSENCE_TH.starOff, offRoi) === null)
      return true;
    const off = ctx.match(offTpl, CRAFT_ESSENCE_TH.starOff, offRoi);
    if (!off) {
      ctx.sleep(250);
      continue;
    }
    ctx.tapHit(off);
    ctx.sleep(550);
    refreshOk3(ctx);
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
  refreshOk3(ctx);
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
  if (!refreshOk3(ctx) || !isBaseOrMaterialList(ctx))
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
      refreshOk3(ctx);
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
    if (!refreshOk3(ctx))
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
    if (!refreshOk3(ctx))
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
  refreshOk3(ctx);
  longPressAt(ctx, cx, cy, 1500);
  if (!waitDetailOpen(ctx, 4500))
    return null;
  ctx.sleep(180);
  if (!refreshOk3(ctx))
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
  refreshOk3(ctx);
  longPressAt(ctx, 190, 320, 1500);
  if (!waitDetailOpen(ctx, 5000))
    throw new Error("长按当前底卡未打开详情");
  ctx.sleep(180);
  if (!refreshOk3(ctx))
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
  refreshOk3(ctx);
  if (isMaterialListPage(ctx)) {
    closeMaterialList(ctx);
    refreshOk3(ctx);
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
    if (!refreshOk3(ctx))
      return null;
  }
  return null;
}
function clearSelectedPageMaterials(ctx) {
  if (!refreshOk3(ctx))
    return false;
  for (let attempt = 0;attempt < 4; attempt++) {
    check(ctx);
    if (!refreshOk3(ctx))
      return false;
    const cb = ctx.match(CRAFT_ESSENCE_TMPL.clearBtn, CRAFT_ESSENCE_TH.clearBtn, CRAFT_ESSENCE_ROI.clearBtn);
    if (cb) {
      ctx.tapHit(cb);
      ctx.sleep(750);
      refreshOk3(ctx);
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
  refreshOk3(ctx);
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
  refreshOk3(ctx);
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
        if (!refreshOk3(ctx))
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
    refreshOk3(ctx);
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
    if (!refreshOk3(ctx))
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
    if (!refreshOk3(ctx))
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
  refreshOk3(ctx);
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
    refreshOk3(ctx);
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
    refreshOk3(ctx);
    if (!ctx.match(CRAFT_ESSENCE_TMPL.autoToggleOn, CRAFT_ESSENCE_TH.autoToggle, CRAFT_ESSENCE_ROI.autoToggle))
      throw new Error("推荐弹窗自动配置未能切换为开");
  }
  refreshOk3(ctx);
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
    if (!refreshOk3(ctx))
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
      refreshOk3(ctx);
      if (ctx.match(CRAFT_ESSENCE_TMPL.recommendClose, CRAFT_ESSENCE_TH.recommendClose, CRAFT_ESSENCE_ROI.recommendClose) === null)
        return;
    }
  }
  throw new Error("推荐选择弹窗未能关闭");
}
function runRecommendAutoFill(ctx, profile) {
  if (!refreshOk3(ctx) || !isCraftSelectedPage(ctx))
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
    refreshOk3(ctx);
    const exec = ctx.match(CRAFT_ESSENCE_TMPL.recommendExecute, CRAFT_ESSENCE_TH.recommendExecute, CRAFT_ESSENCE_ROI.recommendExecute);
    if (!exec)
      throw new Error("推荐弹窗未命中执行按钮");
    ctx.tapHit(exec);
    ctx.sleep(800);
    const deadline = Date.now() + 7000;
    for (;; ) {
      check(ctx);
      if (!refreshOk3(ctx))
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
        refreshOk3(ctx);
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
    refreshOk3(ctx);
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
      refreshOk3(ctx);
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
    if (!refreshOk3(ctx))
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
  if (!refreshOk3(ctx) || !isCraftSelectedPage(ctx))
    throw new Error("提交强化前不在已选底卡强化页");
  let up = ctx.match(CRAFT_ESSENCE_TMPL.upgradeBtn, CRAFT_ESSENCE_TH.upgradeBtn, CRAFT_ESSENCE_ROI.upgradeBtn);
  for (let t = 0;!up && t < 8; t++) {
    ctx.sleep(200);
    if (!refreshOk3(ctx))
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
    if (!refreshOk3(ctx))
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
  refreshOk3(ctx);
  longPressAt(ctx, 190, 320, 1500);
  if (!waitDetailOpen(ctx, 5000))
    throw new Error("锁定保护：长按当前底卡未打开详情");
  ctx.sleep(180);
  if (!refreshOk3(ctx))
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
    if (!refreshOk3(ctx))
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
  refreshOk3(ctx);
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
  if (!refreshOk3(ctx) || !isCraftSelectedPage(ctx))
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
  if (!refreshOk3(ctx) || !isCraftSelectedPage(ctx))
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
  refreshOk3(ctx);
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
  if (!refreshOk3(ctx) || !isCraftSelectedPage(ctx))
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
  if (!refreshOk3(ctx) || !isCraftSelectedPage(ctx))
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
    if (!refreshOk3(ctx))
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
    returnToMain(ctx, { maxSteps: 10, stepSleepMs: 900, refresh: () => refreshOk3(ctx) });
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
function runSpaceReliefIfNeeded(ctx, cfg) {
  const before = probeEquipCapacity(ctx);
  if (!before) {
    return { attempted: false, ok: false, reason: "capacity_probe_failed", batches: 0, committedQp: 0 };
  }
  if (before.free > cfg.triggerFreeSlots) {
    ctx.log("info", `daily_craft: 礼装空闲 ${before.free} > 触发阈值 ${cfg.triggerFreeSlots}，无需搓丸子`);
    return { attempted: false, ok: true, reason: "free_slots_above_trigger", before, batches: 0, committedQp: 0 };
  }
  const batches = computeReliefBatches(before.free, cfg.targetFreeSlots, cfg.maxBatches);
  if (batches <= 0) {
    return { attempted: false, ok: true, reason: "target_already_met", before, batches: 0, committedQp: 0 };
  }
  ctx.log("info", `daily_craft: 礼装空闲 ${before.free}/${before.cap} ≤ ${cfg.triggerFreeSlots}，触发搓丸子清理 → 目标空闲 ${cfg.targetFreeSlots}，计划 ${batches} 批，QP 预算 ${cfg.maxQp}`);
  const opts = {
    mode: "fast",
    ballStar: 1,
    targetLevel: 50,
    maxRounds: batches,
    maxBatches: batches,
    maxQp: cfg.maxQp,
    buildBase: true,
    eat3: false,
    eat4: false,
    dryRun: false,
    probeOnly: false,
    maxCompletedBombs: 99
  };
  const craft = runCraftEssence(ctx, opts);
  const after = probeEquipCapacity(ctx);
  if (after) {
    ctx.log("info", `daily_craft: 清理后礼装栏位 ${after.used}/${after.cap}（空闲 ${after.free}，实际释放 ${after.free - before.free} 格）`);
  } else {
    ctx.log("warn", "daily_craft: 清理后容量复测失败");
  }
  return {
    attempted: true,
    ok: craft.ok,
    reason: craft.reason ?? craft.outcome,
    before,
    after: after ?? undefined,
    batches: craft.batches,
    committedQp: craft.committedQp,
    craft
  };
}

// games/fgo/flows/_shared/daily_summon.ts
var SUMMON_ROI = {
  entry: { x: 480, y: 490, w: 340, h: 220 },
  entryWide: { x: 340, y: 440, w: 620, h: 280 },
  buttons: { x: 200, y: 460, w: 1080, h: 260 },
  title: { x: 600, y: 0, w: 300, h: 100 },
  bannerFp: { x: 260, y: 120, w: 760, h: 240 },
  storyBadge: { x: 560, y: 450, w: 200, h: 110 },
  storyBadgePill: { x: 650, y: 245, w: 280, h: 100 },
  decide: { x: 700, y: 462, w: 330, h: 179 },
  resultButtons: { x: 620, y: 600, w: 400, h: 120 },
  resultEnhance: { x: 300, y: 600, w: 320, h: 120 },
  revealSkip: { x: 560, y: 120, w: 160, h: 90 },
  back: { x: 0, y: 0, w: 300, h: 140 },
  storageFull: { x: 300, y: 180, w: 680, h: 360 },
  prevArrow: { x: 0, y: 280, w: 100, h: 140 }
};
var SUMMON_TH = {
  button: 0.05,
  entryWide: 0.08,
  title: 0.1,
  decide: 0.15,
  back: 0.05,
  storageFull: 0.08,
  prevArrow: 0.08,
  storyBadge: 0.08
};
function isSummonMain(ctx) {
  if (ctx.match("summon/back", SUMMON_TH.back, SUMMON_ROI.back) !== null)
    return false;
  return isMainInterface(ctx);
}
function isSummonPage(ctx) {
  if (ctx.match("summon/back", SUMMON_TH.back, SUMMON_ROI.back) !== null)
    return true;
  if (ctx.match("fpsummon", SUMMON_TH.title, SUMMON_ROI.title) !== null)
    return true;
  if (ctx.match("summon/story_badge", SUMMON_TH.storyBadge, SUMMON_ROI.storyBadgePill) !== null)
    return true;
  if (ctx.match("storysummon", SUMMON_TH.title, SUMMON_ROI.storyBadge) !== null)
    return true;
  if (ctx.matchAny(["summon/free_fp10", "summon/free_1", "summon/free_1_alt"], SUMMON_TH.button, SUMMON_ROI.buttons) !== null) {
    return true;
  }
  return false;
}
function isStorageFull(ctx) {
  return ctx.match("giftbox/礼物盒已满提示", SUMMON_TH.storageFull, SUMMON_ROI.storageFull) !== null;
}
function isEquipStorageFull(ctx) {
  return ctx.match("grand/ce_full_title", 0.06, { x: 400, y: 120, w: 480, h: 100 }) !== null;
}
function dismissStorageFullPopup(ctx) {
  const center = { x: 450, y: 480, w: 380, h: 200 };
  const close = ctx.match("enhance/close_btn", 0.08, center) || ctx.match("popup/close_text", 0.15, center) || ctx.match("enhance/close_btn", 0.08, SUMMON_ROI.storageFull) || ctx.match("popup/close_text", 0.15, SUMMON_ROI.storageFull);
  if (!close)
    return false;
  ctx.tapHit(close);
  ctx.sleep(700);
  return true;
}
function stopForStorageFull(ctx, draws) {
  ctx.log("warn", "daily_summon: 检测到仓库/礼物盒/礼装满提示，关闭弹窗并返回主界面（storage_full）");
  if (isEquipStorageFull(ctx) || isStorageFull(ctx))
    dismissStorageFullPopup(ctx);
  returnFromSummonToMain(ctx, 8);
  return {
    ok: false,
    outcome: "failed",
    fpDraws: draws.fpDraws,
    singleDraws: draws.singleDraws,
    bannersScanned: draws.bannersScanned,
    reason: "storage_full"
  };
}
function waitMain(ctx, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.refresh();
    if (isSummonMain(ctx))
      return true;
    if (handleNetworkError(ctx))
      continue;
    ctx.sleep(300);
  }
  return false;
}
function isResultPage(ctx) {
  if (ctx.match("summon/result", SUMMON_TH.button, SUMMON_ROI.resultEnhance) !== null)
    return true;
  if (ctx.matchAny(["fpcontinue", "summonfinish"], SUMMON_TH.button, SUMMON_ROI.resultButtons) !== null)
    return true;
  return false;
}
function returnFromSummonToMain(ctx, maxSteps = 10) {
  for (let i = 0;i < maxSteps && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (isSummonMain(ctx))
      return true;
    if (handleNetworkError(ctx))
      continue;
    const back = ctx.match("summon/back", SUMMON_TH.back, SUMMON_ROI.back);
    if (back) {
      ctx.tapHit(back);
      ctx.sleep(1000);
      continue;
    }
    ctx.sleep(400);
  }
  ctx.refresh();
  return isSummonMain(ctx);
}
function openSummonPage(ctx) {
  ctx.refresh();
  if (!isSummonMain(ctx)) {
    if (!returnFromSummonToMain(ctx, 6) && !waitMain(ctx, 8000)) {
      ctx.log("error", "daily_summon: 未能回到主界面（fail-closed）");
      return false;
    }
  }
  const menuHit = ctx.match("menu", SCREEN_TH.menu, SCREEN_ROI.mainMenu) || ctx.match("menu_cn", SCREEN_TH.menu, SCREEN_ROI.mainMenu);
  if (!menuHit) {
    ctx.log("error", "daily_summon: 主界面 MENU 未识别");
    return false;
  }
  ctx.tapHit(menuHit);
  ctx.sleep(1000);
  let entry = null;
  for (let attempt = 0;attempt < 2 && !entry && !ctx.cancelled(); attempt++) {
    if (attempt > 0) {
      ctx.refresh();
      const again = ctx.match("menu", SCREEN_TH.menu, SCREEN_ROI.mainMenu) || ctx.match("menu_cn", SCREEN_TH.menu, SCREEN_ROI.mainMenu);
      if (again)
        ctx.tapHit(again);
      ctx.sleep(1000);
    }
    for (let t = 0;t < 10 && !entry && !ctx.cancelled(); t++) {
      ctx.refresh();
      entry = ctx.match("summon/entry", SUMMON_TH.button, SUMMON_ROI.entry) || ctx.match("summon/entry", SUMMON_TH.entryWide, SUMMON_ROI.entryWide);
      if (!entry)
        ctx.sleep(350);
    }
  }
  if (!entry) {
    ctx.log("error", "daily_summon: MENU 抽屉未识别到召唤入口");
    return false;
  }
  ctx.tapHit(entry);
  const summonDeadline = Date.now() + 8000;
  while (!ctx.cancelled()) {
    ctx.sleep(500);
    ctx.refresh();
    if (isSummonPage(ctx))
      return true;
    if (handleNetworkError(ctx))
      continue;
    if (Date.now() >= summonDeadline)
      break;
  }
  ctx.log("error", "daily_summon: 点击召唤入口后未确认到召唤页");
  return false;
}
function returnToCurrentBanner(ctx) {
  for (let i = 0;i < 8 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (handleNetworkError(ctx))
      continue;
    if (isStorageFull(ctx) || isEquipStorageFull(ctx)) {
      ctx.log("warn", "daily_summon: 返回卡池时检测到持有上限提示，关闭弹窗后返回 storage_full");
      dismissStorageFullPopup(ctx);
      returnFromSummonToMain(ctx, 8);
      return "storage_full";
    }
    const onBanner = ctx.match("summon/prev_arrow", SUMMON_TH.prevArrow, SUMMON_ROI.prevArrow) !== null;
    if (onBanner && !isResultPage(ctx)) {
      return "ok";
    }
    const back = ctx.match("summon/back", SUMMON_TH.back, SUMMON_ROI.back);
    if (back) {
      ctx.tapHit(back);
      ctx.sleep(1000);
      continue;
    }
    ctx.sleep(400);
  }
  ctx.refresh();
  const ok = ctx.match("summon/prev_arrow", SUMMON_TH.prevArrow, SUMMON_ROI.prevArrow) !== null && !isResultPage(ctx);
  return ok ? "ok" : "failed";
}
function confirmAndWaitResult(ctx) {
  let decided = 0;
  let elapsed = 0;
  const startMs = Date.now();
  const deadline = startMs + 45000;
  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.refresh();
    if (handleNetworkError(ctx))
      continue;
    if (isStorageFull(ctx) || isEquipStorageFull(ctx))
      return "storage_full";
    if (isResultPage(ctx))
      return "result";
    if (isSummonMain(ctx))
      return "main";
    if (decided < 8) {
      const decide = ctx.match("summon/decide", SUMMON_TH.decide, SUMMON_ROI.decide);
      if (decide) {
        ctx.tapHit(decide);
        decided++;
        ctx.sleep(1200);
        continue;
      }
    }
    elapsed = Date.now() - startMs;
    const onBanner = ctx.match("summon/prev_arrow", SUMMON_TH.prevArrow, SUMMON_ROI.prevArrow) !== null || ctx.match("summon/back", SUMMON_TH.back, SUMMON_ROI.back) !== null;
    if (!onBanner && (decided > 0 || elapsed >= 2500)) {
      ctx.tapRoi(SUMMON_ROI.revealSkip);
      ctx.sleep(650);
      continue;
    }
    ctx.sleep(400);
  }
  return "timeout";
}
function findEligibleFreeButton(ctx, drawFreeFp, drawFreeSingle) {
  if (drawFreeFp) {
    const fp = ctx.match("summon/free_fp10", SUMMON_TH.button, SUMMON_ROI.buttons);
    if (fp)
      return { kind: "fp", hit: fp };
  }
  if (drawFreeSingle) {
    const single = ctx.matchAny(["summon/free_1", "summon/free_1_alt"], SUMMON_TH.button, SUMMON_ROI.buttons);
    if (single)
      return { kind: "single", hit: single };
  }
  return null;
}
function runAllDailyFreeSummons(ctx, opts) {
  const drawFreeFp = opts?.drawFreeFp ?? true;
  const drawFreeSingle = opts?.drawFreeSingle ?? true;
  const maxBanners = Math.max(1, opts?.maxBanners ?? 15);
  const maxPerBanner = Math.max(1, opts?.maxDrawsPerBanner ?? 10);
  const maxTotal = Math.max(1, opts?.maxTotalDraws ?? 30);
  if (!drawFreeFp && !drawFreeSingle) {
    return { ok: true, outcome: "skipped", fpDraws: 0, singleDraws: 0, bannersScanned: 0 };
  }
  ctx.log("info", `daily_summon: 开始全卡池免费扫描 (fp=${drawFreeFp}, single=${drawFreeSingle}, maxBanners=${maxBanners})`);
  if (!openSummonPage(ctx)) {
    return {
      ok: false,
      outcome: "failed",
      fpDraws: 0,
      singleDraws: 0,
      bannersScanned: 0,
      reason: "open_summon_page_failed"
    };
  }
  let fpDraws = 0;
  let singleDraws = 0;
  let bannersScanned = 0;
  let emptyStreak = 0;
  let startFp = "";
  let drewThisBanner = false;
  while (!ctx.cancelled() && bannersScanned < maxBanners * 2 && fpDraws + singleDraws < maxTotal) {
    ctx.refresh();
    if (handleNetworkError(ctx))
      continue;
    if (isStorageFull(ctx) || isEquipStorageFull(ctx)) {
      return stopForStorageFull(ctx, { fpDraws, singleDraws, bannersScanned });
    }
    if (!isSummonPage(ctx)) {
      ctx.log("error", "daily_summon: 巡检卡池时离开召唤页，fail-closed");
      return {
        ok: false,
        outcome: "failed",
        fpDraws,
        singleDraws,
        bannersScanned,
        reason: "left_summon_page"
      };
    }
    const bannerHash = ctx.imageFingerprint(SUMMON_ROI.bannerFp);
    if (!startFp)
      startFp = bannerHash;
    let bannerDraws = 0;
    drewThisBanner = false;
    while (!ctx.cancelled() && bannerDraws < maxPerBanner && fpDraws + singleDraws < maxTotal) {
      const found = findEligibleFreeButton(ctx, drawFreeFp, drawFreeSingle);
      if (!found)
        break;
      ctx.log("info", `daily_summon: 命中免费${found.kind === "fp" ? "10连" : "1抽"} (${found.hit.name})`);
      ctx.tapHit(found.hit);
      ctx.sleep(1000);
      const res = confirmAndWaitResult(ctx);
      if (res === "storage_full") {
        return stopForStorageFull(ctx, { fpDraws, singleDraws, bannersScanned });
      }
      if (res === "timeout") {
        ctx.log("error", "daily_summon: 等待抽卡结果超时");
        return {
          ok: false,
          outcome: "failed",
          fpDraws,
          singleDraws,
          bannersScanned,
          reason: "draw_timeout"
        };
      }
      if (found.kind === "fp")
        fpDraws++;
      else
        singleDraws++;
      bannerDraws++;
      drewThisBanner = true;
      if (res === "main") {
        if (!openSummonPage(ctx)) {
          return {
            ok: false,
            outcome: "failed",
            fpDraws,
            singleDraws,
            bannersScanned,
            reason: "reopen_summon_failed"
          };
        }
        break;
      }
      const bannerRet = returnToCurrentBanner(ctx);
      if (bannerRet === "storage_full") {
        return {
          ok: false,
          outcome: "failed",
          fpDraws,
          singleDraws,
          bannersScanned,
          reason: "storage_full"
        };
      }
      if (bannerRet !== "ok") {
        return {
          ok: false,
          outcome: "failed",
          fpDraws,
          singleDraws,
          bannersScanned,
          reason: "return_banner_failed"
        };
      }
      ctx.refresh();
    }
    bannersScanned++;
    if (drewThisBanner) {
      emptyStreak = 0;
    } else {
      emptyStreak++;
    }
    if (ctx.match("summon/story_badge", SUMMON_TH.storyBadge, SUMMON_ROI.storyBadgePill) !== null) {
      ctx.log("info", `daily_summon: 已识别到剧情召唤并完成检查，停止向左切换（扫描 ${bannersScanned} 页，免费10连 ${fpDraws} 次，免费1抽 ${singleDraws} 次）`);
      break;
    }
    if (emptyStreak >= maxBanners || bannersScanned >= 3 && !drewThisBanner && emptyStreak >= 2 && bannerHash === startFp) {
      ctx.log("info", `daily_summon: 卡池巡检完成（扫描 ${bannersScanned} 页，免费10连 ${fpDraws} 次，免费1抽 ${singleDraws} 次）`);
      break;
    }
    let arrow = null;
    for (let t = 0;t < 6 && !arrow && !ctx.cancelled(); t++) {
      if (t > 0) {
        ctx.sleep(350);
        ctx.refresh();
      }
      arrow = ctx.match("summon/prev_arrow", SUMMON_TH.prevArrow, SUMMON_ROI.prevArrow);
    }
    if (!arrow) {
      ctx.log("error", "daily_summon: 未识别到左侧切卡池箭头 summon/prev_arrow，fail-closed");
      return {
        ok: false,
        outcome: "failed",
        fpDraws,
        singleDraws,
        bannersScanned,
        reason: "prev_arrow_missing"
      };
    }
    ctx.tapHit(arrow);
    ctx.sleep(850);
  }
  const returned = returnFromSummonToMain(ctx);
  if (!returned) {
    return {
      ok: false,
      outcome: "failed",
      fpDraws,
      singleDraws,
      bannersScanned,
      reason: "return_main_failed"
    };
  }
  const total = fpDraws + singleDraws;
  return {
    ok: true,
    outcome: total > 0 ? "drawn" : "already_done",
    fpDraws,
    singleDraws,
    bannersScanned
  };
}

// games/fgo/flows/_shared/settle.ts
var SETTLE_ROI = {
  continueTitle: { x: 0, y: 0, w: 1280, h: 200 },
  continueClose: { x: 250, y: 530, w: 350, h: 120 },
  friendEnd: { x: 160, y: 570, w: 345, h: 95 },
  dialogClose: { x: 450, y: 500, w: 400, h: 150 },
  tapHint: { x: 350, y: 580, w: 580, h: 120 },
  tapHintNarrow: { x: 489, y: 600, w: 306, h: 110 },
  upTitle: { x: 470, y: 50, w: 570, h: 160 },
  lootTitle: { x: 0, y: 20, w: 900, h: 100 },
  nextStep: { x: 950, y: 580, w: 300, h: 120 },
  resultTitle: { x: 500, y: 20, w: 300, h: 100 },
  rewardTitleLeft: { x: 150, y: 40, w: 450, h: 150 },
  rewardTitleRight: { x: 680, y: 40, w: 470, h: 150 },
  skillPowerTitle: { x: 540, y: 120, w: 540, h: 120 },
  darkCheck: { x: 80, y: 80, w: 1120, h: 560 }
};
var SETTLE_TH = {
  settleTitle: 0.15,
  settleHint: 0.1,
  settleUp: 0.1,
  strictTitle: 0.02,
  loot: 0.15,
  nextStep: 0.18,
  dialogClose: 0.15,
  resultTitle: 0.08,
  rewardTitle: 0.06,
  skillPowerTitle: 0.02
};
function tapMatch(ctx, name, th, roi) {
  const h = ctx.match(name, th, roi);
  if (!h)
    return false;
  ctx.tapHit(h);
  return true;
}
function hasSettleTitle(ctx) {
  if (ctx.match("settle/result_title_text", SETTLE_TH.resultTitle, SETTLE_ROI.resultTitle))
    return true;
  if (ctx.match("settle/loot_title", SETTLE_TH.loot, SETTLE_ROI.lootTitle))
    return true;
  if (ctx.match("settle/continue_title", SETTLE_TH.settleTitle, SETTLE_ROI.continueTitle))
    return true;
  if (ctx.match("settle/quest_done_title", SETTLE_TH.strictTitle, SETTLE_ROI.rewardTitleLeft))
    return true;
  if (ctx.match("settle/reward_got_title", SETTLE_TH.strictTitle, SETTLE_ROI.rewardTitleRight))
    return true;
  if (ctx.match("settle/skill_power_up_title", SETTLE_TH.skillPowerTitle, SETTLE_ROI.skillPowerTitle))
    return true;
  if (ctx.match("settle/bond_level_up_title", SETTLE_TH.strictTitle, SETTLE_ROI.upTitle))
    return true;
  if (ctx.match("settle/level_up_title", SETTLE_TH.strictTitle, SETTLE_ROI.upTitle))
    return true;
  return false;
}
function hasSettleTapHint(ctx, isNonSettlePage) {
  if (isNonSettlePage(ctx))
    return false;
  return ctx.match("settle/tap_hint_core", SETTLE_TH.settleHint, SETTLE_ROI.tapHintNarrow) !== null;
}
function isSettleLike(ctx, isNonSettlePage) {
  if (hasSettleTapHint(ctx, isNonSettlePage))
    return true;
  if (isNonSettlePage(ctx))
    return false;
  return hasSettleTitle(ctx);
}
function advanceSettlement(ctx, opts) {
  const timeoutMs = opts.timeoutMs ?? 90000;
  const maxIdleTicks = opts.maxIdleTicks ?? 160;
  const doneLabel = opts.doneLabel ?? "目标列表";
  const deadline = Date.now() + timeoutMs;
  let idle = 0;
  let titleOnlyTicks = 0;
  while (Date.now() < deadline) {
    if (ctx.cancelled())
      throw new Error("flow cancelled");
    ctx.refresh();
    if (opts.isDonePage(ctx)) {
      ctx.log("info", "结算完成，已确认回到" + doneLabel);
      return "done";
    }
    if (opts.detectUnexpectedScreen) {
      const unexpected = opts.detectUnexpectedScreen(ctx);
      if (unexpected) {
        throw new Error("战后结算过程中出现非结算界面: " + unexpected + "（fail-closed 保留现场）");
      }
    }
    if (opts.beforeAdvance && opts.beforeAdvance(ctx) === "stop") {
      ctx.log("info", "结算推进被流程守卫停止（保留现场，不继续点击）");
      return "stopped";
    }
    const rewardBanner = ctx.match("settle/skill_power_up_title", SETTLE_TH.skillPowerTitle, SETTLE_ROI.skillPowerTitle);
    if (rewardBanner) {
      const hint = ctx.match("settle/tap_hint_core", SETTLE_TH.settleHint, SETTLE_ROI.tapHint);
      if (hint) {
        ctx.tapHit(hint);
        ctx.sleep(220);
      } else {
        ctx.tapHit(rewardBanner);
        ctx.sleep(260);
      }
      idle = 0;
      continue;
    }
    if (ctx.match("settle/continue_title", SETTLE_TH.settleTitle, SETTLE_ROI.continueTitle)) {
      if (tapMatch(ctx, "settle/continue_close", SETTLE_TH.settleTitle, SETTLE_ROI.continueClose)) {
        ctx.sleep(180);
        continue;
      }
    }
    if (tapMatch(ctx, "popup/friend_end_text", SETTLE_TH.settleHint, SETTLE_ROI.friendEnd)) {
      ctx.sleep(180);
      continue;
    }
    if (tapMatch(ctx, "settle/dialog_close", SETTLE_TH.dialogClose, SETTLE_ROI.dialogClose)) {
      ctx.sleep(150);
      continue;
    }
    if (hasSettleTapHint(ctx, opts.isNonSettlePage)) {
      if (tapMatch(ctx, "settle/tap_hint_core", SETTLE_TH.settleHint, SETTLE_ROI.tapHint)) {
        ctx.sleep(160);
        continue;
      }
    }
    const lootMatched = ctx.match("settle/loot_title", SETTLE_TH.loot, SETTLE_ROI.lootTitle) !== null;
    if (lootMatched || !opts.isNonSettlePage(ctx)) {
      if (tapMatch(ctx, "settle/next_step_text", SETTLE_TH.settleHint, SETTLE_ROI.nextStep) || tapMatch(ctx, "settle/next_step_text2", SETTLE_TH.settleHint, SETTLE_ROI.nextStep) || lootMatched && tapMatch(ctx, "settle/next_step", SETTLE_TH.nextStep, SETTLE_ROI.nextStep)) {
        ctx.sleep(180);
        continue;
      }
    }
    const up = ctx.match("settle/bond_level_up_title", SETTLE_TH.settleUp, SETTLE_ROI.upTitle) || ctx.match("settle/level_up_title", SETTLE_TH.settleUp, SETTLE_ROI.upTitle);
    if (up) {
      titleOnlyTicks += 1;
      if (titleOnlyTicks >= 4) {
        ctx.tapHit(up);
        titleOnlyTicks = 0;
        ctx.sleep(250);
        continue;
      }
    }
    const title = ctx.match("settle/result_title_text", SETTLE_TH.resultTitle, SETTLE_ROI.resultTitle) || ctx.match("settle/quest_done_title", SETTLE_TH.rewardTitle, SETTLE_ROI.rewardTitleLeft) || ctx.match("settle/reward_got_title", SETTLE_TH.rewardTitle, SETTLE_ROI.rewardTitleRight);
    if (title) {
      titleOnlyTicks += 1;
      if (titleOnlyTicks >= 8) {
        ctx.tapHit(title);
        titleOnlyTicks = 0;
        ctx.sleep(350);
        continue;
      }
    } else if (!up) {
      titleOnlyTicks = 0;
    }
    const close = findCenterClose(ctx, {
      includeContinueClose: false,
      includeLeftClose: true,
      includeConfirmText: true
    });
    if (close) {
      ctx.tapHit(close);
      ctx.sleep(300);
      continue;
    }
    if (tapConfirmYes(ctx)) {
      ctx.sleep(350);
      continue;
    }
    const frameStats = ctx.imageStats(SETTLE_ROI.darkCheck);
    if (!hasSettleTitle(ctx) && !hasSettleTapHint(ctx, opts.isNonSettlePage) && (frameStats.meanLuma < 60 || frameStats.meanLuma > 246)) {
      ctx.sleep(250);
      continue;
    }
    if (!isSettleLike(ctx, opts.isNonSettlePage)) {
      idle += 1;
      if (idle % 32 === 0) {
        ctx.log("warn", "结算等待 " + idle + " 轮无可推进证据");
      }
      if (idle >= maxIdleTicks) {
        ctx.log("warn", "结算连续 " + maxIdleTicks + " 轮无可推进证据（fail-closed 保留现场）");
        throw new Error("战后结算停滞：连续 " + maxIdleTicks + " 轮未找到可推进的结算证据");
      }
    }
    ctx.sleep(280);
  }
  throw new Error("战后结算超时，未确认返回" + doneLabel);
}

// games/fgo/flows/_shared/formation.ts
var FORMATION_ROI = {
  confirmBtn: { x: 160, y: 640, w: 125, h: 75 },
  decideBtn: { x: 1070, y: 620, w: 200, h: 95 },
  teamIndex: { x: 452, y: 34, w: 376, h: 28 },
  cancelRestore: { x: 680, y: 580, w: 340, h: 120 },
  equipConfirm: { x: 1020, y: 250, w: 230, h: 110 },
  unequip: { x: 30, y: 350, w: 1220, h: 365 },
  cost: { x: 915, y: 671, w: 154, h: 43 },
  filterToggle: { x: 972, y: 122, w: 19, h: 10 },
  filterPanelTop: { x: 1135, y: 99, w: 1, h: 1 },
  back: { x: 0, y: 0, w: 300, h: 140 },
  autoFormation: { x: 0, y: 400, w: 720, h: 320 }
};
var SERVANT_SLOTS = [
  { x: 41, y: 160, w: 187, h: 276 },
  { x: 241, y: 160, w: 187, h: 276 },
  { x: 440, y: 160, w: 187, h: 276 },
  { x: 654, y: 160, w: 187, h: 276 },
  { x: 854, y: 160, w: 187, h: 276 },
  { x: 1055, y: 160, w: 188, h: 276 }
];
var EQUIP_SLOTS = [
  { x: 41, y: 436, w: 187, h: 120 },
  { x: 241, y: 436, w: 187, h: 120 },
  { x: 440, y: 436, w: 187, h: 120 },
  { x: 654, y: 436, w: 187, h: 120 },
  { x: 854, y: 436, w: 187, h: 120 },
  { x: 1055, y: 436, w: 188, h: 120 }
];
var BTN_TH = 0.06;
var FILTER_TH = 0.14;
var SMART_SLOT = 10;
function tapHit(ctx, name, roi, th = BTN_TH) {
  const h = ctx.match(name, th, roi);
  if (!h)
    return false;
  ctx.tapHit(h);
  return true;
}
function onFormationConfirmPage(ctx) {
  return ctx.match("bond_fill/config_change", BTN_TH, FORMATION_ROI.confirmBtn) !== null;
}
function onFormationEditPage(ctx) {
  if (onFormationConfirmPage(ctx))
    return false;
  return ctx.match("bond_fill/formation_confirm", BTN_TH, FORMATION_ROI.decideBtn) !== null;
}
function getGameTeamIndex(ctx) {
  const hit = ctx.match("teamindex", 0.05, FORMATION_ROI.teamIndex);
  if (!hit)
    return null;
  return Math.trunc((hit.x - 452) / 25);
}
function teamTabRect(index) {
  const cx = 465 + 25 * Math.min(14, Math.max(0, index));
  return { x: cx - 6, y: 40, w: 12, h: 20 };
}
function switchGameTeamTab(ctx, slot) {
  const cur = getGameTeamIndex(ctx);
  if (cur !== null && cur + 1 === slot)
    return true;
  if (cur === null && !onFormationConfirmPage(ctx) && !onFormationEditPage(ctx))
    return false;
  ctx.tapRoi(teamTabRect(slot - 1));
  for (let i = 0;i < 8 && !ctx.cancelled(); i++) {
    ctx.sleep(220);
    ctx.refresh();
    const now = getGameTeamIndex(ctx);
    if (now !== null && now + 1 === slot) {
      ctx.sleep(900);
      ctx.refresh();
      const confirmed = getGameTeamIndex(ctx);
      if (confirmed !== null && confirmed + 1 === slot)
        return true;
    }
  }
  ctx.log("warn", `formation: 切换游戏编队栏 ${slot} 失败`);
  return false;
}
function parseFormationSlotId(cfg, raw) {
  const t = raw.trim();
  if (!t)
    return null;
  const n = Number.parseInt(t, 10);
  if (Number.isFinite(n) && String(n) === t && n >= 1 && n < SMART_SLOT)
    return n;
  for (const f of cfg.formations) {
    if (f.slot >= 1 && f.slot < SMART_SLOT && f.name && f.name === t)
      return f.slot;
  }
  return null;
}
function parseSupportServantId(raw) {
  const t = raw.trim();
  if (!t)
    return 0;
  const n = Number.parseInt(t, 10);
  if (!Number.isFinite(n) || n <= 0)
    return 0;
  return n;
}
function resolveFormationSupport(ctx, opts) {
  const mode = (opts?.mode ?? "").trim();
  if (!mode || mode === "builtin")
    return null;
  const cfg = loadFormationsConfig(ctx);
  if (!cfg)
    return null;
  const extractFromSlot = (slotNo) => {
    const entry = cfg.formations.find((f) => f.slot === slotNo);
    if (!entry || !Array.isArray(entry.slots))
      return null;
    const sp = entry.slots.find((s) => s && s.support === true);
    if (!sp)
      return null;
    const servantId = parseSupportServantId(sp.servant_id ?? "");
    const equipId = (sp.equip_id ?? "").trim();
    if (servantId <= 0 && !equipId)
      return null;
    return { servantId, equipId };
  };
  if (mode === "smart" || mode === "auto") {
    const smartSpec = extractFromSlot(SMART_SLOT);
    if (smartSpec)
      return smartSpec;
  }
  const targetSlot = parseFormationSlotId(cfg, opts?.formationId ?? "1");
  if (targetSlot === null)
    return null;
  return extractFromSlot(targetSlot);
}
function loadFormationsConfig(ctx) {
  try {
    const raw = ctx.readData("formations.json");
    if (!raw)
      return null;
    const obj = JSON.parse(raw);
    if (!obj || !Array.isArray(obj.formations))
      return null;
    return obj;
  } catch {
    return null;
  }
}
function loadOwnedIds(ctx, file, field) {
  try {
    const raw = ctx.readData(file);
    if (!raw)
      return null;
    const obj = JSON.parse(raw);
    if (!obj || obj.scan_complete !== true)
      return null;
    const arr = obj[field];
    if (!Array.isArray(arr))
      return null;
    const set = new Set;
    for (const item of arr) {
      if (item && typeof item === "object" && typeof item.id === "string") {
        set.add(item.id);
      }
    }
    return set;
  } catch {
    return null;
  }
}
function readCost(ctx) {
  const m = ctx.ocr(FORMATION_ROI.cost).replace(/,/g, "").match(/(\d+)\s*\/\s*(\d+)/);
  if (!m)
    return null;
  const used = Number.parseInt(m[1], 10);
  const max = Number.parseInt(m[2], 10);
  if (!Number.isFinite(used) || !Number.isFinite(max) || max <= 0 || used > max)
    return null;
  return { used, max };
}
function abortEditSafely(ctx) {
  ctx.log("warn", "formation: 放弃编队变更（未提交）");
  for (let i = 0;i < 4 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (onFormationConfirmPage(ctx))
      return;
    if (tapHit(ctx, "bond_fill/cancel_restore_confirm", FORMATION_ROI.cancelRestore, BTN_TH)) {
      ctx.sleep(1000);
      continue;
    }
    if (tapHit(ctx, "summon/back", FORMATION_ROI.back, BTN_TH)) {
      ctx.sleep(800);
      continue;
    }
    ctx.sleep(500);
  }
}
function detectSupportSlotIndex(ctx) {
  let bestIdx = null;
  let bestScore = 1;
  for (let i = 0;i < SERVANT_SLOTS.length; i++) {
    const h = ctx.match("bond_fill/support_mark", 0.05, SERVANT_SLOTS[i]);
    if (h && h.score < bestScore) {
      bestScore = h.score;
      bestIdx = i;
    }
  }
  if (bestIdx !== null && bestScore <= 0.05)
    return bestIdx;
  for (let i = 0;i < SERVANT_SLOTS.length; i++) {
    const s = SERVANT_SLOTS[i];
    const roi = { x: s.x, y: s.y + 110, w: s.w, h: 70 };
    if (ctx.match("formation/support_slot_text", 0.1, roi) !== null || ctx.match("battle/slot_select_text", 0.08, roi) !== null) {
      return i;
    }
  }
  return null;
}
function chooseServantInList(ctx, servantId, maxSwipes = 18) {
  if (!ensureFinestList(ctx))
    return false;
  scrollToTop(ctx, { maxDrags: 4 });
  for (let s = 0;s <= maxSwipes && !ctx.cancelled(); s++) {
    const loc = ctx.callNative("fgo.servant-locate", JSON.stringify({ servant_id: servantId, layout: "formation" }));
    if (loc && loc.found && typeof loc.hitId === "number") {
      ctx.tapHit({ id: loc.hitId });
      ctx.sleep(900);
      return true;
    }
    ctx.swipe(600 / 1280, 560 / 720, 600 / 1280, 240 / 720, 400, 120);
    ctx.sleep(500);
  }
  return false;
}
function chooseEquipInList(ctx, equipId, maxSwipes = 20) {
  if (!ensureFinestList(ctx))
    return false;
  scrollToTop(ctx, { maxDrags: 4 });
  for (let s = 0;s <= maxSwipes && !ctx.cancelled(); s++) {
    const loc = ctx.callNative("fgo.equip-locate", JSON.stringify({ equip_id: equipId, threshold: 0.82 }));
    if (loc && loc.found && typeof loc.hitId === "number") {
      ctx.tapHit({ id: loc.hitId });
      ctx.sleep(800);
      return true;
    }
    ctx.swipe(600 / 1280, 640 / 720, 600 / 1280, 400 / 720, 300, 120);
    ctx.sleep(500);
  }
  return false;
}
function clearEquipSlot(ctx, slot) {
  ctx.tapRoi(slot);
  ctx.sleep(900);
  ctx.refresh();
  if (onFormationEditPage(ctx))
    return true;
  if (!tapHit(ctx, "bond_fill/unequip", FORMATION_ROI.unequip, 0.22)) {
    tapHit(ctx, "summon/back", FORMATION_ROI.back, BTN_TH);
    return false;
  }
  ctx.sleep(500);
  ctx.refresh();
  if (onFormationEditPage(ctx))
    return true;
  tapHit(ctx, "bond_fill/equip_confirm", FORMATION_ROI.equipConfirm, BTN_TH);
  for (let i = 0;i < 8 && !ctx.cancelled(); i++) {
    ctx.sleep(300);
    ctx.refresh();
    if (onFormationEditPage(ctx))
      return true;
  }
  return false;
}
function applyLineup(ctx, gameSlot, lineup) {
  ctx.refresh();
  if (!onFormationConfirmPage(ctx) && !onFormationEditPage(ctx))
    return false;
  if (!switchGameTeamTab(ctx, gameSlot))
    return false;
  if (onFormationConfirmPage(ctx)) {
    if (!tapHit(ctx, "bond_fill/config_change", FORMATION_ROI.confirmBtn, BTN_TH))
      return false;
    ctx.sleep(900);
    ctx.refresh();
  }
  if (!onFormationEditPage(ctx))
    return false;
  const cur = ctx.callNative("fgo.formation-read-slots", JSON.stringify({ reuse_frame: true, include_equips: true }));
  const supportIdx = detectSupportSlotIndex(ctx);
  for (let i = 0;i < SERVANT_SLOTS.length && i < lineup.slots.length && !ctx.cancelled(); i++) {
    const want = lineup.slots[i];
    if (want.support || supportIdx === i)
      continue;
    const haveServant = cur?.ok ? cur.slots?.[i]?.servant_id ?? "" : "";
    if (want.servant_id && want.servant_id !== haveServant) {
      ctx.tapRoi(SERVANT_SLOTS[i]);
      ctx.sleep(900);
      if (!chooseServantInList(ctx, want.servant_id)) {
        abortEditSafely(ctx);
        return false;
      }
      ctx.refresh();
      if (!onFormationEditPage(ctx))
        tapHit(ctx, "summon/back", FORMATION_ROI.back, BTN_TH);
      ctx.sleep(700);
    }
    const haveEquip = cur?.ok ? cur.slots?.[i]?.equip_id ?? "" : "";
    const haveEquipEmpty = cur?.ok ? cur.slots?.[i]?.equip_empty ?? false : false;
    if (want.equip_id && want.equip_id !== haveEquip) {
      if (!haveEquipEmpty && haveEquip)
        clearEquipSlot(ctx, EQUIP_SLOTS[i]);
      ctx.tapRoi(EQUIP_SLOTS[i]);
      ctx.sleep(900);
      if (!chooseEquipInList(ctx, want.equip_id)) {
        ctx.log("warn", `formation: 槽位 ${i + 1} 礼装 ${want.equip_id} 未找到，保留原状`);
      }
      ctx.refresh();
      if (!onFormationEditPage(ctx))
        tapHit(ctx, "summon/back", FORMATION_ROI.back, BTN_TH);
      ctx.sleep(700);
    }
  }
  ctx.refresh();
  const cost = readCost(ctx);
  if (!cost || cost.used > cost.max) {
    ctx.log("error", "formation: 最终 COST 读取失败或超限，放弃提交");
    abortEditSafely(ctx);
    return false;
  }
  if (!tapHit(ctx, "bond_fill/formation_confirm", FORMATION_ROI.decideBtn, BTN_TH)) {
    abortEditSafely(ctx);
    return false;
  }
  ctx.sleep(900);
  return true;
}
function useBuiltinAutoFormation(ctx) {
  if (!switchGameTeamTab(ctx, SMART_SLOT))
    return false;
  ctx.refresh();
  if (onFormationConfirmPage(ctx)) {
    if (!tapHit(ctx, "bond_fill/config_change", FORMATION_ROI.confirmBtn, BTN_TH))
      return false;
    ctx.sleep(900);
    ctx.refresh();
  }
  if (!onFormationEditPage(ctx))
    return false;
  if (!tapHit(ctx, "formation/auto_formation", FORMATION_ROI.autoFormation, FILTER_TH)) {
    abortEditSafely(ctx);
    return false;
  }
  ctx.sleep(700);
  ctx.refresh();
  tapHit(ctx, "bond_fill/equip_confirm", FORMATION_ROI.equipConfirm, BTN_TH);
  ctx.sleep(900);
  ctx.refresh();
  if (!tapHit(ctx, "bond_fill/formation_confirm", FORMATION_ROI.decideBtn, BTN_TH)) {
    abortEditSafely(ctx);
    return false;
  }
  ctx.sleep(900);
  return true;
}
function cacheCurrentFormationProfile(ctx, reuseFrame = true, meta) {
  try {
    const payload = { reuse_frame: reuseFrame };
    if (meta?.formationSlot && meta.formationSlot > 0)
      payload.formation_slot = meta.formationSlot;
    if (meta?.expectedMysticCodeId && meta.expectedMysticCodeId >= 0) {
      payload.expected_mystic_code_id = meta.expectedMysticCodeId;
    }
    ctx.callNative("fgo.formation-cache", JSON.stringify(payload));
  } catch {}
}
function tryEnsureMysticCode(ctx, mysticCodeId) {
  const id = Number(mysticCodeId ?? 0);
  if (!Number.isFinite(id) || id <= 0)
    return;
  try {
    const res = ctx.callNative("fgo.mystic-code-ensure", JSON.stringify({ id: Math.trunc(id) }));
    if (res && res.ok === false) {
      ctx.log("warn", `formation: 御主服装(${id})未能自动切换，将按实际穿戴自适应战斗`);
    }
  } catch {
    ctx.log("warn", `formation: 调用御主服装自动切换失败(${id})，继续执行`);
  }
}
function prepareFormation(ctx, opts) {
  const mode = (opts?.mode ?? "").trim();
  if (opts?.skipWrite || !mode) {
    cacheCurrentFormationProfile(ctx, true);
    return true;
  }
  const cfg = loadFormationsConfig(ctx);
  if (mode === "builtin") {
    const ok = useBuiltinAutoFormation(ctx);
    if (ok)
      cacheCurrentFormationProfile(ctx, false);
    return ok;
  }
  if (mode === "specified") {
    if (!cfg) {
      ctx.log("error", "formation: 未找到 formations.json，无法应用指定编队");
      return false;
    }
    const slot = parseFormationSlotId(cfg, opts?.formationId ?? "1");
    if (slot === null) {
      ctx.log("error", `formation: 无效的指定编队 ${opts?.formationId ?? ""}`);
      return false;
    }
    const entry = cfg.formations.find((f) => f.slot === slot);
    const hasConfiguredServant = Boolean(entry?.slots?.some((s) => !s.support && Boolean((s.servant_id ?? "").trim())));
    const ok = entry && hasConfiguredServant ? applyLineup(ctx, slot, entry) : switchGameTeamTab(ctx, slot);
    if (!ok)
      return false;
    tryEnsureMysticCode(ctx, entry?.mystic_code_id);
    cacheCurrentFormationProfile(ctx, false, {
      formationSlot: slot,
      expectedMysticCodeId: Number(entry?.mystic_code_id ?? 0)
    });
    return true;
  }
  if (mode === "smart" && opts?.recommendedServants && opts.recommendedServants.length > 0) {
    const ownedS = loadOwnedIds(ctx, "servant_inventory.json", "servants");
    const ownedE = loadOwnedIds(ctx, "servant_inventory_equips.json", "equips");
    const allOwned = ownedS ? opts.recommendedServants.every((id) => !id || ownedS.has(id)) : false;
    if (allOwned) {
      const slots = [];
      let ri = 0;
      for (let i = 0;i < 6; i++) {
        if (i === 2) {
          slots.push({ servant_id: "", equip_id: "", support: true });
          continue;
        }
        const sid = opts.recommendedServants[ri] ?? "";
        const eidRaw = opts.recommendedEquips?.[ri] ?? "";
        const eid = eidRaw && (!ownedE || ownedE.has(eidRaw)) ? eidRaw : "";
        slots.push({ servant_id: sid, equip_id: eid, support: false });
        ri++;
      }
      if (applyLineup(ctx, SMART_SLOT, { slot: SMART_SLOT, name: "smart", slots })) {
        cacheCurrentFormationProfile(ctx, false, { formationSlot: SMART_SLOT });
        return true;
      }
    }
  }
  if (cfg) {
    const fallbackSlot = parseFormationSlotId(cfg, opts?.formationId ?? "1");
    if (fallbackSlot !== null && switchGameTeamTab(ctx, fallbackSlot)) {
      const entry = cfg.formations.find((f) => f.slot === fallbackSlot);
      tryEnsureMysticCode(ctx, entry?.mystic_code_id);
      cacheCurrentFormationProfile(ctx, false, {
        formationSlot: fallbackSlot,
        expectedMysticCodeId: Number(entry?.mystic_code_id ?? 0)
      });
      return true;
    }
  }
  if (opts?.fallbackBuiltin && useBuiltinAutoFormation(ctx)) {
    cacheCurrentFormationProfile(ctx, false);
    return true;
  }
  if (opts?.fallbackAuto) {
    ctx.log("warn", "formation: 当前无可用程序自动编队候选，回退至当前编队");
  }
  cacheCurrentFormationProfile(ctx, false);
  return true;
}

// games/fgo/flows/_shared/quest_prep.ts
var AP_EMPTY_ROI = { x: 522, y: 582, w: 236, h: 70 };
var NO_FRIEND_ROI = { x: 245, y: 362, w: 29, h: 30 };
var SUPPORT_HEADER_ROI = { x: 900, y: 0, w: 380, h: 95 };
var SUPPORT_REFRESH_ROI = { x: 897, y: 111, w: 60, h: 40 };
var START_RECT = { x: 1000, y: 580, w: 280, h: 140 };
var ATTACK_ROI = { x: 1155, y: 635, w: 55, h: 47 };
var APPLE_CONFIRM_ROI = { x: 851, y: 548, w: 80, h: 50 };
var APPLE_BLUE_ROI = { x: 979, y: 478, w: 70, h: 44 };
var APPLE_NONE_ROI = { x: 595, y: 604, w: 90, h: 50 };
var APPLE_PTS = [
  { x: 867, y: 292, w: 80, h: 50 },
  { x: 835, y: 415, w: 80, h: 50 },
  { x: 761, y: 548, w: 80, h: 50 },
  { x: 835, y: 415, w: 80, h: 50 },
  { x: 867, y: 292, w: 80, h: 50 }
];
var TAB_X = [91, 159, 228, 296, 362, 434, 497, 565, 629, 698];
var TAB_Y = 130;
function isSupportPage(ctx) {
  if (isMainInterface(ctx) || onFormationConfirmPage(ctx))
    return false;
  return ctx.match("support/header_select", 0.05, SUPPORT_HEADER_ROI) !== null || ctx.match("support/header_select", 0.05, { x: 0, y: 0, w: 450, h: 120 }) !== null;
}
function isBattlePage(ctx) {
  return ctx.match("attack", 0.05, ATTACK_ROI) !== null;
}
function isApEmptyPopup(ctx) {
  return ctx.match("apempty", 0.08, AP_EMPTY_ROI) !== null;
}
function isNoFriend(ctx) {
  return ctx.match("nofriend", 0.08, NO_FRIEND_ROI) !== null;
}
function eatApple(ctx, appleKind) {
  const k = Math.max(0, Math.min(4, Math.trunc(appleKind)));
  if (k === 3) {
    ctx.tapRoi(APPLE_BLUE_ROI);
    ctx.sleep(200);
  }
  ctx.tapRoi(APPLE_PTS[k]);
  ctx.sleep(200);
  ctx.tapRoi(APPLE_CONFIRM_ROI);
  ctx.sleep(450);
  ctx.log("warn", `quest_prep: 已按配置消耗苹果 (kind=${k})`);
}
function switchSupportTab(ctx, tabIdx) {
  if (tabIdx < 0 || tabIdx >= TAB_X.length)
    return;
  ctx.tapRoi({ x: TAB_X[tabIdx] - 24, y: TAB_Y - 14, w: 48, h: 28 });
  ctx.sleep(450);
  ctx.refresh();
}
function isExactSupportMatch(resp, wantServant, wantEquip) {
  if (!resp.found || typeof resp.hitId !== "number")
    return false;
  if (resp.kind === "npc" || resp.kind === "guest_npc" || resp.kind === "template")
    return true;
  if (resp.kind === "servant_equip")
    return true;
  if (wantServant && !wantEquip && resp.kind === "servant_id")
    return true;
  if (!wantServant && wantEquip && resp.kind === "equip_id")
    return true;
  return false;
}
function supportLocatePayload(opts, effectiveServantId, effectiveEquipId) {
  return JSON.stringify({
    template: opts.supportTemplate || "",
    servant_id: effectiveServantId,
    equip_id: effectiveEquipId,
    force_npc: opts.forceNpc === true,
    reuse_frame: true
  });
}
function manualFallbackRank(resp) {
  if (resp.kind === "servant_equip")
    return 3;
  if (resp.servant_match || resp.kind === "servant_id")
    return 2;
  if (resp.equip_match || resp.kind === "equip_id")
    return 1;
  return 0;
}
function pickSupportOnce(ctx, opts, effectiveServantId, effectiveEquipId) {
  const wantServant = effectiveServantId > 0;
  const wantEquip = effectiveEquipId.length > 0;
  const wantManual = wantServant || wantEquip;
  const payload = supportLocatePayload(opts, effectiveServantId, effectiveEquipId);
  const first = ctx.callNative("fgo.support-locate", payload);
  if (!first)
    return { picked: false, forcedNpc: false };
  if (isExactSupportMatch(first, wantServant, wantEquip)) {
    ctx.log("info", `quest_prep: 助战命中 ${first.kind}${first.name ? ` (${first.name})` : ""}${first.ce_name ? ` + ${first.ce_name}` : ""}`);
    ctx.tapHit({ id: first.hitId });
    ctx.sleep(300);
    return { picked: true, forcedNpc: first.kind === "npc" || first.kind === "guest_npc" };
  }
  if (!first.has_ref)
    return { picked: false, forcedNpc: false };
  const tabs = first.preferred_tabs.length > 0 ? first.preferred_tabs : [first.active_tab ?? 0];
  let bestRank = first.found ? manualFallbackRank(first) : -1;
  let bestScore = first.found ? first.score : -1;
  let bestTab = first.found ? first.active_tab : null;
  let bestHit = first.found ? first.hitId : undefined;
  for (let ti = 0;ti < tabs.length && !ctx.cancelled(); ti++) {
    const tab = tabs[ti];
    if (ti > 0 || tab !== first.active_tab)
      switchSupportTab(ctx, tab);
    const maxSwipes = ti <= 1 ? 1 : 0;
    for (let sw = 0;sw <= maxSwipes && !ctx.cancelled(); sw++) {
      const resp = ctx.callNative("fgo.support-locate", payload);
      if (resp && resp.found && typeof resp.hitId === "number") {
        if (isExactSupportMatch(resp, wantServant, wantEquip)) {
          ctx.log("info", `quest_prep: 助战定向命中 ${resp.kind}${resp.name ? ` (${resp.name})` : ""}${resp.ce_name ? ` + ${resp.ce_name}` : ""}`);
          ctx.tapHit({ id: resp.hitId });
          ctx.sleep(300);
          return { picked: true, forcedNpc: resp.kind === "npc" || resp.kind === "guest_npc" };
        }
        if (!wantManual && resp.score >= 165) {
          ctx.log("info", `quest_prep: 智能助战命中「${resp.name ?? resp.kind}」分=${resp.score}`);
          ctx.tapHit({ id: resp.hitId });
          ctx.sleep(300);
          return { picked: true, forcedNpc: false };
        }
        const rank = manualFallbackRank(resp);
        if (rank > bestRank || rank === bestRank && resp.score > bestScore) {
          bestRank = rank;
          bestScore = resp.score;
          bestTab = tab;
          bestHit = resp.hitId;
        }
      }
      if (sw < maxSwipes) {
        ctx.swipe(640 / 1280, 560 / 720, 640 / 1280, 216 / 720, 280);
        ctx.sleep(280);
        ctx.refresh();
      }
    }
  }
  if (bestTab !== null) {
    switchSupportTab(ctx, bestTab);
    const live = ctx.callNative("fgo.support-locate", payload);
    if (live && live.found && typeof live.hitId === "number") {
      ctx.log("info", `quest_prep: ${wantManual ? "助战降级择优" : "择优助战"}「${live.name ?? live.kind}」${live.ce_name ? ` + ${live.ce_name}` : ""} 分=${live.score}`);
      ctx.tapHit({ id: live.hitId });
      ctx.sleep(300);
      return { picked: true, forcedNpc: live.kind === "npc" || live.kind === "guest_npc" };
    }
  }
  if (typeof bestHit === "number") {
    const fallback = ctx.callNative("fgo.support-locate", JSON.stringify({ reuse_frame: true }));
    if (fallback && fallback.found && typeof fallback.hitId === "number") {
      ctx.tapHit({ id: fallback.hitId });
      ctx.sleep(300);
      return { picked: true, forcedNpc: fallback.kind === "npc" || fallback.kind === "guest_npc" };
    }
  }
  return { picked: false, forcedNpc: false };
}
function runQuestBattleTS(ctx, opts) {
  const timeoutMs = opts.timeoutMs && opts.timeoutMs > 0 ? opts.timeoutMs : 90000;
  let applesLeft = Math.max(0, opts.apples ?? 0);
  const maxRefresh = Math.max(0, opts.maxRefresh ?? 3);
  let refreshes = 0;
  let forcedNpc = opts.forceNpc === true;
  let formationApplied = false;
  let beforeBattleDone = false;
  let beginTaps = 0;
  const deadline = Date.now() + timeoutMs;
  let effectiveSupportServantId = opts.supportServantId || 0;
  let effectiveSupportEquipId = (opts.supportEquipId ?? "").trim();
  if (effectiveSupportServantId <= 0 && !effectiveSupportEquipId && !opts.supportTemplate && !opts.forceNpc && opts.formationMode && opts.formationMode !== "builtin") {
    const spec = resolveFormationSupport(ctx, {
      mode: opts.formationMode,
      formationId: opts.formationId
    });
    if (spec) {
      effectiveSupportServantId = spec.servantId;
      effectiveSupportEquipId = spec.equipId;
      ctx.log("info", `quest_prep: 从编队读取助战配置 servant_id=${effectiveSupportServantId} equip_id=${effectiveSupportEquipId || "-"}`);
    }
  }
  const isNonSettle = (c) => isSupportPage(c) || onFormationConfirmPage(c) || isBattlePage(c);
  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.refresh();
    if (isBattlePage(ctx)) {
      break;
    }
    if (isSettleLike(ctx, isNonSettle)) {
      return { outcome: "won", applesLeft, forcedNpc };
    }
    if (isApEmptyPopup(ctx)) {
      if (applesLeft <= 0) {
        ctx.tapRoi(APPLE_NONE_ROI);
        ctx.sleep(350);
        return { outcome: "ap_empty", applesLeft, forcedNpc };
      }
      eatApple(ctx, opts.appleKind ?? 0);
      applesLeft--;
      continue;
    }
    if (isNoFriend(ctx)) {
      if (refreshes >= maxRefresh) {
        ctx.log("error", "quest_prep: 助战刷新达到上限仍无好友，停机");
        return { outcome: "failed", applesLeft, forcedNpc };
      }
      ctx.tapRoi(SUPPORT_REFRESH_ROI);
      refreshes++;
      ctx.sleep(400);
      continue;
    }
    if (isSupportPage(ctx)) {
      const sp = pickSupportOnce(ctx, opts, effectiveSupportServantId, effectiveSupportEquipId);
      if (sp.picked) {
        if (sp.forcedNpc)
          forcedNpc = true;
        ctx.sleep(500);
        continue;
      }
      ctx.sleep(300);
      continue;
    }
    if (onFormationConfirmPage(ctx)) {
      if (!formationApplied) {
        const fOpts = {
          mode: opts.formationMode,
          formationId: opts.formationId,
          fallbackAuto: opts.formationFallbackAuto,
          fallbackBuiltin: opts.formationFallbackBuiltin,
          recommendedServants: opts.recommendedServants,
          recommendedEquips: opts.recommendedEquips,
          skipWrite: opts.formationSkip
        };
        if (!prepareFormation(ctx, fOpts)) {
          return { outcome: "failed", applesLeft, forcedNpc };
        }
        formationApplied = true;
        ctx.refresh();
      }
      if (!beforeBattleDone) {
        if (opts.beforeBattleStart) {
          if (!opts.beforeBattleStart(ctx)) {
            ctx.log("error", "quest_prep: 战前钩子失败，停机保留现场");
            return { outcome: "failed", applesLeft, forcedNpc };
          }
          ctx.refresh();
        }
        beforeBattleDone = true;
      }
      const begin = ctx.match("battlebegin", 0.05, START_RECT);
      if (begin) {
        ctx.tapHit(begin);
        beginTaps++;
        if (beginTaps >= 15)
          return { outcome: "failed", applesLeft, forcedNpc };
        ctx.sleep(600);
        continue;
      }
      ctx.sleep(300);
      continue;
    }
    if (dismissSafePopups(ctx)) {
      ctx.sleep(350);
      continue;
    }
    ctx.sleep(300);
  }
  if (ctx.cancelled())
    return { outcome: "cancelled", applesLeft, forcedNpc };
  if (!isBattlePage(ctx)) {
    ctx.log("error", "quest_prep: 等待进入战斗超时，停机保留现场");
    return { outcome: "failed", applesLeft, forcedNpc };
  }
  const battleArgs = {
    strategy: opts.strategy || "auto",
    max_turns: Math.max(0, opts.maxTurn ?? 0),
    profile: opts.battleProfile || "fast",
    skip_story: opts.skipStory !== false,
    forced_npc: forcedNpc
  };
  if (opts.questTitle)
    battleArgs.quest_title = opts.questTitle;
  if (opts.config)
    battleArgs.config = opts.config;
  if (opts.plan)
    battleArgs.plan = opts.plan;
  if (opts.preset)
    battleArgs.preset = opts.preset;
  if (opts.skills)
    battleArgs.skills = opts.skills;
  ctx.runNative("fgo.battle-once", JSON.stringify(battleArgs));
  return { outcome: "won", applesLeft, forcedNpc };
}

// games/fgo/flows/_shared/grand_duel.ts
var GRAND_CLASSES = [
  "saber",
  "archer",
  "lancer",
  "rider",
  "caster",
  "assassin",
  "berserker",
  "ex1",
  "ex2"
];
var GRAND_DIFFICULTIES = ["primary", "secondary", "100***", "100**", "last"];
var GRAND_VARIANTS = ["auto", "water", "wind", "fire", "earth"];
var GRAND_TEMPOS = ["balanced", "speed", "safe"];
var GRAND_DIFFICULTY_PROFILES = {
  primary: {
    tier: "primary",
    label: "首选 · 100★★★（Ⅶ）",
    levelTag: "100★★★",
    romanTag: "Ⅶ",
    ap: 40,
    estimatedBondBase: "~4,748（8加成上限更高）",
    estimatedQpRange: "~340~430 万",
    dropsSummary: "星冠结晶最多（约 44 个/局量级）、金银铜素材与遗灵箱掉率最高",
    whenToPick: "默认首选；只要编队或高配冠位助战能稳定 1~3T 通关就刷这一档"
  },
  secondary: {
    tier: "secondary",
    label: "次选 · 100★★（Ⅵ）",
    levelTag: "100★★",
    romanTag: "Ⅵ",
    ap: 40,
    estimatedBondBase: "略低于 100★★★（仍享冠位 3 礼装位）",
    estimatedQpRange: "略低于 100★★★",
    dropsSummary: "同样掉落星冠结晶与素材，但敌方血量与机制压力显著更低",
    whenToPick: "100★★★ 翻车率偏高，或想用更宽松配置稳定 1~2T 提速时选择"
  }
};
function normalizeGrandDifficulty(diff) {
  if (diff === "secondary" || diff === "100**")
    return "secondary";
  return "primary";
}
var GRAND_TMPL = {
  entry: "grand/entry",
  pageTitle: "grand/page_title",
  classUp: "grand/class_up",
  classDown: "grand/class_down",
  classIcon: (cls) => `grand/class_${cls}`,
  challengeBtn: "grand/challenge_btn",
  lockedBtn: "grand/locked_btn",
  podZeroBanner: "grand/pod_zero_banner",
  diff100_3: "grand/diff_100_3",
  diff100_2: "grand/diff_100_2",
  podCostZero: "grand/pod_cost_zero",
  popupCancel: "grand/popup_cancel",
  popupEnter: "grand/popup_enter",
  ceFullTitle: "grand/ce_full_title",
  podHudIcon: "grand/pod_hud_icon",
  backBtn: "grand/back_btn",
  apSaplingBtn: "tree/sapling_btn",
  apPanelClose: "tree/panel_close",
  popupCancelText: "popup/cancel_text2",
  closeBtn: "enhance/close_btn"
};
var GRAND_ROI = {
  mainRightList: { x: 700, y: 80, w: 560, h: 580 },
  backBtn: { x: 0, y: 0, w: 200, h: 90 },
  pageTitle: { x: 940, y: 0, w: 340, h: 80 },
  classIcon: { x: 30, y: 290, w: 150, h: 140 },
  classArrows: { x: 140, y: 180, w: 160, h: 360 },
  challengeBtn: { x: 900, y: 520, w: 230, h: 100 },
  podZeroBanner: { x: 890, y: 580, w: 240, h: 55 },
  diffCol: { x: 1110, y: 80, w: 100, h: 590 },
  questList: { x: 700, y: 90, w: 560, h: 560 },
  popup: { x: 260, y: 100, w: 760, h: 540 },
  popupTitle: { x: 400, y: 120, w: 480, h: 100 },
  popupEnter: { x: 680, y: 510, w: 320, h: 120 },
  popupCancel: { x: 280, y: 500, w: 340, h: 140 },
  ceClose: { x: 450, y: 480, w: 380, h: 200 },
  apSaplingBtn: { x: 780, y: 570, w: 210, h: 100 },
  apPanelClose: { x: 520, y: 580, w: 240, h: 80 },
  podHud: { x: 300, y: 640, w: 100, h: 65 },
  supportHeader: { x: 900, y: 0, w: 380, h: 95 },
  swipeMainDownFrom: { x: 930, y: 500 },
  swipeMainDownTo: { x: 930, y: 140 },
  swipeQuestDownFrom: { x: 960, y: 520 },
  swipeQuestDownTo: { x: 960, y: 200 },
  swipeQuestUpFrom: { x: 960, y: 200 },
  swipeQuestUpTo: { x: 960, y: 520 }
};
var GRAND_TH = {
  entry: 0.03,
  back: 0.03,
  ui: 0.06,
  diff: 0.08,
  classIcon: 0.03,
  arrow: 0.03,
  podCost: 0.05
};
var VARIANT_CN = {
  water: "水",
  wind: "风",
  fire: "火",
  earth: "土"
};
function isAtSupport(ctx) {
  return ctx.match("support/header_select", 0.05, GRAND_ROI.supportHeader) !== null;
}
function parsePodCount(text) {
  const s = text.replace(/\s+/g, "").replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 65296 + 48));
  const slash = s.match(/(\d+)\s*\/\s*9/);
  if (slash) {
    const n = Number.parseInt(slash[1], 10);
    if (Number.isFinite(n) && n >= 0 && n <= 9)
      return n;
  }
  const fuzzy = s.match(/^(\d)[\/\\|lI1]9$/);
  if (fuzzy) {
    const n = Number.parseInt(fuzzy[1], 10);
    if (Number.isFinite(n) && n >= 0 && n <= 9)
      return n;
  }
  const plain = s.match(/^(\d)$/);
  if (plain) {
    const n = Number.parseInt(plain[1], 10);
    if (Number.isFinite(n) && n >= 0 && n <= 9)
      return n;
  }
  return null;
}
function readPodCount(ctx) {
  const icon = ctx.match(GRAND_TMPL.podHudIcon, GRAND_TH.podCost, GRAND_ROI.podHud);
  if (!icon)
    return null;
  const roi = {
    x: Math.min(1260, Math.max(0, icon.x + Math.floor(icon.w / 2) - 1)),
    y: Math.max(0, icon.y - Math.floor(icon.h / 2)),
    w: 48,
    h: 28
  };
  if (roi.x + roi.w > 1280)
    roi.w = 1280 - roi.x;
  if (roi.w <= 10)
    return null;
  const txt = ctx.ocr(roi);
  return parsePodCount(txt);
}
function parsePopupPodCost(ctx) {
  const lines = ctx.ocrLines(GRAND_ROI.popup);
  for (const ln of lines) {
    const s = ln.text.replace(/\s+/g, "").replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 65296 + 48));
    const m = s.match(/风暴罐消耗[:：]?(\d)/);
    if (m) {
      if (m[1] === "0")
        return "zero";
      if (m[1] === "1")
        return "one";
    }
  }
  return "unknown";
}
function isCeStorageFull(ctx) {
  return ctx.match(GRAND_TMPL.ceFullTitle, GRAND_TH.ui, GRAND_ROI.popupTitle) !== null;
}
function closeCeFullPopup(ctx) {
  const close = ctx.match(GRAND_TMPL.closeBtn, GRAND_TH.ui, GRAND_ROI.ceClose);
  if (close) {
    ctx.tapHit(close);
    ctx.sleep(600);
  }
}
function isApRecoveryOpen(ctx) {
  return ctx.match(GRAND_TMPL.apSaplingBtn, GRAND_TH.ui, GRAND_ROI.apSaplingBtn) !== null && ctx.match(GRAND_TMPL.apPanelClose, GRAND_TH.ui, GRAND_ROI.apPanelClose) !== null;
}
function closeApRecoveryPopup(ctx) {
  const close = ctx.match(GRAND_TMPL.apPanelClose, GRAND_TH.ui, GRAND_ROI.apPanelClose);
  if (close) {
    ctx.tapHit(close);
    ctx.sleep(600);
  }
}
function closeQuestPopup(ctx) {
  const cancel = ctx.match(GRAND_TMPL.popupCancel, GRAND_TH.ui, GRAND_ROI.popupCancel) || ctx.match(GRAND_TMPL.popupCancelText, 0.12, GRAND_ROI.popupCancel) || ctx.match(GRAND_TMPL.closeBtn, GRAND_TH.ui, GRAND_ROI.ceClose);
  if (cancel) {
    ctx.tapHit(cancel);
    ctx.sleep(500);
  }
}
function isApInsufficientConfirm(ctx) {
  if (ctx.match(GRAND_TMPL.popupEnter, GRAND_TH.ui, GRAND_ROI.popupEnter) !== null)
    return false;
  const cancel = ctx.match(GRAND_TMPL.popupCancel, GRAND_TH.ui, GRAND_ROI.popupCancel) || ctx.match(GRAND_TMPL.popupCancelText, 0.12, GRAND_ROI.popupCancel);
  if (!cancel)
    return false;
  const text = ctx.ocrLines(GRAND_ROI.popup).map((ln) => ln.text).join("").replace(/\s+/g, "");
  return text.indexOf("AP不足") >= 0 || text.indexOf("无法开始") >= 0 || text.indexOf("行动力不足") >= 0 || text.indexOf("回复AP") >= 0;
}
function returnFromGrandToMain(ctx, maxSteps = 5) {
  for (let i = 0;i < maxSteps && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (isApRecoveryOpen(ctx)) {
      closeApRecoveryPopup(ctx);
      continue;
    }
    if (isApInsufficientConfirm(ctx)) {
      closeQuestPopup(ctx);
      continue;
    }
    if (isCeStorageFull(ctx)) {
      closeCeFullPopup(ctx);
      continue;
    }
    if (ctx.match(GRAND_TMPL.popupEnter, GRAND_TH.ui, GRAND_ROI.popupEnter) !== null) {
      closeQuestPopup(ctx);
      continue;
    }
    const onGrand = ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) !== null;
    if (!onGrand && isMainInterface(ctx))
      return true;
    const back = ctx.match(GRAND_TMPL.backBtn, GRAND_TH.back, GRAND_ROI.backBtn);
    if (back) {
      ctx.tapHit(back);
      ctx.sleep(1100);
      continue;
    }
    return returnToMain(ctx, { maxSteps: 2 });
  }
  ctx.refresh();
  return ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) === null && isMainInterface(ctx);
}
function isGrandSelectorReady(ctx) {
  if (ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) === null)
    return false;
  return ctx.match(GRAND_TMPL.challengeBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn) !== null || ctx.match(GRAND_TMPL.lockedBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn) !== null || ctx.match(GRAND_TMPL.classUp, GRAND_TH.arrow, GRAND_ROI.classArrows) !== null || ctx.match(GRAND_TMPL.classDown, GRAND_TH.arrow, GRAND_ROI.classArrows) !== null;
}
function isQuestListReady(ctx) {
  if (ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) === null)
    return false;
  if (ctx.match(GRAND_TMPL.challengeBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn) !== null)
    return false;
  if (ctx.match(GRAND_TMPL.lockedBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn) !== null)
    return false;
  if (ctx.match(GRAND_TMPL.classUp, GRAND_TH.arrow, GRAND_ROI.classArrows) !== null)
    return false;
  if (ctx.match(GRAND_TMPL.classDown, GRAND_TH.arrow, GRAND_ROI.classArrows) !== null)
    return false;
  return ctx.match(GRAND_TMPL.podHudIcon, GRAND_TH.podCost, GRAND_ROI.podHud) !== null || findScrollbarThumb(ctx) !== null;
}
function findGrandEntryFromMain(ctx) {
  ctx.refresh();
  if (isCeStorageFull(ctx)) {
    closeCeFullPopup(ctx);
    ctx.refresh();
  }
  const onGrandPage = ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) !== null;
  if (onGrandPage && isGrandSelectorReady(ctx)) {
    return { entered: true, podCount: readPodCount(ctx) };
  }
  if (onGrandPage) {
    const back = ctx.match(GRAND_TMPL.backBtn, GRAND_TH.back, GRAND_ROI.backBtn);
    if (back) {
      ctx.tapHit(back);
      ctx.sleep(1200);
      ctx.refresh();
      if (isGrandSelectorReady(ctx)) {
        return { entered: true, podCount: readPodCount(ctx) };
      }
    }
    ctx.log("error", "grand_duel: 在冠位页但未回到职阶选择页（fail-closed）");
    return { entered: false, podCount: readPodCount(ctx) };
  }
  if (!isMainInterface(ctx)) {
    dismissSafePopups(ctx, { maxSteps: 3, allowConfirmYes: false });
    if (!returnToMain(ctx, { maxSteps: 4 })) {
      ctx.log("error", "grand_duel: 未能回到主界面（fail-closed）");
      return { entered: false, podCount: null };
    }
  }
  const podCount = readPodCount(ctx);
  scrollToTop(ctx, {
    shouldContinue: () => ctx.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) === null
  });
  for (let i = 0;i < 10 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (handleNetworkError(ctx))
      continue;
    const entry = ctx.match(GRAND_TMPL.entry, GRAND_TH.entry, GRAND_ROI.mainRightList);
    if (entry) {
      ctx.tapHit(entry);
      ctx.sleep(1200);
      for (let w = 0;w < 12 && !ctx.cancelled(); w++) {
        ctx.refresh();
        if (handleNetworkError(ctx))
          continue;
        if (isCeStorageFull(ctx)) {
          closeCeFullPopup(ctx);
          continue;
        }
        if (isGrandSelectorReady(ctx) || isQuestListReady(ctx)) {
          ctx.sleep(1500);
          return { entered: true, podCount };
        }
        ctx.sleep(500);
      }
      ctx.log("warn", "grand_duel: 点击入口后未等到冠位页面就绪（fail-closed）");
      return { entered: false, podCount };
    }
    if (isScrollbarAtBottom(ctx))
      break;
    swipePoints(ctx, GRAND_ROI.swipeMainDownFrom, GRAND_ROI.swipeMainDownTo, 260, 150);
    ctx.sleep(500);
  }
  ctx.log("warn", "grand_duel: 主界面右侧未识别到冠位戴冠战入口（主线未开放或入口被遮挡）");
  return { entered: false, podCount };
}
function selectGrandClass(ctx, target) {
  const tmpl = GRAND_TMPL.classIcon(target);
  ctx.refresh();
  if (ctx.match(tmpl, GRAND_TH.classIcon, GRAND_ROI.classIcon))
    return true;
  for (const dir of ["down", "up"]) {
    const arrowTmpl = dir === "down" ? GRAND_TMPL.classDown : GRAND_TMPL.classUp;
    for (let i = 0;i < 10 && !ctx.cancelled(); i++) {
      ctx.refresh();
      if (ctx.match(tmpl, GRAND_TH.classIcon, GRAND_ROI.classIcon))
        return true;
      const arrow = ctx.match(arrowTmpl, GRAND_TH.arrow, GRAND_ROI.classArrows);
      if (!arrow)
        break;
      ctx.tapHit(arrow);
      ctx.sleep(2200);
    }
  }
  ctx.log("warn", `grand_duel: 未找到职阶 ${target}（${tmpl}）`);
  return false;
}
function inspectCardRow(ctx, diffHit, variant) {
  const cardTop = Math.max(0, diffHit.y - 42);
  const cardRoi = {
    x: 750,
    y: cardTop,
    w: 365,
    h: Math.min(115, 720 - cardTop)
  };
  const lines = ctx.ocrLines(cardRoi);
  const joined = lines.map((l) => l.text.trim()).join(" ");
  const compact = joined.replace(/\s+/g, "");
  if (compact.indexOf("认定战") >= 0 || compact.indexOf("解放战") >= 0) {
    return { ok: false, text: joined, zeroPodCard: false };
  }
  if (variant !== "auto") {
    const token = VARIANT_CN[variant];
    if (compact.indexOf(token) < 0) {
      return { ok: false, text: joined, zeroPodCard: false };
    }
  }
  const zeroRoi = {
    x: 840,
    y: Math.max(0, diffHit.y),
    w: 145,
    h: Math.min(100, 720 - Math.max(0, diffHit.y))
  };
  const zeroPodCard = ctx.match(GRAND_TMPL.podCostZero, GRAND_TH.podCost, zeroRoi) !== null || compact.indexOf("不消耗风暴罐") >= 0;
  return { ok: true, text: joined, zeroPodCard };
}
function openQuestPopup(ctx, difficulty, variant) {
  let tappedChallenge = false;
  let enterStatus = "not_entered";
  for (let attempt = 0;attempt < 6 && !ctx.cancelled(); attempt++) {
    ctx.refresh();
    if (handleNetworkError(ctx))
      continue;
    if (isCeStorageFull(ctx)) {
      closeCeFullPopup(ctx);
      enterStatus = "ce_storage_full";
      break;
    }
    if (isQuestListReady(ctx)) {
      enterStatus = "ready";
      break;
    }
    if (ctx.match(GRAND_TMPL.lockedBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn)) {
      ctx.log("warn", "grand_duel: 当前职阶显示「未开放」，安全跳过");
      enterStatus = "class_locked";
      break;
    }
    const challenge = ctx.match(GRAND_TMPL.challengeBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn);
    if (challenge) {
      if (tappedChallenge) {
        ctx.log("info", `grand_duel: 「挑战」尚未进入钻研战列表（可能仍在入场动画），第 ${attempt + 1} 次重试`);
      }
      tappedChallenge = true;
      ctx.tapHit(challenge);
      for (let w = 0;w < 5 && !ctx.cancelled(); w++) {
        ctx.sleep(500);
        ctx.refresh();
        if (isCeStorageFull(ctx)) {
          closeCeFullPopup(ctx);
          enterStatus = "ce_storage_full";
          break;
        }
        if (isQuestListReady(ctx)) {
          enterStatus = "ready";
          break;
        }
      }
      if (enterStatus === "ready" || enterStatus === "ce_storage_full")
        break;
      continue;
    }
    ctx.sleep(500);
  }
  if (enterStatus !== "ready") {
    if (enterStatus === "not_entered") {
      ctx.log("warn", "grand_duel: 未能进入钻研战列表（可能仍在入场动画或未识别到「挑战」按钮）");
      return { ok: false, reason: "challenge_btn_missing" };
    }
    return { ok: false, reason: enterStatus };
  }
  if (tappedChallenge) {
    ctx.sleep(400);
  }
  const tier = normalizeGrandDifficulty(difficulty);
  const profile = GRAND_DIFFICULTY_PROFILES[tier];
  const targetTmpl = tier === "primary" ? GRAND_TMPL.diff100_3 : GRAND_TMPL.diff100_2;
  ctx.log("info", `grand_duel: 目标档位=${profile.label} (AP ${profile.ap}, 羁绊${profile.estimatedBondBase}, QP${profile.estimatedQpRange})`);
  const tryOpenVisible = () => {
    ctx.refresh();
    if (isCeStorageFull(ctx)) {
      closeCeFullPopup(ctx);
      return { ok: false, reason: "ce_storage_full" };
    }
    const hits = ctx.matchAll(targetTmpl, GRAND_TH.diff, GRAND_ROI.diffCol, 8);
    for (const h of hits) {
      const check = inspectCardRow(ctx, h, variant);
      if (!check.ok)
        continue;
      ctx.log("info", `grand_duel: 命中目标钻研战 (${profile.levelTag}) 「${check.text}」`);
      const tapX = Math.max(760, h.x - 210);
      const tapY = Math.max(80, Math.min(680, h.y + 8));
      ctx.tapRoi({ x: tapX - 60, y: tapY - 18, w: 120, h: 36 });
      ctx.sleep(1100);
      ctx.refresh();
      if (isApRecoveryOpen(ctx)) {
        closeApRecoveryPopup(ctx);
        ctx.log("info", "grand_duel: AP 不足弹出「行动力恢复」，已安全关闭（不吃苹果/石头）");
        return { ok: false, reason: "insufficient_ap", cardText: check.text, zeroPodCard: check.zeroPodCard };
      }
      if (isApInsufficientConfirm(ctx)) {
        closeQuestPopup(ctx);
        ctx.log("info", "grand_duel: 当前AP不足，已取消出击确认（不吃苹果/石头）");
        return { ok: false, reason: "insufficient_ap", cardText: check.text, zeroPodCard: check.zeroPodCard };
      }
      if (isCeStorageFull(ctx)) {
        closeCeFullPopup(ctx);
        return { ok: false, reason: "ce_storage_full", cardText: check.text, zeroPodCard: check.zeroPodCard };
      }
      if (ctx.match(GRAND_TMPL.popupEnter, GRAND_TH.ui, GRAND_ROI.popupEnter) !== null || isAtSupport(ctx)) {
        return { ok: true, cardText: check.text, zeroPodCard: check.zeroPodCard };
      }
      return { ok: false, reason: "popup_not_opened", cardText: check.text, zeroPodCard: check.zeroPodCard };
    }
    return null;
  };
  const immediate = tryOpenVisible();
  if (immediate)
    return immediate;
  scrollToTop(ctx, {
    shouldContinue: () => isQuestListReady(ctx)
  });
  let lastFp = "";
  let sameFp = 0;
  for (let step = 0;step < 12 && !ctx.cancelled(); step++) {
    const found = tryOpenVisible();
    if (found)
      return found;
    if (!isQuestListReady(ctx)) {
      ctx.log("warn", "grand_duel: 扫描期间离开钻研战列表，停止下滑");
      break;
    }
    if (isScrollbarAtBottom(ctx)) {
      ctx.log("info", "grand_duel: 滚动条已到底部，停止下滑");
      break;
    }
    const fp = ctx.imageFingerprint(GRAND_ROI.questList);
    if (fp === lastFp) {
      sameFp++;
      if (sameFp >= 2)
        break;
    } else {
      sameFp = 0;
      lastFp = fp;
    }
    swipePoints(ctx, GRAND_ROI.swipeQuestDownFrom, GRAND_ROI.swipeQuestDownTo, 280, 150);
    ctx.sleep(450);
  }
  ctx.log("warn", `grand_duel: 钻研战列表中未找到 ${profile.levelTag}${variant !== "auto" ? `(${VARIANT_CN[variant]})` : ""}`);
  return { ok: false, reason: "difficulty_not_found" };
}
function resolveStrategyQuestTitle(grandClass, difficulty, cardText, variant, tempo = "balanced") {
  const tier = normalizeGrandDifficulty(difficulty);
  let varTag = "";
  if (variant && variant !== "auto") {
    varTag = `-${variant}`;
  } else if (cardText) {
    if (cardText.indexOf("水") >= 0)
      varTag = "-water";
    else if (cardText.indexOf("风") >= 0)
      varTag = "-wind";
    else if (cardText.indexOf("火") >= 0)
      varTag = "-fire";
    else if (cardText.indexOf("土") >= 0 || cardText.indexOf("地") >= 0)
      varTag = "-earth";
  }
  return `冠位戴冠战-${grandClass}${varTag}-${tier}-${tempo}`;
}
function probeGrandDuel(ctx, grandClass, difficulty, variant = "auto") {
  const { entered, podCount: mainPods } = findGrandEntryFromMain(ctx);
  if (!entered) {
    return { ok: false, podCost: "unknown", podCount: mainPods, reason: "entry_missing" };
  }
  if (!selectGrandClass(ctx, grandClass)) {
    return { ok: false, podCost: "unknown", podCount: mainPods, reason: "class_unavailable" };
  }
  if (ctx.match(GRAND_TMPL.lockedBtn, GRAND_TH.ui, GRAND_ROI.challengeBtn)) {
    return { ok: false, podCost: "unknown", podCount: mainPods, reason: "class_locked" };
  }
  const pageZero = ctx.match(GRAND_TMPL.podZeroBanner, GRAND_TH.podCost, GRAND_ROI.podZeroBanner) !== null;
  const openRes = openQuestPopup(ctx, difficulty, variant);
  ctx.refresh();
  const listPods = readPodCount(ctx);
  const podCount = listPods ?? mainPods;
  if (!openRes.ok) {
    return {
      ok: false,
      podCost: pageZero || openRes.zeroPodCard ? "zero" : "unknown",
      podCount,
      selectedCardText: openRes.cardText,
      reason: openRes.reason ?? "quest_popup_missing"
    };
  }
  const popupCost = parsePopupPodCost(ctx);
  const podCost = popupCost !== "unknown" ? popupCost : pageZero || openRes.zeroPodCard ? "zero" : "unknown";
  return { ok: true, podCost, podCount, selectedCardText: openRes.cardText };
}
function runGrandDuel(ctx, opts) {
  const variant = opts.variant ?? "auto";
  const tempo = opts.tempo ?? "balanced";
  const tier = normalizeGrandDifficulty(opts.difficulty);
  const profile = GRAND_DIFFICULTY_PROFILES[tier];
  const apPerRun = Math.max(1, opts.estimatedApPerRun ?? profile.ap);
  const maxApBudget = Math.max(0, opts.maxApBudget ?? 0);
  const stopOnDefeat = opts.stopOnDefeat ?? true;
  ctx.log("info", `grand_duel: class=${opts.grandClass} tier=${tier}(${profile.levelTag}) variant=${variant} tempo=${tempo} runs=${opts.runs} policy=${opts.podPolicy} formation=${opts.formationMode || "(keep)"}${opts.formationId ? ":" + opts.formationId : ""}`);
  const probe = opts.preProbed ?? probeGrandDuel(ctx, opts.grandClass, opts.difficulty, variant);
  if (!probe.ok) {
    const isHardBlock = probe.reason === "ce_storage_full";
    ctx.log(isHardBlock ? "error" : "warn", `grand_duel: 探测中止 (${probe.reason ?? "unknown"})`);
    return {
      ok: !isHardBlock,
      outcome: isHardBlock ? "failed" : "unavailable",
      battlesDone: 0,
      estimatedApSpent: 0,
      podCost: probe.podCost,
      podCount: probe.podCount,
      reason: probe.reason
    };
  }
  const questTitle = resolveStrategyQuestTitle(opts.grandClass, opts.difficulty, probe.selectedCardText, variant, tempo);
  ctx.log("info", `grand_duel: 探测完成 strategyKey=${questTitle} podCount=${probe.podCount ?? "未知"} podCost=${probe.podCost}`);
  if (opts.probeOnly) {
    closeQuestPopup(ctx);
    return {
      ok: true,
      outcome: "probed",
      battlesDone: 0,
      estimatedApSpent: 0,
      podCost: probe.podCost,
      podCount: probe.podCount
    };
  }
  if (opts.podPolicy === "zero_only" && probe.podCost !== "zero") {
    ctx.log("info", `grand_duel: 仅免罐期执行，但当前消耗=${probe.podCost}，安全跳过`);
    closeQuestPopup(ctx);
    return {
      ok: true,
      outcome: "skipped_low_pod",
      battlesDone: 0,
      estimatedApSpent: 0,
      podCost: probe.podCost,
      podCount: probe.podCount,
      reason: "not_zero_pod"
    };
  }
  if (opts.podPolicy === "min_pods" && probe.podCost !== "zero") {
    if (probe.podCount === null || probe.podCount < opts.minPods) {
      ctx.log("info", `grand_duel: 当前罐数=${probe.podCount ?? "未知"} < 阈值 ${opts.minPods}，跳过本次清罐`);
      closeQuestPopup(ctx);
      return {
        ok: true,
        outcome: "skipped_low_pod",
        battlesDone: 0,
        estimatedApSpent: 0,
        podCost: probe.podCost,
        podCount: probe.podCount,
        reason: "pod_below_threshold"
      };
    }
  }
  if (maxApBudget > 0 && apPerRun > maxApBudget) {
    ctx.log("info", `grand_duel: 剩余 AP 预算 ${maxApBudget} < 单场 ${apPerRun}，跳过`);
    closeQuestPopup(ctx);
    return {
      ok: true,
      outcome: "skipped_budget",
      battlesDone: 0,
      estimatedApSpent: 0,
      podCost: probe.podCost,
      podCount: probe.podCount,
      reason: "ap_budget_exceeded"
    };
  }
  const maxRuns = opts.runs > 0 ? opts.runs : 50;
  let battlesDone = 0;
  let estimatedApSpent = 0;
  let remainingPods = probe.podCount;
  for (let i = 0;i < maxRuns && !ctx.cancelled(); i++) {
    if (maxApBudget > 0 && estimatedApSpent + apPerRun > maxApBudget) {
      ctx.log("info", `grand_duel: 达到 AP 预算上限 (${estimatedApSpent}/${maxApBudget})，停止`);
      break;
    }
    if (probe.podCost !== "zero" && remainingPods !== null && remainingPods - 1 < opts.reservePods) {
      ctx.log("info", `grand_duel: 达到风暴罐保留底线 (${remainingPods}/${opts.reservePods})，停止`);
      break;
    }
    if (i > 0) {
      const nextOpen = openQuestPopup(ctx, opts.difficulty, variant);
      if (!nextOpen.ok) {
        if (nextOpen.reason === "ce_storage_full") {
          ctx.log("error", "grand_duel: 概念礼装已满，停止连刷");
          return {
            ok: false,
            outcome: "failed",
            battlesDone,
            estimatedApSpent,
            podCost: probe.podCost,
            podCount: remainingPods,
            reason: "ce_storage_full"
          };
        }
        ctx.log("warn", `grand_duel: 再次打开副本弹窗失败 (${nextOpen.reason ?? "unknown"})，结束连刷`);
        break;
      }
      ctx.refresh();
      const curCost = parsePopupPodCost(ctx);
      if (opts.podPolicy === "zero_only" && curCost !== "zero" && !nextOpen.zeroPodCard) {
        ctx.log("info", `grand_duel: 消耗状态变为 ${curCost}，结束免罐连刷`);
        closeQuestPopup(ctx);
        break;
      }
    }
    const enter = ctx.match(GRAND_TMPL.popupEnter, GRAND_TH.ui, GRAND_ROI.popupEnter);
    if (!enter && !isAtSupport(ctx)) {
      ctx.log("error", "grand_duel: 未识别到「任务开始」按钮或助战界面，fail-closed");
      return {
        ok: false,
        outcome: "failed",
        battlesDone,
        estimatedApSpent,
        podCost: probe.podCost,
        podCount: remainingPods,
        reason: "enter_btn_missing"
      };
    }
    if (enter) {
      ctx.tapHit(enter);
      ctx.sleep(1500);
      ctx.refresh();
      if (isCeStorageFull(ctx)) {
        closeCeFullPopup(ctx);
        ctx.log("error", "grand_duel: 点击任务开始后弹出「概念礼装数已超上限」，停机");
        return {
          ok: false,
          outcome: "failed",
          battlesDone,
          estimatedApSpent,
          podCost: probe.podCost,
          podCount: remainingPods,
          reason: "ce_storage_full"
        };
      }
    }
    try {
      const br = runQuestBattleTS(ctx, {
        questTitle,
        strategy: opts.strategy || "smart",
        battleProfile: tempo === "safe" ? "safe" : "fast",
        maxTurn: opts.maxTurn ?? 40,
        apples: Math.max(0, opts.apples ?? 0),
        appleKind: opts.appleKind ?? 0,
        formationMode: opts.formationMode,
        formationId: opts.formationId,
        plan: opts.plan,
        supportTemplate: opts.supportTemplate
      });
      if (br.outcome !== "won")
        throw new Error(`quest_battle_${br.outcome}`);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      ctx.log("warn", `grand_duel: 第 ${i + 1} 场战斗异常/未通过: ${msg}`);
      if (stopOnDefeat) {
        return {
          ok: true,
          outcome: "failed_battle",
          battlesDone,
          estimatedApSpent,
          podCost: probe.podCost,
          podCount: remainingPods,
          reason: msg
        };
      }
      continue;
    }
    advanceSettlement(ctx, {
      isDonePage: (c) => isMainInterface(c) || c.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) !== null,
      isNonSettlePage: (c) => isMainInterface(c) || isAtSupport(c) || c.match(GRAND_TMPL.pageTitle, GRAND_TH.ui, GRAND_ROI.pageTitle) !== null,
      doneLabel: "冠位戴冠战界面",
      timeoutMs: 90000
    });
    battlesDone++;
    estimatedApSpent += apPerRun;
    if (probe.podCost !== "zero" && remainingPods !== null && remainingPods > 0) {
      remainingPods--;
    }
    ctx.log("info", `grand_duel: 已完成第 ${battlesDone}/${maxRuns} 场（估算已用 ${estimatedApSpent} AP）`);
  }
  return {
    ok: true,
    outcome: "completed",
    battlesDone,
    estimatedApSpent,
    podCost: probe.podCost,
    podCount: remainingPods
  };
}

// games/fgo/flows/_shared/login.ts
var MENU_ROI = { x: 1104, y: 613, w: 163, h: 63 };
var START_ROI = { x: 291, y: 568, w: 684, h: 152 };
var TAP_HINT_ROI = { x: 450, y: 600, w: 380, h: 110 };
var NOTICE_TITLE_ROI = { x: 500, y: 0, w: 280, h: 80 };
var NOTICE_CLOSE_ROI = { x: 1190, y: 0, w: 90, h: 80 };
var GUIDE_CLOSE_ROI = { x: 1180, y: 0, w: 100, h: 90 };
var NETWORK_ROI = { x: 703, y: 529, w: 271, h: 68 };
var LOGIN_TH = {
  menu: 0.05,
  start: 0.02,
  tapHint: 0.04,
  notice: 0.04,
  noticeClose: 0.05,
  guideClose: 0.05,
  network: 0.05
};
function tapMatch2(ctx, name, roi, threshold) {
  const hit = ctx.match(name, threshold, roi);
  if (!hit)
    return false;
  ctx.tapHit(hit);
  ctx.log("info", `login: 已点击 ${name}`);
  return true;
}
function runLogin(ctx, opts) {
  const pkg = opts?.pkg?.trim() || "com.bilibili.fatego";
  const timeoutMs = opts?.timeoutMs && opts.timeoutMs > 0 ? opts.timeoutMs : 150000;
  try {
    const res = ctx.callNative("fgo.launch-app", JSON.stringify({ pkg }));
    if (res?.ok) {
      ctx.log("info", `login: 已请求启动 ${pkg}，等待主界面`);
    } else {
      ctx.log("warn", `login: 启动游戏不可用（${res?.error ?? "unsupported"}），按已打开游戏继续等待主界面`);
    }
  } catch (e) {
    ctx.log("warn", `login: 启动游戏调用异常（${String(e)}），继续等待主界面`);
  }
  const deadline = Date.now() + timeoutMs;
  while (!ctx.cancelled()) {
    if (Date.now() > deadline) {
      ctx.log("error", `login: 登录超时（${timeoutMs}ms）`);
      return false;
    }
    ctx.refresh();
    if (ctx.match("menu", LOGIN_TH.menu, MENU_ROI) !== null) {
      ctx.log("info", "login: 已登录到主界面");
      return true;
    }
    if (ctx.match("login/notice", LOGIN_TH.notice, NOTICE_TITLE_ROI) !== null) {
      if (tapMatch2(ctx, "login/notice_close", NOTICE_CLOSE_ROI, LOGIN_TH.noticeClose)) {
        ctx.sleep(1500);
        continue;
      }
    }
    if (tapMatch2(ctx, "login/guide_close", GUIDE_CLOSE_ROI, LOGIN_TH.guideClose)) {
      ctx.sleep(1500);
      continue;
    }
    if (tapMatch2(ctx, "login/start", START_ROI, LOGIN_TH.start)) {
      ctx.sleep(2000);
      continue;
    }
    if (tapMatch2(ctx, "login/tap_hint", TAP_HINT_ROI, LOGIN_TH.tapHint)) {
      ctx.sleep(1500);
      continue;
    }
    if (tapMatch2(ctx, "networkerror", NETWORK_ROI, LOGIN_TH.network)) {
      ctx.sleep(1200);
      continue;
    }
    ctx.sleep(800);
  }
  return false;
}

// games/fgo/flows/_shared/data/places_data.ts
var PLACES = [{ k: "list", p: "0" }, { k: "list", p: "1" }, { k: "list", p: "2" }, { k: "list", p: "4" }, { k: "list", p: "5" }, { k: "list", p: "0-0" }, { k: "list", p: "1-0" }, { k: "list", p: "1-1" }, { k: "list", p: "1-2" }, { k: "list", p: "1-3" }, { k: "list", p: "1-4" }, { k: "list", p: "1-5" }, { k: "list", p: "1-6" }, { k: "list", p: "1-7" }, { k: "list", p: "2-0" }, { k: "list", p: "2-1" }, { k: "list", p: "2-2" }, { k: "list", p: "2-3" }, { k: "list", p: "3-0" }, { k: "list", p: "3-1" }, { k: "list", p: "3-2" }, { k: "list", p: "3-3" }, { k: "list", p: "3-4" }, { k: "list", p: "3-5" }, { k: "list", p: "3-6" }, { k: "list", p: "3-7" }, { k: "list", p: "4-0" }, { k: "list", p: "4-1" }, { k: "ordael", p: "5-1", x: 1103, y: 183 }, { k: "map", p: "1-0-0", x: 770, y: 415 }, { k: "map", p: "1-0-1", x: 898, y: 910 }, { k: "map", p: "1-0-2", x: 1397, y: 635 }, { k: "map", p: "1-0-3", x: 1483, y: 318 }, { k: "map", p: "1-0-4", x: 1941, y: 869 }, { k: "map", p: "1-0-5", x: 582, y: 748 }, { k: "map", p: "1-0-6", x: 374, y: 1006 }, { k: "map", p: "1-0-7", x: 382, y: 552 }, { k: "map", p: "1-1-0", x: 1689, y: 385 }, { k: "map", p: "1-1-1", x: 1536, y: 314 }, { k: "map", p: "1-1-2", x: 1227, y: 557 }, { k: "map", p: "1-1-3", x: 1576, y: 634 }, { k: "map", p: "1-1-4", x: 1554, y: 883 }, { k: "map", p: "1-1-5", x: 1030, y: 780 }, { k: "map", p: "1-1-6", x: 864, y: 424 }, { k: "map", p: "1-1-7", x: 1030, y: 212 }, { k: "map", p: "1-1-8", x: 1754, y: 1086 }, { k: "map", p: "1-1-9", x: 504, y: 933 }, { k: "map", p: "1-2-0", x: 1696, y: 888 }, { k: "map", p: "1-2-1", x: 1408, y: 843 }, { k: "map", p: "1-2-2", x: 1268, y: 680 }, { k: "map", p: "1-2-3", x: 1067, y: 557 }, { k: "map", p: "1-2-4", x: 793, y: 676 }, { k: "map", p: "1-2-5", x: 721, y: 381 }, { k: "map", p: "1-2-6", x: 941, y: 923 }, { k: "map", p: "1-2-7", x: 430, y: 923 }, { k: "map", p: "1-2-8", x: 1538, y: 1121 }, { k: "map", p: "1-2-9", x: 534, y: 208 }, { k: "map", p: "1-2-10", x: 1341, y: 273 }, { k: "map", p: "1-3-0", x: 1301, y: 1101 }, { k: "map", p: "1-3-1", x: 1634, y: 1054 }, { k: "map", p: "1-3-2", x: 1958, y: 747 }, { k: "map", p: "1-3-3", x: 1523, y: 311 }, { k: "map", p: "1-3-4", x: 978, y: 328 }, { k: "map", p: "1-3-5", x: 586, y: 211 }, { k: "map", p: "1-3-6", x: 820, y: 714 }, { k: "map", p: "1-3-7", x: 290, y: 911 }, { k: "map", p: "1-3-8", x: 1944, y: 277 }, { k: "map", p: "1-3-9", x: 247, y: 418 }, { k: "map", p: "1-3-10", x: 798, y: 1173 }, { k: "map", p: "1-4-0", x: 1858, y: 247 }, { k: "map", p: "1-4-1", x: 1990, y: 546 }, { k: "map", p: "1-4-2", x: 1504, y: 593 }, { k: "map", p: "1-4-3", x: 703, y: 630 }, { k: "map", p: "1-4-4", x: 680, y: 1066 }, { k: "map", p: "1-4-5", x: 660, y: 268 }, { k: "map", p: "1-4-6", x: 1387, y: 274 }, { k: "map", p: "1-4-7", x: 1553, y: 1017 }, { k: "map", p: "1-4-8", x: 201, y: 766 }, { k: "map", p: "1-5-0", x: 960, y: 380 }, { k: "map", p: "1-5-1", x: 760, y: 451 }, { k: "map", p: "1-5-2", x: 910, y: 633 }, { k: "map", p: "1-5-3", x: 797, y: 970 }, { k: "map", p: "1-5-4", x: 1044, y: 950 }, { k: "map", p: "1-5-5", x: 1223, y: 984 }, { k: "map", p: "1-5-6", x: 1413, y: 1046 }, { k: "map", p: "1-5-7", x: 208, y: 727 }, { k: "map", p: "1-5-8", x: 1366, y: 503 }, { k: "map", p: "1-5-9", x: 1146, y: 570 }, { k: "map", p: "1-5-10", x: 1647, y: 1014 }, { k: "map", p: "1-5-11", x: 1883, y: 874 }, { k: "map", p: "1-5-12", x: 2031, y: 658 }, { k: "map", p: "1-5-13", x: 1623, y: 540 }, { k: "map", p: "1-6-0", x: 733, y: 988 }, { k: "map", p: "1-6-1", x: 996, y: 886 }, { k: "map", p: "1-6-2", x: 1340, y: 710 }, { k: "map", p: "1-6-3", x: 1254, y: 331 }, { k: "map", p: "1-6-4", x: 1008, y: 604 }, { k: "map", p: "1-6-5", x: 1093, y: 191 }, { k: "map", p: "1-6-6", x: 763, y: 326 }, { k: "map", p: "1-6-7", x: 397, y: 753 }, { k: "map", p: "1-6-8", x: 414, y: 498 }, { k: "map", p: "1-6-9", x: 458, y: 1070 }, { k: "map", p: "1-6-10", x: 1724, y: 776 }, { k: "map", p: "1-6-11", x: 1591, y: 891 }, { k: "map", p: "1-6-12", x: 1740, y: 980 }, { k: "map", p: "1-6-13", x: 1740, y: 474 }, { k: "map", p: "1-7-0", x: 652, y: 653 }, { k: "map", p: "1-7-1", x: 447, y: 545 }, { k: "map", p: "1-7-2", x: 263, y: 456 }, { k: "map", p: "1-7-3", x: 660, y: 961 }, { k: "map", p: "1-7-4", x: 1184, y: 1030 }, { k: "map", p: "1-7-5", x: 1334, y: 1253 }, { k: "map", p: "1-7-6", x: 1418, y: 1456 }, { k: "map", p: "1-7-7", x: 1675, y: 1107 }, { k: "map", p: "1-7-8", x: 1240, y: 581 }, { k: "map", p: "1-7-9", x: 1392, y: 518 }, { k: "map", p: "1-7-10", x: 989, y: 608 }, { k: "map", p: "1-7-11", x: 860, y: 530 }, { k: "map", p: "1-7-12", x: 1678, y: 256 }, { k: "map", p: "1-7-13", x: 400, y: 239 }, { k: "map", p: "2-0-0", x: 430, y: 1303 }, { k: "map", p: "2-0-1", x: 695, y: 1028 }, { k: "map", p: "2-0-2", x: 1274, y: 991 }, { k: "map", p: "2-0-3", x: 1989, y: 1169 }, { k: "map", p: "2-0-4", x: 1787, y: 715 }, { k: "map", p: "2-0-5", x: 632, y: 743 }, { k: "map", p: "2-0-6", x: 314, y: 966 }, { k: "map", p: "2-0-7", x: 527, y: 134 }, { k: "map", p: "2-0-8", x: 2160, y: 1386 }, { k: "map", p: "2-0-9", x: 2209, y: 1032 }, { k: "map", p: "2-1-0", x: 1384, y: 1212 }, { k: "map", p: "2-1-1", x: 1359, y: 1398 }, { k: "map", p: "2-1-2", x: 1234, y: 1546 }, { k: "map", p: "2-1-3", x: 1555, y: 2039 }, { k: "map", p: "2-1-4", x: 1868, y: 1308 }, { k: "map", p: "2-1-5", x: 1320, y: 887 }, { k: "map", p: "2-1-6", x: 1082, y: 648 }, { k: "map", p: "2-1-7", x: 753, y: 1789 }, { k: "map", p: "2-1-8", x: 970, y: 1402 }, { k: "map", p: "2-1-9", x: 2009, y: 1608 }, { k: "map", p: "2-1-10", x: 347, y: 1281 }, { k: "map", p: "2-1-11", x: 672, y: 944 }, { k: "map", p: "2-2-0", x: 1146, y: 791 }, { k: "map", p: "2-2-1", x: 1075, y: 549 }, { k: "map", p: "2-2-2", x: 1369, y: 443 }, { k: "map", p: "2-2-3", x: 1746, y: 1237 }, { k: "map", p: "2-2-4", x: 1330, y: 1355 }, { k: "map", p: "2-2-5", x: 1895, y: 1072 }, { k: "map", p: "2-2-6", x: 1215, y: 237 }, { k: "map", p: "2-2-7", x: 397, y: 742 }, { k: "map", p: "2-3-0", x: 880, y: 1345 }, { k: "map", p: "2-3-1", x: 544, y: 1258 }, { k: "map", p: "2-3-2", x: 1201, y: 657 }, { k: "map", p: "2-3-3", x: 1538, y: 637 }, { k: "map", p: "2-3-4", x: 2029, y: 206 }, { k: "map", p: "2-3-5", x: 769, y: 257 }, { k: "map", p: "2-3-6", x: 1767, y: 385 }, { k: "map", p: "2-3-7", x: 460, y: 528 }, { k: "map", p: "2-3-8", x: 1275, y: 1342 }, { k: "map", p: "2-3-9", x: 1018, y: 962 }, { k: "map", p: "2-3-10", x: 443, y: 1023 }, { k: "map", p: "3-0-0", x: 254, y: 1216 }, { k: "map", p: "3-0-1", x: 414, y: 947 }, { k: "map", p: "3-0-2", x: 283, y: 696 }, { k: "map", p: "3-0-3", x: 610, y: 435 }, { k: "map", p: "3-0-4", x: 884, y: 481 }, { k: "map", p: "3-0-5", x: 1070, y: 598 }, { k: "map", p: "3-0-6", x: 946, y: 769 }, { k: "map", p: "3-0-7", x: 806, y: 1041 }, { k: "map", p: "3-0-8", x: 1646, y: 1172 }, { k: "map", p: "3-0-9", x: 1157, y: 1295 }, { k: "map", p: "3-0-10", x: 1014, y: 299 }, { k: "map", p: "3-0-11", x: 1643, y: 549 }, { k: "map", p: "3-0-12", x: 1643, y: 367 }, { k: "map", p: "3-0-13", x: 2052, y: 1064 }, { k: "map", p: "3-1-0", x: 1944, y: 1329 }, { k: "map", p: "3-1-1", x: 1627, y: 1355 }, { k: "map", p: "3-1-2", x: 1749, y: 995 }, { k: "map", p: "3-1-3", x: 1389, y: 1161 }, { k: "map", p: "3-1-4", x: 1283, y: 909 }, { k: "map", p: "3-1-5", x: 898, y: 964 }, { k: "map", p: "3-1-6", x: 484, y: 889 }, { k: "map", p: "3-1-7", x: 535, y: 252 }, { k: "map", p: "3-1-8", x: 932, y: 1252 }, { k: "map", p: "3-1-9", x: 1490, y: 556 }, { k: "map", p: "3-1-10", x: 829, y: 529 }, { k: "map", p: "3-2-0", x: 1572, y: 1086 }, { k: "map", p: "3-2-1", x: 1386, y: 1284 }, { k: "map", p: "3-2-2", x: 1114, y: 1229 }, { k: "map", p: "3-2-3", x: 1838, y: 1135 }, { k: "map", p: "3-2-4", x: 1452, y: 929 }, { k: "map", p: "3-2-5", x: 1280, y: 795 }, { k: "map", p: "3-2-6", x: 863, y: 1079 }, { k: "map", p: "3-2-7", x: 589, y: 913 }, { k: "map", p: "3-2-8", x: 564, y: 649 }, { k: "map", p: "3-2-9", x: 847, y: 336 }, { k: "map", p: "3-2-10", x: 1632, y: 552 }, { k: "map", p: "3-3-0", x: 749, y: 472 }, { k: "map", p: "3-3-1", x: 1070, y: 759 }, { k: "map", p: "3-3-2", x: 1320, y: 686 }, { k: "map", p: "3-3-3", x: 1424, y: 332 }, { k: "map", p: "3-3-4", x: 752, y: 775 }, { k: "map", p: "3-3-5", x: 1192, y: 964 }, { k: "map", p: "3-3-6", x: 489, y: 1204 }, { k: "map", p: "3-3-7", x: 1187, y: 1332 }, { k: "map", p: "3-3-8", x: 2020, y: 842 }, { k: "map", p: "3-3-9", x: 1677, y: 689 }, { k: "map", p: "3-4-0", x: 2123, y: 936 }, { k: "map", p: "3-4-1", x: 1827, y: 844 }, { k: "map", p: "3-4-2", x: 1500, y: 396 }, { k: "map", p: "3-4-3", x: 895, y: 286 }, { k: "map", p: "3-4-4", x: 658, y: 492 }, { k: "map", p: "3-4-5", x: 394, y: 430 }, { k: "map", p: "3-4-6", x: 643, y: 1282 }, { k: "map", p: "3-4-7", x: 1203, y: 1050 }, { k: "map", p: "3-4-8", x: 809, y: 822 }, { k: "map", p: "3-5-0", x: 412, y: 830 }, { k: "map", p: "3-5-1", x: 786, y: 961 }, { k: "map", p: "3-5-2", x: 1052, y: 1158 }, { k: "map", p: "3-5-3", x: 1724, y: 1132 }, { k: "map", p: "3-5-4", x: 1204, y: 1084 }, { k: "map", p: "3-5-5", x: 1204, y: 1215 }, { k: "map", p: "3-5-6", x: 1206, y: 1352 }, { k: "map", p: "3-5-7", x: 1204, y: 806 }, { k: "map", p: "3-5-8", x: 1206, y: 622 }, { k: "map", p: "3-5-9", x: 1207, y: 450 }, { k: "map", p: "3-5-10", x: 2024, y: 982 }, { k: "map", p: "4-0-0", x: 492, y: 966 }, { k: "map", p: "4-0-1", x: 817, y: 970 }, { k: "map", p: "4-0-2", x: 1083, y: 904 }, { k: "map", p: "4-0-3", x: 1884, y: 341 }, { k: "map", p: "4-0-4", x: 1200, y: 496 }, { k: "map", p: "4-0-5", x: 1198, y: 350 }, { k: "map", p: "4-0-6", x: 1201, y: 698 }, { k: "map", p: "4-0-7", x: 1470, y: 1142 }, { k: "map", p: "4-0-8", x: 1395, y: 552 }, { k: "map", p: "4-0-9", x: 1435, y: 341 }, { k: "map", p: "4-0-10", x: 2087, y: 789 }, { k: "map", p: "4-0-11", x: 447, y: 242 }, { k: "map", p: "4-0-12", x: 740, y: 556 }, { k: "map", p: "3-6-0", x: 444, y: 1341 }, { k: "map", p: "3-6-1", x: 684, y: 1342 }, { k: "map", p: "3-6-2", x: 1341, y: 1104 }, { k: "map", p: "3-6-3", x: 1149, y: 866 }, { k: "map", p: "3-6-4", x: 1770, y: 962 }, { k: "map", p: "3-6-5", x: 2120, y: 919 }, { k: "map", p: "3-6-6", x: 1409, y: 787 }, { k: "map", p: "3-6-7", x: 1883, y: 1139 }, { k: "map", p: "3-6-8", x: 1095, y: 649 }, { k: "map", p: "3-6-9", x: 1043, y: 361 }, { k: "map", p: "3-6-10", x: 1055, y: 246 }, { k: "map", p: "3-6-11", x: 1197, y: 172 }, { k: "map", p: "3-6-12", x: 1234, y: 318 }, { k: "map", p: "3-6-13", x: 1757, y: 775 }, { k: "map", p: "3-6-14", x: 1540, y: 1002 }, { k: "map", p: "3-6-15", x: 2234, y: 1184 }, { k: "map", p: "4-1-0", x: 1474, y: 864 }, { k: "map", p: "4-1-1", x: 1760, y: 762 }, { k: "map", p: "4-1-2", x: 1226, y: 1033 }, { k: "map", p: "4-1-3", x: 778, y: 702 }, { k: "map", p: "4-1-4", x: 886, y: 1198 }, { k: "map", p: "4-1-5", x: 374, y: 1227 }, { k: "map", p: "4-1-6", x: 894, y: 919 }, { k: "map", p: "4-1-7", x: 1375, y: 678 }, { k: "map", p: "4-1-8", x: 1683, y: 1198 }, { k: "map", p: "4-1-9", x: 1272, y: 1289 }, { k: "map", p: "4-1-10", x: 2086, y: 1307 }, { k: "map", p: "4-1-11", x: 1178, y: 433 }, { k: "map", p: "4-1-12", x: 1192, y: 272 }, { k: "map", p: "4-1-13", x: 1170, y: 815 }, { k: "map", p: "4-1-14", x: 197, y: 949 }, { k: "map", p: "4-1-15", x: 581, y: 301 }, { k: "mictlan", p: "3-7-0", x: 822, y: 507 }, { k: "mictlan", p: "3-7-1", x: 743, y: 375 }, { k: "mictlan", p: "3-7-2", x: 665, y: 494, f: 1 }, { k: "mictlan", p: "3-7-3", x: 566, y: 356, f: 1 }, { k: "mictlan", p: "3-7-10", x: 923, y: 376, f: 2 }, { k: "mictlan", p: "3-7-5", x: 638, y: 360, f: 2 }, { k: "mictlan", p: "3-7-4", x: 572, y: 293, f: 2 }, { k: "mictlan", p: "3-7-6", x: 517, y: 461, f: 3 }, { k: "mictlan", p: "3-7-7", x: 638, y: 350, f: 3 }, { k: "mictlan", p: "3-7-8", x: 823, y: 360, f: 4 }, { k: "mictlan", p: "3-7-9", x: 494, y: 302, f: 4 }, { k: "mictlan", p: "3-7-11", x: 638, y: 323, f: 5 }, { k: "mictlan", p: "3-7-15", x: 896, y: 371, f: 6 }, { k: "mictlan", p: "3-7-12", x: 638, y: 460, f: 7 }, { k: "mictlan", p: "3-7-13", x: 638, y: 342, f: 7 }, { k: "mictlan", p: "3-7-14", x: 638, y: 360, f: 8 }, { k: "ordael", p: "5-0-0", x: 652, y: 188, l: 1 }, { k: "ordael", p: "5-0-1", x: 596, y: 222, l: 1 }, { k: "ordael", p: "5-0-2", x: 918, y: 342, l: 2 }, { k: "ordael", p: "5-0-3", x: 378, y: 264 }, { k: "ordael", p: "5-0-4", x: 732, y: 620, l: 2 }, { k: "ordael", p: "5-0-5", x: 566, y: 165, l: 1 }, { k: "ordael", p: "5-0-6", x: 437, y: 473 }, { k: "ordael", p: "5-0-7", x: 905, y: 238, l: 1 }, { k: "ordael", p: "5-0-8", x: 401, y: 338 }, { k: "ordael", p: "5-0-9", x: 604, y: 640, l: 1 }, { k: "ordael", p: "5-0-10", x: 873, y: 357, l: 1 }, { k: "ordael", p: "5-0-11" }, { k: "ordael", p: "5-0-12", x: 475, y: 332 }, { k: "ordael", p: "5-0-13", x: 670, y: 627, l: 2, m: [0, 1, 0, 0] }, { k: "ordael", p: "5-0-14", x: 838, y: 467 }, { k: "map", p: "5-1-0", x: 805, y: 1684 }, { k: "map", p: "5-1-1", x: 1222, y: 1723 }, { k: "map", p: "5-1-2", x: 1197, y: 1321 }, { k: "map", p: "5-1-3", x: 980, y: 1046 }, { k: "map", p: "5-1-4", x: 1010, y: 1238 }, { k: "map", p: "5-1-5", x: 1391, y: 1055 }, { k: "map", p: "5-1-6", x: 824, y: 930 }, { k: "map", p: "5-1-7", x: 1830, y: 1355 }, { k: "map", p: "5-1-8", x: 1654, y: 1176 }, { k: "map", p: "5-1-9", x: 562, y: 1373 }, { k: "map", p: "5-1-10", x: 793, y: 1121 }];
var PLACE_INDEX = new Map(PLACES.map((e) => [e.k + ":" + e.p, e]));
function findPlace(kind, path) {
  return PLACE_INDEX.get(kind + ":" + path) ?? null;
}

// games/fgo/flows/_shared/nav_data.ts
var WF_UNRELEASED_CN = 1 << 0;
var WF_HAS_2D_MAP = 1 << 1;
var WF_BLANK_EARTH = 1 << 2;
var WF_HAS_FREE_QUEST = 1 << 3;
var WF_IS_EVENT = 1 << 4;
var WF_MAIN_SCENARIO = 1 << 5;
var SF_BLANK_EARTH = 1 << 0;
var SF_GEO_DEG1000 = 1 << 1;
var SF_DUP_NAME_ON_MAP = 1 << 2;
var QF_RAID = 1 << 0;
var QF_NO_CONTINUE = 1 << 1;
var QF_HIGH_DIFF = 1 << 2;
var QF_GRAND = 1 << 3;
var warCache = new Map;
var questCache = new Map;
function callNavQuery(ctx, args) {
  try {
    const raw = ctx.callNative("fgo.nav-query", JSON.stringify(args));
    if (!raw || typeof raw !== "object")
      return null;
    return raw;
  } catch (err) {
    ctx.log("warn", `nav_data: fgo.nav-query 失败: ${err instanceof Error ? err.message : String(err)}`);
    return null;
  }
}
function getNavWar(ctx, warId, opts) {
  const key = `${warId}:${opts?.mapId ?? ""}:${opts?.includeQuests ? 1 : 0}:${opts?.includeRoads ? 1 : 0}:${opts?.offset ?? 0}:${opts?.limit ?? 160}`;
  const cached = warCache.get(key);
  if (cached)
    return cached;
  const res = callNavQuery(ctx, {
    op: "war",
    warId,
    mapId: opts?.mapId,
    includeQuests: opts?.includeQuests === true,
    includeRoads: opts?.includeRoads === true,
    offset: opts?.offset ?? 0,
    limit: opts?.limit ?? 160
  });
  if (!res)
    return null;
  const typed = res;
  if (typed.found)
    warCache.set(key, typed);
  return typed;
}
function getAllWarSpots(ctx, warId, mapId) {
  const spots = [];
  let war;
  let maps = [];
  let offset = 0;
  for (let page = 0;page < 16; page++) {
    const res = getNavWar(ctx, warId, { mapId, includeQuests: false, offset, limit: 160 });
    if (!res || !res.found || !res.war)
      return null;
    war = res.war;
    maps = res.maps ?? [];
    const batch = res.spots ?? [];
    if (batch.length === 0)
      break;
    for (const s of batch)
      spots.push(s);
    if (!res.truncated)
      break;
    offset += batch.length;
  }
  return war ? { war, maps, spots } : null;
}
function findNavSpotsByName(ctx, warId, name, mapId, includeQuests = true) {
  const res = callNavQuery(ctx, { op: "find_spots", warId, name: name.trim(), mapId, includeQuests });
  if (!res || res.found !== true || !Array.isArray(res.spots))
    return [];
  return res.spots;
}
function getNavQuest(ctx, questId) {
  const cached = questCache.get(questId);
  if (cached)
    return cached;
  const res = callNavQuery(ctx, { op: "quest", questId });
  if (!res)
    return null;
  const typed = res;
  if (typed.found)
    questCache.set(questId, typed);
  return typed;
}
function getSpotDisplayNames(spot) {
  const out = [];
  if (spot.name)
    out.push(spot.name);
  for (const al of spot.aliases) {
    if (al && !out.includes(al))
      out.push(al);
  }
  return out;
}
function normalizeSpotLabel(raw) {
  return raw.replace(/\s+/g, "").replace(/[！-～]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 65248)).replace(/[－—–‐‑]/g, "-").toUpperCase();
}

// games/fgo/flows/_shared/quest_list_select.ts
var QUEST_LIST_TEMPLATE = "map/quest_enter";
var QUEST_LIST_THRESHOLD = 0.04;
var QUEST_LIST_ROI = { x: 600, y: 88, w: 640, h: 562 };
var QUEST_LIST_VIEWPORT = QUEST_LIST_ROI;
var QUEST_ROW = {
  topOffset: 99,
  bottomOffset: 42,
  dedupeDy: 48,
  stablePx: 12
};
function questRowBounds(centerY) {
  return {
    top: centerY - QUEST_ROW.topOffset,
    bottom: centerY + QUEST_ROW.bottomOffset
  };
}
function isCompleteVisibleQuestRow(hit, viewport = QUEST_LIST_VIEWPORT) {
  const bounds = questRowBounds(hit.y);
  return bounds.top >= viewport.y && bounds.bottom <= viewport.y + viewport.h && hit.x >= viewport.x && hit.x <= viewport.x + viewport.w;
}
function pickTopmostCompleteQuestRow(hits, viewport = QUEST_LIST_VIEWPORT) {
  const complete = hits.filter((h) => isCompleteVisibleQuestRow(h, viewport));
  if (complete.length === 0)
    return null;
  complete.sort((a, b) => a.y - b.y || a.score - b.score);
  const rows = [];
  for (const h of complete) {
    const last = rows[rows.length - 1];
    if (last && Math.abs(h.y - last.y) < QUEST_ROW.dedupeDy) {
      if (h.score < last.score)
        rows[rows.length - 1] = h;
      continue;
    }
    rows.push(h);
  }
  return rows[0] ?? null;
}
function scanQuestList(ctx) {
  try {
    const hits = ctx.matchAll(QUEST_LIST_TEMPLATE, QUEST_LIST_THRESHOLD, QUEST_LIST_ROI, 16);
    if (hits.length === 0)
      return { status: "none", hit: null, total: 0 };
    if (isMainInterface(ctx))
      return { status: "none", hit: null, total: 0 };
    const top = pickTopmostCompleteQuestRow(hits);
    if (!top)
      return { status: "clipped", hit: null, total: hits.length };
    return { status: "ready", hit: top, total: hits.length };
  } catch (err) {
    return {
      status: "error",
      hit: null,
      total: 0,
      reason: err instanceof Error ? err.message : String(err)
    };
  }
}
function selectTopmostVisibleQuest(ctx, opts) {
  const attempts = Math.max(1, Math.trunc(opts?.attempts ?? 3));
  const intervalMs = Math.max(0, Math.trunc(opts?.intervalMs ?? 120));
  let lastReady = null;
  let lastStatus = "none";
  let lastTotal = 0;
  let lastReason;
  for (let i = 0;i < attempts; i++) {
    if (ctx.cancelled())
      return { status: "cancelled", hit: null, total: lastTotal };
    try {
      ctx.refresh();
    } catch (err) {
      return {
        status: "error",
        hit: null,
        total: 0,
        reason: err instanceof Error ? err.message : String(err)
      };
    }
    const scan = scanQuestList(ctx);
    lastStatus = scan.status;
    lastTotal = scan.total;
    lastReason = scan.reason;
    if (scan.status === "none")
      return { status: "none", hit: null, total: 0 };
    if (scan.status === "error") {
      return { status: "error", hit: null, total: 0, reason: scan.reason };
    }
    if (scan.status === "ready" && scan.hit) {
      if (lastReady && Math.abs(scan.hit.y - lastReady.y) <= QUEST_ROW.stablePx && Math.abs(scan.hit.x - lastReady.x) <= QUEST_ROW.stablePx) {
        return { status: "selected", hit: scan.hit, total: scan.total };
      }
      lastReady = scan.hit;
    } else {
      lastReady = null;
    }
    if (i + 1 < attempts)
      ctx.sleep(intervalMs);
  }
  if (lastStatus === "clipped")
    return { status: "clipped", hit: null, total: lastTotal };
  if (lastStatus === "error") {
    return { status: "error", hit: null, total: 0, reason: lastReason };
  }
  return { status: "unstable", hit: null, total: lastTotal, reason: lastReason };
}

// games/fgo/flows/_shared/special_nav.ts
var ATLAS_MAP_BINDINGS = {
  100: { atlasKey: "1-0", mapId: 100, sx: 1.2504, ox: -77.7, sy: 1.2378, oy: -81.8 },
  101: { atlasKey: "1-1", mapId: 101, sx: 1.2452, ox: -75.1, sy: 1.2375, oy: -84 },
  102: { atlasKey: "1-2", mapId: 102, sx: 1.2471, ox: -77.1, sy: 1.2421, oy: -82.9 },
  103: { atlasKey: "1-3", mapId: 103, sx: 1.2515, ox: -83.8, sy: 1.2443, oy: -87.6 },
  104: { atlasKey: "1-4", mapId: 104, sx: 1.2491, ox: -77.9, sy: 1.2477, oy: -105.1 },
  105: { atlasKey: "1-5", mapId: 105, sx: 1.2525, ox: -82.1, sy: 1.2566, oy: -95.8 },
  106: { atlasKey: "1-6", mapId: 106, sx: 1.2491, ox: -79, sy: 1.2438, oy: -84.6 },
  107: { atlasKey: "1-7", mapId: 107, sx: 1.2519, ox: -80.3, sy: 1.2569, oy: -92.1 },
  201: { atlasKey: "2-0", mapId: 201, sx: 1.2525, ox: -82.2, sy: 1.2726, oy: -115.4 },
  202: { atlasKey: "2-1", mapId: 20201, sx: 1.2493, ox: -78.8, sy: 1.2518, oy: -90.3 },
  203: { atlasKey: "2-2", mapId: 20301, sx: 1.2495, ox: -78.3, sy: 1.2423, oy: -81.3 },
  204: { atlasKey: "2-3", mapId: 20401, sx: 1.2506, ox: -79, sy: 1.2496, oy: -84.9 },
  301: { atlasKey: "3-0", mapId: 301, sx: 1.2498, ox: -79.1, sy: 1.2569, oy: -89 },
  302: { atlasKey: "3-1", mapId: 30201, sx: 1.252, ox: -81.7, sy: 1.2675, oy: -100.1 },
  303: { atlasKey: "3-2", mapId: 30301, sx: 1.2471, ox: -75.9, sy: 1.2601, oy: -90.1 },
  304: { atlasKey: "3-3", mapId: 30401, sx: 1.2525, ox: -82.5, sy: 1.2447, oy: -78.4 },
  305: { atlasKey: "3-4", mapId: 30501, sx: 1.2528, ox: -82.1, sy: 1.2596, oy: -109.2 },
  306: { atlasKey: "3-5", mapId: 30601, sx: 1.2497, ox: -79, sy: 1.2435, oy: -85.7 },
  307: { atlasKey: "4-0", mapId: 30702, sx: 1.2512, ox: -81.1, sy: 1.2564, oy: -87 },
  308: { atlasKey: "3-6", mapId: 30801, sx: 1.2505, ox: -80.8, sy: 1.2532, oy: -86.5 },
  310: { atlasKey: "4-1", mapId: 31001, sx: 1.2523, ox: -81.6, sy: 1.2556, oy: -90.9 },
  402: { atlasKey: "5-1", mapId: 402, sx: 1.2482, ox: -77.3, sy: 1.2622, oy: -148 }
};
var ATLAS_KEY_TO_WAR_ID = {
  ...Object.fromEntries(Object.entries(ATLAS_MAP_BINDINGS).map(([wid, b]) => [b.atlasKey, Number(wid)])),
  "3-7": 311,
  "5": 401
};
var CHAPTER_ENTRANCE_KEYS = {
  311: "3-7",
  401: "5"
};
var DEFAULT_ATLAS_TO_SCREEN_SCALE = 1.25;
var MICTLAN_ELEVATOR = {
  rightBarMinX: 1088,
  tapX: 1215,
  tapY(layer) {
    return 560 - 54 * (layer - 1);
  }
};
var MICTLAN_SPOT_LAYERS = {
  31102: { layer: 1 },
  31104: { layer: 1 },
  31105: { layer: 1 },
  31106: { layer: 2 },
  31108: { layer: 3 },
  31109: { layer: 3, x: 638, y: 360 },
  31111: { layer: 3 },
  31115: { layer: 3, x: 923, y: 376 },
  31112: { layer: 4 },
  31116: { layer: 5 },
  31114: { layer: 5 },
  31169: { layer: 5 },
  31117: { layer: 6 },
  31119: { layer: 7 },
  31124: { layer: 8 },
  31125: { layer: 9 }
};
var ORDEAL_SPOT_OVERRIDES = {};
var SPECIAL_WAR_MODES = {
  311: "mictlan",
  401: "ordeal",
  9088: "list_only",
  9136: "list_only",
  9145: "list_only",
  8354: "list",
  9999: "list",
  8395: "list",
  8396: "list",
  8398: "list",
  8399: "list",
  8401: "list",
  8402: "list",
  8403: "list",
  8404: "list",
  8405: "list",
  8406: "list",
  8407: "list"
};
function resolveWarNavMode(warId, parentWarId, has2dMap) {
  const override = SPECIAL_WAR_MODES[warId];
  if (override)
    return override;
  if (warId >= 8395 && warId <= 8407)
    return "list";
  if (has2dMap === false && parentWarId === 0)
    return "list";
  return "map";
}
function atlasToPlaceCoord(binding, atlasX, atlasY) {
  return {
    x: binding.sx * atlasX + binding.ox,
    y: binding.sy * atlasY + binding.oy
  };
}

// games/fgo/flows/_shared/map_nav.ts
var NAV_ROI = {
  chapterSearch: { x: 640, y: 90, w: 590, h: 510 },
  chapterFallback: { x: 1000, y: 100, w: 280, h: 360 },
  manageRoom: { x: 0, y: 0, w: 200, h: 90 },
  nodeSearch: { x: 0, y: 80, w: 1000, h: 620 },
  enterBtn: { x: 850, y: 120, w: 420, h: 180 },
  questFreeCol: { x: 1075, y: 115, w: 36, h: 460 },
  supportHeader: { x: 900, y: 0, w: 380, h: 95 },
  questListAp: { x: 720, y: 100, w: 380, h: 540 },
  mapBody: { x: 32, y: 82, w: 1216, h: 600 },
  listSwipeFrom: { x: 950, y: 520 },
  listSwipeTo: { x: 950, y: 200 },
  mictlanBar: { x: 1088, y: 80, w: 192, h: 520 },
  chapterHeader: { x: 640, y: 0, w: 640, h: 85 }
};
var NAV_TH = {
  chapterEntrance: 0.05,
  atlas: 0.5,
  freeIcon: 0.05,
  nodeMark: 0.08,
  questEnter: 0.04,
  manageRoom: 0.1,
  supportHeader: 0.05
};
var MAP_POLY = [
  { x: 230, y: 40 },
  { x: 230, y: 200 },
  { x: 40, y: 200 },
  { x: 40, y: 450 },
  { x: 150, y: 450 },
  { x: 220, y: 520 },
  { x: 630, y: 520 },
  { x: 630, y: 680 },
  { x: 980, y: 680 },
  { x: 980, y: 570 },
  { x: 1240, y: 570 },
  { x: 1240, y: 40 }
];
function inMapPolygon(px, py) {
  let inside = false;
  for (let i = 0, j = MAP_POLY.length - 1;i < MAP_POLY.length; j = i++) {
    const pi = MAP_POLY[i];
    const pj = MAP_POLY[j];
    if (pi.y > py !== pj.y > py) {
      const xCross = (pj.x - pi.x) * (py - pi.y) / (pj.y - pi.y) + pi.x;
      if (px < xCross)
        inside = !inside;
    }
  }
  return inside;
}
function computePanDrag(camX, camY, tgtX, tgtY) {
  let vx = tgtX - camX;
  let vy = tgtY - camY;
  let scale = 0.5;
  if (vx !== 0)
    scale = Math.min(scale, 590 / Math.abs(vx));
  if (vy !== 0)
    scale = Math.min(scale, 310 / Math.abs(vy));
  vx *= scale;
  vy *= scale;
  return { fromX: 640 + vx, fromY: 360 + vy, toX: 640 - vx, toY: 360 - vy, boosted: false };
}
function boostPanDrag(drag) {
  const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
  const halfX = clamp((drag.fromX - drag.toX) * 0.675, -0.3 * 1280, 0.3 * 1280);
  const halfY = clamp((drag.fromY - drag.toY) * 0.675, -0.34 * 720, 0.34 * 720);
  return {
    fromX: 640 + halfX,
    fromY: 360 + halfY,
    toX: 640 - halfX,
    toY: 360 - halfY,
    boosted: true
  };
}
function isAtSupport2(ctx) {
  return ctx.match("support/header_select", NAV_TH.supportHeader, NAV_ROI.supportHeader) !== null;
}
function locateAtlas(ctx, atlasKey) {
  try {
    const raw = ctx.callNative("fgo.atlas-locate", JSON.stringify({ atlas: atlasKey, threshold: NAV_TH.atlas }));
    if (!raw || typeof raw !== "object")
      return null;
    const obj = raw;
    return {
      found: obj.found === true,
      score: typeof obj.score === "number" ? obj.score : 1,
      x: typeof obj.x === "number" ? obj.x : undefined,
      y: typeof obj.y === "number" ? obj.y : undefined,
      coord_w: typeof obj.coord_w === "number" ? obj.coord_w : undefined,
      coord_h: typeof obj.coord_h === "number" ? obj.coord_h : undefined,
      error: typeof obj.error === "string" ? obj.error : undefined
    };
  } catch (err) {
    ctx.log("warn", `map_nav: fgo.atlas-locate 调用失败: ${err instanceof Error ? err.message : String(err)}`);
    return null;
  }
}
function parseDisplayedAp(lines, targetY) {
  const candidates = [];
  for (const ln of lines) {
    if (targetY !== undefined && (ln.y < targetY - 15 || ln.y > targetY + 125))
      continue;
    const norm = ln.text.replace(/\s+/g, "").replace(/[０-９]/g, (ch) => String.fromCharCode(ch.charCodeAt(0) - 65296 + 48));
    const m = norm.match(/^(?:消耗)?AP:?(\d+)$/i);
    if (m) {
      candidates.push(Number.parseInt(m[1], 10));
    } else if (/^(?:消耗)?AP[OQD]?$/i.test(norm)) {
      return null;
    }
  }
  if (candidates.length === 1)
    return candidates[0];
  return null;
}
function findEntranceOnScreen(ctx, templateName) {
  return ctx.match(templateName, NAV_TH.chapterEntrance, NAV_ROI.chapterSearch) || ctx.match(templateName, NAV_TH.chapterEntrance, NAV_ROI.chapterFallback);
}
function waitChapterAreaSettled(ctx, initialMs = 350) {
  if (initialMs > 0)
    ctx.sleep(initialMs);
  const deadline = Date.now() + 1800;
  ctx.refresh();
  let prev = ctx.snapshot(NAV_ROI.chapterSearch);
  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.sleep(200);
    ctx.refresh();
    if (ctx.diffRatio(prev, NAV_ROI.chapterSearch) < 0.008)
      return;
    prev = ctx.snapshot(NAV_ROI.chapterSearch);
  }
}
function tapEntranceConfirmed(ctx, templateName, initialHit) {
  let hit = initialHit;
  for (let attempt = 0;attempt < 3 && !ctx.cancelled(); attempt++) {
    waitChapterAreaSettled(ctx, attempt === 0 ? 350 : 150);
    ctx.refresh();
    const cur = findEntranceOnScreen(ctx, templateName);
    if (!cur && attempt > 0)
      return true;
    if (cur)
      hit = cur;
    if (!hit)
      return true;
    ctx.tapHit(hit);
    const deadline = Date.now() + 2600;
    while (!ctx.cancelled() && Date.now() < deadline) {
      ctx.sleep(260);
      ctx.refresh();
      if (handleNetworkError(ctx))
        continue;
      if (!findEntranceOnScreen(ctx, templateName)) {
        waitChapterAreaSettled(ctx, 500);
        return true;
      }
    }
  }
  return findEntranceOnScreen(ctx, templateName) === null;
}
var TERMINAL_SCROLL_CACHE_FILE = "terminal_scrollbar_cache.json";
var DEFAULT_TERMINAL_SCROLL_RATIOS = {
  "map/entrance/0": 0.205,
  "chaldea_gate/主界面页签-迦勒底之门": 0.2035,
  "grand/entry": 0.2328,
  "map/entrance/5": 0.4088,
  "map/entrance/3-7": 0.4414,
  "map/entrance/3-6": 0.476,
  "map/entrance/3-5": 0.5106,
  "map/entrance/3-4": 0.5452,
  "map/entrance/3-3": 0.5792,
  "map/entrance/3-2": 0.614,
  "map/entrance/3-1": 0.6484,
  "map/entrance/3-0": 0.683,
  "map/entrance/2": 0.7539,
  "map/entrance/1": 0.7878,
  "map/entrance/4": 0.8214,
  "map/entrance/1-0": 0.6904
};
function readScrollCache(ctx) {
  try {
    const raw = ctx.readData(TERMINAL_SCROLL_CACHE_FILE);
    if (!raw)
      return { version: 1, entries: {} };
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== "object" || !parsed.entries || typeof parsed.entries !== "object") {
      return { version: 1, entries: {} };
    }
    return { version: 1, entries: { ...parsed.entries } };
  } catch {
    return { version: 1, entries: {} };
  }
}
function saveScrollCacheEntry(ctx, templateName, hit) {
  const pos = getScrollbarThumbPos(ctx);
  if (!pos || !Number.isFinite(pos.ratio))
    return;
  const store = readScrollCache(ctx);
  const prev = store.entries[templateName];
  const centerDist = Math.abs(hit.y - 360);
  const prevDist = prev && Number.isFinite(prev.hitY) ? Math.abs(prev.hitY - 360) : Number.POSITIVE_INFINITY;
  const shifted = prev ? Math.abs(pos.ratio - prev.ratio) > 0.08 : true;
  if (!prev || shifted || centerDist < prevDist - 12) {
    store.entries[templateName] = {
      ratio: Number(pos.ratio.toFixed(4)),
      hitY: Math.round(hit.y),
      updatedAt: Date.now()
    };
    try {
      ctx.writeData(TERMINAL_SCROLL_CACHE_FILE, JSON.stringify(store));
      ctx.log("info", `map_nav: 记录入口 ${templateName} 滚动条位置 ratio=${pos.ratio.toFixed(3)} (hitY=${Math.round(hit.y)})`);
    } catch {}
  }
}
function tryTapChapter(ctx, templateName, maxScrolls) {
  waitChapterAreaSettled(ctx, 200);
  const pollEnd = Date.now() + 1000;
  while (!ctx.cancelled()) {
    ctx.refresh();
    if (handleNetworkError(ctx))
      continue;
    const immediate = findEntranceOnScreen(ctx, templateName);
    if (immediate) {
      saveScrollCacheEntry(ctx, templateName, immediate);
      if (tapEntranceConfirmed(ctx, templateName, immediate))
        return "tapped";
      ctx.log("warn", `map_nav: 点击入口 ${templateName} 后未确认进入，继续重试`);
      return "missing";
    }
    if (Date.now() >= pollEnd)
      break;
    ctx.sleep(250);
  }
  const cached = readScrollCache(ctx).entries[templateName];
  const validCached = cached && Number.isFinite(cached.ratio) && cached.ratio >= 0 && cached.ratio <= 1 ? cached.ratio : undefined;
  const targetRatio = validCached ?? DEFAULT_TERMINAL_SCROLL_RATIOS[templateName];
  if (targetRatio !== undefined && Number.isFinite(targetRatio) && targetRatio >= 0 && targetRatio <= 1) {
    const srcLabel = validCached !== undefined ? "缓存" : "默认";
    ctx.log("info", `map_nav: 尝试跳转到 ${templateName} ${srcLabel}滚动条位置 ratio=${targetRatio.toFixed(3)}`);
    if (jumpScrollbarToRatio(ctx, targetRatio, { swipeMs: 320, holdMs: 120, settleMs: 400 })) {
      waitChapterAreaSettled(ctx, 200);
      const jumped = findEntranceOnScreen(ctx, templateName);
      if (jumped) {
        saveScrollCacheEntry(ctx, templateName, jumped);
        if (tapEntranceConfirmed(ctx, templateName, jumped))
          return "tapped";
        ctx.log("warn", `map_nav: 跳转后点击入口 ${templateName} 未确认进入，继续回顶扫描`);
      } else {
        ctx.log("info", `map_nav: ${srcLabel}位置未见 ${templateName}，回退回顶往下扫描`);
      }
    }
  }
  scrollToTop(ctx);
  let lastFp = "";
  let sameFp = 0;
  for (let i = 0;i <= maxScrolls; i++) {
    if (ctx.cancelled())
      return "cancelled";
    ctx.refresh();
    if (handleNetworkError(ctx)) {
      i--;
      continue;
    }
    const hit = findEntranceOnScreen(ctx, templateName);
    if (hit) {
      saveScrollCacheEntry(ctx, templateName, hit);
      if (tapEntranceConfirmed(ctx, templateName, hit))
        return "tapped";
      ctx.log("warn", `map_nav: 点击入口 ${templateName} 后原入口仍在屏幕上`);
      return "missing";
    }
    if (isScrollbarAtBottom(ctx))
      return "missing";
    const fp = ctx.imageFingerprint(NAV_ROI.chapterSearch);
    if (fp === lastFp) {
      sameFp++;
      if (sameFp >= 2)
        return "missing";
    } else {
      sameFp = 0;
      lastFp = fp;
    }
    if (i < maxScrolls) {
      ctx.swipe(NAV_ROI.listSwipeFrom.x / 1280, NAV_ROI.listSwipeFrom.y / 720, NAV_ROI.listSwipeTo.x / 1280, NAV_ROI.listSwipeTo.y / 720, 260, 150);
      ctx.sleep(550);
    }
  }
  return "missing";
}
function panAndTapPlace(ctx, atlasKey, targetX, targetY, placeKey, allowAnchorFallback = false) {
  let maxPans = 16;
  let pans = 0;
  let locateFailures = 0;
  let lastCamX = null;
  let lastCamY = null;
  let lastDrag = null;
  let boosted = false;
  for (let step = 0;step < 36; step++) {
    if (ctx.cancelled())
      return "cancelled";
    ctx.refresh();
    if (handleNetworkError(ctx))
      continue;
    const loc = locateAtlas(ctx, atlasKey);
    if (!loc || !loc.found || loc.x === undefined || loc.y === undefined) {
      if (loc?.error === "AtlasMissing") {
        ctx.log("warn", `map_nav: 缺少地图模板 map/atlas/${atlasKey}.png，标记 unavailable`);
        return "unavailable";
      }
      locateFailures++;
      if (locateFailures >= 6) {
        ctx.log(allowAnchorFallback ? "warn" : "error", `map_nav: atlas(${atlasKey}) 连续定位失败（score=${loc?.score.toFixed(3) ?? "err"}）${allowAnchorFallback ? "，尝试地名锚点回退" : "，fail-closed"}`);
        return "failed";
      }
      ctx.sleep(400);
      continue;
    }
    locateFailures = 0;
    if (step === 0 && loc.coord_w && loc.coord_h) {
      const maxDim = Math.max(loc.coord_w, loc.coord_h);
      maxPans = Math.min(Math.max(Math.floor(maxDim / 110), 16), 30);
      ctx.log("info", `map_nav: atlas(${atlasKey}) 定位成功 score=${loc.score.toFixed(3)} cam=(${Math.round(loc.x)},${Math.round(loc.y)})`);
    }
    const screenX = 640 + (targetX - loc.x);
    const screenY = 360 + (targetY - loc.y);
    if (inMapPolygon(screenX, screenY)) {
      const tx = Math.round(screenX);
      const ty = Math.round(screenY);
      ctx.log("info", `map_nav: 地点 ${placeKey} 在可点区域内，点击 (${tx},${ty})`);
      ctx.tapRoi({ x: tx - 20, y: ty - 20, w: 40, h: 40 });
      ctx.sleep(1300);
      return "tapped";
    }
    if (lastCamX !== null && lastCamY !== null) {
      const moved = Math.hypot(loc.x - lastCamX, loc.y - lastCamY);
      if (moved < 4) {
        if (!boosted) {
          boosted = true;
          pans++;
          const d = boostPanDrag(lastDrag ?? computePanDrag(loc.x, loc.y, targetX, targetY));
          lastDrag = d;
          lastCamX = loc.x;
          lastCamY = loc.y;
          ctx.swipe(d.fromX / 1280, d.fromY / 720, d.toX / 1280, d.toY / 720, 260, 140);
          ctx.sleep(400);
          continue;
        }
        ctx.log("error", `map_nav: 地图平移停滞，无法把 ${placeKey} 移入可点区域`);
        return "failed";
      }
    }
    boosted = false;
    if (pans >= maxPans) {
      ctx.log("error", `map_nav: 地图平移达到上限 (${maxPans})，无法抵达 ${placeKey}`);
      return "failed";
    }
    pans++;
    const d = computePanDrag(loc.x, loc.y, targetX, targetY);
    lastDrag = d;
    lastCamX = loc.x;
    lastCamY = loc.y;
    ctx.swipe(d.fromX / 1280, d.fromY / 720, d.toX / 1280, d.toY / 720, 260, 140);
    ctx.sleep(400);
  }
  ctx.log("error", `map_nav: 地图平移步数超限，无法抵达 ${placeKey}`);
  return "failed";
}
function isQuestListVisible(ctx, part) {
  if (isMainInterface(ctx))
    return false;
  const iconPart = part === "4" || !part ? "3" : part;
  if (ctx.match(`map/${iconPart}`, NAV_TH.freeIcon, NAV_ROI.questFreeCol) !== null)
    return true;
  return ctx.match("map/quest_enter", NAV_TH.questEnter, QUEST_LIST_ROI) !== null;
}
function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  const mid = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2;
}
function findMatchingOcrLines(lines, targetNames, excludeRightBarX) {
  const norms = targetNames.map(normalizeSpotLabel).filter(Boolean);
  if (norms.length === 0)
    return [];
  const hits = [];
  for (const ln of lines) {
    if (excludeRightBarX !== undefined && ln.x >= excludeRightBarX)
      continue;
    const txt = normalizeSpotLabel(ln.text);
    if (!txt)
      continue;
    if (norms.some((n) => txt === n))
      hits.push(ln);
  }
  return hits;
}
function panWithLabelAnchors(ctx, warId, target, maxPans = 18) {
  const bundle = getAllWarSpots(ctx, warId, target.mapId);
  if (!bundle || bundle.spots.length === 0) {
    ctx.log("warn", `map_nav: Atlas war=${warId} map=${target.mapId} 无地点几何数据`);
    return "unavailable";
  }
  const nameToSpots = new Map;
  for (const sp of bundle.spots) {
    for (const nm of getSpotDisplayNames(sp)) {
      const k = normalizeSpotLabel(nm);
      if (!k)
        continue;
      let arr = nameToSpots.get(k);
      if (!arr) {
        arr = [];
        nameToSpots.set(k, arr);
      }
      arr.push(sp);
    }
  }
  const targetNames = getSpotDisplayNames(target);
  const scale = DEFAULT_ATLAS_TO_SCREEN_SCALE;
  let lastSig = "";
  let stagnant = 0;
  for (let pan = 0;pan <= maxPans; pan++) {
    if (ctx.cancelled())
      return "cancelled";
    ctx.refresh();
    if (handleNetworkError(ctx)) {
      pan--;
      continue;
    }
    const lines = ctx.ocrLines(NAV_ROI.mapBody);
    const sig = lines.map((l) => `${normalizeSpotLabel(l.text)}@${Math.round(l.x / 20)}:${Math.round(l.y / 20)}`).join("|");
    const offX = [];
    const offY = [];
    for (const ln of lines) {
      const key = normalizeSpotLabel(ln.text);
      const cands = nameToSpots.get(key);
      if (!cands || cands.length !== 1)
        continue;
      const a = cands[0];
      if (a.id === target.id && target.dupName)
        continue;
      offX.push(ln.x + ln.w / 2 - a.x * scale);
      offY.push(ln.y + ln.h / 2 - a.y * scale);
    }
    const directHits = findMatchingOcrLines(lines, targetNames);
    if (directHits.length > 0) {
      let chosen = null;
      if (!target.dupName && directHits.length === 1) {
        chosen = directHits[0];
      } else if (offX.length > 0) {
        const predX = target.x * scale + median(offX);
        const predY = target.y * scale + median(offY);
        let bestDist = Infinity;
        for (const h of directHits) {
          const cx = h.x + h.w / 2;
          const cy = h.y + h.h / 2;
          const d = Math.hypot(cx - predX, cy - predY);
          if (d < 140 && d < bestDist) {
            bestDist = d;
            chosen = h;
          }
        }
      }
      if (chosen) {
        const cx = chosen.x + chosen.w / 2;
        const cy = chosen.y + chosen.h / 2;
        if (inMapPolygon(cx, cy)) {
          ctx.log("info", `map_nav: 锚点导航命中「${chosen.text}」(spot=${target.id}, dup=${target.dupName}) (${Math.round(cx)},${Math.round(cy)})`);
          ctx.tapRoi({ x: chosen.x, y: chosen.y, w: Math.max(20, chosen.w), h: Math.max(20, chosen.h) });
          ctx.sleep(1300);
          return "tapped";
        }
      } else if (target.dupName) {
        ctx.log("warn", `map_nav: 重名地点「${target.name}」缺乏唯一邻近锚点，暂不盲点`);
      }
    }
    if (pan >= maxPans)
      break;
    if (sig && sig === lastSig) {
      stagnant++;
      if (stagnant >= 2) {
        ctx.log("error", `map_nav: 锚点拖图连续停滞，未能定位 spot=${target.id}（${target.name}）`);
        return "failed";
      }
    } else {
      stagnant = 0;
      lastSig = sig;
    }
    if (offX.length === 0) {
      ctx.log("warn", `map_nav: 当前屏未找到唯一锚点（war=${warId} map=${target.mapId}），暂不盲拖`);
      return "unavailable";
    }
    const predX = target.x * scale + median(offX);
    const predY = target.y * scale + median(offY);
    const d = computePanDrag(640, 360, predX, predY);
    ctx.swipe(d.fromX / 1280, d.fromY / 720, d.toX / 1280, d.toY / 720, 260, 140);
    ctx.sleep(450);
  }
  ctx.log("error", `map_nav: 锚点拖图超上限 (${maxPans})，未能定位 spot=${target.id}`);
  return "failed";
}
function navigateMictlanSpot(ctx, spot) {
  const ov = MICTLAN_SPOT_LAYERS[spot.id];
  if (!ov) {
    ctx.log("warn", `map_nav: LB7 spot=${spot.id}（${spot.name}）未登记所在层，标记 unavailable`);
    return "unavailable";
  }
  if (ctx.cancelled())
    return "cancelled";
  let barReady = false;
  for (let w = 0;w < 12 && !ctx.cancelled(); w++) {
    ctx.refresh();
    const barTxt = ctx.ocrLines(NAV_ROI.mictlanBar).map((l) => l.text).join(" ");
    if (/第九层|第八层|第一层/.test(barTxt)) {
      barReady = true;
      break;
    }
    ctx.sleep(500);
  }
  if (!barReady) {
    ctx.log("warn", "map_nav: LB7 右侧电梯栏未在超时内出现，fail-closed");
    return "unavailable";
  }
  const ty = MICTLAN_ELEVATOR.tapY(ov.layer);
  ctx.log("info", `map_nav: LB7 切换至第 ${ov.layer} 层（spot=${spot.id} ${spot.name}）`);
  ctx.tapRoi({ x: MICTLAN_ELEVATOR.tapX - 18, y: ty - 16, w: 36, h: 32 });
  ctx.sleep(2600);
  if (ctx.cancelled())
    return "cancelled";
  ctx.refresh();
  const names = getSpotDisplayNames(spot);
  const lines = ctx.ocrLines({ x: 32, y: 82, w: MICTLAN_ELEVATOR.rightBarMinX - 32, h: 600 });
  const hits = findMatchingOcrLines(lines, names, MICTLAN_ELEVATOR.rightBarMinX);
  if (hits.length === 1) {
    const h = hits[0];
    ctx.tapRoi({ x: h.x, y: h.y, w: Math.max(20, h.w), h: Math.max(20, h.h) });
    ctx.sleep(1300);
    return "tapped";
  }
  if (ov.x !== undefined && ov.y !== undefined) {
    ctx.tapRoi({ x: ov.x - 20, y: ov.y - 20, w: 40, h: 40 });
    ctx.sleep(1300);
    return "tapped";
  }
  if (hits.length === 0) {
    const dump = lines.map((l) => `${l.text}@(${l.x},${l.y},${l.w}x${l.h})`).join(" | ");
    ctx.log("warn", `map_nav: LB7 第 ${ov.layer} 层未唯一识别到「${spot.name}」（hits=0）lines=[${dump}]`);
  } else {
    ctx.log("warn", `map_nav: LB7 第 ${ov.layer} 层「${spot.name}」命中歧义（hits=${hits.length}），fail-closed`);
  }
  return "unavailable";
}
function navigateToQuest(ctx, opts) {
  let warId = opts.warId;
  let questName = opts.questName?.trim() || "";
  let expectedMaxAp = opts.expectedMaxAp;
  let atlasSpot = null;
  if (opts.questId !== undefined) {
    const ql = getNavQuest(ctx, opts.questId);
    if (!ql || !ql.found || !ql.quest || !ql.spot || ql.warId === undefined) {
      ctx.log("warn", `map_nav: world_nav 未找到 questId=${opts.questId}，标记 unavailable`);
      return "unavailable";
    }
    warId = warId ?? ql.warId;
    atlasSpot = ql.spot;
    if (!questName)
      questName = ql.quest.name;
    if (expectedMaxAp === undefined && ql.quest.consume >= 0) {
      expectedMaxAp = ql.quest.consume;
    }
  }
  let ch = opts.chapter?.trim() || "";
  if (warId === undefined && ch) {
    warId = ATLAS_KEY_TO_WAR_ID[ch];
  }
  const binding = warId !== undefined ? ATLAS_MAP_BINDINGS[warId] : undefined;
  if (!ch && binding)
    ch = binding.atlasKey;
  if (!ch && warId !== undefined && CHAPTER_ENTRANCE_KEYS[warId]) {
    ch = CHAPTER_ENTRANCE_KEYS[warId];
  }
  if (!ch && warId === undefined) {
    ctx.log("error", "map_nav: chapter 与 warId/questId 不能同时为空");
    return "failed";
  }
  const warRes = warId !== undefined ? getNavWar(ctx, warId, { includeQuests: false, limit: 1 }) : null;
  const warMeta = warRes?.found ? warRes.war : undefined;
  if (warMeta?.unreleasedCn) {
    ctx.log("warn", `map_nav: war=${warId}（${warMeta.name}）在国服数据中尚未开放，跳过`);
    return "unavailable";
  }
  const navMode = warId !== undefined ? resolveWarNavMode(warId, warMeta?.parentWarId, warMeta?.has2dMap) : "map";
  if (navMode === "list") {
    ctx.log("warn", `map_nav: war=${warId} 属于列表型 UI（如冠位/圣诞/迦勒底之门），不走章节地图`);
    return "unavailable";
  }
  if (!atlasSpot && warId !== undefined) {
    if (opts.spotId !== undefined) {
      const all = getAllWarSpots(ctx, warId);
      atlasSpot = all?.spots.find((s) => s.id === opts.spotId) ?? null;
    } else if (opts.spotName) {
      const matches = findNavSpotsByName(ctx, warId, opts.spotName, undefined, false);
      if (matches.length === 1) {
        atlasSpot = matches[0];
      } else if (matches.length > 1) {
        ctx.log("warn", `map_nav: war=${warId} 地点名「${opts.spotName}」重名（${matches.length} 处），请传 spotId/questId 消歧`);
        return "unavailable";
      }
    }
  }
  const part = ch ? ch.split("-")[0] : "";
  const placeKey = opts.place?.trim() || "";
  const placeEntry = placeKey ? findPlace("map", placeKey) || findPlace("mictlan", placeKey) || findPlace("ordael", placeKey) : null;
  ctx.log("info", `map_nav: 导航目标 war=${warId ?? "-"} mode=${navMode} ch=${ch || "-"} place=${placeKey || "-"} spot=${atlasSpot?.id ?? "-"} quest=${questName || ""}`);
  ctx.refresh();
  if (isAtSupport2(ctx))
    return "arrived";
  if (navMode === "list_only" && !isQuestListVisible(ctx, part)) {
    ctx.log("warn", `map_nav: war=${warId} 为迷宫/机关常驻物语（list_only），请先手动停在目标房间/列表`);
    return "unavailable";
  }
  const alreadyOnQuestList = !opts._skipExistingQuestList && isQuestListVisible(ctx, part);
  const onMapHeader = !alreadyOnQuestList && ctx.match("popup/manage_room_text", NAV_TH.manageRoom, NAV_ROI.manageRoom) !== null;
  let alreadyOnTargetMap = false;
  if (onMapHeader && navMode === "mictlan") {
    const barText = ctx.ocrLines(NAV_ROI.mictlanBar).map((l) => l.text).join(" ");
    alreadyOnTargetMap = /第九层|第八层|第一层/.test(barText);
    if (alreadyOnTargetMap) {
      ctx.log("info", "map_nav: 已确认当前位于 LB7（纳维·米克特兰）地图");
    }
  } else if (onMapHeader && ch && binding) {
    const loc = locateAtlas(ctx, ch);
    ctx.log("info", `map_nav: 检测到地图「管理室」，atlas(${ch}) found=${loc?.found ?? false} score=${loc?.score.toFixed(3) ?? "null"} pos=(${loc?.x ?? "?"},${loc?.y ?? "?"}) err=${loc?.error ?? ""}`);
    alreadyOnTargetMap = loc?.found === true;
  } else if (!alreadyOnQuestList && !isMainInterface(ctx) && navMode === "map" && !ch && warMeta) {
    const headerTxt = normalizeSpotLabel(ctx.ocrLines(NAV_ROI.chapterHeader).map((l) => l.text).join(""));
    const titleKey = normalizeSpotLabel(warMeta.name);
    if (titleKey && headerTxt.indexOf(titleKey) >= 0) {
      alreadyOnTargetMap = true;
      ctx.log("info", `map_nav: 标题核验已位于 ${warMeta.name}（war=${warId}）地图，直接走锚点平移`);
    }
  }
  if (!alreadyOnQuestList && !alreadyOnTargetMap) {
    if (!ch) {
      ctx.log("warn", `map_nav: war=${warId} 无章节入口模板（chapter），请先手动进入该章节地图`);
      return "unavailable";
    }
    const directCh = findEntranceOnScreen(ctx, `map/entrance/${ch}`);
    if (directCh) {
      ctx.tapHit(directCh);
      ctx.sleep(1800);
    } else {
      if (!isMainInterface(ctx) || onMapHeader) {
        dismissSafePopups(ctx, { maxSteps: 3, allowConfirmYes: false });
        if (!returnToMain(ctx, { maxSteps: 4, includeManageRoom: true })) {
          ctx.log("error", "map_nav: 未回到主界面，中止导航");
          return "failed";
        }
      }
      const maxScrolls = opts.maxChapterScrolls ?? 16;
      if (part && part !== ch) {
        const partRes = tryTapChapter(ctx, `map/entrance/${part}`, 16);
        if (partRes === "cancelled")
          return "cancelled";
        if (partRes === "missing") {
          ctx.log("warn", `map_nav: 主界面未找到部入口 map/entrance/${part}，继续直接检索 ${ch}`);
        } else {
          ctx.log("info", `map_nav: 已进入部入口 map/entrance/${part}`);
        }
      }
      const chRes = tryTapChapter(ctx, `map/entrance/${ch}`, maxScrolls);
      if (chRes === "cancelled")
        return "cancelled";
      if (chRes === "missing") {
        ctx.log("warn", `map_nav: 未找到章节入口 map/entrance/${ch}（可能主线未开放），标记 unavailable`);
        return "unavailable";
      }
    }
  }
  if (!alreadyOnQuestList) {
    ctx.refresh();
    if (isAtSupport2(ctx))
      return "arrived";
    if (navMode === "ordeal") {
      if (!atlasSpot || !ORDEAL_SPOT_OVERRIDES[atlasSpot.id]) {
        ctx.log("warn", `map_nav: 白纸化地球 spot=${atlasSpot?.id ?? placeKey} 尚未登记实机地标覆写，标记 unavailable`);
        return "unavailable";
      }
      const ov = ORDEAL_SPOT_OVERRIDES[atlasSpot.id];
      const lx = 1142;
      const ly = [230, 175, 120][ov.landmark];
      ctx.tapRoi({ x: lx - 20, y: ly - 18, w: 40, h: 36 });
      ctx.sleep(1600);
      if (ov.x === undefined || ov.y === undefined) {
        ctx.log("warn", `map_nav: 白纸化地球 spot=${atlasSpot.id} 缺少落点坐标`);
        return "unavailable";
      }
      ctx.tapRoi({ x: ov.x - 20, y: ov.y - 20, w: 40, h: 40 });
      ctx.sleep(1300);
    } else if (navMode === "mictlan") {
      if (!atlasSpot) {
        ctx.log("warn", `map_nav: LB7 未提供 Atlas spot（请传 questId/spotId/spotName），标记 unavailable`);
        return "unavailable";
      }
      const micRes = navigateMictlanSpot(ctx, atlasSpot);
      if (micRes !== "tapped")
        return micRes;
    } else if (binding && ch && atlasSpot && atlasSpot.mapId === binding.mapId) {
      const pt = atlasToPlaceCoord(binding, atlasSpot.x, atlasSpot.y);
      const panRes = panAndTapPlace(ctx, ch, pt.x, pt.y, `${atlasSpot.id}:${atlasSpot.name}`, warId !== undefined);
      if (panRes === "failed" && warId !== undefined) {
        const anchorRes = panWithLabelAnchors(ctx, warId, atlasSpot);
        if (anchorRes !== "tapped")
          return anchorRes;
      } else if (panRes !== "tapped") {
        return panRes;
      }
    } else if (placeEntry && placeEntry.k === "map" && placeEntry.x !== undefined && placeEntry.y !== undefined && ch) {
      const panRes = panAndTapPlace(ctx, ch, placeEntry.x, placeEntry.y, placeKey);
      if (panRes !== "tapped")
        return panRes;
    } else if (warId !== undefined && atlasSpot) {
      const panRes = panWithLabelAnchors(ctx, warId, atlasSpot);
      if (panRes !== "tapped")
        return panRes;
    } else {
      const nodeHit = ctx.match("map/quest_node_mark", NAV_TH.nodeMark, NAV_ROI.nodeSearch) || ctx.match("map/quest_node", NAV_TH.nodeMark, NAV_ROI.nodeSearch);
      if (!nodeHit) {
        ctx.log("warn", `map_nav: 未在地图识别到可点击地点/atlas（${placeKey || ch || warId}），标记 unavailable`);
        return "unavailable";
      }
      ctx.tapHit(nodeHit);
      ctx.sleep(1200);
    }
  }
  let sawList = false;
  for (let w = 0;w < 8 && !ctx.cancelled(); w++) {
    ctx.refresh();
    if (isAtSupport2(ctx))
      return "arrived";
    if (isQuestListVisible(ctx, part)) {
      sawList = true;
      break;
    }
    ctx.sleep(400);
  }
  if (!sawList) {
    ctx.log("warn", `map_nav: 点击地点 ${placeKey || atlasSpot?.name || ch} 后未识别到自由关卡列表，标记 unavailable`);
    return "unavailable";
  }
  if (questName) {
    const lines = ctx.ocrLines(NAV_ROI.questListAp);
    const targetNorm = questName.replace(/\s+/g, "");
    const matchLine = lines.find((ln) => ln.text.replace(/\s+/g, "").indexOf(targetNorm) >= 0);
    if (!matchLine) {
      if (alreadyOnQuestList && !opts._skipExistingQuestList) {
        ctx.log("info", `map_nav: 当前关卡列表未识别到「${questName}」，退出残留列表后重新导航`);
        returnToMain(ctx, { maxSteps: 4, includeManageRoom: true, includeSupportBack: true });
        return navigateToQuest(ctx, { ...opts, _skipExistingQuestList: true });
      }
      ctx.log("warn", `map_nav: 关卡列表未识别到「${questName}」（可能未开放），标记 unavailable`);
      return "unavailable";
    }
    if (expectedMaxAp !== undefined) {
      const ap = parseDisplayedAp(lines, matchLine.y);
      if (ap === null || ap > expectedMaxAp) {
        const dump = lines.map((l) => `${l.text}@y${l.y}`).join(" | ");
        ctx.log("error", `map_nav: 「${questName}」(@y${matchLine.y}) AP=${ap ?? "未知"} 不满足 <= ${expectedMaxAp}，fail-closed [${dump}]`);
        return "failed";
      }
      ctx.log("info", `map_nav: 核验「${questName}」AP=${ap} <= ${expectedMaxAp}，点击进入`);
    }
    ctx.tapRoi({
      x: matchLine.x,
      y: matchLine.y,
      w: Math.max(20, matchLine.w),
      h: Math.max(20, matchLine.h)
    });
    ctx.sleep(1500);
  } else {
    const picked = selectTopmostVisibleQuest(ctx);
    if (picked.status === "cancelled")
      return "cancelled";
    if (picked.status === "error") {
      ctx.log("error", `map_nav: 关卡列表选关识别失败: ${picked.reason ?? "unknown"}，fail-closed`);
      return "failed";
    }
    if (picked.status === "none") {
      ctx.log("warn", "map_nav: 未识别到自由关卡进入按钮，标记 unavailable");
      return "unavailable";
    }
    if (picked.status !== "selected") {
      ctx.log("error", `map_nav: 关卡列表无完整可见行或布局未稳定 (status=${picked.status}, hits=${picked.total})，fail-closed（不滑动列表）`);
      return "failed";
    }
    if (expectedMaxAp !== undefined) {
      const lines = ctx.ocrLines(NAV_ROI.questListAp);
      const row = questRowBounds(picked.hit.y);
      const ap = parseDisplayedAp(lines, row.top);
      if (ap === null) {
        ctx.log("error", "map_nav: 启用了 expectedMaxAp 但未能可靠读取所选关卡 AP，fail-closed");
        return "failed";
      }
      if (ap > expectedMaxAp) {
        ctx.log("error", `map_nav: 所选关卡显示 AP=${ap} 超过上限 ${expectedMaxAp}，拒绝进本`);
        return "failed";
      }
      ctx.log("info", `map_nav: 最上方完整可见关卡 AP=${ap} <= ${expectedMaxAp}，点击进入`);
    }
    ctx.log("info", `map_nav: 关卡列表默认选择最上方完整可见关卡 @y=${picked.hit.y}（不滑动列表）`);
    ctx.tapHit(picked.hit);
    ctx.sleep(1500);
  }
  const deadline = Date.now() + 8000;
  let retried = false;
  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.refresh();
    if (isAtSupport2(ctx))
      return "arrived";
    if (handleNetworkError(ctx))
      continue;
    if (!retried && Date.now() > deadline - 5500 && isQuestListVisible(ctx, part)) {
      if (!questName) {
        const again = selectTopmostVisibleQuest(ctx, { attempts: 2, intervalMs: 120 });
        if (again.status === "selected" && again.hit) {
          ctx.log("info", `map_nav: 复核点击最上方完整可见关卡 @y=${again.hit.y}`);
          ctx.tapHit(again.hit);
        } else if (again.status === "error") {
          ctx.log("warn", `map_nav: 复核选关识别失败: ${again.reason ?? "unknown"}`);
        }
        retried = true;
      } else {
        retried = true;
      }
    }
    ctx.sleep(350);
  }
  ctx.log("warn", "map_nav: 点选关卡后未确认进入助战页（可能 AP 不足或弹窗拦截）");
  return "failed";
}

// games/fgo/flows/_shared/data/mission_data.ts
var MISSION_PATTERNS = [["获得战利品辉石魔石秘石银棋金像任意一种#个", "获得战利品「辉石」「魔石」「秘石」「银棋」「金像」任意一种4个", [{ t: "enemyNotServantClass", ids: [1, 2, 3] }]], ["击败#个暗匿者职阶的从者", "击败3个「暗匿者」职阶的从者", [{ t: "servantClass", ids: [6] }]], ["击败#个暗匿者职阶的敌人", "击败15个「暗匿者」职阶的敌人", [{ t: "trait", ids: [105] }]], ["击败#个持有超巨大特性的敌人", "击败5个持有「超巨大」特性的敌人", [{ t: "trait", ids: [2076] }]], ["击败#个持有地之力的敌人", "击败15个持有「地」之力的敌人", [{ t: "trait", ids: [201] }]], ["击败#个持有恶属性的从者", "击败5个持有「恶」属性的从者", [{ t: "trait", ids: [304] }]], ["击败#个持有恶属性的敌人", "击败15个持有「恶」属性的敌人", [{ t: "trait", ids: [304] }]], ["击败#个持有混沌属性的从者", "击败3个持有「混沌」属性的从者", [{ t: "trait", ids: [301] }]], ["击败#个持有混沌属性的敌人", "击败3个持有「混沌」属性的敌人(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [301] }]], ["击败#个持有机械特性的敌人", "击败15个持有「机械」特性的敌人(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [2781] }]], ["击败#个持有龙属性的从者", "击败3个持有「龙」属性的从者", [{ t: "trait", ids: [1000, 2002], a: 1 }]], ["击败#个持有龙属性的敌人", "击败15个持有「龙」属性的敌人", [{ t: "trait", ids: [2002] }]], ["击败#个持有龙特性的敌人", "击败12个持有「龙」特性的敌人", [{ t: "trait", ids: [2002] }]], ["击败#个持有罗马特性的从者", "击败3个持有『罗马』特性的从者", [{ t: "trait", ids: [100500, 101300, 301000, 700500, 701000, 100600], a: 1 }]], ["击败#个持有猛兽特性的敌人", "击败5个持有「猛兽」特性的敌人", [{ t: "trait", ids: [2005] }]], ["击败#个持有猛兽性特性的敌人", "击败12个持有『猛兽性』特性的敌人", [{ t: "trait", ids: [2005] }]], ["击败#个持有魔性特性的敌人", "击败15个持有『魔性』特性的敌人", [{ t: "trait", ids: [2019] }]], ["击败#个持有男性特性的敌人", "击败15个持有「男性」特性的敌人", [{ t: "trait", ids: [1] }]], ["击败#个持有女性特性的敌人", "击败10个持有「女性」特性的敌人", [{ t: "trait", ids: [2] }]], ["击败#个持有人类特性的敌人", "击败15个持有『人类』特性的敌人(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [1001] }]], ["击败#个持有人型特性的敌人", "击败15个持有「人型」特性的敌人", [{ t: "trait", ids: [2001] }]], ["击败#个持有人之力的敌人", "击败15个持有「人」之力的敌人", [{ t: "trait", ids: [202] }]], ["击败#个持有善属性的从者", "击败10个持有「善」属性的从者", [{ t: "trait", ids: [303] }]], ["击败#个持有善属性的敌人", "击败3个持有「善」属性的敌人(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [303] }]], ["击败#个持有神性特性的从者", "击败3个持有「神性」特性的从者", [{ t: "trait", ids: [101300, 101800, 200200, 201200, 300100, 300700, 400100, 401500, 401900, 502100, 601000, 700100, 700600, 500300, 201500, 300400, 301100, 301200, 201800, 702000, 101900, 400200, 502000, 602100, 502200, 702300, 402300, 9940600, 401200, 501200], a: 1 }]], ["击败#个持有神性特性的敌人", "击败5个持有「神性」特性的敌人", [{ t: "trait", ids: [2000] }]], ["击败#个持有死灵特性的敌人", "击败15个持有「死灵」特性的敌人", [{ t: "trait", ids: [1002] }]], ["击败#个持有天之力的敌人", "击败15个持有「天」之力的敌人", [{ t: "trait", ids: [200] }]], ["击败#个持有王特性的敌人", "击败5个持有「王」特性的敌人(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [2113] }]], ["击败#个持有秩序属性的从者", "击败3个持有「秩序」属性的从者", [{ t: "trait", ids: [300] }]], ["击败#个持有秩序属性的敌人", "击败3个持有「秩序」属性的敌人(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [300] }]], ["击败#个持有中立属性的从者", "击败5个持有「中立」属性的从者", [{ t: "trait", ids: [302] }]], ["击败#个持有中立属性的敌人", "击败3个持有「中立」属性的敌人(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [302] }]], ["击败#个持有中立特性的从者", "击败3个持有「中立」特性的从者", [{ t: "trait", ids: [1000, 302], a: 1 }]], ["击败#个持有中庸属性的从者", "击败5个持有「中庸」属性的从者", [{ t: "trait", ids: [305] }]], ["击败#个持有中庸属性的敌人", "击败3个持有「中庸」属性的敌人(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [305] }]], ["击败#个持有中庸特性的从者", "击败3个持有「中庸」特性的从者", [{ t: "trait", ids: [1000, 305], a: 1 }]], ["击败#个从者", "击败10个从者", [{ t: "trait", ids: [1000] }]], ["击败#个敌人", "击败15个敌人(从者以及部分首领级敌方除外)", [{ t: "trait", ids: [5010] }]], ["击败#个弓兵职阶的从者", "击败5个「弓兵」职阶的从者", [{ t: "trait", ids: [200100, 200200, 200300, 200500, 200600, 200800, 200900, 201000, 201100, 201200, 201300, 201400, 201500, 201800, 202400, 202500, 202600, 202700], a: 1 }]], ["击败#个弓兵职阶的敌人", "击败15个「弓兵」职阶的敌人", [{ t: "trait", ids: [102] }]], ["击败#个骨系的敌人", "击败15个『骨』系的敌人", [{ t: "trait", ids: [1102] }]], ["击败#个鬼魂系的敌人", "击败15个『鬼魂』系的敌人", [{ t: "trait", ids: [1104] }]], ["击败#个剑士职阶的从者", "击败5个「剑士」职阶的从者", [{ t: "trait", ids: [100100, 100200, 100300, 100500, 100600, 100700, 100800, 100900, 101200, 101300, 101400, 101800, 101900, 102000, 102200, 102600, 102700, 102800], a: 1 }]], ["击败#个剑士职阶的敌人", "击败15个「剑士」职阶的敌人", [{ t: "trait", ids: [100] }]], ["击败#个狂战士职阶的从者", "击败5个「狂战士」职阶的从者", [{ t: "trait", ids: [700100, 700200, 700300, 700400, 700500, 700600, 700700, 700800, 700900, 701000, 701100, 701300, 701400, 701500, 701600, 702000, 702200, 702300, 9940600], a: 1 }]], ["击败#个狂战士职阶的敌人", "击败15个「狂战士」职阶的敌人", [{ t: "trait", ids: [106] }]], ["击败#个每日任务宝物库中的敌人", "击败15个『每日任务·宝物库』中的敌人", [{ t: "enemy", ids: [1134] }]], ["击败#个每日任务搜集种火中弓兵骑兵任意一种职阶的敌人", "击败5个『每日任务·搜集种火』中「弓兵」「骑兵」任意一种职阶的敌人", [{ t: "enemy", ids: [102, 103] }]], ["击败#个每日任务搜集种火中剑士枪兵任意一种职阶的敌人", "击败5个『每日任务·搜集种火』中「剑士」「枪兵」任意一种职阶的敌人", [{ t: "enemy", ids: [100, 101] }]], ["击败#个每日任务搜集种火中狂战士职阶的敌人", "击败10个『每日任务·搜集种火』中「狂战士」职阶的敌人", [{ t: "enemy", ids: [106] }]], ["击败#个每日任务修炼场中的影从者", "击败3个『每日任务·修炼场』中的影从者", [{ t: "enemy", ids: [1122] }]], ["击败#个门系的敌人", "击败15个『门』系的敌人", [{ t: "trait", ids: [1134] }]], ["击败#个魔偶系的敌人", "击败8个『魔偶』系的敌人", [{ t: "trait", ids: [1106] }]], ["击败#个魔术师职阶的从者", "击败3个「魔术师」职阶的从者", [{ t: "trait", ids: [500100, 500200, 500500, 500700, 501400, 501500, 501900, 502100, 502600, 500300, 501700, 500400, 501000, 501100, 502300, 502500, 501600, 500900, 502000, 502200, 501200, 500900, 502700], a: 1 }]], ["击败#个魔术师职阶的敌人", "击败15个「魔术师」职阶的敌人", [{ t: "enemyClass", ids: [5] }]], ["击败#个骑兵职阶的从者", "击败5个「骑兵」职阶的从者", [{ t: "trait", ids: [400100, 400200, 400300, 400400, 400600, 400800, 400900, 401100, 401200, 401300, 401400, 401500, 401700, 401900, 402200, 402300, 402400], a: 1 }]], ["击败#个骑兵职阶的敌人", "击败15个「骑兵」职阶的敌人", [{ t: "trait", ids: [103] }]], ["击败#个枪兵职阶的从者", "击败3个「枪兵」职阶的从者", [{ t: "trait", ids: [300100, 300500, 300600, 300700, 300900, 301000, 301600, 301300, 300200, 301900, 300400, 301100, 301200, 301700, 302000, 302400, 302500], a: 1 }]], ["击败#个枪兵职阶的敌人", "击败15个「枪兵」职阶的敌人", [{ t: "trait", ids: [101] }]], ["击败#个手系的敌人", "击败15个『手』系的敌人", [{ t: "trait", ids: [9933700, 9933710, 9933720, 9933730, 9933740, 9933750, 9933760, 9933770, 9100109], a: 1 }]], ["击败#个双足飞龙系的敌人", "击败15个『双足飞龙』系的敌人", [{ t: "trait", ids: [1117] }]], ["击败#骑暗匿者职阶的从者", "击败3骑「暗匿者」职阶的从者(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [105, 1000], a: 1 }]], ["击败#骑持有地之力的从者", "击败3骑持有「地」之力的从者", [{ t: "trait", ids: [201, 1000], a: 1 }]], ["击败#骑持有恶属性的从者", "击败3骑持有「恶」属性的从者", [{ t: "trait", ids: [304] }]], ["击败#骑持有混沌属性的从者", "击败3骑持有「混沌」属性的从者", [{ t: "trait", ids: [1000, 301], a: 1 }]], ["击败#骑持有龙特性的从者", "击败3骑持有「龙」特性的从者", [{ t: "trait", ids: [1000, 2002], a: 1 }]], ["击败#骑持有男性特性的从者", "击败3骑持有「男性」特性的从者(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [1, 1000], a: 1 }]], ["击败#骑持有女性特性的从者", "击败5骑持有「女性」特性的从者", [{ t: "trait", ids: [1000, 2], a: 1 }]], ["击败#骑持有女性特性的敌人", "击败15骑持有「女性」特性的敌人(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [2] }]], ["击败#骑持有人型特性的从者", "击败3骑持有「人型」特性的从者(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [2001, 1000], a: 1 }]], ["击败#骑持有人之力的从者", "击败3骑持有「人」之力的从者", [{ t: "trait", ids: [202, 1000], a: 1 }]], ["击败#骑持有善属性的从者", "击败3骑持有「善」属性的从者", [{ t: "trait", ids: [303] }]], ["击败#骑持有神性特性的从者", "击败3骑持有「神性」特性的从者", [{ t: "trait", ids: [1000, 2000], a: 1 }]], ["击败#骑持有天之力的从者", "击败3骑持有「天」之力的从者", [{ t: "trait", ids: [200, 1000], a: 1 }]], ["击败#骑持有王特性的从者", "击败3骑持有「王」特性的从者", [{ t: "trait", ids: [2113, 1000], a: 1 }]], ["击败#骑持有秩序属性的从者", "击败3骑持有「秩序」属性的从者", [{ t: "trait", ids: [1000, 300], a: 1 }]], ["击败#骑持有中立属性的从者", "击败3骑持有「中立」属性的从者", [{ t: "trait", ids: [302, 1000], a: 1 }]], ["击败#骑持有中庸属性的从者", "击败3骑持有「中庸」属性的从者", [{ t: "trait", ids: [1000, 305], a: 1 }]], ["击败#骑从者", "击败10骑从者", [{ t: "trait", ids: [1000] }]], ["击败#骑剑士职阶的从者", "击败3骑「剑士」职阶的从者(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [100, 1000], a: 1 }]], ["击败#骑狂战士职阶的从者", "击败3骑「狂战士」职阶的从者(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [106, 1000], a: 1 }]], ["击败#骑骑兵职阶的从者", "击败3骑「骑兵」职阶的从者(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [103, 1000], a: 1 }]], ["击败#骑枪兵职阶的从者", "击败3骑「枪兵」职阶的从者(战斗中被召唤出来的敌人除外)", [{ t: "trait", ids: [101, 1000], a: 1 }]], ["击败#头双足飞龙系的敌人", "击败15头『双足飞龙』系的敌人", [{ t: "trait", ids: [1117] }]], ["击败暗匿者狂战士职阶中任意一种敌人#个", "击败「暗匿者」「狂战士」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [6, 7] }]], ["击败弓兵暗匿者狂战士职阶中任意一种从者#骑", "击败「弓兵」「暗匿者」「狂战士」职阶中任意一种从者3骑(战斗中被召唤出来的敌人除外)", [{ t: "servantClass", ids: [2, 6, 7] }]], ["击败弓兵暗匿者狂战士职阶中任意一种敌人#个", "击败「弓兵」「暗匿者」「狂战士」职阶中任意一种敌人15个(战斗中被召唤出来的敌人除外)", [{ t: "enemyClass", ids: [2, 6, 7] }]], ["击败弓兵暗匿者职阶中任意一种从者#骑", "击败「弓兵」「暗匿者」职阶中任意一种从者5骑", [{ t: "servantClass", ids: [2, 6] }]], ["击败弓兵暗匿者职阶中任意一种敌人#个", "击败「弓兵」「暗匿者」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [2, 6] }]], ["击败弓兵狂战士职阶中任意一种从者#骑", "击败「弓兵」「狂战士」职阶中任意一种从者3骑(战斗中被召唤出来的敌人除外)", [{ t: "servantClass", ids: [2, 7] }]], ["击败弓兵狂战士职阶中任意一种敌人#个", "击败「弓兵」「狂战士」职阶中任意一种敌人15个(战斗中被召唤出来的敌人除外)", [{ t: "enemyClass", ids: [2, 7] }]], ["击败弓兵魔术师暗匿者职阶中任意一种从者#骑", "击败「弓兵」「魔术师」「暗匿者」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [2, 5, 6] }]], ["击败弓兵魔术师狂战士职阶中任意一种从者#个", "击败「弓兵」「魔术师」「狂战士」职阶中任意一种从者5个", [{ t: "servantClass", ids: [2, 5, 7] }]], ["击败弓兵魔术师狂战士职阶中任意一种敌人#个", "击败「弓兵」「魔术师」「狂战士」职阶中任意一种敌人15个", [{ t: "enemyClass", ids: [2, 5, 7] }]], ["击败弓兵魔术师职阶中任意一种从者#骑", "击败「弓兵」「魔术师」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [2, 5] }]], ["击败弓兵魔术师职阶中任意一种敌人#个", "击败「弓兵」「魔术师」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [2, 5] }]], ["击败弓兵骑兵暗匿者职阶中任意一种敌人#个", "击败「弓兵」「骑兵」「暗匿者」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [2, 4, 6] }]], ["击败弓兵骑兵狂战士职阶中任意一种从者#骑", "击败「弓兵」「骑兵」「狂战士」职阶中任意一种从者3骑(战斗中被召唤出来的敌人除外)", [{ t: "servantClass", ids: [2, 4, 7] }]], ["击败弓兵骑兵狂战士职阶中任意一种敌人#个", "击败「弓兵」「骑兵」「狂战士」职阶中任意一种敌人20个", [{ t: "enemyClass", ids: [2, 4, 7] }]], ["击败弓兵骑兵职阶中任意一种从者#骑", "击败「弓兵」「骑兵」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [2, 4] }]], ["击败弓兵骑兵职阶中任意一种敌人#个", "击败「弓兵」「骑兵」职阶中任意一种敌人15个", [{ t: "enemyClass", ids: [2, 4] }]], ["击败弓兵枪兵魔术师职阶中任意一种敌人#个", "击败「弓兵」「枪兵」「魔术师」职阶中任意一种敌人15个(从者以及部分首领级敌方、战斗中被召唤出来的敌人等除外)", [{ t: "enemyNotServantClass", ids: [2, 3, 5] }]], ["击败弓兵枪兵骑兵暗匿者职阶中任意一种从者#骑", "击败「弓兵」「枪兵」「骑兵」「暗匿者」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [3, 2, 4, 6] }]], ["击败弓兵枪兵骑兵魔术师职阶中任意一种敌人#个", "击败「弓兵」「枪兵」「骑兵」「魔术师」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [2, 3, 4, 5] }]], ["击败弓兵枪兵职阶中任意一种从者#骑", "击败「弓兵」「枪兵」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [2, 3] }]], ["击败弓兵枪兵职阶中任意一种敌人#个", "击败「弓兵」「枪兵」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [2, 3] }]], ["击败剑士暗匿者狂战士职阶中任意一种从者#骑", "击败「剑士」「暗匿者」「狂战士」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [1, 6, 7] }]], ["击败剑士暗匿者狂战士职阶中任意一种敌人#个", "击败「剑士」「暗匿者」「狂战士」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [1, 6, 7] }]], ["击败剑士暗匿者职阶中任意一种从者#骑", "击败「剑士」「暗匿者」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [1, 6] }]], ["击败剑士暗匿者职阶中任意一种敌人#个", "击败「剑士」「暗匿者」职阶中任意一种敌人15个(战斗中被召唤出来的敌人除外)", [{ t: "enemyClass", ids: [1, 6] }]], ["击败剑士弓兵暗匿者职阶中任意一种从者#骑", "击败「剑士」「弓兵」「暗匿者」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [1, 2, 6] }]], ["击败剑士弓兵狂战士职阶中任意一种敌人#个", "击败「剑士」「弓兵」「狂战士」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [1, 2, 7] }]], ["击败剑士弓兵魔术师狂战士职阶中任意一种敌人#个", "击败「剑士」「弓兵」「魔术师」「狂战士」职阶中任意一种敌人15个", [{ t: "enemyClass", ids: [1, 2, 5, 7] }]], ["击败剑士弓兵魔术师职阶中任意一种从者#骑", "击败「剑士」「弓兵」「魔术师」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [1, 2, 5] }]], ["击败剑士弓兵枪兵职阶中任意一种从者#个", "击败「剑士」「弓兵」「枪兵」职阶中任意一种从者4个", [{ t: "servantClass", ids: [1, 2, 3] }]], ["击败剑士弓兵枪兵职阶中任意一种从者#骑", "击败「剑士」「弓兵」「枪兵」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [1, 2, 3] }]], ["击败剑士弓兵枪兵职阶中任意一种敌人#个", "击败「剑士」「弓兵」「枪兵」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [1, 2, 3] }]], ["击败剑士弓兵职阶中任意一种敌人#个", "击败「剑士」「弓兵」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [1, 2] }]], ["击败剑士狂战士职阶中任意一种从者#骑", "击败「剑士」「狂战士」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [1, 7] }]], ["击败剑士狂战士职阶中任意一种敌人#个", "击败「剑士」「狂战士」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [1, 7] }]], ["击败剑士魔术师暗匿者职阶中任意一种从者#骑", "击败「剑士」「魔术师」「暗匿者」职阶中任意一种从者3骑(战斗中被召唤出来的敌人除外)", [{ t: "servantClass", ids: [1, 5, 6] }]], ["击败剑士魔术师暗匿者职阶中任意一种敌人#个", "击败「剑士」「魔术师」「暗匿者」职阶中任意一种敌人15个(战斗中被召唤出来的敌人除外)", [{ t: "enemyClass", ids: [1, 5, 6] }]], ["击败剑士魔术师狂战士职阶中任意一种从者#骑", "击败「剑士」「魔术师」「狂战士」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [1, 5, 7] }]], ["击败剑士魔术师狂战士职阶中任意一种敌人#个", "击败「剑士」「魔术师」「狂战士」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [1, 5, 7] }]], ["击败剑士魔术师职阶中任意一种从者#骑", "击败「剑士」「魔术师」职阶中任意一种从者5骑", [{ t: "servantClass", ids: [1, 5] }]], ["击败剑士魔术师职阶中任意一种敌人#个", "击败「剑士」「魔术师」职阶中任意一种敌人15个", [{ t: "enemyClass", ids: [1, 5] }]], ["击败剑士骑兵暗匿者狂战士职阶中任意一种敌人#个", "击败「剑士」「骑兵」「暗匿者」「狂战士」职阶中任意一种敌人15个(从者以及部分首领级敌方、战斗中被召唤出来的敌人等除外)", [{ t: "enemyNotServantClass", ids: [1, 4, 6, 7] }]], ["击败剑士骑兵暗匿者职阶中任意一种敌人#个", "击败「剑士」「骑兵」「暗匿者」职阶中任意一种敌人15个(战斗中被召唤出来的敌人除外)", [{ t: "enemyClass", ids: [1, 4, 6] }]], ["击败剑士骑兵狂战士职阶中任意一种从者#骑", "击败「剑士」「骑兵」「狂战士」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [1, 4, 7] }]], ["击败剑士骑兵狂战士职阶中任意一种敌人#个", "击败「剑士」「骑兵」「狂战士」职阶中任意一种敌人15个(战斗中被召唤出来的敌人除外)", [{ t: "enemyClass", ids: [1, 4, 7] }]], ["击败剑士骑兵职阶中任意一种从者#个", "击败「剑士」「骑兵」职阶中任意一种从者5个", [{ t: "servantClass", ids: [1, 4] }]], ["击败剑士骑兵职阶中任意一种从者#骑", "击败「剑士」「骑兵」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [1, 4] }]], ["击败剑士骑兵职阶中任意一种敌人#个", "击败「剑士」「骑兵」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [1, 4] }]], ["击败剑士枪兵暗匿者职阶中任意一种敌人#个", "击败「剑士」「枪兵」「暗匿者」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [1, 3, 6] }]], ["击败剑士枪兵弓兵职阶中任意一种从者#骑", "击败「剑士」「枪兵」「弓兵」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [1, 2, 3] }]], ["击败剑士枪兵骑兵暗匿者职阶中任意一种敌人#个", "击败「剑士」「枪兵」「骑兵」「暗匿者」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [1, 3, 4, 6] }]], ["击败剑士枪兵骑兵狂战士职阶中任意一种从者#骑", "击败「剑士」「枪兵」「骑兵」「狂战士」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [1, 3, 4, 7] }]], ["击败剑士枪兵职阶中任意一种敌人#个", "击败「剑士」「枪兵」职阶中任意一种敌人15个", [{ t: "trait", ids: [100, 101] }]], ["击败魔术师暗匿者狂战士职阶中任意一种敌人#个", "击败「魔术师」「暗匿者」「狂战士」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [5, 6, 7] }]], ["击败魔术师暗匿者职阶中任意一种敌人#个", "击败「魔术师」「暗匿者」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [5, 6] }]], ["击败魔术师骑兵暗匿者狂战士职阶中任意一种从者#骑", "击败「魔术师」「骑兵」「暗匿者」「狂战士」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [5, 4, 6, 7] }]], ["击败骑兵暗匿者狂战士职阶中任意一种从者#骑", "击败「骑兵」「暗匿者」「狂战士」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [4, 6, 7] }]], ["击败骑兵暗匿者狂战士职阶中任意一种敌人#个", "击败「骑兵」「暗匿者」「狂战士」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [4, 6, 7] }]], ["击败骑兵暗匿者魔术师职阶中任意一种从者#骑", "击败「骑兵」「暗匿者」「魔术师」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [4, 6, 5] }]], ["击败骑兵暗匿者职阶中任意一种敌人#个", "击败「骑兵」「暗匿者」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [4, 6] }]], ["击败骑兵狂战士职阶中任意一种敌人#个", "击败「骑兵」「狂战士」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [4, 7] }]], ["击败骑兵魔术师暗匿者狂战士职阶中任意一种从者#个", "击败「骑兵」「魔术师」「暗匿者」「狂战士」职阶中任意一种从者4个", [{ t: "servantClass", ids: [4, 5, 6, 7] }]], ["击败骑兵魔术师暗匿者狂战士职阶中任意一种从者#骑", "击败「骑兵」「魔术师」「暗匿者」「狂战士」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [4, 5, 6, 7] }]], ["击败骑兵魔术师暗匿者狂战士职阶中任意一种敌人#个", "击败「骑兵」「魔术师」「暗匿者」「狂战士」职阶中任意一种敌人20个", [{ t: "enemyClass", ids: [4, 5, 6, 7] }]], ["击败骑兵魔术师暗匿者职阶中任意一种敌人#个", "击败「骑兵」「魔术师」「暗匿者」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [4, 5, 6] }]], ["击败骑兵魔术师狂战士职阶中任意一种敌人#个", "击败「骑兵」「魔术师」「狂战士」职阶中任意一种敌人15个", [{ t: "trait", ids: [103, 104, 106] }]], ["击败枪兵暗匿者狂战士职阶中任意一种从者#骑", "击败「枪兵」「暗匿者」「狂战士」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [3, 6, 7] }]], ["击败枪兵暗匿者狂战士职阶中任意一种敌人#个", "击败「枪兵」「暗匿者」「狂战士」职阶中任意一种敌人15个", [{ t: "enemyClass", ids: [3, 6, 7] }]], ["击败枪兵暗匿者职阶中任意一种从者#个", "击败「枪兵」「暗匿者」职阶中任意一种从者5个", [{ t: "servantClass", ids: [3, 6] }]], ["击败枪兵暗匿者职阶中任意一种从者#骑", "击败「枪兵」「暗匿者」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [3, 6] }]], ["击败枪兵暗匿者职阶中任意一种敌人#个", "击败「枪兵」「暗匿者」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [3, 6] }]], ["击败枪兵弓兵骑兵暗匿者职阶中任意一种从者#骑", "击败「枪兵」「弓兵」「骑兵」「暗匿者」职阶中任意一种从者6骑", [{ t: "servantClass", ids: [3, 2, 4, 6] }]], ["击败枪兵狂战士职阶中任意一种从者#骑", "击败「枪兵」「狂战士」职阶中任意一种从者3骑(战斗中被召唤出来的敌人除外)", [{ t: "servantClass", ids: [3, 7] }]], ["击败枪兵狂战士职阶中任意一种敌人#个", "击败「枪兵」「狂战士」职阶中任意一种敌人15个(战斗中被召唤出来的敌人除外)", [{ t: "enemyClass", ids: [3, 7] }]], ["击败枪兵魔术师狂战士职阶中任意一种从者#骑", "击败「枪兵」「魔术师」「狂战士」职阶中任意一种从者3骑(战斗中被召唤出来的敌人除外)", [{ t: "servantClass", ids: [3, 5, 7] }]], ["击败枪兵魔术师狂战士职阶中任意一种敌人#个", "击败「枪兵」「魔术师」「狂战士」职阶中任意一种敌人15个(战斗中被召唤出来的敌人除外)", [{ t: "enemyClass", ids: [3, 5, 7] }]], ["击败枪兵魔术师职阶中任意一种从者#骑", "击败「枪兵」「魔术师」职阶中任意一种从者3骑(战斗中被召唤出来的敌人除外)", [{ t: "servantClass", ids: [3, 5] }]], ["击败枪兵魔术师职阶中任意一种敌人#个", "击败「枪兵」「魔术师」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [3, 5] }]], ["击败枪兵骑兵暗匿者狂战士职阶中任意一种从者#骑", "击败「枪兵」「骑兵」「暗匿者」「狂战士」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [3, 4, 6, 7] }]], ["击败枪兵骑兵暗匿者职阶中任意一种从者#骑", "击败「枪兵」「骑兵」「暗匿者」职阶中任意一种从者3骑(战斗中被召唤出来的敌人除外)", [{ t: "servantClass", ids: [3, 4, 6] }]], ["击败枪兵骑兵暗匿者职阶中任意一种敌人#个", "击败「枪兵」「骑兵」「暗匿者」职阶中任意一种敌人15个", [{ t: "enemyClass", ids: [3, 4, 6] }]], ["击败枪兵骑兵狂战士职阶中任意一种从者#骑", "击败「枪兵」「骑兵」「狂战士」职阶中任意一种从者5骑", [{ t: "servantClass", ids: [3, 4, 7] }]], ["击败枪兵骑兵狂战士职阶中任意一种敌人#个", "击败「枪兵」「骑兵」「狂战士」职阶中任意一种敌人15个(战斗中被召唤出来的敌人除外)", [{ t: "enemyClass", ids: [3, 4, 7] }]], ["击败枪兵骑兵魔术师狂战士职阶中任意一种从者#骑", "击败「枪兵」「骑兵」「魔术师」「狂战士」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [3, 4, 5, 7] }]], ["击败枪兵骑兵魔术师职阶中任意一种从者#骑", "击败「枪兵」「骑兵」「魔术师」职阶中任意一种从者3骑(战斗中被召唤出来的敌人除外)", [{ t: "servantClass", ids: [3, 4, 5] }]], ["击败枪兵骑兵魔术师职阶中任意一种敌人#个", "击败「枪兵」「骑兵」「魔术师」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [3, 4, 5] }]], ["击败枪兵骑兵职阶中任意一种从者#骑", "击败「枪兵」「骑兵」职阶中任意一种从者3骑", [{ t: "servantClass", ids: [3, 4] }]], ["击败枪兵骑兵职阶中任意一种敌人#个", "击败「枪兵」「骑兵」职阶中任意一种敌人15个(从者以及部分首领级敌方除外)", [{ t: "enemyNotServantClass", ids: [3, 4] }]], ["通关#次场地为草原的自由关卡", "【1100万突破纪念】通关1次场地为「草原」的自由关卡", [{ t: "quest", ids: [93000704, 93000702, 93000705, 93000709, 93020301, 93020302] }]], ["通关#次场地为城池的自由关卡", "【1100万突破纪念】通关1次场地为「城池」的自由关卡", [{ t: "quest", ids: [93000107, 93000208, 93000613, 93020207, 93020210, 93020306] }]], ["通关#次场地为荒野的自由关卡", "【1100万突破纪念】通关1次场地为「荒野」的自由关卡", [{ t: "quest", ids: [93000201, 93000206, 93000209, 93000501, 93000510, 93000502, 93000511, 93000505, 93000603, 93000605, 93000614, 93000710] }]], ["通关#次场地为森林的自由关卡", "【1100万突破纪念】通关1次场地为「森林」的自由关卡", [{ t: "quest", ids: [93000104, 93000106, 93000110, 93000205, 93000210, 93000211, 93000303, 93000310, 93000409, 93000507, 93000703, 93000706, 93000707, 93000714, 93020109, 93020208, 93020209, 93020303] }]], ["通关#次场地为沙滩沙漠的自由关卡", "【1100万突破纪念】通关1次场地为「沙滩·沙漠」的自由关卡", [{ t: "quest", ids: [93000302, 93000308, 93000312, 93000602, 93000601, 93000609, 93000708] }]], ["通关#次场地为山丘的自由关卡", "【1100万突破纪念】通关1次场地为「山丘」的自由关卡", [{ t: "quest", ids: [93000101, 93000102, 93000109, 93000306, 93000509, 93000512, 93020201, 93020206, 93020212] }]], ["通关#次场地为神殿的自由关卡", "【1100万突破纪念】通关1次场地为「神殿」的自由关卡", [{ t: "quest", ids: [93000513, 93000610, 93000707, 93020211] }]], ["通关#次场地为水边的自由关卡", "【1100万突破纪念】通关1次场地为「水边」的自由关卡", [{ t: "quest", ids: [93000301, 93000311, 93000302, 93000308, 93000312, 93000305, 93000309, 93000307, 93000706, 93000708, 93020205, 93020209, 93020210] }]], ["通关#次场地为岩山的自由关卡", "【1100万突破纪念】通关1次场地为「岩山」的自由关卡", [{ t: "quest", ids: [93000604, 93000607, 93020308, 93020305, 93000713, 93000715, 93000606] }]], ["通关#次场地在燃烧的自由关卡", "【1100万突破纪念】通关1次场地在「燃烧」的自由关卡", [{ t: "quest", ids: [93000001, 93000002, 93000003, 93000004, 93000005, 93000006, 93000007, 93000009, 93000711, 93000712, 93000603, 93000612, 93000614, 93020105, 93020107, 93020305] }]], ["通关#次每日任务", "通关5次『每日任务』", [{ t: "quest", ids: [94000701, 94000702, 94000703, 94000704, 94000705, 94000706, 94000707, 94000708, 94000709, 94000710, 94000711, 94000712, 94000713, 94000714, 94000715, 94000716, 94000717, 94000718, 94000719, 94000720, 94000721, 94000722, 94000723, 94000724, 94000725, 94000726, 94000727, 94000728, 94006801, 94006802, 94006803, 94006804, 94006805, 94006806, 94006807, 94006808, 94006809, 94006810, 94006811, 94006812, 94006817, 94006818, 94006819, 94006820, 94006821, 94006822, 94006823, 94006824, 94006825, 94006826, 94006827, 94006828, 94000757, 94000758, 94000759, 94000760, 94000761, 94000762, 94000763, 94000764, 94000765, 94000766, 94000767, 94000768, 94000769, 94000770, 94000771, 94000772, 94006813, 94006814, 94006815, 94006816] }]], ["通关#次任意关卡", "通关10次任意关卡", [{ t: "enemyNotServantClass", ids: [4, 5, 6, 7] }]], ["通关尼禄祭再临～#Autumn～中任意#次关卡", "通关『尼禄祭再临～2018Autumn～』中任意5次关卡", [{ t: "quest", ids: [94016101, 94016102, 94016103, 94016110, 94016111, 94016112, 94016113, 94016114, 94016115, 94016116, 94016117, 94016118, 94016119, 94016120, 94016121, 94016122, 94016123, 94016124, 94016125, 94016126, 94016127, 94016130, 94016131, 94016132, 94016133, 94016134, 94016135, 94016136, 94016137, 94016140, 94016141, 94016142, 94016143, 94016144, 94016145, 94016146] }]], ["完成#次每日任务", "完成5次『每日任务』", [{ t: "quest", ids: [94000729, 94000730, 94000731, 94000732, 94000733, 94000734, 94000735, 94000736, 94000737, 94000738, 94000739, 94000740, 94000741, 94000742, 94000743, 94000744, 94000745, 94000746, 94000747, 94000748, 94000749, 94000750, 94000751, 94000752, 94004313, 94004314, 94004315, 94004316, 94000709, 94000710, 94000711, 94000712, 94000761, 94000762, 94000763, 94000764, 94000765, 94000766, 94000767, 94000768, 94000769, 94000770, 94000771, 94000772, 94000701, 94000702, 94000703, 94000704, 94000705, 94000706, 94000707, 94000708, 94000713, 94000714, 94000715, 94000716, 94000717, 94000718, 94000719, 94000720, 94000721, 94000722, 94000723, 94000724, 94000725, 94000726, 94000727, 94000728, 94000757, 94000758, 94000759, 94000760] }]], ["完成从者夏日庆典中任意关卡#次", "完成『从者·夏日·庆典！』中任意关卡5次", [{ t: "quest", ids: [94027501, 94027502, 94027503, 94027504, 94027505, 94027506, 94027507, 94027508, 94027509, 94027510, 94027511, 94027512, 94027513, 94027514, 94027515, 94027516, 94027517, 94027518, 94027519, 94027520, 94027521, 94027522, 94027523, 94027524, 94027525, 94027526, 94027527, 94027528, 94027529, 94027530, 94027531, 94027532, 94027533, 94027534, 94027535, 94027536, 94027537, 94027538, 94027539, 94027540, 94027541, 94027542, 94027543, 94027544, 94027545, 94027546, 94027547, 94027548, 94027549, 94027550, 94027551, 94027552, 94027553, 94027554, 94027555, 94027556, 94027557, 94027558, 94027559, 94027560, 94027561, 94027562, 94027563, 94027564, 94027565, 94027701, 94027702, 94027703, 94027704, 94027705, 94027706, 94027707, 94027708, 94027709, 94027710, 94027801, 94027802, 94027803, 94027804, 94027805, 94027806, 94027807, 94027808, 94027809, 94027810, 94027811, 94027812, 94027813, 94027814, 94027815, 94027816, 94027817, 94027818, 94027819, 94027820, 94027821, 94027822, 94027823, 94027824, 94027825, 94027826, 94027827, 94027828, 94027829, 94027830, 94027831, 94027832, 94027833, 94027834, 94027835, 94027836, 94027837, 94027838, 94027839, 94027601, 94027602, 94027603, 94027605, 94027606, 94027607, 94027610, 94027611, 94027612, 94027613, 94027614, 94027615, 94027616, 94027617, 94027618, 94027619, 94027620, 94027901, 94027905] }]], ["完成复刻版Fate/AccelZeroOrderLAP_#中任意关卡#次", "完成『复刻版:Fate/AccelZeroOrder-LAP_2-』中任意关卡10次", [{ t: "quest", ids: [94028601, 94028602, 94028603, 94028604, 94028605, 94028606, 94028607, 94028608, 94028609, 94028610, 94028611, 94028612, 94028613, 94028614, 94028615, 94028616, 94028617, 94028618, 94028701, 94028702, 94028703, 94028704, 94028705, 94028706, 94028707, 94028708, 94028709, 94028710, 94028711, 94028712, 94028713, 94028714, 94028715, 94028716, 94028717, 94028718, 94028719, 94028720, 94028721, 94028722, 94028723, 94028724, 94028725, 94028726, 94028727, 94028728, 94028729, 94028730, 94028731, 94028732, 94028733, 94028734, 94028735, 94028736, 94028737, 94028738, 94028739, 94028740, 94028741, 94028742, 94028743, 94028744, 94028745, 94028746, 94028747, 94028748, 94028749, 94028750, 94028620, 94028813, 94028814, 94028801, 94028802, 94028803, 94028804, 94028805, 94028806, 94028807, 94028808, 94028809, 94028810, 94028811, 94028812] }]], ["完成复刻唠唠叨叨明治维新轻量版中任意关卡#次", "完成『复刻:唠唠叨叨明治维新轻量版』中任意关卡10次", [{ t: "quest", ids: [94024001, 94024002, 94024003, 94024004, 94024005, 94024006, 94024007, 94024008, 94024009, 94024010, 94024011, 94024012, 94024013, 94024020, 94024021, 94024050, 94024051, 94024052, 94024053, 94024054, 94024055, 94024056, 94024057, 94024058, 94024059, 94024022, 94024023, 94024060, 94024061, 94024062, 94024063, 94024064, 94024065, 94024066, 94024067, 94024068, 94024069, 94024070, 94024071, 94024072, 94024073, 94024074, 94024075, 94024076, 94024077, 94024078, 94024079, 94024024, 94024030, 94024080, 94024081, 94024082, 94024083, 94024084, 94024085, 94024086, 94024087, 94024088, 94024089, 94024090, 94024091, 94024092] }]], ["完成复刻天魔御伽草子鬼岛轻量版的讨伐战终结战持续战任意关卡#次", "完成『复刻:天魔御伽草子鬼岛轻量版』的「讨伐战」「终结战」「持续战」任意关卡5次", [{ t: "quest", ids: [94013020, 94013021, 94013022, 94013023, 94013024, 94013025, 94013026, 94013027, 94013028, 94013029, 94013030, 94013031, 94013032, 94013033, 94013034, 94013035, 94013036, 94013037, 94013038, 94013039, 94013040, 94013041, 94013042, 94013043, 94013044, 94013045, 94013046, 94013047, 94013048, 94013049, 94013005, 94013010, 94013013, 94013210, 94013211, 94013212, 94013050, 94013051, 94013052, 94013053, 94013054, 94013055, 94013056, 94013057, 94013058, 94013059, 94013220, 94013221, 94013222, 94013223, 94013224, 94013225, 94013226, 94013227, 94013228, 94013229, 94013230, 94013231, 94013232, 94013233, 94013234, 94013235, 94013236, 94013237, 94013238, 94013239, 94013240, 94013241, 94013242, 94013243, 94013244, 94013245, 94013246, 94013247, 94013248, 94013249, 94013015] }]], ["完成复刻saberWars轻量版中任意关卡#次", "完成『复刻:saberWars轻量版』中任意关卡10次", [{ t: "quest", ids: [94022501, 94022502, 94022503, 94022504, 94022505, 94022506, 94022521, 94022522, 94022523, 94022524, 94022525, 94022526, 94022527, 94022528, 94022529, 94022551, 94022552, 94022553, 94022554, 94022555, 94022556, 94022557, 94022558, 94022559, 94022560, 94022561, 94022562, 94022563, 94022564, 94022565, 94022566, 94022701] }]], ["完成每日任务#次", "完成『每日任务』5次", [{ t: "quest", ids: [94000701, 94000702, 94000703, 94000704, 94000705, 94000706, 94000707, 94000708, 94000709, 94000710, 94000711, 94000712, 94000713, 94000714, 94000715, 94000716, 94000717, 94000718, 94000719, 94000720, 94000721, 94000722, 94000723, 94000724, 94000725, 94000726, 94000727, 94000728, 94000757, 94000758, 94000759, 94000760, 94000761, 94000762, 94000763, 94000764, 94000765, 94000766, 94000767, 94000768, 94000769, 94000770, 94000771, 94000772, 94006801, 94006802, 94006803, 94006804, 94006805, 94006806, 94006807, 94006808, 94006809, 94006810, 94006811, 94006812, 94006813, 94006814, 94006815, 94006816, 94006817, 94006818, 94006819, 94006820, 94006821, 94006822, 94006823, 94006824, 94006825, 94006826, 94006827, 94006828] }]], ["完成情人节#语音＆书信来收集吧中任意关卡#次", "完成『情人节2020语音＆书信·来收集吧！』中任意关卡5次", [{ t: "quest", ids: [94033501, 94033502, 94033503, 94033504, 94033505, 94033506, 94033507, 94033601, 94033602, 94033603, 94033604, 94033605, 94033606, 94033607, 94033599] }]], ["完成Apocrypha/InheritanceofGlory中任意关卡#次", "完成『Apocrypha/InheritanceofGlory』中任意关卡5次", [{ t: "quest", ids: [94023301, 94023302, 94023303, 94023304, 94023305, 94023306, 94023307, 94023308, 94023309, 94023310, 94023311, 94023312, 94023313, 94023318, 94023319, 94023320, 94023321, 94023322, 94023323, 94023324, 94023325, 94023326, 94023327, 94023328, 94023329, 94023330, 94023331, 94023332, 94023333, 94023334, 94023335, 94023336, 94023337, 94023338, 94023339, 94023340, 94023341, 94023342, 94023343, 94023344, 94023345, 94023380, 94023401, 94023402, 94023403, 94023404, 94023405, 94023406, 94023407, 94023408, 94023409, 94023410, 94023411, 94023412, 94023413, 94023414, 94023415, 94023416, 94023417, 94023418, 94023419, 94023420, 94023421, 94023422, 94023423, 94023424, 94023425, 94023426, 94023427, 94023428, 94023429, 94023430, 94023431, 94023432, 94023433, 94023434, 94023435, 94023436, 94023437, 94023438, 94023439, 94023440, 94023441, 94023442, 94023443, 94023444, 94023445, 94023446, 94023447, 94023448, 94023449, 94023450, 94023451, 94023452, 94023453, 94023454, 94023455, 94023456, 94023457, 94023458, 94023459, 94023460, 94023461, 94023462, 94023463, 94023464, 94023465, 94023466, 94023467, 94023468, 94023469, 94023470, 94023471, 94023472, 94023473, 94023474, 94023475, 94023476, 94023477, 94023478, 94023479, 94023480, 94023481, 94023482, 94023483, 94023484, 94023485, 94023486, 94023487, 94023488, 94023489, 94023490, 94023491, 94023492, 94023493, 94023494, 94023495, 94023496, 94023497, 94023498, 94023499, 94023501, 94023502, 94023503, 94023504, 94023505, 94023506, 94023507, 94023508, 94023509, 94023510, 94023511, 94023512, 94023513, 94023514, 94023515, 94023516, 94023517, 94023518, 94023519, 94023520, 94023521, 94023522, 94023523, 94023524, 94023525, 94023526, 94023527, 94023528, 94023529, 94023530, 94023531, 94023532, 94023533, 94023534, 94023535, 94023536, 94023537, 94023538, 94023539, 94023540, 94023541, 94023542, 94023543, 94023544, 94023545, 94023546, 94023547, 94023548, 94023549, 94023550, 94023551, 94023552, 94023553, 94023554, 94023555, 94023556, 94023557, 94023558, 94023559, 94023560, 94023561, 94023562, 94023563, 94023564, 94023565, 94023566, 94023567, 94023568, 94023569, 94023570, 94023571, 94023572, 94023573, 94023574, 94023575, 94023576, 94023577, 94023578, 94023579, 94023580, 94023581, 94023582, 94023583, 94023584, 94023585, 94023586, 94023587, 94023588, 94023589, 94023590, 94023591, 94023592, 94023593, 94023594, 94023595, 94023596, 94023597, 94023598, 94023599, 94023601, 94023602, 94023603, 94023604, 94023605, 94023606, 94023607, 94023608, 94023609, 94023610, 94023611, 94023612, 94023613, 94023614, 94023615, 94023616, 94023617, 94023618, 94023619, 94023620, 94023621, 94023622, 94023623, 94023624, 94023625, 94023626, 94023627, 94023628, 94023629, 94023630, 94023631, 94023632, 94023633, 94023634, 94023635, 94023636, 94023637, 94023638, 94023639, 94023640, 94023641, 94023642, 94023643, 94023644, 94023645] }]], ["完成BATTLEINNEWYORK#中任意关卡#次", "完成『BATTLEINNEWYORK2019』中任意关卡5次", [{ t: "quest", ids: [94029001, 94029002, 94029010, 94029011, 94029012, 94029013, 94029014, 94029015, 94029016, 94029017, 94029018, 94029019, 94029020, 94029021, 94029022, 94029023, 94029024, 94029050, 94029051, 94029052, 94029053, 94029054, 94029055] }]], ["在复刻唠唠叨叨本能寺轻量版中击败#个迷你信巨大信", "在『复刻:唠唠叨叨本能寺轻量版』中击败30个「迷你信」「巨大信」", [{ t: "trait", ids: [2079] }]], ["在复刻唠唠叨叨明治维新轻量版中击败迷你信系的敌人#个", "在『复刻:唠唠叨叨明治维新轻量版』中击败「迷你信」系的敌人30个", [{ t: "trait", ids: [94024001] }]], ["在复刻全体信长总进击唠唠叨叨最终本能寺#轻量版中击败#个迷你信系的敌人", "在『复刻:全体信长总进击唠唠叨叨最终本能寺2020轻量版』中击败15个「迷你信」系的敌人", [{ t: "trait", ids: [2221] }]], ["在每日任务宝物库中击败#个敌人", "在『每日任务·宝物库』中击败20个敌人", [{ t: "enemy", ids: [9933600] }]], ["在每日任务搜集种火中击败#个敌人", "在『每日任务·搜集种火』中击败20个敌人", [{ t: "enemy", ids: [1133] }]], ["在每日任务修炼场中击败#个影从者", "在『每日任务·修炼场』中击败3个影从者", [{ t: "enemy", ids: [1122] }]], ["在情人节#活动中通关任意活动关卡#次", "在『情人节2019』活动中通关任意活动关卡10次", [{ t: "quest", ids: [94020901, 94020902, 94020903, 94020904, 94020905, 94020906, 94020907, 94020908, 94020909, 94020910, 94020911, 94020912, 94020913, 94021001, 94020800, 94020811, 94020812] }]], ["在全体信长总进击唠唠叨叨最终本能寺#中击败#个迷你信系的敌人", "在『全体信长总进击唠唠叨叨最终本能寺2020』中击败15个「迷你信」系的敌人", [{ t: "trait", ids: [2221] }]]];
var FREE_QUESTS = [{ id: 93000001, ch: "1-0", pl: "1-0-0", ap: 3, n: "未确认坐标Ｘ－Ａ·宅邸残迹", e: [[9930100, 1, 3, [100, 202, 1002, 1102, 2019, 5010]]] }, { id: 93000002, ch: "1-0", pl: "1-0-1", ap: 4, n: "未确认坐标Ｘ－Ｂ·爆炸中心地", e: [[9930100, 1, 3, [100, 202, 1002, 1102, 2019, 5010]], [9930200, 3, 2, [101, 202, 1002, 1102, 2019, 5010]]] }, { id: 93000003, ch: "1-0", pl: "1-0-2", ap: 4, n: "未确认坐标Ｘ－Ｃ·大桥", e: [[9930100, 1, 4, [100, 202, 1002, 1102, 2019, 5010]], [9930200, 3, 3, [101, 202, 1002, 1102, 2019, 5010]]] }, { id: 93000004, ch: "1-0", pl: "1-0-3", ap: 5, n: "未确认坐标Ｘ－Ｄ·鲜红港口", e: [[9930100, 1, 4, [100, 202, 1002, 1102, 2019, 5010]], [9930300, 2, 4, [102, 202, 1002, 1102, 2019, 5010]]] }, { id: 93000005, ch: "1-0", pl: "1-0-4", ap: 5, n: "未确认坐标Ｘ－Ｅ·骸骨彷徨的教会", e: [[9930100, 1, 4, [100, 202, 1002, 1102, 2019, 5010]], [9930300, 2, 2, [102, 202, 1002, 1102, 2019, 5010]], [400100, 4, 1, [2, 103, 201, 301, 303, 1000, 2000, 2001, 400100]]] }, { id: 93000006, ch: "1-0", pl: "1-0-5", ap: 6, n: "未确认坐标Ｘ－Ｆ·烧尽崩塌的校舍", e: [[9930300, 2, 3, [102, 202, 1002, 1102, 2019, 5010]], [9930100, 1, 3, [100, 202, 1002, 1102, 2019, 5010]], [600200, 6, 1, [1, 105, 202, 300, 304, 1000, 2001, 600200]], [300600, 3, 1, [1, 101, 202, 301, 303, 1000, 2001, 300600]]] }, { id: 93000008, ch: "1-0", pl: "1-0-7", ap: 7, n: "变动坐标点０号·大空洞", e: [[9930400, 6, 4, [105, 201, 1102, 5010]], [9930500, 1, 1, [100, 201, 1102, 5010]], [9930600, 2, 1, [102, 201, 1102, 5010]], [100200, 1, 1, [2, 100, 202, 300, 304, 1000, 2001, 2002, 2113, 100200]]] }, { id: 93000101, ch: "1-1", pl: "1-1-0", ap: 7, n: "栋雷米·贞德诞生之地", e: [[9931100, 3, 2, [1, 101, 202, 1001, 2001, 5010]], [9931000, 1, 4, [1, 100, 202, 1001, 2001, 5010]], [9931200, 1, 1, [1, 100, 202, 1001, 2001, 5010]]] }, { id: 93000102, ch: "1-1", pl: "1-1-1", ap: 7, n: "沃库勒尔·起始的堡垒", e: [[9932500, 4, 4, [103, 201, 1117, 2002, 5010]], [9930100, 1, 2, [100, 202, 1002, 1102, 2019, 5010]]] }, { id: 93000103, ch: "1-1", pl: "1-1-2", ap: 7, n: "拉沙里泰·卢瓦尔河畔", e: [[9931100, 3, 2, [1, 101, 202, 1001, 1002, 2001, 2019, 5010]], [9932500, 4, 6, [103, 201, 1117, 2002, 5010]]] }, { id: 93000104, ch: "1-1", pl: "1-1-3", ap: 7, n: "汝拉·太古之森", e: [[9933900, 1, 2, [1, 100, 201, 2001, 2005, 2019, 5010]], [9934000, 3, 2, [1, 101, 201, 2001, 2005, 2019, 5010]], [9934100, 6, 1, [1, 105, 201, 2001, 2005, 2019, 5010]], [401900, 4, 1, [2, 103, 202, 300, 303, 1000, 2000, 2001, 401900]], [9932500, 4, 2, [103, 201, 1117, 2002, 5010]]] }, { id: 93000105, ch: "1-1", pl: "1-1-4", ap: 7, n: "里昂·死者之城", e: [[9931000, 1, 3, [1, 100, 202, 1001, 1002, 2001, 2019, 5010]], [9931100, 3, 2, [1, 101, 202, 1001, 1002, 2001, 2019, 5010]], [9931200, 1, 2, [1, 100, 202, 1001, 1002, 2001, 2019, 5010]], [601300, 6, 1, [1, 105, 201, 301, 304, 1000, 2001, 601300]]] }, { id: 93000106, ch: "1-1", pl: "1-1-5", ap: 7, n: "蒂耶尔·刃物之镇", e: [[9932500, 4, 6, [103, 201, 1117, 2002, 5010]], [700200, 7, 1, [1, 106, 201, 300, 1000, 2001, 700200]]] }, { id: 93000109, ch: "1-1", pl: "1-1-8", ap: 7, n: "马赛·毗邻地中海", e: [[9931000, 1, 3, [1, 100, 202, 1001, 1002, 2001, 2019, 5010]], [9931100, 3, 5, [1, 101, 202, 1001, 1002, 2001, 2019, 5010]], [9931200, 1, 1, [1, 100, 202, 1001, 1002, 2001, 2019, 5010]]] }, { id: 93000110, ch: "1-1", pl: "1-1-9", ap: 7, n: "波尔多·美酒，干杯", e: [[9934000, 3, 4, [1, 101, 201, 2001, 2005, 2019, 5010]], [9933900, 1, 1, [1, 100, 201, 2001, 2005, 2019, 5010]], [9934100, 6, 3, [1, 105, 201, 2001, 2005, 2019, 5010]]] }, { id: 93000107, ch: "1-1", pl: "1-1-6", ap: 8, n: "奥尔良·命运的堡垒", e: [[9930200, 3, 2, [101, 202, 1002, 1102, 2019, 5010]], [9932500, 4, 3, [103, 201, 1117, 2002, 5010]], [500200, 5, 1, [1, 104, 202, 301, 304, 1000, 2001, 500200]]] }, { id: 93000201, ch: "1-2", pl: "1-2-0", ap: 9, n: "亚壁街道·街道女王", e: [[9930700, 1, 3, [1, 100, 202, 1001, 2001, 5010]], [9930900, 2, 3, [1, 102, 202, 1001, 2001, 5010]], [9930800, 3, 2, [1, 101, 202, 1001, 2001, 5010]], [701000, 7, 1, [1, 106, 202, 301, 304, 1000, 2001, 2113, 701000]]] }, { id: 93000202, ch: "1-2", pl: "1-2-1", ap: 9, n: "罗马·罗马非一日建成", e: [[9930700, 1, 5, [1, 100, 202, 1001, 2001, 5010]], [9930800, 3, 2, [1, 101, 202, 1001, 2001, 5010]]] }, { id: 93000203, ch: "1-2", pl: "1-2-2", ap: 9, n: "佛罗伦萨·花之都", e: [[9930900, 2, 6, [1, 102, 202, 1001, 2001, 5010]], [9930800, 3, 2, [1, 101, 202, 1001, 2001, 5010]], [9930700, 1, 1, [1, 100, 202, 1001, 2001, 5010]]] }, { id: 93000204, ch: "1-2", pl: "1-2-4", ap: 9, n: "梅迪奥兰·平原中心", e: [[9930700, 1, 3, [1, 100, 202, 1001, 2001, 5010]], [9930800, 3, 4, [1, 101, 202, 1001, 2001, 5010]]] }, { id: 93000205, ch: "1-2", pl: "1-2-3", ap: 9, n: "马西利亚·远古的港口", e: [[9930700, 1, 2, [1, 100, 202, 1001, 2001, 5010]], [9930800, 3, 2, [1, 101, 202, 1001, 2001, 5010]], [401100, 4, 1, [2, 103, 202, 302, 303, 1000, 2001, 2113, 401100]], [700500, 7, 1, [1, 106, 202, 302, 305, 1000, 2001, 700500]]] }, { id: 93000206, ch: "1-2", pl: "1-2-5", ap: 9, n: "高卢·燃烧的战火", e: [[9932300, 7, 3, [106, 200, 1106, 5010]], [9930900, 2, 2, [1, 102, 202, 1001, 2001, 5010]], [9930800, 3, 3, [1, 101, 202, 1001, 2001, 5010]], [101300, 1, 1, [1, 100, 202, 302, 305, 1000, 2000, 2001, 2113, 101300]]] }, { id: 93000207, ch: "1-2", pl: "1-2-6", ap: 9, n: "有形之岛·女神的洞窟", e: [[9930300, 2, 5, [102, 202, 1002, 1102, 2019, 5010]], [9930200, 3, 1, [101, 202, 1002, 1102, 2019, 5010]], [701000, 7, 1, [1, 106, 202, 301, 304, 1000, 2001, 2113, 701000]]] }, { id: 93000209, ch: "1-2", pl: "1-2-8", ap: 9, n: "埃特纳火山·沸腾的大地", e: [[9931600, 6, 7, [105, 200, 1002, 1104, 2019, 5010]]] }, { id: 93000208, ch: "1-2", pl: "1-2-7", ap: 10, n: "联军首都·罗马的地平线", e: [[9932300, 7, 2, [106, 200, 1106, 5010]], [9930900, 2, 2, [1, 102, 202, 1001, 2001, 5010]], [9930700, 1, 1, [1, 100, 202, 1001, 2001, 5010]], [701100, 7, 1, [1, 106, 202, 300, 305, 1000, 2001, 2113, 2666, 701100]]] }, { id: 93000210, ch: "1-2", pl: "1-2-9", ap: 10, n: "不列颠尼亚·浓雾深邃之森", e: [[9934000, 3, 3, [1, 101, 201, 2001, 2005, 2019, 5010]], [9933900, 1, 3, [1, 100, 201, 2001, 2005, 2019, 5010]], [9934100, 6, 2, [1, 105, 201, 2001, 2005, 2019, 5010]]] }, { id: 93000301, ch: "1-3", pl: "1-3-0", ap: 12, n: "海盗船·私掠船团", e: [[9931300, 2, 5, [1, 102, 202, 1001, 2001, 5010]], [9931400, 1, 4, [1, 100, 202, 1001, 2001, 5010]]] }, { id: 93000108, ch: "1-1", pl: "1-1-7", ap: 13, n: "巴黎·艺术之都", e: [[9930300, 2, 3, [102, 202, 1002, 1102, 2019, 5010]], [9932500, 4, 3, [103, 201, 1117, 2002, 5010]], [900300, 8, 1, [2, 202, 301, 304, 1000, 2001]]] }, { id: 93000302, ch: "1-3", pl: "1-3-1", ap: 13, n: "海盗岛·海盗大本营", e: [[9931300, 2, 5, [1, 102, 202, 1001, 2001, 5010]], [9931500, 7, 3, [1, 106, 202, 1001, 2001, 5010]], [400300, 4, 1, [2, 103, 301, 304, 1000, 2001, 400300]]] }, { id: 93000303, ch: "1-3", pl: "1-3-2", ap: 13, n: "王者的居岛·被诅咒的海盗们", e: [[9931300, 2, 3, [1, 102, 202, 1001, 1002, 2001, 2019, 5010]], [701500, 7, 1, [1, 106, 202, 301, 305, 1000, 2001, 2113, 701500]], [9931500, 7, 2, [1, 106, 202, 1001, 1002, 2001, 2019, 5010]]] }, { id: 93000304, ch: "1-3", pl: "1-3-3", ap: 13, n: "地图上标记的岛·公牛迷宫", e: [[9930600, 2, 3, [102, 201, 1102, 5010]], [9930500, 1, 5, [100, 201, 1102, 5010]], [700900, 7, 1, [1, 106, 201, 301, 304, 1000, 2001, 2666, 700900]]] }, { id: 93000305, ch: "1-3", pl: "1-3-4", ap: 14, n: "潮眼之海·自由的海原", e: [[9932300, 7, 4, [106, 200, 1106, 5010]], [9931300, 2, 4, [1, 102, 202, 1001, 2001, 5010]]] }, { id: 93000306, ch: "1-3", pl: "1-3-5", ap: 14, n: "翼龙之岛·龙群的乐园", e: [[9932500, 4, 8, [103, 201, 1117, 2002, 5010]]] }, { id: 93000007, ch: "1-0", pl: "1-0-6", ap: 15, n: "未确认坐标Ｘ－Ｇ·熊熊燃烧的森林", e: [[9930100, 1, 2, [100, 202, 1002, 1102, 2019, 5010]], [9930200, 3, 4, [101, 202, 1002, 1102, 2019, 5010]], [9930300, 2, 1, [102, 202, 1002, 1102, 2019, 5010]]] }, { id: 93000211, ch: "1-2", pl: "1-2-10", ap: 15, n: "日耳曼尼亚·黑森林", e: [[9930100, 1, 3, [100, 202, 1002, 1102, 2019, 5010]], [9930200, 3, 2, [101, 202, 1002, 1102, 2019, 5010]], [9930300, 2, 1, [102, 202, 1002, 1102, 2019, 5010]], [9933400, 7, 1, [106, 201, 2005, 5010]]] }, { id: 93000307, ch: "1-3", pl: "1-3-6", ap: 15, n: "暴风雨海域·彷徨的幽灵船", e: [[9931600, 6, 8, [105, 200, 1002, 1104, 2019, 5010]]] }, { id: 93000308, ch: "1-3", pl: "1-3-7", ap: 15, n: "群岛·寂静的入海口", e: [[9931400, 1, 3, [1, 100, 202, 1001, 1002, 2001, 2019, 5010]], [9930500, 1, 3, [100, 201, 1102, 5010]], [700100, 7, 1, [1, 106, 200, 301, 1000, 2000, 2001, 700100]], [501700, 5, 1, [2, 104, 201, 300, 303, 1000, 2001, 501700]]] }, { id: 93000401, ch: "1-4", pl: "1-4-0", ap: 15, n: "旧街·浓雾，马车与瓦斯灯", e: [[9932200, 6, 7, [105, 200, 2781, 5010]]] }, { id: 93000402, ch: "1-4", pl: "1-4-1", ap: 15, n: "白色教堂·贫民窟", e: [[9932200, 6, 6, [105, 200, 2781, 5010]], [600500, 6, 1, [2, 105, 201, 301, 304, 1000, 2001, 600500]]] }, { id: 93000403, ch: "1-4", pl: "1-4-2", ap: 15, n: "伦敦城·伦敦金融城", e: [[9933800, 3, 7, [101, 200, 5010]]] }, { id: 93000312, ch: "1-3", pl: "1-3-7", ap: 16, n: "群岛·隐藏之岛", e: [[9936820, 1, 2, [100, 201, 2019, 5010]], [9936810, 1, 6, [100, 201, 2019, 5010]], [9936830, 1, 1, [100, 201, 2019, 5010]]] }, { id: 93000404, ch: "1-4", pl: "1-4-3", ap: 16, n: "苏活区·魅惑的繁华街", e: [[9932200, 6, 2, [105, 200, 2781, 5010]], [9933800, 3, 2, [101, 200, 5010]], [500400, 5, 1, [2, 104, 202, 302, 305, 1000, 2001, 500400]]] }, { id: 93000405, ch: "1-4", pl: "1-4-4", ap: 16, n: "威斯敏斯特·苏格兰场", e: [[9933800, 3, 4, [101, 200, 5010]], [501000, 5, 1, [1, 104, 202, 301, 303, 1000, 2001, 501000]]] }, { id: 93000406, ch: "1-4", pl: "1-4-5", ap: 16, n: "摄政公园·王室的狩猎场", e: [[9934900, 1, 3, [100, 200, 2781, 5010]], [9933500, 5, 3, [104, 200, 5010]], [9935000, 1, 1, [100, 200, 2781, 5010]]] }, { id: 93000309, ch: "1-3", pl: "1-3-8", ap: 17, n: "暗礁海域·船舶坟场", e: [[9930300, 2, 5, [102, 202, 1002, 1102, 2019, 5010]], [9933000, 5, 4, [2, 104, 201, 2001, 2019, 5010]]] }, { id: 93000310, ch: "1-3", pl: "1-3-9", ap: 17, n: "火山臼之岛·无人发现的岛屿", e: [[9933900, 1, 5, [1, 100, 201, 2001, 2005, 2019, 5010]], [9933200, 4, 4, [1, 103, 201, 2001, 5010]]] }, { id: 93000501, ch: "1-5", pl: "1-5-0", ap: 17, n: "布拉克山·圣山", e: [[9936000, 2, 5, [1, 102, 202, 1001, 2001, 2781, 5010]]] }, { id: 93000502, ch: "1-5", pl: "1-5-1", ap: 17, n: "里弗顿·巨大河床", e: [[9936500, 1, 3, [1, 100, 202, 1001, 2001, 5010]], [9936300, 2, 1, [1, 102, 202, 1001, 2001, 5010]], [9936400, 3, 1, [1, 101, 202, 1001, 2001, 5010]], [300200, 3, 1, [1, 101, 201, 300, 305, 1000, 2001, 300200]], [301100, 3, 1, [1, 101, 200, 302, 305, 1000, 2000, 2001, 301100]]] }, { id: 93000503, ch: "1-5", pl: "1-5-2", ap: 17, n: "丹佛·里高之城", e: [[9936000, 2, 3, [1, 102, 202, 1001, 2001, 2781, 5010]], [9936100, 2, 2, [1, 102, 202, 1001, 2001, 2781, 5010]], [300400, 3, 1, [1, 101, 200, 300, 303, 1000, 2000, 2001, 300400]]] }, { id: 93000504, ch: "1-5", pl: "1-5-3", ap: 17, n: "德明·新芝加哥", e: [[9932500, 4, 7, [103, 201, 1117, 2002, 5010]]] }, { id: 93000506, ch: "1-5", pl: "1-5-5", ap: 17, n: "达拉斯·牛镇体育馆", e: [[9936400, 3, 5, [1, 101, 202, 1001, 2001, 5010]], [9936300, 2, 2, [1, 102, 202, 1001, 2001, 5010]]] }, { id: 93000311, ch: "1-3", pl: "1-3-10", ap: 18, n: "丰硕之海·秘密航路", e: [[9932900, 1, 2, [2, 100, 202, 1001, 2001, 5010]], [9932800, 3, 4, [2, 101, 202, 1001, 2001, 5010]], [9932700, 2, 2, [2, 102, 202, 1001, 2001, 5010]]] }, { id: 93000407, ch: "1-4", pl: "1-4-6", ap: 18, n: "克勒肯维尔·治愈之井", e: [[9930100, 1, 4, [100, 202, 1002, 1102, 2019, 5010]], [9932200, 6, 5, [105, 200, 2781, 5010]]] }, { id: 93000505, ch: "1-5", pl: "1-5-4", ap: 18, n: "拉伯克·德州骑警", e: [[9936500, 1, 4, [1, 100, 202, 1001, 2001, 5010]], [9936300, 2, 2, [1, 102, 202, 1001, 2001, 5010]], [9935900, 6, 1, [105, 201, 2005, 2019, 5010]]] }, { id: 93000507, ch: "1-5", pl: "1-5-6", ap: 18, n: "亚历山德里亚·威克斯岛", e: [[9936500, 1, 3, [1, 100, 202, 1001, 2001, 5010]], [9936400, 3, 2, [1, 101, 202, 1001, 2001, 5010]], [9936300, 2, 1, [1, 102, 202, 1001, 2001, 5010]], [9935800, 2, 1, [102, 201, 2019, 5010]]] }, { id: 93000508, ch: "1-5", pl: "1-5-8", ap: 18, n: "阿尔卡特拉斯岛·监狱岛", e: [[9936400, 3, 5, [1, 101, 202, 1001, 2001, 5010]], [9936500, 1, 1, [1, 100, 202, 1001, 2001, 5010]], [700800, 7, 1, [1, 106, 201, 301, 303, 1000, 2001, 2113, 700800]]] }, { id: 93000509, ch: "1-5", pl: "1-5-9", ap: 18, n: "得梅因·监视据点", e: [[9934400, 6, 3, [1, 105, 201, 2001, 2005, 2019, 5010]], [9933400, 7, 1, [106, 201, 2005, 5010]], [301700, 3, 1, [1, 101, 202, 302, 304, 1000, 2001, 301700]]] }, { id: 93000510, ch: "1-5", pl: "1-5-10", ap: 18, n: "卡尼·大平原", e: [[9936500, 1, 3, [1, 100, 202, 1001, 2001, 5010]], [9936400, 3, 3, [1, 101, 202, 1001, 2001, 5010]], [9935700, 3, 1, [101, 201, 2005, 2019, 5010]]] }, { id: 93000511, ch: "1-5", pl: "1-5-11", ap: 18, n: "蒙哥马利·南国医恋(Hart of Dixie)", e: [[9936300, 2, 6, [1, 102, 202, 1001, 2001, 5010]], [201500, 2, 1, [1, 102, 200, 300, 305, 1000, 2000, 2001, 201500]]] }, { id: 93000408, ch: "1-4", pl: "1-4-7", ap: 19, n: "萨瑟克·博罗市场", e: [[9933800, 3, 6, [101, 200, 5010]], [9930300, 2, 3, [102, 202, 1002, 1102, 2019, 5010]]] }, { id: 93000601, ch: "1-6", pl: "1-6-0", ap: 19, n: "沙尘暴的沙漠·神兽之庭", e: [[9930100, 1, 2, [100, 202, 1002, 1102, 2019, 5010]], [9930200, 3, 2, [101, 202, 1002, 1102, 2019, 5010]], [9930300, 2, 2, [102, 202, 1002, 1102, 2019, 5010]], [9936770, 5, 1, [1, 104, 201, 2000, 2076, 5010]]] }, { id: 93000602, ch: "1-6", pl: "1-6-2", ap: 19, n: "黎明的沙丘·灼热之巅", e: [[9933000, 5, 6, [2, 104, 201, 2001, 2019, 5010]], [9936790, 5, 1, [2, 104, 201, 2019, 5010]]] }, { id: 93000603, ch: "1-6", pl: "1-6-3", ap: 19, n: "死之荒野·热血沸腾的狂宴", e: [[9936710, 6, 4, [1, 105, 202, 1001, 2001, 5010]], [9936720, 7, 3, [1, 106, 202, 1001, 2001, 5010]]] }, { id: 93000604, ch: "1-6", pl: "1-6-5", ap: 19, n: "东之村·已然枯萎的山脊", e: [[9932500, 4, 6, [103, 201, 1117, 2002, 5010]], [9935700, 3, 1, [101, 201, 2005, 2019, 5010]]] }, { id: 93000605, ch: "1-6", pl: "1-6-6", ap: 19, n: "圆桌要塞·游击骑士队", e: [[9931000, 1, 2, [1, 100, 202, 1001, 2001, 5010]], [9931100, 3, 3, [1, 101, 202, 1001, 2001, 5010]], [9936750, 3, 2, [1, 101, 202, 1001, 2001, 5010]], [9936730, 1, 2, [1, 100, 202, 1001, 2001, 5010]]] }, { id: 93000606, ch: "1-6", pl: "1-6-7", ap: 19, n: "晚钟庙·宣告死亡的天使", e: [[9931600, 6, 8, [105, 200, 1002, 1104, 2019, 5010]]] }, { id: 93000409, ch: "1-4", pl: "1-4-8", ap: 20, n: "海德公园·水晶宫的残影", e: [[9930200, 3, 4, [101, 202, 1002, 1102, 2019, 5010]], [9933500, 5, 5, [104, 200, 5010]]] }, { id: 93000512, ch: "1-5", pl: "1-5-12", ap: 20, n: "夏洛特·淘金热", e: [[9936300, 2, 2, [1, 102, 202, 1001, 2001, 5010]], [9936600, 5, 1, [1, 104, 202, 1001, 2001, 5010]], [700500, 7, 1, [1, 106, 202, 302, 305, 1000, 2001, 700500]], [701500, 7, 1, [1, 106, 202, 301, 305, 1000, 2001, 2113, 701500]], [9936400, 3, 2, [1, 101, 202, 1001, 2001, 5010]], [300900, 3, 1, [1, 101, 202, 300, 305, 1000, 2001, 2113, 300900]], [700300, 7, 1, [1, 106, 202, 301, 304, 1000, 2001, 2781, 700300]]] }, { id: 93000513, ch: "1-5", pl: "1-5-7", ap: 20, n: "华盛顿·特别行政区", e: [[9936500, 1, 3, [1, 100, 202, 1001, 2001, 5010]], [9936300, 2, 1, [1, 102, 202, 1001, 2001, 5010]], [9936400, 3, 1, [1, 101, 202, 1001, 2001, 5010]], [9936600, 5, 1, [1, 104, 202, 1001, 2001, 5010]], [9935600, 1, 1, [100, 201, 2076, 2666, 5010]]] }, { id: 93000607, ch: "1-6", pl: "1-6-8", ap: 20, n: "西之村遗迹·无情的残影", e: [[9940350, 6, 2, [1, 105, 202, 300, 304, 1000, 2001]], [9940360, 6, 2, [1, 105, 202, 300, 304, 1000, 2001]], [9940340, 6, 2, [1, 105, 202, 300, 304, 1000, 2001]], [600300, 6, 1, [2, 105, 202, 300, 304, 1000, 2001, 600300]]] }, { id: 93000608, ch: "1-6", pl: "1-6-9", ap: 20, n: "阿特拉斯院·巨人的地窖", e: [[9933500, 5, 3, [104, 200, 5010]], [9936760, 2, 6, [102, 200, 2781, 5010]]] }, { id: 93000611, ch: "1-6", pl: "1-6-4", ap: 20, n: "圣都正门·祝圣之门", e: [[9936730, 1, 2, [1, 100, 202, 1001, 2001, 5010]], [9936750, 3, 2, [1, 101, 202, 1001, 2001, 5010]], [9936740, 2, 1, [1, 102, 202, 1001, 2001, 5010]]] }, { id: 93000612, ch: "1-6", pl: "1-6-11", ap: 20, n: "圣都市街·理想都市", e: [[9932300, 7, 3, [106, 200, 1106, 5010]], [9930800, 3, 2, [1, 101, 202, 1001, 2001, 5010]], [9930700, 1, 1, [1, 100, 202, 1001, 2001, 5010]], [9935610, 1, 1, [100, 201, 2076, 2666, 5010]]] }, { id: 93000701, ch: "1-7", pl: "1-7-5", ap: 20, n: "废都巴比伦·遗失之都", e: [[9937160, 4, 9, [103, 201, 2005, 5010]]] }, { id: 93000702, ch: "1-7", pl: "1-7-0", ap: 20, n: "北之高台·战祸的眺望", e: [[9937160, 4, 5, [103, 201, 2005, 5010]], [9937210, 6, 1, [105, 201, 2002, 2005, 2019, 5010]]] }, { id: 93000703, ch: "1-7", pl: "1-7-1", ap: 20, n: "黑色杉木林·魔兽的居所", e: [[9937160, 4, 7, [103, 201, 2005, 5010]], [9937170, 4, 1, [103, 201, 2005, 5010]]] }, { id: 93000704, ch: "1-7", pl: "1-7-2", ap: 20, n: "高原·旅行者的捷径", e: [[9937180, 3, 4, [101, 201, 2002, 5010]], [9937160, 4, 5, [103, 201, 2005, 5010]]] }, { id: 93020101, ch: "2-0", pl: "2-0-0", ap: 20, n: "代代木二丁目·杂居楼街", e: [[9938810, 5, 6, [1, 104, 202, 304, 1001, 2001, 5010]]] }, { id: 93020102, ch: "2-0", pl: "2-0-1", ap: 20, n: "国道20号·势力范围", e: [[9938830, 2, 2, [1, 102, 202, 304, 1001, 2001, 5010]], [9938840, 2, 3, [1, 102, 202, 304, 1001, 2001, 5010]], [1100500, 11, 1, [1, 201, 301, 304, 1000, 2001, 2005]]] }, { id: 93020201, ch: "2-1", pl: "2-1-0", ap: 20, n: "地底平原·光藓照耀的原野", e: [[9932500, 4, 6, [103, 201, 1117, 2002, 5010]], [9933400, 7, 1, [106, 201, 2005, 5010]]] }, { id: 93020202, ch: "2-1", pl: "2-1-1", ap: 20, n: "野营地·战士的狩猎场", e: [[9932800, 3, 7, [2, 101, 202, 1001, 2001, 5010]], [9935700, 3, 1, [101, 201, 2005, 2019, 5010]]] }, { id: 93020203, ch: "2-1", pl: "2-1-2", ap: 20, n: "河边城市·亚马逊人之宴", e: [[9932900, 1, 9, [2, 100, 202, 1001, 2001, 5010]]] }, { id: 93020301, ch: "2-2", pl: "2-2-0", ap: 20, n: "农田·田园风景", e: [[9939650, 6, 4, [105, 200, 1002, 1104, 2019, 5010]], [9939750, 3, 5, [101, 201, 2005, 2019, 5010]]] }, { id: 93020401, ch: "2-3", pl: "2-3-0", ap: 20, n: "寂静之森·狼之地盘", e: [[9940740, 4, 9, [103, 201, 2005, 5010]]] }, { id: 93020402, ch: "2-3", pl: "2-3-10", ap: 20, n: "卡特家·乌鸦之巢", e: [[9940730, 6, 5, [105, 201, 1002, 2019, 5010]], [9932100, 5, 1, [104, 200, 2019, 5010]]] }, { id: 93030201, ch: "3-0", pl: "3-0-1", ap: 20, n: "锚点·中俄罗斯高地", e: [[9941150, 3, 8, [101, 201, 2002, 5010]], [9935700, 3, 1, [101, 201, 2005, 2019, 5010]]] }, { id: 93030202, ch: "3-0", pl: "3-0-2", ap: 20, n: "雅嘎·斯摩棱斯克·兽镇", e: [[9941080, 1, 5, [1, 100, 201, 1001, 2001, 2005, 5010]], [9941100, 6, 4, [1, 105, 201, 1001, 2001, 2005, 5010]]] }, { id: 93030203, ch: "3-0", pl: "3-0-3", ap: 20, n: "风穴冰窟·地下冷冻库", e: [[9941150, 3, 5, [101, 201, 2002, 5010]], [9941140, 7, 4, [106, 201, 2019, 5010]]] }, { id: 93030301, ch: "3-1", pl: "3-1-0", ap: 20, n: "登陆点·平稳的雪原", e: [[9941450, 6, 6, [105, 200, 2005, 5010]], [9941460, 6, 1, [105, 200, 2005, 5010]], [103300, 1, 1, [1, 100, 201, 302, 303, 1000, 2000, 2001, 2002]]] }, { id: 93030302, ch: "3-1", pl: "3-1-1", ap: 20, n: "薄冰之丘·银世界", e: [[9941450, 6, 4, [105, 200, 2005, 5010]], [9941250, 7, 3, [1, 106, 201, 2001, 2076, 2666, 5010]]] }, { id: 93030303, ch: "3-1", pl: "3-1-2", ap: 20, n: "巨人的花园·炎与冰的狭缝间", e: [[9941250, 7, 4, [1, 106, 201, 2001, 2076, 2666, 5010]], [9941260, 7, 3, [1, 106, 201, 2001, 2076, 2666, 5010]]] }, { id: 93030401, ch: "3-2", pl: "3-2-9", ap: 20, n: "播种地·收获日子", e: [[9941580, 3, 5, [101, 201, 2002, 5010]], [9941570, 4, 4, [103, 200, 2781, 5010]]] }, { id: 93030402, ch: "3-2", pl: "3-2-0", ap: 20, n: "邻村·凄凄切切", e: [[9941580, 3, 5, [101, 201, 2002, 5010]], [9941600, 7, 3, [1, 106, 201, 2001, 2076, 2666, 5010]]] }, { id: 93030403, ch: "3-2", pl: "3-2-1", ap: 20, n: "冰冷窟·不入虎穴焉得虎子", e: [[9941650, 6, 7, [105, 200, 2005, 5010]], [9941590, 6, 1, [105, 201, 2005, 2019, 2076, 5010]]] }, { id: 93030501, ch: "3-3", pl: "3-3-0", ap: 20, n: "起始点·修行的旅途", e: [[9941920, 7, 5, [106, 201, 304, 2005, 2019, 5010]], [9941960, 3, 3, [101, 200, 2000, 2005, 2019, 2113, 5010]]] }, { id: 93030502, ch: "3-3", pl: "3-3-1", ap: 20, n: "比丘·虔诚的城镇", e: [[9941920, 7, 6, [106, 201, 304, 2005, 2019, 5010]], [9941970, 5, 2, [104, 200, 2000, 2005, 2019, 5010]], [203400, 2, 1, [1, 102, 202, 300, 303, 1000, 2001]]] }, { id: 93000514, ch: "1-5", pl: "1-5-13", ap: 21, n: "芝加哥·风之城", e: [[9936000, 2, 3, [1, 102, 202, 1001, 2001, 2781, 5010]], [9936100, 2, 3, [1, 102, 202, 1001, 2001, 2781, 5010]], [9936200, 2, 1, [1, 102, 202, 1001, 2001, 2781, 5010]]] }, { id: 93000609, ch: "1-6", pl: "1-6-10", ap: 21, n: "隐秘之村·梦幻的海市蜃楼", e: [[9936710, 6, 2, [1, 105, 202, 1001, 2001, 5010]], [9936720, 7, 1, [1, 106, 202, 1001, 2001, 5010]], [9936790, 5, 1, [2, 104, 201, 2019, 5010]]] }, { id: 93000613, ch: "1-6", pl: "1-6-12", ap: 21, n: "王城·千年王国", e: [[9936730, 1, 5, [1, 100, 202, 1001, 2001, 5010]], [100700, 1, 1, [1, 100, 201, 300, 303, 1000, 2001, 100700]]] }, { id: 93000705, ch: "1-7", pl: "1-7-6", ap: 21, n: "湿地·川间大地", e: [[9937180, 3, 5, [101, 201, 2002, 5010]], [9937230, 2, 2, [102, 201, 2019, 5010]]] }, { id: 93000706, ch: "1-7", pl: "1-7-7", ap: 21, n: "乌尔·豹子乐园", e: [[9934200, 1, 3, [1, 100, 201, 2001, 2005, 2019, 5010]], [9934400, 6, 3, [1, 105, 201, 2001, 2005, 2019, 5010]], [9933400, 7, 3, [106, 201, 2005, 5010]]] }, { id: 93000707, ch: "1-7", pl: "1-7-13", ap: 21, n: "埃里都·王权之地", e: [[9932500, 4, 9, [103, 201, 1117, 2002, 5010]]] }, { id: 93000708, ch: "1-7", pl: "1-7-8", ap: 21, n: "观测所·母亲之海", e: [[9936810, 1, 3, [100, 201, 2019, 5010]], [9936820, 1, 3, [100, 201, 2019, 5010]], [9936830, 1, 2, [100, 201, 2019, 5010]]] }, { id: 93000709, ch: "1-7", pl: "1-7-9", ap: 21, n: "芦苇原·丰收祈愿", e: [[9937180, 3, 9, [101, 201, 2002, 5010]]] }, { id: 93000710, ch: "1-7", pl: "1-7-10", ap: 21, n: "库撒·冥界入口", e: [[9931600, 6, 6, [105, 200, 1002, 1104, 2019, 5010]], [9100114, 6, 1, [105, 200, 1002, 1104, 2019, 2076, 5010]]] }, { id: 93000711, ch: "1-7", pl: "1-7-11", ap: 21, n: "北壁·魔兽战线旧址", e: [[9937180, 3, 6, [101, 201, 2002, 5010]], [9937170, 4, 1, [103, 201, 2005, 5010]]] }, { id: 93000712, ch: "1-7", pl: "1-7-12", ap: 21, n: "尼普尔·天地连接之所", e: [[9937180, 3, 5, [101, 201, 2002, 5010]], [9937220, 4, 1, [103, 201, 2002, 2076, 5010]]] }, { id: 93000713, ch: "1-7", pl: "1-7-3", ap: 21, n: "艾比夫山·颤抖的灵峰", e: [[9936840, 7, 5, [106, 201, 2005, 2019, 5010]], [9936850, 7, 1, [106, 201, 2005, 2019, 2076, 5010]]] }, { id: 93000714, ch: "1-7", pl: "1-7-4", ap: 21, n: "鲜血神殿·先兆之山", e: [[9937160, 4, 3, [103, 201, 2005, 5010]], [9937170, 4, 2, [103, 201, 2005, 5010]]] }, { id: 93020103, ch: "2-0", pl: "2-0-2", ap: 21, n: "新宿站·水泥迷宫", e: [[9938830, 2, 5, [1, 102, 202, 304, 1001, 2001, 5010]], [9938840, 2, 4, [1, 102, 202, 304, 1001, 2001, 5010]]] }, { id: 93020104, ch: "2-0", pl: "2-0-3", ap: 21, n: "新宿四丁目·旅馆街", e: [[9938810, 5, 5, [1, 104, 202, 304, 1001, 2001, 5010]], [9938860, 7, 1, [106, 201, 2005, 5010]]] }, { id: 93020105, ch: "2-0", pl: "2-0-4", ap: 21, n: "歌舞伎町·不夜城", e: [[9938850, 6, 7, [105, 200, 2781, 5010]], [601300, 7, 1, [1, 106, 201, 301, 304, 1000, 2001, 601300]]] }, { id: 93020106, ch: "2-0", pl: "2-0-5", ap: 21, n: "枪身塔·膛线大厅", e: [[9938850, 6, 9, [105, 200, 2781, 5010]]] }, { id: 93020107, ch: "2-0", pl: "2-0-6", ap: 21, n: "舞会会场·杀戮舞会", e: [[9938850, 6, 3, [105, 200, 2781, 5010]], [9938840, 2, 3, [1, 102, 202, 304, 1001, 2001, 5010]], [9938830, 2, 2, [1, 102, 202, 304, 1001, 2001, 5010]], [602600, 6, 1, [1, 105, 202, 301, 304, 1000, 2001]]] }, { id: 93020108, ch: "2-0", pl: "2-0-7", ap: 21, n: "塔顶楼·后膛枪", e: [[9938850, 6, 5, [105, 200, 2781, 5010]], [9938870, 1, 1, [100, 201, 2076, 2113, 2666, 5010]]] }, { id: 93020109, ch: "2-0", pl: "2-0-8", ap: 21, n: "新宿御苑·恶魔花园", e: [[9938820, 5, 5, [1, 104, 202, 304, 1001, 2001, 5010]], [9932100, 5, 1, [104, 200, 2019, 5010]]] }, { id: 93020110, ch: "2-0", pl: "2-0-9", ap: 21, n: "新宿二丁目·彩虹城", e: [[9933500, 5, 6, [104, 200, 5010]], [9935800, 2, 1, [102, 201, 2019, 5010]]] }, { id: 93020204, ch: "2-1", pl: "2-1-3", ap: 21, n: "桃源乡·梦想之村", e: [[9932300, 7, 7, [106, 200, 1106, 5010]]] }, { id: 93020205, ch: "2-1", pl: "2-1-4", ap: 21, n: "伊苏·背德之都", e: [[9939310, 4, 8, [2, 103, 202, 1001, 2001, 5010]], [9939360, 4, 1, [2, 103, 201, 301, 304, 1000, 2001]]] }, { id: 93020206, ch: "2-1", pl: "2-1-5", ap: 21, n: "北部断崖·罪人废弃场", e: [[9939300, 6, 5, [2, 105, 202, 1001, 2001, 5010]], [9935900, 6, 1, [105, 201, 2005, 2019, 5010]]] }, { id: 93020207, ch: "2-1", pl: "2-1-6", ap: 21, n: "不夜城·无眠之城", e: [[9939300, 6, 7, [2, 105, 202, 1001, 2001, 5010]], [602700, 6, 1, [2, 105, 202, 300, 304, 1000, 2001, 2113]]] }, { id: 93020208, ch: "2-1", pl: "2-1-7", ap: 21, n: "山脚密林·密林远足", e: [[9932700, 2, 4, [2, 102, 202, 1001, 2001, 5010]], [9932500, 4, 5, [103, 201, 1117, 2002, 5010]]] }, { id: 93020209, ch: "2-1", pl: "2-1-8", ap: 21, n: "地底大河·密林观光", e: [[9932700, 2, 5, [2, 102, 202, 1001, 2001, 5010]], [9932800, 3, 4, [2, 101, 202, 1001, 2001, 5010]]] }, { id: 93020210, ch: "2-1", pl: "2-1-9", ap: 21, n: "龙宫城·湖中楼阁", e: [[9939310, 4, 6, [2, 103, 202, 1001, 2001, 5010]], [9939320, 2, 1, [102, 201, 2005, 2019, 2076, 5010]]] }, { id: 93020211, ch: "2-1", pl: "2-1-10", ap: 21, n: "黄金国", e: [[9932900, 1, 7, [2, 100, 202, 1001, 2001, 5010]], [702700, 7, 1, [2, 106, 201, 300, 303, 1000, 2000, 2001, 2113]]] }, { id: 93020212, ch: "2-1", pl: "2-1-11", ap: 21, n: "大地裂隙·钻石之谷", e: [[9933000, 5, 8, [2, 104, 201, 2001, 2019, 5010]], [9933000, 5, 1, [2, 104, 201, 2001, 2019, 2113, 5010]]] }, { id: 93020302, ch: "2-2", pl: "2-2-1", ap: 21, n: "村落·寂寥村落", e: [[9939750, 3, 5, [101, 201, 2005, 2019, 5010]], [9939610, 1, 3, [100, 200, 1002, 2001, 2019, 5010]], [301400, 3, 1, [1, 101, 202, 302, 305, 1000, 2001]]] }, { id: 93020303, ch: "2-2", pl: "2-2-2", ap: 21, n: "草庵·千手千眼", e: [[9939650, 6, 5, [105, 200, 1002, 1104, 2019, 5010]], [9939610, 1, 4, [100, 200, 1002, 2001, 2019, 5010]]] }, { id: 93020304, ch: "2-2", pl: "2-2-3", ap: 21, n: "城下町·枯荣盛衰", e: [[9939610, 1, 8, [100, 200, 1002, 2001, 2019, 5010]]] }, { id: 93020305, ch: "2-2", pl: "2-2-4", ap: 21, n: "战役之地·士兵们的梦之痕迹", e: [[9930100, 1, 5, [100, 202, 1002, 1102, 2019, 5010]], [9939610, 1, 3, [100, 200, 1002, 2001, 2019, 5010]], [202100, 2, 1, [2, 102, 201, 302, 305, 1000, 2001, 2019]]] }, { id: 93020306, ch: "2-2", pl: "2-2-7", ap: 21, n: "土气城·贵船之城", e: [[9939610, 1, 5, [100, 200, 1002, 2001, 2019, 5010]], [9939640, 3, 1, [101, 201, 2005, 2019, 2076, 5010]], [602900, 6, 1, [2, 105, 201, 301, 304, 1000, 2001]]] }, { id: 93020307, ch: "2-2", pl: "2-2-5", ap: 21, n: "后山·无名灵峰", e: [[9939610, 1, 5, [100, 200, 1002, 2001, 2019, 5010]], [9939740, 7, 1, [106, 201, 2001, 2019, 2076, 2666, 5010]], [602100, 7, 1, [2, 106, 201, 301, 304, 1000, 2000, 2001, 2002, 2019, 602100]]] }, { id: 93020308, ch: "2-2", pl: "2-2-6", ap: 21, n: "荒川之原·古战场", e: [[9939610, 1, 5, [100, 200, 1002, 2001, 2019, 5010]], [9936850, 7, 1, [106, 201, 2005, 2019, 2076, 5010]], [702300, 4, 1, [2, 103, 200, 301, 303, 1000, 2000, 2001, 702300]]] }, { id: 93020309, ch: "2-2", pl: "2-2-5", ap: 21, n: "后山·战战兢兢", e: [[9939650, 6, 6, [105, 200, 1002, 1104, 2019, 5010]], [9941760, 6, 1, [105, 201, 2019, 2076, 5010]]] }, { id: 93020403, ch: "2-3", pl: "2-3-1", ap: 21, n: "公众集会堂·审判房间", e: [[9940750, 5, 7, [104, 201, 2005, 2019, 5010]]] }, { id: 93020404, ch: "2-3", pl: "2-3-2", ap: 21, n: "码头·德比码头", e: [[9936710, 6, 5, [1, 105, 202, 1001, 2001, 5010]], [9940750, 5, 4, [104, 201, 2005, 2019, 5010]]] }, { id: 93020405, ch: "2-3", pl: "2-3-3", ap: 21, n: "郊外的宅邸·七个尖角阁的房子", e: [[9936710, 6, 5, [1, 105, 202, 1001, 2001, 5010]], [9940700, 7, 2, [1, 106, 201, 1001, 1002, 2001, 2019, 5010]], [9940710, 7, 1, [2, 106, 201, 1001, 1002, 2001, 2019, 5010]], [9940720, 7, 1, [1, 106, 201, 1001, 1002, 2001, 2019, 5010]]] }, { id: 93020406, ch: "2-3", pl: "2-3-5", ap: 21, n: "维特利家·炼金术之地", e: [[9933800, 3, 9, [101, 200, 5010]]] }, { id: 93020407, ch: "2-3", pl: "2-3-6", ap: 21, n: "牧草地·公共眺望台", e: [[9940740, 4, 5, [103, 201, 2005, 5010]], [9940700, 7, 1, [1, 106, 201, 1001, 1002, 2001, 2019, 5010]], [9940710, 7, 2, [2, 106, 201, 1001, 1002, 2001, 2019, 5010]], [9940720, 7, 1, [1, 106, 201, 1001, 1002, 2001, 2019, 5010]]] }, { id: 93020408, ch: "2-3", pl: "2-3-7", ap: 21, n: "加罗丘陵·行刑之地", e: [[9940700, 7, 2, [1, 106, 201, 1001, 1002, 2001, 2019, 5010]], [9940710, 7, 2, [2, 106, 201, 1001, 1002, 2001, 2019, 5010]], [9940720, 7, 2, [1, 106, 201, 1001, 1002, 2001, 2019, 5010]], [9940730, 6, 3, [105, 201, 1002, 2019, 5010]]] }, { id: 93020409, ch: "2-3", pl: "2-3-8", ap: 21, n: "隐匿处·安全屋", e: [[9940740, 4, 5, [103, 201, 2005, 5010]], [9940750, 5, 3, [104, 201, 2005, 2019, 5010]]] }, { id: 93020410, ch: "2-3", pl: "2-3-9", ap: 21, n: "空房·纯洁领域", e: [[9940700, 7, 3, [1, 106, 201, 1001, 1002, 2001, 2019, 5010]], [9940710, 7, 2, [2, 106, 201, 1001, 1002, 2001, 2019, 5010]], [9940750, 5, 3, [104, 201, 2005, 2019, 5010]]] }, { id: 93020411, ch: "2-3", pl: "2-3-4", ap: 21, n: "拘留所·魔女迷宫", e: [[9930500, 1, 8, [100, 201, 1102, 5010]], [9936790, 5, 1, [2, 104, 201, 2019, 5010]]] }, { id: 93030204, ch: "3-0", pl: "3-0-4", ap: 21, n: "反叛军的堡垒·崖上城堡", e: [[9941080, 1, 8, [1, 100, 201, 1001, 2001, 2005, 5010]], [9935700, 3, 1, [101, 201, 2005, 2019, 5010]]] }, { id: 93030205, ch: "3-0", pl: "3-0-5", ap: 21, n: "雅嘎·瑟乔夫卡·枭之村", e: [[9941090, 2, 5, [1, 102, 201, 1001, 2001, 2005, 5010]], [9936840, 7, 4, [106, 201, 2005, 2019, 5010]]] }, { id: 93030206, ch: "3-0", pl: "3-0-6", ap: 21, n: "烧光的村庄·埋入雪中的烧毁废墟", e: [[9941080, 1, 5, [1, 100, 201, 1001, 2001, 2005, 5010]], [9941140, 7, 4, [106, 201, 2019, 5010]]] }, { id: 93030207, ch: "3-0", pl: "3-0-7", ap: 21, n: "雅嘎·维亚济马·被抛弃的村庄", e: [[9941100, 6, 5, [1, 105, 201, 1001, 2001, 2005, 5010]], [9941150, 3, 4, [101, 201, 2002, 5010]]] }, { id: 93030208, ch: "3-0", pl: "3-0-8", ap: 21, n: "雅嘎·杰缅斯克·边境之村", e: [[9941010, 6, 8, [1, 105, 202, 304, 2001, 5010]], [9935700, 3, 1, [101, 201, 2005, 2019, 5010]]] }, { id: 93030209, ch: "3-0", pl: "3-0-9", ap: 21, n: "雅嘎·图拉·冰冻教会", e: [[9941010, 6, 5, [1, 105, 202, 304, 2001, 5010]], [9941090, 2, 3, [1, 102, 201, 1001, 2001, 2005, 5010]], [1100600, 11, 1, [1, 201, 301, 304, 1000, 2001]]] }, { id: 93030210, ch: "3-0", pl: "3-0-10", ap: 21, n: "遭毁灭的村庄·巨象足迹", e: [[9941140, 7, 4, [106, 201, 2019, 5010]], [9941010, 6, 5, [1, 105, 202, 304, 2001, 5010]]] }, { id: 93030211, ch: "3-0", pl: "3-0-11", ap: 21, n: "大溪谷之堡垒·雪溪城堡", e: [[9941100, 6, 6, [1, 105, 201, 1001, 2001, 2005, 5010]], [703000, 7, 1, [2, 106, 201, 301, 304, 1000, 2001, 2005]], [9939340, 6, 1, [105, 201, 2005, 2019, 2076, 5010]]] }, { id: 93030212, ch: "3-0", pl: "3-0-12", ap: 21, n: "雅嘎·莫斯科·沉睡都市", e: [[9941010, 6, 9, [1, 105, 202, 304, 2001, 5010]]] }, { id: 93030213, ch: "3-0", pl: "3-0-13", ap: 21, n: "大树根部·分裂冻土", e: [[9941010, 6, 4, [1, 105, 202, 304, 2001, 5010]], [9941150, 3, 4, [101, 201, 2002, 5010]], [503500, 5, 1, [2, 104, 202, 302, 305, 1000, 2001]]] }, { id: 93030214, ch: "3-0", pl: "3-0-0", ap: 21, n: "雅嘎·梁赞·牢狱废墟", e: [[9941010, 6, 7, [1, 105, 202, 304, 2001, 5010]], [9933400, 7, 1, [106, 201, 2005, 5010]]] }, { id: 93030304, ch: "3-1", pl: "3-1-3", ap: 21, n: "第23村落·封闭庇护所", e: [[9941380, 4, 5, [2, 103, 200, 2000, 2001, 5010]], [9941450, 6, 4, [105, 200, 2005, 5010]]] }, { id: 93030305, ch: "3-1", pl: "3-1-4", ap: 21, n: "英雄的地窖·皇帝寝床", e: [[9941250, 7, 4, [1, 106, 201, 2001, 2076, 2666, 5010]], [9932300, 7, 3, [106, 200, 1106, 5010]]] }, { id: 93030306, ch: "3-1", pl: "3-1-5", ap: 21, n: "雪与冰之城·寒冰架桥", e: [[9941380, 4, 9, [2, 103, 200, 2000, 2001, 5010]]] }, { id: 93030307, ch: "3-1", pl: "3-1-6", ap: 21, n: "通往尽头之路·绝佳峡谷", e: [[9941260, 7, 5, [1, 106, 201, 2001, 2076, 2666, 5010]], [9941460, 6, 1, [105, 200, 2005, 5010]]] }, { id: 93030308, ch: "3-1", pl: "3-1-7", ap: 21, n: "炎之馆·霜息吹拂山脉", e: [[9941380, 4, 5, [2, 103, 200, 2000, 2001, 5010]], [9941270, 7, 4, [1, 106, 201, 2001, 2076, 2666, 5010]]] }, { id: 93030309, ch: "3-1", pl: "3-1-8", ap: 21, n: "第67村落·复制庇护所", e: [[9941380, 4, 7, [2, 103, 200, 2000, 2001, 5010]], [9941460, 6, 1, [105, 200, 2005, 5010]]] }, { id: 93030310, ch: "3-1", pl: "3-1-9", ap: 21, n: "北之境界·极限领域", e: [[9941260, 7, 3, [1, 106, 201, 2001, 2076, 2666, 5010]], [9941270, 7, 3, [1, 106, 201, 2001, 2076, 2666, 5010]], [303300, 3, 1, [2, 101, 200, 300, 303, 1000, 2000, 2001]]] }, { id: 93030311, ch: "3-1", pl: "3-1-10", ap: 21, n: "被遗忘的神殿·逝去战士们的武器库", e: [[9941380, 4, 8, [2, 103, 200, 2000, 2001, 5010]], [9935610, 1, 1, [100, 201, 2076, 2666, 5010]]] }, { id: 93030404, ch: "3-2", pl: "3-2-2", ap: 21, n: "芥之阵营·雏芥子之园", e: [[9941570, 4, 5, [103, 200, 2781, 5010]], [9941640, 7, 3, [1, 106, 201, 2001, 2076, 2666, 5010]], [103600, 1, 1, [1, 100, 202, 300, 303, 1000, 2001]]] }, { id: 93030405, ch: "3-2", pl: "3-2-3", ap: 21, n: "景阳原·仰不愧天", e: [[9941600, 7, 4, [1, 106, 201, 2001, 2076, 2666, 5010]], [9941620, 2, 2, [102, 200, 2781, 5010]], [703200, 7, 1, [1, 106, 202, 300, 305, 1000, 2001, 2666, 2781]]] }, { id: 93030406, ch: "3-2", pl: "3-2-4", ap: 21, n: "山阳丘·有朋远来", e: [[9941580, 3, 5, [101, 201, 2002, 5010]], [9941620, 2, 2, [102, 200, 2781, 5010]], [403100, 4, 1, [1, 103, 201, 302, 305, 1000, 2001, 2005]]] }, { id: 93030407, ch: "3-2", pl: "3-2-5", ap: 21, n: "收容所·青天白日", e: [[9941550, 6, 4, [1, 105, 202, 1001, 2001, 5010]], [9941620, 2, 3, [102, 200, 2781, 5010]]] }, { id: 93030408, ch: "3-2", pl: "3-2-6", ap: 21, n: "石泉峡·水紫山明", e: [[9941570, 4, 5, [103, 200, 2781, 5010]], [9941620, 2, 4, [102, 200, 2781, 5010]]] }, { id: 93030409, ch: "3-2", pl: "3-2-7", ap: 21, n: "大坪峪·白黑分明", e: [[9941550, 6, 4, [1, 105, 202, 1001, 2001, 5010]], [9941570, 4, 5, [103, 200, 2781, 5010]]] }, { id: 93030410, ch: "3-2", pl: "3-2-8", ap: 21, n: "咸阳·凤鸣朝阳", e: [[9941620, 2, 3, [102, 200, 2781, 5010]], [9941550, 6, 5, [1, 105, 202, 1001, 2001, 5010]], [303500, 3, 1, [2, 101, 202, 300, 303, 1000, 2001]]] }, { id: 93030411, ch: "3-2", pl: "3-2-10", ap: 21, n: "八门洞·地下锻炼场", e: [[9941550, 6, 9, [1, 105, 202, 1001, 2001, 5010]]] }, { id: 93030503, ch: "3-3", pl: "3-3-2", ap: 21, n: "隐遁窟·冥想的岩室", e: [[9941920, 7, 5, [106, 201, 304, 2005, 2019, 5010]], [9941980, 6, 3, [105, 200, 2000, 2005, 2019, 5010]]] }, { id: 93030504, ch: "3-3", pl: "3-3-3", ap: 21, n: "北之灵峰·开悟之顶", e: [[9941950, 7, 5, [1, 106, 202, 1001, 1002, 1104, 2001, 2019, 5010]], [9941940, 3, 1, [101, 200, 2000, 2002, 2019, 2076, 5010]], [303100, 7, 1, [2, 106, 200, 302, 303, 1000, 2001, 2781]]] }, { id: 93030505, ch: "3-3", pl: "3-3-4", ap: 21, n: "西之断层·祈祷的广场", e: [[9941920, 7, 5, [106, 201, 304, 2005, 2019, 5010]], [9941990, 4, 3, [103, 200, 2000, 2005, 2019, 5010]]] }, { id: 93030506, ch: "3-3", pl: "3-3-5", ap: 21, n: "迪瓦尔·壁之村", e: [[9941920, 7, 6, [106, 201, 304, 2005, 2019, 5010]], [9941940, 3, 1, [101, 200, 2000, 2002, 2019, 2076, 5010]]] }, { id: 93030507, ch: "3-3", pl: "3-3-8", ap: 21, n: "神之空岩遗迹·恶魔的领地", e: [[9941920, 7, 8, [106, 201, 304, 2005, 2019, 5010]], [9941930, 7, 1, [106, 201, 304, 2005, 2019, 5010]]] }, { id: 93030508, ch: "3-3", pl: "3-3-6", ap: 21, n: "南之城镇·治愈的城镇", e: [[9941950, 7, 7, [1, 106, 202, 1001, 1002, 1104, 2001, 2019, 5010]], [504300, 5, 1, [1, 104, 201, 302, 305, 1000, 2000, 2001]], [9941930, 7, 1, [106, 201, 304, 2005, 2019, 5010]]] }, { id: 93030509, ch: "3-3", pl: "3-3-9", ap: 21, n: "无穷之地·大龙的床铺", e: [[9941970, 5, 3, [104, 200, 2000, 2005, 2019, 5010]], [9941940, 3, 1, [101, 200, 2000, 2002, 2019, 2076, 5010]], [203300, 2, 1, [1, 102, 200, 301, 305, 1000, 2000, 2001]]] }, { id: 93030510, ch: "3-3", pl: "3-3-7", ap: 21, n: "东之花园·提婆界", e: [[9941970, 5, 5, [104, 200, 2000, 2005, 2019, 5010]], [9936790, 5, 2, [2, 104, 201, 2019, 5010]]] }, { id: 93030601, ch: "3-4", pl: "3-4-0", ap: 21, n: "起航点·幻之海洋", e: [[9936810, 1, 4, [100, 201, 2019, 5010]], [9936820, 1, 2, [100, 201, 2019, 5010]], [9942210, 4, 1, [103, 201, 2005, 2019, 2076, 2781, 5010]]] }, { id: 93030602, ch: "3-4", pl: "3-4-1", ap: 21, n: "赫斯提亚岛·焚火海边", e: [[9942230, 6, 4, [1, 105, 202, 1001, 2001, 5010]], [9942320, 7, 4, [1, 106, 202, 1001, 2001, 5010]], [9942190, 2, 1, [102, 201, 2005, 2019, 2076, 5010]]] }, { id: 93030603, ch: "3-4", pl: "3-4-2", ap: 21, n: "赫卡忒岛·三叉原野", e: [[9942320, 7, 8, [1, 106, 202, 1001, 2001, 5010]], [9942180, 7, 1, [106, 201, 2005, 5010]]] }, { id: 93030604, ch: "3-4", pl: "3-4-3", ap: 21, n: "戴摩斯岛·恐怖荒野", e: [[9942310, 1, 7, [1, 100, 202, 1001, 2001, 5010]], [9936770, 5, 2, [1, 104, 201, 2000, 2076, 5010]]] }, { id: 93030605, ch: "3-4", pl: "3-4-4", ap: 21, n: "阿斯特赖亚岛·正义神殿", e: [[9942310, 1, 6, [1, 100, 202, 1001, 2001, 5010]], [9935600, 1, 1, [100, 201, 2076, 2666, 5010]], [900800, 8, 1, [2, 200, 300, 303, 1000, 2000, 2001]]] }, { id: 93030606, ch: "3-4", pl: "3-4-5", ap: 21, n: "忒提斯岛·母亲沙滩", e: [[9942200, 5, 6, [2, 104, 201, 2001, 2019, 5010]], [9942220, 3, 2, [101, 200, 2781, 5010]]] }, { id: 93030607, ch: "3-4", pl: "3-4-6", ap: 21, n: "厄里斯岛·纷争平原", e: [[9942320, 7, 6, [1, 106, 202, 1001, 2001, 5010]], [9942220, 3, 1, [101, 200, 2781, 5010]], [203000, 2, 1, [1, 102, 200, 300, 303, 1000, 2000, 2001]]] }, { id: 93030608, ch: "3-4", pl: "3-4-7", ap: 21, n: "涅墨西斯岛·神罚狂海", e: [[9942320, 7, 7, [1, 106, 202, 1001, 2001, 5010]], [9942210, 4, 1, [103, 201, 2005, 2019, 2076, 2781, 5010]]] }, { id: 93030609, ch: "3-4", pl: "3-4-8", ap: 21, n: "塔那托斯岛·死之祭坛", e: [[9942230, 6, 3, [1, 105, 202, 1001, 2001, 5010]], [9942310, 1, 3, [1, 100, 202, 1001, 2001, 5010]], [9942320, 7, 3, [1, 106, 202, 1001, 2001, 5010]]] }, { id: 93030701, ch: "3-5", pl: "3-5-0", ap: 21, n: "滑翔点·不为人知的边境", e: [[9942200, 5, 7, [2, 104, 201, 2001, 2019, 5010]], [9942180, 7, 1, [106, 201, 2005, 5010]]] }, { id: 93030702, ch: "3-5", pl: "3-5-1", ap: 21, n: "星间都市西部·仰望大神殿之都市", e: [[9942220, 3, 2, [101, 200, 2781, 5010]], [9942370, 3, 2, [1, 101, 202, 1001, 2001, 5010]]] }, { id: 93030703, ch: "3-5", pl: "3-5-2", ap: 21, n: "星间都市南部·大地与丰饶之都市", e: [[9942420, 6, 7, [105, 200, 2781, 5010]], [9942370, 3, 2, [1, 101, 202, 1001, 2001, 5010]]] }, { id: 93030704, ch: "3-5", pl: "3-5-3", ap: 21, n: "星间都市东部·美与爱之都市", e: [[9932320, 7, 5, [106, 200, 1106, 5010]], [9932300, 7, 2, [106, 200, 1106, 5010]], [9942370, 3, 2, [1, 101, 202, 1001, 2001, 5010]]] }, { id: 93030705, ch: "3-5", pl: "3-5-4", ap: 21, n: "破神同盟基地·前线地下", e: [[9942420, 6, 7, [105, 200, 2781, 5010]], [9942220, 3, 1, [101, 200, 2781, 5010]]] }, { id: 93030706, ch: "3-5", pl: "3-5-5", ap: 21, n: "大工房·黎明的锻造场", e: [[9942420, 6, 6, [105, 200, 2781, 5010]], [104200, 1, 1, [100, 200, 301, 305, 1000, 2000, 2001]], [9942190, 2, 1, [102, 201, 2005, 2019, 2076, 5010]]] }, { id: 93030707, ch: "3-5", pl: "3-5-6", ap: 21, n: "祭坛街·神之膝下", e: [[9942200, 5, 7, [2, 104, 201, 2001, 2019, 5010]], [9942370, 3, 2, [1, 101, 202, 1001, 2001, 5010]]] }, { id: 93030708, ch: "3-5", pl: "3-5-7", ap: 21, n: "空中庭园·诸神庭园", e: [[9942420, 6, 7, [105, 200, 2781, 5010]], [9942210, 4, 1, [103, 201, 2005, 2019, 2076, 2781, 5010]]] }, { id: 93030709, ch: "3-5", pl: "3-5-8", ap: 21, n: "机神回廊·巨神通道", e: [[9942200, 5, 7, [2, 104, 201, 2001, 2019, 5010]], [9942210, 4, 1, [103, 201, 2005, 2019, 2076, 2781, 5010]]] }, { id: 93030710, ch: "3-5", pl: "3-5-9", ap: 21, n: "大祭坛·神谕祭坛", e: [[9942420, 6, 6, [105, 200, 2781, 5010]], [9942200, 5, 2, [2, 104, 201, 2001, 2019, 5010]], [404000, 4, 1, [2, 103, 200, 302, 303, 1000, 2000, 2001]]] }, { id: 93030711, ch: "3-5", pl: "3-5-10", ap: 21, n: "地下机构带·外围·秘密机库", e: [[9942420, 6, 9, [105, 200, 2781, 5010]]] }, { id: 93030801, ch: "4-0", pl: "4-0-0", ap: 21, n: "七条四坊·侍从池领", e: [[9942590, 3, 6, [101, 201, 2019, 5010]], [9942700, 6, 1, [105, 201, 2019, 2076, 5010]]] }, { id: 93030802, ch: "4-0", pl: "4-0-1", ap: 21, n: "七条二坊·西七条", e: [[9942590, 3, 5, [101, 201, 2019, 5010]], [9942670, 6, 1, [105, 201, 2005, 2019, 5010]], [104700, 1, 1, [1, 100, 202, 302, 303, 1000, 2001]]] }, { id: 93030803, ch: "4-0", pl: "4-0-2", ap: 21, n: "六条大路·游街之刑", e: [[9942590, 3, 4, [101, 201, 2019, 5010]], [9942680, 1, 5, [100, 200, 1002, 2001, 2019, 5010]]] }, { id: 93030804, ch: "4-0", pl: "4-0-3", ap: 21, n: "贵族宅邸·中川附近", e: [[9941770, 5, 8, [104, 200, 2019, 5010]], [9942700, 6, 1, [105, 201, 2019, 2076, 5010]]] }, { id: 93030805, ch: "4-0", pl: "4-0-4", ap: 21, n: "朱雀门·天子南面", e: [[9942680, 1, 7, [100, 200, 1002, 2001, 2019, 5010]], [9942650, 7, 1, [106, 201, 2019, 2076, 2666, 5010]]] }, { id: 93030806, ch: "4-0", pl: "4-0-11", ap: 21, n: "平安宫·宴之松原", e: [[9942680, 1, 8, [100, 200, 1002, 2001, 2019, 5010]], [9942700, 6, 1, [105, 201, 2019, 2076, 5010]]] }, { id: 93030807, ch: "4-0", pl: "4-0-5", ap: 21, n: "朱雀大路·千本通", e: [[9942690, 6, 5, [105, 200, 1002, 1104, 2019, 5010]], [9942590, 3, 4, [101, 201, 2019, 5010]]] }, { id: 93030808, ch: "4-0", pl: "4-0-6", ap: 21, n: "稻荷神社·狐之洞窟", e: [[9934900, 1, 3, [100, 200, 2781, 5010]], [9935000, 1, 4, [100, 200, 2781, 5010]], [9941940, 3, 1, [101, 200, 2000, 2002, 2019, 2076, 5010]]] }, { id: 93030809, ch: "4-0", pl: "4-0-7", ap: 21, n: "大宫大路·百鬼夜行", e: [[9940650, 7, 3, [1, 106, 201, 2001, 2019, 5010]], [9942650, 7, 1, [106, 201, 2019, 2076, 2666, 5010]], [702200, 7, 1, [2, 106, 201, 301, 304, 1000, 2001, 2019, 702200]]] }, { id: 93030810, ch: "4-0", pl: "4-0-8", ap: 21, n: "赖光的宅邸·一条宅邸", e: [[9930400, 6, 8, [105, 201, 1102, 5010]], [9942700, 6, 1, [105, 201, 2019, 2076, 5010]]] }, { id: 93030811, ch: "4-0", pl: "4-0-9", ap: 21, n: "五条大桥·邂逅之桥", e: [[9942590, 3, 7, [101, 201, 2019, 5010]], [9942600, 3, 2, [101, 201, 2019, 2076, 5010]]] }, { id: 93030812, ch: "4-0", pl: "4-0-10", ap: 21, n: "大江山·鬼之栖所", e: [[9940650, 7, 6, [1, 106, 201, 2001, 2019, 5010]], [9942650, 7, 1, [106, 201, 2019, 2076, 2666, 5010]]] }, { id: 93030813, ch: "4-0", pl: "4-0-12", ap: 21, n: "三条三坊·鬼之游乐场", e: [[9942590, 3, 6, [101, 201, 2019, 5010]], [9942650, 7, 2, [106, 201, 2019, 2076, 2666, 5010]]] }, { id: 93031000, ch: "3-6", pl: "3-6-0", ap: 21, n: "雾之海岸·遗忘之沙滩", e: [[9942900, 7, 6, [106, 201, 2019, 5010]], [9942910, 11, 2, [201, 2019, 2076, 5010]]] }, { id: 93031001, ch: "3-6", pl: "3-6-1", ap: 21, n: "康沃尔之村·无名之森", e: [[9940740, 4, 5, [103, 201, 2005, 5010]], [9942970, 1, 4, [1, 100, 201, 2001, 2005, 5010]]] }, { id: 93031002, ch: "3-6", pl: "3-6-2", ap: 21, n: "索尔兹伯里·星光圣堂", e: [[9936730, 1, 3, [1, 100, 202, 1001, 2001, 5010]], [9936740, 2, 4, [1, 102, 202, 1001, 2001, 5010]], [9936790, 5, 2, [2, 104, 201, 2019, 5010]]] }, { id: 93031003, ch: "3-6", pl: "3-6-3", ap: 21, n: "格洛斯特·妖精们的拍卖会", e: [[9942990, 7, 3, [106, 201, 1001, 2001, 2019, 5010]], [9932610, 4, 1, [103, 201, 2002, 2076, 5010]], [204300, 2, 1, [2, 102, 201, 301, 304, 1000, 2001, 2019]]] }, { id: 93031004, ch: "3-6", pl: "3-6-4", ap: 21, n: "泪之河·许愿之渊", e: [[9942900, 7, 6, [106, 201, 2019, 5010]], [9936830, 1, 3, [100, 201, 2019, 5010]]] }, { id: 93031005, ch: "3-6", pl: "3-6-5", ap: 21, n: "诺里奇·铁之都，煤之海", e: [[9942970, 1, 7, [1, 100, 201, 2001, 2005, 5010]], [9935600, 1, 1, [100, 201, 2076, 2666, 5010]]] }, { id: 93031006, ch: "3-6", pl: "3-6-6", ap: 21, n: "卡美洛·赦免之城", e: [[9936750, 3, 5, [1, 101, 202, 1001, 2001, 5010]], [9942890, 5, 2, [1, 104, 201, 2001, 5010]], [704000, 7, 1, [2, 106, 201, 300, 304, 1000, 2001, 2113]]] }, { id: 93031007, ch: "3-6", pl: "3-6-7", ap: 21, n: "伦蒂尼恩·希望之废都", e: [[9942970, 1, 7, [1, 100, 201, 2001, 2005, 5010]], [9942890, 5, 2, [1, 104, 201, 2001, 5010]]] }, { id: 93031008, ch: "3-6", pl: "3-6-8", ap: 21, n: "曼彻斯特·弱肉强食", e: [[9940740, 6, 5, [105, 201, 2005, 2019, 5010]], [9942890, 5, 2, [1, 104, 201, 2001, 5010]], [105000, 1, 1, [2, 100, 201, 301, 303, 1000, 2001]]] }, { id: 93031009, ch: "3-6", pl: "3-6-9", ap: 21, n: "湖区·边界之森", e: [[9942900, 7, 4, [106, 201, 2019, 5010]], [9942910, 11, 2, [201, 2019, 2076, 5010]], [304800, 3, 1, [2, 101, 201, 302, 304, 1000, 2001, 2002]]] }, { id: 93031010, ch: "3-6", pl: "3-6-10", ap: 21, n: "尽头海岸·大地的尽头", e: [[9931900, 3, 6, [1, 101, 202, 1001, 2001, 5010]], [9942910, 11, 2, [201, 2019, 2076, 5010]]] }, { id: 93031011, ch: "3-6", pl: "3-6-11", ap: 21, n: "奥克尼·雨之都", e: [[9936740, 2, 6, [1, 102, 202, 1001, 2001, 5010]], [9942910, 11, 2, [201, 2019, 2076, 5010]]] }, { id: 93031201, ch: "4-1", pl: "4-1-0", ap: 21, n: "边界城镇·阵地建造", e: [[9943810, 7, 4, [1, 2, 106, 202, 1000, 2001]], [9943800, 6, 5, [1, 2, 105, 202, 1000, 2001]]] }, { id: 93031202, ch: "4-1", pl: "4-1-1", ap: 21, n: "破晓平原·愚者的岔路", e: [[9943790, 5, 3, [1, 2, 104, 202, 1000, 2001]], [9943750, 1, 3, [1, 2, 100, 202, 1000, 2001]], [9939610, 1, 3, [100, 200, 1000, 1002, 2001, 2019, 5010]]] }, { id: 93031203, ch: "4-1", pl: "4-1-4", ap: 21, n: "中部森林·三界分立", e: [[9943790, 5, 3, [1, 2, 104, 202, 1000, 2001]], [9943770, 3, 3, [1, 2, 101, 202, 1000, 2001]], [9933400, 7, 2, [106, 201, 2005, 5010]]] }, { id: 93031204, ch: "4-1", pl: "4-1-13", ap: 21, n: "黄昏之森·隐者的退路", e: [[9943810, 7, 3, [1, 2, 106, 202, 1000, 2001]], [9943800, 6, 3, [1, 2, 105, 202, 1000, 2001]], [9936730, 1, 3, [1, 100, 202, 1000, 2001, 5010]]] }, { id: 93031205, ch: "4-1", pl: "4-1-5", ap: 21, n: "天崄山脉·要害之堡垒", e: [[9940750, 5, 6, [104, 201, 2005, 2019, 5010]], [9939640, 3, 2, [101, 201, 2005, 2019, 2076, 5010]]] }, { id: 93031206, ch: "4-1", pl: "4-1-6", ap: 21, n: "王道界域据点·遍历之都", e: [[9941420, 7, 4, [106, 201, 2005, 5010]], [9943800, 6, 2, [1, 2, 105, 202, 1000, 2001]], [9943750, 1, 2, [1, 2, 100, 202, 1000, 2001]], [9943810, 7, 1, [1, 2, 106, 202, 1000, 2001]]] }, { id: 93031207, ch: "4-1", pl: "4-1-15", ap: 21, n: "克桑滕之塔·月光大炮增幅装置", e: [[9943790, 5, 5, [1, 2, 104, 202, 1000, 2001]], [9943760, 2, 4, [1, 2, 102, 202, 1000, 2001]]] }, { id: 93031208, ch: "4-1", pl: "4-1-7", ap: 21, n: "阿查果克堡垒·傀儡的根据地", e: [[9941760, 6, 1, [105, 201, 2019, 2076, 5010]], [9941570, 4, 5, [103, 200, 2781, 5010]], [9943860, 5, 1, [1, 104, 202, 301, 303, 1000, 2001]]] }, { id: 93031209, ch: "4-1", pl: "4-1-12", ap: 21, n: "湖畔平原·柔和的残响", e: [[9940740, 4, 5, [103, 201, 2005, 5010]], [9943760, 2, 2, [1, 2, 102, 202, 1000, 2001]], [9943780, 4, 2, [1, 2, 103, 202, 1000, 2001]]] }, { id: 93031210, ch: "4-1", pl: "4-1-8", ap: 21, n: "锡尔米乌姆·一夜要塞", e: [[9943750, 1, 5, [1, 2, 100, 202, 1000, 2001]], [9943780, 4, 4, [1, 2, 103, 202, 1000, 2001]]] }, { id: 93031211, ch: "4-1", pl: "4-1-2", ap: 21, n: "复权界域据点·赎罪之都", e: [[9943760, 2, 3, [1, 2, 102, 202, 1000, 2001]], [9943780, 4, 4, [1, 2, 103, 202, 1000, 2001]], [404700, 4, 1, [1, 103, 202, 300, 303, 1000, 2001, 2113]]] }, { id: 93031212, ch: "4-1", pl: "4-1-9", ap: 21, n: "门前平原·赤空之地", e: [[9943800, 6, 3, [1, 2, 105, 202, 1000, 2001]], [9943760, 2, 3, [1, 2, 102, 202, 1000, 2001]], [9943810, 7, 1, [1, 2, 106, 202, 1000, 2001]], [9943480, 6, 1, [105, 201, 2002, 2005, 2019, 5010]]] }, { id: 93031301, ch: "3-7", pl: "3-7-0", ap: 21, n: "奇科莫斯托克·七座洞窟", e: [[9944100, 2, 6, [1, 102, 202, 1001, 2001, 5010]], [9933400, 7, 2, [106, 201, 2005, 5010]]] }, { id: 93031302, ch: "3-7", pl: "3-7-1", ap: 21, n: "角形岩山·咏星之丘", e: [[9940330, 4, 6, [103, 201, 5010]], [9944040, 4, 2, [103, 201, 2002, 5010]]] }, { id: 93031303, ch: "3-7", pl: "3-7-2", ap: 21, n: "玉米地·伟大太阳的恩惠", e: [[9942710, 3, 6, [101, 201, 2005, 2019, 5010]], [9944230, 7, 3, [106, 201, 2002, 5010]]] }, { id: 93031304, ch: "3-7", pl: "3-7-3", ap: 21, n: "特拉特拉乌基·没有尽头之河", e: [[9941920, 7, 3, [106, 201, 304, 2005, 2019, 5010]], [9941930, 7, 1, [106, 201, 304, 2005, 2019, 5010]], [1000900, 10, 1, [2, 201, 300, 303, 1000, 2000, 2001, 2076, 2666, 2781]]] }, { id: 93031305, ch: "3-7", pl: "3-7-4", ap: 21, n: "大平原·硕果之大平原", e: [[9944090, 1, 6, [1, 100, 202, 1001, 2001, 5010]], [9944050, 6, 3, [105, 201, 2002, 5010]]] }, { id: 93031306, ch: "3-7", pl: "3-7-5", ap: 21, n: "奇琴伊察·黄金都市", e: [[9944090, 1, 4, [1, 100, 202, 1001, 2001, 5010]], [9944100, 2, 4, [1, 102, 202, 1001, 2001, 5010]], [604700, 6, 1, [1, 105, 200, 301, 303, 1000, 2000, 2001]]] }, { id: 93031307, ch: "3-7", pl: "3-7-6", ap: 21, n: "坠机点·豹之力量", e: [[9944090, 1, 3, [1, 100, 202, 1001, 2001, 5010]], [9944100, 2, 3, [1, 102, 202, 1001, 2001, 5010]], [9944110, 7, 3, [1, 106, 202, 1001, 2001, 5010]]] }, { id: 93031308, ch: "3-7", pl: "3-7-7", ap: 21, n: "伊斯塔乌基·刃与风之谷", e: [[9940650, 7, 5, [1, 106, 201, 2001, 2019, 5010]], [9939740, 7, 2, [106, 201, 2001, 2019, 2076, 2666, 5010]], [103700, 1, 1, [2, 100, 201, 300, 303, 1000, 2001]]] }, { id: 93031309, ch: "3-7", pl: "3-7-8", ap: 21, n: "墨西哥城·血与鸟之湖", e: [[9944230, 7, 4, [106, 201, 2002, 5010]], [9944090, 1, 4, [1, 100, 202, 1001, 2001, 5010]], [2800500, 0, 1, [2, 201, 300, 303, 1000, 2000, 2001]]] }, { id: 93031310, ch: "3-7", pl: "3-7-9", ap: 21, n: "卡恩的废墟·神话的王国", e: [[9940700, 7, 3, [1, 106, 201, 1001, 1002, 2001, 2019, 5010]], [9940720, 7, 3, [1, 106, 201, 1001, 1002, 2001, 2019, 5010]], [9944110, 7, 2, [1, 106, 202, 1001, 2001, 5010]]] }, { id: 93031311, ch: "3-7", pl: "3-7-11", ap: 21, n: "索索亚乌基·银河沙丘", e: [[9943480, 6, 1, [105, 201, 2002, 2005, 2019, 5010]], [9939320, 2, 1, [102, 201, 2005, 2019, 2076, 5010]], [303200, 3, 1, [2, 101, 201, 301, 304, 1000, 2000, 2001, 2113]]] }, { id: 93031312, ch: "3-7", pl: "3-7-12", ap: 21, n: "梅兹蒂特兰·歌唱的伊鲁维卡·亚特尔", e: [[9941920, 7, 6, [106, 201, 304, 2005, 2019, 5010]], [9944230, 7, 3, [106, 201, 2002, 5010]]] }, { id: 93031316, ch: "3-7", pl: "3-7-10", ap: 21, n: "烤玉米地·神之肉", e: [[9944050, 6, 6, [105, 201, 2002, 5010]], [9944040, 4, 2, [103, 201, 2002, 5010]]] }, { id: 93000610, ch: "1-6", pl: "1-6-1", ap: 22, n: "大神殿·太阳王的居城", e: [[9936710, 6, 1, [1, 105, 202, 1001, 2001, 5010]], [9936720, 7, 3, [1, 106, 202, 1001, 2001, 5010]], [9936770, 5, 1, [1, 104, 201, 2000, 2076, 5010]], [9936780, 5, 1, [2, 104, 201, 2000, 2076, 5010]]] }, { id: 93000614, ch: "1-6", pl: "1-6-13", ap: 22, n: "无之大地·荒凉世界", e: [[9933100, 2, 2, [1, 102, 201, 2001, 5010]], [9933200, 4, 5, [1, 103, 201, 2001, 5010]], [9933300, 6, 1, [1, 105, 201, 2001, 5010]]] }, { id: 93031012, ch: "3-6", pl: "3-6-12", ap: 22, n: "爱丁堡·甜蜜厨房", e: [[9931900, 3, 5, [1, 101, 202, 1001, 2001, 5010]], [9941250, 7, 4, [1, 106, 201, 2001, 2076, 2666, 5010]]] }, { id: 93031013, ch: "3-6", pl: "3-6-13", ap: 22, n: "新达灵顿·杀戮剧场", e: [[9942990, 7, 5, [106, 201, 1001, 2001, 2019, 5010]], [9940330, 4, 4, [103, 201, 5010]]] }, { id: 93031014, ch: "3-6", pl: "3-6-14", ap: 22, n: "牛津·餐馆街", e: [[9942900, 7, 5, [106, 201, 2019, 5010]], [9942970, 1, 4, [1, 100, 201, 2001, 2005, 5010]]] }, { id: 93031015, ch: "3-6", pl: "3-6-15", ap: 22, n: "多佛宅邸", e: [[9936810, 1, 4, [100, 201, 2019, 5010]], [9936820, 1, 3, [100, 201, 2019, 5010]], [9942890, 5, 2, [1, 104, 201, 2001, 5010]]] }, { id: 93031213, ch: "4-1", pl: "4-1-3", ap: 22, n: "复仇界域据点·鲜红的绚烂与漆黑的疯狂", e: [[9943750, 1, 3, [1, 2, 100, 202, 1000, 2001]], [9943810, 7, 2, [1, 2, 106, 202, 1000, 2001]], [9943790, 5, 2, [1, 2, 104, 202, 1000, 2001]], [704200, 7, 1, [2, 106, 201, 301, 305, 1000, 2001]]] }, { id: 93031214, ch: "4-1", pl: "4-1-10", ap: 22, n: "莱辛巴赫·失落的瀑布", e: [[9943780, 4, 4, [1, 2, 103, 202, 1000, 2001]], [9943770, 3, 5, [1, 2, 101, 202, 1000, 2001]]] }, { id: 93031215, ch: "4-1", pl: "4-1-11", ap: 22, n: "止境荒野·未确认领域", e: [[9933800, 3, 8, [101, 200, 5010]], [9939320, 2, 1, [102, 201, 2005, 2019, 2076, 5010]]] }, { id: 93031216, ch: "4-1", pl: "4-1-14", ap: 22, n: "约维努斯堡垒·外墙修补中", e: [[9943780, 4, 4, [1, 2, 103, 202, 1000, 2001]], [9943810, 7, 4, [1, 2, 106, 202, 1000, 2001]], [9943770, 3, 1, [1, 2, 101, 202, 1000, 2001]]] }, { id: 93031313, ch: "3-7", pl: "3-7-13", ap: 22, n: "亚亚乌基·没有太阳的地底山脉", e: [[9930200, 3, 4, [101, 202, 1002, 1102, 2019, 5010]], [9930300, 2, 4, [102, 202, 1002, 1102, 2019, 5010]], [9940290, 6, 1, [105, 200, 1002, 1104, 2019, 2076, 5010]]] }, { id: 93031314, ch: "3-7", pl: "3-7-14", ap: 22, n: "卡拉克穆尔·水之废都", e: [[9944340, 7, 7, [106, 201, 2002, 5010]], [9944130, 5, 1, [104, 200, 1002, 2019, 2076, 5010]]] }, { id: 93031315, ch: "3-7", pl: "3-7-15", ap: 22, n: "蒂卡尔遗迹·蝙蝠的宫殿", e: [[9944090, 1, 3, [1, 100, 202, 1001, 2001, 5010]], [9944100, 2, 3, [1, 102, 202, 1001, 2001, 5010]], [9944110, 7, 2, [1, 106, 202, 1001, 2001, 5010]], [9944130, 5, 1, [104, 200, 1002, 2019, 2076, 5010]]] }];

// games/fgo/flows/_shared/mission_planner.ts
var TRAIT_SERVANT = 1000;
var TRAIT_NOT_BASED_ON_SERVANT = 2666;
function normalizeMissionText(raw) {
  return raw.replace(/\[[0-9A-Fa-f]{6}\]/g, "").replace(/\[-\]/g, "").replace(/\s+/g, "").replace(/^\s*【[^】]*(?:纪念|活动|前夕|Project|突破|应援|联动|复刻)[^】]*】/i, "").replace(/[（(][^）)]*[）)]/g, "").replace(/[【】『』「」《》〈〉"'“”‘’·、，。！？!?,.:：；;\-—]/g, "").replace(/[殺杀]/g, "暗").replace(/骑/g, "个").replace(/\d+/g, "#");
}
function parseProgressText(raw) {
  const s = raw.replace(/\s+/g, "").replace(/[／｜|]/g, "/");
  const m = s.match(/(\d+)\/(\d+)/);
  if (m) {
    const current = Number.parseInt(m[1], 10);
    const target = Number.parseInt(m[2], 10);
    if (Number.isFinite(current) && Number.isFinite(target) && target > 0 && current <= target * 2) {
      return { current: Math.min(current, target), target };
    }
    return null;
  }
  const digitsOnly = s.match(/^\d{2,4}$/);
  if (digitsOnly) {
    const d = digitsOnly[0];
    const half = d.length >> 1;
    const left = d.slice(0, half);
    const right = d.slice(d.length + 1 >> 1);
    const current = Number.parseInt(left, 10);
    const target = Number.parseInt(right, 10);
    if (Number.isFinite(current) && Number.isFinite(target) && target > 0 && current <= target) {
      return { current, target };
    }
  }
  return null;
}
var PATTERN_INDEX = new Map;
for (const entry of MISSION_PATTERNS) {
  const k = normalizeMissionText(entry[1]);
  if (!PATTERN_INDEX.has(k))
    PATTERN_INDEX.set(k, entry);
  if (!PATTERN_INDEX.has(entry[0]))
    PATTERN_INDEX.set(entry[0], entry);
}
function classifyMission(raw) {
  const remaining = raw.completed ? 0 : Math.max(0, raw.target - raw.current);
  if (remaining <= 0) {
    return { raw, remaining: 0, kind: "done" };
  }
  const compact = raw.desc.replace(/\s+/g, "").replace(/[殺杀]/g, "暗");
  if (/(所有|全部).*(任务|御主任务)/.test(compact) && /完成|通关/.test(compact)) {
    return { raw, remaining, kind: "meta" };
  }
  if (/友情点召唤/.test(compact)) {
    return { raw, remaining, kind: "fp_summon" };
  }
  if (/强化.*(从者|概念礼装|礼装)/.test(compact) || /进行.*强化/.test(compact)) {
    return { raw, remaining, kind: "enhance" };
  }
  if (/编[入人].*(出击|完成任意关卡)|队伍.*出击|编成/.test(compact)) {
    return { raw, remaining, kind: "party_trait" };
  }
  if (/通关.*(自由关卡|任务|关卡)/.test(compact) && !/(场地|拥有|处于)/.test(compact)) {
    return { raw, remaining, kind: "any_quest" };
  }
  if (/获得战利品|获得道具/.test(compact)) {
    const pat = PATTERN_INDEX.get(normalizeMissionText(raw.desc));
    return {
      raw,
      remaining,
      kind: "drop_prob",
      patternDesc: pat?.[1],
      conds: pat?.[2],
      probabilistic: true
    };
  }
  const key = normalizeMissionText(raw.desc);
  const pat = PATTERN_INDEX.get(key);
  if (pat) {
    return {
      raw,
      remaining,
      kind: "kill_or_quest",
      patternDesc: pat[1],
      conds: pat[2]
    };
  }
  return { raw, remaining, kind: "unknown" };
}
function hasAny(hay, needles) {
  for (let i = 0;i < needles.length; i++) {
    if (hay.indexOf(needles[i]) >= 0)
      return true;
  }
  return false;
}
function hasAll(hay, needles) {
  for (let i = 0;i < needles.length; i++) {
    if (hay.indexOf(needles[i]) < 0)
      return false;
  }
  return true;
}
function isQuestCond(t) {
  return t === "quest" || t === "questTrait";
}
function matchQuestCond(cond, quest) {
  if (cond.t === "quest")
    return cond.ids.indexOf(quest.id) >= 0;
  if (cond.t === "questTrait") {
    const ind = quest.ind ?? [];
    return cond.a === 1 ? hasAll(ind, cond.ids) : hasAny(ind, cond.ids);
  }
  return false;
}
function matchEnemyCond(cond, svtId, classId, traits) {
  switch (cond.t) {
    case "trait":
      return cond.a === 1 ? hasAll(traits, cond.ids) : hasAny(traits, cond.ids);
    case "enemy":
      return cond.ids.indexOf(svtId) >= 0;
    case "enemyClass":
      return cond.ids.indexOf(classId) >= 0;
    case "servantClass":
      return traits.indexOf(TRAIT_SERVANT) >= 0 && cond.ids.indexOf(classId) >= 0;
    case "enemyNotServantClass":
      return traits.indexOf(TRAIT_NOT_BASED_ON_SERVANT) >= 0 && cond.ids.indexOf(classId) >= 0;
    default:
      return false;
  }
}
function countMissionContribution(conds, quest, condAnd = false) {
  if (conds.length === 0)
    return 0;
  if (isQuestCond(conds[0].t)) {
    let matched = condAnd;
    for (let i = 0;i < conds.length; i++) {
      const r = matchQuestCond(conds[i], quest);
      if (condAnd && !r)
        return 0;
      if (!condAnd && r) {
        matched = true;
        break;
      }
    }
    return matched ? 1 : 0;
  }
  let total = 0;
  for (let ei = 0;ei < quest.e.length; ei++) {
    const [svtId, classId, count, traits] = quest.e[ei];
    let matched = condAnd;
    for (let ci = 0;ci < conds.length; ci++) {
      const r = matchEnemyCond(conds[ci], svtId, classId, traits);
      if (condAnd && !r) {
        matched = false;
        break;
      }
      if (!condAnd && r) {
        matched = true;
        break;
      }
    }
    if (matched)
      total += count;
  }
  return total;
}
function planWeeklyMissions(missions, opts) {
  const excluded = opts?.excludedQuestIds;
  const allowed = opts?.allowedChapters;
  const includeProb = opts?.includeProbabilistic ?? false;
  const maxNodes = opts?.maxNodes ?? 2500;
  const maxRuns = opts?.maxRunsPerQuest ?? 15;
  const unsolvable = [];
  const candidates = [];
  for (const raw of missions) {
    const c = classifyMission(raw);
    if (c.kind === "done")
      continue;
    if (c.kind === "kill_or_quest" && c.conds && c.conds.length > 0) {
      candidates.push(c);
    } else if (c.kind === "drop_prob" && includeProb && c.conds && c.conds.length > 0) {
      candidates.push(c);
    } else if (c.kind === "any_quest") {
      unsolvable.push({ mission: c, reason: "any_quest_deferred" });
    } else {
      unsolvable.push({ mission: c, reason: c.kind });
    }
  }
  if (candidates.length === 0) {
    return { items: [], totalAp: 0, covered: [], unsolvable, searchNodes: 0 };
  }
  const questsPool = FREE_QUESTS.filter((q) => {
    if (q.ap <= 0)
      return false;
    if (excluded && excluded.has(q.id))
      return false;
    if (allowed && !allowed.has(q.ch))
      return false;
    return true;
  });
  const covered = [];
  const contribsByTask = [];
  for (const m of candidates) {
    const row = questsPool.map((q) => countMissionContribution(m.conds, q));
    let anyPos = false;
    for (let i = 0;i < row.length; i++) {
      if (row[i] > 0) {
        anyPos = true;
        break;
      }
    }
    if (!anyPos) {
      unsolvable.push({ mission: m, reason: "no_available_quest" });
      continue;
    }
    covered.push(m);
    contribsByTask.push(row);
  }
  if (covered.length === 0) {
    return { items: [], totalAp: 0, covered: [], unsolvable, searchNodes: 0 };
  }
  const T = covered.length;
  const targets = covered.map((m) => m.remaining);
  let cols = [];
  for (let qi = 0;qi < questsPool.length; qi++) {
    const gain = new Array(T);
    let any = false;
    for (let ti = 0;ti < T; ti++) {
      const g = contribsByTask[ti][qi];
      gain[ti] = g;
      if (g > 0)
        any = true;
    }
    if (any)
      cols.push({ quest: questsPool[qi], ap: questsPool[qi].ap, gain });
  }
  const dominated = new Uint8Array(cols.length);
  for (let i = 0;i < cols.length; i++) {
    if (dominated[i])
      continue;
    for (let j = 0;j < cols.length; j++) {
      if (i === j || dominated[j])
        continue;
      if (cols[i].ap > cols[j].ap)
        continue;
      let geAll = true;
      let strictlyBetter = cols[i].ap < cols[j].ap;
      for (let ti = 0;ti < T; ti++) {
        if (cols[i].gain[ti] < cols[j].gain[ti]) {
          geAll = false;
          break;
        }
        if (cols[i].gain[ti] > cols[j].gain[ti])
          strictlyBetter = true;
      }
      if (geAll && (strictlyBetter || i < j))
        dominated[j] = 1;
    }
  }
  cols = cols.filter((_, idx) => dominated[idx] === 0);
  const greedyRuns = new Array(cols.length).fill(0);
  const remG = targets.slice();
  let greedyAp = 0;
  for (let step = 0;step < 60; step++) {
    let bestIdx = -1;
    let bestScore = 0;
    for (let ci = 0;ci < cols.length; ci++) {
      if (greedyRuns[ci] >= maxRuns)
        continue;
      const col = cols[ci];
      let eff = 0;
      for (let ti = 0;ti < T; ti++) {
        if (remG[ti] > 0 && col.gain[ti] > 0) {
          eff += Math.min(col.gain[ti], remG[ti]) / targets[ti];
        }
      }
      const score = eff / col.ap;
      if (score > bestScore + 0.000000000001) {
        bestScore = score;
        bestIdx = ci;
      }
    }
    if (bestIdx < 0)
      break;
    greedyRuns[bestIdx] += 1;
    greedyAp += cols[bestIdx].ap;
    for (let ti = 0;ti < T; ti++)
      remG[ti] = Math.max(0, remG[ti] - cols[bestIdx].gain[ti]);
    if (remG.every((v) => v === 0))
      break;
  }
  let bestAp = remG.every((v) => v === 0) ? greedyAp : Number.POSITIVE_INFINITY;
  let bestRuns = greedyRuns.slice();
  const maxRate = new Array(T).fill(0);
  for (let ti = 0;ti < T; ti++) {
    let mr = 0;
    for (let ci = 0;ci < cols.length; ci++) {
      const r = cols[ci].gain[ti] / cols[ci].ap;
      if (r > mr)
        mr = r;
    }
    maxRate[ti] = mr;
  }
  const order = cols.map((_, i) => i).sort((a, b) => {
    let sa = 0;
    let sb = 0;
    for (let ti = 0;ti < T; ti++) {
      sa += Math.min(cols[a].gain[ti], targets[ti]) / targets[ti];
      sb += Math.min(cols[b].gain[ti], targets[ti]) / targets[ti];
    }
    return sb / cols[b].ap - sa / cols[a].ap;
  });
  let nodes = 0;
  const curRuns = new Array(cols.length).fill(0);
  const rem = targets.slice();
  function lowerBound() {
    let lb = 0;
    for (let ti = 0;ti < T; ti++) {
      if (rem[ti] > 0) {
        const mr = maxRate[ti];
        if (mr <= 0)
          return Number.POSITIVE_INFINITY;
        const need = rem[ti] / mr;
        if (need > lb)
          lb = need;
      }
    }
    return lb;
  }
  function dfs(apSoFar, lastOrderPos) {
    if (++nodes > maxNodes)
      return;
    if (apSoFar >= bestAp)
      return;
    if (apSoFar + Math.floor(lowerBound() - 0.000000001) >= bestAp)
      return;
    let pivot = -1;
    let pivotNeed = -1;
    for (let ti = 0;ti < T; ti++) {
      if (rem[ti] <= 0)
        continue;
      if (rem[ti] > pivotNeed) {
        pivotNeed = rem[ti];
        pivot = ti;
      }
    }
    if (pivot < 0) {
      bestAp = apSoFar;
      bestRuns = curRuns.slice();
      return;
    }
    for (let oi = lastOrderPos;oi < order.length; oi++) {
      if (nodes > maxNodes)
        return;
      const ci = order[oi];
      const col = cols[ci];
      if (col.gain[pivot] <= 0)
        continue;
      if (curRuns[ci] >= maxRuns)
        continue;
      if (apSoFar + col.ap >= bestAp)
        continue;
      curRuns[ci] += 1;
      const saved = rem.slice();
      for (let ti = 0;ti < T; ti++)
        rem[ti] = Math.max(0, rem[ti] - col.gain[ti]);
      dfs(apSoFar + col.ap, oi);
      for (let ti = 0;ti < T; ti++)
        rem[ti] = saved[ti];
      curRuns[ci] -= 1;
    }
  }
  if (Number.isFinite(bestAp) && cols.length > 0) {
    dfs(0, 0);
  }
  const items = [];
  if (Number.isFinite(bestAp)) {
    for (let ci = 0;ci < cols.length; ci++) {
      if (bestRuns[ci] > 0) {
        items.push({
          quest: cols[ci].quest,
          times: bestRuns[ci],
          totalAp: cols[ci].ap * bestRuns[ci]
        });
      }
    }
  }
  items.sort((a, b) => a.quest.ap - b.quest.ap || a.quest.id - b.quest.id);
  return {
    items,
    totalAp: Number.isFinite(bestAp) ? bestAp : 0,
    covered,
    unsolvable,
    searchNodes: nodes
  };
}

// games/fgo/flows/_shared/mission_claim.ts
var ALL_MISSION_TABS = ["daily", "weekly", "limited", "extra"];
var MISSION_TMPL = {
  entry: "mission/entry",
  pageTitle: "mission/page_title",
  claimAllReady: "mission/claim_all_ready",
  claimAllDisabled: "mission/claim_all_disabled",
  claimConfirmTitle: "mission/claim_confirm_title",
  claimConfirmBtn: "mission/claim_confirm_btn",
  claimResultTitle: "mission/claim_result_title",
  claimResultCloseR: "mission/claim_result_close_r",
  tab: {
    daily: ["mission/tab_daily_on", "mission/tab_daily_off"],
    weekly: ["mission/tab_weekly_on", "mission/tab_weekly_off"],
    extra: ["mission/tab_special_on", "mission/tab_special_off"],
    limited: ["mission/tab_limited_on", "mission/tab_limited_off"]
  },
  storageFull: "giftbox/礼物盒已满提示"
};
var MISSION_ROI = {
  entry: { x: 455, y: 615, w: 120, h: 100 },
  title: { x: 1020, y: 0, w: 260, h: 75 },
  tabs: { x: 560, y: 105, w: 545, h: 70 },
  tabByKey: {
    daily: { x: 580, y: 112, w: 105, h: 55 },
    weekly: { x: 714, y: 112, w: 105, h: 55 },
    extra: { x: 848, y: 112, w: 105, h: 55 },
    limited: { x: 984, y: 112, w: 105, h: 55 }
  },
  claimAll: { x: 1090, y: 175, w: 170, h: 68 },
  claimConfirmTitle: { x: 400, y: 10, w: 220, h: 80 },
  claimConfirmBtn: { x: 700, y: 580, w: 280, h: 95 },
  claimResultTitle: { x: 500, y: 60, w: 280, h: 95 },
  claimResultCloseR: { x: 600, y: 500, w: 220, h: 120 },
  listText: { x: 588, y: 215, w: 530, h: 495 },
  headerSummary: { x: 575, y: 175, w: 365, h: 48 },
  storageFull: { x: 300, y: 180, w: 680, h: 360 },
  swipeFrom: { x: 960, y: 590 },
  swipeTo: { x: 960, y: 280 }
};
var MISSION_SCROLLBAR_OPTS = {
  trackRoi: { x: 1235, y: 245, w: 44, h: 465 },
  topTipRoi: { x: 1235, y: 245, w: 44, h: 40 },
  bottomTipRoi: { x: 1235, y: 635, w: 44, h: 75 },
  maxDrags: 4
};
var MISSION_TH = {
  ui: 0.05,
  claimAll: 0.05,
  tab: 0.05,
  badge: 0.06
};
function isMissionPage(ctx) {
  return ctx.match(MISSION_TMPL.pageTitle, MISSION_TH.ui, MISSION_ROI.title) !== null;
}
function openMissionPage(ctx) {
  ctx.refresh();
  if (isMissionPage(ctx))
    return true;
  if (!isMainInterface(ctx)) {
    dismissSafePopups(ctx, { maxSteps: 3, allowConfirmYes: false });
    if (!returnToMain(ctx, { maxSteps: 4 })) {
      ctx.log("error", "mission: 未能回到主界面（fail-closed）");
      return false;
    }
  }
  let entry = null;
  for (let i = 0;i < 12 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (handleNetworkError(ctx))
      continue;
    entry = ctx.match(MISSION_TMPL.entry, MISSION_TH.ui, MISSION_ROI.entry);
    if (entry)
      break;
    ctx.sleep(400);
  }
  if (!entry) {
    ctx.log("error", "mission: 未识别到主界面御主任务入口（mission/entry）");
    return false;
  }
  ctx.sleep(600);
  for (let attempt = 0;attempt < 3 && !ctx.cancelled(); attempt++) {
    ctx.refresh();
    if (isMissionPage(ctx))
      return true;
    const hit = ctx.match(MISSION_TMPL.entry, MISSION_TH.ui, MISSION_ROI.entry) ?? entry;
    ctx.tapHit(hit);
    const deadline = Date.now() + 3000;
    while (!ctx.cancelled() && Date.now() < deadline) {
      ctx.sleep(400);
      ctx.refresh();
      if (handleNetworkError(ctx))
        continue;
      if (isMissionPage(ctx))
        return true;
    }
  }
  ctx.log("error", "mission: 点击御主任务入口后未确认进入任务页");
  return false;
}
function waitTabSettled(ctx) {
  ctx.sleep(450);
  const deadline = Date.now() + 1200;
  let prev = ctx.snapshot(MISSION_ROI.listText);
  while (!ctx.cancelled() && Date.now() < deadline) {
    ctx.sleep(180);
    ctx.refresh();
    if (ctx.diffRatio(prev, MISSION_ROI.listText) < 0.008)
      return;
    prev = ctx.snapshot(MISSION_ROI.listText);
  }
}
function switchTab(ctx, tab) {
  const [onName, offName] = MISSION_TMPL.tab[tab];
  const roi = MISSION_ROI.tabByKey[tab];
  for (let attempt = 0;attempt < 3 && !ctx.cancelled(); attempt++) {
    ctx.refresh();
    if (ctx.match(onName, MISSION_TH.tab, roi))
      return true;
    const offHit = ctx.match(offName, MISSION_TH.tab, roi);
    if (!offHit) {
      if (attempt === 2) {
        ctx.log("warn", `mission: 未识别到页签 ${tab}（${onName}/${offName}）`);
        return false;
      }
      ctx.sleep(300);
      continue;
    }
    ctx.tapHit(offHit);
    const deadline = Date.now() + 1800;
    while (!ctx.cancelled() && Date.now() < deadline) {
      ctx.sleep(220);
      ctx.refresh();
      if (handleNetworkError(ctx))
        continue;
      if (ctx.match(onName, MISSION_TH.tab, roi)) {
        waitTabSettled(ctx);
        return true;
      }
    }
  }
  return false;
}
function groupMissionLines(lines) {
  const sorted = lines.filter((ln) => ln.text.trim().length > 0 && ln.confidence >= 0.4).slice().sort((a, b) => a.y - b.y || a.x - b.x);
  const entries = [];
  const used = new Uint8Array(sorted.length);
  for (let i = 0;i < sorted.length; i++) {
    if (used[i])
      continue;
    const prog = parseProgressText(sorted[i].text);
    if (!prog)
      continue;
    used[i] = 1;
    const py = sorted[i].y + sorted[i].h / 2;
    const descParts = [];
    for (let j = 0;j < sorted.length; j++) {
      if (used[j])
        continue;
      const cy = sorted[j].y + sorted[j].h / 2;
      const t = sorted[j].text.replace(/\s+/g, "");
      if (/^([目自]标进行度?|已完成|已获取|已自动领取|可领取|-?完成-?|Mission|举办期间.*)$/i.test(t))
        continue;
      if (cy >= py - 115 && cy <= py - 12 && sorted[j].x < 1080) {
        descParts.push(sorted[j]);
        used[j] = 1;
      }
    }
    descParts.sort((a, b) => a.y - b.y || a.x - b.x);
    const desc = descParts.map((p) => p.text.trim()).join("");
    const cjkCount = (desc.match(/[\u4e00-\u9fff]/g) ?? []).length;
    if (desc.length >= 4 && cjkCount >= 2) {
      entries.push({ desc, current: prog.current, target: prog.target });
    }
  }
  return entries;
}
function scanCurrentTabMissions(ctx, maxScrolls = 6) {
  const seen = new Map;
  scrollToTop(ctx, MISSION_SCROLLBAR_OPTS);
  let stillCount = 0;
  for (let i = 0;i <= maxScrolls && !ctx.cancelled(); i++) {
    ctx.refresh();
    const lines = ctx.ocrLines(MISSION_ROI.listText);
    const batch = groupMissionLines(lines);
    for (const item of batch) {
      const key = normalizeMissionText(item.desc);
      const prev = seen.get(key);
      if (!prev || item.current > prev.current)
        seen.set(key, item);
    }
    if (isScrollbarAtBottom(ctx, MISSION_SCROLLBAR_OPTS))
      break;
    if (i < maxScrolls) {
      const before = ctx.snapshot(MISSION_ROI.listText);
      swipePoints(ctx, MISSION_ROI.swipeFrom, MISSION_ROI.swipeTo, 380, 140);
      ctx.sleep(750);
      ctx.refresh();
      if (ctx.diffRatio(before, MISSION_ROI.listText) < 0.01) {
        stillCount++;
        if (stillCount >= 2)
          break;
      } else {
        stillCount = 0;
      }
    }
  }
  return Array.from(seen.values());
}
function readDailyAndWeeklyMissions(ctx) {
  if (!openMissionPage(ctx)) {
    return { ok: false, reason: "open_mission_page_failed", daily: [], weekly: [] };
  }
  const daily = [];
  const weekly = [];
  if (switchTab(ctx, "daily")) {
    daily.push(...scanCurrentTabMissions(ctx, 3));
  } else {
    ctx.log("warn", "mission: 无法切换每日页签，每日任务列表为空");
  }
  if (switchTab(ctx, "weekly")) {
    weekly.push(...scanCurrentTabMissions(ctx, 6));
  } else {
    ctx.log("warn", "mission: 无法切换每周页签，每周任务列表为空");
  }
  return { ok: daily.length > 0 || weekly.length > 0, daily, weekly };
}
function claimCurrentTab(ctx) {
  ctx.refresh();
  if (ctx.match(MISSION_TMPL.storageFull, MISSION_TH.ui, MISSION_ROI.storageFull)) {
    return "storage_full";
  }
  const ready = ctx.match(MISSION_TMPL.claimAllReady, MISSION_TH.claimAll, MISSION_ROI.claimAll);
  if (ready) {
    ctx.tapHit(ready);
    ctx.sleep(900);
    ctx.refresh();
    if (ctx.match(MISSION_TMPL.storageFull, MISSION_TH.ui, MISSION_ROI.storageFull)) {
      ctx.log("error", "mission: 领取时触发仓库/礼物盒上限，立即停机");
      return "storage_full";
    }
    if (ctx.match(MISSION_TMPL.claimConfirmTitle, MISSION_TH.ui, MISSION_ROI.claimConfirmTitle)) {
      const btn = ctx.match(MISSION_TMPL.claimConfirmBtn, MISSION_TH.ui, MISSION_ROI.claimConfirmBtn);
      if (!btn) {
        ctx.log("error", "mission: 检测到领取确认弹窗但未命中「领取」按钮，fail-closed");
        return "missing";
      }
      ctx.tapHit(btn);
      ctx.sleep(1500);
      ctx.refresh();
      if (ctx.match(MISSION_TMPL.storageFull, MISSION_TH.ui, MISSION_ROI.storageFull)) {
        ctx.log("error", "mission: 确认领取后触发仓库/礼物盒上限，立即停机");
        return "storage_full";
      }
    }
    dismissSafePopups(ctx, {
      maxSteps: 10,
      allowConfirmYes: false,
      beforeClose: (c) => {
        const hint = c.match("settle/tap_hint_core", SETTLE_TH.settleHint, SETTLE_ROI.tapHintNarrow);
        if (hint) {
          c.tapHit(hint);
          c.sleep(1000);
          return true;
        }
        if (c.match(MISSION_TMPL.claimResultTitle, MISSION_TH.ui, MISSION_ROI.claimResultTitle)) {
          const fullClose = c.match("enhance/close_btn", 0.08, { x: 450, y: 480, w: 380, h: 200 });
          if (fullClose) {
            c.tapHit(fullClose);
            c.sleep(600);
            return true;
          }
          const rightClose = c.match(MISSION_TMPL.claimResultCloseR, 0.03, MISSION_ROI.claimResultCloseR);
          if (rightClose) {
            c.tapHit(rightClose);
            c.sleep(600);
            return true;
          }
          c.sleep(450);
          return true;
        }
        return false;
      }
    });
    ctx.sleep(1200);
    return "claimed";
  }
  const disabled = ctx.match(MISSION_TMPL.claimAllDisabled, MISSION_TH.claimAll, MISSION_ROI.claimAll);
  if (disabled)
    return "none";
  return "missing";
}
function claimAllMissions(ctx, tabs = ALL_MISSION_TABS) {
  if (!openMissionPage(ctx)) {
    return { ok: false, reason: "open_mission_page_failed", claimedTabs: [], blockedByStorage: false };
  }
  const claimedTabs = [];
  for (const tab of tabs) {
    if (ctx.cancelled()) {
      return { ok: false, reason: "cancelled", claimedTabs, blockedByStorage: false };
    }
    if (!switchTab(ctx, tab)) {
      ctx.log("warn", `mission: 跳过未识别的页签 ${tab}`);
      continue;
    }
    if (tab === "daily") {
      const s = claimCurrentTab(ctx);
      if (s === "storage_full")
        return { ok: false, reason: "storage_full", claimedTabs, blockedByStorage: true };
      if (s === "claimed") {
        ctx.log("info", "mission: 页签 daily 已全部领取");
        claimedTabs.push(tab);
      } else {
        ctx.log("info", "mission: 日常页签为自动领取（无统一领取按钮），跳过");
      }
      continue;
    }
    const status = claimCurrentTab(ctx);
    if (status === "storage_full") {
      return { ok: false, reason: "storage_full", claimedTabs, blockedByStorage: true };
    }
    if (status === "claimed") {
      ctx.log("info", `mission: 页签 ${tab} 已全部领取`);
      claimedTabs.push(tab);
    } else if (status === "none") {
      ctx.log("info", `mission: 页签 ${tab} 无可领取奖励`);
    } else {
      ctx.log("warn", `mission: 页签 ${tab} 未识别到全部领取按钮（待实拍模板），保守跳过`);
    }
  }
  return { ok: true, claimedTabs, blockedByStorage: false };
}

// games/fgo/flows/_shared/weekly_missions.ts
function isNonSettleAfterBattle(ctx) {
  return isMainInterface(ctx) || isMissionPage(ctx) || ctx.match("support/header_select", 0.05, { x: 900, y: 0, w: 380, h: 95 }) !== null;
}
function runOneQuestBattle(ctx, questTitle, opts) {
  const br = runQuestBattleTS(ctx, {
    questTitle,
    strategy: opts.strategy || "auto",
    maxTurn: opts.maxTurn ?? 40,
    apples: 0,
    formationMode: opts.formationMode,
    formationId: opts.formationId
  });
  if (br.outcome !== "won") {
    throw new Error(`weekly_missions: 战前准备/战斗未完成 (${br.outcome})`);
  }
  advanceSettlement(ctx, {
    isDonePage: (c) => isMainInterface(c) || c.match("map/quest_enter", 0.04, { x: 850, y: 120, w: 420, h: 180 }) !== null,
    isNonSettlePage: isNonSettleAfterBattle,
    doneLabel: "主界面/关卡界面",
    timeoutMs: 90000
  });
}
function runWeeklyMissions(ctx, opts) {
  const dryRun = opts?.dryRun ?? false;
  const maxSkips = Math.max(0, opts?.maxReplanSkips ?? 20);
  const maxApBudget = Math.max(0, opts?.maxApBudget ?? 0);
  const read = readDailyAndWeeklyMissions(ctx);
  if (!read.ok) {
    return {
      ok: false,
      battlesDone: 0,
      estimatedApSpent: 0,
      dailySnapshot: [],
      weeklySnapshot: [],
      reason: read.reason ?? "read_missions_failed"
    };
  }
  const daily = read.daily.slice();
  const weekly = read.weekly.slice();
  const excluded = new Set;
  let skipCount = 0;
  let battlesDone = 0;
  let estimatedApSpent = 0;
  for (let round = 0;round < 3; round++) {
    if (ctx.cancelled()) {
      return {
        ok: false,
        battlesDone,
        estimatedApSpent,
        dailySnapshot: daily,
        weeklySnapshot: weekly,
        reason: "cancelled"
      };
    }
    const plan = planWeeklyMissions(weekly, { excludedQuestIds: excluded });
    ctx.log("info", `weekly_missions: 规划 ${plan.items.length} 关，预计 ${plan.totalAp} AP，搜索 ${plan.searchNodes} 节点，未纳入 ${plan.unsolvable.length} 条`);
    for (const it of plan.items) {
      ctx.log("info", `  [计划] ${it.quest.pl} ${it.quest.n} x${it.times} (${it.totalAp} AP)`);
    }
    for (const u of plan.unsolvable) {
      ctx.log("info", `  [跳过] ${u.mission.raw.desc} (${u.reason})`);
    }
    if (dryRun || plan.items.length === 0)
      break;
    let batchBattles = 0;
    let needReplan = false;
    let stopReason = "none";
    for (const item of plan.items) {
      for (let r = 0;r < item.times; r++) {
        if (ctx.cancelled()) {
          return {
            ok: false,
            battlesDone,
            estimatedApSpent,
            dailySnapshot: daily,
            weeklySnapshot: weekly,
            reason: "cancelled"
          };
        }
        if (maxApBudget > 0 && estimatedApSpent + item.quest.ap > maxApBudget) {
          ctx.log("info", `weekly_missions: 下一关 ${item.quest.n} (${item.quest.ap} AP) 超出剩余预算 ${maxApBudget - estimatedApSpent} AP，停止`);
          stopReason = "budget";
          break;
        }
        const navRes = navigateToQuest(ctx, {
          questId: item.quest.id,
          chapter: item.quest.ch,
          place: item.quest.pl,
          questName: item.quest.n.split("·").pop()
        });
        if (navRes === "cancelled") {
          return {
            ok: false,
            battlesDone,
            estimatedApSpent,
            dailySnapshot: daily,
            weeklySnapshot: weekly,
            reason: "cancelled"
          };
        }
        if (navRes === "unavailable") {
          excluded.add(item.quest.id);
          skipCount++;
          ctx.log("warn", `weekly_missions: 关卡 ${item.quest.pl} ${item.quest.n} 未开放/不可达，拉黑并重规划 (${skipCount}/${maxSkips})`);
          if (skipCount >= maxSkips) {
            ctx.log("warn", "weekly_missions: 跳过关卡数达上限，结束本轮周常规划");
            stopReason = "skip_limit";
            break;
          }
          needReplan = true;
          break;
        }
        if (navRes !== "arrived") {
          ctx.log("warn", `weekly_missions: 导航 ${item.quest.pl} 失败（可能 AP 不足或界面异常），安全结束`);
          stopReason = "nav_failed";
          break;
        }
        runOneQuestBattle(ctx, item.quest.n, opts ?? {});
        battlesDone++;
        batchBattles++;
        estimatedApSpent += item.quest.ap;
      }
      if (stopReason !== "none" || needReplan)
        break;
    }
    if (stopReason !== "none")
      break;
    if (needReplan && batchBattles === 0)
      continue;
    const recheck = readDailyAndWeeklyMissions(ctx);
    if (!recheck.ok) {
      ctx.log("warn", "weekly_missions: 战后复核任务栏失败，安全结束周常循环");
      break;
    }
    daily.splice(0, daily.length, ...recheck.daily);
    weekly.splice(0, weekly.length, ...recheck.weekly);
  }
  return {
    ok: true,
    battlesDone,
    estimatedApSpent,
    dailySnapshot: daily,
    weeklySnapshot: weekly
  };
}

// games/fgo/flows/daily_routine/flow.ts
var FUYUKI_XA = {
  questId: 93000001,
  chapter: "1-0",
  place: "1-0-0",
  questName: "宅邸残迹",
  expectedMaxAp: 3
};
function parseTabs(raw) {
  const valid = new Set(ALL_MISSION_TABS);
  const out = [];
  for (const part of raw.split(",")) {
    const t = part.trim().toLowerCase();
    if (valid.has(t) && out.indexOf(t) < 0)
      out.push(t);
  }
  return out.length > 0 ? out : [...ALL_MISSION_TABS];
}
function computeRemainingDailyClears(daily) {
  let maxRem = 0;
  for (const m of daily) {
    if (m.completed)
      continue;
    const rem = Math.max(0, m.target - m.current);
    const s = m.desc.replace(/\s+/g, "");
    if (/通关.*关卡|进行.*关卡/.test(s) && rem > maxRem)
      maxRem = rem;
  }
  return Math.min(maxRem, 3);
}
function isNonSettleAfterBattle2(ctx) {
  return isMainInterface(ctx) || isMissionPage(ctx) || ctx.match("support/header_select", 0.05, { x: 900, y: 0, w: 380, h: 95 }) !== null;
}
var flow = {
  run(ctx) {
    const dryRun = asBool(ctx.options.dry_run, false);
    const dailyMaxAp = Math.max(0, asInt(ctx.options.daily_max_ap, 0));
    const enableLogin = asBool(ctx.options.enable_login, true);
    const enableSummon = asBool(ctx.options.enable_summon, true);
    const enableCraftEssence = asBool(ctx.options.enable_craft_essence, false);
    const craftTriggerFreeSlots = Math.max(0, asInt(ctx.options.craft_trigger_free_slots, 15));
    const craftTargetFreeSlots = Math.max(0, asInt(ctx.options.craft_target_free_slots, 40));
    const craftMaxBatches = Math.max(1, asInt(ctx.options.craft_max_batches, 3));
    const craftMaxQp = Math.max(0, asInt(ctx.options.craft_max_qp, 1e5));
    const craftCfg = {
      triggerFreeSlots: craftTriggerFreeSlots,
      targetFreeSlots: craftTargetFreeSlots,
      maxBatches: craftMaxBatches,
      maxQp: craftMaxQp
    };
    const enableGrand = asBool(ctx.options.enable_grand, false);
    const enableWeekly = asBool(ctx.options.enable_weekly, true);
    const enableFuyuki = asBool(ctx.options.enable_fuyuki_fallback, true);
    const enableClaim = asBool(ctx.options.enable_claim, true);
    const enableTree = asBool(ctx.options.enable_tree, true);
    const grandOnZeroPod = asEnum(ctx.options.grand_on_zero_pod, ["skip", "natural_ap", "runs"], "skip");
    const grandOnNormalPod = asEnum(ctx.options.grand_on_normal_pod, ["skip", "clear_on_threshold", "always"], "clear_on_threshold");
    const grandPodThreshold = Math.max(0, asInt(ctx.options.grand_pod_threshold, 7));
    const grandDailyRuns = Math.max(1, asInt(ctx.options.grand_daily_runs, 3));
    const grandClass = asEnum(ctx.options.grand_class, GRAND_CLASSES, "ex2");
    const grandDiff = asEnum(ctx.options.grand_difficulty, GRAND_DIFFICULTIES, "primary");
    const grandVariant = asEnum(ctx.options.grand_variant, GRAND_VARIANTS, "auto");
    const grandTempo = asEnum(ctx.options.grand_tempo, GRAND_TEMPOS, "balanced");
    const grandFormationMode = asStr(ctx.options.grand_formation_mode, "smart");
    const grandFormationId = asNonEmptyStr(ctx.options.grand_formation_id, "1");
    const grandStrategy = asNonEmptyStr(ctx.options.grand_strategy, "smart");
    const grandPlan = asStr(ctx.options.grand_plan, "");
    const fuyukiFormationMode = asStr(ctx.options.fuyuki_formation_mode, "smart");
    const fuyukiFormationId = asNonEmptyStr(ctx.options.fuyuki_formation_id, "1");
    const strategy = asNonEmptyStr(ctx.options.strategy, "auto");
    const maxTurn = asInt(ctx.options.max_turn, 40);
    const maxSkips = Math.max(0, asInt(ctx.options.max_replan_skips, 20));
    const claimTabs = parseTabs(asNonEmptyStr(ctx.options.claim_tabs, ALL_MISSION_TABS.join(",")));
    let estApSpent = 0;
    let totalBattlesDone = 0;
    let dailySnapshot = null;
    let craftGuardDone = false;
    const runCraftGuard = (label) => {
      craftGuardDone = true;
      const rr = runSpaceReliefIfNeeded(ctx, craftCfg);
      if (!rr.attempted) {
        ctx.log("info", `daily_routine [${label}]: 搓丸子未触发 (${rr.reason})`);
        return;
      }
      if (!rr.ok) {
        ctx.log("warn", `daily_routine [${label}]: 搓丸子未完全成功 (${rr.reason})，继续后续步骤 (batches=${rr.batches} qp=${rr.committedQp})`);
        return;
      }
      ctx.log("info", `daily_routine [${label}]: 搓丸子完成 batches=${rr.batches} qp=${rr.committedQp} 空闲=${rr.before?.free ?? "?"}→${rr.after?.free ?? "?"}`);
    };
    const remainingBudget = () => {
      if (dailyMaxAp <= 0)
        return 0;
      return Math.max(0, dailyMaxAp - estApSpent);
    };
    const budgetExhausted = () => dailyMaxAp > 0 && estApSpent >= dailyMaxAp;
    if (enableLogin && !dryRun) {
      ctx.log("info", "daily_routine [1/8]: 登录");
      if (!runLogin(ctx))
        ctx.fail("登录未抵达主界面");
    }
    if (enableSummon && !dryRun) {
      ctx.log("info", "daily_routine [2/8]: 每日免费召唤");
      let s = runAllDailyFreeSummons(ctx);
      if (!s.ok && s.reason === "storage_full" && enableCraftEssence) {
        ctx.log("warn", "daily_routine: 免费召唤遇满包弹窗，先搓丸子清理礼装栏位后重试一次");
        const rr = runSpaceReliefIfNeeded(ctx, craftCfg);
        craftGuardDone = true;
        if (rr.attempted) {
          ctx.log("info", `daily_routine: 满包应急搓丸子 attempted=true ok=${rr.ok} reason=${rr.reason} batches=${rr.batches} qp=${rr.committedQp} 空闲=${rr.before?.free ?? "?"}→${rr.after?.free ?? "?"}`);
        } else {
          ctx.log("info", `daily_routine: 满包应急未触发搓丸子 (${rr.reason})`);
        }
        if (rr.ok) {
          s = runAllDailyFreeSummons(ctx);
        }
      }
      if (!s.ok)
        ctx.fail(`每日免费召唤失败: ${s.reason ?? s.outcome}`);
      ctx.log("info", `daily_routine: 免费召唤 fp10=${s.fpDraws} single=${s.singleDraws} banners=${s.bannersScanned}`);
    }
    if (enableCraftEssence && !dryRun) {
      if (craftGuardDone) {
        ctx.log("info", "daily_routine [3/8]: 搓丸子守卫已在免费召唤满包应急中执行，跳过重复清理");
      } else {
        ctx.log("info", "daily_routine [3/8]: 搓丸子礼装栏位守卫");
        runCraftGuard("3/8");
      }
    }
    if (enableGrand && !(grandOnZeroPod === "skip" && grandOnNormalPod === "skip")) {
      ctx.log("info", `daily_routine [4/8]: 冠位戴冠战探测 (${grandClass} ${grandDiff})`);
      const probe = probeGrandDuel(ctx, grandClass, grandDiff, grandVariant);
      if (!probe.ok) {
        ctx.log("warn", `daily_routine: 冠位探测失败 (${probe.reason ?? "unknown"})，跳过`);
      } else {
        ctx.log("info", `daily_routine: 冠位状态 podCount=${probe.podCount ?? "未知"} podCost=${probe.podCost}`);
        let policy = null;
        let runs = grandDailyRuns;
        if (probe.podCost === "zero") {
          if (grandOnZeroPod === "skip") {
            ctx.log("info", "daily_routine: 检测到免罐期，但 grand_on_zero_pod=skip（节省体力），跳过");
          } else {
            policy = "zero_only";
            runs = grandOnZeroPod === "natural_ap" ? 0 : grandDailyRuns;
          }
        } else {
          if (grandOnNormalPod === "skip") {
            ctx.log("info", "daily_routine: 非免罐期且 grand_on_normal_pod=skip，跳过");
          } else if (grandOnNormalPod === "clear_on_threshold") {
            policy = "min_pods";
            runs = grandDailyRuns;
          } else {
            policy = "any";
            runs = grandDailyRuns;
          }
        }
        if (policy && !dryRun && !budgetExhausted()) {
          const gr = runGrandDuel(ctx, {
            grandClass,
            difficulty: grandDiff,
            variant: grandVariant,
            tempo: grandTempo,
            runs,
            podPolicy: policy,
            minPods: grandPodThreshold,
            reservePods: 0,
            maxApBudget: remainingBudget(),
            formationMode: grandFormationMode,
            formationId: grandFormationId,
            strategy: grandStrategy,
            plan: grandPlan,
            maxTurn,
            apples: 0,
            stopOnDefeat: true,
            preProbed: probe
          });
          totalBattlesDone += gr.battlesDone;
          estApSpent += gr.estimatedApSpent;
          ctx.log("info", `daily_routine: 冠位结束 outcome=${gr.outcome} battles=${gr.battlesDone} estAp=${gr.estimatedApSpent}`);
        } else if (policy && dryRun) {
          ctx.log("info", `daily_routine: dry_run=true，若实跑将执行冠位 policy=${policy} runs=${runs}`);
        }
      }
      returnFromGrandToMain(ctx, 5);
    } else if (enableGrand) {
      ctx.log("info", "daily_routine [4/8]: 免罐与非免罐均设为 skip，免进冠位页直接跳过");
    }
    if (enableWeekly && !budgetExhausted()) {
      ctx.log("info", "daily_routine [5/8]: 每周任务识别与规划");
      const wr = runWeeklyMissions(ctx, {
        dryRun,
        maxReplanSkips: maxSkips,
        maxApBudget: remainingBudget(),
        formationMode: fuyukiFormationMode,
        formationId: fuyukiFormationId,
        strategy,
        maxTurn
      });
      if (!wr.ok) {
        ctx.log("warn", `daily_routine: 每周任务阶段未完成 (${wr.reason ?? "unknown"})，继续后续步骤`);
      } else {
        dailySnapshot = wr.dailySnapshot;
        totalBattlesDone += wr.battlesDone;
        estApSpent += wr.estimatedApSpent;
        ctx.log("info", `daily_routine: 每周任务完成 battles=${wr.battlesDone} estAp=${wr.estimatedApSpent}`);
      }
    }
    if (enableFuyuki && !dryRun && !budgetExhausted()) {
      if (!dailySnapshot) {
        const read = readDailyAndWeeklyMissions(ctx);
        if (read.ok)
          dailySnapshot = read.daily;
      }
      const need = dailySnapshot ? computeRemainingDailyClears(dailySnapshot) : 0;
      if (need > 0) {
        ctx.log("info", `daily_routine [6/8]: 每日通关差 ${need} 次，补刷冬木 X-A (<=3 AP)`);
        for (let i = 0;i < need && !ctx.cancelled(); i++) {
          if (dailyMaxAp > 0 && estApSpent + FUYUKI_XA.expectedMaxAp > dailyMaxAp) {
            ctx.log("info", `daily_routine: 达到每日 AP 预算 (${estApSpent}/${dailyMaxAp})，停止冬木补关`);
            break;
          }
          const navRes = navigateToQuest(ctx, FUYUKI_XA);
          if (navRes !== "arrived") {
            ctx.log("warn", `daily_routine: 冬木 X-A 第 ${i + 1} 次导航=${navRes}，停止补关`);
            break;
          }
          const br = runQuestBattleTS(ctx, {
            questTitle: FUYUKI_XA.questName,
            strategy,
            maxTurn,
            apples: 0,
            formationMode: fuyukiFormationMode,
            formationId: fuyukiFormationId
          });
          if (br.outcome !== "won") {
            ctx.log("warn", `daily_routine: 冬木 X-A 第 ${i + 1} 次战斗=${br.outcome}，停止补关`);
            break;
          }
          advanceSettlement(ctx, {
            isDonePage: (c) => isMainInterface(c) || c.match("map/quest_enter", 0.04, { x: 850, y: 120, w: 420, h: 180 }) !== null,
            isNonSettlePage: isNonSettleAfterBattle2,
            doneLabel: "主界面/关卡界面",
            timeoutMs: 90000
          });
          totalBattlesDone++;
          estApSpent += FUYUKI_XA.expectedMaxAp;
        }
      } else {
        ctx.log("info", "daily_routine [6/8]: 每日通关任务已达成或未读到待补项，无需冬木补关");
      }
    }
    if (enableClaim && !dryRun) {
      ctx.log("info", `daily_routine [7/8]: 任务栏全部领取 (${claimTabs.join(",")})`);
      const cr = claimAllMissions(ctx, claimTabs);
      if (!cr.ok)
        ctx.fail(`任务栏领取中止: ${cr.reason ?? "unknown"}`);
      ctx.log("info", `daily_routine: 已领取页签=${cr.claimedTabs.join(",") || "无"}`);
    }
    if (enableTree && !dryRun) {
      ctx.log("info", "daily_routine [8/8]: 种树存体力");
      const tr = runBronzeTree(ctx, false);
      if (!tr.ok)
        ctx.fail(`种树中止: ${tr.reason ?? tr.outcome}`);
      ctx.log("info", `daily_routine: 种树结果=${tr.outcome}`);
    }
    if (!dryRun)
      returnToMain(ctx, { maxSteps: 4 });
    ctx.log("info", `${dryRun ? "daily_routine: dry_run 完成" : "daily_routine: 每日全流程完成"} (battles=${totalBattlesDone}, estAp=${estApSpent})`);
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
