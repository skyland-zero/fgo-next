import { createMotion, effect, Picker, Scroll, signal, Text, View, type JSX } from "nsh";
import {
  Accordion,
  AccordionHeader,
  AccordionItem,
  AccordionPanel,
  AccordionTrigger,
  Button,
  Tab,
  Tabs,
  Toggle,
  ToggleGroup,
} from "nsh/base";
import {
  APPLE_KIND_CHOICES,
  BATTLE_PROFILE_LABELS,
  PRESET_LABELS,
  STRATEGY_LABELS,
  type MockTaskMeta,
} from "../mockData";
import {
  appendLog,
  currentTask,
  currentTaskOpts,
  isRunning,
  resetTaskOptions,
  setTaskOption,
  startTask,
  status,
  stopTask,
  backendBaseUrl,
  backendToken,
  servantCardStages,
  setServantCardStage,
} from "../store";
import { catalogImageUrl, fetchServantCatalog } from "../api";
import { pushToast } from "../toast";
import type { OptionDef, ServantCatalogItem } from "../types";
import { nextServantCardStage, resolveServantCardStage, servantCardStageLabel, starText } from "./formationShared";
import { OptionField } from "./OptionField";
import {
  FormationSettingsBlock,
  hasFormationOptions,
} from "./FormationSettingsBlock";
import { FlowFarmForm } from "./FlowFarmForm";
import { QuestTargetControl } from "./QuestTargetPicker";
import {
  ActionButton,
  CenteredDialog,
  FieldInput,
  GROUP_CARD_CLASS,
  ROW_DIVIDER_CLASS,
  SafeImage,
  SectionBlock,
  SegmentedRow,
  SelectBox,
  SettingRow,
  StatusBadge,
  SwitchRow,
} from "./ui";

function GenericTaskOptions(props: {
  task: MockTaskMeta;
  options: OptionDef[];
  opts: () => Record<string, string>;
  disabled: () => boolean;
}) {
  const advancedOpen = signal<string[]>([]);
  const grouped = () => {
    const map = new Map<string, OptionDef[]>();
    for (const o of props.options) {
      if (o.advanced) continue;
      const sec = o.section?.trim() || "参数配置";
      const arr = map.get(sec) ?? [];
      arr.push(o);
      map.set(sec, arr);
    }
    return Array.from(map.entries()).map(([name, opts]) => ({ name, opts }));
  };
  const advancedOptions = () => props.options.filter((o) => o.advanced);
  const advancedModifiedCount = () =>
    advancedOptions().filter(
      (o) => (props.opts()[o.key] ?? o.default ?? "") !== (o.default ?? ""),
    ).length;

  return (
    <View class="gap-3">
      <Each of={grouped()} key={(s) => s.name}>
        {(sec) => (
          <SectionBlock>
            <Text class="px-0.5 text-[12px] leading-[16px] font-normal text-muted-foreground">
              {sec().name}
            </Text>
            <View class={GROUP_CARD_CLASS}>
              <Each of={sec().opts} key={(o) => o.key}>
                {(opt, idx) => (
                  <OptionField
                    taskId={props.task.id}
                    opt={opt()}
                    grouped
                    divider={idx() > 0}
                    value={props.opts()[opt().key] ?? opt().default ?? ""}
                    disabled={props.disabled()}
                  />
                )}
              </Each>
            </View>
          </SectionBlock>
        )}
      </Each>
      <If when={advancedOptions().length > 0}>
        <Accordion
          value={advancedOpen()}
          onChange={(e) => advancedOpen.set(e.value)}
        >
          <AccordionItem value="advanced" class={GROUP_CARD_CLASS}>
            <AccordionHeader level={3}>
              <AccordionTrigger class="w-full min-h-[38px] px-3.5 py-1.5 bg-transparent hover:bg-black/[0.025] dark:hover:bg-white/[0.04] flex-row items-center justify-between transition-colors">
                <View class="flex-row items-center gap-2">
                  <Text class="text-[13px] leading-[18px] font-medium text-foreground">
                    高级配置（{advancedOptions().length} 项）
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
                  <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                    {advancedOpen().includes("advanced") ? "收起" : "展开"}
                  </Text>
                  <Text
                    class={`text-[12px] leading-[16px] text-muted-foreground transition-transform duration-150 ${
                      advancedOpen().includes("advanced") ? "rotate-180" : "rotate-0"
                    }`}
                  >
                    ▾
                  </Text>
                </View>
              </AccordionTrigger>
            </AccordionHeader>
            <AccordionPanel reveal>
              <View class={ROW_DIVIDER_CLASS}>
                <Each of={advancedOptions()} key={(o) => o.key}>
                  {(opt, idx) => (
                    <OptionField
                      taskId={props.task.id}
                      opt={opt()}
                      grouped
                      divider={idx() > 0}
                      value={props.opts()[opt().key] ?? opt().default ?? ""}
                      disabled={props.disabled()}
                    />
                  )}
                </Each>
              </View>
            </AccordionPanel>
          </AccordionItem>
        </Accordion>
      </If>
    </View>
  );
}

