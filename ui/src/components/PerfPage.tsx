// 性能监控页（消费后端 GET /api/perf、WS `perf` 与历史 GET /api/perf/{runs,history}）：
// - 基于 nsh/base/plot（Plot / Area / Line / Grid / PlotAxis）绘制 2×2 核心曲线；
// - 样式与「自动刷本」统一：GROUP_CARD_CLASS + ROW_DIVIDER_CLASS + ToggleGroup + Accordion；
// - 仅在页面可见时 1 Hz 轮询，离开或隐藏自动停轮询并保留上次结果。

import { effect, Scroll, signal, Text, View, windowSize } from "nsh";
import {
  Accordion,
  AccordionHeader,
  AccordionItem,
  AccordionPanel,
  AccordionTrigger,
  Progress,
} from "nsh/base";
import { Area, Grid, Line, Plot, PlotAxis } from "nsh/base/plot";
import {
  backendMode,
  getPerfStatsFallback,
  loadPerfHistory,
  loadPerfRuns,
  perfError,
  perfHistory,
  perfLoading,
  perfRuns,
  perfSamples,
  perfSnapshot,
  refreshPerfNow,
  sidebarCollapsed,
  sidebarWidth,
} from "../store";
import type { PerfSample, PerfStats } from "../types";
import {
  ActionButton,
  GROUP_CARD_CLASS,
  ROW_DIVIDER_CLASS,
  SegmentedPills,
  SelectBox,
  StatusBadge,
} from "./ui";

const FGO_CYCLE_LABELS = ["结算", "感知", "技能", "等卡", "选卡", "阶段6", "阶段7", "阶段8"];

interface ChartPoint {
  i: number;
  elapsedSec: number;
  v: number;
}

function fmtNum(v: number | null | undefined, digits = 1): string {
  if (v === null || v === undefined || !Number.isFinite(v)) return "—";
  return v.toFixed(digits);
}

function fmtDurationSec(ms: number): string {
  if (!Number.isFinite(ms) || ms <= 0) return "0s";
  const sec = Math.max(0, Math.round(ms / 1000));
  if (sec < 60) return `${sec}s`;
  const m = Math.floor(sec / 60);
  const s = sec % 60;
  return `${m}m${s < 10 ? "0" : ""}${s}s`;
}

function buildPoints(
  samples: PerfSample[],
  pick: (s: PerfSample) => number | null,
): ChartPoint[] {
  const out: ChartPoint[] = [];
  for (let idx = 0; idx < samples.length; idx += 1) {
    const raw = pick(samples[idx]);
    if (raw === null || raw === undefined || !Number.isFinite(raw)) continue;
    out.push({
      i: out.length,
      elapsedSec: Math.round(samples[idx].elapsed_ms / 1000),
      v: raw,
    });
  }
  return out;
}

