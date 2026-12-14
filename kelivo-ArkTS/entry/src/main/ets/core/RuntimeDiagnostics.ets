import { abilityAccessCtrl, bundleManager, common, Permissions } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hiAppEvent, hidebug, hilog } from '@kit.PerformanceAnalysisKit';
import { ImmersiveMaterialStyle } from './ImmersiveMaterialStyle';
import { BlankScreenSummary, classifyBlankScreenReason, describeBlankScreenReason } from './Api26Utils';

const DIAG_DOMAIN = 0x0A26;
const DIAG_TAG = 'RuntimeDiag';
const MAX_BLANK_EVENTS = 20;

export interface WebBlankScreenEvent {
  id: number;
  timestamp: number;
  source: string;
  url: string;
  reasonCode: number;
  summary: BlankScreenSummary;
  extraMsg: string;
}

export type WebBlankScreenHandler = (event: WebBlankScreenEvent) => void;

export interface RuntimeDiagnosticSnapshot {
  api26Available: boolean;
  api2601Available: boolean;
  sdkApiVersion: number;
  osFullName: string;
  kernelVersion: string;
  appRunningUniqueId: string;
  externalLogRegistered: boolean;
  externalLogCapacityCount: number;
  lastExternalLogFiles: number;
  webBlankScreenCount: number;
}

export interface ExtendedCapabilityStatus {
  id: string;
  title: string;
  apiSurface: string;
  sysCapName: string;
  sysCapSupported: boolean;
  api2601Ready: boolean;
  requiredPermissions: string[];
  permissionGranted: boolean;
  statusText: string;
  note: string;
}

function sanitizeDiagnosticUrl(rawUrl: string): string {
  const trimmed = (rawUrl || '').trim();
  if (!trimmed) return '';
  const noQuery = trimmed.split('#')[0].split('?')[0];
  return noQuery.replace(/^(https?:\/\/)[^\/@]+@/i, '$1***@');
}

function safeCanIUse(sysCap: string): boolean {
  try {
    return canIUse(sysCap);
  } catch (_) {
    return false;
  }
}

function safeCheckAnyPermissionGranted(tokenId: number, permissions: string[]): boolean {
  if (tokenId <= 0 || permissions.length === 0) {
    return permissions.length === 0;
  }
  try {
    const atManager = abilityAccessCtrl.createAtManager();
    for (let i = 0; i < permissions.length; i++) {
      try {
        const perm = permissions[i] as Permissions;
        const status = atManager.checkAccessTokenSync(tokenId, perm);
        if (status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
          return true;
        }
      } catch (_) {
      }
    }
  } catch (_) {
  }
  return false;
}

function readSelfAccessTokenId(): number {
  try {
    const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
    return info.appInfo ? info.appInfo.accessTokenId : 0;
  } catch (_) {
    return 0;
  }
}

export class RuntimeDiagnostics {
  private static blankEvents: WebBlankScreenEvent[] = [];
  private static nextBlankId: number = 1;
  private static externalLogCapacityCount: number = 0;
  private static lastExternalLogFiles: number = 0;
  private static logManagerAttempted: boolean = false;

  static recordExternalLogNotice(fileCount: number): void {
    RuntimeDiagnostics.externalLogCapacityCount += 1;
    RuntimeDiagnostics.lastExternalLogFiles = fileCount;
    AppStorage.setOrCreate('diagExternalLogTriggers', RuntimeDiagnostics.externalLogCapacityCount);
    AppStorage.setOrCreate('diagExternalLogFiles', fileCount);
  }

  static ensureExternalLogManagerRegistered(): boolean {
    if (!ImmersiveMaterialStyle.isApi2601Available()) {
      return false;
    }
    try {
      if (hiAppEvent.isExternalLogManagerRegistered()) {
        return true;
      }
      if (RuntimeDiagnostics.logManagerAttempted) {
        return false;
      }
      RuntimeDiagnostics.logManagerAttempted = true;
      import('./ExternalLogBridge').then((mod): void => {
        try {
          mod.registerKelivoExternalLogManager((count: number): void => {
            RuntimeDiagnostics.recordExternalLogNotice(count);
          });
        } catch (err) {
          const msg = (err as Error)?.message || String(err);
          hilog.warn(DIAG_DOMAIN, DIAG_TAG, 'registerExternalLogManager skipped: %{private}s', msg);
        }
      }).catch((err: Error): void => {
        hilog.warn(DIAG_DOMAIN, DIAG_TAG, 'ExternalLogBridge load skipped: %{private}s', err?.message || String(err));
      });
      return hiAppEvent.isExternalLogManagerRegistered();
    } catch (err) {
      const msg = (err as Error)?.message || String(err);
      hilog.warn(DIAG_DOMAIN, DIAG_TAG, 'registerExternalLogManager skipped: %{public}s', msg);
      return false;
    }
  }

