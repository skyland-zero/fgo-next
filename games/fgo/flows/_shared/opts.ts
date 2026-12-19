// 通用选项解析工具（无模板/OCR/native 依赖）。

export function asInt(v: unknown, def: number): number {
  if (typeof v === "number" && isFinite(v)) return Math.trunc(v);
  if (typeof v === "string" && v.trim() !== "") {
    const n = Number(v);
    if (isFinite(n)) return Math.trunc(n);
  }
  return def;
}

export function asBool(v: unknown, def: boolean): boolean {
  if (typeof v === "boolean") return v;
  if (typeof v === "number") return v !== 0;
  if (typeof v === "string") {
    const s = v.trim().toLowerCase();
    if (s === "true" || s === "1" || s === "yes" || s === "on") return true;
    if (s === "false" || s === "0" || s === "no" || s === "off") return false;
  }
  return def;
}

/** 保留显式空字符串 ""；仅在非字符串时回退默认值。 */
export function asStr(v: unknown, def: string): string {
  return typeof v === "string" ? v : def;
}

/** 空字符串视为未填写，回退默认值。 */
export function asNonEmptyStr(v: unknown, def: string): string {
  return typeof v === "string" && v !== "" ? v : def;
}

export function asEnum<T extends string>(v: unknown, allowed: readonly T[], def: T): T {
  if (typeof v === "string" && allowed.indexOf(v as T) >= 0) return v as T;
  return def;
}

export function clamp(n: number, min: number, max: number): number {
  if (n < min) return min;
  if (n > max) return max;
  return n;
}
