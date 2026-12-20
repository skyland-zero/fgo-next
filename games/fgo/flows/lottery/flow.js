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

// games/fgo/flows/lottery/flow.ts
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

// games/fgo/flows/_shared/lottery.ts
var LOTTERY_ROI = {
  detail: { x: 234, y: 607, w: 365, h: 113 },
  remainLabel: { x: 545, y: 116, w: 300, h: 80 },
  ticket: { x: 983, y: 51, w: 110, h: 27 },
  single: { x: 63, y: 397, w: 211, h: 130 },
  ten: { x: 322, y: 394, w: 224, h: 126 },
  hundred: { x: 299, y: 386, w: 258, h: 134 },
  singleBright: { x: 65, y: 418, w: 190, h: 87 },
  batchBright: { x: 327, y: 419, w: 218, h: 87 },
  resultBack: { x: 12, y: 4, w: 165, h: 80 },
  resultBackBright: { x: 18, y: 8, w: 153, h: 64 },
  boxFull: { x: 730, y: 508, w: 320, h: 92 },
  activityEntry: { x: 1080, y: 0, w: 200, h: 105 },
  activityBright: { x: 1108, y: 5, w: 150, h: 69 },
  choiceTitle: { x: 395, y: 30, w: 490, h: 68 },
  poolCandidate: { x: 358, y: 103, w: 562, h: 468 },
  supplyBanner: { x: 356, y: 101, w: 580, h: 473 },
  prizeZero: { x: 749, y: 136, w: 206, h: 54 },
  resetButton: { x: 977, y: 125, w: 285, h: 195 },
  resetConfirm: { x: 722, y: 491, w: 263, h: 132 },
  resetTip: { x: 236, y: 129, w: 807, h: 363 },
  commonClose: { x: 501, y: 496, w: 275, h: 136 },
  listUpdateTitle: { x: 492, y: 148, w: 303, h: 85 },
  listUpdateClose: { x: 500, y: 488, w: 280, h: 76 },
  hundredTutorial: { x: 351, y: 601, w: 577, h: 57 },
  tutorialX: { x: 1204, y: 0, w: 76, h: 79 }
};
var LOTTERY_TH = {
  template: 0.15,
  brightLevel: 218,
  entryBrightLevel: 220,
  singleMinPixels: 180,
  batchMinPixels: 190,
  backMinPixels: 1500,
  entryMinPixels: 65
};
function parseTicketDigits(text) {
  let digits = "";
  for (let i = 0;i < text.length; i++) {
    const ch = text[i];
    if (ch === "," || ch === "，")
      continue;
    if (ch >= "0" && ch <= "9")
      digits += ch;
  }
  if (digits.length === 0)
    return null;
  const n = Number.parseInt(digits, 10);
  return Number.isFinite(n) && n >= 0 ? n : null;
}
function isPrizeRemainingZeroText(text) {
  let digits = 0;
  for (let i = 0;i < text.length; i++) {
    const ch = text[i];
    if (ch >= "0" && ch <= "9")
      digits++;
  }
  return digits === 1 && text.includes("0");
}
function ocrHasAny(ctx, roi, needles) {
  const t = ctx.ocr(roi);
  if (!t)
    return false;
  for (const n of needles) {
    if (t.includes(n))
      return true;
  }
  return false;
}
function brightCount(ctx, roi, level = LOTTERY_TH.brightLevel) {
  const res = ctx.callNative("fgo.bright-count", JSON.stringify({ roi, min_r: level, min_g: level, min_b: level, reuse_frame: true }));
  return res && res.ok && typeof res.count === "number" ? res.count : 0;
}
function inPool(ctx) {
  const detail = ctx.match("lottery/lottery_details_cn", LOTTERY_TH.template, LOTTERY_ROI.detail) !== null || ocrHasAny(ctx, LOTTERY_ROI.detail, ["抽奖详情", "抽選詳細"]);
  if (!detail)
    return false;
  return ocrHasAny(ctx, LOTTERY_ROI.remainLabel, ["剩余生成数", "剩余奖品", "剩余礼物", "景品残り", "残り"]);
}
function readTicketCount(ctx) {
  return parseTicketDigits(ctx.ocr(LOTTERY_ROI.ticket));
}
function boxFull(ctx) {
  return ocrHasAny(ctx, LOTTERY_ROI.boxFull, ["移动至礼物盒", "移動至禮物盒", "前往礼物盒", "プレゼントボックス"]);
}
function resultBackVisible(ctx) {
  if (ctx.match("lottery/result_return_cn", LOTTERY_TH.template, LOTTERY_ROI.resultBack) === null)
    return false;
  return brightCount(ctx, LOTTERY_ROI.resultBackBright) >= LOTTERY_TH.backMinPixels;
}
function tapResultBack(ctx) {
  const hit = ctx.match("lottery/result_return_cn", LOTTERY_TH.template, LOTTERY_ROI.resultBack);
  if (!hit)
    return false;
  ctx.tapHit(hit);
  return true;
}
function pickDraw(ctx) {
  if (ctx.match("lottery/draw100_ch", LOTTERY_TH.template, LOTTERY_ROI.hundred) !== null && brightCount(ctx, LOTTERY_ROI.batchBright) >= LOTTERY_TH.batchMinPixels) {
    return { name: "lottery/draw100_ch", roi: LOTTERY_ROI.hundred };
  }
  if (ctx.match("lottery/draw_ten_cn", LOTTERY_TH.template, LOTTERY_ROI.ten) !== null && brightCount(ctx, LOTTERY_ROI.batchBright) >= LOTTERY_TH.batchMinPixels) {
    return { name: "lottery/draw_ten_cn", roi: LOTTERY_ROI.ten };
  }
  if (ctx.match("lottery/draw_one_cn", LOTTERY_TH.template, LOTTERY_ROI.single) !== null && brightCount(ctx, LOTTERY_ROI.singleBright) >= LOTTERY_TH.singleMinPixels) {
    return { name: "lottery/draw_one_cn", roi: LOTTERY_ROI.single };
  }
  return null;
}
function recoverResult(ctx, timeoutMs) {
  const start = Date.now();
  for (let i = 0;i < 3 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (inPool(ctx) || boxFull(ctx))
      return true;
    if (resultBackVisible(ctx) && !tapResultBack(ctx))
      return false;
    ctx.sleep(240);
    if (timeoutMs > 0 && Date.now() - start > timeoutMs)
      return false;
  }
  return false;
}
function waitChange(ctx, before, timeoutMs) {
  const start = Date.now();
  while (!ctx.cancelled()) {
    if (timeoutMs > 0 && Date.now() - start > timeoutMs)
      return "timeout";
    ctx.refresh();
    if (boxFull(ctx))
      return "full";
    if (resultBackVisible(ctx))
      return "result";
    if (inPool(ctx)) {
      const n = readTicketCount(ctx);
      if (n !== null && n < before)
        return "decreased";
    }
    ctx.sleep(110);
  }
  return "cancelled";
}
function drawPoolLoop(ctx, maxTaps, timeoutMs) {
  const cap = Math.max(1, maxTaps);
  let taps = 0;
  let unchanged = 0;
  ctx.log("info", `lottery: 开始连抽（点击上限 ${cap}）`);
  while (!ctx.cancelled() && taps < cap && unchanged < 5) {
    ctx.refresh();
    if (boxFull(ctx)) {
      ctx.log("warn", "lottery: 礼物盒已满，停机（请先运行 flow:mail）");
      return { outcome: "full", taps };
    }
    if (resultBackVisible(ctx)) {
      if (!tapResultBack(ctx))
        return { outcome: "failed", taps };
      ctx.sleep(320);
      if (!recoverResult(ctx, timeoutMs)) {
        ctx.log("error", "lottery: 抽取结果页未能返回奖池，停机保留现场");
        return { outcome: "failed", taps };
      }
      continue;
    }
    if (!inPool(ctx)) {
      ctx.sleep(220);
      if (!recoverResult(ctx, timeoutMs)) {
        ctx.log("error", "lottery: 奖池页面暂不可操作，停机保留现场");
        return { outcome: "failed", taps };
      }
      continue;
    }
    const before = readTicketCount(ctx);
    if (before === null) {
      unchanged++;
      ctx.log("warn", `lottery: 抽奖券读数失败（${unchanged}/5）`);
      ctx.sleep(200);
      continue;
    }
    if (before <= 1) {
      ctx.log("info", `lottery: 剩余抽奖券 ${before} 个，结束连抽`);
      return { outcome: "exhausted", taps };
    }
    const draw = pickDraw(ctx);
    if (!draw) {
      unchanged++;
      ctx.log("warn", `lottery: 未识别到可用抽取按钮（${unchanged}/5）`);
      ctx.sleep(200);
      continue;
    }
    const hit = ctx.match(draw.name, LOTTERY_TH.template, draw.roi);
    if (!hit) {
      unchanged++;
      ctx.sleep(200);
      continue;
    }
    ctx.tapHit(hit);
    taps++;
    const ch = waitChange(ctx, before, timeoutMs);
    if (ch === "decreased")
      unchanged = 0;
    else if (ch === "result") {
      if (!recoverResult(ctx, timeoutMs)) {
        ctx.log("error", "lottery: 结果页未能返回奖池，停机");
        return { outcome: "failed", taps };
      }
    } else if (ch === "full") {
      ctx.log("warn", "lottery: 礼物盒已满，停机");
      return { outcome: "full", taps };
    } else if (ch === "timeout") {
      unchanged++;
      ctx.log("warn", `lottery: 抽取后票数未变化（${unchanged}/5）`);
    } else {
      return { outcome: "cancelled", taps };
    }
  }
  return { outcome: ctx.cancelled() ? "cancelled" : "stopped", taps };
}
function clearNotices(ctx) {
  if (ocrHasAny(ctx, LOTTERY_ROI.listUpdateTitle, ["清单列表的更新", "清單列表的更新"]) && ocrHasAny(ctx, LOTTERY_ROI.listUpdateClose, ["点击界面关闭", "點擊界面關閉"])) {
    ctx.tapRoi(LOTTERY_ROI.listUpdateClose);
    ctx.sleep(220);
    return true;
  }
  if (ocrHasAny(ctx, LOTTERY_ROI.hundredTutorial, ["100个生成的功能", "100 個生成的功能"])) {
    const x = ctx.match("lottery/draw100_help_close_cn", LOTTERY_TH.template, LOTTERY_ROI.tutorialX);
    if (!x)
      return false;
    ctx.tapHit(x);
    ctx.sleep(220);
    return true;
  }
  if (resultBackVisible(ctx)) {
    if (!tapResultBack(ctx))
      return false;
    ctx.sleep(320);
    return true;
  }
  return false;
}
function enterPool(ctx, timeoutMs) {
  const start = Date.now();
  while (!ctx.cancelled()) {
    ctx.refresh();
    if (inPool(ctx))
      return true;
    if (boxFull(ctx)) {
      ctx.log("warn", "infinity_pool: 已进入礼物盒满状态，停止");
      return false;
    }
    if (clearNotices(ctx))
      continue;
    if (ocrHasAny(ctx, LOTTERY_ROI.activityEntry, ["活动报酬", "活動報酬", "イベント報酬", "交换道具"]) && brightCount(ctx, LOTTERY_ROI.activityBright, LOTTERY_TH.entryBrightLevel) >= LOTTERY_TH.entryMinPixels) {
      ctx.tapRoi(LOTTERY_ROI.activityEntry);
      ctx.sleep(220);
      continue;
    }
    if (ocrHasAny(ctx, LOTTERY_ROI.choiceTitle, ["活动奖励画面选择", "活動獎勵畫面選擇", "イベント報酬画面選択"])) {
      if (ocrHasAny(ctx, LOTTERY_ROI.poolCandidate, [
        "无限池",
        "無限池",
        "资源生成",
        "資源生成",
        "活动抽奖",
        "活動抽獎",
        "ボックスガチャ",
        "ボックス抽選"
      ])) {
        ctx.tapRoi(LOTTERY_ROI.poolCandidate);
      } else {
        const banner = ctx.match("lottery/final_supply_banner", LOTTERY_TH.template, LOTTERY_ROI.supplyBanner) || ctx.match("lottery/final_supply_banner_top", LOTTERY_TH.template, LOTTERY_ROI.supplyBanner);
        if (!banner) {
          ctx.log("error", "infinity_pool: 活动奖励选择中未定位到无限池入口，停机");
          return false;
        }
        ctx.tapHit(banner);
      }
      ctx.sleep(280);
      continue;
    }
    if (isMainInterface(ctx)) {
      ctx.log("warn", "infinity_pool: 在主界面但未找到活动报酬入口，请手动打开活动页");
      return false;
    }
    if (timeoutMs > 0 && Date.now() - start > timeoutMs) {
      ctx.log("error", "infinity_pool: 进入无限池超时，停机保留现场");
      return false;
    }
    ctx.sleep(180);
  }
  return false;
}
function resetBox(ctx) {
  ctx.refresh();
  if (!isPrizeRemainingZeroText(ctx.ocr(LOTTERY_ROI.prizeZero))) {
    ctx.log("warn", "infinity_pool: 奖池剩余数不是明确的 0，不重置");
    return false;
  }
  if (!ocrHasAny(ctx, LOTTERY_ROI.resetButton, ["重置", "生成清单更新", "更新生成清单", "景品リセット", "プレゼントリセット"])) {
    ctx.log("warn", "infinity_pool: 未识别到重置按钮，停机");
    return false;
  }
  ctx.tapRoi(LOTTERY_ROI.resetButton);
  ctx.sleep(250);
  ctx.refresh();
  if (!ocrHasAny(ctx, LOTTERY_ROI.resetConfirm, ["执行", "執行", "実行", "重置", "リセット", "更新"])) {
    ctx.log("error", "infinity_pool: 重置确认弹窗未出现，停机");
    return false;
  }
  ctx.tapRoi(LOTTERY_ROI.resetConfirm);
  ctx.sleep(360);
  for (let i = 0;i < 4 && !ctx.cancelled(); i++) {
    ctx.refresh();
    if (ocrHasAny(ctx, LOTTERY_ROI.resetTip, ["已重置", "重置完成", "重置成功", "已更新生成", "リセット完了"])) {
      if (ocrHasAny(ctx, LOTTERY_ROI.commonClose, ["关闭", "關閉", "确定", "確定", "OK"])) {
        ctx.tapRoi(LOTTERY_ROI.commonClose);
      }
      break;
    }
    ctx.sleep(160);
  }
  ctx.refresh();
  if (!inPool(ctx)) {
    ctx.log("error", "infinity_pool: 重置后未回到奖池页，停机");
    return false;
  }
  const n = readTicketCount(ctx);
  if (n === null || n <= 0) {
    ctx.log("warn", "infinity_pool: 重置后抽奖券不足或不可读，停止");
    return false;
  }
  ctx.log("info", "infinity_pool: 奖池已重置，继续下一箱");
  return true;
}
function runLottery(ctx, opts) {
  const mode = opts?.mode ?? "single_pool";
  const maxTaps = Math.max(1, opts?.maxTaps ?? 20000);
  const maxRounds = Math.max(0, opts?.maxRounds ?? 0);
  const timeoutMs = Math.max(1000, opts?.timeoutMs ?? 90000);
  if (mode === "single_pool") {
    ctx.refresh();
    if (!inPool(ctx)) {
      ctx.log("error", "lottery: 当前不是无限池奖池页面，请先手动进入奖池后重试");
      return false;
    }
    const got = drawPoolLoop(ctx, maxTaps, timeoutMs);
    const left = readTicketCount(ctx);
    ctx.log("info", `搓丸子结束（点击 ${got.taps} 次${left !== null ? `，剩余抽奖券 ${left}` : ""}，outcome=${got.outcome}）`);
    return got.outcome !== "failed";
  }
  let rounds = 0;
  let totalTaps = 0;
  ctx.log("info", `开始无限池：最多 ${maxRounds} 箱（0=抽空为止）`);
  while (!ctx.cancelled()) {
    if (!enterPool(ctx, timeoutMs))
      return false;
    const got = drawPoolLoop(ctx, maxTaps, timeoutMs);
    totalTaps += got.taps;
    if (got.outcome === "exhausted") {
      if (!isPrizeRemainingZeroText(ctx.ocr(LOTTERY_ROI.prizeZero))) {
        ctx.log("info", "infinity_pool: 抽奖券不足，结束");
        break;
      }
      rounds++;
      if (maxRounds > 0 && rounds >= maxRounds) {
        ctx.log("info", "infinity_pool: 达到箱数上限，结束");
        break;
      }
      if (!resetBox(ctx)) {
        ctx.log("error", "infinity_pool: 奖池已抽空但未能重置，停机保留现场");
        return false;
      }
      continue;
    }
    if (got.outcome === "full") {
      ctx.log("warn", "infinity_pool: 礼物盒已满，停机（可先运行 flow:mail）");
      break;
    }
    if (got.outcome === "failed") {
      ctx.log("error", "infinity_pool: 连抽失败，停机保留现场");
      return false;
    }
    break;
  }
  ctx.log("info", `无限池结束（抽取 ${totalTaps} 次，重置 ${rounds} 箱）`);
  return true;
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
function asEnum(v, allowed, def) {
  if (typeof v === "string" && allowed.indexOf(v) >= 0)
    return v;
  return def;
}

// games/fgo/flows/lottery/flow.ts
var flow = {
  run(ctx) {
    const mode = asEnum(ctx.options.mode, ["single_pool", "infinity_pool"], "single_pool");
    const ok = runLottery(ctx, {
      mode,
      maxTaps: asInt(ctx.options.max_taps, 20000),
      maxRounds: asInt(ctx.options.max_rounds, 0),
      timeoutMs: asInt(ctx.options.timeout_ms, 90000)
    });
    if (!ok) {
      ctx.fail(`奖池任务(${mode})失败或停机保留现场`);
    }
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
