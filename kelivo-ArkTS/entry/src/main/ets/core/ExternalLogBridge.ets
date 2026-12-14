import { hiAppEvent, hilog } from '@kit.PerformanceAnalysisKit';

const DIAG_DOMAIN = 0x0A26;
const DIAG_TAG = 'RuntimeDiag';

type CapacityCallback = (fileCount: number) => void;

class KelivoExternalLogManager extends hiAppEvent.ExternalLogManager {
  private readonly onNotice: CapacityCallback;

  constructor(onNotice: CapacityCallback) {
    super();
    this.onNotice = onNotice;
  }

  onCapacityReached(container: hiAppEvent.ExternalLogContainer): void {
    try {
      const logCount = container.getLogNumber();
      this.onNotice(logCount);
      hilog.warn(DIAG_DOMAIN, DIAG_TAG, 'HiAppEvent external log capacity reached: %{public}d files', logCount);
    } catch (_) {
    }
  }
}

export function registerKelivoExternalLogManager(onNotice: CapacityCallback): boolean {
  if (hiAppEvent.isExternalLogManagerRegistered()) {
    return true;
  }
  hiAppEvent.registerExternalLogManager(new KelivoExternalLogManager(onNotice));
  return hiAppEvent.isExternalLogManagerRegistered();
}
