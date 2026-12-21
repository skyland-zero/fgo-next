import { effect, Image, signal, Text, View, type JSX } from "nsh";
import {
  Button,
  Dialog,
  Input,
  NumberInput,
  Select,
  Switch,
  Toggle,
  ToggleGroup,
  type DialogChangeReason,
  type SelectItem,
} from "nsh/base";

export type BadgeTone = "neutral" | "info" | "ok" | "warn" | "error" | "primary";

const BADGE_BG: Record<BadgeTone, string> = {
  neutral: "bg-black/[0.05] dark:bg-white/[0.08]",
  info: "bg-[#EBF3FC] dark:bg-[#1E3A5F]",
  ok: "bg-[#E6F4EA] dark:bg-[#143523]",
  warn: "bg-[#FEF3C7] dark:bg-[#3A2B12]",
  error: "bg-[#FDE8E8] dark:bg-[#3F1919]",
  primary: "bg-primary",
};

const BADGE_TEXT: Record<BadgeTone, string> = {
  neutral: "text-[#4B5563] dark:text-[#CBD5E1]",
  info: "text-[#005A9E] dark:text-[#93C5FD]",
  ok: "text-[#15803D] dark:text-[#86EFAC]",
  warn: "text-[#9A5B13] dark:text-[#FCD34D]",
  error: "text-[#B91C1C] dark:text-[#FCA5A5]",
  primary: "text-primary-foreground",
};

export function StatusBadge(props: {
  text: string;
  tone?: BadgeTone;
  class?: string;
  textClass?: string;
}) {
  const tone = () => props.tone ?? "neutral";
  return (
    <View
      class={`px-1.5 py-0.5 rounded-full items-center justify-center ${BADGE_BG[tone()]} ${props.class ?? ""}`}
    >
      <Text class={`${props.textClass ?? "text-[12px] leading-[16px]"} font-normal ${BADGE_TEXT[tone()]}`}>
        {props.text}
      </Text>
    </View>
  );
}

export type ButtonVariant =
  | "primary"
  | "secondary"
  | "outline"
  | "destructive"
  | "ghost";
export type ButtonSize = "xs" | "sm" | "md";

const BTN_VARIANT: Record<ButtonVariant, string> = {
  primary:
    "bg-primary hover:bg-primary/90 active:bg-primary/85",
  secondary:
    "bg-white/85 border border-[#DCE1E8] hover:bg-white active:bg-[#F1F4F8] dark:bg-white/[0.08] dark:border-white/[0.12] dark:hover:bg-white/[0.14]",
  outline:
    "bg-white border border-[#DCE1E8] hover:bg-[#F7F9FC] active:bg-[#EFF2F6] dark:bg-card dark:border-border",
  destructive:
    "bg-destructive hover:bg-destructive/90 active:bg-destructive/80",
  ghost:
    "bg-transparent hover:bg-black/[0.045] active:bg-black/[0.08] dark:hover:bg-white/[0.08]",
};

const BTN_TEXT: Record<ButtonVariant, string> = {
  primary: "text-primary-foreground font-semibold",
  secondary: "text-foreground font-normal",
  outline: "text-foreground font-normal",
  destructive: "text-white font-normal",
  ghost: "text-foreground font-normal",
};

const BTN_SIZE: Record<ButtonSize, string> = {
  xs: "h-[24px] px-2",
  sm: "h-[30px] px-2.5",
  md: "h-[32px] px-3",
};

export function ActionButton(props: {
  label: string;
  variant?: ButtonVariant;
  size?: ButtonSize;
  disabled?: boolean;
  selected?: boolean;
  class?: string;
  textClass?: string;
  testID?: string;
  accessibilityLabel?: string;
  tooltip?: string;
  onPress?: () => void;
}) {
  const variant = () => props.variant ?? "outline";
  const size = () => props.size ?? "sm";
  return (
    <Button
      testID={props.testID}
      accessibilityLabel={props.accessibilityLabel ?? props.label}
      tooltip={props.tooltip}
      disabled={props.disabled}
      selected={props.selected}
      onPress={props.onPress}
      class={`flex-row items-center justify-center rounded-[6px] transition-all duration-150 ease-out active:scale-[0.97] focus-visible:outline-2 focus-visible:outline-ring disabled:opacity-40 disabled:active:scale-100 ${BTN_SIZE[size()]} ${BTN_VARIANT[variant()]} ${props.class ?? ""}`}
    >
      <Text
        class={`${size() === "xs" ? "text-[12px] leading-[16px]" : "text-[14px] leading-[20px]"} ${BTN_TEXT[variant()]} ${props.textClass ?? ""}`}
      >
        {props.label}
      </Text>
    </Button>
  );
}

