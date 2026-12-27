import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/pages/button_edit.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/keymap/apps/custom_app.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:bike_control/utils/keymap/keymap.dart';
import 'package:bike_control/utils/keymap/manager.dart';
import 'package:bike_control/widgets/controller/trigger_conflict_dialog.dart';
import 'package:bike_control/widgets/controller/controller_assignment_card.dart';
import 'package:bike_control/widgets/ui/toast.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Opens a dropdown anchored to [context] with one entry per [ButtonTrigger].
/// Tapping an entry opens the existing [ButtonEditPage] side drawer for that
/// trigger. Mirrors `keymap_explanation.dart::_openButtonEditor` but initiated
/// by a user tap on a controller button (not a physical press).
Future<void> showTriggerAssignmentPopup({
  required BuildContext context,
  required BaseDevice device,
  required ControllerButton button,
  required Keymap keymap,
  required VoidCallback onUpdate,
}) async {
  final trigger = await pickButtonTrigger(context, button, keymap);
  if (!context.mounted || trigger == null) return;
  await _openEditorForTrigger(
    context: context,
    device: device,
    button: button,
    keymap: keymap,
    trigger: trigger,
    onUpdate: onUpdate,
  );
}

/// Close the popup before opening an editor or assigning an accessory action.
Future<ButtonTrigger?> pickButtonTrigger(BuildContext context, ControllerButton button, Keymap keymap) {
  return showDropdown<ButtonTrigger>(
    context: context,
    consumeOutsideTaps: true,
    margin: const EdgeInsets.all(12),
    builder: (overlay) => buildTriggerAssignmentMenu(
      button: button,
      keymap: keymap,
      onPick: (trigger) => closeOverlay(overlay, trigger),
    ),
  ).future;
}

Widget buildTriggerAssignmentMenu({
  required ControllerButton button,
  required Keymap keymap,
  required ValueChanged<ButtonTrigger> onPick,
}) {
  return SizedBox(
    width: 356,
    child: ControllerAssignmentCard(
      button: button,
      keymap: keymap,
      onEdit: (_, trigger) => onPick(trigger),
    ),
  );
}

Future<void> _openEditorForTrigger({
  required BuildContext context,
  required BaseDevice device,
  required ControllerButton button,
  required Keymap keymap,
  required ButtonTrigger trigger,
  required VoidCallback onUpdate,
}) async {
  Keymap selectedKeymap = keymap;
  if (core.actionHandler.supportedApp is! CustomApp) {
    final currentProfile = core.actionHandler.supportedApp!.name;
    final newName = await KeymapManager().duplicate(
      context,
      currentProfile,
      skipName: '$currentProfile (Copy)',
    );
    if (!context.mounted) return;
    if (newName == null) return;
    buildToast(title: context.i18n.createdNewCustomProfile(newName));
    selectedKeymap = core.actionHandler.supportedApp!.keymap;
  }

  final currentKeyPair = selectedKeymap.getKeyPair(button, trigger: trigger);
  final hasAction = currentKeyPair != null && !currentKeyPair.hasNoAction;
  final isPro = IAPManager.instance.hasActiveSubscription;
  final hasOtherAssignedTrigger = hasActiveTriggerOtherThan(selectedKeymap, button, trigger);
  bool clearOtherTriggers = false;

  if (!isPro && !hasAction && hasOtherAssignedTrigger) {
    final resolution = await showTriggerConflictDialog(
      context,
      trigger,
      removes: actionsRemovedByReplacing(selectedKeymap, button, trigger),
    );
    if (!context.mounted || resolution == null) return;

    if (resolution == TriggerConflictResolution.goPro) {
      await IAPManager.instance.purchaseSubscription(context);
      if (!context.mounted || !IAPManager.instance.hasActiveSubscription) return;
    } else if (resolution == TriggerConflictResolution.replaceOtherTriggers) {
      clearOtherTriggers = true;
    }
  }

  if (clearOtherTriggers) {
    clearOtherTriggerAssignments(selectedKeymap, button, trigger);
    selectedKeymap.signalUpdate();
  }

  final keyPair = selectedKeymap.getOrCreateKeyPair(button, trigger: trigger);
  await openActionPicker(
    context: context,
    builder: (c) => ButtonEditPage(
      device: device,
      keyPair: keyPair,
      keymap: selectedKeymap,
      trigger: trigger,
      onUpdate: () {
        selectedKeymap.signalUpdate();
        if (core.actionHandler.supportedApp is CustomApp) {
          core.settings.setKeyMap(core.actionHandler.supportedApp!);
        }
        onUpdate();
      },
    ),
  );
  if (core.actionHandler.supportedApp is CustomApp) {
    core.settings.setKeyMap(core.actionHandler.supportedApp!);
  }
  onUpdate();
}
