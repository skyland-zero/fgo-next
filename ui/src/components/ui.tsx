import { createMotion, Easing, effect, Image, signal, Text, View, type JSX } from "nsh";
import {
  Button,
  Dialog,
  Input,
  Select,
  Switch,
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
}) {
  const tone = () => props.tone ?? "neutral";
  return (
    <View
      class={`px-1.5 py-0.5 rounded-full items-center justify-center ${BADGE_BG[tone()]} ${props.class ?? ""}`}
    >
      <Text class={`text-[11.5px] font-normal ${BADGE_TEXT[tone()]}`}>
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
  primary: "text-primary-foreground font-medium",
  secondary: "text-foreground font-normal",
  outline: "text-foreground font-normal",
  destructive: "text-white font-normal",
  ghost: "text-foreground font-normal",
};

const BTN_SIZE: Record<ButtonSize, string> = {
  xs: "h-[24px] px-1.5",
  sm: "h-7 px-2.5",
  md: "h-8 px-3",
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
        class={`${size() === "xs" ? "text-[12px]" : "text-[12.5px]"} ${BTN_TEXT[variant()]} ${props.textClass ?? ""}`}
      >
        {props.label}
      </Text>
    </Button>
  );
}

/** 紧凑设置卡片公共底板（Argus / Win11 设置项风格：纯白微边框浮于浅雾底之上）。 */
export const SETTING_CARD_CLASS =
  "px-3 py-1.5 rounded-[7px] bg-white/68 dark:bg-white/[0.055] border border-black/[0.06] dark:border-white/[0.08]";

/** Argus 风格内容分组容器：以分组标题与卡片间距区分模块。 */
export function SectionBlock(props: { class?: string; children?: JSX.Element }) {
  return <View class={`gap-1.5 ${props.class ?? ""}`}>{props.children}</View>;
}