/** 紧凑设置卡片公共底板（Argus / Win11 设置项风格：纯白微边框浮于浅雾底之上）。 */
export const SETTING_CARD_CLASS =
  "px-3 py-1.5 rounded-[7px] bg-white/68 dark:bg-white/[0.055] border border-black/[0.06] dark:border-white/[0.08]";

/** 分组一体化卡片（与自动刷本一致：一组一卡 + 组内 1px 分割线，减少视觉框线噪点）。 */
export const GROUP_CARD_CLASS =
  "rounded-[10px] bg-white/75 dark:bg-white/[0.045] border border-black/[0.06] dark:border-white/[0.08] overflow-hidden";
export const ROW_DIVIDER_CLASS =
  "border-t border-black/[0.055] dark:border-white/[0.07]";

/** 单选分段胶囊：基于 nsh/base ToggleGroup + Toggle（键盘方向键/Home/End + aria-pressed 语义）。 */
export function SegmentedPills(props: {
  items: readonly { value: string; label: string }[];
  value: string;
  disabled?: boolean;
  testID?: string;
  onChange: (value: string) => void;
}) {
  return (
    <ToggleGroup
      axis="horizontal"
      disabled={props.disabled}
      testID={props.testID}
      class="flex-row items-center gap-0.5 p-0.5 rounded-[6px] bg-[#EFF2F6] dark:bg-white/[0.08] shrink-0"
    >
      <Each of={[...props.items]} key={(it) => it.value}>
        {(it) => {
          const active = () => props.value === it().value;
          return (
            <Toggle
              pressed={active()}
              disabled={props.disabled}
              onChange={() => props.onChange(it().value)}
              class="group h-[24px] px-2.5 rounded-[5px] items-center justify-center bg-transparent hover:bg-white/55 dark:hover:bg-white/[0.06] aria-pressed:bg-white dark:aria-pressed:bg-white/15 aria-pressed:border aria-pressed:border-black/[0.06] transition-all duration-150 ease-out active:scale-[0.98] disabled:opacity-40"
            >
              <Text class="text-[12px] leading-[16px] font-normal text-muted-foreground group-aria-pressed:font-semibold group-aria-pressed:text-foreground">
                {it().label}
              </Text>
            </Toggle>
          );
        }}
      </Each>
    </ToggleGroup>
  );
}

/** 紧凑数字步进输入框：基于 nsh/base NumberInput（−/+ 步进、min/max 夹紧、上下键/PageUp/PageDown）。 */
export function CompactNumberInput(props: {
  value: string;
  min?: number;
  max?: number;
  step?: number;
  placeholder?: string;
  disabled?: boolean;
  testID?: string;
  accessibilityLabel?: string;
  onChange: (value: string) => void;
}) {
  const parsed = () => {
    const t = props.value.trim();
    if (!t) return null;
    const n = Number.parseInt(t, 10);
    return Number.isFinite(n) ? n : null;
  };
  return (
    <NumberInput
      testID={props.testID}
      accessibilityLabel={props.accessibilityLabel}
      value={parsed()}
      min={props.min}
      max={props.max}
      step={props.step ?? 1}
      placeholder={props.placeholder}
      disabled={props.disabled}
      onChange={(e) => props.onChange(e.value === null ? "" : String(Math.trunc(e.value)))}
      class="w-full h-[30px] flex-row items-center rounded-[6px] border border-input bg-card overflow-hidden focus-within:border-ring disabled:opacity-50"
      decrementButtonClass="w-[24px] h-full items-center justify-center border-r border-black/[0.06] dark:border-white/[0.08] hover:bg-black/[0.04] dark:hover:bg-white/[0.06] active:bg-black/[0.08] disabled:opacity-35"
      decrementButton={<Text class="text-[13px] leading-[16px] text-muted-foreground">−</Text>}
      inputClass="flex-1 min-w-0 h-full px-1 text-center text-[13px] leading-[18px] text-foreground placeholder:text-muted-foreground bg-transparent"
      inputStyle={{ fontVariant: ["tabular-nums"] }}
      incrementButtonClass="w-[24px] h-full items-center justify-center border-l border-black/[0.06] dark:border-white/[0.08] hover:bg-black/[0.04] dark:hover:bg-white/[0.06] active:bg-black/[0.08] disabled:opacity-35"
      incrementButton={<Text class="text-[13px] leading-[16px] text-muted-foreground">+</Text>}
    />
  );
}

