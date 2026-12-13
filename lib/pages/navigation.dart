import 'package:bike_control/utils/window_size.dart';
import 'dart:async';
import 'dart:io';

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/proxy/proxy_device.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/pages/help_assistant/assistant_entry.dart';
import 'package:bike_control/pages/help_assistant/screen_facts.dart';
import 'package:bike_control/pages/overview.dart';
import 'package:bike_control/services/overlay/overlay_reassert_scheduler.dart';
import 'package:bike_control/services/overlay/trainer_overlay_service.dart';
import 'package:bike_control/services/overview_screenshot.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/pages/shell/app_shell.dart';
import 'package:bike_control/services/blog_news.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:version/version.dart';

import '../pages/onboarding/onboarding_page.dart';
import '../pages/onboarding/onboarding_trigger.dart';
import '../utils/settings/settings.dart';
import 'package:bike_control/widgets/changelog/whats_new.dart';

class Navigation extends StatefulWidget {
  const Navigation({super.key, this.initialSection = AppSection.ride});

  /// The section on screen first (Ride). Tests and renders open another.
  final AppSection initialSection;

  @override
  State<Navigation> createState() => _NavigationState();
}

class _NavigationState extends State<Navigation> {
  bool _isMobile = false;
  final ShellController _shell = ShellController();

  /// Whether the open tab has scrolled under the top bar: the bar then draws
  /// a hairline to separate itself from the content.
  final ValueNotifier<bool> _contentScrolled = ValueNotifier(false);

  void _resetScrolled() => _contentScrolled.value = false;
  StreamSubscription<BaseDevice>? _overlayAutoShowSub;
  OverlayReassertScheduler? _reassertScheduler;
  StreamSubscription<BaseDevice>? _reassertConnSub;

  @override
  void initState() {
    super.initState();
    ShellController.active = _shell;
    _shell.select(widget.initialSection);
    // A newly opened tab starts at its top.
    _shell.section.addListener(_resetScrolled);
    // The help assistant opened from here knows which tab is on screen.
    _shell.section.addListener(_publishAssistantScreen);
    _publishAssistantScreen();
    // Fetched up front so the Activity item can show its new-posts dot before
    // anyone opens News.
    if (BlogNewsController.fetchesAtStart) unawaited(_shell.news.load());

    core.logic.startEnabledConnectionMethod();

    // Keep the Android gear overlay above a trainer app that comes to the
    // foreground after the overlay was shown. The overlay is a system window
    // added while BikeControl is foreground; when Rouvy takes over it ends up
    // buried and stays hidden until re-added (support 73367365). Re-top it on
    // the rising edge of a proxy's "trainer app connected" signal — the moment
    // the trainer app grabs the virtual trainer. Watch every proxy present now
    // and any that connect later; the scheduler gates on the overlay being
    // enabled + showing and debounces flapping reconnects, and reassert() is a
    // no-op off Android, so this is Android-only by construction.
    if (Platform.isAndroid) {
      final scheduler = OverlayReassertScheduler(
        TrainerOverlayService.forCurrentPlatform(),
        isEnabled: core.settings.getOverlayEnabled,
      );
      for (final d in core.connection.proxyDevices) {
        scheduler.watch(d.isConnectedListenable);
      }
      _reassertConnSub = core.connection.connectionStream.listen((d) {
        if (d is ProxyDevice) scheduler.watch(d.isConnectedListenable);
      });
      _reassertScheduler = scheduler;
    }

    if (core.settings.getOverlayEnabled()) {
      // Check whether a smart trainer is already connected (re-mount case).
      var shown = false;
      for (final d in core.connection.proxyDevices) {
        if (_tryAutoShowOverlayFor(d)) {
          shown = true;
          break;
        }
      }
      if (!shown) {
        // Otherwise wait for the next connect event from a smart trainer.
        _overlayAutoShowSub = core.connection.connectionStream.listen((d) {
          if (_tryAutoShowOverlayFor(d)) {
            _overlayAutoShowSub?.cancel();
            _overlayAutoShowSub = null;
          }
        });
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      SystemChrome.setSystemUIOverlayStyle(
        Theme.of(context).colorScheme.brightness == Brightness.light
            ? SystemUiOverlayStyle.dark
            : SystemUiOverlayStyle.light,
      );
      _checkAndShowChangelog();
    });
  }

  @override
  void dispose() {
    _shell.section.removeListener(_resetScrolled);
    _shell.section.removeListener(_publishAssistantScreen);
    core.assistantScreens.setTab(null);
    _contentScrolled.dispose();
    _overlayAutoShowSub?.cancel();
    _reassertConnSub?.cancel();
    _reassertScheduler?.dispose();
    if (ShellController.active == _shell) ShellController.active = null;
    _shell.dispose();
    super.dispose();
  }

