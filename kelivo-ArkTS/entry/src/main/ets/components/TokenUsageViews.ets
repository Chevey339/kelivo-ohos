import { ImmersiveMaterialStyle } from '../core/ImmersiveMaterialStyle';
import { AppearanceConfig, ChatMessage, TokenUsage } from '../core/Models';
import { CostEstimate, estimateUsageCost, formatCurrencyAmount } from '../core/UsageLedger';
import { KelivoSectionHeader, KelivoSwitchRow } from './KelivoChrome';

export const ALL_TOKEN_FOOTER_ITEMS: string[] = [
  'model', 'prompt', 'completion', 'cached', 'reasoning', 'total', 'ttft', 'duration', 'speed', 'cost'
];

export function tokenFooterItemLabel(key: string): string {
  if (key === 'model') return '模型';
  if (key === 'prompt') return '输入';
  if (key === 'completion') return '输出';
  if (key === 'cached') return '缓存';
  if (key === 'reasoning') return '推理';
  if (key === 'total') return '总计';
  if (key === 'ttft') return '首字';
  if (key === 'duration') return '耗时';
  if (key === 'speed') return '速度';
  if (key === 'cost') return '费用';
  return key;
}

function compactNum(n: number): string {
  const safe = Math.max(0, Math.round(n));
  if (safe >= 1000000) return (safe / 1000000).toFixed(2) + 'M';
  if (safe >= 10000) return (safe / 1000).toFixed(1) + 'K';
  if (safe >= 1000) return (safe / 1000).toFixed(2) + 'K';
  return String(safe);
}

export interface FooterChipData {
  key: string;
  label: string;
}

interface PlacementOption {
  id: 'bottom' | 'inline' | 'hoverOnly';
  label: string;
}

const TOKEN_PLACEMENT_OPTIONS: PlacementOption[] = [
  { id: 'bottom', label: '底部常驻' },
  { id: 'inline', label: '紧跟正文' },
  { id: 'hoverOnly', label: '仅展开/悬停' }
];

function computeSpeedTokPerSec(msg: ChatMessage, usage: TokenUsage): number {
  const comp = Math.max(0, usage.completionTokens || 0);
  if (comp <= 0) return 0;
  const totalMs = Math.max(0, usage.durationMs || 0);
  const ttft = Math.max(0, msg.firstTokenMs || 0);
  const genMs = totalMs > ttft + 50 ? totalMs - ttft : totalMs;
  if (genMs <= 0) return 0;
  return comp / (genMs / 1000);
}

export function buildTokenFooterChips(
  msg: ChatMessage,
  appearance: AppearanceConfig,
  priceRate: number = 1.0
): FooterChipData[] {
  const u = msg.usage;
  if (!u) return [];
  const items = (appearance.tokenFooterItems && appearance.tokenFooterItems.length > 0)
    ? appearance.tokenFooterItems
    : ['model', 'total', 'speed'];
  const currency: 'USD' | 'CNY' = appearance.usageCurrency === 'USD' ? 'USD' : 'CNY';
  const chips: FooterChipData[] = [];
  let costCache: CostEstimate | undefined = undefined;

  for (let i = 0; i < items.length; i++) {
    const key = items[i];
    if (key === 'model') {
      if (msg.model) chips.push({ key, label: msg.model });
    } else if (key === 'prompt') {
      if (u.promptTokens > 0) chips.push({ key, label: `入 ${compactNum(u.promptTokens)}` });
    } else if (key === 'completion') {
      if (u.completionTokens > 0) chips.push({ key, label: `出 ${compactNum(u.completionTokens)}` });
    } else if (key === 'cached') {
      if (u.cachedTokens > 0) chips.push({ key, label: `缓存 ${compactNum(u.cachedTokens)}` });
    } else if (key === 'reasoning') {
      if ((u.reasoningTokens || 0) > 0) chips.push({ key, label: `推理 ${compactNum(u.reasoningTokens || 0)}` });
    } else if (key === 'total') {
      if (appearance.showTotalTokens !== false) {
        const tot = u.totalTokens > 0 ? u.totalTokens : (u.promptTokens + u.completionTokens);
        if (tot > 0) chips.push({ key, label: `${compactNum(tot)} tok` });
      }
    } else if (key === 'ttft') {
      const ttft = msg.firstTokenMs || 0;
      if (ttft > 0) chips.push({ key, label: `首字 ${(ttft / 1000).toFixed(2)}s` });
    } else if (key === 'duration') {
      if (u.durationMs > 0) chips.push({ key, label: `${(u.durationMs / 1000).toFixed(1)}s` });
    } else if (key === 'speed') {
      const tps = computeSpeedTokPerSec(msg, u);
      if (tps > 0) chips.push({ key, label: `${tps.toFixed(1)} t/s` });
    } else if (key === 'cost') {
      if (!costCache) {
        costCache = estimateUsageCost(msg.model, u, priceRate);
      }
      if (costCache.isEstimatedCost && costCache.costUsd > 0) {
        chips.push({ key, label: formatCurrencyAmount(costCache.costUsd, currency) });
      }
    }
  }
  return chips;
}

