import 'dart:async';

import 'package:bike_control/pages/help_assistant/help_assistant_page.dart';
import 'package:bike_control/pages/help_assistant/assistant_mark.dart';
import 'package:bike_control/widgets/ui/bk_bottom_sheet.dart';
import 'package:bike_control/widgets/ui/app_theme.dart';
import 'package:bike_control/pages/onboarding/widgets/onboarding_theme.dart';
import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/pages/markdown.dart';
import 'package:bike_control/pages/onboarding/onboarding_app_guides.dart';
import 'package:bike_control/pages/onboarding/onboarding_models.dart';
import 'package:bike_control/pages/network_troubleshooting_page.dart';
import 'package:bike_control/pages/support_chat/support_chat_page.dart';
import 'package:bike_control/services/telemetry_snapshot.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/keymap/apps/supported_app.dart';
import 'package:bike_control/utils/help_article.dart';
import 'package:bike_control/utils/i18n_extension.dart';
import 'package:bike_control/widgets/guided_operation_sheet.dart';
import 'package:bike_control/widgets/menu.dart' show debugText;
import 'package:bike_control/widgets/ui/bk_touch_target.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:url_launcher/url_launcher_string.dart';

/// What the help sheet answers first. The wizard asks about its current
/// step ([onboardingHelpTopicFor]); the home screen's cards ask about the part
/// that needs help.
enum OnboardingHelpTopic { app, controller, trainer, connection }

OnboardingHelpTopic onboardingHelpTopicFor(OnboardingStep step) => switch (step) {
  OnboardingStep.app => OnboardingHelpTopic.app,
  OnboardingStep.gear => OnboardingHelpTopic.controller,
  OnboardingStep.ride => OnboardingHelpTopic.connection,
};

({String title, String body}) _topicHelp(BuildContext context, OnboardingHelpTopic topic) => switch (topic) {
  OnboardingHelpTopic.app => (title: context.i18n.onboardingHelpAppTitle, body: context.i18n.onboardingHelpAppBody),
  OnboardingHelpTopic.controller => (
    title: context.i18n.onboardingHelpControllerTitle,
    body: context.i18n.onboardingHelpControllerBody,
  ),
  OnboardingHelpTopic.trainer => (title: context.i18n.onboardingHelpVsTitle, body: context.i18n.onboardingHelpVsBody),
  OnboardingHelpTopic.connection => (
    title: context.i18n.onboardingHelpConnectionTitle,
    body: context.i18n.onboardingHelpConnectionBody,
  ),
};

Widget onboardingHelpSheetBody(
  BuildContext context, {
  required OnboardingHelpTopic topic,
  required VoidCallback onClose,
}) {
  final h = _topicHelp(context, topic);
  final reduceMotion = MediaQuery.of(context).disableAnimations;
  final article = helpArticleFor(
    context,
    controller: core.connection.controllerDevices.where((d) => d.isConnected).firstOrNull,
    app: core.settings.getTrainerApp(),
  );
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      StageBadge(
        icon: LucideIcons.lifeBuoy,
        tone: onboardingAccent(context),
        wash: onboardingAccent(context).withValues(alpha: 0.1),
        reduceMotion: reduceMotion,
      ),
      Gap(14),
      Text(context.i18n.onboardingHelpSheetTitle).h4,
      Gap(6),
      Text(context.i18n.onboardingHelpSheetIntro).small.muted,
      Gap(14),
      // Contextual answer for the current step
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          border: Border.all(color: onboardingAccent(context), width: 1.5),
          borderRadius: BorderRadius.circular(12),
          color: onboardingAccent(context).withValues(alpha: 0.06),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text(h.title).small.semiBold, Gap(4), Text(h.body).xSmall.muted],
        ),
      ),
      Gap(12),
      // The assistant first: it sees this rider's setup and answers now —
      // while it is switched on server side.
      if (core.helpAssistantAvailability.available.value)
        _channel(
          context,
          key: const ValueKey('onboarding-help-ask-assistant'),
          icon: AssistantMark.glyph,
          mark: const AssistantMark(),
          title: context.i18n.helpAssistantEntryTitle,
          external: false,
          onTap: () {
            // Dismiss the sheet first, as for the support chat; synchronous,
            // so `context` is still mounted for the push.
            onClose();
            unawaited(
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const HelpAssistantPage(entryPoint: 'onboarding_help')),
              ),
            );
          },
        ),
      _channel(
        context,
        icon: LucideIcons.bookOpen,
        title: context.i18n.onboardingHelpGuides,
        onTap: () => launchUrlString(
          onboardingGuideFor(context, core.settings.getTrainerApp() ?? SupportedApp.supportedApps.first).guideUrl ??
              'https://bikecontrol.app/',
          mode: LaunchMode.externalApplication,
        ),
      ),
      // Every controller + trainer-app combo has its own page on
      // bikecontrol.app (use-<controller>-with-<app>/ — see the sitemap);
      // the bundled markdown is only the fallback when no combo resolves.
      _channel(
        context,
        icon: LucideIcons.wrench,
        title: article != null ? article.label : context.i18n.onboardingHelpTroubleshooting,
        onTap: () {
          if (article != null) {
            launchUrlString(article.url, mode: LaunchMode.externalApplication);
          } else {
            onClose();
            openDrawer(
              context: context,
              position: OverlayPosition.bottom,
              builder: (c) => MarkdownPage(assetPath: 'TROUBLESHOOTING.md'),
            );
          }
        },
      ),
      // Network is the one connection method with its own guided fix-it flow
      // (mDNS/DirCon discovery) — offer a direct line to it right where the
      // rider is already asking for help, instead of leaving it buried behind
      // the generic troubleshooting article.
      //
      // Gated on any LAN method, not just OpenBikeControl mDNS: MyWhoosh Link
      // and Zwift/Rouvy mDNS fail to be discovered in exactly the same ways,
      // and a rider on one of those was previously offered nothing.
      if (core.logic.hasNetworkMethodEnabled)
        _channel(
          context,
          icon: LucideIcons.radioTower,
          title: context.i18n.networkTroubleshootingTitle,
          // An in-app page, like the support chat.
          external: false,
          onTap: () {
            // Dismiss the sheet first, as _openSupportChat does — the page
            // must not open underneath a still-visible sheet. Synchronous,
            // so `context` is still mounted for the push.
            onClose();
            context.push(const NetworkTroubleshootingPage());
          },
        ),
      _channel(
        context,
        icon: LucideIcons.messageCircle,
        title: context.i18n.onboardingHelpSupport,
        // The in-app support chat, not a mail client or a web page.
        external: false,
        onTap: () => _openSupportChat(context, onClose),
      ),
      Gap(16),
      Align(
        alignment: Alignment.centerRight,
        child: BkTouchTarget(
          child: PrimaryButton(
            alignment: Alignment.center,
            onPressed: onClose,
            child: Text(context.i18n.onboardingHelpBackToSetup),
          ),
        ),
      ),
    ],
  );
}

