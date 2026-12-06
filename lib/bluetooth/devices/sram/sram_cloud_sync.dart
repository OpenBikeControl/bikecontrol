import 'package:bike_control/main.dart' show recordError;
import 'package:bike_control/utils/auth/account_session.dart';
import 'package:bike_control/utils/core.dart';
import 'package:bike_control/utils/settings/settings.dart';
import 'package:flutter/foundation.dart';
import 'package:prop/prop.dart' show SramReactionTrigger;

/// One derailleur's SRAM control state as stored on the rider's account.
@immutable
class SramCloudRecord {
  const SramCloudRecord({this.keyHex, this.backup, this.shiftingDisabled = false});

  /// Hex session key of the most recent bond, by whichever device made it.
  final String? keyHex;

  /// The derailleur's original reaction config, captured before setup cleared it.
  final Map<String, SramReactionTrigger>? backup;

  final bool shiftingDisabled;
}

/// Where a derailleur's [SramCloudRecord] lives, keyed by the serial the
/// derailleur advertises — the same on every phone and computer, unlike the
/// OS's BLE device id the local settings are keyed by.
abstract class SramCloudStore {
  /// Whether there's an account to read from / write to right now.
  bool get isAvailable;

  Future<SramCloudRecord?> fetch(int derailleurSerial);

  Future<void> save(int derailleurSerial, SramCloudRecord record);
}

/// [SramCloudStore] on the `sram_derailleurs` table (RLS: own rows only).
class SupabaseSramCloudStore implements SramCloudStore {
  const SupabaseSramCloudStore();

  static const _table = 'sram_derailleurs';

  @override
  bool get isAvailable {
    try {
      return hasAccount(core.supabase.auth.currentUser);
    } catch (_) {
      return false; // Supabase never initialised (tests, a build without it)
    }
  }

  @override
  Future<SramCloudRecord?> fetch(int derailleurSerial) async {
    final userId = core.supabase.auth.currentUser?.id;
    if (userId == null) return null;
    final row = await core.supabase
        .from(_table)
        .select()
        .eq('user_id', userId)
        .eq('derailleur_serial', derailleurSerial)
        .maybeSingle();
    if (row == null) return null;
    final rawBackup = row['config_backup'];
    return SramCloudRecord(
      keyHex: row['session_key'] as String?,
      backup: rawBackup is Map<String, dynamic>
          ? rawBackup.map((k, v) => MapEntry(k, SramReactionTrigger.fromJson(v as Map<String, dynamic>)))
          : null,
      shiftingDisabled: row['shifting_disabled'] as bool? ?? false,
    );
  }

  @override
  Future<void> save(int derailleurSerial, SramCloudRecord record) async {
    final userId = core.supabase.auth.currentUser?.id;
    if (userId == null) return;
    await core.supabase.from(_table).upsert({
      'user_id': userId,
      'derailleur_serial': derailleurSerial,
      'session_key': record.keyHex,
      'config_backup': record.backup?.map((k, v) => MapEntry(k, v.toJson())),
      'shifting_disabled': record.shiftingDisabled,
    }, onConflict: 'user_id,derailleur_serial');
  }
}

/// Whether [backup] actually holds a button assignment to put back. A backup
/// taken from a derailleur whose shifting was already cleared (setup run a
/// second time, on another device) is all-empty and would "restore" nothing.
bool isUsableSramBackup(Map<String, SramReactionTrigger>? backup) =>
    backup != null && backup.values.any((t) => t.deviceTypes.isNotEmpty);

/// Keeps one derailleur's local SRAM state (settings keyed by [localId]) in
/// step with the rider's account (keyed by [derailleurSerial]), so setup done
/// on one device carries over to the others.
///
/// Every bond re-keys the derailleur, so only the most recent bond's key
/// works. The account always holds the latest state; a device takes it over on
/// connect unless it has changes of its own not yet uploaded (the dirty flag).
/// A key is only taken over once the derailleur confirms it ([keyWorks]), so a
/// stale copy never replaces a working one.
class SramCloudSync {
  SramCloudSync({
    required this.store,
    required this.settings,
    required this.localId,
    required this.derailleurSerial,
    required this.keyWorks,
  });

  final SramCloudStore store;
  final Settings settings;
  final String localId;
  final int derailleurSerial;

  /// Asks the derailleur whether a key is its current one (throws on a link failure).
  final Future<bool> Function(Uint8List key) keyWorks;

  /// Bumped by every [push]. A [pull] that sees it change across one of its
  /// awaits (network fetch, key check) was overtaken by a setup/restore on this
  /// device and must not apply the older account state on top of it.
  int _localWrites = 0;

