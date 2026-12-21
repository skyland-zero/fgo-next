// 编队 JSON 导入/导出弹框：粘贴 JSON 解析框 + 导入前预览确认框。
// 统一复用 nsh/base Dialog / Editor / Select / Switch 原语。

import { Scroll, Text, View } from "nsh";
import { Dialog, Editor, type SelectItem } from "nsh/base";
import { catalogImageUrl } from "../api";
import type {
  EquipCatalogItem,
  Formation,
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
  SafeImage,
  SelectBox,
  StatusBadge,
} from "./ui";

export interface PendingFormationImport {
  sourceLabel: string;
  parsed: ParsedFormationImport;
}

export function FormationPasteImportDialog(props: {
  open: () => boolean;
  text: () => string;
  error: () => string;
  onChangeText: (val: string) => void;
  onFillFromClipboard: () => void;
  onParse: () => void;
  onClose: () => void;
}) {
  return (
    <Dialog
      testID="formation-paste-import-dialog"
      open={props.open()}
      role="dialog"
      animation="fade"
      accessibilityLabel="粘贴 JSON 导入编队"
      accessibilityDescription="粘贴单队 JSON 或完整编队配置 JSON，解析并预览后再确认覆盖。"
      onOpenChange={(e) => {
        if (!e.open) props.onClose();
      }}
      backdropClass="bg-black/25 transition-opacity duration-150 ease-out"
      class="m-auto max-w-[92%] w-[520px] bg-card border border-border rounded-[10px] shadow-xl overflow-hidden"
    >
      <View class="p-4 gap-3">
        <View class="flex-row items-start justify-between gap-2">
          <View class="flex-1 min-w-0 gap-1">
            <Text class="text-[16px] leading-[22px] font-semibold text-foreground">
              粘贴 JSON 导入编队
            </Text>
            <Text class="text-[12px] leading-[17px] text-muted-foreground">
              支持单队对象（含 slots）、编队数组，或完整的 formations.json 格式；下一步将预览并确认覆盖位置。
            </Text>
          </View>
          <ActionButton
            testID="formation-paste-fill-btn"
            label="填入剪贴板"
            size="xs"
            variant="secondary"
            onPress={() => props.onFillFromClipboard()}
          />
        </View>

        <View class="h-[240px] rounded-[8px] border border-input bg-[#F8FAFC] dark:bg-[#171A20] overflow-hidden">
          <Editor
            testID="formation-paste-editor"
            accessibilityLabel="编队 JSON 输入框"
            value={props.text()}
            language="json"
            placeholder={'例如：{"slot": 1, "name": "周回主力", "mystic_code_id": 0, "slots": [...]}'}
            lineNumbers
            softWrap
            tabSize={2}
            fontSize={12}
            lineHeight={18}
            folding={false}
            autoClose
            autoIndent
            scrollBeyondLastLine={false}
            class="flex-1 h-full"
            classes={{
              gutter: "px-2 bg-black/[0.025] dark:bg-white/[0.03]",
              lineNumber: "text-muted-foreground/70",
              activeLineNumber: "text-foreground font-medium",
              content: "px-2 py-1.5",
              activeLine: "bg-black/[0.03] dark:bg-white/[0.04]",
              selection: "bg-primary/20",
              caret: "bg-foreground",
            }}
            onChange={(e) => props.onChangeText(e.value)}
          />
        </View>

        <If when={Boolean(props.error())}>
          <View
            testID="formation-paste-error"
            class="px-3 py-2 rounded-[7px] bg-[#FDE8E8]/90 dark:bg-[#3F1919] border border-[#FCA5A5]/45"
          >
            <Text class="text-[12px] leading-[17px] text-[#B91C1C] dark:text-[#FCA5A5]">
              {props.error()}
            </Text>
          </View>
        </If>

        <View class="flex-row items-center justify-end gap-2 pt-0.5">
          <ActionButton
            testID="formation-paste-cancel-btn"
            label="取消"
            size="sm"
            variant="outline"
            onPress={() => props.onClose()}
          />
          <ActionButton
            testID="formation-paste-parse-btn"
            label="解析并预览"
            size="sm"
            variant="primary"
            disabled={!props.text().trim()}
            onPress={() => props.onParse()}
          />
        </View>
      </View>
    </Dialog>
  );
}

