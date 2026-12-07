import 'package:bike_control/bluetooth/devices/openbikecontrol/obc_browser_emulator.dart';
import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/safari_extension.dart';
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

  /// Where riders get the extension: the Chrome Web Store listing, which
  /// Edge, Brave and Opera install from too. Safari's ships inside the macOS app.
  static const extensionUrl = 'https://chromewebstore.google.com/detail/bikecontrol/hfhgbhffhhalfekdonaiillmnjiaochn';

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
          additionalChild: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (SafariExtension.isAvailable) const SafariExtensionButton(),
              Button.ghost(
                onPressed: () => launchUrlString(extensionUrl, mode: LaunchMode.externalApplication),
                leading: const Icon(LucideIcons.puzzle),
                child: Text(context.i18n.getBrowserExtension),
              ),
            ],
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
              buildToast(
                level: LogLevel.LOGLEVEL_WARNING,
                title: OpenBikeControlBrowserEmulator.startErrorMessage(AppLocalizations.current, e),
              );
            }
          },
        ),
      ),
    );
  }
}

/// macOS: the Safari extension ships inside the app; Safari turns it on in
/// its own settings. Shows whether it is on, and opens those settings if not.
class SafariExtensionButton extends StatefulWidget {
  const SafariExtensionButton({super.key});

  @override
  State<SafariExtensionButton> createState() => _SafariExtensionButtonState();
}

class _SafariExtensionButtonState extends State<SafariExtensionButton> with WidgetsBindingObserver {
  bool? _enabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from Safari's settings: the rider may have turned it on there.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final enabled = await SafariExtension.isEnabled();
    if (mounted) setState(() => _enabled = enabled);
  }

  @override
  Widget build(BuildContext context) {
    if (_enabled == null) return const SizedBox.shrink();
    if (_enabled!) {
      return Button.ghost(
        onPressed: SafariExtension.openSettings,
        leading: const Icon(LucideIcons.circleCheck),
        child: Text(context.i18n.safariExtensionIsOn),
      );
    }
    return Button.ghost(
      onPressed: SafariExtension.openSettings,
      leading: const Icon(LucideIcons.compass),
      child: Text(context.i18n.turnOnSafariExtension),
    );
  }
}
