import { CustomTheme, DialogBaseController, DialogPresenter, LengthMetrics, dialog, promptAction, uiMaterial } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hdsMaterial } from '@kit.UIDesignKit';
import { formatApiVersionLabel, hexWithAlpha, normalizeHexColor } from './ImmersiveUtils';
import { PaletteTokens } from './ThemeManager';

export interface ConfirmDialogActionConfig {
  title: string;
  message: string;
  cancelLabel?: string;
  confirmLabel: string;
  destructive?: boolean;
  immersiveEnabled: boolean;
  onConfirm: () => void;
  onCancel?: () => void;
}

export class ImmersiveMaterialStyle {
  private static api26Cache: boolean | undefined = undefined;
  private static api2601Cache: boolean | undefined = undefined;
  private static supportedCache: boolean | undefined = undefined;
  private static hdsImmersiveCache: boolean | undefined = undefined;
  private static ultraThinCache: Map<string, uiMaterial.ImmersiveMaterial> =
    new Map<string, uiMaterial.ImmersiveMaterial>();
  private static thinCache: Map<string, uiMaterial.ImmersiveMaterial> =
    new Map<string, uiMaterial.ImmersiveMaterial>();
  private static thickCache?: uiMaterial.ImmersiveMaterial = undefined;
  private static ultraThickCache?: uiMaterial.ImmersiveMaterial = undefined;

  static isApi26Available(): boolean {
    if (ImmersiveMaterialStyle.api26Cache === undefined) {
      let ok = false;
      try {
        if (typeof deviceInfo.apiAvailable === 'function') {
          ok = deviceInfo.apiAvailable('26.0.0');
        } else {
          ok = deviceInfo.sdkApiVersion >= 26;
        }
      } catch (_) {
        ok = false;
      }
      ImmersiveMaterialStyle.api26Cache = ok;
    }
    return ImmersiveMaterialStyle.api26Cache;
  }

  static isApi2601Available(): boolean {
    if (ImmersiveMaterialStyle.api2601Cache === undefined) {
      let ok = false;
      try {
        if (typeof deviceInfo.apiAvailable === 'function') {
          ok = deviceInfo.apiAvailable('26.0.1');
        } else {
          ok = deviceInfo.sdkApiVersion > 26 ||
            (deviceInfo.sdkApiVersion === 26 &&
              (deviceInfo.sdkMinorApiVersion > 0 || deviceInfo.sdkPatchApiVersion >= 1));
        }
      } catch (_) {
        ok = false;
      }
      ImmersiveMaterialStyle.api2601Cache = ok;
    }
    return ImmersiveMaterialStyle.api2601Cache;
  }

  static runtimeApiVersionLabel(): string {
    try {
      const major = deviceInfo.sdkApiVersion;
      if (major >= 26) {
        return formatApiVersionLabel(major, deviceInfo.sdkMinorApiVersion, deviceInfo.sdkPatchApiVersion);
      }
      return formatApiVersionLabel(major);
    } catch (_) {
      return 'API 26.0.x';
    }
  }

  static isSupported(): boolean {
    if (ImmersiveMaterialStyle.supportedCache === undefined) {
      if (!ImmersiveMaterialStyle.isApi26Available()) {
        ImmersiveMaterialStyle.supportedCache = false;
      } else {
        try {
          ImmersiveMaterialStyle.supportedCache = uiMaterial.isImmersiveMaterialSupported();
        } catch (_) {
          ImmersiveMaterialStyle.supportedCache = false;
        }
      }
    }
    return ImmersiveMaterialStyle.supportedCache;
  }

  static hasHdsImmersive(): boolean {
    if (ImmersiveMaterialStyle.hdsImmersiveCache === undefined) {
      try {
        const types: Array<hdsMaterial.MaterialType> = hdsMaterial.getSystemMaterialTypes();
        ImmersiveMaterialStyle.hdsImmersiveCache = types.indexOf(hdsMaterial.MaterialType.IMMERSIVE) >= 0;
      } catch (_) {
        ImmersiveMaterialStyle.hdsImmersiveCache = false;
      }
    }
    return ImmersiveMaterialStyle.hdsImmersiveCache;
  }

  static isActive(enabled: boolean): boolean {
    return enabled && ImmersiveMaterialStyle.isSupported();
  }

