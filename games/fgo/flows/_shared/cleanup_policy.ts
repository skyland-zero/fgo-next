// 仓库安全整理规划器（纯逻辑，无模板/OCR/native 依赖）。
// 硬性安全原则（Allowlist-only + Fail-closed）：
//   1. 不在任何白名单（np_upgrade_allow_ids / allow_ids / allow_burn_rarities / allow_burn_star3_ids / allow_bomb_star12_ids）内的一律 KEEP，绝不触碰。
//   2. 硬锁（代码层写死，策略 JSON 也无法解除）：
//      - 4★/5★ 从者与 800100 玛修（绝对禁动：既禁 FEED_NP 也禁 BURN）
//      - 剧情/活动限定 1★/3★ 从者（禁 BURN；仅显式写入 np_upgrade_allow_ids 才可同卡升满宝）
//      - 0★ 安哥拉曼纽（1100100）：仅显式写入 np_upgrade_allow_ids 才升满宝；仅同时写入 allow_ids 且设 allow_burn_star0=true 并在确认 NP=5 后才归还超出 reserve 的副本
//      - 5★ 种火与全部 ATK/HP 芙芙
//      - 4★/5★ 礼装、礼装经验卡（equip_exp_*）、带受保护标签的礼装（活动/羁绊/纪念/配布/经验值/巧克力/回礼）
//      - 任何未识别 ID 或低置信匹配项
//   3. 白名单低星从者默认要求已确认 NP=5 留底（require_locked_np5），FEED_NP 严守 reserve（不吞 Lv.1 工具人或 keep_counts 预留份）；NP=5 确认前多余份仅记入 estimated_burn_after_np5。
//   4. 礼装 3★ 白名单默认要求够留底（copies >= reserve_mlb_copies + 5 或未确认为满破时标 REVIEW_MLB），避免误卖唯一未满破份。

export const CLEANUP_POLICY_FILE = "cleanup_policy.json";
export const CLEANUP_PLAN_FILE = "cleanup_plan.json";
export const COLLECTION_AUDIT_FILE = "collection_audit.json";

export type CleanupAction =
  | "KEEP"
  | "FEED_NP"
  | "BURN"
  | "BOMB"
  | "REVIEW_MLB"
  | "REVIEW_ARCHIVE"
  | "DEFERRED_CAP";

/** 绝对禁动从者（既禁 FEED_NP 也禁 BURN）。 */
export const HARD_LOCKED_NEVER_TOUCH_SERVANT_IDS: readonly string[] = [
  "800100", // 玛修·基列莱特
];

/** 默认禁 BURN 从者（含剧情/活动限定低星；可显式写入 np_upgrade_allow_ids 升满宝，但始终禁变还）。 */
export const HARD_LOCKED_SERVANT_IDS: readonly string[] = [
  "800100", // 玛修·基列莱特
  "702800", // 保罗·班扬 (活动限定 1★)
  "204100", // 织田信胜 (期间限定 1★)
  "304900", // 玛丽·安宁 (期间限定 1★)
  "101200", // 贝德维尔 (剧情限定 3★)
  "502100", // 库·丘林〔Caster〕 (剧情限定 3★)
  "500200", // 吉尔·德·雷〔Caster〕 (剧情限定 3★)
  "402500", // 克里斯托弗·哥伦布 (剧情限定 3★)
  "1100600", // 安东尼奥·萨列里 (剧情限定 3★)
  "504300", // 阿斯克勒庇俄斯 (剧情限定 3★)
  "603300", // 冈田以藏 (期间限定 3★)
  "703500", // 森长可 (期间限定 3★)
];

export const DEFAULT_KEEP_LV1_IDS: readonly string[] = [
  "400600", // 乔尔乔斯 (2★ 1级嘲讽)
  "300900", // 列奥尼达一世 (2★ 1级嘲讽)
  "504400", // 陈宫 (2★ 1级卖拐)
  "501500", // 莫扎特 (1★ 1级出星)
  "204100", // 织田信胜 (1★ 1级献祭)
];

export const DEFAULT_PROTECTED_CE_IDS: readonly string[] = [
  "9400180", // 龙脉 (3★ 4 Cost 50% NP)
];

export const DEFAULT_PROTECTED_CE_NAMES: readonly string[] = [
  "龙脉",
  "卡姆兰之战",
  "宝石剑泽尔里奇",
  "柳洞寺",
];

export const HARD_NEVER_BURN_CE_TAGS: readonly string[] = [
  "活动",
  "羁绊",
  "牵绊",
  "纪念",
  "配布",
  "经验值",
  "巧克力",
  "回礼",
];

