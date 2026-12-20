// 热重载可编辑的流程运行时包装模板（由 dev/build_flows.ts 内联到每个 flow.js）。
// 刻意保留在 TS/JS 打包层而非冻结进 C FLOW_HELPERS_SRC：调整 __wrap/__collectHooks
// 只需重新打包并 reload_flows，无需重编 flow_quickjs.dll 或 exe。

export function wrapFlowBundle(cjs: string): string {
  return (
    `// Generated from flow.ts by dev/build_flows.ts. DO NOT EDIT.\n` +
    `(function () {\n` +
    `  var module = { exports: {} };\n` +
    cjs +
    `\n  var __flow = module.exports && (module.exports.default || module.exports);\n` +
    `  if (!__flow || typeof __flow.run !== "function") throw new Error("flow.ts must export default { run(ctx) }");\n` +
    `  function __wrap(ctx) {\n` +
    `    var wrapped = Object.create(ctx);\n` +
    `    wrapped.fail = function (msg) { throw new Error(String(msg)); };\n` +
    `    wrapped.matchAny = function (names, threshold, roi) {\n` +
    `      for (var i = 0; i < names.length; i++) { var h = ctx.match(names[i], threshold, roi); if (h) return h; }\n` +
    `      return null;\n` +
    `    };\n` +
    `    wrapped.waitFor = function (names, opts) {\n` +
    `      opts = opts || {};\n` +
    `      var timeout = (opts.timeout === undefined || opts.timeout === null) ? 10000 : opts.timeout;\n` +
    `      var interval = opts.interval === undefined ? 200 : opts.interval;\n` +
    `      var deadline = Date.now() + timeout;\n` +
    `      for (;;) {\n` +
    `        ctx.refresh();\n` +
    `        var hit = wrapped.matchAny(names, opts.threshold, opts.roi);\n` +
    `        if (hit) return hit;\n` +
    `        if (ctx.cancelled()) throw new Error("flow cancelled");\n` +
    `        if (Date.now() >= deadline) return null;\n` +
    `        ctx.sleep(interval);\n` +
    `      }\n` +
    `    };\n` +
    `    return wrapped;\n` +
    `  }\n` +
    `  globalThis.run = function (ctx) { return __flow.run(__wrap(ctx)); };\n` +
    `  globalThis.resume = function (ctx, state) {\n` +
    `    if (typeof __flow.resume !== "function") throw new Error("flow has no resume(ctx, state) for checkpoint migration");\n` +
    `    return __flow.resume(__wrap(ctx), state);\n` +
    `  };\n` +
    `  // 原生 Zig 循环反向调用的 hooks：export const hooks 或命名导出函数（如 onTurn）。\n` +
    `  var __hookFns = {};\n` +
    `  function __collectHooks(src, skip) {\n` +
    `    if (!src) return;\n` +
    `    var keys = Object.keys(src);\n` +
    `    for (var i = 0; i < keys.length; i++) {\n` +
    `      var key = keys[i];\n` +
    `      if (skip && skip.indexOf(key) >= 0) continue;\n` +
    `      if (typeof src[key] === "function") __hookFns[key] = src[key];\n` +
    `    }\n` +
    `  }\n` +
    `  __collectHooks(__flow.hooks);\n` +
    `  __collectHooks(__flow, ["run", "resume", "hooks"]);\n` +
    `  if (module.exports && module.exports !== __flow) __collectHooks(module.exports, ["default", "run", "resume", "hooks"]);\n` +
    `  globalThis.__flowHooks = {};\n` +
    `  Object.keys(__hookFns).forEach(function (name) {\n` +
    `    var fn = __hookFns[name];\n` +
    `    globalThis.__flowHooks[name] = function (ctx, state) {\n` +
    `      return fn.call(__flow.hooks || __flow, __wrap(ctx), state);\n` +
    `    };\n` +
    `  });\n` +
    `})();\n`
  );
}
