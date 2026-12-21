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

// games/fgo/flows/servant_skill/flow.ts
var exports_flow = {};
__export(exports_flow, {
  default: () => flow_default,
  ocrSkillLevel: () => ocrSkillLevel,
  parseFirstInt: () => parseFirstInt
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
function asStr(v, def) {
  return typeof v === "string" ? v : def;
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

// games/fgo/flows/servant_skill/flow.ts
var TH2 = 0.14;
var MENU_ROI = { x: 1089, y: 599, w: 191, h: 86 };
var ENHANCE_MARK_ROI = { x: 77, y: 293, w: 240, h: 216 };
var ENHANCE_JUDGE_ROI = { x: 40, y: 85, w: 170, h: 90 };
var SLOT_ROI = { x: 394, y: 194, w: 80, h: 84 };
var RESULT_TOUCH_ROI = { x: 390, y: 640, w: 525, h: 65 };
var UPGRADE_BTN_ROI = { x: 1000, y: 600, w: 260, h: 100 };
var GOTO_ROI = { x: 900, y: 280, w: 340, h: 120 };
var BACKMENU_ROI = { x: 0, y: 0, w: 260, h: 110 };
var SKILL_TITLE_ROI = { x: 900, y: 0, w: 380, h: 120 };
var TAP_HINT_ROI = { x: 340, y: 610, w: 600, h: 110 };
var CLEAR_ALL_ROI = { x: 1040, y: 170, w: 240, h: 80 };
var OVERFLOW_ROI = { x: 480, y: 520, w: 360, h: 140 };
var DETAIL_CLOSE_ROI = { x: 180, y: 520, w: 700, h: 140 };
var BARS_ROI = { x: 650, y: 60, w: 630, h: 640 };
var SYNTH_TITLE_ROI = { x: 1100, y: 0, w: 180, h: 110 };
var MENU_ICON_ROI = { x: 300, y: 500, w: 400, h: 220 };
var NOTICE_CLOSE_ROI = { x: 1180, y: 0, w: 100, h: 110 };
var ZOOM_ROI2 = { x: 2, y: 598, w: 110, h: 122 };
var PANEL_ROI = { x: 0, y: 80, w: 430, h: 630 };
var RESELECT_ROI = { x: 170, y: 8, w: 170, h: 80 };
var FILTER_ROI = { x: 860, y: 90, w: 170, h: 70 };
var RESET_ROI = { x: 80, y: 590, w: 300, h: 90 };
var DECIDE_ROI = { x: 900, y: 590, w: 300, h: 90 };
var ITEM_SHORT_ROI = { x: 330, y: 60, w: 400, h: 100 };
var CONFIRM_ACTION_ROI = { x: 650, y: 520, w: 500, h: 170 };
var CENTER_MESSAGE_ROI = { x: 240, y: 160, w: 800, h: 520 };
var HELP_MARK_ROI = { x: 0, y: 480, w: 560, h: 240 };
var ALL_DONE_ROI = { x: 40, y: 250, w: 340, h: 320 };
var BREAKTHROUGH_DONE_ROI = { x: 850, y: 200, w: 400, h: 175 };
var SKILL_LEVEL_ROIS = [
  { x: 535, y: 291, w: 138, h: 34 },
  { x: 822, y: 293, w: 135, h: 30 },
  { x: 1113, y: 294, w: 142, h: 30 }
];
var SKILL_CLICK_OFFSETS = [
  [-130, -50],
  [-125, -48],
  [-142, -50]
];
var APPEND_LEVEL_ROIS = [
  { x: 453, y: 293, w: 75, h: 21 },
  { x: 646, y: 292, w: 58, h: 22 },
  { x: 826, y: 293, w: 56, h: 21 },
  { x: 999, y: 293, w: 60, h: 20 },
  { x: 1178, y: 294, w: 59, h: 20 }
];
var APPEND_CLICK_OFFSETS = [
  [-17, -45],
  [-29, -42],
  [-29, -44],
  [-26, -39],
  [-20, -40]
];
var EXP_SAMPLE_DELAYS_MS = [0, 420, 570, 430, 580];
function parseFirstInt(text) {
  let value = -1;
  let seen = false;
  for (let i = 0;i < text.length; i++) {
    const c = text.charCodeAt(i);
    if (c >= 48 && c <= 57) {
      if (value < 0)
        value = 0;
      value = value * 10 + (c - 48);
      seen = true;
      if (value > 1e6)
        return null;
    } else if (seen && text[i] !== "," && text[i] !== ".") {
      break;
    }
  }
  return seen ? value : null;
}
function ocrSkillLevel(ctx, roi) {
  const v = parseFirstInt(ctx.ocr(roi));
  if (v === null || v < 1 || v > 120)
    return null;
  return v;
}
function tapHit(ctx, name, roi, threshold = TH2) {
  const h = ctx.match(name, threshold, roi);
  if (!h)
    return false;
  ctx.tapHit(h);
  return true;
}
function tapDerived(ctx, roi, dx, dy) {
  const cx = roi.x + Math.trunc(roi.w / 2) + dx;
  const cy = roi.y + Math.trunc(roi.h / 2) + dy;
  ctx.tapRoi({ x: cx - 8, y: cy - 8, w: 16, h: 16 });
}
function onEnhancePage(ctx) {
  return ctx.match("enhance/interface_mark", TH2, ENHANCE_MARK_ROI) !== null || ctx.match("enhance/interface_judge", 0.08, ENHANCE_JUDGE_ROI) !== null || ctx.match("enhance/page_title_servant", 0.02, SKILL_TITLE_ROI) !== null;
}
function onAscendPage(ctx) {
  return ctx.match("enhance/back_menu_btn", 0.05, BACKMENU_ROI) !== null;
}
function onTapHint(ctx) {
  if (ctx.match("enhance/tap_hint", 0.05, TAP_HINT_ROI) !== null)
    return true;
  return ctx.match("settle/tap_hint_core", 0.1, RESULT_TOUCH_ROI) !== null;
}
function navigateToSkillLike(ctx, kind) {
  const deadline = Date.now() + 25000;
  const titleName = kind === "skill" ? "enhance/skill_interface" : "enhance/append_interface";
  const barName = kind === "skill" ? "enhance/skill_bar" : "enhance/append_bar";
  while (!ctx.cancelled()) {
    ctx.refresh();
    if (Date.now() > deadline) {
      ctx.log("error", "未能进入技能/追加技能界面，停机保留现场");
      return false;
    }
    if (ctx.match(titleName, 0.02, SKILL_TITLE_ROI) !== null)
      return true;
    if (tapHit(ctx, "enhance/overflow_close", OVERFLOW_ROI, 0.05)) {
      ctx.sleep(800);
      continue;
    }
    if (ctx.match("enhance/clear_all", 0.3, CLEAR_ALL_ROI) !== null) {
      tapHit(ctx, "enhance/close_btn", { x: 0, y: 0, w: 220, h: 110 });
      ctx.sleep(1000);
      continue;
    }
    if (onTapHint(ctx)) {
      if (!tapHit(ctx, "enhance/tap_hint", TAP_HINT_ROI)) {
        ctx.tapRoi(RESULT_TOUCH_ROI);
      }
      ctx.sleep(800);
      continue;
    }
    if (onAscendPage(ctx)) {
      if (!tapHit(ctx, "enhance/back_menu_btn", BACKMENU_ROI)) {
        tapHit(ctx, "enhance/goto_enhance_text", GOTO_ROI);
      }
      ctx.sleep(1200);
      continue;
    }
    if (onEnhancePage(ctx) && tapHit(ctx, "enhance/back_menu_btn", BACKMENU_ROI)) {
      ctx.sleep(1200);
      continue;
    }
    if (tapHit(ctx, "enhance/menu_enhance_icon", MENU_ICON_ROI)) {
      ctx.sleep(1200);
      continue;
    }
    if (ctx.match("enhance/synth_title", 0.05, SYNTH_TITLE_ROI) !== null) {
      if (tapHit(ctx, barName, BARS_ROI, 0.05)) {
        ctx.sleep(1500);
        continue;
      }
      if (kind === "append")
        ctx.swipe(950 / 1280, 520 / 720, 950 / 1280, 240 / 720, 800);
      else
        ctx.swipe(950 / 1280, 240 / 720, 950 / 1280, 520 / 720, 800);
      ctx.sleep(600);
      continue;
    }
    if (tapHit(ctx, "enhance/notice_close", NOTICE_CLOSE_ROI, 0.02)) {
      ctx.sleep(1000);
      continue;
    }
    if (tapHit(ctx, "inventory/menu", MENU_ROI)) {
      ctx.sleep(800);
      continue;
    }
    ctx.sleep(500);
  }
  return false;
}
function verifySkillServant(ctx, servantId, reuseFrame = false) {
  const res = ctx.callNative("fgo.servant-verify", JSON.stringify({ servant_id: servantId, mode: "skill", reuse_frame: reuseFrame }));
  return res && typeof res === "object" ? res : { ok: false };
}
function selectServant(ctx, servantId, name, kind, expBonus) {
  if (ctx.match("enhance/clear_all", 0.3, CLEAR_ALL_ROI) !== null) {
    tapHit(ctx, "enhance/close_btn", { x: 0, y: 0, w: 220, h: 110 });
    ctx.sleep(1200);
  }
  ctx.refresh();
  const listOpen = ctx.match("bond_fill/icon_scale_dense", TH2, ZOOM_ROI2) !== null || ctx.match("bond_fill/icon_scale_large", TH2, ZOOM_ROI2) !== null || ctx.match("inventory/icon_scale_small", TH2, ZOOM_ROI2) !== null;
  if (!listOpen) {
    let opened = tapHit(ctx, "enhance/reselect_btn", RESELECT_ROI);
    if (!opened)
      opened = tapHit(ctx, "enhance/servant_select_plus", PANEL_ROI);
    if (!opened && ctx.match("enhance/servant_up_bar", 0.02, BARS_ROI) !== null) {
      tapHit(ctx, "enhance/servant_up_bar", BARS_ROI);
      ctx.sleep(1500);
      ctx.refresh();
      opened = tapHit(ctx, "enhance/servant_select_plus", PANEL_ROI);
    }
    if (!opened) {
      ctx.log("error", "未能打开从者选择列表（停机保留现场）");
      return false;
    }
    ctx.sleep(1500);
  }
  ctx.refresh();
  if (tapHit(ctx, "enhance/filter_btn", FILTER_ROI)) {
    ctx.sleep(1200);
    ctx.refresh();
    if (tapHit(ctx, "enhance/filter_reset", RESET_ROI)) {
      ctx.sleep(600);
      ctx.refresh();
    }
    if (tapHit(ctx, "enhance/filter_decide", DECIDE_ROI)) {
      ctx.sleep(1500);
    }
  }
  if (!ensureFinestList(ctx)) {
    ctx.log("error", "从者选择列表未能切到最密档（4x4），停机保留现场");
    return false;
  }
  for (let i = 0;i < 8 && !ctx.cancelled(); i++) {
    ctx.swipe(600 / 1280, 200 / 720, 600 / 1280, 560 / 720, 800);
    ctx.sleep(350);
  }
  const banned = [];
  const maxRounds = expBonus ? 80 * EXP_SAMPLE_DELAYS_MS.length : 80;
  let expPhase = 0;
  const interfaceName = kind === "skill" ? "enhance/skill_interface" : "enhance/append_interface";
  const onServantList = () => ctx.match("inventory/icon_scale_small", TH2, ZOOM_ROI2) !== null || ctx.match("bond_fill/icon_scale_dense", TH2, ZOOM_ROI2) !== null || ctx.match("bond_fill/icon_scale_large", TH2, ZOOM_ROI2) !== null;
  for (let round = 0;round < maxRounds && !ctx.cancelled(); round++) {
    const loc = ctx.callNative("fgo.servant-locate", JSON.stringify({ servant_id: servantId, banned, layout: "enhance" }));
    if (loc && loc.found && typeof loc.hitId === "number") {
      const hit = { id: loc.hitId };
      ctx.tapHit(hit);
      ctx.sleep(1200);
      const vr = verifySkillServant(ctx, servantId, false);
      if (vr.ok) {
        ctx.log("info", `已选中目标从者 ${name}（score=${loc.score.toFixed(3)}）`);
        return true;
      }
      ctx.refresh();
      if (onServantList()) {
        ctx.sleep(500);
        ctx.refresh();
        if (onServantList()) {
          ctx.log("warn", `目标从者卡片不可选（持有技能/追加技能可能已满或未解锁），停止定位 ${name} (${servantId})`);
          return false;
        }
      }
      if (loc.center && banned.length < 32) {
        banned.push({ x: loc.center.x, y: loc.center.y });
      }
      ctx.refresh();
      if (ctx.match(interfaceName, 0.08, SKILL_TITLE_ROI) !== null) {
        if (tapHit(ctx, "enhance/reselect_btn", RESELECT_ROI) || tapHit(ctx, "enhance/servant_select_plus", PANEL_ROI)) {
          ctx.sleep(1200);
        } else {
          ctx.log("warn", "重新打开列表未命中（可能仍在列表页），继续搜索");
        }
      }
    }
    if (expBonus) {
      expPhase++;
      if (expPhase < EXP_SAMPLE_DELAYS_MS.length) {
        ctx.sleep(EXP_SAMPLE_DELAYS_MS[expPhase]);
        continue;
      }
      expPhase = 0;
    }
    ctx.swipe(600 / 1280, 560 / 720, 600 / 1280, 200 / 720, 800);
    ctx.sleep(400);
  }
  ctx.log("error", "列表翻页 80 轮仍未定位到目标从者，停机保留现场");
  return false;
}
function skipResult(ctx) {
  for (let i = 0;i < 90 && !ctx.cancelled(); i++) {
    ctx.sleep(500);
    if (ctx.cancelled())
      return;
    ctx.refresh();
    if (tapHit(ctx, "enhance/overflow_close", OVERFLOW_ROI, 0.05))
      continue;
    if (tapHit(ctx, "enhance/detail_close", DETAIL_CLOSE_ROI, 0.05))
      continue;
    if (i >= 8 && ctx.match("enhance/slot_mark", TH2, SLOT_ROI) !== null && ctx.match("enhance/page_title_servant", TH2, SKILL_TITLE_ROI) !== null && !onTapHint(ctx))
      return;
    if (i >= 8 && onAscendPage(ctx))
      return;
    if (i >= 8 && ctx.match("enhance/skill_interface", 0.02, SKILL_TITLE_ROI) !== null && !onTapHint(ctx))
      return;
    ctx.tapRoi(RESULT_TOUCH_ROI);
  }
}
function materialStop(ctx, kind) {
  if (ctx.match("enhance/no_material", TH2, UPGRADE_BTN_ROI) !== null)
    return "material_short";
  if (ctx.match("enhance/item_short", TH2, ITEM_SHORT_ROI) !== null)
    return "material_short";
  if (ctx.match("enhance/level_full", TH2, CENTER_MESSAGE_ROI) !== null)
    return "level_full";
  if (kind === "append" && ctx.match("enhance/coin_short", TH2, CENTER_MESSAGE_ROI) !== null)
    return "material_short";
  return null;
}
function upgradeOnce(ctx, kind) {
  if (!tapHit(ctx, "enhance/upgrade_btn", UPGRADE_BTN_ROI) && !tapHit(ctx, "enhance/upgrade_btn2", UPGRADE_BTN_ROI)) {
    if (ctx.match("enhance/no_material", TH2, UPGRADE_BTN_ROI) !== null)
      return "material_short";
    return "failed";
  }
  ctx.sleep(1000);
  let confirmed = false;
  for (let t = 0;t < 6 && !confirmed && !ctx.cancelled(); t++) {
    ctx.refresh();
    confirmed = tapHit(ctx, "enhance/confirm_btn", CONFIRM_ACTION_ROI);
    if (!confirmed)
      ctx.sleep(700);
  }
  if (!confirmed)
    confirmed = tapHit(ctx, "enhance/confirm_btn_wide", CONFIRM_ACTION_ROI, 0.08);
  if (!confirmed)
    return "failed";
  ctx.sleep(1200);
  skipResult(ctx);
  ctx.refresh();
  if (ctx.match("enhance/all_done", 0.08, ALL_DONE_ROI) !== null)
    return "all_done";
  if (ctx.match("enhance/complete_mark", TH2, HELP_MARK_ROI) !== null || ctx.match("enhance/breakthrough_done", TH2, BREAKTHROUGH_DONE_ROI) !== null)
    return "reached";
  const stop = materialStop(ctx, kind);
  if (stop)
    return stop;
  if (ctx.match("summon/network_error", 0.03, CENTER_MESSAGE_ROI) !== null) {
    ctx.log("warn", "疑似断网弹窗（严格阈值命中），停机保留现场");
    return "failed";
  }
  return "none";
}
function runServantSkill(ctx) {
  const raw = ctx.options;
  const o = raw && typeof raw.opts === "object" && raw.opts !== null ? raw.opts : raw;
  const kind = asEnum(o.kind, ["skill", "append"], "skill");
  const servantId = asStr(o.servant_id, "").trim();
  const mode = asEnum(o.mode, ["all", "custom"], "all");
  const custom = mode === "custom";
  const allTarget = clamp(asInt(o.target_level, 10), 1, 10);
  const unlockAllowed = custom || asBool(o.unlock_skills, false);
  const expBonus = asBool(o.exp_bonus, false);
  const checkOnly = asBool(o.check_only, false);
  const cap = Math.max(1, asInt(o.max_upgrades, 120));
  const levelRois = kind === "skill" ? SKILL_LEVEL_ROIS : APPEND_LEVEL_ROIS;
  const offsets = kind === "skill" ? SKILL_CLICK_OFFSETS : APPEND_CLICK_OFFSETS;
  const slotLabel = kind === "skill" ? "技能" : "追加技能";
  const interfaceName = kind === "skill" ? "enhance/skill_interface" : "enhance/append_interface";
  const targets = levelRois.map((_, i) => {
    if (!custom)
      return allTarget;
    const key = kind === "skill" ? `skill${i + 1}_level` : `append${i + 1}_level`;
    return clamp(asInt(o[key], 0), 0, 10);
  });
  if (servantId.length > 0) {
    const info = ctx.callNative("fgo.servant-info", JSON.stringify({ servant_id: servantId }));
    if (!info || !info.id) {
      ctx.fail(`图鉴表中没有从者 id ${servantId}`);
    }
    if (!navigateToSkillLike(ctx, kind)) {
      ctx.fail(`未能进入${slotLabel}强化界面`);
    }
    const already = verifySkillServant(ctx, servantId, false);
    if (already.ok) {
      ctx.log("info", `已在${slotLabel}页选中目标从者 ${info.name}（数值配对核验通过）`);
    } else if (!selectServant(ctx, servantId, info.name, kind, expBonus)) {
      ctx.fail(`未能选中目标从者 ${info.name} (${servantId})`);
    }
  } else {
    ctx.refresh();
    if (ctx.match(interfaceName, TH2, SKILL_TITLE_ROI) === null) {
      ctx.fail(`当前不在${slotLabel}强化界面且未指定 servant_id，停机保留现场`);
    }
  }
  if (checkOnly) {
    for (let i = 0;i < levelRois.length; i++) {
      ctx.refresh();
      const lv = ocrSkillLevel(ctx, levelRois[i]);
      if (lv !== null)
        ctx.log("info", `只读检查：${slotLabel}${i + 1} 当前 Lv.${lv}（目标 ${targets[i]}）`);
      else
        ctx.log("warn", `只读检查：${slotLabel}${i + 1} 等级未读出（目标 ${targets[i]}）`);
    }
    ctx.log("info", "技能只读检查结束（未强化、未消耗材料）");
    return;
  }
  if (!targets.some((t) => t > 0)) {
    ctx.fail("所有槽位目标均为 0（关闭/不解锁），没有可强化的技能");
  }
  let actions = 0;
  let stopAll = false;
  ctx.log("info", `开始${slotLabel}升级：模式=${mode}，最多 ${cap} 次操作`);
  for (let i = 0;i < levelRois.length && !stopAll && actions < cap && !ctx.cancelled(); i++) {
    const roi = levelRois[i];
    const [dx, dy] = offsets[i];
    const target = targets[i];
    if (target === 0) {
      ctx.log("info", `${slotLabel}${i + 1} 目标 0，跳过`);
      continue;
    }
    let startLv = null;
    let lastLv = null;
    let reason = "done";
    let miss = 0;
    while (actions < cap && !ctx.cancelled()) {
      ctx.refresh();
      if (ctx.match("enhance/all_done", 0.08, ALL_DONE_ROI) !== null) {
        reason = "all_done";
        stopAll = true;
        break;
      }
      const lv = ocrSkillLevel(ctx, roi);
      if (lv === null) {
        miss++;
        if (miss >= 10) {
          reason = "unread";
          break;
        }
        ctx.sleep(600);
        continue;
      }
      miss = 0;
      if (startLv === null)
        startLv = lv;
      lastLv = lv;
      if (lv >= target) {
        reason = "target";
        break;
      }
      tapDerived(ctx, roi, dx, dy);
      ctx.sleep(900);
      ctx.refresh();
      if (ctx.match("enhance/no_material", TH2, UPGRADE_BTN_ROI) !== null) {
        ctx.log("info", `${slotLabel}${i + 1} 所需道具不足，停在该槽（Lv.${lv}，目标 ${target}）`);
        reason = "item_short";
        break;
      }
      if (kind === "append" && ctx.match("enhance/unlock_btn", TH2, CENTER_MESSAGE_ROI) !== null) {
        if (!unlockAllowed) {
          ctx.log("info", "追加技能未解锁且未开启解放，跳过该技能");
          reason = "locked_skip";
          break;
        }
        tapHit(ctx, "enhance/unlock_btn", CENTER_MESSAGE_ROI);
        ctx.sleep(500);
        ctx.refresh();
        tapHit(ctx, "enhance/confirm_btn", CONFIRM_ACTION_ROI);
        ctx.sleep(800);
        ctx.refresh();
      }
      const before = lv;
      actions++;
      const res = upgradeOnce(ctx, kind);
      if (res === "none" || res === "reached") {
        let after = ocrSkillLevel(ctx, roi);
        if (after !== null) {
          let stable = after;
          for (let r = 0;r < 5 && stable === before && !ctx.cancelled(); r++) {
            ctx.sleep(600);
            ctx.refresh();
            const v = ocrSkillLevel(ctx, roi);
            if (v !== null)
              stable = v;
          }
          lastLv = stable;
          if (stable - before !== 1) {
            ctx.log("warn", `${slotLabel}${i + 1} 升级后等级 ${before}→${stable} 非恰好 +1，停该槽`);
            reason = "no_plus1";
            break;
          }
        } else {
          ctx.log("warn", `${slotLabel}${i + 1} 升级后等级未读出，继续下一轮复读`);
        }
        continue;
      }
      if (res === "all_done") {
        reason = "all_done";
        stopAll = true;
        break;
      }
      if (res === "material_short" || res === "level_full") {
        reason = "material_stop";
        break;
      }
      ctx.log("info", `${slotLabel}${i + 1} 小结：Lv.${startLv ?? -1}→Lv.${lastLv ?? -1}（目标 ${target}）原因=failed`);
      ctx.fail(`${slotLabel}强化步骤未得到预期证据，停机保留现场`);
    }
    ctx.log("info", `${slotLabel}${i + 1} 小结：Lv.${startLv ?? -1}→Lv.${lastLv ?? -1}（目标 ${target}）原因=${reason}`);
  }
  ctx.log("info", `${slotLabel}升级结束（操作 ${actions} 次）`);
}
var flow_default = {
  run(ctx) {
    runServantSkill(ctx);
  },
  resume(ctx, _state) {
    runServantSkill(ctx);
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