function FarmForm(props: {
  task: MockTaskMeta;
  opts: () => Record<string, string>;
  disabled: () => boolean;
}) {
  const advancedOpen = signal<string[]>([]);
  const byKey = (k: string) => props.task.options?.find((o) => o.key === k);
  const val = (k: string) => props.opts()[k] ?? byKey(k)?.default ?? "";

  const advancedCount = () => {
    let n = 0;
    if (val("plan").trim()) n += 1;
    if (val("support").trim()) n += 1;
    if (val("strategy") === "classic" && val("skills").trim()) n += 1;
    return n;
  };

  async function pickPlanFile() {
    try {
      const files = await Picker.pickFiles({
        filters: [{ name: "JSON", extensions: ["json"] }],
      });
      if (files.length > 0) {
        setTaskOption("farm", "plan", files[0].name);
        appendLog("info", `已选定自定义打法文件：${files[0].name}`);
        pushToast(`已选定打法文件：${files[0].name}`, "ok", { id: "plan-pick" });
      }
    } catch {
      appendLog("warn", "文件选择器当前不可用，请直接填写文件路径");
      pushToast("文件选择器不可用，请直接输入路径", "warn", { id: "plan-pick" });
    }
  }

  const timesOpt = byKey("times");
  const strategyOpt = byKey("strategy");
  const profileOpt = byKey("battle_profile");
  const presetOpt = byKey("preset");
  const applesOpt = byKey("apples");
  const maxTurnOpt = byKey("max_turn");
  const settleOpt = byKey("settle_ms");
  const supportOpt = byKey("support");
  const skillsOpt = byKey("skills");
  const planOpt = byKey("plan");

  return (
    <View class="gap-3">
      <SectionBlock>
        <Text class="px-0.5 text-[12px] leading-[16px] font-normal text-muted-foreground">
          基础战斗
        </Text>
        <View class={GROUP_CARD_CLASS}>
          {timesOpt ? (
            <OptionField
              taskId="farm"
              opt={timesOpt}
              grouped
              value={val("times")}
              disabled={props.disabled()}
            />
          ) : null}

          <SettingRow
            label="关卡目标"
            subtitle="默认刷当前页面第一个，不滑动列表；指定关卡自动导航请用「常用 → 自动刷本」"
            grouped
            divider={Boolean(timesOpt)}
          >
            <StatusBadge text="当前页面第一个" tone="ok" class="px-2 py-0.5" />
          </SettingRow>

          {strategyOpt ? (
            <OptionField
              taskId="farm"
              opt={strategyOpt}
              grouped
              divider
              value={val("strategy")}
              disabled={props.disabled()}
            />
          ) : null}

          {profileOpt ? (
            <OptionField
              taskId="farm"
              opt={profileOpt}
              grouped
              divider
              value={val("battle_profile")}
              disabled={props.disabled()}
            />
          ) : null}

          {presetOpt ? (
            <OptionField
              taskId="farm"
              opt={presetOpt}
              grouped
              divider
              value={val("preset")}
              disabled={props.disabled()}
            />
          ) : null}
        </View>
      </SectionBlock>

      <SectionBlock>
        <Text class="px-0.5 text-[12px] leading-[16px] font-normal text-muted-foreground">
          编队设置
        </Text>
        <FormationSettingsBlock
          taskId="farm"
          opts={props.opts}
          disabled={props.disabled}
        />
      </SectionBlock>

      <SectionBlock>
        <Text class="px-0.5 text-[12px] leading-[16px] font-normal text-muted-foreground">
          体力与结算
        </Text>
        <View class={GROUP_CARD_CLASS}>
          {applesOpt ? (
            <OptionField
              taskId="farm"
              opt={applesOpt}
              grouped
              placeholder="0 = 不吃苹果"
              value={val("apples")}
              disabled={props.disabled()}
            />
          ) : null}

          <SettingRow
            label="苹果种类"
            tooltip="体力不足时优先使用的苹果档位"
            grouped
            divider={Boolean(applesOpt)}
            controlWidth="w-[196px]"
          >
            <SelectBox
              testID="opt-farm-apple_kind"
              accessibilityLabel="苹果种类"
              items={APPLE_KIND_CHOICES}
              value={val("apple_kind")}
              disabled={props.disabled()}
              triggerClass="h-[30px]"
              onChange={(v) => setTaskOption("farm", "apple_kind", v)}
            />
          </SettingRow>

          {maxTurnOpt ? (
            <OptionField
              taskId="farm"
              opt={maxTurnOpt}
              grouped
              divider
              value={val("max_turn")}
              disabled={props.disabled()}
            />
          ) : null}

          {settleOpt ? (
            <OptionField
              taskId="farm"
              opt={settleOpt}
              label="结算等待 (ms)"
              grouped
              divider
              value={val("settle_ms")}
              disabled={props.disabled()}
            />
          ) : null}

          <SwitchRow
            testID="opt-farm-auto_formation"
            label="自动编队"
            tooltip="开启后进本前自动检查并调整出战编队"
            grouped
            divider
            checked={val("auto_formation") === "1" || val("auto_formation") === "true"}
            disabled={props.disabled()}
            onChange={(c) => setTaskOption("farm", "auto_formation", c ? "1" : "0")}
          />
        </View>
      </SectionBlock>

      <Accordion
        value={advancedOpen()}
        onChange={(e) => advancedOpen.set(e.value)}
      >
        <AccordionItem value="advanced" class={GROUP_CARD_CLASS}>
          <AccordionHeader level={3}>
            <AccordionTrigger class="w-full min-h-[38px] px-3.5 py-1.5 bg-transparent hover:bg-black/[0.025] dark:hover:bg-white/[0.04] flex-row items-center justify-between transition-colors">
              <View class="flex-row items-center gap-2">
                <Text class="text-[13px] leading-[18px] font-medium text-foreground">
                  高级配置（自定义打法 / 助战 / 技能）
                </Text>
                <If when={advancedCount() > 0}>
                  <StatusBadge text={`已填 ${advancedCount()} 项`} tone="info" class="px-1.5 py-0" />
                </If>
              </View>
              <View class="flex-row items-center gap-1">
                <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
                  {advancedOpen().includes("advanced") ? "收起" : "展开"}
                </Text>
                <Text
                  class={`text-[12px] leading-[16px] text-muted-foreground transition-transform duration-150 ${
                    advancedOpen().includes("advanced") ? "rotate-180" : "rotate-0"
                  }`}
                >
                  ▾
                </Text>
              </View>
            </AccordionTrigger>
          </AccordionHeader>
          <AccordionPanel reveal>
            <View class={ROW_DIVIDER_CLASS}>
              <If when={Boolean(planOpt)}>
                <View tooltip={planOpt!.help} class="px-3.5 py-2.5 gap-1.5">
                  <Text class="text-[13px] leading-[18px] font-medium text-foreground">
                    {planOpt!.label}
                  </Text>
                  <View class="flex-row items-center gap-1.5">
                    <View class="flex-1">
                      <FieldInput
                        testID="opt-farm-plan"
                        value={val("plan")}
                        monospace
                        placeholder="留空走全自动（优先于打法预设）"
                        disabled={props.disabled()}
                        onChange={(v) => setTaskOption("farm", "plan", v)}
                      />
                    </View>
                    <ActionButton
                      label="选文件"
                      size="xs"
                      variant="secondary"
                      disabled={props.disabled()}
                      onPress={() => void pickPlanFile()}
                    />
                  </View>
                </View>
              </If>

              {supportOpt ? (
                <OptionField
                  taskId="farm"
                  opt={supportOpt}
                  grouped
                  divider={Boolean(planOpt)}
                  value={val("support")}
                  disabled={props.disabled()}
                />
              ) : null}

              <If when={Boolean(skillsOpt) && val("strategy") === "classic"}>
                <OptionField
                  taskId="farm"
                  opt={skillsOpt!}
                  grouped
                  divider={Boolean(planOpt) || Boolean(supportOpt)}
                  placeholder='{"skillInfo":[[[2,1,0,5]]],"masterSkill":[[0,0,0,7]],"houguInfo":[[2,1]],"friendSkill":[[0,0,0,7]],"friendHougu":[2,1]}'
                  value={val("skills")}
                  disabled={props.disabled()}
                />
              </If>
            </View>
          </AccordionPanel>
        </AccordionItem>
      </Accordion>
    </View>
  );
}