@Component
export struct MessageTokenFooterView {
  @Prop msg: ChatMessage = { id: '', role: 'assistant', text: '', model: '' };
  @Prop appearance: AppearanceConfig = {
    themeMode: 'system', paletteId: 'default', bubbleStyle: 'default', bubbleRadius: 18,
    bubbleBlur: 12, wallpaperKind: 'none', wallpaperValue: '', wallpaperOpacity: 0.16,
    fontScale: 1.0, codeFontSize: 13, language: 'zh-Hans'
  };
  @Prop priceRate: number = 1.0;
  @Prop showTokenStats: boolean = true;
  @Prop placementMode: 'bottom' | 'inline' = 'bottom';
  @Prop revealedByHover: boolean = true;
  @State private showDetailSheet: boolean = false;
  @StorageProp('immersiveLightEnabled') immersiveLightEnabled: boolean = true;
  @StorageProp('themeSurfaceHex') themeSurfaceHex: string = '#FFFFFF';

  private isVisibleForPlacement(): boolean {
    if (!this.showTokenStats || !this.msg.usage) return false;
    const configured = this.appearance.tokenFooterPlacement || 'bottom';
    if (configured === 'inline') {
      return this.placementMode === 'inline';
    }
    if (this.placementMode === 'inline') return false;
    if (configured === 'hoverOnly') {
      return this.revealedByHover || this.showDetailSheet;
    }
    return true;
  }

  private currency(): 'USD' | 'CNY' {
    return this.appearance.usageCurrency === 'USD' ? 'USD' : 'CNY';
  }

  private costInfo(): CostEstimate {
    const u: TokenUsage = this.msg.usage || {
      promptTokens: 0, completionTokens: 0, cachedTokens: 0, totalTokens: 0, durationMs: 0
    };
    return estimateUsageCost(this.msg.model, u, this.priceRate);
  }

