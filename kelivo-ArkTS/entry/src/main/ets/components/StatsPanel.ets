import { Persona, UsageStatRow } from '../core/Models';
import {
  UsageEventRow,
  formatCurrencyAmount,
  usagePurposeLabel
} from '../core/UsageLedger';
import {
  LedgerBreakdownDim,
  LedgerDailyPoint,
  LedgerDashboardData,
  LedgerMetricKind,
  LedgerRankRow,
  StatsRangePreset,
  computeLedgerDashboard,
  computeUsageDashboard,
  formatLocalTime,
  formatUsageCount,
  UsageDashboardData,
  UsageHeatmapCell,
  UsageHeatmapRow
} from '../core/UsageStatsLogic';

interface RangePresetOpt {
  id: StatsRangePreset;
  label: string;
}

interface MetricOpt {
  id: LedgerMetricKind;
  label: string;
}

interface DimOpt {
  id: LedgerBreakdownDim;
  label: string;
}

const RANGE_PRESET_OPTIONS: RangePresetOpt[] = [
  { id: 'today', label: '今天' },
  { id: '7d', label: '7天' },
  { id: '30d', label: '30天' },
  { id: '90d', label: '90天' },
  { id: 'all', label: '全部' }
];

const METRIC_OPTIONS: MetricOpt[] = [
  { id: 'tokens', label: 'Token' },
  { id: 'cost', label: '费用' },
  { id: 'requests', label: '请求数' },
  { id: 'cache', label: '缓存' }
];

const DIM_OPTIONS: DimOpt[] = [
  { id: 'provider', label: '供应商' },
  { id: 'model', label: '模型' },
  { id: 'purpose', label: '用途' },
  { id: 'assistant', label: '助手' }
];

@Component
export struct StatsPanel {
  @Prop @Watch('onPropsChanged') usageStats: UsageStatRow[] = [];
  @Prop @Watch('onPropsChanged') usageEvents: UsageEventRow[] = [];
  @Prop @Watch('onPropsChanged') personas: Persona[] = [];
  @Prop @Watch('onCurrencyPropChanged') usageCurrency: 'USD' | 'CNY' = 'CNY';
  @Prop embeddedInNav: boolean = false;
  onRefresh: () => Promise<UsageStatRow[] | void> = async () => {};
  onChangeCurrency: (currency: 'USD' | 'CNY') => void = () => {};
  onClose: () => void = () => {};

  @StorageProp('windowTopInsetVp') winTopInset: number = 0;
  @StorageProp('windowBottomInsetVp') winBottomInset: number = 0;
  @StorageProp('effectiveDarkMode') isDark: boolean = false;

  @State dashboard: UsageDashboardData = computeUsageDashboard([], []);
  @State ledgerData: LedgerDashboardData = computeLedgerDashboard([], '30d', 'tokens', 'CNY', []);
  @State viewMode: 'overview' | 'ledger' = 'overview';
  @State rangePreset: StatsRangePreset = '30d';
  @State trendMetric: LedgerMetricKind = 'tokens';
  @State breakdownDim: LedgerBreakdownDim = 'model';
  @State currency: 'USD' | 'CNY' = 'CNY';
  @State ledgerQuery: string = '';
  @State dataRev: number = 0;
  @State refreshing: boolean = false;
  @State lastRefreshedText: string = '';
  @State selectedDay: string = '';
  @State selectedDayTip: string = '';

  private readonly legendLevels: number[] = [0, 1, 2, 3, 4];

  aboutToAppear(): void {
    this.currency = this.usageCurrency === 'USD' ? 'USD' : 'CNY';
    this.recomputeAll();
    this.triggerRefresh(false);
  }

  private onCurrencyPropChanged(): void {
    this.currency = this.usageCurrency === 'USD' ? 'USD' : 'CNY';
    this.recomputeAll();
  }

  private onPropsChanged(): void {
    this.recomputeAll();
  }