export const EMBER_CLASS_NAMES = [
  "saber",
  "archer",
  "lancer",
  "rider",
  "caster",
  "assassin",
  "berserker",
  "all",
] as const;

export interface CleanupPolicy {
  schema_version: 1;
  servants: {
    mode: "allowlist";
    np_upgrade_allow_ids: string[];
    allow_ids: string[];
    protected_ids: string[];
    keep_lv1_ids: string[];
    keep_counts: Record<string, number>;
    require_locked_np5: boolean;
    allow_burn_star0: boolean;
    allow_burn_star12: boolean;
    allow_burn_star3: boolean;
    min_match_score: number;
    max_np_per_run: number;
    max_per_run: number;
  };
  embers: {
    mode: "allowlist";
    allow_burn_rarities: number[];
    allow_burn_star4_classes: string[];
    max_per_run: number;
  };
  equips: {
    mode: "allowlist";
    allow_burn_star3_ids: string[];
    allow_bomb_star12_ids: string[];
    protected_ids: string[];
    protected_names: string[];
    never_burn_tags: string[];
    require_locked_mlb: boolean;
    reserve_mlb_copies: number;
    min_match_score: number;
    max_per_run: number;
  };
}

/** 最保守默认策略：全部白名单为空 -> 不碰任何资产。 */
export function createDefaultPolicy(): CleanupPolicy {
  return {
    schema_version: 1,
    servants: {
      mode: "allowlist",
      np_upgrade_allow_ids: [],
      allow_ids: [],
      protected_ids: [...HARD_LOCKED_SERVANT_IDS],
      keep_lv1_ids: [...DEFAULT_KEEP_LV1_IDS],
      keep_counts: {},
      require_locked_np5: true,
      allow_burn_star0: false,
      allow_burn_star12: false,
      allow_burn_star3: true,
      min_match_score: 0.78,
      max_np_per_run: 20,
      max_per_run: 50,
    },
    embers: {
      mode: "allowlist",
      allow_burn_rarities: [],
      allow_burn_star4_classes: [],
      max_per_run: 100,
    },
    equips: {
      mode: "allowlist",
      allow_burn_star3_ids: [],
      allow_bomb_star12_ids: [],
      protected_ids: [...DEFAULT_PROTECTED_CE_IDS],
      protected_names: [...DEFAULT_PROTECTED_CE_NAMES],
      never_burn_tags: [...HARD_NEVER_BURN_CE_TAGS],
      require_locked_mlb: true,
      reserve_mlb_copies: 1,
      min_match_score: 0.88,
      max_per_run: 50,
    },
  };
}

function asStrArray(v: unknown, fallback: readonly string[]): string[] {
  if (!Array.isArray(v)) return [...fallback];
  const out: string[] = [];
  for (const item of v) {
    if (typeof item === "string") {
      const s = item.trim();
      if (s.length > 0 && !out.includes(s)) out.push(s);
    }
  }
  return out;
}

function asNumArray(v: unknown): number[] {
  if (!Array.isArray(v)) return [];
  const out: number[] = [];
  for (const item of v) {
    if (typeof item === "number" && isFinite(item)) {
      const n = Math.trunc(item);
      if (!out.includes(n)) out.push(n);
    }
  }
  return out;
}

function asBool(v: unknown, fallback: boolean): boolean {
  return typeof v === "boolean" ? v : fallback;
}

function asInt(v: unknown, fallback: number, min: number, max: number): number {
  if (typeof v !== "number" || !isFinite(v)) return fallback;
  const n = Math.trunc(v);
  return Math.max(min, Math.min(max, n));
}

function asFloat(v: unknown, fallback: number, min: number, max: number): number {
  if (typeof v !== "number" || !isFinite(v)) return fallback;
  return Math.max(min, Math.min(max, v));
}

function asKeepCounts(v: unknown): Record<string, number> {
  const out: Record<string, number> = {};
  if (!v || typeof v !== "object" || Array.isArray(v)) return out;
  for (const [k, rawVal] of Object.entries(v as Record<string, unknown>)) {
    const id = k.trim();
    if (id.length === 0) continue;
    if (typeof rawVal === "number" && isFinite(rawVal)) {
      out[id] = Math.max(1, Math.min(50, Math.trunc(rawVal)));
    }
  }
  return out;
}

/**
 * 解析并归一化用户策略 JSON：
 * - 强行保持 mode="allowlist"（拒绝任何黑名单模式降级）；
 * - 强行合并代码硬锁 ID / 礼装保护标签，用户删除也无法绕过；
 * - 强行从 allow_burn_rarities 剔除 5★（种火硬锁）。
 */