function MailForm(props: {
  task: MockTaskMeta;
  opts: () => Record<string, string>;
  disabled: () => boolean;
}) {
  const byKey = (k: string) => props.task.options?.find((o) => o.key === k);
  const val = (k: string) => props.opts()[k] ?? byKey(k)?.default ?? "";
  const mode = byKey("mode");
  const maxStack = byKey("max_stack");
  const maxSelect = byKey("max_select");
  const star5 = byKey("star5");
  const star4 = byKey("star4");
  const star3 = byKey("star3");
  const scrolls = byKey("scrolls_per_batch");
  const batches = byKey("max_batches");

  return (
    <View class="gap-3">
      <SectionBlock>
        <Text class="px-0.5 text-[12px] leading-[16px] font-normal text-muted-foreground">
          领取规则
        </Text>
        <View class={GROUP_CARD_CLASS}>
          {mode ? (
            <SegmentedRow
              testID="opt-mail-mode"
              label="领取模式"
              tooltip={mode.help}
              grouped
              items={[
                { value: "stack", label: "按堆叠" },
                { value: "all", label: "全部" },
              ]}
              value={val("mode")}
              disabled={props.disabled()}
              onChange={(v) => setTaskOption("mail", "mode", v)}
            />
          ) : null}
          {maxStack ? (
            <OptionField
              taskId="mail"
              opt={maxStack}
              label="领取堆叠上限"
              grouped
              divider={Boolean(mode)}
              value={val("max_stack")}
              disabled={props.disabled()}
            />
          ) : null}
          {maxSelect ? (
            <OptionField
              taskId="mail"
              opt={maxSelect}
              grouped
              divider={Boolean(mode) || Boolean(maxStack)}
              value={val("max_select")}
              disabled={props.disabled()}
            />
          ) : null}
        </View>
      </SectionBlock>

      <SectionBlock>
        <Text class="px-0.5 text-[12px] leading-[16px] font-normal text-muted-foreground">
          狗粮星级筛选
        </Text>
        <View class={GROUP_CARD_CLASS}>
          {star5 ? (
            <OptionField
              taskId="mail"
              opt={star5}
              grouped
              value={val("star5")}
              disabled={props.disabled()}
            />
          ) : null}
          {star4 ? (
            <OptionField
              taskId="mail"
              opt={star4}
              grouped
              divider={Boolean(star5)}
              value={val("star4")}
              disabled={props.disabled()}
            />
          ) : null}
          {star3 ? (
            <OptionField
              taskId="mail"
              opt={star3}
              grouped
              divider={Boolean(star5) || Boolean(star4)}
              value={val("star3")}
              disabled={props.disabled()}
            />
          ) : null}
        </View>
      </SectionBlock>

      <SectionBlock>
        <Text class="px-0.5 text-[12px] leading-[16px] font-normal text-muted-foreground">
          翻页上限
        </Text>
        <View class={GROUP_CARD_CLASS}>
          {scrolls ? (
            <OptionField
              taskId="mail"
              opt={scrolls}
              grouped
              value={val("scrolls_per_batch")}
              disabled={props.disabled()}
            />
          ) : null}
          {batches ? (
            <OptionField
              taskId="mail"
              opt={batches}
              grouped
              divider={Boolean(scrolls)}
              value={val("max_batches")}
              disabled={props.disabled()}
            />
          ) : null}
        </View>
      </SectionBlock>
    </View>
  );
}

