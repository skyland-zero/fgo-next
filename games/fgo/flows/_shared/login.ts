import type { FlowContext, Rect } from "../../types/fgo";

// FGO 登录流程（纯 TS 移植自 games/fgo/core/task_login.zig）。
// 仅调用极薄 native 系统原语 fgo.launch-app 启动进程；公告/开始/进入/更新/断网轮询全部在 TS。

const FULL: Rect = { x: 0, y: 0, w: 1280, h: 720 };
const MENU_ROI: Rect = { x: 1104, y: 613, w: 163, h: 63 };
const START_ROI: Rect = { x: 291, y: 568, w: 684, h: 152 };
const ENTER_ROI: Rect = { x: 382, y: 569, w: 523, h: 98 };
const NOVIEW_ROI: Rect = { x: 382, y: 545, w: 117, h: 40 };
const UPDATE_START_ROI: Rect = { x: 400, y: 500, w: 500, h: 200 };
const NETWORK_ROI: Rect = { x: 703, y: 529, w: 271, h: 68 };
const NOTICE_CLOSE_ROI: Rect = { x: 1230, y: 22, w: 30, h: 30 };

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
  const timeoutMs = opts?.timeoutMs && opts.timeoutMs > 0 ? opts.timeoutMs : 90_000;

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
    if (ctx.match("menu", 0.05, MENU_ROI) !== null) {
      ctx.log("info", "login: 已登录到主界面");
      return true;
    }
    if (ctx.match("login/notice", 0.1, FULL) !== null) {
      ctx.tapRoi(NOTICE_CLOSE_ROI);
      ctx.sleep(1800);
      continue;
    }
    if (tapMatch(ctx, "login/start", START_ROI, 0.1)) {
      ctx.sleep(1800);
      continue;
    }
    if (tapMatch(ctx, "login/enter", ENTER_ROI, 0.1)) {
      ctx.sleep(1800);
      continue;
    }
    if (tapMatch(ctx, "login/updatestart", UPDATE_START_ROI, 0.1)) {
      ctx.sleep(1800);
      continue;
    }
    if (tapMatch(ctx, "login/noview", NOVIEW_ROI, 0.1)) {
      ctx.sleep(1200);
      continue;
    }
    if (tapMatch(ctx, "networkerror", NETWORK_ROI, 0.05)) {
      ctx.sleep(1200);
      continue;
    }
    ctx.sleep(800);
  }
  return false;
}