function MetricPlotCard(props: {
  title: string;
  unit: string;
  currentText: string;
  avgText: string;
  peakText: string;
  extraText?: string;
  points: () => ChartPoint[];
  strokeClass: string;
  fillClass: string;
  dotClass: string;
  minDomainMax: number;
  digits?: number;
}) {
  const hoverIdx = signal<number | null>(null);
  const pts = () => props.points();
  const yMax = () => {
    let hi = props.minDomainMax;
    for (const p of pts()) {
      if (p.v > hi) hi = p.v;
    }
    return Math.ceil(hi * 1.15);
  };
  const hovered = () => {
    const idx = hoverIdx();
    const list = pts();
    if (idx === null || idx < 0 || idx >= list.length) return null;
    return list[idx];
  };

  return (
    <View class={`${GROUP_CARD_CLASS} flex-1 min-w-[240px] p-3.5 gap-2`}>
      <View class="flex-row items-baseline justify-between gap-2">
        <View class="gap-0.5 min-w-0">
          <Text class="text-[12px] leading-[16px] font-medium text-muted-foreground">
            {props.title}
          </Text>
          <View class="flex-row items-baseline gap-1">
            <Text
              class="text-[22px] leading-[28px] font-semibold text-foreground"
              style={{ fontVariant: ["tabular-nums"] }}
            >
              {props.currentText}
            </Text>
            <Text class="text-[12px] leading-[16px] text-muted-foreground">
              {props.unit}
            </Text>
          </View>
        </View>
        <If when={Boolean(props.extraText)}>
          <Text
            class="text-[11px] leading-[15px] text-muted-foreground shrink-0 text-right"
            style={{ fontVariant: ["tabular-nums"] }}
          >
            {props.extraText}
          </Text>
        </If>
      </View>

      <View class="h-[112px] pl-8 pr-1 pt-1 pb-1">
        <If
          when={pts().length >= 2}
          else={
            <View class="flex-1 rounded-[6px] bg-black/[0.025] dark:bg-white/[0.03] items-center justify-center">
              <Text class="text-[12px] leading-[16px] text-muted-foreground">
                暂无足够采样点
              </Text>
            </View>
          }
        >
          <Plot
            data={pts()}
            x="i"
            y="v"
            xScale={{ type: "point" }}
            yScale={{ type: "linear", domain: [0, yMax()] }}
            class="w-full h-full"
            accessibilityLabel={`${props.title} 曲线`}
            crossLineClass="w-px bg-black/20 dark:bg-white/30"
            dotClass={`size-2 rounded-full border border-white ${props.dotClass}`}
            tooltipPlacement="top"
            tooltipOffset={2}
            onHoverChange={(e) => hoverIdx.set(e.index)}
            tooltipContent={
              hovered() ? (
                <View class="px-2 py-0.5 rounded-[5px] bg-popover border border-border shadow-sm">
                  <Text
                    class="text-[11px] leading-[14px] text-popover-foreground"
                    style={{ fontVariant: ["tabular-nums"] }}
                  >
                    {`${hovered()!.elapsedSec}s · ${hovered()!.v.toFixed(props.digits ?? 1)} ${props.unit}`}
                  </Text>
                </View>
              ) : undefined
            }
          >
            <Grid
              ticks={3}
              class="stroke-black/[0.06] dark:stroke-white/[0.08]"
              style={{ strokeWidth: 1, strokeDasharray: "3 3" }}
            />
            <Area curve="linear" y0={0} class={props.fillClass} />
            <Line
              curve="linear"
              class={props.strokeClass}
              style={{ strokeWidth: 1.8 }}
            />
            <PlotAxis
              placement="left"
              ticks={3}
              format={(v) => String(Math.round(v))}
              labelClass="text-[10px] leading-[12px] text-muted-foreground pr-1"
            />
          </Plot>
        </If>
      </View>

      <View class={`pt-2 ${ROW_DIVIDER_CLASS} flex-row items-center justify-between gap-2`}>
        <Text
          class="text-[11px] leading-[15px] text-muted-foreground"
          style={{ fontVariant: ["tabular-nums"] }}
        >
          平均 {props.avgText}
        </Text>
        <Text
          class="text-[11px] leading-[15px] text-muted-foreground"
          style={{ fontVariant: ["tabular-nums"] }}
        >
          峰值 {props.peakText}
        </Text>
      </View>
    </View>
  );
}

function StatKv(props: { label: string; value: string; divider?: boolean }) {
  return (
    <View
      class={`px-3.5 py-2 flex-row items-center justify-between gap-3 ${props.divider ? ROW_DIVIDER_CLASS : ""}`}
    >
      <Text class="text-[12px] leading-[16px] text-muted-foreground">{props.label}</Text>
      <Text
        class="text-[13px] leading-[18px] font-medium text-foreground"
        style={{ fontVariant: ["tabular-nums"] }}
      >
        {props.value}
      </Text>
    </View>
  );
}

