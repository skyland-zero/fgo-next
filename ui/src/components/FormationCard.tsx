// 单个编队卡位卡片（先发/支援、蓝金卡头、头像与礼装图标、助战位占位）。

import { effect, Image, signal, Text, View, windowSize } from "nsh";
import { Button } from "nsh/base";
import { catalogImageUrl } from "../api";
import type { EquipCatalogItem, FormationSlot, ServantCatalogItem } from "../types";
import { POSITION_LABELS, starText } from "./formationShared";

/** 目录图片：加载失败或未提供时回退到名字首字占位，不破坏卡片布局。 */
function SafeImage(props: { src: string; label: string; class: string }) {
  const failed = signal(false);
  let prevSrc = "";
  effect(() => {
    const s = props.src;
    if (s !== prevSrc) {
      prevSrc = s;
      failed.set(false);
    }
  });
  return (
    <View
      class={`relative items-center justify-center overflow-hidden bg-[#DCEAF9] dark:bg-[#1B2634] ${props.class}`}
    >
      <Text class="text-[13px] font-medium text-[#2F6EA8] dark:text-[#9CC4EC]">
        {props.label.slice(0, 2) || "?"}
      </Text>
      <If when={Boolean(props.src) && !failed()}>
        <View class="absolute inset-0 bg-[#DCEAF9] dark:bg-[#1B2634]">
          <Image
            src={props.src}
            class="w-full h-full"
            style={{ objectFit: "cover" }}
            fadeDuration={0}
            onError={() => failed.set(true)}
          />
        </View>
      </If>
    </View>
  );
}

export function SlotCard(props: {
  index: number;
  slot: () => FormationSlot;
  canEdit: () => boolean;
  onPress: () => void;
  baseUrl: () => string;
  servantOf: (id: string) => ServantCatalogItem | undefined;
  equipOf: (id: string) => EquipCatalogItem | undefined;
}) {
  const pos = POSITION_LABELS[props.index] ?? `第${props.index + 1}`;
  const group = props.index < 3 ? "先发成员" : "支援成员";
  const support = () => props.slot().support;
  const servantId = () => props.slot().servant_id;
  const equipId = () => props.slot().equip_id;
  const servant = () => props.servantOf(servantId());
  const equip = () => props.equipOf(equipId());
  const servantName = () => servant()?.name ?? servantId();
  const equipName = () => equip()?.name ?? equipId();
  const rarity = () => Number(servant()?.rarity ?? 0);
  const narrow = () => (windowSize().width || 740) < 580;

  return (
    <Button
      testID={`formation-slot-${props.index + 1}`}
      accessibilityLabel={`${pos} ${group} ${
        support() ? "助战位" : servantName() || "空位"
      }`}
      disabled={!props.canEdit()}
      onPress={() => props.onPress()}
      style={{ width: narrow() ? "31.5%" : "15%" }}
      class={`shrink-0 min-h-[232px] flex-col items-stretch rounded-[10px] border overflow-hidden bg-white dark:bg-[#252B35] transition-all duration-150 ease-out disabled:opacity-100 disabled:active:scale-100 ${
        support()
          ? "border-[#E2C27A] dark:border-[#8F6E2E]"
          : servantId()
            ? "border-[#B9CEE6] dark:border-white/15 hover:border-[#D9A441]"
            : "border-[#C9D7E8] dark:border-white/10 hover:border-[#8FB6DD]"
      }`}
    >
      {/* 蓝/金卡头：位置 + 先发/支援 + 职阶 */}
      <View
        class={`px-2 pt-1.5 pb-1 gap-0.5 ${
          support()
            ? "bg-[#B7812A] dark:bg-[#7C5A22]"
            : "bg-[#0E5BA6] dark:bg-[#17456F]"
        }`}
      >
        <View class="flex-row items-center justify-between gap-1">
          <View class="flex-row items-center gap-1">
            <Text class="text-[10px] font-semibold text-white">{pos}</Text>
            <Text class="text-[9.5px] font-normal text-white/80">{group}</Text>
          </View>
          <If when={!support() && rarity() > 0}>
            <Text class="text-[9.5px] text-[#FFE08A]">{starText(rarity())}</Text>
          </If>
        </View>
        <Text
          class="text-[11px] font-medium text-white"
          style={{ numberOfLines: 1 }}
        >
          {support()
            ? "助战位"
            : servantId()
              ? servant()?.class || "从者"
              : "空位"}
        </Text>
      </View>

      {/* 助战位内容 */}
      <If when={support()}>
        <View class="flex-1 min-h-[168px] items-center justify-center gap-1 px-1.5 py-3 bg-[#FFF8E7] dark:bg-[#2C261B]">
          <Text class="text-[17px] font-medium text-[#B7812A] dark:text-[#F0C36A]">
            + 助战
          </Text>
          <Text
            class="text-[10px] font-normal text-muted-foreground"
            style={{ numberOfLines: 2 }}
          >
            助战从者与礼装由助战选择流程决定
          </Text>
        </View>
      </If>

      {/* 普通空位 */}
      <If when={!support() && !servantId()}>
        <View class="flex-1 min-h-[168px] items-center justify-center gap-1 px-1.5 py-3 bg-[#F1F6FC] dark:bg-white/[0.03]">
          <Text class="text-[11.5px] font-medium text-muted-foreground">空位 / 点击选择</Text>
          <Text class="text-[10px] font-normal text-muted-foreground">
            打开选择面板配置从者与礼装
          </Text>
        </View>
      </If>

      {/* 已配置从者：头像 + 名字 + 星级 + 礼装 */}
      <If when={!support() && Boolean(servantId())}>
        <View class="flex-1 min-h-[168px] gap-1.5 p-1.5">
          <SafeImage
            src={
              servant()?.image
                ? catalogImageUrl(props.baseUrl(), "servant", servantId())
                : ""
            }
            label={servantName()}
            class="w-full h-[102px] rounded-[6px]"
          />
          <View class="gap-0.5 px-0.5">
            <Text
              class="text-[11.5px] font-medium text-foreground"
              style={{ numberOfLines: 2 }}
            >
              {servantName()}
            </Text>
            <Text
              class="text-[10.5px] text-[#C9971C] dark:text-[#F0C36A]"
              style={{ numberOfLines: 1 }}
            >
              {starText(rarity()) || "—"}
            </Text>
          </View>
          <View class="flex-row items-center gap-1 px-0.5 py-0.5 rounded-[5px] bg-[#F4F8FD] dark:bg-white/[0.04]">
            <If
              when={Boolean(equipId())}
              else={
                <View class="w-[22px] h-[22px] rounded-[4px] bg-[#E3ECF7] dark:bg-white/[0.08] items-center justify-center shrink-0">
                  <Text class="text-[10px] text-muted-foreground">礼</Text>
                </View>
              }
            >
              <SafeImage
                src={
                  equip()?.image
                    ? catalogImageUrl(props.baseUrl(), "equip", equipId())
                    : ""
                }
                label="礼"
                class="w-[22px] h-[22px] rounded-[4px] shrink-0"
              />
            </If>
            <Text
              class="flex-1 text-[10px] font-normal text-muted-foreground"
              style={{ numberOfLines: 2 }}
            >
              {equipId() ? equipName() : "未装备礼装"}
            </Text>
          </View>
        </View>
      </If>
    </Button>
  );
}