  static capabilitySummary(): string {
    if (!ImmersiveMaterialStyle.isApi26Available()) {
      const hdsTag = ImmersiveMaterialStyle.hasHdsImmersive() ? '（支持 HDS 23+）' : '';
      return `当前运行 API < 26.0.0${hdsTag}，已自动启用标准清晰模糊降级`;
    }
    if (!ImmersiveMaterialStyle.isSupported()) {
      return '当前设备不支持 ImmersiveMaterial，已使用标准主题实体背景';
    }
    try {
      const lvl = uiMaterial.getGlobalMaterialLevel();
      const info = uiMaterial.getMaterialInfo();
      const tier = lvl === uiMaterial.MaterialLevel.EXQUISITE
        ? '高算力(EXQUISITE)'
        : (lvl === uiMaterial.MaterialLevel.GENTLE ? '中算力(GENTLE)' : '低算力自适应(SMOOTH)');
      const stateLabel = info.state === uiMaterial.MaterialState.ENABLE
        ? 'ENABLE'
        : (info.state === uiMaterial.MaterialState.DISABLE ? 'DISABLE' : 'DEFAULT');
      return `${ImmersiveMaterialStyle.runtimeApiVersionLabel()} · ${tier} · 状态 ${stateLabel}`;
    } catch (_) {
      return `${ImmersiveMaterialStyle.runtimeApiVersionLabel()} 沉浸光感已就绪`;
    }
  }

  private static thickMaterial(): uiMaterial.ImmersiveMaterial {
    if (!ImmersiveMaterialStyle.thickCache) {
      ImmersiveMaterialStyle.thickCache = new uiMaterial.ImmersiveMaterial({
        style: uiMaterial.ImmersiveStyle.THICK,
        applyShadow: true
      });
    }
    return ImmersiveMaterialStyle.thickCache;
  }

  private static ultraThickMaterial(): uiMaterial.ImmersiveMaterial {
    if (!ImmersiveMaterialStyle.ultraThickCache) {
      ImmersiveMaterialStyle.ultraThickCache = new uiMaterial.ImmersiveMaterial({
        style: uiMaterial.ImmersiveStyle.ULTRA_THICK,
        applyShadow: true
      });
    }
    return ImmersiveMaterialStyle.ultraThickCache;
  }

