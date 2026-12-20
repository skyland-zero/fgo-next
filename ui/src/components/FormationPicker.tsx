// 编队卡位选择弹框：按主窗口宽度百分比自适应加宽，左侧头像/礼装卡面网格 + 多维筛选，右侧完整卡面预览。

import { computed, createMotion, effect, Scroll, signal, Text, View, type JSX } from "nsh";
import { Button, Tab, Tabs } from "nsh/base";
import { catalogImageUrl } from "../api";
import type { EquipCatalogItem, FormationSlot, ServantCatalogItem } from "../types";
import { POSITION_LABELS, starText } from "./formationShared";
import {
  ActionButton,
  CenteredDialog,
  FieldInput,
  SafeImage,
  SelectBox,
  StatusBadge,
} from "./ui";

export type PickerMode = "servant" | "equip";
export interface PickerTarget {
  index: number;
  mode: PickerMode;
}

const RARITY_SERVANT_ITEMS = [
  { value: "all", title: "全部星级" },
  { value: "5", title: "5 星" },
  { value: "4", title: "4 星" },
  { value: "3", title: "3 星" },
  { value: "2", title: "2 星" },
  { value: "1", title: "1 星" },
  { value: "0", title: "0 星" },
] as const;

const RARITY_EQUIP_ITEMS = [
  { value: "all", title: "全部星级" },
  { value: "5", title: "5 星" },
  { value: "4", title: "4 星" },
  { value: "3", title: "3 星" },
  { value: "2", title: "2 星" },
  { value: "1", title: "1 星" },
] as const;

const OWNED_ITEMS = [
  { value: "all", title: "全部拥有状态" },
  { value: "owned", title: "已拥有" },
  { value: "not", title: "未拥有" },
] as const;

const SORT_ITEMS = [
  { value: "owned_first", title: "已拥有优先" },
  { value: "rarity_desc", title: "星级从高到低" },
  { value: "collection", title: "图鉴顺序" },
] as const;

const CLASS_ORDER = [
  "Saber",
  "Archer",
  "Lancer",
  "Rider",
  "Caster",
  "Assassin",
  "Berserker",
  "剑",
  "弓",
  "枪",
  "骑",
  "术",
  "杀",
  "狂",
];

function classSortKey(name: string): number {
  const idx = CLASS_ORDER.findIndex((c) => name.toLowerCase().includes(c.toLowerCase()));
  return idx >= 0 ? idx : 100;
}

const GRID_LIMIT = 160;

function PickerTabScene(props: {
  animate: boolean;
  from: "left" | "right";
  children?: JSX.Element;
}) {
  const motion = createMotion(
    props.animate
      ? {
          enter: props.from === "right" ? "fadeInRight" : "fadeInLeft",
          duration: 180,
        }
      : undefined,
  );
  return (
    <View style={motion.style} class="flex-row gap-2.5 h-full">
      {props.children}
    </View>
  );
}

