// 御主服装（Master 礼装）选择弹框：支持按「换人 / 充能 / 增伤」筛选与搜索。

import { computed, effect, Scroll, signal, Text, View } from "nsh";
import { Button } from "nsh/base";
import { catalogImageUrl } from "../api";
import type { MysticCodeCatalogItem } from "../types";
import { mysticCodeSkillSummary } from "./formationShared";
import { ActionButton, CenteredDialog, FieldInput, SafeImage, StatusBadge } from "./ui";

type FilterKey = "all" | "swap" | "charge" | "buff";

const FILTER_OPTIONS: { key: FilterKey; label: string }[] = [
  { key: "all", label: "全部" },
  { key: "swap", label: "换人" },
  { key: "charge", label: "充能" },
  { key: "buff", label: "增伤" },
];

function matchesFilter(mc: MysticCodeCatalogItem, key: FilterKey): boolean {
  if (key === "all") return true;
  if (key === "swap") return mc.order_change;
  if (key === "charge") {
    return mc.skills.some((s) => s.charge_np > 0 || (s.tags & (1 << 4)) !== 0);
  }
  return mc.skills.some((s) => (s.tags & ((1 << 0) | (1 << 1) | (1 << 2))) !== 0);
}

export function MysticCodePicker(props: {
  open: () => boolean;
  selectedId: () => number;
  baseUrl: () => string;
  items: () => MysticCodeCatalogItem[];
  onSelect: (id: number) => void;
  onClose: () => void;
}) {
  const query = signal("");
  const filter = signal<FilterKey>("all");

  effect(() => {
    if (props.open()) {
      query.set("");
      filter.set("all");
    }
  });

  const filtered = computed(() => {
    const q = query().trim().toLowerCase();
    const fk = filter();
    return props.items().filter((mc) => {
      if (!matchesFilter(mc, fk)) return false;
      if (!q) return true;
      return mc.name.toLowerCase().includes(q) || String(mc.id).includes(q);
    });
  });

  return (
    <CenteredDialog
      open={props.open()}
      onOpenChange={(e) => {
        if (!e.open) props.onClose();
      }}
      testID="mystic-code-picker-dialog"
      panelTestID="mystic-code-picker-panel"
      accessibilityLabel="选择御主服装"
      class="w-[84%]"
    >
      <View class="flex-col gap-2.5 p-3.5">
        <View class="flex-row items-center justify-between gap-2">
          <View class="gap-0.5">
            <Text class="text-[16px] leading-[22px] font-semibold text-foreground">
              选择御主服装
            </Text>
            <Text class="text-[12px] leading-[16px] text-muted-foreground">
              开战前自动核对服装；智能战斗按实际穿戴技能执行
            </Text>
          </View>
          <ActionButton
            testID="mystic-code-picker-close-btn"
            label="关闭"
            size="xs"
            variant="ghost"
            onPress={() => props.onClose()}
          />
        </View>

        <View class="flex-row items-center gap-2 flex-wrap">
          <View class="flex-1 min-w-[180px]">
            <FieldInput
              testID="mystic-code-search"
              accessibilityLabel="搜索御主服装"
              value={query()}
              placeholder="搜索服装名称或编号"
              onChange={(v) => query.set(v)}
            />
          </View>
          <View class="flex-row items-center gap-1">
            <Each of={FILTER_OPTIONS} key={(o) => o.key}>
              {(item) => {
                const active = () => filter() === item().key;
                return (
                  <Button
                    testID={`mystic-code-filter-${item().key}`}
                    selected={active()}
                    onPress={() => filter.set(item().key)}
                    class={`h-[30px] px-2.5 rounded-full border items-center justify-center transition-colors ${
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
                      {item().label}
                    </Text>
                  </Button>
                );
              }}
            </Each>
          </View>
        </View>

        <Scroll
          scrollbar={false}
          class="h-[340px] rounded-[8px] border border-border bg-white/50 dark:bg-white/[0.03]"
          contentClass="p-2 gap-1.5"
        >
          {/* 不指定 */}
          <Button
            testID="mystic-code-option-0"
            accessibilityLabel="不指定御主服装"
            onPress={() => {
              props.onSelect(0);
              props.onClose();
            }}
            class={`w-full px-2.5 py-2 rounded-[7px] border flex-row items-center justify-between gap-2 transition-colors ${
              props.selectedId() === 0
                ? "bg-accent border-primary/50"
                : "bg-white/70 border-black/[0.06] hover:bg-black/[0.03] dark:bg-white/[0.04] dark:border-white/[0.08]"
            }`}
          >
            <View class="gap-0.5">
              <Text class="text-[14px] leading-[20px] font-semibold text-foreground">
                不指定（沿用游戏当前）
              </Text>
              <Text class="text-[12px] leading-[16px] text-muted-foreground">
                不限制穿着服装，自动识别当前御主礼装
              </Text>
            </View>
            <If when={props.selectedId() === 0}>
              <StatusBadge text="当前" tone="ok" class="px-1.5 py-0" />
            </If>
          </Button>

          <Each of={filtered()} key={(mc) => String(mc.id)}>
            {(item) => {
              const mc = () => item();
              const isSelected = () => props.selectedId() === mc().id;
              return (
                <Button
                  testID={`mystic-code-option-${mc().id}`}
                  accessibilityLabel={`选择御主服装 ${mc().name}`}
                  onPress={() => {
                    props.onSelect(mc().id);
                    props.onClose();
                  }}
                  class={`w-full px-2.5 py-2 rounded-[7px] border flex-row items-center gap-2.5 transition-colors ${
                    isSelected()
                      ? "bg-accent border-primary/50"
                      : "bg-white/70 border-black/[0.06] hover:bg-black/[0.03] dark:bg-white/[0.04] dark:border-white/[0.08]"
                  }`}
                >
                  <View class="w-[42px] h-[42px] rounded-[6px] overflow-hidden border border-black/[0.08] dark:border-white/[0.1] shrink-0 bg-black/[0.04]">
                    <SafeImage
                      src={
                        mc().has_icon
                          ? catalogImageUrl(props.baseUrl(), "mystic_code", String(mc().id))
                          : ""
                      }
                      label={mc().name}
                      objectFit="cover"
                      class="w-full h-full"
                    />
                  </View>
                  <View class="flex-1 min-w-0 gap-0.5">
                    <View class="flex-row items-center gap-1.5 min-w-0">
                      <Text
                        class="text-[14px] leading-[20px] font-semibold text-foreground"
                        style={{ numberOfLines: 1 }}
                      >
                        {mc().name}
                      </Text>
                      <If when={mc().order_change}>
                        <StatusBadge text="换人" tone="warn" class="px-1.5 py-0" />
                      </If>
                    </View>
                    <View class="flex-row items-center gap-1.5 flex-wrap">
                      <Each of={mc().skills} key={(_, i) => String(i)}>
                        {(sk, idx) => (
                          <Text class="text-[12px] leading-[16px] text-muted-foreground">
                            {`S${idx() + 1} ${mysticCodeSkillSummary(
                              sk(),
                              mc().order_change && idx() === 2,
                            )} (CD${sk().cd})`}
                          </Text>
                        )}
                      </Each>
                    </View>
                  </View>
                  <If when={isSelected()}>
                    <StatusBadge text="当前" tone="ok" class="px-1.5 py-0 shrink-0" />
                  </If>
                </Button>
              );
            }}
          </Each>

          <If when={filtered().length === 0}>
            <View class="py-10 items-center justify-center">
              <Text class="text-[12px] leading-[16px] text-muted-foreground">
                没有匹配的御主服装
              </Text>
            </View>
          </If>
        </Scroll>
      </View>
    </CenteredDialog>
  );
}