  private static cachedUltraThin(
    tint: string,
    lightHex: string,
    invert: boolean,
    applyShadow: boolean = false,
    interactive: boolean = true
  ): uiMaterial.ImmersiveMaterial {
    const key = `${tint}_${lightHex}_${invert ? '1' : '0'}_${applyShadow ? '1' : '0'}_${interactive ? '1' : '0'}`;
    const existing = ImmersiveMaterialStyle.ultraThinCache.get(key);
    if (existing !== undefined) {
      return existing;
    }
    if (ImmersiveMaterialStyle.ultraThinCache.size >= 24) {
      ImmersiveMaterialStyle.ultraThinCache.clear();
    }
    const created = new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
      materialColor: tint,
      colorInvert: invert,
      interactive,
      applyShadow,
      lightEffect: { color: lightHex }
    });
    ImmersiveMaterialStyle.ultraThinCache.set(key, created);
    return created;
  }

  private static cachedThin(tint: string, lightHex: string, invert: boolean): uiMaterial.ImmersiveMaterial {
    const key = `${tint}_${lightHex}_${invert ? '1' : '0'}`;
    const existing = ImmersiveMaterialStyle.thinCache.get(key);
    if (existing !== undefined) {
      return existing;
    }
    if (ImmersiveMaterialStyle.thinCache.size >= 24) {
      ImmersiveMaterialStyle.thinCache.clear();
    }
    const created = new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.THIN,
      materialColor: tint,
      colorInvert: invert,
      interactive: false,
      applyShadow: true,
      lightEffect: { color: lightHex }
    });
    ImmersiveMaterialStyle.thinCache.set(key, created);
    return created;
  }

  static composerBackground(fallbackColor: ResourceColor, enabled: boolean): ResourceColor {
    if (ImmersiveMaterialStyle.isActive(enabled)) {
      return Color.Transparent;
    }
    return fallbackColor;
  }

  static sheetCardBackground(
    enabled: boolean,
    fallbackColor: ResourceColor = $r('app.color.panel')
  ): ResourceColor {
    if (ImmersiveMaterialStyle.isActive(enabled)) {
      return $r('sys.color.comp_background_tertiary');
    }
    return fallbackColor;
  }

  static composerMaterial(
    palette: PaletteTokens,
    isDark: boolean,
    enabled: boolean
  ): uiMaterial.Material | undefined {
    if (!ImmersiveMaterialStyle.isApi26Available()) {
      return undefined;
    }
    if (!enabled || !ImmersiveMaterialStyle.isSupported()) {
      return uiMaterial.Material.empty;
    }
    const tint = hexWithAlpha(palette.surface, isDark ? '88' : '4A');
    const lightHex = normalizeHexColor(palette.accent, '#2563EB');
    return ImmersiveMaterialStyle.cachedThin(tint, lightHex, true);
  }

  static titleButtonBackground(palette: PaletteTokens, enabled: boolean, active: boolean = false): ResourceColor {
    if (ImmersiveMaterialStyle.isActive(enabled)) {
      return Color.Transparent;
    }
    return active ? palette.tint : palette.surface;
  }

  static titleButtonMaterial(
    palette: PaletteTokens,
    isDark: boolean,
    enabled: boolean,
    active: boolean = false
  ): uiMaterial.Material | undefined {
    if (!ImmersiveMaterialStyle.isApi26Available()) {
      return undefined;
    }
    if (!enabled || !ImmersiveMaterialStyle.isSupported()) {
      return uiMaterial.Material.empty;
    }
    const baseHex = active ? palette.accent : palette.surface;
    const tint = hexWithAlpha(baseHex, active ? (isDark ? 'B0' : '42') : (isDark ? '96' : '58'));
    const lightHex = normalizeHexColor(palette.accent, '#2563EB');
    return ImmersiveMaterialStyle.cachedUltraThin(tint, lightHex, !active);
  }

  static titlePillMaterial(
    palette: PaletteTokens,
    isDark: boolean,
    enabled: boolean
  ): uiMaterial.Material | undefined {
    if (!ImmersiveMaterialStyle.isApi26Available()) {
      return undefined;
    }
    if (!enabled || !ImmersiveMaterialStyle.isSupported()) {
      return uiMaterial.Material.empty;
    }
    const tint = hexWithAlpha(palette.surface, isDark ? '8C' : '52');
    const lightHex = normalizeHexColor(palette.accent, '#2563EB');
    return ImmersiveMaterialStyle.cachedUltraThin(tint, lightHex, true);
  }

  static controlMaterial(enabled: boolean): uiMaterial.Material | undefined {
    if (!ImmersiveMaterialStyle.isApi26Available()) {
      return undefined;
    }
    if (!enabled || !ImmersiveMaterialStyle.isSupported()) {
      return uiMaterial.Material.empty;
    }
    return undefined;
  }

  static selectMenuMaterial(enabled: boolean): uiMaterial.Material | undefined {
    if (!ImmersiveMaterialStyle.isApi26Available()) {
      return undefined;
    }
    if (!enabled || !ImmersiveMaterialStyle.isSupported()) {
      return uiMaterial.Material.empty;
    }
    return ImmersiveMaterialStyle.thickMaterial();
  }

  static alertDialogMaterial(enabled: boolean): uiMaterial.Material | undefined {
    if (!ImmersiveMaterialStyle.isApi26Available()) {
      return undefined;
    }
    if (!enabled || !ImmersiveMaterialStyle.isSupported()) {
      return uiMaterial.Material.empty;
    }
    return ImmersiveMaterialStyle.ultraThickMaterial();
  }

  static headerActionBackground(
    surfaceHex: string,
    tintHex: string,
    enabled: boolean,
    active: boolean = false
  ): ResourceColor {
    if (ImmersiveMaterialStyle.isActive(enabled)) {
      return Color.Transparent;
    }
    return active ? normalizeHexColor(tintHex, '#DCE1FF') : normalizeHexColor(surfaceHex, '#FFFFFF');
  }

  static headerActionMaterial(
    surfaceHex: string,
    accentHex: string,
    isDark: boolean,
    enabled: boolean,
    active: boolean = false
  ): uiMaterial.Material | undefined {
    if (!ImmersiveMaterialStyle.isApi26Available()) {
      return undefined;
    }
    if (!enabled || !ImmersiveMaterialStyle.isSupported()) {
      return uiMaterial.Material.empty;
    }
    const baseHex = active ? normalizeHexColor(accentHex, '#4D5C92') : normalizeHexColor(surfaceHex, '#FFFFFF');
    const tint = hexWithAlpha(baseHex, active ? (isDark ? 'B0' : '42') : (isDark ? '96' : '58'));
    const lightHex = normalizeHexColor(accentHex, '#4D5C92');
    return ImmersiveMaterialStyle.cachedUltraThin(tint, lightHex, !active);
  }

  static titleCapsuleMaterial(
    surfaceHex: string,
    accentHex: string,
    isDark: boolean,
    enabled: boolean
  ): uiMaterial.Material | undefined {
    if (!ImmersiveMaterialStyle.isApi26Available()) {
      return undefined;
    }
    if (!enabled || !ImmersiveMaterialStyle.isSupported()) {
      return uiMaterial.Material.empty;
    }
    const tint = hexWithAlpha(normalizeHexColor(surfaceHex, '#FFFFFF'), isDark ? '8C' : '52');
    const lightHex = normalizeHexColor(accentHex, '#4D5C92');
    return ImmersiveMaterialStyle.cachedUltraThin(tint, lightHex, true, true, false);
  }

  static menuOptions(enabled: boolean): MenuOptions {
    if (ImmersiveMaterialStyle.isActive(enabled)) {
      return {
        systemMaterial: ImmersiveMaterialStyle.thickMaterial()
      };
    }
    if (ImmersiveMaterialStyle.isApi26Available() && !enabled) {
      return {
        systemMaterial: uiMaterial.Material.empty
      };
    }
    return {};
  }

  static toastOptions(message: string, enabled: boolean): promptAction.ShowToastOptions {
    if (ImmersiveMaterialStyle.isActive(enabled)) {
      return {
        message,
        systemMaterial: ImmersiveMaterialStyle.thickMaterial()
      };
    }
    if (ImmersiveMaterialStyle.isApi26Available() && !enabled) {
      return {
        message,
        systemMaterial: uiMaterial.Material.empty
      };
    }
    return { message };
  }

  static sheetOptions(
    enabled: boolean,
    pageHex: string,
    titleText: string,
    onDisappear: () => void,
    fitContent: boolean = false
  ): SheetOptions {
    const titleObj: SheetTitleOptions = { title: titleText };
    if (ImmersiveMaterialStyle.isActive(enabled)) {
      if (fitContent) {
        return ImmersiveMaterialStyle.applyApi2601SheetPolish({
          height: SheetSize.FIT_CONTENT,
          dragBar: true,
          showClose: true,
          title: titleObj,
          systemMaterial: ImmersiveMaterialStyle.ultraThickMaterial(),
          onDisappear
        }, true);
      }
      return ImmersiveMaterialStyle.applyApi2601SheetPolish({
        height: SheetSize.MEDIUM,
        detents: [SheetSize.MEDIUM, SheetSize.LARGE],
        dragBar: true,
        showClose: true,
        title: titleObj,
        systemMaterial: ImmersiveMaterialStyle.ultraThickMaterial(),
        onDisappear
      }, true);
    }
    const inactiveMaterial = (ImmersiveMaterialStyle.isApi26Available() && !enabled)
      ? uiMaterial.Material.empty
      : undefined;
    if (fitContent) {
      return ImmersiveMaterialStyle.applyApi2601SheetPolish({
        height: SheetSize.FIT_CONTENT,
        dragBar: true,
        showClose: true,
        title: titleObj,
        backgroundColor: normalizeHexColor(pageHex, '#F6F8FB'),
        blurStyle: BlurStyle.COMPONENT_ULTRA_THICK,
        systemMaterial: inactiveMaterial,
        onDisappear
      }, true);
    }
    const fallbackOpts: SheetOptions = {
      height: SheetSize.MEDIUM,
      detents: [SheetSize.MEDIUM, SheetSize.LARGE],
      dragBar: true,
      showClose: true,
      title: titleObj,
      backgroundColor: normalizeHexColor(pageHex, '#F6F8FB'),
      blurStyle: BlurStyle.COMPONENT_ULTRA_THICK,
      systemMaterial: inactiveMaterial,
      onDisappear
    };
    return ImmersiveMaterialStyle.applyApi2601SheetPolish(fallbackOpts, true);
  }

  static chatListSheetOptions(enabled: boolean, pageHex: string, onDisappear: () => void): SheetOptions {
    const options: SheetOptions = {
      height: '65%',
      detents: ['65%', SheetSize.LARGE],
      scrollSizeMode: ScrollSizeMode.CONTINUOUS,
      keyboardAvoidMode: SheetKeyboardAvoidMode.TRANSLATE_AND_RESIZE,
      dragBar: true,
      enableFloatingDragBar: true,
      showClose: false,
      onDisappear
    };
    if (ImmersiveMaterialStyle.isActive(enabled)) {
      options.systemMaterial = ImmersiveMaterialStyle.ultraThickMaterial();
    } else {
      options.backgroundColor = normalizeHexColor(pageHex, '#F6F8FB');
      if (ImmersiveMaterialStyle.isApi26Available() && !enabled) {
        options.systemMaterial = uiMaterial.Material.empty;
      }
    }
    return ImmersiveMaterialStyle.applyApi2601SheetPolish(options, false);
  }

  static actionSheetOptions(
    enabled: boolean,
    pageHex: string,
    onDisappear: () => void
  ): SheetOptions {
    if (ImmersiveMaterialStyle.isActive(enabled)) {
      return ImmersiveMaterialStyle.applyApi2601SheetPolish({
        height: SheetSize.FIT_CONTENT,
        dragBar: true,
        showClose: false,
        systemMaterial: ImmersiveMaterialStyle.ultraThickMaterial(),
        onDisappear
      }, false);
    }
    return ImmersiveMaterialStyle.applyApi2601SheetPolish({
      height: SheetSize.FIT_CONTENT,
      dragBar: true,
      showClose: false,
      backgroundColor: normalizeHexColor(pageHex, '#FFFFFF'),
      blurStyle: BlurStyle.COMPONENT_ULTRA_THICK,
      systemMaterial: (ImmersiveMaterialStyle.isApi26Available() && !enabled)
        ? uiMaterial.Material.empty
        : undefined,
      onDisappear
    }, false);
  }

  static addProviderSheetOptions(
    enabled: boolean,
    canvasHex: string,
    onDisappear: () => void
  ): SheetOptions {
    const options: SheetOptions = {
      height: '85%',
      detents: ['85%', SheetSize.LARGE],
      scrollSizeMode: ScrollSizeMode.CONTINUOUS,
      keyboardAvoidMode: SheetKeyboardAvoidMode.TRANSLATE_AND_RESIZE,
      dragBar: true,
      showClose: false,
      onDisappear
    };
    if (ImmersiveMaterialStyle.isActive(enabled)) {
      options.systemMaterial = ImmersiveMaterialStyle.ultraThickMaterial();
    } else {
      options.backgroundColor = normalizeHexColor(canvasHex, '#F7F7F7');
      if (ImmersiveMaterialStyle.isApi26Available() && !enabled) {
        options.systemMaterial = uiMaterial.Material.empty;
      }
    }
    return ImmersiveMaterialStyle.applyApi2601SheetPolish(options, false);
  }

  static detailSheetOptions(enabled: boolean, pageHex: string, onDisappear: () => void): SheetOptions {
    if (ImmersiveMaterialStyle.isActive(enabled)) {
      return ImmersiveMaterialStyle.applyApi2601SheetPolish({
        height: SheetSize.FIT_CONTENT,
        dragBar: true,
        showClose: false,
        systemMaterial: ImmersiveMaterialStyle.ultraThickMaterial(),
        onDisappear
      }, false);
    }
    return ImmersiveMaterialStyle.applyApi2601SheetPolish({
      height: SheetSize.FIT_CONTENT,
      dragBar: true,
      showClose: false,
      backgroundColor: normalizeHexColor(pageHex, '#F6F8FB'),
      blurStyle: BlurStyle.COMPONENT_ULTRA_THICK,
      systemMaterial: (ImmersiveMaterialStyle.isApi26Available() && !enabled)
        ? uiMaterial.Material.empty
        : undefined,
      onDisappear
    }, false);
  }

  static unifiedBackupSheetOptions(
    enabled: boolean,
    detents: [SheetSize | Length, (SheetSize | Length)?, (SheetSize | Length)?],
    onDisappear: () => void
  ): SheetOptions {
    if (ImmersiveMaterialStyle.isActive(enabled)) {
      return ImmersiveMaterialStyle.applyApi2601SheetPolish({
        detents,
        preferType: SheetType.BOTTOM,
        showClose: false,
        systemMaterial: ImmersiveMaterialStyle.ultraThickMaterial(),
        onDisappear
      }, false);
    }
    return ImmersiveMaterialStyle.applyApi2601SheetPolish({
      detents,
      preferType: SheetType.BOTTOM,
      showClose: false,
      backgroundColor: Color.Transparent,
      blurStyle: BlurStyle.COMPONENT_ULTRA_THICK,
      systemMaterial: (ImmersiveMaterialStyle.isApi26Available() && !enabled)
        ? uiMaterial.Material.empty
        : undefined,
      onDisappear
    }, false);
  }

  private static applyApi2601SheetPolish(options: SheetOptions, hasTitle: boolean): SheetOptions {
    if (ImmersiveMaterialStyle.isApi2601Available()) {
      if (hasTitle) {
        options.titleBarHoverMode = SheetTitleBarHoverMode.STANDARD;
      }
      options.scrollBarState = BarState.Auto;
    }
    return options;
  }

  static presentConfirmDialog(uiCtx: UIContext, cfg: ConfirmDialogActionConfig): void {
    const cancelText = cfg.cancelLabel || '取消';
    const mat = ImmersiveMaterialStyle.alertDialogMaterial(cfg.immersiveEnabled);
    if (ImmersiveMaterialStyle.isApi2601Available()) {
      try {
        const ctrl = new DialogBaseController();
        const confirmBtn: dialog.DialogButton = {
          value: cfg.confirmLabel,
          style: cfg.destructive ? DialogButtonStyle.DEFAULT : DialogButtonStyle.HIGHLIGHT,
          primary: !cfg.destructive,
          action: (): void => {
            ctrl.close();
            cfg.onConfirm();
          }
        };
        if (cfg.destructive) {
          confirmBtn.fontColor = '#D93838';
        }
        const cancelBtn: dialog.DialogButton = {
          value: cancelText,
          style: DialogButtonStyle.DEFAULT,
          action: (): void => {
            ctrl.close();
            if (cfg.onCancel) {
              cfg.onCancel();
            }
          }
        };
        const opts: dialog.DialogStyleOptions = {
          controller: ctrl,
          title: cfg.title,
          message: { content: cfg.message },
          systemMaterial: mat,
          buttons: [cancelBtn, confirmBtn]
        };
        const presenter: DialogPresenter = uiCtx.getDialogPresenter();
        presenter.present(opts).catch(() => {});
        return;
      } catch (_) {
      }
    }
    const secondaryBtn: AlertDialogButtonOptions = {
      value: cfg.confirmLabel,
      action: cfg.onConfirm
    };
    if (cfg.destructive) {
      secondaryBtn.fontColor = '#D93838';
    }
    uiCtx.showAlertDialog({
      title: cfg.title,
      message: cfg.message,
      systemMaterial: mat,
      primaryButton: {
        value: cancelText,
        action: (): void => {
          if (cfg.onCancel) {
            cfg.onCancel();
          }
        }
      },
      secondaryButton: secondaryBtn
    });
  }

  static pageTheme(pageHex: string): CustomTheme {
    return {
      colors: {
        compBackgroundGray: normalizeHexColor(pageHex, '#F6F8FB')
      }
    };
  }

  static titleBarOptions(enabled: boolean, scrollUnderTitle: boolean): NavigationTitleOptions {
    if (!ImmersiveMaterialStyle.isApi26Available()) {
      return {
        barStyle: BarStyle.STACK,
        backgroundColor: Color.Transparent,
        backgroundBlurStyle: scrollUnderTitle ? BlurStyle.COMPONENT_THICK : BlurStyle.NONE
      };
    }
    const useScrollEffect = enabled && scrollUnderTitle && ImmersiveMaterialStyle.isSupported();
    return {
      barStyle: BarStyle.STACK,
      backgroundColor: Color.Transparent,
      scrollEffectOptions: useScrollEffect
        ? {
            scrollEffectType: ScrollEffectType.GRADUAL_BLUR,
            blurEffectiveStartOffset: LengthMetrics.vp(0),
            blurEffectiveEndOffset: LengthMetrics.vp(8)
          }
        : undefined,
      systemMaterial: useScrollEffect ? undefined : uiMaterial.Material.empty
    };
  }
}
