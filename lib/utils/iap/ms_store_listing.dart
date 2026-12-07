import 'package:bike_control/main.dart' show recordError;

/// What the Microsoft Store charges for BikeControl itself.
///
/// While the listing is paid, the app's Store licence is Base. Once the
/// listing is free, every install has a full licence, so the licence says
/// nothing: Base is sold through Stripe, as on the Windows download, and
/// riders who bought the app before keep Base through the purchase flag
/// saved while the listing was paid, or through `ms-store-sync`, which only
/// counts Store licences acquired before the listing went free.
enum MsStoreListing {
  paid,
  free,

  /// The Store couldn't say (offline, Store service down). The licence must
  /// not count as Base then: it may be a free one.
  unknown,
}

/// Reads [MsStoreListing] from the Store's formatted base price ("5,99 €",
/// "$5.99", "Free", "Kostenlos", "0,00 €"). A price without a non-zero digit
/// is free, whatever the language; an empty one is unknown. Windows formats a
/// price with the digits of the rider's region ("٥٫٩٩ ر.س"), so every
/// script's digits count, not only 0-9.
MsStoreListing msStoreListingFromPrice(String formattedBasePrice) {
  final price = formattedBasePrice.trim();
  if (price.isEmpty) return MsStoreListing.unknown;
  return price.runes.any(_isNonZeroDigit) ? MsStoreListing.paid : MsStoreListing.free;
}

final _decimalDigit = RegExp(r'\p{Nd}', unicode: true);

/// Whether [rune] is a decimal digit other than zero, in any script. Unicode
/// lays every script's digits out as a run of ten starting at its zero, so a
/// digit with another digit right below it is not that zero.
bool _isNonZeroDigit(int rune) =>
    _decimalDigit.hasMatch(String.fromCharCode(rune)) && _decimalDigit.hasMatch(String.fromCharCode(rune - 1));

/// Asks the Store once per launch what the listing costs. A free listing is
/// remembered for good (the switch is one-way), so later launches don't
/// depend on the Store answering — but only once a second launch read it as
/// free too: remembered from one wrong reading, a paid licence would never
/// count as Base again.
class MsStoreListingCheck {
  MsStoreListingCheck({
    required this.basePrice,
    required this.readFlag,
    required this.writeFlag,
    void Function(Object error, StackTrace stack)? onError,
  }) : _onError = onError ?? ((e, s) => recordError(e, s, context: 'Microsoft Store listing price'));

  static const String freeFlagKey = 'ms_store_listing_free';

  /// Set by the first launch that read the listing as free; cleared by a
  /// launch that reads it as paid.
  static const String freeSeenFlagKey = 'ms_store_listing_free_seen';

  final Future<String> Function() basePrice;
  final Future<String?> Function(String key) readFlag;
  final Future<void> Function(String key, String value) writeFlag;
  final void Function(Object error, StackTrace stack) _onError;

  Future<MsStoreListing> check() async {
    if (await readFlag(freeFlagKey) == 'true') return MsStoreListing.free;
    final MsStoreListing listing;
    try {
      listing = msStoreListingFromPrice(await basePrice());
    } catch (e, s) {
      _onError(e, s);
      return MsStoreListing.unknown;
    }
    if (listing == MsStoreListing.free) {
      final seenBefore = await readFlag(freeSeenFlagKey) == 'true';
      await writeFlag(seenBefore ? freeFlagKey : freeSeenFlagKey, 'true');
    } else if (listing == MsStoreListing.paid && await readFlag(freeSeenFlagKey) == 'true') {
      await writeFlag(freeSeenFlagKey, 'false');
    }
    return listing;
  }
}
