import { pasteboard } from '@kit.BasicServicesKit';
import { completeOnce } from '../core/ChatClient';
import { ImmersiveMaterialStyle } from '../core/ImmersiveMaterialStyle';
import { selectApiKey } from '../core/KeyPool';
import { Provider, isProviderConfigured, providerEnabledModels } from '../core/Models';
import {
  AUTO_DETECT_TRANSLATION_LANGUAGE,
  BUILTIN_TRANSLATION_LANGUAGES,
  TranslationLanguageOption,
  TranslationPreferences,
  buildTranslationSystemPrompt,
  cloneTranslationLanguage,
  createCustomTranslationLanguage,
  defaultTranslationPreferences,
  normalizeTranslationPreferences,
  resolveAllManageableLanguages,
  resolveStandaloneSourceLanguage,
  resolveStandaloneTargetLanguage,
  resolveVisibleTargetLanguages
} from '../core/TranslationLanguages';

@Component
export struct TranslatePanel {
  @Prop providers: Provider[] = [];
  @Prop activeProviderId: string = '';
  @Prop defaultTranslateProviderId: string = '';
  @Prop defaultTranslateModelId: string = '';
  @Prop initialText: string = '';
  @Prop embeddedInNav: boolean = false;
  @Prop translationPrefs: TranslationPreferences = defaultTranslationPreferences();

  resolveSecret: (ref: string) => Promise<string> = async () => '';
  onSendToChat: (text: string) => void = () => {};
  onSaveTranslationPrefs: (next: TranslationPreferences) => void = () => {};
  onClose: () => void = () => {};

  @StorageProp('windowTopInsetVp') winTopInset: number = 0;
  @StorageProp('windowBottomInsetVp') winBottomInset: number = 0;
  @StorageProp('immersiveLightEnabled') immersiveLightEnabled: boolean = true;

  @State localPrefs: TranslationPreferences = defaultTranslationPreferences();
  @State selectedProviderId: string = '';
  @State selectedModel: string = '';
  @State tone: string = '自然地道';
  @State sourceText: string = '';
  @State translatedText: string = '';
  @State busy: boolean = false;
  @State errMsg: string = '';

  // Overlay pickers & custom target language manager
  @State overlaySheet: '' | 'source' | 'target' | 'manage' = '';
  @State editingCustomId: string = '';
  @State customNameInput: string = '';
  @State customFlagInput: string = '';
  @State customFormErr: string = '';

  private readonly tones: string[] = ['自然地道', '商务正式', '学术严谨', '技术文档', '口语简洁'];

  aboutToAppear(): void {
    this.sourceText = this.initialText;
    this.localPrefs = normalizeTranslationPreferences(this.translationPrefs);
    const usable = this.usableProviders();
    if (this.defaultTranslateProviderId) {
      const defProv = usable.find((item: Provider): boolean => item.id === this.defaultTranslateProviderId)
        || this.providers.find((item: Provider): boolean => item.id === this.defaultTranslateProviderId);
      if (defProv) {
        this.selectedProviderId = defProv.id;
        this.selectedModel = this.defaultTranslateModelId || this.firstModelId(defProv);
        return;
      }
    }
    if (usable.length > 0) {
      const p = usable.find((item: Provider): boolean => item.id === this.activeProviderId) ?? usable[0];
      this.selectedProviderId = p.id;
      this.selectedModel = this.firstModelId(p);
    } else if (this.providers.length > 0) {
      const p = this.providers.find((item: Provider): boolean => item.id === this.activeProviderId) ?? this.providers[0];
      this.selectedProviderId = p.id;
      this.selectedModel = this.firstModelId(p);
    }
  }

  private firstModelId(p: Provider): string {
    if (p.model.trim()) return p.model.trim();
    const specs = providerEnabledModels(p);
    return specs.length > 0 ? specs[0].id : '';
  }

  private usableProviders(): Provider[] {
    const ready = this.providers.filter((p: Provider): boolean =>
      p.enabled !== false && isProviderConfigured(p) && providerEnabledModels(p).length > 0
    );
    if (ready.length > 0) return ready;
    return this.providers.filter((p: Provider): boolean =>
      p.enabled !== false && providerEnabledModels(p).length > 0
    );
  }

  private currentProvider(): Provider | undefined {
    return this.providers.find((p: Provider): boolean => p.id === this.selectedProviderId)
      ?? this.usableProviders()[0]
      ?? this.providers[0];
  }

