// 热门编队库弹框：浏览社区/Wiki 内置热门阵容（含助战、御主服装与自动最优战斗配置），一键应用到编队 1..9。
// 遵循极简原则：不向用户暴露回合脚本/策略参数编辑器，仅展示阵容、服装、练度提示与库存可用性。

import { computed, effect, Scroll, signal, Text, View, windowSize } from "nsh";
import { Button } from "nsh/base";
import { catalogImageUrl } from "../api";
import { servantCardStages } from "../store";
import type {
  EquipCatalogItem,
  Formation,
  FormationPreset,
  MysticCodeCatalogItem,
  ServantCatalogItem,
} from "../types";
import {
  PRESET_CATEGORY_LABELS,
  PRESET_COLOR_LABELS,
  POSITION_LABELS,
  SMART_SLOT,
  evaluatePresetInventory,
  resolveServantCardStage,
} from "./formationShared";
import { ActionButton, CenteredDialog, FieldInput, SafeImage, SelectBox, StatusBadge } from "./ui";

const CATEGORY_TABS = ["all", "farm", "event", "daily", "challenge", "f2p"] as const;
const COLOR_ITEMS = [
  { value: "all", title: "全部色卡" },
  { value: "buster", title: "红卡" },
  { value: "arts", title: "蓝卡" },
  { value: "quick", title: "绿卡" },
] as const;

export interface ApplyPresetOptions {
  targetSlot: number;
  overwriteName: boolean;
  includeSupport: boolean;
  includeMysticCode: boolean;
  saveNow: boolean;
}

function statusRank(status: string): number {
  if (status === "ready") return 0;
  if (status === "missing_equip") return 1;
  if (status === "unknown") return 2;
  return 3;
}

function ToggleChip(props: {
  testID: string;
  label: string;
  checked: () => boolean;
  onToggle: () => void;
}) {
  return (
    <Button
      testID={props.testID}
      selected={props.checked()}
      onPress={() => props.onToggle()}
      class={`h-[28px] px-2 rounded-[6px] border flex-row items-center gap-1 transition-colors ${
        props.checked()
          ? "bg-[#0067C0]/[0.11] border-[#0067C0]/30 dark:bg-[#3B82F6]/[0.2] dark:border-[#60A5FA]/40"
          : "bg-white/60 border-black/[0.08] dark:bg-white/[0.04] dark:border-white/[0.1]"
      }`}
    >
      <Text
        class={`text-[12px] leading-[16px] ${
          props.checked()
            ? "font-semibold text-[#005A9E] dark:text-[#93C5FD]"
            : "font-normal text-muted-foreground"
        }`}
      >
        {props.checked() ? "✓ " : ""}{props.label}
      </Text>
    </Button>
  );
}