export function FormationImportConfirmDialog(props: {
  pending: () => PendingFormationImport | null;
  targetSlot: () => number;
  saveNow: () => boolean;
  dirty: () => boolean;
  formations: () => Formation[];
  baseUrl: () => string;
  servantMap: () => Map<string, ServantCatalogItem>;
  equipMap: () => Map<string, EquipCatalogItem>;
  mysticCodeMap: () => Map<number, MysticCodeCatalogItem>;
  onChangeTargetSlot: (slot: number) => void;
  onChangeSaveNow: (val: boolean) => void;
  onConfirm: () => void;
  onClose: () => void;
}) {
  const slotItems = (): SelectItem[] =>
    [1, 2, 3, 4, 5, 6, 7, 8, 9].map((n) => {
      const f = props.formations().find((x) => x.slot === n);
      const label = f?.name && f.name !== `编队 ${n}` ? `编队 ${n} · ${f.name}` : `编队 ${n}`;
      return { value: String(n), title: label };
    });

  const unknownCounts = () => {
    const p = props.pending()?.parsed;
    if (!p) return { servants: 0, equips: 0 };
    const list =
      p.kind === "single"
        ? [p.formation]
        : p.formations.filter((f) => p.includedSlots.includes(f.slot));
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

  const targetExisting = () =>
    props.formations().find((x) => x.slot === props.targetSlot());
  const targetHasData = () => {
    const f = targetExisting();
    return f ? countFormationEntries(f).hasAny : false;
  };
  const mysticCodeLabel = (id?: number) => {
    const n = Number(id ?? 0);
    if (!n) return "不指定";
    return props.mysticCodeMap().get(n)?.name ?? `礼装 #${n}`;
  };
  const allStats = () => {
    const p = props.pending()?.parsed;
    if (!p || p.kind !== "all") return { nonEmpty: 0, servants: 0, equips: 0 };
    let nonEmpty = 0;
    let servants = 0;
    let equips = 0;
    for (const f of p.formations) {
      if (f.slot >= SMART_SLOT || !p.includedSlots.includes(f.slot)) continue;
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
      accessibilityLabel="确认导入编队 JSON"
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
          const isAll = () => item().parsed.kind === "all";
          return (
            <View class="p-4 gap-3">
              <View class="flex-row items-center justify-between gap-2">
                <View class="flex-1 min-w-0 gap-0.5">
                  <Text class="text-[16px] leading-[22px] font-semibold text-foreground">
                    {isAll() ? "确认导入全部编队？" : "确认导入单队编队？"}
                  </Text>
                  <Text
                    class="text-[12px] leading-[16px] text-muted-foreground"
                    style={{ numberOfLines: 1 }}
                  >
                    {`来源：${item().sourceLabel}`}
                  </Text>
                </View>
                <StatusBadge
                  text={isAll() ? "全部编队" : "单队编队"}
                  tone={isAll() ? "warn" : "info"}
                  class="px-2 shrink-0"
                />
              </View>

              <If
                when={item().parsed.kind === "single"}
                else={
                  (() => {
                    const parsedAll = () =>
                      item().parsed as Extract<ParsedFormationImport, { kind: "all" }>;
                    const previewList = () =>
                      parsedAll().formations.filter(
                        (f) => f.slot < SMART_SLOT && parsedAll().includedSlots.includes(f.slot),
                      );
                    return (
                      <View class="gap-2">
                        <Text class="text-[13px] leading-[19px] text-muted-foreground">
                          {`检测到 ${parsedAll().includedSlots.length} 栏编队配置（其中 ${allStats().nonEmpty} 栏已配置，共 ${allStats().servants} 名从者 / ${allStats().equips} 张礼装）。确认后将覆盖对应的第 1–9 栏，第 10 栏智能编队保持不变。`}
                        </Text>

                        <View class={`${GROUP_CARD_CLASS} max-h-[192px]`}>
                          <Scroll scrollbar={false} class="max-h-[192px]" contentClass="py-1">
                            <Each of={previewList()} key={(f) => String(f.slot)}>
                              {(f, idx) => {
                                const c = () => countFormationEntries(f());
                                return (
                                  <View
                                    class={`px-3 py-1.5 flex-row items-center justify-between gap-2 ${
                                      idx() > 0
                                        ? "border-t border-black/[0.055] dark:border-white/[0.07]"
                                        : ""
                                    }`}
                                  >
                                    <Text
                                      class="text-[13px] leading-[18px] text-foreground flex-1 min-w-0"
                                      style={{ numberOfLines: 1 }}
                                    >
                                      {`编队 ${f().slot} · ${f().name}`}
                                    </Text>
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

                        <If when={parsedAll().hasSmartSlot}>
                          <Text class="text-[11px] leading-[16px] text-muted-foreground">
                            提示：JSON 中包含第 10 栏（智能编队），导入时将保留本地只读智能编队。
                          </Text>
                        </If>
                      </View>
                    );
                  })()
                }
              >
                {(() => {
                  const f = () =>
                    (item().parsed as Extract<ParsedFormationImport, { kind: "single" }>)
                      .formation;
                  const c = () => countFormationEntries(f());
                  return (
                    <View class="gap-2.5">
                      <View class="p-3 rounded-[8px] border border-border bg-[#F7F9FB] dark:bg-white/[0.04] gap-2">
                        <View class="flex-row items-center justify-between gap-2">
                          <Text
                            class="text-[14px] leading-[20px] font-semibold text-foreground flex-1 min-w-0"
                            style={{ numberOfLines: 1 }}
                          >
                            {f().name}
                          </Text>
                          <Text
                            class="text-[11px] leading-[15px] text-muted-foreground shrink-0"
                            style={{ fontVariant: ["tabular-nums"] }}
                          >
                            {`${c().servants} 从者 · ${c().equips} 礼装`}
                          </Text>
                        </View>

                        <View class="flex-row items-center gap-1.5">
                          <Each of={f().slots} key={(_, i) => String(i)}>
                            {(slotItem) => {
                              const s = () => slotItem();
                              const sv = () =>
                                s().servant_id
                                  ? props.servantMap().get(s().servant_id)
                                  : undefined;
                              return (
                                <View
                                  class={`relative w-[42px] h-[42px] rounded-[6px] overflow-hidden border items-center justify-center bg-black/[0.04] ${
                                    s().support
                                      ? "border-[#D97706]"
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
                                      src={
                                        sv()?.image
                                          ? catalogImageUrl(
                                              props.baseUrl(),
                                              "servant",
                                              s().servant_id,
                                            )
                                          : ""
                                      }
                                      label={sv()?.name ?? s().servant_id}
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

                        <Text class="text-[12px] leading-[16px] text-muted-foreground">
                          {`御主服装：${mysticCodeLabel(f().mystic_code_id)}`}
                        </Text>
                      </View>

                      <View class="flex-row items-center justify-between gap-3">
                        <Text class="text-[13px] leading-[18px] text-foreground shrink-0">
                          导入到栏位
                        </Text>
                        <View class="w-[210px]">
                          <SelectBox
                            testID="formation-io-target-slot"
                            accessibilityLabel="选择导入目标栏位"
                            items={slotItems()}
                            value={String(props.targetSlot())}
                            onChange={(v) => {
                              const n = Number.parseInt(v, 10);
                              if (n >= 1 && n < SMART_SLOT) props.onChangeTargetSlot(n);
                            }}
                          />
                        </View>
                      </View>

                      <If when={targetHasData()}>
                        <Text class="text-[12px] leading-[16px] text-[#92400E] dark:text-[#FCD34D]">
                          {`编队 ${props.targetSlot()} 当前已有配置，导入后将被覆盖。`}
                        </Text>
                      </If>
                    </View>
                  );
                })()}
              </If>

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
                    {isAll()
                      ? "检测到当前有未保存的本地修改，覆盖全部编队后这些修改会丢失。"
                      : "检测到当前有未保存的本地修改，其他栏位的草稿会保留。"}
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
                    variant={isAll() ? "destructive" : "primary"}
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
