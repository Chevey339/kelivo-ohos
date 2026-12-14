import { Persona, UsageStatRow } from './Models';
import { UsageEventRow, UsagePurpose, convertUsdToCurrency, usagePurposeLabel } from './UsageLedger';

export type StatsRangePreset = 'today' | '7d' | '30d' | '90d' | 'all';
export type LedgerMetricKind = 'tokens' | 'cost' | 'requests' | 'cache';
export type LedgerBreakdownDim = 'provider' | 'model' | 'purpose' | 'assistant';

export interface LedgerRankRow {
  key: string;
  label: string;
  totalTokens: number;
  requests: number;
  costDisplay: number;
  cachedTokens: number;
  ratioPct: number;
}

export interface LedgerDailyPoint {
  day: string;
  shortDay: string;
  promptTokens: number;
  completionTokens: number;
  cachedTokens: number;
  totalTokens: number;
  requests: number;
  costDisplay: number;
  promptPct: number;
  compPct: number;
  valuePct: number;
  isToday: boolean;
}

export interface LedgerDashboardData {
  totalTokens: number;
  promptTokens: number;
  completionTokens: number;
  cachedTokens: number;
  totalRequests: number;
  activeDays: number;
  totalCostDisplay: number;
  totalSavedDisplay: number;
  avgTokensPerReq: number;
  cacheHitPct: number;
  tokensDeltaPct?: number;
  costDeltaPct?: number;
  requestsDeltaPct?: number;
  filteredEvents: UsageEventRow[];
  dailySeries: LedgerDailyPoint[];
  providerRanks: LedgerRankRow[];
  modelRanks: LedgerRankRow[];
  purposeRanks: LedgerRankRow[];
  assistantRanks: LedgerRankRow[];
}

export interface UsageHeatmapCell {
  day: string;
  shortDay: string;
  promptTokens: number;
  completionTokens: number;
  totalTokens: number;
  msgCount: number;
  level: number;
  isToday: boolean;
}

export interface UsageHeatmapRow {
  dayOfWeek: number;
  label: string;
  cells: UsageHeatmapCell[];
}

export interface UsageDailyBar {
  day: string;
  shortDay: string;
  promptTokens: number;
  completionTokens: number;
  totalTokens: number;
  promptPct: number;
  compPct: number;
  isToday: boolean;
}

export interface UsageRankRow {
  key: string;
  label: string;
  totalTokens: number;
  msgCount: number;
  ratioPct: number;
}

export interface UsageBarPctPair {
  promptPct: number;
  compPct: number;
}

export interface UsageDashboardData {
  totalTokens: number;
  promptTokens: number;
  completionTokens: number;
  cachedTokens: number;
  totalMessages: number;
  activeDays: number;
  avgTokensPerMsg: number;
  outputSharePct: number;
  heatmapStartDay: string;
  heatmapEndDay: string;
  heatmapRows: UsageHeatmapRow[];
  recentBars: UsageDailyBar[];
  modelRanks: UsageRankRow[];
  personaRanks: UsageRankRow[];
}

interface DayUsageBucket {
  prompt: number;
  comp: number;
  msgs: number;
}

interface RankCountBucket {
  total: number;
  msgs: number;
}

interface RankRawEntry {
  key: string;
  label: string;
  totalTokens: number;
  msgCount: number;
}

function padTwo(n: number): string {
  return n < 10 ? `0${n}` : `${n}`;
}

/**
 * Formats a Date into local calendar `YYYY-MM-DD`.
 */
export function formatLocalDay(d: Date): string {
  return `${d.getFullYear()}-${padTwo(d.getMonth() + 1)}-${padTwo(d.getDate())}`;
}

/**
 * Formats a Date into local wall-clock `HH:mm:ss`.
 */
export function formatLocalTime(d: Date): string {
  return `${padTwo(d.getHours())}:${padTwo(d.getMinutes())}:${padTwo(d.getSeconds())}`;
}

