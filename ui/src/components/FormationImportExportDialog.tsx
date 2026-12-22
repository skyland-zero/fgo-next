// 编队文件（1–10 栏）导入前预览确认框。
// 统一复用 nsh/base Dialog 与共享 MiniSwitch / ActionButton / StatusBadge。

import { Scroll, Text, View } from "nsh";
import { Dialog } from "nsh/base";
import type {
  EquipCatalogItem,
  MysticCodeCatalogItem,
  ServantCatalogItem,
} from "../types";
import {
  SMART_SLOT,
  countFormationEntries,
  type ParsedFormationImport,
} from "./formationShared";
import {
  ActionButton,
  GROUP_CARD_CLASS,
  MiniSwitch,
  StatusBadge,
} from "./ui";

export interface PendingFormationImport {
  sourceLabel: string;
  parsed: ParsedFormationImport;
}

export function FormationImportConfirmDialog(props: {
  pending: () => PendingFormationImport | null;
  saveNow: () => boolean;
  dirty: () => boolean;
  servantMap: () => Map<string, ServantCatalogItem>;
  equipMap: () => Map<string, EquipCatalogItem>;
  mysticCodeMap: () => Map<number, MysticCodeCatalogItem>;
  onChangeSaveNow: (val: boolean) => void;
  onConfirm: () => void;
  onClose: () => void;
}) {
  const unknownCounts = () => {
    const p = props.pending()?.parsed;
    if (!p) return { servants: 0, equips: 0 };
    const list = p.formations.filter((f) => p.includedSlots.includes(f.slot));
    const missingServants = new Set<string>();
    const missingEquips = new Set<string>();
    const sm = props.servantMap();
    const em = props.equipMap();
    for (const f of list) {
      for (const s of f.slots) {
        if (sm.size > 0 && s.servant_id && !sm.has(s.servant_id)) missingServants.add(s.servant_id);
        if (em.size > 0 && s.equip_id && !em.has(s.equip_id)) missingEquips.add(s.equip_id);
      }
    }
    return { servants: missingServants.size, equips: missingEquips.size };
  };

  const mysticCodeLabel = (id?: number) => {
    const n = Number(id ?? 0);
    if (!n) return "不指定";
    return props.mysticCodeMap().get(n)?.name ?? `礼装 #${n}`;
  };

  const stats = () => {
    const p = props.pending()?.parsed;
    if (!p) return { nonEmpty: 0, servants: 0, equips: 0 };
    let nonEmpty = 0;
    let servants = 0;
    let equips = 0;
    for (const f of p.formations) {
      if (!p.includedSlots.includes(f.slot)) continue;
      const c = countFormationEntries(f);
      if (c.hasAny) nonEmpty += 1;
      servants += c.servants;
      equips += c.equips;
    }
    return { nonEmpty, servants, equips };
  };

  return (
    <Dialog
      testID="formation-io-confirm-dialog"
      open={props.pending() !== null}
      role="alertdialog"
      animation="fade"
      accessibilityLabel="确认导入编队文件"
      accessibilityDescription="请核对导入的编队内容与覆盖范围。"
      onOpenChange={(e) => {
        if (!e.open) props.onClose();
      }}
      backdropClass="bg-black/25 transition-opacity duration-150 ease-out"
      class="m-auto max-w-[92%] w-[460px] bg-card border border-border rounded-[10px] shadow-xl overflow-hidden"
    >
      <If when={props.pending() !== null}>
        {(() => {
          const item = () => props.pending()!;
          const parsed = () => item().parsed;
          const isFull = () => parsed().includedSlots.length === SMART_SLOT;
          const previewList = () =>
            parsed().formations.filter((f) => parsed().includedSlots.includes(f.slot));

          return (
            <View class="p-4 gap-3">
              <View class="flex-row items-center justify-between gap-2">
                <View class="flex-1 min-w-0 gap-0.5">
                  <Text class="text-[16px] leading-[22px] font-semibold text-foreground">
                    {isFull() ? "确认导入第 1–10 栏编队？" : "确认导入编队文件？"}
                  </Text>
                  <Text
                    class="text-[12px] leading-[16px] text-muted-foreground"
                    style={{ numberOfLines: 1 }}
                  >
                    {`来源：${item().sourceLabel}`}
                  </Text>
                </View>
                <StatusBadge
                  text={`${parsed().includedSlots.length} 栏`}
                  tone="warn"
                  class="px-2 shrink-0"
                />
              </View>

              <View class="gap-2">
                <Text class="text-[13px] leading-[19px] text-muted-foreground">
                  {isFull()
                    ? `检测到全部 1–10 栏编队配置（其中 ${stats().nonEmpty} 栏已配置，共 ${stats().servants} 名从者 / ${stats().equips} 张礼装）。确认后将覆盖本地第 1–10 栏编队。`
                    : `检测到 ${parsed().includedSlots.length} 栏编队配置（其中 ${stats().nonEmpty} 栏已配置，共 ${stats().servants} 名从者 / ${stats().equips} 张礼装）。确认后将覆盖文件中包含的栏位，未包含的栏位保持不变。`}
                </Text>

                <View class={`${GROUP_CARD_CLASS} max-h-[224px]`}>
                  <Scroll scrollbar={false} class="max-h-[224px]" contentClass="py-1">
                    <Each of={previewList()} key={(f) => String(f.slot)}>
                      {(f, idx) => {
                        const c = () => countFormationEntries(f());
                        const isSmart = () => f().slot === SMART_SLOT;
                        return (
                          <View
                            class={`px-3 py-1.5 flex-row items-center justify-between gap-2 ${
                              idx() > 0
                                ? "border-t border-black/[0.055] dark:border-white/[0.07]"
                                : ""
                            }`}
                          >
                            <View class="flex-row items-center gap-1.5 flex-1 min-w-0">
                              <Text
                                class="text-[13px] leading-[18px] text-foreground min-w-0 shrink"
                                style={{ numberOfLines: 1 }}
                              >
                                {isSmart()
                                  ? `第 ${SMART_SLOT} 栏 · ${f().name || "智能编队"}`
                                  : `编队 ${f().slot} · ${f().name}`}
                              </Text>
                              <If when={isSmart()}>
                                <StatusBadge text="智能" tone="info" class="px-1.5 py-0 shrink-0" />
                              </If>
                            </View>
                            <Text
                              class="text-[11px] leading-[15px] text-muted-foreground shrink-0"
                              style={{ fontVariant: ["tabular-nums"] }}
                            >
                              {c().hasAny
                                ? `${c().servants}从者 · ${c().equips}礼装 · ${mysticCodeLabel(f().mystic_code_id)}`
                                : "空编队"}
                            </Text>
                          </View>
                        );
                      }}
                    </Each>
                  </Scroll>
                </View>
              </View>

              <If when={unknownCounts().servants > 0 || unknownCounts().equips > 0}>
                <View class="px-3 py-2 rounded-[7px] bg-[#EBF3FC] dark:bg-[#1E3A5F]/60 border border-[#0067C0]/20">
                  <Text class="text-[12px] leading-[16px] text-[#005A9E] dark:text-[#93C5FD]">
                    {`提示：包含 ${unknownCounts().servants} 个未在当前从者图鉴中找到的 ID、${unknownCounts().equips} 个未找到的礼装 ID，导入后仍会保留原始 ID。`}
                  </Text>
                </View>
              </If>

              <If when={props.dirty()}>
                <View class="px-3 py-2 rounded-[7px] bg-[#FEF3C7] dark:bg-[#3A2B12] border border-[#D97706]/30 dark:border-[#F59E0B]/35">
                  <Text class="text-[12px] leading-[16px] text-[#92400E] dark:text-[#FCD34D]">
                    检测到当前有未保存的本地修改，覆盖对应栏位后这些修改会丢失。
                  </Text>
                </View>
              </If>

              <View class="flex-row items-center justify-between gap-2 pt-0.5">
                <View class="flex-row items-center gap-2">
                  <MiniSwitch
                    testID="formation-io-save-now-switch"
                    label="导入后立即保存"
                    checked={props.saveNow()}
                    onChange={(v) => props.onChangeSaveNow(v)}
                  />
                  <Text class="text-[12px] leading-[16px] text-muted-foreground">
                    导入后立即保存
                  </Text>
                </View>

                <View class="flex-row items-center gap-2">
                  <ActionButton
                    testID="formation-io-cancel-btn"
                    label="取消"
                    size="sm"
                    variant="outline"
                    onPress={() => props.onClose()}
                  />
                  <ActionButton
                    testID="formation-io-confirm-btn"
                    label="确认导入并覆盖"
                    size="sm"
                    variant="destructive"
                    onPress={() => props.onConfirm()}
                  />
                </View>
              </View>
            </View>
          );
        })()}
      </If>
    </Dialog>
  );
}