export function FormationPresetModal(props: {
  open: () => boolean;
  defaultSlot: () => number;
  formations: () => Formation[];
  presets: () => FormationPreset[];
  presetsLoading: () => boolean;
  presetsError: () => string;
  inventoryReady: () => boolean;
  baseUrl: () => string;
  servantMap: () => Map<string, ServantCatalogItem>;
  equipMap: () => Map<string, EquipCatalogItem>;
  mysticCodeMap: () => Map<number, MysticCodeCatalogItem>;
  busy: () => boolean;
  onReload: () => void;
  onApply: (preset: FormationPreset, options: ApplyPresetOptions) => void;
  onClose: () => void;
}) {
  const category = signal<string>("all");
  const colorFilter = signal<string>("all");
  const query = signal("");
  const onlyOwned = signal(false);
  const selectedId = signal("");
  const targetSlot = signal(1);
  const overwriteName = signal(true);
  const includeSupport = signal(true);
  const includeMysticCode = signal(true);
  const narrowStep = signal<"list" | "detail">("list");

  const splitView = () => (windowSize().width || 740) >= 820;

  effect(() => {
    if (props.open()) {
      const def = props.defaultSlot();
      targetSlot.set(def >= 1 && def < SMART_SLOT ? def : 1);
      narrowStep.set("list");
      onlyOwned.set(false);
    }
  });

  const evalMap = computed(() => {
    const out = new Map<string, ReturnType<typeof evaluatePresetInventory>>();
    const sm = props.servantMap();
    const em = props.equipMap();
    const ready = props.inventoryReady();
    for (const p of props.presets()) {
      out.set(p.id, evaluatePresetInventory(p, sm, em, ready));
    }
    return out;
  });

  const filtered = computed(() => {
    const cat = category();
    const col = colorFilter();
    const q = query().trim().toLowerCase();
    const ownedOnly = onlyOwned() && props.inventoryReady();
    const sm = props.servantMap();
    const ev = evalMap();

    const list = props.presets().filter((p) => {
      if (cat !== "all" && p.category !== cat) return false;
      if (col !== "all" && p.color !== col) return false;
      if (ownedOnly && ev.get(p.id)?.status !== "ready") return false;
      if (!q) return true;
      if (
        p.name.toLowerCase().includes(q) ||
        p.source.toLowerCase().includes(q) ||
        p.summary.toLowerCase().includes(q) ||
        p.tags.some((t) => t.toLowerCase().includes(q))
      ) {
        return true;
      }
      return p.slots.some((s) => {
        if (!s.servant_id) return false;
        const sv = sm.get(s.servant_id);
        return sv ? sv.name.toLowerCase().includes(q) : false;
      });
    });

    return [...list].sort((a, b) => {
      const ra = statusRank(ev.get(a.id)?.status ?? "unknown");
      const rb = statusRank(ev.get(b.id)?.status ?? "unknown");
      if (ra !== rb) return ra - rb;
      return a.name.localeCompare(b.name);
    });
  });

  const activePreset = computed<FormationPreset | undefined>(() => {
    const list = filtered();
    const id = selectedId();
    if (id) {
      const hit = list.find((p) => p.id === id);
      if (hit) return hit;
    }
    return list[0];
  });

  const activeEval = () => {
    const p = activePreset();
    if (!p) return null;
    return evalMap().get(p.id) ?? null;
  };

  const activeMc = () => {
    const p = activePreset();
    if (!p || !p.mystic_code_id) return undefined;
    return props.mysticCodeMap().get(p.mystic_code_id);
  };

  const targetSlotItems = computed(() => {
    const list = props.formations().filter((f) => f.slot >= 1 && f.slot < SMART_SLOT);
    return list.map((f) => ({
      value: String(f.slot),
      title: `${f.slot} · ${f.name || `编队 ${f.slot}`}`,
    }));
  });

  const badgeTextFor = (p: FormationPreset) => {
    const ev = evalMap().get(p.id);
    if (!ev || ev.status === "unknown") return null;
    if (ev.status === "ready") return { text: "可直用", tone: "ok" as const };
    if (ev.status === "missing_equip") {
      return { text: `缺${ev.missingEquips}礼`, tone: "warn" as const };
    }
    return { text: `缺${ev.missingServants}从`, tone: "error" as const };
  };

  const triggerApply = (saveNow: boolean) => {
    const p = activePreset();
    if (!p || props.busy()) return;
    props.onApply(p, {
      targetSlot: targetSlot(),
      overwriteName: overwriteName(),
      includeSupport: includeSupport(),
      includeMysticCode: includeMysticCode(),
      saveNow,
    });
  };

  const renderListPane = () => (
    <Scroll
      scrollbar={false}
      class={`${splitView() ? "w-[44%] shrink-0" : "flex-1"} h-full rounded-[8px] border border-border bg-white/50 dark:bg-white/[0.03]`}
      contentClass="p-2 gap-1.5"
    >
      <Each of={filtered()} key={(p) => p.id}>
        {(item) => {
          const p = () => item();
          const selected = () => activePreset()?.id === p().id;
          const badge = () => badgeTextFor(p());
          const mc = () => props.mysticCodeMap().get(p().mystic_code_id);
          return (
            <Button
              testID={`preset-item-${p().id}`}
              accessibilityLabel={`查看编队模板 ${p().name}`}
              onPress={() => {
                selectedId.set(p().id);
                if (!splitView()) narrowStep.set("detail");
              }}
              class={`w-full p-2 rounded-[7px] border flex-col items-stretch gap-1.5 transition-colors ${
                selected()
                  ? "bg-accent border-primary/50"
                  : "bg-white/75 border-black/[0.06] hover:bg-black/[0.03] dark:bg-white/[0.04] dark:border-white/[0.08]"
              }`}
            >
              <View class="flex-row items-center justify-between gap-1.5">
                <Text
                  class="flex-1 text-[13px] leading-[18px] font-semibold text-foreground"
                  style={{ numberOfLines: 1 }}
                >
                  {p().name}
                </Text>
                <If when={badge() !== null}>
                  <StatusBadge
                    text={badge()!.text}
                    tone={badge()!.tone}
                    class="px-1.5 py-0 shrink-0"
                  />
                </If>
              </View>

              <View class="flex-row items-center gap-1">
                <Each of={p().slots} key={(_, i) => String(i)}>
                  {(slotItem) => {
                    const s = () => slotItem();
                    const sv = () => (s().servant_id ? props.servantMap().get(s().servant_id) : undefined);
                    const miss = () =>
                      !s().support &&
                      props.inventoryReady() &&
                      Boolean(s().servant_id) &&
                      (!sv() || !sv()!.owned);
                    return (
                      <View
                        class={`relative w-[32px] h-[45px] rounded-[5px] overflow-hidden border items-center justify-center bg-black/[0.03] ${
                          s().support
                            ? "border-[#D97706]"
                            : miss()
                              ? "border-[#DC2626]"
                              : "border-black/[0.08] dark:border-white/[0.12]"
                        }`}
                      >
                        <If
                          when={Boolean(s().servant_id)}
                          else={
                            <Text class="text-[11px] leading-[14px] text-muted-foreground">
                              {s().support ? "助" : "—"}
                            </Text>
                          }
                        >
                          <SafeImage
                            src={catalogImageUrl(
                              props.baseUrl(),
                              "servant_card",
                              s().servant_id,
                              resolveServantCardStage(
                                s().servant_id,
                                sv()?.cards,
                                servantCardStages()[s().servant_id],
                              ),
                            )}
                            fallbackSrc={
                              sv()?.image
                                ? catalogImageUrl(props.baseUrl(), "servant", s().servant_id)
                                : ""
                            }
                            label={sv()?.name ?? "?"}
                            objectFit="cover"
                            objectPosition="50% 50%"
                            class="w-full h-full"
                          />
                        </If>
                        <If when={s().support}>
                          <View class="absolute left-0 bottom-0 px-0.5 bg-[#B45309]/90">
                            <Text class="text-[9px] leading-[11px] font-semibold text-white">
                              助
                            </Text>
                          </View>
                        </If>
                      </View>
                    );
                  }}
                </Each>
              </View>

              <View class="flex-row items-center justify-between gap-1.5">
                <Text
                  class="text-[11px] leading-[15px] text-muted-foreground flex-1"
                  style={{ numberOfLines: 1 }}
                >
                  {`${PRESET_COLOR_LABELS[p().color] ?? p().color} · ${p().swap_required ? "换人" : "不换人"}${mc() ? ` · ${mc()!.name.replace("魔术礼装·", "")}` : ""}`}
                </Text>
                <Text class="text-[11px] leading-[15px] text-muted-foreground/80 shrink-0">
                  {p().source}
                </Text>
              </View>
            </Button>
          );
        }}
      </Each>

      <If when={filtered().length === 0}>
        <View class="py-12 items-center justify-center gap-2">
          <Text class="text-[12px] leading-[16px] text-muted-foreground">
            {props.presetsLoading()
              ? "正在加载热门编队库…"
              : props.presetsError()
                ? props.presetsError()
                : "没有符合条件的热门编队"}
          </Text>
          <If when={Boolean(props.presetsError())}>
            <ActionButton label="重试" size="xs" variant="secondary" onPress={() => props.onReload()} />
          </If>
        </View>
      </If>
    </Scroll>
  );

  const renderDetailPane = () => {
    const p = activePreset();
    if (!p) {
      return (
        <View class="flex-1 h-full rounded-[8px] border border-border bg-white/40 dark:bg-white/[0.02] items-center justify-center">
          <Text class="text-[12px] leading-[16px] text-muted-foreground">
            请从左侧选择一套热门编队预览
          </Text>
        </View>
      );
    }
    const mc = activeMc();
    const ev = activeEval();
    return (
      <Scroll
        scrollbar={false}
        class="flex-1 h-full rounded-[8px] border border-border bg-white/60 dark:bg-white/[0.03]"
        contentClass="p-3 gap-2.5"
      >
        <If when={!splitView()}>
          <View class="flex-row">
            <ActionButton
              label="‹ 返回列表"
              size="xs"
              variant="ghost"
              onPress={() => narrowStep.set("list")}
            />
          </View>
        </If>

        <View class="gap-1">
          <View class="flex-row items-center justify-between gap-2 flex-wrap">
            <Text class="text-[15px] leading-[21px] font-semibold text-foreground">
              {p.name}
            </Text>
            <If when={ev !== null && ev.status !== "unknown"}>
              <StatusBadge
                text={
                  ev?.status === "ready"
                    ? "己方已齐"
                    : ev?.status === "missing_equip"
                      ? `缺 ${ev?.missingEquips ?? 0} 礼装`
                      : `缺 ${ev?.missingServants ?? 0} 从者`
                }
                tone={
                  ev?.status === "ready"
                    ? "ok"
                    : ev?.status === "missing_equip"
                      ? "warn"
                      : "error"
                }
                class="px-1.5 py-0"
              />
            </If>
          </View>
          <Text class="text-[12px] leading-[16px] text-muted-foreground">
            {`${p.source} · ${PRESET_CATEGORY_LABELS[p.category] ?? p.category} · 预估 COST ${p.cost_hint}`}
          </Text>
          <Text class="text-[12px] leading-[17px] text-foreground/85">
            {p.summary}
          </Text>
        </View>

        {/* 2×3 阵容缩略 */}
        <View class="gap-1.5">
          <View class="flex-row gap-1.5">
            <Each of={[0, 1, 2]} key={(i) => String(i)}>
              {(idx) => renderDetailSlot(p, idx())}
            </Each>
          </View>
          <View class="flex-row gap-1.5">
            <Each of={[3, 4, 5]} key={(i) => String(i)}>
              {(idx) => renderDetailSlot(p, idx())}
            </Each>
          </View>
        </View>

        {/* 御主服装 */}
        <View class="px-2.5 py-2 rounded-[7px] bg-white/75 dark:bg-white/[0.04] border border-black/[0.06] dark:border-white/[0.08] flex-row items-center gap-2">
          <View class="w-[34px] h-[34px] rounded-[5px] overflow-hidden border border-black/[0.08] shrink-0 bg-black/[0.04]">
            <SafeImage
              src={
                mc?.has_icon
                  ? catalogImageUrl(props.baseUrl(), "mystic_code", String(mc.id))
                  : ""
              }
              label={mc?.name ?? "服"}
              objectFit="cover"
              class="w-full h-full"
            />
          </View>
          <View class="flex-1 min-w-0 gap-0.5">
            <View class="flex-row items-center gap-1.5">
              <Text class="text-[12px] leading-[16px] text-muted-foreground">
                推荐御主服装
              </Text>
              <If when={Boolean(mc?.order_change)}>
                <StatusBadge text="换人" tone="warn" class="px-1 py-0" />
              </If>
            </View>
            <Text class="text-[13px] leading-[18px] font-semibold text-foreground" style={{ numberOfLines: 1 }}>
              {mc?.name ?? `礼装 #${p.mystic_code_id}`}
            </Text>
          </View>
        </View>

        {/* 练度与要点（纯只读，战斗由智能引擎自动执行） */}
        <View class="px-2.5 py-2 rounded-[7px] bg-black/[0.025] dark:bg-white/[0.03] gap-1">
          <Text class="text-[12px] leading-[16px] font-semibold text-foreground/90">
            练度提示
          </Text>
          <Text class="text-[12px] leading-[17px] text-muted-foreground">
            {p.requirements}
          </Text>
          <Text class="text-[12px] leading-[16px] font-semibold text-foreground/90 pt-1">
            打法说明（自动执行）
          </Text>
          <Text class="text-[12px] leading-[17px] text-muted-foreground">
            {p.guide}
          </Text>
        </View>
      </Scroll>
    );
  };

  const renderDetailSlot = (p: FormationPreset, i: number) => {
    const s = p.slots[i];
    const sv = s?.servant_id ? props.servantMap().get(s.servant_id) : undefined;
    const eq = s?.equip_id ? props.equipMap().get(s.equip_id) : undefined;
    const missS = !s?.support && props.inventoryReady() && Boolean(s?.servant_id) && (!sv || !sv.owned);
    const missE = !s?.support && props.inventoryReady() && Boolean(s?.equip_id) && (!eq || !eq.owned);
    return (
      <View
        class={`flex-1 min-w-0 rounded-[6px] border p-1.5 gap-1 ${
          s?.support
            ? "bg-[#FFFBEB]/80 border-[#E5C57B] dark:bg-[#2C2415] dark:border-[#9A742B]"
            : missS
              ? "bg-[#FEF2F2]/80 border-[#FCA5A5] dark:bg-[#3F1919] dark:border-[#B91C1C]"
              : "bg-white/80 border-black/[0.06] dark:bg-white/[0.04] dark:border-white/[0.08]"
        }`}
      >
        <View class="flex-row items-center justify-between gap-1">
          <Text class="text-[11px] leading-[14px] text-muted-foreground">
            {s?.support ? `${POSITION_LABELS[i]}·助战` : POSITION_LABELS[i]}
          </Text>
          <If when={missS}>
            <Text class="text-[10px] leading-[13px] font-semibold text-[#DC2626]">
              缺
            </Text>
          </If>
        </View>
        <View class="flex-row items-center gap-1.5 min-w-0">
          <View class="w-[36px] h-[51px] rounded-[4px] overflow-hidden border border-black/[0.08] dark:border-white/[0.1] shrink-0 bg-black/[0.04]">
            <If
              when={Boolean(s?.servant_id)}
              else={
                <View class="w-full h-full items-center justify-center">
                  <Text class="text-[11px] leading-[14px] text-muted-foreground">空</Text>
                </View>
              }
            >
              <SafeImage
                src={catalogImageUrl(
                  props.baseUrl(),
                  "servant_card",
                  s.servant_id,
                  resolveServantCardStage(
                    s.servant_id,
                    sv?.cards,
                    servantCardStages()[s.servant_id],
                  ),
                )}
                fallbackSrc={
                  sv?.image ? catalogImageUrl(props.baseUrl(), "servant", s.servant_id) : ""
                }
                label={sv?.name ?? "?"}
                objectFit="cover"
                objectPosition="50% 50%"
                class="w-full h-full"
              />
            </If>
          </View>
          <View class="flex-1 min-w-0">
            <Text class="text-[12px] leading-[15px] font-semibold text-foreground" style={{ numberOfLines: 1 }}>
              {sv?.name ?? (s?.servant_id ? s.servant_id : s?.support ? "自动助战" : "空位")}
            </Text>
            <Text
              class={`text-[11px] leading-[14px] ${
                missE ? "text-[#B45309] dark:text-[#FCD34D]" : "text-muted-foreground"
              }`}
              style={{ numberOfLines: 1 }}
            >
              {eq?.name ?? (s?.equip_id ? s.equip_id : "无礼装")}{missE ? "(缺)" : ""}
            </Text>
          </View>
        </View>
      </View>
    );
  };

  return (
    <CenteredDialog
      open={props.open()}
      onOpenChange={(e) => {
        if (!e.open) props.onClose();
      }}
      testID="formation-preset-dialog"
      panelTestID="formation-preset-panel"
      accessibilityLabel="热门编队库"
      class="w-[92%]"
    >
      <View class="flex-col gap-2.5 p-3.5">
        {/* 顶栏 */}
        <View class="flex-row items-center justify-between gap-2 flex-wrap">
          <View class="gap-0.5">
            <Text class="text-[16px] leading-[22px] font-semibold text-foreground">
              热门编队库
            </Text>
            <Text class="text-[12px] leading-[16px] text-muted-foreground">
              应用后智能战斗会自动匹配最优节奏与御主服装，无需手动配脚本
            </Text>
          </View>
          <ActionButton
            testID="formation-preset-close-btn"
            label="关闭"
            size="xs"
            variant="ghost"
            onPress={() => props.onClose()}
          />
        </View>

        {/* 场景分类 + 筛选 */}
        <View class="gap-1.5">
          <Scroll horizontal scrollbar={false} class="w-full" contentClass="flex-row items-center gap-1.5 pr-2">
            <Each of={CATEGORY_TABS} key={(c) => c}>
              {(cat) => {
                const active = () => category() === cat();
                return (
                  <Button
                    testID={`preset-cat-${cat()}`}
                    selected={active()}
                    onPress={() => {
                      category.set(cat());
                      narrowStep.set("list");
                    }}
                    class={`h-[28px] px-2.5 rounded-full border shrink-0 items-center justify-center transition-colors ${
                      active()
                        ? "bg-[#0067C0]/[0.12] border-[#0067C0]/30 dark:bg-[#3B82F6]/[0.2] dark:border-[#60A5FA]/40"
                        : "bg-white/60 border-black/[0.06] hover:bg-white/90 dark:bg-white/[0.05] dark:border-white/[0.08]"
                    }`}
                  >
                    <Text
                      class={`text-[12px] leading-[16px] ${
                        active()
                          ? "font-semibold text-[#005A9E] dark:text-[#93C5FD]"
                          : "font-normal text-foreground/85"
                      }`}
                    >
                      {PRESET_CATEGORY_LABELS[cat()] ?? cat()}
                    </Text>
                  </Button>
                );
              }}
            </Each>
          </Scroll>

          <View class="flex-row items-center gap-1.5 flex-wrap">
            <View class="flex-1 min-w-[160px]">
              <FieldInput
                testID="preset-search-input"
                accessibilityLabel="搜索热门编队"
                value={query()}
                placeholder="搜索队名 / 从者 / 标签 / 来源"
                onChange={(v) => query.set(v)}
              />
            </View>
            <SelectBox
              testID="preset-color-filter"
              accessibilityLabel="色卡筛选"
              items={COLOR_ITEMS}
              value={colorFilter()}
              onChange={(v) => colorFilter.set(v)}
              triggerClass="w-[106px] h-[30px]"
            />
            <If when={props.inventoryReady()}>
              <ToggleChip
                testID="preset-only-owned"
                label="只看可直用"
                checked={() => onlyOwned()}
                onToggle={() => onlyOwned.update((v) => !v)}
              />
            </If>
            <Text class="text-[12px] leading-[16px] text-muted-foreground shrink-0">
              {`${filtered().length} 套`}
            </Text>
          </View>
        </View>

        {/* 主体 */}
        <View class="h-[312px] flex-row gap-2.5 overflow-hidden">
          <If
            when={splitView()}
            else={
              <If when={narrowStep() === "list"} else={renderDetailPane()}>
                {renderListPane()}
              </If>
            }
          >
            {renderListPane()}
            {renderDetailPane()}
          </If>
        </View>

        {/* 底部应用栏 */}
        <View class="pt-2 border-t border-border gap-2">
          <View class="flex-row items-center justify-between gap-2 flex-wrap">
            <View class="flex-row items-center gap-1.5 flex-wrap">
              <Text class="text-[12px] leading-[16px] text-muted-foreground">应用到</Text>
              <SelectBox
                testID="preset-target-slot"
                accessibilityLabel="选择目标编队槽位"
                items={targetSlotItems()}
                value={String(targetSlot())}
                onChange={(v) => {
                  const n = Number.parseInt(v, 10);
                  if (Number.isFinite(n) && n >= 1 && n < SMART_SLOT) targetSlot.set(n);
                }}
                triggerClass="w-[240px] h-[28px]"
                popupClass="w-[300px]"
              />
              <ToggleChip
                testID="preset-opt-name"
                label="覆盖队名"
                checked={() => overwriteName()}
                onToggle={() => overwriteName.update((v) => !v)}
              />
              <ToggleChip
                testID="preset-opt-support"
                label="写入助战"
                checked={() => includeSupport()}
                onToggle={() => includeSupport.update((v) => !v)}
              />
              <ToggleChip
                testID="preset-opt-mc"
                label="应用服装"
                checked={() => includeMysticCode()}
                onToggle={() => includeMysticCode.update((v) => !v)}
              />
            </View>

            <View class="flex-row items-center gap-1.5 shrink-0">
              <ActionButton
                testID="preset-apply-draft-btn"
                label="应用到草稿"
                size="xs"
                variant="secondary"
                disabled={props.busy() || !activePreset()}
                onPress={() => triggerApply(false)}
              />
              <ActionButton
                testID="preset-apply-save-btn"
                label="应用并保存"
                size="xs"
                variant="primary"
                disabled={props.busy() || !activePreset()}
                onPress={() => triggerApply(true)}
              />
            </View>
          </View>

          <If when={Boolean(activeEval() && activeEval()!.status === "missing_servant")}>
            <Text class="text-[12px] leading-[16px] text-[#B45309] dark:text-[#FCD34D]">
              {`提示：当前缺少 ${activeEval()!.missingServants} 名己方从者，可先应用到草稿再手动替换为替补。`}
            </Text>
          </If>
        </View>
      </View>
    </CenteredDialog>
  );
}
