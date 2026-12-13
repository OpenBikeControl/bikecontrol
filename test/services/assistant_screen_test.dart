import 'package:bike_control/services/assistant_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AssistantScreenContext', () {
    test('every screen id makes an entry point the server accepts', () {
      final pattern = RegExp(r'^[a-z_]{1,40}$');
      for (final id in AssistantScreenId.values) {
        final screen = AssistantScreenContext(id: id, name: 'Name');
        expect(screen.entryPoint, startsWith('screen_'));
        expect(screen.entryPoint, matches(pattern), reason: id.name);
      }
      expect(const AssistantScreenContext(id: AssistantScreenId.buttonEdit, name: 'x').entryPoint, 'screen_button_edit');
    });

    test('sends the name and at most ten short, non-empty details', () {
      final screen = AssistantScreenContext(
        id: AssistantScreenId.devices,
        name: '  Devices ',
        details: ['', 'a' * 250, for (var i = 0; i < 12; i++) 'fact $i'],
      );
      final json = screen.toJson();
      expect(json['name'], 'Devices');
      final details = json['details'] as List<String>;
      expect(details, hasLength(10));
      expect(details.first.length, lessThanOrEqualTo(200));
      expect(details.first, endsWith('…'));
      expect(details[1], 'fact 0');
    });
  });

  group('AssistantScreenRegistry', () {
    AssistantScreenContext screen(AssistantScreenId id) => AssistantScreenContext(id: id, name: id.name);

    test('the tab is the screen until a page goes on top, and is back when it leaves', () {
      final registry = AssistantScreenRegistry();
      expect(registry.snapshot(), isNull);

      registry.setTab(() => screen(AssistantScreenId.devices));
      expect(registry.snapshot()?.id, AssistantScreenId.devices);

      final details = registry.push(() => screen(AssistantScreenId.deviceDetails));
      expect(registry.snapshot()?.id, AssistantScreenId.deviceDetails);

      final edit = registry.push(() => screen(AssistantScreenId.buttonEdit));
      expect(registry.snapshot()?.id, AssistantScreenId.buttonEdit);

      // The tab changes underneath: the page on top still wins.
      registry.setTab(() => screen(AssistantScreenId.ride));
      expect(registry.snapshot()?.id, AssistantScreenId.buttonEdit);

      registry.remove(edit);
      expect(registry.snapshot()?.id, AssistantScreenId.deviceDetails);
      registry.remove(details);
      expect(registry.snapshot()?.id, AssistantScreenId.ride);
    });

    test('a page leaving out of order leaves the top one in place', () {
      final registry = AssistantScreenRegistry();
      final lower = registry.push(() => screen(AssistantScreenId.trainerDetails));
      registry.push(() => screen(AssistantScreenId.virtualShifting));
      registry.remove(lower);
      expect(registry.snapshot()?.id, AssistantScreenId.virtualShifting);
    });

    test('notifies when the screen changes', () {
      final registry = AssistantScreenRegistry();
      var changes = 0;
      registry.current.addListener(() => changes++);
      registry.setTab(() => screen(AssistantScreenId.ride));
      final token = registry.push(() => screen(AssistantScreenId.networkCheck));
      registry.remove(token);
      expect(changes, 3);
    });

    test('details are read when asked, not when the screen registers', () {
      final registry = AssistantScreenRegistry();
      var battery = 80;
      registry.setTab(
        () => AssistantScreenContext(id: AssistantScreenId.devices, name: 'Devices', details: ['Battery $battery%']),
      );
      battery = 74;
      expect(registry.snapshot()?.details, ['Battery 74%']);
    });
  });
}