/** 紧凑开关：基于 nsh/base Switch（与自动刷本一致）。 */
export function MiniSwitch(props: {
  checked: boolean;
  label: string;
  disabled?: boolean;
  testID?: string;
  onChange: (checked: boolean) => void;
}) {
  return (
    <Switch
      testID={props.testID}
      accessibilityLabel={props.label}
      checked={props.checked}
      disabled={props.disabled}
      onChange={(e) => props.onChange(e.checked)}
      trackClass="w-9 h-5 rounded-full p-0.5 bg-[#CBD5E1] checked:bg-primary dark:bg-[#3E4654] transition-colors duration-150 ease-out"
      thumbClass="size-4 rounded-full bg-white border border-black/10 checked:translate-x-4 origin-left active:scale-x-125 checked:origin-right transition-transform duration-150 ease-out"
    />
  );
}

/** Argus 风格内容分组容器：以分组标题与卡片间距区分模块。 */
export function SectionBlock(props: { class?: string; children?: JSX.Element }) {
  return <View class={`gap-1.5 ${props.class ?? ""}`}>{props.children}</View>;
}

/** Argus / Win11 紧凑卡片设置行：grouped=true 时作为 GROUP_CARD_CLASS 内无外框平铺行。 */
export function SettingRow(props: {
  label: string;
  subtitle?: string;
  tooltip?: string;
  controlWidth?: string;
  grouped?: boolean;
  divider?: boolean;
  children?: JSX.Element;
}) {
  return (
    <View
      tooltip={props.tooltip}
      class={
        props.grouped
          ? `flex-row items-center justify-between gap-3 px-3.5 py-2.5 ${props.divider ? ROW_DIVIDER_CLASS : ""}`
          : `flex-row items-center justify-between gap-3 min-h-[40px] ${SETTING_CARD_CLASS}`
      }
    >
      <View class="flex-1 min-w-0 gap-0.5">
        <Text
          class={
            props.grouped
              ? "text-[13px] leading-[18px] font-medium text-foreground"
              : "text-[14px] leading-[20px] font-normal text-foreground"
          }
        >
          {props.label}
        </Text>
        <If when={Boolean(props.subtitle)}>
          <Text
            class={
              props.grouped
                ? "text-[11px] leading-[15px] font-normal text-muted-foreground"
                : "text-[12px] leading-[16px] font-normal text-muted-foreground"
            }
          >
            {props.subtitle}
          </Text>
        </If>
      </View>
      <View class={`shrink-0 ${props.controlWidth ?? ""}`}>
        {props.children}
      </View>
    </View>
  );
}

/** 分段胶囊卡片行：基于 SegmentedPills（ToggleGroup + Toggle）。 */
export function SegmentedRow(props: {
  label: string;
  subtitle?: string;
  tooltip?: string;
  items: readonly { value: string; label: string }[];
  value: string;
  disabled?: boolean;
  grouped?: boolean;
  divider?: boolean;
  testID?: string;
  onChange?: (val: string) => void;
}) {
  return (
    <SettingRow
      label={props.label}
      subtitle={props.subtitle}
      tooltip={props.tooltip}
      grouped={props.grouped}
      divider={props.divider}
    >
      <SegmentedPills
        testID={props.testID}
        items={props.items}
        value={props.value}
        disabled={props.disabled}
        onChange={(v) => props.onChange?.(v)}
      />
    </SettingRow>
  );
}

