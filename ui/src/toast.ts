import { signal } from "nsh";
import { ToastManager, type ToastEntry } from "nsh/base";

export type ToastTone = "info" | "ok" | "warn" | "error";

export interface ToastAction {
  label: string;
  onPress: () => void;
  /** 点击操作后是否自动关闭该提示，默认 true。 */
  dismissOnPress?: boolean;
}

export interface AppToastPayload {
  message: string;
  tone: ToastTone;
  title?: string;
  action?: ToastAction;
}

const MAX_VISIBLE_TOASTS = 4;
const TICK_INTERVAL_MS = 80;

const manager = new ToastManager({
  duration: 220,
  exitDuration: 180,
  collapsedPeek: 8,
  expandedGap: 8,
  collapsedScaleStep: 0.04,
  collapsedVisible: 3,
});

export const visibleToasts = signal<ToastEntry[]>([]);

let seq = 0;
let stackPaused = false;
let tickTimer: ReturnType<typeof setInterval> | undefined;

function syncVisible(): void {
  visibleToasts.set(manager.visible(MAX_VISIBLE_TOASTS));
}

function stopTick(): void {
  if (tickTimer !== undefined) {
    clearInterval(tickTimer);
    tickTimer = undefined;
  }
}

function ensureTick(): void {
  if (tickTimer !== undefined || manager.isEmpty()) return;
  tickTimer = setInterval(() => {
    const adv = manager.advance(stackPaused);
    if (adv.changed) syncVisible();
    if (manager.isEmpty()) {
      stopTick();
      syncVisible();
    }
  }, TICK_INTERVAL_MS);
}

function defaultTimeout(tone: ToastTone): number {
  if (tone === "error") return 4200;
  if (tone === "warn") return 3400;
  return 2400;
}

export function pushToast(
  message: string,
  tone: ToastTone = "info",
  opts?: { id?: string; title?: string; timeout?: number | null; action?: ToastAction },
): void {
  const text = message.trim();
  if (!text) return;
  const id = opts?.id ?? `toast-${++seq}`;
  const payload: AppToastPayload = {
    message: text,
    tone,
    title: opts?.title,
    action: opts?.action,
  };
  const timeout =
    opts && Object.prototype.hasOwnProperty.call(opts, "timeout")
      ? opts.timeout
      : defaultTimeout(tone);
  manager.push(id, payload, { timeout });
  syncVisible();
  ensureTick();
}

export function dismissToast(id: string): void {
  if (manager.dismiss(id)) {
    syncVisible();
    ensureTick();
  }
}

export function dismissNewestToast(): void {
  const list = manager.entries();
  for (let i = list.length - 1; i >= 0; i -= 1) {
    if (list[i].status !== "ending") {
      dismissToast(list[i].id);
      return;
    }
  }
}

export function setToastStackPaused(paused: boolean): void {
  stackPaused = paused;
  if (!paused && !manager.isEmpty()) ensureTick();
}
