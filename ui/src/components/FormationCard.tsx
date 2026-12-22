// 单个编队卡位（参考游戏内布局）：上方纵版从者编队卡面，下方横版概念礼装卡面，各自独立点击编辑。

import { Text, View } from "nsh";
import { Button } from "nsh/base";
import { catalogImageUrl } from "../api";
import type { EquipCatalogItem, FormationSlot, ServantCatalogItem } from "../types";
import {
  POSITION_LABELS,
  nextServantCardStage,
  resolveServantCardStage,
  servantCardStageLabel,
  starText,
} from "./formationShared";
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
  cardStage?: () => string;
  onCycleCardStage?: (nextStem: string) => void;
  inventoryReady?: () => boolean;
  compact?: () => boolean;
  ultraCompact?: () => boolean;
  layout?: () => "vertical" | "horizontal";
}) {
  const pos = POSITION_LABELS[props.index] ?? `第${props.index + 1}`;
  const support = () => props.slot().support;
  const compact = () => Boolean(props.compact?.());
  const ultra = () => Boolean(props.ultraCompact?.());
  const horizontal = () => props.layout?.() === "horizontal";
  const servantId = () => props.slot().servant_id;
  const equipId = () => props.slot().equip_id;
  const servant = () => props.servantOf(servantId());
  const equip = () => props.equipOf(equipId());
  const servantName = () => servant()?.name ?? servantId();
  const equipName = () => equip()?.name ?? equipId();
  const rarity = () => Number(servant()?.rarity ?? 0);
  const invReady = () => Boolean(props.inventoryReady?.());
  const cardList = () => servant()?.cards ?? [];
  const activeStage = () =>
    resolveServantCardStage(servantId(), cardList(), props.cardStage?.());
  const hasMultiStage = () =>
    Boolean(servantId()) && cardList().length > 1 && Boolean(props.onCycleCardStage);
  const stageBadge = () => {
    const id = servantId();
    const list = cardList();
    const curStem = activeStage() || `f_${id}0`;
    return servantCardStageLabel(id, curStem, list, servant()?.costume_names);
  };
  const cycleStage = () => {
    if (!props.onCycleCardStage || !servantId()) return;
    props.onCycleCardStage(
      nextServantCardStage(servantId(), cardList(), props.cardStage?.()),
    );
  };
  const servantMissing = () =>
    !support() && invReady() && Boolean(servantId()) && Boolean(servant()) && !servant()?.owned;
  const equipMissing = () =>
    !support() && invReady() && Boolean(equipId()) && Boolean(equip()) && !equip()?.owned;

  return (
    <If
      when={horizontal()}
      else={
        <View
          testID={`formation-slot-${props.index + 1}`}
      class={`flex-1 min-w-0 flex-col rounded-[8px] border overflow-hidden bg-white/80 dark:bg-white/[0.055] ${
        support()
          ? "border-[#E5C57B]/75 dark:border-[#9A742B]/65"
          : servantId()
            ? "border-black/[0.09] dark:border-white/[0.14]"
            : "border-black/[0.06] dark:border-white/[0.08]"
      }`}
    >
      {/* 精简卡头：位置（+助战标记）+ 星级（极窄模式用 N★ 保持清晰不挤） */}
      <View
        class={`${ultra() ? "px-1.5" : "px-2"} py-0.5 min-h-[22px] border-b flex-row items-center justify-between gap-0.5 ${
          support()
            ? "bg-[#FEF3C7]/90 dark:bg-[#3A2B12] border-[#E5C57B]/40 dark:border-[#9A742B]/40"
            : "bg-[#0067C0]/[0.08] dark:bg-[#1E3A5F] border-black/[0.05] dark:border-white/[0.08]"
        }`}
      >
        <View class="flex-row items-center gap-0.5 min-w-0">
          <Text
            class={`${ultra() ? "text-[11px] leading-[14px]" : "text-[12px] leading-[16px]"} font-semibold shrink-0 ${
              support()
                ? "text-[#9A5B13] dark:text-[#FCD34D]"
                : "text-[#005A9E] dark:text-[#93C5FD]"
            }`}
          >
            {pos}
          </Text>
          <If when={support()}>
            <Text
              class={`${
                ultra() ? "text-[10px] leading-[13px]" : "text-[11px] leading-[14px]"
              } font-normal text-[#9A5B13]/85 dark:text-[#FCD34D]/85 shrink-0`}
            >
              {ultra() ? "助" : "助战"}
            </Text>
          </If>
        </View>
        <If when={rarity() > 0}>
          <Text
            class={`${
              ultra()
                ? "text-[10px] leading-[13px]"
                : compact()
                  ? "text-[10px] leading-[14px]"
                  : "text-[11px] leading-[14px]"
            } text-[#B45309] dark:text-[#FCD34D] shrink-0`}
            style={{ numberOfLines: 1, fontVariant: ["tabular-nums"] }}
          >
            {ultra() ? `${rarity()}★` : starText(rarity())}
          </Text>
        </If>
      </View>

      {/* 上半区：从者真比例卡面（360×509）+ 角标阶段切换 + 图外单行名称条（不遮挡画作） */}
      <View class="relative w-full overflow-hidden" style={{ aspectRatio: 360 / 509 }}>
        <Button
          testID={`formation-slot-${props.index + 1}-servant`}
          accessibilityLabel={`${pos} ${support() ? (servantId() ? `助战 ${servantName()}` : "指定助战从者") : servantName() || "选择从者"}`}
          tooltip={servantId() ? `${servantName()}${servant()?.class ? ` · ${servant()!.class}` : ""}` : undefined}
          disabled={!props.canEdit()}
          onPress={() => props.onPickServant()}
          class={`w-full h-full overflow-hidden transition-colors duration-150 disabled:opacity-100 ${
            support()
              ? "bg-[#FFFBEB]/70 hover:bg-[#FEF3C7]/75 dark:bg-[#2C2415]/60 dark:hover:bg-[#3A2F1B]/70"
              : "bg-black/[0.015] hover:bg-[#0067C0]/[0.04] dark:bg-white/[0.02] dark:hover:bg-white/[0.05]"
          }`}
        >
          <View class="absolute inset-0">
            <If when={support() && !servantId()}>
              <View class="w-full h-full items-center justify-center gap-1 px-1">
                <Text
                  class={`${
                    ultra()
                      ? "text-[12px] leading-[16px]"
                      : compact()
                        ? "text-[13px] leading-[18px]"
                        : "text-[15px] leading-[20px]"
                  } font-semibold text-[#B45309] dark:text-[#FCD34D]`}
                >
                  + 助战
                </Text>
                <If when={!compact()}>
                  <Text
                    class="text-[11px] leading-[15px] font-normal text-muted-foreground text-center"
                    style={{ numberOfLines: 2 }}
                  >
                    留空自动匹配
                  </Text>
                </If>
              </View>
            </If>

            <If when={!support() && !servantId()}>
              <View class="w-full h-full items-center justify-center gap-1 px-1">
                <Text
                  class={`${
                    ultra() ? "text-[11px] leading-[14px]" : "text-[12px] leading-[16px]"
                  } font-normal text-muted-foreground`}
                >
                  {compact() ? "+ 从者" : "+ 选择从者"}
                </Text>
              </View>
            </If>

            <If when={Boolean(servantId())}>
              <View class="relative w-full h-full">
                <SafeImage
                  src={catalogImageUrl(
                    props.baseUrl(),
                    "servant_card",
                    servantId(),
                    activeStage(),
                  )}
                  fallbackSrc={
                    servant()?.image
                      ? catalogImageUrl(props.baseUrl(), "servant", servantId())
                      : ""
                  }
                  label={servantName()}
                  objectFit="cover"
                  objectPosition="50% 50%"
                  class="w-full h-full"
                />
                <If when={support()}>
                  <View class="absolute left-1 top-1 px-1 py-0.5 rounded-[4px] bg-[#B45309]/85">
                    <Text class="text-[10px] leading-[12px] font-normal text-white">
                      {compact() ? "助" : "指定助战"}
                    </Text>
                  </View>
                </If>
                <If when={servantMissing()}>
                  <View class="absolute right-1 top-1 px-1 py-0.5 rounded-[4px] bg-[#DC2626]/90">
                    <Text class="text-[10px] leading-[12px] font-semibold text-white">
                      {compact() ? "缺" : "未拥有"}
                    </Text>
                  </View>
                </If>
              </View>
            </If>
          </View>
        </Button>

        <If when={hasMultiStage()}>
          <Button
            testID={`formation-slot-${props.index + 1}-stage-btn`}
            accessibilityLabel={`切换 ${servantName()} 展示卡面`}
            tooltip={`点击切换展示卡面（当前：${stageBadge().full}，仅影响界面显示）`}
            onPress={cycleStage}
            class="absolute right-1 bottom-1 h-[18px] px-1.5 rounded-full bg-black/55 hover:bg-black/75 active:scale-[0.96] border border-white/25 items-center justify-center transition-all duration-150"
          >
            <Text class="text-[10px] leading-[12px] font-medium text-white">
              {stageBadge().short}
            </Text>
          </Button>
        </If>
      </View>

      <Button
        accessibilityLabel={`${pos} ${servantId() ? servantName() : "选择从者"}`}
        disabled={!props.canEdit()}
        onPress={() => props.onPickServant()}
        class={`${
          ultra() ? "px-1 py-0.5" : "px-1.5 py-1"
        } w-full border-t border-black/[0.05] dark:border-white/[0.06] bg-white/85 hover:bg-[#F3F6FA] dark:bg-white/[0.04] dark:hover:bg-white/[0.07] flex-row items-center justify-between gap-1 transition-colors duration-150 disabled:opacity-100`}
      >
        <Text
          class={`${
            servantId()
              ? "font-semibold text-foreground"
              : "font-normal text-muted-foreground"
          } ${
            ultra() ? "text-[11px] leading-[15px]" : "text-[12px] leading-[16px]"
          } flex-1 min-w-0 text-left`}
          style={{ numberOfLines: 1 }}
        >
          {servantId() ? servantName() : support() ? "自动匹配" : "未选择"}
        </Text>
        <If when={!compact() && Boolean(servantId()) && Boolean(servant()?.class)}>
          <Text
            class="text-[11px] leading-[14px] font-normal text-muted-foreground shrink-0"
            style={{ numberOfLines: 1 }}
          >
            {servant()!.class}
          </Text>
        </If>
      </Button>

      {/* 下半区：概念礼装真比例横版卡面（150×68）+ 图外单行名称条 */}
      <Button
        testID={`formation-slot-${props.index + 1}-equip`}
        accessibilityLabel={`${pos} ${support() ? (equipId() ? `助战礼装 ${equipName()}` : "指定助战礼装") : equipName() || "选择礼装"}`}
        tooltip={equipId() ? equipName() : undefined}
        disabled={!props.canEdit()}
        onPress={() => props.onPickEquip()}
        class={`w-full border-t border-black/[0.06] dark:border-white/[0.08] flex-col items-stretch overflow-hidden transition-colors duration-150 disabled:opacity-100 ${
          support()
            ? "bg-[#FFFBEB]/45 hover:bg-[#FEF3C7]/70 dark:bg-[#2C2415]/40 dark:hover:bg-[#3A2F1B]/60"
            : "bg-black/[0.02] hover:bg-[#0067C0]/[0.05] dark:bg-white/[0.03] dark:hover:bg-white/[0.07]"
        }`}
      >
        <View class="relative w-full overflow-hidden" style={{ aspectRatio: 150 / 68 }}>
          <View class="absolute inset-0">
            <If when={support() && !equipId()}>
              <View class="w-full h-full items-center justify-center px-1">
                <Text
                  class={`${
                    ultra() ? "text-[10px] leading-[13px]" : "text-[11px] leading-[14px]"
                  } font-normal text-[#9A5B13]/85 dark:text-[#FCD34D]/85`}
                  style={{ numberOfLines: 1 }}
                >
                  {compact() ? "+ 礼装" : "+ 指定礼装"}
                </Text>
              </View>
            </If>

            <If when={!support() && !equipId()}>
              <View class="w-full h-full items-center justify-center px-1">
                <Text
                  class={`${
                    ultra() ? "text-[10px] leading-[13px]" : "text-[11px] leading-[14px]"
                  } font-normal text-muted-foreground`}
                  style={{ numberOfLines: 1 }}
                >
                  {compact() ? "+ 礼装" : "+ 选择礼装"}
                </Text>
              </View>
            </If>

            <If when={Boolean(equipId())}>
              <View class="relative w-full h-full">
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
                    <Text class="text-[10px] leading-[12px] font-semibold text-white">
                      {compact() ? "缺" : "未拥有"}
                    </Text>
                  </View>
                </If>
              </View>
            </If>
          </View>
        </View>

        <View
          class={`${
            ultra() ? "px-1 py-0.5" : "px-1.5 py-0.5"
          } border-t border-black/[0.04] dark:border-white/[0.06] bg-white/85 dark:bg-white/[0.04]`}
        >
          <Text
            class={`${
              ultra() ? "text-[10px] leading-[14px]" : "text-[11px] leading-[15px]"
            } font-normal text-muted-foreground`}
            style={{ numberOfLines: 1 }}
          >
            {equipId() ? equipName() : support() ? "自动匹配" : "未选礼装"}
          </Text>
        </View>
      </Button>
    </View>
      }
    >
      {/* 横向双拼卡：左侧 79×112 真比例竖版从者（360×509），右侧完整信息 + 93×42 真比例礼装（150×68） */}
      <View
        testID={`formation-slot-${props.index + 1}`}
        class={`w-full h-[112px] flex-row items-stretch rounded-[8px] border overflow-hidden bg-white/82 dark:bg-white/[0.055] ${
          support()
            ? "border-[#E5C57B]/75 dark:border-[#9A742B]/65"
            : servantId()
              ? "border-black/[0.09] dark:border-white/[0.14]"
              : "border-black/[0.06] dark:border-white/[0.08]"
        }`}
      >
        <View class="flex-1 min-w-0 flex-row items-stretch">
          {/* 左：真比例从者卡面（点击选从者，右下角标切换展示阶段） */}
          <View
            class="relative h-full shrink-0 overflow-hidden border-r border-black/[0.06] dark:border-white/[0.08]"
            style={{ aspectRatio: 360 / 509 }}
          >
            <Button
              testID={`formation-slot-${props.index + 1}-servant`}
              accessibilityLabel={`${pos} ${support() ? (servantId() ? `助战 ${servantName()}` : "指定助战从者") : servantName() || "选择从者"}`}
              tooltip={servantId() ? `${servantName()}${servant()?.class ? ` · ${servant()!.class}` : ""}` : undefined}
              disabled={!props.canEdit()}
              onPress={() => props.onPickServant()}
              class={`w-full h-full overflow-hidden transition-colors duration-150 disabled:opacity-100 ${
                support()
                  ? "bg-[#FFFBEB]/75 hover:bg-[#FEF3C7]/80 dark:bg-[#2C2415]/60"
                  : "bg-black/[0.02] hover:bg-[#0067C0]/[0.05] dark:bg-white/[0.02]"
              }`}
            >
              <View class="absolute inset-0">
                <If when={support() && !servantId()}>
                  <View class="w-full h-full items-center justify-center px-1">
                    <Text class="text-[12px] leading-[16px] font-semibold text-[#B45309] dark:text-[#FCD34D]">
                      + 助战
                    </Text>
                  </View>
                </If>
                <If when={!support() && !servantId()}>
                  <View class="w-full h-full items-center justify-center px-1">
                    <Text class="text-[11px] leading-[14px] text-muted-foreground">
                      + 从者
                    </Text>
                  </View>
                </If>
                <If when={Boolean(servantId())}>
                  <View class="relative w-full h-full">
                    <SafeImage
                      src={catalogImageUrl(
                        props.baseUrl(),
                        "servant_card",
                        servantId(),
                        activeStage(),
                      )}
                      fallbackSrc={
                        servant()?.image
                          ? catalogImageUrl(props.baseUrl(), "servant", servantId())
                          : ""
                      }
                      label={servantName()}
                      objectFit="cover"
                      objectPosition="50% 50%"
                      class="w-full h-full"
                    />
                    <If when={support()}>
                      <View class="absolute left-1 top-1 px-1 py-0.5 rounded-[4px] bg-[#B45309]/85">
                        <Text class="text-[9px] leading-[11px] text-white">助</Text>
                      </View>
                    </If>
                    <If when={servantMissing()}>
                      <View class="absolute right-1 top-1 px-1 py-0.5 rounded-[4px] bg-[#DC2626]/90">
                        <Text class="text-[9px] leading-[11px] font-semibold text-white">缺</Text>
                      </View>
                    </If>
                  </View>
                </If>
              </View>
            </Button>

            <If when={hasMultiStage()}>
              <Button
                testID={`formation-slot-${props.index + 1}-stage-btn`}
                accessibilityLabel={`切换 ${servantName()} 展示卡面`}
                tooltip={`点击切换展示卡面（当前：${stageBadge().full}，仅影响界面显示）`}
                onPress={cycleStage}
                class="absolute right-1 bottom-1 h-[18px] px-1.5 rounded-full bg-black/55 hover:bg-black/75 active:scale-[0.96] border border-white/25 items-center justify-center transition-all duration-150"
              >
                <Text class="text-[10px] leading-[12px] font-medium text-white">
                  {stageBadge().short}
                </Text>
              </Button>
            </If>
          </View>

          {/* 右：上半从者信息（点击同开选从者），下半礼装区（点击开选礼装） */}
          <View class="flex-1 min-w-0 flex-col justify-between">
            <Button
              accessibilityLabel={`${pos} ${support() ? (servantId() ? `助战 ${servantName()}` : "指定助战从者") : servantName() || "选择从者"}`}
              disabled={!props.canEdit()}
              onPress={() => props.onPickServant()}
              class={`flex-1 min-w-0 px-2 pt-1.5 pb-1 flex-col items-stretch justify-center gap-0.5 transition-colors duration-150 disabled:opacity-100 ${
                support()
                  ? "bg-[#FFFBEB]/45 hover:bg-[#FEF3C7]/60 dark:bg-[#2C2415]/35"
                  : "bg-transparent hover:bg-[#0067C0]/[0.04] dark:hover:bg-white/[0.04]"
              }`}
            >
              <View class="flex-row items-center justify-between gap-1 min-w-0">
                <View class="flex-row items-center gap-1 min-w-0 flex-1">
                  <Text
                    class={`text-[11px] leading-[14px] font-semibold shrink-0 ${
                      support()
                        ? "text-[#9A5B13] dark:text-[#FCD34D]"
                        : "text-[#005A9E] dark:text-[#93C5FD]"
                    }`}
                  >
                    {pos}
                  </Text>
                  <If when={support()}>
                    <Text class="text-[11px] leading-[14px] text-[#9A5B13]/85 dark:text-[#FCD34D]/85 shrink-0">
                      助战
                    </Text>
                  </If>
                  <If when={Boolean(servantId()) && Boolean(servant()?.class)}>
                    <Text
                      class="text-[11px] leading-[14px] text-muted-foreground shrink-1 min-w-0"
                      style={{ numberOfLines: 1 }}
                    >
                      {servant()!.class}
                    </Text>
                  </If>
                </View>
                <If when={rarity() > 0}>
                  <Text
                    class="text-[10px] leading-[14px] text-[#B45309] dark:text-[#FCD34D] shrink-0"
                    style={{ numberOfLines: 1 }}
                  >
                    {starText(rarity())}
                  </Text>
                </If>
              </View>
              <Text
                class={`${
                  servantId()
                    ? "font-semibold text-foreground"
                    : "font-normal text-muted-foreground"
                } text-[13px] leading-[17px]`}
                style={{ numberOfLines: 1 }}
              >
                {servantId() ? servantName() : support() ? "留空自动匹配" : "点击选择从者"}
              </Text>
            </Button>

            <Button
              testID={`formation-slot-${props.index + 1}-equip`}
              accessibilityLabel={`${pos} ${support() ? (equipId() ? `助战礼装 ${equipName()}` : "指定助战礼装") : equipName() || "选择礼装"}`}
              tooltip={equipId() ? equipName() : undefined}
              disabled={!props.canEdit()}
              onPress={() => props.onPickEquip()}
              class={`px-2 py-1.5 border-t border-black/[0.06] dark:border-white/[0.08] flex-row items-center gap-2 transition-colors duration-150 disabled:opacity-100 ${
                support()
                  ? "bg-[#FFFBEB]/60 hover:bg-[#FEF3C7]/75 dark:bg-[#2C2415]/45"
                  : "bg-black/[0.018] hover:bg-[#0067C0]/[0.05] dark:bg-white/[0.025] dark:hover:bg-white/[0.06]"
              }`}
            >
              <View
                class="relative h-[42px] shrink-0 rounded-[4px] overflow-hidden border border-black/[0.07] dark:border-white/[0.09] bg-black/[0.03] dark:bg-white/[0.04]"
                style={{ aspectRatio: 150 / 68 }}
              >
                <View class="absolute inset-0">
                  <If when={Boolean(equipId())}>
                    <View class="relative w-full h-full">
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
                        <View class="absolute right-0.5 top-0.5 px-1 py-0 rounded-[3px] bg-[#D97706]/90">
                          <Text class="text-[9px] leading-[11px] font-semibold text-white">缺</Text>
                        </View>
                      </If>
                    </View>
                  </If>
                  <If when={!equipId()}>
                    <View class="w-full h-full items-center justify-center">
                      <Text class="text-[10px] leading-[12px] text-muted-foreground">
                        + 礼装
                      </Text>
                    </View>
                  </If>
                </View>
              </View>
              <Text
                class={`flex-1 min-w-0 text-[11px] leading-[15px] ${
                  equipId() ? "text-foreground/85" : "text-muted-foreground"
                }`}
                style={{ numberOfLines: 2 }}
              >
                {equipId() ? equipName() : support() ? "自动匹配礼装" : "点击选择礼装"}
              </Text>
            </Button>
          </View>
        </View>
      </View>
    </If>
  );
}
