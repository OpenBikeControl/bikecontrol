// "Restart to update" for a Shorebird patch has to bring the app back on the
// desktop. A plain exit(0) only closed it (support chat e2c858b9, macOS 8.1.0+4).
// The relaunch waits for this process to be gone, so the new instance does not
// race the old one for ports or (on Windows) forward itself to the dying window.
import 'package:bike_control/services/app_update.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('macOS reopens the .app bundle once this process has exited', () {
    final cmd = relaunchCommand(
      platform: TargetPlatform.macOS,
      resolvedExecutable: '/Applications/BikeControl.app/Contents/MacOS/BikeControl',
      pid: 4242,
      environment: const {},
    )!;
    expect(cmd.executable, '/bin/sh');
    expect(cmd.arguments, [
      '-c',
      r'while kill -0 4242 2>/dev/null; do sleep 0.2; done; open "$1"',
      'sh',
      '/Applications/BikeControl.app',
    ]);
  });

  test('Linux starts the same binary again once this process has exited', () {
    final cmd = relaunchCommand(
      platform: TargetPlatform.linux,
      resolvedExecutable: '/opt/bikecontrol/bike_control',
      pid: 7,
      environment: const {},
    )!;
    expect(cmd.executable, '/bin/sh');
    expect(cmd.arguments, [
      '-c',
      r'while kill -0 7 2>/dev/null; do sleep 0.2; done; exec "$1"',
      'sh',
      '/opt/bikecontrol/bike_control',
    ]);
  });

  test('a Linux AppImage relaunches the AppImage, not its unmounted inner binary', () {
    final cmd = relaunchCommand(
      platform: TargetPlatform.linux,
      resolvedExecutable: '/tmp/.mount_BikeCoXYZ/usr/bin/bike_control',
      pid: 7,
      environment: const {'APPIMAGE': '/home/rider/BikeControl.AppImage'},
    )!;
    expect(cmd.arguments.last, '/home/rider/BikeControl.AppImage');
  });

  test('Windows waits until this process has really ended, then starts the exe again', () {
    final cmd = relaunchCommand(
      platform: TargetPlatform.windows,
      resolvedExecutable: r"C:\Users\O'Neil\BikeControl\bike_control.exe",
      pid: 99,
      environment: const {},
    )!;
    expect(cmd.executable, 'conhost.exe');
    expect(cmd.arguments, [
      '--headless',
      'powershell.exe',
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-Command',
      r"$p = Get-Process -Id 99 -ErrorAction SilentlyContinue; if ($p) { $p.WaitForExit() }; "
          r"Start-Process -FilePath 'C:\Users\O''Neil\BikeControl\bike_control.exe'",
    ]);
  });

  test('mobile platforms have no desktop relaunch', () {
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      expect(
        relaunchCommand(platform: platform, resolvedExecutable: '/x', pid: 1, environment: const {}),
        isNull,
      );
    }
  });

  test('a macOS executable outside an .app bundle cannot be reopened', () {
    expect(
      relaunchCommand(
        platform: TargetPlatform.macOS,
        resolvedExecutable: '/usr/local/bin/bike_control',
        pid: 1,
        environment: const {},
      ),
      isNull,
    );
  });
}
