import 'dart:convert';
import 'dart:io';

import 'package:bike_control/gen/l10n.dart';
import 'package:bike_control/main.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/iap/iap_manager.dart';
import 'package:bike_control/utils/update_track.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:http/http.dart' as http;
import 'package:in_app_update/in_app_update.dart';
import 'package:bike_control/widgets/title.dart' show packageInfoValue, isFromPlayStore;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:version/version.dart';
import 'package:restart_app/restart_app.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' show IconData, LucideIcons;
import 'package:shorebird_code_push/shorebird_code_push.dart';
import 'package:url_launcher/url_launcher_string.dart';

/// Where an available update comes from — each has its own way of being
/// applied (see [applyAppUpdate]).
enum UpdateType { playStore, shorebird, appStore, windowsStore, linuxDownload }

/// The Linux packages' version, published by CI next to the .deb and AppImage
/// on the rolling `linux-latest` release.
const linuxVersionUrl = 'https://github.com/OpenBikeControl/bikecontrol/releases/download/linux-latest/VERSION.txt';

/// Where a Linux rider picks up the new .deb or AppImage.
const linuxDownloadPage = 'https://github.com/OpenBikeControl/bikecontrol/releases/tag/linux-latest';

/// An update the rider can install right now.
class AppUpdate {
  const AppUpdate({required this.type, this.version});

  final UpdateType type;

  /// The version being offered. Null for the Play Store, whose in-app update
  /// API reports availability without a version number.
  final Version? version;

  /// A Shorebird patch is already downloaded — applying it just restarts.
  bool get isPatch => type == UpdateType.shorebird;
}

/// Checks every update channel this build can use: a downloaded Shorebird
/// patch first (it needs no store round-trip), then the platform's store.
///
/// Shared by the title bar and the onboarding wizard so both agree on what
/// "an update is available" means. Returns null when the app is current, in
/// debug builds, or in [screenshotMode].
Future<AppUpdate?> checkForAppUpdate() async {
  if (screenshotMode || kIsWeb) return null;

  final packageInfo = packageInfoValue ??= await PackageInfo.fromPlatform();
  final current = Version.parse(packageInfo.version);

  final updater = ShorebirdUpdater();
  if (updater.isAvailable) {
    try {
      final track = updateTrackFor(isBetaTester: IAPManager.instance.isBetaTester);
      final status = await updater.checkForUpdate(track: track);
      if (status == UpdateStatus.outdated) {
        await updater.update(track: track);
      }
      if (status == UpdateStatus.outdated || status == UpdateStatus.restartRequired) {
        final nextPatch = await updater.readNextPatch();
        return AppUpdate(
          type: UpdateType.shorebird,
          version: Version(current.major, current.minor, current.patch, build: nextPatch?.number.toString() ?? ''),
        );
      }
    } catch (e, s) {
      recordError(e, s, context: 'Shorebird update check');
    }
  }

  try {
    if (Platform.isAndroid) {
      final info = await InAppUpdate.checkForUpdate();
      isFromPlayStore = true;
      if (info.updateAvailability == UpdateAvailability.updateAvailable) {
        return const AppUpdate(type: UpdateType.playStore);
      }
    } else if (Platform.isIOS) {
      final response = await http.get(Uri.parse('https://itunes.apple.com/lookup?id=6753721284'));
      if (response.statusCode != 200) return null;
      final data = json.decode(response.body);
      if (data['resultCount'] > 0) {
        return _storeUpdate(data['results'][0]['version'] as String, current);
      }
    } else if (Platform.isMacOS) {
      final res = await http.get(
        Uri.parse('https://apps.apple.com/us/app/swiftcontrol/id6753721284?platform=mac'),
        headers: {'User-Agent': 'Mozilla/5.0'},
      );
      if (res.statusCode != 200) return null;
      final match = RegExp(r'>Version ([0-9]{1,2}\.[0-9]{1,2}.[0-9]{1,2})</h4>', dotAll: true).firstMatch(res.body);
      final versionString = match?.group(1);
      if (versionString != null) return _storeUpdate(versionString, current);
    } else if (Platform.isWindows) {
      final res = await http.get(
        Uri.parse(
          'https://raw.githubusercontent.com/OpenBikeControl/bikecontrol/refs/heads/main/WINDOWS_STORE_VERSION.txt',
        ),
        headers: {'User-Agent': 'Mozilla/5.0'},
      );
      if (res.statusCode != 200) return null;
      return _storeUpdate(res.body.trim(), current);
    } else if (Platform.isLinux) {
      final res = await http.get(Uri.parse(linuxVersionUrl), headers: {'User-Agent': 'Mozilla/5.0'});
      if (res.statusCode != 200) return null;
      return _storeUpdate(res.body.trim(), current);
    }
  } on Exception catch (e, s) {
    if (Platform.isAndroid) isFromPlayStore = false;
    recordError(e, s, context: 'Store update check');
  }
  return null;
}

