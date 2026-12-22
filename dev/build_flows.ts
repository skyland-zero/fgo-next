// 开发期 TS -> JS 打包器（仅开发/agent 编辑时使用，运行时不需要 Bun）。
// 用法：bun dev/build_flows.ts [flowsRootDir] [--skip a,b] [--no-typecheck] [--require-typecheck]
// 默认处理 games/fgo/flows/<id>/flow.ts，输出同目录 flow.js（单文件、纯文本、无外部依赖，保持热重载）。
// 流程约定：export default { run(ctx) { ... } }。

import { readdirSync, statSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { join, resolve, dirname, basename, relative } from "node:path";
import { fileURLToPath } from "node:url";
import { wrapFlowBundle } from "./flow_runtime_wrapper";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(here, "..");
const rawArgs = process.argv.slice(2);
const skipSet = new Set<string>();
const positional: string[] = [];
let noTypecheck = false;
let requireTypecheck = false;
for (let i = 0; i < rawArgs.length; i++) {
  if (rawArgs[i] === "--skip" && i + 1 < rawArgs.length) {
    for (const s of rawArgs[++i].split(",")) {
      if (s.trim()) skipSet.add(s.trim());
    }
  } else if (rawArgs[i] === "--no-typecheck") {
    noTypecheck = true;
  } else if (rawArgs[i] === "--require-typecheck") {
    requireTypecheck = true;
  } else {
    positional.push(rawArgs[i]);
  }
}
const flowsRoot = resolve(repoRoot, positional[0] ?? "games/fgo/flows");

if (!existsSync(flowsRoot)) {
  console.error("flows root not found:", flowsRoot);
  process.exit(1);
}

function findLocalTsc(): string | null {
  const names = process.platform === "win32" ? ["tsc.cmd", "tsc.exe", "tsc"] : ["tsc"];
  const dirs = [
    join(flowsRoot, "node_modules", ".bin"),
    join(repoRoot, "node_modules", ".bin"),
    join(repoRoot, "ui", "node_modules", ".bin"),
  ];
  for (const dir of dirs) {
    for (const name of names) {
      const candidate = join(dir, name);
      if (existsSync(candidate)) return candidate;
    }
  }
  const localAppData = process.env.LOCALAPPDATA;
  if (localAppData) {
    const nshRoot = join(localAppData, "nsh");
    if (existsSync(nshRoot)) {
      const tsDirs = readdirSync(nshRoot)
        .filter((d) => /^typescript-.+-win32-x64$/i.test(d))
        .sort()
        .reverse();
      for (const d of tsDirs) {
        const candidate = join(nshRoot, d, "package", "lib", "tsc.exe");
        if (existsSync(candidate)) return candidate;
      }
    }
  }
  return Bun.which("tsc") ?? null;
}

function runTypecheck(): boolean {
  const tsconfigPath = join(flowsRoot, "tsconfig.json");
  if (noTypecheck || !existsSync(tsconfigPath)) return true;
  const tscBin = findLocalTsc();
  if (!tscBin) {
    if (requireTypecheck) {
      console.error("[error] tsc not found locally (--require-typecheck)");
      return false;
    }
    console.log("[info] tsc not found locally; skipping TypeScript typecheck");
    return true;
  }
  const cmd =
    process.platform === "win32" && tscBin.toLowerCase().endsWith(".cmd")
      ? ["cmd.exe", "/c", tscBin, "--noEmit", "-p", tsconfigPath]
      : [tscBin, "--noEmit", "-p", tsconfigPath];
  const proc = Bun.spawnSync(cmd, { stdio: ["inherit", "inherit", "inherit"] });
  if (proc.exitCode !== 0) {
    console.error(`[error] tsc --noEmit failed (exit ${proc.exitCode})`);
    return false;
  }
  return true;
}

if (!runTypecheck()) {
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
    const wrapped = wrapFlowBundle(cjs);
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
