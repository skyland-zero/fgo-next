import { createMotion, Easing, effect, Picker, Scroll, signal, Text, View } from "nsh";
import {
  Accordion,
  AccordionHeader,
  AccordionItem,
  AccordionPanel,
  AccordionTrigger,
  Progress,
  Button,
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
  taskProgressRatio,
  backendBaseUrl,
  backendToken,
} from "../store";
import { catalogImageUrl, fetchServantCatalog } from "../api";
import type { OptionDef, ServantCatalogItem } from "../types";
import { starText } from "./formationShared";
import {
  FormationSettingsBlock,
  isFormationTask,
} from "./FormationSettingsBlock";
import {
  ActionButton,
  CenteredDialog,
  FieldInput,
  SafeImage,
  SectionBlock,
  SegmentedRow,
  SelectBox,
  SETTING_CARD_CLASS,
  SettingRow,
  StatusBadge,
  SwitchRow,
} from "./ui";

function OptionField(props: {
  taskId: string;
  opt: OptionDef;
  value: string;
  disabled?: boolean;
  label?: string;
  subtitle?: string;
  placeholder?: string;
  controlWidth?: string;
}) {
  const { taskId, opt } = props;
  const displayLabel = props.label ?? opt.label;
  const tip = opt.help || undefined;

  if (opt.type === "bool") {
    return (
      <SwitchRow
        testID={`opt-${taskId}-${opt.key}`}
        label={displayLabel}
        subtitle={props.subtitle}
        tooltip={tip}
        checked={props.value === "true" || props.value === "1"}
        disabled={props.disabled}
        onChange={(checked) =>
          setTaskOption(taskId, opt.key, checked ? "true" : "false")
        }
      />
    );
  }

  if (opt.type === "select" && opt.choices && opt.choices.length > 0) {
    const items = opt.choices.map((c) => {
      let title = c === "" ? "(默认 / 空)" : c;
      if (opt.key === "strategy") {
        title = STRATEGY_LABELS[c] ?? title;
      } else if (opt.key === "battle_profile") {
        title = BATTLE_PROFILE_LABELS[c] ?? title;
      } else if (opt.key === "preset") {
        title = PRESET_LABELS[c] ?? title;
      } else if (taskId === "mail" && opt.key === "mode") {
        title = c === "stack" ? "stack · 按堆叠上限领取" : "all · 一键全部领取";
      } else if (taskId === "daily" && opt.key === "paid") {
        title = c === "true" ? "开启（消耗 1 有偿石）" : "关闭（推荐）";
      }
      return { value: c, title };
    });

    return (
      <SettingRow
        label={displayLabel}
        subtitle={props.subtitle}
        tooltip={tip}
        controlWidth={props.controlWidth ?? "w-[192px]"}
      >
        <SelectBox
          testID={`opt-${taskId}-${opt.key}`}
          accessibilityLabel={displayLabel}
          items={items}
          value={props.value}
          disabled={props.disabled}
          onChange={(v) => setTaskOption(taskId, opt.key, v)}
        />
      </SettingRow>
    );
  }

  if (opt.type === "textarea") {
    return (
      <View tooltip={tip} class={`gap-1.5 ${SETTING_CARD_CLASS} py-2`}>
        <View class="flex-row items-baseline justify-between gap-2">
          <Text class="text-[12.5px] font-normal text-foreground">
            {displayLabel}
          </Text>
          <If when={Boolean(props.subtitle)}>
            <Text class="text-[11.5px] font-normal text-muted-foreground">
              {props.subtitle}
            </Text>
          </If>
        </View>
        <FieldInput
          testID={`opt-${taskId}-${opt.key}`}
          accessibilityLabel={displayLabel}
          value={props.value}
          multiline
          monospace
          placeholder={props.placeholder ?? (opt.default ? `默认 ${opt.default}` : "留空使用默认")}
          disabled={props.disabled}
          onChange={(v) => setTaskOption(taskId, opt.key, v)}
        />
      </View>
    );
  }

  return (
    <SettingRow
      label={displayLabel}
      subtitle={props.subtitle}
      tooltip={tip}
      controlWidth={
        props.controlWidth ?? (opt.type === "number" ? "w-[96px]" : "w-[172px]")
      }
    >
      <FieldInput
        testID={`opt-${taskId}-${opt.key}`}
        accessibilityLabel={displayLabel}
        value={props.value}
        numeric={opt.type === "number"}
        monospace={
          opt.key === "support" ||
          opt.key === "plan" ||
          opt.key === "config"
        }
        placeholder={props.placeholder ?? (opt.default ? `默认 ${opt.default}` : "留空使用默认")}
        disabled={props.disabled}
        onChange={(v) => setTaskOption(taskId, opt.key, v)}
      />
    </SettingRow>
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
    if (val("skills").trim()) n += 1;
    return n;
  };

  async function pickPlanFile() {
    try {
      const files = await Picker.pickFiles({
        filters: [{ name: "JSON", extensions: ["json"] }],
      });
      if (files.length > 0) {
        setTaskOption("farm", "plan", files[0].name);
        appendLog("info", `已选定 plan 文件：${files[0].name}`);
      }
    } catch {
      appendLog("warn", "文件选择器在当前环境不可用，请直接输入 plan 路径");
    }
  }

  const timesOpt = byKey("times");
  const questOpt = byKey("quest");
  const teamOpt = byKey("team");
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
    <View class="gap-4">
      {/* 1. 基础战斗（单列左文右控，充足留白） */}
      <SectionBlock>
        <Text class="text-[11.5px] font-normal text-muted-foreground">
          基础战斗
        </Text>

        {timesOpt ? (
          <OptionField
            taskId="farm"
            opt={timesOpt}
            value={val("times")}
            disabled={props.disabled()}
          />
        ) : null}

        {teamOpt ? (
          <OptionField
            taskId="farm"
            opt={teamOpt}
            label="编队编号"
            placeholder="0 = 当前编队"
            value={val("team")}
            disabled={props.disabled()}
          />
        ) : null}

        {questOpt ? (
          <OptionField
            taskId="farm"
            opt={questOpt}
            label="关卡编号"
            placeholder="如 1-0-0-0，空为手动"
            value={val("quest")}
            disabled={props.disabled()}
          />
        ) : null}

        {strategyOpt ? (
          <OptionField
            taskId="farm"
            opt={strategyOpt}
            value={val("strategy")}
            disabled={props.disabled()}
          />
        ) : null}

        {profileOpt ? (
          <OptionField
            taskId="farm"
            opt={profileOpt}
            value={val("battle_profile")}
            disabled={props.disabled()}
          />
        ) : null}

        {presetOpt ? (
          <OptionField
            taskId="farm"
            opt={presetOpt}
            value={val("preset")}
            disabled={props.disabled()}
          />
        ) : null}
      </SectionBlock>

      {/* 编队设置 */}
      <SectionBlock>
        <Text class="text-[11.5px] font-normal text-muted-foreground">
          编队设置
        </Text>
        <FormationSettingsBlock
          taskId="farm"
          opts={props.opts}
          disabled={props.disabled}
        />
      </SectionBlock>

      {/* 2. 体力与结算 */}
      <SectionBlock>
        <Text class="text-[11.5px] font-normal text-muted-foreground">
          体力与结算
        </Text>

        {applesOpt ? (
          <OptionField
            taskId="farm"
            opt={applesOpt}
            placeholder="0 = 不吃苹果"
            value={val("apples")}
            disabled={props.disabled()}
          />
        ) : null}

        <SettingRow
          label="苹果种类"
          tooltip="体力不足时优先使用的苹果档位"
          controlWidth="w-[192px]"
        >
          <SelectBox
            testID="opt-farm-apple_kind"
            accessibilityLabel="苹果种类"
            items={APPLE_KIND_CHOICES}
            value={val("apple_kind")}
            disabled={props.disabled()}
            onChange={(v) => setTaskOption("farm", "apple_kind", v)}
          />
        </SettingRow>

        {maxTurnOpt ? (
          <OptionField
            taskId="farm"
            opt={maxTurnOpt}
            value={val("max_turn")}
            disabled={props.disabled()}
          />
        ) : null}

        {settleOpt ? (
          <OptionField
            taskId="farm"
            opt={settleOpt}
            label="结算等待 (ms)"
            value={val("settle_ms")}
            disabled={props.disabled()}
          />
        ) : null}

        <SwitchRow
          testID="opt-farm-auto_formation"
          label="自动编队"
          tooltip="开启后进本前自动检查并调整出战编队（对应 auto_formation=1）"
          checked={val("auto_formation") === "1" || val("auto_formation") === "true"}
          disabled={props.disabled()}
          onChange={(c) => setTaskOption("farm", "auto_formation", c ? "1" : "0")}
        />
      </SectionBlock>

      {/* 3. 高级配置（轻量卡片折叠条） */}
      <Accordion
        value={advancedOpen()}
        onChange={(e) => advancedOpen.set(e.value)}
      >
        <AccordionItem value="advanced">
          <AccordionHeader level={3}>
            <AccordionTrigger class={`w-full min-h-[38px] hover:bg-white transition-colors duration-150 ease-out active:scale-[0.995] flex-row items-center justify-between group ${SETTING_CARD_CLASS}`}>
              <View class="flex-row items-center gap-2">
                <Text class="text-[12.5px] font-normal text-foreground">
                  高级配置（plan / 助战 / 技能）
                </Text>
                <If when={advancedCount() > 0}>
                  <StatusBadge text={`已填 ${advancedCount()} 项`} tone="info" />
                </If>
              </View>
              <View class="flex-row items-center gap-1">
                <Text class="text-[11.5px] font-normal text-muted-foreground">
                  {advancedOpen().includes("advanced") ? "收起" : "展开"}
                </Text>
                <Text
                  class={`text-[11.5px] text-muted-foreground transition-transform duration-150 ease-out ${
                    advancedOpen().includes("advanced") ? "rotate-180" : "rotate-0"
                  }`}
                >
                  ▾
                </Text>
              </View>
            </AccordionTrigger>
          </AccordionHeader>
          <AccordionPanel reveal>
            <View class="pt-1.5 gap-1.5">
              <If when={Boolean(planOpt)}>
                <View tooltip={planOpt!.help} class={`gap-1.5 ${SETTING_CARD_CLASS} py-2`}>
                  <Text class="text-[12.5px] font-normal text-foreground">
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
                  value={val("support")}
                  disabled={props.disabled()}
                />
              ) : null}

              {skillsOpt ? (
                <OptionField
                  taskId="farm"
                  opt={skillsOpt}
                  value={val("skills")}
                  disabled={props.disabled()}
                />
              ) : null}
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
    <View class="gap-3.5">
      <SectionBlock>
        <Text class="px-0.5 text-[11.5px] font-normal text-muted-foreground">
          领取规则
        </Text>
        {mode ? (
          <SegmentedRow
            testID="opt-mail-mode"
            label="领取模式"
            tooltip={mode.help}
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
            value={val("max_stack")}
            disabled={props.disabled()}
          />
        ) : null}
        {maxSelect ? (
          <OptionField
            taskId="mail"
            opt={maxSelect}
            value={val("max_select")}
            disabled={props.disabled()}
          />
        ) : null}
      </SectionBlock>

      <SectionBlock>
        <Text class="text-[11.5px] font-normal text-muted-foreground">
          狗粮星级筛选
        </Text>
        {star5 ? (
          <OptionField
            taskId="mail"
            opt={star5}
            value={val("star5")}
            disabled={props.disabled()}
          />
        ) : null}
        {star4 ? (
          <OptionField
            taskId="mail"
            opt={star4}
            value={val("star4")}
            disabled={props.disabled()}
          />
        ) : null}
        {star3 ? (
          <OptionField
            taskId="mail"
            opt={star3}
            value={val("star3")}
            disabled={props.disabled()}
          />
        ) : null}
      </SectionBlock>

      <SectionBlock>
        <Text class="text-[11.5px] font-normal text-muted-foreground">
          翻页上限
        </Text>
        {scrolls ? (
          <OptionField
            taskId="mail"
            opt={scrolls}
            value={val("scrolls_per_batch")}
            disabled={props.disabled()}
          />
        ) : null}
        {batches ? (
          <OptionField
            taskId="mail"
            opt={batches}
            value={val("max_batches")}
            disabled={props.disabled()}
          />
        ) : null}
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
    <View class="gap-4">
      <SectionBlock>
        <Text class="text-[11.5px] font-normal text-muted-foreground">
          执行步骤与安全
        </Text>

        <View class={`flex-row flex-wrap gap-1.5 py-2 ${SETTING_CARD_CLASS}`}>
          <Each
            of={[
              { id: "login", label: "登录" },
              { id: "daily-fp", label: "免费友情10连" },
              { id: "daily-permanent", label: "常驻每日1抽" },
              { id: "daily-story", label: "每日1石" },
            ]}
            key={(s) => s.id}
          >
            {(s) => {
              const on = () => activeSteps().includes(s().id);
              return (
                <ActionButton
                  label={`${on() ? "✓ " : ""}${s().label}`}
                  size="xs"
                  variant={on() ? "primary" : "secondary"}
                  disabled={props.disabled()}
                  onPress={() => toggleStepChip(s().id)}
                />
              );
            }}
          </Each>
        </View>

        {steps ? (
          <OptionField
            taskId="daily"
            opt={steps}
            label="步骤列表"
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
          <View class="px-3 py-2 rounded-[6px] bg-[#FEE2E2]">
            <Text class="text-[12px] font-normal text-[#B91C1C]">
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
            controlWidth="w-[192px]"
            value={val("config")}
            disabled={props.disabled()}
          />
        ) : null}
      </SectionBlock>

      <SectionBlock>
        <Text class="text-[11.5px] font-normal text-muted-foreground">
          战斗与登录参数
        </Text>
        {battleTimes ? (
          <OptionField
            taskId="daily"
            opt={battleTimes}
            label="日常战斗次数"
            placeholder="0 = 不刷"
            value={val("battle_times")}
            disabled={props.disabled()}
          />
        ) : null}
        {maxTurn ? (
          <OptionField
            taskId="daily"
            opt={maxTurn}
            value={val("max_turn")}
            disabled={props.disabled()}
          />
        ) : null}
        {pkg ? (
          <OptionField
            taskId="daily"
            opt={pkg}
            value={val("pkg")}
            disabled={props.disabled()}
          />
        ) : null}
        {timeoutMs ? (
          <OptionField
            taskId="daily"
            opt={timeoutMs}
            label="超时 (ms)"
            value={val("timeout_ms")}
            disabled={props.disabled()}
          />
        ) : null}
      </SectionBlock>

      <SectionBlock>
        <Text class="text-[11.5px] font-normal text-muted-foreground">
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
function EnhanceServantPicker(props: { disabled: () => boolean }) {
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
    catalogImageUrl(backendBaseUrl(), "servant_card", s.id);
  const selFace = () => {
    const it = selectedItem();
    return it?.image ? faceUrl(it) : "";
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
    setTaskOption("enhance", "servant_id", s.id);
    setTaskOption("enhance", "target_level", rarityCapLevel(s.rarity));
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
        <Text class="text-[11.5px] font-normal text-muted-foreground">从者选择</Text>
        <Text class="text-[11px] text-muted-foreground" style={{ numberOfLines: 1 }}>
          {selectedItem()
            ? selectedItem()?.name + "（ID " + selectedId() + "）"
            : selectedId()
              ? "ID " + selectedId()
              : "未选择"}
        </Text>
      </View>
      <If when={catalog().length > 0}>
        <Button
          testID="enhance-servant-open"
          accessibilityLabel="打开从者选择器"
          disabled={props.disabled()}
          onPress={openPicker}
          class="w-full px-2 py-1.5 rounded-[6px] flex-row items-center gap-2 border border-border bg-card"
        >
          <SafeImage
            src={selFace()}
            label={selectedItem()?.name ?? "未选"}
            class="w-[40px] h-[40px] rounded-[6px] shrink-0"
          />
          <View class="flex-1 min-w-0 gap-0.5">
            <Text class="text-[12px] font-medium text-foreground" style={{ numberOfLines: 1 }}>
              {selectedItem()?.name ?? (selectedId() ? "ID " + selectedId() : "未选择从者")}
            </Text>
            <Text class="text-[10.5px] text-muted-foreground" style={{ numberOfLines: 1 }}>
              {selMeta()}
            </Text>
          </View>
          <Text class="text-[11px] text-muted-foreground shrink-0">点击选择</Text>
        </Button>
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
            <Text class="text-[14px] font-medium text-foreground">选择强化目标从者</Text>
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
                          class="text-[10.5px] font-medium text-foreground"
                          style={{ numberOfLines: 1 }}
                        >
                          {s().name}
                        </Text>
                        <Text
                          class="text-[9px] text-[#C9971C] dark:text-[#F0C36A]"
                          style={{ numberOfLines: 1 }}
                        >
                          {starText(s().rarity)}
                        </Text>
                        <Text
                          class={
                            "text-[9px] " +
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
                  <Text class="text-[11.5px] text-muted-foreground">没有匹配的从者</Text>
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
                <Text class="text-[13px] font-medium text-foreground" style={{ numberOfLines: 1 }}>
                  {preview()?.name ?? "未选择"}
                </Text>
                <Text class="text-[10.5px] text-muted-foreground" style={{ numberOfLines: 1 }}>
                  {previewMeta()}
                </Text>
                <Text class="text-[10px] text-muted-foreground">{preview()?.id ? "ID " + preview()?.id : ""}</Text>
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
            <Text class="text-[10px] text-muted-foreground">
              仅显示前 {filtered().length} / {catalog().length} 项，输入关键词或过滤可缩小范围
            </Text>
          </If>
        </View>
      </CenteredDialog>
      <If when={catalog().length === 0}>
        <View class="flex-row items-baseline justify-between gap-2">
          <Text class="text-[12px] font-normal text-muted-foreground">目标从者ID</Text>
          <Text class="text-[10.5px] text-muted-foreground">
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
          onChange={(v) => setTaskOption("enhance", "servant_id", v)}
        />
      </If>
    </SectionBlock>
  );
}
export function TaskWorkbench() {
  const task = currentTask;
  const opts = currentTaskOpts;
  const isThisRunning = () => status().task_id === task().id;
  const hasOptions = () => (task().options?.length ?? 0) > 0;
  const genericOptions = () =>
    (task().options ?? []).filter(
      (o) =>
        !(
          isFormationTask(task().id) &&
          (o.key === "formation_mode" ||
            o.key === "formation_id" ||
            o.key === "formation_fallback_auto" ||
            o.key === "formation_fallback_builtin")
        ) &&
        !(task().id === "enhance" && o.key === "servant_id"),
    );

  const contentMotion = createMotion();
  let prevTaskId = task().id;
  effect(() => {
    const id = task().id;
    if (id !== prevTaskId) {
      prevTaskId = id;
      void contentMotion.play({
        keyframes: { opacity: [0.3, 1], translateY: [6, 0] },
        duration: 160,
        easing: Easing.out(Easing.cubic),
      });
    }
  });

  const bannerMotion = createMotion();
  let wasRunning = isRunning();
  effect(() => {
    const running = isRunning();
    if (running && !wasRunning) {
      void bannerMotion.play({
        keyframes: { opacity: [0, 1], translateY: [-4, 0] },
        duration: 160,
        easing: Easing.out(Easing.cubic),
      });
    }
    wasRunning = running;
  });

  return (
    <View testID="task-workbench" class="flex-1 h-full bg-[#F6F8FB]/75 dark:bg-white/[0.02] flex-col">
      <View style={contentMotion.style} class="flex-1 flex-col">
      {/* 顶部任务大标题与主执行操作（微雾浅灰衬底承托下方纯白卡片行） */}
      <View class="px-4 pt-3.5 pb-2 gap-1.5">
        <View class="flex-row items-start justify-between gap-2">
          <View class="flex-row flex-wrap items-center gap-x-2 gap-y-1 flex-1 min-w-0">
            <Text class="text-[16.5px] font-medium text-foreground leading-[1.25]">
              {task().name}
            </Text>
            <Text class="text-[11.5px] font-normal text-muted-foreground">
              {task().id}
            </Text>
            <If
              when={task().implemented}
              else={<StatusBadge text={`${task().phase} 骨架`} tone="neutral" />}
            >
              <StatusBadge text="已就绪" tone="info" />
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
              label={
                isThisRunning()
                  ? "执行中…"
                  : task().implemented
                    ? "▶ 开始执行"
                    : "▶ 运行骨架"
              }
              size="xs"
              variant="primary"
              disabled={isRunning()}
              onPress={() => void startTask(task().id)}
            />
          </View>
        </View>

        <Text class="text-[12px] font-normal text-muted-foreground leading-[1.5]">
          {task().description || "暂无任务说明"}
        </Text>

        <If when={Boolean(task().hint)}>
          <View class="mt-0.5 px-2.5 py-1.5 rounded-[6px] bg-[#FEF3C7]">
            <Text class="text-[11.5px] font-normal text-[#9A5B13]">
              {task().hint}
            </Text>
          </View>
        </If>

        <If when={isRunning()}>
          <View
            style={bannerMotion.style}
            class="mt-1 px-3 py-2 rounded-[7px] bg-[#EBF3FC] gap-1.5"
          >
            <View class="flex-row items-center justify-between gap-2">
              <Text
                class="text-[12.5px] font-medium text-[#005A9E]"
                style={{ fontVariant: ["tabular-nums"] }}
              >
                {isThisRunning() ? "执行中" : `运行中：${status().task_name}`} · {status().stage}
              </Text>
              <Text
                class="text-[11.5px] font-normal text-[#0067C0]"
                style={{ fontVariant: ["tabular-nums"] }}
              >
                {status().progress ? `进度 ${status().progress}` : ""}
                {status().turn > 0 ? ` · 回合 ${status().turn}` : ""}
              </Text>
            </View>
            <If when={taskProgressRatio() !== null}>
              <Progress
                value={(taskProgressRatio() ?? 0) * 100}
                class="w-full"
                trackClass="h-1.5 w-full rounded-full bg-[#CFE4F9]"
                indicatorClass="h-full rounded-full bg-primary transition-all duration-300 ease-out"
              />
            </If>
          </View>
        </If>
      </View>

      {/* 可滚动参数区（紧凑纯白卡片行，~38–40px 高度，留出清晰间距） */}
      <Scroll scrollbar={false} class="flex-1" contentClass="px-4 pt-1 pb-4 gap-3.5">
        <If when={task().id === "farm"}>
          <FarmForm task={task()} opts={opts} disabled={isRunning} />
        </If>

        <If when={task().id === "mail"}>
          <MailForm task={task()} opts={opts} disabled={isRunning} />
        </If>

        <If when={task().id === "daily"}>
          <DailyForm task={task()} opts={opts} disabled={isRunning} />
        </If>

        <If
          when={
            isFormationTask(task().id) &&
            task().id !== "farm" &&
            task().id !== "daily"
          }
        >
          <SectionBlock>
            <Text class="text-[11.5px] font-normal text-muted-foreground">
              编队设置
            </Text>
            <FormationSettingsBlock
              taskId={task().id}
              opts={opts}
              disabled={isRunning}
            />
          </SectionBlock>
        </If>

        <If
          when={
            task().id === "enhance" &&
            (opts()["servant_mode"] ?? "link") !== "current"
          }
        >
          <EnhanceServantPicker disabled={isRunning} />
        </If>

        <If
          when={
            task().id !== "farm" &&
            task().id !== "mail" &&
            task().id !== "daily" &&
            genericOptions().length > 0
          }
        >
          <SectionBlock>
            <Text class="text-[11.5px] font-normal text-muted-foreground">
              参数配置
            </Text>
            <Each of={genericOptions()} key={(o) => `${task().id}-${o.key}`}>
              {(opt) => (
                <OptionField
                  taskId={task().id}
                  opt={opt()}
                  value={opts()[opt().key] ?? opt().default ?? ""}
                  disabled={isRunning()}
                />
              )}
            </Each>
          </SectionBlock>
        </If>

        <If when={!hasOptions()}>
          <View class={`${SETTING_CARD_CLASS} py-3 gap-1.5`}>
            <Text class="text-[12.5px] font-normal text-foreground">
              免配置任务
            </Text>
            <Text class="text-[12px] font-normal text-muted-foreground leading-[1.5]">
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
      </View>
    </View>
  );
}
