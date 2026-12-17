import 'package:bike_control/widgets/ui/bk_sticky_head.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, ScrollController scroll, {double head = 100, VoidCallback? onTap}) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: [
            const SizedBox(height: 50),
            Expanded(
              child: SingleChildScrollView(
                controller: scroll,
                child: Column(
                  children: [
                    const SizedBox(height: 200),
                    BkStickyHead(
                      head: GestureDetector(
                        key: const ValueKey('head'),
                        behavior: HitTestBehavior.opaque,
                        onTap: onTap,
                        child: SizedBox(height: head, width: 400),
                      ),
                      body: const SizedBox(key: ValueKey('body'), height: 1000),
                    ),
                    const SizedBox(height: 900),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  double top(WidgetTester tester, String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;

  testWidgets('the head stays at the page\'s top until its body is gone', (tester) async {
    final scroll = ScrollController();
    var taps = 0;
    await pump(tester, scroll, onTap: () => taps++);
    expect(top(tester, 'head'), 250);
    expect(top(tester, 'body'), 350);

    scroll.jumpTo(600);
    await tester.pump();
    expect(top(tester, 'head'), 50);
    expect(top(tester, 'body'), -250);
    await tester.tapAt(const Offset(200, 100));
    expect(taps, 1);

    // The last of the body pushes it out.
    scroll.jumpTo(1250);
    await tester.pump();
    expect(top(tester, 'head'), 0);

    scroll.jumpTo(0);
    await tester.pump();
    expect(top(tester, 'head'), 250);
  });

  testWidgets('a head that would fill the page scrolls along', (tester) async {
    final scroll = ScrollController();
    await pump(tester, scroll, head: 300);
    scroll.jumpTo(600);
    await tester.pump();
    expect(top(tester, 'head'), -350);
  });
}