/** 次级弹窗等仍可使用轻量面板。 */
export function CardPanel(props: { class?: string; children?: JSX.Element }) {
  return (
    <View
      class={`bg-[#F7F9FB] dark:bg-[#252A33] rounded-[8px] ${props.class ?? ""}`}
    >
      {props.children}
    </View>
  );
}

export function FieldInput(props: {
  value: string;
  placeholder?: string;
  multiline?: boolean;
  numeric?: boolean;
  masked?: boolean;
  monospace?: boolean;
  disabled?: boolean;
  testID?: string;
  accessibilityLabel?: string;
  onChange?: (val: string) => void;
}) {
  return (
    <Input
      testID={props.testID}
      accessibilityLabel={props.accessibilityLabel}
      value={props.value}
      placeholder={props.placeholder}
      multiline={props.multiline}
      masked={props.masked}
      disabled={props.disabled}
      scrollbar={false}
      keyboardType={props.numeric ? "numeric" : "default"}
      onChange={(e) => props.onChange?.(e.value)}
      class={`w-full rounded-[6px] border border-input bg-card px-2.5 text-[14px] leading-[20px] font-normal text-foreground placeholder:text-muted-foreground transition-colors duration-150 ease-out focus:border-ring disabled:opacity-50 ${
        props.multiline ? "min-h-[60px] py-1.5" : "h-[32px] py-0.5"
      } ${props.monospace ? "font-mono text-[12px] leading-[16px]" : ""}`}
      style={{
        lineHeight: props.multiline ? 20 : undefined,
        fontVariant: props.numeric ? ["tabular-nums"] : undefined,
      }}
    />
  );
}

export function SelectBox(props: {
  items: readonly SelectItem[];
  value: string;
  placeholder?: string;
  disabled?: boolean;
  testID?: string;
  accessibilityLabel?: string;
  triggerClass?: string;
  popupClass?: string;
  onChange?: (val: string) => void;
}) {
  const currentTitle = () =>
    props.items.find((i) => i.value === props.value)?.title ??
    props.placeholder ??
    "请选择";

  return (
    <Select
      testID={props.testID}
      accessibilityLabel={props.accessibilityLabel}
      items={[...props.items]}
      value={props.value}
      disabled={props.disabled}
      onChange={(e) => {
        if (e.value !== null) props.onChange?.(e.value);
      }}
      popupClass={`bg-popover border border-border rounded-[8px] shadow-lg p-1 max-h-[260px] origin-top transition-all duration-150 ease-out ${props.popupClass ?? ""}`}
      popupStartingClass="opacity-0 scale-95 -translate-y-1"
      popupEndingClass="opacity-0 scale-95 -translate-y-1 transition-all duration-100"
      listClass="gap-0.5"
      itemClass="px-2.5 py-1.5 rounded-[5px] text-[14px] leading-[20px] font-normal text-popover-foreground transition-colors duration-100 ease-out focus:bg-accent focus:text-accent-foreground selected:bg-accent selected:text-accent-foreground"
      trigger={
        <View
          class={`h-[32px] px-2.5 flex-row items-center justify-between gap-1 rounded-[6px] border border-input bg-card hover:bg-black/[0.02] transition-all duration-150 ease-out active:scale-[0.99] focus-visible:outline-2 focus-visible:outline-ring ${props.triggerClass ?? ""}`}
        >
          <Text
            class="text-[14px] leading-[20px] font-normal text-foreground flex-1"
            style={{ numberOfLines: 1 }}
          >
            {currentTitle()}
          </Text>
          <Text class="text-[12px] leading-[16px] text-muted-foreground">▾</Text>
        </View>
      }
    />
  );
}

