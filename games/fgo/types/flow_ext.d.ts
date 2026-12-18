// FGO-specific flow hook declarations (merged into the generated FlowHooks interface).
// Generated base types live in fgo.d.ts; `zig build flow-types` appends this fragment.

export interface TurnHookState {
  readonly turn: number;
  readonly max_turns: number;
  readonly strategy: "smart" | "classic";
  readonly profile: "fast" | "safe";
}

export interface TurnHookDecision {
  /** true = stop the battle (won=false, aborted=true). */
  stop?: boolean;
  /** Switch card strategy from the next turn. */
  strategy?: "smart" | "classic";
  /** Switch recognition/battle profile from the next turn. */
  profile?: "fast" | "safe";
  /** Override the current battle max turn limit. */
  max_turns?: number;
}

export interface FlowHooks {
  /**
   * Invoked by the battle native loop at the start of each turn.
   * Missing hook is fine; thrown error / invalid return value fails closed.
   */
  onTurn?(ctx: FlowContext, state: TurnHookState): void | TurnHookDecision | Promise<void | TurnHookDecision>;
}
