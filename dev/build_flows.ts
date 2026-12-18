// 开发期 TS -> JS 打包器（仅开发/agent 编辑时使用，运行时不需要 Bun）。
// 用法：bun dev/build_flows.ts [flowsRootDir]
// 默认处理 games/fgo/flows/<id>/flow.ts，输出同目录 flow.js（单文件、无外部依赖）。
// 流程约定：export default { run(ctx) { ... } }。

import { readdirSync, statSync, existsSync, writeFileSync } from "node:fs";
import { join, resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(here, "..");
const flowsRoot = resolve(repoRoot, process.argv[2] ?? "games/fgo/flows");

if (!existsSync(flowsRoot)) {
  console.error("flows root not found:", flowsRoot);
  process.exit(1);
}

const wrappers: string[] = [];
let built = 0;
let failed = 0;

for (const name of readdirSync(flowsRoot)) {
  const dir = join(flowsRoot, name);
  let isDir = false;
  try { isDir = statSync(dir).isDirectory(); } catch { continue; }
  if (!isDir) continue;
  const entry = join(dir, "flow.ts");
  if (!existsSync(entry)) continue;
  if (!existsSync(join(dir, "flow.json"))) {
    console.error(`[skip] ${name}: missing flow.json`);
    failed++;
    continue;
  }
  try {
    const result = await Bun.build({
      entrypoints: [entry],
      format: "cjs",
      target: "browser",
      minify: false,
      sourcemap: "none",
    });
    if (!result.success) {
      for (const log of result.logs) console.error(`[error] ${name}:`, log);
      failed++;
      continue;
    }
    const cjs = await result.outputs[0].text();
    if (/\brequire\s*\(/.test(cjs)) {
      console.error(`[error] ${name}: bundle contains require() (external imports are not allowed in flows)`);
      failed++;
      continue;
    }
    const wrapped =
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
      `})();\n`;
    writeFileSync(join(dir, "flow.js"), wrapped, "utf8");
    built++;
    wrappers.push(name);
  } catch (e) {
    console.error(`[error] ${name}:`, e);
    failed++;
  }
}

console.log(`built ${built} flow(s)${wrappers.length ? ": " + wrappers.join(", ") : ""}${failed ? `, failed ${failed}` : ""}`);
process.exit(failed ? 1 : 0);
