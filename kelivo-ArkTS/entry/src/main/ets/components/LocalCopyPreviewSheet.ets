import { pasteboard } from '@kit.BasicServicesKit';
import { ChatMessage, Conversation, LocalSnapshotMeta } from '../core/Models';
import { formatBackupTimeFull } from './BackupPanelTypes';

@Component
export struct LocalCopyPreviewSheet {
  @Prop snapshot: LocalSnapshotMeta;
  @Prop conversations: Conversation[] = [];
  @Prop loading: boolean = false;
  @Prop errorText: string = '';

  onClose: () => void = () => {};

  @State searchQuery: string = '';
  @State selectedConvId: string = '';
  @State copiedTip: string = '';

  @StorageProp('windowBottomInsetVp') winBottomInset: number = 0;
  @StorageProp('immersiveLightEnabled') immersiveLight: boolean = true;

  private filteredConversations(): Conversation[] {
    const q = this.searchQuery.trim().toLowerCase();
    if (q.length === 0) return this.conversations;
    return this.conversations.filter((conv: Conversation): boolean => {
      if ((conv.title || '').toLowerCase().includes(q)) return true;
      for (let i = 0; i < conv.messages.length; i++) {
        if ((conv.messages[i].text || '').toLowerCase().includes(q)) return true;
      }
      return false;
    });
  }

  private selectedConversation(): Conversation | undefined {
    if (this.selectedConvId.length === 0) return undefined;
    return this.conversations.find((c: Conversation): boolean => c.id === this.selectedConvId);
  }

  private formatMessageTime(ts: number | undefined): string {
    if (!ts || ts <= 0) return '';
    const d = new Date(ts);
    const hh = String(d.getHours()).padStart(2, '0');
    const mm = String(d.getMinutes()).padStart(2, '0');
    return `${d.getMonth() + 1}/${d.getDate()} ${hh}:${mm}`;
  }

  private convModelLabel(conv: Conversation): string {
    if (conv.overrideModel) return conv.overrideModel;
    for (let i = conv.messages.length - 1; i >= 0; i--) {
      if (conv.messages[i].model) return conv.messages[i].model;
    }
    return '';
  }

  private attachmentSummary(msg: ChatMessage): string {
    const names: string[] = [];
    if (msg.attachments) {
      for (let i = 0; i < msg.attachments.length; i++) {
        names.push(msg.attachments[i].name || '附件');
      }
    }
    if (msg.generatedImages) {
      for (let i = 0; i < msg.generatedImages.length; i++) {
        names.push(msg.generatedImages[i].name || `生成图 ${i + 1}`);
      }
    }
    return names.join(' · ');
  }

