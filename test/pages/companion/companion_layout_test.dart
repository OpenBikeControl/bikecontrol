// The companion page's layout: tiles on a snapping grid that the rider
// moves, resizes, adds and removes, saved per orientation.
import 'package:bike_control/pages/companion/companion_layout.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const actions = [
    InGameAction.shiftUp,
    InGameAction.shiftDown,
    InGameAction.steerLeft,
    InGameAction.steerRight,
    InGameAction.tuck,
    InGameAction.uturn,
    InGameAction.toggleUi,
    InGameAction.cameraAngle,
  ];

  void expectNoOverlap(CompanionLayout layout) {
    for (final a in layout.tiles) {
      expect(a.col, greaterThanOrEqualTo(0));
      expect(a.row, greaterThanOrEqualTo(0));
      expect(a.col + a.w, lessThanOrEqualTo(layout.columns), reason: '${a.id} inside the columns');
      for (final b in layout.tiles) {
        if (identical(a, b)) continue;
        expect(a.overlaps(b), isFalse, reason: '${a.id} overlaps ${b.id}');
      }
    }
  }

  group('JSON', () {
    test('round-trips every tile kind', () {
      final layout = CompanionLayout(
        landscape: true,
        tiles: [
          const CompanionTile(
            id: 'a',
            kind: CompanionTileKind.action,
            action: InGameAction.shiftUp,
            col: 0,
            row: 0,
            w: 4,
            h: 3,
          ),
          for (final (i, kind) in CompanionTileKind.values.where((k) => k.isRideData).indexed)
            CompanionTile(id: 'i$i', kind: kind, col: 4 + i % 2 * 4, row: i * 2, w: 4, h: 2),
          const CompanionTile(
            id: 'm',
            kind: CompanionTileKind.music,
            music: CompanionMusic.playPause,
            col: 0,
            row: 4,
            w: 4,
            h: 2,
          ),
        ],
      );
      final back = CompanionLayout.tryParse(layout.toJsonString(), landscape: true);
      expect(back, isNotNull);
      expect(back!.tiles, layout.tiles);
    });

    test('a broken or unknown value parses to null, unknown tiles are dropped', () {
      expect(CompanionLayout.tryParse('{nope', landscape: false), isNull);
      expect(CompanionLayout.tryParse('[]', landscape: false), isNull);
      final partial = CompanionLayout.tryParse(
        '{"v":1,"tiles":[{"id":"x","kind":"warpDrive","col":0,"row":0,"w":2,"h":2},'
        '{"id":"y","kind":"action","action":"shiftUp","col":0,"row":0,"w":2,"h":2},'
        '{"id":"z","kind":"action","action":"noSuchAction","col":2,"row":0,"w":2,"h":2}]}',
        landscape: false,
      );
      expect(partial!.tiles.map((t) => t.id), ['y']);
    });
  });

  group('default layout', () {
    test('ride mode first, every other button a scroll below it', () {
      final layout = CompanionLayout.initial(actions: actions, landscape: false, hasRideData: false);
      final up = layout.tileFor(InGameAction.shiftUp)!;
      final down = layout.tileFor(InGameAction.shiftDown)!;
      expect(up.row, 0);
      expect(up.w, layout.columns);
      expect(down.row + down.h, layout.rows);
      for (final action in actions.where((a) => a != InGameAction.shiftUp && a != InGameAction.shiftDown)) {
        expect(layout.tileFor(action)!.row, greaterThanOrEqualTo(layout.rows), reason: '$action below one screen');
      }
      expect(layout.tiles.where((t) => t.kind == CompanionTileKind.action).length, actions.length);
      expectNoOverlap(layout);
    });

    test('with ride data the readings sit between − and +', () {
      final layout = CompanionLayout.initial(actions: actions, landscape: false, hasRideData: true);
      final gear = layout.tiles.firstWhere((t) => t.kind == CompanionTileKind.gear);
      expect(gear.row, greaterThan(layout.tileFor(InGameAction.shiftUp)!.row));
      expect(gear.row, lessThan(layout.tileFor(InGameAction.shiftDown)!.row));
      expectNoOverlap(layout);
    });

    test('a trainer app without − and + starts with its buttons from the top', () {
      final layout = CompanionLayout.initial(
        actions: const [InGameAction.tuck, InGameAction.uturn],
        landscape: true,
        hasRideData: false,
      );
      expect(layout.tiles, hasLength(2));
      expect(layout.tileFor(InGameAction.tuck)!.row, 0);
    });
  });

  group('ride mode', () {
    test('portrait: + fills the top, − the bottom, the readings a strip between', () {
      final layout = CompanionLayout.rideMode(landscape: false, hasRideData: true);
      final up = layout.tileFor(InGameAction.shiftUp)!;
      final down = layout.tileFor(InGameAction.shiftDown)!;
      expect(up.row, 0);
      expect(up.w, layout.columns);
      expect(down.w, layout.columns);
      expect(down.row + down.h, layout.rows);
      final info = layout.tiles.where((t) => t.kind != CompanionTileKind.action).toList();
      expect(
        info.map((t) => t.kind),
        containsAll([CompanionTileKind.gear, CompanionTileKind.power, CompanionTileKind.cadence]),
      );
      for (final t in info) {
        expect(t.row, greaterThanOrEqualTo(up.row + up.h));
        expect(t.row + t.h, lessThanOrEqualTo(down.row));
      }
      expect(up.h * up.w, greaterThan(layout.columns * layout.rows / 3), reason: 'most of the screen is the buttons');
      expectNoOverlap(layout);
    });

    test('landscape: − left, + right, readings in the centre', () {
      final layout = CompanionLayout.rideMode(landscape: true, hasRideData: true);
      final up = layout.tileFor(InGameAction.shiftUp)!;
      final down = layout.tileFor(InGameAction.shiftDown)!;
      expect(down.col, 0);
      expect(up.col + up.w, layout.columns);
      expect(up.h, layout.rows);
      for (final t in layout.tiles.where((t) => t.kind != CompanionTileKind.action)) {
        expect(t.col, greaterThanOrEqualTo(down.col + down.w));
        expect(t.col + t.w, lessThanOrEqualTo(up.col));
      }
      expectNoOverlap(layout);
    });

    test('without ride data the two buttons share the whole screen', () {
      final layout = CompanionLayout.rideMode(landscape: false, hasRideData: false);
      expect(layout.tiles, hasLength(2));
      expect(layout.tiles.fold<int>(0, (sum, t) => sum + t.w * t.h), layout.columns * layout.rows);
    });

    test('SIM/ERG is never a button in ride mode', () {
      for (final landscape in [false, true]) {
        final layout = CompanionLayout.rideMode(landscape: landscape, hasRideData: true);
        expect(layout.tileFor(InGameAction.trainerSwitchMode), isNull);
      }
    });
  });

  group('ride data', () {
    for (final landscape in [false, true]) {
      test('${landscape ? 'landscape' : 'portrait'}: the big readings fill one screen, − and + included', () {
        final layout = CompanionLayout.rideData(landscape: landscape, hasShift: true);
        expect(
          layout.tiles.map((t) => t.kind),
          containsAll([
            CompanionTileKind.gear,
            CompanionTileKind.power,
            CompanionTileKind.heartRate,
            CompanionTileKind.cadence,
            CompanionTileKind.rideTime,
            CompanionTileKind.distance,
            CompanionTileKind.speed,
          ]),
        );
        expect(layout.tileFor(InGameAction.shiftUp), isNotNull);
        expect(layout.tileFor(InGameAction.shiftDown), isNotNull);
        expect(layout.usedRows, layout.rows, reason: 'no scrolling');
        expect(layout.tiles.fold<int>(0, (sum, t) => sum + t.w * t.h), layout.columns * layout.rows);
        expectNoOverlap(layout);
      });

      test('${landscape ? 'landscape' : 'portrait'}: without shifting, readings only', () {
        final layout = CompanionLayout.rideData(landscape: landscape, hasShift: false);
        expect(layout.tiles.where((t) => t.kind == CompanionTileKind.action), isEmpty);
        expectNoOverlap(layout);
      });
    }

    test('survives a save and load', () {
      final layout = CompanionLayout.rideData(landscape: false, hasShift: true);
      final back = CompanionLayout.tryParse(layout.toJsonString(), landscape: false)!;
      expect(back.tiles, layout.tiles);
    });
  });

  group('editing', () {
    final base = CompanionLayout(
      landscape: false,
      tiles: const [
        CompanionTile(
          id: 'a',
          kind: CompanionTileKind.action,
          action: InGameAction.shiftDown,
          col: 0,
          row: 0,
          w: 6,
          h: 3,
        ),
        CompanionTile(
          id: 'b',
          kind: CompanionTileKind.action,
          action: InGameAction.shiftUp,
          col: 6,
          row: 0,
          w: 6,
          h: 3,
        ),
      ],
    );

    test('a move onto another tile pushes it down, a free spot is just taken', () {
      final onto = base.moved('a', col: 4, row: 0)!;
      expect(onto.tile('a')!.col, 4);
      expect(onto.tile('a')!.row, 0);
      expect(onto.tile('b')!.row, 3, reason: 'b goes just under a');
      expectNoOverlap(onto);
      final moved = base.moved('a', col: 0, row: 5)!;
      expect(moved.tile('a')!.row, 5);
      expect(moved.tile('b'), base.tile('b'));
    });

    test('a tile moved to the top pushes the tiles there down, in a chain', () {
      final stack = CompanionLayout(
        landscape: false,
        tiles: const [
          CompanionTile(id: 'x', kind: CompanionTileKind.power, col: 0, row: 0, w: 12, h: 2),
          CompanionTile(id: 'y', kind: CompanionTileKind.cadence, col: 0, row: 2, w: 6, h: 2),
          CompanionTile(id: 'z', kind: CompanionTileKind.action, action: InGameAction.tuck, col: 0, row: 8, w: 4, h: 2),
        ],
      );
      final next = stack.moved('z', col: 0, row: 0)!;
      expect(next.tile('z')!.row, 0);
      expect(next.tile('x')!.row, 2);
      expect(next.tile('y')!.row, 4);
      expectNoOverlap(next);
    });

    test('a move is clamped to the grid', () {
      final right = base.moved('a', col: 99, row: 10)!.tile('a')!;
      expect(right.col, base.columns - right.w);
      expect(right.row, 10);
      final top = base.moved('a', col: 0, row: -4)!.tile('a')!;
      expect(top.row, 0);
    });

    test('a reading and a button both go down to one row', () {
      final withGear = base.added(kind: CompanionTileKind.cadence);
      final cadence = withGear.tiles.last;
      final low = withGear.resized(cadence.id, w: 0, h: 0)!.tile(cadence.id)!;
      expect(low.h, 1);
      expect(low.w, CompanionLayout.minSpan);
      expect(base.resized('a', w: 6, h: 1)!.tile('a')!.h, 1);
    });

    test('resizing keeps a minimum size and stops at a neighbour', () {
      final small = base.resized('a', w: 0, h: 0)!;
      expect(small.tile('a')!.w, CompanionLayout.minSpan);
      expect(small.tile('a')!.h, 1);
      final grown = base.resized('a', w: 8, h: 3)!;
      expect(grown.tile('b')!.row, 3, reason: 'b is pushed under a');
      expectNoOverlap(grown);
      expect(base.resized('a', w: 6, h: 6)!.tile('a')!.h, 6);
    });

    test('added tiles land in the first free spot and removing frees it', () {
      final added = base.added(kind: CompanionTileKind.gear);
      expectNoOverlap(added);
      final gear = added.tiles.last;
      expect(gear.kind, CompanionTileKind.gear);
      expect(gear.row, 3);
      final removed = added.removed(gear.id);
      expect(removed.tiles, base.tiles);
    });

    test('a new tile on a full screen goes below, the canvas grows', () {
      final full = CompanionLayout.rideMode(landscape: false, hasRideData: false);
      final added = full.added(kind: CompanionTileKind.action, action: InGameAction.tuck);
      expectNoOverlap(added);
      expect(added.tiles.last.row, greaterThanOrEqualTo(full.rows));
      expect(added.usedRows, greaterThan(full.rows));
    });

    test('compacting closes the gaps above every tile, keeping columns and sizes', () {
      final spread = CompanionLayout(
        landscape: false,
        tiles: const [
          CompanionTile(id: 'a', kind: CompanionTileKind.action, action: InGameAction.tuck, col: 0, row: 2, w: 4, h: 2),
          CompanionTile(id: 'b', kind: CompanionTileKind.power, col: 4, row: 5, w: 4, h: 1),
          CompanionTile(
            id: 'c',
            kind: CompanionTileKind.action,
            action: InGameAction.uturn,
            col: 0,
            row: 9,
            w: 6,
            h: 2,
          ),
        ],
      );
      final tight = spread.compacted();
      expect(tight.tile('a')!.row, 0);
      expect(tight.tile('b')!.row, 0);
      expect(tight.tile('c')!.row, 2, reason: 'stops under a, which shares its columns');
      expect(tight.tile('c')!.col, 0);
      expect(tight.tile('c')!.w, 6);
      expectNoOverlap(tight);
      expect(tight.tiles.map((t) => t.id), ['a', 'b', 'c']);
    });

    test('new ids never collide', () {
      var layout = base;
      for (var i = 0; i < 5; i++) {
        layout = layout.added(kind: CompanionTileKind.power);
      }
      expect(layout.tiles.map((t) => t.id).toSet(), hasLength(layout.tiles.length));
    });
  });

  group('merged cards', () {
    CompanionTile t(String id, int col, int row, int w, int h) =>
        CompanionTile(id: id, kind: CompanionTileKind.cadence, col: col, row: row, w: w, h: h);
    List<Set<String>> groups(List<CompanionTile> tiles, [Object? Function(CompanionTile)? surface]) => [
      for (final g in companionMergedGroups(tiles, surface ?? (_) => 'card')) {for (final t in g) t.id},
    ];

    test('a 2×2 of one surface is one card', () {
      expect(groups([t('a', 0, 0, 6, 1), t('b', 6, 0, 6, 1), t('c', 0, 1, 6, 1), t('d', 6, 1, 6, 1)]), [
        {'a', 'b', 'c', 'd'},
      ]);
    });

    test('touching tiles of one height on one row are one card', () {
      expect(groups([t('a', 0, 0, 4, 2), t('b', 4, 0, 4, 2), t('c', 8, 0, 4, 2)]), [
        {'a', 'b', 'c'},
      ]);
    });

    test('a gap, another height or another surface keeps them apart', () {
      expect(groups([t('a', 0, 0, 4, 2), t('b', 6, 0, 4, 2)]), isEmpty, reason: 'gap');
      expect(groups([t('a', 0, 0, 6, 2), t('b', 6, 0, 6, 3)]), isEmpty, reason: 'height');
      expect(groups([t('a', 0, 0, 6, 1), t('b', 6, 0, 6, 1)], (tile) => tile.id), isEmpty, reason: 'surface');
      expect(groups([t('a', 0, 0, 6, 1), t('b', 6, 0, 6, 1)], (tile) => tile.id == 'a' ? null : 'card'), isEmpty);
    });

    test('lines split at other columns, or of another height, stay their own cards', () {
      expect(groups([t('a', 0, 0, 6, 1), t('b', 6, 0, 6, 1), t('c', 0, 1, 4, 1), t('d', 4, 1, 8, 1)]), [
        {'a', 'b'},
        {'c', 'd'},
      ]);
      expect(groups([t('a', 0, 0, 6, 3), t('b', 6, 0, 6, 3), t('c', 0, 3, 6, 1), t('d', 6, 3, 6, 1)]), [
        {'a', 'b'},
        {'c', 'd'},
      ]);
    });

    test('Ride data: the four small readings are one card', () {
      final layout = CompanionLayout.rideData(landscape: false, hasShift: true);
      Object? surface(CompanionTile tile) => switch (tile.kind) {
        CompanionTileKind.action || CompanionTileKind.power || CompanionTileKind.heartRate => null,
        _ => 'card',
      };
      expect(groups(layout.tiles, surface), [
        {'t3', 't4', 't5', 't6'},
      ]);
    });
  });
}