export function normalizePolicy(raw: unknown): { policy: CleanupPolicy; warnings: string[] } {
  const base = createDefaultPolicy();
  const warnings: string[] = [];
  if (!raw || typeof raw !== "object") {
    warnings.push("策略文件为空或非对象，使用全空白名单默认策略（不碰任何资产）");
    return { policy: base, warnings };
  }
  const obj = raw as Record<string, unknown>;
  const sObj = obj.servants && typeof obj.servants === "object" ? (obj.servants as Record<string, unknown>) : {};
  const eObj = obj.embers && typeof obj.embers === "object" ? (obj.embers as Record<string, unknown>) : {};
  const cObj = obj.equips && typeof obj.equips === "object" ? (obj.equips as Record<string, unknown>) : {};

  if (sObj.mode !== undefined && sObj.mode !== "allowlist") {
    warnings.push("servants.mode 强制锁定为 allowlist，忽略 " + String(sObj.mode));
  }
  if (eObj.mode !== undefined && eObj.mode !== "allowlist") {
    warnings.push("embers.mode 强制锁定为 allowlist，忽略 " + String(eObj.mode));
  }
  if (cObj.mode !== undefined && cObj.mode !== "allowlist") {
    warnings.push("equips.mode 强制锁定为 allowlist，忽略 " + String(cObj.mode));
  }

  const protectedServants = new Set<string>([...HARD_LOCKED_SERVANT_IDS, ...asStrArray(sObj.protected_ids, [])]);
  const keepLv1 = asStrArray(sObj.keep_lv1_ids, DEFAULT_KEEP_LV1_IDS);
  const keepCounts = asKeepCounts(sObj.keep_counts);
  const npUpgradeAllow = asStrArray(sObj.np_upgrade_allow_ids, []);
  const allowIds = asStrArray(sObj.allow_ids, []);
  for (const lockedId of HARD_LOCKED_NEVER_TOUCH_SERVANT_IDS) {
    if (npUpgradeAllow.includes(lockedId) || allowIds.includes(lockedId)) {
      warnings.push("servants 白名单含绝对禁动ID " + lockedId + "，已由代码硬锁拦截");
    }
  }

  const rawRarities = asNumArray(eObj.allow_burn_rarities);
  const filteredRarities: number[] = [];
  for (const r of rawRarities) {
    if (r >= 1 && r <= 4) filteredRarities.push(r);
    else if (r === 5) warnings.push("embers.allow_burn_rarities 含 5★，已被代码硬锁强制剔除");
  }
  const star4Classes = asStrArray(eObj.allow_burn_star4_classes, []).map((s) => s.toLowerCase());

  const protectedCeIds = new Set<string>([...DEFAULT_PROTECTED_CE_IDS, ...asStrArray(cObj.protected_ids, [])]);
  const protectedCeNames = new Set<string>([...DEFAULT_PROTECTED_CE_NAMES, ...asStrArray(cObj.protected_names, [])]);
  const neverBurnTags = new Set<string>([...HARD_NEVER_BURN_CE_TAGS, ...asStrArray(cObj.never_burn_tags, [])]);

  const policy: CleanupPolicy = {
    schema_version: 1,
    servants: {
      mode: "allowlist",
      np_upgrade_allow_ids: npUpgradeAllow,
      allow_ids: allowIds,
      protected_ids: Array.from(protectedServants),
      keep_lv1_ids: keepLv1,
      keep_counts: keepCounts,
      require_locked_np5: asBool(sObj.require_locked_np5, true),
      allow_burn_star0: asBool(sObj.allow_burn_star0, false),
      allow_burn_star12: asBool(sObj.allow_burn_star12, false),
      allow_burn_star3: asBool(sObj.allow_burn_star3, true),
      min_match_score: asFloat(sObj.min_match_score, 0.78, 0.5, 0.99),
      max_np_per_run: asInt(sObj.max_np_per_run, 20, 0, 200),
      max_per_run: asInt(sObj.max_per_run, 50, 0, 500),
    },
    embers: {
      mode: "allowlist",
      allow_burn_rarities: filteredRarities,
      allow_burn_star4_classes: star4Classes,
      max_per_run: asInt(eObj.max_per_run, 100, 0, 500),
    },
    equips: {
      mode: "allowlist",
      allow_burn_star3_ids: asStrArray(cObj.allow_burn_star3_ids, []),
      allow_bomb_star12_ids: asStrArray(cObj.allow_bomb_star12_ids, []),
      protected_ids: Array.from(protectedCeIds),
      protected_names: Array.from(protectedCeNames),
      never_burn_tags: Array.from(neverBurnTags),
      require_locked_mlb: asBool(cObj.require_locked_mlb, true),
      reserve_mlb_copies: asInt(cObj.reserve_mlb_copies, 1, 1, 5),
      min_match_score: asFloat(cObj.min_match_score, 0.88, 0.5, 0.99),
      max_per_run: asInt(cObj.max_per_run, 50, 0, 500),
    },
  };
  return { policy, warnings };
}