  static recordWebBlankScreen(source: string, info: MonitoredBlankScreenEventInfo): WebBlankScreenEvent {
    const reasonCode = Number(info.reason);
    const safeUrl = sanitizeDiagnosticUrl(info.url || '');
    const ev: WebBlankScreenEvent = {
      id: RuntimeDiagnostics.nextBlankId++,
      timestamp: Date.now(),
      source,
      url: safeUrl,
      reasonCode,
      summary: classifyBlankScreenReason(reasonCode),
      extraMsg: info.extraMsg || ''
    };
    const nextList = RuntimeDiagnostics.blankEvents.slice();
    nextList.unshift(ev);
    if (nextList.length > MAX_BLANK_EVENTS) {
      nextList.length = MAX_BLANK_EVENTS;
    }
    RuntimeDiagnostics.blankEvents = nextList;
    AppStorage.setOrCreate('webBlankScreenCount', nextList.length);
    AppStorage.setOrCreate('webBlankScreenLastSummary', '[' + source + '] ' + describeBlankScreenReason(reasonCode));
    hilog.warn(DIAG_DOMAIN, DIAG_TAG, 'Web blank screen [%{public}s] code=%{public}d url=%{private}s msg=%{private}s',
      source, reasonCode, safeUrl, ev.extraMsg);
    return ev;
  }

  static getWebBlankScreenEvents(): WebBlankScreenEvent[] {
    return RuntimeDiagnostics.blankEvents.slice();
  }

  static clearWebBlankScreenEvents(): void {
    RuntimeDiagnostics.blankEvents = [];
    AppStorage.setOrCreate('webBlankScreenCount', 0);
    AppStorage.setOrCreate('webBlankScreenLastSummary', '');
  }

  static collectRuntimeSnapshot(): RuntimeDiagnosticSnapshot {
    const is2601 = ImmersiveMaterialStyle.isApi2601Available();
    let kernelVersion = '需要 API 26.0.1+';
    let appRunningUniqueId = '需要 API 26.0.1+';
    let externalLogRegistered = false;

    if (is2601) {
      try {
        kernelVersion = deviceInfo.kernelVersion || '未知';
      } catch (_) {
        kernelVersion = '读取失败';
      }
      try {
        appRunningUniqueId = hidebug.getAppRunningUniqueId() || '空';
      } catch (_) {
        appRunningUniqueId = '读取失败';
      }
      externalLogRegistered = RuntimeDiagnostics.ensureExternalLogManagerRegistered();
    }

    return {
      api26Available: ImmersiveMaterialStyle.isApi26Available(),
      api2601Available: is2601,
      sdkApiVersion: deviceInfo.sdkApiVersion,
      osFullName: deviceInfo.osFullName || '',
      kernelVersion,
      appRunningUniqueId,
      externalLogRegistered,
      externalLogCapacityCount: RuntimeDiagnostics.externalLogCapacityCount,
      lastExternalLogFiles: RuntimeDiagnostics.lastExternalLogFiles,
      webBlankScreenCount: RuntimeDiagnostics.blankEvents.length
    };
  }

