import { toggleWindowPin } from '../core/WindowController';

export type DesktopRailDestination = 'chat' | 'creation' | 'translate' | 'workspace' | 'stats';

@Component
export struct DesktopNavRail {
  @Prop activeDestination: string = 'chat';
  @Prop sidebarCollapsed: boolean = false;
  @Prop showWindowPinButton: boolean = false;
  @StorageProp('windowTopInsetVp') winTopInset: number = 0;
  @StorageProp('windowBottomInsetVp') winBottomInset: number = 0;
  @StorageProp('windowPinnedTopMost') windowPinned: boolean = false;

  onSelectDestination: (dest: DesktopRailDestination) => void = () => {};
  onToggleSidebar: () => void = () => {};
  onOpenSettings: () => void = () => {};
  onWindowPinChanged: (pinned: boolean) => void = () => {};

  @Builder
  private railItem(symbol: Resource, label: string, selected: boolean, onTap: () => void) {
    Column({ space: 2 }) {
      SymbolGlyph(symbol)
        .fontSize(19)
        .fontColor([selected ? $r('app.color.accent') : $r('app.color.ink')])
      Text(label)
        .fontSize(9)
        .fontWeight(selected ? FontWeight.Bold : FontWeight.Normal)
        .fontColor(selected ? $r('app.color.accent') : $r('app.color.muted'))
        .maxLines(1)
    }
    .width(44)
    .height(44)
    .borderRadius(12)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(selected ? $r('app.color.tint') : Color.Transparent)
    .onClick(() => { onTap(); })
  }

  build() {
    Column({ space: 8 }) {
      Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.TEXTUAL }) {
        SymbolGlyph(this.sidebarCollapsed ? $r('sys.symbol.chevron_right') : $r('sys.symbol.chevron_left'))
          .fontSize(18)
          .fontColor([this.sidebarCollapsed ? $r('app.color.muted') : $r('app.color.accent')])
      }
      .width(40)
      .height(40)
      .padding(0)
      .accessibilityText(this.sidebarCollapsed ? '展开侧栏' : '收起侧栏')
      .onClick(() => { this.onToggleSidebar(); })

      this.railItem($r('sys.symbol.message'), '对话', this.activeDestination === 'chat', () => {
        this.onSelectDestination('chat');
      })
      this.railItem($r('sys.symbol.paintbrush'), '创作', this.activeDestination === 'creation', () => {
        this.onSelectDestination('creation');
      })
      this.railItem($r('sys.symbol.translate'), '翻译', this.activeDestination === 'translate', () => {
        this.onSelectDestination('translate');
      })
      this.railItem($r('sys.symbol.folder'), '工作区', this.activeDestination === 'workspace', () => {
        this.onSelectDestination('workspace');
      })
      this.railItem($r('sys.symbol.rectangle_stack'), '统计', this.activeDestination === 'stats', () => {
        this.onSelectDestination('stats');
      })

      Blank()

      if (this.showWindowPinButton) {
        Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.TEXTUAL }) {
          SymbolGlyph($r('sys.symbol.pin'))
            .fontSize(17)
            .fontColor([this.windowPinned ? $r('app.color.accent') : $r('app.color.muted')])
        }
        .width(40)
        .height(40)
        .padding(0)
        .backgroundColor(this.windowPinned ? $r('app.color.tint') : Color.Transparent)
        .accessibilityText(this.windowPinned ? '取消窗口置顶' : '置顶窗口')
        .onClick(() => {
          toggleWindowPin().then((next: boolean) => {
            this.onWindowPinChanged(next);
          }).catch(() => {});
        })
      }

      this.railItem($r('sys.symbol.gearshape'), '设置', this.activeDestination === 'settings', () => {
        this.onOpenSettings();
      })
    }
    .width(56)
    .height('100%')
    .padding({ top: this.winTopInset + 10, bottom: Math.max(14, this.winBottomInset + 10) })
    .alignItems(HorizontalAlign.Center)
    .backgroundColor($r('app.color.panel'))
    .border({ width: { right: 0.6 }, color: $r('app.color.line') })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
