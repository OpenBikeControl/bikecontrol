import 'package:bike_control/widgets/ui/bk_sticky_head.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, ScrollController scroll, {double stuck = 60, VoidCallback? onTap}) async {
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
                      head: const SizedBox(key: ValueKey('head'), height: 100),
                      stuckHeight: stuck,
                      stuck: (_) => GestureDetector(
                        key: const ValueKey('stuck'),
                        behavior: HitTestBehavior.opaque,
                        onTap: onTap,
                        child: SizedBox(height: stuck, width: 400),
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

  Future<void> scrollTo(WidgetTester tester, ScrollController scroll, double to) async {
    scroll.jumpTo(to);
    await tester.pump();
  }

  final stuck = find.byKey(const ValueKey('stuck'));

  testWidgets('a smaller head takes over at the page\'s top until the body is gone', (tester) async {
    final scroll = ScrollController();
    var taps = 0;
    await pump(tester, scroll, onTap: () => taps++);
    expect(top(tester, 'head'), 250);
    expect(stuck, findsNothing);

    // More of the head is left than the small one would cover.
    await scrollTo(tester, scroll, 239);
    expect(stuck, findsNothing);
    await scrollTo(tester, scroll, 240);
    expect(top(tester, 'stuck'), 50);

    await scrollTo(tester, scroll, 600);
    expect(top(tester, 'stuck'), 50);
    expect(top(tester, 'body'), -250, reason: 'nothing moved for it');
    await tester.tapAt(const Offset(200, 80));
    expect(taps, 1);

    // The last of the body pushes it out.
    await scrollTo(tester, scroll, 1270);
    expect(top(tester, 'stuck'), 20);
    await scrollTo(tester, scroll, 1350);
    expect(stuck, findsNothing);

    await scrollTo(tester, scroll, 0);
    expect(stuck, findsNothing);
    expect(top(tester, 'head'), 250);
  });

  testWidgets('none on a page it would fill', (tester) async {
    final scroll = ScrollController();
    await pump(tester, scroll, stuck: 300);
    await scrollTo(tester, scroll, 600);
    expect(stuck, findsNothing);
  });
}
