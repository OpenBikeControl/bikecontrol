// What the Settings tab tells the assistant: what its first row shows
// (whether a trainer app is set up) and the plan.
import 'package:bike_control/pages/help_assistant/screen_facts.dart';
import 'package:bike_control/pages/shell/app_shell.dart' show PlanTier;
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
  });

  test('Settings without a trainer app: says the trainer app is not set up, and the plan', () {
    final facts = settingsFacts(plan: () => PlanTier.base);
    expect(facts, contains('Trainer app & connection: not set up'));
    expect(facts.last, 'Plan: base');
  });
}
