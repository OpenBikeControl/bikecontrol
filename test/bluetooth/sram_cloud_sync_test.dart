import 'dart:async';
import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/sram/sram_axs.dart';
import 'package:bike_control/bluetooth/devices/sram/sram_cloud_sync.dart';
import 'package:bike_control/utils/actions/base_actions.dart';
import 'package:bike_control/utils/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/prop.dart' show SramReactionTrigger;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_ble/universal_ble.dart';

class FakeSramCloudStore implements SramCloudStore {
  FakeSramCloudStore({this.isAvailable = true});

  @override
  bool isAvailable;

  final Map<int, SramCloudRecord> rows = {};
  Object? fetchError;
  Object? saveError;
  int saves = 0;

  @override
  Future<SramCloudRecord?> fetch(int derailleurSerial) async {
    if (fetchError != null) throw fetchError!;
    return rows[derailleurSerial];
  }

  @override
  Future<void> save(int derailleurSerial, SramCloudRecord record) async {
    if (saveError != null) throw saveError!;
    saves++;
    rows[derailleurSerial] = record;
  }
}

const localId = 'AA:BB:CC:DD:EE:FF';
const serial = 0x12345678;
const keyA = '000102030405060708090a0b0c0d0e0f'; // bond made on the iPad
const keyB = 'f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff'; // later bond made on the computer

final realBackup = {'d9050028-90aa-4c7c-b036-1e01fb8eb7ee': const SramReactionTrigger([0], [1])};
final clearedBackup = {'d9050028-90aa-4c7c-b036-1e01fb8eb7ee': const SramReactionTrigger([], [])};

String hexOf(Uint8List? b) => b == null ? 'null' : b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();

