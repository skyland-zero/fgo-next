// 编队卡位选择弹窗：搜索从者/礼装、拥有标记、设为助战位与清除卡位。

import { effect, Scroll, signal, Text, View } from "nsh";
import { Button } from "nsh/base";
import type { EquipCatalogItem, FormationSlot, ServantCatalogItem } from "../types";
import { ActionButton, CenteredDialog, FieldInput, StatusBadge } from "./ui";
import { POSITION_LABELS, starText } from "./formationShared";

function ownedBadge(item: { owned: boolean }) {
  if (item.owned) return <StatusBadge text="已拥有" tone="ok" class="px-1 py-0" />;
  return <StatusBadge text="未拥有" tone="neutral" class="px-1 py-0" />;
}

export function FormationPicker(props: {
  index: () => number | null;
  formationTitle: () => string;
  slot: () => FormationSlot;
  slots: () => FormationSlot[];
  canEdit: () => boolean;
  baseUrl: () => string;
  servants: () => ServantCatalogItem[];
  equips: () => EquipCatalogItem[];
  catalogError: () => string;
  catalogLoading: () => boolean;
  onReloadCatalog: () => void;
  onPickServant: (id: string) => void;
  onPickEquip: (id: string) => void;
  onClearEquip: () => void;
  onSetSupport: () => void;
  onClearSlot: () => void;
  onClose: () => void;
}) {
  const servantQuery = signal("");
  const equipQuery = signal("");
  let prevIndex: number | null = null;
  effect(() => {
    const idx = props.index();
    if (idx !== prevIndex) {
      prevIndex = idx;
      servantQuery.set("");
      equipQuery.set("");
    }
  });

  const slotNumber = () => {
    const idx = props.index();
    return idx === null ? 0 : idx + 1;
  };
  const positionLabel = () => POSITION_LABELS[slotNumber() - 1] ?? "卡位";

  const usedElsewhere = (servantId: string): number => {
    const idx = props.index();
    const list = props.slots();
    for (let i = 0; i < list.length; i++) {
      if (i !== idx && list[i]?.servant_id === servantId) return i + 1;
    }
    return 0;
  };

  const filteredServants = () => {
    const q = servantQuery().trim().toLowerCase();
    const list = props.servants().filter((s) => {
      if (!q) return true;
      return (
        s.name.toLowerCase().includes(q) ||
        s.class.toLowerCase().includes(q) ||
        String(s.id).includes(q) ||
        String(s.collection_no).includes(q)
      );
    });
    const sorted = [...list].sort(
      (a, b) =>
        Number(Boolean(b.owned)) - Number(Boolean(a.owned)) ||
        (a.collection_no ?? 0) - (b.collection_no ?? 0) ||
        String(a.id).localeCompare(String(b.id)),
    );
    return sorted.slice(0, 100);
  };
  const servantTotal = () => {
    const q = servantQuery().trim().toLowerCase();
    if (!q) return props.servants().length;
    return props.servants().filter((s) => {
      return (
        s.name.toLowerCase().includes(q) ||
        s.class.toLowerCase().includes(q) ||
        String(s.id).includes(q) ||
        String(s.collection_no).includes(q)
      );
    }).length;
  };

  const filteredEquips = () => {
    const q = equipQuery().trim().toLowerCase();
    const list = props.equips().filter((e) => {
      if (!q) return true;
      return (
        e.name.toLowerCase().includes(q) ||
        String(e.filter_tag ?? "").toLowerCase().includes(q) ||
        String(e.id).includes(q) ||
        String(e.collection_no).includes(q)
      );
    });
    const sorted = [...list].sort(
      (a, b) =>
        Number(Boolean(b.owned)) - Number(Boolean(a.owned)) ||
        (a.collection_no ?? 0) - (b.collection_no ?? 0) ||
        String(a.id).localeCompare(String(b.id)),
    );
    return sorted.slice(0, 100);
  };
  const equipTotal = () => {
    const q = equipQuery().trim().toLowerCase();
    if (!q) return props.equips().length;
    return props.equips().filter((e) => {
      return (
        e.name.toLowerCase().includes(q) ||
        String(e.filter_tag ?? "").toLowerCase().includes(q) ||
        String(e.id).includes(q) ||
        String(e.collection_no).includes(q)
      );
    }).length;
  };

  const currentServantName = () => {
    const id = props.slot().servant_id;
    if (!id) return "未选择";
    return (
      props.servants().find((s) => s.id === id)?.name ?? id
    );
  };
  const currentEquipName = () => {
    const id = props.slot().equip_id;
    if (!id) return "未装备";
    return props.equips().find((e) => e.id === id)?.name ?? id;
  };

  return (
    <CenteredDialog
      open={props.index() !== null}
      onOpenChange={(e) => {
        if (!e.open) props.onClose();
      }}
      testID="formation-picker-dialog"
      panelTestID="formation-picker-panel"
      accessibilityLabel="选择从者与礼装"
    >
      <View class="flex-col gap-2 p-3">
        <View class="flex-row items-center justify-between gap-2">
          <View class="gap-0.5 min-w-0">
            <Text class="text-[14px] font-medium text-foreground">
              {positionLabel()} · 选择从者与礼装
            </Text>
            <Text
              class="text-[11px] font-normal text-muted-foreground"
              style={{ numberOfLines: 1 }}
            >
              {props.formationTitle()}
            </Text>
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
          <View class="px-3 py-3 rounded-[7px] bg-[#FFF8E7] dark:bg-[#2C261B] border border-[#E2C27A] dark:border-[#8F6E2E] gap-1.5">
            <Text class="text-[12.5px] font-medium text-[#B7812A] dark:text-[#F0C36A]">
              此卡位为助战位（+ 助战）
            </Text>
            <Text class="text-[11.5px] font-normal text-muted-foreground leading-[1.5]">
              助战位不保存固定从者与礼装。可在其他卡位点击「设为助战位」来移动助战位。
            </Text>
          </View>
        </If>

        <If when={!props.slot().support}>
          <View class="flex-row items-center justify-between gap-2 px-2.5 py-1.5 rounded-[6px] bg-[#F4F8FD] dark:bg-white/[0.04]">
            <View class="flex-1 min-w-0 gap-0.5">
              <Text class="text-[11px] text-muted-foreground" style={{ numberOfLines: 1 }}>
                当前从者：{currentServantName()}
              </Text>
              <Text class="text-[11px] text-muted-foreground" style={{ numberOfLines: 1 }}>
                当前礼装：{currentEquipName()}
              </Text>
            </View>
            <Text class="text-[10.5px] text-muted-foreground">草稿</Text>
          </View>

          {/* 从者选择 */}
          <View class="gap-1">
            <View class="flex-row items-center justify-between gap-2">
              <Text class="text-[12px] font-medium text-foreground">选择从者</Text>
              <Text class="text-[10.5px] text-muted-foreground">
                {servantTotal()} 项
              </Text>
            </View>
            <FieldInput
              testID="formation-picker-servant-search"
              accessibilityLabel="搜索从者"
              value={servantQuery()}
              placeholder="搜索从者（名称 / 职阶 / 编号）"
              onChange={(v) => servantQuery.set(v)}
            />
            <If when={Boolean(props.catalogError())}>
              <View class="flex-row items-center justify-between gap-2 px-2 py-1 rounded-[5px] bg-[#FEF3C7] dark:bg-[#3A2B12]">
                <Text class="flex-1 text-[10.5px] text-[#9A5B13] dark:text-[#FCD34D]">
                  {props.catalogError().includes("从者")
                    ? props.catalogError()
                    : `从者目录加载失败：${props.catalogError()}`}
                </Text>
                <ActionButton
                  label="重试"
                  size="xs"
                  variant="ghost"
                  onPress={() => props.onReloadCatalog()}
                />
              </View>
            </If>
            <Scroll
              scrollbar={false}
              class="h-[118px] rounded-[6px] border border-border bg-card"
              contentClass="p-1 gap-0.5"
            >
              <Each of={filteredServants()} key={(s) => s.id}>
                {(item) => {
                  const s = () => item();
                  const selected = () => props.slot().servant_id === s().id;
                  const usedAt = () => usedElsewhere(s().id);
                  return (
                    <Button
                      testID={`formation-picker-servant-${s().id}`}
                      accessibilityLabel={`选择从者 ${s().name}`}
                      disabled={usedAt() > 0}
                      onPress={() => props.onPickServant(s().id)}
                      class={`w-full px-2 py-1 rounded-[5px] flex-row items-center justify-between gap-1.5 transition-colors duration-100 ${
                        selected()
                          ? "bg-accent border border-primary/30"
                          : "bg-transparent hover:bg-black/[0.04] dark:hover:bg-white/[0.06]"
                      } disabled:opacity-50`}
                    >
                      <View class="flex-1 min-w-0 flex-row items-center gap-1.5">
                        <View class="w-[22px] h-[22px] rounded-[4px] bg-[#DCEAF9] dark:bg-[#1B2634] items-center justify-center shrink-0">
                          <Text class="text-[10px] font-medium text-[#2F6EA8] dark:text-[#9CC4EC]">
                            {s().name.slice(0, 1)}
                          </Text>
                        </View>
                        <View class="flex-1 min-w-0 gap-0.5">
                          <Text
                            class="text-[11.5px] font-medium text-foreground"
                            style={{ numberOfLines: 1 }}
                          >
                            {s().name}
                          </Text>
                          <Text
                            class="text-[10px] text-muted-foreground"
                            style={{ numberOfLines: 1 }}
                          >
                            {s().class} · #{s().collection_no} ·{" "}
                            <Text class="text-[#C9971C] dark:text-[#F0C36A]">
                              {starText(s().rarity)}
                            </Text>
                            {usedAt() > 0 ? ` · 已编入第${usedAt()}位` : ""}
                          </Text>
                        </View>
                      </View>
                      {ownedBadge(s())}
                    </Button>
                  );
                }}
              </Each>
              <If when={filteredServants().length === 0}>
                <View class="py-5 items-center justify-center">
                  <Text class="text-[11.5px] text-muted-foreground">
                    {props.catalogLoading()
                      ? "正在加载从者目录…"
                      : props.servants().length === 0
                        ? "从者目录为空或不可用"
                        : "没有匹配的从者"}
                  </Text>
                </View>
              </If>
            </Scroll>
            <If when={servantTotal() > filteredServants().length}>
              <Text class="text-[10px] text-muted-foreground">
                仅显示前 {filteredServants().length} / {servantTotal()} 项，输入关键词可缩小范围
              </Text>
            </If>
          </View>

          {/* 礼装选择 */}
          <View class="gap-1">
            <View class="flex-row items-center justify-between gap-2">
              <Text class="text-[12px] font-medium text-foreground">选择礼装</Text>
              <View class="flex-row items-center gap-1">
                <Text class="text-[10.5px] text-muted-foreground">
                  {equipTotal()} 项
                </Text>
                <ActionButton
                  testID="formation-picker-equip-clear"
                  label="不使用礼装"
                  size="xs"
                  variant="ghost"
                  disabled={!props.canEdit()}
                  onPress={() => props.onClearEquip()}
                />
              </View>
            </View>
            <FieldInput
              testID="formation-picker-equip-search"
              accessibilityLabel="搜索礼装"
              value={equipQuery()}
              placeholder="搜索礼装（名称 / 标签 / 编号）"
              onChange={(v) => equipQuery.set(v)}
            />
            <If when={Boolean(props.catalogError())}>
              <View class="flex-row items-center justify-between gap-2 px-2 py-1 rounded-[5px] bg-[#FEF3C7] dark:bg-[#3A2B12]">
                <Text class="flex-1 text-[10.5px] text-[#9A5B13] dark:text-[#FCD34D]">
                  {props.catalogError().includes("礼装")
                    ? props.catalogError()
                    : `礼装目录加载失败：${props.catalogError()}`}
                </Text>
                <ActionButton
                  label="重试"
                  size="xs"
                  variant="ghost"
                  onPress={() => props.onReloadCatalog()}
                />
              </View>
            </If>
            <Scroll
              scrollbar={false}
              class="h-[92px] rounded-[6px] border border-border bg-card"
              contentClass="p-1 gap-0.5"
            >
              <Each of={filteredEquips()} key={(e) => e.id}>
                {(item) => {
                  const e = () => item();
                  const selected = () => props.slot().equip_id === e().id;
                  return (
                    <Button
                      testID={`formation-picker-equip-${e().id}`}
                      accessibilityLabel={`选择礼装 ${e().name}`}
                      onPress={() => props.onPickEquip(e().id)}
                      class={`w-full px-2 py-1 rounded-[5px] flex-row items-center justify-between gap-1.5 transition-colors duration-100 ${
                        selected()
                          ? "bg-accent border border-primary/30"
                          : "bg-transparent hover:bg-black/[0.04] dark:hover:bg-white/[0.06]"
                      }`}
                    >
                      <View class="flex-1 min-w-0 flex-row items-center gap-1.5">
                        <View class="w-[22px] h-[22px] rounded-[4px] bg-[#F4ECDD] dark:bg-[#2E281C] items-center justify-center shrink-0">
                          <Text class="text-[10px] font-medium text-[#B7812A] dark:text-[#F0C36A]">
                            礼
                          </Text>
                        </View>
                        <View class="flex-1 min-w-0 gap-0.5">
                          <Text
                            class="text-[11.5px] font-medium text-foreground"
                            style={{ numberOfLines: 1 }}
                          >
                            {e().name}
                          </Text>
                          <Text
                            class="text-[10px] text-muted-foreground"
                            style={{ numberOfLines: 1 }}
                          >
                            #{e().collection_no}
                            {e().filter_tag ? ` · ${e().filter_tag}` : ""} ·{" "}
                            <Text class="text-[#C9971C] dark:text-[#F0C36A]">
                              {starText(e().rarity)}
                            </Text>
                          </Text>
                        </View>
                      </View>
                      {ownedBadge(e())}
                    </Button>
                  );
                }}
              </Each>
              <If when={filteredEquips().length === 0}>
                <View class="py-4 items-center justify-center">
                  <Text class="text-[11.5px] text-muted-foreground">
                    {props.catalogLoading()
                      ? "正在加载礼装目录…"
                      : props.equips().length === 0
                        ? "礼装目录为空或不可用"
                        : "没有匹配的礼装"}
                  </Text>
                </View>
              </If>
            </Scroll>
            <If when={equipTotal() > filteredEquips().length}>
              <Text class="text-[10px] text-muted-foreground">
                仅显示前 {filteredEquips().length} / {equipTotal()} 项，输入关键词可缩小范围
              </Text>
            </If>
          </View>
        </If>

        {/* 底部操作 */}
        <View class="flex-row items-center justify-between gap-1.5 pt-0.5 flex-wrap">
          <View class="flex-row items-center gap-1 flex-wrap">
            <If when={!props.slot().support}>
              <ActionButton
                testID="formation-picker-set-support"
                label="设为助战位"
                size="xs"
                variant="secondary"
                disabled={!props.canEdit()}
                onPress={() => props.onSetSupport()}
              />
              <ActionButton
                testID="formation-picker-clear-slot"
                label="清除卡位"
                size="xs"
                variant="ghost"
                disabled={!props.canEdit()}
                onPress={() => props.onClearSlot()}
              />
            </If>
          </View>
          <ActionButton
            testID="formation-picker-done"
            label="完成"
            size="xs"
            variant="primary"
            onPress={() => props.onClose()}
          />
        </View>
      </View>
    </CenteredDialog>
  );
}
