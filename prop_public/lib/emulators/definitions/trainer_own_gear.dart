/// Public representation of a gear reported by a trainer.
class TrainerOwnGear {
  const TrainerOwnGear({
    required this.gear,
    required this.min,
    required this.max,
    String? label,
    this.front,
    this.frontCount,
  }) : _label = label;
  final int gear, min, max;
  final int? front, frontCount;
  final String? _label;
  String get label => _label ?? gear.toString();
  int get count => max - min + 1;
  int get index => (gear - min + 1).clamp(1, count);
}