void main() {
  late FakeSramCloudStore store;
  late Set<String> derailleurKeys; // the key(s) the derailleur accepts
  late bool linkDown;

  SramCloudSync sync() => SramCloudSync(
    store: store,
    settings: core.settings,
    localId: localId,
    derailleurSerial: serial,
    keyWorks: (k) async {
      if (linkDown) throw Exception('GATT timeout');
      return derailleurKeys.contains(hexOf(k));
    },
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    core.settings.prefs = await SharedPreferences.getInstance();
    core.actionHandler = StubActions();
    store = FakeSramCloudStore();
    derailleurKeys = {keyA};
    linkDown = false;
  });

  test('a second device takes over the key, backup and shifting flag from the account', () async {
    store.rows[serial] = SramCloudRecord(keyHex: keyA, backup: realBackup, shiftingDisabled: true);

    final key = await sync().pull();

    expect(hexOf(key), keyA);
    expect(core.settings.getSramKey(localId), keyA);
    expect(core.settings.getSramShiftingDisabled(localId), isTrue);
    expect(isUsableSramBackup(core.settings.getSramBackup(localId)), isTrue);
  });

  test('a stale local key is replaced by the newer account key the derailleur accepts', () async {
    await core.settings.setSramKey(localId, keyA);
    derailleurKeys = {keyB}; // the computer bonded after the iPad
    store.rows[serial] = SramCloudRecord(keyHex: keyB, backup: realBackup, shiftingDisabled: true);

    final key = await sync().pull();

    expect(hexOf(key), keyB);
    expect(core.settings.getSramKey(localId), keyB);
  });

  test('a working local key wins over a stale account key, and is uploaded', () async {
    await core.settings.setSramKey(localId, keyA);
    store.rows[serial] = SramCloudRecord(keyHex: keyB, backup: realBackup, shiftingDisabled: true);

    final key = await sync().pull();

    expect(hexOf(key), keyA);
    expect(store.rows[serial]!.keyHex, keyA);
  });

  test('an account key the derailleur rejects is not taken over', () async {
    derailleurKeys = {};
    store.rows[serial] = SramCloudRecord(keyHex: keyB, backup: realBackup, shiftingDisabled: true);

    expect(await sync().pull(), isNull);
    expect(core.settings.getSramKey(localId), isNull);
  });

  test('a link failure while checking keys keeps the local key', () async {
    await core.settings.setSramKey(localId, keyA);
    linkDown = true;
    store.rows[serial] = SramCloudRecord(keyHex: keyB, backup: realBackup, shiftingDisabled: true);

    expect(hexOf(await sync().pull()), keyA);
  });

  test('a local key the derailleur could not confirm does not replace the account key', () async {
    await core.settings.setSramKey(localId, keyA);
    linkDown = true;
    store.rows[serial] = SramCloudRecord(keyHex: keyB, backup: realBackup, shiftingDisabled: true);

    await sync().pull();

    expect(store.rows[serial]!.keyHex, keyB);
  });

  test('a local key the derailleur rejects does not replace the account key', () async {
    await core.settings.setSramKey(localId, keyA);
    derailleurKeys = {};
    store.rows[serial] = SramCloudRecord(keyHex: keyB, backup: realBackup, shiftingDisabled: true);

    await sync().pull();

    expect(store.rows[serial]!.keyHex, keyB);
  });

  test('a dirty device uploads its change but not a key the derailleur could not confirm', () async {
    await core.settings.setSramKey(localId, keyA);
    await core.settings.setSramShiftingDisabled(localId, false);
    await core.settings.setSramCloudDirty(localId, true);
    linkDown = true;
    store.rows[serial] = SramCloudRecord(keyHex: keyB, backup: realBackup, shiftingDisabled: true);

    await sync().pull();

    expect(store.rows[serial]!.keyHex, keyB);
    expect(store.rows[serial]!.shiftingDisabled, isFalse);
  });

  test('a restore done elsewhere clears this device\'s backup and shifting flag', () async {
    await core.settings.setSramKey(localId, keyA);
    await core.settings.setSramBackup(localId, realBackup);
    await core.settings.setSramShiftingDisabled(localId, true);
    store.rows[serial] = const SramCloudRecord(keyHex: keyA, shiftingDisabled: false);

    await sync().pull();

    expect(core.settings.getSramShiftingDisabled(localId), isFalse);
    expect(core.settings.getSramBackup(localId), isNull);
  });

  test('a real local backup replaces an empty one in the account while shifting is off', () async {
    await core.settings.setSramKey(localId, keyA);
    await core.settings.setSramBackup(localId, realBackup);
    await core.settings.setSramShiftingDisabled(localId, true);
    store.rows[serial] = SramCloudRecord(keyHex: keyA, backup: clearedBackup, shiftingDisabled: true);

    await sync().pull();

    expect(isUsableSramBackup(core.settings.getSramBackup(localId)), isTrue);
    expect(isUsableSramBackup(store.rows[serial]!.backup), isTrue);
  });

  test('first connect with an account uploads the existing local setup', () async {
    await core.settings.setSramKey(localId, keyA);
    await core.settings.setSramBackup(localId, realBackup);
    await core.settings.setSramShiftingDisabled(localId, true);

    await sync().pull();

    final row = store.rows[serial]!;
    expect(row.keyHex, keyA);
    expect(row.shiftingDisabled, isTrue);
    expect(isUsableSramBackup(row.backup), isTrue);
  });

  test('nothing is uploaded for a derailleur that was never set up', () async {
    await sync().pull();
    expect(store.saves, 0);
  });

  test('a failed upload leaves the change dirty, and it wins on the next connect', () async {
    await core.settings.setSramKey(localId, keyB);
    await core.settings.setSramShiftingDisabled(localId, false); // restored offline
    derailleurKeys = {keyB};
    store.rows[serial] = SramCloudRecord(keyHex: keyA, backup: realBackup, shiftingDisabled: true);
    store.saveError = Exception('offline');

    await sync().push();
    expect(core.settings.getSramCloudDirty(localId), isTrue);

    store.saveError = null;
    final key = await sync().pull();

    expect(hexOf(key), keyB);
    expect(core.settings.getSramShiftingDisabled(localId), isFalse); // local change not overwritten
    expect(store.rows[serial]!.shiftingDisabled, isFalse);
    expect(core.settings.getSramCloudDirty(localId), isFalse);
  });

  test('a dirty device does not upload a key the derailleur no longer accepts', () async {
    await core.settings.setSramKey(localId, keyA);
    await core.settings.setSramCloudDirty(localId, true);
    derailleurKeys = {keyB};
    store.rows[serial] = SramCloudRecord(keyHex: keyB, backup: realBackup, shiftingDisabled: true);

    final key = await sync().pull();

    expect(hexOf(key), keyB);
    expect(store.rows[serial]!.keyHex, keyB);
  });

  test('signed out: local state is used untouched', () async {
    store.isAvailable = false;
    await core.settings.setSramKey(localId, keyA);
    store.rows[serial] = SramCloudRecord(keyHex: keyB, backup: realBackup, shiftingDisabled: true);

    expect(hexOf(await sync().pull()), keyA);
    expect(store.saves, 0);
  });

  test('an account read failure falls back to the local key', () async {
    await core.settings.setSramKey(localId, keyA);
    store.fetchError = Exception('offline');

    expect(hexOf(await sync().pull()), keyA);
  });

  test('isUsableSramBackup rejects a backup taken from an already-cleared derailleur', () {
    expect(isUsableSramBackup(null), isFalse);
    expect(isUsableSramBackup(const {}), isFalse);
    expect(isUsableSramBackup(clearedBackup), isFalse);
    expect(isUsableSramBackup(realBackup), isTrue);
  });

  test('the account copy is keyed by the serial the derailleur advertises', () {
    // §2.2 record: flags 0x08 (model present), serial 0x12345678 LE, model 1000 (RD).
    final advert = Uint8List.fromList([0x08, 0x78, 0x56, 0x34, 0x12, 0xE8, 0x03]);
    final rd = SramAxs(
      BleDevice(deviceId: localId, name: 'SRAM RD', serviceData: {'0000fe51-0000-1000-8000-00805f9b34fb': advert}),
    );
    expect(rd.derailleurSerial, serial);
    expect(SramAxs(BleDevice(deviceId: localId, name: 'SRAM RD')).derailleurSerial, isNull);
  });

  test('a setup finished while the account read is in flight is not overwritten by it', () async {
    final slow = _SlowStore()..row = const SramCloudRecord(keyHex: keyA, shiftingDisabled: false);
    final cloud = SramCloudSync(
      store: slow,
      settings: core.settings,
      localId: localId,
      derailleurSerial: serial,
      keyWorks: (_) async => true,
    );

    final pulling = cloud.pull(); // waits on the network
    // Meanwhile the rider runs setup on this device.
    await core.settings.setSramKey(localId, keyB);
    await core.settings.setSramBackup(localId, realBackup);
    await core.settings.setSramShiftingDisabled(localId, true);
    await cloud.push();
    slow.release();

    expect(hexOf(await pulling), keyB);
    expect(core.settings.getSramShiftingDisabled(localId), isTrue);
    expect(isUsableSramBackup(core.settings.getSramBackup(localId)), isTrue);
  });
}

class _SlowStore implements SramCloudStore {
  SramCloudRecord? row;
  final _gate = Completer<void>();
  void release() => _gate.complete();

  @override
  bool get isAvailable => true;

  @override
  Future<SramCloudRecord?> fetch(int derailleurSerial) async {
    final before = row;
    await _gate.future;
    return before; // what the account held when the read was issued
  }

  @override
  Future<void> save(int derailleurSerial, SramCloudRecord record) async => row = record;
}
