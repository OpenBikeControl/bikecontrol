import 'package:bike_control/widgets/keymap/attached_below.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AttachedBelow.bottomRadius', () {
    test('square top right while the top reaches past the bottom', () {
      final r = AttachedBelow.bottomRadius(topWidth: 220, bottomWidth: 180, radius: 12);
      expect(r.topLeft, Radius.zero);
      expect(r.topRight, Radius.zero);
      expect(r.bottomLeft, const Radius.circular(12));
      expect(r.bottomRight, const Radius.circular(12));
    });

    test('rounded top right once the bottom is wider', () {
      final r = AttachedBelow.bottomRadius(topWidth: 150, bottomWidth: 180, radius: 12);
      expect(r.topLeft, Radius.zero);
      expect(r.topRight, const Radius.circular(12));
    });

    test('equal widths count as the top reaching past', () {
      expect(AttachedBelow.bottomRadius(topWidth: 180, bottomWidth: 180.3, radius: 12).topRight, Radius.zero);
    });
  });

  testWidgets('lays the bottom right under the top, left-aligned', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: AttachedBelow(
            color: const Color(0xFF888888),
            top: const SizedBox(key: Key('top'), width: 200, height: 40),
            bottom: const SizedBox(key: Key('bottom'), width: 120, height: 30),
          ),
        ),
      ),
    );
    expect(tester.getTopLeft(find.byKey(const Key('bottom'))), const Offset(0, 40));
    expect(tester.getSize(find.byType(AttachedBelow)), const Size(200, 70));
  });
}