/**
 * Formats token or request counts compactly (`M`, `K`, or integer).
 */
export function formatUsageCount(n: number): string {
  const safe = n > 0 ? n : 0;
  if (safe >= 1000000) {
    return `${(safe / 1000000).toFixed(2)}M`;
  }
  if (safe >= 1000) {
    return `${(safe / 1000).toFixed(1)}K`;
  }
  return `${Math.round(safe)}`;
}

/**
 * Computes stacked input/output bar percentages strictly bounded to `[0, 100]` in total.
 */
export function computeStackedBarPcts(
  promptTokens: number,
  completionTokens: number,
  maxBar: number
): UsageBarPctPair {
  if (maxBar <= 0 || (promptTokens <= 0 && completionTokens <= 0)) {
    return { promptPct: 0, compPct: 0 };
  }
  let promptPct = promptTokens > 0 ? Math.max(2, Math.round((promptTokens / maxBar) * 100)) : 0;
  let compPct = completionTokens > 0 ? Math.max(2, Math.round((completionTokens / maxBar) * 100)) : 0;

  if (promptPct + compPct > 100) {
    if (promptPct > 0 && compPct > 0) {
      if (promptPct <= compPct) {
        promptPct = Math.min(promptPct, 98);
        compPct = 100 - promptPct;
      } else {
        compPct = Math.min(compPct, 98);
        promptPct = 100 - compPct;
      }
    } else if (promptPct > 0) {
      promptPct = 100;
    } else {
      compPct = 100;
    }
  }
  return { promptPct, compPct };
}

function buildSortedRankList(
  src: Map<string, RankCountBucket>,
  labelLookup: (k: string) => string
): UsageRankRow[] {
  const raw: RankRawEntry[] = [];
  let top = 0;
  src.forEach((v: RankCountBucket, k: string) => {
    if (v.total > top) {
      top = v.total;
    }
    raw.push({
      key: k,
      label: labelLookup(k),
      totalTokens: v.total,
      msgCount: v.msgs
    });
  });

  raw.sort((a: RankRawEntry, b: RankRawEntry): number => {
    if (b.totalTokens !== a.totalTokens) {
      return b.totalTokens - a.totalTokens;
    }
    if (b.msgCount !== a.msgCount) {
      return b.msgCount - a.msgCount;
    }
    return a.key < b.key ? -1 : (a.key > b.key ? 1 : 0);
  });

  return raw.map((item: RankRawEntry): UsageRankRow => ({
    key: item.key,
    label: item.label,
    totalTokens: item.totalTokens,
    msgCount: item.msgCount,
    ratioPct: top > 0 && item.totalTokens > 0
      ? Math.max(4, Math.min(100, Math.round((item.totalTokens / top) * 100)))
      : 0
  }));
}

/**
 * Aggregates raw SQLite usage rows into KPI summaries, a Mon-Sun aligned 13-week
 * heatmap, 14-day stacked bars, and model/assistant rankings.
 */
