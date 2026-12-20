import { Overlay, Text, View } from "nsh";
import { Button, Toast, ToastStack } from "nsh/base";
import {
  dismissNewestToast,
  dismissToast,
  setToastStackPaused,
  visibleToasts,
  type AppToastPayload,
  type ToastTone,
} from "../toast";

const DOT_CLASS: Record<ToastTone, string> = {
  info: "bg-primary",
  ok: "bg-[#16A34A]",
  warn: "bg-[#D97706]",
  error: "bg-[#DC2626]",
};

const SURFACE_CLASS: Record<ToastTone, string> = {
  info: "bg-popover/95 border-black/[0.08] dark:border-white/[0.12]",
  ok: "bg-popover/95 border-black/[0.08] dark:border-white/[0.12]",
  warn: "bg-[#FFFBEB]/95 dark:bg-[#2F2411]/95 border-[#F59E0B]/30",
  error: "bg-[#FEF2F2]/95 dark:bg-[#3A1919]/95 border-[#EF4444]/30",
};

function readPayload(raw: unknown): AppToastPayload {
  if (raw && typeof raw === "object") {
    const obj = raw as Partial<AppToastPayload>;
    const tone: ToastTone =
      obj.tone === "ok" || obj.tone === "warn" || obj.tone === "error"
        ? obj.tone
        : "info";
    return {
      message: String(obj.message ?? ""),
      tone,
      title: typeof obj.title === "string" && obj.title ? obj.title : undefined,
    };
  }
  return { message: String(raw ?? ""), tone: "info" };
}

export function ToastHost() {
  return (
    <If when={visibleToasts().length > 0}>
      <Overlay class="fixed right-3 bottom-10" style={{ pointerEvents: "box-none" }}>
        <ToastStack
          placement="bottomRight"
          class="w-[300px]"
          onExpandedChange={(e) => setToastStackPaused(e.expanded)}
          onCancel={() => dismissNewestToast()}
        >
          <Each of={visibleToasts()} key={(entry) => entry.id}>
            {(entry) => {
              const payload = () => readPayload(entry().value);
              return (
                <Toast
                  testID={`toast-${entry().id}`}
                  transitionStatus={entry().status}
                  role={payload().tone === "error" ? "alert" : "status"}
                  accessibilityLabel={
                    payload().title
                      ? `${payload().title}：${payload().message}`
                      : payload().message
                  }
                  swipeDirection="right"
                  onDismissRequest={() => dismissToast(entry().id)}
                  class={`w-[300px] px-3 py-2.5 rounded-[8px] border shadow-lg flex-row items-start gap-2 transition-all duration-200 ease-out ${SURFACE_CLASS[payload().tone]}`}
                  startingClass="opacity-0 translate-y-2 scale-95"
                  endingClass="opacity-0 translate-x-6 scale-95"
                  swipingClass="transition-none"
                >
                  <View
                    class={`mt-[5px] size-2 rounded-full shrink-0 ${DOT_CLASS[payload().tone]}`}
                  />
                  <View class="flex-1 min-w-0 gap-0.5">
                    <If when={Boolean(payload().title)}>
                      <Text class="text-[12px] font-medium text-foreground">
                        {payload().title}
                      </Text>
                    </If>
                    <Text class="text-[12px] font-normal text-foreground/90 leading-[1.4]">
                      {payload().message}
                    </Text>
                  </View>
                  <Button
                    accessibilityLabel="关闭提示"
                    onPress={() => dismissToast(entry().id)}
                    class="w-[20px] h-[20px] -mr-1 -mt-0.5 rounded-[5px] items-center justify-center bg-transparent hover:bg-black/[0.06] dark:hover:bg-white/[0.1] shrink-0"
                  >
                    <Text class="text-[12px] text-muted-foreground">×</Text>
                  </Button>
                </Toast>
              );
            }}
          </Each>
        </ToastStack>
      </Overlay>
    </If>
  );
}
