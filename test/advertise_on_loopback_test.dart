import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/requirements/multi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<bool> advertises(TargetPlatform platform, Target? target) async {
    SharedPreferences.setMockInitialValues({'last_target': ?target?.name});
    core.settings.prefs = await SharedPreferences.getInstance();
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    return core.settings.advertiseOnLoopback();
  }

  test('only on iOS, with the trainer app on this device', () async {
    expect(await advertises(TargetPlatform.iOS, Target.thisDevice), isTrue);
    expect(await advertises(TargetPlatform.iOS, Target.otherDevice), isFalse);
    expect(await advertises(TargetPlatform.iOS, null), isFalse);
    expect(await advertises(TargetPlatform.android, Target.thisDevice), isFalse);
    expect(await advertises(TargetPlatform.macOS, Target.thisDevice), isFalse);
  });
}