AppUpdate? _storeUpdate(String versionString, Version current) {
  if (kDebugMode) return null;
  return storeUpdateFor(versionString, current, platform: defaultTargetPlatform);
}

/// The update [versionString] from [platform]'s store means for [current], or
/// null when it is not newer.
@visibleForTesting
AppUpdate? storeUpdateFor(String versionString, Version current, {required TargetPlatform platform}) {
  final parsed = Version.parse(versionString);
  if (parsed <= current) return null;
  return switch (platform) {
    TargetPlatform.android => AppUpdate(type: UpdateType.playStore, version: parsed),
    TargetPlatform.iOS || TargetPlatform.macOS => AppUpdate(type: UpdateType.appStore, version: parsed),
    TargetPlatform.windows => AppUpdate(type: UpdateType.windowsStore, version: parsed),
    TargetPlatform.linux => AppUpdate(type: UpdateType.linuxDownload, version: parsed),
    TargetPlatform.fuchsia => null,
  };
}

/// Installs [update]: a Shorebird patch is already downloaded, so the app just
/// restarts into it; store updates open the store listing.
Future<void> applyAppUpdate(AppUpdate update) async {
  switch (update.type) {
    case UpdateType.shorebird:
      core.connection.disconnectAll();
      core.connection.stop();
      if (Platform.isIOS) {
        Restart.restartApp(delayBeforeRestart: 1000);
      } else if (Platform.isAndroid) {
        await _restartAndroid();
      } else {
        await _relaunchDesktopAfterExit();
        exit(0);
      }
    case UpdateType.playStore:
      await launchUrlString(
        'https://play.google.com/store/apps/details?id=de.jonasbark.swiftcontrol',
        mode: LaunchMode.externalApplication,
      );
    case UpdateType.appStore:
      await launchUrlString('https://apps.apple.com/app/id6753721284', mode: LaunchMode.externalApplication);
    case UpdateType.windowsStore:
      await launchUrlString(
        IAPManager.instance.isOutsideStoreWindowsBuild
            ? 'https://bikecontrol.app/download/bikecontrol.windows.zip'
            : 'ms-windows-store://pdp/?productid=9NP42GS03Z26',
        mode: LaunchMode.externalApplication,
      );
    case UpdateType.linuxDownload:
      await launchUrlString(linuxDownloadPage, mode: LaunchMode.externalApplication);
  }
}

const _androidRestartChannel = MethodChannel('de.jonasbark.swiftcontrol/app_restart');

/// A patch loads with a new process only: Android ends this one and opens the
/// app again, so "Restart" doesn't leave the rider on the home screen. If that
/// can't start, the app still closes and loads the patch next time.
Future<void> _restartAndroid() async {
  try {
    if (await _androidRestartChannel.invokeMethod<bool>('restart') == true) return;
  } on Exception catch (e, s) {
    recordError(e, s, context: 'Restart after patch');
  }
  exit(0);
}

/// Starts a detached helper that reopens the app once this process is gone,
/// so "Restart to update" restarts instead of only closing the app. The
/// Microsoft Store build is left out: its packaged exe can't be started by path.
Future<void> _relaunchDesktopAfterExit() async {
  if (Platform.isWindows && !IAPManager.instance.isOutsideStoreWindowsBuild) return;
  final cmd = relaunchCommand(
    platform: defaultTargetPlatform,
    resolvedExecutable: Platform.resolvedExecutable,
    pid: pid,
    environment: Platform.environment,
  );
  if (cmd == null) return;
  try {
    await Process.start(cmd.executable, cmd.arguments, mode: ProcessStartMode.detached);
  } on Exception catch (e, s) {
    recordError(e, s, context: 'Relaunch after patch');
  }
}

