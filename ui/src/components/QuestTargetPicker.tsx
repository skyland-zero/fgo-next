// 自动刷本「关卡目标」控件与弹框选择器：
//   - 默认：当前页面第一个（不滑动列表）
//   - 指定关卡：居中弹框（左章节 / 右关卡 + 搜索 + 仅自由关卡 + 最近使用），选中后自动填充定位字段与策略标题。

import { computed, effect, Scroll, signal, Storage, Text, View, windowSize } from "nsh";
import { Button, Toggle } from "nsh/base";
import { fetchNavQuests, fetchNavWars } from "../api";
import { backendBaseUrl, backendToken, setTaskOption } from "../store";
import type { NavQuestCatalogItem, NavWarCatalogItem } from "../types";
import { ActionButton, CenteredDialog, FieldInput, SectionBlock, SelectBox, SettingRow, StatusBadge } from "./ui";

const RECENT_QUESTS_KEY = "automation.recent_quests.v1";
const MAX_RECENT = 6;

const QUEST_MODE_ITEMS = [
  { value: "topmost", title: "当前页面第一个" },
  { value: "specific", title: "指定关卡" },
] as const;

interface RecentQuestEntry {
  war_id: number;
  war_name: string;
  spot_id: number;
  spot_name: string;
  quest_id: number;
  quest_name: string;
  consume: number;
}

async function loadRecentQuests(): Promise<RecentQuestEntry[]> {
  try {
    const raw = await Storage.getItem(RECENT_QUESTS_KEY);
    if (!raw) return [];
    const arr = JSON.parse(raw);
    return Array.isArray(arr) ? arr.slice(0, MAX_RECENT) : [];
  } catch {
    return [];
  }
}

async function saveRecentQuest(entry: RecentQuestEntry): Promise<RecentQuestEntry[]> {
  const prev = await loadRecentQuests();
  const next = [entry, ...prev.filter((x) => x.quest_id !== entry.quest_id)].slice(0, MAX_RECENT);
  try {
    await Storage.setItem(RECENT_QUESTS_KEY, JSON.stringify(next));
  } catch {
    // 存储不可用时仅跳过记忆
  }
  return next;
}

function warTag(w: NavWarCatalogItem): string {
  if (w.blank_earth) return "白纸";
  if (w.is_event) return "活动";
  if (w.main_scenario) return "主线";
  return "";
}

