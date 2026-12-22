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

// games/fgo/flows/daily_summon/flow.ts
var exports_flow = {};
__export(exports_flow, {
  default: () => flow_default
});
module.exports = __toCommonJS(exports_flow);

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
function isStoneShortage(ctx) {
  return ctx.match("summon/stone_shortage", SUMMON_TH.storageFull, SUMMON_ROI.storageFull) !== null;
}
function runDailyPaidStory(ctx, opts) {
  if (opts?.paidStory !== true) {
    ctx.log("warn", "daily_summon: 未显式启用 paid_story=true，拒绝消耗有偿圣晶石");
    return {
      ok: true,
      outcome: "skipped",
      fpDraws: 0,
      singleDraws: 0,
      bannersScanned: 0,
      reason: "paid_story_disabled"
    };
  }
  const maxBanners = Math.max(1, opts.maxBanners ?? 14);
  ctx.log("warn", "daily_summon: 执行每日 1 石（将消耗 1 个有偿圣晶石）");
  if (!openSummonPage(ctx)) {
    return { ok: false, outcome: "failed", fpDraws: 0, singleDraws: 0, bannersScanned: 0, reason: "open_summon_page_failed" };
  }
  let bannersScanned = 0;
  let paidHit = null;
  for (let i = 0;i < maxBanners && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (handleNetworkError(ctx))
      continue;
    if (isStorageFull(ctx)) {
      return { ok: false, outcome: "failed", fpDraws: 0, singleDraws: 0, bannersScanned, reason: "storage_full" };
    }
    bannersScanned++;
    paidHit = ctx.match("summon/paid_1", SUMMON_TH.button, SUMMON_ROI.buttons);
    if (paidHit)
      break;
    const arrow = ctx.match("summon/prev_arrow", SUMMON_TH.prevArrow, SUMMON_ROI.prevArrow);
    if (!arrow)
      break;
    ctx.tapHit(arrow);
    ctx.sleep(850);
  }
  if (!paidHit) {
    ctx.log("info", "daily_summon: 未发现每日 1 石按钮，幂等跳过");
    const ret = returnFromSummonToMain(ctx);
    return { ok: ret, outcome: ret ? "already_done" : "failed", fpDraws: 0, singleDraws: 0, bannersScanned };
  }
  ctx.tapHit(paidHit);
  ctx.sleep(1000);
  const res = confirmAndWaitResult(ctx);
  if (isStoneShortage(ctx)) {
    const ret = returnFromSummonToMain(ctx);
    return { ok: ret, outcome: ret ? "skipped" : "failed", fpDraws: 0, singleDraws: 0, bannersScanned, reason: "stone_shortage" };
  }
  if (res === "storage_full" || res === "timeout") {
    return { ok: false, outcome: "failed", fpDraws: 0, singleDraws: 0, bannersScanned, reason: res };
  }
  const ret = res === "main" ? true : returnFromSummonToMain(ctx);
  return { ok: ret, outcome: ret ? "drawn" : "failed", fpDraws: 0, singleDraws: 1, bannersScanned };
}
function runFpPaidLoop(ctx, opts) {
  if (opts?.confirmed !== true) {
    ctx.log("warn", "daily_summon: 未显式确认 confirmed=true，拒绝消耗友情点");
    return { ok: true, outcome: "skipped", fpDraws: 0, singleDraws: 0, bannersScanned: 0, reason: "fp_paid_not_confirmed" };
  }
  const times = Math.max(1, opts.times ?? 10);
  let draws = 0;
  for (let i = 0;i < times && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (handleNetworkError(ctx)) {
      i--;
      continue;
    }
    if (isStorageFull(ctx)) {
      return { ok: false, outcome: "failed", fpDraws: draws, singleDraws: 0, bannersScanned: 1, reason: "storage_full" };
    }
    if (ctx.match("fpsummon", SUMMON_TH.title, SUMMON_ROI.title) === null) {
      ctx.log("error", "daily_summon: 当前不在友情池页面，停机保留现场（fail-closed）");
      return { ok: false, outcome: "failed", fpDraws: draws, singleDraws: 0, bannersScanned: 0, reason: "not_on_fp_banner" };
    }
    const btn = ctx.match("summon/fp1", SUMMON_TH.button, SUMMON_ROI.buttons);
    if (!btn) {
      ctx.log("warn", "daily_summon: 未命中友情池付费按钮 summon/fp1（待维护后实拍校准阈值），停机");
      return { ok: draws > 0, outcome: draws > 0 ? "drawn" : "failed", fpDraws: draws, singleDraws: 0, bannersScanned: 1, reason: "fp1_button_missing" };
    }
    ctx.tapHit(btn);
    ctx.sleep(1000);
    const res = confirmAndWaitResult(ctx);
    if (res === "storage_full" || res === "timeout") {
      return { ok: false, outcome: "failed", fpDraws: draws, singleDraws: 0, bannersScanned: 1, reason: res };
    }
    draws++;
    if (res === "main" || returnToCurrentBanner(ctx) !== "ok") {
      return { ok: false, outcome: "failed", fpDraws: draws, singleDraws: 0, bannersScanned: 1, reason: "return_banner_failed" };
    }
  }
  return { ok: true, outcome: draws > 0 ? "drawn" : "skipped", fpDraws: draws, singleDraws: 0, bannersScanned: 1 };
}
function runTalismanSummon(ctx, opts) {
  if (opts?.confirmed !== true) {
    ctx.log("warn", "daily_summon: 未显式确认 confirmed=true，拒绝消耗呼符");
    return { ok: true, outcome: "skipped", fpDraws: 0, singleDraws: 0, bannersScanned: 0, reason: "talisman_not_confirmed" };
  }
  const times = Math.max(1, opts.times ?? 10);
  let draws = 0;
  for (let i = 0;i < times && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (handleNetworkError(ctx)) {
      i--;
      continue;
    }
    if (isStorageFull(ctx)) {
      return { ok: false, outcome: "failed", fpDraws: 0, singleDraws: draws, bannersScanned: 1, reason: "storage_full" };
    }
    if (isStoneShortage(ctx)) {
      return { ok: true, outcome: draws > 0 ? "drawn" : "skipped", fpDraws: 0, singleDraws: draws, bannersScanned: 1, reason: "ticket_or_stone_shortage" };
    }
    if (!isSummonPage(ctx)) {
      ctx.log("error", "daily_summon: 当前不在召唤卡池页面，停机保留现场（fail-closed）");
      return { ok: false, outcome: "failed", fpDraws: 0, singleDraws: draws, bannersScanned: 0, reason: "not_on_summon_page" };
    }
    const btn = ctx.matchAny(["summon/one_ticket", "summon/ticket1", "summon/ticket2"], SUMMON_TH.button, SUMMON_ROI.buttons);
    if (!btn) {
      ctx.log("warn", "daily_summon: 未命中呼符召唤按钮（待维护后实拍校准阈值），停机");
      return { ok: draws > 0, outcome: draws > 0 ? "drawn" : "failed", fpDraws: 0, singleDraws: draws, bannersScanned: 1, reason: "ticket_button_missing" };
    }
    ctx.tapHit(btn);
    ctx.sleep(1000);
    const res = confirmAndWaitResult(ctx);
    if (isStoneShortage(ctx)) {
      return { ok: true, outcome: draws > 0 ? "drawn" : "skipped", fpDraws: 0, singleDraws: draws, bannersScanned: 1, reason: "ticket_or_stone_shortage" };
    }
    if (res === "storage_full" || res === "timeout") {
      return { ok: false, outcome: "failed", fpDraws: 0, singleDraws: draws, bannersScanned: 1, reason: res };
    }
    draws++;
    if (res === "main" || returnToCurrentBanner(ctx) !== "ok") {
      return { ok: false, outcome: "failed", fpDraws: 0, singleDraws: draws, bannersScanned: 1, reason: "return_banner_failed" };
    }
  }
  return { ok: true, outcome: draws > 0 ? "drawn" : "skipped", fpDraws: 0, singleDraws: draws, bannersScanned: 1 };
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
function asEnum(v, allowed, def) {
  if (typeof v === "string" && allowed.indexOf(v) >= 0)
    return v;
  return def;
}

// games/fgo/flows/daily_summon/flow.ts
var flow = {
  run(ctx) {
    const mode = asEnum(ctx.options.mode, ["free", "paid_story", "fp_paid", "talisman"], "free");
    const res = mode === "paid_story" ? runDailyPaidStory(ctx, {
      paidStory: asBool(ctx.options.paid_story, false),
      maxBanners: asInt(ctx.options.max_banners, 14)
    }) : mode === "fp_paid" ? runFpPaidLoop(ctx, {
      confirmed: asBool(ctx.options.confirm_paid_fp, false),
      times: asInt(ctx.options.times, 10)
    }) : mode === "talisman" ? runTalismanSummon(ctx, {
      confirmed: asBool(ctx.options.confirm_tickets, false),
      times: asInt(ctx.options.times, 10)
    }) : runAllDailyFreeSummons(ctx, {
      drawFreeFp: asBool(ctx.options.draw_free_fp, true),
      drawFreeSingle: asBool(ctx.options.draw_free_single, true),
      maxBanners: asInt(ctx.options.max_banners, 15),
      maxDrawsPerBanner: asInt(ctx.options.max_draws_per_banner, 10),
      maxTotalDraws: asInt(ctx.options.max_total_draws, 30)
    });
    if (!res.ok) {
      ctx.fail(`召唤任务(${mode})失败: ${res.reason ?? res.outcome}`);
    }
    ctx.log("info", `召唤任务(${mode})完成: outcome=${res.outcome} fp=${res.fpDraws} single=${res.singleDraws} banners=${res.bannersScanned}${res.reason ? ` reason=${res.reason}` : ""}`);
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