export function PerfPage() {
  const mode = signal<"live" | "history">("live");
  const selectedRunId = signal<string>("");
  const detailOpen = signal<string[]>([]);

  const contentWidth = () => {
    const winW = windowSize().width || 740;
    const sb = winW >= 660 && !sidebarCollapsed() ? sidebarWidth() : 0;
    return Math.max(320, winW - sb - 32);
  };
  const twoCol = () => contentWidth() >= 540;

  effect(() => {
    if (mode() === "history") {
      void loadPerfRuns().then(() => {
        const list = perfRuns();
        if (!selectedRunId() && list.length > 0) {
          const first = String(list[0].run_id);
          selectedRunId.set(first);
          void loadPerfHistory(list[0].run_id);
        }
      });
    }
  });

  const activeSamples = (): PerfSample[] => {
    if (mode() === "history") return perfHistory()?.samples ?? [];
    return perfSamples();
  };

  const activeStats = (): PerfStats => {
    if (mode() === "history") return perfHistory()?.stats ?? getPerfStatsFallback();
    return perfSnapshot()?.stats ?? getPerfStatsFallback();
  };

  const latest = (): PerfSample | null => {
    const list = activeSamples();
    return list.length > 0 ? list[list.length - 1] : null;
  };

  const cpuPts = () => buildPoints(activeSamples(), (s) => s.cpu_pct);
  const memPts = () => buildPoints(activeSamples(), (s) => s.mem_mb);
  const framePts = () =>
    buildPoints(activeSamples(), (s) =>
      s.capture_ms === null && s.post_ms === null
        ? null
        : (s.capture_ms ?? 0) + (s.post_ms ?? 0),
    );
  const ocrPts = () => buildPoints(activeSamples(), (s) => s.ocr_ms);

  const curFrameMs = () => {
    const l = latest();
    if (!l || (l.capture_ms === null && l.post_ms === null)) return null;
    return (l.capture_ms ?? 0) + (l.post_ms ?? 0);
  };

  const runItems = () =>
    perfRuns().map((r) => ({
      value: String(r.run_id),
      title: `#${r.run_id} · ${r.task_name || "任务"} · ${fmtDurationSec(r.ended_ms - r.started_ms)} · CPU ${r.cpu_avg.toFixed(1)}%`,
    }));

  const statusBadge = (): { text: string; tone: "ok" | "info" | "neutral" | "warn" } => {
    if (mode() === "history") return { text: "历史记录", tone: "info" };
    const snap = perfSnapshot();
    if (snap?.sampling || snap?.running) return { text: "采样中 · 1Hz", tone: "ok" };
    if (activeSamples().length > 0) return { text: "已停止 · 上次结果", tone: "neutral" };
    return { text: "待采样", tone: "neutral" };
  };

  const cycleRows = () => {
    const c = activeStats().cycle;
    if (!c || c.cycles <= 0) return [];
    const total = Math.max(1, c.total_avg);
    return c.phase_avg
      .map((ms, idx) => ({
        idx,
        label: FGO_CYCLE_LABELS[idx] ?? `阶段${idx + 1}`,
        avg: ms,
        peak: c.phase_peak[idx] ?? 0,
        pct: Math.min(100, (ms / total) * 100),
      }))
      .filter((r) => r.avg > 0 || r.peak > 0);
  };

  return (
    <View testID="perf-page" class="flex-1 h-full flex-col overflow-hidden bg-transparent">
      {/* 顶栏（与任务页 46px 单行顶栏一致） */}
      <View class="px-4 min-h-[46px] py-1.5 border-b border-black/[0.06] dark:border-white/[0.08] flex-row items-center justify-between gap-2.5 shrink-0">
        <View class="flex-1 min-w-0 flex-row items-center gap-2.5">
          <Text class="text-[15px] leading-[20px] font-semibold text-foreground shrink-0">
            性能
          </Text>
          <StatusBadge
            text={statusBadge().text}
            tone={statusBadge().tone}
            class="px-1.5 py-0"
          />
          <If when={backendMode() === "mock"}>
            <StatusBadge text="Mock" tone="warn" class="px-1.5 py-0" />
          </If>
        </View>

        <View class="flex-row items-center gap-2 shrink-0">
          <SegmentedPills
            testID="perf-mode-toggle"
            items={[
              { value: "live", label: "实时监控" },
              { value: "history", label: "历史记录" },
            ]}
            value={mode()}
            onChange={(v) => mode.set(v === "history" ? "history" : "live")}
          />
          <ActionButton
            testID="perf-refresh-btn"
            label="刷新"
            size="xs"
            variant="secondary"
            disabled={perfLoading()}
            onPress={() => {
              if (mode() === "live") {
                void refreshPerfNow(true);
              } else {
                void loadPerfRuns();
                const rid = Number.parseInt(selectedRunId(), 10);
                if (Number.isFinite(rid) && rid > 0) void loadPerfHistory(rid);
              }
            }}
          />
        </View>
      </View>

      <Scroll scrollbar={false} class="flex-1" contentClass="px-4 pt-3 pb-4 gap-3">
        <If when={Boolean(perfError())}>
          <View class="px-3 py-2 rounded-[7px] bg-[#FEE2E2]/80 dark:bg-[#3F1919]">
            <Text class="text-[12px] leading-[16px] text-[#B91C1C] dark:text-[#FCA5A5]">
              {perfError()}
            </Text>
          </View>
        </If>

        <If when={mode() === "history"}>
          <View class={`${GROUP_CARD_CLASS} px-3.5 py-2.5 flex-row items-center justify-between gap-3 flex-wrap`}>
            <Text class="text-[13px] leading-[18px] font-medium text-foreground shrink-0">
              选择历史运行
            </Text>
            <If
              when={runItems().length > 0}
              else={
                <Text class="text-[12px] leading-[16px] text-muted-foreground">
                  {perfLoading() ? "正在读取历史记录…" : "暂无已落盘记录（logs/perf）"}
                </Text>
              }
            >
              <SelectBox
                testID="perf-history-select"
                accessibilityLabel="选择历史运行"
                items={runItems()}
                value={selectedRunId()}
                triggerClass="w-[290px] h-[30px]"
                popupClass="w-[340px]"
                onChange={(v) => {
                  selectedRunId.set(v);
                  const rid = Number.parseInt(v, 10);
                  if (Number.isFinite(rid) && rid > 0) void loadPerfHistory(rid);
                }}
              />
            </If>
          </View>
        </If>

        {/* 核心 2×2 指标折线卡 */}
        <If
          when={twoCol()}
          else={
            <View class="gap-2.5">
              <MetricPlotCard
                title="CPU 使用（全核心）"
                unit="%"
                currentText={fmtNum(latest()?.cpu_pct)}
                avgText={`${fmtNum(activeStats().cpu_avg)}%`}
                peakText={`${fmtNum(activeStats().cpu_peak)}%`}
                extraText={
                  activeStats().cores > 0
                    ? `等效 ${fmtNum(latest()?.cpu_cores, 2)} / ${activeStats().cores} 核`
                    : undefined
                }
                points={cpuPts}
                strokeClass="stroke-[#0067C0] dark:stroke-[#60A5FA]"
                fillClass="fill-[#0067C0]/12 dark:fill-[#60A5FA]/15"
                dotClass="bg-[#0067C0]"
                minDomainMax={20}
              />
              <MetricPlotCard
                title="运行内存（工作集）"
                unit="MB"
                currentText={fmtNum(latest()?.mem_mb)}
                avgText={`${fmtNum(activeStats().mem_avg)} MB`}
                peakText={`${fmtNum(activeStats().mem_peak)} MB`}
                extraText={`提交 ${fmtNum(activeStats().commit_mb, 0)} MB`}
                points={memPts}
                strokeClass="stroke-[#16A34A] dark:stroke-[#4ADE80]"
                fillClass="fill-[#16A34A]/12 dark:fill-[#4ADE80]/15"
                dotClass="bg-[#16A34A]"
                minDomainMax={120}
              />
              <MetricPlotCard
                title="取帧耗时（抓帧 + 后处理）"
                unit="ms"
                currentText={fmtNum(curFrameMs())}
                avgText={`${fmtNum(activeStats().frame_avg)} ms`}
                peakText={`${fmtNum(activeStats().frame_peak)} ms`}
                extraText={`抓 ${fmtNum(activeStats().capture_avg)} / 后 ${fmtNum(activeStats().post_avg)}`}
                points={framePts}
                strokeClass="stroke-[#D97706] dark:stroke-[#FBBF24]"
                fillClass="fill-[#D97706]/12 dark:fill-[#FBBF24]/15"
                dotClass="bg-[#D97706]"
                minDomainMax={40}
              />
              <MetricPlotCard
                title="文字识别耗时（OCR）"
                unit="ms"
                currentText={fmtNum(latest()?.ocr_ms)}
                avgText={`${fmtNum(activeStats().ocr_avg)} ms`}
                peakText={`${fmtNum(activeStats().ocr_peak)} ms`}
                extraText={`命中 ${(activeStats().ocr_hit_rate * 100).toFixed(0)}%`}
                points={ocrPts}
                strokeClass="stroke-[#7C3AED] dark:stroke-[#A78BFA]"
                fillClass="fill-[#7C3AED]/12 dark:fill-[#A78BFA]/15"
                dotClass="bg-[#7C3AED]"
                minDomainMax={50}
              />
            </View>
          }
        >
          <View class="gap-2.5">
            <View class="flex-row gap-2.5">
              <MetricPlotCard
                title="CPU 使用（全核心）"
                unit="%"
                currentText={fmtNum(latest()?.cpu_pct)}
                avgText={`${fmtNum(activeStats().cpu_avg)}%`}
                peakText={`${fmtNum(activeStats().cpu_peak)}%`}
                extraText={
                  activeStats().cores > 0
                    ? `等效 ${fmtNum(latest()?.cpu_cores, 2)} / ${activeStats().cores} 核`
                    : undefined
                }
                points={cpuPts}
                strokeClass="stroke-[#0067C0] dark:stroke-[#60A5FA]"
                fillClass="fill-[#0067C0]/12 dark:fill-[#60A5FA]/15"
                dotClass="bg-[#0067C0]"
                minDomainMax={20}
              />
              <MetricPlotCard
                title="运行内存（工作集）"
                unit="MB"
                currentText={fmtNum(latest()?.mem_mb)}
                avgText={`${fmtNum(activeStats().mem_avg)} MB`}
                peakText={`${fmtNum(activeStats().mem_peak)} MB`}
                extraText={`提交 ${fmtNum(activeStats().commit_mb, 0)} MB`}
                points={memPts}
                strokeClass="stroke-[#16A34A] dark:stroke-[#4ADE80]"
                fillClass="fill-[#16A34A]/12 dark:fill-[#4ADE80]/15"
                dotClass="bg-[#16A34A]"
                minDomainMax={120}
              />
            </View>
            <View class="flex-row gap-2.5">
              <MetricPlotCard
                title="取帧耗时（抓帧 + 后处理）"
                unit="ms"
                currentText={fmtNum(curFrameMs())}
                avgText={`${fmtNum(activeStats().frame_avg)} ms`}
                peakText={`${fmtNum(activeStats().frame_peak)} ms`}
                extraText={`抓 ${fmtNum(activeStats().capture_avg)} / 后 ${fmtNum(activeStats().post_avg)}`}
                points={framePts}
                strokeClass="stroke-[#D97706] dark:stroke-[#FBBF24]"
                fillClass="fill-[#D97706]/12 dark:fill-[#FBBF24]/15"
                dotClass="bg-[#D97706]"
                minDomainMax={40}
              />
              <MetricPlotCard
                title="文字识别耗时（OCR）"
                unit="ms"
                currentText={fmtNum(latest()?.ocr_ms)}
                avgText={`${fmtNum(activeStats().ocr_avg)} ms`}
                peakText={`${fmtNum(activeStats().ocr_peak)} ms`}
                extraText={`命中 ${(activeStats().ocr_hit_rate * 100).toFixed(0)}%`}
                points={ocrPts}
                strokeClass="stroke-[#7C3AED] dark:stroke-[#A78BFA]"
                fillClass="fill-[#7C3AED]/12 dark:fill-[#A78BFA]/15"
                dotClass="bg-[#7C3AED]"
                minDomainMax={50}
              />
            </View>
          </View>
        </If>

        {/* 扩展指标（Win11 SettingsExpander 一体化卡片） */}
        <Accordion value={detailOpen()} onChange={(e) => detailOpen.set(e.value)}>
          <AccordionItem value="detail" class={GROUP_CARD_CLASS}>
            <AccordionHeader level={3}>
              <AccordionTrigger class="w-full min-h-[38px] px-3.5 py-1.5 bg-transparent hover:bg-black/[0.025] dark:hover:bg-white/[0.04] flex-row items-center justify-between transition-colors">
                <Text class="text-[13px] leading-[18px] font-medium text-foreground">
                  扩展诊断指标
                </Text>
                <View class="flex-row items-center gap-1">
                  <Text class="text-[12px] leading-[16px] text-muted-foreground">
                    {detailOpen().includes("detail")
                      ? "收起"
                      : "匹配 · 帧率 · 批量并行 · 回合阶段"}
                  </Text>
                  <Text
                    class={`text-[12px] leading-[16px] text-muted-foreground transition-transform duration-150 ${
                      detailOpen().includes("detail") ? "rotate-180" : "rotate-0"
                    }`}
                  >
                    ▾
                  </Text>
                </View>
              </AccordionTrigger>
            </AccordionHeader>
            <AccordionPanel reveal>
              <View class={ROW_DIVIDER_CLASS}>
                <StatKv
                  label="模板匹配（平均 / 峰值 / 命中率）"
                  value={`${fmtNum(activeStats().match_avg)} / ${fmtNum(activeStats().match_peak)} ms · ${(activeStats().match_hit_rate * 100).toFixed(0)}%`}
                />
                <StatKv
                  label="帧率与静止跳过率"
                  value={`${fmtNum(activeStats().fps_avg)} FPS（峰值 ${fmtNum(activeStats().fps_peak)}）· 跳过 ${(activeStats().skip_rate * 100).toFixed(0)}%`}
                  divider
                />
                <StatKv
                  label="OCR 批量（调用 / ROI / 并行率）"
                  value={`${activeStats().ocr_batch_calls} 次 / ${activeStats().ocr_batch_rois} 框 · ${(activeStats().batch_parallel_rate * 100).toFixed(0)}%`}
                  divider
                />
                <StatKv
                  label="预过滤跳过 / 累计点击"
                  value={`${activeStats().prefilter_skip} 次 / ${activeStats().taps} 次`}
                  divider
                />
                <StatKv
                  label="进程峰值工作集 / 提交内存"
                  value={`${fmtNum(activeStats().proc_peak_ws_mb)} MB / ${fmtNum(activeStats().commit_mb)} MB`}
                  divider
                />
              </View>

              <If when={cycleRows().length > 0}>
                <View class={`px-3.5 py-2.5 gap-2 ${ROW_DIVIDER_CLASS}`}>
                  <View class="flex-row items-center justify-between">
                    <Text class="text-[12px] leading-[16px] font-medium text-foreground">
                      回合周期阶段拆解（共 {activeStats().cycle.cycles} 回合）
                    </Text>
                    <Text
                      class="text-[11px] leading-[15px] text-muted-foreground"
                      style={{ fontVariant: ["tabular-nums"] }}
                    >
                      均 {fmtNum(activeStats().cycle.total_avg, 0)} ms / 峰 {fmtNum(activeStats().cycle.total_peak, 0)} ms
                    </Text>
                  </View>
                  <View class="gap-1.5">
                    <Each of={cycleRows()} key={(r) => String(r.idx)}>
                      {(row) => (
                        <View class="flex-row items-center gap-2.5">
                          <Text class="w-[42px] text-[11px] leading-[15px] text-muted-foreground shrink-0">
                            {row().label}
                          </Text>
                          <Progress
                            value={row().pct}
                            class="flex-1"
                            trackClass="h-1.5 w-full rounded-full bg-black/[0.06] dark:bg-white/[0.08]"
                            indicatorClass="h-full rounded-full bg-primary"
                          />
                          <Text
                            class="w-[104px] text-right text-[11px] leading-[15px] text-muted-foreground shrink-0"
                            style={{ fontVariant: ["tabular-nums"] }}
                          >
                            {`${fmtNum(row().avg, 0)} / ${fmtNum(row().peak, 0)} ms`}
                          </Text>
                        </View>
                      )}
                    </Each>
                  </View>
                </View>
              </If>
            </AccordionPanel>
          </AccordionItem>
        </Accordion>
      </Scroll>
    </View>
  );
}