function DailyForm(props: {
  task: MockTaskMeta;
  opts: () => Record<string, string>;
  disabled: () => boolean;
}) {
  const byKey = (k: string) => props.task.options?.find((o) => o.key === k);
  const val = (k: string) => props.opts()[k] ?? byKey(k)?.default ?? "";
  const steps = byKey("steps");
  const config = byKey("config");
  const paid = byKey("paid");
  const battleTimes = byKey("battle_times");
  const maxTurn = byKey("max_turn");
  const pkg = byKey("pkg");
  const timeoutMs = byKey("timeout_ms");

  const activeSteps = () =>
    val("steps")
      .split(",")
      .map((s) => s.trim())
      .filter(Boolean);

  function toggleStepChip(stepId: string) {
    const cur = activeSteps();
    const next = cur.includes(stepId)
      ? cur.filter((x) => x !== stepId)
      : [...cur, stepId];
    setTaskOption("daily", "steps", next.join(","));
  }

  return (
    <View class="gap-3">
      <SectionBlock>
        <Text class="px-0.5 text-[12px] leading-[16px] font-normal text-muted-foreground">
          执行步骤与安全
        </Text>
        <View class={GROUP_CARD_CLASS}>
          <View class="px-3.5 py-2.5">
            <ToggleGroup
              axis="horizontal"
              disabled={props.disabled()}
              class="flex-row flex-wrap gap-1.5"
            >
              <Each
                of={[
                  { id: "login", label: "登录" },
                  { id: "daily-fp", label: "免费友情10连" },
                  { id: "daily-permanent", label: "常驻每日1抽" },
                  { id: "daily-story", label: "每日1石" },
                ]}
                key={(st) => st.id}
              >
                {(st) => {
                  const on = () => activeSteps().includes(st().id);
                  return (
                    <Toggle
                      pressed={on()}
                      disabled={props.disabled()}
                      onChange={() => toggleStepChip(st().id)}
                      class="group h-[26px] px-2.5 rounded-[6px] border border-black/[0.08] dark:border-white/[0.12] bg-white/75 dark:bg-white/[0.06] aria-pressed:bg-primary aria-pressed:border-primary items-center justify-center transition-colors disabled:opacity-40"
                    >
                      <Text class="text-[12px] leading-[16px] font-normal text-foreground group-aria-pressed:font-medium group-aria-pressed:text-primary-foreground">
                        {`${on() ? "✓ " : ""}${st().label}`}
                      </Text>
                    </Toggle>
                  );
                }}
              </Each>
            </ToggleGroup>
          </View>

          {steps ? (
            <OptionField
              taskId="daily"
              opt={steps}
              label="步骤列表"
              grouped
              divider
              controlWidth="w-[184px]"
              value={val("steps")}
              disabled={props.disabled()}
            />
          ) : null}

          {paid ? (
            <SegmentedRow
              testID="opt-daily-paid"
              label="有偿每日1抽"
              tooltip={paid.help}
              grouped
              divider
              items={[
                { value: "false", label: "关闭" },
                { value: "true", label: "消耗1石" },
              ]}
              value={val("paid")}
              disabled={props.disabled()}
              onChange={(v) => setTaskOption("daily", "paid", v)}
            />
          ) : null}

          <If when={val("paid") === "true"}>
            <View class={`px-3.5 py-2 bg-[#FEE2E2]/80 dark:bg-[#3F1919] ${ROW_DIVIDER_CLASS}`}>
              <Text class="text-[12px] leading-[16px] font-normal text-[#B91C1C] dark:text-[#FCA5A5]">
                已开启「每日1石」，执行将消耗 1 个有偿圣晶石
              </Text>
            </View>
          </If>

          {config ? (
            <OptionField
              taskId="daily"
              opt={config}
              label="日常清单路径"
              placeholder="留空使用内置清单"
              grouped
              divider
              controlWidth="w-[192px]"
              value={val("config")}
              disabled={props.disabled()}
            />
          ) : null}
        </View>
      </SectionBlock>

      <SectionBlock>
        <Text class="px-0.5 text-[12px] leading-[16px] font-normal text-muted-foreground">
          战斗与登录参数
        </Text>
        <View class={GROUP_CARD_CLASS}>
          {battleTimes ? (
            <OptionField
              taskId="daily"
              opt={battleTimes}
              label="日常战斗次数"
              placeholder="0 = 不刷"
              grouped
              value={val("battle_times")}
              disabled={props.disabled()}
            />
          ) : null}
          {maxTurn ? (
            <OptionField
              taskId="daily"
              opt={maxTurn}
              grouped
              divider={Boolean(battleTimes)}
              value={val("max_turn")}
              disabled={props.disabled()}
            />
          ) : null}
          {pkg ? (
            <OptionField
              taskId="daily"
              opt={pkg}
              grouped
              divider={Boolean(battleTimes) || Boolean(maxTurn)}
              value={val("pkg")}
              disabled={props.disabled()}
            />
          ) : null}
          {timeoutMs ? (
            <OptionField
              taskId="daily"
              opt={timeoutMs}
              label="超时 (ms)"
              grouped
              divider={Boolean(battleTimes) || Boolean(maxTurn) || Boolean(pkg)}
              value={val("timeout_ms")}
              disabled={props.disabled()}
            />
          ) : null}
        </View>
      </SectionBlock>

      <SectionBlock>
        <Text class="px-0.5 text-[12px] leading-[16px] font-normal text-muted-foreground">
          编队设置
        </Text>
        <FormationSettingsBlock
          taskId="daily"
          opts={props.opts}
          disabled={props.disabled}
        />
      </SectionBlock>
    </View>
  );
}


const ENHANCE_CLASS_LABELS: Record<string, string> = {
  saber: "剑", archer: "弓", lancer: "枪", rider: "骑", caster: "术", assassin: "杀",
  berserker: "狂", shielder: "盾", ruler: "尺", avenger: "仇", moonCancer: "月",
  alterEgo: "他", foreigner: "降", pretender: "伪", beast: "兽",
};

function rarityCapLevel(rarity: number): string {
  switch (rarity) {
    case 0: return "60";
    case 1: return "65";
    case 2: return "70";
    case 5: return "90";
    default: return "80";
  }
}

