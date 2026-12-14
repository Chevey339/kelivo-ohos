import { ConversationSearchHit, ConversationSearchScope } from '../core/Database';
import { ImmersiveMaterialStyle } from '../core/ImmersiveMaterialStyle';

interface SearchScopeOption {
  id: ConversationSearchScope;
  label: string;
}

const SEARCH_SCOPES: SearchScopeOption[] = [
  { id: 'all', label: '全部' },
  { id: 'title', label: '标题' },
  { id: 'user', label: '仅我发送' },
  { id: 'assistant', label: '仅助手回复' }
];

@Component
export struct ConversationSearchSheet {
  @Prop recentSearches: string[] = [];
  onRunSearch: (query: string, scope: ConversationSearchScope) => Promise<ConversationSearchHit[]> = async () => [];
  onSelectHit: (hit: ConversationSearchHit) => void = () => {};
  onSaveRecent: (list: string[]) => void = () => {};
  onClose: () => void = () => {};

  @State queryInput: string = '';
  @State scope: ConversationSearchScope = 'all';
  @State hits: ConversationSearchHit[] = [];
  @State searching: boolean = false;
  @State hasSearched: boolean = false;

  @StorageProp('windowBottomInsetVp') winBottomInset: number = 0;
  @StorageProp('immersiveLightEnabled') immersiveLight: boolean = true;

  private searchSeq: number = 0;

  private async executeSearch(saveHistory: boolean): Promise<void> {
    const clean = this.queryInput.trim();
    const mySeq = ++this.searchSeq;
    if (clean.length === 0) {
      this.hits = [];
      this.hasSearched = false;
      this.searching = false;
      return;
    }
    this.searching = true;
    this.hasSearched = true;
    try {
      const res = await this.onRunSearch(clean, this.scope);
      if (mySeq !== this.searchSeq) return;
      this.hits = res;
      if (saveHistory) {
        const nextRecent = [clean, ...this.recentSearches.filter((s: string): boolean => s !== clean)].slice(0, 10);
        this.onSaveRecent(nextRecent);
      }
    } catch (_) {
      if (mySeq === this.searchSeq) this.hits = [];
    } finally {
      if (mySeq === this.searchSeq) this.searching = false;
    }
  }

  private formatHitDate(ts: number): string {
    if (!ts || ts <= 0) return '';
    const d = new Date(ts);
    const pad = (n: number): string => (n < 10 ? '0' + n : String(n));
    return `${d.getMonth() + 1}/${d.getDate()} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('全文检索所有对话')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
        Button('关闭')
          .type(ButtonType.Normal)
          .height(30).fontSize(12).borderRadius(8)
          .fontColor($r('app.color.ink'))
          .backgroundColor($r('app.color.panel'))
          .onClick(() => { this.onClose(); })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14 })

      Row({ space: 8 }) {
        TextInput({ text: this.queryInput, placeholder: '输入关键词跨对话检索标题与消息内容...' })
          .layoutWeight(1)
          .height(38)
          .fontSize(13)
          .borderRadius(10)
          .backgroundColor($r('app.color.panel'))
          .padding({ left: 12, right: 12 })
          .onChange((v: string) => {
            this.queryInput = v;
            this.executeSearch(false).catch(() => {});
          })
          .onSubmit(() => {
            this.executeSearch(true).catch(() => {});
          })
        Button('搜索')
          .type(ButtonType.Normal)
          .height(38)
          .fontSize(12)
          .borderRadius(10)
          .fontColor($r('app.color.on_accent'))
          .backgroundColor($r('app.color.accent'))
          .onClick(() => {
            this.executeSearch(true).catch(() => {});
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16 })

      Row({ space: 6 }) {
        ForEach(SEARCH_SCOPES, (opt: SearchScopeOption) => {
          Button(opt.label)
            .type(ButtonType.Normal)
            .height(28).fontSize(11).borderRadius(14).padding({ left: 11, right: 11 })
            .fontColor(this.scope === opt.id ? $r('app.color.on_accent') : $r('app.color.ink'))
            .backgroundColor(this.scope === opt.id ? $r('app.color.accent') : $r('app.color.panel'))
            .onClick(() => {
              this.scope = opt.id;
              if (this.queryInput.trim().length > 0) {
                this.executeSearch(false).catch(() => {});
              }
            })
        }, (opt: SearchScopeOption): string => opt.id)
      }
      .width('100%')
      .padding({ left: 16, right: 16 })

      if (this.queryInput.trim().length === 0 && this.recentSearches.length > 0) {
        Column({ space: 6 }) {
          Row() {
            Text('最近搜索')
              .fontSize(12)
              .fontColor($r('app.color.muted'))
              .layoutWeight(1)
            Button('清空')
              .type(ButtonType.Normal)
              .height(22).fontSize(11).borderRadius(6)
              .fontColor($r('app.color.muted'))
              .backgroundColor(Color.Transparent)
              .onClick(() => {
                this.onSaveRecent([]);
              })
          }
          .width('100%')

          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.recentSearches, (item: string, idx: number) => {
              Button(item)
                .type(ButtonType.Normal)
                .height(26).fontSize(11).borderRadius(13)
                .margin({ right: 6, bottom: 6 })
                .fontColor($r('app.color.ink'))
                .backgroundColor($r('app.color.panel'))
                .onClick(() => {
                  this.queryInput = item;
                  this.executeSearch(true).catch(() => {});
                })
            }, (item: string, idx: number): string => idx + '_' + item)
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 4 })
      }

      Scroll() {
        Column({ space: 8 }) {
          if (this.searching) {
            Row({ space: 8 }) {
              LoadingProgress().width(18).height(18).color($r('app.color.accent'))
              Text('正在检索索引...').fontSize(12).fontColor($r('app.color.muted'))
            }
            .padding({ top: 24 })
          } else if (this.hasSearched && this.hits.length === 0) {
            Text('未找到匹配的对话或消息')
              .fontSize(13)
              .fontColor($r('app.color.muted'))
              .padding({ top: 32 })
          } else {
            ForEach(this.hits, (hit: ConversationSearchHit, idx: number) => {
              Column({ space: 5 }) {
                Row({ space: 8 }) {
                  Text(hit.convTitle || '未命名对话')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.ink'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                  Text(hit.role === 'title' ? '标题' : (hit.role === 'user' ? '我' : '助手'))
                    .fontSize(10)
                    .fontColor($r('app.color.accent'))
                    .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                    .borderRadius(6)
                    .backgroundColor($r('app.color.tint'))
                  if (hit.updated > 0) {
                    Text(this.formatHitDate(hit.updated))
                      .fontSize(10)
                      .fontColor($r('app.color.muted'))
                  }
                }
                .width('100%')

                Text() {
                  Span(hit.snippetBefore).fontColor($r('app.color.muted'))
                  Span(hit.snippetMatch).fontColor($r('app.color.accent')).fontWeight(FontWeight.Bold)
                  Span(hit.snippetAfter).fontColor($r('app.color.muted'))
                }
                .fontSize(12)
                .lineHeight(18)
                .maxLines(3)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              }
              .width('100%')
              .padding(11)
              .borderRadius(12)
              .backgroundColor(ImmersiveMaterialStyle.sheetCardBackground(this.immersiveLight))
              .onClick(() => {
                this.executeSearch(true).catch(() => {});
                this.onSelectHit(hit);
              })
            }, (hit: ConversationSearchHit, idx: number): string => `${hit.convId}_${hit.msgId}_${idx}`)
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 24 + this.winBottomInset })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.canvas'))
  }
}