  private sourceOpt(): TranslationLanguageOption {
    return resolveStandaloneSourceLanguage(this.localPrefs);
  }

  private targetOpt(): TranslationLanguageOption {
    return resolveStandaloneTargetLanguage(this.localPrefs);
  }

  private visibleTargets(): TranslationLanguageOption[] {
    return resolveVisibleTargetLanguages(this.localPrefs);
  }

  private sourceChoices(): TranslationLanguageOption[] {
    return [AUTO_DETECT_TRANSLATION_LANGUAGE, ...this.visibleTargets()];
  }

  private manageableLanguages(): TranslationLanguageOption[] {
    return resolveAllManageableLanguages(this.localPrefs);
  }

  private isBuiltinVisible(id: string): boolean {
    return this.localPrefs.hiddenBuiltinIds.indexOf(id) < 0;
  }

  private commitPrefs(nextRaw: TranslationPreferences): void {
    const normalized = normalizeTranslationPreferences(nextRaw);
    this.localPrefs = normalized;
    this.onSaveTranslationPrefs(normalized);
  }

  private selectSourceLang(id: string): void {
    this.commitPrefs({
      hiddenBuiltinIds: this.localPrefs.hiddenBuiltinIds.slice(),
      customLanguages: this.localPrefs.customLanguages.map(cloneTranslationLanguage),
      sourceLangId: id,
      targetLangId: this.localPrefs.targetLangId,
      chatTargetLangId: this.localPrefs.chatTargetLangId
    });
    this.overlaySheet = '';
  }

  private selectTargetLang(id: string): void {
    this.commitPrefs({
      hiddenBuiltinIds: this.localPrefs.hiddenBuiltinIds.slice(),
      customLanguages: this.localPrefs.customLanguages.map(cloneTranslationLanguage),
      sourceLangId: this.localPrefs.sourceLangId,
      targetLangId: id,
      chatTargetLangId: id
    });
    this.overlaySheet = '';
  }

  private swapSourceAndTarget(): void {
    const src = this.sourceOpt();
    const dst = this.targetOpt();
    if (src.id === 'auto') {
      return;
    }
    this.commitPrefs({
      hiddenBuiltinIds: this.localPrefs.hiddenBuiltinIds.slice(),
      customLanguages: this.localPrefs.customLanguages.map(cloneTranslationLanguage),
      sourceLangId: dst.id,
      targetLangId: src.id,
      chatTargetLangId: src.id
    });
  }

  private toggleBuiltinVisibility(id: string): void {
    this.customFormErr = '';
    const isHidden = this.localPrefs.hiddenBuiltinIds.indexOf(id) >= 0;
    const currentlyVisibleCount = this.visibleTargets().length;
    if (!isHidden && currentlyVisibleCount <= 1) {
      this.customFormErr = '至少需要保留一种可见的目标语言';
      return;
    }
    const nextHidden = isHidden
      ? this.localPrefs.hiddenBuiltinIds.filter((item: string): boolean => item !== id)
      : [...this.localPrefs.hiddenBuiltinIds, id];
    this.commitPrefs({
      hiddenBuiltinIds: nextHidden,
      customLanguages: this.localPrefs.customLanguages.map(cloneTranslationLanguage),
      sourceLangId: this.localPrefs.sourceLangId,
      targetLangId: this.localPrefs.targetLangId,
      chatTargetLangId: this.localPrefs.chatTargetLangId
    });
  }

  private saveCustomLanguage(): void {
    this.customFormErr = '';
    try {
      const opt = createCustomTranslationLanguage(
        this.customNameInput,
        this.customFlagInput,
        this.editingCustomId || undefined
      );
      const nextCustom = this.editingCustomId
        ? this.localPrefs.customLanguages.map((item: TranslationLanguageOption): TranslationLanguageOption =>
            item.id === this.editingCustomId ? opt : cloneTranslationLanguage(item)
          )
        : [...this.localPrefs.customLanguages.map(cloneTranslationLanguage), opt];
      this.commitPrefs({
        hiddenBuiltinIds: this.localPrefs.hiddenBuiltinIds.slice(),
        customLanguages: nextCustom,
        sourceLangId: this.localPrefs.sourceLangId,
        targetLangId: this.editingCustomId ? this.localPrefs.targetLangId : opt.id,
        chatTargetLangId: this.localPrefs.chatTargetLangId
      });
      this.editingCustomId = '';
      this.customNameInput = '';
      this.customFlagInput = '';
    } catch (e) {
      this.customFormErr = (e as Error).message || '输入格式无效';
    }
  }

