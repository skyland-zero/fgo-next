// 应用内自更新客户端：所有检查/下载/应用均走后端 REST /api/update/*，
// 不再依赖 nsh/updater 的旁路更新器。后端应用更新时会拉起外部
// automation-updater.exe 并自行退出，由更新助手替换文件后重启应用。

import { signal } from "nsh";
import {
  applyUpdate as apiApplyUpdate,
  cancelUpdateDownload as apiCancelUpdateDownload,
  checkUpdate as apiCheckUpdate,
  fetchUpdateStatus,
  startUpdateDownload as apiStartUpdateDownload,
} from "./api";
import { backendBaseUrl, backendMode, backendToken } from "./store";
import { dismissToast, pushToast } from "./toast";
import type { UpdateStatus } from "./types";

const UPDATE_TOAST_ID = "app-update";
const STATUS_POLL_MS = 400;

export const updateStatus = signal<UpdateStatus | null>(null);
export const updateChecking = signal(false);
export const updateApplying = signal(false);

let initStarted = false;
let pollTimer: ReturnType<typeof setTimeout> | undefined;
let toastPct = -1;

function base(): string {
  return backendBaseUrl();
}

function token(): string | undefined {
  return backendToken() || undefined;
}

function delay(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function errorText(e: unknown): string {
  const raw = e instanceof Error ? e.message : String(e);
  const m = raw.match(/^\d+\s+\S+:\s*(.*)$/);
  return m ? m[1] : raw;
}

function firstNotesLine(notes?: string | null): string {
  if (!notes) return "";
  return (
    notes
      .split(/\r?\n/)
      .map((line) => line.trim())
      .find(Boolean) ?? ""
  );
}

function stopPolling(): void {
  if (pollTimer !== undefined) {
    clearTimeout(pollTimer);
    pollTimer = undefined;
  }
}

function ensurePolling(): void {
  const st = updateStatus();
  const inFlight =
    st !== null &&
    (st.state === "downloading" || st.state === "checking" || st.state === "applying");
  if (!inFlight) {
    stopPolling();
    return;
  }
  if (pollTimer !== undefined) return;
  pollTimer = setTimeout(async () => {
    pollTimer = undefined;
    const next = await fetchUpdateStatus(base(), token()).catch(() => null);
    if (next) updateStatus.set(next);
    // 后端进入 applying 后会自行退出；连接失败时不再无限轮询。
    if (next) ensurePolling();
  }, STATUS_POLL_MS);
}

function setStatus(st: UpdateStatus): void {
  updateStatus.set(st);
  if (st.state !== "downloading") toastPct = -1;
  ensurePolling();
}

function showUpdateToast(st: UpdateStatus): void {
  const preview = firstNotesLine(st.notes);
  const suffix = preview ? ` ${preview.slice(0, 36)}` : "";
  const delta = st.is_delta ? "（增量包）" : "";
  if (st.can_update) {
    pushToast(`v${st.version}${delta} 已发布${suffix}`, "info", {
      id: UPDATE_TOAST_ID,
      title: "发现新版本",
      timeout: null,
      action: {
        label: "下载并安装",
        dismissOnPress: false,
        onPress: () => {
          void applyAppUpdate(st);
        },
      },
    });
  } else {
    pushToast(`v${st.version} 已发布，但当前版本不支持应用内更新${suffix}`, "warn", {
      id: UPDATE_TOAST_ID,
      title: "发现新版本",
      timeout: 6000,
    });
  }
}

function progressToastText(st: UpdateStatus): string {
  const pct =
    st.progress.total > 0
      ? Math.min(100, Math.round((st.progress.received / st.progress.total) * 100))
      : 0;
  if (pct === toastPct) return "";
  if (pct !== 100 && pct - toastPct < 10) return "";
  toastPct = pct;
  return `正在下载 v${st.version}：${pct}%`;
}

export async function refreshUpdateStatus(): Promise<UpdateStatus | null> {
  try {
    const st = await fetchUpdateStatus(base(), token());
    setStatus(st);
    return st;
  } catch {
    return null;
  }
}

export async function checkAppUpdate(opts?: { silent?: boolean }): Promise<UpdateStatus | null> {
  const silent = opts?.silent ?? true;
  if (updateChecking()) return null;
  updateChecking.set(true);
  try {
    const st = await apiCheckUpdate(base(), token());
    setStatus(st);
    if (st.state === "available") {
      showUpdateToast(st);
    } else if (st.state === "error") {
      throw new Error(st.error || "检查更新失败");
    } else if (!silent) {
      if (st.state === "up_to_date") {
        pushToast(`当前已是最新版本 v${st.current_version}`, "ok", {
          id: UPDATE_TOAST_ID,
          title: "检查更新",
        });
      }
    }
    return st;
  } catch (e) {
    if (!silent) {
      pushToast(`检查更新失败：${errorText(e)}`, "error", {
        id: UPDATE_TOAST_ID,
        title: "检查更新",
      });
    }
    return null;
  } finally {
    updateChecking.set(false);
  }
}

export async function cancelAppUpdateDownload(): Promise<void> {
  try {
    const st = await apiCancelUpdateDownload(base(), token());
    setStatus(st);
    dismissToast(UPDATE_TOAST_ID);
  } catch (e) {
    pushToast(`取消下载失败：${errorText(e)}`, "error", { id: UPDATE_TOAST_ID, title: "应用更新" });
  }
}

export async function applyAppUpdate(statusOverride?: UpdateStatus): Promise<void> {
  if (updateApplying()) return;
  updateApplying.set(true);
  toastPct = -1;
  try {
    let st = statusOverride ?? updateStatus();
    if (
      !st ||
      st.state === "idle" ||
      st.state === "up_to_date" ||
      st.state === "error" ||
      st.state === "checking"
    ) {
      st = await apiCheckUpdate(base(), token());
      setStatus(st);
    }
    if (st.state === "up_to_date" || !st.version) {
      pushToast(`当前已是最新版本 v${st.current_version}`, "ok", {
        id: UPDATE_TOAST_ID,
        title: "应用更新",
      });
      return;
    }
    if (!st.installed || !st.can_update) {
      pushToast("当前不是可更新的安装版（缺少 version.json 或更新助手）", "warn", {
        id: UPDATE_TOAST_ID,
        title: "应用更新",
      });
      return;
    }
    if (st.state === "applying") {
      pushToast("更新正在应用中，请稍候…", "info", {
        id: UPDATE_TOAST_ID,
        title: "应用更新",
        timeout: null,
      });
      return;
    }
    if (st.state !== "ready" && st.state !== "downloading") {
      st = await apiStartUpdateDownload(base(), token());
      setStatus(st);
    }

    pushToast(`正在下载更新 v${st.version}…`, "info", {
      id: UPDATE_TOAST_ID,
      title: "应用更新",
      timeout: null,
    });

    let sawDownloading = st.state === "downloading";
    for (;;) {
      const cur = st.state === "ready" ? st : await fetchUpdateStatus(base(), token());
      setStatus(cur);
      if (cur.state === "ready") {
        st = cur;
        break;
      }
      if (cur.state === "error") {
        throw new Error(cur.error || "更新包下载失败");
      }
      if (cur.state === "up_to_date") {
        throw new Error("当前已是最新版本");
      }
      if (cur.state === "available" && sawDownloading) {
        throw new Error(cur.error || "下载已取消");
      }
      if (cur.state === "downloading") {
        sawDownloading = true;
        const text = progressToastText(cur);
        if (text) {
          pushToast(text, "info", {
            id: UPDATE_TOAST_ID,
            title: "应用更新",
            timeout: null,
          });
        }
      }
      await delay(STATUS_POLL_MS);
    }

    pushToast(`下载完成，正在应用 v${st.version}…`, "ok", {
      id: UPDATE_TOAST_ID,
      title: "应用更新",
      timeout: null,
    });
    const applied = await apiApplyUpdate(base(), token());
    setStatus(applied);
    await delay(2500);
    pushToast("更新助手正在替换文件并重启应用，请稍候…", "info", {
      id: UPDATE_TOAST_ID,
      title: "应用更新",
      timeout: null,
    });
  } catch (e) {
    const msg = errorText(e);
    const retry = () => {
      void applyAppUpdate();
    };
    pushToast(`更新失败：${msg}`, "error", {
      id: UPDATE_TOAST_ID,
      title: "应用更新",
      timeout: null,
      action: {
        label: "重试",
        dismissOnPress: false,
        onPress: retry,
      },
    });
  } finally {
    updateApplying.set(false);
  }
}

export function initAppUpdater(): void {
  if (initStarted) return;
  initStarted = true;
  let tries = 0;
  const schedule = () => {
    tries += 1;
    setTimeout(async () => {
      if (backendMode() !== "real") {
        if (tries < 4) schedule();
        return;
      }
      const st = await checkAppUpdate({ silent: true });
      if (!st && tries < 3) schedule();
    }, tries === 0 ? 2500 : 4000);
  };
  schedule();
}