  private recomputeAll(): void {
    const nextDash = computeUsageDashboard(this.usageStats, this.personas);
    this.dashboard = nextDash;
    this.ledgerData = computeLedgerDashboard(
      this.usageEvents,
      this.rangePreset,
      this.trendMetric,
      this.currency,
      this.personas
    );
    this.dataRev += 1;
    if (this.selectedDay.length > 0) {
      let matched = false;
      for (let r = 0; r < nextDash.heatmapRows.length; r++) {
        const cells = nextDash.heatmapRows[r].cells;
        for (let c = 0; c < cells.length; c++) {
          if (cells[c].day === this.selectedDay && cells[c].level >= 0) {
            this.selectedDayTip = this.formatCellTip(cells[c]);
            matched = true;
            break;
          }
        }
        if (matched) break;
      }
      if (!matched) {
        this.selectedDay = '';
        this.selectedDayTip = '';
      }
    }
  }

  private async triggerRefresh(showTimestamp: boolean): Promise<void> {
    if (this.refreshing) return;
    this.refreshing = true;
    try {
      await this.onRefresh();
      this.recomputeAll();
      if (showTimestamp) {
        this.lastRefreshedText = `已更新 ${formatLocalTime(new Date())}`;
      }
    } catch (_) {
    } finally {
      this.refreshing = false;
    }
  }

  private formatCellTip(cell: UsageHeatmapCell): string {
    if (cell.totalTokens <= 0) return `${cell.day} · 暂无使用记录`;
    return `${cell.day} · 总计 ${formatUsageCount(cell.totalTokens)}（入 ${formatUsageCount(cell.promptTokens)} / 出 ${formatUsageCount(cell.completionTokens)}）· ${cell.msgCount} 次`;
  }

  private heatmapCellBg(level: number): ResourceColor {
    if (level < 0) return Color.Transparent;
    if (level === 0) return this.isDark ? '#1F2430' : '#E9EEF5';
    if (level === 1) return this.isDark ? '#1E3A5F' : '#DBEAFE';
    if (level === 2) return this.isDark ? '#1D4ED8' : '#93C5FD';
    if (level === 3) return this.isDark ? '#2563EB' : '#3B82F6';
    return this.isDark ? '#60A5FA' : '#1D4ED8';
  }

  private deltaLabel(pct: number | undefined): string {
    if (pct === undefined) return '';
    if (pct > 0) return `+${pct}%`;
    return `${pct}%`;
  }

  private fmtMoney(displayAmt: number): string {
    const sym = this.currency === 'USD' ? '$' : '¥';
    if (displayAmt <= 0) return sym + '0.00';
    if (displayAmt < 0.01) return sym + displayAmt.toFixed(4);
    if (displayAmt < 10) return sym + displayAmt.toFixed(3);
    return sym + displayAmt.toFixed(2);
  }

  private activeRanks(): LedgerRankRow[] {
    if (this.breakdownDim === 'provider') return this.ledgerData.providerRanks;
    if (this.breakdownDim === 'purpose') return this.ledgerData.purposeRanks;
    if (this.breakdownDim === 'assistant') return this.ledgerData.assistantRanks;
    return this.ledgerData.modelRanks;
  }

  private rankColor(): ResourceColor {
    if (this.breakdownDim === 'provider') return '#6366F1';
    if (this.breakdownDim === 'purpose') return '#F59E0B';
    if (this.breakdownDim === 'assistant') return '#10B981';
    return $r('app.color.accent');
  }

  private filteredLedgerEvents(): UsageEventRow[] {
    const q = this.ledgerQuery.trim().toLowerCase();
    const list = this.ledgerData.filteredEvents;
    if (!q) return list.slice(0, 120);
    return list.filter((ev: UsageEventRow): boolean =>
      ev.modelId.toLowerCase().includes(q) ||
      ev.providerName.toLowerCase().includes(q) ||
      usagePurposeLabel(ev.purpose).toLowerCase().includes(q)
    ).slice(0, 120);
  }

  private formatEventClock(ts: number): string {
    const d = new Date(ts);
    const mo = String(d.getMonth() + 1).padStart(2, '0');
    const da = String(d.getDate()).padStart(2, '0');
    const hh = String(d.getHours()).padStart(2, '0');
    const mi = String(d.getMinutes()).padStart(2, '0');
    return `${mo}-${da} ${hh}:${mi}`;
  }

  private barValueText(pt: LedgerDailyPoint): string {
    if (this.trendMetric === 'cost') return this.fmtMoney(pt.costDisplay);
    if (this.trendMetric === 'requests') return `${pt.requests} 次`;
    if (this.trendMetric === 'cache') return formatUsageCount(pt.cachedTokens);
    return formatUsageCount(pt.totalTokens);
  }