  /// Reconcile local and account state. Returns the key to use for this
  /// connection (may be null: no working key anywhere, setup needed).
  Future<Uint8List?> pull() async {
    final localKey = settings.getSramKey(localId);
    if (!store.isAvailable) return _bytes(localKey);
    final generation = _localWrites;
    Uint8List? overtaken() => _localWrites == generation ? null : _bytes(settings.getSramKey(localId));

    final SramCloudRecord? remote;
    try {
      remote = await store.fetch(derailleurSerial);
    } catch (e, st) {
      await recordError(e, st, context: 'SRAM: reading the derailleur state from the account');
      return _bytes(localKey);
    }
    if (_localWrites != generation) return overtaken();
    final dirty = settings.getSramCloudDirty(localId);
    if (remote == null) {
      if (dirty || localKey != null || settings.getSramShiftingDisabled(localId)) await push(); // first upload
      return _bytes(localKey);
    }

    if (dirty) {
      // Our own un-uploaded change (setup/restore made offline or signed out)
      // is the newest — but don't let it bury a working key or a real backup.
      var key = localKey;
      var keyConfirmed = true;
      if (remote.keyHex != null && remote.keyHex != localKey) {
        (key, keyConfirmed) = await _pickKey(localKey, remote.keyHex!);
        if (_localWrites != generation) return overtaken();
        if (key != localKey) await settings.setSramKey(localId, key);
      }
      if (settings.getSramShiftingDisabled(localId) &&
          !isUsableSramBackup(settings.getSramBackup(localId)) &&
          isUsableSramBackup(remote.backup)) {
        await settings.setSramBackup(localId, remote.backup!);
      }
      // The rest of the change goes up either way; a key the derailleur did
      // not confirm must not replace the account's.
      await push(accountKey: keyConfirmed ? null : remote.keyHex);
      return _bytes(key);
    }

    var key = localKey;
    var keyConfirmed = true;
    if (remote.keyHex != null && remote.keyHex != localKey) {
      (key, keyConfirmed) = await _pickKey(localKey, remote.keyHex!);
    }
    if (_localWrites != generation) return overtaken();

    // Shifting flag + backup: the account is authoritative (it saw the latest
    // setup/restore). A local real backup survives only an account copy that
    // can't restore anything while shifting is still off — the empty backup an
    // earlier version captured when setup ran on a second device.
    var uploadLocalBackup = false;
    final localBackup = settings.getSramBackup(localId);
    if (isUsableSramBackup(remote.backup)) {
      await settings.setSramBackup(localId, remote.backup!);
    } else if (remote.shiftingDisabled && isUsableSramBackup(localBackup)) {
      uploadLocalBackup = true;
    } else if (remote.backup == null) {
      await settings.clearSramBackup(localId);
    } else {
      await settings.setSramBackup(localId, remote.backup!);
    }
    await settings.setSramShiftingDisabled(localId, remote.shiftingDisabled);
    if (key != localKey) await settings.setSramKey(localId, key);

    // Only a key the derailleur confirmed replaces the account's: an old key
    // kept because the check failed would lock out every other device.
    final uploadKey = keyConfirmed && key != null && key != remote.keyHex;
    if (uploadKey) {
      await push();
    } else if (uploadLocalBackup) {
      await push(accountKey: remote.keyHex);
    }
    return _bytes(key);
  }

  /// Which of two differing keys the derailleur holds now, and whether it
  /// confirmed that key. Keeps [localKey], unconfirmed, when neither can be
  /// checked (link failure) or neither works.
  Future<(String?, bool)> _pickKey(String? localKey, String remoteKey) async {
    try {
      if (localKey != null && await keyWorks(_bytes(localKey)!)) return (localKey, true);
      if (await keyWorks(_bytes(remoteKey)!)) return (remoteKey, true);
    } catch (e, st) {
      await recordError(e, st, context: 'SRAM: checking the account key against the derailleur');
    }
    return (localKey, false);
  }

  /// Upload the local state. Marks it dirty first, so a failed upload (offline)
  /// is retried on the next connect instead of being overwritten by the account.
  /// With [accountKey], that key is uploaded in place of the local one: the
  /// account keeps the key it has.
  Future<void> push({String? accountKey}) async {
    _localWrites++;
    await settings.setSramCloudDirty(localId, true);
    if (!store.isAvailable) return;
    try {
      await store.save(
        derailleurSerial,
        SramCloudRecord(
          keyHex: accountKey ?? settings.getSramKey(localId),
          backup: settings.getSramBackup(localId),
          shiftingDisabled: settings.getSramShiftingDisabled(localId),
        ),
      );
      await settings.setSramCloudDirty(localId, false);
    } catch (e, st) {
      await recordError(e, st, context: 'SRAM: saving the derailleur state to the account');
    }
  }

  static Uint8List? _bytes(String? hex) => hex == null
      ? null
      : Uint8List.fromList([for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)]);
}