/// Opens the in-app support chat exactly as `HelpButton` does
/// (lib/widgets/ui/help_button.dart) — diagnostics are gathered
/// before the sheet is dismissed and the full-screen chat page is pushed.
/// `SupportChatPage` itself handles the case where there's no authenticated
/// session, so no extra guard is needed here.
Future<void> _openSupportChat(BuildContext context, VoidCallback onClose) async {
  try {
    // Gather diagnostics in the background so the chat opens immediately; the
    // page awaits this future lazily for the preview and at send time (it
    // resolves once and is reused).
    final debugFuture = debugText();
    if (!context.mounted) return;
    onClose();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SupportChatPage(
          diagnosticPreviewFuture: debugFuture,
          telemetryBuilder: () async => TelemetrySnapshot.general(freetext: await debugText()),
        ),
      ),
    );
  } catch (e, s) {
    recordError(e, s, context: 'onboarding help sheet support chat');
  }
}

/// [external] marks a channel that leaves the app (a web page): it gets the
/// external-link mark. In-app destinations get a plain chevron.
Widget _channel(
  BuildContext context, {
  Key? key,
  required IconData icon,
  required String title,
  required VoidCallback onTap,
  bool external = true,
  Widget? mark,
}) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Button.card(
      key: key,
      onPressed: onTap,
      child: Row(
        children: [
          mark ?? Icon(icon, size: 18),
          Gap(12),
          Expanded(child: Text(title).small.semiBold),
          Icon(external ? LucideIcons.externalLink : LucideIcons.chevronRight, size: 14),
        ],
      ),
    ),
  );
}

Future<void> openOnboardingHelpSheet(BuildContext context, OnboardingHelpTopic topic) {
  return openBottomSheet<void>(
    context: context,
    builder: (sheetContext) => _sheetFrame(
      sheetContext,
      onboardingHelpSheetBody(sheetContext, topic: topic, onClose: () => closeSheet(sheetContext)),
    ),
  );
}

Widget permissionDeniedSheetBody(
  BuildContext context, {
  required VoidCallback onContinueAnyway,
  required VoidCallback onAllow,
}) {
  final reduceMotion = MediaQuery.of(context).disableAnimations;
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      StageBadge(
        icon: LucideIcons.bluetoothOff,
        tone: BkStatusColors.of(context).danger,
        wash: BkStatusColors.of(context).dangerWash,
        reduceMotion: reduceMotion,
      ),
      Gap(14),
      Text(context.i18n.onboardingPermissionDeniedTitle).h4,
      Gap(8),
      Text(context.i18n.onboardingPermissionDeniedBody).small.muted,
      Gap(18),
      Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          BkTouchTarget(
            child: GhostButton(
              alignment: Alignment.center,
              onPressed: onContinueAnyway,
              child: Text(context.i18n.onboardingContinueAnyway),
            ),
          ),
          Gap(10),
          BkTouchTarget(
            child: PrimaryButton(
              alignment: Alignment.center,
              onPressed: onAllow,
              child: Text(context.i18n.onboardingAllowBluetooth),
            ),
          ),
        ],
      ),
    ],
  );
}

/// Resolves `true` = "continue anyway", `false` = "allow Bluetooth" (retry),
/// `null` = dismissed (tapped the barrier / system back).
///
/// `openSheet` uses shadcn's overlay-based drawer stack rather than a
/// Navigator route, so `Navigator.of(sheetContext).pop(value)` would not
/// close it or thread a result back through the returned future — use
/// `closeDrawer<T>(sheetContext, value)` instead (`closeSheet` itself always
/// resolves with `null`).
Future<bool?> openPermissionDeniedSheet(BuildContext context) {
  return openBottomSheet<bool>(
    context: context,
    builder: (sheetContext) => _sheetFrame(
      sheetContext,
      permissionDeniedSheetBody(
        sheetContext,
        onContinueAnyway: () => closeDrawer<bool>(sheetContext, true),
        onAllow: () => closeDrawer<bool>(sheetContext, false),
      ),
    ),
  );
}

/// Width-capped on desktop, like SramGuidedSheet (sram_setup_sheet.dart:81-88).
Widget _sheetFrame(BuildContext context, Widget child) {
  return Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Padding(padding: const EdgeInsets.all(20), child: child),
    ),
  );
}
