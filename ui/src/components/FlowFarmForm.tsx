// 新版「自动刷本」（farm）一屏配置驾驶舱：
// - 一组一卡 + 组内 1px 细分割线（减少视觉框线噪点）；
// - 首屏聚焦启动四要素（关卡 / 次数 / 苹果 / 策略与编队）+ 一行运行摘要；
// - 严格条件显隐（不吃苹果隐藏种类、topmost 隐藏选关行、off 隐藏站位与掉落规则）；
// - 低频与试验性选项折叠收进 Accordion。

import { Picker, signal, Text, View } from "nsh";
import {
  Accordion,
  AccordionHeader,
  AccordionItem,
  AccordionPanel,
  AccordionTrigger,
  Button,
  Collapsible,
} from "nsh/base";
import { fetchFormations } from "../api";
import { APPLE_KIND_CHOICES, type MockTaskMeta } from "../mockData";
import { appendLog, backendBaseUrl, backendToken, setTaskOption } from "../store";
import { pushToast } from "../toast";
import type { Formation } from "../types";
import { QuestTargetControl } from "./QuestTargetPicker";
import { FarmOptimizerPanel } from "./FarmOptimizerPanel";
import {
  ActionButton,
  CompactNumberInput,
  FieldInput,
  GROUP_CARD_CLASS,
  MiniSwitch,
  ROW_DIVIDER_CLASS,
  SegmentedPills,
  SelectBox,
  StatusBadge,
} from "./ui";

const COMPACT_FORMATION_MODES = [
  { value: "", title: "沿用旧设置" },
  { value: "smart", title: "智能编队" },
  { value: "specified", title: "指定编队" },
  { value: "auto", title: "自动编队" },
  { value: "builtin", title: "游戏内置" },
] as const;

const STRATEGY_ITEMS = [
  { value: "auto", title: "全自动最优" },
  { value: "smart", title: "状态感知评分" },
  { value: "classic", title: "固定技能表" },
  { value: "cards", title: "仅智能选卡" },
] as const;

const PROFILE_ITEMS = [
  { value: "fast", label: "极速 3T" },
  { value: "safe", label: "稳健防翻" },
] as const;

const QUEST_MODE_ITEMS = [
  { value: "topmost", label: "当前第一个" },
  { value: "specific", label: "指定关卡" },
] as const;

const TIMES_PRESETS = [
  { value: "1", label: "1" },
  { value: "3", label: "3" },
  { value: "5", label: "5" },
  { value: "10", label: "10" },
  { value: "0", label: "∞" },
] as const;

const TEAPOT_ITEMS = [
  { value: "skip", title: "不检测（维持现状）" },
  { value: "use", title: "开启茶壶" },
  { value: "avoid", title: "关闭茶壶" },
] as const;

const BOND_STOP_ITEMS = [
  { value: "off", title: "关闭" },
  { value: "all", title: "任意非助战满羁绊停" },
  { value: "slots", title: "指定号位满羁绊停" },
] as const;

const APPLE_SHORT_NAMES: Record<string, string> = {
  "0": "金苹果",
  "1": "银苹果",
  "2": "铜苹果",
  "3": "青苹果",
  "4": "圣晶石",
};

