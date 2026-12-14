import { common } from '@kit.AbilityKit';
import {
  ModelDefaults,
  ModelSpec,
  Provider,
  isProviderConfigured,
  providerEnabledModels,
  resolveEffectiveApiKey
} from '../core/Models';
import {
  MediaAspectRatioOption,
  MediaBatchRecord,
  MediaGenerationParams,
  MediaMode,
  MediaOutputItem,
  MediaReferenceImage,
  MediaTopic,
  aspectRatioOptionsForMode,
  aspectRatioToPixelSize,
  defaultMediaParams,
  defaultMediaTopics,
  detectMediaAdapterFamily,
  isModelImageCapable,
  isModelVideoCapable,
  mediaAdapterLabel,
  normalizeMediaTopicTitle
} from '../core/MediaCreationModels';
import { enhanceMediaPrompt, executeMediaGeneration } from '../core/MediaAdapters';
import { pickPhotoAttachments } from '../core/AttachmentStore';
import { selectApiKey } from '../core/KeyPool';
import { newId, readKey } from '../core/Storage';
import { ImmersiveMaterialStyle } from '../core/ImmersiveMaterialStyle';
import { KelivoPageHeader } from './KelivoChrome';

interface MediaModelChoice {
  key: string;
  provider: Provider;
  modelId: string;
  capable: boolean;
  label: string;
}

@Component
struct MediaVideoCard {
  @Prop filePath: string = '';
  @Prop remoteUrl: string = '';
  private controller: VideoController = new VideoController();

  build() {
    Column({ space: 6 }) {
      Video({
        src: this.filePath ? 'file://' + this.filePath : this.remoteUrl,
        controller: this.controller
      })
        .controls(true)
        .autoPlay(false)
        .objectFit(ImageFit.Contain)
        .width('100%')
        .height(210)
        .borderRadius(12)
        .backgroundColor('#000000')
    }
    .width('100%')
  }
}

@Component
export struct MediaCreationPanel {
  @Prop providers: Provider[] = [];
  @Prop modelDefaults: ModelDefaults = {
    chatProviderId: '',
    chatModelId: '',
    perChatModel: false,
    titleProviderId: '',
    titleModelId: '',
    summaryProviderId: '',
    summaryModelId: '',
    suggestionsProviderId: '',
    suggestionsModelId: '',
    compressProviderId: '',
    compressModelId: '',
    translateProviderId: '',
    translateModelId: '',
    ocrProviderId: '',
    ocrModelId: '',
    memoryProviderId: '',
    memoryModelId: ''
  };
  @Prop topics: MediaTopic[] = [];
  @Prop batches: MediaBatchRecord[] = [];
  @Prop filesDir: string = '';
  @Prop immersiveLightEnabled: boolean = true;
  @Prop embeddedInNav: boolean = false;

  onSaveTopics: (topics: MediaTopic[]) => void = () => {};
  onSaveBatch: (batch: MediaBatchRecord) => void = () => {};
  onDeleteBatch: (id: string) => void = () => {};
  onDeleteTopic: (topicId: string) => void = () => {};
  onOpenImage: (src: string, title: string) => void = () => {};
  onToast: (msg: string) => void = () => {};
  onClose: () => void = () => {};

  @StorageProp('windowTopInsetVp') winTopInset: number = 0;

  @State mode: MediaMode = 'image';
  @State activeTopicId: string = '';
  @State selectedProviderId: string = '';
  @State selectedModelId: string = '';
  @State promptText: string = '';
  @State negativePrompt: string = '';
  @State selectedRatio: string = '1:1';
  @State imageCount: number = 1;
  @State durationSeconds: number = 5;
  @State resolution: string = '720p';
  @State imageQuality: string = 'standard';
  @State refImage?: MediaReferenceImage = undefined;
  @State endFrameImage?: MediaReferenceImage = undefined;
  @State generating: boolean = false;
  @State enhancing: boolean = false;
  @State cancelRequested: boolean = false;
  @State progressText: string = '';