  private deleteCustomLanguage(id: string): void {
    this.customFormErr = '';
    if (this.visibleTargets().length <= 1) {
      this.customFormErr = '至少需要保留一种可见的目标语言';
      return;
    }
    const nextCustom = this.localPrefs.customLanguages
      .filter((item: TranslationLanguageOption): boolean => item.id !== id)
      .map(cloneTranslationLanguage);
    if (this.editingCustomId === id) {
      this.editingCustomId = '';
      this.customNameInput = '';
      this.customFlagInput = '';
    }
    this.commitPrefs({
      hiddenBuiltinIds: this.localPrefs.hiddenBuiltinIds.slice(),
      customLanguages: nextCustom,
      sourceLangId: this.localPrefs.sourceLangId,
      targetLangId: this.localPrefs.targetLangId === id ? 'zh-CN' : this.localPrefs.targetLangId,
      chatTargetLangId: this.localPrefs.chatTargetLangId === id ? 'auto' : this.localPrefs.chatTargetLangId
    });
  }

  private async runTranslate(): Promise<void> {
    const clean = this.sourceText.trim();
    if (clean.length === 0) {
      this.errMsg = '请输入要翻译的文本';
      return;
    }
    const prov = this.currentProvider();
    if (!prov) {
      this.errMsg = '请先在服务商设置中添加至少一个模型供应商';
      return;
    }
    this.busy = true;
    this.errMsg = '';
    try {
      const picked = prov.apiKeys && prov.apiKeys.length > 0
        ? selectApiKey(prov.id, prov.apiKeys, prov.keyStrategy || 'round_robin')
        : undefined;
      const ref = picked ? picked.secretRef : prov.secretRef;
      const secret = ref ? await this.resolveSecret(ref) : '';
      const proxyPwd = prov.proxy?.passwordRef ? await this.resolveSecret(prov.proxy.passwordRef) : '';
      const sys = buildTranslationSystemPrompt(this.sourceOpt(), this.targetOpt(), this.tone);
      const out = await completeOnce(
        prov,
        secret,
        sys,
        clean,
        this.selectedModel || prov.model,
        2048,
        proxyPwd
      );
      this.translatedText = out;
    } catch (e) {
      this.errMsg = `翻译失败: ${String(e)}`;
    } finally {
      this.busy = false;
    }
  }

  private async pasteInput(): Promise<void> {
    try {
      const data = await pasteboard.getSystemPasteboard().getData();
      const txt = data.getPrimaryText();
      if (txt && txt.length > 0) {
        this.sourceText = txt;
      }
    } catch (e) {
      this.errMsg = `读取剪贴板失败: ${String(e)}`;
    }
  }