export function FormationPicker(props: {
  target: () => PickerTarget | null;
  formationTitle: () => string;
  slot: () => FormationSlot;
  slots: () => FormationSlot[];
  canEdit: () => boolean;
  baseUrl: () => string;
  servants: () => ServantCatalogItem[];
  equips: () => EquipCatalogItem[];
  catalogError: () => string;
  catalogLoading: () => boolean;
  onChangeMode: (mode: PickerMode) => void;
  onReloadCatalog: () => void;
  onPickServant: (id: string) => void;
  onPickEquip: (id: string) => void;
  onClearEquip: () => void;
  onSetSupport: () => void;
  onClearSlot: () => void;
  onClose: () => void;
}) {
  const query = signal("");
  const raritySel = signal("all");
  const ownedSel = signal("all");
  const classSel = signal("all");
  const tagSel = signal("all");
  const sortSel = signal("owned_first");
  const previewServantId = signal("");
  const previewEquipId = signal("");

  const isOpen = computed(() => props.target() !== null);
  const switched = signal(false);
  let prevKey = "";
  effect(() => {
    const t = props.target();
    const key = t ? `${t.index}:${t.mode}` : "";
    if (!t) switched.set(false);
    if (key !== prevKey) {
      prevKey = key;
      query.set("");
      raritySel.set("all");
      ownedSel.set("all");
      classSel.set("all");
      tagSel.set("all");
      sortSel.set("owned_first");
      if (t) {
        previewServantId.set(props.slot().servant_id || "");
        previewEquipId.set(props.slot().equip_id || "");
      }
    }
  });

  const mode = (): PickerMode => props.target()?.mode ?? "servant";
  const switchMode = (next: PickerMode) => {
    if (next === mode()) return;
    switched.set(true);
    props.onChangeMode(next);
  };
  const slotNumber = () => {
    const t = props.target();
    return t ? t.index + 1 : 0;
  };
  const positionLabel = () => POSITION_LABELS[slotNumber() - 1] ?? "卡位";

  const hasFilters = () =>
    Boolean(query().trim()) ||
    raritySel() !== "all" ||
    ownedSel() !== "all" ||
    (mode() === "servant" ? classSel() !== "all" : tagSel() !== "all") ||
    sortSel() !== "owned_first";

  const resetFilters = () => {
    query.set("");
    raritySel.set("all");
    ownedSel.set("all");
    classSel.set("all");
    tagSel.set("all");
    sortSel.set("owned_first");
  };

  const usedElsewhere = (servantId: string): number => {
    if (props.slot().support) return 0;
    const idx = props.target()?.index;
    if (idx === undefined) return 0;
    const list = props.slots();
    for (let i = 0; i < list.length; i++) {
      if (i !== idx && !list[i]?.support && list[i]?.servant_id === servantId) return i + 1;
    }
    return 0;
  };

  const classOptions = computed(() => {
    const seen = new Set<string>();
    for (const s of props.servants()) {
      const c = String(s.class ?? "").trim();
      if (c) seen.add(c);
    }
    const sorted = [...seen].sort(
      (a, b) => classSortKey(a) - classSortKey(b) || a.localeCompare(b),
    );
    return [
      { value: "all", title: "全部职阶" },
      ...sorted.map((c) => ({ value: c, title: c })),
    ];
  });

  const tagOptions = computed(() => {
    const seen = new Set<string>();
    for (const e of props.equips()) {
      const t = String(e.filter_tag ?? "").trim();
      if (t) seen.add(t);
    }
    const sorted = [...seen].sort((a, b) => a.localeCompare(b));
    return [
      { value: "all", title: "全部分类" },
      ...sorted.map((t) => ({ value: t, title: t })),
    ];
  });

  const matchedServants = computed(() => {
    const q = query().trim().toLowerCase();
    const rFilter = raritySel();
    const oFilter = ownedSel();
    const cFilter = classSel();
    const sortBy = sortSel();
    const list = props.servants().filter((s) => {
      if (rFilter !== "all" && String(s.rarity) !== rFilter) return false;
      if (oFilter === "owned" && !s.owned) return false;
      if (oFilter === "not" && s.owned) return false;
      if (cFilter !== "all" && s.class !== cFilter) return false;
      if (!q) return true;
      return (
        s.name.toLowerCase().includes(q) ||
        s.class.toLowerCase().includes(q) ||
        String(s.id).includes(q) ||
        String(s.collection_no).includes(q)
      );
    });
    return [...list].sort((a, b) => {
      if (sortBy === "rarity_desc") {
        return (
          (b.rarity ?? 0) - (a.rarity ?? 0) ||
          Number(Boolean(b.owned)) - Number(Boolean(a.owned)) ||
          (a.collection_no ?? 0) - (b.collection_no ?? 0)
        );
      }
      if (sortBy === "collection") {
        return (a.collection_no ?? 0) - (b.collection_no ?? 0);
      }
      return (
        Number(Boolean(b.owned)) - Number(Boolean(a.owned)) ||
        (b.rarity ?? 0) - (a.rarity ?? 0) ||
        (a.collection_no ?? 0) - (b.collection_no ?? 0)
      );
    });
  });

  const matchedEquips = computed(() => {
    const q = query().trim().toLowerCase();
    const rFilter = raritySel();
    const oFilter = ownedSel();
    const tFilter = tagSel();
    const sortBy = sortSel();
    const list = props.equips().filter((e) => {
      if (rFilter !== "all" && String(e.rarity) !== rFilter) return false;
      if (oFilter === "owned" && !e.owned) return false;
      if (oFilter === "not" && e.owned) return false;
      if (tFilter !== "all" && String(e.filter_tag ?? "").trim() !== tFilter) {
        return false;
      }
      if (!q) return true;
      return (
        e.name.toLowerCase().includes(q) ||
        String(e.filter_tag ?? "").toLowerCase().includes(q) ||
        String(e.id).includes(q) ||
        String(e.collection_no).includes(q)
      );
    });
    return [...list].sort((a, b) => {
      if (sortBy === "rarity_desc") {
        return (
          (b.rarity ?? 0) - (a.rarity ?? 0) ||
          Number(Boolean(b.owned)) - Number(Boolean(a.owned)) ||
          (a.collection_no ?? 0) - (b.collection_no ?? 0)
        );
      }
      if (sortBy === "collection") {
        return (a.collection_no ?? 0) - (b.collection_no ?? 0);
      }
      return (
        Number(Boolean(b.owned)) - Number(Boolean(a.owned)) ||
        (b.rarity ?? 0) - (a.rarity ?? 0) ||
        (a.collection_no ?? 0) - (b.collection_no ?? 0)
      );
    });
  });

  const visibleServants = computed(() => matchedServants().slice(0, GRID_LIMIT));
  const visibleEquips = computed(() => matchedEquips().slice(0, GRID_LIMIT));

  const previewServant = computed<ServantCatalogItem | undefined>(() => {
    const id = previewServantId();
    if (id) {
      const found = props.servants().find((s) => s.id === id);
      if (found) return found;
    }
    return visibleServants()[0];
  });

  const previewEquip = computed<EquipCatalogItem | undefined>(() => {
    const id = previewEquipId();
    if (id) {
      const found = props.equips().find((e) => e.id === id);
      if (found) return found;
    }
    return visibleEquips()[0];
  });

  const servantCatalogErr = () => {
    const err = props.catalogError();
    if (!err) return "";
    return err.includes("从者") ? err : "";
  };
  const equipCatalogErr = () => {
    const err = props.catalogError();
    if (!err) return "";
    return err.includes("礼装") ? err : "";
  };

  return (
    <CenteredDialog
      open={isOpen()}
      onOpenChange={(e) => {
        if (!e.open) props.onClose();
      }}
      testID="formation-picker-dialog"
      panelTestID="formation-picker-panel"
      accessibilityLabel="选择从者与礼装"
      class="w-[88%]"
    >
      <View class="flex-col gap-2.5 p-3.5">
        {/* 顶部标题 + 模式切换 */}
        <View class="flex-row items-center justify-between gap-2 flex-wrap">
          <View class="flex-row items-center gap-2.5 min-w-0">
            <View class="gap-0.5 min-w-0">
              <Text class="text-[16px] leading-[22px] font-semibold text-foreground">
                {positionLabel()} · {mode() === "servant" ? "选择从者" : "选择礼装"}
              </Text>
              <Text
                class="text-[12px] leading-[16px] font-normal text-muted-foreground"
                style={{ numberOfLines: 1 }}
              >
                {props.formationTitle()}
              </Text>
            </View>
            <Tabs
              orientation="horizontal"
              class="flex-row items-center p-0.5 rounded-[7px] bg-black/[0.05] dark:bg-white/[0.08]"
              indicatorClass="inset-y-0.5 rounded-[5px] bg-white dark:bg-white/15 border border-black/[0.06]"
              accessibilityLabel="切换选择类型"
            >
              <Tab
                testID="formation-picker-mode-servant"
                accessibilityLabel="切换到选择从者"
                selected={mode() === "servant"}
                onPress={() => switchMode("servant")}
                class="h-[26px] px-2.5 rounded-[5px] items-center justify-center"
              >
                <Text
                  class={`text-[12px] leading-[16px] transition-colors duration-150 ${
                    mode() === "servant"
                      ? "font-semibold text-foreground"
                      : "font-normal text-muted-foreground"
                  }`}
                >
                  从者
                </Text>
              </Tab>
              <Tab
                testID="formation-picker-mode-equip"
                accessibilityLabel="切换到选择礼装"
                selected={mode() === "equip"}
                onPress={() => switchMode("equip")}
                class="h-[26px] px-2.5 rounded-[5px] items-center justify-center"
              >
                <Text
                  class={`text-[12px] leading-[16px] transition-colors duration-150 ${
                    mode() === "equip"
                      ? "font-semibold text-foreground"
                      : "font-normal text-muted-foreground"
                  }`}
                >
                  礼装
                </Text>
              </Tab>
            </Tabs>
          </View>
          <ActionButton
            testID="formation-picker-close-btn"
            label="关闭"
            size="xs"
            variant="ghost"
            onPress={() => props.onClose()}
          />
        </View>

        <If when={props.slot().support}>
          <View class="px-2.5 py-1.5 rounded-[7px] bg-[#FFF8E7] dark:bg-[#2C261B] border border-[#E2C27A] dark:border-[#8F6E2E]">
            <Text class="text-[12px] leading-[16px] font-normal text-[#9A5B13] dark:text-[#FCD34D]">
              助战位 · 可指定期望助战从者与礼装（留空则自动匹配），不与己方冲突
            </Text>
          </View>
        </If>

        {/* 搜索 + 多维筛选栏 */}
        <View class="gap-1.5">
            <FieldInput
              testID={
                mode() === "servant"
                  ? "formation-picker-servant-search"
                  : "formation-picker-equip-search"
              }
              accessibilityLabel={mode() === "servant" ? "搜索从者" : "搜索礼装"}
              value={query()}
              placeholder={
                mode() === "servant"
                  ? "搜索从者（名称 / 职阶 / 编号）"
                  : "搜索礼装（名称 / 分类 / 编号）"
              }
              onChange={(v) => query.set(v)}
            />
            <View class="flex-row flex-wrap items-center gap-1.5">
              <SelectBox
                testID="formation-picker-rarity-filter"
                accessibilityLabel="星级筛选"
                items={mode() === "servant" ? RARITY_SERVANT_ITEMS : RARITY_EQUIP_ITEMS}
                value={raritySel()}
                onChange={(v) => raritySel.set(v)}
                triggerClass="w-[104px] h-[30px]"
              />
              <If when={mode() === "servant"}>
                <SelectBox
                  testID="formation-picker-class-filter"
                  accessibilityLabel="职阶筛选"
                  items={classOptions()}
                  value={classSel()}
                  onChange={(v) => classSel.set(v)}
                  triggerClass="w-[120px] h-[30px]"
                />
              </If>
              <If when={mode() === "equip"}>
                <SelectBox
                  testID="formation-picker-tag-filter"
                  accessibilityLabel="礼装分类筛选"
                  items={tagOptions()}
                  value={tagSel()}
                  onChange={(v) => tagSel.set(v)}
                  triggerClass="w-[120px] h-[30px]"
                />
              </If>
              <SelectBox
                testID="formation-picker-owned-filter"
                accessibilityLabel="拥有状态筛选"
                items={OWNED_ITEMS}
                value={ownedSel()}
                onChange={(v) => ownedSel.set(v)}
                triggerClass="w-[124px] h-[30px]"
              />
              <SelectBox
                testID="formation-picker-sort-select"
                accessibilityLabel="排序方式"
                items={SORT_ITEMS}
                value={sortSel()}
                onChange={(v) => sortSel.set(v)}
                triggerClass="w-[124px] h-[30px]"
              />
              <If when={hasFilters()}>
                <ActionButton
                  label="重置"
                  size="xs"
                  variant="ghost"
                  onPress={resetFilters}
                />
              </If>
              <Text class="ml-auto text-[12px] leading-[16px] text-muted-foreground">
                {mode() === "servant"
                  ? `${matchedServants().length} 骑`
                  : `${matchedEquips().length} 张`}
              </Text>
            </View>
          </View>

          <If when={Boolean(mode() === "servant" ? servantCatalogErr() : equipCatalogErr())}>
            <View class="flex-row items-center justify-between gap-2 px-2.5 py-1.5 rounded-[6px] bg-[#FEF3C7] dark:bg-[#3A2B12]">
              <Text class="flex-1 text-[12px] leading-[16px] text-[#9A5B13] dark:text-[#FCD34D]">
                {mode() === "servant" ? servantCatalogErr() : equipCatalogErr()}
              </Text>
              <ActionButton
                label="重试"
                size="xs"
                variant="ghost"
                onPress={() => props.onReloadCatalog()}
              />
            </View>
          </If>

          {/* 主体：固定高度防弹框跳动 + NSH 内置 Tabs / fadeInLeft / fadeInRight 过渡 */}
          <View class="h-[332px] overflow-hidden">
            <If when={mode() === "servant"}>
              <PickerTabScene animate={switched()} from="left">
                <Scroll
                  scrollbar={false}
                  class="flex-1 h-full rounded-[8px] border border-border bg-white/50 dark:bg-white/[0.03]"
                  contentClass="p-2"
                >
                <View class="flex-row flex-wrap gap-1.5">
                  <Each of={visibleServants()} key={(s) => s.id}>
                    {(item) => {
                      const s = () => item();
                      const isPreview = () => previewServant()?.id === s().id;
                      const isCurrent = () => props.slot().servant_id === s().id;
                      const usedAt = () => usedElsewhere(s().id);
                      return (
                        <Button
                          testID={`formation-picker-servant-${s().id}`}
                          accessibilityLabel={`预览从者 ${s().name}`}
                          disabled={usedAt() > 0}
                          onPress={() => previewServantId.set(s().id)}
                          class={`w-[72px] p-1 rounded-[7px] items-center gap-0.5 border transition-colors ${
                            isPreview()
                              ? "bg-accent border-primary/50"
                              : isCurrent()
                                ? "bg-accent/50 border-primary/30"
                                : "bg-transparent border-transparent hover:bg-black/[0.04] dark:hover:bg-white/[0.06]"
                          } disabled:opacity-45`}
                        >
                          <View class="relative w-[56px] h-[56px] rounded-[6px] overflow-hidden">
                            <SafeImage
                              src={
                                s().image
                                  ? catalogImageUrl(props.baseUrl(), "servant", s().id)
                                  : ""
                              }
                              label={s().name}
                              class="w-full h-full rounded-[6px]"
                            />
                            <If when={s().owned}>
                              <View class="absolute right-0.5 top-0.5 size-2 rounded-full bg-[#16A34A] border border-white" />
                            </If>
                            <If when={usedAt() > 0}>
                              <View class="absolute inset-0 bg-black/45 items-center justify-center">
                                <Text class="text-[12px] leading-[16px] font-semibold text-white">
                                  第{usedAt()}位
                                </Text>
                              </View>
                            </If>
                          </View>
                          <Text
                            class="text-[12px] leading-[16px] font-normal text-foreground w-full text-center"
                            style={{ numberOfLines: 1 }}
                          >
                            {s().name}
                          </Text>
                          <Text
                            class="text-[12px] leading-[16px] text-[#C9971C] dark:text-[#F0C36A]"
                            style={{ numberOfLines: 1 }}
                          >
                            {starText(s().rarity) || "—"}
                          </Text>
                        </Button>
                      );
                    }}
                  </Each>
                </View>
                <If when={visibleServants().length === 0}>
                  <View class="py-12 items-center justify-center">
                    <Text class="text-[12px] leading-[16px] text-muted-foreground">
                      {props.catalogLoading()
                        ? "正在加载从者图鉴…"
                        : props.servants().length === 0
                          ? "暂无从者图鉴数据"
                          : "没有匹配的从者"}
                    </Text>
                  </View>
                </If>
                <If when={matchedServants().length > visibleServants().length}>
                  <Text class="pt-2 text-[12px] leading-[16px] text-muted-foreground text-center">
                    已显示前 {visibleServants().length} / {matchedServants().length} 骑，可输入关键词或筛选缩小范围
                  </Text>
                </If>
              </Scroll>

                <View class="w-[176px] h-full shrink-0 gap-2">
                <SafeImage
                  src={
                    previewServant()
                      ? catalogImageUrl(
                          props.baseUrl(),
                          "servant_card",
                          previewServant()!.id,
                        )
                      : ""
                  }
                  fallbackSrc={
                    previewServant()?.image
                      ? catalogImageUrl(
                          props.baseUrl(),
                          "servant",
                          previewServant()!.id,
                        )
                      : ""
                  }
                  label={previewServant()?.name ?? "?"}
                  objectFit="contain"
                  class="w-full h-[218px] rounded-[8px] border border-border"
                />
                <View class="gap-0.5">
                  <Text
                    class="text-[14px] leading-[20px] font-semibold text-foreground"
                    style={{ numberOfLines: 1 }}
                  >
                    {previewServant()?.name ?? "未选择"}
                  </Text>
                  <Text
                    class="text-[12px] leading-[16px] text-muted-foreground"
                    style={{ numberOfLines: 1 }}
                  >
                    {previewServant()
                      ? `${previewServant()!.class} · #${previewServant()!.collection_no} · ${starText(previewServant()!.rarity)}`
                      : "点击左侧头像预览卡面"}
                  </Text>
                </View>
                <If when={Boolean(previewServant())}>
                  <View class="flex-row">
                    <StatusBadge
                      text={previewServant()!.owned ? "已拥有" : "未拥有"}
                      tone={previewServant()!.owned ? "ok" : "neutral"}
                      class="px-1.5 py-0"
                    />
                  </View>
                </If>
                <ActionButton
                  testID="formation-picker-confirm-servant"
                  label="选择此从者"
                  size="sm"
                  variant="primary"
                  disabled={
                    !props.canEdit() ||
                    !previewServant() ||
                    usedElsewhere(previewServant()!.id) > 0
                  }
                  onPress={() => {
                    const p = previewServant();
                    if (!p) return;
                    props.onPickServant(p.id);
                    props.onClose();
                  }}
                />
              </View>
              </PickerTabScene>
            </If>

            <If when={mode() === "equip"}>
              <PickerTabScene animate={switched()} from="right">
                <Scroll
                  scrollbar={false}
                  class="flex-1 h-full rounded-[8px] border border-border bg-white/50 dark:bg-white/[0.03]"
                  contentClass="p-2"
                >
                <View class="flex-row flex-wrap gap-1.5">
                  <Each of={visibleEquips()} key={(e) => e.id}>
                    {(item) => {
                      const e = () => item();
                      const isPreview = () => previewEquip()?.id === e().id;
                      const isCurrent = () => props.slot().equip_id === e().id;
                      return (
                        <Button
                          testID={`formation-picker-equip-${e().id}`}
                          accessibilityLabel={`预览礼装 ${e().name}`}
                          onPress={() => previewEquipId.set(e().id)}
                          class={`w-[108px] p-1 rounded-[7px] items-center gap-0.5 border transition-colors ${
                            isPreview()
                              ? "bg-accent border-primary/50"
                              : isCurrent()
                                ? "bg-accent/50 border-primary/30"
                                : "bg-transparent border-transparent hover:bg-black/[0.04] dark:hover:bg-white/[0.06]"
                          }`}
                        >
                          <View class="relative w-[96px] h-[44px] rounded-[5px] overflow-hidden">
                            <SafeImage
                              src={
                                e().image
                                  ? catalogImageUrl(props.baseUrl(), "equip", e().id)
                                  : ""
                              }
                              label={e().name}
                              objectFit="cover"
                              class="w-full h-full rounded-[5px]"
                            />
                            <If when={e().owned}>
                              <View class="absolute right-0.5 top-0.5 size-2 rounded-full bg-[#16A34A] border border-white" />
                            </If>
                          </View>
                          <Text
                            class="text-[12px] leading-[16px] font-normal text-foreground w-full text-center"
                            style={{ numberOfLines: 1 }}
                          >
                            {e().name}
                          </Text>
                          <Text
                            class="text-[12px] leading-[16px] text-[#C9971C] dark:text-[#F0C36A]"
                            style={{ numberOfLines: 1 }}
                          >
                            {starText(e().rarity) || "—"}
                          </Text>
                        </Button>
                      );
                    }}
                  </Each>
                </View>
                <If when={visibleEquips().length === 0}>
                  <View class="py-12 items-center justify-center">
                    <Text class="text-[12px] leading-[16px] text-muted-foreground">
                      {props.catalogLoading()
                        ? "正在加载礼装图鉴…"
                        : props.equips().length === 0
                          ? "暂无礼装图鉴数据"
                          : "没有匹配的礼装"}
                    </Text>
                  </View>
                </If>
                <If when={matchedEquips().length > visibleEquips().length}>
                  <Text class="pt-2 text-[12px] leading-[16px] text-muted-foreground text-center">
                    已显示前 {visibleEquips().length} / {matchedEquips().length} 张，可输入关键词或筛选缩小范围
                  </Text>
                </If>
              </Scroll>

                <View class="w-[176px] h-full shrink-0 gap-2">
                <SafeImage
                  src={
                    previewEquip()?.image
                      ? catalogImageUrl(
                          props.baseUrl(),
                          "equip",
                          previewEquip()!.id,
                        )
                      : ""
                  }
                  label={previewEquip()?.name ?? "?"}
                  objectFit="cover"
                  class="w-full h-[82px] rounded-[8px] border border-border"
                />
                <View class="gap-0.5">
                  <Text
                    class="text-[14px] leading-[20px] font-semibold text-foreground"
                    style={{ numberOfLines: 2 }}
                  >
                    {previewEquip()?.name ?? "未选择"}
                  </Text>
                  <Text
                    class="text-[12px] leading-[16px] text-muted-foreground"
                    style={{ numberOfLines: 1 }}
                  >
                    {previewEquip()
                      ? `#${previewEquip()!.collection_no}${previewEquip()!.filter_tag ? ` · ${previewEquip()!.filter_tag}` : ""} · ${starText(previewEquip()!.rarity)}`
                      : "点击左侧卡面预览礼装"}
                  </Text>
                </View>
                <If when={Boolean(previewEquip())}>
                  <View class="flex-row">
                    <StatusBadge
                      text={previewEquip()!.owned ? "已拥有" : "未拥有"}
                      tone={previewEquip()!.owned ? "ok" : "neutral"}
                      class="px-1.5 py-0"
                    />
                  </View>
                </If>
                <ActionButton
                  testID="formation-picker-confirm-equip"
                  label="选择此礼装"
                  size="sm"
                  variant="primary"
                  disabled={!props.canEdit() || !previewEquip()}
                  onPress={() => {
                    const p = previewEquip();
                    if (!p) return;
                    props.onPickEquip(p.id);
                    props.onClose();
                  }}
                />
                <ActionButton
                  testID="formation-picker-equip-clear"
                  label="卸下礼装"
                  size="sm"
                  variant="secondary"
                  disabled={!props.canEdit() || !props.slot().equip_id}
                  onPress={() => {
                    props.onClearEquip();
                    props.onClose();
                  }}
                />
              </View>
              </PickerTabScene>
            </If>
          </View>

        {/* 底部操作 */}
        <View class="flex-row items-center justify-between gap-1.5 pt-1 border-t border-border flex-wrap">
          <View class="flex-row items-center gap-1.5 flex-wrap">
            <If when={!props.slot().support}>
              <ActionButton
                testID="formation-picker-set-support"
                label="设为助战位"
                size="xs"
                variant="secondary"
                disabled={!props.canEdit()}
                onPress={() => props.onSetSupport()}
              />
            </If>
            <ActionButton
              testID="formation-picker-clear-slot"
              label={props.slot().support ? "清空助战指定" : "清除卡位"}
              size="xs"
              variant="ghost"
              disabled={!props.canEdit()}
              onPress={() => props.onClearSlot()}
            />
          </View>
          <ActionButton
            testID="formation-picker-done"
            label="完成"
            size="xs"
            variant="secondary"
            onPress={() => props.onClose()}
          />
        </View>
      </View>
    </CenteredDialog>
  );
}