export function FlowFarmForm(props: {
  task: MockTaskMeta;
  opts: () => Record<string, string>;
  disabled: () => boolean;
}) {
  const taskId = props.task.id;
  const fallbackOpen = signal(false);
  const accordionOpen = signal<string[]>([]);
  const formations = signal<Formation[]>([]);
  const formationsLoaded = signal(false);

  const byKey = (k: string) => props.task.options?.find((o) => o.key === k);
  const val = (k: string) => props.opts()[k] ?? byKey(k)?.default ?? "";
  const set = (k: string, v: string) => setTaskOption(taskId, k, v);

  void (async () => {
    try {
      const resp = await fetchFormations(backendBaseUrl(), backendToken() || undefined);
      const list = Array.isArray(resp.formations) ? resp.formations : [];
      formations.set(
        list
          .filter((f) => Number(f.slot) >= 1 && Number(f.slot) <= 9)
          .sort((a, b) => Number(a.slot) - Number(b.slot)),
      );
    } catch {
      formations.set([]);
    } finally {
      formationsLoaded.set(true);
    }
  })();

  const questMode = () => (val("quest_mode") || "topmost") as string;
  const timesVal = () => val("times") || "1";
  const applesCount = () => Math.max(0, Number.parseInt(val("apples") || "0", 10) || 0);
  const useApples = () => applesCount() > 0;
  const appleKind = () => val("apple_kind") || "0";
  const strategy = () => val("strategy") || "auto";
  const battleProfile = () => val("battle_profile") || "fast";
  const formationMode = () => val("formation_mode");
  const formationId = () => val("formation_id") || "1";
  const fallbackAuto = () => val("formation_fallback_auto") === "true";
  const fallbackBuiltin = () => val("formation_fallback_builtin") === "true";
  const teapot = () => val("teapot") || "skip";
  const bondStop = () => val("bond_stop") || "off";
  const recordStats = () => val("record_stats") === "true";

  const formationItems = () =>
    formations().map((f) => ({
      value: String(f.slot),
      title: `${f.slot} · ${f.name || `编队 ${f.slot}`}`,
    }));

  const summaryQuest = () => {
    if (questMode() !== "specific") return "当前首个关卡";
    const sn = val("spot_name").trim();
    const qn = val("quest_name").trim();
    const qid = Number.parseInt(val("quest_id") || "0", 10) || 0;
    if (!sn && !qn && qid <= 0) return "未选关卡";
    return [sn, qn].filter(Boolean).join(" · ") || `关卡 #${qid}`;
  };

  const summaryQuestMissing = () =>
    questMode() === "specific" &&
    !val("spot_name").trim() &&
    !val("quest_name").trim() &&
    (Number.parseInt(val("quest_id") || "0", 10) || 0) <= 0;

  const summaryTeam = () => {
    const m = formationMode();
    const id = formationId().trim();
    if (m === "smart") return id ? `智能 · 回退${id}队` : "智能编队";
    if (m === "specified") return id ? `指定 ${id}队` : "指定编队";
    if (m === "auto") return "自动编队";
    if (m === "builtin") return "游戏内置";
    return "沿用旧设置";
  };

  const formationChainText = () => {
    const m = formationMode();
    const id = formationId().trim();
    const parts: string[] = [];
    if (m === "smart") {
      parts.push("攻略编队");
      if (id) parts.push(`回退编队 ${id}`);
      if (fallbackAuto()) parts.push("自动编队");
      if (fallbackBuiltin()) parts.push("游戏内置");
    } else if (m === "auto") {
      parts.push("自动编队");
      if (fallbackBuiltin()) parts.push("游戏内置");
    }
    parts.push("停机告警");
    return `生效顺序：${parts.join(" → ")}`;
  };

  const summaryRuns = () => (timesVal() === "0" ? "无限次" : `${timesVal()} 场`);
  const summaryApples = () =>
    useApples()
      ? `${APPLE_SHORT_NAMES[appleKind()] ?? "苹果"} × ${applesCount()}`
      : "不吃苹果";

  const fallbackSummary = () => {
    const parts: string[] = [];
    if (formationMode() === "smart" && fallbackAuto()) parts.push("自动");
    if ((formationMode() === "smart" || formationMode() === "auto") && fallbackBuiltin()) {
      parts.push("内置");
    }
    return parts.length > 0 ? parts.join(" + ") : "无";
  };

  const advancedModifiedCount = () => {
    let n = 0;
    if (val("max_turn") !== (byKey("max_turn")?.default ?? "0")) n += 1;
    if (val("settle_ms") !== (byKey("settle_ms")?.default ?? "60000")) n += 1;
    if (val("quest_title").trim()) n += 1;
    if (val("preset").trim()) n += 1;
    if (val("config").trim()) n += 1;
    if (val("plan").trim()) n += 1;
    if (val("support_template").trim()) n += 1;
    if (val("strategy") === "classic" && val("skills").trim()) n += 1;
    return n;
  };

  const guardActiveCount = () => {
    let n = 0;
    if (teapot() !== "skip") n += 1;
    if (bondStop() !== "off") n += 1;
    if (recordStats()) n += 1;
    return n;
  };

  async function pickPlanFile() {
    try {
      const files = await Picker.pickFiles({
        filters: [{ name: "JSON", extensions: ["json"] }],
      });
      if (files.length > 0) {
        set("plan", files[0].name);
        appendLog("info", `已选定操作序列文件：${files[0].name}`);
        pushToast(`已选定文件：${files[0].name}`, "ok", { id: "plan-pick" });
      }
    } catch {
      appendLog("warn", "文件选择器当前不可用，请直接填写文件路径");
      pushToast("文件选择器不可用，请直接输入路径", "warn", { id: "plan-pick" });
    }
  }

  return (
    <View class="gap-2.5">
      {/* 开刷前一行摘要核对 */}
      <View
        testID="farm-summary-bar"
        class="px-3 py-2 rounded-[9px] bg-[#EBF3FC]/75 dark:bg-[#1E3A5F]/45 border border-[#0067C0]/15 dark:border-[#60A5FA]/20 flex-row items-center justify-between gap-2"
      >
        <View class="flex-1 min-w-0 flex-row flex-wrap items-center gap-x-1.5 gap-y-0.5">
          <Text
            class={`text-[12px] leading-[16px] font-semibold ${
              summaryQuestMissing()
                ? "text-[#B45309] dark:text-[#FCD34D]"
                : "text-[#005A9E] dark:text-[#93C5FD]"
            }`}
            style={{ numberOfLines: 1 }}
          >
            {summaryQuest()}
          </Text>
          <Text class="text-[12px] leading-[16px] text-muted-foreground/60">·</Text>
          <Text
            class="text-[12px] leading-[16px] text-foreground/85"
            style={{ fontVariant: ["tabular-nums"] }}
          >
            {summaryTeam()}
          </Text>
          <Text class="text-[12px] leading-[16px] text-muted-foreground/60">·</Text>
          <Text
            class="text-[12px] leading-[16px] text-foreground/85"
            style={{ fontVariant: ["tabular-nums"] }}
          >
            {summaryRuns()}
          </Text>
          <Text class="text-[12px] leading-[16px] text-muted-foreground/60">·</Text>
          <Text
            class={`text-[12px] leading-[16px] ${
              useApples() && appleKind() === "4"
                ? "font-semibold text-destructive"
                : "text-foreground/85"
            }`}
            style={{ fontVariant: ["tabular-nums"] }}
          >
            {summaryApples()}
          </Text>
        </View>
        <StatusBadge
          text={battleProfile() === "safe" ? "稳健防翻" : "极速 3T"}
          tone={battleProfile() === "safe" ? "warn" : "info"}
          class="px-1.5 py-0 shrink-0"
        />
      </View>

      {/* 核心设置：一组一卡 + 内细线，默认窗口一屏完成核心配置 */}
      <View class={GROUP_CARD_CLASS}>
        {/* 关卡目标 */}
        <View
          tooltip="当前第一个：从自由关卡列表起步时选可视最上方完整可见行，不滑动列表"
          class="px-3.5 py-2.5 gap-2"
        >
          <View class="flex-row items-center justify-between gap-2">
            <Text class="text-[13px] leading-[18px] font-medium text-foreground shrink-0">
              关卡目标
            </Text>
            <SegmentedPills
              testID="opt-farm-quest_mode"
              items={QUEST_MODE_ITEMS}
              value={questMode()}
              disabled={props.disabled()}
              onChange={(v) => set("quest_mode", v)}
            />
          </View>
          <If when={questMode() === "specific"}>
            <QuestTargetControl
              taskId={taskId}
              opts={props.opts}
              disabled={props.disabled}
              compact
            />
          </If>
        </View>

        {/* 战斗次数 */}
        <View class={`px-3.5 py-2.5 ${ROW_DIVIDER_CLASS} flex-row items-center justify-between gap-2 flex-wrap`}>
          <Text class="text-[13px] leading-[18px] font-medium text-foreground shrink-0">
            战斗次数
          </Text>
          <View class="flex-row items-center gap-1.5 shrink-0">
            <SegmentedPills
              items={TIMES_PRESETS}
              value={TIMES_PRESETS.some((p) => p.value === timesVal()) ? timesVal() : ""}
              disabled={props.disabled()}
              onChange={(v) => set("times", v)}
            />
            <View class="w-[96px] shrink-0">
              <CompactNumberInput
                testID="opt-farm-times"
                accessibilityLabel="战斗次数"
                value={timesVal()}
                min={0}
                step={1}
                placeholder="次数"
                disabled={props.disabled()}
                onChange={(v) => set("times", v)}
              />
            </View>
          </View>
        </View>

        {/* 苹果补充（选定量后才展开数量与种类选择器） */}
        <View class={`px-3.5 py-2.5 ${ROW_DIVIDER_CLASS} gap-2`}>
          <View class="flex-row items-center justify-between gap-2">
            <Text class="text-[13px] leading-[18px] font-medium text-foreground shrink-0">
              苹果补充
            </Text>
            <SegmentedPills
              items={[
                { value: "off", label: "不吃苹果" },
                { value: "on", label: "定量补充" },
              ]}
              value={useApples() ? "on" : "off"}
              disabled={props.disabled()}
              onChange={(v) => {
                if (v === "off") set("apples", "0");
                else if (applesCount() === 0) set("apples", "1");
              }}
            />
          </View>
          <If when={useApples()}>
            <View class="flex-row items-center justify-between gap-2 pl-2">
              <View class="flex-row items-center gap-1.5 shrink-0">
                <Text class="text-[12px] leading-[16px] text-muted-foreground">数量</Text>
                <View class="w-[96px]">
                  <CompactNumberInput
                    testID="opt-farm-apples"
                    accessibilityLabel="苹果数量"
                    value={val("apples")}
                    min={0}
                    step={1}
                    disabled={props.disabled()}
                    onChange={(v) => set("apples", v)}
                  />
                </View>
              </View>
              <View class="flex-row items-center gap-1.5 flex-1 justify-end min-w-0">
                <Text class="text-[12px] leading-[16px] text-muted-foreground shrink-0">种类</Text>
                <SelectBox
                  testID="opt-farm-apple_kind"
                  accessibilityLabel="苹果种类"
                  items={APPLE_KIND_CHOICES}
                  value={appleKind()}
                  disabled={props.disabled()}
                  triggerClass="w-[196px] h-[30px]"
                  onChange={(v) => set("apple_kind", v)}
                />
              </View>
            </View>
            <If when={appleKind() === "4"}>
              <Text class="pl-2 text-[12px] leading-[16px] text-destructive">
                注意：当前选择了彩苹果（圣晶石），将消耗圣晶石补充体力。
              </Text>
            </If>
          </If>
        </View>

        {/* 战斗风格与回合策略（双栏紧凑并排） */}
        <View class={`px-3.5 py-2.5 ${ROW_DIVIDER_CLASS} flex-row items-center justify-between gap-3 flex-wrap`}>
          <View class="flex-1 min-w-[190px] flex-row items-center justify-between gap-2">
            <Text class="text-[13px] leading-[18px] font-medium text-foreground shrink-0">
              回合策略
            </Text>
            <SelectBox
              testID="opt-farm-strategy"
              accessibilityLabel="回合策略"
              items={STRATEGY_ITEMS}
              value={strategy()}
              disabled={props.disabled()}
              triggerClass="w-[144px] h-[30px]"
              onChange={(v) => set("strategy", v)}
            />
          </View>
          <View class="flex-row items-center gap-2 shrink-0">
            <Text class="text-[13px] leading-[18px] font-medium text-foreground shrink-0">
              风格
            </Text>
            <SegmentedPills
              testID="opt-farm-battle_profile"
              items={PROFILE_ITEMS}
              value={battleProfile()}
              disabled={props.disabled()}
              onChange={(v) => set("battle_profile", v)}
            />
          </View>
        </View>

        {/* 编队设置：指定编队同行显示；智能编队明确标出「不可用时回退」，更多回退默认收起 */}
        <View class={`px-3.5 py-2.5 ${ROW_DIVIDER_CLASS} gap-2`}>
          <View class="flex-row items-center justify-between gap-2 flex-wrap">
            <Text class="text-[13px] leading-[18px] font-medium text-foreground shrink-0">
              编队方式
            </Text>
            <View class="flex-row items-center gap-1.5 flex-wrap justify-end">
              <SelectBox
                testID="opt-farm-formation_mode"
                accessibilityLabel="编队方式"
                items={COMPACT_FORMATION_MODES}
                value={formationMode()}
                disabled={props.disabled()}
                triggerClass="w-[120px] h-[30px]"
                popupClass="w-[172px]"
                onChange={(v) => set("formation_mode", v)}
              />
              <If when={formationMode() === "specified"}>
                <If
                  when={formations().length > 0}
                  else={
                    <View class="w-[96px]">
                      <CompactNumberInput
                        testID="opt-farm-formation_id"
                        accessibilityLabel="指定编队"
                        value={formationId()}
                        min={1}
                        max={9}
                        step={1}
                        placeholder="1-9"
                        disabled={props.disabled()}
                        onChange={(v) => set("formation_id", v)}
                      />
                    </View>
                  }
                >
                  <SelectBox
                    testID="opt-farm-formation_id"
                    accessibilityLabel="指定编队"
                    items={formationItems()}
                    value={formationId()}
                    placeholder="选择编队"
                    disabled={props.disabled()}
                    triggerClass="w-[208px] h-[30px]"
                    popupClass="w-[260px]"
                    onChange={(v) => set("formation_id", v)}
                  />
                </If>
              </If>
            </View>
          </View>

          <If when={formationMode() === "smart"}>
            <View
              tooltip="智能编队会优先按当前关卡匹配攻略阵容；找不到攻略或缺从者不可用时，才回退使用这里选中的编队"
              class="flex-row items-center justify-between gap-2 pl-2"
            >
              <Text class="text-[12px] leading-[16px] text-muted-foreground shrink-0">
                攻略不可用时回退
              </Text>
              <If
                when={formations().length > 0}
                else={
                  <View class="w-[96px]">
                    <CompactNumberInput
                      testID="opt-farm-formation_id"
                      accessibilityLabel="攻略不可用时回退编队"
                      value={formationId()}
                      min={1}
                      max={9}
                      step={1}
                      placeholder="1-9"
                      disabled={props.disabled()}
                      onChange={(v) => set("formation_id", v)}
                    />
                  </View>
                }
              >
                <SelectBox
                  testID="opt-farm-formation_id"
                  accessibilityLabel="攻略不可用时回退编队"
                  items={formationItems()}
                  value={formationId()}
                  placeholder="选择回退编队"
                  disabled={props.disabled()}
                  triggerClass="w-[208px] h-[30px]"
                  popupClass="w-[260px]"
                  onChange={(v) => set("formation_id", v)}
                />
              </If>
            </View>
          </If>

          <If when={formationMode() === "smart" || formationMode() === "auto"}>
            <Collapsible
              open={fallbackOpen()}
              reveal
              class="pl-1"
              content={
                <View class="mt-1.5 px-3 py-2 rounded-[8px] bg-black/[0.02] dark:bg-white/[0.03] border border-black/[0.05] dark:border-white/[0.07] gap-2">
                  <If when={formationMode() === "smart"}>
                    <View class="flex-row items-center justify-between gap-2">
                      <Text class="text-[12px] leading-[16px] text-foreground">
                        回退自动编队（按库存组队）
                      </Text>
                      <MiniSwitch
                        testID="opt-farm-formation_fallback_auto"
                        label="回退自动编队"
                        checked={fallbackAuto()}
                        disabled={props.disabled()}
                        onChange={(c) => set("formation_fallback_auto", c ? "true" : "false")}
                      />
                    </View>
                  </If>
                  <View class="flex-row items-center justify-between gap-2">
                    <Text class="text-[12px] leading-[16px] text-foreground">
                      回退游戏内置自动编队（第 10 栏）
                    </Text>
                    <MiniSwitch
                      testID="opt-farm-formation_fallback_builtin"
                      label="回退游戏内置自动编队"
                      checked={fallbackBuiltin()}
                      disabled={props.disabled()}
                      onChange={(c) => set("formation_fallback_builtin", c ? "true" : "false")}
                    />
                  </View>
                  <Text class="pt-1 border-t border-black/[0.05] dark:border-white/[0.07] text-[11px] leading-[15px] text-muted-foreground">
                    {formationChainText()}
                  </Text>
                </View>
              }
            >
              <Button
                accessibilityLabel="展开或收起编队回退设置"
                accessibilityState={{ expanded: fallbackOpen() }}
                onPress={() => fallbackOpen.update((v) => !v)}
                class="self-start flex-row items-center gap-1 px-1.5 py-0.5 rounded-[5px] hover:bg-black/[0.04] dark:hover:bg-white/[0.06] transition-colors"
              >
                <Text class="text-[12px] leading-[16px] text-muted-foreground">
                  {formationMode() === "smart"
                    ? `更多回退：${fallbackSummary()}`
                    : `失败回退：${fallbackSummary()}`}
                </Text>
                <Text
                  class={`text-[11px] leading-[14px] text-muted-foreground transition-transform duration-150 ${
                    fallbackOpen() ? "rotate-90" : "rotate-0"
                  }`}
                >
                  ▸
                </Text>
              </Button>
            </Collapsible>
          </If>
          <If when={!formationsLoaded()}>
            <Text class="text-[11px] leading-[14px] text-muted-foreground">正在加载编队列表…</Text>
          </If>
        </View>
      </View>

      {/* 折叠区：高级战斗参数 + 扩展守卫（默认收起） */}
      <Accordion
        value={accordionOpen()}
        onChange={(e) => accordionOpen.set(e.value)}
        class="gap-2"
      >
        <AccordionItem value="optimizer" class={GROUP_CARD_CLASS}>
          <AccordionHeader level={3}>
            <AccordionTrigger class="w-full min-h-[38px] px-3.5 py-1.5 bg-transparent hover:bg-black/[0.025] dark:hover:bg-white/[0.04] flex-row items-center justify-between transition-colors">
              <View class="flex-row items-center gap-2">
                <Text class="text-[13px] leading-[18px] font-medium text-foreground">
                  编队自动调速
                </Text>
                <StatusBadge
                  text={val("auto_optimize") !== "false" ? "已开启" : "已关闭"}
                  tone={val("auto_optimize") !== "false" ? "ok" : "neutral"}
                  class="px-1.5 py-0"
                />
              </View>
              <View class="flex-row items-center gap-1">
                <Text class="text-[12px] leading-[16px] text-muted-foreground">
                  {accordionOpen().includes("optimizer") ? "收起" : "P95+AIMD · 固化剧本 · 离线剪枝"}
                </Text>
                <Text
                  class={`text-[12px] leading-[16px] text-muted-foreground transition-transform duration-150 ${
                    accordionOpen().includes("optimizer") ? "rotate-180" : "rotate-0"
                  }`}
                >
                  ▾
                </Text>
              </View>
            </AccordionTrigger>
          </AccordionHeader>
          <AccordionPanel reveal>
            <FarmOptimizerPanel
              enabled={() => val("auto_optimize") !== "false"}
              disabled={props.disabled}
              onToggle={(c) => set("auto_optimize", c ? "true" : "false")}
            />
          </AccordionPanel>
        </AccordionItem>

        <AccordionItem value="advanced" class={GROUP_CARD_CLASS}>
          <AccordionHeader level={3}>
            <AccordionTrigger class="w-full min-h-[38px] px-3.5 py-1.5 bg-transparent hover:bg-black/[0.025] dark:hover:bg-white/[0.04] flex-row items-center justify-between transition-colors">
              <View class="flex-row items-center gap-2">
                <Text class="text-[13px] leading-[18px] font-medium text-foreground">
                  高级战斗参数
                </Text>
                <If when={advancedModifiedCount() > 0}>
                  <StatusBadge
                    text={`已改 ${advancedModifiedCount()}`}
                    tone="info"
                    class="px-1.5 py-0"
                  />
                </If>
              </View>
              <View class="flex-row items-center gap-1">
                <Text class="text-[12px] leading-[16px] text-muted-foreground">
                  {accordionOpen().includes("advanced") ? "收起" : "回合上限 · 结算 · 策略 JSON"}
                </Text>
                <Text
                  class={`text-[12px] leading-[16px] text-muted-foreground transition-transform duration-150 ${
                    accordionOpen().includes("advanced") ? "rotate-180" : "rotate-0"
                  }`}
                >
                  ▾
                </Text>
              </View>
            </AccordionTrigger>
          </AccordionHeader>
          <AccordionPanel reveal>
            <View class={ROW_DIVIDER_CLASS}>
              <View class="px-3.5 py-2.5 flex-row items-center justify-between gap-3 flex-wrap">
                <View class="flex-row items-center gap-2">
                  <Text class="text-[12px] leading-[16px] text-muted-foreground">回合上限(0=不限)</Text>
                  <View class="w-[108px]">
                    <CompactNumberInput
                      testID="opt-farm-max_turn"
                      accessibilityLabel="单场回合上限"
                      value={val("max_turn")}
                      min={0}
                      max={1000}
                      step={1}
                      placeholder="0"
                      disabled={props.disabled()}
                      onChange={(v) => set("max_turn", v)}
                    />
                  </View>
                </View>
                <View class="flex-row items-center gap-2">
                  <Text class="text-[12px] leading-[16px] text-muted-foreground">结算等待(ms)</Text>
                  <View class="w-[130px]">
                    <CompactNumberInput
                      testID="opt-farm-settle_ms"
                      accessibilityLabel="结算等待毫秒"
                      value={val("settle_ms")}
                      min={10000}
                      step={1000}
                      placeholder="60000"
                      disabled={props.disabled()}
                      onChange={(v) => set("settle_ms", v)}
                    />
                  </View>
                </View>
              </View>

              <View class={`px-3.5 py-2.5 ${ROW_DIVIDER_CLASS} flex-row items-center justify-between gap-3`}>
                <Text class="text-[12px] leading-[16px] text-muted-foreground shrink-0">
                  关卡标题（策略匹配）
                </Text>
                <View class="flex-1 max-w-[220px]">
                  <FieldInput
                    testID="opt-farm-quest_title"
                    accessibilityLabel="关卡标题"
                    value={val("quest_title")}
                    placeholder="指定关卡时自动同步"
                    disabled={props.disabled()}
                    onChange={(v) => set("quest_title", v)}
                  />
                </View>
              </View>

              <View class={`px-3.5 py-2.5 ${ROW_DIVIDER_CLASS} flex-row items-center justify-between gap-3`}>
                <Text class="text-[12px] leading-[16px] text-muted-foreground shrink-0">
                  打法预设
                </Text>
                <View class="flex-1 max-w-[220px]">
                  <FieldInput
                    testID="opt-farm-preset"
                    accessibilityLabel="打法预设"
                    value={val("preset")}
                    placeholder="留空不指定"
                    disabled={props.disabled()}
                    onChange={(v) => set("preset", v)}
                  />
                </View>
              </View>

              <View class={`px-3.5 py-2.5 ${ROW_DIVIDER_CLASS} flex-row items-center justify-between gap-3`}>
                <Text class="text-[12px] leading-[16px] text-muted-foreground shrink-0">
                  策略包目录
                </Text>
                <View class="flex-1 max-w-[260px]">
                  <FieldInput
                    testID="opt-farm-config"
                    accessibilityLabel="策略包目录"
                    value={val("config")}
                    placeholder="留空使用默认热加载目录"
                    monospace
                    disabled={props.disabled()}
                    onChange={(v) => set("config", v)}
                  />
                </View>
              </View>

              <View class={`px-3.5 py-2.5 ${ROW_DIVIDER_CLASS} flex-row items-center justify-between gap-2`}>
                <Text class="text-[12px] leading-[16px] text-muted-foreground shrink-0">
                  操作序列 plan
                </Text>
                <View class="flex-1 max-w-[280px] flex-row items-center gap-1.5">
                  <View class="flex-1 min-w-0">
                    <FieldInput
                      testID="opt-farm-plan"
                      accessibilityLabel="操作序列 plan 文件"
                      value={val("plan")}
                      placeholder="留空走自动策略"
                      monospace
                      disabled={props.disabled()}
                      onChange={(v) => set("plan", v)}
                    />
                  </View>
                  <ActionButton
                    label="浏览"
                    size="xs"
                    variant="secondary"
                    disabled={props.disabled()}
                    onPress={() => void pickPlanFile()}
                  />
                </View>
              </View>

              <View class={`px-3.5 py-2.5 ${ROW_DIVIDER_CLASS} flex-row items-center justify-between gap-3`}>
                <Text class="text-[12px] leading-[16px] text-muted-foreground shrink-0">
                  助战定向模板名
                </Text>
                <View class="flex-1 max-w-[220px]">
                  <FieldInput
                    testID="opt-farm-support_template"
                    accessibilityLabel="助战定向模板名"
                    value={val("support_template")}
                    placeholder="留空不指定"
                    disabled={props.disabled()}
                    onChange={(v) => set("support_template", v)}
                  />
                </View>
              </View>

              <If when={val("strategy") === "classic"}>
                <View class={`px-3.5 py-2.5 ${ROW_DIVIDER_CLASS} gap-1.5`}>
                  <Text class="text-[12px] leading-[16px] text-muted-foreground">
                    技能配置 JSON（classic 策略）
                  </Text>
                  <FieldInput
                    testID="opt-farm-skills"
                    accessibilityLabel="技能配置 JSON"
                    value={val("skills")}
                    placeholder='{"skillInfo":[[[2,1,0,5]]],"masterSkill":[[0,0,0,7]],"houguInfo":[[2,1]],"friendSkill":[[0,0,0,7]],"friendHougu":[2,1]}'
                    monospace
                    multiline
                    disabled={props.disabled()}
                    onChange={(v) => set("skills", v)}
                  />
                </View>
              </If>
            </View>
          </AccordionPanel>
        </AccordionItem>

        <AccordionItem value="guards" class={GROUP_CARD_CLASS}>
          <AccordionHeader level={3}>
            <AccordionTrigger class="w-full min-h-[38px] px-3.5 py-1.5 bg-transparent hover:bg-black/[0.025] dark:hover:bg-white/[0.04] flex-row items-center justify-between transition-colors">
              <View class="flex-row items-center gap-2">
                <Text class="text-[13px] leading-[18px] font-medium text-foreground">
                  扩展守卫
                </Text>
                <StatusBadge text="试验性" tone="neutral" class="px-1.5 py-0" />
                <If when={guardActiveCount() > 0}>
                  <StatusBadge
                    text={`已启 ${guardActiveCount()}`}
                    tone="ok"
                    class="px-1.5 py-0"
                  />
                </If>
              </View>
              <View class="flex-row items-center gap-1">
                <Text class="text-[12px] leading-[16px] text-muted-foreground">
                  {accordionOpen().includes("guards") ? "收起" : "茶壶 · 满羁绊停 · 掉落统计"}
                </Text>
                <Text
                  class={`text-[12px] leading-[16px] text-muted-foreground transition-transform duration-150 ${
                    accordionOpen().includes("guards") ? "rotate-180" : "rotate-0"
                  }`}
                >
                  ▾
                </Text>
              </View>
            </AccordionTrigger>
          </AccordionHeader>
          <AccordionPanel reveal>
            <View class={ROW_DIVIDER_CLASS}>
              <View class="px-3.5 py-2.5 flex-row items-center justify-between gap-2">
                <Text class="text-[13px] leading-[18px] text-foreground">茶壶使用方式</Text>
                <SelectBox
                  testID="opt-farm-teapot"
                  accessibilityLabel="茶壶使用方式"
                  items={TEAPOT_ITEMS}
                  value={teapot()}
                  disabled={props.disabled()}
                  triggerClass="w-[192px] h-[30px]"
                  onChange={(v) => set("teapot", v)}
                />
              </View>

              <View class={`px-3.5 py-2.5 ${ROW_DIVIDER_CLASS} gap-2`}>
                <View class="flex-row items-center justify-between gap-2">
                  <Text class="text-[13px] leading-[18px] text-foreground">满羁绊时暂停</Text>
                  <SelectBox
                    testID="opt-farm-bond_stop"
                    accessibilityLabel="满羁绊时暂停"
                    items={BOND_STOP_ITEMS}
                    value={bondStop()}
                    disabled={props.disabled()}
                    triggerClass="w-[206px] h-[30px]"
                    onChange={(v) => set("bond_stop", v)}
                  />
                </View>
                <If when={bondStop() === "slots"}>
                  <View class="flex-row items-center justify-between gap-2 pl-2">
                    <Text class="text-[12px] leading-[16px] text-muted-foreground">检查号位</Text>
                    <View class="w-[186px]">
                      <FieldInput
                        testID="opt-farm-bond_stop_slots"
                        accessibilityLabel="满羁绊检查号位"
                        value={val("bond_stop_slots")}
                        placeholder="如 1,2,4"
                        disabled={props.disabled()}
                        onChange={(v) => set("bond_stop_slots", v)}
                      />
                    </View>
                  </View>
                </If>
              </View>

              <View class={`px-3.5 py-2.5 ${ROW_DIVIDER_CLASS} gap-2`}>
                <View class="flex-row items-center justify-between gap-2">
                  <Text class="text-[13px] leading-[18px] text-foreground">记录战后掉落统计</Text>
                  <MiniSwitch
                    testID="opt-farm-record_stats"
                    label="记录战后掉落统计"
                    checked={recordStats()}
                    disabled={props.disabled()}
                    onChange={(c) => set("record_stats", c ? "true" : "false")}
                  />
                </View>
                <If when={recordStats()}>
                  <View class="flex-row items-center justify-between gap-2 pl-2">
                    <Text class="text-[12px] leading-[16px] text-muted-foreground shrink-0">
                      掉落计数停规则
                    </Text>
                    <View class="flex-1 max-w-[230px]">
                      <FieldInput
                        testID="opt-farm-drop_stop_rules"
                        accessibilityLabel="掉落计数停规则"
                        value={val("drop_stop_rules")}
                        placeholder="如 凶骨>=20,龙之牙>=10"
                        disabled={props.disabled()}
                        onChange={(v) => set("drop_stop_rules", v)}
                      />
                    </View>
                  </View>
                </If>
              </View>

              <View class={`px-3.5 py-2 ${ROW_DIVIDER_CLASS} bg-black/[0.015] dark:bg-white/[0.02]`}>
                <Text class="text-[11px] leading-[15px] text-muted-foreground">
                  以上守卫依赖待校准模板，缺模板时会自动停机保护，不会误操作。
                </Text>
              </View>
            </View>
          </AccordionPanel>
        </AccordionItem>
      </Accordion>
    </View>
  );
}