  private async copyOutput(): Promise<void> {
    if (this.translatedText.length === 0) {
      return;
    }
    try {
      await pasteboard.getSystemPasteboard().setData(
        pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.translatedText)
      );
      this.errMsg = '译文已复制到剪贴板';
    } catch (e) {
      this.errMsg = `复制失败: ${String(e)}`;
    }
  }

  @Builder
  private renderLanguagePickerOverlay(isSource: boolean) {
    Column({ space: 0 }) {
      Column()
        .width('100%')
        .layoutWeight(1)
        .backgroundColor('#55000000')
        .onClick(() => { this.overlaySheet = ''; })

      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text(isSource ? '选择源语言' : '选择目标语言')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .layoutWeight(1)
          if (!isSource) {
            Button('管理语言')
              .type(ButtonType.Normal)
              .height(28)
              .fontSize(12)
              .borderRadius(8)
              .fontColor($r('app.color.accent'))
              .backgroundColor($r('app.color.tint'))
              .onClick(() => { this.overlaySheet = 'manage'; })
          }
          Button('完成')
            .type(ButtonType.Normal)
            .height(28)
            .fontSize(12)
            .borderRadius(8)
            .fontColor($r('app.color.ink'))
            .backgroundColor($r('app.color.surface'))
            .onClick(() => { this.overlaySheet = ''; })
        }
        .width('100%')

        Scroll() {
          Column({ space: 6 }) {
            ForEach(isSource ? this.sourceChoices() : this.visibleTargets(), (opt: TranslationLanguageOption) => {
              Row({ space: 10 }) {
                Text(opt.flag).fontSize(18)
                Column({ space: 1 }) {
                  Text(opt.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.ink'))
                  if (opt.promptName !== opt.name && opt.id !== 'auto') {
                    Text(opt.promptName)
                      .fontSize(11)
                      .fontColor($r('app.color.muted'))
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                if ((isSource ? this.sourceOpt().id : this.targetOpt().id) === opt.id) {
                  SymbolGlyph($r('sys.symbol.checkmark'))
                    .fontSize(16)
                    .fontColor([$r('app.color.accent')])
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .borderRadius(10)
              .backgroundColor((isSource ? this.sourceOpt().id : this.targetOpt().id) === opt.id ? $r('app.color.tint') : $r('app.color.surface'))
              .onClick(() => {
                if (isSource) {
                  this.selectSourceLang(opt.id);
                } else {
                  this.selectTargetLang(opt.id);
                }
              })
            }, (opt: TranslationLanguageOption): string => opt.id)
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 340 })
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 16 + this.winBottomInset })
      .borderRadius({ topLeft: 18, topRight: 18 })
      .backgroundColor($r('app.color.panel'))
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private renderLanguageManagerOverlay() {
    Column({ space: 0 }) {
      Column()
        .width('100%')
        .layoutWeight(1)
        .backgroundColor('#55000000')
        .onClick(() => { this.overlaySheet = ''; })

      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text('管理目标语言')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .layoutWeight(1)
          Button('关闭')
            .type(ButtonType.Normal)
            .height(28)
            .fontSize(12)
            .borderRadius(8)
            .fontColor($r('app.color.ink'))
            .backgroundColor($r('app.color.surface'))
            .onClick(() => { this.overlaySheet = ''; })
        }
        .width('100%')

        // Add or edit custom language
        Column({ space: 6 }) {
          Text(this.editingCustomId ? '编辑自定义语言' : '新增自定义语言（可选国旗 Emoji）')
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .width('100%')
          Row({ space: 6 }) {
            TextInput({ text: this.customFlagInput, placeholder: '🏳️' })
              .width(64)
              .height(36)
              .fontSize(14)
              .textAlign(TextAlign.Center)
              .borderRadius(8)
              .backgroundColor($r('app.color.surface'))
              .onChange((v: string) => { this.customFlagInput = v; })
            TextInput({ text: this.customNameInput, placeholder: '语言名称（如 粤语、文言文）' })
              .layoutWeight(1)
              .height(36)
              .fontSize(13)
              .borderRadius(8)
              .backgroundColor($r('app.color.surface'))
              .onChange((v: string) => { this.customNameInput = v; })
            Button(this.editingCustomId ? '保存' : '添加')
              .type(ButtonType.Normal)
              .height(36)
              .fontSize(12)
              .borderRadius(8)
              .fontColor($r('app.color.on_accent'))
              .backgroundColor($r('app.color.accent'))
              .onClick(() => { this.saveCustomLanguage(); })
          }
          .width('100%')

          if (this.editingCustomId) {
            Button('取消编辑')
              .type(ButtonType.Normal)
              .height(26)
              .fontSize(11)
              .borderRadius(6)
              .fontColor($r('app.color.muted'))
              .backgroundColor($r('app.color.surface'))
              .onClick(() => {
                this.editingCustomId = '';
                this.customNameInput = '';
                this.customFlagInput = '';
                this.customFormErr = '';
              })
          }

          if (this.customFormErr.length > 0) {
            Text(this.customFormErr)
              .fontSize(11)
              .fontColor('#D93838')
              .width('100%')
          }
        }
        .padding(10)
        .borderRadius(10)
        .backgroundColor($r('app.color.canvas'))
        .width('100%')

        Scroll() {
          Column({ space: 6 }) {
            ForEach(this.manageableLanguages(), (opt: TranslationLanguageOption) => {
              Row({ space: 8 }) {
                Text(opt.flag).fontSize(17)
                Column({ space: 1 }) {
                  Text(opt.name)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.ink'))
                  Text(opt.isCustom ? '自定义语言' : opt.promptName)
                    .fontSize(11)
                    .fontColor($r('app.color.muted'))
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                if (opt.isCustom) {
                  Button('编辑')
                    .type(ButtonType.Normal)
                    .height(26)
                    .fontSize(11)
                    .borderRadius(6)
                    .fontColor($r('app.color.ink'))
                    .backgroundColor($r('app.color.canvas'))
                    .onClick(() => {
                      this.editingCustomId = opt.id;
                      this.customNameInput = opt.name;
                      this.customFlagInput = opt.flag;
                      this.customFormErr = '';
                    })
                  Button('删除')
                    .type(ButtonType.Normal)
                    .height(26)
                    .fontSize(11)
                    .borderRadius(6)
                    .fontColor('#FFFFFF')
                    .backgroundColor('#D93838')
                    .onClick(() => { this.deleteCustomLanguage(opt.id); })
                } else {
                  Toggle({ type: ToggleType.Switch, isOn: this.isBuiltinVisible(opt.id) })
                    .onChange((checked: boolean) => {
                      if (checked === this.isBuiltinVisible(opt.id)) return;
                      this.toggleBuiltinVisibility(opt.id);
                    })
                    .systemMaterial(ImmersiveMaterialStyle.controlMaterial(this.immersiveLightEnabled))
                }
              }
              .width('100%')
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .borderRadius(10)
              .backgroundColor($r('app.color.surface'))
            }, (opt: TranslationLanguageOption): string => opt.id + '_' + (opt.isCustom ? 'c' : 'b'))
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 300 })
        .scrollBar(BarState.Off)

        Text(`当前已启用 ${this.visibleTargets().length}/${BUILTIN_TRANSLATION_LANGUAGES.length + this.localPrefs.customLanguages.length} 种目标语言（聊天消息翻译也会同步使用所选目标语言）`)
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 16 + this.winBottomInset })
      .borderRadius({ topLeft: 18, topRight: 18 })
      .backgroundColor($r('app.color.panel'))
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack() {
      Column({ space: 12 }) {
        if (!this.embeddedInNav) {
          Row() {
            Text('双语划词翻译')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.ink'))
            Blank()
            Button('关闭')
              .type(ButtonType.Normal)
              .height(32)
              .fontSize(12)
              .borderRadius(8)
              .fontColor($r('app.color.ink'))
              .backgroundColor($r('app.color.surface'))
              .onClick(() => this.onClose())
          }
          .width('100%')
        }

        Scroll() {
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Button(`源：${this.sourceOpt().flag} ${this.sourceOpt().name}`)
                .type(ButtonType.Normal)
                .layoutWeight(1)
                .height(36)
                .fontSize(12)
                .borderRadius(8)
                .fontColor($r('app.color.ink'))
                .backgroundColor($r('app.color.surface'))
                .onClick(() => {
                  this.overlaySheet = 'source';
                })
              Button('⇄')
                .type(ButtonType.Normal)
                .width(40)
                .height(36)
                .fontSize(14)
                .borderRadius(8)
                .fontColor($r('app.color.accent'))
                .backgroundColor($r('app.color.tint'))
                .enabled(this.sourceOpt().id !== 'auto')
                .opacity(this.sourceOpt().id === 'auto' ? 0.45 : 1.0)
                .onClick(() => {
                  this.swapSourceAndTarget();
                })
              Button(`译：${this.targetOpt().flag} ${this.targetOpt().name}`)
                .type(ButtonType.Normal)
                .layoutWeight(1)
                .height(36)
                .fontSize(12)
                .borderRadius(8)
                .fontColor($r('app.color.on_accent'))
                .backgroundColor($r('app.color.accent'))
                .onClick(() => {
                  this.overlaySheet = 'target';
                })
              Button({ type: ButtonType.Normal }) {
                SymbolGlyph($r('sys.symbol.slider_horizontal_2'))
                  .fontSize(16)
                  .fontColor([$r('app.color.ink')])
              }
              .width(36)
              .height(36)
              .borderRadius(8)
              .backgroundColor($r('app.color.surface'))
              .onClick(() => {
                this.overlaySheet = 'manage';
              })
            }
            .width('100%')

            Scroll() {
              Row({ space: 6 }) {
                ForEach(this.tones, (t: string) => {
                  Button(t)
                    .type(ButtonType.Normal)
                    .height(28)
                    .fontSize(11)
                    .borderRadius(8)
                    .fontColor(this.tone === t ? $r('app.color.on_accent') : $r('app.color.ink'))
                    .backgroundColor(this.tone === t ? $r('app.color.accent') : $r('app.color.surface'))
                    .onClick(() => {
                      this.tone = t;
                    })
                }, (t: string) => t)
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')

            if (this.usableProviders().length > 0) {
              Scroll() {
                Row({ space: 6 }) {
                  ForEach(this.usableProviders(), (p: Provider) => {
                    Button(`${p.name} (${this.firstModelId(p)})`)
                      .type(ButtonType.Normal)
                      .height(28)
                      .fontSize(11)
                      .borderRadius(8)
                      .fontColor(this.selectedProviderId === p.id ? $r('app.color.accent') : $r('app.color.muted'))
                      .backgroundColor(this.selectedProviderId === p.id ? $r('app.color.tint') : $r('app.color.surface'))
                      .onClick(() => {
                        this.selectedProviderId = p.id;
                        this.selectedModel = this.firstModelId(p);
                      })
                  }, (p: Provider) => p.id)
                }
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            }

            Column({ space: 6 }) {
              Row({ space: 6 }) {
                Text('原文')
                  .fontSize(12)
                  .fontColor($r('app.color.muted'))
                Blank()
                PasteButton({
                  icon: PasteIconStyle.LINES,
                  text: PasteDescription.PASTE,
                  buttonType: ButtonType.Capsule
                })
                  .height(26)
                  .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                    if (result === PasteButtonOnClickResult.SUCCESS) {
                      this.pasteInput().catch(() => {});
                    } else {
                      this.errMsg = '读取剪贴板失败，请长按输入框手动粘贴';
                    }
                  })
                Button('清空')
                  .type(ButtonType.Normal)
                  .height(26)
                  .fontSize(11)
                  .borderRadius(6)
                  .fontColor($r('app.color.muted'))
                  .backgroundColor($r('app.color.surface'))
                  .onClick(() => {
                    this.sourceText = '';
                    this.translatedText = '';
                  })
              }
              .width('100%')

              TextArea({ text: this.sourceText, placeholder: '输入或粘贴需要翻译的内容...' })
                .height(140)
                .borderRadius(10)
                .backgroundColor($r('app.color.surface'))
                .onChange((v: string) => {
                  this.sourceText = v;
                })
            }
            .width('100%')

            Button(this.busy ? '翻译中...' : '立即翻译')
              .type(ButtonType.Normal)
              .width('100%')
              .height(42)
              .fontSize(14)
              .borderRadius(10)
              .fontColor($r('app.color.on_accent'))
              .backgroundColor($r('app.color.accent'))
              .enabled(!this.busy)
              .onClick(async () => {
                await this.runTranslate();
              })

            if (this.errMsg.length > 0) {
              Text(this.errMsg)
                .fontSize(12)
                .fontColor($r('app.color.accent'))
            }

            if (this.translatedText.length > 0) {
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  Text('译文结果')
                    .fontSize(12)
                    .fontColor($r('app.color.muted'))
                  Blank()
                  Button('复制译文')
                    .type(ButtonType.Normal)
                    .height(26)
                    .fontSize(11)
                    .borderRadius(6)
                    .fontColor($r('app.color.accent'))
                    .backgroundColor($r('app.color.tint'))
                    .onClick(async () => {
                      await this.copyOutput();
                    })
                  Button('填入对话')
                    .type(ButtonType.Normal)
                    .height(26)
                    .fontSize(11)
                    .borderRadius(6)
                    .fontColor($r('app.color.ink'))
                    .backgroundColor($r('app.color.canvas'))
                    .onClick(() => {
                      this.onSendToChat(this.translatedText);
                      this.onClose();
                    })
                }
                .width('100%')

                Text(this.translatedText)
                  .fontSize(14)
                  .fontColor($r('app.color.ink'))
                  .copyOption(CopyOptions.LocalDevice)
                  .width('100%')
              }
              .padding(12)
              .backgroundColor($r('app.color.surface'))
              .borderRadius(10)
              .width('100%')
            }
          }
          .width('100%')
          .padding({ top: this.embeddedInNav ? (56 + this.winTopInset + 8) : 0, bottom: 48 })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.Top)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16, top: this.embeddedInNav ? 0 : 16, bottom: 0 })
      .backgroundColor(Color.Transparent)

      if (this.overlaySheet === 'source') {
        this.renderLanguagePickerOverlay(true)
      } else if (this.overlaySheet === 'target') {
        this.renderLanguagePickerOverlay(false)
      } else if (this.overlaySheet === 'manage') {
        this.renderLanguageManagerOverlay()
      }
    }
    .width('100%')
    .height('100%')
  }
}