  aboutToAppear(): void {
    this.ensureTopicAndModel();
  }

  private effectiveTopics(): MediaTopic[] {
    const src = this.topics.length > 0 ? this.topics : defaultMediaTopics();
    const filtered = src.filter((t: MediaTopic): boolean => t.mode === this.mode);
    return filtered.length > 0 ? filtered : src;
  }

  private ensureTopicAndModel(): void {
    const list = this.effectiveTopics();
    if (!this.activeTopicId || !list.some((t: MediaTopic): boolean => t.id === this.activeTopicId)) {
      this.activeTopicId = list[0]?.id || '';
    }
    const choices = this.modelChoices();
    if (choices.length === 0) return;
    const stillValid = choices.some((c: MediaModelChoice): boolean =>
      c.provider.id === this.selectedProviderId && c.modelId === this.selectedModelId
    );
    if (!stillValid) {
      const defProvId = this.mode === 'video' ? this.modelDefaults.videoProviderId : this.modelDefaults.imageProviderId;
      const defModelId = this.mode === 'video' ? this.modelDefaults.videoModelId : this.modelDefaults.imageModelId;
      const defMatch = choices.find((c: MediaModelChoice): boolean =>
        c.provider.id === defProvId && c.modelId === defModelId
      );
      const capMatch = choices.find((c: MediaModelChoice): boolean => c.capable);
      const picked = defMatch || capMatch || choices[0];
      this.selectedProviderId = picked.provider.id;
      this.selectedModelId = picked.modelId;
    }
  }

  private switchMode(nextMode: MediaMode): void {
    if (this.mode === nextMode || this.generating) return;
    this.mode = nextMode;
    this.selectedRatio = nextMode === 'video' ? '16:9' : '1:1';
    this.resolution = nextMode === 'video' ? '720p' : 'standard';
    this.refImage = undefined;
    this.endFrameImage = undefined;
    this.selectedProviderId = '';
    this.selectedModelId = '';
    this.ensureTopicAndModel();
  }

  private modelChoices(): MediaModelChoice[] {
    const enabled = this.providers.filter((p: Provider): boolean =>
      p.enabled !== false && providerEnabledModels(p).length > 0
    );
    const configured = enabled.filter((p: Provider): boolean => isProviderConfigured(p));
    const source = configured.length > 0 ? configured : enabled;
    const capableList: MediaModelChoice[] = [];
    const fallbackList: MediaModelChoice[] = [];
    for (let i = 0; i < source.length; i++) {
      const p = source[i];
      const specs: ModelSpec[] = providerEnabledModels(p);
      for (let j = 0; j < specs.length; j++) {
        const sp = specs[j];
        const capable = this.mode === 'video' ? isModelVideoCapable(sp) : isModelImageCapable(sp);
        const item: MediaModelChoice = {
          key: `${p.id}::${sp.id}`,
          provider: p,
          modelId: sp.id,
          capable,
          label: `${sp.displayName || sp.id} (${p.name})`
        };
        if (capable) {
          capableList.push(item);
        } else {
          fallbackList.push(item);
        }
      }
    }
    return capableList.length > 0 ? [...capableList, ...fallbackList] : fallbackList;
  }

  private selectedChoice(): MediaModelChoice | undefined {
    const choices = this.modelChoices();
    return choices.find((c: MediaModelChoice): boolean =>
      c.provider.id === this.selectedProviderId && c.modelId === this.selectedModelId
    ) || choices[0];
  }

  private modelSelectOptions(): SelectOption[] {
    return this.modelChoices().map((c: MediaModelChoice): SelectOption => {
      return { value: (c.capable ? '★ ' : '') + c.label };
    });
  }