/// The command that waits for process [pid] to exit and then starts the app
/// again, or null where the app can't relaunch itself this way.
@visibleForTesting
({String executable, List<String> arguments})? relaunchCommand({
  required TargetPlatform platform,
  required String resolvedExecutable,
  required int pid,
  required Map<String, String> environment,
}) {
  final waitForExit = 'while kill -0 $pid 2>/dev/null; do sleep 0.2; done;';
  switch (platform) {
    case TargetPlatform.macOS:
      // .../BikeControl.app/Contents/MacOS/BikeControl → .../BikeControl.app
      const suffix = '/Contents/MacOS/';
      final i = resolvedExecutable.lastIndexOf(suffix);
      if (i < 0 || !resolvedExecutable.substring(0, i).endsWith('.app')) return null;
      return (
        executable: '/bin/sh',
        arguments: ['-c', '$waitForExit open "\$1"', 'sh', resolvedExecutable.substring(0, i)],
      );
    case TargetPlatform.linux:
      // An AppImage's inner binary sits in a mount that goes away with us.
      final target = environment['APPIMAGE'] ?? resolvedExecutable;
      return (executable: '/bin/sh', arguments: ['-c', '$waitForExit exec "\$1"', 'sh', target]);
    case TargetPlatform.windows:
      final quoted = "'${resolvedExecutable.replaceAll("'", "''")}'";
      // PowerShell started detached on its own exits before its first
      // statement; under a headless console host it runs, without a window.
      // Wait-Process returns while the old window still exists, and the new
      // instance would hand itself over to that window and quit, so wait for
      // the process itself to end.
      return (
        executable: 'conhost.exe',
        arguments: [
          '--headless',
          'powershell.exe',
          '-NoProfile',
          '-NonInteractive',
          '-WindowStyle',
          'Hidden',
          '-Command',
          '\$p = Get-Process -Id $pid -ErrorAction SilentlyContinue; '
              'if (\$p) { \$p.WaitForExit() }; '
              'Start-Process -FilePath $quoted',
        ],
      );
    case TargetPlatform.android || TargetPlatform.iOS || TargetPlatform.fuchsia:
      return null;
  }
}

/// The store that [applyAppUpdate] opens for [update], or null when there is
/// none: a patch only restarts, and some builds download a file instead.
String? appUpdateStoreName(AppUpdate update) => switch (update.type) {
  UpdateType.playStore => 'Google Play',
  UpdateType.appStore => 'App Store',
  UpdateType.windowsStore => IAPManager.instance.isOutsideStoreWindowsBuild ? null : 'Microsoft Store',
  UpdateType.shorebird || UpdateType.linuxDownload => null,
};

/// The step a tap takes, for a button that stands alone: "Restart to update",
/// "Update via App Store" or "Download update", plus the version if known.
String appUpdateActionLabel(AppUpdate update) {
  final l = AppLocalizations.current;
  final store = appUpdateStoreName(update);
  final action = update.isPatch
      ? l.appUpdateRestart
      : store != null
      ? l.appUpdateViaStore(store)
      : l.appUpdateDownload;
  return update.version != null ? '$action (${update.version})' : action;
}

/// The same step in as few words as possible, for a button next to text that
/// already announces the update: "Restart", "App Store" or "Download update".
String appUpdateButtonLabel(AppUpdate update) => update.isPatch
    ? AppLocalizations.current.onboardingUpdateRestart
    : appUpdateStoreName(update) ?? AppLocalizations.current.appUpdateDownload;

/// A restart, leaving for the store, or a download.
IconData appUpdateIcon(AppUpdate update) => update.isPatch
    ? LucideIcons.rotateCcw
    : appUpdateStoreName(update) != null
    ? LucideIcons.externalLink
    : LucideIcons.download;

/// "New version available: 6.4.0+3" — announces the update without the step.
String appUpdateLabel(AppUpdate update) => update.version != null
    ? AppLocalizations.current.newVersionAvailableWithVersion(update.version.toString())
    : AppLocalizations.current.newVersionAvailable;