  void _publishAssistantScreen() {
    final section = _shell.section.value;
    core.assistantScreens.setTab(() => shellTabScreen(context, section, _shell));
  }

  /// Returns true when the overlay was shown for [device]. Called both for
  /// already-connected devices on mount and for new events on the connection
  /// stream. The caller cancels the stream subscription on the first true.
  bool _tryAutoShowOverlayFor(BaseDevice device) {
    if (device is! ProxyDevice || !trainerOverlayAutoShowReady(device)) return false;
    final def = device.fitnessBike!;

    final controller = TrainerOverlayService.forCurrentPlatform();
    if (controller.isShowing.value) return true;

    controller.show(
      def,
      core.settings.getOverlayFields(),
      // Stays live across mode swaps, and across drops that replace [device].
      liveDef: device.liveFitnessBike,
    );
    return true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    _isMobile = isCompactWindow(context);
  }

  Future<void> _checkAndShowChangelog() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersion = packageInfo.version;
      final lastSeenVersion = core.settings.getLastSeenVersion();

      if (!kIsWeb &&
          Platform.isWindows &&
          lastSeenVersion != null &&
          Version.parse(lastSeenVersion) <= Version(5, 0, 0)) {
        IAPManager.instance.setWinBoughtBefore50();
      }

      try {
        final onboardingAction = decideOnboardingTrigger(
          lastSeenVersion: lastSeenVersion,
          onboardingState: core.settings.getOnboardingState(),
        );
        if (onboardingAction == OnboardingTriggerAction.markCompleted) {
          await core.settings.setOnboardingState(Settings.onboardingStateCompleted);
        } else if (onboardingAction == OnboardingTriggerAction.show && !screenshotMode) {
          await core.settings.setOnboardingState(Settings.onboardingStatePending);
          if (mounted) {
            await Navigator.of(context).push(
              MaterialPageRoute(fullscreenDialog: true, builder: (_) => OnboardingPage()),
            );
          }
        }
      } catch (e, s) {
        recordError(e, s, context: 'onboarding trigger');
      }

      await WhatsNew.checkAtLaunch(currentVersion, lastSeenVersion);

      // Update last seen version
      await core.settings.setLastSeenVersion(currentVersion);
    } catch (e) {
      print('Failed to check changelog: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = WindowSize.of(context);
    final content = NotificationListener<ScrollNotification>(
      onNotification: (n) {
        // The tab's own scroll view, not a list nested inside it.
        if (n.depth == 0 && n.metrics.axis == Axis.vertical) _contentScrolled.value = n.metrics.extentBefore > 0;
        return false;
      },
      child: KeyedSubtree(
        key: const ValueKey('shell-content'),
        child: OverviewPage(isMobile: _isMobile, shell: _shell),
      ),
    );

    // Not a plain Scaffold: the support screenshot must not show the sheet or
    // toast a rider opens support from, and shadcn paints those inside it.
    return ShellScope(
      controller: _shell,
      child: ValueListenableBuilder<AppSection>(
        valueListenable: _shell.section,
        builder: (context, section, _) {
          if (size != WindowSize.expanded) {
            // Below 840: the phone's layout, scaled up — the large title over
            // the content and the tab bar below it.
            return ScreenshotScaffold(
              headers: [
                ShellTopBar(
                  section: section,
                  compact: true,
                  showPlanAndHelp: section == AppSection.ride,
                  // Help is one tap away on every tab, not only on Ride.
                  showHelp: true,
                  scrolled: _contentScrolled,
                ),
              ],
              // The tab bar has its own space below the content, never on top
              // of it.
              footers: [ShellTabBar(controller: _shell)],
              child: content,
            );
          }
          return ScreenshotScaffold(
            headers: const [],
            child: SafeArea(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ShellSidebar(controller: _shell),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Activity's panes carry their own actions here
                        // (Clear on the log, ⋮ on the rides).
                        ShellTopBar(
                          section: section,
                          compact: false,
                          shell: _shell,
                          scrolled: _contentScrolled,
                        ),
                        Expanded(child: content),
                      ],
                    ),
                  ),
                  // The help assistant beside the content, opened from the
                  // sidebar; it keeps its conversation across tabs.
                  ValueListenableBuilder<bool>(
                    valueListenable: _shell.assistantOpen,
                    builder: (context, open, _) => open
                        ? AssistantSidePanel(onClose: () => _shell.assistantOpen.value = false)
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
