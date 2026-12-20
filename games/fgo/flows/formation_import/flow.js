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

// games/fgo/flows/formation_import/flow.ts
var exports_flow = {};
__export(exports_flow, {
  default: () => flow_default
});
module.exports = __toCommonJS(exports_flow);
var CONFIRM_BTN_ROI = { x: 160, y: 640, w: 125, h: 75 };
var DECIDE_BTN_ROI = { x: 1070, y: 620, w: 200, h: 95 };
var TEAM_INDEX_ROI = { x: 452, y: 34, w: 828 - 452, h: 62 - 34 };
var TH = 0.06;
var FORMATION_COUNT = 10;
var SLOT_COUNT = 6;
var SERVANT_SLOTS = [
  { x: 41, y: 160, w: 187, h: 276 },
  { x: 241, y: 160, w: 187, h: 276 },
  { x: 440, y: 160, w: 187, h: 276 },
  { x: 654, y: 160, w: 187, h: 276 },
  { x: 854, y: 160, w: 187, h: 276 },
  { x: 1055, y: 160, w: 188, h: 276 }
];
function onConfirmPage(ctx) {
  return ctx.match("bond_fill/config_change", TH, CONFIRM_BTN_ROI) !== null;
}
function onEditPage(ctx) {
  if (onConfirmPage(ctx))
    return false;
  return ctx.match("bond_fill/formation_confirm", TH, DECIDE_BTN_ROI) !== null;
}
function getTeamIndex(ctx) {
  const hit = ctx.match("teamindex", 0.05, TEAM_INDEX_ROI);
  if (!hit)
    return null;
  return Math.trunc((hit.x - 452) / 25);
}
function teamTabRect(index) {
  const cx = 465 + 25 * Math.min(14, Math.max(0, index));
  return { x: cx - 6, y: 50 - 10, w: 12, h: 20 };
}
function switchTabVerified(ctx, slot) {
  const cur = getTeamIndex(ctx);
  if (cur !== null && cur + 1 === slot)
    return true;
  if (cur === null && !onConfirmPage(ctx) && !onEditPage(ctx)) {
    ctx.log("error", `formation_import: 不在编队页，拒绝切换编队栏 ${slot}`);
    return false;
  }
  ctx.tapRoi(teamTabRect(slot - 1));
  for (let i = 0;i < 8 && !ctx.cancelled(); i++) {
    ctx.sleep(220);
    ctx.refresh();
    const now = getTeamIndex(ctx);
    if (now !== null && now + 1 === slot) {
      ctx.sleep(950);
      ctx.refresh();
      const confirmed = getTeamIndex(ctx);
      if (confirmed !== null && confirmed + 1 === slot)
        return true;
    }
  }
  ctx.log("error", `formation_import: 切换游戏编队栏 ${slot} 失败`);
  return false;
}
function detectSupportSlot(ctx) {
  let bestIdx = null;
  let bestScore = 1;
  for (let i = 0;i < SERVANT_SLOTS.length; i++) {
    const hit = ctx.match("bond_fill/support_mark", 0.05, SERVANT_SLOTS[i]);
    if (hit && hit.score < bestScore) {
      bestScore = hit.score;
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
function defaultConfig() {
  const formations = [];
  for (let s = 1;s <= FORMATION_COUNT; s++) {
    const slots = [];
    for (let i = 0;i < SLOT_COUNT; i++) {
      slots.push({ servant_id: "", equip_id: "", support: false });
    }
    formations.push({ slot: s, name: "", slots });
  }
  return { version: 1, formations };
}
function loadExistingNames() {
  return defaultConfig();
}
var flow = {
  run(ctx) {
    ctx.refresh();
    if (!onConfirmPage(ctx) && !onEditPage(ctx)) {
      ctx.fail("读取编队需要停在游戏「队伍确认」或「编队编辑」页面（未识别到当前界面）");
    }
    let cfg = loadExistingNames();
    const preservedSupport = Array.from({ length: FORMATION_COUNT }, () => null);
    try {
      const existing = ctx.readData("formations.json");
      if (existing) {
        const parsed = JSON.parse(existing);
        if (parsed && Array.isArray(parsed.formations)) {
          for (const f of parsed.formations) {
            if (typeof f.slot === "number" && f.slot >= 1 && f.slot <= FORMATION_COUNT) {
              if (typeof f.name === "string") {
                cfg.formations[f.slot - 1].name = f.name;
              }
              if (Array.isArray(f.slots)) {
                const sp = f.slots.find((s) => s && s.support === true);
                if (sp && (sp.servant_id || sp.equip_id)) {
                  preservedSupport[f.slot - 1] = {
                    servant_id: typeof sp.servant_id === "string" ? sp.servant_id : "",
                    equip_id: typeof sp.equip_id === "string" ? sp.equip_id : ""
                  };
                }
              }
            }
          }
        }
      }
    } catch {
      ctx.log("warn", "formation_import: 读取现有 formations.json 名称/助战配置失败，使用默认值");
    }
    let totalServants = 0;
    let totalEquips = 0;
    for (let slot = 1;slot <= FORMATION_COUNT && !ctx.cancelled(); slot++) {
      ctx.refresh();
      if (!switchTabVerified(ctx, slot)) {
        ctx.fail(`切换游戏编队栏 ${slot} 失败，未覆盖本地配置`);
      }
      ctx.refresh();
      const resp = ctx.callNative("fgo.formation-read-slots", JSON.stringify({ reuse_frame: true, include_equips: true }));
      if (!resp || !resp.ok || !Array.isArray(resp.slots) || resp.slots.length !== SLOT_COUNT) {
        ctx.fail(`读取编队栏 ${slot} 槽位失败: ${resp?.error ?? "invalid_response"}`);
      }
      if (slot === 1) {
        ctx.log("info", `formation_import: 候选特征从者 ${resp.serv_groups ?? 0} 组 / 礼装 ${resp.equip_groups ?? 0} 组 (equips_ready=${String(resp.equips_ready)})`);
      }
      const supportIdx = detectSupportSlot(ctx);
      const entry = cfg.formations[slot - 1];
      const seenServants = new Set;
      let tabServants = 0;
      let tabEquips = 0;
      for (let i = 0;i < SLOT_COUNT; i++) {
        const rs = resp.slots[i];
        if (supportIdx === i) {
          const keep = preservedSupport[slot - 1];
          entry.slots[i] = {
            servant_id: keep?.servant_id ?? "",
            equip_id: keep?.equip_id ?? "",
            support: true
          };
          continue;
        }
        let sid = rs.servant_id || "";
        if (sid && seenServants.has(sid)) {
          sid = "";
        } else if (sid) {
          seenServants.add(sid);
          tabServants++;
        } else if (!rs.servant_empty) {
          ctx.log("warn", `formation_import: 栏 ${slot} 槽 ${i + 1} 从者低置信未识别，留空`);
        }
        const eid = rs.equip_id || "";
        if (eid)
          tabEquips++;
        entry.slots[i] = { servant_id: sid, equip_id: eid, support: false };
      }
      if (supportIdx === null) {
        ctx.log("warn", `formation_import: 编队栏 ${slot} 未识别到助战位，保留第 3 格原识别结果`);
      }
      totalServants += tabServants;
      totalEquips += tabEquips;
      ctx.log("info", `读取游戏编队栏 ${slot}：从者 ${tabServants}、礼装 ${tabEquips}`);
    }
    ctx.writeData("formations.json", JSON.stringify(cfg, null, 2));
    ctx.log("info", `游戏编队读取完成：10 栏，共识别从者 ${totalServants}、礼装 ${totalEquips}，已写入 formations.json`);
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