/** Argus / Win11 紧凑卡片设置行：左文右控，单列排布、高度克制（~38–40px）。 */
export function SettingRow(props: {
  label: string;
  subtitle?: string;
  tooltip?: string;
  controlWidth?: string;
  children?: JSX.Element;
}) {
  return (
    <View
      tooltip={props.tooltip}
      class={`flex-row items-center justify-between gap-3 min-h-[38px] ${SETTING_CARD_CLASS}`}
    >
      <View class="flex-1 min-w-0 gap-0.5">
        <Text class="text-[12.5px] font-normal text-foreground">
          {props.label}
        </Text>
        <If when={Boolean(props.subtitle)}>
          <Text class="text-[11.5px] font-normal text-muted-foreground">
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

/** Argus 风格分段胶囊卡片行：用于 2~3 项互斥模式切换。 */
export function SegmentedRow(props: {
  label: string;
  subtitle?: string;
  tooltip?: string;
  items: readonly { value: string; label: string }[];
  value: string;
  disabled?: boolean;
  testID?: string;
  onChange?: (val: string) => void;
}) {
  return (
    <SettingRow
      label={props.label}
      subtitle={props.subtitle}
      tooltip={props.tooltip}
    >
      <View
        testID={props.testID}
        class="flex-row items-center gap-0.5 p-0.5 rounded-[6px] bg-[#F1F4F8] dark:bg-white/[0.08]"
      >
        <Each of={[...props.items]} key={(it) => it.value}>
          {(it) => {
            const active = () => props.value === it().value;
            return (
              <Button
                disabled={props.disabled}
                onPress={() => props.onChange?.(it().value)}
                class={`h-[24px] px-2.5 rounded-[5px] items-center justify-center transition-all duration-150 ease-out active:scale-[0.98] disabled:opacity-40 ${
                  active()
                    ? "bg-white dark:bg-white/15 border border-black/[0.05]"
                    : "bg-transparent hover:bg-white/50"
                }`}
              >
                <Text
                  class={`text-[12px] font-normal ${
                    active() ? "text-foreground" : "text-muted-foreground"
                  }`}
                >
                  {it().label}
                </Text>
              </Button>
            );
          }}
        </Each>
      </View>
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
      class={`w-full rounded-[6px] border border-input bg-card px-2.5 text-[12.5px] font-normal text-foreground placeholder:text-muted-foreground transition-colors duration-150 ease-out focus:border-ring disabled:opacity-50 ${
        props.multiline ? "min-h-[60px] py-1.5" : "h-[28px] py-0.5"
      } ${props.monospace ? "font-mono text-[11.5px]" : ""}`}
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
      popupClass="bg-popover border border-border rounded-[8px] shadow-lg p-1 max-h-[260px] origin-top transition-all duration-150 ease-out"
      popupStartingClass="opacity-0 scale-95 -translate-y-1"
      popupEndingClass="opacity-0 scale-95 -translate-y-1 transition-all duration-100"
      listClass="gap-0.5"
      itemClass="px-2.5 py-1.5 rounded-[5px] text-[12.5px] font-normal text-popover-foreground transition-colors duration-100 ease-out focus:bg-accent focus:text-accent-foreground selected:bg-accent selected:text-accent-foreground"
      trigger={
        <View
          class={`h-[28px] px-2.5 flex-row items-center justify-between gap-1 rounded-[6px] border border-input bg-card hover:bg-black/[0.02] transition-all duration-150 ease-out active:scale-[0.99] focus-visible:outline-2 focus-visible:outline-ring ${props.triggerClass ?? ""}`}
        >
          <Text
            class="text-[12.5px] font-normal text-foreground flex-1"
            style={{ numberOfLines: 1 }}
          >
            {currentTitle()}
          </Text>
          <Text class="text-[11.5px] text-muted-foreground">▾</Text>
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
  testID?: string;
  onChange?: (checked: boolean) => void;
}) {
  return (
    <View
      tooltip={props.tooltip}
      class={`flex-row items-center justify-between gap-3 min-h-[38px] ${SETTING_CARD_CLASS}`}
    >
      <View class="flex-1 min-w-0 gap-0.5">
        <Text class="text-[12.5px] font-normal text-foreground">
          {props.label}
        </Text>
        <If when={Boolean(props.subtitle)}>
          <Text class="text-[11.5px] font-normal text-muted-foreground">
            {props.subtitle}
          </Text>
        </If>
      </View>
      <Switch
        testID={props.testID}
        accessibilityLabel={props.label}
        checked={props.checked}
        disabled={props.disabled}
        onChange={(e) => props.onChange?.(e.checked)}
        trackClass="w-10 h-5.5 rounded-full p-0.5 bg-[#CBD5E1] checked:bg-primary dark:bg-[#3E4654] transition-colors duration-150 ease-out"
        thumbClass="size-4.5 rounded-full bg-white border border-black/10 checked:translate-x-4.5 origin-left active:scale-x-125 checked:origin-right transition-transform duration-150 ease-out"
      />
    </View>
  );
}

/** 目录图片：主图加载失败先回退 fallbackSrc（立绘→脸图），再回退名字首字占位，不破坏布局。 */
export function SafeImage(props: {
  src: string;
  label: string;
  class: string;
  fallbackSrc?: string;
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
      <Text class="text-[13px] font-medium text-[#2F6EA8] dark:text-[#9CC4EC]">
        {props.label.slice(0, 2) || "?"}
      </Text>
      <If when={Boolean(currentSrc())}>
        <View class="absolute inset-0 bg-[#DCEAF9] dark:bg-[#1B2634]">
          <Image
            src={currentSrc()}
            class="w-full h-full"
            style={{ objectFit: "cover" }}
            fadeDuration={0}
            onError={() => stage.set(props.fallbackSrc && stage() === 0 ? 1 : 2)}
          />
        </View>
      </If>
    </View>
  );
}

function DialogPanelBody(props: {
  panelTestID?: string;
  children?: JSX.Element;
}) {
  const panelMotion = createMotion({
    enter: {
      keyframes: {
        opacity: [0, 1],
        scale: [0.96, 1],
        translateY: [6, 0],
      },
      duration: 170,
      easing: Easing.out(Easing.cubic),
    },
  });
  return (
    <View testID={props.panelTestID} style={panelMotion.style}>
      {props.children}
    </View>
  );
}

/** 居中模态弹框基础壳：保证桌面/Web 所有自定义 Dialog 在视口正中显示并带点击遮罩关闭。 */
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
        <DialogPanelBody panelTestID={props.panelTestID}>
          {props.children}
        </DialogPanelBody>
      </If>
    </Dialog>
  );
}
