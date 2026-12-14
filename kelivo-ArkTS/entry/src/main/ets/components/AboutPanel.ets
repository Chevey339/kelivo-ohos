import { http } from '@kit.NetworkKit';
import { ImmersiveMaterialStyle } from '../core/ImmersiveMaterialStyle';
import { applyProxyToHttpOptions } from '../core/ProxyRuntime';
import { KelivoPageHeader, KelivoSectionHeader } from './KelivoChrome';

interface GithubReleaseLatestResp {
  tag_name?: string;
  html_url?: string;
  body?: string;
  published_at?: string;
}

const APP_VERSION_LABEL = 'v1.3.8 (Build 91)';
const UPSTREAM_LATEST_API = 'https://api.github.com/repos/Chevey339/kelivo/releases/latest';
const UPSTREAM_V138_URL = 'https://github.com/Chevey339/kelivo/releases/tag/v1.3.8';

@Component
export struct AboutPanel {
  @Prop providerCount: number = 0;
  @Prop conversationCount: number = 0;
  @Prop embeddedInNav: boolean = false;
  @State capText: string = '';
  @State checkingUpdate: boolean = false;
  @State updateStatusText: string = '当前已是 v1.3.8 对应版本';
  @State latestReleaseUrl: string = UPSTREAM_V138_URL;
  @StorageProp('windowTopInsetVp') winTopInset: number = 0;

  onOpenUrl: (url: string) => void = () => {};
  onClose: () => void = () => {};

  aboutToAppear(): void {
    this.capText = ImmersiveMaterialStyle.capabilitySummary();
  }

  private async checkLatestRelease(): Promise<void> {
    if (this.checkingUpdate) return;
    this.checkingUpdate = true;
    this.updateStatusText = '正在检查上游版本...';
    const req = http.createHttp();
    try {
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'Kelivo-HarmonyOS/1.3.8'
        },
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 8000,
        readTimeout: 12000,
        maxRedirects: 0,
        usingCache: false
      };
      applyProxyToHttpOptions(opts, UPSTREAM_LATEST_API);
      const resp = await req.request(UPSTREAM_LATEST_API, opts);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        this.updateStatusText = `检查失败（HTTP ${resp.responseCode}）`;
        return;
      }
      const data = JSON.parse(resp.result as string) as GithubReleaseLatestResp;
      const tag = (data.tag_name || '').trim();
      if (data.html_url && data.html_url.startsWith('https://')) {
        this.latestReleaseUrl = data.html_url;
      }
      if (!tag) {
        this.updateStatusText = '未解析到上游版本标签';
      } else if (tag === 'v1.3.8' || tag === '1.3.8') {
        this.updateStatusText = `已对齐上游最新版本 ${tag}`;
      } else {
        this.updateStatusText = `发现上游版本 ${tag}，可前往查看更新日志`;
      }
    } catch (_) {
      this.updateStatusText = '无法连接 GitHub，请检查网络或代理后重试';
    } finally {
      req.destroy();
      this.checkingUpdate = false;
    }
  }

  build() {
    Column() {
      if (!this.embeddedInNav) {
        KelivoPageHeader({
          titleText: '关于 Kelivo',
          showBack: true,
          onBack: () => { this.onClose(); }
        })
      }

      Scroll() {
        Column({ space: 12 }) {
          Column({ space: 8 }) {
            Image($r('app.media.kelivo'))
              .width(72)
              .height(72)
              .borderRadius(20)
            Text('Kelivo · 鸿蒙原生版')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.ink'))
            Text(APP_VERSION_LABEL)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.accent'))
              .padding({ left: 10, right: 10, top: 3, bottom: 3 })
              .borderRadius(999)
              .backgroundColor($r('app.color.tint'))
            Text('基于 HarmonyOS NEXT ArkTS/ArkUI 原生构建')
              .fontSize(12)
              .fontColor($r('app.color.muted'))
              .textAlign(TextAlign.Center)
          }
          .width('100%')
          .padding(20)
          .borderRadius(16)
          .backgroundColor($r('app.color.surface'))

          KelivoSectionHeader({ titleText: '运行状态', topSpacing: 4 })
          Column() {
            Row() {
              Text('已配置服务商')
                .fontSize(14)
                .fontColor($r('app.color.ink'))
                .layoutWeight(1)
              Text(`${this.providerCount}`)
                .fontSize(14)
                .fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 14 })

            Divider().color($r('app.color.line')).margin({ left: 16 })

            Row() {
              Text('本地保存会话')
                .fontSize(14)
                .fontColor($r('app.color.ink'))
                .layoutWeight(1)
              Text(`${this.conversationCount}`)
                .fontSize(14)
                .fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 14 })

            Divider().color($r('app.color.line')).margin({ left: 16 })

            Row() {
              Text('沉浸光感能力')
                .fontSize(14)
                .fontColor($r('app.color.ink'))
                .layoutWeight(1)
              Text(this.capText || '标准模式')
                .fontSize(12)
                .fontColor($r('app.color.accent'))
                .maxLines(1)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 14 })
          }
          .width('100%')
          .borderRadius(16)
          .backgroundColor($r('app.color.surface'))

          KelivoSectionHeader({ titleText: '版本与更新', topSpacing: 4 })
          Column({ space: 10 }) {
            Row({ space: 10 }) {
              Column({ space: 2 }) {
                Text('上游基准版本 v1.3.8')
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.ink'))
                Text(this.updateStatusText)
                  .fontSize(12)
                  .fontColor($r('app.color.muted'))
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Button(this.checkingUpdate ? '检查中...' : '检查更新')
                .height(32)
                .fontSize(12)
                .borderRadius(10)
                .backgroundColor($r('app.color.tint'))
                .fontColor($r('app.color.accent'))
                .enabled(!this.checkingUpdate)
                .onClick(() => { this.checkLatestRelease(); })
            }
            .width('100%')

            Button('查看 GitHub Release')
              .width('100%')
              .height(38)
              .fontSize(13)
              .borderRadius(12)
              .backgroundColor($r('app.color.panel'))
              .fontColor($r('app.color.ink'))
              .onClick(() => { this.onOpenUrl(this.latestReleaseUrl); })
          }
          .width('100%')
          .padding(14)
          .borderRadius(16)
          .backgroundColor($r('app.color.surface'))
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.embeddedInNav ? (56 + this.winTopInset + 4) : 4, bottom: 48 })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
  }
}