/** 强化从者选人：弹框选人（脸图网格 + 点选看立绘预览），确认后自动填满级目标。 */
function EnhanceServantPicker(props: { taskId: string; disabled: () => boolean }) {
  const catalog = signal<ServantCatalogItem[]>([]);
  const query = signal("");
  const raritySel = signal("all");
  const classSel = signal("all");
  const ownedSel = signal("all");
  const open = signal(false);
  const previewId = signal("");
  const loadState = signal<"idle" | "loading" | "error" | "done">("idle");
  effect(() => {
    if (loadState() !== "idle") return;
    loadState.set("loading");
    fetchServantCatalog(backendBaseUrl(), backendToken() || undefined)
      .then((v) => {
        catalog.set(Array.isArray(v) ? v : []);
        loadState.set("done");
      })
      .catch(() => loadState.set("error"));
  });
  const selectedId = () => currentTaskOpts()["servant_id"] ?? "";
  const selectedItem = () => catalog().find((s) => s.id === selectedId());
  const metaOf = (s: ServantCatalogItem) =>
    (ENHANCE_CLASS_LABELS[s.class] ?? s.class) +
    " · #" +
    s.collection_no +
    " · " +
    starText(s.rarity);
  const classOptions = () => {
    const keys = Array.from(new Set(catalog().map((s) => s.class))).sort();
    return [
      { value: "all", title: "全部职介" },
      ...keys.map((c) => ({ value: c, title: ENHANCE_CLASS_LABELS[c] ?? c })),
    ];
  };
  const filtered = () => {
    const q = query().trim().toLowerCase();
    return catalog()
      .filter(
        (s) =>
          (raritySel() === "all" || s.rarity === Number(raritySel())) &&
          (classSel() === "all" || s.class === classSel()) &&
          (ownedSel() === "all" || (ownedSel() === "owned" ? s.owned : !s.owned)) &&
          (q === "" ||
            s.name.toLowerCase().includes(q) ||
            s.id.includes(q) ||
            String(s.collection_no) === q),
      )
      .slice(0, 96);
  };
  const preview = () =>
    catalog().find((s) => s.id === previewId()) ?? selectedItem() ?? filtered()[0];
  const faceUrl = (s: ServantCatalogItem) =>
    catalogImageUrl(backendBaseUrl(), "servant", s.id);
  const cardUrl = (s: ServantCatalogItem) =>
    catalogImageUrl(
      backendBaseUrl(),
      "servant_card",
      s.id,
      resolveServantCardStage(s.id, s.cards, servantCardStages()[s.id]),
    );
  const selFace = () => {
    const it = selectedItem();
    return it?.image ? faceUrl(it) : "";
  };
  const selCard = () => {
    const it = selectedItem();
    return it ? cardUrl(it) : "";
  };
  const selStageInfo = () => {
    const it = selectedItem();
    if (!it) return null;
    const cards = it.cards ?? [];
    const cur = resolveServantCardStage(it.id, cards, servantCardStages()[it.id]) || `f_${it.id}0`;
    return servantCardStageLabel(it.id, cur, cards, it.costume_names);
  };
  const selHasMultiStage = () => {
    const it = selectedItem();
    return Boolean(it && (it.cards?.length ?? 0) > 1);
  };
  const cycleSelStage = () => {
    const it = selectedItem();
    if (!it || (it.cards?.length ?? 0) <= 1) return;
    setServantCardStage(it.id, nextServantCardStage(it.id, it.cards, servantCardStages()[it.id]));
  };
  const selMeta = () => {
    const it = selectedItem();
    return it ? metaOf(it) : "点击选择要强化的从者";
  };
  const previewFace = () => {
    const p = preview();
    return p?.image ? faceUrl(p) : "";
  };
  const previewCard = () => {
    const p = preview();
    return p ? cardUrl(p) : "";
  };
  const previewMeta = () => {
    const p = preview();
    return p ? metaOf(p) : "";
  };
  const pick = (s: ServantCatalogItem) => {
    setTaskOption(props.taskId, "servant_id", s.id);
    if (props.taskId !== "flow:servant_skill") {
      setTaskOption(props.taskId, "target_level", rarityCapLevel(s.rarity));
    }
    open.set(false);
    query.set("");
  };
  const openPicker = () => {
    previewId.set(selectedId());
    open.set(true);
  };
  return (
    <SectionBlock>
      <View class="flex-row items-center justify-between gap-2">
        <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">从者选择</Text>
        <Text class="text-[12px] leading-[16px] text-muted-foreground" style={{ numberOfLines: 1 }}>
          {selectedItem()
            ? selectedItem()?.name + "（ID " + selectedId() + "）"
            : selectedId()
              ? "ID " + selectedId()
              : "未选择"}
        </Text>
      </View>
      <If when={catalog().length > 0}>
        <View class={`w-full h-[147px] flex-row items-stretch overflow-hidden ${GROUP_CARD_CLASS}`}>
          <View class="relative w-[104px] h-[147px] shrink-0 border-r border-black/[0.06] dark:border-white/[0.08] bg-black/[0.025] dark:bg-white/[0.03]">
            <Button
              testID="enhance-servant-card-btn"
              accessibilityLabel="打开从者选择器"
              disabled={props.disabled()}
              onPress={openPicker}
              class="w-full h-full overflow-hidden disabled:opacity-100"
            >
              <If
                when={Boolean(selectedItem())}
                else={
                  <View class="w-full h-full items-center justify-center gap-1 px-2">
                    <Text class="text-[18px] leading-[22px] text-muted-foreground">+</Text>
                    <Text class="text-[11px] leading-[14px] text-muted-foreground text-center">
                      选择从者
                    </Text>
                  </View>
                }
              >
                <SafeImage
                  src={selCard()}
                  fallbackSrc={selFace()}
                  label={selectedItem()?.name ?? "未选"}
                  objectFit="cover"
                  objectPosition="50% 50%"
                  class="w-full h-full"
                />
              </If>
            </Button>
            <If when={selHasMultiStage()}>
              <Button
                testID="enhance-servant-stage-btn"
                accessibilityLabel="切换展示卡面"
                tooltip={selStageInfo() ? `点击切换展示卡面（当前：${selStageInfo()!.full}，仅影响界面显示）` : undefined}
                onPress={cycleSelStage}
                class="absolute right-1 bottom-1 h-[18px] px-1.5 rounded-full bg-black/55 hover:bg-black/75 active:scale-[0.96] border border-white/25 items-center justify-center transition-all duration-150"
              >
                <Text class="text-[10px] leading-[12px] font-medium text-white">
                  {selStageInfo()?.short ?? ""}
                </Text>
              </Button>
            </If>
          </View>
          <Button
            testID="enhance-servant-open"
            accessibilityLabel="打开从者选择器"
            disabled={props.disabled()}
            onPress={openPicker}
            class="flex-1 min-w-0 h-full px-3.5 py-3 flex-col items-stretch justify-between hover:bg-white/85 dark:hover:bg-white/[0.06] transition-colors"
          >
            <View class="gap-1.5 min-w-0">
              <Text
                class="text-[15px] leading-[21px] font-semibold text-foreground text-left"
                style={{ numberOfLines: 2 }}
              >
                {selectedItem()?.name ?? (selectedId() ? "ID " + selectedId() : "未选择目标从者")}
              </Text>
              <If
                when={Boolean(selectedItem())}
                else={
                  <Text class="text-[12px] leading-[17px] text-muted-foreground text-left">
                    {selMeta()}
                  </Text>
                }
              >
                <View class="flex-row items-center gap-1.5 flex-wrap">
                  <Text class="text-[12px] leading-[16px] text-[#B45309] dark:text-[#FCD34D]">
                    {selectedItem()!.rarity > 0 ? starText(selectedItem()!.rarity) : "0★"}
                  </Text>
                  <StatusBadge
                    text={ENHANCE_CLASS_LABELS[selectedItem()!.class] ?? selectedItem()!.class}
                    tone="neutral"
                    class="px-1.5 py-0"
                  />
                  <StatusBadge
                    text={selectedItem()!.owned ? "已拥有" : "未拥有"}
                    tone={selectedItem()!.owned ? "ok" : "neutral"}
                    class="px-1.5 py-0"
                  />
                </View>
                <Text
                  class="text-[12px] leading-[16px] text-muted-foreground text-left"
                  style={{ fontVariant: ["tabular-nums"], numberOfLines: 1 }}
                >
                  {`No.${selectedItem()!.collection_no} · ID ${selectedItem()!.id}`}
                </Text>
                <If when={Boolean(selStageInfo())}>
                  <Text
                    class="text-[12px] leading-[16px] text-muted-foreground text-left"
                    style={{ numberOfLines: 1 }}
                  >
                    {`展示卡面：${selStageInfo()!.full}`}
                  </Text>
                </If>
              </If>
            </View>
            <View class="flex-row items-center justify-between gap-2 pt-1.5 border-t border-black/[0.055] dark:border-white/[0.07]">
              <Text class="text-[11px] leading-[14px] text-muted-foreground">
                {selectedItem() ? (selHasMultiStage() ? "点击左侧角标切换阶段" : "单阶段卡面") : "从图鉴选择"}
              </Text>
              <Text class="text-[12px] leading-[16px] font-medium text-primary shrink-0">
                {selectedItem() ? "更换 ›" : "选择 ›"}
              </Text>
            </View>
          </Button>
        </View>
      </If>
      <CenteredDialog
        open={open()}
        onOpenChange={(e) => {
          if (!e.open) open.set(false);
        }}
        testID="enhance-servant-dialog"
        panelTestID="enhance-servant-panel"
        accessibilityLabel="选择从者"
        class="w-[680px]"
      >
        <View class="flex-col gap-2 p-3">
          <View class="flex-row items-center justify-between gap-2">
            <Text class="text-[14px] leading-[20px] font-semibold text-foreground">选择强化目标从者</Text>
            <ActionButton
              testID="enhance-servant-close"
              label="关闭"
              size="xs"
              variant="ghost"
              onPress={() => open.set(false)}
            />
          </View>
          <FieldInput
            testID="enhance-servant-search"
            accessibilityLabel="搜索从者"
            value={query()}
            placeholder="搜索从者（名称 / 编号 / ID）"
            disabled={props.disabled()}
            onChange={(v) => query.set(v)}
          />
          <View class="flex-row gap-1.5">
            <SelectBox
              testID="enhance-servant-rarity"
              accessibilityLabel="星级过滤"
              items={[
                { value: "all", title: "全部星级" },
                { value: "5", title: "5星" },
                { value: "4", title: "4星" },
                { value: "3", title: "3星" },
                { value: "2", title: "2星" },
                { value: "1", title: "1星" },
                { value: "0", title: "0星" },
              ]}
              value={raritySel()}
              disabled={props.disabled()}
              onChange={(v) => raritySel.set(v)}
            />
            <SelectBox
              testID="enhance-servant-class"
              accessibilityLabel="职介过滤"
              items={classOptions()}
              value={classSel()}
              disabled={props.disabled()}
              onChange={(v) => classSel.set(v)}
            />
            <SelectBox
              testID="enhance-servant-owned"
              accessibilityLabel="拥有状态过滤"
              items={[
                { value: "all", title: "全部" },
                { value: "owned", title: "已拥有" },
                { value: "not", title: "未拥有" },
              ]}
              value={ownedSel()}
              disabled={props.disabled()}
              onChange={(v) => ownedSel.set(v)}
            />
          </View>
          <View class="flex-row gap-2">
            <Scroll
              scrollbar={false}
              class="flex-1 h-[372px] rounded-[6px] border border-border bg-card"
              contentClass="p-1.5"
            >
              <View class="flex-row flex-wrap gap-1.5">
                <Each of={filtered()} key={(s) => s.id}>
                  {(item) => {
                    const s = () => item();
                    const isPreview = () => preview()?.id === s().id;
                    const isCurrent = () => selectedId() === s().id;
                    return (
                      <Button
                        testID={"enhance-servant-" + s().id}
                        accessibilityLabel={"预览从者 " + s().name}
                        disabled={props.disabled()}
                        onPress={() => previewId.set(s().id)}
                        class={
                          "w-[76px] px-1 py-1.5 rounded-[6px] items-center gap-1 border " +
                          (isPreview()
                            ? "bg-accent border-primary/40"
                            : isCurrent()
                              ? "bg-transparent border-primary/30"
                              : "bg-transparent border-transparent")
                        }
                      >
                        <SafeImage
                          src={s().image ? faceUrl(s()) : ""}
                          label={s().name}
                          class="w-[58px] h-[58px] rounded-[6px]"
                        />
                        <Text
                          class="text-[12px] leading-[16px] font-normal text-foreground"
                          style={{ numberOfLines: 1 }}
                        >
                          {s().name}
                        </Text>
                        <Text
                          class="text-[12px] leading-[16px] text-[#C9971C] dark:text-[#F0C36A]"
                          style={{ numberOfLines: 1 }}
                        >
                          {starText(s().rarity)}
                        </Text>
                        <Text
                          class={
                            "text-[12px] leading-[16px] " +
                            (s().owned
                              ? "text-green-600 dark:text-green-400"
                              : "text-muted-foreground")
                          }
                          style={{ numberOfLines: 1 }}
                        >
                          {s().owned ? "已拥有" : "未拥有"}
                        </Text>
                      </Button>
                    );
                  }}
                </Each>
              </View>
              <If when={filtered().length === 0}>
                <View class="py-8 items-center justify-center">
                  <Text class="text-[12px] leading-[16px] text-muted-foreground">没有匹配的从者</Text>
                </View>
              </If>
            </Scroll>
            <View class="w-[188px] shrink-0 gap-1.5">
              <SafeImage
                src={previewCard()}
                fallbackSrc={previewFace()}
                label={preview()?.name ?? "?"}
                class="w-full h-[268px] rounded-[8px]"
              />
              <View class="gap-0.5">
                <Text class="text-[14px] leading-[20px] font-semibold text-foreground" style={{ numberOfLines: 1 }}>
                  {preview()?.name ?? "未选择"}
                </Text>
                <Text class="text-[12px] leading-[16px] text-muted-foreground" style={{ numberOfLines: 1 }}>
                  {previewMeta()}
                </Text>
                <Text class="text-[12px] leading-[16px] text-muted-foreground">{preview()?.id ? "ID " + preview()?.id : ""}</Text>
              </View>
              <StatusBadge
                text={preview()?.owned ? "已拥有" : "未拥有"}
                tone={preview()?.owned ? "ok" : "neutral"}
                class="px-1 py-0"
              />
              <ActionButton
                testID="enhance-servant-confirm"
                label="选择此从者"
                variant="primary"
                disabled={props.disabled() || !preview()}
                onPress={() => {
                  const p = preview();
                  if (p) pick(p);
                }}
              />
            </View>
          </View>
          <If when={catalog().length > filtered().length}>
            <Text class="text-[12px] leading-[16px] text-muted-foreground">
              仅显示前 {filtered().length} / {catalog().length} 项，输入关键词或过滤可缩小范围
            </Text>
          </If>
        </View>
      </CenteredDialog>
      <If when={catalog().length === 0}>
        <View class="flex-row items-baseline justify-between gap-2">
          <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">目标从者ID</Text>
          <Text class="text-[12px] leading-[16px] text-muted-foreground">
            {loadState() === "loading" ? "目录加载中…" : loadState() === "error" ? "目录加载失败，可手填 ID" : "手填图鉴 ID"}
          </Text>
        </View>
        <FieldInput
          testID="enhance-servant-id-manual"
          accessibilityLabel="目标从者ID"
          value={selectedId()}
          placeholder="如 1100100"
          monospace
          disabled={props.disabled()}
          onChange={(v) => setTaskOption(props.taskId, "servant_id", v)}
        />
      </If>
    </SectionBlock>
  );
}
export function TaskHeader(props: {
  showTabs?: () => boolean;
  activeTab?: () => "config" | "monitor";
  onSelectTab?: (tab: "config" | "monitor") => void;
}) {
  const task = currentTask;
  const isThisRunning = () => status().task_id === task().id;

  return (
    <View
      testID="task-header"
      class="px-4 min-h-[46px] py-1.5 border-b border-black/[0.06] dark:border-white/[0.08] flex-row items-center justify-between gap-2.5 shrink-0"
    >
      <View class="flex-1 min-w-0 flex-row items-center gap-2.5">
        <Text
          class="text-[15px] leading-[20px] font-semibold text-foreground truncate shrink"
          style={{ numberOfLines: 1 }}
        >
          {task().name}
        </Text>

        <If when={Boolean(props.showTabs?.())}>
          <View class="h-4 w-[1px] bg-black/[0.09] dark:bg-white/[0.12] shrink-0" />
          <Tabs
            orientation="horizontal"
            class="flex-row items-center p-0.5 rounded-[7px] bg-black/[0.045] dark:bg-white/[0.06] gap-0.5 shrink-0"
            indicatorClass="opacity-0"
            accessibilityLabel="工作区视图切换"
          >
            <Tab
              testID="tab-task-config"
              selected={props.activeTab?.() === "config"}
              onPress={() => props.onSelectTab?.("config")}
              class={`h-[26px] px-2.5 rounded-[5px] items-center justify-center transition-all duration-150 ${
                props.activeTab?.() === "config"
                  ? "bg-white dark:bg-white/15 border border-black/[0.06]"
                  : "bg-transparent hover:bg-white/55 dark:hover:bg-white/[0.06]"
              }`}
            >
              <Text
                class={`text-[12px] leading-[16px] ${
                  props.activeTab?.() === "config"
                    ? "font-semibold text-foreground"
                    : "font-normal text-muted-foreground"
                }`}
              >
                任务配置
              </Text>
            </Tab>
            <Tab
              testID="tab-task-monitor"
              selected={props.activeTab?.() === "monitor"}
              onPress={() => props.onSelectTab?.("monitor")}
              class={`h-[26px] px-2.5 rounded-[5px] flex-row items-center justify-center gap-1.5 transition-all duration-150 ${
                props.activeTab?.() === "monitor"
                  ? "bg-white dark:bg-white/15 border border-black/[0.06]"
                  : "bg-transparent hover:bg-white/55 dark:hover:bg-white/[0.06]"
              }`}
            >
              <Text
                class={`text-[12px] leading-[16px] ${
                  props.activeTab?.() === "monitor"
                    ? "font-semibold text-foreground"
                    : "font-normal text-muted-foreground"
                }`}
              >
                运行监控
              </Text>
              <If when={isRunning()}>
                <View class="size-1.5 rounded-full bg-[#16A34A]" />
              </If>
            </Tab>
          </Tabs>
        </If>
      </View>

      <View class="flex-row items-center gap-1.5 shrink-0">
        <ActionButton
          testID="stop-task-btn"
          label="停止任务"
          size="xs"
          variant={isRunning() ? "destructive" : "outline"}
          disabled={!isRunning()}
          onPress={() => stopTask()}
        />
        <ActionButton
          testID="start-task-btn"
          label={isThisRunning() ? "执行中…" : "▶ 开始执行"}
          size="xs"
          variant="primary"
          disabled={isRunning()}
          onPress={() => void startTask(task().id)}
        />
      </View>
    </View>
  );
}