export function computeUsageDashboard(
  rows: UsageStatRow[],
  personas: Persona[],
  now?: Date
): UsageDashboardData {
  let pSum = 0;
  let cSum = 0;
  let cachedSum = 0;
  let mSum = 0;

  const dayMap = new Map<string, DayUsageBucket>();
  const modelMap = new Map<string, RankCountBucket>();
  const personaMap = new Map<string, RankCountBucket>();

  const personaNames = new Map<string, string>();
  for (let i = 0; i < personas.length; i++) {
    personaNames.set(personas[i].id, personas[i].name);
  }

  for (let i = 0; i < rows.length; i++) {
    const r = rows[i];
    pSum += r.promptTokens;
    cSum += r.completionTokens;
    cachedSum += r.cachedTokens;
    mSum += r.msgCount;

    const dEntry: DayUsageBucket = dayMap.get(r.day) ?? { prompt: 0, comp: 0, msgs: 0 };
    dEntry.prompt += r.promptTokens;
    dEntry.comp += r.completionTokens;
    dEntry.msgs += r.msgCount;
    dayMap.set(r.day, dEntry);

    const mKey = r.model || 'unknown';
    const mEntry: RankCountBucket = modelMap.get(mKey) ?? { total: 0, msgs: 0 };
    mEntry.total += r.promptTokens + r.completionTokens;
    mEntry.msgs += r.msgCount;
    modelMap.set(mKey, mEntry);

    const perKey = r.personaId || 'default';
    const perEntry: RankCountBucket = personaMap.get(perKey) ?? { total: 0, msgs: 0 };
    perEntry.total += r.promptTokens + r.completionTokens;
    perEntry.msgs += r.msgCount;
    personaMap.set(perKey, perEntry);
  }

  let activeDays = 0;
  dayMap.forEach((v: DayUsageBucket) => {
    if (v.prompt + v.comp > 0 || v.msgs > 0) {
      activeDays += 1;
    }
  });

  const totalTokens = pSum + cSum;
  const avgTokensPerMsg = mSum > 0 ? Math.round(totalTokens / mSum) : 0;
  const outputSharePct = totalTokens > 0 ? Math.round((cSum / totalTokens) * 1000) / 10 : 0;

  const refNow = now ?? new Date();
  const today = new Date(refNow.getFullYear(), refNow.getMonth(), refNow.getDate());
  const todayStr = formatLocalDay(today);
  const todayDow = (today.getDay() + 6) % 7; // 0 = Mon .. 6 = Sun
  const currentWeekMonday = new Date(today.getFullYear(), today.getMonth(), today.getDate() - todayDow);
  const gridStartMonday = new Date(
    currentWeekMonday.getFullYear(),
    currentWeekMonday.getMonth(),
    currentWeekMonday.getDate() - 12 * 7
  );

  let maxHeatmapCell = 0;
  const weekCount = 13;
  for (let w = 0; w < weekCount; w++) {
    for (let dow = 0; dow < 7; dow++) {
      const dt = new Date(
        gridStartMonday.getFullYear(),
        gridStartMonday.getMonth(),
        gridStartMonday.getDate() + w * 7 + dow
      );
      if (dt.getTime() <= today.getTime()) {
        const dayStr = formatLocalDay(dt);
        const stat = dayMap.get(dayStr);
        const tot = stat ? stat.prompt + stat.comp : 0;
        if (tot > maxHeatmapCell) {
          maxHeatmapCell = tot;
        }
      }
    }
  }

  const weekdayLabels: string[] = ['一', '', '三', '', '五', '', '日'];
  const heatmapRows: UsageHeatmapRow[] = [];
  for (let dow = 0; dow < 7; dow++) {
    const cells: UsageHeatmapCell[] = [];
    for (let w = 0; w < weekCount; w++) {
      const dt = new Date(
        gridStartMonday.getFullYear(),
        gridStartMonday.getMonth(),
        gridStartMonday.getDate() + w * 7 + dow
      );
      const dayStr = formatLocalDay(dt);
      if (dt.getTime() > today.getTime()) {
        cells.push({
          day: dayStr,
          shortDay: dayStr.slice(5),
          promptTokens: 0,
          completionTokens: 0,
          totalTokens: 0,
          msgCount: 0,
          level: -1,
          isToday: false
        });
      } else {
        const stat = dayMap.get(dayStr);
        const pr = stat ? stat.prompt : 0;
        const cp = stat ? stat.comp : 0;
        const tot = pr + cp;
        const msgs = stat ? stat.msgs : 0;
        const level = tot <= 0 || maxHeatmapCell <= 0
          ? 0
          : Math.min(4, Math.max(1, Math.ceil((tot / maxHeatmapCell) * 4)));
        cells.push({
          day: dayStr,
          shortDay: dayStr.slice(5),
          promptTokens: pr,
          completionTokens: cp,
          totalTokens: tot,
          msgCount: msgs,
          level,
          isToday: dayStr === todayStr
        });
      }
    }
    heatmapRows.push({
      dayOfWeek: dow,
      label: weekdayLabels[dow],
      cells
    });
  }

  let maxBar = 0;
  for (let offset = 13; offset >= 0; offset--) {
    const dt = new Date(today.getFullYear(), today.getMonth(), today.getDate() - offset);
    const stat = dayMap.get(formatLocalDay(dt));
    const tot = stat ? stat.prompt + stat.comp : 0;
    if (tot > maxBar) {
      maxBar = tot;
    }
  }

  const recentBars: UsageDailyBar[] = [];
  for (let offset = 13; offset >= 0; offset--) {
    const dt = new Date(today.getFullYear(), today.getMonth(), today.getDate() - offset);
    const dayStr = formatLocalDay(dt);
    const stat = dayMap.get(dayStr);
    const pr = stat ? stat.prompt : 0;
    const cp = stat ? stat.comp : 0;
    const tot = pr + cp;
    const pcts = computeStackedBarPcts(pr, cp, maxBar);
    recentBars.push({
      day: dayStr,
      shortDay: dayStr.slice(5),
      promptTokens: pr,
      completionTokens: cp,
      totalTokens: tot,
      promptPct: pcts.promptPct,
      compPct: pcts.compPct,
      isToday: offset === 0
    });
  }

  const modelRanks = buildSortedRankList(modelMap, (k: string): string => k);
  const personaRanks = buildSortedRankList(personaMap, (k: string): string => {
    const named = personaNames.get(k);
    if (named && named.length > 0) {
      return named;
    }
    if (!k || k === 'default') {
      return '默认助手';
    }
    return k;
  });

  return {
    totalTokens,
    promptTokens: pSum,
    completionTokens: cSum,
    cachedTokens: cachedSum,
    totalMessages: mSum,
    activeDays,
    avgTokensPerMsg,
    outputSharePct,
    heatmapStartDay: formatLocalDay(gridStartMonday),
    heatmapEndDay: todayStr,
    heatmapRows,
    recentBars,
    modelRanks,
    personaRanks
  };
}

