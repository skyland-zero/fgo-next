import type { StrategyDef } from "../types";
import { rules } from "./rules";
import { heraGlory } from "./hera_glory";
import { mysticDryEye } from "./mystic_dry_eye";
import { shakhaTraining } from "./shakha_training";
import { poisonParadise } from "./poison_paradise";
import { puppetFormation } from "./puppet_formation";

const strategies: StrategyDef[] = [...rules, heraGlory, mysticDryEye, shakhaTraining, poisonParadise, puppetFormation];
export default strategies;