export function TaskWorkbench(props: { hideHeader?: () => boolean } = {}) {
  const task = currentTask;
  const opts = currentTaskOpts;
  const isThisRunning = () => status().task_id === task().id;
  const hasOptions = () => (task().options?.length ?? 0) > 0;
  const isLegacyFarm = () => task().id === "farm";
  const isFlowFarm = () => task().id === "flow:farm";
  const isLegacyMail = () => task().id === "mail";
  const isLegacyDaily = () => task().id === "daily";
  const showFormationBlock = () =>
    !isLegacyFarm() && !isFlowFarm() &&
    !isLegacyDaily() &&
    hasFormationOptions({ options: task().options });
  const showQuestTargetPicker = () =>
    !isFlowFarm() && task().id === "flow:farm" &&
    (task().options ?? []).some((o) => o.key === "quest_mode");
  const showServantPicker = () =>
    ["enhance", "flow:servant_enhance", "flow:servant_skill"].includes(task().id) &&
    (task().options ?? []).some((o) => o.key === "servant_id") &&
    !(task().id === "enhance" && (opts()["servant_mode"] ?? "link") === "current");
  const genericOptions = () =>
    (task().options ?? []).filter(
      (o) =>
        !(
          showFormationBlock() &&
          (o.key === "formation_mode" ||
            o.key === "formation_id" ||
            o.key === "formation_fallback_auto" ||
            o.key === "formation_fallback_builtin")
        ) &&
        !(
          showQuestTargetPicker() &&
          (o.key === "quest_mode" ||
            o.key === "war_id" ||
            o.key === "spot_id" ||
            o.key === "quest_id" ||
            o.key === "spot_name" ||
            o.key === "quest_name")
        ) &&
        !(showServantPicker() && o.key === "servant_id"),
    );

  const TaskSceneBody = (p: { children?: JSX.Element }) => {
    const contentMotion = createMotion({ enter: "fadeIn", duration: 160 });
    return (
      <View style={contentMotion.style} class="flex-1 min-h-0 flex-col">
        {p.children}
      </View>
    );
  };

  return (
    <View testID="task-workbench" class="flex-1 h-full bg-transparent flex-col overflow-hidden">
      <Each of={[task().id]} key={(id) => id}>
        {() => (
      <TaskSceneBody>
      <If when={!props.hideHeader?.()}>
        <TaskHeader />
      </If>

      <If when={Boolean(task().hint) && !isFlowFarm()}>
        <View class="px-4 pt-2 pb-1 shrink-0">
          <View class="px-2.5 py-1.5 rounded-[6px] bg-[#FEF3C7]">
            <Text class="text-[12px] leading-[16px] font-normal text-[#9A5B13]">
              {task().hint}
            </Text>
          </View>
        </View>
      </If>

      {/* 可滚动参数区（紧凑纯白卡片行，~38–40px 高度，留出清晰间距） */}
      <Scroll scrollbar={false} class="flex-1" contentClass="px-4 pt-2.5 pb-4 gap-3">
        <If when={Boolean(task().description)}>
          <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
            {task().description}
          </Text>
        </If>
        <If when={isLegacyFarm()}>
          <FarmForm task={task()} opts={opts} disabled={isRunning} />
        </If>
        <If when={isFlowFarm()}>
          <FlowFarmForm task={task()} opts={opts} disabled={isRunning} />
        </If>

        <If when={isLegacyMail()}>
          <MailForm task={task()} opts={opts} disabled={isRunning} />
        </If>

        <If when={isLegacyDaily()}>
          <DailyForm task={task()} opts={opts} disabled={isRunning} />
        </If>

        <If when={showQuestTargetPicker()}>
          <QuestTargetControl
            taskId={task().id}
            opts={opts}
            disabled={isRunning}
          />
        </If>

        <If when={showFormationBlock()}>
          <SectionBlock>
            <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
              编队设置
            </Text>
            <FormationSettingsBlock
              taskId={task().id}
              options={task().options}
              opts={opts}
              disabled={isRunning}
            />
          </SectionBlock>
        </If>

        <If when={showServantPicker()}>
          <EnhanceServantPicker taskId={task().id} disabled={isRunning} />
        </If>

        <If
          when={
            !isLegacyFarm() && !isFlowFarm() &&
            !isLegacyMail() &&
            !isLegacyDaily() &&
            genericOptions().length > 0
          }
        >
          <GenericTaskOptions
            task={task()}
            options={genericOptions()}
            opts={opts}
            disabled={isRunning}
          />
        </If>

        <If when={!hasOptions()}>
          <View class={`px-3.5 py-3 gap-1.5 ${GROUP_CARD_CLASS}`}>
            <Text class="text-[14px] leading-[20px] font-normal text-foreground">
              免配置任务
            </Text>
            <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
              确保设备就绪并进入对应界面后，点击右上角「开始执行」即可。
            </Text>
          </View>
        </If>

        <If when={hasOptions()}>
          <View class="flex-row items-center justify-end pt-1">
            <ActionButton
              testID="reset-task-opts-btn"
              label="恢复默认参数"
              size="xs"
              variant="ghost"
              disabled={isRunning()}
              onPress={() => resetTaskOptions(task().id)}
            />
          </View>
        </If>
      </Scroll>
      </TaskSceneBody>
        )}
      </Each>
    </View>
  );
}
