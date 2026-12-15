// WebSocket 主通道客户端（nsh 内置 "websocket" 模块，带 X-Fgo-Token 握手头）。
//
// 协议见 docs/ui-websocket-plan.md：
//   - ws(s)://<base>/ws/ui?last_seq=N
//   - 文本消息 hello/snapshot/event/result/ping
//   - 二进制帧 [1][大端 u64 frame_seq][JPEG]
//   - 断线指数退避重连 1s -> 2s -> 4s -> ... 上限 15s，携带 last_seq

import { signal, type Signal } from "nsh";
import { connect, type WebSocketConnection } from "websocket";
import type {
  WsFrame,
  WsResultMessage,
  WsServerMessage,
} from "./types";

export type UiSocketState =
  | "idle"
  | "connecting"
  | "connected"
  | "reconnecting"
  | "closed";

export type UiSocketErrorCode =
  | "not_connected"
  | "server"
  | "transport"
  | "closed";

export class UiSocketCommandError extends Error {
  readonly code: UiSocketErrorCode;

  constructor(message: string, code: UiSocketErrorCode) {
    super(message);
    this.name = "UiSocketCommandError";
    this.code = code;
  }
}

export interface UiSocketListener {
  onState?: (state: UiSocketState) => void;
  onMessage?: (msg: WsServerMessage) => void;
  onFrame?: (frame: WsFrame) => void;
  onResult?: (result: WsResultMessage) => void;
}

const RECONNECT_BASE_MS = 1000;
const RECONNECT_MAX_MS = 15000;

