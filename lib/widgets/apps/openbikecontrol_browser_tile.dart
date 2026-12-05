import 'package:bike_control/main.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/widgets/ui/connection_method.dart';
import 'package:bike_control/widgets/ui/toast.dart';
import 'package:dartx/dartx.dart';
import 'package:prop/prop.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:url_launcher/url_launcher_string.dart';

/// OpenBikeControl for a browser trainer app (Grimpa) on this computer,
/// through the BikeControl browser extension — see
/// [OpenBikeControlBrowserEmulator].
class OpenBikeControlBrowserTile extends StatelessWidget {
  final bool small;
  const OpenBikeControlBrowserTile({super.key, required this.small});

  /// Where riders get the extension: the unpacked folder until the store
  /// listings exist.
  static const extensionUrl = 'https://github.com/OpenBikeControl/bikecontrol/tree/main/browser_extension';

  @override
  Widget build(BuildContext context) {
    final appName = shownTrainerAppName(core.settings.getTrainerApp()?.name ?? '');
    return ValueListenableBuilder(
      valueListenable: core.obpBrowserEmulator.isStarted,
      builder: (context, isStarted, _) => ValueListenableBuilder(
        valueListenable: core.obpBrowserEmulator.connectedApp,
        builder: (context, app, _) => ConnectionMethod(
          small: small,
          trainerConnection: core.obpBrowserEmulator,
          isRecommended: true,
          supportLevel: core.settings.getTrainerApp()?.supportLevel(AppConnectionMethod.obpBle),
          supportedActions: app?.supportedActions,
          isEnabled: core.settings.getObpBrowserEnabled(),
          title: context.i18n.connectUsingBrowserExtension,
          description: app != null
              ? context.i18n.connectedTo(
                  '${app.appId}:\n${app.supportedActions.joinToString(transform: (s) => s.title)}',
                )
              : isStarted
              ? context.i18n.chooseBikeControlInBrowser(appName)
              : context.i18n.letsAppConnectViaBrowserExtension(appName),
          requirements: const [],
          instructionLink: 'INSTRUCTIONS_BROWSER_EXTENSION.md',
          additionalChild: Align(
            alignment: Alignment.centerLeft,
            child: Button.ghost(
              onPressed: () => launchUrlString(extensionUrl, mode: LaunchMode.externalApplication),
              leading: const Icon(LucideIcons.puzzle),
              child: Text(context.i18n.getBrowserExtension),
            ),
          ),
          onChange: (value) async {
            await core.settings.setObpBrowserEnabled(value);
            if (!value) {
              await core.obpBrowserEmulator.stopServer();
              return;
            }
            try {
              await core.obpBrowserEmulator.startServer();
            } catch (e, s) {
              recordError(e, s, context: 'OBP browser emulator');
              await core.settings.setObpBrowserEnabled(false);
              buildToast(level: LogLevel.LOGLEVEL_WARNING, title: '$e');
            }
          },
        ),
      ),
    );
  }
}
