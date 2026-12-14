export type SidebarActionId =
  'new_chat' | 'assistants' | 'creation' | 'search' | 'translate' | 'workspace' | 'browser' | 'stats' | 'mcp' | 'backup' | 'settings';

export interface SidebarLayoutConfig {
  topItems: SidebarActionId[];
  bottomItems: SidebarActionId[];
  hiddenItems: SidebarActionId[];
}

export const ALL_SIDEBAR_ACTIONS: SidebarActionId[] = [
  'new_chat', 'assistants', 'creation', 'search', 'translate', 'workspace', 'browser', 'stats', 'mcp', 'backup', 'settings'
];

const DEFAULT_TOP_ITEMS: SidebarActionId[] = ['new_chat', 'assistants', 'creation', 'search'];
const DEFAULT_BOTTOM_ITEMS: SidebarActionId[] = ['translate', 'workspace', 'browser', 'stats', 'mcp', 'backup', 'settings'];

export function sidebarActionLabel(id: SidebarActionId): string {
  if (id === 'new_chat') return '新对话';
  if (id === 'assistants') return '助手';
  if (id === 'creation') return '创作';
  if (id === 'search') return '全文检索';
  if (id === 'translate') return '翻译';
  if (id === 'workspace') return '工作区';
  if (id === 'browser') return '浏览器';
  if (id === 'stats') return '用量统计';
  if (id === 'mcp') return 'MCP';
  if (id === 'backup') return '备份';
  if (id === 'settings') return '设置';
  return id;
}

export function defaultSidebarLayout(): SidebarLayoutConfig {
  return {
    topItems: DEFAULT_TOP_ITEMS.slice(),
    bottomItems: DEFAULT_BOTTOM_ITEMS.slice(),
    hiddenItems: []
  };
}

/** Normalize sidebar layout ensuring every known action appears once and critical items stay visible. */
export function normalizeSidebarLayout(raw?: SidebarLayoutConfig): SidebarLayoutConfig {
  const validSet = new Set<SidebarActionId>(ALL_SIDEBAR_ACTIONS);
  const top: SidebarActionId[] = [];
  const bottom: SidebarActionId[] = [];
  const seen = new Set<SidebarActionId>();

  if (raw && Array.isArray(raw.topItems)) {
    for (let i = 0; i < raw.topItems.length; i++) {
      const id = raw.topItems[i];
      if (validSet.has(id) && !seen.has(id)) {
        seen.add(id);
        top.push(id);
      }
    }
  }
  if (raw && Array.isArray(raw.bottomItems)) {
    for (let i = 0; i < raw.bottomItems.length; i++) {
      const id = raw.bottomItems[i];
      if (validSet.has(id) && !seen.has(id)) {
        seen.add(id);
        bottom.push(id);
      }
    }
  }
  // Place any missing actions into their default zone
  for (let i = 0; i < DEFAULT_TOP_ITEMS.length; i++) {
    const id = DEFAULT_TOP_ITEMS[i];
    if (!seen.has(id)) {
      seen.add(id);
      top.push(id);
    }
  }
  for (let i = 0; i < DEFAULT_BOTTOM_ITEMS.length; i++) {
    const id = DEFAULT_BOTTOM_ITEMS[i];
    if (!seen.has(id)) {
      seen.add(id);
      bottom.push(id);
    }
  }

  const hidden: SidebarActionId[] = [];
  const hiddenSet = new Set<SidebarActionId>();
  if (raw && Array.isArray(raw.hiddenItems)) {
    for (let i = 0; i < raw.hiddenItems.length; i++) {
      const id = raw.hiddenItems[i];
      // Guard critical navigation actions from being hidden
      if (id === 'settings' || id === 'new_chat') continue;
      if (validSet.has(id) && !hiddenSet.has(id)) {
        hiddenSet.add(id);
        hidden.push(id);
      }
    }
  }

  return {
    topItems: top,
    bottomItems: bottom,
    hiddenItems: hidden
  };
}

export function moveSidebarItem(cfgRaw: SidebarLayoutConfig, id: SidebarActionId, delta: number): SidebarLayoutConfig {
  const cfg = normalizeSidebarLayout(cfgRaw);
  const topIdx = cfg.topItems.indexOf(id);
  if (topIdx >= 0) {
    const nextIdx = topIdx + delta;
    if (nextIdx >= 0 && nextIdx < cfg.topItems.length) {
      const tmp = cfg.topItems[topIdx];
      cfg.topItems[topIdx] = cfg.topItems[nextIdx];
      cfg.topItems[nextIdx] = tmp;
    }
    return cfg;
  }
  const botIdx = cfg.bottomItems.indexOf(id);
  if (botIdx >= 0) {
    const nextIdx = botIdx + delta;
    if (nextIdx >= 0 && nextIdx < cfg.bottomItems.length) {
      const tmp = cfg.bottomItems[botIdx];
      cfg.bottomItems[botIdx] = cfg.bottomItems[nextIdx];
      cfg.bottomItems[nextIdx] = tmp;
    }
  }
  return cfg;
}

export function toggleSidebarItemZone(cfgRaw: SidebarLayoutConfig, id: SidebarActionId): SidebarLayoutConfig {
  const cfg = normalizeSidebarLayout(cfgRaw);
  const topIdx = cfg.topItems.indexOf(id);
  if (topIdx >= 0) {
    cfg.topItems.splice(topIdx, 1);
    cfg.bottomItems.push(id);
    return cfg;
  }
  const botIdx = cfg.bottomItems.indexOf(id);
  if (botIdx >= 0) {
    cfg.bottomItems.splice(botIdx, 1);
    cfg.topItems.push(id);
  }
  return cfg;
}

export function toggleSidebarItemHidden(cfgRaw: SidebarLayoutConfig, id: SidebarActionId): SidebarLayoutConfig {
  const cfg = normalizeSidebarLayout(cfgRaw);
  if (id === 'settings' || id === 'new_chat') return cfg;
  const idx = cfg.hiddenItems.indexOf(id);
  if (idx >= 0) {
    cfg.hiddenItems.splice(idx, 1);
  } else {
    cfg.hiddenItems.push(id);
  }
  return cfg;
}