interface LedgerRankBucket {
  tokens: number;
  requests: number;
  cost: number;
  cached: number;
}

interface LedgerDayBucket {
  prompt: number;
  comp: number;
  cached: number;
  requests: number;
  cost: number;
}

function startOfDayTs(dt: Date): number {
  return new Date(dt.getFullYear(), dt.getMonth(), dt.getDate(), 0, 0, 0, 0).getTime();
}

function rangeDaysCount(range: StatsRangePreset): number {
  if (range === 'today') return 1;
  if (range === '7d') return 7;
  if (range === '30d') return 30;
  if (range === '90d') return 90;
  return 0;
}

function computeDeltaPct(current: number, previous: number): number | undefined {
  if (previous <= 0) {
    return current > 0 ? 100 : undefined;
  }
  return Math.round(((current - previous) / previous) * 100);
}

function buildLedgerRanks(
  src: Map<string, LedgerRankBucket>,
  labelLookup: (k: string) => string
): LedgerRankRow[] {
  const rows: LedgerRankRow[] = [];
  let maxTokens = 0;
  src.forEach((b: LedgerRankBucket, key: string) => {
    if (b.tokens > maxTokens) maxTokens = b.tokens;
    rows.push({
      key,
      label: labelLookup(key),
      totalTokens: b.tokens,
      requests: b.requests,
      costDisplay: b.cost,
      cachedTokens: b.cached,
      ratioPct: 0
    });
  });
  rows.sort((a: LedgerRankRow, b: LedgerRankRow): number => {
    if (b.totalTokens !== a.totalTokens) return b.totalTokens - a.totalTokens;
    return b.requests - a.requests;
  });
  for (let i = 0; i < rows.length; i++) {
    rows[i].ratioPct = maxTokens > 0 && rows[i].totalTokens > 0
      ? Math.max(4, Math.min(100, Math.round((rows[i].totalTokens / maxTokens) * 100)))
      : 0;
  }
  return rows;
}

