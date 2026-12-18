// FGO 关卡战斗策略类型（TS 策略源码共享；运行时经 QuickJS 只交换 JSON）。
// 数据为纯决策：不持有坐标/设备能力，所有点击仍由 Zig 识别驱动层执行。

export type TargetMode =
  | "auto"
  | "multi_class_sweep"
  | "adds_first"
  | "focus_boss_first"
  | "rush_break"
  | "stall_survive";

export type StrategyStatus = "auto" | "partial" | "fail_safe" | "";
export type StrategyCategory = "interlude" | "advanced" | "main_story" | "liberation" | "rank_up" | "general";

/** 战斗开始时传给 onBattleStart 的关卡信息。 */
export interface QuestInfo {
  title: string;
  primary: string;
  secondary: string;
  id?: string;
  category?: string;
  name?: string;
  status?: string;
}

export interface PartySlotState {
  slot: number;
  hp?: number;
  np?: number;
  alive?: boolean;
}

export interface EnemySlotState {
  slot: number;
  hp?: number;
  alive?: boolean;
  /** 识别出的职阶枚举值（0..12，未识别省略）。 */
  cls?: number;
  name?: string;
}

/** 回合/波次 hook 的状态快照 v1；不可靠字段省略。 */
export interface BattleState {
  /** 全场回合数（1 基，不随波次重置）。 */
  turn: number;
  /** 当前波次/进行度（识别值；未知时沿用上一值）。 */
  stage?: number;
  stage_turn?: number;
  stage_total?: number;
  is_final_wave?: boolean;
  party?: PartySlotState[];
  enemies?: EnemySlotState[];
}

/** 战斗指令可覆盖字段（静态规则与 hook patch 共用）。 */
export interface DirectiveFields {
  target_mode?: TargetMode;
  force_safe?: boolean;
  prefer_arts_charge?: boolean;
  no_wave_hold?: boolean;
  allow_support_np?: boolean;
  detect_immortal_boss?: boolean;
  focus_danger_np?: boolean;
  avoid_aoe_when_adds?: boolean;
  focus_immortal_for_guts?: boolean;
  prefer_same_color_chain?: boolean;
  protect_support?: boolean;
  max_skills_per_turn?: number;
  hold_np_turns?: number;
  avoid_buff_skills?: boolean;
  disable_master_skills?: boolean;
  buff_remove_on_boss?: boolean;
  sync_buff_with_np?: boolean;
  /** 三卡色序：0=Arts 1=Quick 2=Buster（如 "202"）。 */
  card_combo?: string;
  name_priority?: string[];
  limited_mystic_code?: string;
}

/** hook 返回的增量指令；未返回字段保持当前值，返回 null/undefined 表示不改。 */
export type DirectivePatch = DirectiveFields;

export interface StageOverride extends DirectiveFields {
  stage: number;
}

export interface RuleVariant extends DirectiveFields {
  min_enemy_hp?: number;
  max_enemy_hp?: number;
  min_enemies?: number;
  max_enemies?: number;
  name?: string;
}

export interface FormationSpec {
  /** 自己的从者 ID（servantlist.tsv，1..5 个，按前台优先顺序）。 */
  servants: string[];
  equips?: string[];
  /** 不可使用支援从者的关卡（进阶关卡等）为 true。 */
  noSupport?: boolean;
}

export interface StrategyHooks {
  onBattleStart?: (info: QuestInfo) => DirectivePatch | null | undefined;
  onWaveStart?: (state: BattleState) => DirectivePatch | null | undefined;
  onTurn?: (state: BattleState) => DirectivePatch | null | undefined;
}

/** 单条关卡策略；静态字段与旧 quest_strategies.json 一一对应。 */
export interface StrategyDef extends DirectiveFields, StrategyHooks {
  id: string;
  category?: StrategyCategory | string;
  keys?: string[];
  name?: string;
  /** 可选额外匹配谓词（与 keys 同时满足才命中；无 keys 时单独决定命中）。 */
  match?: (info: QuestInfo) => boolean;
  variants?: RuleVariant[];
  stage_overrides?: StageOverride[];
  formation?: FormationSpec | null;
  formation_skip?: boolean;
  status?: StrategyStatus;
  source?: string;
  notes?: string;
  support_servant_id?: number;
  support_template?: string;
  support_force_npc?: boolean;
}
