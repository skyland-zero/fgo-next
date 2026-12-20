// 单个编队卡位（参考游戏内布局）：上方纵版从者编队卡面，下方横版概念礼装卡面，各自独立点击编辑。

import { Text, View } from "nsh";
import { Button } from "nsh/base";
import { catalogImageUrl } from "../api";
import type { EquipCatalogItem, FormationSlot, ServantCatalogItem } from "../types";
import { POSITION_LABELS, starText } from "./formationShared";
import { SafeImage } from "./ui";

export function SlotCard(props: {
  index: number;
  slot: () => FormationSlot;
  canEdit: () => boolean;
  onPickServant: () => void;
  onPickEquip: () => void;
  baseUrl: () => string;
  servantOf: (id: string) => ServantCatalogItem | undefined;
  equipOf: (id: string) => EquipCatalogItem | undefined;
  inventoryReady?: () => boolean;
}) {
  const pos = POSITION_LABELS[props.index] ?? `第${props.index + 1}`;
  const group = props.index < 3 ? "前排" : "后排";
  const support = () => props.slot().support;
  const servantId = () => props.slot().servant_id;
  const equipId = () => props.slot().equip_id;
  const servant = () => props.servantOf(servantId());
  const equip = () => props.equipOf(equipId());
  const servantName = () => servant()?.name ?? servantId();
  const equipName = () => equip()?.name ?? equipId();
  const rarity = () => Number(servant()?.rarity ?? 0);
  const invReady = () => Boolean(props.inventoryReady?.());
  const servantMissing = () =>
    !support() && invReady() && Boolean(servantId()) && Boolean(servant()) && !servant()?.owned;
  const equipMissing = () =>
    !support() && invReady() && Boolean(equipId()) && Boolean(equip()) && !equip()?.owned;

  return (
    <View
      testID={`formation-slot-${props.index + 1}`}
      class={`flex-1 min-w-0 flex-col rounded-[8px] border overflow-hidden bg-white/75 dark:bg-white/[0.055] ${
        support()
          ? "border-[#E5C57B]/75 dark:border-[#9A742B]/65"
          : servantId()
            ? "border-black/[0.09] dark:border-white/[0.14]"
            : "border-black/[0.06] dark:border-white/[0.08]"
      }`}
    >
      {/* 柔和卡头：位置 + 先发/支援 + 星级 */}
      <View
        class={`px-2 py-1 border-b flex-row items-center justify-between gap-1 ${
          support()
            ? "bg-[#FEF3C7]/90 dark:bg-[#3A2B12] border-[#E5C57B]/40 dark:border-[#9A742B]/40"
            : "bg-[#0067C0]/[0.08] dark:bg-[#1E3A5F] border-black/[0.05] dark:border-white/[0.08]"
        }`}
      >
        <View class="flex-row items-center gap-1 min-w-0">
          <Text
            class={`text-[12px] leading-[16px] font-semibold shrink-0 ${
              support()
                ? "text-[#9A5B13] dark:text-[#FCD34D]"
                : "text-[#005A9E] dark:text-[#93C5FD]"
            }`}
          >
            {pos}
          </Text>
          <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground shrink-0">
            {support() ? "助战位" : group}
          </Text>
        </View>
        <If when={rarity() > 0}>
          <Text
            class="text-[12px] leading-[16px] text-[#B45309] dark:text-[#FCD34D] shrink-0"
            style={{ numberOfLines: 1 }}
          >
            {starText(rarity())}
          </Text>
        </If>
      </View>

      {/* 上半区：从者编队卡面（点击选择从者，助战位也可指定期望从者） */}
      <Button
        testID={`formation-slot-${props.index + 1}-servant`}
        accessibilityLabel={`${pos} ${support() ? (servantId() ? `助战 ${servantName()}` : "指定助战从者") : servantName() || "选择从者"}`}
        disabled={!props.canEdit()}
        onPress={() => props.onPickServant()}
        class={`relative h-[138px] w-full flex-col items-stretch justify-center overflow-hidden transition-colors duration-150 disabled:opacity-100 ${
          support()
            ? "bg-[#FFFBEB]/70 hover:bg-[#FEF3C7]/75 dark:bg-[#2C2415]/60 dark:hover:bg-[#3A2F1B]/70"
            : "bg-black/[0.015] hover:bg-[#0067C0]/[0.04] dark:bg-white/[0.02] dark:hover:bg-white/[0.05]"
        }`}
      >
        <If when={support() && !servantId()}>
          <View class="flex-1 items-center justify-center gap-1 px-2">
            <Text class="text-[16px] leading-[22px] font-semibold text-[#B45309] dark:text-[#FCD34D]">
              + 助战
            </Text>
            <Text
              class="text-[12px] leading-[16px] font-normal text-muted-foreground text-center"
              style={{ numberOfLines: 2 }}
            >
              留空自动匹配
            </Text>
          </View>
        </If>

        <If when={!support() && !servantId()}>
          <View class="flex-1 items-center justify-center gap-1 px-2">
            <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
              + 选择从者
            </Text>
          </View>
        </If>

        <If when={Boolean(servantId())}>
          <View class="relative flex-1 w-full h-full">
            <SafeImage
              src={catalogImageUrl(props.baseUrl(), "servant_card", servantId())}
              fallbackSrc={
                servant()?.image
                  ? catalogImageUrl(props.baseUrl(), "servant", servantId())
                  : ""
              }
              label={servantName()}
              objectFit="cover"
              objectPosition="50% 18%"
              class="w-full h-full"
            />
            <If when={support()}>
              <View class="absolute left-1.5 top-1.5 px-1.5 py-0.5 rounded-[4px] bg-[#B45309]/85">
                <Text class="text-[12px] leading-[16px] font-normal text-white">
                  指定助战
                </Text>
              </View>
            </If>
            <If when={servantMissing()}>
              <View class="absolute right-1 top-1 px-1.5 py-0.5 rounded-[4px] bg-[#DC2626]/90">
                <Text class="text-[11px] leading-[14px] font-semibold text-white">
                  未拥有
                </Text>
              </View>
            </If>
            <View class="absolute left-0 right-0 bottom-0 px-1.5 py-1 bg-black/55">
              <Text
                class="text-[12px] leading-[16px] font-semibold text-white"
                style={{ numberOfLines: 1 }}
              >
                {servantName()}
              </Text>
              <Text
                class="text-[12px] leading-[16px] font-normal text-white/80"
                style={{ numberOfLines: 1 }}
              >
                {servant()?.class || "从者"}
              </Text>
            </View>
          </View>
        </If>
      </Button>

      {/* 下半区：概念礼装横版卡面（点击选择礼装，助战位也可指定期望礼装） */}
      <Button
        testID={`formation-slot-${props.index + 1}-equip`}
        accessibilityLabel={`${pos} ${support() ? (equipId() ? `助战礼装 ${equipName()}` : "指定助战礼装") : equipName() || "选择礼装"}`}
        disabled={!props.canEdit()}
        onPress={() => props.onPickEquip()}
        class={`relative h-[54px] w-full border-t border-black/[0.06] dark:border-white/[0.08] flex-col items-stretch justify-center overflow-hidden transition-colors duration-150 disabled:opacity-100 ${
          support()
            ? "bg-[#FFFBEB]/45 hover:bg-[#FEF3C7]/70 dark:bg-[#2C2415]/40 dark:hover:bg-[#3A2F1B]/60"
            : "bg-black/[0.02] hover:bg-[#0067C0]/[0.05] dark:bg-white/[0.03] dark:hover:bg-white/[0.07]"
        }`}
      >
        <If when={support() && !equipId()}>
          <View class="flex-1 items-center justify-center px-2">
            <Text class="text-[12px] leading-[16px] font-normal text-[#9A5B13]/85 dark:text-[#FCD34D]/85">
              + 指定礼装
            </Text>
            <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
              留空自动匹配
            </Text>
          </View>
        </If>

        <If when={!support() && !equipId()}>
          <View class="flex-1 items-center justify-center px-2">
            <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground">
              + 选择礼装
            </Text>
          </View>
        </If>

        <If when={Boolean(equipId())}>
          <View class="relative flex-1 w-full h-full">
            <SafeImage
              src={
                equip()?.image
                  ? catalogImageUrl(props.baseUrl(), "equip", equipId())
                  : ""
              }
              label={equipName()}
              objectFit="cover"
              class="w-full h-full"
            />
            <If when={equipMissing()}>
              <View class="absolute right-1 top-1 px-1 py-0 rounded-[4px] bg-[#D97706]/90">
                <Text class="text-[11px] leading-[14px] font-semibold text-white">
                  未拥有
                </Text>
              </View>
            </If>
            <View class="absolute left-0 right-0 bottom-0 px-1.5 py-0.5 bg-black/55">
              <Text
                class="text-[12px] leading-[16px] font-normal text-white"
                style={{ numberOfLines: 1 }}
              >
                {equipName()}
              </Text>
            </View>
          </View>
        </If>
      </Button>
    </View>
  );
}