export interface AuditServant {
  id: string;
  name?: string;
  class?: string;
  rarity: number;
  copies: number;
  level?: number;
  np_level?: number | null;
  detail_read?: boolean;
  match_score?: number;
}

export interface AuditEquip {
  id: string;
  name?: string;
  rarity: number;
  copies: number;
  filter_tag?: string;
  match_score?: number;
}

export interface StockReadLike {
  ok?: boolean;
  total?: number;
  rows?: number[][];
}

export interface CollectionAuditLike {
  generated_at_epoch?: number;
  scan_complete?: Record<string, boolean>;
  checksums?: Record<string, unknown>;
  held_stock?: {
    exp?: StockReadLike | null;
    atk_fou?: StockReadLike | null;
    hp_fou?: StockReadLike | null;
  } | null;
  held_servants?: AuditServant[];
  held_equips?: AuditEquip[];
  archive_embers_total?: number;
  archive_fou_total?: number;
  totals?: Record<string, number | null>;
}

export interface ServantPlanItem {
  id: string;
  name: string;
  class: string;
  rarity: number;
  copies: number;
  np_level: number | null;
  reserve: number;
  action: CleanupAction;
  count: number;
  estimated_burn_after_np5: number;
  estimated_mana_prisms: number;
  reason: string;
  require_runtime_checks: string[];
}

export interface EmberPlanItem {
  location: "held" | "archive";
  class_name: string;
  rarity: number;
  count_available: number;
  action: CleanupAction;
  count: number;
  estimated_mana_prisms: number;
  reason: string;
}

export interface EquipPlanItem {
  id: string;
  name: string;
  rarity: number;
  copies: number;
  reserve: number;
  action: CleanupAction;
  count: number;
  estimated_mana_prisms: number;
  reason: string;
  require_runtime_checks: string[];
}

export interface CleanupPlan {
  schema_version: 1;
  kind: "cleanup_plan";
  mode: "dry_run";
  executable: boolean;
  generated_at_epoch: number;
  audit_generated_at_epoch: number | null;
  warnings: string[];
  summary: {
    servants_burn: number;
    servants_feed_np: number;
    servants_burn_after_np5_est: number;
    servants_deferred_cap: number;
    servants_keep_entries: number;
    embers_burn: number;
    embers_deferred_cap: number;
    equips_burn: number;
    equips_bomb: number;
    equips_review_mlb: number;
    equips_deferred_cap: number;
    estimated_slots_freed_held_servant_tab: number;
    estimated_slots_freed_held_equip_tab: number;
    estimated_mana_prisms: number;
  };
  servants: ServantPlanItem[];
  embers: EmberPlanItem[];
  equips: EquipPlanItem[];
  notes: string[];
}

export interface PlanOptions {
  maxPerRunOverride?: number;
  maxNpPerRunOverride?: number;
  nowEpoch?: number;
}

function hasProtectedTag(tag: string | undefined, forbidden: readonly string[]): string | null {
  if (!tag) return null;
  for (const kw of forbidden) {
    if (kw.length > 0 && tag.indexOf(kw) >= 0) return kw;
  }
  return null;
}

/**
 * 纯逻辑生成安全整理计划（绝不触碰白名单之外或硬锁内的任何对象）。
 */
