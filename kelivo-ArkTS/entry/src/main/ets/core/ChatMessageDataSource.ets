import { ChatMessage } from './Models';
import { ImmersiveMaterialStyle } from './ImmersiveMaterialStyle';
import { ChatMessageSyncInput, planChatMessageSync } from './Api26Utils';

export interface ChatMessageRowItem {
  message: ChatMessage;
  renderKey: string;
}

function fnv1aHash(str: string): number {
  let h = 0x811c9dc5;
  for (let i = 0; i < str.length; i++) {
    h ^= str.charCodeAt(i);
    h = Math.imul(h, 0x01000193);
  }
  return h >>> 0;
}

export function buildChatMessageRenderKey(msg: ChatMessage): string {
  const total = msg.versions?.length || 1;
  const activeIdx = msg.activeVersion ?? (total - 1);
  const verId = msg.versions?.[activeIdx]?.id || '';
  const attCount = msg.attachments ? msg.attachments.length : (msg.attachment ? 1 : 0);
  const toolCount = msg.toolCalls ? msg.toolCalls.length : 0;
  const sourceCount = msg.sources ? msg.sources.length : 0;
  const genImgCount = msg.generatedImages ? msg.generatedImages.length : 0;
  const reason = msg.reasoning || '';
  const trans = msg.translation || '';
  const textHash = fnv1aHash(msg.text);
  const transHash = trans ? fnv1aHash(trans) : 0;
  const reasonHash = reason ? fnv1aHash(reason) : 0;
  return `${msg.id}-${total}-${activeIdx}-${verId}-${msg.text.length}-${textHash}-${trans.length}-${transHash}-${reason.length}-${reasonHash}-${attCount}-${toolCount}-${sourceCount}-${genImgCount}-${msg.isSummary ? 1 : 0}`;
}

export function buildChatMessageSignature(msg: ChatMessage): string {
  return buildChatMessageRenderKey(msg);
}

export class ChatMessageDataSource implements IDataSource {
  private items: ChatMessageRowItem[] = [];
  private snapshots: ChatMessageSyncInput[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): Object {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const idx = this.listeners.indexOf(listener);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }

  sync(messages: ChatMessage[]): void {
    const nextItems: ChatMessageRowItem[] = [];
    const nextSnaps: ChatMessageSyncInput[] = [];
    for (let i = 0; i < messages.length; i++) {
      const m = messages[i];
      nextItems.push({
        message: m,
        renderKey: buildChatMessageRenderKey(m)
      });
      nextSnaps.push({
        id: m.id,
        signature: buildChatMessageSignature(m)
      });
    }

    const prevCount = this.snapshots.length;
    const plan = planChatMessageSync(this.snapshots, nextSnaps);
    this.items = nextItems;
    this.snapshots = nextSnaps;

    if (plan.kind === 'none') {
      return;
    }
    if (plan.kind === 'append') {
      if (prevCount === 0 || plan.indices.length > 1) {
        this.notifyReload();
        return;
      }
      for (let i = 0; i < plan.indices.length; i++) {
        this.notifyAdd(plan.indices[i]);
      }
      return;
    }
    if (plan.kind === 'change') {
      for (let i = 0; i < plan.indices.length; i++) {
        this.notifyChange(plan.indices[i]);
      }
      return;
    }
    if (plan.kind === 'delete' && plan.indices.length > 0) {
      this.notifyDelete(plan.indices[0]);
      return;
    }
    this.notifyReload();
  }

  private notifyAdd(index: number): void {
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataAdd(index);
    }
  }

  private notifyChange(index: number): void {
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataChange(index);
    }
  }

  private notifyDelete(index: number): void {
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataDelete(index);
    }
  }

  private notifyReload(): void {
    const useImmediateReuse = ImmersiveMaterialStyle.isApi2601Available();
    for (let i = 0; i < this.listeners.length; i++) {
      if (useImmediateReuse) {
        this.listeners[i].onDataReloaded(true);
      } else {
        this.listeners[i].onDataReloaded();
      }
    }
  }
}

export class NavigationConfigModifier implements AttributeModifier<NavigationAttribute> {
  applyNormalAttribute(instance: NavigationAttribute): void {
    if (ImmersiveMaterialStyle.isApi2601Available()) {
      instance.configuration({ recyclePagesOnLowMemory: true });
    } else if (ImmersiveMaterialStyle.isApi26Available()) {
      instance.configuration({});
    }
  }
}
