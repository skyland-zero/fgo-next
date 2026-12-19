// 开发期 TS -> JS 打包器（仅开发/agent 编辑时使用，运行时不需要 Bun）。
// 用法：bun dev/build_flows.ts [flowsRootDir]
// 默认处理 games/fgo/flows/<id>/flow.ts，输出同目录 flow.js（单文件、无外部依赖）。
// 流程约定：export default { run(ctx) { ... } }。

import { readdirSync, statSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { join, resolve, dirname, basename, relative } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(here, "..");
const rawArgs = process.argv.slice(2);
const skipSet = new Set<string>();
const positional: string[] = [];
for (let i = 0; i < rawArgs.length; i++) {
  if (rawArgs[i] === "--skip" && i + 1 < rawArgs.length) {
    for (const s of rawArgs[++i].split(",")) {
      if (s.trim()) skipSet.add(s.trim());
    }
  } else {
    positional.push(rawArgs[i]);
  }
}
const flowsRoot = resolve(repoRoot, positional[0] ?? "games/fgo/flows");

if (!existsSync(flowsRoot)) {
  console.error("flows root not found:", flowsRoot);
  process.exit(1);
}

interface SharedCap {
  templates?: string[];
  native_tasks?: string[];
  ocr?: boolean;
}

const sharedDir = join(flowsRoot, "_shared");
const sharedCapPath = join(sharedDir, "capabilities.json");
const sharedCaps: Record<string, SharedCap> | null = existsSync(sharedCapPath)
  ? JSON.parse(readFileSync(sharedCapPath, "utf8"))
  : null;

function resolveImportTs(fromFile: string, spec: string): string | null {
  if (!spec.startsWith(".")) return null;
  const base = resolve(dirname(fromFile), spec);
  const candidates = [base, `${base}.ts`, join(base, "index.ts")];
  for (const c of candidates) {
    if (existsSync(c) && statSync(c).isFile()) return c;
  }
  return null;
}

function collectSharedModules(entryFile: string): string[] {
  const visited = new Set<string>();
  const used = new Set<string>();
  const queue = [resolve(entryFile)];
  const importRe =
    /(?:^|\n)[ \t]*(?:import|export)[ \t]+(?:type[ \t]+)?(?:\*(?:[ \t]+as[ \t]+[\w$]+)?|\{[^}]*\}|[\w$]+(?:[ \t]*,[ \t]*\{[^}]*\})?)[ \t]+from[ \t]+["']([^"']+)["']|(?:^|\n)[ \t]*import[ \t]+["']([^"']+)["']/g;
  while (queue.length > 0) {
    const file = queue.pop()!;
    if (visited.has(file)) continue;
    visited.add(file);
    let src = "";
    try { src = readFileSync(file, "utf8"); } catch { continue; }
    // 去掉注释避免把文档示例里的 import 误判为依赖
    const stripped = src.replace(/\/\*[\s\S]*?\*\//g, "").replace(/\/\/.*$/gm, "");
    importRe.lastIndex = 0;
    let m: RegExpExecArray | null;
    while ((m = importRe.exec(stripped)) !== null) {
      const spec = m[1] || m[2];
      if (!spec) continue;
      // 跳过 import type（运行时无依赖）
      if (/^(?:import|export)[ \t]+type\b/.test(m[0].trimStart())) continue;
      const target = resolveImportTs(file, spec);
      if (!target) continue;
      const relToShared = relative(sharedDir, target);
      if (!relToShared.startsWith("..") && relToShared.endsWith(".ts")) {
        used.add(basename(relToShared, ".ts"));
      }
      if (!visited.has(target)) queue.push(target);
    }
  }
  return [...used].sort();
}

function validateSharedCapabilities(flowName: string, entryFile: string, manifestPath: string): string[] {
  if (!sharedCaps) return [];
  const used = collectSharedModules(entryFile);
  if (used.length === 0) return [];
  const manifest = JSON.parse(readFileSync(manifestPath, "utf8")) as {
    capabilities?: { templates?: string[]; native_tasks?: string[]; ocr?: boolean };
  };
  const caps = manifest.capabilities ?? {};
  const allowedTemplates = caps.templates ?? [];
  const allowedNative = caps.native_tasks ?? [];
  const allowedOcr = caps.ocr === true;
  const errors: string[] = [];

  for (const mod of used) {
    const req = sharedCaps[mod];
    if (!req) {
      console.warn(`[warn] ${flowName}: _shared/${mod}.ts 未在 _shared/capabilities.json 登记`);
      continue;
    }
    for (const tmpl of req.templates ?? []) {
      const ok = allowedTemplates.some((p) => p === "" || tmpl.startsWith(p));
      if (!ok) {
        errors.push(`_shared/${mod}.ts 需要模板白名单 "${tmpl}"`);
      }
    }
    for (const task of req.native_tasks ?? []) {
      if (!allowedNative.includes(task)) {
        errors.push(`_shared/${mod}.ts 需要 native_tasks 白名单 "${task}"`);
      }
    }
    if (req.ocr && !allowedOcr) {
      errors.push(`_shared/${mod}.ts 需要 ocr: true`);
    }
  }
  return errors;
}

const wrappers: string[] = [];
let built = 0;
let failed = 0;

for (const name of readdirSync(flowsRoot)) {
  if (skipSet.has(name)) {
    console.log(`[skip] ${name} (--skip)`);
    continue;
  }
  const dir = join(flowsRoot, name);
  let isDir = false;
  try { isDir = statSync(dir).isDirectory(); } catch { continue; }
  if (!isDir) continue;
  const entry = join(dir, "flow.ts");
  if (!existsSync(entry)) continue;
  const manifestPath = join(dir, "flow.json");
  if (!existsSync(manifestPath)) {
    console.error(`[skip] ${name}: missing flow.json`);
    failed++;
    continue;
  }
  const capErrors = validateSharedCapabilities(name, entry, manifestPath);
  if (capErrors.length > 0) {
    for (const e of capErrors) console.error(`[error] ${name}: ${e}`);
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
