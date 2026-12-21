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

// games/fgo/flows/login/flow.ts
var exports_flow = {};
__export(exports_flow, {
  default: () => flow_default
});
module.exports = __toCommonJS(exports_flow);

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
function tapMatch(ctx, name, roi, threshold) {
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
      if (tapMatch(ctx, "login/notice_close", NOTICE_CLOSE_ROI, LOGIN_TH.noticeClose)) {
        ctx.sleep(1500);
        continue;
      }
    }
    if (tapMatch(ctx, "login/guide_close", GUIDE_CLOSE_ROI, LOGIN_TH.guideClose)) {
      ctx.sleep(1500);
      continue;
    }
    if (tapMatch(ctx, "login/start", START_ROI, LOGIN_TH.start)) {
      ctx.sleep(2000);
      continue;
    }
    if (tapMatch(ctx, "login/tap_hint", TAP_HINT_ROI, LOGIN_TH.tapHint)) {
      ctx.sleep(1500);
      continue;
    }
    if (tapMatch(ctx, "networkerror", NETWORK_ROI, LOGIN_TH.network)) {
      ctx.sleep(1200);
      continue;
    }
    ctx.sleep(800);
  }
  return false;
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
function asStr(v, def) {
  return typeof v === "string" ? v : def;
}

// games/fgo/flows/login/flow.ts
var flow = {
  run(ctx) {
    const ok = runLogin(ctx, {
      pkg: asStr(ctx.options.pkg, "com.bilibili.fatego"),
      timeoutMs: asInt(ctx.options.timeout_ms, 150000)
    });
    if (!ok) {
      ctx.fail("登录超时或未抵达主界面");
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
