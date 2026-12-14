import { pdfService, pdfViewManager, PdfView } from '@kit.PDFKit';
import { ImmersiveMaterialStyle } from '../core/ImmersiveMaterialStyle';

@Component
export struct PdfPreviewSheet {
  filePath: string = '';
  pdfTitle: string = 'PDF 文档预览';
  onClose: () => void = () => {};

  @State loading: boolean = true;
  @State loadError: string = '';
  @State pageCount: number = 0;
  @State highlightDemoActive: boolean = false;
  @State statusTip: string = '';

  private controller: pdfViewManager.PdfController = new pdfViewManager.PdfController();
  private disappeared: boolean = false;
  private hasLoadedDoc: boolean = false;

  aboutToAppear(): void {
    this.disappeared = false;
    this.loadPdf().catch(() => {});
  }

  aboutToDisappear(): void {
    this.disappeared = true;
    this.hasLoadedDoc = false;
    try {
      this.controller.releaseDocument();
    } catch (_) {
    }
  }

  private async loadPdf(): Promise<void> {
    if (!this.filePath) {
      this.loading = false;
      this.loadError = '未找到可用的本地 PDF 文件路径';
      return;
    }
    if (this.hasLoadedDoc) {
      try {
        this.controller.releaseDocument();
      } catch (_) {}
      this.hasLoadedDoc = false;
    }
    this.loading = true;
    this.loadError = '';
    try {
      const res = await this.controller.loadDocument(this.filePath, undefined, 0);
      if (this.disappeared) {
        try { this.controller.releaseDocument(); } catch (_) {}
        return;
      }
      if (res !== pdfService.ParseResult.PARSE_SUCCESS) {
        this.loadError = 'PDF 解析失败（状态码 ' + String(res) + '）';
      } else {
        this.hasLoadedDoc = true;
        try {
          this.pageCount = this.controller.getPageCount();
        } catch (_) {
          this.pageCount = 0;
        }
      }
    } catch (err) {
      if (this.disappeared) return;
      this.loadError = (err as Error)?.message || '打开 PDF 失败';
    } finally {
      if (!this.disappeared) {
        this.loading = false;
      }
    }
  }

  private toggleHighlightRegion(): void {
    if (!ImmersiveMaterialStyle.isApi2601Available()) {
      return;
    }
    try {
      if (this.highlightDemoActive) {
        this.controller.setHighlightRectsWithColors([]);
        this.highlightDemoActive = false;
        this.statusTip = '已清除高亮标注';
        return;
      }
      const pageIdx = Math.max(0, this.controller.getPageIndex());
      const rect = new pdfService.PdfRect();
      rect.left = 36;
      rect.bottom = 640;
      rect.right = 540;
      rect.top = 740;
      const highlight = new pdfViewManager.HighlightRect(pageIdx, rect, 0x55FFD54F);
      this.controller.setHighlightRectsWithColors([highlight]);
      this.highlightDemoActive = true;
      this.statusTip = '已使用 HighlightRect 在第 ' + String(pageIdx + 1) + ' 页添加页眉参考标注';
    } catch (err) {
      this.statusTip = (err as Error)?.message || '标注操作失败';
    }
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(this.pdfTitle)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.pageCount > 0 ? `共 ${this.pageCount} 页 · 原生 PDFKit 渲染` : '原生 PDFKit 预览')
            .fontSize(11)
            .fontColor($r('app.color.muted'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (ImmersiveMaterialStyle.isApi2601Available() && !this.loading && this.loadError.length === 0) {
          Button(this.highlightDemoActive ? '清除标注' : '页眉标注')
            .type(ButtonType.Normal)
            .height(30)
            .fontSize(11)
            .borderRadius(8)
            .fontColor(this.highlightDemoActive ? $r('app.color.on_accent') : $r('app.color.accent'))
            .backgroundColor(this.highlightDemoActive ? $r('app.color.accent') : $r('app.color.tint'))
            .onClick(() => {
              this.toggleHighlightRegion();
            })
        }

        Button('关闭')
          .type(ButtonType.Normal)
          .height(30)
          .fontSize(12)
          .borderRadius(8)
          .fontColor($r('app.color.ink'))
          .backgroundColor($r('app.color.panel'))
          .onClick(() => {
            this.onClose();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 4 })

      if (this.statusTip.length > 0) {
        Text(this.statusTip)
          .fontSize(11)
          .fontColor($r('app.color.accent'))
          .padding({ left: 16, right: 16 })
          .width('100%')
      }

      Stack() {
        PdfView({
          controller: this.controller,
          pageLayout: pdfService.PageLayout.LAYOUT_SINGLE,
          isContinuous: true,
          showScroll: true,
          pageFit: pdfService.PageFit.FIT_WIDTH
        })
          .width('100%')
          .height('100%')
          .visibility(this.loadError.length > 0 ? Visibility.Hidden : Visibility.Visible)

        if (this.loadError.length > 0) {
          Column({ space: 10 }) {
            Text(this.loadError)
              .fontSize(13)
              .fontColor($r('app.color.warning'))
            Button('重试加载')
              .type(ButtonType.Normal)
              .height(34)
              .fontSize(12)
              .borderRadius(8)
              .fontColor($r('app.color.on_accent'))
              .backgroundColor($r('app.color.accent'))
              .onClick(() => {
                this.loadPdf().catch(() => {});
              })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .backgroundColor($r('app.color.canvas'))
        } else if (this.loading) {
          Column({ space: 8 }) {
            LoadingProgress().width(28).height(28)
            Text('正在加载 PDF 文档…')
              .fontSize(12)
              .fontColor($r('app.color.muted'))
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .backgroundColor($r('app.color.canvas'))
        }
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Transparent)
  }
}