  @Builder
  private kpiCard(title: string, mainVal: string, subVal: string, deltaText: string, positiveGood: boolean) {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        Text(title)
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
        if (deltaText.length > 0) {
          Text(deltaText)
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor(deltaText.startsWith('+') ? (positiveGood ? '#10B981' : '#EF4444') : $r('app.color.muted'))
            .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            .borderRadius(4)
            .backgroundColor($r('app.color.panel'))
        }
      }
      .width('100%')

      Text(mainVal)
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .maxLines(1)
      Text(subVal)
        .fontSize(11)
        .fontColor($r('app.color.muted'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .alignItems(HorizontalAlign.Start)
    .padding(12)
    .backgroundColor($r('app.color.surface'))
    .borderRadius(12)
    .border({ width: 1, color: $r('app.color.line') })
    .layoutWeight(1)
  }

  @Builder
  private rankRowItem(item: LedgerRankRow, barColor: ResourceColor) {
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        Text(item.label)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (item.costDisplay > 0) {
          Text(this.fmtMoney(item.costDisplay))
            .fontSize(11)
            .fontColor($r('app.color.accent'))
        }
        Text(`${formatUsageCount(item.totalTokens)} · ${item.requests} 次`)
          .fontSize(11)
          .fontColor($r('app.color.muted'))
      }
      .width('100%')

      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width('100%')
          .height(6)
          .borderRadius(3)
          .backgroundColor($r('app.color.panel'))
        Row()
          .width(`${item.ratioPct}%`)
          .height(6)
          .borderRadius(3)
          .backgroundColor(barColor)
      }
      .width('100%')
      .height(6)
    }
    .width('100%')
  }

  build() {
    Column({ space: 0 }) {
      if (!this.embeddedInNav) {
        Row({ space: 8 }) {
          Text('Token 用量与账本')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .layoutWeight(1)
          Button(this.refreshing ? '刷新中…' : '刷新')
            .type(ButtonType.Normal)
            .height(30).fontSize(12).borderRadius(8).padding({ left: 10, right: 10 })
            .fontColor($r('app.color.accent')).backgroundColor($r('app.color.tint'))
            .enabled(!this.refreshing)
            .onClick(() => { this.triggerRefresh(true).catch(() => {}); })
          Button('关闭')
            .type(ButtonType.Normal)
            .height(30).fontSize(12).borderRadius(8).padding({ left: 12, right: 12 })
            .fontColor($r('app.color.ink')).backgroundColor($r('app.color.surface'))
            .onClick(() => { this.onClose(); })
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 10 })
      }

      Scroll() {
        Column({ space: 12 }) {
          // Mode + Currency bar
          Row({ space: 8 }) {
            Row({ space: 4 }) {
              Button('统计概览')
                .type(ButtonType.Normal)
                .height(30).fontSize(12).borderRadius(8).padding({ left: 12, right: 12 })
                .fontColor(this.viewMode === 'overview' ? $r('app.color.on_accent') : $r('app.color.ink'))
                .backgroundColor(this.viewMode === 'overview' ? $r('app.color.accent') : $r('app.color.surface'))
                .onClick(() => { this.viewMode = 'overview'; })
              Button('请求账本')
                .type(ButtonType.Normal)
                .height(30).fontSize(12).borderRadius(8).padding({ left: 12, right: 12 })
                .fontColor(this.viewMode === 'ledger' ? $r('app.color.on_accent') : $r('app.color.ink'))
                .backgroundColor(this.viewMode === 'ledger' ? $r('app.color.accent') : $r('app.color.surface'))
                .onClick(() => { this.viewMode = 'ledger'; })
            }
            Blank()
            Button(this.currency === 'CNY' ? '¥ CNY' : '$ USD')
              .type(ButtonType.Normal)
              .height(30).fontSize(11).borderRadius(8).padding({ left: 10, right: 10 })
              .fontColor($r('app.color.accent'))
              .backgroundColor($r('app.color.tint'))
              .onClick(() => {
                this.currency = this.currency === 'CNY' ? 'USD' : 'CNY';
                this.onChangeCurrency(this.currency);
                this.recomputeAll();
              })
            if (this.embeddedInNav) {
              Button(this.refreshing ? '刷新中' : '刷新')
                .type(ButtonType.Normal)
                .height(30).fontSize(11).borderRadius(8).padding({ left: 10, right: 10 })
                .fontColor($r('app.color.ink')).backgroundColor($r('app.color.surface'))
                .enabled(!this.refreshing)
                .onClick(() => { this.triggerRefresh(true).catch(() => {}); })
            }
          }
          .width('100%')

          // Date range presets
          Scroll() {
            Row({ space: 6 }) {
              ForEach(RANGE_PRESET_OPTIONS, (opt: RangePresetOpt) => {
                Button(opt.label)
                  .type(ButtonType.Normal)
                  .height(28).fontSize(11).borderRadius(14).padding({ left: 12, right: 12 })
                  .fontColor(this.rangePreset === opt.id ? $r('app.color.on_accent') : $r('app.color.ink'))
                  .backgroundColor(this.rangePreset === opt.id ? $r('app.color.accent') : $r('app.color.surface'))
                  .onClick(() => {
                    this.rangePreset = opt.id;
                    this.recomputeAll();
                  })
              }, (opt: RangePresetOpt): string => opt.id)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')

          if (this.lastRefreshedText.length > 0) {
            Text(this.lastRefreshedText)
              .fontSize(11)
              .fontColor($r('app.color.muted'))
              .width('100%')
          }

          if (this.viewMode === 'overview') {
            Column({ space: 8 }) {
              Row({ space: 8 }) {
                this.kpiCard(
                  '总消耗 Token',
                  formatUsageCount(this.ledgerData.totalTokens),
                  `入 ${formatUsageCount(this.ledgerData.promptTokens)} · 出 ${formatUsageCount(this.ledgerData.completionTokens)}`,
                  this.deltaLabel(this.ledgerData.tokensDeltaPct),
                  false
                )
                this.kpiCard(
                  '预估费用与节省',
                  this.fmtMoney(this.ledgerData.totalCostDisplay),
                  this.ledgerData.totalSavedDisplay > 0 ? `缓存省 ${this.fmtMoney(this.ledgerData.totalSavedDisplay)}` : `命中率 ${this.ledgerData.cacheHitPct}%`,
                  this.deltaLabel(this.ledgerData.costDeltaPct),
                  false
                )
              }
              .width('100%')

              Row({ space: 8 }) {
                this.kpiCard(
                  '请求次数与活跃',
                  `${this.ledgerData.totalRequests}`,
                  `活跃 ${this.ledgerData.activeDays} 天`,
                  this.deltaLabel(this.ledgerData.requestsDeltaPct),
                  true
                )
                this.kpiCard(
                  '单次均值与缓存',
                  `${formatUsageCount(this.ledgerData.avgTokensPerReq)}`,
                  `命中缓存 ${formatUsageCount(this.ledgerData.cachedTokens)}`,
                  '',
                  true
                )
              }
              .width('100%')
            }
            .width('100%')

            // Daily Trend Bars
            Column({ space: 8 }) {
              Row({ space: 6 }) {
                Text('每日趋势')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.ink'))
                  .layoutWeight(1)
                ForEach(METRIC_OPTIONS, (m: MetricOpt) => {
                  Button(m.label)
                    .type(ButtonType.Normal)
                    .height(24).fontSize(10).borderRadius(6).padding({ left: 8, right: 8 })
                    .fontColor(this.trendMetric === m.id ? $r('app.color.on_accent') : $r('app.color.muted'))
                    .backgroundColor(this.trendMetric === m.id ? $r('app.color.accent') : $r('app.color.panel'))
                    .onClick(() => {
                      this.trendMetric = m.id;
                      this.recomputeAll();
                    })
                }, (m: MetricOpt): string => m.id)
              }
              .width('100%')

              ForEach(this.ledgerData.dailySeries, (bar: LedgerDailyPoint) => {
                Row({ space: 8 }) {
                  Text(bar.isToday ? '今天' : bar.shortDay)
                    .fontSize(10)
                    .width(38)
                    .fontColor(bar.isToday ? $r('app.color.accent') : $r('app.color.muted'))
                    .fontWeight(bar.isToday ? FontWeight.Medium : FontWeight.Normal)

                  Stack({ alignContent: Alignment.Start }) {
                    Row()
                      .width('100%')
                      .height(10)
                      .borderRadius(5)
                      .backgroundColor($r('app.color.panel'))

                    if (this.trendMetric === 'tokens' && (bar.promptPct + bar.compPct) > 0) {
                      Row({ space: 0 }) {
                        if (bar.promptPct > 0) {
                          Row()
                            .height('100%')
                            .layoutWeight(bar.promptPct)
                            .backgroundColor($r('app.color.accent'))
                        }
                        if (bar.compPct > 0) {
                          Row()
                            .height('100%')
                            .layoutWeight(bar.compPct)
                            .backgroundColor('#60A5FA')
                        }
                      }
                      .height('100%')
                      .width(`${bar.promptPct + bar.compPct}%`)
                      .borderRadius(5)
                      .clip(true)
                    } else if (bar.valuePct > 0) {
                      Row()
                        .height('100%')
                        .width(`${bar.valuePct}%`)
                        .borderRadius(5)
                        .backgroundColor(this.trendMetric === 'cost' ? '#F59E0B' : '#10B981')
                    }
                  }
                  .layoutWeight(1)
                  .height(10)
                  .borderRadius(5)
                  .backgroundColor($r('app.color.panel'))
                  .clip(true)

                  Text(this.barValueText(bar))
                    .fontSize(10)
                    .width(58)
                    .maxLines(1)
                    .textAlign(TextAlign.End)
                    .fontColor(bar.valuePct > 0 ? $r('app.color.ink') : $r('app.color.muted'))
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
              }, (bar: LedgerDailyPoint) => `${this.dataRev}_b_${bar.day}_${this.trendMetric}`)
            }
            .alignItems(HorizontalAlign.Start)
            .padding(12)
            .backgroundColor($r('app.color.surface'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.line') })
            .width('100%')

            // 13-week Activity Heatmap
            Column({ space: 8 }) {
              Row() {
                Text('近 13 周活跃热力图')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.ink'))
                  .layoutWeight(1)
                Row({ space: 3 }) {
                  Text('少').fontSize(10).fontColor($r('app.color.muted'))
                  ForEach(this.legendLevels, (lv: number) => {
                    Column()
                      .width(9).height(9).borderRadius(2)
                      .backgroundColor(this.heatmapCellBg(lv))
                  }, (lv: number): string => `lg_${lv}`)
                  Text('多').fontSize(10).fontColor($r('app.color.muted'))
                }
              }
              .width('100%')

              Row({ space: 4 }) {
                Column({ space: 3 }) {
                  ForEach(this.dashboard.heatmapRows, (hRow: UsageHeatmapRow) => {
                    Text(hRow.label)
                      .fontSize(9)
                      .height(12)
                      .fontColor($r('app.color.muted'))
                  }, (hRow: UsageHeatmapRow): string => `hl_${hRow.dayOfWeek}`)
                }

                Scroll() {
                  Column({ space: 3 }) {
                    ForEach(this.dashboard.heatmapRows, (hRow: UsageHeatmapRow) => {
                      Row({ space: 3 }) {
                        ForEach(hRow.cells, (cell: UsageHeatmapCell) => {
                          Column()
                            .width(12).height(12).borderRadius(3)
                            .backgroundColor(this.heatmapCellBg(cell.level))
                            .border(this.selectedDay === cell.day
                              ? { width: 1.5, color: $r('app.color.ink') }
                              : (cell.isToday ? { width: 1, color: $r('app.color.accent') } : { width: 0 }))
                            .onClick(() => {
                              if (cell.level < 0) return;
                              this.selectedDay = cell.day;
                              this.selectedDayTip = this.formatCellTip(cell);
                            })
                        }, (cell: UsageHeatmapCell): string => `${this.dataRev}_c_${cell.day}`)
                      }
                    }, (hRow: UsageHeatmapRow): string => `${this.dataRev}_hr_${hRow.dayOfWeek}`)
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
                .layoutWeight(1)
              }
              .width('100%')

              if (this.selectedDayTip.length > 0) {
                Text(this.selectedDayTip)
                  .fontSize(11)
                  .fontColor($r('app.color.accent'))
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .borderRadius(6)
                  .backgroundColor($r('app.color.tint'))
              }
            }
            .alignItems(HorizontalAlign.Start)
            .padding(12)
            .backgroundColor($r('app.color.surface'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.line') })
            .width('100%')

            // Breakdown Dimensions Card
            Column({ space: 8 }) {
              Row({ space: 6 }) {
                Text('分布排行')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.ink'))
                  .layoutWeight(1)
                ForEach(DIM_OPTIONS, (d: DimOpt) => {
                  Button(d.label)
                    .type(ButtonType.Normal)
                    .height(24).fontSize(10).borderRadius(6).padding({ left: 8, right: 8 })
                    .fontColor(this.breakdownDim === d.id ? $r('app.color.on_accent') : $r('app.color.muted'))
                    .backgroundColor(this.breakdownDim === d.id ? $r('app.color.accent') : $r('app.color.panel'))
                    .onClick(() => { this.breakdownDim = d.id; })
                }, (d: DimOpt): string => d.id)
              }
              .width('100%')

              if (this.activeRanks().length === 0) {
                Text('当前时间范围内暂无记录')
                  .fontSize(12)
                  .fontColor($r('app.color.muted'))
              } else {
                ForEach(this.activeRanks(), (row: LedgerRankRow) => {
                  this.rankRowItem(row, this.rankColor())
                }, (row: LedgerRankRow): string => `${this.dataRev}_${this.breakdownDim}_${row.key}`)
              }
            }
            .alignItems(HorizontalAlign.Start)
            .padding(12)
            .backgroundColor($r('app.color.surface'))
            .borderRadius(12)
            .border({ width: 1, color: $r('app.color.line') })
            .width('100%')
          } else {
            // Request Ledger Mode
            TextInput({ text: this.ledgerQuery, placeholder: '筛选模型、供应商或用途（如 对话 / 翻译）...' })
              .height(38)
              .fontSize(13)
              .borderRadius(10)
              .backgroundColor($r('app.color.surface'))
              .padding({ left: 12, right: 12 })
              .onChange((v: string) => { this.ledgerQuery = v; })

            if (this.filteredLedgerEvents().length === 0) {
              Text('没有符合条件的请求账本记录')
                .fontSize(13)
                .fontColor($r('app.color.muted'))
                .padding({ top: 32, bottom: 24 })
                .width('100%')
                .textAlign(TextAlign.Center)
            } else {
              ForEach(this.filteredLedgerEvents(), (ev: UsageEventRow) => {
                Column({ space: 4 }) {
                  Row({ space: 6 }) {
                    Text(usagePurposeLabel(ev.purpose))
                      .fontSize(10)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.accent'))
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(6)
                      .backgroundColor($r('app.color.tint'))
                    Text(ev.modelId || '未知模型')
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.ink'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                    if (ev.isEstimatedCost && ev.costUsd > 0) {
                      Text(formatCurrencyAmount(ev.costUsd, this.currency))
                        .fontSize(11)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.accent'))
                    }
                  }
                  .width('100%')

                  Row({ space: 8 }) {
                    Text(ev.providerName || '默认服务商')
                      .fontSize(11)
                      .fontColor($r('app.color.muted'))
                      .layoutWeight(1)
                    Text(this.formatEventClock(ev.ts))
                      .fontSize(10)
                      .fontColor($r('app.color.muted'))
                  }
                  .width('100%')

                  Text(
                    `总 ${formatUsageCount(ev.totalTokens)}（入 ${formatUsageCount(ev.promptTokens)} / 出 ${formatUsageCount(ev.completionTokens)}` +
                    (ev.cachedTokens > 0 ? ` / 缓存 ${formatUsageCount(ev.cachedTokens)}` : '') +
                    (ev.reasoningTokens > 0 ? ` / 推理 ${formatUsageCount(ev.reasoningTokens)}` : '') +
                    `）` +
                    (ev.durationMs > 0 ? ` · ${(ev.durationMs / 1000).toFixed(1)}s` : '') +
                    (ev.firstTokenMs > 0 ? ` · TTFT ${(ev.firstTokenMs / 1000).toFixed(2)}s` : '')
                  )
                    .fontSize(11)
                    .fontColor($r('app.color.muted'))
                    .width('100%')
                }
                .width('100%')
                .padding(11)
                .borderRadius(12)
                .backgroundColor($r('app.color.surface'))
                .border({ width: 1, color: $r('app.color.line') })
              }, (ev: UsageEventRow): string => `${this.dataRev}_ev_${ev.id}_${this.currency}`)
            }
          }
        }
        .width('100%')
        .padding({
          left: 16,
          right: 16,
          top: this.embeddedInNav ? (56 + this.winTopInset + 8) : 0,
          bottom: 24 + this.winBottomInset
        })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.embeddedInNav ? 0 : 16 })
    .backgroundColor(Color.Transparent)
  }
}
