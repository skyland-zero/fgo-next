import type { StrategyDef } from "../types";
import { fastQuestRules } from "./fast_quests";
import { grandDuelRules } from "./grand_duel";

const strategies: StrategyDef[] = [...grandDuelRules, ...fastQuestRules];

export default strategies;
