import type { FlowContext, Hit, Rect } from "../../types/fgo";

// FGO 基础界面判定、安全返回与断网检测（纯 TS，静态模板优先，禁止移入 framework/）。
// 使用方 flow.json 的 capabilities.templates 需包含：
//   "menu", "后退按钮", "enhance/", "networkerror"
// （若显式传入 template: "summon/network_error"，还需额外包含 "summon/"）。

export const FULL_SCREEN: Rect = { x: 0, y: 0, w: 1280, h: 720 };

export const SCREEN_ROI = {
  mainMenu: { x: 1104, y: 613, w: 163, h: 63 } as Rect,
  backBtn: { x: 0, y: 0, w: 230, h: 100 } as Rect,
  backMenu: { x: 0, y: 0, w: 260, h: 110 } as Rect,
  networkError: { x: 703, y: 529, w: 271, h: 68 } as Rect,
  networkOkCenter: { x: 835, y: 557, w: 1, h: 1 } as Rect,
} as const;

export const SCREEN_TH = {
  menu: 0.05,
  backExclude: 0.03,
  back: 0.04,
  backMenu: 0.03,
  manageRoom: 0.10,
  networkError: 0.05,
} as const;

/**
 * 严格主界面判定：右下「菜单」命中，且左上无「后退按钮 / 返回强化菜单」。
 * 强化、编制等子页右下同样存在「菜单」按钮，必须排除左上返回按钮以免误判。
 */
export function isMainInterface(ctx: FlowContext): boolean {
  const menu =
    ctx.match("menu", SCREEN_TH.menu, SCREEN_ROI.mainMenu) !== null ||
    ctx.match("menu_cn", SCREEN_TH.menu, SCREEN_ROI.mainMenu) !== null;
  if (!menu) return false;
  if (ctx.match("后退按钮", SCREEN_TH.backExclude, SCREEN_ROI.backBtn) !== null) return false;
  if (ctx.match("enhance/back_menu_btn", SCREEN_TH.backExclude, SCREEN_ROI.backMenu) !== null) return false;
  return true;
}

export interface FindBackOptions {
  /** 可选额外返回模板（调用方需自行在 flow.json 声明对应前缀，如 "support/" / "popup/"）。 */
  includeSupportBack?: boolean;
  includeDetailClose?: boolean;
  /** 章节地图左上「管理室」返回按钮（调用方需声明 "popup/"）。 */
  includeManageRoom?: boolean;
  backThreshold?: number;
  roi?: Rect;
}

export function findBack(ctx: FlowContext, opts?: FindBackOptions): Hit | null {
  const roi = opts?.roi ?? SCREEN_ROI.backBtn;
  const backTh = opts?.backThreshold ?? SCREEN_TH.back;
  const h = ctx.match("后退按钮", backTh, roi);
  if (h) return h;
  if (opts?.includeSupportBack) {
    const s = ctx.match("support/back_text", 0.10, roi);
    if (s) return s;
  }
  if (opts?.includeManageRoom) {
    const m = ctx.match("popup/manage_room_text", SCREEN_TH.manageRoom, roi);
    if (m) return m;
  }
  if (opts?.includeDetailClose) {
    const d = ctx.match("enhance/detail_close", 0.08, roi);
    if (d) return d;
  }
  return ctx.match("enhance/back_menu_btn", SCREEN_TH.backMenu, SCREEN_ROI.backMenu);
}

export interface ReturnToMainOptions {
  maxSteps?: number;
  stepSleepMs?: number;
  /** 可选：启用助战页/新地图左上「返回」（需声明 "support/"）。 */
  includeSupportBack?: boolean;
  /** 可选：启用章节地图左上「管理室」（需声明 "popup/"，且自动排除地图误判为主界面）。 */
  includeManageRoom?: boolean;
  /** 可选：启用详情页关闭按钮。 */
  includeDetailClose?: boolean;
  /** 可选刷新回调；返回 false 时立即 fail-closed 退出。 */
  refresh?: () => boolean;
}

/**
 * 逐级点击左上「后退按钮 / 返回强化菜单」（可选加 support/back_text、popup/manage_room_text）尝试回到主界面。
 * 找不到可用返回入口或达到步数上限时 fail-closed 返回 false（不盲点）。
 */
export function returnToMain(ctx: FlowContext, opts?: ReturnToMainOptions): boolean {
  const maxSteps = opts?.maxSteps ?? 4;
  const stepSleepMs = opts?.stepSleepMs ?? 1200;
  const checkManageRoom = opts?.includeManageRoom === true;
  const doRefresh =
    opts?.refresh ??
    (() => {
      try {
        ctx.refresh();
        return true;
      } catch (_e) {
        return false;
      }
    });

  const isAtMain = (): boolean => {
    if (!isMainInterface(ctx)) return false;
    // 章节地图右下角同样存在「菜单」且无「后退按钮」，开启 includeManageRoom 时须排除左上「管理室」。
    if (checkManageRoom && ctx.match("popup/manage_room_text", SCREEN_TH.manageRoom, SCREEN_ROI.backBtn) !== null) {
      return false;
    }
    return true;
  };

  const waitMain = (ms: number): boolean => {
    const end = Date.now() + ms;
    for (;;) {
      if (ctx.cancelled()) return false;
      if (!doRefresh()) return false;
      if (isAtMain()) return true;
      if (Date.now() >= end) return false;
      ctx.sleep(350);
    }
  };
  if (!doRefresh()) return false;
  if (isAtMain()) return true;
  for (let i = 0; i < maxSteps; i++) {
    if (ctx.cancelled()) return false;
    const back = findBack(ctx, {
      includeSupportBack: opts?.includeSupportBack,
      includeManageRoom: checkManageRoom,
      includeDetailClose: opts?.includeDetailClose,
      backThreshold: SCREEN_TH.backExclude,
    });
    if (!back) {
      // 过渡/加载黑屏等一帧：最多再等 3s，等到主界面或可点返回入口。
      if (waitMain(3000)) return true;
      if (ctx.cancelled()) return false;
      continue;
    }
    ctx.tapHit(back);
    ctx.sleep(stepSleepMs);
    // 回主界面会有黑屏/加载过渡：轮询等待画面稳定，避免把过渡帧误判为无入口。
    if (waitMain(6000)) return true;
  }
  return isAtMain();
}

export interface NetworkErrorOptions {
  template?: string;
  threshold?: number;
  roi?: Rect;
}

/**
 * 断网弹窗检测。默认匹配根模板 `networkerror`（局部 ROI + 0.05）；
 * 需要更严口径的流程可传 `{ template: "summon/network_error", threshold: 0.03, roi: FULL_SCREEN }`
 *（两套模板待实机正负样本对拍后统一）。
 */
export function isNetworkError(ctx: FlowContext, opts?: NetworkErrorOptions): boolean {
  const name = opts?.template ?? "networkerror";
  const th = opts?.threshold ?? SCREEN_TH.networkError;
  const roi = opts?.roi ?? SCREEN_ROI.networkError;
  return ctx.match(name, th, roi) !== null;
}

/** 命中断网弹窗后点确认重连按钮并等待（未命中返回 false，不盲点）。 */
export function handleNetworkError(
  ctx: FlowContext,
  opts?: NetworkErrorOptions & { okRoi?: Rect; waitMs?: number },
): boolean {
  if (!isNetworkError(ctx, opts)) return false;
  ctx.tapRoi(opts?.okRoi ?? SCREEN_ROI.networkOkCenter);
  ctx.sleep(opts?.waitMs ?? 2000);
  return true;
}