export function SwitchRow(props: {
  label: string;
  subtitle?: string;
  tooltip?: string;
  checked: boolean;
  disabled?: boolean;
  grouped?: boolean;
  divider?: boolean;
  testID?: string;
  onChange?: (checked: boolean) => void;
}) {
  return (
    <View
      tooltip={props.tooltip}
      class={
        props.grouped
          ? `flex-row items-center justify-between gap-3 px-3.5 py-2.5 ${props.divider ? ROW_DIVIDER_CLASS : ""}`
          : `flex-row items-center justify-between gap-3 min-h-[40px] ${SETTING_CARD_CLASS}`
      }
    >
      <View class="flex-1 min-w-0 gap-0.5">
        <Text
          class={
            props.grouped
              ? "text-[13px] leading-[18px] font-medium text-foreground"
              : "text-[14px] leading-[20px] font-normal text-foreground"
          }
        >
          {props.label}
        </Text>
        <If when={Boolean(props.subtitle)}>
          <Text
            class={
              props.grouped
                ? "text-[11px] leading-[15px] font-normal text-muted-foreground"
                : "text-[12px] leading-[16px] font-normal text-muted-foreground"
            }
          >
            {props.subtitle}
          </Text>
        </If>
      </View>
      <If
        when={Boolean(props.grouped)}
        else={
          <Switch
            testID={props.testID}
            accessibilityLabel={props.label}
            checked={props.checked}
            disabled={props.disabled}
            onChange={(e) => props.onChange?.(e.checked)}
            trackClass="w-10 h-5.5 rounded-full p-0.5 bg-[#CBD5E1] checked:bg-primary dark:bg-[#3E4654] transition-colors duration-150 ease-out"
            thumbClass="size-4.5 rounded-full bg-white border border-black/10 checked:translate-x-4.5 origin-left active:scale-x-125 checked:origin-right transition-transform duration-150 ease-out"
          />
        }
      >
        <MiniSwitch
          testID={props.testID}
          label={props.label}
          checked={props.checked}
          disabled={props.disabled}
          onChange={(c) => props.onChange?.(c)}
        />
      </If>
    </View>
  );
}

/** 目录图片：主图加载失败先回退 fallbackSrc（立绘→脸图），再回退名字首字占位，不破坏布局。 */
export function SafeImage(props: {
  src: string;
  label: string;
  class: string;
  fallbackSrc?: string;
  objectFit?: "cover" | "contain";
  objectPosition?: string;
}) {
  const stage = signal(0); // 0=主图 1=回退图 2=占位字
  let prevKey = "";
  effect(() => {
    const key = props.src + "|" + (props.fallbackSrc ?? "");
    if (key !== prevKey) {
      prevKey = key;
      stage.set(0);
    }
  });
  const currentSrc = () =>
    stage() === 0 ? props.src : stage() === 1 ? (props.fallbackSrc ?? "") : "";
  return (
    <View
      class={`relative items-center justify-center overflow-hidden bg-[#DCEAF9] dark:bg-[#1B2634] ${props.class}`}
    >
      <Text class="text-[14px] leading-[20px] font-semibold text-[#2F6EA8] dark:text-[#9CC4EC]">
        {props.label.slice(0, 2) || "?"}
      </Text>
      <If when={Boolean(currentSrc())}>
        <View class="absolute inset-0 bg-[#DCEAF9] dark:bg-[#1B2634]">
          <Image
            src={currentSrc()}
            class="w-full h-full"
            style={{
              objectFit: props.objectFit ?? "cover",
              ...(props.objectPosition ? { objectPosition: props.objectPosition } : {}),
            }}
            fadeDuration={0}
            onError={() => stage.set(props.fallbackSrc && stage() === 0 ? 1 : 2)}
          />
        </View>
      </If>
    </View>
  );
}

/** 居中模态弹框基础壳：使用 NSH 内置 Dialog 动画（fade），避免额外缩放动画在内容更新时闪动。 */
export function CenteredDialog(props: {
  open: boolean;
  onOpenChange?: (e: { open: boolean; reason: DialogChangeReason }) => void;
  testID?: string;
  panelTestID?: string;
  backdropTestID?: string;
  accessibilityLabel?: string;
  class?: string;
  children?: JSX.Element;
}) {
  return (
    <Dialog
      testID={props.testID}
      backdropTestID={props.backdropTestID}
      open={props.open}
      animation="fade"
      accessibilityLabel={props.accessibilityLabel}
      onOpenChange={props.onOpenChange}
      backdropClass="bg-black/25 transition-opacity duration-150 ease-out"
      class={`m-auto max-w-[92%] ${(props.class ?? "").includes("w-[") ? props.class : "w-[420px] " + (props.class ?? "")} bg-card border border-border rounded-[10px] shadow-xl overflow-hidden`}
    >
      <If when={props.open}>
        <View testID={props.panelTestID}>{props.children}</View>
      </If>
    </Dialog>
  );
}