/** Compute period-filtered usage dashboard & period-over-period delta metrics from usage events. */
export function computeLedgerDashboard(
  events: UsageEventRow[],
  range: StatsRangePreset,
  metric: LedgerMetricKind,
  currency: 'USD' | 'CNY',
  personas: Persona[],
  now?: Date
): LedgerDashboardData {
  const ref = now ? new Date(now.getTime()) : new Date();
  const todayStart = startOfDayTs(ref);
  const daysWin = rangeDaysCount(range);
  const windowStart = daysWin > 0 ? todayStart - (daysWin - 1) * 86400000 : 0;
  const prevStart = daysWin > 0 ? windowStart - daysWin * 86400000 : 0;

  const filtered: UsageEventRow[] = [];
  let prevTokens = 0;
  let prevCost = 0;
  let prevRequests = 0;

  for (let i = 0; i < events.length; i++) {
    const ev = events[i];
    if (daysWin === 0 || ev.ts >= windowStart) {
      filtered.push(ev);
    } else if (ev.ts >= prevStart && ev.ts < windowStart) {
      prevTokens += ev.totalTokens || (ev.promptTokens + ev.completionTokens);
      prevCost += convertUsdToCurrency(ev.costUsd || 0, currency);
      prevRequests += ev.requestCount || 1;
    }
  }

  let promptSum = 0;
  let compSum = 0;
  let cachedSum = 0;
  let reqSum = 0;
  let costSum = 0;
  let savedSum = 0;

  const dayMap = new Map<string, LedgerDayBucket>();
  const providerMap = new Map<string, LedgerRankBucket>();
  const modelMap = new Map<string, LedgerRankBucket>();
  const purposeMap = new Map<string, LedgerRankBucket>();
  const assistantMap = new Map<string, LedgerRankBucket>();
  const providerLabels = new Map<string, string>();
  const personaLabels = new Map<string, string>();
  for (let i = 0; i < personas.length; i++) {
    personaLabels.set(personas[i].id, personas[i].name);
  }

  const bumpRank = (map: Map<string, LedgerRankBucket>, key: string, ev: UsageEventRow, cDisp: number): void => {
    const cur = map.get(key) ?? { tokens: 0, requests: 0, cost: 0, cached: 0 };
    cur.tokens += (ev.promptTokens + ev.completionTokens);
    cur.requests += ev.requestCount || 1;
    cur.cost += cDisp;
    cur.cached += ev.cachedTokens || 0;
    map.set(key, cur);
  };

  for (let i = 0; i < filtered.length; i++) {
    const ev = filtered[i];
    const pTok = Math.max(0, ev.promptTokens || 0);
    const cTok = Math.max(0, ev.completionTokens || 0);
    const caTok = Math.max(0, ev.cachedTokens || 0);
    const reqs = Math.max(1, ev.requestCount || 1);
    const cDisp = convertUsdToCurrency(ev.costUsd || 0, currency);
    const sDisp = convertUsdToCurrency(ev.savedUsd || 0, currency);

    promptSum += pTok;
    compSum += cTok;
    cachedSum += caTok;
    reqSum += reqs;
    costSum += cDisp;
    savedSum += sDisp;

    const db = dayMap.get(ev.day) ?? { prompt: 0, comp: 0, cached: 0, requests: 0, cost: 0 };
    db.prompt += pTok;
    db.comp += cTok;
    db.cached += caTok;
    db.requests += reqs;
    db.cost += cDisp;
    dayMap.set(ev.day, db);

    const pKey = ev.providerId || ev.providerName || 'unknown';
    if (!providerLabels.has(pKey)) {
      providerLabels.set(pKey, ev.providerName || pKey || '未知服务商');
    }
    bumpRank(providerMap, pKey, ev, cDisp);
    bumpRank(modelMap, ev.modelId || '未知模型', ev, cDisp);
    bumpRank(purposeMap, ev.purpose || 'chat', ev, cDisp);
    bumpRank(assistantMap, ev.assistantId || 'default', ev, cDisp);
  }

  let activeDays = 0;
  dayMap.forEach((b: LedgerDayBucket) => {
    if (b.prompt + b.comp > 0 || b.requests > 0) activeDays++;
  });

  const barDays = daysWin > 0 && daysWin <= 14 ? daysWin : 14;
  const dailySeries: LedgerDailyPoint[] = [];
  let maxBarTokens = 0;
  let maxMetricVal = 0;
  for (let off = barDays - 1; off >= 0; off--) {
    const dt = new Date(ref.getFullYear(), ref.getMonth(), ref.getDate() - off);
    const b = dayMap.get(formatLocalDay(dt));
    const tok = b ? (b.prompt + b.comp) : 0;
    if (tok > maxBarTokens) maxBarTokens = tok;
    const mv = !b ? 0 : (
      metric === 'cost' ? b.cost :
      metric === 'requests' ? b.requests :
      metric === 'cache' ? b.cached : tok
    );
    if (mv > maxMetricVal) maxMetricVal = mv;
  }

  for (let off = barDays - 1; off >= 0; off--) {
    const dt = new Date(ref.getFullYear(), ref.getMonth(), ref.getDate() - off);
    const dayStr = formatLocalDay(dt);
    const b = dayMap.get(dayStr);
    const pr = b ? b.prompt : 0;
    const cp = b ? b.comp : 0;
    const ca = b ? b.cached : 0;
    const tot = pr + cp;
    const req = b ? b.requests : 0;
    const cd = b ? b.cost : 0;
    const pcts = computeStackedBarPcts(pr, cp, maxBarTokens);
    const mv = metric === 'cost' ? cd : (metric === 'requests' ? req : (metric === 'cache' ? ca : tot));
    const valPct = maxMetricVal > 0 && mv > 0 ? Math.max(4, Math.min(100, Math.round((mv / maxMetricVal) * 100))) : 0;
    dailySeries.push({
      day: dayStr,
      shortDay: dayStr.slice(5),
      promptTokens: pr,
      completionTokens: cp,
      cachedTokens: ca,
      totalTokens: tot,
      requests: req,
      costDisplay: cd,
      promptPct: pcts.promptPct,
      compPct: pcts.compPct,
      valuePct: valPct,
      isToday: off === 0
    });
  }

  const totalTokens = promptSum + compSum;
  return {
    totalTokens,
    promptTokens: promptSum,
    completionTokens: compSum,
    cachedTokens: cachedSum,
    totalRequests: reqSum,
    activeDays,
    totalCostDisplay: costSum,
    totalSavedDisplay: savedSum,
    avgTokensPerReq: reqSum > 0 ? Math.round(totalTokens / reqSum) : 0,
    cacheHitPct: promptSum > 0 ? Math.round((cachedSum / promptSum) * 100) : 0,
    tokensDeltaPct: daysWin > 0 ? computeDeltaPct(totalTokens, prevTokens) : undefined,
    costDeltaPct: daysWin > 0 ? computeDeltaPct(costSum, prevCost) : undefined,
    requestsDeltaPct: daysWin > 0 ? computeDeltaPct(reqSum, prevRequests) : undefined,
    filteredEvents: filtered,
    dailySeries,
    providerRanks: buildLedgerRanks(providerMap, (k: string): string => providerLabels.get(k) || k),
    modelRanks: buildLedgerRanks(modelMap, (k: string): string => k),
    purposeRanks: buildLedgerRanks(purposeMap, (k: string): string => usagePurposeLabel(k as UsagePurpose)),
    assistantRanks: buildLedgerRanks(assistantMap, (k: string): string => personaLabels.get(k) || (k === 'default' ? '默认助手' : k))
  };
}