export function planCleanup(audit: CollectionAuditLike, policy: CleanupPolicy, opts?: PlanOptions): CleanupPlan {
  const warnings: string[] = [];
  const notes: string[] = [
    "默认全空白名单：不在任何名单内的从者/种火/礼装一律 KEEP，绝不触碰。",
    "硬锁规则在代码层写死（4★/5★从者、800100玛修、5★种火、全部芙芙、4★/5★礼装、礼装经验卡、未识别ID）；0★安哥拉曼纽仅在显式授权后升满宝并在NP=5后按allow_burn_star0处理。",
    "实机执行变还/宝具强化时，必须在目标卡片上二次复核：高置信ID命中、未锁定、未编队/未装备、Lv.1 且保留份不动。",
  ];

  const servantCap = opts?.maxPerRunOverride !== undefined ? Math.max(0, Math.trunc(opts.maxPerRunOverride)) : policy.servants.max_per_run;
  const npCap = opts?.maxNpPerRunOverride !== undefined ? Math.max(0, Math.trunc(opts.maxNpPerRunOverride)) : policy.servants.max_np_per_run;
  const emberCap = opts?.maxPerRunOverride !== undefined ? Math.max(0, Math.trunc(opts.maxPerRunOverride)) : policy.embers.max_per_run;
  const equipCap = opts?.maxPerRunOverride !== undefined ? Math.max(0, Math.trunc(opts.maxPerRunOverride)) : policy.equips.max_per_run;

  const heldOk = audit.scan_complete?.held_servants === true && audit.checksums?.held_servants_copies_ok !== false;
  const stockOk = audit.held_stock?.exp?.ok === true;
  if (!heldOk) {
    warnings.push("审计中所持从者段未完成或未通过校验和，禁止实机执行变还（仅允许 dry_run 审阅）");
  }
  if (!stockOk) {
    warnings.push("审计中所持栏位种火矩阵未完成或不可用，所持种火计划仅覆盖已确认项");
  }

  // ---------- 1. 从者 ----------
  const npUpgradeAllow = new Set<string>(policy.servants.np_upgrade_allow_ids);
  const servantAllow = new Set<string>(policy.servants.allow_ids);
  const neverTouchServants = new Set<string>(HARD_LOCKED_NEVER_TOUCH_SERVANT_IDS);
  const servantProtected = new Set<string>([...HARD_LOCKED_SERVANT_IDS, ...policy.servants.protected_ids]);
  const keepLv1Set = new Set<string>(policy.servants.keep_lv1_ids);
  const servantRuntimeChecks = ["match_id_high_conf", "unlocked", "not_in_party", "level_eq_1", "locked_np5_exists"];
  const npRuntimeChecks = ["match_id_high_conf", "unlocked", "not_in_party", "level_eq_1", "np_target_le_5"];

  const servantItems: ServantPlanItem[] = [];
  let servBurn = 0;
  let servFeedNp = 0;
  let servBurnAfterNp5Est = 0;
  let servDeferred = 0;
  let servKeepEntries = 0;
  let totalPrisms = 0;

  for (const s of audit.held_servants ?? []) {
    const id = typeof s.id === "string" ? s.id : "";
    const name = typeof s.name === "string" ? s.name : "";
    const cls = typeof s.class === "string" ? s.class : "";
    const rarity = typeof s.rarity === "number" && isFinite(s.rarity) ? Math.trunc(s.rarity) : -1;
    const copies = Math.max(0, Math.trunc(s.copies ?? 0));
    const score = typeof s.match_score === "number" ? s.match_score : 0;
    const hasCustomKeep = Object.prototype.hasOwnProperty.call(policy.servants.keep_counts, id);
    const reserve = hasCustomKeep ? Math.max(1, Math.trunc(policy.servants.keep_counts[id])) : 1 + (keepLv1Set.has(id) ? 1 : 0);
    const npKnown = s.detail_read === true && typeof s.np_level === "number" && isFinite(s.np_level) && s.np_level >= 1 && s.np_level <= 5;
    const npVal = npKnown ? Math.trunc(s.np_level as number) : null;

    const pushKeep = (reason: string): void => {
      servKeepEntries++;
      servantItems.push({
        id, name, class: cls, rarity, copies, np_level: npVal, reserve,
        action: "KEEP", count: 0, estimated_burn_after_np5: 0, estimated_mana_prisms: 0, reason, require_runtime_checks: [],
      });
    };

    if (!id) { pushKeep("missing_id"); continue; }
    if (rarity < 0 || rarity >= 4 || (rarity === 0 && id !== "1100100")) { pushKeep("hard_locked_rarity"); continue; }
    if (neverTouchServants.has(id)) { pushKeep("hard_locked_servant"); continue; }

    const canFeedNp = npUpgradeAllow.has(id);
    const canBurnId = servantAllow.has(id);
    if (!canFeedNp && !canBurnId) { pushKeep("not_in_allowlist"); continue; }
    if (score < policy.servants.min_match_score) { pushKeep("low_confidence(" + score.toFixed(3) + ")"); continue; }
    if (copies <= 0) { pushKeep("zero_copies_in_scan"); continue; }

    const isProtectedNoBurn = servantProtected.has(id);
    const burnRarityEnabled =
      rarity === 0 ? policy.servants.allow_burn_star0 :
      (rarity === 1 || rarity === 2) ? policy.servants.allow_burn_star12 :
      policy.servants.allow_burn_star3;
    const burnDisabledReason =
      rarity === 0 ? "star0_burn_disabled" :
      (rarity === 1 || rarity === 2) ? "star12_burn_disabled" :
      "star3_burn_disabled";
    const eligibleToBurn = canBurnId && !isProtectedNoBurn && burnRarityEnabled;

    if (canFeedNp) {
      if (npVal === null) {
        pushKeep("np_unknown_need_detail");
        continue;
      }
      if (npVal < 5) {
        if (copies <= reserve) {
          pushKeep("reserve_copy(keep=" + reserve + ")");
          continue;
        }
        const feedable = copies - reserve;
        const wanted = Math.min(feedable, 5 - npVal);
        const npRemaining = Math.max(0, npCap - servFeedNp);
        const takeNp = Math.min(wanted, npRemaining);
        const deferredNp = wanted - takeNp;
        const estBurnAfterNp5 = eligibleToBurn ? Math.max(0, copies - reserve - wanted) : 0;
        servBurnAfterNp5Est += estBurnAfterNp5;
        if (takeNp > 0) {
          servFeedNp += takeNp;
          servantItems.push({
            id, name, class: cls, rarity, copies, np_level: npVal, reserve,
            action: "FEED_NP", count: takeNp, estimated_burn_after_np5: estBurnAfterNp5, estimated_mana_prisms: 0,
            reason: "未满5宝(当前NP" + npVal + ")，先升满宝（预留" + reserve + "份不动）",
            require_runtime_checks: npRuntimeChecks,
          });
        }
        if (deferredNp > 0) {
          servDeferred += deferredNp;
          servantItems.push({
            id, name, class: cls, rarity, copies, np_level: npVal, reserve,
            action: "DEFERRED_CAP", count: deferredNp, estimated_burn_after_np5: takeNp === 0 ? estBurnAfterNp5 : 0, estimated_mana_prisms: 0,
            reason: "超出单批宝具强化上限 max_np_per_run=" + npCap + "，留待下次",
            require_runtime_checks: npRuntimeChecks,
          });
        }
        continue;
      }
      // 已满 5 宝：仅当同时在 allow_ids 且满足变还条件才继续走 BURN
      if (!canBurnId) { pushKeep("already_np5_not_in_burn_allowlist"); continue; }
      if (isProtectedNoBurn) { pushKeep("protected_id_no_burn"); continue; }
      if (!burnRarityEnabled) { pushKeep(burnDisabledReason); continue; }
    } else {
      // 仅在 allow_ids（未授权自动升宝）
      if (isProtectedNoBurn) { pushKeep("protected_id_no_burn"); continue; }
      if (!burnRarityEnabled) { pushKeep(burnDisabledReason); continue; }
      if (rarity === 0 || policy.servants.require_locked_np5) {
        if (npVal === null) { pushKeep("np_unknown_need_detail"); continue; }
        if (npVal < 5) {
          pushKeep(rarity === 0 ? "star0_require_np5" : "np_lt5_not_in_np_upgrade_allowlist");
          continue;
        }
      }
    }

    if (copies <= reserve) {
      pushKeep("reserve_copy(keep=" + reserve + ")");
      continue;
    }
    const excess = copies - reserve;
    const remaining = Math.max(0, servantCap - servBurn);
    const take = Math.min(excess, remaining);
    const deferred = excess - take;
    const prismEach = rarity === 3 ? 3 : 0;
    const burnReason =
      rarity === 0 ? "白名单 0★ 满宝多余副本（保留" + reserve + "份）" :
      hasCustomKeep ? "白名单多余副本（保留" + reserve + "份）" :
      keepLv1Set.has(id) ? "白名单多余副本（保留1个NP5+1个Lv1）" :
      "白名单多余副本（保留1个NP5图鉴）";
    if (take > 0) {
      servBurn += take;
      totalPrisms += take * prismEach;
      servantItems.push({
        id, name, class: cls, rarity, copies, np_level: npVal, reserve,
        action: "BURN", count: take, estimated_burn_after_np5: 0, estimated_mana_prisms: take * prismEach,
        reason: burnReason,
        require_runtime_checks: servantRuntimeChecks,
      });
    }
    if (deferred > 0) {
      servDeferred += deferred;
      servantItems.push({
        id, name, class: cls, rarity, copies, np_level: npVal, reserve,
        action: "DEFERRED_CAP", count: deferred, estimated_burn_after_np5: 0, estimated_mana_prisms: 0,
        reason: "超出单批上限 max_per_run=" + servantCap + "，留待下次",
        require_runtime_checks: servantRuntimeChecks,
      });
    }
  }

  // ---------- 2. 狗粮/种火 & 芙芙 ----------
  const emberAllowRarities = new Set<number>(policy.embers.allow_burn_rarities.filter((r) => r >= 1 && r <= 4));
  const star4ClassAllow = new Set<string>(policy.embers.allow_burn_star4_classes);
  const emberItems: EmberPlanItem[] = [];
  let embBurn = 0;
  let embDeferred = 0;

  const expRows = audit.held_stock?.exp?.rows;
  if (Array.isArray(expRows) && expRows.length === 8) {
    // 矩阵列序：col 0=5★, 1=4★, 2=3★, 3=2★, 4=1★
    for (let r = 0; r < 8; r++) {
      const row = expRows[r];
      if (!Array.isArray(row) || row.length !== 5) continue;
      const clsName = EMBER_CLASS_NAMES[r];
      for (let c = 0; c < 5; c++) {
        const count = Math.max(0, Math.trunc(row[c] ?? 0));
        if (count === 0) continue;
        const rarity = 5 - c;
        if (rarity === 5) {
          emberItems.push({
            location: "held", class_name: clsName, rarity, count_available: count,
            action: "KEEP", count: 0, estimated_mana_prisms: 0, reason: "hard_locked_star5_ember",
          });
          continue;
        }
        if (!emberAllowRarities.has(rarity)) {
          emberItems.push({
            location: "held", class_name: clsName, rarity, count_available: count,
            action: "KEEP", count: 0, estimated_mana_prisms: 0, reason: "not_in_allowlist",
          });
          continue;
        }
        if (rarity === 4 && !star4ClassAllow.has(clsName)) {
          emberItems.push({
            location: "held", class_name: clsName, rarity, count_available: count,
            action: "KEEP", count: 0, estimated_mana_prisms: 0, reason: "star4_class_not_in_allowlist",
          });
          continue;
        }
        const remaining = Math.max(0, emberCap - embBurn);
        const take = Math.min(count, remaining);
        const deferred = count - take;
        const prismEach = rarity >= 3 ? 1 : 0;
        if (take > 0) {
          embBurn += take;
          totalPrisms += take * prismEach;
          emberItems.push({
            location: "held", class_name: clsName, rarity, count_available: count,
            action: "BURN", count: take, estimated_mana_prisms: take * prismEach,
            reason: "白名单允许星级" + (rarity === 4 ? "与职阶" : "") + "种火",
          });
        }
        if (deferred > 0) {
          embDeferred += deferred;
          emberItems.push({
            location: "held", class_name: clsName, rarity, count_available: count,
            action: "DEFERRED_CAP", count: deferred, estimated_mana_prisms: 0,
            reason: "超出单批上限 max_per_run=" + emberCap + "，留待下次",
          });
        }
      }
    }
  }
  if ((audit.archive_embers_total ?? 0) > 0) {
    emberItems.push({
      location: "archive", class_name: "all", rarity: 0, count_available: Math.trunc(audit.archive_embers_total ?? 0),
      action: "REVIEW_ARCHIVE", count: 0, estimated_mana_prisms: 0,
      reason: "保管室种火未按星级拆分，禁卖；需实机按星级筛选核实后再处理",
    });
  }
  const atkFouTotal = audit.held_stock?.atk_fou?.total ?? 0;
  const hpFouTotal = audit.held_stock?.hp_fou?.total ?? 0;
  if (atkFouTotal + hpFouTotal > 0) {
    notes.push("所持芙芙（ATK=" + atkFouTotal + " / HP=" + hpFouTotal + "）全部硬锁禁卖；建议优先喂给未满1000/1000主力腾出所持格");
  }

  // ---------- 3. 概念礼装 ----------
  const ceBurnAllow = new Set<string>(policy.equips.allow_burn_star3_ids);
  const ceBombAllow = new Set<string>(policy.equips.allow_bomb_star12_ids);
  const ceProtectedIds = new Set<string>([...DEFAULT_PROTECTED_CE_IDS, ...policy.equips.protected_ids]);
  const ceProtectedNames = new Set<string>([...DEFAULT_PROTECTED_CE_NAMES, ...policy.equips.protected_names]);
  const ceNeverTags = [...new Set<string>([...HARD_NEVER_BURN_CE_TAGS, ...policy.equips.never_burn_tags])];
  const ceRuntimeChecks = ["match_id_high_conf", "unlocked", "unequipped", "level_eq_1", "locked_mlb_exists"];

  const equipItems: EquipPlanItem[] = [];
  let eqBurn = 0;
  let eqBomb = 0;
  let eqReviewMlb = 0;
  let eqDeferred = 0;

  for (const c of audit.held_equips ?? []) {
    const id = typeof c.id === "string" ? c.id : "";
    const name = typeof c.name === "string" ? c.name : "";
    const rarity = typeof c.rarity === "number" ? Math.trunc(c.rarity) : 0;
    const copies = Math.max(0, Math.trunc(c.copies ?? 0));
    const score = typeof c.match_score === "number" ? c.match_score : 0;
    const reserve = policy.equips.reserve_mlb_copies;

    const pushKeep = (reason: string): void => {
      equipItems.push({
        id, name, rarity, copies, reserve,
        action: "KEEP", count: 0, estimated_mana_prisms: 0, reason, require_runtime_checks: [],
      });
    };

    if (!id) { pushKeep("missing_id"); continue; }
    if (id.startsWith("equip_exp_")) { pushKeep("hard_locked_equip_exp"); continue; }
    if (rarity <= 0 || rarity >= 4) { pushKeep("hard_locked_rarity"); continue; }
    if (ceProtectedIds.has(id) || (name && ceProtectedNames.has(name))) { pushKeep("protected_ce"); continue; }
    const badTag = hasProtectedTag(c.filter_tag, ceNeverTags);
    if (badTag) { pushKeep("protected_tag(" + badTag + ")"); continue; }
    if (score < policy.equips.min_match_score) { pushKeep("low_confidence(" + score.toFixed(3) + ")"); continue; }
    if (copies <= 0) { pushKeep("zero_copies_in_scan"); continue; }

    if (rarity === 1 || rarity === 2) {
      if (!ceBombAllow.has(id)) { pushKeep("not_in_allowlist"); continue; }
      if (copies <= reserve) { pushKeep("reserve_copy(keep=" + reserve + ")"); continue; }
      const take = copies - reserve;
      eqBomb += take;
      equipItems.push({
        id, name, rarity, copies, reserve,
        action: "BOMB", count: take, estimated_mana_prisms: 0,
        reason: "白名单 1~2★ 礼装：留底后其余建议搓丸子（不卖）",
        require_runtime_checks: ["match_id_high_conf", "unlocked", "unequipped", "level_eq_1"],
      });
      continue;
    }

    // 3★ 礼装：必须在 allow_burn_star3_ids 白名单内才允许变还
    if (!ceBurnAllow.has(id)) { pushKeep("not_in_allowlist"); continue; }
    if (copies <= reserve) { pushKeep("reserve_copy(keep=" + reserve + ")"); continue; }

    // 审计暂不含满破信息：若 require_locked_mlb=true，至少需 5*reserve+1 张才可确定能凑满破留底；否则标 REVIEW_MLB 人工确认。
    if (policy.equips.require_locked_mlb && copies < reserve * 5 + 1) {
      eqReviewMlb++;
      equipItems.push({
        id, name, rarity, copies, reserve,
        action: "REVIEW_MLB", count: 0, estimated_mana_prisms: 0,
        reason: "审计未读满破状态且副本数(" + copies + ")不足以保证留满破；需实机确认已锁满破后再变还",
        require_runtime_checks: ceRuntimeChecks,
      });
      continue;
    }

    const excess = policy.equips.require_locked_mlb ? copies - reserve * 5 : copies - reserve;
    const remaining = Math.max(0, equipCap - eqBurn);
    const take = Math.min(excess, remaining);
    const deferred = excess - take;
    if (take > 0) {
      eqBurn += take;
      totalPrisms += take;
      equipItems.push({
        id, name, rarity, copies, reserve,
        action: "BURN", count: take, estimated_mana_prisms: take,
        reason: "白名单多余常驻 3★ 礼装",
        require_runtime_checks: ceRuntimeChecks,
      });
    }
    if (deferred > 0) {
      eqDeferred += deferred;
      equipItems.push({
        id, name, rarity, copies, reserve,
        action: "DEFERRED_CAP", count: deferred, estimated_mana_prisms: 0,
        reason: "超出单批上限 max_per_run=" + equipCap + "，留待下次",
        require_runtime_checks: ceRuntimeChecks,
      });
    }
  }

  return {
    schema_version: 1,
    kind: "cleanup_plan",
    mode: "dry_run",
    executable: heldOk && stockOk && warnings.length === 0,
    generated_at_epoch: opts?.nowEpoch ?? Math.floor(Date.now() / 1000),
    audit_generated_at_epoch: typeof audit.generated_at_epoch === "number" ? audit.generated_at_epoch : null,
    warnings,
    summary: {
      servants_burn: servBurn,
      servants_feed_np: servFeedNp,
      servants_burn_after_np5_est: servBurnAfterNp5Est,
      servants_deferred_cap: servDeferred,
      servants_keep_entries: servKeepEntries,
      embers_burn: embBurn,
      embers_deferred_cap: embDeferred,
      equips_burn: eqBurn,
      equips_bomb: eqBomb,
      equips_review_mlb: eqReviewMlb,
      equips_deferred_cap: eqDeferred,
      estimated_slots_freed_held_servant_tab: servBurn + servFeedNp + embBurn,
      estimated_slots_freed_held_equip_tab: eqBurn + eqBomb,
      estimated_mana_prisms: totalPrisms,
    },
    servants: servantItems,
    embers: emberItems,
    equips: equipItems,
    notes,
  };
}
