import type { FlowContext, Rect } from "../../types/fgo";

// FGO 登录流程（纯 TS 移植自 games/fgo/core/task_login.zig）。
// 仅调用极薄 native 系统原语 fgo.launch-app 启动进程；标题/公告/指引/加载提示/断网轮询全部在 TS。
// 静态 UI 全部使用 MuMu 国服实拍带 alpha mask 模板（games/fgo/templates/login/），点击一律取命中中心。

const MENU_ROI: Rect = { x: 1104, y: 613, w: 163, h: 63 };
const START_ROI: Rect = { x: 291, y: 568, w: 684, h: 152 };
const TAP_HINT_ROI: Rect = { x: 450, y: 600, w: 380, h: 110 };
const NOTICE_TITLE_ROI: Rect = { x: 500, y: 0, w: 280, h: 80 };
const NOTICE_CLOSE_ROI: Rect = { x: 1190, y: 0, w: 90, h: 80 };
const GUIDE_CLOSE_ROI: Rect = { x: 1180, y: 0, w: 100, h: 90 };
const NETWORK_ROI: Rect = { x: 703, y: 529, w: 271, h: 68 };

const LOGIN_TH = {
  menu: 0.05,
  start: 0.02,
  tapHint: 0.04,
  notice: 0.04,
  noticeClose: 0.05,
  guideClose: 0.05,
  network: 0.05,
} as const;

export interface LoginOptions {
  readonly pkg?: string;
  readonly timeoutMs?: number;
}

function tapMatch(ctx: FlowContext, name: string, roi: Rect, threshold: number): boolean {
  const hit = ctx.match(name, threshold, roi);
  if (!hit) return false;
  ctx.tapHit(hit);
  ctx.log("info", `login: 已点击 ${name}`);
  return true;
}

export function runLogin(ctx: FlowContext, opts?: LoginOptions): boolean {
  const pkg = opts?.pkg?.trim() || "com.bilibili.fatego";
  const timeoutMs = opts?.timeoutMs && opts.timeoutMs > 0 ? opts.timeoutMs : 150_000;

  try {
    const res = ctx.callNative("fgo.launch-app", JSON.stringify({ pkg })) as { ok?: boolean; error?: string } | null;
    if (res?.ok) {
      ctx.log("info", `login: 已请求启动 ${pkg}，等待主界面`);
    } else {
      ctx.log("warn", `login: 启动游戏不可用（${res?.error ?? "unsupported"}），按已打开游戏继续等待主界面`);
    }
  } catch (e) {
    ctx.log("warn", `login: 启动游戏调用异常（${String(e)}），继续等待主界面`);
  }

  const deadline = Date.now() + timeoutMs;
  while (!ctx.cancelled()) {
    if (Date.now() > deadline) {
      ctx.log("error", `login: 登录超时（${timeoutMs}ms）`);
      return false;
    }
    ctx.refresh();
    if (ctx.match("menu", LOGIN_TH.menu, MENU_ROI) !== null) {
      ctx.log("info", "login: 已登录到主界面");
      return true;
    }
    if (ctx.match("login/notice", LOGIN_TH.notice, NOTICE_TITLE_ROI) !== null) {
      if (tapMatch(ctx, "login/notice_close", NOTICE_CLOSE_ROI, LOGIN_TH.noticeClose)) {
        ctx.sleep(1500);
        continue;
      }
    }
    if (tapMatch(ctx, "login/guide_close", GUIDE_CLOSE_ROI, LOGIN_TH.guideClose)) {
      ctx.sleep(1500);
      continue;
    }
    if (tapMatch(ctx, "login/start", START_ROI, LOGIN_TH.start)) {
      ctx.sleep(2000);
      continue;
    }
    if (tapMatch(ctx, "login/tap_hint", TAP_HINT_ROI, LOGIN_TH.tapHint)) {
      ctx.sleep(1500);
      continue;
    }
    if (tapMatch(ctx, "networkerror", NETWORK_ROI, LOGIN_TH.network)) {
      ctx.sleep(1200);
      continue;
    }
    ctx.sleep(800);
  }
  return false;
}