export function QuestTargetControl(props: {
  taskId: string;
  opts: () => Record<string, string>;
  disabled: () => boolean;
  compact?: boolean;
}) {
  const pickerOpen = signal(false);
  const wars = signal<NavWarCatalogItem[]>([]);
  const warsLoading = signal(false);
  const warsError = signal("");
  const quests = signal<NavQuestCatalogItem[]>([]);
  const questsLoading = signal(false);
  const questsError = signal("");
  const freeOnly = signal(true);
  const query = signal("");
  const selectedWarId = signal(0);
  const narrowStep = signal<"wars" | "quests">("wars");
  const recent = signal<RecentQuestEntry[]>([]);

  const splitView = () => (windowSize().width || 740) >= 780;
  const mode = () => (props.opts().quest_mode ?? "topmost") || "topmost";
  const currentQuestId = () => Number.parseInt(props.opts().quest_id ?? "0", 10) || 0;
  const currentWarId = () => Number.parseInt(props.opts().war_id ?? "0", 10) || 0;
  const currentSpotName = () => (props.opts().spot_name ?? "").trim();
  const currentQuestName = () => (props.opts().quest_name ?? "").trim();

  const selectedLabel = () => {
    const qn = currentQuestName();
    const sn = currentSpotName();
    const qid = currentQuestId();
    if (!qn && !sn && qid <= 0) return "尚未选择具体关卡";
    const parts: string[] = [];
    if (sn) parts.push(sn);
    if (qn) parts.push(qn);
    if (parts.length === 0 && qid > 0) parts.push(`关卡 #${qid}`);
    return parts.join(" · ");
  };

  async function loadWars(): Promise<void> {
    warsLoading.set(true);
    warsError.set("");
    try {
      const list = await fetchNavWars(backendBaseUrl(), backendToken() || undefined, freeOnly());
      wars.set(Array.isArray(list) ? list : []);
      const cur = selectedWarId();
      const target =
        (cur > 0 && list.some((w) => w.id === cur) ? cur : 0) ||
        (currentWarId() > 0 && list.some((w) => w.id === currentWarId()) ? currentWarId() : 0) ||
        (list[0]?.id ?? 0);
      selectedWarId.set(target);
      if (target > 0) void loadQuests(target);
      else quests.set([]);
    } catch (e) {
      wars.set([]);
      warsError.set(e instanceof Error ? e.message : String(e));
    } finally {
      warsLoading.set(false);
    }
  }

  async function loadQuests(warId: number): Promise<void> {
    if (warId <= 0) {
      quests.set([]);
      return;
    }
    questsLoading.set(true);
    questsError.set("");
    try {
      const list = await fetchNavQuests(
        warId,
        backendBaseUrl(),
        backendToken() || undefined,
        freeOnly(),
      );
      quests.set(Array.isArray(list) ? list : []);
    } catch (e) {
      quests.set([]);
      questsError.set(e instanceof Error ? e.message : String(e));
    } finally {
      questsLoading.set(false);
    }
  }

  effect(() => {
    if (pickerOpen()) {
      query.set("");
      narrowStep.set("wars");
      void loadRecentQuests().then((r) => recent.set(r));
      void loadWars();
    }
  });

  const filteredWars = computed(() => {
    const q = query().trim().toLowerCase();
    if (!q) return wars();
    return wars().filter(
      (w) =>
        w.name.toLowerCase().includes(q) ||
        w.long_name.toLowerCase().includes(q) ||
        String(w.id).includes(q),
    );
  });

  const activeWar = computed(() => wars().find((w) => w.id === selectedWarId()));

  const filteredQuests = computed(() => {
    const q = query().trim().toLowerCase();
    if (!q) return quests();
    const hits = quests().filter(
      (it) =>
        it.quest_name.toLowerCase().includes(q) ||
        it.spot_name.toLowerCase().includes(q) ||
        `${it.consume}ap`.includes(q) ||
        String(it.quest_id).includes(q),
    );
    // 若关键词匹配的是章节名而不是关卡名，则展示该章全部关卡方便直接选。
    if (hits.length === 0 && activeWar()?.name.toLowerCase().includes(q)) return quests();
    return hits;
  });

  const pickQuest = (entry: {
    war_id: number;
    war_name: string;
    spot_id: number;
    spot_name: string;
    quest_id: number;
    quest_name: string;
    consume: number;
  }) => {
    setTaskOption(props.taskId, "quest_mode", "specific");
    setTaskOption(props.taskId, "war_id", String(entry.war_id));
    setTaskOption(props.taskId, "spot_id", String(entry.spot_id));
    setTaskOption(props.taskId, "quest_id", String(entry.quest_id));
    setTaskOption(props.taskId, "spot_name", entry.spot_name);
    setTaskOption(props.taskId, "quest_name", entry.quest_name);
    if (entry.quest_name || entry.spot_name) {
      setTaskOption(props.taskId, "quest_title", entry.quest_name || entry.spot_name);
    }
    void saveRecentQuest(entry).then((r) => recent.set(r));
    pickerOpen.set(false);
  };

  const renderWarsPane = () => (
    <Scroll
      scrollbar={false}
      class={`${splitView() ? "w-[40%] shrink-0" : "flex-1"} h-full rounded-[8px] border border-border bg-white/50 dark:bg-white/[0.03]`}
      contentClass="p-1.5 gap-1"
    >
      <Each of={filteredWars()} key={(w) => String(w.id)}>
        {(item) => {
          const w = () => item();
          const active = () => selectedWarId() === w().id;
          const tag = () => warTag(w());
          return (
            <Button
              testID={`quest-war-${w().id}`}
              selected={active()}
              onPress={() => {
                selectedWarId.set(w().id);
                void loadQuests(w().id);
                if (!splitView()) narrowStep.set("quests");
              }}
              class={`w-full px-2.5 py-2 rounded-[6px] border flex-row items-center justify-between gap-1.5 transition-colors ${
                active()
                  ? "bg-accent border-primary/45"
                  : "bg-white/70 border-black/[0.05] hover:bg-black/[0.03] dark:bg-white/[0.04] dark:border-white/[0.08]"
              }`}
            >
              <Text
                class={`flex-1 text-[13px] leading-[18px] ${
                  active() ? "font-semibold text-foreground" : "font-normal text-foreground/90"
                }`}
                style={{ numberOfLines: 1 }}
              >
                {w().name}
              </Text>
              <If when={Boolean(tag())}>
                <StatusBadge text={tag()} tone="neutral" class="px-1.5 py-0 shrink-0" />
              </If>
            </Button>
          );
        }}
      </Each>
      <If when={filteredWars().length === 0}>
        <View class="py-10 items-center justify-center">
          <Text class="text-[12px] leading-[16px] text-muted-foreground">
            {warsLoading() ? "正在加载章节…" : warsError() || "没有匹配的章节"}
          </Text>
        </View>
      </If>
    </Scroll>
  );

  const renderQuestsPane = () => (
    <Scroll
      scrollbar={false}
      class="flex-1 h-full rounded-[8px] border border-border bg-white/60 dark:bg-white/[0.03]"
      contentClass="p-1.5 gap-1"
    >
      <If when={!splitView()}>
        <View class="flex-row pb-0.5">
          <ActionButton
            label={`‹ ${activeWar()?.name ?? "返回章节"}`}
            size="xs"
            variant="ghost"
            onPress={() => narrowStep.set("wars")}
          />
        </View>
      </If>
      <Each of={filteredQuests()} key={(q) => String(q.quest_id)}>
        {(item) => {
          const q = () => item();
          const selected = () => currentQuestId() === q().quest_id;
          return (
            <Button
              testID={`quest-item-${q().quest_id}`}
              selected={selected()}
              onPress={() =>
                pickQuest({
                  war_id: q().war_id,
                  war_name: activeWar()?.name ?? "",
                  spot_id: q().spot_id,
                  spot_name: q().spot_name,
                  quest_id: q().quest_id,
                  quest_name: q().quest_name,
                  consume: q().consume,
                })
              }
              class={`w-full px-2.5 py-2 rounded-[6px] border flex-row items-center justify-between gap-2 transition-colors ${
                selected()
                  ? "bg-accent border-primary/50"
                  : "bg-white/75 border-black/[0.05] hover:bg-black/[0.03] dark:bg-white/[0.04] dark:border-white/[0.08]"
              }`}
            >
              <View class="flex-1 min-w-0 gap-0.5">
                <Text
                  class="text-[13px] leading-[18px] font-semibold text-foreground"
                  style={{ numberOfLines: 1 }}
                >
                  {q().quest_name || q().spot_name}
                </Text>
                <Text
                  class="text-[12px] leading-[16px] text-muted-foreground"
                  style={{ numberOfLines: 1 }}
                >
                  {`${q().spot_name}${q().recommend_lv > 0 ? ` · 推荐 Lv.${q().recommend_lv}` : ""}`}
                </Text>
              </View>
              <StatusBadge
                text={`${q().consume} AP`}
                tone={q().type === "free" ? "ok" : "neutral"}
                class="px-1.5 py-0 shrink-0"
              />
            </Button>
          );
        }}
      </Each>
      <If when={filteredQuests().length === 0}>
        <View class="py-10 items-center justify-center">
          <Text class="text-[12px] leading-[16px] text-muted-foreground">
            {questsLoading() ? "正在加载关卡…" : questsError() || "当前章节暂无符合条件的关卡"}
          </Text>
        </View>
      </If>
    </Scroll>
  );

  const compactSummaryRow = () => (
    <View class="px-2.5 py-1.5 rounded-[7px] border border-black/[0.06] dark:border-white/[0.08] bg-black/[0.02] dark:bg-white/[0.03] flex-row items-center justify-between gap-2">
      <Text
        testID={`opt-${props.taskId}-quest-summary`}
        class={`flex-1 min-w-0 text-[12px] leading-[16px] font-medium ${
          currentQuestId() > 0 || currentQuestName()
            ? "text-foreground"
            : "text-[#B45309] dark:text-[#FCD34D]"
        }`}
        style={{ numberOfLines: 1 }}
      >
        {selectedLabel()}
      </Text>
      <ActionButton
        testID={`opt-${props.taskId}-quest-pick-btn`}
        label="选择关卡"
        size="xs"
        variant="secondary"
        disabled={props.disabled()}
        onPress={() => pickerOpen.set(true)}
      />
    </View>
  );

  return (
    <View>
      <If
        when={Boolean(props.compact)}
        else={
          <SectionBlock>
            <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
              关卡目标
            </Text>

            <SettingRow
              label="选关方式"
              subtitle={
                mode() === "specific"
                  ? "启动时自动导航至指定关卡后再开刷"
                  : "默认刷当前关卡列表最上方完整可见行，不滑动列表"
              }
              controlWidth="w-[180px]"
            >
              <SelectBox
                testID={`opt-${props.taskId}-quest_mode`}
                accessibilityLabel="选关方式"
                items={QUEST_MODE_ITEMS}
                value={mode()}
                disabled={props.disabled()}
                onChange={(v) => setTaskOption(props.taskId, "quest_mode", v)}
              />
            </SettingRow>

            <If when={mode() === "specific"}>
              <View class="px-3 py-2 rounded-[7px] border border-black/[0.06] dark:border-white/[0.08] bg-white/80 dark:bg-white/[0.04] flex-row items-center justify-between gap-2">
                <View class="flex-1 min-w-0 gap-0.5">
                  <Text class="text-[12px] leading-[16px] text-muted-foreground">
                    已选关卡
                  </Text>
                  <Text
                    testID={`opt-${props.taskId}-quest-summary`}
                    class={`text-[13px] leading-[18px] font-semibold ${
                      currentQuestId() > 0 || currentQuestName()
                        ? "text-foreground"
                        : "text-[#B45309] dark:text-[#FCD34D]"
                    }`}
                    style={{ numberOfLines: 1 }}
                  >
                    {selectedLabel()}
                  </Text>
                </View>
                <ActionButton
                  testID={`opt-${props.taskId}-quest-pick-btn`}
                  label="选择关卡"
                  size="xs"
                  variant="secondary"
                  disabled={props.disabled()}
                  onPress={() => pickerOpen.set(true)}
                />
              </View>
            </If>
          </SectionBlock>
        }
      >
        {compactSummaryRow()}
      </If>

      <CenteredDialog
        open={pickerOpen()}
        onOpenChange={(e) => {
          if (!e.open) pickerOpen.set(false);
        }}
        testID="quest-picker-dialog"
        panelTestID="quest-picker-panel"
        accessibilityLabel="选择目标关卡"
        class="w-[90%]"
      >
        <View class="flex-col gap-2.5 p-3.5">
          <View class="flex-row items-center justify-between gap-2">
            <View class="gap-0.5">
              <Text class="text-[16px] leading-[22px] font-semibold text-foreground">
                选择关卡
              </Text>
              <Text class="text-[12px] leading-[16px] text-muted-foreground">
                来自国服离线导航表；选中后自动填写导航与策略标题
              </Text>
            </View>
            <ActionButton
              testID="quest-picker-close-btn"
              label="关闭"
              size="xs"
              variant="ghost"
              onPress={() => pickerOpen.set(false)}
            />
          </View>

          <View class="flex-row items-center gap-1.5 flex-wrap">
            <View class="flex-1 min-w-[180px]">
              <FieldInput
                testID="quest-picker-search"
                accessibilityLabel="搜索章节或关卡"
                value={query()}
                placeholder="搜索章节 / 地点 / 关卡名"
                onChange={(v) => query.set(v)}
              />
            </View>
            <Toggle
              testID="quest-picker-free-toggle"
              pressed={freeOnly()}
              onChange={(e) => {
                freeOnly.set(e.pressed);
                void loadWars();
              }}
              class="group h-[30px] px-2.5 rounded-full border bg-white/60 border-black/[0.06] dark:bg-white/[0.05] dark:border-white/[0.08] aria-pressed:bg-[#0067C0]/[0.12] aria-pressed:border-[#0067C0]/30 dark:aria-pressed:bg-[#3B82F6]/[0.2] dark:aria-pressed:border-[#60A5FA]/40 items-center justify-center transition-colors"
            >
              <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground group-aria-pressed:font-semibold group-aria-pressed:text-[#005A9E] dark:group-aria-pressed:text-[#93C5FD]">
                {freeOnly() ? "✓ 仅自由关卡" : "含全部类型"}
              </Text>
            </Toggle>
          </View>

          <If when={recent().length > 0}>
            <Scroll horizontal scrollbar={false} class="w-full" contentClass="flex-row items-center gap-1.5 pr-2">
              <Text class="text-[11px] leading-[15px] text-muted-foreground shrink-0">
                最近：
              </Text>
              <Each of={recent()} key={(r) => String(r.quest_id)}>
                {(item) => (
                  <Button
                    testID={`quest-recent-${item().quest_id}`}
                    onPress={() => pickQuest(item())}
                    class="h-[24px] px-2 rounded-full border border-black/[0.08] bg-white/75 hover:bg-accent shrink-0 items-center justify-center"
                  >
                    <Text class="text-[11px] leading-[15px] text-foreground/85">
                      {`${item().quest_name || item().spot_name} · ${item().consume}AP`}
                    </Text>
                  </Button>
                )}
              </Each>
            </Scroll>
          </If>

          <View class="h-[320px] flex-row gap-2.5 overflow-hidden">
            <If
              when={splitView()}
              else={
                <If when={narrowStep() === "wars"} else={renderQuestsPane()}>
                  {renderWarsPane()}
                </If>
              }
            >
              {renderWarsPane()}
              {renderQuestsPane()}
            </If>
          </View>
        </View>
      </CenteredDialog>
    </View>
  );
}