  /**
   * 仅执行只读的 SysCap 与 AccessToken 授权状态探测，不声明非 normal ACL/系统特权权限。
   */
  static probeApi2601ExtendedCapabilities(_ctx?: common.Context): ExtendedCapabilityStatus[] {
    const is2601 = ImmersiveMaterialStyle.isApi2601Available();
    const tokenId = readSelfAccessTokenId();

    const cliSysCap = 'SystemCapability.Ability.AgentRuntime.Core';
    const cliSupported = safeCanIUse(cliSysCap);
    const cliPerms = ['ohos.permission.EXEC_CLI_TOOL', 'ohos.permission.EXEC_PUBLIC_CLI_TOOL'];
    const cliGranted = is2601 && cliSupported ? safeCheckAnyPermissionGranted(tokenId, cliPerms) : false;

    const fontSysCap = 'SystemCapability.Global.FontManager';
    const fontSupported = safeCanIUse(fontSysCap);
    const fontPerms = ['ohos.permission.UPDATE_SCOPE_FONT'];
    const fontGranted = is2601 && fontSupported ? safeCheckAnyPermissionGranted(tokenId, fontPerms) : false;

    const winSysCap = 'SystemCapability.Window.SessionManager';
    const winSupported = safeCanIUse(winSysCap);
    const winPerms = ['ohos.permission.WINDOW_TOPMOST'];
    const winGranted = is2601 && winSupported ? safeCheckAnyPermissionGranted(tokenId, winPerms) : false;

    const voiceSysCap = 'SystemCapability.AI.VisibleVoiceControl';
    const voiceSupported = safeCanIUse(voiceSysCap);

    return [
      {
        id: 'cliManager',
        title: 'CLI 工具执行管理 (cliManager)',
        apiSurface: '@kit.AbilityKit -> cliManager',
        sysCapName: cliSysCap,
        sysCapSupported: cliSupported,
        api2601Ready: is2601,
        requiredPermissions: cliPerms,
        permissionGranted: cliGranted,
        statusText: cliGranted ? '已授权可用' : (!is2601 ? '系统低于 26.0.1' : (!cliSupported ? '设备无此 SysCap' : '受限权限未授权（已跳过调用）')),
        note: 'EXEC_CLI_TOOL / EXEC_PUBLIC_CLI_TOOL 为高权限受限能力；normal 签名应用不声明，仅做只读探测。'
      },
      {
        id: 'fontManager',
        title: '全局作用域字体 (fontManager)',
        apiSurface: '@kit.LocalizationKit -> fontManager',
        sysCapName: fontSysCap,
        sysCapSupported: fontSupported,
        api2601Ready: is2601,
        requiredPermissions: fontPerms,
        permissionGranted: fontGranted,
        statusText: fontGranted ? '已授权可用' : (!is2601 ? '系统低于 26.0.1' : (!fontSupported ? '设备无此 SysCap' : '受限权限未授权（已降级）')),
        note: 'UPDATE_SCOPE_FONT 为受限系统权限；应用内保留 STIX Two 数学排版与局部字体回退。'
      },
      {
        id: 'windowTopmost',
        title: '跨应用全局置顶窗口 (WINDOW_TOPMOST)',
        apiSurface: '@kit.ArkUI -> window.setWindowTopmost',
        sysCapName: winSysCap,
        sysCapSupported: winSupported,
        api2601Ready: is2601,
        requiredPermissions: winPerms,
        permissionGranted: winGranted,
        statusText: winGranted ? '已授权可用' : (!is2601 ? '系统低于 26.0.1' : '未持全局置顶 ACL，使用应用内窗口控制与焦点监听'),
        note: '已启用 26.0.1 onWindowFocusStateChange 与 keepScreenOn，避免触碰 ACL WINDOW_TOPMOST 拦截。'
      },
      {
        id: 'visibleVoiceControl',
        title: '可见即可说语音热词 (visibleVoiceControl)',
        apiSurface: '@kit.IntentsKit -> visibleVoiceControl',
        sysCapName: voiceSysCap,
        sysCapSupported: voiceSupported,
        api2601Ready: is2601,
        requiredPermissions: [],
        permissionGranted: is2601 && voiceSupported,
        statusText: (is2601 && voiceSupported) ? 'SysCap 就绪（需系统助理绑定场景）' : (!is2601 ? '系统低于 26.0.1' : '设备不支持此 AI SysCap'),
        note: 'SDK 提供 VisibleVoiceControlListener/VisibleVoiceControlCallback 类型契约，无独立主动注册函数。'
      }
    ];
  }
}

/**
 * 复用 Web 26.0.1 白屏监听与归因回调的 AttributeModifier，低于 26.0.1 时自动空操作降级。
 */
export class WebBlankScreenModifier implements AttributeModifier<WebAttribute> {
  private readonly sourceLabel: string;
  private readonly enabled: boolean;
  private readonly onBlank?: WebBlankScreenHandler;

  constructor(sourceLabel: string, enabled: boolean, onBlank?: WebBlankScreenHandler) {
    this.sourceLabel = sourceLabel;
    this.enabled = enabled;
    this.onBlank = onBlank;
  }

  applyNormalAttribute(instance: WebAttribute): void {
    if (!this.enabled || !ImmersiveMaterialStyle.isApi2601Available()) {
      return;
    }
    instance.enableBlankScreenMonitor(true);
    instance.onMonitoredBlankScreen((info: MonitoredBlankScreenEventInfo): void => {
      const recorded = RuntimeDiagnostics.recordWebBlankScreen(this.sourceLabel, info);
      if (this.onBlank) {
        this.onBlank(recorded);
      }
    });
  }
}
