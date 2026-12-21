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

// games/fgo/flows/bronze_tree/flow.ts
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

// games/fgo/flows/bronze_tree/flow.ts
var flow = {
  run(ctx) {
    const dryRun = asBool(ctx.options.dry_run, false);
    const res = runBronzeTree(ctx, dryRun);
    if (!res.ok) {
      ctx.fail(`种树失败: ${res.reason ?? res.outcome}`);
    }
    ctx.log("info", `种树完成: ${res.outcome}`);
    returnToMain(ctx, { maxSteps: 3 });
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