  @Builder
  private detailMetricRow(label: string, valText: string, accent: boolean = false) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize(13)
        .fontColor($r('app.color.muted'))
        .layoutWeight(1)
      Text(valText)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(accent ? $r('app.color.accent') : $r('app.color.ink'))
    }
    .width('100%')
    .padding({ top: 6, bottom: 6 })
  }

  @Builder
  private detailSheetBuilder() {
    Column({ space: 10 }) {
      Row() {
        Column({ space: 2 }) {
          Text('Token 与耗用详情')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
          if (this.msg.model) {
            Text(this.msg.model)
              .fontSize(12)
              .fontColor($r('app.color.muted'))
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Button('关闭')
          .type(ButtonType.Normal)
          .height(30)
          .fontSize(12)
          .borderRadius(8)
          .fontColor($r('app.color.ink'))
          .backgroundColor($r('app.color.panel'))
          .onClick(() => { this.showDetailSheet = false; })
      }
      .width('100%')

      if (this.msg.usage) {
        Column({ space: 2 }) {
          if (this.msg.finishUsage && this.msg.finishUsage.promptTokens > 0) {
            this.detailMetricRow('单轮上下文窗口 (Prompt)', `${this.msg.finishUsage.promptTokens.toLocaleString()} tokens`)
          }
          this.detailMetricRow('累计输入 (Prompt)', `${this.msg.usage.promptTokens.toLocaleString()} tokens`)
          this.detailMetricRow('累计输出 (Completion)', `${this.msg.usage.completionTokens.toLocaleString()} tokens`)
          if (this.msg.usage.cachedTokens > 0) {
            this.detailMetricRow('缓存命中 (Cached Read)', `${this.msg.usage.cachedTokens.toLocaleString()} tokens`, true)
          }
          if ((this.msg.usage.cacheWriteTokens || 0) > 0) {
            this.detailMetricRow('缓存写入 (Cache Write)', `${(this.msg.usage.cacheWriteTokens || 0).toLocaleString()} tokens`)
          }
          if ((this.msg.usage.reasoningTokens || 0) > 0) {
            this.detailMetricRow('推理思考 (Reasoning)', `${(this.msg.usage.reasoningTokens || 0).toLocaleString()} tokens`)
          }
          this.detailMetricRow(
            '累计总 Token',
            `${(this.msg.usage.totalTokens || (this.msg.usage.promptTokens + this.msg.usage.completionTokens)).toLocaleString()} tokens`,
            true
          )
          if ((this.msg.requestCount || 0) > 1) {
            this.detailMetricRow('工具轮次请求数', `${this.msg.requestCount} 次`)
          }
          if ((this.msg.firstTokenMs || 0) > 0) {
            this.detailMetricRow('首字响应 (TTFT)', `${((this.msg.firstTokenMs || 0) / 1000).toFixed(2)} s`)
          }
          if (this.msg.usage.durationMs > 0) {
            this.detailMetricRow('总耗时', `${(this.msg.usage.durationMs / 1000).toFixed(2)} s`)
          }
          if (computeSpeedTokPerSec(this.msg, this.msg.usage) > 0) {
            this.detailMetricRow('生成速率', `${computeSpeedTokPerSec(this.msg, this.msg.usage).toFixed(1)} tokens/s`)
          }
          if (this.costInfo().isEstimatedCost) {
            this.detailMetricRow('预估本次费用', formatCurrencyAmount(this.costInfo().costUsd, this.currency()), true)
            if (this.costInfo().savedUsd > 0) {
              this.detailMetricRow('缓存命中节省', formatCurrencyAmount(this.costInfo().savedUsd, this.currency()), true)
            }
          }
        }
        .width('100%')
        .padding(12)
        .borderRadius(12)
        .backgroundColor($r('app.color.panel'))
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 24 })
    .backgroundColor(ImmersiveMaterialStyle.isActive(this.immersiveLightEnabled) ? Color.Transparent : $r('app.color.canvas'))
  }

  build() {
    if (this.isVisibleForPlacement() && buildTokenFooterChips(this.msg, this.appearance, this.priceRate).length > 0) {
      Row({ space: 6 }) {
        ForEach(buildTokenFooterChips(this.msg, this.appearance, this.priceRate), (chip: FooterChipData, idx: number) => {
          Text(chip.label)
            .fontSize(10)
            .fontColor(chip.key === 'cost' || chip.key === 'cached' ? $r('app.color.accent') : $r('app.color.muted'))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .backgroundColor($r('app.color.panel'))
        }, (chip: FooterChipData, idx: number): string => chip.key + '_' + idx + '_' + chip.label)
      }
      .padding({ top: 2, bottom: 2 })
      .onClick(() => {
        this.showDetailSheet = true;
      })
      .bindSheet(
        this.showDetailSheet,
        this.detailSheetBuilder(),
        ImmersiveMaterialStyle.detailSheetOptions(
          this.immersiveLightEnabled,
          this.themeSurfaceHex,
          () => { this.showDetailSheet = false; }
        )
      )
    } else if ((this.appearance.tokenFooterPlacement || 'bottom') === 'hoverOnly' && this.placementMode === 'bottom' &&
      this.showTokenStats && this.msg.usage && !this.revealedByHover) {
      Text('Token ···')
        .fontSize(10)
        .fontColor($r('app.color.muted'))
        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
        .onClick(() => {
          this.showDetailSheet = true;
        })
        .bindSheet(
          this.showDetailSheet,
          this.detailSheetBuilder(),
          ImmersiveMaterialStyle.detailSheetOptions(
            this.immersiveLightEnabled,
            this.themeSurfaceHex,
            () => { this.showDetailSheet = false; }
          )
        )
    }
  }
}

@Component
export struct TokenUsageSettingsCard {
  @Prop appearance: AppearanceConfig = {
    themeMode: 'system', paletteId: 'default', bubbleStyle: 'default', bubbleRadius: 18,
    bubbleBlur: 12, wallpaperKind: 'none', wallpaperValue: '', wallpaperOpacity: 0.16,
    fontScale: 1.0, codeFontSize: 13, language: 'zh-Hans'
  };
  onCommitAppearance: (next: AppearanceConfig) => Promise<void> = async () => {};

  private cloneWithOverrides(
    placement?: 'hoverOnly' | 'bottom' | 'inline',
    items?: string[],
    showTotal?: boolean,
    currency?: 'USD' | 'CNY'
  ): AppearanceConfig {
    return {
      themeMode: this.appearance.themeMode,
      paletteId: this.appearance.paletteId,
      customThemeJson: this.appearance.customThemeJson,
      bubbleStyle: this.appearance.bubbleStyle,
      bubbleRadius: this.appearance.bubbleRadius,
      bubbleBlur: this.appearance.bubbleBlur,
      wallpaperKind: this.appearance.wallpaperKind,
      wallpaperValue: this.appearance.wallpaperValue,
      wallpaperOpacity: this.appearance.wallpaperOpacity,
      fontScale: this.appearance.fontScale,
      codeFontSize: this.appearance.codeFontSize,
      language: this.appearance.language,
      immersiveLightEnabled: this.appearance.immersiveLightEnabled,
      pureBackground: this.appearance.pureBackground,
      fitAssistantBubble: this.appearance.fitAssistantBubble,
      splitParagraphsIntoBubbles: this.appearance.splitParagraphsIntoBubbles,
      inputBoxOpacity: this.appearance.inputBoxOpacity,
      chatItemDisplay: this.appearance.chatItemDisplay,
      collapseLongUserChars: this.appearance.collapseLongUserChars,
      enableAssistantMarkdown: this.appearance.enableAssistantMarkdown,
      enableUserMarkdown: this.appearance.enableUserMarkdown,
      enableReasoningMarkdown: this.appearance.enableReasoningMarkdown,
      enableMathLatex: this.appearance.enableMathLatex,
      autoFollowBottom: this.appearance.autoFollowBottom,
      insertSuggestionOnly: this.appearance.insertSuggestionOnly,
      enterToSend: this.appearance.enterToSend,
      chatMathFont: this.appearance.chatMathFont,
      useLegacyInlineCodeStyle: this.appearance.useLegacyInlineCodeStyle,
      useLegacyCodeBlockStyle: this.appearance.useLegacyCodeBlockStyle,
      useLegacyDetailsBlockStyle: this.appearance.useLegacyDetailsBlockStyle,
      textAttachmentLimitMiB: this.appearance.textAttachmentLimitMiB,
      desktopShowWindowPinButton: this.appearance.desktopShowWindowPinButton,
      tokenFooterPlacement: placement !== undefined ? placement : (this.appearance.tokenFooterPlacement || 'bottom'),
      tokenFooterItems: items !== undefined ? items : (this.appearance.tokenFooterItems || ['model', 'total', 'speed']).slice(),
      showTotalTokens: showTotal !== undefined ? showTotal : (this.appearance.showTotalTokens !== false),
      usageCurrency: currency !== undefined ? currency : (this.appearance.usageCurrency || 'CNY'),
      sidebarLayout: this.appearance.sidebarLayout
    };
  }

  private activeItems(): string[] {
    return (this.appearance.tokenFooterItems && this.appearance.tokenFooterItems.length > 0)
      ? this.appearance.tokenFooterItems
      : ['model', 'total', 'speed'];
  }

  private toggleItem(key: string): void {
    const cur = this.activeItems().slice();
    const idx = cur.indexOf(key);
    if (idx >= 0) {
      if (cur.length <= 1) return;
      cur.splice(idx, 1);
    } else {
      cur.push(key);
    }
    this.onCommitAppearance(this.cloneWithOverrides(undefined, cur)).catch(() => {});
  }

  private moveItem(idx: number, delta: number): void {
    const cur = this.activeItems().slice();
    const nextIdx = idx + delta;
    if (idx < 0 || idx >= cur.length || nextIdx < 0 || nextIdx >= cur.length) return;
    const tmp = cur[idx];
    cur[idx] = cur[nextIdx];
    cur[nextIdx] = tmp;
    this.onCommitAppearance(this.cloneWithOverrides(undefined, cur)).catch(() => {});
  }

  build() {
    Column({ space: 0 }) {
      KelivoSectionHeader({ titleText: 'Token 角标与费用统计', topSpacing: 12 })
      Column({ space: 10 }) {
        Column({ space: 6 }) {
          Text('角标展示位置')
            .fontSize(13)
            .fontColor($r('app.color.ink'))
            .width('100%')
          Row({ space: 6 }) {
            ForEach(TOKEN_PLACEMENT_OPTIONS, (opt: PlacementOption) => {
              Button(opt.label)
                .type(ButtonType.Normal)
                .layoutWeight(1)
                .height(30)
                .fontSize(11)
                .borderRadius(8)
                .fontColor((this.appearance.tokenFooterPlacement || 'bottom') === opt.id ? $r('app.color.on_accent') : $r('app.color.ink'))
                .backgroundColor((this.appearance.tokenFooterPlacement || 'bottom') === opt.id ? $r('app.color.accent') : $r('app.color.panel'))
                .onClick(() => {
                  this.onCommitAppearance(this.cloneWithOverrides(opt.id)).catch(() => {});
                })
            }, (opt: PlacementOption): string => opt.id)
          }
          .width('100%')
        }
        .padding({ left: 16, right: 16, top: 12 })

        Column({ space: 6 }) {
          Text('选择要显示的指标（点击开关）')
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .width('100%')
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(ALL_TOKEN_FOOTER_ITEMS, (key: string) => {
              Button(tokenFooterItemLabel(key))
                .type(ButtonType.Normal)
                .height(26)
                .fontSize(11)
                .borderRadius(8)
                .margin({ right: 6, bottom: 6 })
                .fontColor(this.activeItems().indexOf(key) >= 0 ? $r('app.color.on_accent') : $r('app.color.ink'))
                .backgroundColor(this.activeItems().indexOf(key) >= 0 ? $r('app.color.accent') : $r('app.color.panel'))
                .onClick(() => {
                  this.toggleItem(key);
                })
            }, (key: string): string => key)
          }
          .width('100%')
        }
        .padding({ left: 16, right: 16 })

        Column({ space: 4 }) {
          Text('当前顺序调整')
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .width('100%')
          ForEach(this.activeItems(), (key: string, idx: number) => {
            Row({ space: 8 }) {
              Text(`${idx + 1}. ${tokenFooterItemLabel(key)}`)
                .fontSize(12)
                .fontColor($r('app.color.ink'))
                .layoutWeight(1)
              Button('↑')
                .type(ButtonType.Normal)
                .width(26).height(24).fontSize(11).padding(0).borderRadius(6)
                .backgroundColor($r('app.color.canvas')).fontColor($r('app.color.ink'))
                .enabled(idx > 0)
                .onClick(() => { this.moveItem(idx, -1); })
              Button('↓')
                .type(ButtonType.Normal)
                .width(26).height(24).fontSize(11).padding(0).borderRadius(6)
                .backgroundColor($r('app.color.canvas')).fontColor($r('app.color.ink'))
                .enabled(idx < this.activeItems().length - 1)
                .onClick(() => { this.moveItem(idx, 1); })
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .borderRadius(8)
            .backgroundColor($r('app.color.panel'))
          }, (key: string, idx: number): string => key + '_' + idx)
        }
        .padding({ left: 16, right: 16 })

        Row({ space: 8 }) {
          Text('统计计价币种')
            .fontSize(13)
            .fontColor($r('app.color.ink'))
            .layoutWeight(1)
          Row({ space: 6 }) {
            Button('人民币 ¥')
              .type(ButtonType.Normal)
              .height(28).fontSize(11).borderRadius(8)
              .fontColor((this.appearance.usageCurrency || 'CNY') === 'CNY' ? $r('app.color.on_accent') : $r('app.color.ink'))
              .backgroundColor((this.appearance.usageCurrency || 'CNY') === 'CNY' ? $r('app.color.accent') : $r('app.color.panel'))
              .onClick(() => {
                this.onCommitAppearance(this.cloneWithOverrides(undefined, undefined, undefined, 'CNY')).catch(() => {});
              })
            Button('美元 $')
              .type(ButtonType.Normal)
              .height(28).fontSize(11).borderRadius(8)
              .fontColor(this.appearance.usageCurrency === 'USD' ? $r('app.color.on_accent') : $r('app.color.ink'))
              .backgroundColor(this.appearance.usageCurrency === 'USD' ? $r('app.color.accent') : $r('app.color.panel'))
              .onClick(() => {
                this.onCommitAppearance(this.cloneWithOverrides(undefined, undefined, undefined, 'USD')).catch(() => {});
              })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16 })

        KelivoSwitchRow({
          rowTitle: '总 Token 显示开关',
          desc: '关闭后在总览与角标中隐藏汇总 Token 数量',
          isOn: this.appearance.showTotalTokens !== false,
          showDivider: false,
          onToggle: async (v: boolean) => {
            await this.onCommitAppearance(this.cloneWithOverrides(undefined, undefined, v));
          }
        })
      }
      .width('100%')
      .borderRadius(16)
      .backgroundColor($r('app.color.surface'))
    }
    .width('100%')
  }
}