/** 把 HTTP(S) base URL 转为 ws(s)://.../ws/ui?last_seq=N。 */
export function toUiSocketUrl(baseUrl: string, lastSeq = 0): string {
  let base = (baseUrl || "").trim();
  if (!base) base = "http://127.0.0.1:60715";
  base = base.replace(/^https:\/\//i, "wss://").replace(/^http:\/\//i, "ws://");
  if (!/^wss?:\/\//i.test(base)) base = "ws://" + base;
  base = base.replace(/\/+$/, "");
  const url = new URL(base + "/ws/ui");
  if (lastSeq > 0) url.searchParams.set("last_seq", String(lastSeq));
  return url.toString();
}

/** 解析二进制 JPEG 帧（不符格式返回 null）。 */
export function parseFrameBinary(data: Uint8Array): WsFrame | null {
  if (data.byteLength < 10 || data[0] !== 1) return null;
  let hi = 0;
  let lo = 0;
  for (let i = 1; i <= 4; i++) hi = hi * 256 + data[i];
  for (let i = 5; i <= 8; i++) lo = lo * 256 + data[i];
  const seq = hi * 4294967296 + lo;
  const jpeg = data.subarray(9);
  if (jpeg.byteLength === 0) return null;
  return { seq, jpeg };
}

/** 解析服务端文本消息；未知/损坏消息返回 null。 */
export function parseServerText(text: string): WsServerMessage | null {
  try {
    const raw = JSON.parse(text) as Record<string, unknown>;
    if (!raw || typeof raw !== "object") return null;
    const type = raw.type;
    if (
      type === "hello" ||
      type === "snapshot" ||
      type === "event" ||
      type === "result" ||
      type === "ping"
    ) {
      return raw as unknown as WsServerMessage;
    }
    return null;
  } catch {
    return null;
  }
}

interface PendingCommand {
  resolve: (msg: WsResultMessage) => void;
  reject: (err: Error) => void;
}

/**
 * UI 主通道客户端：负责握手、重连、命令 id/pending 与事件/帧订阅。
 * 连接状态以 nsh signal 暴露（socket.state()）。
 */
export class UiSocket {
  readonly state: Signal<UiSocketState> = signal<UiSocketState>("idle");

  private readonly baseUrl: string;
  private readonly token: string;
  private readonly listeners = new Set<UiSocketListener>();
  private readonly pending = new Map<number, PendingCommand>();

  private conn: WebSocketConnection | null = null;
  private stopped = true;
  private hasStarted = false;
  private nextId = 1;
  private lastSeq = 0;
  private lastFrameSeq = -1;

  private sleepTimer: ReturnType<typeof setTimeout> | null = null;
  private sleepResolve: (() => void) | null = null;

  constructor(baseUrl: string, token = "") {
    this.baseUrl = baseUrl;
    this.token = token;
  }

  getLastSeq(): number {
    return this.lastSeq;
  }

  /** 重置二进制帧去重游标（重新订阅实时画面时确保首帧可被接收）。 */
  resetFrameSeq(): void {
    this.lastFrameSeq = -1;
  }

  subscribe(listener: UiSocketListener): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  start(): void {
    if (this.hasStarted && !this.stopped) return;
    this.stopped = false;
    this.hasStarted = true;
    void this.runLoop();
  }

  async close(): Promise<void> {
    this.stopped = true;
    this.cancelSleep();
    const conn = this.conn;
    this.conn = null;
    this.rejectPending("WebSocket 已关闭", "closed");
    if (conn) {
      try {
        await conn.close(1000, "client close");
      } catch {
        // 关闭失败忽略。
      }
      try {
        conn.dispose();
      } catch {
        // 已释放忽略。
      }
    }
    this.setState("closed");
  }

  /** 发送命令并等待同 id 的 result；返回 ok=true 的 result。 */
  sendCommand(
    cmd: string,
    args?: Record<string, unknown>,
  ): Promise<WsResultMessage> {
    const conn = this.conn;
    if (!conn || this.state() !== "connected") {
      return Promise.reject(
        new UiSocketCommandError("WebSocket 未连接", "not_connected"),
      );
    }
    const id = this.nextId++;
    const payload: Record<string, unknown> = { v: 1, id, cmd };
    if (args !== undefined) payload.args = args;
    const text = JSON.stringify(payload);

    return new Promise<WsResultMessage>((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      conn.write(text).catch((err: unknown) => {
        const entry = this.pending.get(id);
        if (!entry) return;
        this.pending.delete(id);
        entry.reject(
          new UiSocketCommandError(
            err instanceof Error ? err.message : String(err),
            "transport",
          ),
        );
      });
    });
  }

  private setState(next: UiSocketState): void {
    if (this.state() === next) return;
    this.state.set(next);
    for (const listener of [...this.listeners]) {
      try {
        listener.onState?.(next);
      } catch {
        // 监听器异常不影响连接循环。
      }
    }
  }

  private async runLoop(): Promise<void> {
    let attempt = 0;
    while (!this.stopped) {
      const url = toUiSocketUrl(this.baseUrl, this.lastSeq);
      this.setState(this.hasConnected ? "reconnecting" : "connecting");
      let conn: WebSocketConnection | null = null;
      try {
        const headers: Record<string, string> = {};
        if (this.token) headers["X-Fgo-Token"] = this.token;
        conn = await connect(
          url,
          Object.keys(headers).length > 0 ? { headers } : undefined,
        );
        if (this.stopped) {
          try {
            await conn.close(1000, "client close");
            conn.dispose();
          } catch {
            // 忽略关闭异常。
          }
          break;
        }
        this.conn = conn;
        this.hasConnected = true;
        attempt = 0;
        this.setState("connected");
        try {
          await this.readLoop(conn);
        } finally {
          try {
            conn.dispose();
          } catch {
            // 已释放或环境不支持时忽略。
          }
        }
      } catch {
        // 握手/读取失败都走重连。
      }
      if (this.stopped) break;
      this.conn = null;
      this.rejectPending("WebSocket 连接已断开", "transport");
      const delay = Math.min(
        RECONNECT_MAX_MS,
        RECONNECT_BASE_MS * Math.pow(2, attempt),
      );
      attempt += 1;
      this.setState("reconnecting");
      await this.sleep(delay);
    }
  }

  private hasConnected = false;

  private async readLoop(conn: WebSocketConnection): Promise<void> {
    for (;;) {
      if (this.stopped) return;
      const msg = await conn.read();
      if (msg === null) return;
      if (typeof msg === "string") {
        this.handleText(msg);
      } else {
        this.handleBinary(msg);
      }
    }
  }

  private handleText(text: string): void {
    const msg = parseServerText(text);
    if (!msg) return;
    if (msg.type === "hello" || msg.type === "snapshot" || msg.type === "event") {
      if (typeof msg.seq === "number" && Number.isFinite(msg.seq)) {
        if (msg.seq > this.lastSeq) this.lastSeq = msg.seq;
      }
    }
    if (msg.type === "result") {
      const entry = this.pending.get(msg.id);
      if (entry) {
        this.pending.delete(msg.id);
        if (msg.ok) entry.resolve(msg);
        else
          entry.reject(
            new UiSocketCommandError(msg.error || "命令执行失败", "server"),
          );
      }
      for (const listener of [...this.listeners]) {
        try {
          listener.onResult?.(msg);
        } catch {
          // 忽略监听器异常。
        }
      }
      return;
    }
    for (const listener of [...this.listeners]) {
      try {
        listener.onMessage?.(msg);
      } catch {
        // 忽略监听器异常。
      }
    }
  }

  private handleBinary(data: Uint8Array): void {
    const frame = parseFrameBinary(data);
    if (!frame) return;
    if (frame.seq === this.lastFrameSeq) return;
    this.lastFrameSeq = frame.seq;
    for (const listener of [...this.listeners]) {
      try {
        listener.onFrame?.(frame);
      } catch {
        // 忽略监听器异常。
      }
    }
  }

  private rejectPending(message: string, code: UiSocketErrorCode): void {
    for (const [, entry] of this.pending) {
      entry.reject(new UiSocketCommandError(message, code));
    }
    this.pending.clear();
  }

  private sleep(ms: number): Promise<void> {
    return new Promise((resolve) => {
      if (this.stopped) {
        resolve();
        return;
      }
      this.sleepResolve = resolve;
      this.sleepTimer = setTimeout(() => {
        this.sleepTimer = null;
        this.sleepResolve = null;
        resolve();
      }, ms);
    });
  }

  private cancelSleep(): void {
    if (this.sleepTimer !== null) {
      clearTimeout(this.sleepTimer);
      this.sleepTimer = null;
    }
    const resolve = this.sleepResolve;
    this.sleepResolve = null;
    if (resolve) resolve();
  }
}
