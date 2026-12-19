// Generated from games/fgo/strategies/liberation/index.ts by games/fgo/tools/build_strategies.ts. DO NOT EDIT.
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

// games/fgo/strategies/liberation/index.ts
var exports_liberation = {};
__export(exports_liberation, {
  default: () => liberation_default
});
module.exports = __toCommonJS(exports_liberation);

// games/fgo/strategies/liberation/rules.ts
var rules = [
  {
    id: "liberation:奥伯龙·伏提庚",
    category: "liberation",
    keys: [
      "奥伯龙·伏提庚"
    ],
    name: "灵基解放关卡：多血条睡眠/强解/耐性切换速攻续航",
    target_mode: "rush_break",
    force_safe: true,
    prefer_arts_charge: true,
    no_wave_hold: true,
    allow_support_np: true,
    focus_danger_np: true,
    status: "partial",
    source: "Mooncell",
    notes: "灵基解放关卡：多血条睡眠/强解/耐性切换速攻续航"
  },
  {
    id: "liberation:阿斯克拉波斯",
    category: "liberation",
    keys: [
      "阿斯克拉波斯"
    ],
    name: "阿斯克拉波斯灵基解放：侍从无限战续+被眩晕越多boss耐性越高，只打boss",
    target_mode: "focus_boss_first",
    force_safe: true,
    prefer_arts_charge: false,
    no_wave_hold: true,
    allow_support_np: false,
    detect_immortal_boss: false,
    focus_danger_np: false,
    avoid_aoe_when_adds: true,
    status: "auto",
    source: "Mooncell",
    notes: "侍从无限战续+被眩晕越多boss耐性越高，只打boss"
  }
];

// games/fgo/strategies/liberation/index.ts
var strategies = [...rules];
var liberation_default = strategies;

  var __api = module.exports && (module.exports.default || module.exports);
  var __list = Array.isArray(__api) ? __api : (__api && Array.isArray(__api.strategies) ? __api.strategies : null);
  if (!__list) throw new Error("strategy bundle must export default StrategyDef[]");
  var __bundles = globalThis.__fgoStrategyBundles || (globalThis.__fgoStrategyBundles = []);
  __bundles.push({ category: "liberation", strategies: __list });
})();
