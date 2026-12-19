// Generated from games/fgo/strategies/rank_up/index.ts by games/fgo/tools/build_strategies.ts. DO NOT EDIT.
(function () {
  var module = { exports: {} };
  var exports = module.exports;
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

// games/fgo/strategies/rank_up/index.ts
var exports_rank_up = {};
__export(exports_rank_up, {
  default: () => rank_up_default
});
module.exports = __toCommonJS(exports_rank_up);

// games/fgo/strategies/rank_up/angra_manyu.ts
var angraManyu = {
  id: "rank_up:强化关卡安哥拉曼纽",
  category: "rank_up",
  keys: [
    "强化关卡安哥拉曼纽",
    "强化任务 安哥拉曼纽",
    "安哥拉曼纽"
  ],
  name: "安哥拉曼纽强化本：双血条Beast连战全开保命与续航",
  target_mode: "focus_boss_first",
  force_safe: true,
  prefer_arts_charge: true,
  no_wave_hold: true,
  allow_support_np: true,
  focus_danger_np: true,
  status: "partial",
  source: "Mooncell",
  notes: "安哥拉曼纽强化本：双血条Beast连战全开保命与续航"
};

// games/fgo/strategies/rank_up/amor_karen.ts
var amorKaren = {
  id: "rank_up:阿摩耳〔卡莲〕",
  category: "rank_up",
  keys: [
    "强化关卡 阿摩耳〔卡莲〕",
    "强化关卡阿摩耳〔卡莲〕",
    "阿摩耳〔卡莲〕",
    "阿摩耳"
  ],
  name: "阿摩耳〔卡莲〕强化本：最终战安哥拉曼纽双血条（70188→175202），影从者充能攻击与破槽四夜终末 EX",
  target_mode: "focus_boss_first",
  force_safe: true,
  prefer_arts_charge: true,
  no_wave_hold: true,
  focus_danger_np: true,
  status: "partial",
  source: "Mooncell",
  notes: "前两波常规敌人；最终战安哥拉曼纽两段血槽 70188→175202，黑暗星第一槽为影从者且以充能攻击代替宝具，摇滚明星第一槽击破触发四夜终末 EX；无战续/无固定助战，沿用智能编队。"
};

// games/fgo/strategies/rank_up/index.ts
var strategies = [angraManyu, amorKaren];
var rank_up_default = strategies;

  var __api = module.exports && (module.exports.default || module.exports);
  var __list = Array.isArray(__api) ? __api : (__api && Array.isArray(__api.strategies) ? __api.strategies : null);
  if (!__list) throw new Error("strategy bundle must export default StrategyDef[]");
  var __bundles = globalThis.__fgoStrategyBundles || (globalThis.__fgoStrategyBundles = []);
  __bundles.push({ category: "rank_up", strategies: __list });
})();
