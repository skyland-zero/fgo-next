import type { FlowContext } from "../../types/fgo";
import { asBool, asInt } from "../_shared/opts";
import {
  CLEANUP_PLAN_FILE,
  CLEANUP_POLICY_FILE,
  COLLECTION_AUDIT_FILE,
  createDefaultPolicy,
  normalizePolicy,
  planCleanup,
  type CollectionAuditLike,
} from "../_shared/cleanup_policy";

// 仓库安全整理流程（bag_tidy）：
//   - 严格白名单制：不在任何白名单内一律不碰。
//   - 当前仅开放 dry_run 规划（零点击），将结果原子写入 cleanup_plan.json。
//   - 实机灵基变还页面（锁态/编队角标/二段确认弹窗）待 16:00 维护结束后实拍标定再接入 execute。

function runBagTidy(ctx: FlowContext): void {
  const rawOpts = ctx.options as Record<string, unknown>;
  const o: Record<string, unknown> =
    rawOpts && typeof rawOpts.opts === "object" && rawOpts.opts !== null ? (rawOpts.opts as Record<string, unknown>) : rawOpts;
  const dryRun = asBool(o.dry_run, true);
  const confirmBurn = asBool(o.confirm_burn, false);
  const maxOverrideRaw = asInt(o.max_per_run, 0);
  const maxPerRunOverride = maxOverrideRaw > 0 ? maxOverrideRaw : undefined;

  if (!dryRun || confirmBurn) {
    ctx.fail("实机灵基变还尚未标定（需在维护结束后实拍确认锁态/编队角标/确认弹窗），当前仅允许 dry_run=true 规划，拒绝盲点");
  }

  let auditRaw: string | null = null;
  try {
    auditRaw = ctx.readData(COLLECTION_AUDIT_FILE);
  } catch (e) {
    ctx.fail("读取 " + COLLECTION_AUDIT_FILE + " 失败: " + String(e));
  }
  if (!auditRaw) {
    ctx.fail("未找到 " + COLLECTION_AUDIT_FILE + "，请先运行 flow:bag_scan 生成盘点审计");
  }

  let audit: CollectionAuditLike;
  try {
    audit = JSON.parse(auditRaw) as CollectionAuditLike;
  } catch (e) {
    ctx.fail("解析 " + COLLECTION_AUDIT_FILE + " 失败: " + String(e));
  }

  let policyRaw: string | null = null;
  try {
    policyRaw = ctx.readData(CLEANUP_POLICY_FILE);
  } catch (e) {
    ctx.log("warn", "读取 " + CLEANUP_POLICY_FILE + " 失败，改用全空白名单默认策略（不碰任何资产）: " + String(e));
  }

  let parsedPolicy: unknown = null;
  let policyWarnings: string[] = [];
  if (!policyRaw) {
    ctx.log("info", "未找到 " + CLEANUP_POLICY_FILE + "，使用全空白名单默认策略（不会规划任何归还/变还）；配置方法见 docs/cleanup-policy.md");
    parsedPolicy = createDefaultPolicy();
  } else {
    try {
      parsedPolicy = JSON.parse(policyRaw);
    } catch (e) {
      policyWarnings.push("cleanup_policy.json 解析失败，fail-closed 改用全空白名单（不碰任何资产）: " + String(e));
      parsedPolicy = createDefaultPolicy();
    }
  }

  const normalized = normalizePolicy(parsedPolicy);
  const plan = planCleanup(audit, normalized.policy, { maxPerRunOverride });
  plan.warnings.unshift(...policyWarnings, ...normalized.warnings);
  if (plan.warnings.length > 0) plan.executable = false;

  try {
    ctx.writeData(CLEANUP_PLAN_FILE, JSON.stringify(plan, null, 2));
  } catch (e) {
    ctx.fail("写入 " + CLEANUP_PLAN_FILE + " 失败: " + String(e));
  }

  const s = plan.summary;
  ctx.log(
    "info",
    "整理规划已写入 " + CLEANUP_PLAN_FILE + ": " +
      "从者[BURN=" + s.servants_burn + " FEED_NP=" + s.servants_feed_np + " 满宝后预估BURN=" + s.servants_burn_after_np5_est + " DEFER=" + s.servants_deferred_cap + " KEEP项=" + s.servants_keep_entries + "] " +
      "种火[BURN=" + s.embers_burn + " DEFER=" + s.embers_deferred_cap + "] " +
      "礼装[BURN=" + s.equips_burn + " BOMB=" + s.equips_bomb + " REVIEW_MLB=" + s.equips_review_mlb + " DEFER=" + s.equips_deferred_cap + "] " +
      "预计腾格(从者页=" + s.estimated_slots_freed_held_servant_tab + " 礼装页=" + s.estimated_slots_freed_held_equip_tab + ") " +
      "预计绿方块=" + s.estimated_mana_prisms + " warnings=" + plan.warnings.length,
  );
  for (const w of plan.warnings) {
    ctx.log("warn", "[规划告警] " + w);
  }
}

export default {
  run(ctx: FlowContext): void {
    runBagTidy(ctx);
  },
  resume(ctx: FlowContext, _state: unknown): void {
    runBagTidy(ctx);
  },
};
