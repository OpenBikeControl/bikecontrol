import 'package:bike_control/gen/l10n.dart';

/// MyWhoosh's emotes: what a rider sees for the number it knows them by, which
/// is also the key that plays them.
enum MyWhooshEmote {
  peace(1, '✌️'),
  wave(2, '👋'),
  fistBump(3, '👊'),
  dab(4, '🕺'),
  elbowFlick(5, '💪'),
  toast(6, '🥂'),
  thumbsUp(7, '👍');

  const MyWhooshEmote(this.value, this.emoji);

  final int value;
  final String emoji;

  static MyWhooshEmote? of(int? value) {
    for (final emote in values) {
      if (emote.value == value) return emote;
    }
    return null;
  }

  String get title {
    final l = AppLocalizations.current;
    return switch (this) {
      peace => l.emotePeace,
      wave => l.emoteWave,
      fistBump => l.emoteFistBump,
      dab => l.emoteDab,
      elbowFlick => l.emoteElbowFlick,
      toast => l.emoteToast,
      thumbsUp => l.emoteThumbsUp,
    };
  }

  String get label => '$emoji $title';
}
