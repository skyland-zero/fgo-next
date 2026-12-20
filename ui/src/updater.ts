// 应用自动更新检查钩子（基于 nsh/updater）：
// - 正式包在 nsh.json 配置 "updater" 后启动时静默检查，发现新版本弹出带「立即更新」按钮的常驻 Toast。
// - 开发运行（nsh run .）或未配置更新源时 checkForUpdate() 返回 null，不会误弹提示。

import { openUrl } from "nsh";
import {
  checkForUpdate,
  downloadUpdate,
  installAndRestart,
  type AppUpdate,
} from "nsh/updater";
import { dismissToast, pushToast } from "./toast";

const UPDATE_TOAST_ID = "app-update";

let initStarted = false;
let applying = false;

function formatNotesPreview(notes?: string | null): string {
  if (!notes) return "";
  const first = notes
    .split(/\r?\n/)
    .map((line) => line.trim())
    .find(Boolean);
  return first ? ` · ${first.slice(0, 36)}` : "";
}

function showUpdateToast(update: AppUpdate): void {
  const canInstall = update.canInstall;
  pushToast(`v${update.version}${formatNotesPreview(update.notes)}`, "info", {
    id: UPDATE_TOAST_ID,
    title: "发现新版本",
    timeout: null,
    action: {
      label: canInstall ? "立即更新" : "查看更新",
      dismissOnPress: false,
      onPress: () => {
        void applyAppUpdate(update);
      },
    },
  });
}

export async function applyAppUpdate(update: AppUpdate): Promise<void> {
  if (applying) return;
  if (!update.canInstall) {
    dismissToast(UPDATE_TOAST_ID);
    try {
      await openUrl(update.url);
    } catch {
      pushToast("打开下载页面失败，请稍后重试", "error", { id: UPDATE_TOAST_ID });
    }
    return;
  }

  applying = true;
  let lastPct = -1;
  pushToast(`正在下载 v${update.version}…`, "info", {
    id: UPDATE_TOAST_ID,
    title: "应用更新",
    timeout: null,
  });

  try {
    await downloadUpdate((p) => {
      if (p.total && p.total > 0) {
        const pct = Math.min(100, Math.round((p.received / p.total) * 100));
        if (pct !== lastPct && (pct === 100 || pct - lastPct >= 10)) {
          lastPct = pct;
          pushToast(`正在下载 v${update.version}（${pct}%）`, "info", {
            id: UPDATE_TOAST_ID,
            title: "应用更新",
            timeout: null,
          });
        }
      }
    });
    pushToast(`下载完成，正在重启更新至 v${update.version}…`, "ok", {
      id: UPDATE_TOAST_ID,
      title: "应用更新",
      timeout: null,
    });
    await installAndRestart();
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    pushToast(`更新失败：${msg}`, "error", {
      id: UPDATE_TOAST_ID,
      title: "应用更新",
      timeout: null,
      action: {
        label: "重试",
        dismissOnPress: false,
        onPress: () => {
          void applyAppUpdate(update);
        },
      },
    });
  } finally {
    applying = false;
  }
}

export async function checkAppUpdate(opts?: { silent?: boolean }): Promise<AppUpdate | null> {
  const silent = opts?.silent ?? true;
  try {
    const update = await checkForUpdate({ locale: "zh-CN" });
    if (update) {
      showUpdateToast(update);
    } else if (!silent) {
      pushToast("当前已是最新版本", "ok", { id: UPDATE_TOAST_ID });
    }
    return update;
  } catch (e) {
    if (!silent) {
      const msg = e instanceof Error ? e.message : String(e);
      pushToast(`检查更新失败：${msg}`, "error", { id: UPDATE_TOAST_ID });
    }
    return null;
  }
}

export function initAppUpdater(): void {
  if (initStarted) return;
  initStarted = true;
  void checkAppUpdate({ silent: true });
}