  private selectedAdapterBadge(): string {
    const ch = this.selectedChoice();
    if (!ch) return '未选择模型';
    return mediaAdapterLabel(detectMediaAdapterFamily(ch.provider, ch.modelId, this.mode));
  }

  private visibleBatches(): MediaBatchRecord[] {
    const tid = this.activeTopicId;
    return this.batches
      .filter((b: MediaBatchRecord): boolean => b.mode === this.mode && (!tid || b.topicId === tid))
      .sort((a: MediaBatchRecord, b: MediaBatchRecord): number => b.createdAt - a.createdAt);
  }

  private hostContext(): common.UIAbilityContext | undefined {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private createTopic(): void {
    const baseList = this.topics.length > 0 ? this.topics.slice() : defaultMediaTopics();
    const count = baseList.filter((t: MediaTopic): boolean => t.mode === this.mode).length + 1;
    const topic: MediaTopic = {
      id: newId(),
      title: (this.mode === 'video' ? '视频主题 ' : '画廊主题 ') + count,
      mode: this.mode,
      createdAt: Date.now(),
      updatedAt: Date.now()
    };
    const next = [topic, ...baseList];
    this.activeTopicId = topic.id;
    this.onSaveTopics(next);
  }

  private removeCurrentTopic(): void {
    const visible = this.effectiveTopics();
    if (visible.length <= 1) {
      this.onToast('至少保留一个创作主题');
      return;
    }
    const targetId = this.activeTopicId;
    const baseList = this.topics.length > 0 ? this.topics : defaultMediaTopics();
    const next = baseList.filter((t: MediaTopic): boolean => t.id !== targetId);
    this.onDeleteTopic(targetId);
    this.onSaveTopics(next);
    const remaining = next.filter((t: MediaTopic): boolean => t.mode === this.mode);
    this.activeTopicId = (remaining[0] || next[0])?.id || '';
  }

  private async pickReference(isEndFrame: boolean): Promise<void> {
    const ctx = this.hostContext();
    if (!ctx) return;
    try {
      const imgs = await pickPhotoAttachments(ctx, 88);
      if (!imgs || imgs.length === 0) return;
      const first = imgs[0];
      const ref: MediaReferenceImage = {
        name: first.name || 'ref.png',
        mime: first.mime || 'image/png',
        filePath: first.filePath,
        dataBase64: first.data
      };
      if (isEndFrame) {
        this.endFrameImage = ref;
      } else {
        this.refImage = ref;
      }
    } catch (e) {
      this.onToast('读取参考图失败：' + ((e as Error).message || String(e)));
    }
  }

  private async resolveAuth(provider: Provider): Promise<string[]> {
    let secretRef = provider.secretRef || '';
    if (provider.apiKeys && provider.apiKeys.length > 0) {
      const picked = selectApiKey(provider.id, provider.apiKeys, provider.keyStrategy || 'round_robin');
      if (picked && picked.secretRef) {
        secretRef = picked.secretRef;
      }
    }
    const rawKey = secretRef ? await readKey(secretRef) : '';
    const apiKey = resolveEffectiveApiKey(provider, rawKey);
    const proxyPass = provider.proxy?.passwordRef ? await readKey(provider.proxy.passwordRef) : '';
    return [apiKey, proxyPass];
  }

  private resolveEnhanceTarget(): MediaModelChoice | undefined {
    const defProvId = this.modelDefaults.promptEnhanceProviderId || this.modelDefaults.chatProviderId;
    const defModelId = this.modelDefaults.promptEnhanceModelId || this.modelDefaults.chatModelId;
    if (defProvId && defModelId) {
      const prov = this.providers.find((p: Provider): boolean =>
        p.id === defProvId && p.enabled !== false && isProviderConfigured(p)
      );
      if (prov) {
        return { provider: prov, modelId: defModelId, key: '', capable: true, label: defModelId };
      }
    }
    const chatProv = this.providers.find((p: Provider): boolean => p.enabled !== false && isProviderConfigured(p));
    if (!chatProv) return undefined;
    return { provider: chatProv, modelId: chatProv.model, key: '', capable: true, label: chatProv.model };
  }

  private async handleEnhancePrompt(): Promise<void> {
    if (!this.promptText.trim() || this.enhancing || this.generating) return;
    const target = this.resolveEnhanceTarget();
    if (!target || !target.modelId) {
      this.onToast('请先配置可用文本模型用于润色提示词');
      return;
    }
    this.enhancing = true;
    try {
      const auth = await this.resolveAuth(target.provider);
      const improved = await enhanceMediaPrompt(
        target.provider, auth[0], target.modelId, this.promptText, this.mode, auth[1]
      );
      if (improved.trim()) {
        this.promptText = improved.trim();
        this.onToast('提示词已润色');
      }
    } catch (e) {
      this.onToast('润色失败：' + ((e as Error).message || String(e)));
    } finally {
      this.enhancing = false;
    }
  }

  private buildCurrentParams(): MediaGenerationParams {
    const params = defaultMediaParams(this.mode);
    const px = aspectRatioToPixelSize(this.selectedRatio, this.mode, this.resolution);
    params.aspectRatio = this.selectedRatio;
    params.width = px.width;
    params.height = px.height;
    params.imageCount = this.imageCount;
    params.durationSeconds = this.durationSeconds;
    params.resolution = this.resolution;
    params.quality = this.imageQuality;
    params.negativePrompt = this.negativePrompt.trim();
    return params;
  }

  private maybeUpdateTopicTitle(prompt: string): void {
    const base = this.topics.length > 0 ? this.topics.slice() : defaultMediaTopics();
    const idx = base.findIndex((t: MediaTopic): boolean => t.id === this.activeTopicId);
    if (idx < 0) return;
    const cur = base[idx];
    if (cur.title.startsWith('画廊主题') || cur.title.startsWith('视频主题') || cur.title.startsWith('灵感') || cur.title.startsWith('动态')) {
      base[idx] = {
        id: cur.id,
        title: normalizeMediaTopicTitle(prompt, cur.title),
        mode: cur.mode,
        createdAt: cur.createdAt,
        updatedAt: Date.now()
      };
      this.onSaveTopics(base);
    }
  }

  private async startGeneration(overridePrompt?: string): Promise<void> {
    const prompt = (overridePrompt !== undefined ? overridePrompt : this.promptText).trim();
    if (!prompt) {
      this.onToast('请输入创作提示词');
      return;
    }
    const choice = this.selectedChoice();
    if (!choice) {
      this.onToast('请先在设置中配置并启用生图或视频模型');
      return;
    }
    this.ensureTopicAndModel();
    const startedAt = Date.now();
    const batchId = newId();
    const params = this.buildCurrentParams();
    const initialBatch: MediaBatchRecord = {
      id: batchId,
      topicId: this.activeTopicId || 'media-topic-image-default',
      mode: this.mode,
      providerId: choice.provider.id,
      providerName: choice.provider.name,
      modelId: choice.modelId,
      prompt,
      params,
      status: 'running',
      outputs: [],
      createdAt: startedAt,
      updatedAt: startedAt
    };
    this.generating = true;
    this.cancelRequested = false;
    this.progressText = '准备请求…';
    this.onSaveBatch(initialBatch);
    this.maybeUpdateTopicTitle(prompt);

    try {
      const auth = await this.resolveAuth(choice.provider);
      const res = await executeMediaGeneration({
        provider: choice.provider,
        apiKey: auth[0],
        proxyPassword: auth[1],
        modelId: choice.modelId,
        mode: this.mode,
        prompt,
        params,
        filesDir: this.filesDir,
        referenceImage: this.refImage,
        endFrameImage: this.mode === 'video' ? this.endFrameImage : undefined,
        isCancelled: (): boolean => this.cancelRequested,
        onProgress: (msg: string, taskId?: string) => {
          this.progressText = msg;
          if (taskId) {
            initialBatch.remoteTaskId = taskId;
            initialBatch.updatedAt = Date.now();
            this.onSaveBatch(initialBatch);
          }
        }
      });
      const finished: MediaBatchRecord = {
        id: batchId,
        topicId: initialBatch.topicId,
        mode: initialBatch.mode,
        providerId: initialBatch.providerId,
        providerName: initialBatch.providerName,
        modelId: initialBatch.modelId,
        prompt: initialBatch.prompt,
        params: initialBatch.params,
        status: 'succeeded',
        outputs: res.outputs,
        remoteTaskId: res.remoteTaskId,
        createdAt: startedAt,
        updatedAt: Date.now(),
        durationMs: Math.max(1, Date.now() - startedAt)
      };
      this.onSaveBatch(finished);
      this.progressText = '';
    } catch (e) {
      const errMsg = (e as Error).message || String(e);
      const failed: MediaBatchRecord = {
        id: batchId,
        topicId: initialBatch.topicId,
        mode: initialBatch.mode,
        providerId: initialBatch.providerId,
        providerName: initialBatch.providerName,
        modelId: initialBatch.modelId,
        prompt: initialBatch.prompt,
        params: initialBatch.params,
        status: 'failed',
        error: errMsg,
        outputs: [],
        remoteTaskId: initialBatch.remoteTaskId,
        createdAt: startedAt,
        updatedAt: Date.now(),
        durationMs: Math.max(1, Date.now() - startedAt)
      };
      this.onSaveBatch(failed);
      this.progressText = '';
      this.onToast(errMsg);
    } finally {
      this.generating = false;
      this.cancelRequested = false;
    }
  }

  private reuseBatchParams(batch: MediaBatchRecord): void {
    this.promptText = batch.prompt;
    this.negativePrompt = batch.params.negativePrompt || '';
    this.selectedRatio = batch.params.aspectRatio || (batch.mode === 'video' ? '16:9' : '1:1');
    this.imageCount = batch.params.imageCount || 1;
    this.durationSeconds = batch.params.durationSeconds || 5;
    this.resolution = batch.params.resolution || '720p';
    this.selectedProviderId = batch.providerId;
    this.selectedModelId = batch.modelId;
  }

  build() {
    Column() {
      if (!this.embeddedInNav) {
        KelivoPageHeader({
          titleText: 'AI 创作',
          onBack: () => { this.onClose(); }
        })
      }

      Scroll() {
        Column({ space: 14 }) {
          Row({ space: 8 }) {
            Button('图像创作')
              .layoutWeight(1)
              .height(38)
              .fontSize(13)
              .fontWeight(this.mode === 'image' ? FontWeight.Bold : FontWeight.Normal)
              .backgroundColor(this.mode === 'image' ? $r('app.color.accent') : $r('app.color.panel'))
              .fontColor(this.mode === 'image' ? $r('app.color.on_accent') : $r('app.color.ink'))
              .onClick(() => this.switchMode('image'))
            Button('视频创作')
              .layoutWeight(1)
              .height(38)
              .fontSize(13)
              .fontWeight(this.mode === 'video' ? FontWeight.Bold : FontWeight.Normal)
              .backgroundColor(this.mode === 'video' ? $r('app.color.accent') : $r('app.color.panel'))
              .fontColor(this.mode === 'video' ? $r('app.color.on_accent') : $r('app.color.ink'))
              .onClick(() => this.switchMode('video'))
          }.width('100%')

          Row({ space: 8 }) {
            Scroll() {
              Row({ space: 6 }) {
                ForEach(this.effectiveTopics(), (t: MediaTopic) => {
                  Button(t.title)
                    .height(30)
                    .fontSize(12)
                    .backgroundColor(this.activeTopicId === t.id ? $r('app.color.tint') : $r('app.color.surface'))
                    .fontColor(this.activeTopicId === t.id ? $r('app.color.accent') : $r('app.color.ink'))
                    .onClick(() => { this.activeTopicId = t.id; })
                }, (t: MediaTopic) => t.id + '-' + t.title + '-' + (this.activeTopicId === t.id))
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .layoutWeight(1)

            Button('+ 主题')
              .height(30)
              .fontSize(11)
              .backgroundColor($r('app.color.panel'))
              .fontColor($r('app.color.ink'))
              .onClick(() => this.createTopic())
            if (this.effectiveTopics().length > 1) {
              Button('删除')
                .height(30)
                .fontSize(11)
                .backgroundColor(Color.Transparent)
                .fontColor($r('app.color.warning'))
                .onClick(() => this.removeCurrentTopic())
            }
          }.width('100%')

          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Text('模型')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.muted'))
              Text(this.selectedAdapterBadge())
                .fontSize(11)
                .fontColor($r('app.color.accent'))
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .borderRadius(999)
                .backgroundColor($r('app.color.tint'))
              Blank()
            }.width('100%')

            if (this.modelChoices().length > 0) {
              Select(this.modelSelectOptions())
                .value(this.selectedChoice()?.label || '选择模型')
                .width('100%')
                .onSelect((idx: number) => {
                  const picked = this.modelChoices()[idx];
                  if (picked) {
                    this.selectedProviderId = picked.provider.id;
                    this.selectedModelId = picked.modelId;
                  }
                })
                .menuSystemMaterial(ImmersiveMaterialStyle.selectMenuMaterial(this.immersiveLightEnabled))
                .systemMaterial(ImmersiveMaterialStyle.controlMaterial(this.immersiveLightEnabled))
            } else {
              Text('未检测到可用模型，请先前往“供应商设置”配置服务商与模型。')
                .fontSize(12)
                .fontColor($r('app.color.warning'))
            }

            Text('画幅比例').fontSize(12).fontColor($r('app.color.muted'))
            Scroll() {
              Row({ space: 6 }) {
                ForEach(aspectRatioOptionsForMode(this.mode), (opt: MediaAspectRatioOption) => {
                  Button(opt.label)
                    .height(28)
                    .fontSize(11)
                    .backgroundColor(this.selectedRatio === opt.ratio ? $r('app.color.tint') : $r('app.color.panel'))
                    .fontColor(this.selectedRatio === opt.ratio ? $r('app.color.accent') : $r('app.color.ink'))
                    .onClick(() => { this.selectedRatio = opt.ratio; })
                }, (opt: MediaAspectRatioOption) => this.mode + '-' + opt.id + '-' + (this.selectedRatio === opt.ratio))
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')

            if (this.mode === 'image') {
              Row({ space: 8 }) {
                Text('生成数量').fontSize(12).fontColor($r('app.color.muted'))
                ForEach([1, 2, 4], (cnt: number) => {
                  Button(cnt + ' 张')
                    .height(28)
                    .fontSize(11)
                    .backgroundColor(this.imageCount === cnt ? $r('app.color.tint') : $r('app.color.panel'))
                    .fontColor(this.imageCount === cnt ? $r('app.color.accent') : $r('app.color.ink'))
                    .onClick(() => { this.imageCount = cnt; })
                }, (cnt: number) => 'cnt-' + cnt + '-' + (this.imageCount === cnt))
              }.width('100%')
            } else {
              Row({ space: 8 }) {
                Text('时长').fontSize(12).fontColor($r('app.color.muted'))
                ForEach([4, 5, 8, 10], (sec: number) => {
                  Button(sec + 's')
                    .height(28)
                    .fontSize(11)
                    .backgroundColor(this.durationSeconds === sec ? $r('app.color.tint') : $r('app.color.panel'))
                    .fontColor(this.durationSeconds === sec ? $r('app.color.accent') : $r('app.color.ink'))
                    .onClick(() => { this.durationSeconds = sec; })
                }, (sec: number) => 'sec-' + sec + '-' + (this.durationSeconds === sec))
                Blank()
                ForEach(['480p', '720p', '1080p'], (resLabel: string) => {
                  Button(resLabel)
                    .height(28)
                    .fontSize(11)
                    .backgroundColor(this.resolution === resLabel ? $r('app.color.tint') : $r('app.color.panel'))
                    .fontColor(this.resolution === resLabel ? $r('app.color.accent') : $r('app.color.ink'))
                    .onClick(() => { this.resolution = resLabel; })
                }, (resLabel: string) => 'res-' + resLabel + '-' + (this.resolution === resLabel))
              }.width('100%')
            }

            Row({ space: 8 }) {
              Button(this.refImage ? '已选参考图（点击移除）' : '+ 添加参考图')
                .height(30)
                .fontSize(11)
                .backgroundColor(this.refImage ? $r('app.color.tint') : $r('app.color.panel'))
                .fontColor(this.refImage ? $r('app.color.accent') : $r('app.color.ink'))
                .onClick(() => {
                  if (this.refImage) {
                    this.refImage = undefined;
                  } else {
                    this.pickReference(false);
                  }
                })
              if (this.mode === 'video') {
                Button(this.endFrameImage ? '已选尾帧（点击移除）' : '+ 添加尾帧')
                  .height(30)
                  .fontSize(11)
                  .backgroundColor(this.endFrameImage ? $r('app.color.tint') : $r('app.color.panel'))
                  .fontColor(this.endFrameImage ? $r('app.color.accent') : $r('app.color.ink'))
                  .onClick(() => {
                    if (this.endFrameImage) {
                      this.endFrameImage = undefined;
                    } else {
                      this.pickReference(true);
                    }
                  })
              }
            }.width('100%')

            TextArea({
              text: this.promptText,
              placeholder: this.mode === 'video'
                ? '描述画面动作、运镜与光影氛围，例如：清晨雾气弥漫的竹林，微风拂过竹叶，电影级柔光推进镜头…'
                : '描述你想创作的画面主体、构图、色彩与风格…'
            })
              .height(92)
              .onChange((v: string) => { this.promptText = v; })

            TextInput({
              text: this.negativePrompt,
              placeholder: '反向提示词（可选，如：模糊、水印、畸形手指）'
            })
              .height(38)
              .fontSize(12)
              .onChange((v: string) => { this.negativePrompt = v; })

            Row({ space: 8 }) {
              Button(this.enhancing ? '润色中…' : '润色提示词')
                .height(38)
                .fontSize(12)
                .backgroundColor($r('app.color.panel'))
                .fontColor($r('app.color.ink'))
                .enabled(!this.enhancing && !this.generating && this.promptText.trim().length > 0)
                .onClick(() => { this.handleEnhancePrompt(); })

              if (this.generating) {
                Button('停止任务')
                  .layoutWeight(1)
                  .height(38)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .backgroundColor($r('app.color.warning'))
                  .fontColor('#FFFFFF')
                  .onClick(() => { this.cancelRequested = true; })
              } else {
                Button(this.mode === 'video' ? '开始生成视频' : '开始生成图像')
                  .layoutWeight(1)
                  .height(38)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .backgroundColor($r('app.color.accent'))
                  .fontColor($r('app.color.on_accent'))
                  .onClick(() => { this.startGeneration(); })
              }
            }.width('100%')

            if (this.progressText) {
              Row({ space: 8 }) {
                LoadingProgress().width(16).height(16)
                Text(this.progressText).fontSize(12).fontColor($r('app.color.accent'))
              }.width('100%')
            }
          }
          .width('100%')
          .padding(14)
          .borderRadius(16)
          .backgroundColor($r('app.color.surface'))
          .alignItems(HorizontalAlign.Start)

          if (this.visibleBatches().length === 0) {
            Column({ space: 6 }) {
              Text(this.mode === 'video' ? '暂无视频创作记录' : '暂无图像创作记录')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.ink'))
              Text('输入提示词并点击“开始生成”，成果将自动保存到当前创作主题。')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(20)
            .borderRadius(16)
            .backgroundColor($r('app.color.surface'))
          } else {
            ForEach(this.visibleBatches(), (batch: MediaBatchRecord) => {
              Column({ space: 10 }) {
                Row({ space: 8 }) {
                  Text(batch.status === 'running' ? '生成中' : (batch.status === 'failed' ? '失败' : '已完成'))
                    .fontSize(11)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(batch.status === 'failed' ? $r('app.color.warning') : $r('app.color.accent'))
                    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                    .borderRadius(999)
                    .backgroundColor($r('app.color.tint'))
                  Text(batch.modelId + ' · ' + batch.providerName)
                    .fontSize(11)
                    .fontColor($r('app.color.muted'))
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (batch.durationMs) {
                    Text((batch.durationMs / 1000).toFixed(1) + 's')
                      .fontSize(11)
                      .fontColor($r('app.color.muted'))
                  }
                }.width('100%')

                Text(batch.prompt)
                  .fontSize(13)
                  .fontColor($r('app.color.ink'))
                  .lineHeight(19)
                  .copyOption(CopyOptions.LocalDevice)

                if (batch.status === 'failed' && batch.error) {
                  Text(batch.error)
                    .fontSize(12)
                    .fontColor($r('app.color.warning'))
                }

                if (batch.outputs.length > 0) {
                  ForEach(batch.outputs, (item: MediaOutputItem) => {
                    if (item.kind === 'video') {
                      MediaVideoCard({
                        filePath: item.filePath || '',
                        remoteUrl: item.remoteUrl || ''
                      })
                    } else {
                      Image(item.filePath ? 'file://' + item.filePath : (item.remoteUrl || ''))
                        .width('100%')
                        .constraintSize({ maxHeight: 340 })
                        .objectFit(ImageFit.Cover)
                        .autoResize(true)
                        .borderRadius(12)
                        .onClick(() => {
                          const src = item.filePath ? 'file://' + item.filePath : (item.remoteUrl || '');
                          if (src) {
                            this.onOpenImage(src, batch.prompt || '生成图像');
                          }
                        })
                    }
                  }, (item: MediaOutputItem) => item.id + '-' + (item.filePath || ''))
                }

                Row({ space: 8 }) {
                  Button('复用参数')
                    .height(28)
                    .fontSize(11)
                    .backgroundColor($r('app.color.panel'))
                    .fontColor($r('app.color.ink'))
                    .onClick(() => this.reuseBatchParams(batch))
                  Button('重试')
                    .height(28)
                    .fontSize(11)
                    .backgroundColor($r('app.color.tint'))
                    .fontColor($r('app.color.accent'))
                    .enabled(!this.generating)
                    .onClick(() => {
                      this.reuseBatchParams(batch);
                      this.startGeneration(batch.prompt);
                    })
                  Blank()
                  Button('删除')
                    .height(28)
                    .fontSize(11)
                    .backgroundColor(Color.Transparent)
                    .fontColor($r('app.color.warning'))
                    .onClick(() => this.onDeleteBatch(batch.id))
                }.width('100%')
              }
              .width('100%')
              .padding(14)
              .borderRadius(16)
              .backgroundColor($r('app.color.surface'))
              .alignItems(HorizontalAlign.Start)
            }, (batch: MediaBatchRecord) => batch.id + '-' + batch.status + '-' + batch.updatedAt + '-' + batch.outputs.length)
          }
        }
        .padding({ left: 16, right: 16, top: this.embeddedInNav ? (56 + this.winTopInset + 4) : 16, bottom: 48 })
        .width('100%')
        .constraintSize({ maxWidth: 680 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
  }
}
