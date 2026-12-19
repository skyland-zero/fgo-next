// TS 关卡策略打包器（开发/编辑期使用，运行时不需要 Bun）。
// 用法：bun games/fgo/tools/build_strategies.ts
// 扫描 games/fgo/strategies/<category>/index.ts，按类别打包为 dist/<category>.js（单文件、无外部依赖），
// 并生成 dist/manifest.json。导出约定：export default StrategyDef[]。
import { readdirSync, statSync, existsSync, writeFileSync, mkdirSync, readFileSync, rmSync } from "node:fs";
import { join, resolve, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { createHash } from "node:crypto";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(here, "../../..");
const strategiesRoot = resolve(repoRoot, "games/fgo/strategies");
const distDir = join(strategiesRoot, "dist");
const FORBIDDEN_CATEGORIES = new Set(["dist"]);

if (!existsSync(strategiesRoot)) {
  console.error("strategies root not found:", strategiesRoot);
  process.exit(1);
}

const categories = readdirSync(strategiesRoot)
  .filter((name) => !FORBIDDEN_CATEGORIES.has(name) && !name.startsWith("."))
  .filter((name) => {
    try {
      return statSync(join(strategiesRoot, name)).isDirectory() && existsSync(join(strategiesRoot, name, "index.ts"));
    } catch {
      return false;
    }
  })
  .sort();

if (categories.length === 0) {
  console.error("no strategy categories found under", strategiesRoot);
  process.exit(1);
}

mkdirSync(distDir, { recursive: true });

const allIds = new Set();
const failed = [];
const manifestCategories = [];
const generatedFiles = new Set();

for (const category of categories) {
  const entry = join(strategiesRoot, category, "index.ts");
  let mod;
  try {
    mod = await import(pathToFileURL(entry).href + "?t=" + Date.now());
  } catch (err) {
    console.error(`[error] ${category}: import index.ts failed:`, err);
    failed.push(category);
    continue;
  }
  const strategies = Array.isArray(mod.default)
    ? mod.default
    : Array.isArray(mod.strategies)
      ? mod.strategies
      : null;
  if (!strategies || strategies.length === 0) {
    console.error(`[error] ${category}: index.ts must default-export a non-empty StrategyDef[]`);
    failed.push(category);
    continue;
  }
  const localIds = new Set();
  let validationFailed = false;
  for (const [i, s] of strategies.entries()) {
    if (!s || typeof s !== "object" || Array.isArray(s)) {
      console.error(`[error] ${category}[${i}]: strategy must be an object`);
      validationFailed = true;
      continue;
    }
    if (typeof s.id !== "string" || s.id.length === 0) {
      console.error(`[error] ${category}[${i}]: missing non-empty id`);
      validationFailed = true;
    } else if (allIds.has(s.id) || localIds.has(s.id)) {
      console.error(`[error] ${category}[${i}]: duplicate strategy id "${s.id}"`);
      validationFailed = true;
    } else {
      allIds.add(s.id);
      localIds.add(s.id);
    }
    if (!Array.isArray(s.keys) || s.keys.length === 0 || s.keys.some((k) => typeof k !== "string" || k.length === 0)) {
      if (typeof s.match !== "function") {
        console.error(`[error] ${category}[${i}]: keys must be a non-empty string array (or provide match(info))`);
        validationFailed = true;
      }
    }
    for (const hook of ["onBattleStart", "onWaveStart", "onTurn"]) {
      if (s[hook] !== undefined && typeof s[hook] !== "function") {
        console.error(`[error] ${category}[${i}]: ${hook} must be a function when present`);
        validationFailed = true;
      }
    }
  }
  if (validationFailed) {
    failed.push(category);
    continue;
  }

  let result;
  try {
    result = await Bun.build({
      entrypoints: [entry],
      format: "cjs",
      target: "browser",
      minify: false,
      sourcemap: "none",
    });
  } catch (err) {
    console.error(`[error] ${category}: Bun.build failed:`, err);
    failed.push(category);
    continue;
  }
  if (!result.success) {
    for (const log of result.logs) console.error(`[error] ${category}:`, log);
    failed.push(category);
    continue;
  }
  const cjs = await result.outputs[0].text();
  if (/\brequire\s*\(/.test(cjs)) {
    console.error(`[error] ${category}: bundle contains require() (external imports are not allowed in strategies)`);
    failed.push(category);
    continue;
  }
  const categoryEsc = JSON.stringify(category);
  const wrapped =
    `// Generated from games/fgo/strategies/${category}/index.ts by games/fgo/tools/build_strategies.ts. DO NOT EDIT.\n` +
    `(function () {\n` +
    `  var module = { exports: {} };\n` +
    `  var exports = module.exports;\n` +
    cjs +
    `\n  var __api = module.exports && (module.exports.default || module.exports);\n` +
    `  var __list = Array.isArray(__api) ? __api : (__api && Array.isArray(__api.strategies) ? __api.strategies : null);\n` +
    `  if (!__list) throw new Error("strategy bundle must export default StrategyDef[]");\n` +
    `  var __bundles = globalThis.__fgoStrategyBundles || (globalThis.__fgoStrategyBundles = []);\n` +
    `  __bundles.push({ category: ${categoryEsc}, strategies: __list });\n` +
    `})();\n`;
  const outName = `${category}.js`;
  const outPath = join(distDir, outName);
  writeFileSync(outPath, wrapped, "utf8");
  generatedFiles.add(outName);
  const bytes = Buffer.from(wrapped, "utf8");
  const sha256 = createHash("sha256").update(bytes).digest("hex");
  manifestCategories.push({ category, file: outName, count: strategies.length, bytes: bytes.length, sha256 });
  console.log(`built ${category}: ${strategies.length} strategies -> ${outName} (${bytes.length} bytes)`);
}

// Remove stale bundle files that are no longer produced.
for (const name of readdirSync(distDir)) {
  if (name.endsWith(".js") && !generatedFiles.has(name)) {
    rmSync(join(distDir, name), { force: true });
  }
}

if (failed.length > 0) {
  console.error("build_strategies failed categories:", failed.join(", "));
  process.exit(1);
}

const manifest = {
  version: 1,
  apiVersion: 1,
  generatedAt: new Date().toISOString(),
  categories: manifestCategories,
};
writeFileSync(join(distDir, "manifest.json"), JSON.stringify(manifest, null, 2) + "\n", "utf8");
const total = manifestCategories.reduce((n, c) => n + c.count, 0);
console.log(`manifest written: ${manifestCategories.length} categories, ${total} strategies`);