  private copyMessageText(text: string): void {
    pasteboard.getSystemPasteboard()
      .setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text))
      .then(() => {
        this.copiedTip = '已复制消息内容';
      })
      .catch(() => {
        this.copiedTip = '复制失败';
      });
  }

  build() {
    Column({ space: 0 }) {
      // Header bar
      Row({ space: 10 }) {
        if (this.selectedConvId.length > 0) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(16).fontColor([$r('app.color.ink')])
              Text('列表').fontSize(13).fontColor($r('app.color.ink'))
            }
          }
          .height(32)
          .padding({ left: 8, right: 10 })
          .borderRadius(10)
          .backgroundColor($r('app.color.panel'))
          .onClick(() => {
            this.selectedConvId = '';
          })
        }

        Column({ space: 2 }) {
          Text(this.selectedConversation() ? (this.selectedConversation()!.title || '未命名对话') : '浏览本地副本对话')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(formatBackupTimeFull(this.snapshot.createdAt) + (this.conversations.length > 0 ? ` · ${this.conversations.length} 段对话` : ''))
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .maxLines(1)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button('关闭')
          .height(32)
          .fontSize(13)
          .fontColor($r('app.color.ink'))
          .backgroundColor($r('app.color.panel'))
          .borderRadius(10)
          .onClick(() => { this.onClose(); })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 10 })

      if (this.copiedTip.length > 0) {
        Text(this.copiedTip)
          .fontSize(11)
          .fontColor($r('app.color.accent'))
          .padding({ left: 16, right: 16, bottom: 6 })
          .width('100%')
      }

      if (this.loading) {
        Column({ space: 10 }) {
          LoadingProgress().width(32).height(32).color($r('app.color.accent'))
          Text('正在只读解析本地副本中的对话...').fontSize(13).fontColor($r('app.color.muted'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.errorText.length > 0) {
        Column({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_triangle')).fontSize(32).fontColor([$r('app.color.muted')])
          Text(this.errorText)
            .fontSize(13)
            .fontColor($r('app.color.muted'))
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding(24)
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.selectedConversation()) {
        this.renderTranscript(this.selectedConversation()!)
      } else {
        this.renderConversationList()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.canvas'))
  }

  @Builder
  private renderConversationList() {
    Column({ space: 10 }) {
      TextInput({ text: this.searchQuery, placeholder: '搜索副本中的对话标题或消息关键词...' })
        .height(38)
        .fontSize(13)
        .borderRadius(10)
        .backgroundColor($r('app.color.panel'))
        .padding({ left: 12, right: 12 })
        .margin({ left: 16, right: 16 })
        .onChange((v: string) => {
          this.searchQuery = v;
        })

      Scroll() {
        Column({ space: 8 }) {
          if (this.filteredConversations().length === 0) {
            Text(this.conversations.length === 0 ? '该本地副本未包含对话记录' : '没有匹配的对话')
              .fontSize(13)
              .fontColor($r('app.color.muted'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 36, bottom: 24 })
          } else {
            ForEach(this.filteredConversations(), (conv: Conversation) => {
              Column({ space: 6 }) {
                Row({ space: 8 }) {
                  Text(conv.title || '新对话')
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.ink'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                  Text(`${conv.messages.length} 条`)
                    .fontSize(11)
                    .fontColor($r('app.color.muted'))
                }
                .width('100%')

                Row({ space: 8 }) {
                  if (this.convModelLabel(conv).length > 0) {
                    Text(this.convModelLabel(conv))
                      .fontSize(11)
                      .fontColor($r('app.color.accent'))
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(6)
                      .backgroundColor($r('app.color.tint'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  Blank()
                  Text(formatBackupTimeFull(conv.updated || 0))
                    .fontSize(11)
                    .fontColor($r('app.color.muted'))
                }
                .width('100%')

                if (conv.messages.length > 0 && conv.messages[conv.messages.length - 1].text) {
                  Text(conv.messages[conv.messages.length - 1].text.replace(/\s+/g, ' ').slice(0, 90))
                    .fontSize(12)
                    .fontColor($r('app.color.muted'))
                    .maxLines(2)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                }
              }
              .width('100%')
              .padding(12)
              .borderRadius(12)
              .backgroundColor($r('app.color.panel'))
              .onClick(() => {
                this.selectedConvId = conv.id;
              })
            }, (conv: Conversation, idx: number): string => conv.id + '_' + idx)
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 24 + this.winBottomInset })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private renderTranscript(conv: Conversation) {
    Scroll() {
      Column({ space: 10 }) {
        if (conv.messages.length === 0) {
          Text('此对话暂无消息')
            .fontSize(13)
            .fontColor($r('app.color.muted'))
            .padding({ top: 32 })
        } else {
          ForEach(conv.messages, (msg: ChatMessage, idx: number) => {
            Column({ space: 6 }) {
              Row({ space: 8 }) {
                Text(msg.role === 'user' ? '我' : '助手')
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(msg.role === 'user' ? $r('app.color.on_accent') : $r('app.color.accent'))
                  .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                  .borderRadius(6)
                  .backgroundColor(msg.role === 'user' ? $r('app.color.accent') : $r('app.color.tint'))
                if (msg.model) {
                  Text(msg.model)
                    .fontSize(11)
                    .fontColor($r('app.color.muted'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                } else {
                  Blank()
                }
                Text(this.formatMessageTime(msg.createdAt))
                  .fontSize(11)
                  .fontColor($r('app.color.muted'))
                Button('复制')
                  .type(ButtonType.Normal)
                  .height(24)
                  .fontSize(11)
                  .borderRadius(6)
                  .fontColor($r('app.color.ink'))
                  .backgroundColor($r('app.color.canvas'))
                  .onClick(() => {
                    this.copyMessageText(msg.text || '');
                  })
              }
              .width('100%')

              if (msg.reasoning && msg.reasoning.length > 0) {
                Text('思考过程：' + msg.reasoning.slice(0, 220) + (msg.reasoning.length > 220 ? '…' : ''))
                  .fontSize(11)
                  .fontColor($r('app.color.muted'))
                  .padding(8)
                  .borderRadius(8)
                  .backgroundColor($r('app.color.canvas'))
                  .width('100%')
              }

              if (this.attachmentSummary(msg).length > 0) {
                Text('附件：' + this.attachmentSummary(msg))
                  .fontSize(11)
                  .fontColor($r('app.color.accent'))
                  .width('100%')
              }

              Text(msg.text || '')
                .fontSize(13)
                .lineHeight(20)
                .fontColor($r('app.color.ink'))
                .copyOption(CopyOptions.LocalDevice)
                .width('100%')
            }
            .width('100%')
            .padding(12)
            .borderRadius(12)
            .backgroundColor($r('app.color.panel'))
          }, (msg: ChatMessage, idx: number): string => (msg.id || String(idx)) + '_' + idx)
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 28 + this.winBottomInset })
    }
    .layoutWeight(1)
    .scrollBar(BarState.Off)
  }
}
