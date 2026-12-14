import { DialogBaseController, DialogPresenter, dialog, uiMaterial } from '@kit.ArkUI';
import { ConfirmDialogActionConfig } from './ImmersiveMaterialStyle';

export function presentApi2601ConfirmDialog(
  uiCtx: UIContext,
  cfg: ConfirmDialogActionConfig,
  mat: uiMaterial.Material | undefined,
  fallback: () => void
): void {
  const cancelText = cfg.cancelLabel || '取消';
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
    presenter.present(opts).catch(() => {
      fallback();
    });
  } catch (_) {
    fallback();
  }
}
